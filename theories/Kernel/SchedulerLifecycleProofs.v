From Selvedge.Kernel Require Runnable.
From Selvedge.Kernel Require TaskWake.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Kernel Require TaskChangeProofs TaskResult.
From Selvedge.Foundation Require Import Json RegistryProofs.
From Selvedge.Kernel Require Import Numbers Domain State Tasks Scheduler Reasoning.
From Selvedge.Kernel Require Import TicketedRequest ScopedRequestProofs TicketedRequestProofs.
From Selvedge.Kernel Require Import SchedulerChangesProofs.
Import ListNotations.
Open Scope string_scope.

(* Freeze suspends new work while accepted result processing can finish. *)
Theorem frozen_tasks_without_ready_results_do_not_take_scheduler_steps :
 forall execute permitted id task rest phase operations value,
 task_lifecycle task = Frozen phase operations ->
 Runnable.ready_settlement operations = None ->
 Scheduler.find_step execute permitted id (task :: rest) value =
 Scheduler.find_step execute permitted (N.succ id) rest value.
Proof.
 intros execute permitted id task rest phase operations value Lifecycle NoReady.
 cbn [Scheduler.find_step]. rewrite Scheduler.next_runnable_step_expands.
 destruct (permitted id value).
 - unfold Runnable.task_action; rewrite Lifecycle, NoReady; reflexivity.
 - unfold Runnable.settlement, task_operations, lifecycle_operations.
   rewrite Lifecycle; cbn; rewrite NoReady; reflexivity.
Qed.

(* Stop settles the current turn without issuing another inference request. *)
Theorem stopped_inference_requests_settle_without_effects :
 forall execute permitted id task rest phase value,
 find_task id value = Some task ->
 permitted id value = true ->
 task_lifecycle task = Stopped phase [] ->
 (phase = WantsModel \/ phase = ReadyForModel) ->
 exists result, Scheduler.find_step execute permitted id (task :: rest) value = Some result /\
 decision_effects result = [] /\
 exists settled, find_task id (decision_world result) = Some settled /\
 task_lifecycle settled = Stopped Idle [].
Proof.
 intros execute permitted id task rest phase value Owner Permitted Lifecycle [Phase|Phase]; subst phase;
 (cbn [Scheduler.find_step]; rewrite Scheduler.next_runnable_step_expands, Permitted;
 unfold Runnable.task_action; rewrite Lifecycle; cbn [Runnable.ready_settlement Scheduler.interpret_step];
 eexists; split; [reflexivity|]; split; [reflexivity|];
 exists (with_activity Idle task); split;
 [ cbn [Scheduler.interpret_step decision_world Callbacks.acknowledged accept];
   rewrite (commit_changes_use_the_observed_owner id _ value task Owner);
   unfold TaskWake.promote_changes; rewrite Lifecycle;
   change (find_task id (put_task id (with_activity Idle task) value) = Some (with_activity Idle task));
   rewrite find_task_as_list, world_tasks_updated;
   eapply registry_replace_selected; rewrite <- find_task_as_list; exact Owner
 | unfold with_activity; rewrite Lifecycle; reflexivity ]).
Qed.

Theorem stopped_tasks_can_finish_an_already_accepted_call :
 forall execute permitted id task rest invocation remaining value,
 permitted id value = true ->
 task_lifecycle task = Stopped (PendingCalls (invocation::remaining)) [] ->
 Scheduler.find_step execute permitted id (task :: rest) value =
 Some (Scheduler.start_call execute id invocation remaining task value).
Proof.
 intros execute permitted id task rest invocation remaining value Permitted Lifecycle.
 cbn [Scheduler.find_step]; rewrite Scheduler.next_runnable_step_expands, Permitted.
 unfold Runnable.task_action; rewrite Lifecycle; reflexivity.
Qed.

(* A runnable task actually issues context observation. This positive obligation
   excludes a scheduler that preserves safety by never doing any work. *)
Theorem a_runnable_task_requests_context_before_inference :
 forall execute permitted id task rest value,
 find_task id value = Some task ->
 permitted id value = true ->
 TicketedRequest.Scoped.can_observe true task value = true ->
 task_lifecycle task = Running WantsModel [] ->
 exists result,
 Scheduler.find_step execute permitted id (task :: rest) value = Some result /\
 In (ObserveContext id (world_next_ticket value)
   (ModelRequest.Source.read (TaskChange.apply_edit TaskChange.PublishOperations (TaskWake.promote task))))
   (decision_effects result) /\
 (world_next_ticket value < world_next_ticket (decision_world result))%N.
Proof.
 intros execute permitted id task rest value Found Permitted ObserveAllowed Lifecycle.
 cbn [Scheduler.find_step]; rewrite Scheduler.next_runnable_step_expands, Permitted.
 unfold Runnable.task_action; rewrite Lifecycle; cbn [Runnable.ready_operation Scheduler.interpret_step].
 eexists; split; [reflexivity|]. unfold Scheduler.interpret_step, Reasoning.observe_scheduled_context.
 destruct (observing_selects_the_current_task id value task true Found ObserveAllowed)
   as [request [Selected [Owner [Current Intent]]]].
 unfold TicketedRequest.Scoped.run; rewrite Selected.
 split.
 - rewrite issued_effects; unfold TicketedRequest.Scoped.build; rewrite Intent,Owner,Current.
   cbn [snd]. rewrite TaskChangeProofs.apply_app; left; reflexivity.
 - unfold TicketedRequest.Scoped.issue.
   cbn [Selvedge.Kernel.State.allocate_identity Selvedge.Kernel.State.next_identity].
   unfold TicketedRequest.Scoped.build; rewrite Intent; apply N.lt_succ_diag_r.
Qed.
