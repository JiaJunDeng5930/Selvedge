From Stdlib Require Import List Bool NArith.
From Selvedge.Kernel Require Import Domain.
From Selvedge.Kernel Require Import State.
From Selvedge.Kernel Require StateProofs TaskRegistry.
From Selvedge.Kernel Require Import TaskChangeProofs.
From Selvedge.Kernel Require Import OperationEvent.
From Selvedge.Kernel Require Import Recovery.
Import ListNotations.
Open Scope list_scope.

Theorem recovery_retires_every_operation : forall owner current,
 task_operations (Recovery.recover_task owner current) = [].
Proof.
 intros owner [contract profile settings lifecycle history queued lineage handoff consumed].
 destruct lifecycle as [phase operations|phase operations|phase operations|operations];
 try destruct phase; destruct operations; reflexivity.
Qed.

Theorem recovery_retains_committed_history : forall owner current,
 exists suffix, task_history (Recovery.recover_task owner current) = task_history current ++ suffix.
Proof.
 intros. unfold Recovery.recover_task, Recovery.recovery_update.
 destruct (Recovery.recovery_changes owner current) as [|first rest].
 - exists []; now rewrite app_nil_r.
 - apply append_only_changes_retain_history.
Qed.

(** Repeated crash recovery cannot append another failure receipt or reopen an
    interrupted invocation. The first application retires the matching stage. *)
Theorem task_recovery_is_idempotent : forall owner current,
 Recovery.recover_task owner (Recovery.recover_task owner current) = Recovery.recover_task owner current.
Proof.
 intros owner [contract profile settings lifecycle history queued lineage handoff consumed].
 destruct lifecycle as [phase operations|phase operations|phase operations|operations];
 try destruct phase; destruct operations;
 unfold Recovery.recover_task, Recovery.recovery_update, Recovery.recovery_changes;
 cbn; repeat rewrite app_nil_r; reflexivity.
Qed.

Theorem recovery_reaches_the_selected_task value id task :
 find_task id value = Some task ->
 find_task id (decision_world (Recovery.recover value)) = Some (Recovery.recover_task id task).
Proof.
 intros Found. unfold Recovery.recover. cbn [accept decision_world].
 rewrite (StateProofs.active_task_edits_reach_the_selected_task Recovery.recovery_update value id task Found).
 unfold Recovery.recover_task. destruct (TaskRegistry.active_candidate task) eqn:Active; [reflexivity|].
 unfold TaskRegistry.active_candidate in Active. apply orb_false_iff in Active as [Busy _].
 unfold task_busy in Busy. apply orb_false_iff in Busy as [Activity Operations].
 destruct (task_activity task) eqn:Phase; try discriminate.
 destruct (task_operations task) eqn:Pending; try discriminate.
 unfold Recovery.recovery_update, Recovery.recovery_changes. now rewrite Phase, Pending.
Qed.
