From Selvedge.Programming Require Variant.
From Stdlib Require Import String List Bool NArith FMapAVL OrdersEx OrdersAlt.
From Selvedge.Foundation Require Import Json TextJson RemoteIdentity.
From Selvedge.Foundation Require ChunkedSequence ModelWire.
From Selvedge.Programming Require Import Schema.
From Selvedge.Kernel Require Import HookRules Numbers Domain Codec State Observation Inputs Delivery RequestReceiver.
From Selvedge.Kernel Require ModelDeclarations.
From Selvedge.Interaction.Experience Require Publication.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.
Definition subscribers (kind : string) (plugins : list json) :=
 fold_right (fun plugin rest =>
  if existsb (fun event => match event with JString event => String.eqb kind event | _ => false end)
    (array_default "events" plugin)
  then value_or_null "reference" plugin :: rest else rest) [] plugins.
Definition event (kind : string) (owner cursor : option N) (payload : json) (plugins : list json) : list json :=
 let recipients := subscribers kind plugins in
 match recipients with [] => [] | _ =>
 let included := Nat.leb (String.length (TextJson.render_json payload)) 16384 in
 [JObject [("type",JString kind);("task_id",optional_number owner);("cursor",optional_number cursor);
  ("payload",if included then payload else JNull);("payload_omitted",JBool (negb included));
  ("recipients",JArray recipients)]] end.
Definition task_event (id : N) (value : task) (kind : string) (cursor : option N) (payload : json) :=
 event kind (Some id) cursor payload (contract_plugins (task_contract value)).
Module CallOrder := Backport_OT OrdersEx.String_as_OT.
Module Calls := FMapAVL.Make CallOrder.
Record call_details := CallDetails { requested : option call; authorized : option call }.
Definition call_details_at id (calls : Calls.t call_details) :=
 match Calls.find id calls with
 | Some details => details | None => CallDetails None None end.
Definition observe_call (calls : Calls.t call_details) (entry : message) :=
 match entry with
 | FunctionCall invocation => Calls.add (call_id invocation)
   (CallDetails (Some invocation) (Some invocation)) calls
 | HookReceipt _ invocation _ outcome =>
   let id := call_id invocation in
   let old := call_details_at id calls in
   let authorized := match HookRules.before_apply invocation outcome with
     | HookRules.Proceed updated => Some updated | HookRules.Refuse _ _ => None end in
   Calls.add id (CallDetails (requested old) authorized) calls
 | _ => calls end.
Definition optional_call (value : option call) :=
 match value with Some invocation => call_json invocation | None => JNull end.
Definition settled (id : N) (value : task) (cursor : N) (identity : string) (result : json) (error : bool)
 (details : call_details) :=
 task_event id value "tool_completed" (Some cursor)
  (JObject [("call_id",JString identity);("requested",optional_call (requested details));
   ("authorized",optional_call (authorized details));("value",result);("error",JBool error)]).
Definition history_event (completion_subscribed : bool) (id : N) (value : task) (index : N)
 (message : message) (calls : Calls.t call_details) :=
 let cursor := N.succ index in
 let completion identity result error :=
   if completion_subscribed then
     (Some identity,settled id value cursor identity result error (call_details_at identity calls))
   else (None,[]) in
 match message with
 | FunctionCall invocation => (None,task_event id value "tool_requested" (Some cursor) (call_json invocation))
 | FunctionOutput identity result error => completion identity result error
 | OperationResult _ invocation result error => completion (call_id invocation) result error
 | HookReceipt owner _ _ _ | AfterReceipt owner _ _ _ =>
   (None,if N.eqb id owner then task_event id value "hook_completed" (Some cursor) (public_message_json id message) else [])
 | ForkReceipt owner invocation branch =>
   (None,if N.eqb owner id then task_event id value "tool_completed" (Some cursor)
    (JObject [("call_id",JString (call_id invocation));("value",number branch);("error",JBool false);("origin",JString "fork_return")]) else [])
 | _ => (None,[]) end.

Definition observe_history_calls := @reuse_transition _ _ (list json) (fun history =>
 fold_left observe_call (ChunkedSequence.contents history) (Calls.empty call_details)).

Definition history_events (id : N) (value : task) (start : N) (previous : option task) :=
 match task_history_after (N.to_nat start) value with
 | [] => []
 | new_entries =>
   let completion_subscribed := match subscribers "tool_completed" (contract_plugins (task_contract value)) with
     | [] => false | _ :: _ => true end in
   let empty := Calls.empty call_details in
   let advance initial :=
     let '(_,calls,reverse_notices) := fold_left (fun '(index,calls,notices) entry =>
       (N.succ index, (if completion_subscribed then observe_call calls entry else calls),
        history_event completion_subscribed id value index entry calls :: notices)) new_entries (start,initial,[]) in
     let '(_,notices) := fold_left (fun '(completed,notices) '(resolved_call,events) => match resolved_call with
       | Some id => if ModelWire.Calls.mem id completed then (completed,notices)
         else (ModelWire.Calls.add id completed,events ++ notices)
       | None => (completed,events ++ notices) end) reverse_notices (ModelWire.Calls.empty,[]) in
     (calls,notices) in
   if completion_subscribed then
     match previous with
     | Some source => observe_history_calls (task_messages source) (task_messages value) advance
     | None =>
       let needs_call entry := match entry with
         | FunctionOutput _ _ _ | OperationResult _ _ _ _ => true | _ => false end in
       let inherited := if existsb needs_call new_entries
         then fold_left observe_call (task_history_range 0 (N.to_nat start) value) empty else empty in
       snd (advance inherited)
     end
   else snd (advance empty)
 end.
Fixpoint fork_birth_index (id : N) (history : list message) : option nat :=
 match history with
 | [] => None
 | entry :: rest =>
   if match entry with ForkReceipt owner _ _ => N.eqb owner id | _ => false end
   then Some O else option_map S (fork_birth_index id rest)
 end.
Definition task_events (before : world) (id : N) (value : task) (after : world) :=
 match contract_plugins (task_contract value) with [] => [] | _ :: _ =>
 let previous := find_task id before in
 let summary := Publication.task_summary id value (world_features after) in
 let lifecycle := match previous with
 | None => task_event id value "task_created" None summary
 | Some previous => if Json.equal (Publication.task_summary id previous (world_features before)) summary
   then [] else task_event id value "task_changed" None summary end in
 let start := match previous with
 | Some previous => N.of_nat (task_history_length previous)
 | None => match fork_birth_index id (task_history value) with
   | Some index => N.of_nat index | None => task_side_cursor value end
 end in
 lifecycle ++ history_events id value start previous end.
Definition model_outcome_json (outcome : model_outcome) := match outcome with
 | ModelSuccess items => JObject [("ok",JBool true);("items",number (N.of_nat (List.length (ModelWire.batch_values items))))]
 | ModelFailure reason => JObject [("ok",JBool false);("error",JString reason)]
 | ModelContextLimit => JObject [("ok",JBool false);("error",JString "context_limit")] end.
Definition input_events (source : option input) (before after : world) := match source with
 | Some (ModelCompleted id ticket outcome) => match find_task id before with
   | Some value => match RequestReceiver.pending_phase RequestReceiver.ModelReceiver ticket value with
     | Some _ => task_event id value "model_completed" None
       (JObject [("ticket",number ticket);("kind",JString "model");("outcome",model_outcome_json outcome)])
     | None => [] end | None => [] end
 | Some Recover => event "recovered" None None JNull (environment_plugins (world_environment after))
 | Some (Configure _) | Some (ConfigureCatalog _ _) =>
   event "configured" None None (JArray (environment_plugins (world_environment after))) (environment_plugins (world_environment after))
 | _ => [] end.
Definition effect_events (after : world) (output : effect) :=
 let emit id kind payload := match find_task id after with Some value => task_event id value kind None payload | None => [] end in
 match output with
 | RequestModel request =>
   let id := ModelRequest.owner request in
   let ticket := ModelRequest.ticket request in
   let model := ModelRequest.model (ModelRequest.selection request) in
   emit id "model_started"
   (JObject [("ticket",number ticket);("kind",JString "model");("model",model_json model)])
 | ExecuteTool id ticket _ tool invocation _ _ => emit id "tool_dispatched"
   (JObject [("ticket",number ticket);("tool",tool_json tool);("call",call_json invocation)])
 | _ => [] end.
Definition batch_for (tasks : list (N * task)) (source : option input) (before : world) (result : decision) :=
 let after := decision_world result in
 input_events source before after ++
  flat_map (fun '(id,task) => task_events before id task after) tasks ++
  flat_map (effect_events after) (decision_effects result).
Definition batch (source : option input) (before : world) (result : decision) :=
 batch_for (plugin_tasks (decision_world result)) source before result.
Definition enriched_envelope (durable : bool) (result : decision) (notices : list json) :=
 Observation.envelope_with_effects durable (decision_reply result)
   (map (Observation.effect_json (decision_world result)) (decision_effects result) ++
     [Variant.encode_packet (Variant.pack ModelDeclarations.plugin_events [!notices!])]).
(** Only the final public receipt can contain notifications. The admission flag
    records global rollback independently of a business reply's success flag. *)
Definition envelope_with (durable admitted : bool) (result : decision) (notices : unit -> list json) :=
 let base := Observation.envelope durable result in
 if durable && admitted then
 match notices tt with
 | [] => base
 | notices => let enriched := enriched_envelope durable result notices in
   if Delivery.fits_json enriched then enriched else base
 end else base.

Definition envelope (durable admitted : bool) (source : option input) (before : world) (result : decision) :=
 envelope_with durable admitted result (fun _ => batch source before result).

(** The relay consumes only enabled transport grants. Native receipt changes
    and the rights enforced by the local journal do not update its transport. *)
Definition remote_transport_authority (value : world) :=
 let state := Selvedge.Features.Domain.feature_remote (world_features value) in
 if Selvedge.Features.Domain.remote_enabled state then
   JArray (map (fun grant => JArray [JString (controller_text (Selvedge.Features.Domain.grant_controller grant));
      number (epoch_number (Selvedge.Features.Domain.grant_epoch grant))])
     (Selvedge.Features.Domain.remote_grants state))
 else JNull.
Definition remote_reconciliation_needed before after :=
 negb (Json.equal (remote_transport_authority before) (remote_transport_authority after)).
