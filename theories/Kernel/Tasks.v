From Selvedge.Kernel Require TaskResult.
From Selvedge.Programming Require CommandResult.
From Selvedge.Kernel Require Import TaskScope TaskChange.
From Selvedge.Features Require Import WorkspaceBinding State.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Utf8 FreshNames.
From Selvedge.Foundation Require ChunkedSequence.
From Selvedge.Programming Require Import Refinement.
From Selvedge.Kernel Require Import Numbers Domain Codec Context ContextUpdates State History ModelCapabilities TaskConstraints.
From Selvedge.Kernel Require TaskMonitoring TaskRegistry WorkspaceUses.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.

Definition find_profile (name : string) (catalog : list profile) :=
 find (fun profile => String.eqb name (profile_key profile)) catalog.
Definition find_tool (name : string) (catalog : list tool) :=
 find (fun tool => String.eqb name (tool_name tool)) catalog.
Definition content_nonempty (parts : content) :=
 existsb (fun part => match part with TextPart text => Utf8.nonblank text | ImagePart _ => true end) parts.
Definition input_required_message := "A task input needs text or an image".
Definition profile_required_message := "The configured model profile does not exist".
Definition invalid_reasoning_message := "The selected reasoning effort is unavailable for this profile".
Definition selected_reasoning (effort : option string) (profile : profile) :=
 match effort with None => Some profile
 | Some value => if String.eqb value "default" then Some profile
   else if Domain.reasoning_allowed value profile then Some (with_reasoning value profile) else None end.
Definition creation_defaults (environment : environment) :=
 let project := environment_project environment in
 let workspace := match project with
 | Some observed => let root := Guidance.root observed in Workspace [root] (Some root)
 | None => default_workspace end in
 Settings workspace None (settings_sandbox default_settings)
  (settings_approval default_settings) project false None (settings_realtime_context default_settings).
Definition resolve_settings (model : profile) (source : option settings_request) (fallback : task_settings) (value : world) :=
 match source with
 | None => Some (WorkspaceBinding.normalize_settings fallback value)
 | Some request => let base := match project_override request with
 | None => Some fallback
 | Some id => match find_project id value with
   | Some project => if project_deleted project then None else
     Some (Settings (project_workspace project) (Some id) (settings_sandbox fallback)
       (settings_approval fallback) (Domain.project_guidance project) (project_worktree project) (project_resource project)
       (settings_realtime_context fallback))
   | None => None end end in
 match base with
 | Some base => match settings_of_request model (environment_profiles (world_environment value)) request base with
   | Some settings =>
     let selected := match binding_observation request, workspace_override request with
       | None, Some _ => WorkspaceBinding.select_bound_workspace base settings value
       | _, _ => Some settings end in
     option_map (fun settings => WorkspaceBinding.normalize_settings settings value) selected
   | None => None end
 | None => None end end.
(* Native commands cannot perform realpath or observe guidance. Only roots
   from committed caller, environment or project observations may be reused. *)
Definition observed_creation_roots (selected caller : task_settings) (value : world) :=
 let roots_in reference space :=
   if Workspace.same_environment (settings_workspace selected) space &&
      WorkspaceBinding.same_environment (settings_resource selected) reference value
   then workspace_roots space else [] in
 let defaults := creation_defaults (world_environment value) in
 roots_in (settings_resource caller) (settings_workspace caller) ++
 roots_in (settings_resource defaults) (settings_workspace defaults) ++
 List.concat (map (fun project => if project_deleted project then []
   else roots_in (project_resource project) (project_workspace project)) (world_projects value)).
Definition no_resource_observation (options : option settings_request) :=
 match options with None => true | Some request =>
   match binding_observation request with None => true | Some _ => false end end.
Definition native_creation_allowed (options : option settings_request) (selected caller : task_settings) (value : world) :=
 let no_guidance := match options with None => true | Some request =>
   match guidance_observation request with None => true | Some _ => false end end in
 (Workspace.same_environment (settings_workspace selected) (settings_workspace caller) &&
  Workspace.may_delegate selected caller) && no_guidance && no_resource_observation options &&
 forallb (fun root => existsb (String.eqb root) (observed_creation_roots selected caller value))
   (workspace_roots (settings_workspace selected)).
Definition initial_project_guidance (settings : task_settings) := Guidance.initial (settings_guidance settings).
Definition initial_history (environment : environment) (chosen : profile) (settings : task_settings) :=
 let configured := Snapshot (ContextKey Context.configured (exist _ (tt,tt) eq_refl)) initial_revision
   (exist _ (environment_instructions environment,tt) eq_refl) in
 [ContextObservation (Introduce configured)] ++
 (match environment_global_instructions environment with
  | None => []
  | Some snapshot => [ContextObservation (Introduce snapshot)] end) ++
 (match initial_project_guidance settings with
  | Some snapshot => [ContextObservation (Introduce snapshot)] | None => [] end) ++
 [SettingsMessage settings (profile_key chosen) (profile_reasoning chosen)].
Definition make_task (chosen : profile) (settings : task_settings) (contents : content)
 (idle : bool) (environment : environment) :=
 let contract := Contract chosen (environment_tools environment) settings
   (environment_max_fork environment) (environment_max_descendants environment)
   (environment_plugins environment) (environment_profiles environment) in
 Task contract chosen settings (Running (if idle then Idle else WantsModel) [])
  (messages_from_list
    (initial_history environment chosen settings ++ if idle then [] else [UserMessage contents]))
  [] [] None 0.
(* A start is resolved against one observation of the environment. Feature
   installation may append other tasks before interpreting this immutable plan. *)
Inductive creation_entry := OrdinaryCreation | IdleCreation | NativeCreation
 | NativeFeatureCreation | Configuration | NativeForkEntry | ManagedCreation
 | WorkspaceCreation | WorktreeCreation.
Inductive failure_cause := UnknownProfile | InvalidSettings | InvalidReasoning
 | EmptyInput | InvalidPolicy | AuthorityExpansion | InvalidForkRequest
 | MissingPrimaryWorkspace | WorkspaceUnavailable | ProjectPrimaryMismatch | InvalidWorkspace.
Definition failure_code (entry : creation_entry) (cause : failure_cause) :=
 match cause with
 | UnknownProfile => match entry with Configuration => "invalid_profile" | _ => "unknown_profile" end
 | InvalidPolicy => "invalid_policy"
 | InvalidReasoning | EmptyInput => match entry with
   | OrdinaryCreation | NativeCreation | IdleCreation => "invalid_arguments"
   | _ => "invalid_reasoning" end
 | InvalidSettings => "invalid_settings"
 | AuthorityExpansion => match entry with
   | NativeFeatureCreation => "invalid_native_feature"
   | NativeForkEntry => "approval_required"
   | _ => "invalid_settings" end
 | InvalidForkRequest => "fork_unavailable"
 | MissingPrimaryWorkspace => match entry with
   | IdleCreation => "invalid_arguments"
   | WorkspaceCreation => "workspace_requires_git"
   | WorktreeCreation | NativeFeatureCreation => "worktree_requires_git"
   | _ => "invalid_workspace" end
 | WorkspaceUnavailable => match entry with IdleCreation => "invalid_arguments" | _ => "workspace_unavailable" end
 | ProjectPrimaryMismatch => "invalid_settings"
 | InvalidWorkspace => match entry with IdleCreation => "invalid_arguments" | _ => "invalid_workspace" end
 end.
Definition failure_message (cause : failure_cause) := match cause with
 | UnknownProfile => profile_required_message
 | InvalidReasoning => invalid_reasoning_message
 | EmptyInput => input_required_message
 | InvalidPolicy => "The approval reviewer must be an existing fixed-reasoning profile"
 | AuthorityExpansion => "Task tools cannot expand the caller's workspace, sandbox or approval authority"
 | InvalidForkRequest => "Forking requires an eligible task, a positive count within its fork limit, no messages or exactly one per child, and capacity within every ancestor's descendant limit"
 | InvalidSettings => "Task settings do not resolve to a current project and workspace"
 | MissingPrimaryWorkspace => "Managed task creation requires a primary workspace root"
 | WorkspaceUnavailable => "The workspace execution environment is unavailable"
 | ProjectPrimaryMismatch => "The cloud project primary root does not match the selected workspace"
 | InvalidWorkspace => "The selected workspace is invalid or unavailable"
 end.
Definition start_refusal (entry : creation_entry) (cause : failure_cause) :=
 CommandResult.Refusal (failure_code entry cause) (failure_message cause).
Definition refuse_start (entry : creation_entry) (cause : failure_cause) (value : world) :=
 CommandResult.reject value (start_refusal entry cause).
Record resolved_start := ResolvedStart {
 start_profile : profile;
 start_settings : task_settings;
 start_contents : content;
 start_idle : bool;
 start_environment : environment
}.
Inductive start_resolution := StartRefused (cause : failure_cause)
 | StartResolved (plan : resolved_start).
Definition resolve_start (name : string) (reasoning : option string)
 (contents : content) (settings : option settings_request) (idle : bool) (fallback : task_settings) (value : world) :=
 match find_profile name (environment_profiles (world_environment value)) with
 | None => StartRefused UnknownProfile
 | Some profile => match resolve_settings profile settings fallback value with
   | None => StartRefused InvalidSettings
   | Some resolved => match selected_reasoning reasoning profile with
     | None => StartRefused InvalidReasoning
     | Some chosen => if idle || content_nonempty contents then
       StartResolved (ResolvedStart chosen resolved contents idle (world_environment value))
       else StartRefused EmptyInput
     end
   end
 end.
Definition start_task (plan : resolved_start) :=
 make_task (start_profile plan) (start_settings plan) (start_contents plan)
   (start_idle plan) (start_environment plan).
Definition receive_changes (contents : content) (value : task) : list TaskChange.edit :=
 match task_lifecycle value with
 | Archived _ => []
 | Frozen _ _ => [TaskChange.AppendQueued contents]
 | Running (WaitingForInput invocation remaining) _ | Stopped (WaitingForInput invocation remaining) _ =>
   TaskChange.ChangeStatus TaskChange.RunningStatus ::
   TaskWake.receive_waiting invocation remaining (task_queued value ++ [contents])
 | Running Idle [] | Running (PendingCalls []) [] | Stopped Idle [] | Stopped (PendingCalls []) [] =>
   [TaskChange.AppendHistory (map UserMessage (task_queued value ++ [contents]));
    TaskChange.ReplaceQueued []; TaskChange.ChangeStatus TaskChange.RunningStatus;
    TaskChange.ChangePhase WantsModel]
 | Running _ _ => [TaskChange.AppendQueued contents]
 | Stopped _ _ => [TaskChange.ChangeStatus TaskChange.RunningStatus; TaskChange.AppendQueued contents]
 end.
Definition inference_effects (id : N) (task : task) :=
 match task_activity task with
 | ObservingContext ticket _ _ | AskingModel ticket _ _ | EvaluatingReasoning ticket _
 | CheckingHook ticket _ _ _ _ => [CancelTicket id ticket]
 | _ => [] end.
Definition unknown_operations (operations : list operation) :=
 map (History.interrupted_result "outcome_unknown"
 "The external operation may already have run. Its side effects cannot be inferred or undone; it will not be repeated automatically.") operations.
Inductive control := Freeze | Unfreeze | Stop | Interrupt | Archive.
Definition control_available (command : control) (current : lifecycle) : bool :=
 match command, current with
 | _, Archived _ => false
 | Freeze, Running _ _ | Unfreeze, Frozen _ _ | Stop, Running _ _ => true
 | Interrupt, _ | Archive, _ => true
 | _,_ => false end.
Definition control_name (value : control) := match value with Freeze => "freeze" | Unfreeze => "unfreeze"
 | Stop => "stop" | Interrupt => "interrupt" | Archive => "archive" end.
Definition available_controls (value : lifecycle) := fold_right (fun request rest =>
 if control_available request value then JString (control_name request) :: rest else rest)
 [] [Freeze;Unfreeze;Stop;Interrupt;Archive].
Definition control_changes (command : control) (task : task) : list TaskChange.edit :=
 match command with
 | Freeze => [TaskChange.ChangeStatus TaskChange.FrozenStatus]
 | Unfreeze => [TaskChange.ChangeStatus TaskChange.RunningStatus]
 | Stop => [TaskChange.ChangeStatus TaskChange.StoppedStatus]
 | Interrupt => [TaskChange.AppendHistory
     (unknown_operations (task_operations task) ++ History.interrupted_phase (task_activity task));
     TaskChange.ChangeStatus TaskChange.StoppedStatus; TaskChange.ChangePhase Idle; TaskChange.ClearOperations]
 | Archive => [TaskChange.AppendHistory
     (History.interrupted_phase (task_activity task) ++ unknown_operations (task_operations task));
     TaskChange.ChangeStatus TaskChange.ArchivedStatus; TaskChange.ClearOperations]
 end.
Definition control_effects (id : N) (command : control) :=
 match command with
 | Freeze | Unfreeze => []
 | Stop => []
 | Interrupt | Archive => [CancelTask id]
 end.
(** Resource admission belongs to the selected operation. Callers composing
    input, speech, side returns or graph delivery share this actual reference. *)
Definition input_admission {before : world} (target : TaskScope.task_reference before) :=
 WorkspaceBinding.input_available (TaskScope.selected target) before = true.
Definition failed_input_reason := CommandResult.Refusal "worktree_creation_failed"
 "Worktree creation failed. Archive this task and create a new task to retry; this task cannot execute in the original workspace.".
Definition admit_input {before : world} (target : TaskScope.task_reference before)
 : CommandResult.result (input_admission target) :=
 match Bool.bool_dec (WorkspaceBinding.input_available (TaskScope.selected target) before) true with
 | left admitted => CommandResult.Accepted admitted
 | right _ => CommandResult.Rejected failed_input_reason end.

Inductive input_mode := AppendInput | ReplaceInput.
Definition steering_receipts (phase : activity) := match phase with
 | WaitingForInput invocation remaining => TaskWake.wait_result invocation :: map History.cancelled_call remaining
 | _ => History.interrupted_phase phase end.
Definition input_changes (mode : input_mode) (contents : content) (task : task) :=
 match mode with
 | AppendInput => receive_changes contents task
 | ReplaceInput => [TaskChange.AppendHistory
     (steering_receipts (task_activity task) ++ [UserMessage contents]);
     TaskChange.ChangeStatus (match task_lifecycle task with Frozen _ _ => TaskChange.FrozenStatus
       | _ => TaskChange.RunningStatus end); TaskChange.ChangePhase WantsModel]
 end.
Definition input_effects (mode : input_mode) (id : N) (task : task) :=
 match mode with AppendInput => [] | ReplaceInput => inference_effects id task end.
Definition receive_input {before : world} (reference : TaskScope.task_reference before)
 (mode : input_mode) (contents : content) :=
 let current := TaskScope.selected reference in
 CommandResult.Change JNull
   (TaskChange.interpret (TaskChange.Plan before reference (input_changes mode contents current)))
   (input_effects mode (TaskScope.owner reference) current).
Definition input_command_result (requires_workspace : bool) (mode : input_mode) (id : N) (contents : content) (before : world) :=
 match TaskScope.select id before with
 | None => CommandResult.refuse "task_not_found" "The target task does not exist"
 | Some target => match task_lifecycle (TaskScope.selected target) with
   | Archived _ => CommandResult.refuse "invalid_arguments" "Archived tasks cannot accept input"
   | _ => if content_nonempty contents then
      let input := receive_input target mode contents in
      if requires_workspace then CommandResult.map (fun _ => input) (admit_input target)
      else CommandResult.Accepted input
     else CommandResult.refuse "invalid_arguments" input_required_message
   end end.
Definition input_result := input_command_result true.
Definition send_result id contents value :=
 input_command_result false AppendInput id contents value.
Definition send (id : N) (contents : content) (value : world) :=
 CommandResult.decide value (send_result id contents value).
Definition steer_result := input_result ReplaceInput.
Definition steer (id : N) (contents : content) (value : world) :=
 CommandResult.decide value (steer_result id contents value).

Definition control_resource_available (command : control) {before : world}
 (target : TaskScope.task_reference before) :=
 match command with Archive => WorkspaceBinding.archive_allowed (TaskScope.owner target) before
 | _ => true end.
Definition control_admission (command : control) {before : world}
 (target : TaskScope.task_reference before) := control_resource_available command target = true.
Definition admit_control (command : control) {before : world} (target : TaskScope.task_reference before)
 : CommandResult.result (control_admission command target) :=
 match Bool.bool_dec (control_resource_available command target) true with
 | left admitted => CommandResult.Accepted admitted
 | right _ => CommandResult.refuse "worktree_busy" "The managed worktree is unavailable or still used by another task" end.
Definition perform_control (command : control) {before : world} (reference : TaskScope.task_reference before)
 (_ : control_admission command reference) :=
 let current := TaskScope.selected reference in
 let id := TaskScope.owner reference in
 let updated := TaskChange.interpret (TaskChange.Plan before reference (control_changes command current)) in
 CommandResult.Change JNull
   (match command with Archive => TaskMonitoring.archive id updated | _ => updated end)
   (control_effects id command).
Definition control_result (id : N) (command : control) (before : world) :=
 match TaskScope.select id before with
 | None => CommandResult.refuse "task_not_found" "The target task does not exist"
 | Some target => if control_available command (task_lifecycle (TaskScope.selected target)) then
     CommandResult.map (perform_control command target) (admit_control command target)
   else CommandResult.refuse "invalid_transition" "This lifecycle control is unavailable for the task"
 end.
Definition control_command (id : N) (command : control) (value : world) :=
 CommandResult.decide value (control_result id command value).

Inductive archive_restore_status :=
| RestoreAvailable | RestoreNotArchived | RestoreSettling | RestoreWorkspaceUnavailable.
Definition archive_restore_status_of (value : task) (world : world) :=
 match task_lifecycle value with
 | Archived [] => if WorkspaceBinding.selection_available (task_current_settings value) world
                  then RestoreAvailable else RestoreWorkspaceUnavailable
 | Archived (_ :: _) => RestoreSettling
 | _ => RestoreNotArchived
 end.
Definition archive_restore_status_name status :=
 match status with
 | RestoreAvailable => "available"
 | RestoreNotArchived => "not_archived"
 | RestoreSettling => "settling"
 | RestoreWorkspaceUnavailable => "workspace_unavailable"
 end.
Definition restore_archive_result (id : N) (before : world) :=
 match TaskScope.select id before with
 | None => CommandResult.refuse "task_not_found" "The target task does not exist"
 | Some target =>
   match archive_restore_status_of (TaskScope.selected target) before with
   | RestoreAvailable =>
     CommandResult.Accepted (CommandResult.Change JNull
       (TaskChange.interpret (TaskChange.Plan before target [TaskChange.ChangeStatus TaskChange.StoppedStatus])) [])
   | RestoreNotArchived => CommandResult.refuse "task_not_archived" "Only an archived conversation can be restored"
   | RestoreSettling => CommandResult.refuse "task_archive_settling" "The archived conversation is still settling operations"
   | RestoreWorkspaceUnavailable =>
     CommandResult.refuse "task_archive_workspace_unavailable" "The archived conversation's execution workspace is unavailable"
   end
 end.
Definition restore_archive id value :=
 CommandResult.decide value (restore_archive_result id value).
Definition cancel_operation (id operation_id : N) (value : world) :=
 match TaskScope.select id value with
 | None => reject "task_not_found" "The target task does not exist" value
 | Some target => let task := TaskScope.selected target in
   match find (fun operation => N.eqb operation_id (Domain.operation_id operation)) (task_operations task) with
   | None => reject "operation_not_found" "The operation is not live in this task" value
   | Some operation =>
     let changes := [TaskChange.Edit
       (TaskChange.update (TaskChange.RemoveOperation (Domain.operation_id operation)))
       (Some [History.cancelled_operation operation])] in
     accept JNull
      (TaskResult.interpret_result target (TaskResult.WakeDemand changes))
      (match operation_stage operation with
       | Executing ticket | Elevated ticket _ | AwaitingApproval ticket _ | AwaitingAfterHook ticket _ _ _ _ => [CancelTicket id ticket]
       | Granted _ | AfterHooksReady _ _ _ => [] end)
   end end.
Definition quiescent (task : task) :=
 negb (task_busy task) && Nat.eqb (List.length (task_queued task)) 0.
Definition descendant_count (value : world) (ancestor : N) :=
 N.of_nat (List.length (WorkspaceUses.ancestor_tasks ancestor
   (TaskRegistry.workspace_uses (world_task_registry value)))).
Definition ancestor_capacity (value:world)(ancestor:N):option(N*N):=
 match find_task ancestor value with
 |Some task=>Some(descendant_count value ancestor,contract_max_descendants(task_contract task))
 |None=>None end.
Definition ancestors_fit (parents : list N) (count : N) (value : world) :=
 TaskConstraints.fork_capacities_valid count(map(ancestor_capacity value)parents).
Record native_call := NativeCall {
 native_owner : N; native_invocation : call; native_remaining : list call
}.
Inductive fork_entry := ManualFork | AcceptedNativeFork (invocation : call) (remaining : list call).
Definition fork_parent_ready (entry : fork_entry) (task : task) :=
 match entry, task_lifecycle task with
 | ManualFork, Running Idle _ => true
 | AcceptedNativeFork _ _, Running (PendingCalls _) _
 | AcceptedNativeFork _ _, Running (ReadyForHooks _ _ _) _
 | AcceptedNativeFork _ _, Stopped (PendingCalls _) _
 | AcceptedNativeFork _ _, Stopped (ReadyForHooks _ _ _) _ => true
 | _, _ => false end.
Definition context_selected (selected : workspace) (key : context_key) :=
 match definition_scope (key_definition key) with
 | Global => true
 | EveryWorkspace | PrimaryWorkspace => match ContextTypes.scoped_root key with
   | None => false
   | Some root => existsb (String.eqb root) (workspace_roots selected) &&
     match definition_scope (key_definition key) with
     | PrimaryWorkspace => match workspace_primary selected with
       | Some primary => String.eqb root primary | None => false end
     | _ => true end end
 end.
Definition selected_context_history (settings : task_settings) (parent : task) (history : ChunkedSequence.t message) :=
 let previous := task_current_settings parent in
 if Json.equal (settings_json settings) (settings_json previous) &&
    Guidance.same (settings_guidance settings) (settings_guidance previous) then history else
 let previous_entries := chronological_history history in
 let removals := fold_right (fun snapshot rest =>
   if context_selected (settings_workspace settings) (snapshot_key snapshot) then rest
   else ContextObservation (Remove (snapshot_key snapshot) (snapshot_revision snapshot)) :: rest)
   [] (ContextUpdates.bindings previous_entries) in
 let guidance := match initial_project_guidance settings with
 | None => []
 | Some snapshot =>
   (* Explicit selection admits the current source. The same workspace identity
      must not hide a newly admitted guidance revision or body. *)
   let same := match ContextUpdates.find_snapshot (snapshot_key snapshot)
     (ContextUpdates.bindings (previous_entries ++ removals)) with
   | Some previous => Json.equal (Context.snapshot_json previous) (Context.snapshot_json snapshot)
   | None => false end in
   if same then [] else [ContextObservation (Introduce snapshot)] end in
 extend_messages (removals ++ guidance ++ [SettingsMessage settings
   (profile_key (task_current_profile parent)) (profile_reasoning (task_current_profile parent))]) history.
Definition fork_child_history (owner parent_id : N) (parent : task) (settings : task_settings) (side : bool) :=
 let inherited := selected_context_history settings parent
   (if side then History.snapshot_history parent_id parent else History.snapshot_operations parent_id parent) in
 (* Keep birth guidance in provider history, outside the side return cursor. *)
 if side then extend_messages [SideConversationBirth owner parent_id
   (N.succ (N.of_nat (ChunkedSequence.length inherited)))] inherited else inherited.
Definition optional_input (contents : option content) :=
 match contents with Some contents => [UserMessage contents] | None => [] end.
Definition side_input (contents : content) := if content_nonempty contents then Some contents else None.
Definition fork_task (parent_id : N) (parent : task) (settings : task_settings)
 (phase : activity) (history : ChunkedSequence.t message) (side : option side_handoff) :=
 let chosen := task_current_profile parent in
 let contract := Contract chosen (contract_tools (task_contract parent)) settings
  (contract_max_fork (task_contract parent)) (contract_max_descendants (task_contract parent))
  (contract_plugins (task_contract parent)) (contract_reviewers (task_contract parent)) in
 Task contract chosen settings (Running phase []) history [] (parent_id :: task_lineage parent) side 0.
Definition fork_child (owner parent_id : N) (parent : task) (contents : option content) (settings : task_settings)
 (side : bool) :=
 let history := fork_child_history owner parent_id parent settings side in
 fork_task parent_id parent settings (match contents with Some _ => WantsModel | None => Idle end)
   (extend_messages (optional_input contents) history)
   (if side then Some (SideHandoff parent_id (N.of_nat (ChunkedSequence.length history))) else None).
Definition fork_child_receipt (entry : fork_entry) (start owner : N) (invocation : call)
 (parent_id : N) (parent : task) (settings : task_settings)
 (history : ChunkedSequence.t message) (contents : option content) :=
 let receipt := ForkReceipt owner invocation (N.succ (owner-start)%N) in
 let history := match contents with
 | Some input => extend_messages [receipt; UserMessage input] history
 | None => History.fork_receipt_without_input receipt history end in
 let phase := match entry with
 | ManualFork => WantsModel
 | AcceptedNativeFork _ remaining => match remaining with
   | [] => WantsModel | _ => PendingCalls (map Domain.recovery_call remaining) end end in
 fork_task parent_id parent settings phase history None.
(* This fork owns its ordered birth suffix before feature maintenance can
   append independent roots to the same registry. *)
Fixpoint children_from_snapshot (count : nat) (id : N) (parent : task) (messages : list content)
 (settings : task_settings) (entry : fork_entry) (start owner : N) (invocation : call)
 (history : ChunkedSequence.t message) : list task :=
 match count with
 | O => []
 | S count =>
   fork_child_receipt entry start owner invocation id parent settings history (hd_error messages) ::
   children_from_snapshot count id parent (tl messages) settings entry start (N.succ owner) invocation history
 end.
Definition constructed_children count id parent messages settings entry start owner invocation :=
 children_from_snapshot count id parent messages settings entry start owner invocation
   (fork_child_history owner id parent settings false).
Definition fork_children (count : nat) (id : N) (parent : task) (messages : list content)
 (settings : task_settings) (entry : fork_entry) (invocation : call) (value : world) : world :=
 let start := next_task value in
 append_tasks (constructed_children count id parent messages settings entry start start invocation) value.
Definition same_approval (left right : approval_policy) :=
 match left, right with
 | FullAccess, FullAccess | AskForApproval, AskForApproval => true
 | ReviewWith reviewer_left, ReviewWith reviewer_right => Domain.same_profile reviewer_left reviewer_right
 | _, _ => false end.

Inductive fork_settings_origin := ParentSettings | EnvironmentSettings.
Definition fork_settings_base origin (parent:task) (value:world) := match origin with
 | ParentSettings => task_current_settings parent
 | EnvironmentSettings =>
   let defaults := WorkspaceBinding.bind_local (creation_defaults (world_environment value)) value in
   if match WorkspaceBinding.resolve (task_current_settings parent) value with
     | Some tree => WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend tree) | None => false end then
     let fixed := task_current_settings parent in
     Settings (settings_workspace fixed) (settings_project fixed) (settings_sandbox defaults)
       (settings_approval defaults) (settings_guidance fixed) (settings_worktree defaults) (settings_resource fixed)
       (settings_realtime_context defaults)
   else defaults end.
Definition fork_selection_fixed (parent : task) (selected : task_settings) (value : world) :=
 match WorkspaceBinding.resolve (task_current_settings parent) value with
 | Some tree => if WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend tree) then
     Workspace.same_resource (settings_resource selected) (Some (Selvedge.Features.Domain.worktree_task tree)) &&
     Json.equal (workspace_json (settings_workspace selected)) (workspace_json (settings_workspace (task_current_settings parent))) &&
     Workspace.same_resource (settings_project selected) (settings_project (task_current_settings parent))
   else true
 | None => true end.
Record admitted_fork_selection (parent : task) (value : world) := AdmittedForkSelection {
 fork_selected : task_settings;
 fork_environment_fixed : fork_selection_fixed parent fork_selected value = true;
 fork_workspace_available : WorkspaceBinding.selection_available fork_selected value = true
}.
Definition admit_fork_selection (parent : task) (value : world) (selected : task_settings)
 : option (admitted_fork_selection parent value) :=
 match Bool.bool_dec (WorkspaceBinding.selection_available selected value) true with
 | right _ => None
 | left available =>
   match fork_selection_fixed parent selected value as allowed return
     fork_selection_fixed parent selected value = allowed -> option (admitted_fork_selection parent value) with
   | true => fun proof => Some (AdmittedForkSelection parent value selected proof available)
   | false => fun _ => None end eq_refl
 end.
(* A fork selects child settings; the retained parent's execution contract and operations stay its own. *)
Definition fork_message_call_ids (message : Domain.message) : list string :=
 match message with
 | FunctionCall invocation | OperationResult _ invocation _ _
 | HookReceipt _ invocation _ _ | ApprovalReceipt _ _ invocation _
 | ToolReceipt _ _ invocation _ _ | ForkReceipt _ invocation _ => [call_id invocation]
 | FunctionOutput identity _ _ | FunctionProgress identity _ _ _ | InheritedCall _ identity _ _ => [identity]
 | _ => [] end.
Definition fork_call_ids (task : Domain.task) : list string :=
 flat_map fork_message_call_ids (task_history task) ++
 map call_id (History.pending_invocations (task_activity task)) ++
 map (fun operation => call_id (operation_call operation)) (task_operations task).
Definition manual_fork_identity (ticket : N) (task : Domain.task) : string :=
 FreshNames.fresh_name ("manual-fork-" ++ number_text ticket ++ "-") (fork_call_ids task).

Definition fork_result (entry : fork_entry) (origin:fork_settings_origin) (id : N) (count : TaskConstraints.fork_count)
 (messages : list content) (settings : option settings_request) (value : world) :=
 match TaskScope.select id value with
 | None => CommandResult.refuse "task_not_found" "The parent task does not exist"
 | Some target => let task := TaskScope.selected target in
   if fork_parent_ready entry task &&
    TaskConstraints.fork_count_fits count (contract_max_fork (task_contract task)) &&
    TaskConstraints.fork_messages_valid count (List.length messages) &&
    ancestors_fit (id :: task_lineage task) count value then
    CommandResult.bind (admit_input target) (fun _ =>
    match resolve_settings (task_current_profile task) settings (fork_settings_base origin task value) value with
    | None => CommandResult.refuse "invalid_settings" "Child settings do not resolve to a current workspace"
    | Some selected => match admit_fork_selection task value selected with
      | None => if fork_selection_fixed task selected value then
          CommandResult.refuse "worktree_unavailable" "The selected workspace belongs to an unavailable managed worktree"
        else CommandResult.refuse "cloud_workspace_fixed" "A cloud task keeps its bound workspace; forks inherit that environment"
      | Some selection =>
      let selected := fork_selected task value selection in
      if match entry with ManualFork => false | AcceptedNativeFork _ _ =>
        negb (Workspace.may_delegate selected (task_current_settings task) && no_resource_observation settings) end then
       CommandResult.Rejected (start_refusal NativeForkEntry AuthorityExpansion) else
      let '(invocation,retained) := match entry with
       | AcceptedNativeFork invocation _ => (invocation,value)
       | ManualFork =>
         let '(ticket, allocated) := allocate_identity TaskTicket value in
         let invocation := Call (manual_fork_identity ticket task) "fork_task"
           (JObject [("child_count",number count);("messages",JArray (map content_json messages))]) InitialAttempt in
         (invocation,with_ticket (world_next_ticket allocated) (TaskChange.interpret (TaskChange.Plan value target
           [TaskChange.AppendHistory [FunctionCall invocation; ForkReceipt id invocation 0]; TaskChange.ChangePhase WantsModel])))
       end in
      let children := fork_children (N.to_nat count) id
        (match entry with ManualFork => append_history [FunctionCall invocation] task | _ => task end)
        messages selected entry invocation retained in
      CommandResult.Accepted (CommandResult.Change (JObject [("children", JArray (map (fun offset => number (next_task value + N.of_nat offset)) (seq 0 (N.to_nat count))))]) children [])
      end
    end)
   else CommandResult.Rejected (start_refusal NativeForkEntry InvalidForkRequest)
 end.
Definition open_side (id : N) (contents : content) (value : world) :=
 CommandResult.decide value
 (match TaskScope.select id value with
 | None => CommandResult.refuse "task_not_found" "The parent task does not exist"
 | Some reference => let task := TaskScope.selected reference in
   if String.eqb (task_status task) "archived" then
     CommandResult.refuse "side_unavailable" "Archived tasks cannot create a side conversation"
   else if ancestors_fit (id :: task_lineage task) 1 value then
     CommandResult.map (fun _ =>
       CommandResult.Change (JObject [("task_id", number (next_task value))])
         (append_task (fork_child (next_task value) id task (side_input contents) (task_current_settings task) true) value) [])
       (admit_input reference)
   else CommandResult.refuse "side_unavailable" "The parent task has no remaining descendant capacity"
 end).
Definition execution_reasoning (effort : option string) (current : profile) :=
 match effort with
 | Some value => if String.eqb value "default" then Some (with_reasoning (profile_default current) current)
   else selected_reasoning effort current
 | None => selected_reasoning effort current end.

Definition configure_execution (id : N)
 (name reasoning : option string)
 (sandbox_source : option (D.denote sandbox_patch_declaration))
 (approval_source : option (D.denote approval_declaration)) (value : world) :=
 match TaskScope.select id value with
 | None => reject "task_not_found" "The target task does not exist" value
 | Some target => let task := TaskScope.selected target in
   let current := task_current_settings task in
   let model := match name with
    | None => Some (task_current_profile task)
    | Some name => find_profile name (environment_profiles (world_environment value)) end in
   match model with
   | None => refuse_start Configuration UnknownProfile value
   | Some profile =>
     (* Omitted fields retain the captured settings rather than re-resolving defaults. *)
     match match approval_source with
      | None => Some (settings_approval current)
      | Some source => approval_of_values profile (environment_profiles (world_environment value)) source end with
     | None => refuse_start Configuration InvalidPolicy value
     | Some approval => match execution_reasoning reasoning profile with
       | None => refuse_start Configuration InvalidReasoning value
       | Some chosen =>
           let sandbox := match sandbox_source with
             | None => settings_sandbox current
             | Some source => sandbox_patch_of_values (settings_sandbox current) source end in
           if quiescent task && negb (String.eqb (task_status task) "archived") then
           let settings := WorkspaceBinding.normalize_settings
            (Settings (settings_workspace current) (settings_project current) sandbox approval
              (settings_guidance current) (settings_worktree current) (settings_resource current)
              (settings_realtime_context current)) value in
           (* The wire approval DTO names its reviewer. An explicit selection can replace
              the frozen profile behind that same key, so wire equality is insufficient. *)
           let same := Domain.same_profile chosen (task_current_profile task) &&
             Json.equal (settings_json settings) (settings_json current) &&
             same_approval (settings_approval settings) (settings_approval current) in
           let receipt := if same then None else
             Some [SettingsMessage settings (profile_key chosen) (profile_reasoning chosen)] in
           accept JNull
            (TaskChange.configure target chosen settings receipt)
            (if same then [] else [ResetModelSession id])
           else reject "task_busy" "Execution settings require a quiescent unarchived task" value
       end
     end
   end
 end.
