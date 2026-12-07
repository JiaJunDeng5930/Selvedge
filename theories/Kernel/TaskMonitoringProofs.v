From Selvedge.Kernel Require Import DomainHistoryProofs.
From Stdlib Require Import String List Bool NArith PeanoNat Lia.
From Selvedge.Kernel Require Import Domain State Conversation TaskMonitoring TaskWake.
From Selvedge.Kernel Require HistoryReferences.
From Selvedge.Kernel Require Runnable.
From Selvedge.Kernel Require Import TaskChange TaskResult.
Import ListNotations.

Theorem monitoring_preserves_actual_assistant_output value source task position item output delivered :
 find_task source value = Some task ->
 nth_error (task_history task) position = Some item ->
 authored_output source item = Some output ->
 monitored_message (OutputReference source position, output) = Some delivered ->
 exists origin text phase, delivered = MonitoredOutput (OutputReference source position) /\
 HistoryReferences.resolve value (OutputReference source position) = Some (origin,text) /\
 assistant_output item = Some (origin,text) /\ origin_assistant_phase origin = Some phase /\
 origin_producer origin = source.
Proof.
 intros Found Located Authored.
 assert (Resolved : HistoryReferences.resolve value (OutputReference source position) = Some output).
 { unfold HistoryReferences.resolve. cbn. now rewrite Found, task_history_item, Located. }
 unfold authored_output in Authored.
 destruct (assistant_output item) as [[origin text]|] eqn:Output; [|discriminate].
 destruct (N.eqb source (origin_producer origin) && negb (String.eqb text ""%string)) eqn:Owned; [|discriminate].
 inversion Authored; subst output.
 unfold monitored_message.
 destruct (origin_assistant_phase origin) as [phase|] eqn:Phase; [|discriminate].
 intro Delivered; inversion Delivered; subst.
 apply andb_true_iff in Owned as [Source _]. apply N.eqb_eq in Source.
 exists origin, text, phase. repeat split; auto.
Qed.

Theorem output_batch_references_the_original_offsets : forall source position items reference output,
 In (reference,output) (authored_outputs source position items) ->
 exists offset item,
 reference = OutputReference source (position + offset) /\
 nth_error items offset = Some item /\ authored_output source item = Some output.
Proof.
 intros source position items. revert position.
 induction items as [|item rest IH]; intros position reference output Included; [inversion Included|].
 cbn [authored_outputs] in Included.
 destruct (authored_output source item) as [current|] eqn:Authored.
 - destruct Included as [Here|Later].
   + inversion Here; subst. exists 0%nat,item. rewrite Nat.add_0_r. repeat split; assumption || reflexivity.
   + destruct (IH _ _ _ Later) as [offset [entry [Reference [At Body]]]].
     exists (S offset),entry. split.
     * rewrite Reference. f_equal. lia.
     * now split.
 - destruct (IH _ _ _ Included) as [offset [entry [Reference [At Body]]]].
   exists (S offset),entry. split.
   + rewrite Reference. f_equal. lia.
   + now split.
Qed.

Theorem a_wait_cannot_suspend_with_unseen_input invocation remaining task :
 unseen_model_input task = true \/ task_queued task <> [] ->
 wait_for_input invocation remaining task = finish_wait invocation remaining.
Proof.
 intros [Unseen|Queued]; unfold wait_for_input, waiting_input_available.
 - now rewrite Unseen.
 - destruct (task_queued task); [contradiction|now rewrite Bool.orb_true_r].
Qed.

Theorem a_wait_without_input_has_no_main_action task invocation remaining operations :
 task_lifecycle task = Running (WaitingForInput invocation remaining) operations ->
 Runnable.ready_operation operations = None ->
 waiting_input_available task = false ->
 Runnable.task_action task = None.
Proof.
 intros Waiting Operations Input. unfold Runnable.task_action.
 now rewrite Waiting, Operations, Input.
Qed.

Theorem monitored_input_resumes_a_suspended_call invocation remaining task operations outputs :
 task_lifecycle task = Running (WaitingForInput invocation remaining) operations ->
 exists demand, TaskResult.result_changes (delivery_changes outputs task) task =
   [AppendHistory [wait_result invocation]; ChangePhase (PendingCalls remaining); AppendHistory outputs] ++ demand.
Proof.
 intro Waiting. unfold delivery_changes, TaskResult.result_changes, resume_for_input.
 now rewrite Waiting; eexists.
Qed.
