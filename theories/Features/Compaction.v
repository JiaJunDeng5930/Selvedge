From Selvedge.Kernel Require Runnable HistoryReferences TaskRegistry WorkspaceUses.
From Selvedge.Kernel Require TaskWake.
From Selvedge.Kernel Require TaskResult TaskScope.
From Selvedge.Programming Require InputRoute.
From Selvedge.Programming Require CommandResult DecisionComposition.
From Stdlib Require Import String List Bool NArith MSetAVL OrdersEx.
From Selvedge.Foundation Require Import Json JsonObjects TextJson.
From Selvedge.Foundation Require Comparison DependencyIndex IndexedRegistry.
From Selvedge.Programming Require Import Schema.
From Selvedge.Programming Require Import Completion.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
From Selvedge.Generated Require Import Commands.
From Selvedge.Kernel Require Import Numbers Domain Codec State Capabilities Compaction CompactionPlan ContextSelection Limits Scheduler Reasoning.
From Selvedge.Kernel Require Import TicketedRequest.
From Selvedge.Features Require Import Domain State CompactionTypes CompactionCodec CompactionRequest.
From Selvedge.Features Require CompactionDeadlines.
Module R := CompactionRequest.
Import ListNotations.
Open Scope string_scope.
Open Scope N_scope.

Definition registry (value : Selvedge.Kernel.State.world) := Selvedge.Features.Domain.feature_compaction (Selvedge.Kernel.State.world_features value).
Definition store (replacement : Selvedge.Features.CompactionTypes.state) (value : Selvedge.Kernel.State.world) :=
 Selvedge.Kernel.State.with_features (Selvedge.Features.State.with_compaction replacement (Selvedge.Kernel.State.world_features value)) value.
Definition find_entry := maintenance_at.
Definition current_entry (id : N) (value : Selvedge.Features.CompactionTypes.state) := match find_entry id value with Some entry => entry | None => empty_entry end.
Definition with_entry (id : N) (entry : entry) (value : Selvedge.Features.CompactionTypes.state) :=
 Receiver.install (Receiver.path (R.compaction_entries id value)) entry value.
Definition acknowledged (value : Selvedge.Kernel.State.world) (effects : list Selvedge.Kernel.State.effect) :=
 Selvedge.Kernel.State.accept JNull value effects.
Definition commit_change (id : N) (entry : entry) (value : Selvedge.Kernel.State.world) (effects : list Selvedge.Features.CompactionTypes.effect) :=
 CommandResult.Change JNull
   (store (with_entry id entry (registry value)) value) (map Selvedge.Kernel.State.MaintainContext effects).
Definition commit (id : N) (entry : entry) (value : Selvedge.Kernel.State.world) (effects : list Selvedge.Features.CompactionTypes.effect) :=
 CommandResult.accept (commit_change id entry value effects).
Definition configured_target (task : task) (value : Selvedge.Features.CompactionTypes.state) :=
 find (fun target => String.eqb (target_key target) (profile_key (task_current_profile task)))
  (policy_targets (maintenance_policy value)).
Definition enabled_target (task : task) (value : Selvedge.Features.CompactionTypes.state) :=
 if policy_enabled (maintenance_policy value) then configured_target task value else None.
Definition running (task : task) := match task_lifecycle task with Running _ _ => true | _ => false end.
Definition alive (task : task) := match task_lifecycle task with Archived _ => false | _ => true end.
Definition idle (task : task) := match task_activity task, task_operations task with Idle, [] => true | _, _ => false end.
Definition capture_task := R.capture_task.
Definition same_description := R.same_description.
Definition same_history (before after : list message) :=
 JsonObjects.equivalent (JArray (ContextSelection.history_json 0 before)) (JArray (ContextSelection.history_json 0 after)).
Definition same_input (input : capture) (task : task) (value : Selvedge.Kernel.State.world) :=
 same_description input task value && same_history (captured_history input) (task_history task).
Definition relevant (input : capture) (task : task) (value : Selvedge.Kernel.State.world) :=
 alive task && same_description input task value && ContextSelection.history_extends (captured_history input) (task_history task).
Definition useful (history : list message) := N.of_nat (List.length (filter (fun message => match message with
 | ContextReplacement _ | ReasoningRecord _ _ _ | FailureMessage _ => false | _ => true end) history)).
Definition job_pending (value : job) := match value with NoJob => false | _ => true end.
Definition job_ticket (value : job) := match value with
 | Preparing (RequestEnvelope.Envelope ticket _) | Compacting (RequestEnvelope.Envelope ticket _) | Validating (RequestEnvelope.Envelope ticket _) => Some ticket | _ => None end.
Definition measurement_ticket (value : measurement) := match value with Measuring (RequestEnvelope.Envelope ticket _) => Some ticket | _ => None end.
Definition cancellations (id : N) (entry : entry) :=
 ((match measurement_ticket (entry_measurement entry) with Some ticket => [Cancel id ticket] | None => [] end) ++
 (match job_ticket (entry_job entry) with Some ticket => [Cancel id ticket] | None => [] end))%list.
Definition context_cancellations (id : N) (task : task) :=
 match maintenance_context_ticket (task_activity task) with
 | Some ticket => [Cancel id ticket] | None => [] end.
Definition pending_cancellations (value : Selvedge.Kernel.State.world) :=
 flat_map (fun pair => let '(id,entry) := pair in
  (cancellations id entry ++ match Selvedge.Kernel.State.find_task id value with
   | Some task => context_cancellations id task | None => [] end)%list)
  (maintenance_rows (registry value)).
Definition must_wait (policy : policy) (tokens : N) (budget : token_budget) :=
 (policy_enabled policy && (window_tokens budget * policy_blocking policy <=? tokens * 100)) ||
 negb (tokens + reserve_tokens budget <=? window_tokens budget).
Definition selected_reason (policy : policy) (tokens : N) (budget : token_budget) :=
 if must_wait policy tokens budget then Some Blocking
 else if policy_enabled policy && (window_tokens budget * policy_background policy <=? tokens * 100) then Some Background else None.
Definition fresh (observation : measurement) (task : task) (value : Selvedge.Kernel.State.world) := match observation with
 | Measured input _ _ _ | Oversized input _ _ | MeasurementFailed input => same_input input task value | _ => false end.
Definition with_measurement (measurement : measurement) (value : entry) := set entry_measurement (fun _ => measurement) value.
Definition with_job (job : job) (value : entry) := set entry_job (fun _ => job) value.
Definition failed (id : N) (task : task) (entry : entry) (reason : string) (value : Selvedge.Kernel.State.world) :=
 let task := with_activity (match task_activity task with ReadyForModel => Idle | phase => phase end)
  (append_history [FailureMessage ("Context compaction: " ++ reason)] task) in
 let entry := set entry_attempted (fun _ => useful (task_history task))
  (set entry_cache (fun _ => None) (with_job NoJob (with_measurement (MeasurementFailed (capture_task task value)) entry))) in
 commit id entry (Selvedge.Kernel.State.put_task id task value) [].
Definition with_observation (input : option capture) (value : entry) := set entry_observation (fun _ => input) value.
Definition resume_activity (resume_model : bool) := if resume_model then ReadyForModel else Idle.
Definition retain_context_wait (id : N) (task : task) (purpose : option reason) (entry : entry)
 (value : Selvedge.Kernel.State.world) :=
 (* A quiet external call can leave an active task idle without publishing
    its result. Retain a requested compaction until that prefix closes;
    resume recaptures the result or announcement before asking for a summary. *)
 let waiting := if TicketedRequest.Scoped.resources_available task value then
   match purpose with Some purpose => Resuming (capture_task task value) purpose | None => NoJob end
   else WaitingForResource purpose in
 commit id (with_observation None (with_measurement Unmeasured (with_job waiting entry))) value [].
Definition wait_for_context_selected {value} (target : TaskScope.task_reference value)
 (purpose : option reason) (entry : entry) :=
 match R.maintenance_context_selected target purpose entry with
 | Some request => R.maintenance_observe request
 | None => retain_context_wait (TaskScope.owner target) (TaskScope.selected target) purpose entry value end.
Definition wait_for_context (id : N) (purpose : option reason) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 match TaskScope.select id value with
 | Some target => wait_for_context_selected target purpose entry
 | None => Selvedge.Kernel.State.ignored value end.
Definition run_request_selected {value} (target : TaskScope.task_reference value)
 (request : R.maintenance_action) :=
 match R.maintenance_selected (TaskScope.owner target)
   request value (TaskScope.selected target) (TaskScope.observed target) with
 | Some admitted => R.maintenance_issue admitted
 | None => let '(purpose,entry) := R.maintenance_waiting_entry request in
   wait_for_context_selected target purpose entry end.
Definition run_request (id : N) (request : R.maintenance_action) (value : Selvedge.Kernel.State.world) :=
 match TaskScope.select id value with
 | Some target => run_request_selected target request
 | None => Selvedge.Kernel.State.ignored value end.
Definition resume (job : job) := match job with
 | NoJob => NoJob
 | WaitingForResource purpose => WaitingForResource purpose
 | Resuming input purpose | Preparing (RequestEnvelope.Envelope _ (InspectInput input purpose _))
 | Compacting (RequestEnvelope.Envelope _ (CompactInput input purpose _ _)) | Validating (RequestEnvelope.Envelope _ (InspectInput input (Candidate purpose _ _) _)) => Resuming input purpose end.
Definition recover_entry (entry : entry) := with_observation None
 (with_measurement Unmeasured (with_job (resume (entry_job entry)) entry)).
Definition clear_entry (task : task) (entry : entry) :=
 set entry_attempted (fun _ => useful (task_history task))
  (set entry_cache (fun _ => None) (with_measurement Unmeasured (with_job NoJob entry))).
Definition cancel (id : N) (task : task) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 commit id (clear_entry task entry) value (cancellations id entry).
Definition begin_scope (id : N) (input : capture) (purpose : option reason) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 run_request id (R.ScopeRequest input purpose entry) value.
Definition dispatch_compact (id : N) (task : task) (input : capture) (purpose : reason)
 (progress : compaction_state) (scope : string) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 let ticket := world_next_ticket value in
 let limit := Limits.frame_bytes / 4 in
 let available := limit - Selvedge.Features.CompactionCodec.compact_metadata_bytes id ticket input scope in
 match Selvedge.Kernel.CompactionPlan.fit_transport progress available with
 | Some fitted =>
   if Selvedge.Kernel.CompactionPlan.has_transport_work fitted &&
     (N.of_nat (String.length (TextJson.render_json (Selvedge.Features.CompactionCodec.compact_json id ticket input fitted scope))) <=? limit)
   then run_request id (R.CompactRequest (CompactInput input purpose fitted scope) entry) value
   else failed id task entry "The configured compaction request exceeds the transport budget" value
 | None => failed id task entry "Compaction history is not valid UTF-8" value end.
Definition start (id : N) (task : task) (input : capture) (purpose : reason) (target : target)
 (scope : string) (tokens : N) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 let messages := HistoryReferences.model_history value id (captured_history input) in
 let progress := Selvedge.Kernel.CompactionPlan.start (captured_history input)
   (JArray (ContextSelection.target_messages messages scope))
   (JArray (ContextSelection.target_messages messages ""))
   (profile_provider (captured_profile input)) (target_method target) tokens
   (window_tokens (target_budget target)) (reserve_tokens (target_budget target)) in
 dispatch_compact id task input purpose progress scope entry value.
Definition force_portable (id : N) (task : task) (scope : string) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 match configured_target task (registry value) with
 | None => failed id task entry "The selected profile does not support compaction" value
 | Some target =>
   let input := capture_task task value in
   let entry := with_measurement (Oversized input scope (target_budget target)) entry in
   match entry_job entry with
   | Compacting _ => commit id entry value []
   | _ => if ContextSelection.closed_prefix (task_history task) then
       start id task input Blocking (set target_method (fun _ => Summary) target) scope (window_tokens (target_budget target)) entry value
     else commit id (with_job (Resuming input Blocking) entry) value [] end end.
(* A native candidate can be rebuilt once in portable form. Rebuilding an
   already portable candidate repeats the same source, including retained
   images and task context, without making the rejected input smaller. *)
Definition oversized_candidate (id : N) (task : task) (scope : string)
 (candidate : option artifact) (entry : entry) (message : string) (value : Selvedge.Kernel.State.world) :=
 match candidate with
 | Some (PortableArtifact _ _) => failed id task entry message value
 | _ => force_portable id task scope entry value end.
Definition measured_call (id : N) (task : task) (input : capture) (scope : string) (purpose : R.inspection_purpose)
 (entry : entry) (value : Selvedge.Kernel.State.world) :=
 let request:=R.MeasureRequest input purpose scope entry in
 if N.of_nat (String.length (TextJson.render_json (R.preview_json id (world_next_ticket value) request value))) <=? Limits.frame_bytes / 4
 then run_request id request value
 else oversized_candidate id task scope (R.purpose_candidate purpose) entry
   "The portable summary and retained context exceed the validation transport budget; original history retained" value.
Definition begin_validation (id : N) (task : task) (input : capture) (purpose : reason) (candidate : artifact)
 (entry : entry) (value : Selvedge.Kernel.State.world) :=
 if relevant input task value then
 let preview := ContextSelection.adopt (captured_history input) candidate (task_history task) in
 run_request id (R.ValidationScopeRequest input purpose candidate preview entry) value
 else commit id (with_job NoJob entry) value [].
Definition finish_measure (id : N) (task : task) (input : capture) (scope : string) (tokens : N) (budget : token_budget)
 (entry : entry) (value : Selvedge.Kernel.State.world) :=
 let current := same_input input task value in
 let entry := with_measurement (if current then Measured input scope tokens budget else Unmeasured) entry in
 if current && negb (job_pending (entry_job entry)) && ContextSelection.closed_prefix (task_history task) then
 match selected_reason (maintenance_policy (registry value)) tokens budget, configured_target task (registry value) with
 | Some purpose, Some target => if (entry_attempted entry <? useful (task_history task)) ||
     must_wait (maintenance_policy (registry value)) tokens budget
   then start id task input purpose target scope tokens entry value else commit id entry value []
 | _, _ => commit id entry value [] end else commit id entry value [].
Definition finish_validation (id : N) (task : task) (input : capture) (purpose : reason) (candidate : artifact)
 (preview : list message) (scope : string) (tokens : N) (budget : token_budget) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 if relevant input task value && ContextSelection.consumes candidate scope then
 let current := task_history task in
 let appended := ContextSelection.adoption_messages (captured_history input) candidate current in
 if same_history preview (ContextSelection.append_adoption current appended) then
 if (tokens + reserve_tokens budget <=? window_tokens budget) &&
    negb (match candidate with NativeArtifact _ _ _ _ =>
     policy_enabled (maintenance_policy (registry value)) &&
       (window_tokens budget * policy_blocking (maintenance_policy (registry value)) <=? tokens * 100)
     | _ => false end) then
 let task := append_history appended task in
 let entry := set entry_maintained (N.max (useful (captured_history input)))
   (set entry_attempted (N.max (useful (captured_history input)))
   (with_job NoJob (with_measurement (Measured (capture_task task value) scope tokens budget) entry))) in
 commit id entry (Selvedge.Kernel.State.put_task id task value) []
 else oversized_candidate id task scope (Some candidate) entry
   "The portable summary and retained context exceed the configured model window; original history retained" value
 else begin_validation id task input purpose candidate entry value
 else commit id (with_job NoJob entry) value [].

Definition restart (id : N) (task : task) (purpose : reason) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 begin_scope id (capture_task task value) (Some purpose) (with_job NoJob entry) value.
(** Scope discovery and token counting are one protocol shared by ordinary
    measurement, preparation and candidate validation. A changed scope always
    requests a new count before a token observation can be consumed. *)
Definition inspected_outcome (stage : inspection_stage) (outcome : inspection) :=
 match outcome, stage with
 | InspectionFailed message, _ => InspectionFailed message
 | ScopeObserved scope, InspectScope => ScopeObserved scope
 | ScopeObserved scope, InspectCount expected =>
   if String.eqb expected scope then InspectionFailed "The input meter returned a scope without a token measurement"
   else ScopeObserved scope
 | InputMeasured scope tokens budget, InspectCount expected =>
   if String.eqb expected scope then InputMeasured scope tokens budget else ScopeObserved scope
 | InputMeasured _ _ _, InspectScope => InspectionFailed "The scope observation returned an unexpected token measurement" end.
Definition validation_input (id : N) (task : task) (input : capture) (purpose : reason) (candidate : artifact)
 (preview : list message) (scope : string) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 if ContextSelection.consumes candidate scope then
 measured_call id task input scope (R.ValidateCandidate (Candidate purpose candidate preview)) entry value
 else restart id task purpose entry value.
Definition inspected (id : N) (task : task) (input : capture) (purpose : R.inspection_purpose)
 (stage : inspection_stage) (outcome : inspection) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 if match purpose with R.MeterOnly => true | _ => relevant input task value end then
 match inspected_outcome stage outcome with
 | InspectionFailed message => failed id task entry message value
 | ScopeObserved scope => match purpose with
   | R.ValidateCandidate (Candidate purpose candidate preview) => validation_input id task input purpose candidate preview scope entry value
   | _ => measured_call id task input scope purpose entry value end
 | InputMeasured scope tokens budget => match purpose with
   | R.MeterOnly => finish_measure id task input scope tokens budget entry value
   | R.PrepareFor reason => match configured_target task (registry value) with
     | None => failed id task entry "The selected profile does not support compaction" value
     | Some target => start id task input reason target scope tokens
       (with_measurement (if same_input input task value then Measured input scope tokens budget else Unmeasured) entry) value end
   | R.ValidateCandidate (Candidate purpose candidate preview) =>
     finish_validation id task input purpose candidate preview scope tokens budget entry value end
 end else commit id (with_job NoJob entry) value [].
Definition completion_path id value := Receiver.field world_features
 (Receiver.path (R.compaction_slot id (world_features value))).
Definition stopped_completion id task previous value :=
 if alive task then Some (commit id (recover_entry previous) value (cancellations id previous)) else None.
Definition receive_inspection {phase continuation} (get : entry -> phase) `{setter : SetterWf entry phase get}
 (pending : RequestEnvelope.t (inspection_input continuation) -> phase)
 `{view : Constructor.Case (RequestEnvelope.t (inspection_input continuation)) phase pending}
 (finish : Completion.Row.amendment entry pending) (purpose : continuation -> R.inspection_purpose)
 (id ticket : N) (task : task) (outcome : inspection) (value : Selvedge.Kernel.State.world) :=
 match Completion.Row.consume (completion_path id value) get pending Completion.Ticket ticket
   (fun _ _ => Some finish) value with
 | Some received =>
   let input:=RequestEnvelope.input (Completion.Row.request received) in
   if running task then Some (inspected id task (inspection_capture input) (purpose (inspection_continuation input))
     (inspection_step input) outcome (Completion.Row.updated received) (Completion.Row.after received))
   else stopped_completion id task (Completion.Row.previous received) (Completion.Row.after received)
 | None => None end.
Definition measurement_finished : Completion.Row.amendment entry Measuring :=
 Completion.Row.Amend [] (Completion.done Unmeasured).
Definition job_finished {input} (pending : input -> job) `{view : Constructor.Case input job pending}
 `{closed : @Completion.Retired input job pending view NoJob} : Completion.Row.amendment entry pending :=
 Completion.Row.Amend [] (Completion.done NoJob).
Definition preparation_finished : Completion.Row.amendment entry Preparing := job_finished Preparing.
Definition validation_finished : Completion.Row.amendment entry Validating := job_finished Validating.
Definition compaction_finished : Completion.Row.amendment entry Compacting := job_finished Compacting.
Definition measurement_result (id ticket : N) (task : task) (outcome : inspection)
 (value : Selvedge.Kernel.State.world) : option Selvedge.Kernel.State.decision :=
 match entry_job (current_entry id (registry value)) with
 | Validating _ => receive_inspection entry_job Validating validation_finished R.ValidateCandidate id ticket task outcome value
 | Preparing _ => receive_inspection entry_job Preparing preparation_finished R.PrepareFor id ticket task outcome value
 | _ => receive_inspection entry_measurement Measuring measurement_finished (fun _ => R.MeterOnly) id ticket task outcome value end.
Definition compacted_result (id : N) (task : task) (request : compaction_input)
 (result : json) (error : bool) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 let '(CompactInput input purpose progress scope):=request in
 if relevant input task value then
 if error then failed id task entry (match string_field "message" result with Some message => message
   | None => "The failed compaction outcome requires a message" end) value
 else if bool_default "scope_changed" result false then restart id task purpose entry value
 else match Selvedge.Kernel.CompactionPlan.receive progress result with
 | Selvedge.Kernel.CompactionPlan.Failed message => failed id task entry message value
 | Selvedge.Kernel.CompactionPlan.Compacted candidate => begin_validation id task input purpose candidate entry value
 | Selvedge.Kernel.CompactionPlan.Next progress => dispatch_compact id task input purpose progress scope entry value end
 else commit id (with_job NoJob entry) value [].
Definition compact_result (id ticket : N) (task : task) (result : json) (error : bool)
 (value : Selvedge.Kernel.State.world) : option Selvedge.Kernel.State.decision :=
 match Completion.Row.consume (completion_path id value) entry_job Compacting Completion.Ticket ticket
   (fun _ _ => Some compaction_finished) value with
 | Some received =>
   if running task then Some (compacted_result id task (RequestEnvelope.input (Completion.Row.request received))
     result error (Completion.Row.updated received) (Completion.Row.after received))
   else stopped_completion id task (Completion.Row.previous received) (Completion.Row.after received)
 | None => None end.
Definition with_now (now : N) (value : Selvedge.Features.CompactionTypes.state) := set maintenance_now (N.max now) value.
Definition activity_result (id source now : N) (task : task) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 let state := registry value in
 let target := configured_target task state in
 (* An unconfigured model cannot create or extend a cache lease. A cache
    retained from an earlier configuration can still be cleared by its owner. *)
 match target, entry_cache entry with
 | None, None => None
 | _, _ =>
   if source <=? N.of_nat (task_history_length task) then
    let cache := match target with
    | Some target => if N.eqb (target_cache_ttl target) 0 then None
      else Some (CacheObservation (now + target_cache_ttl target)
        (firstn (N.to_nat source) (task_history task)))
    | None => None end in
    let entry := set entry_cache (fun _ => cache) entry in
    Some (commit id entry (store (with_now now state) value) [])
   else None
 end.
Definition resolve_task_completion (id : N) (completion : completion) (value : Selvedge.Kernel.State.world) :=
 match Selvedge.Kernel.State.find_task id value with
 | None => None
 | Some task => let entry := current_entry id (registry value) in
   match completion with
   | Activity _ source now => activity_result id source now task entry value
   | MeasuredInput _ ticket outcome => measurement_result id ticket task outcome value
   | Completed _ ticket result error => compact_result id ticket task result error value
   | _ => None end
 end.
(* Summary-context reads are not inference demand. Restart retires their
   exact receiver before the ordinary task recovery rule resumes inference. *)
Definition context_retirement (task : task) :=
 match task_activity task with
 | ObservingContext _ _ (ForMaintenance _ resume_model) =>
   Some (with_activity (if resume_model then WantsModel else Idle) task)
 | _ => None end.
Definition retire_context_tasks (value : Selvedge.Kernel.State.world) :=
 Selvedge.Kernel.State.edit_active_tasks (fun _ => context_retirement) value.
Definition retire_affected_entry (affected : task -> bool) (id : N)
 : DecisionComposition.step := fun value _ =>
 match Selvedge.Kernel.State.find_task id value with
 | Some task => if affected task then
   let entry := current_entry id (registry value) in
   let next := match context_retirement task with
     | Some replacement => Selvedge.Kernel.State.put_task id replacement value
     | None => value end in
   DecisionComposition.Update
     (store (with_entry id (recover_entry entry) (registry next)) next)
     (map Selvedge.Kernel.State.MaintainContext (cancellations id entry ++ context_cancellations id task))
   else DecisionComposition.unchanged value
 | None => DecisionComposition.unchanged value end.
Definition retire_affected affected (value : Selvedge.Kernel.State.world) :=
 DecisionComposition.run
   (DecisionComposition.each (map fst (maintenance_rows (registry value)))
     (retire_affected_entry affected)) (acknowledged value []).
Definition catalog_changed (before : Selvedge.Kernel.State.world) environment :=
 retire_affected
   (fun task => negb (Comparison.list String.eqb
     (Capabilities.callable task (world_environment before)) (Capabilities.callable task environment)))
   (with_environment environment before).
Definition effective_policy (task : task) (current : policy) :=
 let selected := find (fun target => String.eqb (target_key target) (profile_key (task_current_profile task)))
   (policy_targets current) in
 JObject [("target",match selected with Some target => target_json target | None => JNull end);
   ("automatic", if policy_enabled current then
     JArray [number (policy_background current);number (policy_blocking current);number (policy_idle_lead current)]
     else JNull)].
Definition configure_policy (replacement : policy) (now : N) (before : Selvedge.Kernel.State.world) :=
 let old := registry before in
 let prior := maintenance_policy old in
 if Json.equal (policy_json prior) (policy_json replacement) then (false,false,acknowledged before [])
 else
   let next := store (MaintenanceState replacement (maintenance_entries old)
     (N.max now (maintenance_now old)) (maintenance_timer old)) before in
   (true,true,retire_affected
     (fun task => negb (Json.equal (effective_policy task prior) (effective_policy task replacement))) next).
Definition policy_input :=
 InputRoute.object "configure_compaction_policy" [Schema.Field "policy" KJson;Schema.Field "now" KNatural]
   (fun fields => option_map
     (fun selected => configure_policy selected (Schema.head (Schema.tail fields)))
     (decode_policy (Schema.head fields))).
Theorem equal_policy_adds_no_clock_or_cancellation replacement now before :
 Json.equal (policy_json (maintenance_policy (registry before))) (policy_json replacement) = true ->
 configure_policy replacement now before = (false,false,acknowledged before []).
Proof. intro Same. unfold configure_policy. now rewrite Same. Qed.
Definition resolve (completion : completion) (value : Selvedge.Kernel.State.world) : option Selvedge.Kernel.State.decision :=
 match completion with
 | Configure policy now =>
   let before := registry value in
   Some (acknowledged (store (MaintenanceState policy (Entries.map recover_entry
       (maintenance_entries before)) (N.max now (maintenance_now before)) 0) (retire_context_tasks value))
     (map Selvedge.Kernel.State.MaintainContext (pending_cancellations value)))
 | Clock now => Some (acknowledged (store (set maintenance_timer (fun _ => 0) (with_now now (registry value))) value) [])
 | Activity id _ _ | MeasuredInput id _ _ | Completed id _ _ _ => resolve_task_completion id completion value end.

Definition validating (job : job) := match job with
 | WaitingForResource _ | Preparing _ | Validating _ | Resuming _ Manual | Compacting (RequestEnvelope.Envelope _ (CompactInput _ Manual _ _)) => true
 | _ => false end.
Definition pending_measurement (measurement : measurement) := match measurement with Measuring _ => true | _ => false end.
Definition blocked (task : task) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 validating (entry_job entry) || match enabled_target task (registry value) with
 | None => false
 | Some _ => (match entry_measurement entry with MeasurementFailed _ => true | _ => false end) ||
   pending_measurement (entry_measurement entry) || negb (fresh (entry_measurement entry) task value) ||
   match entry_measurement entry with
   | Oversized _ _ _ => true
   | Measured _ _ tokens budget => must_wait (maintenance_policy (registry value)) tokens budget && job_pending (entry_job entry)
   | _ => false end end.
Definition can_schedule_task (id : N) (value : Selvedge.Kernel.State.world) := match Selvedge.Kernel.State.find_task id value with
 | None => false
 | Some task => match task_lifecycle task with
   | Running ReadyForModel operations =>
     (* Ready operations precede the model step. A live asynchronous operation
        alone does not make a changed model input exempt from measurement. *)
     match Runnable.ready_operation operations with
     | Some _ => true
     | None => negb (blocked task (current_entry id (registry value)) value)
     end
   | _ => true end end.
Definition idle_due (task : task) (entry : entry) (state : Selvedge.Features.CompactionTypes.state) :=
 policy_enabled (maintenance_policy state) && idle task && alive task && negb (job_pending (entry_job entry)) &&
 (entry_maintained entry <? useful (task_history task)) && (entry_attempted entry <? useful (task_history task)) &&
 ContextSelection.closed_prefix (task_history task) &&
 match entry_cache entry with
 | Some cache =>
   (cache_deadline cache - policy_idle_lead (maintenance_policy state) <=? maintenance_now state) &&
   ContextSelection.history_extends (cache_history cache) (task_history task)
 | None => false end.
Definition synchronized_entry (task : task) (entry : entry) :=
 let revision := useful (task_history task) in
 if entry_useful entry <? revision then
 set entry_useful (fun _ => revision) entry
 else entry.
Definition resource_wait_purpose (value : job) := match value with
 | WaitingForResource purpose => purpose
 | Resuming _ purpose | Preparing (RequestEnvelope.Envelope _ (InspectInput _ purpose _)) | Compacting (RequestEnvelope.Envelope _ (CompactInput _ purpose _ _)) | Validating (RequestEnvelope.Envelope _ (InspectInput _ (Candidate purpose _ _) _)) => Some purpose
 | NoJob => None end.
Definition wait_for_resource (id : N) (task : task) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 let '(purpose,next) := match task_activity task with
   | ObservingContext _ _ (ForMaintenance purpose resume_model) =>
     (purpose, with_activity (resume_activity resume_model) task)
   | _ => (resource_wait_purpose (entry_job entry), task) end in
 commit id (with_observation None (with_measurement Unmeasured
   (with_job (WaitingForResource purpose) entry)))
  (Selvedge.Kernel.State.put_task id next value)
  ((cancellations id entry ++ context_cancellations id task)%list).
Definition synchronize (id : N) (task : task) (value : Selvedge.Kernel.State.world) : option Selvedge.Kernel.State.decision :=
 let state := registry value in
 let previous := find_entry id state in
 let prior := match previous with Some entry => entry | None => empty_entry end in
 let entry := synchronized_entry task prior in
 let save_revision := if N.eqb (entry_useful entry) (entry_useful prior)
   then None else Some (commit id entry value []) in
 if negb (alive task) then match previous with Some _ => Some (cancel id task entry value) | None => None end
 else if negb (TicketedRequest.Scoped.resources_available task value) then
   match previous, enabled_target task state with
   | None, None => None
   | _, _ => Some (wait_for_resource id task entry value) end
 else if running task then
 (* Model input is measured after the admitted workspace observation. Holding
    WantsModel here would prevent the observation that makes the count current. *)
 match task_activity task with WantsModel | ObservingContext _ _ _ => None | _ =>
 match entry_job entry with
 | WaitingForResource purpose => Some (begin_scope id (capture_task task value) purpose (with_job NoJob entry) value)
 | Resuming input purpose =>
   if relevant input task value then
    if ContextSelection.closed_prefix (task_history task)
    then Some (restart id task purpose entry value) else None
   else Some (cancel id task entry value)
 | _ => match enabled_target task state with
   | None => match previous with Some _ => save_revision | None => None end
   | Some _ => if validating (entry_job entry) || pending_measurement (entry_measurement entry)
     then save_revision
     else if idle_due task entry state then Some (begin_scope id (capture_task task value) (Some IdleMaintenance) entry value)
     else if fresh (entry_measurement entry) task value then save_revision
     else Some (begin_scope id (capture_task task value) None entry value) end end end
 else None.
Definition cancelled_task (id : N) (effects : list Selvedge.Kernel.State.effect) :=
 existsb (fun effect => match effect with Selvedge.Kernel.State.CancelTask owner => N.eqb owner id | _ => false end) effects.
Definition cancelled_ticket (id ticket : N) (effects : list Selvedge.Kernel.State.effect) :=
 existsb (fun effect => match effect with
 | Selvedge.Kernel.State.CancelTicket owner expected => N.eqb owner id && N.eqb ticket expected
 | _ => false end) effects.
Definition suspended_context_task (purpose : option reason) (resume_model : bool) (task : task) :=
 let task := match purpose with Some Manual => append_history
   [FailureMessage "Context summary was not sent because the task is frozen or stopped; original history retained"] task
   | _ => task end in
 TaskWake.promote (with_activity (if resume_model then WantsModel else Idle) task).
Definition finish_context (id : N) (purpose : option reason) (resume_model : bool)
 (task : task) (entry : entry) (value : Selvedge.Kernel.State.world) :=
 match task_activity task, task_lifecycle task with
 | ReadyForModel, Running _ _ =>
   let task := with_activity (resume_activity resume_model) task in
   let value := Selvedge.Kernel.State.put_task id task value in
   let input := capture_task task value in
   let entry := with_observation (Some input) (with_measurement Unmeasured (with_job NoJob entry)) in
   DecisionComposition.from_decision (begin_scope id input purpose entry
     (Selvedge.Kernel.State.decision_world (commit id entry value [])))
 | ObservingContext _ _ _, _ => DecisionComposition.unchanged value
 | WantsModel, Frozen _ _ | WantsModel, Stopped _ _ =>
   let task := suspended_context_task purpose resume_model task in
   DecisionComposition.from_decision (cancel id task entry (Selvedge.Kernel.State.put_task id task value))
 | WantsModel, Running _ _ =>
   if TicketedRequest.Scoped.resources_available task value then
     DecisionComposition.from_decision (cancel id task entry value)
   else
     let task := with_activity (resume_activity resume_model) task in
     DecisionComposition.from_decision (wait_for_context id purpose entry (Selvedge.Kernel.State.put_task id task value))
 | _, _ => DecisionComposition.from_decision (cancel id task entry value) end.

Definition clear_existing_entry id task value :=
 match find_entry id (registry value) with
 | Some entry => DecisionComposition.from_decision (commit id (clear_entry task entry) value [])
 | None => DecisionComposition.unchanged value end.

Definition observe_transition (before : Selvedge.Kernel.State.world)
 (completed : option (N * N)) (id : N) : DecisionComposition.step := fun value effects =>
 let completed_ticket ticket := match completed with
   | Some (owner, received) => N.eqb id owner && N.eqb ticket received
   | None => false end in
 match Selvedge.Kernel.State.find_task id before, Selvedge.Kernel.State.find_task id value with
 | Some previous, Some task =>
   if cancelled_task id (effects) then
     clear_existing_entry id task value
   else match task_activity previous with
   | ObservingContext ticket _ (ForMaintenance purpose resume_model) =>
     if cancelled_ticket id ticket effects then
       clear_existing_entry id task value
     else if completed_ticket ticket then finish_context id purpose resume_model task (current_entry id (registry value)) value
     else DecisionComposition.unchanged value
   | ObservingContext ticket _ ForInference =>
     if completed_ticket ticket then
       match configured_target task (registry value), task_activity task, task_lifecycle task with
       | Some _, ReadyForModel, Running _ _ =>
         let entry := current_entry id (registry value) in
         DecisionComposition.from_decision (commit id (with_observation (Some (capture_task task value)) entry) value [])
       | _, _, _ => DecisionComposition.unchanged value end
     else DecisionComposition.unchanged value
   | _ => DecisionComposition.unchanged value end
 | _, _ => DecisionComposition.unchanged value end.
Definition synchronize_task (id : N) : DecisionComposition.step := fun value _ =>
 match Selvedge.Kernel.State.find_task id value with
 | Some current => match synchronize id current value with
   | Some next => DecisionComposition.from_decision next | None => DecisionComposition.unchanged value end
 | None => DecisionComposition.unchanged value end.

Definition cache_cutoff (state : Selvedge.Features.CompactionTypes.state) :=
 maintenance_now state + policy_idle_lead (maintenance_policy state).
Definition arm_clock : DecisionComposition.step := fun value _ =>
 let state := registry value in
 if policy_enabled (maintenance_policy state) then
 let available id := match Selvedge.Kernel.State.find_task id value with
   | Some task => match maintenance_context_ticket (task_activity task) with Some _ => false | None => true end
   | None => true end in
 match CompactionDeadlines.next (cache_cutoff state) available (maintenance_entries state) with
 | Some expires =>
   let deadline := expires - policy_idle_lead (maintenance_policy state) in
   if N.eqb deadline (maintenance_timer state) then DecisionComposition.unchanged value
   else DecisionComposition.Update (store (set maintenance_timer (fun _ => deadline) state) value)
     [Selvedge.Kernel.State.MaintainContext (ArmClock deadline)]
 | None => DecisionComposition.unchanged value
 end else DecisionComposition.unchanged value.
Module Owners := MSetAVL.Make N_as_OT.
Definition ordered_owners (identities : list N) :=
 Owners.elements (fold_left (fun seen id => Owners.add id seen) identities Owners.empty).
Definition changed_entries before after :=
 match maintenance_changes before after with
 | Some changes => map (IndexedRegistry.difference_id entry) changes
 | None => map fst (maintenance_rows after)
 end.
Definition worktree_rows : list Selvedge.Features.Domain.worktree -> Entries.t Selvedge.Features.Domain.worktree :=
 reuse_observation (fun trees => fold_left (fun rows tree =>
   Entries.add (IndexedRegistry.key (Selvedge.Features.Domain.worktree_task tree)) tree rows)
   trees (Entries.empty _)).
Definition changed_resources (before after : Selvedge.Kernel.State.world) :=
 let previous := feature_worktrees (world_features before) in
 let current := feature_worktrees (world_features after) in
 if shared_value previous current then [] else
 match IndexedRegistry.diff_trie shared_value shared_value
   (worktree_rows previous) (worktree_rows current) 0 1 [] with
 | Some changes => map (IndexedRegistry.difference_id _) changes
 | None => map worktree_task (previous ++ current)%list
 end.
Definition due_owners before after :=
 if policy_enabled (maintenance_policy after) then
 let lower := if policy_enabled (maintenance_policy before) then Some (cache_cutoff before) else None in
 match lower with
 | Some cutoff => if cutoff <? cache_cutoff after
   then CompactionDeadlines.owners lower (cache_cutoff after) (maintenance_entries after) else []
 | None => CompactionDeadlines.owners None (cache_cutoff after) (maintenance_entries after)
 end else [].
Definition synchronize_since (before : Selvedge.Kernel.State.world) : DecisionComposition.step := fun value effects =>
 let state := registry value in
 let prior := registry before in
 let changed := DependencyIndex.changed_ids (task_rows before) (task_rows value) in
 let uses := TaskRegistry.workspace_uses (world_task_registry value) in
 let affected_resources := flat_map (fun owner => WorkspaceUses.resource_users owner uses)
   (changed ++ changed_resources before value)%list in
 let active := if shared_value (maintenance_policy prior) (maintenance_policy state) &&
                  shared_value (world_environment before) (world_environment value)
   then [] else map fst (active_tasks value) in
 let owners := ordered_owners
   (changed ++ affected_resources ++ changed_entries prior state ++ due_owners prior state ++ active)%list in
 DecisionComposition.and_then (DecisionComposition.each owners synchronize_task) arm_clock value effects.
Definition maintenance_observers (completed : option (N * N)) (effects : list Selvedge.Kernel.State.effect) :=
 ordered_owners (fold_right (fun effect owners => match effect with
   | Selvedge.Kernel.State.CancelTask id | Selvedge.Kernel.State.CancelTicket id _ =>
       id :: owners
   | _ => owners end)
  (match completed with Some (id,_) => [id] | None => [] end) effects).
Definition after_transition (before : Selvedge.Kernel.State.world) (completed : option (N * N))
 : DecisionComposition.step := fun value effects =>
 let identities := maintenance_observers completed effects in
 DecisionComposition.and_then
   (DecisionComposition.each identities (observe_transition before completed)) (synchronize_since before) value effects.
Definition recover (value : Selvedge.Kernel.State.world) :=
 let state := registry value in
 store (MaintenanceState (maintenance_policy state)
  (Entries.map recover_entry (maintenance_entries state)) (maintenance_now state) 0)
   (retire_context_tasks value).
(* A live catalog change has physical requests to retire. Their exact tickets
   must be collected before recovery clears the corresponding receivers. A
   process restart still uses [recover], since the new process has no running
   handles for its old requests. Recovery does not confirm remote cancellation. *)
Definition reconfigure (value : Selvedge.Kernel.State.world) :=
 acknowledged (recover value)
   (map Selvedge.Kernel.State.MaintainContext (pending_cancellations value)).
Definition checkpoint_entry (history : list message) (entry : entry) :=
 set entry_useful (fun _ => useful history) (set entry_maintained (N.max (useful history))
  (set entry_attempted (N.max (useful history)) (set entry_cache (fun _ => None)
  (with_measurement Unmeasured (with_job NoJob entry))))).
Definition supplied_change (id : N) (task : task) (summary : Compaction.summary) (value : Selvedge.Kernel.State.world) :=
 let history := task_history task in
 let previous := current_entry id (registry value) in
 let entry := checkpoint_entry history previous in
 let task := append_history [ContextSelection.record history
   (ContextSelection.portable (Compaction.summary_text summary))] task in
 commit_change id entry (Selvedge.Kernel.State.put_task id task value) (cancellations id previous).
Definition manual_change {value} (target : TaskScope.task_reference value) :=
 let id := TaskScope.owner target in
 let entry := current_entry id (registry value) in
 let result := if job_pending (entry_job entry) then acknowledged value []
   else wait_for_context_selected target (Some Manual) entry in
 CommandResult.Change JNull (Selvedge.Kernel.State.decision_world result)
   ((map Selvedge.Kernel.State.MaintainContext (if job_pending (entry_job entry) then [] else cancellations id entry)) ++
     Selvedge.Kernel.State.decision_effects result)%list.
Definition handle_compact_result (payload : Selvedge.Generated.Commands.compact_payload)
 (_caller : option N) (value : Selvedge.Kernel.State.world) : CommandResult.result CommandResult.change :=

   let id := Selvedge.Generated.Commands.compact_task_id payload in
   match TaskScope.select id value with
   | None => CommandResult.refuse "task_not_found" "The task does not exist"
   | Some target => let task := TaskScope.selected target in
     if negb (alive task) then CommandResult.refuse "task_archived" "An archived task cannot be changed"
     else match Selvedge.Generated.Commands.compact_summary_admitted payload with
       | None => match task_activity task with
         | Idle => if running task then CommandResult.Accepted (manual_change target) else CommandResult.refuse "task_busy" "Model compaction requires an active idle task"
         | _ => CommandResult.refuse "task_busy" "Model compaction requires an active idle task" end
       | Some summary =>
         let invalid := CommandResult.refuse "invalid_summary"
           "A checkpoint requires settled tool calls" in
         if idle task then if ContextSelection.closed_prefix (task_history task)
         then CommandResult.Accepted (supplied_change id task summary value)
         else invalid
         else match task_activity task with
         | Idle => invalid
         | _ => CommandResult.refuse "task_busy" "Compaction requires an idle task" end end end.

Definition handle_compact (payload : Selvedge.Generated.Commands.compact_payload)
 (caller : option N) (value : Selvedge.Kernel.State.world) :=
 CommandResult.decide value (handle_compact_result payload caller value).

Definition completion (event : Selvedge.Features.CompactionTypes.completion) (value : Selvedge.Kernel.State.world) :=
 (true,true,match resolve event value with
 | None => acknowledged value [] | Some result => result end).
Definition completion_inputs := List.map (InputRoute.map completion) Selvedge.Features.CompactionCodec.completion_inputs.
Definition prepare_model_effects (value : Selvedge.Kernel.State.world) (effects : list Selvedge.Kernel.State.effect) :=
 map (fun effect => match effect with
 | Selvedge.Kernel.State.RequestModel request =>
   let id := Selvedge.Kernel.ModelRequest.owner request in
   match entry_measurement (current_entry id (registry value)) with
   | Measured _ scope _ budget | Oversized _ scope budget =>
     Selvedge.Kernel.State.RequestModel (Selvedge.Kernel.ModelRequest.with_context scope (reserve_tokens budget) request)
   | _ => effect end
 | _ => effect end) effects.
Definition attach_context : DecisionComposition.transformation := fun _ value effects =>
 (value,prepare_model_effects value effects).
