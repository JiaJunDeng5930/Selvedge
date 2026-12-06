From Stdlib Require Import String List NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Foundation Require IndexedRegistry IndexedRegistryProofs.
From Selvedge.Programming Require Import RequestEnvelope.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
From Selvedge.Kernel Require Import Numbers Domain WorkspaceBackend ModelRequest.
From Selvedge.Kernel Require ProjectRegistry TaskRegistry.
From Selvedge.Features Require Import Domain CompactionTypes.
From Selvedge.Features Require State.
From Selvedge.Programming Require Import RequestTypes.
Import ListNotations.

Module Feature := Selvedge.Features.Domain.

Definition title_unissued (titles : IndexedRegistry.Slots.t Feature.title_state) (id : N) :=
 match IndexedRegistry.Slots.find (IndexedRegistry.key id) titles with
 | Some _ => false | None => true end.

Record world := World {
 world_sequence : N;
 world_task_registry : TaskRegistry.t;
 world_next_ticket : N;
 world_environment : environment;
 world_project_registry : ProjectRegistry.t;
 world_features : Selvedge.Features.Domain.state
}.
Definition initial := World 0 TaskRegistry.empty 0 empty_environment ProjectRegistry.empty Selvedge.Features.Domain.initial.
Definition world_projects value := ProjectRegistry.contents (world_project_registry value).
Definition find_project id value := ProjectRegistry.lookup id (world_project_registry value).
Definition next_project value := ProjectRegistry.next (world_project_registry value).
Definition next_project_order value := ProjectRegistry.next_order (world_project_registry value).
Definition task_rows (value : world) := TaskRegistry.rows (world_task_registry value).
Definition world_tasks (value : world) := IndexedRegistry.contents (task_rows value).
Definition active_tasks (value : world) :=
 TaskRegistry.selected_entries (TaskRegistry.active (world_task_registry value)).
Definition runnable_tasks (value : world) :=
 TaskRegistry.selected_entries (TaskRegistry.runnable (world_task_registry value)).
Definition side_tasks (value : world) :=
 TaskRegistry.selected_entries (TaskRegistry.side_conversations (world_task_registry value)).
Definition plugin_tasks (value : world) :=
 TaskRegistry.selected_entries (TaskRegistry.notification_recipients (world_task_registry value)).
Definition title_tasks (value : world) :=
 TaskRegistry.selected_entries (TaskRegistry.title_requests (world_task_registry value)).
Definition with_sequence (replacement : N) (value : world) :=
 set world_sequence (fun _ => replacement) value.
Definition with_task_registry (replacement : TaskRegistry.t) (value : world) :=
 set world_task_registry (fun _ => replacement) value.
Definition with_tasks (replacement : list task) (value : world) :=
 with_task_registry (TaskRegistry.from_list (title_unissued (Feature.feature_titles (world_features value))) replacement) value.
Definition with_ticket (replacement : N) (value : world) :=
 set world_next_ticket (fun _ => replacement) value.
Definition with_environment (replacement : environment) (value : world) :=
 set world_environment (fun _ => replacement) value.
Definition put_project id project :=
 set world_project_registry (ProjectRegistry.put id project).
Definition append_project project :=
 set world_project_registry (ProjectRegistry.append project).
Lemma find_project_after_put id value previous replacement :
 find_project id value = Some previous ->
 find_project id (put_project id replacement value) = Some replacement.
Proof.
 intro Found. unfold find_project, ProjectRegistry.lookup in Found.
 unfold find_project, put_project. cbv [set]. cbn [world_project_registry].
 unfold ProjectRegistry.put, ProjectRegistry.lookup. rewrite Found.
 apply IndexedRegistryProofs.lookup_put_present.
 apply (IndexedRegistry.filled (ProjectRegistry.rows (world_project_registry value)) id).
 now exists previous.
Qed.
Definition with_features (replacement : Selvedge.Features.Domain.state) (value : world) :=
 set world_features (fun _ => replacement) value.

Definition with_title_features (id : N) (replacement : Feature.state) (value : world) :=
 let table := world_task_registry value in
 let requests := IndexedRegistry.Slots.remove (IndexedRegistry.key id) (TaskRegistry.title_requests table) in
 with_task_registry (TaskRegistry.with_title_requests requests table)
  (with_features replacement value).
Inductive identity_space := TaskTicket | ConnectionIdentity.
Definition next_identity (space : identity_space) (before : world) :=
 match space with
 | TaskTicket => world_next_ticket before
 | ConnectionIdentity => Selvedge.Features.Domain.sharing_next
     (Selvedge.Features.Domain.feature_sharing (world_features before)) end.
Definition allocate_identity (space : identity_space) (before : world) : N * world :=
 let identity := next_identity space before in
 (identity, match space with
 | TaskTicket => with_ticket (N.succ identity) before
 | ConnectionIdentity => with_features
   (Selvedge.Features.State.with_sharing
     (set Selvedge.Features.Domain.sharing_next (fun _ => N.succ identity)
       (Selvedge.Features.Domain.feature_sharing (world_features before)))
     (world_features before)) before end).

Definition find_task (id : N) (value : world) := IndexedRegistry.lookup id (task_rows value).
Definition put_task (id : N) (replacement : task) (value : world) :=
 with_task_registry (TaskRegistry.replace_if_present (title_unissued (Feature.feature_titles (world_features value)) id)
   id replacement (world_task_registry value)) value.
Definition edit_active_tasks (edit : N -> task -> option task) (value : world) :=
 IndexedRegistry.Slots.fold (fun address task current =>
   let id := N.pred (N.pos address) in
   match edit id task with Some replacement => put_task id replacement current | None => current end)
  (TaskRegistry.active (world_task_registry value)) value.
Definition next_task (value : world) := IndexedRegistry.next (task_rows value).
Definition append_task (task : task) (value : world) :=
 with_task_registry (TaskRegistry.append (title_unissued (Feature.feature_titles (world_features value)) (next_task value))
   task (world_task_registry value)) value.
Definition append_tasks (tasks : list task) (value : world) :=
 with_task_registry (TaskRegistry.extend (title_unissued (Feature.feature_titles (world_features value)))
   tasks (world_task_registry value)) value.

Lemma find_task_as_list id value :
 find_task id value = registry_at id (world_tasks value).
Proof. symmetry; apply IndexedRegistryProofs.contents_lookup. Qed.
Lemma next_task_as_list value :
 next_task value = N.of_nat (List.length (world_tasks value)).
Proof. symmetry; apply IndexedRegistryProofs.contents_length. Qed.
Lemma world_tasks_replaced tasks value : world_tasks (with_tasks tasks value) = tasks.
Proof.
 change (IndexedRegistry.contents (TaskRegistry.rows (TaskRegistry.extend
   (title_unissued (Feature.feature_titles (world_features value))) tasks TaskRegistry.empty)) = tasks).
 rewrite TaskRegistry.rows_extend. apply IndexedRegistryProofs.contents_from_list.
Qed.
Lemma world_tasks_updated id task value :
 world_tasks (put_task id task value) = replace id task (world_tasks value).
Proof.
 change (IndexedRegistry.contents (TaskRegistry.rows (TaskRegistry.replace_if_present
   (title_unissued (Feature.feature_titles (world_features value)) id) id task (world_task_registry value))) =
   replace id task (world_tasks value)).
 rewrite TaskRegistry.rows_replace. apply IndexedRegistryProofs.contents_put.
Qed.
Lemma world_tasks_appended task value :
 world_tasks (append_task task value) = world_tasks value ++ [task].
Proof. apply IndexedRegistryProofs.contents_append. Qed.
Lemma world_tasks_extended tasks value :
 world_tasks (append_tasks tasks value) = world_tasks value ++ tasks.
Proof.
 change (IndexedRegistry.contents (TaskRegistry.rows (TaskRegistry.extend
   (title_unissued (Feature.feature_titles (world_features value))) tasks (world_task_registry value))) =
   world_tasks value ++ tasks).
 rewrite TaskRegistry.rows_extend. apply IndexedRegistryProofs.fold_append_contents.
Qed.
Inductive execution_access := DefaultAccess | ElevatedAccess.
Inductive effect :=
| ObserveContext (task_id ticket : N) (source : ModelRequest.Source.t)
| RequestModel (request : ModelRequest.t)
| RequestReasoning (task_id ticket : N) (source : ModelRequest.Source.t)
| ExecuteTool (task_id ticket operation_id : N) (tool : tool) (call : call) (settings : task_settings) (access : execution_access)
| RequestApproval (task_id ticket : N) (profile : profile) (call : call) (task : task)
| CheckTool (task_id ticket : N) (plugin : json) (tool : tool) (call : call)
| CheckResult (task_id ticket operation_id : N) (plugin : json) (call : call) (value : json) (error : bool)
| ResetModelSession (task_id : N)
| CancelTask (task_id : N)
| CancelTicket (task_id ticket : N)
| ContinueScheduling
| CreateWorktree (task_id : N) (source_root : string) (workspace : workspace) (backend : WorkspaceBackend.backend)
| ArchiveWorktree (task_id : N) (source_root root : string) (backend : WorkspaceBackend.backend) (environment : option string)
| RequestFeature (request : RequestTypes.packet)
| CancelConnectionJob (operation_id : N)
| MaintainContext (request : Selvedge.Features.CompactionTypes.effect).

Record decision := Decision {
 decision_world : world;
 decision_reply : json;
 decision_effects : list effect
}.
Definition success (value : json) := JObject [("ok"%string, JBool true); ("result"%string, value)].
Definition failure (code reason : string) := JObject [("ok"%string,JBool false);
 ("error"%string,JObject [("code"%string,JString code);("message"%string,JString reason)])].
Definition reject (code reason : string) (value : world) :=
 Decision value (failure code reason) [].
Definition accept (result : json) (value : world) (effects : list effect) :=
 Decision value (success result) effects.

Definition ignored (value : world) := accept JNull value [].
