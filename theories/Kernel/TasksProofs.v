From Selvedge.Kernel Require Import DomainHistoryProofs.
From Selvedge.Kernel Require Import CallbackChangesProofs.
From Selvedge.Kernel Require Import TaskChangesProofs.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
From Selvedge.Features Require Import WorkspaceBinding.
From Selvedge.Kernel Require Import Numbers Domain Codec Context ContextUpdates TaskConstraints Inputs Tasks Callbacks Conversation History State.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.

Theorem manual_fork_parent_is_running_idle parent :
 Tasks.fork_parent_ready Tasks.ManualFork parent=true ->
 exists operations, task_lifecycle parent=Running Idle operations.
Proof.
 unfold Tasks.fork_parent_ready.
 destruct (task_lifecycle parent) as [phase operations|phase operations|phase operations|operations]; try discriminate.
 destruct phase; try discriminate; intros _; eauto.
Qed.

(** A failed ancestor budget must refuse atomically even when another admission
    condition fails too. Which diagnostic is reported first is not this guarantee. *)
Theorem actual_fork_rejects_observed_ancestor_capacity invoked origin id (count : TaskConstraints.fork_count) messages requested value parent:
 find_task id value=Some parent ->
 TaskConstraints.fork_capacities_valid count
  (map(Tasks.ancestor_capacity value)(id::task_lineage parent))=false ->
 exists refused,
 (CommandResult.decide value (Tasks.fork_result invoked origin id count messages requested value))=
   CommandResult.reject value refused.
Proof.
 intros Found Capacity. rewrite TaskChangesProofs.fork_result_decision_expression; cbv beta zeta. rewrite Found.
 unfold Tasks.ancestors_fit. rewrite Capacity,andb_false_r.
 eexists; reflexivity.
Qed.

Theorem archived_controls_reject_without_changing_world : forall id command value task operations,
 find_task id value = Some task ->
 task_lifecycle task = Archived operations ->
 exists code reason,
 Tasks.control_command id command value = reject code reason value.
Proof.
 intros id command value task operations Found Archived.
 rewrite TaskChangesProofs.control_command_expression; cbv beta zeta; rewrite Found.
 rewrite Archived.
 destruct command; do 2 eexists; reflexivity.
Qed.

Theorem archived_send_rejects_without_changing_world : forall id contents value task operations,
 find_task id value = Some task ->
 task_lifecycle task = Archived operations ->
 exists code reason,
 Tasks.send id contents value =
   reject code reason value.
Proof.
 intros id contents value task operations Hfind Harchived.
 rewrite TaskChangesProofs.send_expression; cbv beta zeta. rewrite Hfind, Harchived. do 2 eexists; reflexivity.
Qed.

Theorem restored_archive_keeps_history_without_restarting before (target : TaskScope.task_reference before) :
 TaskScope.select (TaskScope.owner target) before = Some target ->
 task_lifecycle (TaskScope.selected target) = Archived [] ->
 WorkspaceBinding.selection_available (task_current_settings (TaskScope.selected target)) before = true ->
 let result := Tasks.restore_archive (TaskScope.owner target) before in
 exists restored, find_task (TaskScope.owner target) (decision_world result) = Some restored /\
   task_lifecycle restored = Stopped Idle [] /\
   task_history restored = task_history (TaskScope.selected target) /\
   decision_effects result = [].
Proof.
 intros Selected Archived Available. cbv zeta.
 unfold Tasks.restore_archive, Tasks.restore_archive_result.
 rewrite Selected. unfold Tasks.archive_restore_status_of. rewrite Archived, Available.
 exists (TaskChange.apply [TaskChange.ChangeStatus TaskChange.StoppedStatus] (TaskScope.selected target)).
 split.
 - change (find_task (TaskScope.owner target)
    (put_task (TaskScope.owner target)
      (TaskChange.apply [TaskChange.ChangeStatus TaskChange.StoppedStatus] (TaskScope.selected target)) before) =
    Some (TaskChange.apply [TaskChange.ChangeStatus TaskChange.StoppedStatus] (TaskScope.selected target))).
   rewrite find_task_as_list, world_tasks_updated.
   eapply Selvedge.Foundation.RegistryProofs.registry_replace_selected.
   rewrite <- find_task_as_list. apply TaskScope.observed.
 - destruct (TaskScope.selected target) as [contract chosen settings lifecycle history queued lineage handoff consumed].
   cbn [task_lifecycle] in Archived. subst lifecycle. repeat split.
Qed.

Theorem stopped_idle_receive_reactivates : forall contents task,
 task_lifecycle task = Stopped Idle [] ->
 task_lifecycle (TaskChange.apply (Tasks.receive_changes contents task) task) = Running WantsModel [].
Proof.
 intros contents [contract profile settings lifecycle history queued lineage handoff consumed] Stopped.
 cbn [task_lifecycle] in Stopped; subst lifecycle; reflexivity.
Qed.

Theorem steering_replaces_inference_and_preserves_independent_work :
 forall id contents value current,
 find_task id value = Some current ->
 task_archived current = false ->
 Tasks.content_nonempty contents = true ->
 WorkspaceBinding.input_available current value = true ->
 exists updated,
 find_task id (decision_world (Tasks.steer id contents value)) = Some updated /\
 task_lifecycle updated =
   (match task_lifecycle current with
    | Frozen _ operations => Frozen WantsModel operations
    | _ => Running WantsModel (task_operations current) end) /\
 task_queued updated = task_queued current /\
 task_history updated = task_history current ++
   (Tasks.steering_receipts (task_activity current) ++ [UserMessage contents]) /\
 decision_effects (Tasks.steer id contents value) =
   (match task_activity current with
    | ObservingContext ticket _ _ | AskingModel ticket _ _ | EvaluatingReasoning ticket _
    | CheckingHook ticket _ _ _ _ => [CancelTicket id ticket]
    | _ => [] end).
Proof.
 intros id contents value current Found Live Nonempty Available.
 rewrite TaskChangesProofs.steer_expression; cbv beta zeta; rewrite Found.
 destruct current as [contract chosen settings lifecycle history queued lineage handoff consumed].
 destruct lifecycle as [phase operations|phase operations|phase operations|operations];
   cbn [task_archived task_lifecycle] in Live |- *; try discriminate.
 all: rewrite Nonempty; destruct (Bool.bool_dec _ _) as [Admitted|Refused];
   [|contradiction].
 all: eexists; split;
   [ cbn [decision_world accept CommandResult.change_world];
     rewrite find_task_as_list, world_tasks_updated;
     eapply Selvedge.Foundation.RegistryProofs.registry_replace_selected;
     rewrite <- find_task_as_list; exact Found
   | repeat split; try reflexivity; simplify_history; reflexivity ].
Qed.

Theorem interrupt_task_is_idempotent : forall task,
 TaskChange.apply
   (Tasks.control_changes Tasks.Interrupt (TaskChange.apply (Tasks.control_changes Tasks.Interrupt task) task))
   (TaskChange.apply (Tasks.control_changes Tasks.Interrupt task) task) =
 (TaskChange.apply (Tasks.control_changes Tasks.Interrupt task) task).
Proof.
 assert (Stable : forall current, task_lifecycle current = Stopped Idle [] ->
   (TaskChange.apply (Tasks.control_changes Tasks.Interrupt current) current) = current).
 { intros [contract profile settings lifecycle history queued lineage handoff consumed] Stopped.
   cbn [task_lifecycle] in Stopped; subst lifecycle.
   reflexivity. }
 intros [contract profile settings lifecycle history queued lineage handoff consumed].
 destruct lifecycle; apply Stable; reflexivity.
Qed.

Theorem fork_child_inherits_parent_authority_bounds : forall owner parent_id parent contents settings side,
 contract_tools (task_contract (Tasks.fork_child owner parent_id parent contents settings side)) =
   contract_tools (task_contract parent) /\
 contract_max_fork (task_contract (Tasks.fork_child owner parent_id parent contents settings side)) =
   contract_max_fork (task_contract parent) /\
 contract_max_descendants (task_contract (Tasks.fork_child owner parent_id parent contents settings side)) =
   contract_max_descendants (task_contract parent) /\
 contract_plugins (task_contract (Tasks.fork_child owner parent_id parent contents settings side)) =
   contract_plugins (task_contract parent) /\
 contract_reviewers (task_contract (Tasks.fork_child owner parent_id parent contents settings side)) =
   contract_reviewers (task_contract parent) /\
 contract_settings (task_contract (Tasks.fork_child owner parent_id parent contents settings side)) = settings /\
 task_current_profile (Tasks.fork_child owner parent_id parent contents settings side) =
   task_current_profile parent /\
 task_current_settings (Tasks.fork_child owner parent_id parent contents settings side) = settings /\
 task_lineage (Tasks.fork_child owner parent_id parent contents settings side) = parent_id :: task_lineage parent /\
 task_queued (Tasks.fork_child owner parent_id parent contents settings side) = [].
Proof.
 intros. unfold Tasks.fork_child. simpl. repeat split; reflexivity.
Qed.

Lemma selected_context_history_extends_prefix : forall settings parent history,
 exists suffix, Tasks.selected_context_history settings parent history = history ++ suffix.
Proof.
 intros settings parent history.
 unfold Tasks.selected_context_history.
 destruct (Json.equal (settings_json settings) (settings_json (task_current_settings parent)) &&
   Guidance.same (settings_guidance settings) (settings_guidance (task_current_settings parent))) eqn:Hsame.
 - exists []. rewrite app_nil_r. reflexivity.
 - remember (fold_right (fun snapshot rest =>
     if Tasks.context_selected (settings_workspace settings) (snapshot_key snapshot) then rest
     else ContextObservation (Remove (snapshot_key snapshot) (snapshot_revision snapshot)) :: rest)
     [] (ContextUpdates.bindings history)) as removals.
   destruct (Tasks.initial_project_guidance settings) as [snapshot |] eqn:Hguidance.
   + destruct (ContextUpdates.find_snapshot (snapshot_key snapshot)
       (ContextUpdates.bindings (history ++ removals)))
       as [previous |] eqn:Hprevious.
     * destruct (Json.equal (Context.snapshot_json previous) (Context.snapshot_json snapshot)).
       -- exists (removals ++ [SettingsMessage settings (profile_key (task_current_profile parent))
            (profile_reasoning (task_current_profile parent))]).
          subst removals. simpl. rewrite <- app_assoc. reflexivity.
       -- exists (removals ++ [ContextObservation (Introduce snapshot);
            SettingsMessage settings (profile_key (task_current_profile parent))
              (profile_reasoning (task_current_profile parent))]).
          subst removals. simpl. repeat rewrite <- app_assoc. reflexivity.
     * exists (removals ++ [ContextObservation (Introduce snapshot);
         SettingsMessage settings (profile_key (task_current_profile parent))
           (profile_reasoning (task_current_profile parent))]).
       subst removals. simpl. repeat rewrite <- app_assoc. reflexivity.
   + exists (removals ++ [SettingsMessage settings (profile_key (task_current_profile parent))
       (profile_reasoning (task_current_profile parent))]).
     subst removals. simpl. rewrite <- app_assoc. reflexivity.
Qed.

Lemma fork_child_history_keeps_snapshot_prefix : forall owner parent_id parent settings side,
 exists suffix,
   Tasks.fork_child_history owner parent_id parent settings side =
     (if side then History.snapshot_history parent_id parent else History.snapshot_operations parent_id parent) ++ suffix.
Proof.
 intros owner parent_id parent settings side.
 unfold Tasks.fork_child_history.
 destruct (selected_context_history_extends_prefix settings parent
   (if side then History.snapshot_history parent_id parent else History.snapshot_operations parent_id parent)) as [suffix Hprefix].
 rewrite Hprefix. destruct side; simpl.
 - exists (suffix ++ [SideConversationBirth owner parent_id
     (N.succ (N.of_nat (List.length (History.snapshot_history parent_id parent ++ suffix))))]).
   rewrite <- app_assoc. reflexivity.
 - exists suffix. reflexivity.
Qed.

Theorem fork_child_inherits_parent_snapshot : forall owner parent_id parent contents settings side,
 exists suffix,
   task_history (Tasks.fork_child owner parent_id parent contents settings side) =
     (if side then History.snapshot_history parent_id parent else History.snapshot_operations parent_id parent) ++ suffix.
Proof.
 intros owner parent_id parent contents settings side.
 destruct (fork_child_history_keeps_snapshot_prefix owner parent_id parent settings side)
   as [suffix Hprefix].
 unfold Tasks.fork_child. simplify_history. rewrite Hprefix.
 destruct contents as [contents|]; cbn [Tasks.optional_input].
 - exists (suffix ++ [UserMessage contents]). rewrite <- app_assoc. reflexivity.
 - exists suffix. rewrite app_nil_r. reflexivity.
Qed.

Theorem invoked_fork_rejects_unpermitted_settings : forall invocation remaining origin id count messages requested value parent selected selection,
 find_task id value = Some parent ->
 WorkspaceBinding.input_available parent value = true ->
 (Tasks.fork_parent_ready (Tasks.AcceptedNativeFork invocation remaining) parent &&
   TaskConstraints.fork_count_fits count (contract_max_fork (task_contract parent)) &&
   TaskConstraints.fork_messages_valid count (List.length messages) &&
   Tasks.ancestors_fit (id :: task_lineage parent) count value) = true ->
 Tasks.resolve_settings (task_current_profile parent) requested
   (Tasks.fork_settings_base origin parent value) value = Some selected ->
 Tasks.admit_fork_selection parent value selected = Some selection ->
 Workspace.may_delegate (Tasks.fork_selected parent value selection) (task_current_settings parent) = false ->
 (CommandResult.decide value (Tasks.fork_result (Tasks.AcceptedNativeFork invocation remaining) origin id count messages requested value)) =
   Tasks.refuse_start Tasks.NativeForkEntry Tasks.AuthorityExpansion value.
Proof.
 intros invocation remaining origin id count messages requested value parent selected selection Hfind Available Heligible Hresolved Hselection Hdelegate.
 rewrite TaskChangesProofs.fork_result_decision_expression; cbv beta zeta. rewrite Hfind, Heligible, Hresolved, Hselection, Available.
 cbn. rewrite Hdelegate. reflexivity.
Qed.

Definition model_output_has_origin (owner ticket : N) (mode : output_mode) (value : message) : Prop :=
 match value with
 | AssistantMessage origin _ =>
     origin_producer origin = owner /\ origin_operation origin = ticket /\ origin_mode origin = mode
 | ModelContext origin content =>
     origin_producer origin = owner /\ origin_operation origin = ticket /\
     origin_mode origin = if Selvedge.Kernel.Domain.provider_assistant_message content then mode else PlainOutput
 | _ => True
 end.

Theorem model_item_messages_preserve_output_origin : forall owner ticket mode phase items,
 Forall (model_output_has_origin owner ticket mode)
   (Callbacks.item_messages owner ticket mode phase items).
Proof.
 intros owner ticket mode phase items. induction items as [|item rest IH]; simpl.
 - constructor.
 - destruct item; simpl; constructor.
   + repeat split; reflexivity.
   + exact IH.
   + exact I.
   + exact IH.
   + unfold model_output_has_origin, Conversation.context_origin.
     destruct (Selvedge.Kernel.Domain.provider_assistant_message value); repeat split; reflexivity.
   + exact IH.
Qed.

(** Presence is the public fork contract. Even an explicitly empty content is a
    child instruction; only an omitted list element is absent. *)
Theorem supplied_fork_input_remains_after_its_receipt :
 forall owner parent_id parent contents settings entry start invocation,
 task_history (Tasks.fork_child_receipt entry start owner invocation
   (Tasks.fork_child owner parent_id parent (Some contents) settings false)) =
 Tasks.fork_child_history owner parent_id parent settings false ++
   [ForkReceipt owner invocation (N.succ (owner-start)%N); UserMessage contents].
Proof.
 intros owner parent_id parent contents settings entry start invocation.
 set (child := Tasks.fork_child owner parent_id parent (Some contents) settings false).
 set (receipt := ForkReceipt owner invocation (N.succ (owner-start)%N)).
 set (history := Tasks.fork_child_history owner parent_id parent settings false).
 change (task_history (with_history (History.fork_receipt_history receipt (task_history child)) child) =
   history ++ [receipt; UserMessage contents]).
 rewrite task_history_with_history.
 assert (Child : task_history child = history ++ [UserMessage contents]).
 { unfold child, Tasks.fork_child. simplify_history. reflexivity. }
 unfold History.fork_receipt_history. rewrite Child, rev_app_distr.
 cbn [rev app]. now rewrite rev_involutive.
Qed.
