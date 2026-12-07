From Selvedge.Programming Require DecisionComposition.
From Selvedge.Programming Require CommandResult.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Programming Require Import Schema.
From Selvedge.Foundation Require Import Utf8.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
From Selvedge.Kernel Require Import Numbers Domain State Codec Conversation Tasks CommandExecution.
From Selvedge.Generated Require Import Commands.
From Selvedge.Features Require Import Domain State Observation Work Worktree TaskGraphDeclarations.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.
Definition registry (value:world) := Selvedge.Features.Domain.feature_graphs (world_features value).
Definition entries value := graph_entries (registry value).
Definition lookup (id : N) (value : world) :=
 option_map snd (find (fun entry => N.eqb id (fst entry)) (entries value)).
Fixpoint put_graph id graph (rows : list (N * task_graph)) :=
 match rows with
 | [] => [(id,graph)]
 | (key,previous) :: rest =>
   if N.eqb id key then (key,graph) :: rest
   else (key,previous) :: put_graph id graph rest
 end.
Definition with_registry change (value : world) :=
 with_features (set Selvedge.Features.Domain.feature_graphs change (world_features value)) value.
Definition store (id : N) graph (value : world) :=
 with_registry (fun current => GraphRegistry (N.max (graph_next current) (N.succ id))
   (put_graph id graph (graph_entries current))) value.
Definition remove (id : N) :=
 with_registry (fun current => GraphRegistry (graph_next current)
   (filter (fun entry => negb (N.eqb id (fst entry))) (graph_entries current))).
Definition resolve (key:string) (nodes:list Selvedge.Features.Domain.resolved_node) := option_map Selvedge.Features.Domain.node_task (find (fun node=>String.eqb key (Selvedge.Features.Domain.node_key node)) nodes).
Definition maximum_message_depth := TaskGraphDeclarations.maximum_message_depth.
Definition maximum_message_nodes := TaskGraphDeclarations.maximum_message_nodes.
Fixpoint message_of_fields (depth : nat) :
 ArgumentDeclaration.denote (TaskGraphDeclarations.message_declaration depth) -> Selvedge.Features.Domain.graph_message :=
 match depth as depth return ArgumentDeclaration.denote (TaskGraphDeclarations.message_declaration depth) -> _ with
 | O => fun impossible => match impossible with end
 | S remaining => fun values => match values with
   | inl _ => Selvedge.Features.Domain.GraphOutput
   | inr (inl fields) => let '(_, (text, _)) := proj1_sig fields in
     Selvedge.Features.Domain.GraphLiteral (proj1_sig text)
   | inr (inr (inl fields)) => let '(_, (parts, _)) := proj1_sig fields in
     Selvedge.Features.Domain.GraphConcat (map (message_of_fields remaining) parts)
   | inr (inr (inr impossible)) => match impossible with end
   end end.
Fixpoint message_size (message:Selvedge.Features.Domain.graph_message) :nat := match message with
 | Selvedge.Features.Domain.GraphOutput|Selvedge.Features.Domain.GraphLiteral _=>1 | Selvedge.Features.Domain.GraphConcat parts=>S (fold_right (fun part total=>message_size part+total)%nat 0%nat parts) end.
Definition action_of_fields (values : ArgumentDeclaration.denote TaskGraphDeclarations.action_declaration) :=
 let '(target,(message,_)) := proj1_sig values in Selvedge.Features.Domain.GraphAction (proj1_sig target) (message_of_fields maximum_message_depth message).
Definition rule_of_fields (values : ArgumentDeclaration.denote TaskGraphDeclarations.rule_declaration) :=
 let '(key,(source,(actions,_))) := proj1_sig values in
 Selvedge.Features.Domain.GraphRule (proj1_sig key) (proj1_sig source) (map action_of_fields (proj1_sig actions)).
Definition node_of_fields (observed : bool)
 (value : ArgumentDeclaration.denote (CommandArguments.graph_node_declaration observed)) :=
 match value with
 | inl fields => let '(key,(owner,_)) := proj1_sig fields in
   Selvedge.Features.Domain.ExistingNode (proj1_sig key) (proj1_sig owner)
 | inr (inl fields) => let '(key,(profile,(reasoning,(message,(settings,_))))) := proj1_sig fields in
   Selvedge.Features.Domain.SpawnNode (proj1_sig key)
     (match profile with Some value=>proj1_sig value|None=>"" end)
     (match reasoning with Some value=>proj1_sig value|None=>"default" end)
     [TextPart (match message with Some value=>proj1_sig value|None=>"" end)]
     (match settings with Some value=>Codec.settings_request_of_values observed value
      |None=>Codec.empty_settings_request end)
 | inr (inr impossible) => match impossible with end end.
Definition node_key (node:Selvedge.Features.Domain.graph_node) := match node with Selvedge.Features.Domain.ExistingNode key _|Selvedge.Features.Domain.SpawnNode key _ _ _ _=>key end.
Record declaration (observed : bool) := Declaration {
 declaration_name_value : ArgumentDeclaration.denote TaskGraphDeclarations.identifier;
 declaration_node_values : ArgumentDeclaration.denote (CommandArguments.graph_nodes_declaration observed);
 declaration_rule_values : ArgumentDeclaration.denote CommandArguments.graph_rules_declaration
}.
Arguments Declaration {observed}.
Arguments declaration_name_value {observed}.
Arguments declaration_node_values {observed}.
Arguments declaration_rule_values {observed}.
Definition declaration_name {observed} (value : declaration observed) := proj1_sig (declaration_name_value value).
Definition declaration_nodes {observed} (value : declaration observed) :=
 map (node_of_fields observed) (proj1_sig (declaration_node_values value)).
Definition declaration_rules {observed} (value : declaration observed) :=
 map rule_of_fields (proj1_sig (declaration_rule_values value)).
(** Syntax bounds are retained in the declaration. Admission only relates keys,
    references and the combined size of each message expression. *)
Definition valid_declaration {observed} (value : declaration observed) :=
 let keys := map node_key (declaration_nodes value) in
 let rules := declaration_rules value in
 Schema.unique_names keys && Schema.unique_names (map Selvedge.Features.Domain.rule_key rules) &&
 forallb (fun rule=>existsb (String.eqb (Selvedge.Features.Domain.rule_source rule)) keys &&
 forallb (fun action=>existsb (String.eqb (Selvedge.Features.Domain.action_target action)) keys &&
   Nat.leb (message_size (Selvedge.Features.Domain.action_message action)) maximum_message_nodes)
   (Selvedge.Features.Domain.rule_actions rule)) rules.
Definition admissible {observed} (value : declaration observed) := valid_declaration value = true.
Definition parse_declaration observed source : option (declaration observed) :=
 option_map (fun values => let '(name,(nodes,(rules,_))) := proj1_sig values in Declaration name nodes rules)
 (ArgumentDeclaration.decode (ArgumentDeclaration.OpenObject
   [("name",true,TaskGraphDeclarations.identifier);
    ("nodes",true,CommandArguments.graph_nodes_declaration observed);
    ("rules",true,CommandArguments.graph_rules_declaration)]) source).
Definition task_in_work (owner:option N) (id:N) (value:world) := match owner with None=>true | Some expected=>match Work.task_owner id value with Some actual=>N.eqb expected actual | None=>false end end.
(* Cache ordinary start outcomes against the original world. Native authority
   observes successful starts before domain failures are projected. *)
Inductive cached_node := CachedExisting (key:string) (id:N)
 | CachedSpawn (key:string) (settings:Codec.settings_request) (start:Tasks.start_resolution).
Definition cache_node (caller:option N) (original:world) (node:Selvedge.Features.Domain.graph_node) :=
 match node with
 | Selvedge.Features.Domain.ExistingNode key id=>CachedExisting key id
 | Selvedge.Features.Domain.SpawnNode key profile effort contents settings=>
   CachedSpawn key settings (CommandExecution.resolve_context_start
     profile (Some effort) contents (Some settings) false caller original) end.
Definition cached_allowed (caller:option N) (original:world) (node:cached_node) :=
 match node with CachedExisting _ _=>true
 | CachedSpawn _ settings cached=>Worktree.start_allowed (Some settings) caller original cached end.
Inductive node_plan (original:world) (owner:option N) :=
 | ExistingPlan (key:string) (id:N) (task:task)
     (observed:find_task id original=Some task) (membership:task_in_work owner id original=true)
 | SpawnPlan (key:string) (plan:Worktree.scoped_start original).
Arguments ExistingPlan {original owner}.
Arguments SpawnPlan {original owner}.
Definition node_resolution (original:world) (owner:option N) :=
 CommandResult.result (node_plan original owner).
Definition prepare_node (owner:option N) (caller:option N) (original:world)
 (cached:cached_node) :node_resolution original owner.
Proof.
 destruct cached as [key id|key settings cached].
 - destruct (find_task id original) as [task|] eqn:observed.
   + destruct (task_in_work owner id original) eqn:membership.
     * exact (CommandResult.Accepted (ExistingPlan key id task observed membership)).
     * exact (CommandResult.refuse "task_graph_work_mismatch"
         "Every existing Task in a Work graph must already belong to that Work").
   + exact (CommandResult.refuse "task_not_found" "A referenced graph task does not exist").
 - destruct cached as [cause|start].
   + exact (CommandResult.refuse (Tasks.failure_code (Worktree.creation_entry Worktree.GraphTaskCreation caller) cause)
       (Tasks.failure_message cause)).
   + destruct (Worktree.prepare_scoped Worktree.GraphTaskCreation caller None None start original) as [plan|reply].
     * exact (CommandResult.Accepted (SpawnPlan key plan)).
     * exact (CommandResult.Rejected reply).
Defined.
Definition nodes_resolution (original:world) (owner:option N) :=
 CommandResult.result (list (node_plan original owner)).
Definition prepare_nodes (owner:option N) (caller:option N) (original:world)
 (cached:list cached_node) :nodes_resolution original owner :=
 CommandResult.traverse (prepare_node owner caller original) cached.
(** The cache belongs to one exact declaration and one original world. It
    cannot be swapped for an unrelated list when installing that declaration. *)
Record cached_declaration (caller : option N) (original : world) := CachedDeclaration {
 cached_source : declaration true;
 cached_nodes : list cached_node;
 cached_correspondence : cached_nodes = map (cache_node caller original) (declaration_nodes cached_source)
}.
Arguments CachedDeclaration {caller original}.
Arguments cached_source {caller original}.
Arguments cached_nodes {caller original}.
Definition cache_declaration (caller : option N) (original : world) (source : declaration true) :=
 CachedDeclaration source (map (cache_node caller original) (declaration_nodes source)) eq_refl.
Record checked_cached (caller : option N) (original : world) := CheckedCached {
 checked_cache : cached_declaration caller original;
 checked_authorized : forallb (cached_allowed caller original) (cached_nodes checked_cache) = true;
 checked_admissible : admissible (cached_source checked_cache)
}.
Arguments CheckedCached {caller original}.
Arguments checked_cache {caller original}.
Definition construct_cached {caller original} (cache : cached_declaration caller original)
 (Authorized : forallb (cached_allowed caller original) (cached_nodes cache) = true)
 : option (checked_cached caller original) :=
 match Bool.bool_dec (valid_declaration (cached_source cache)) true with
 | left Admitted => Some (CheckedCached cache Authorized Admitted)
 | right _ => None end.
Definition scope_identity {original} (owner : option (Work.owner_scope original)) :=
 option_map Work.owner_identity owner.
Definition select_owner (owner : option N) (original : world) : option (option (Work.owner_scope original)) :=
 match owner with None => Some None | Some id => option_map (@Some (Work.owner_scope original))
   (Work.select_owner id original) end.
Record births (original : world) := Born {
 born_world : world;
 born_frame : Worktree.birth_frame original born_world;
 born_nodes : list Selvedge.Features.Domain.resolved_node;
 born_effects : list Selvedge.Kernel.State.effect
}.
Arguments Born {original}.
Arguments born_world {original}.
Arguments born_frame {original}.
Arguments born_nodes {original}.
Arguments born_effects {original}.
Definition birth {original : world} (owner : option (Work.owner_scope original))
 (plan : node_plan original (scope_identity owner)) (progress : births original) : births original :=
 let current := born_world progress in
 let previous := born_nodes progress in
 let effects := born_effects progress in
 match plan with
 | ExistingPlan key id _ _ _ => Born current (born_frame progress)
   (previous ++ [Selvedge.Features.Domain.ResolvedNode key id]) effects
 | SpawnPlan key plan =>
   let created := Worktree.consume_scoped_start plan (born_frame progress) owner in
   Born (Worktree.transition_world created) (Worktree.transition_frame created)
     (previous ++ [Selvedge.Features.Domain.ResolvedNode key (Worktree.transition_identity created)])
     (effects ++ Worktree.transition_effects created)
 end.
Definition initial_births (original : world) := Born original Worktree.InitialFrame [] [].
Record graph_plan (original : world) (caller : option N) (owner : option (Work.owner_scope original)) := GraphPlan {
 graph_checked : checked_cached caller original;
 graph_plans : list (node_plan original (scope_identity owner));
 graph_resolved : prepare_nodes (scope_identity owner) caller original
   (cached_nodes (checked_cache graph_checked)) = CommandResult.Accepted graph_plans
}.
Arguments GraphPlan {original caller owner}.
Arguments graph_checked {original caller owner}.
Arguments graph_plans {original caller owner}.
Definition install_change (id : N) {original caller owner} (plan : graph_plan original caller owner) :=
 let progress := fold_left (fun progress node => birth owner node progress)
   (graph_plans plan) (initial_births original) in
 let source := cached_source (checked_cache (graph_checked plan)) in
 let graph := Selvedge.Features.Domain.TaskGraph (scope_identity owner) (declaration_name source)
   (born_nodes progress) (declaration_rules source) [] in
 let installed := store id graph (born_world progress) in
 CommandResult.Change (Observation.graph_json id graph) installed (born_effects progress).
Definition install_resolution (id : N) {caller original}
 (owner : option (Work.owner_scope original)) (checked : checked_cached caller original)
 (resolved : nodes_resolution original (scope_identity owner))
 (Evidence : prepare_nodes (scope_identity owner) caller original
   (cached_nodes (checked_cache checked)) = resolved) : CommandResult.result CommandResult.change :=
 match resolved as result return
   prepare_nodes (scope_identity owner) caller original
     (cached_nodes (checked_cache checked)) = result -> CommandResult.result CommandResult.change with
 | CommandResult.Accepted plans => fun Resolved => CommandResult.Accepted (install_change id (GraphPlan checked plans Resolved))
 | CommandResult.Rejected reason => fun _ => CommandResult.Rejected reason
 end Evidence.
Definition install_cached_result (id : N) {caller original} (owner : option (Work.owner_scope original))
 (checked : checked_cached caller original) :=
 install_resolution id owner checked
   (prepare_nodes (scope_identity owner) caller original (cached_nodes (checked_cache checked))) eq_refl.
Definition graph_capacity (value:world) :=
 Nat.ltb (List.length (entries value)) 32.
Definition declare_result (creating:bool) (id:N) (owner:option N)
 (source : declaration true) (caller:option N) (value:world) :=
 let cached:=cache_declaration caller value source in
 match Bool.bool_dec (forallb (cached_allowed caller value) (cached_nodes cached)) true with
 | left Authorized => match select_owner owner value with
   | Some owner=>
     if negb creating || graph_capacity value then
       match construct_cached cached Authorized with
       | Some checked=>install_cached_result id owner checked
       | None=>CommandResult.refuse "invalid_task_graph" "Task graph keys must be unique, every reference must resolve, and message size must be bounded" end
     else CommandResult.refuse "invalid_task_graph" "At most 32 live Task graphs may be installed"
   | None=>CommandResult.refuse "work_not_found" "The Work does not exist." end
 | right _ => CommandResult.refuse (Tasks.failure_code Tasks.NativeFeatureCreation Tasks.AuthorityExpansion)
     (Tasks.failure_message Tasks.AuthorityExpansion) end.
Definition declare (creating:bool) (id:N) (owner:option N)
 (source : declaration true) (caller:option N) (value:world) :=
 CommandResult.decide value (declare_result creating id owner source caller value).
Definition create_declaration (payload : Selvedge.Generated.Commands.create_task_graph_payload) :=
 @Declaration true (Selvedge.Generated.Commands.create_task_graph_name_admitted payload)
   (Selvedge.Generated.Commands.create_task_graph_nodes_admitted payload)
   (Selvedge.Generated.Commands.create_task_graph_rules_admitted payload).
Definition update_declaration (payload : Selvedge.Generated.Commands.update_task_graph_payload) :=
 @Declaration true (Selvedge.Generated.Commands.update_task_graph_name_admitted payload)
   (Selvedge.Generated.Commands.update_task_graph_nodes_admitted payload)
   (Selvedge.Generated.Commands.update_task_graph_rules_admitted payload).
Definition handle_list_task_graphs (payload:Selvedge.Generated.Commands.list_task_graphs_payload) (caller:option N) (value:world) :json :=
 Selvedge.Kernel.State.success (JObject [("graphs",JArray (map (fun '(id,graph) => Observation.graph_json id graph) (entries value)))]).
Definition handle_read_task_graph (payload:Selvedge.Generated.Commands.read_task_graph_payload) (caller:option N) (value:world) :json :=
 match lookup (Selvedge.Generated.Commands.read_task_graph_graph_id payload) value with Some graph=>Selvedge.Kernel.State.success (Observation.graph_json (Selvedge.Generated.Commands.read_task_graph_graph_id payload) graph) | None=>Selvedge.Kernel.State.failure "task_graph_not_found" "The Task graph does not exist" end.
Definition handle_create_task_graph (payload:Selvedge.Generated.Commands.create_task_graph_payload) (caller:option N) (value:world) :decision :=
 declare true (graph_next (registry value)) (Selvedge.Generated.Commands.create_task_graph_work_id payload) (create_declaration payload) caller value.
Definition handle_update_task_graph (payload:Selvedge.Generated.Commands.update_task_graph_payload) (caller:option N) (value:world) :decision :=
 let id:=Selvedge.Generated.Commands.update_task_graph_graph_id payload in
 match lookup id value with
 | None=>Selvedge.Kernel.State.reject "task_graph_not_found" "The Task graph does not exist" value
 | Some graph=>declare false id (Selvedge.Features.Domain.graph_work graph) (update_declaration payload) caller value
 end.
Definition handle_delete_task_graph (payload:Selvedge.Generated.Commands.delete_task_graph_payload) (caller:option N) (value:world) :decision :=
 let id:=Selvedge.Generated.Commands.delete_task_graph_graph_id payload in
 match lookup id value with
 | None=>Selvedge.Kernel.State.reject "task_graph_not_found" "The Task graph does not exist" value
 | Some _=>Selvedge.Kernel.State.accept JNull (remove id value) []
 end.
Fixpoint expand (message:Selvedge.Features.Domain.graph_message) (output:string) :string := match message with
 | Selvedge.Features.Domain.GraphOutput=>output | Selvedge.Features.Domain.GraphLiteral text=>text | Selvedge.Features.Domain.GraphConcat parts=>fold_right (fun part rest=>String.append (expand part output) rest) "" parts end.
Record delivery := Delivery { delivery_graph:N;delivery_rule:string;delivery_target:N;delivery_text:string }.
Definition plan_rule (source graph:N) (nodes:list Selvedge.Features.Domain.resolved_node)
 (rule:Selvedge.Features.Domain.graph_rule) : list (string -> delivery) :=
 match resolve (Selvedge.Features.Domain.rule_source rule) nodes with
 | Some expected => if N.eqb source expected then fold_right
     (fun action rest => match resolve (Selvedge.Features.Domain.action_target action) nodes with
      | Some target => (fun output => Delivery graph (Selvedge.Features.Domain.rule_key rule)
          target (expand (Selvedge.Features.Domain.action_message action) output)) :: rest
      | None => rest end) [] (Selvedge.Features.Domain.rule_actions rule)
   else []
 | None => [] end.
Definition prepare_deliveries output (routes : list (string -> delivery)) :=
 map (fun route => route output) routes.
Definition pending_rule source graph nodes rule output :=
 prepare_deliveries output (plan_rule source graph nodes rule).
Definition has_delivery_rules graph :=
 match Selvedge.Features.Domain.graph_rules graph with [] => false | _ => true end.
Definition plan_deliveries source value :=
 flat_map (fun '(id,graph) => flat_map (plan_rule source id (Selvedge.Features.Domain.graph_nodes graph))
      (Selvedge.Features.Domain.graph_rules graph)) (entries value).
Definition pending_deliveries source output value :=
 prepare_deliveries output (plan_deliveries source value).
Definition record_receipt (graph:N) (receipt:Selvedge.Features.Domain.graph_receipt) (value:world) := match lookup graph value with None=>value | Some graph_value=>
 let combined:=Selvedge.Features.Domain.graph_receipts graph_value++[receipt] in
 store graph (set Selvedge.Features.Domain.graph_receipts
   (fun _ => skipn (List.length combined-256) combined) graph_value) value end.
Definition send_delivery (source:N) (item:delivery) : DecisionComposition.step := fun value _ =>
 let sent:=Tasks.send (delivery_target item) [TextPart (delivery_text item)] value in
 DecisionComposition.Update
 (record_receipt (delivery_graph item) (Selvedge.Features.Domain.GraphReceipt source (delivery_rule item) (delivery_target item) (decision_reply sent)) (decision_world sent))
 (decision_effects sent).
Definition after_model_output (id:N) (outputs : list string) : DecisionComposition.step := fun value effects =>
 match plan_deliveries id value with
 | [] => DecisionComposition.unchanged value
 | routes => DecisionComposition.each outputs
    (fun output => DecisionComposition.each (prepare_deliveries output routes) (send_delivery id)) value effects
 end.
Theorem after_model_output_without_rules id outputs value effects :
 existsb (fun entry => has_delivery_rules (snd entry)) (entries value) = false ->
 after_model_output id outputs value effects = DecisionComposition.unchanged value.
Proof.
 intro Empty. unfold after_model_output,plan_deliveries.
 assert (NoRoutes : forall rows, existsb (fun entry : N * task_graph => has_delivery_rules (snd entry)) rows = false ->
   flat_map (fun '(graph_id,graph) =>
     flat_map (plan_rule id graph_id (graph_nodes graph)) (graph_rules graph)) rows = []).
 { induction rows as [|[graph_id graph] rest IH]; intros Missing; [reflexivity|].
   cbn [existsb] in Missing. apply Bool.orb_false_iff in Missing as [NoEntry NoRest].
   unfold has_delivery_rules in NoEntry. cbn [snd] in NoEntry.
   cbn [flat_map]. destruct (graph_rules graph); [now apply IH|discriminate]. }
 now rewrite NoRoutes.
Qed.
