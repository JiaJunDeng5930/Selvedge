From Selvedge.Kernel Require Runnable.
From Selvedge.Kernel Require TaskWake.
From Selvedge.Kernel Require TaskChange TaskResult TaskScope TaskScopeProofs.
From Selvedge.Kernel Require Import CallbackChangesProofs.
From Stdlib Require Import String List Bool NArith PeanoNat Lia.
From Selvedge.Foundation Require Import Json TextJson JsonObjectsProofs.
From Selvedge.Programming Require OptionObservationProofs.
From Selvedge.Kernel Require Import Numbers Domain Codec State Tasks Reasoning ReasoningProtocol ReasoningView ContextUpdates Callbacks Scheduler Dispatch LifecycleProofs.
From Selvedge.Kernel Require Import ReasoningPlan.
From Selvedge.Kernel Require Import TicketedRequest ScopedRequestProofs TicketedRequestProofs.
Import ListNotations.
Open Scope list_scope.

Theorem nonzero_process_exit_invalidates_the_reasoning_lease :
 forall owner history identity result code,
 natural_field "exit_code"%string result = Some code -> (0 <? code)%N = true ->
 History.history_lease owner (history ++ [FunctionOutput identity result false]) = History.NoLease.
Proof.
 intros owner history identity result code Exit Failed.
 unfold History.history_lease. rewrite fold_left_app. cbn.
 unfold History.failed_result. rewrite Exit, Failed. reflexivity.
Qed.

Theorem a_supported_evaluator_choice_continues_the_running_task :
 forall owner effort generations task policy phase operations,
 profile_policy (task_current_profile task) = AdaptivePolicy policy ->
 task_lifecycle task = Running phase operations ->
 Reasoning.allowed policy effort = true ->
 ReasoningProtocol.valid_generations (reasoning_max_lease policy) generations = true ->
 let completed := TaskChange.apply (Reasoning.complete_changes owner (Reasoning.Chosen effort generations) task) task in
 task_activity completed = ReadyForModel /\
 task_history completed = task_history task ++ [ReasoningRecord owner effort generations].
Proof.
 intros owner effort generations
  [contract profile settings lifecycle history queued lineage handoff consumed]
  policy phase operations Policy RunningTask Effort Duration.
 cbn in Policy, RunningTask. subst lifecycle.
 unfold Reasoning.complete_changes. cbn [task_current_profile]. rewrite Policy, Effort, Duration.
 unfold TaskWake.promote, TaskWake.promote_changes, TaskChange.apply, TaskChange.apply_edit, with_activity, append_history, with_history, task_activity.
 split; reflexivity.
Qed.

Theorem failed_reasoning_with_no_queued_input_is_idle : forall owner reason task policy,
 profile_policy (task_current_profile task) = AdaptivePolicy policy ->
 task_queued task = [] ->
 task_activity (TaskChange.apply (Reasoning.complete_changes owner (Reasoning.EvaluationFailed reason) task) task) = Idle.
Proof.
 intros owner reason [contract profile settings lifecycle history queued lineage handoff consumed] policy Policy Queued.
 cbn in Policy, Queued. subst queued.
 unfold Reasoning.complete_changes. cbn [task_current_profile]. rewrite Policy.
 unfold Reasoning.failed_changes; unfold TaskWake.promote, TaskWake.promote_changes, TaskChange.apply, TaskChange.apply_edit, with_activity, append_history, with_history, task_activity.
 destruct lifecycle; reflexivity.
Qed.

Theorem unsupported_reasoning_with_no_queued_input_is_idle : forall owner effort generations task policy,
 profile_policy (task_current_profile task) = AdaptivePolicy policy ->
 Reasoning.allowed policy effort && ReasoningProtocol.valid_generations (reasoning_max_lease policy) generations = false ->
 task_queued task = [] ->
 task_activity (TaskChange.apply (Reasoning.complete_changes owner (Reasoning.Chosen effort generations) task) task) = Idle.
Proof.
 intros owner effort generations [contract profile settings lifecycle history queued lineage handoff consumed] policy Policy Rejected Queued.
 cbn in Policy, Queued. subst queued.
 unfold Reasoning.complete_changes. cbn [task_current_profile]. rewrite Policy, Rejected.
 unfold Reasoning.failed_changes; unfold TaskWake.promote, TaskWake.promote_changes, TaskChange.apply, TaskChange.apply_edit, with_activity, append_history, with_history, task_activity.
 destruct lifecycle; reflexivity.
Qed.

Theorem actual_stale_evaluator_completion_retains_its_evidence : forall id ticket length outcome value task,
 find_task id value = Some task ->
 task_activity task = EvaluatingReasoning ticket length ->
 Nat.eqb length (List.length (task_history task)) = false ->
 decision_effects (Callbacks.reasoning_completed id ticket outcome value) = [] /\
 exists updated,
 find_task id (decision_world (Callbacks.reasoning_completed id ticket outcome value)) = Some updated /\
 task_activity updated = ReadyForModel /\ task_history updated = task_history task.
Proof.
 intros id ticket length outcome value task Found Phase Changed.
 rewrite !reasoning_completed_expression. rewrite Found, Phase, N.eqb_refl, Changed.
 split; [reflexivity|]. eexists; split; [eapply find_put_task; exact Found|].
 destruct task as [contract profile settings lifecycle history queued lineage handoff consumed].
 destruct lifecycle; cbn in Phase; try discriminate; split; reflexivity.
Qed.

Lemma failed_evaluation_is_never_ready_for_a_model : forall reason task,
 task_activity (TaskChange.apply (Reasoning.failed_changes reason task) task) <> ReadyForModel.
Proof.
 intros reason [contract profile settings lifecycle history queued lineage handoff consumed].
 unfold Reasoning.failed_changes; unfold TaskWake.promote, TaskWake.promote_changes, TaskChange.apply, TaskChange.apply_edit, with_activity, append_history, with_history, task_activity.
 destruct lifecycle; destruct queued; discriminate.
Qed.
Theorem a_ready_evaluator_choice_has_a_supported_frozen_duration : forall owner effort generations task policy,
 profile_policy (task_current_profile task) = AdaptivePolicy policy ->
 task_activity (TaskChange.apply (Reasoning.complete_changes owner (Reasoning.Chosen effort generations) task) task) = ReadyForModel ->
 (generations = 1%N \/ generations = 2%N \/ generations = 5%N \/ generations = 10%N) /\
 (generations <= reasoning_max_lease policy)%N.
Proof.
 intros owner effort generations task policy Policy Ready.
 unfold Reasoning.complete_changes in Ready. rewrite Policy in Ready.
 destruct (Reasoning.allowed policy effort && ReasoningProtocol.valid_generations (reasoning_max_lease policy) generations) eqn:Admitted.
 - apply andb_true_iff in Admitted as [_ Duration].
   unfold ReasoningProtocol.valid_generations in Duration.
   apply andb_true_iff in Duration as [Member Bounded].
   apply existsb_exists in Member as [choice [Choices Equal]].
   apply N.eqb_eq in Equal; subst choice.
   unfold ReasoningProtocol.lease_generations in Choices. simpl in Choices.
   split; [intuition congruence|now apply N.leb_le].
 - exfalso. eapply failed_evaluation_is_never_ready_for_a_model; exact Ready.
Qed.

Theorem task_settings_revoke_a_reasoning_lease : forall owner history settings profile effort,
 History.history_lease owner (history ++ [SettingsMessage settings profile effort]) =
 History.NoLease.
Proof. intros; unfold History.history_lease; rewrite fold_left_app; reflexivity. Qed.

Theorem an_adaptive_profile_without_a_lease_requests_its_evaluator : forall id task value policy,
 find_task id value = Some task ->
 TicketedRequest.Scoped.can_infer task value = true ->
 profile_policy (task_current_profile task) = AdaptivePolicy policy ->
 History.history_lease id (task_history task) = History.NoLease ->
 decision_effects (Scheduler.ready_model id value) =
 [RequestReasoning id (world_next_ticket value) (ModelRequest.Source.read task)].
Proof.
 intros id task value policy Found InferAllowed Policy Lease. unfold Scheduler.ready_model.
 destruct (model_selects_the_current_task id value task Found InferAllowed)
   as [plan [Selected [Owner [Current Intent]]]].
 unfold TicketedRequest.Scoped.run; rewrite Selected,issued_effects.
 unfold TicketedRequest.Scoped.build; rewrite Intent,Owner,Current.
 assert (Evaluator : ModelRequest.Plans.next id task = ModelRequest.Plans.Evaluate).
 { unfold ModelRequest.Plans.next; rewrite Policy,Lease; reflexivity. }
 rewrite (ModelRequestConstructionProofs.choosing_an_evaluator id task Evaluator); reflexivity.
Qed.

Theorem actual_model_requests_retain_the_complete_committed_history : forall id model task value,
 find_task id value = Some task ->
 TicketedRequest.Scoped.can_infer task value = true ->
 ReasoningPlan.next id task = ReasoningPlan.Fixed model ->
 exists request,
 decision_effects (Scheduler.ready_model id value) = [RequestModel request] /\
 ModelRequest.history request = task_history task /\
 task_contract (ModelRequest.origin request) = task_contract task.
Proof.
 intros id model task value Found InferAllowed Fixed. unfold Scheduler.ready_model.
 destruct (model_selects_the_current_task id value task Found InferAllowed)
   as [plan [Selected [Owner [Current Intent]]]].
 unfold TicketedRequest.Scoped.run; rewrite Selected.
 destruct (fixed_inference_freezes_its_complete_context value plan model Intent
   ltac:(now rewrite Owner,Current))
   as [request [Effects [Owned [Ticket [Origin [Model [History [Cursor Contract]]]]]]]].
 exists request; rewrite Current in *; repeat split; assumption.
Qed.

Theorem actual_model_generation_consumes_one_lease_step : forall owner model remaining task,
 exists prefix,
 task_history (ModelRequest.Plans.generation owner model remaining task) =
 task_history task ++ prefix ++ [ReasoningRecord owner (profile_reasoning model) (N.pred remaining)] /\
 (prefix = [] \/ prefix = [ReasoningConfigurationMessage (profile_reasoning model)]).
Proof.
 intros owner model remaining task. unfold ModelRequest.Plans.generation, ModelRequest.Plans.generation_messages.
 destruct (match profile_policy (task_current_profile task) with
 | AdaptivePolicy policy => match reasoning_transport_mode policy with
   | RequestEffort => false | ConfigurationUpdates =>
     match ModelRequest.Plans.last_configuration (task_history task) with None => true | Some previous => negb (String.eqb previous (profile_reasoning model)) end end
 | FixedReasoning => false end);
 destruct task as [contract profile settings lifecycle history queued lineage handoff consumed];
 cbn [app Domain.append_history Domain.with_history task_history].
 - exists [ReasoningConfigurationMessage (profile_reasoning model)].
   split; [reflexivity|now right].
 - exists []; split; [reflexivity|now left].
Qed.

Theorem a_generation_after_compaction_restates_its_effort :
 forall owner model remaining task policy replacement,
 profile_policy (task_current_profile task) = AdaptivePolicy policy ->
 reasoning_transport_mode policy = ConfigurationUpdates ->
 let resumed := append_history [ContextReplacement replacement;
   ReasoningRecord owner (profile_reasoning model) remaining] task in
 task_history (ModelRequest.Plans.generation owner model remaining resumed) =
 task_history resumed ++ [ReasoningConfigurationMessage (profile_reasoning model);
   ReasoningRecord owner (profile_reasoning model) (N.pred remaining)].
Proof.
 intros owner model remaining task policy replacement Policy Transport resumed.
 unfold ModelRequest.Plans.generation, ModelRequest.Plans.generation_messages.
 change (profile_policy (task_current_profile resumed)) with (profile_policy (task_current_profile task)).
 rewrite Policy, Transport.
 assert (Fresh : ModelRequest.Plans.last_configuration (task_history resumed) = None).
 { change (ModelRequest.Plans.last_configuration (task_history task ++ [ContextReplacement replacement;
     ReasoningRecord owner (profile_reasoning model) remaining]) = None).
   unfold ModelRequest.Plans.last_configuration; rewrite fold_left_app; reflexivity. }
 rewrite Fresh; destruct task; reflexivity.
Qed.

Theorem a_generation_after_settings_restates_its_effort :
 forall owner model remaining task policy settings profile effort,
 profile_policy (task_current_profile task) = AdaptivePolicy policy ->
 reasoning_transport_mode policy = ConfigurationUpdates ->
 let resumed := append_history [SettingsMessage settings profile effort;
   ReasoningRecord owner (profile_reasoning model) remaining] task in
 task_history (ModelRequest.Plans.generation owner model remaining resumed) =
 task_history resumed ++ [ReasoningConfigurationMessage (profile_reasoning model);
   ReasoningRecord owner (profile_reasoning model) (N.pred remaining)].
Proof.
 intros owner model remaining task policy settings profile effort Policy Transport resumed.
 unfold ModelRequest.Plans.generation, ModelRequest.Plans.generation_messages.
 change (profile_policy (task_current_profile resumed)) with (profile_policy (task_current_profile task)).
 rewrite Policy, Transport.
 assert (Fresh : ModelRequest.Plans.last_configuration (task_history resumed) = None).
 { change (ModelRequest.Plans.last_configuration (task_history task ++ [SettingsMessage settings profile effort;
     ReasoningRecord owner (profile_reasoning model) remaining]) = None).
   unfold ModelRequest.Plans.last_configuration; rewrite fold_left_app; reflexivity. }
 rewrite Fresh; destruct task; reflexivity.
Qed.

Theorem context_requests_capture_the_current_history_revision : forall id task value phase operations,
 find_task id value = Some task ->
 TicketedRequest.Scoped.can_observe false task value = true -> task_lifecycle task = Running phase operations ->
 decision_effects (Reasoning.context_retry id value) =
 [ObserveContext id (world_next_ticket value) (ModelRequest.Source.read task)] /\
 exists waiting,
 find_task id (decision_world (Reasoning.context_retry id value)) = Some waiting /\
 task_activity waiting = ObservingContext (world_next_ticket value) (List.length (task_history task)) (context_follow_up (task_activity task)) /\
 task_history waiting = task_history task /\ task_contract waiting = task_contract task.
Proof.
 intros id task value phase operations Found ObserveAllowed RunningTask.
 destruct (observing_selects_the_current_task id value task false Found ObserveAllowed)
   as [request [Selected [Owner [Current Intent]]]].
 assert (Issued : Reasoning.context_retry id value = TicketedRequest.Scoped.issue request).
 { unfold TicketedRequest.Scoped.observe in Selected; unfold Reasoning.context_retry.
   destruct (TaskScope.select id value); [now rewrite Selected|discriminate]. }
 rewrite Issued; split.
 - rewrite issued_effects; unfold TicketedRequest.Scoped.build; rewrite Intent,Owner,Current; reflexivity.
 - rewrite <- Owner,issued_task.
   eexists; split; [reflexivity|].
   unfold TicketedRequest.Scoped.build; rewrite Intent,Current; cbn [fst app].
   change (task_activity (with_activity (ObservingContext (world_next_ticket value)
     (List.length (task_history task)) (context_follow_up (task_activity task))) task) = ObservingContext (world_next_ticket value)
     (List.length (task_history task)) (context_follow_up (task_activity task)) /\
     task_history (with_activity (ObservingContext (world_next_ticket value)
       (List.length (task_history task)) (context_follow_up (task_activity task))) task) = task_history task /\
     task_contract (with_activity (ObservingContext (world_next_ticket value)
       (List.length (task_history task)) (context_follow_up (task_activity task))) task) = task_contract task).
   unfold with_activity; rewrite RunningTask; repeat split; reflexivity.
Qed.

Theorem the_actual_scheduler_observes_before_preparing_a_model : forall execute permitted id task rest value operations,
 permitted id value = true ->
 task_lifecycle task = Running WantsModel operations ->
 Runnable.ready_operation operations = None ->
 Scheduler.find_step execute permitted id (task :: rest) value =
 Some (Reasoning.observe_scheduled_context id value).
Proof.
 intros execute permitted id task rest value operations Permitted RunningTask NoOperation.
 cbn [Scheduler.find_step]; rewrite Scheduler.next_runnable_step_expands, Permitted.
 unfold Runnable.task_action; rewrite RunningTask, NoOperation; reflexivity.
Qed.

Theorem context_completion_requires_the_current_ticket : forall id ticket expected revision continuation observations diagnostic value task,
 find_task id value = Some task -> task_activity task = ObservingContext expected revision continuation ->
 N.eqb expected ticket = false ->
 Callbacks.context_completed id ticket observations diagnostic value = Callbacks.ignored value.
Proof. intros; rewrite context_completed_expression; now rewrite H, H0, H1. Qed.

Theorem appending_unrelated_history_preserves_context_observation_inputs :
 forall captured appended,
 existsb changes_observation_inputs appended = false ->
 observation_inputs_current (List.length captured) (captured ++ appended) = true.
Proof.
 intros captured appended Unchanged.
 unfold observation_inputs_current.
 rewrite length_app, skipn_app, skipn_all, Nat.sub_diag.
 cbn [List.app skipn]. rewrite Unchanged.
 assert (Nat.leb (List.length captured) (List.length captured + List.length appended) = true)
  as HasPrefix by (apply Nat.leb_le; lia).
 now rewrite HasPrefix.
Qed.

Theorem an_actual_context_completion_accepts_unrelated_history_appends :
 forall id ticket captured appended continuation observations diagnostic value task phase operations,
 find_task id value = Some task ->
 task_activity task = ObservingContext ticket (List.length captured) continuation ->
 task_lifecycle task = Running phase operations ->
 task_history task = captured ++ appended ->
 existsb changes_observation_inputs appended = false ->
 decision_effects (Callbacks.context_completed id ticket observations diagnostic value) = [] /\
 exists completed,
 find_task id (decision_world (Callbacks.context_completed id ticket observations diagnostic value)) =
   Some completed /\
 task_activity completed = ReadyForModel.
Proof.
 intros id ticket captured appended continuation observations diagnostic value task phase operations
   Found Phase RunningTask History Unchanged.
 pose proof (appending_unrelated_history_preserves_context_observation_inputs captured appended Unchanged)
   as Current.
 rewrite <- History in Current.
 rewrite context_completed_expression, Found, Phase, N.eqb_refl, Current.
 unfold Callbacks.context_phase; rewrite RunningTask.
 split; [reflexivity|].
 eexists; split; [eapply find_put_task; exact Found|].
 unfold task_activity, with_activity, with_lifecycle, append_history, with_history; cbn.
 now rewrite RunningTask.
Qed.

Theorem an_actual_stale_context_result_restarts_from_the_current_prefix :
 forall id ticket revision continuation observations diagnostic value task phase operations,
 find_task id value = Some task -> task_activity task = ObservingContext ticket revision continuation ->
 task_lifecycle task = Running phase operations ->
 observation_inputs_current revision (task_history task) = false ->
 Callbacks.context_completed id ticket observations diagnostic value = Reasoning.context_retry id value.
Proof.
 intros id ticket revision continuation observations diagnostic value task phase operations Found Phase RunningTask Stale.
 rewrite context_completed_expression; rewrite Found, Phase, N.eqb_refl, Stale, RunningTask; reflexivity.
Qed.

Theorem unavailable_context_retry_keeps_unsatisfied_demand :
 forall id ticket revision continuation observations diagnostic value task operations,
 find_task id value = Some task ->
 task_lifecycle task = Running (ObservingContext ticket revision continuation) operations ->
 observation_inputs_current revision (task_history task) = false ->
 TicketedRequest.Scoped.resources_available task value = false ->
 let result := Callbacks.context_completed id ticket observations diagnostic value in
 bool_default "ok" (decision_reply result) false = true /\
 decision_world result = put_task id (with_activity WantsModel task) value /\
 decision_effects result = [].
Proof.
 intros id ticket revision continuation observations diagnostic value task operations Found Status Stale Resource.
 cbn beta zeta.
 assert (Phase : task_activity task = ObservingContext ticket revision continuation).
 { unfold task_activity; now rewrite Status. }
 rewrite context_completed_expression, Found, Phase, N.eqb_refl, Stale, Status.
 destruct (TaskScopeProofs.selecting_an_existing_task_retains_its_key id value task Found)
   as [reference [Selected [Owner Current]]].
 unfold Reasoning.context_retry; rewrite Selected.
 unfold TicketedRequest.Scoped.observe_selected.
 pattern (TicketedRequest.Scoped.observe_allowed false reference _ eq_refl).
 apply (@OptionObservationProofs.observed_value_elimination _ _ _
   (@TicketedRequest.Scoped.observe_allowed value false reference)); intros condition Evidence.
 assert (Unavailable : condition = false).
 { rewrite Current in Evidence; unfold TicketedRequest.Scoped.can_observe in Evidence.
   rewrite Resource in Evidence; cbn in Evidence; symmetry; exact Evidence. }
 revert Evidence; rewrite Unavailable; intro Evidence; cbn [TicketedRequest.Scoped.observe_allowed].
 rewrite Owner,Current; unfold Reasoning.context_retry_wait; rewrite Status.
 repeat split; reflexivity.
Qed.

Theorem a_frozen_context_completion_waits_for_a_new_observation :
 forall id ticket revision continuation observations diagnostic value task phase operations,
 find_task id value = Some task -> task_activity task = ObservingContext ticket revision continuation ->
 task_lifecycle task = Frozen phase operations ->
 decision_effects (Callbacks.context_completed id ticket observations diagnostic value) = [] /\
 exists waiting,
 find_task id (decision_world (Callbacks.context_completed id ticket observations diagnostic value)) = Some waiting /\
 task_lifecycle waiting = Frozen WantsModel operations.
Proof.
 intros id ticket revision continuation observations diagnostic value task phase operations Found Phase FrozenTask.
 rewrite context_completed_expression; rewrite Found, Phase, N.eqb_refl.
 destruct (observation_inputs_current revision (task_history task)).
 - unfold Callbacks.context_phase; rewrite FrozenTask.
   split; [reflexivity|].
   eexists; split; [eapply find_put_task; exact Found|].
   change (change_activity WantsModel (task_lifecycle task) =
     Frozen WantsModel operations).
   now rewrite FrozenTask.
 - rewrite FrozenTask, context_ready_expression, Found.
   unfold Callbacks.context_phase; rewrite FrozenTask. split; [reflexivity|].
   eexists; split; [eapply find_put_task; exact Found|].
   change (change_activity WantsModel (task_lifecycle task) = Frozen WantsModel operations).
   now rewrite FrozenTask.
Qed.

Theorem a_stopped_context_completion_waits_for_a_new_observation :
 forall id ticket revision continuation observations diagnostic value task phase operations,
 find_task id value = Some task -> task_activity task = ObservingContext ticket revision continuation ->
 task_lifecycle task = Stopped phase operations ->
 decision_effects (Callbacks.context_completed id ticket observations diagnostic value) = [] /\
 exists waiting,
 find_task id (decision_world (Callbacks.context_completed id ticket observations diagnostic value)) = Some waiting /\
 task_lifecycle waiting = Stopped WantsModel operations.
Proof.
 intros id ticket revision continuation observations diagnostic value task phase operations Found Phase StoppedTask.
 rewrite context_completed_expression; rewrite Found, Phase, N.eqb_refl.
 destruct (observation_inputs_current revision (task_history task)).
 - unfold Callbacks.context_phase; rewrite StoppedTask.
   split; [reflexivity|].
   eexists; split; [eapply find_put_task; exact Found|].
   change (change_activity WantsModel (task_lifecycle task) =
     Stopped WantsModel operations).
   now rewrite StoppedTask.
 - rewrite StoppedTask, context_ready_expression, Found.
   unfold Callbacks.context_phase; rewrite StoppedTask. split; [reflexivity|].
   eexists; split; [eapply find_put_task; exact Found|].
   change (change_activity WantsModel (task_lifecycle task) = Stopped WantsModel operations).
   now rewrite StoppedTask.
Qed.

Theorem actual_evaluator_history_is_bounded_in_encoded_bytes : forall history,
 (String.length (TextJson.render_json (JArray (Reasoning.evaluator_history history))) <= 16384)%nat.
Proof.
 intros; unfold Reasoning.evaluator_history, ReasoningView.history.
 match goal with |- context [if ?condition then _ else _] => destruct condition eqn:Full end;
 [now apply Nat.leb_le in Full|].
 match goal with |- context [if ?condition then _ else _] => destruct condition eqn:Essential end;
 [now apply Nat.leb_le in Essential|].
 apply Nat.leb_le; vm_compute; reflexivity.
Qed.

Theorem public_evaluator_history_omits_fork_receipts : forall owner invocation branch,
 ReasoningView.public_message (ForkReceipt owner invocation branch) = None.
Proof. reflexivity. Qed.

Theorem public_evaluator_messages_keep_call_identity : forall id arguments,
 field "call_id" (ReasoningView.preview_message
   (JObject [("role",JString "function_output");("call_id",JString id);("content",arguments)])) = Some (JString id).
Proof. reflexivity. Qed.

Theorem public_evaluator_notes_keep_their_reasoning_category : forall text,
 ReasoningView.preview_message (ReasoningView.text_message "reasoning_summary" text) =
 ReasoningView.text_message "reasoning_summary" (ReasoningView.excerpt text).
Proof. reflexivity. Qed.

Theorem evaluator_tool_evidence_keeps_the_original_json : forall invocation value error ticket,
 option_map (value_or_null "arguments") (ReasoningView.public_message (FunctionCall invocation)) =
   Some (call_arguments invocation) /\
 option_map (value_or_null "content")
   (ReasoningView.public_message (FunctionOutput (call_id invocation) value error)) = Some value /\
 option_map (value_or_null "content")
   (ReasoningView.public_message (OperationResult ticket invocation value error)) = Some value.
Proof. intros; repeat split; reflexivity. Qed.

Theorem short_unicode_evaluator_text_is_retained : forall text parts,
 Utf8.chunks text = Some parts -> (List.length parts <=? 1024)%nat = true ->
 ReasoningView.excerpt text = text.
Proof. intros; unfold ReasoningView.excerpt; now rewrite H, H0. Qed.

Theorem configuration_transport_keeps_the_request_baseline : forall model requested policy,
 profile_policy requested = AdaptivePolicy policy -> reasoning_transport_mode policy = ConfigurationUpdates ->
 JsonObjects.equivalent (Reasoning.sampling model requested) (JObject [
   ("effective_effort",JString (profile_reasoning model));("request_effort",JString (reasoning_baseline policy))]) = true.
Proof. intros; unfold Reasoning.sampling; rewrite H, H0; apply equivalent_is_reflexive. Qed.

Theorem side_context_rebasing_recaptures_its_updated_history : forall id ticket original value current revision continuation,
 Dispatch.side_task id value = Some current ->
 task_activity current = ObservingContext ticket revision continuation ->
 Dispatch.capture_request (ObserveContext id ticket original) value =
 (put_task id (Reasoning.capture ticket current) value,
  ObserveContext id ticket (ModelRequest.Source.refresh original current)).
Proof.
 intros id ticket original value current revision continuation Selected Phase.
 unfold Dispatch.side_task in Selected.
 destruct (find_task id value) as [task|] eqn:Found; [|discriminate].
 destruct (task_side_parent task); inversion Selected; subst task.
 unfold Dispatch.capture_request, RequestReceiver.pending_phase, RequestReceiver.phase_receiver; now rewrite Found, Phase, N.eqb_refl.
Qed.

Theorem public_evaluator_assistant_content_remains_text : forall origin text,
 option_map ReasoningView.preview_message (ReasoningView.public_message (AssistantMessage origin text)) =
 Some (ReasoningView.text_message "assistant" (ReasoningView.excerpt text)).
Proof. reflexivity. Qed.

Theorem model_context_preview_exposes_only_the_public_reasoning_summary : forall origin value,
 text_default "type" (Conversation.provider_value value) "" = "reasoning" ->
 ReasoningView.public_message (ModelContext origin value) =
 Some (ReasoningView.text_message "reasoning_summary"
   (ReasoningView.public_parts_text (array_default "summary" (Conversation.provider_value value)))).
Proof.
 intros origin value Kind. cbn [ReasoningView.public_message].
 unfold ReasoningView.public_context. now rewrite Kind.
Qed.

Theorem model_context_compaction_has_no_public_preview : forall origin value,
 text_default "type" (Conversation.provider_value value) "" = "compaction" ->
 ReasoningView.public_message (ModelContext origin value) = None.
Proof.
 intros origin value Kind. cbn [ReasoningView.public_message].
 unfold ReasoningView.public_context. now rewrite Kind.
Qed.
