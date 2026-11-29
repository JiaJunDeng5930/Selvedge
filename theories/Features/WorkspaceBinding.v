From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Registry.
From Selvedge.Programming Require Import Receiver.
From Selvedge.Kernel Require Import Numbers Domain State WorkspaceBackend Workspace.
From Selvedge.Features Require Import Domain.
From Selvedge.Kernel Require TaskRegistry WorkspaceUses.
From Selvedge.Foundation Require DependencyIndex KeyedScope.
Import ListNotations.
Open Scope string_scope.

Definition receiver := Receiver.field world_features
 (Receiver.field Selvedge.Features.Domain.feature_worktrees
   (Receiver.keyed Selvedge.Features.Domain.worktree_task)).
Definition owned := Receiver.read_at receiver.

Definition environment_reference (reference : option N) (value : world) : option (option N) :=
  match reference with
  | None => Some None
  | Some owner => match owned owner value with
    | None => None
    | Some tree => Some (if WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend tree)
      then Some owner else None)
    end
  end.

Definition same_environment (first second : option N) (value : world) :=
  match environment_reference first value, environment_reference second value with
  | Some first, Some second => Workspace.same_resource first second
  | _, _ => false
  end.

Definition inside (root path : string) :=
  String.eqb root path || String.prefix (String.append root "/") path.

(* The task's original execution machine owns the resource, including after
   later workspace configuration of its current settings. *)
Definition worktree_environment (tree : Selvedge.Features.Domain.worktree) (value : world) :=
  match find_task (Selvedge.Features.Domain.worktree_task tree) value with
  | Some task => workspace_environment (settings_workspace (contract_settings (task_contract task)))
  | None => None
  end.
Definition on_worktree_machine (space : workspace) (tree : Selvedge.Features.Domain.worktree) (value : world) :=
  Workspace.same_environment space (ExecutionWorkspace [] None (worktree_environment tree value)).
Definition contains (space : workspace) (tree : Selvedge.Features.Domain.worktree) (value : world) :=
  on_worktree_machine space tree value &&
  match workspace_primary space, Selvedge.Features.Domain.worktree_root tree with
  | Some selected, Some root => inside root selected
  | _, _ => false
  end.

Definition local_at_selection (space : workspace) (value : world) :=
  find (fun tree => negb (WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend tree)) && contains space tree value)
    (Selvedge.Features.Domain.feature_worktrees (world_features value)).

Definition local_owner space value :=
 option_map Selvedge.Features.Domain.worktree_task (local_at_selection space value).
Definition set_resource (settings : task_settings) (owner : option N) :=
 Settings (settings_workspace settings) (settings_project settings) (settings_sandbox settings)
  (settings_approval settings) (settings_guidance settings) (settings_worktree settings)
  owner (settings_realtime_context settings).
Definition bind_local (settings : task_settings) (value : world) :=
 set_resource settings (local_owner (settings_workspace settings) value).

(* Execution consumes the identity retained by selection. *)
Definition resolve (settings : task_settings) (value : world) :=
  match settings_resource settings with
  | Some owner => owned owner value
  | None => None
  end.

Definition for_task (id : N) (value : world) :=
  match find_task id value with
  | Some task => resolve (task_current_settings task) value
  | None => None
  end.

Definition cloud_settings (settings : task_settings) :=
  Settings (settings_workspace settings) (settings_project settings) (Sandbox WorkspaceWrite true)
    FullAccess (settings_guidance settings) (settings_worktree settings) (settings_resource settings) (settings_realtime_context settings).

Definition normalize_settings (settings : task_settings) (value : world) :=
  match resolve settings value with
  | Some tree => if WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend tree)
    then cloud_settings settings else settings
  | None => settings
  end.

Definition resource_json := Selvedge.Features.Domain.resource_json.

Definition execution (settings : task_settings) (value : world) :=
  match resolve settings value with Some tree => resource_json tree | None => JNull end.

Definition reference_execution (owner : option N) (value : world) :=
 Selvedge.Features.Domain.reference_execution owner (world_features value).
Definition within_resource (space : workspace) (tree : Selvedge.Features.Domain.worktree) :=
  match Selvedge.Features.Domain.worktree_root tree with
  | Some root => forallb (inside root) (workspace_roots space)
  | None => false end.
Definition tree_ready (tree : Selvedge.Features.Domain.worktree) :=
 match Selvedge.Features.Domain.worktree_phase tree with
 | Selvedge.Features.Domain.TreeReady _ _ => true | _ => false end.
Definition resource_ready (space : workspace) (owner : option N) (value : world) :=
  match owner with
  | None => true
  | Some id => match owned id value with
    | Some tree =>
      (* Cloud roots share one remote filesystem. A local managed checkout owns
         the primary root while the task can retain independent secondary roots. *)
      tree_ready tree &&
      (if WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend tree)
       then within_resource space tree else contains space tree value)
    | None => false end end.
Definition settings_execution_ready (settings : task_settings) (value : world) :=
 let space := settings_workspace settings in
 match settings_resource settings with
 | Some owner => resource_ready space (Some owner) value
 | None => true
 end.
Definition execution_ready (id : N) (value : world) :=
 match find_task id value with
 | Some task => settings_execution_ready (task_current_settings task) value
 | None => true end.
Lemma missing_resource_is_not_executable settings owner value :
 settings_resource settings = Some owner -> owned owner value = None ->
 settings_execution_ready settings value = false.
Proof.
 intros Referenced Missing. unfold settings_execution_ready. rewrite Referenced.
 unfold resource_ready. now rewrite Missing.
Qed.
Lemma ready_settings_only_use_ready_tree settings value tree :
 settings_execution_ready settings value = true ->
 resolve settings value = Some tree ->
 tree_ready tree = true.
Proof.
 unfold settings_execution_ready, resolve.
 destruct (settings_resource settings) as [owner|].
 - unfold resource_ready. destruct (owned owner value) as [resolved|]; try discriminate.
   intros Ready Bound. inversion Bound; subst. now apply Bool.andb_true_iff in Ready as [Ready _].
 - intros _ Impossible. discriminate.
Qed.
Theorem an_unmanaged_selection_stays_unmanaged settings value :
 settings_resource settings = None -> resolve settings value = None.
Proof. unfold resolve. now intros ->. Qed.
Theorem local_execution_uses_the_original_selection settings selection_time execution_time :
 resolve (bind_local settings selection_time) execution_time =
 match local_owner (settings_workspace settings) selection_time with
 | Some owner => owned owner execution_time | None => None end.
Proof. reflexivity. Qed.
Definition cloud_intersects (space : workspace) (tree : Selvedge.Features.Domain.worktree) :=
  negb (Workspace.on_shared_environment space) &&
  WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend tree) &&
  match Selvedge.Features.Domain.worktree_root tree with
  | Some root => existsb (inside root) (workspace_roots space)
  | None => false end.
(* This is a workspace selection, not an execution-time lookup. The observed
   choice is retained by the project, task settings and the connection job. *)
Definition select_resource (space : workspace) (value : world) : option (option N) :=
  match filter (cloud_intersects space)
    (Selvedge.Features.Domain.feature_worktrees (world_features value)) with
  | [] => let owner := local_owner space value in
    if resource_ready space owner value then Some owner else None
  | [tree] => let owner := Some (Selvedge.Features.Domain.worktree_task tree) in
    if resource_ready space owner value then Some owner else None
  (* DEFENSE: Two cloud instances can expose the same path. A path selection
     cannot choose between them, or combine roots from different environments. *)
  | _ => None end.

(* An explicit directory can still belong to the already selected environment.
   Keep that identity instead of interpreting its path on the local host. *)
Definition select_bound_workspace (base selected : task_settings) (value : world)
 : option task_settings :=
 match settings_resource base with
 | None => Some (bind_local selected value)
 | Some owner => match owned owner value with
   | None => Some (bind_local selected value)
   | Some tree =>
     if cloud_intersects (settings_workspace selected) tree then
       (* DEFENSE: A native request can combine an observed cloud root and a
          local project root; one execution cannot span both environments. *)
       if within_resource (settings_workspace selected) tree then
         Some (set_resource selected (Some owner))
       else None
     else Some (bind_local selected value)
   end
 end.

Lemma resolve_owned : forall settings value owner tree,
  settings_resource settings = Some owner ->
  owned owner value = Some tree -> resolve settings value = Some tree.
Proof.
  intros settings value owner tree reference found.
  unfold resolve. rewrite reference, found. reflexivity.
Qed.

Definition workspace_available (space:workspace) (value:world) := forallb
 (fun tree=>WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend tree) || negb (on_worktree_machine space tree value) ||
 match Selvedge.Features.Domain.worktree_phase tree with Selvedge.Features.Domain.TreeReady _ _=>true | _=>
 match Selvedge.Features.Domain.worktree_root tree with Some root=>negb (existsb (fun path => String.eqb root path || String.prefix (String.append root "/") path) (workspace_roots space)) | None=>true end end)
 (Selvedge.Features.Domain.feature_worktrees (world_features value)).

(** Steering, speech delegation and side returns require a workspace that
    has not failed permanently. Ordinary message submission can still record
    input for a task whose execution is blocked. *)
Definition input_available (current : task) (before : world) :=
 match resolve (task_current_settings current) before with
 | Some tree => match Selvedge.Features.Domain.worktree_phase tree with
   | Selvedge.Features.Domain.TreeCreateFailed _ _ => false | _ => true end
 | None => true end.
Definition binding_available (settings : task_settings) (before : world) :=
 match settings_resource settings with
 | None => true
 | Some owner => match owned owner before with
   | Some tree => match Selvedge.Features.Domain.worktree_phase tree with
     | Selvedge.Features.Domain.TreeCreating (RequestEnvelope.Owned false)
     | Selvedge.Features.Domain.TreeReady _ _ => true
     | _ => false end
   | None => false end end.
Definition selection_available (settings : task_settings) (before : world) :=
 workspace_available (settings_workspace settings) before && binding_available settings before.

Definition archived (task:task) := match task_lifecycle task with Archived _=>true | _=>false end.
Definition any_inside (root:string) (roots:list string) := existsb (inside root) roots.
Definition task_uses_root (root:string) (task:task) :=
 any_inside root (workspace_roots (settings_workspace (contract_settings (task_contract task)))).
Definition job_uses_root (root:string) (job:Selvedge.Features.Domain.connection_job) :=
 match Selvedge.Features.Domain.job_state job with Selvedge.Features.Domain.JobRunning=>
 match Selvedge.Features.Domain.job_resource job with
 | None => any_inside root (workspace_roots (Selvedge.Features.Domain.job_workspace job)) | Some _ => false end | _=>false end.
Definition job_uses_resource (owner : N) (job : Selvedge.Features.Domain.connection_job) :=
 match Selvedge.Features.Domain.job_state job with
 | Selvedge.Features.Domain.JobRunning => Workspace.same_resource (Selvedge.Features.Domain.job_resource job) (Some owner)
 | _ => false end.
Definition job_uses_local_directory root (job : Selvedge.Features.Domain.connection_job) value :=
 match Selvedge.Features.Domain.job_state job,
   environment_reference (Selvedge.Features.Domain.job_resource job) value with
 | Selvedge.Features.Domain.JobRunning, Some None =>
   any_inside root (workspace_roots (Selvedge.Features.Domain.job_workspace job))
 | _,_ => false end.
Definition task_users ids value : list (N * task) :=
 flat_map (fun id => match find_task id value with Some task => [(id,task)] | None => [] end) ids.
Definition resource_tasks owner value :=
 task_users (WorkspaceUses.resource_users owner (TaskRegistry.workspace_uses (world_task_registry value))) value.
Definition directory_tasks machine root value :=
 task_users (WorkspaceUses.directory_users machine root (TaskRegistry.workspace_uses (world_task_registry value))) value.
Lemma resource_task_selected owner id value current :
 find_task id value = Some current ->
 archived current = false ->
 settings_resource (contract_settings (task_contract current)) = Some owner ->
 In (id,current) (resource_tasks owner value).
Proof.
 intros Found Live Bound.
 unfold resource_tasks, task_users. apply in_flat_map. exists id.
 split; [|now rewrite Found; left].
 unfold WorkspaceUses.resource_users. eapply DependencyIndex.lookup_in_members.
 rewrite TaskRegistry.workspace_uses_agree.
 unfold find_task, task_rows in Found. rewrite Found.
 assert (Selected : existsb (Pos.eqb (WorkspaceUses.resource_key owner)) (WorkspaceUses.task_addresses current) = true).
 { apply existsb_exists. exists (WorkspaceUses.resource_key owner). split; [|apply Pos.eqb_refl].
   unfold WorkspaceUses.task_addresses, WorkspaceUses.addresses.
   change (task_archived current = false) in Live. rewrite Live, Bound.
   destruct (settings_project (task_current_settings current)); [right|];
   apply in_or_app; now left; left. }
 now rewrite Selected.
Qed.
Definition job_users key value :=
 KeyedScope.members key (Selvedge.Features.Domain.sharing_job_registry
   (Selvedge.Features.Domain.feature_sharing (world_features value))).
Lemma local_job_selected id job value tree root :
 In (id,job) (Selvedge.Features.Domain.sharing_jobs
   (Selvedge.Features.Domain.feature_sharing (world_features value))) ->
 Selvedge.Features.Domain.job_state job = Selvedge.Features.Domain.JobRunning ->
 Selvedge.Features.Domain.job_resource job = None ->
 on_worktree_machine (Selvedge.Features.Domain.job_workspace job) tree value = true ->
 any_inside root (workspace_roots (Selvedge.Features.Domain.job_workspace job)) = true ->
 In (id,job) (job_users (WorkspaceUses.directory_key (worktree_environment tree value) root) value).
Proof.
 intros Member Running Resource Machine Inside.
 assert (Environment : workspace_environment (Selvedge.Features.Domain.job_workspace job) =
   worktree_environment tree value).
 { unfold on_worktree_machine, Workspace.same_environment in Machine. cbn in Machine.
   destruct (workspace_environment (Selvedge.Features.Domain.job_workspace job)),
     (worktree_environment tree value); try discriminate; [|reflexivity].
   apply String.eqb_eq in Machine. now subst. }
 unfold job_users. apply KeyedScope.contents_select_member; [exact Member|].
 unfold Selvedge.Features.Domain.job_addresses. cbn [snd].
 rewrite Running, Resource, <- Environment. right. now apply WorkspaceUses.directory_address_selected.
Qed.
Lemma resource_job_selected id job value owner :
 In (id,job) (Selvedge.Features.Domain.sharing_jobs
   (Selvedge.Features.Domain.feature_sharing (world_features value))) ->
 Selvedge.Features.Domain.job_state job = Selvedge.Features.Domain.JobRunning ->
 Selvedge.Features.Domain.job_resource job = Some owner ->
 In (id,job) (job_users (WorkspaceUses.resource_key owner) value).
Proof.
 intros Member Running Resource. unfold job_users.
 apply KeyedScope.contents_select_member; [exact Member|].
 unfold Selvedge.Features.Domain.job_addresses. cbn [snd].
 rewrite Running, Resource. now right; left.
Qed.
Definition root_unused (owner:N) (root:string) (value:world) :=
 let resource:=owned owner value in
 let uses:=fun task=>match resource with
 | Some tree=>if WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend tree) then
   Workspace.same_resource (settings_resource (contract_settings (task_contract task))) (Some owner)
   else let settings := contract_settings (task_contract task) in
     on_worktree_machine (settings_workspace settings) tree value &&
     match resolve settings value with
     | Some bound=>negb (WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend bound)) && task_uses_root root task
     | None=>task_uses_root root task end
 | None=>task_uses_root root task end in
 let candidates := match resource with
   | Some tree => if WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend tree)
     then resource_tasks owner value
     else directory_tasks (worktree_environment tree value) root value
   | None => indexed (fun id task=>(id,task)) 0 (world_tasks value)
   end in
 forallb (fun pair=>N.eqb owner (fst pair) || archived (snd pair) || negb (uses (snd pair))) candidates &&
 match resource with Some tree=>if WorkspaceBackend.cloud (Selvedge.Features.Domain.worktree_backend tree) then
 forallb (fun pair=>negb (job_uses_resource owner (snd pair)))
 (job_users (WorkspaceUses.resource_key owner) value) else
 forallb (fun pair=>negb (on_worktree_machine (Selvedge.Features.Domain.job_workspace (snd pair)) tree value && job_uses_local_directory root (snd pair) value))
 (job_users (WorkspaceUses.directory_key (worktree_environment tree value) root) value) &&
 forallb (fun pair=>negb (job_uses_resource owner (snd pair)))
 (job_users (WorkspaceUses.resource_key owner) value)
 | None=>forallb (fun pair=>negb (job_uses_root root (snd pair)))
 (Selvedge.Features.Domain.sharing_jobs (Selvedge.Features.Domain.feature_sharing (world_features value))) end.
Definition bound_tasks_unused (owner : N) (value : world) :=
 forallb (fun entry => N.eqb owner (fst entry) || archived (snd entry) ||
  negb (Workspace.same_resource (settings_resource (contract_settings (task_contract (snd entry)))) (Some owner)))
  (resource_tasks owner value).
Definition archive_allowed (id:N) (value:world) := match owned id value with
 | Some tree=>match Selvedge.Features.Domain.worktree_root tree with
   | Some root=>root_unused id root value
   | None=>match Selvedge.Features.Domain.worktree_phase tree with
     | Selvedge.Features.Domain.TreeCreating _=>bound_tasks_unused id value
     | _=>true end end
 | None=>true end.
