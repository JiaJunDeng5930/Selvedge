From Selvedge.Kernel Require Import CallbackChangesProofs.
From Selvedge.Kernel Require Import DomainHistoryProofs.
From Selvedge.Kernel Require Import TaskChangesProofs.
From Selvedge.Foundation Require Import RegistryProofs.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Numbers Domain State Tasks History Recovery RecoveryProofs Inputs Callbacks.
Import ListNotations.

Export RegistryProofs(registry_replace_selected, registry_replace_length).
Lemma find_put_task : forall id before after value,
 find_task id value = Some before -> find_task id (put_task id after value) = Some after.
Proof. intros id before after value Found. rewrite find_task_as_list in Found |- *.
 rewrite world_tasks_updated. eapply registry_replace_selected; exact Found. Qed.
Theorem task_creation_never_rewrites_existing_history : forall value created,
 world_tasks (append_task created value) = world_tasks value ++ [created].
Proof. intros; apply world_tasks_appended. Qed.
Theorem archival_removes_all_execution_authority : forall value,
 task_archived value = false ->
 task_lifecycle (TaskChange.apply (Tasks.control_changes Tasks.Archive value) value) = Archived [] /\
 task_operations (TaskChange.apply (Tasks.control_changes Tasks.Archive value) value) = [].
Proof.
 intros [contract profile settings lifecycle history queued lineage handoff consumed] Live.
 destruct lifecycle; cbn [task_archived task_lifecycle] in Live; try discriminate;
 split; reflexivity.
Qed.
Theorem restart_emits_no_old_external_request : forall value,
 decision_effects (Recovery.recover value) = [].
Proof. reflexivity. Qed.
Theorem fork_snapshot_includes_original_history : forall id value,
 exists suffix, chronological_history (History.snapshot_history id value) = task_history value ++ suffix.
Proof.
 intros. unfold History.snapshot_history, History.snapshot_operations, task_history.
 repeat rewrite chronological_history_extend. eexists. now rewrite <- app_assoc.
Qed.
Theorem inference_completion_requires_current_ticket : forall id ticket expected allowed mode outcome value task,
 find_task id value = Some task -> task_activity task = AskingModel expected allowed mode ->
 expected <> ticket -> Callbacks.model_completed id ticket outcome value = Callbacks.ignored value.
Proof.
 intros id ticket expected allowed mode outcome value task Hfind Hphase Hticket.
 rewrite CallbackChangesProofs.model_completed_expression; rewrite Hfind, Hphase.
 apply N.eqb_neq in Hticket; rewrite Hticket; reflexivity.
Qed.
Lemma find_none_when_rejected : forall (A : Type) (predicate : A -> bool) values,
 (forall item, In item values -> predicate item = false) -> find predicate values = None.
Proof.
 intros A predicate values; induction values as [|item rest IH]; intros H; cbn; [reflexivity|].
 rewrite H by (left; reflexivity). apply IH; intros; apply H; right; assumption.
Qed.
Theorem tool_completion_requires_owned_execution : forall id ticket result error value task,
 find_task id value = Some task ->
 (forall operation, In operation (task_operations task) ->
  match operation_stage operation with Executing actual | Elevated actual _ => actual <> ticket | _ => True end) ->
 Callbacks.tool_completed id ticket result error value = Callbacks.ignored value.
Proof.
 intros id ticket result error value task Hfind Howned.
 rewrite CallbackChangesProofs.tool_completed_expression; rewrite Hfind.
 assert (Hnone : find (RequestReceiver.operation_executing ticket) (task_operations task) = None).
 { apply find_none_when_rejected. intros operation Hinside.
   specialize (Howned operation Hinside). unfold RequestReceiver.operation_executing, RequestReceiver.operation_receiver.
   destruct (operation_stage operation); try reflexivity; apply N.eqb_neq; exact Howned. }
 rewrite Hnone; reflexivity.
Qed.
