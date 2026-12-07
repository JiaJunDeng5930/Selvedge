From Stdlib Require Import String Ascii List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Programming Require Import RequestEnvelope.
From Selvedge.Foundation Require IndexedRegistry KeyedCollection.
From Selvedge.Kernel Require Import Domain Compaction ContextSelection.
Import ListNotations.
Open Scope N_scope.

Definition reason := compaction_reason.
Record token_budget := TokenBudget { reserve_room : N; window_room : N }.
Definition reserve_tokens (value : token_budget) := Compaction.minimum_reserve + reserve_room value.
Definition window_tokens (value : token_budget) :=
 N.max Compaction.minimum_window (4 * reserve_tokens value) + window_room value.
Record target := Target {
 target_profile : ascii * string;
 target_budget : token_budget;
 target_cache_ttl : N;
 target_method : method
}.
Definition target_key (value : target) := let '(head, tail) := target_profile value in String head tail.
Module TargetEntries.
 Definition t := target.
 Definition key := string.
 Definition key_of := target_key.
 Definition key_eq_dec := String.string_dec.
End TargetEntries.
Module Targets := KeyedCollection.Make TargetEntries.
Record policy := Policy {
 policy_enabled : bool;
 policy_background : N;
 policy_blocking : N;
 policy_idle_lead : N;
 policy_target_collection : Targets.t;
 policy_thresholds : ((0 <? policy_background) && (policy_background <? policy_blocking) && (policy_blocking <=? 100)) = true
}.
Definition policy_targets value := Targets.values (policy_target_collection value).
Definition with_targets targets value := Policy (policy_enabled value) (policy_background value)
 (policy_blocking value) (policy_idle_lead value) targets (policy_thresholds value).
Definition initial_policy := Policy false 65 90 60000 Targets.empty eq_refl.

(* A lease owns the complete pure request input, including the catalog-dependent
   callable names. A later catalog change must not validate an earlier count. *)
Record capture := Capture {
 captured_history : list message;
 captured_profile : profile;
 captured_settings : task_settings;
 captured_tools : list tool;
 captured_callable : list string
}.
Inductive inspection_stage := InspectScope | InspectCount (scope : string).
Record inspection_input (continuation : Type) := InspectInput {
 inspection_capture : capture;
 inspection_continuation : continuation;
 inspection_step : inspection_stage
}.
Arguments InspectInput {continuation}.
Arguments inspection_capture {continuation}.
Arguments inspection_continuation {continuation}.
Arguments inspection_step {continuation}.
Record validation := Candidate {
 candidate_reason : reason;
 candidate_artifact : artifact;
 candidate_preview : list message
}.
Record compaction_input := CompactInput {
 compact_capture : capture;
 compact_reason : reason;
 compact_progress : compaction_state;
 compact_scope : string
}.
Inductive measurement :=
| Unmeasured
| Measuring (request : RequestEnvelope.t (inspection_input unit))
| Measured (input : capture) (scope : string) (tokens : N) (budget : token_budget)
| Oversized (input : capture) (scope : string) (budget : token_budget)
| MeasurementFailed (input : capture).
Inductive job :=
| NoJob
| WaitingForResource (purpose : option reason)
| Resuming (input : capture) (purpose : reason)
| Preparing (request : RequestEnvelope.t (inspection_input reason))
| Compacting (request : RequestEnvelope.t compaction_input)
| Validating (request : RequestEnvelope.t (inspection_input validation)).
Record cache_observation := CacheObservation {
 cache_deadline : N;
 cache_history : list message
}.
Record entry := Entry {
 (* This is the actual completed workspace observation. It is not reconstructed
    from the existence of a compaction job or a current task snapshot. *)
 entry_observation : option capture;
 entry_measurement : measurement;
 entry_job : job;
 entry_useful : N;
 entry_maintained : N;
 entry_attempted : N;
 entry_cache : option cache_observation
}.
Definition empty_entry := Entry None Unmeasured NoJob 0 0 0 None.
Definition entry_cache_deadline (value : entry) :=
 match entry_cache value with Some cache => cache_deadline cache | None => 0 end.
Module Entries := IndexedRegistry.Slots.
Record state := MaintenanceState {
 maintenance_policy : policy;
 maintenance_entries : Entries.t entry;
 maintenance_now : N;
 maintenance_timer : N
}.
Definition initial := MaintenanceState initial_policy (Entries.empty entry) 0 0.
Definition maintenance_at owner (value : state) :=
 Entries.find (IndexedRegistry.key owner) (maintenance_entries value).
Definition maintenance_rows (value : state) :=
 map (fun '(address, entry) => (N.pred (N.pos address), entry))
   (Entries.elements (maintenance_entries value)).
Definition maintenance_changes before after :=
 IndexedRegistry.diff_trie shared_value shared_value
   (maintenance_entries before) (maintenance_entries after) 0 1 [].

Inductive effect :=
| ArmClock (deadline : N)
| Cancel (task_id ticket : N).
Inductive inspection :=
| ScopeObserved (scope : string)
| InputMeasured (scope : string) (tokens : N) (budget : token_budget)
| InspectionFailed (message : string).
Inductive completion :=
| Configure (policy : policy) (now : N)
| Clock (now : N)
| Activity (task_id source_length now : N)
| MeasuredInput (task_id ticket : N) (outcome : inspection)
| Completed (task_id ticket : N) (value : json) (error : bool).
