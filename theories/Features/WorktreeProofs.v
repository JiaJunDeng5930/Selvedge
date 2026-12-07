From Selvedge.Kernel Require TaskWake.
From Selvedge.Kernel Require TaskBirth TaskChangeProofs TaskResult.
From Selvedge.Programming Require CommandResult.
From Selvedge.Foundation Require Import RegistryProofs.
From Selvedge.Programming Require Import ReceiverProofs.
From Stdlib Require Import String List Bool NArith Lia.
From Selvedge.Foundation Require Import Json JsonProofs.
From Selvedge.Programming Require Import Schema SchemaProofs.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
From Selvedge.Kernel Require Import Numbers Domain State Codec WorkspaceBackend LifecycleProofs Tasks.
From Selvedge.Features Require Import Domain Worktree WorkspaceBinding Runtime.
Import ListNotations.
Module F:=Selvedge.Features.Domain.

(** The owner coordinate is the address selected by the common keyed receiver. *)
Lemma lookup_has_owner : forall id value tree,
 Worktree.lookup id value = Some tree -> F.worktree_task tree = id.
Proof.
 intros id value tree Found.
 eapply ReceiverProofs.keyed_read_has_address; exact Found.
Qed.
(** Restoring just the registry restores the entire world, including all other
    feature components and the kernel. This subsumes the old per-field frames. *)
Theorem store_changes_only_worktree_registry : forall tree value,
 Selvedge.Kernel.State.with_features
   (set F.feature_worktrees (fun _ => F.feature_worktrees (world_features value))
      (world_features (Worktree.store tree value))) (Worktree.store tree value) = value.
Proof.
 intros tree [sequence tasks ticket environment projects features].
 destruct features; reflexivity.
Qed.
Lemma store_preserves_tasks : forall tree value,
 world_tasks (Worktree.store tree value) = world_tasks value.
Proof. intros tree [sequence tasks ticket environment projects features]; destruct features; reflexivity. Qed.
Lemma completing_one_binding_preserves_other_task owner space guidance id task value other :
 id <> other ->
 find_task other (Worktree.complete_binding owner space guidance (id,task) value) = find_task other value.
Proof.
 intro Other. unfold Worktree.complete_binding.
 destruct (N.eqb owner id || Worktree.archived task); [reflexivity|].
 destruct (Workspace.same_resource (settings_resource (contract_settings (task_contract task))) (Some owner));
   [|reflexivity].
 rewrite !find_task_as_list, world_tasks_updated. now apply registry_replace_other.
Qed.
Lemma completing_bindings_keeps_each_task owner space guidance bindings value id task :
 find_task id value = Some task ->
 exists current, find_task id
   (fold_right (Worktree.complete_binding owner space guidance) value bindings) = Some current.
Proof.
 intro Found. induction bindings as [|[selected candidate] rest [previous Present]]; cbn [fold_right]; [eauto|].
 destruct (N.eq_dec selected id) as [Same|Other].
 - subst selected. unfold Worktree.complete_binding.
   destruct (N.eqb owner id || Worktree.archived candidate); [eauto|].
   destruct (Workspace.same_resource (settings_resource (contract_settings (task_contract candidate))) (Some owner));
     [|eauto].
   eexists. now apply find_put_task with previous.
 - rewrite completing_one_binding_preserves_other_task by exact Other. eauto.
Qed.
Lemma completing_bindings_preserves_the_owner : forall owner space guidance value task,
 find_task owner value = Some task ->
 find_task owner (Worktree.complete_bindings owner space guidance value) = Some task.
Proof.
 intros owner space guidance value task Found.
 unfold Worktree.complete_bindings. rewrite <- fold_left_rev_right.
 generalize (rev (WorkspaceBinding.resource_tasks owner value)) as bindings.
 intro bindings. induction bindings as [|[id candidate] rest IH]; cbn [fold_right]; [exact Found|].
 destruct (N.eq_dec id owner) as [Same|Other].
 - subst id. unfold Worktree.complete_binding. now rewrite N.eqb_refl.
 - rewrite completing_one_binding_preserves_other_task by exact Other. exact IH.
Qed.
Lemma resource_binding_observes_its_task owner id task value :
 In (id,task) (WorkspaceBinding.resource_tasks owner value) ->
 find_task id value = Some task.
Proof.
 unfold WorkspaceBinding.resource_tasks,WorkspaceBinding.task_users.
 intro Member. apply in_flat_map in Member as [selected [_ Current]].
 destruct (find_task selected value) as [candidate|] eqn:Observed; cbn in Current; [|contradiction].
 destruct Current as [Same|[]]. now inversion Same; subst.
Qed.
Theorem setup_initializes_every_live_binding : forall owner id space guidance value task,
 find_task id value = Some task -> id <> owner -> Worktree.archived task = false ->
 settings_resource (contract_settings (task_contract task)) = Some owner ->
 find_task id (Worktree.complete_bindings owner space guidance value) =
 Some (Worktree.install_workspace (task_lifecycle task) space guidance task).
Proof.
 intros owner id space guidance value task Found Other Live Bound.
 unfold Worktree.complete_bindings. rewrite <- fold_left_rev_right.
 remember (rev (WorkspaceBinding.resource_tasks owner value)) as bindings eqn:Bindings.
 assert (Selected : In (id,task) bindings).
 { subst bindings. apply (proj1 (in_rev _ _)). now apply WorkspaceBinding.resource_task_selected. }
 assert (Original : forall candidate, In (id,candidate) bindings -> candidate = task).
 { subst bindings. intros candidate Member. apply (proj2 (in_rev _ _)) in Member.
   apply resource_binding_observes_its_task in Member. congruence. }
 clear Bindings. revert Selected Original.
 induction bindings as [|[candidate_id candidate] rest IH]; intros Selected Original; [contradiction|].
 cbn [fold_right].
 destruct (N.eq_dec candidate_id id) as [Same|Different].
 - subst candidate_id. assert (candidate = task) by (apply Original; now left). subst candidate.
   unfold Worktree.complete_binding.
   assert (Different : N.eqb owner id = false) by (apply N.eqb_neq; congruence).
   rewrite Different, Live, Bound. unfold Workspace.same_resource. rewrite N.eqb_refl.
   destruct (completing_bindings_keeps_each_task owner space guidance rest value id task Found) as [current Present].
   now apply find_put_task with current.
 - rewrite completing_one_binding_preserves_other_task by exact Different.
   apply IH.
   + destruct Selected as [Same|Tail]; [now inversion Same|exact Tail].
   + intros current Member. apply Original. now right.
Qed.
(** The callback language requires an explicit primary directory. Guidance
    must additionally refer to that selected directory. *)
Theorem created_completion_rejects_other_directory_guidance : forall address fields guidance,
 Guidance.of_values (fst (snd (snd fields))) = Some guidance ->
 Codec.guidance_member (Worktree.completed_workspace (fst (snd fields))) guidance = false ->
 Worktree.decode_creation_completion (existT _ true (address,fields)) = None.
Proof.
 intros address [root [space [instructions []]]] guidance Observed Mismatch.
 cbn [fst snd] in Observed,Mismatch.
 unfold Worktree.decode_creation_completion,Worktree.creation_from_values; cbn beta iota zeta delta [fst snd].
 rewrite Observed.
 rewrite Mismatch.
 now rewrite andb_false_r.
Qed.
(** Completion selects the host-observed settings independently for the frozen
    contract and the task's current execution settings. *)
Lemma completed_task_contract_settings : forall space guidance task,
 Selvedge.Kernel.Domain.contract_settings
   (Selvedge.Kernel.Domain.task_contract (Worktree.completed_task space guidance task)) =
 Worktree.selected_settings
   (Worktree.selected_workspace (Worktree.primary space)
      (Selvedge.Kernel.Domain.settings_workspace
        (Selvedge.Kernel.Domain.contract_settings
          (Selvedge.Kernel.Domain.task_contract task)))) guidance
   (Selvedge.Kernel.Domain.contract_settings (Selvedge.Kernel.Domain.task_contract task)).
Proof.
 intros space guidance task. unfold Worktree.completed_task, Worktree.install_workspace.
 unfold TaskWake.promote. rewrite (proj1 (TaskChangeProofs.field_changes_keep_the_immutable_task_identity _ _)); reflexivity.
Qed.
Lemma completed_task_current_settings : forall space guidance task,
 Selvedge.Kernel.Domain.task_current_settings (Worktree.completed_task space guidance task) =
 Worktree.selected_settings space guidance (Selvedge.Kernel.Domain.task_current_settings task).
Proof.
 intros space guidance task. unfold Worktree.completed_task, Worktree.install_workspace.
 unfold TaskWake.promote. rewrite (proj2 (TaskChangeProofs.field_changes_keep_execution_configuration _ _)); reflexivity.
Qed.
(** Host jobs hold local roots. A frozen cloud selection is a different resource
    even when its path text is identical. *)
Theorem running_connection_job_blocks_local_archive : forall owner root value tree id job,
 Worktree.lookup owner value=Some tree -> F.worktree_backend tree=WorkspaceBackend.Local ->
 In (id,job) (F.sharing_jobs (F.feature_sharing (world_features value))) ->
 F.job_state job=F.JobRunning -> F.job_resource job=None ->
 WorkspaceBinding.on_worktree_machine (F.job_workspace job) tree value=true ->
 WorkspaceBinding.any_inside root (workspace_roots (F.job_workspace job))=true ->
 Worktree.root_unused owner root value=false.
Proof.
 intros owner root value tree id job found backend member running resource machine uses.
 apply Bool.not_true_is_false. intro available.
 unfold Worktree.root_unused, WorkspaceBinding.root_unused in available; unfold Worktree.lookup in found. rewrite found,backend in available.
 apply Bool.andb_true_iff in available as [_ jobs].
 apply Bool.andb_true_iff in jobs as [jobs _].
 apply forallb_forall with (x:=(id,job)) in jobs;
  [|eapply WorkspaceBinding.local_job_selected; eassumption].
 cbn in jobs. unfold WorkspaceBinding.job_uses_local_directory, WorkspaceBinding.environment_reference in jobs.
 rewrite machine,running,resource,uses in jobs. discriminate.
Qed.
(** A frozen borrower holds the owner's cloud resource regardless of path text
    or whether the owner later changes its current task settings. *)
Theorem frozen_cloud_borrower_blocks_archive : forall owner root value tree id task,
 Worktree.lookup owner value=Some tree -> F.worktree_backend tree=WorkspaceBackend.TencentCvm ->
 find_task id value = Some task ->
 id<>owner -> Worktree.archived task=false ->
 settings_resource (contract_settings (task_contract task))=Some owner ->
 Worktree.root_unused owner root value=false.
Proof.
 intros owner root value tree id task found backend member other live reference.
 unfold Worktree.archived in live.
 apply Bool.not_true_is_false. intro available.
 unfold Worktree.root_unused, WorkspaceBinding.root_unused in available; unfold Worktree.lookup in found. rewrite found,backend in available.
 apply Bool.andb_true_iff in available as [tasks _].
 apply forallb_forall with (x:=(id,task)) in tasks;
  [|eapply WorkspaceBinding.resource_task_selected; eassumption].
 cbn in tasks. assert (different:N.eqb owner id=false) by (apply N.eqb_neq;congruence).
 rewrite different,live,reference in tasks. unfold Workspace.same_resource in tasks.
 rewrite N.eqb_refl in tasks. discriminate.
Qed.
Theorem shared_archive_emits_no_io : forall tree value root,
 F.worktree_root tree=Some root ->
 Worktree.root_unused (F.worktree_task tree) root value=false ->
 decision_effects (Worktree.archive_tree tree value)=[].
Proof. intros. unfold Worktree.archive_tree. rewrite H,H0. reflexivity. Qed.

(** The public query follows the controlled binding, including inherited
    bindings. It does not select a resource merely because paths coincide. *)
Theorem bound_resource_is_observed : forall payload caller value task owner tree,
 find_task (Selvedge.Generated.Commands.read_worktree_task_id payload) value=Some task ->
 settings_resource (task_current_settings task)=Some owner ->
 WorkspaceBinding.owned owner value=Some tree ->
 Worktree.handle_read_worktree payload caller value=
 success (Worktree.observed_worktree value tree).
Proof.
 intros payload caller value task owner tree found reference resource.
 unfold Worktree.handle_read_worktree. rewrite found. unfold Worktree.effective, WorkspaceBinding.for_task.
 rewrite found. rewrite (WorkspaceBinding.resolve_owned _ _ _ _ reference resource). reflexivity.
Qed.
Theorem unknown_task_has_no_binding : forall payload caller value,
 find_task (Selvedge.Generated.Commands.read_worktree_task_id payload) value=None ->
 exists code reason,
 Worktree.handle_read_worktree payload caller value=
 failure code reason.
Proof. intros; unfold Worktree.handle_read_worktree; rewrite H; do 2 eexists; reflexivity. Qed.

(** Cloud fork admission runs before the ordinary settings selection. Both
    workspace and project overrides are rejected by the actual feature guard. *)
Theorem cloud_fork_selection_retains_its_environment : forall parent value selected,
 WorkspaceBinding.resolve (task_current_settings parent) value = Some selected ->
 WorkspaceBackend.cloud (F.worktree_backend selected) = true ->
 forall admission : Tasks.admitted_fork_selection parent value,
 Workspace.same_resource (settings_resource (Tasks.fork_selected parent value admission)) (Some (F.worktree_task selected)) = true /\
 Json.equal (workspace_json (settings_workspace (Tasks.fork_selected parent value admission)))
   (workspace_json (settings_workspace (task_current_settings parent))) = true /\
 Workspace.same_resource (settings_project (Tasks.fork_selected parent value admission))
   (settings_project (task_current_settings parent)) = true.
Proof.
 intros parent value selected Found Cloud admission.
 pose proof (Tasks.fork_environment_fixed parent value admission) as Fixed.
 unfold Tasks.fork_selection_fixed in Fixed. rewrite Found, Cloud in Fixed.
 repeat rewrite andb_true_iff in Fixed. tauto.
Qed.
Theorem archiving_local_workspace_is_unavailable : forall space value tree root target,
 In tree (F.feature_worktrees (world_features value)) ->
 F.worktree_backend tree=WorkspaceBackend.Local ->
 F.worktree_phase tree=F.TreeArchiving (RequestEnvelope.Owned (root,target)) ->
 WorkspaceBinding.any_inside root (workspace_roots space)=true ->
 WorkspaceBinding.on_worktree_machine space tree value=true ->
 Worktree.workspace_available space value=false.
Proof.
 intros space value tree root target member backend phase uses machine.
 apply Bool.not_true_is_false. intro available.
 unfold Worktree.workspace_available,WorkspaceBinding.workspace_available in available.
 apply forallb_forall with (x:=tree) in available; [|exact member].
 rewrite backend,machine,phase in available. cbn [WorkspaceBackend.cloud] in available.
 unfold F.worktree_root in available. unfold WorkspaceBinding.any_inside,Worktree.inside, WorkspaceBinding.inside in uses.
 rewrite phase,uses in available. discriminate.
Qed.

Theorem inherited_cloud_policy_is_full_access : forall settings value tree,
 WorkspaceBinding.resolve settings value=Some tree ->
 F.worktree_backend tree=WorkspaceBackend.TencentCvm ->
 settings_sandbox (WorkspaceBinding.normalize_settings settings value)=Sandbox WorkspaceWrite true /\
 settings_approval (WorkspaceBinding.normalize_settings settings value)=FullAccess.
Proof.
 intros settings value tree bound backend.
 unfold WorkspaceBinding.normalize_settings. rewrite bound,backend. split;reflexivity.
Qed.
Theorem mismatched_cloud_project_is_rejected : forall before settings,
 Worktree.project_primary_matches settings before=false ->
 Worktree.resource_error before settings Worktree.ProvisionCloud<>None.
Proof. intros; unfold Worktree.resource_error; cbn [WorkspaceBackend.cloud]; rewrite H; discriminate. Qed.

(** The scheduler predicate used by Kernel.Packet excludes all non-ready
    managed environments, including a borrower's inherited resource. *)
Theorem admitted_scheduler_requires_ready_binding : forall id value tree,
 Runtime.can_schedule_task id value=true ->
 WorkspaceBinding.for_task id value=Some tree ->
 exists root target,F.worktree_phase tree=F.TreeReady root target.
Proof.
 intros id value tree admitted bound.
 unfold Runtime.can_schedule_task,Worktree.execution_ready,WorkspaceBinding.execution_ready in admitted.
 apply Bool.andb_true_iff in admitted as [ready _].
 unfold WorkspaceBinding.for_task in bound.
 destruct (find_task id value) as [task|] eqn:Found; [|discriminate].
 apply (WorkspaceBinding.ready_settings_only_use_ready_tree _ _ _ ready) in bound.
 unfold WorkspaceBinding.tree_ready in bound.
 destruct (F.worktree_phase tree);try discriminate; eauto.
Qed.

(** Starting an environment binds the owner before any physical preparation
    completes. The real scheduler therefore cannot execute in the source
    workspace while the managed resource is still being created. *)
Local Lemma provisioned_birth_binds_pending_owner : forall backend before task,
 let owner:=next_task before in
 let prepared:=Worktree.resource_task owner backend task in
 let tree:=F.Worktree owner (Worktree.primary (settings_workspace (task_current_settings prepared)))
   (F.TreeCreating (RequestEnvelope.Owned false)) backend in
 let staged:=Worktree.store tree (append_task prepared before) in
 Worktree.lookup owner staged=Some tree /\
 WorkspaceBinding.for_task owner staged=Some tree /\
 Runtime.can_schedule_task owner staged=false.
Proof.
 intros backend before task owner prepared tree staged.
 assert (owned:Worktree.lookup owner staged=Some tree).
 { unfold staged. change (Worktree.lookup (F.worktree_task tree)
     (Worktree.store tree (append_task prepared before))=Some tree).
   apply ReceiverProofs.installed; exact I. }
 assert (selected:find_task owner staged=Some prepared).
 { unfold staged. rewrite find_task_as_list, store_preserves_tasks,task_creation_never_rewrites_existing_history.
   unfold owner. rewrite next_task_as_list.
   apply Selvedge.Foundation.RegistryProofs.registry_lookup_at_appended_index. }
 assert (bound:WorkspaceBinding.for_task owner staged=Some tree).
 { unfold WorkspaceBinding.for_task. rewrite selected. unfold WorkspaceBinding.resolve.
   assert (reference:settings_resource (task_current_settings prepared)=Some owner).
   { unfold prepared,Worktree.resource_task,Worktree.resource_settings; destruct task; reflexivity. }
   rewrite reference. exact owned. }
 split; [exact owned|]. split; [exact bound|].
 unfold Runtime.can_schedule_task,Worktree.execution_ready,WorkspaceBinding.execution_ready,
   WorkspaceBinding.settings_execution_ready. rewrite selected.
 assert (Reference : settings_resource (task_current_settings prepared) = Some owner).
 { unfold prepared,Worktree.resource_task,Worktree.resource_settings; destruct task; reflexivity. }
 rewrite Reference. unfold WorkspaceBinding.resource_ready.
 unfold Worktree.lookup in owned. rewrite owned. reflexivity.
Qed.
Theorem successful_initialization_binds_pending_owner : forall backend before start
 (admitted:Worktree.resource_error before (Tasks.start_settings start)
   (match backend with WorkspaceBackend.Local=>Worktree.ProvisionLocal
    | WorkspaceBackend.TencentCvm=>Worktree.ProvisionCloud end)=None),
 let plan:=Worktree.PlannedStart start
   (match backend with WorkspaceBackend.Local=>Worktree.ProvisionLocal
    | WorkspaceBackend.TencentCvm=>Worktree.ProvisionCloud end) admitted in
 let initialized:=Worktree.born_world (Worktree.interpret_planned_birth plan before) in
 exists tree,
 Worktree.lookup (next_task before) initialized=Some tree /\
 WorkspaceBinding.for_task (next_task before) initialized=Some tree /\
 F.worktree_backend tree=backend /\ F.worktree_phase tree=F.TreeCreating (RequestEnvelope.Owned false) /\
 Runtime.can_schedule_task (next_task before) initialized=false.
Proof.
 intros backend before start admitted.
 pose proof (provisioned_birth_binds_pending_owner backend before (Tasks.start_task start)) as Birth.
 cbv zeta in Birth |- *.
 destruct backend; cbn [Worktree.interpret_planned_birth Worktree.born_world Worktree.planned_task Worktree.planned_resource
   TaskBirth.birth_prepared TaskBirth.birth_world] in *.
 all: destruct Birth as [Owned [Bound Ready]]; eexists; repeat split; eauto.
Qed.

Theorem a_frozen_borrower_stays_frozen_during_setup :
 forall phase operations space guidance task,
 task_lifecycle task = Frozen phase operations ->
 task_lifecycle (Worktree.install_workspace (task_lifecycle task) space guidance task) = Frozen phase operations /\
 task_queued (Worktree.install_workspace (task_lifecycle task) space guidance task) = task_queued task.
Proof.
 intros phase operations space guidance [contract profile settings lifecycle history queued lineage handoff consumed] Frozen;
 cbn in Frozen; subst lifecycle; split; reflexivity.
Qed.

Theorem a_live_pending_binding_holds_its_owner : forall owner id value task tree archived,
 Worktree.lookup owner value = Some tree ->
 F.worktree_phase tree = F.TreeCreating (RequestEnvelope.Owned archived) ->
 find_task id value = Some task ->
 id <> owner -> Worktree.archived task = false ->
 settings_resource (contract_settings (task_contract task)) = Some owner ->
 Worktree.archive_allowed owner value = false.
Proof.
 intros owner id value task tree archived Found Pending Member Other Live Bound.
 unfold Worktree.archived in Live.
 unfold Worktree.archive_allowed, WorkspaceBinding.archive_allowed; unfold Worktree.lookup in Found; rewrite Found.
 unfold F.worktree_root; rewrite Pending.
 apply Bool.not_true_is_false; intro Available.
 unfold WorkspaceBinding.bound_tasks_unused in Available.
 apply forallb_forall with (x:=(id,task)) in Available;
  [|eapply WorkspaceBinding.resource_task_selected; eassumption].
 cbn in Available.
 assert (Different : N.eqb owner id = false) by (apply N.eqb_neq; congruence).
 rewrite Different, Live, Bound in Available; unfold Workspace.same_resource in Available.
 rewrite N.eqb_refl in Available; discriminate.
Qed.

Theorem a_running_bound_connection_job_blocks_archive : forall owner root value tree id job,
 Worktree.lookup owner value=Some tree ->
 In (id,job) (F.sharing_jobs (F.feature_sharing (world_features value))) ->
 F.job_state job=F.JobRunning -> F.job_resource job=Some owner ->
 Worktree.root_unused owner root value=false.
Proof.
 intros owner root value tree id job Found Member Running Resource.
 apply Bool.not_true_is_false. intro Available.
 unfold Worktree.root_unused, WorkspaceBinding.root_unused in Available; unfold Worktree.lookup in Found. rewrite Found in Available.
 apply Bool.andb_true_iff in Available as [_ Jobs].
 destruct (WorkspaceBackend.cloud (F.worktree_backend tree)); [|apply Bool.andb_true_iff in Jobs as [_ Jobs]].
 all: apply forallb_forall with (x:=(id,job)) in Jobs;
  [|eapply WorkspaceBinding.resource_job_selected; eassumption].
 all: cbn in Jobs; unfold WorkspaceBinding.job_uses_resource in Jobs.
 all: rewrite Running,Resource in Jobs; unfold Workspace.same_resource in Jobs.
 all: rewrite N.eqb_refl in Jobs; discriminate.
Qed.

Theorem reusing_a_binding_never_provisions_another_resource :
 forall before start owner tree observed admitted,
 Worktree.born_effects (Worktree.interpret_planned_birth
   (@Worktree.PlannedStart before start
     (@Worktree.ReuseBinding before (Tasks.start_settings start) owner tree observed) admitted) before) = [].
Proof. intros; reflexivity. Qed.
Theorem planned_birth_changes_only_tasks_and_worktrees : forall before (plan:Worktree.planned_start before) current,
 let result:=Worktree.born_world (Worktree.interpret_planned_birth plan current) in
 with_task_registry (world_task_registry current)
   (with_features (set F.feature_worktrees
     (fun _ => F.feature_worktrees (world_features current)) (world_features result)) result) = current.
Proof.
 intros before [start resource admitted] current.
 destruct resource; destruct current as [sequence tasks ticket environment projects features];
 destruct features; reflexivity.
Qed.
Theorem an_observed_binding_takes_priority_over_automatic_worktree_preference :
 forall before settings owner,
 settings_resource settings = Some owner ->
 Worktree.select_creation_plan before settings None None = Worktree.reuse_plan before settings owner.
Proof. intros before settings owner Bound. unfold Worktree.select_creation_plan; now rewrite Bound. Qed.
Theorem explicit_provision_rejects_an_observed_cloud_source : forall before backend settings tree,
 WorkspaceBinding.resolve settings before = Some tree ->
 WorkspaceBackend.cloud (F.worktree_backend tree) = true ->
 Worktree.provision_plan before backend settings = None.
Proof.
 intros before backend settings tree Observed Cloud. unfold Worktree.provision_plan.
 destruct (WorkspaceBackend.cloud backend && Workspace.on_shared_environment (settings_workspace settings));
   [reflexivity|now rewrite Observed, Cloud].
Qed.

Theorem planned_birth_appends_exactly_one_task : forall before (plan:Worktree.planned_start before) current,
 exists created, world_tasks (Worktree.born_world (Worktree.interpret_planned_birth plan current)) = (world_tasks current ++ [created])%list.
Proof.
 intros before plan current.
 rewrite Worktree.born_world_preserves_tasks.
 eexists. apply TaskBirth.birth_tasks.
Qed.
Theorem planned_birth_preserves_existing_tasks : forall before (plan:Worktree.planned_start before) current id task,
 find_task id current=Some task ->
 find_task id (Worktree.born_world (Worktree.interpret_planned_birth plan current))=Some task.
Proof.
 intros before plan current id task Found.
 destruct (planned_birth_appends_exactly_one_task before plan current) as [created Appended].
 rewrite find_task_as_list in Found |- *. rewrite Appended.
 apply Selvedge.Foundation.RegistryProofs.registry_lookup_preserved_by_append. exact Found.
Qed.


Theorem scoped_birth_preserves_existing_tasks : forall origin before
 (created : Worktree.start_transition origin before) id task,
 find_task id before=Some task ->
 find_task id (Worktree.transition_world created)=Some task.
Proof.
 intros origin before created id task Found.
 rewrite find_task_as_list in Found |- *. rewrite Worktree.transition_tasks_are_the_witnessed_birth.
 apply Selvedge.Foundation.RegistryProofs.registry_lookup_preserved_by_append; exact Found.
Qed.
Theorem a_batch_preserves_original_task_observations : forall original current
 (frame : Worktree.birth_frame original current) id task,
 find_task id original = Some task -> find_task id current = Some task.
Proof.
 intros original current frame; induction frame as [|current frame IH plan owner works]; intros id task Found.
 - exact Found.
 - specialize (IH id task Found).
   destruct owner;
   change (find_task id (Worktree.born_world
     (Worktree.interpret_planned_birth (Worktree.scoped_plan plan) current)) = Some task);
   apply planned_birth_preserves_existing_tasks; exact IH.
Qed.

Theorem rejected_selected_creation_has_a_failure_reply : forall name effort contents settings idle caller managed before reason,
 Worktree.create_selected_result name effort contents settings idle caller managed before = CommandResult.Rejected reason ->
 bool_default "ok" (decision_reply (Worktree.creation_decision
   (Worktree.create_selected_result name effort contents settings idle caller managed before))) false = false.
Proof.
 intros; unfold Worktree.creation_decision; rewrite H; reflexivity.
Qed.
