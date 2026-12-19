From Selvedge.Kernel Require Import DomainHistoryProofs.
From Selvedge.Programming Require CommandResult.
From Selvedge.Kernel Require Import TaskChangesProofs.
From Stdlib Require Import String List Bool NArith.
From Stdlib Require FSets.FMapFacts.
From Selvedge.Foundation Require Import Json JsonProofs Utf8.
From Selvedge.Programming Require Import ArgumentDeclarationProofs.
Module D := ArgumentDeclaration.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
From Selvedge.Generated Require Import Commands.
From Selvedge.Kernel Require Import Domain Codec State CommandExecution Packet LifecycleProofs.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.

Module SpeechReceiptFacts := FMapFacts.WFacts_fun SpeechReceiptAddress SpeechReceipts.
Lemma equal_speech_addresses left right :
 SpeechReceiptAddress.eq left right -> left = right.
Proof.
 destruct left as [[owner kind] [session item]], right as [[owner' kind'] [session' item']].
 intros [[Owner Kind] [Session Item]].
 change (owner = owner') in Owner.
 change (kind = kind') in Kind.
 change (session = session') in Session.
 change (item = item') in Item.
 now subst.
Qed.

Definition no_speech_receipt address := Forall (fun entry => speech_receipt_address entry <> Some address).
Lemma unrelated_speech_entry address entry receipts :
 speech_receipt_address entry <> Some address ->
 SpeechReceipts.find address (remember_speech_receipt receipts entry) =
 SpeechReceipts.find address receipts.
Proof.
 intro Unrelated. unfold remember_speech_receipt.
 destruct (speech_receipt_address entry) as [key|] eqn:Key; [|reflexivity].
 destruct (SpeechReceipts.find key receipts); [reflexivity|].
 apply SpeechReceiptFacts.add_neq_o. intro Same.
 apply Unrelated. f_equal. now apply equal_speech_addresses.
Qed.
Lemma speech_prefix_without_receipt address entries :
 no_speech_receipt address entries ->
 forall observed,
 SpeechReceipts.find address (observed_speech_receipts (fold_left observe_history_entry entries observed)) =
 SpeechReceipts.find address (observed_speech_receipts observed).
Proof.
 intro Absent. induction Absent; intros observed; cbn [fold_left]; [reflexivity|].
 rewrite IHAbsent. now apply unrelated_speech_entry.
Qed.
Lemma retained_speech_receipt address receipt entries observed :
 SpeechReceipts.find address (observed_speech_receipts observed) = Some receipt ->
 SpeechReceipts.find address (observed_speech_receipts (fold_left observe_history_entry entries observed)) = Some receipt.
Proof.
 revert observed. induction entries as [|entry rest IH]; intros observed Found; cbn [fold_left]; [exact Found|].
 apply IH. change (SpeechReceipts.find address
   (remember_speech_receipt (observed_speech_receipts observed) entry) = Some receipt).
 destruct (speech_receipt_address entry) as [key|] eqn:Key.
 - destruct (SpeechReceiptAddress.eq_dec key address) as [Same|Other].
   + apply equal_speech_addresses in Same. subst key.
     unfold remember_speech_receipt. now rewrite Key, Found.
   + rewrite unrelated_speech_entry; [exact Found|].
     intro Matching. apply Other. rewrite Key in Matching. injection Matching as Equal. subst key.
     apply SpeechReceiptAddress.eq_refl.
 - rewrite unrelated_speech_entry; [exact Found|]. now rewrite Key.
Qed.
Lemma absent_durable_speech_receipt address task :
 no_speech_receipt address (task_history task) ->
 task_speech_receipt address task = None.
Proof.
 intro Absent. unfold task_speech_receipt,task_history_observation,history_observation_at,observe_messages,reuse_transition.
 cbn. rewrite speech_prefix_without_receipt; [apply SpeechReceiptFacts.empty_o|exact Absent].
Qed.
Lemma first_durable_speech_receipt address receipt task prefix suffix :
 task_history task = prefix ++ receipt :: suffix ->
 no_speech_receipt address prefix ->
 speech_receipt_address receipt = Some address ->
 task_speech_receipt address task = Some receipt.
Proof.
 intros History Prefix Address.
 unfold task_speech_receipt,task_history_observation,history_observation_at,observe_messages,reuse_transition. cbn.
 change (ChunkedSequence.contents (task_messages task) = prefix ++ receipt :: suffix) in History.
 rewrite History, fold_left_app. cbn [fold_left]. apply retained_speech_receipt.
 change (SpeechReceipts.find address
   (remember_speech_receipt
     (observed_speech_receipts (fold_left observe_history_entry prefix empty_history_observation)) receipt) = Some receipt).
 unfold remember_speech_receipt. rewrite Address, speech_prefix_without_receipt,
   SpeechReceiptFacts.empty_o; [|exact Prefix].
 apply SpeechReceiptFacts.add_eq_o. apply SpeechReceiptAddress.eq_refl.
Qed.

(** A final transcript is durable conversation evidence, not a request to
    execute work. Its stable identity belongs to the accepting task.
    This is the domain operation's update; Packet may advance the durable
    sequence in addition to that update. *)
Theorem a_new_transcript_changes_only_the_task_history :
 forall id (session_value item_value : D.denote D.nonblank_text) speaker completion
 (text_value : D.denote D.nonblank_text) value task,
 let session := proj1_sig session_value in let item := proj1_sig item_value in
 let text := proj1_sig text_value in
 find_task id value = Some task ->
 no_speech_receipt (transcript_address id session item) (task_history task) ->
 task_archived task = false ->
 let result := CommandExecution.speech_transcript id session_value item_value speaker completion text_value value in
 decision_world result = put_task id
   (append_history [SpeechTranscript id session item speaker completion text] task) value /\
 decision_effects result = [] /\
 bool_default "ok" (decision_reply result) false = true.
Proof.
 intros id session_value item_value speaker completion text_value value task session item text Found Fresh Live.
 apply absent_durable_speech_receipt in Fresh.
 unfold CommandExecution.speech_transcript; cbn zeta; fold session item text; rewrite Found, Fresh.
 unfold task_archived in Live.
 destruct (task_lifecycle task) eqn:Lifecycle; try discriminate;
 repeat split; reflexivity.
Qed.

Theorem a_matching_transcript_receipt_is_not_recorded_twice :
 forall id (session_value item_value : D.denote D.nonblank_text) speaker completion
 (text_value : D.denote D.nonblank_text) value task,
 let session := proj1_sig session_value in let item := proj1_sig item_value in
 let text := proj1_sig text_value in
 find_task id value = Some task ->
 (exists prefix suffix,
   task_history task = prefix ++ SpeechTranscript id session item speaker completion text :: suffix /\
   no_speech_receipt (transcript_address id session item) prefix) ->
 let result := CommandExecution.speech_transcript id session_value item_value speaker completion text_value value in
 decision_world result = value /\ decision_effects result = [] /\
 bool_default "ok" (decision_reply result) false = true.
Proof.
 intros id session_value item_value speaker completion text_value value task session item text Found
   (prefix & suffix & History & Earlier).
 pose proof (first_durable_speech_receipt (transcript_address id session item)
   (SpeechTranscript id session item speaker completion text) task prefix suffix History Earlier eq_refl) as Receipt.
 unfold CommandExecution.speech_transcript; cbn zeta; fold session item text; rewrite Found, Receipt,
   JsonProofs.equal_is_reflexive.
 repeat split; reflexivity.
Qed.

Theorem transcript_commands_never_request_scheduling : forall payload result,
 Packet.command_schedules (Cmd_record_speech_transcript payload) result = false.
Proof.
 intros payload result; unfold Packet.command_schedules.
 destruct (bool_default "ok" (decision_reply result) false); reflexivity.
Qed.

Theorem a_matching_delegation_receipt_is_not_delivered_twice :
 forall id (session_value identity_value : D.denote D.nonblank_text)
 (mode_value : Schema.denote (Schema.KEnum "send" ["steer"]))
 (text_value : D.denote D.nonblank_text) value task,
 let session := proj1_sig session_value in let identity := proj1_sig identity_value in
 let mode := proj1_sig mode_value in let text := proj1_sig text_value in
 find_task id value = Some task ->
 (exists prefix suffix,
   task_history task = prefix ++ SpeechDelegation id session identity mode text :: suffix /\
   no_speech_receipt (delegation_address id session identity) prefix) ->
 let result := CommandExecution.speech_delegation id session_value identity_value mode_value text_value value in
 decision_world result = value /\ decision_effects result = [] /\
 bool_default "replayed" (value_or_null "result" (decision_reply result)) false = true.
Proof.
 intros id session_value identity_value mode_value text_value value task session identity mode text Found
   (prefix & suffix & History & Earlier).
 pose proof (first_durable_speech_receipt (delegation_address id session identity)
   (SpeechDelegation id session identity mode text) task prefix suffix History Earlier eq_refl) as Receipt.
 unfold CommandExecution.speech_delegation; cbn zeta; fold session identity text; rewrite Found, Receipt,
   JsonProofs.equal_is_reflexive.
 repeat split; reflexivity.
Qed.

Theorem replayed_delegations_never_request_scheduling : forall payload result,
 bool_default "replayed" (value_or_null "result" (decision_reply result)) false = true ->
 Packet.command_schedules (Cmd_accept_speech_delegation payload) result = false.
Proof.
 intros payload result Replayed; unfold Packet.command_schedules; rewrite Replayed.
 destruct (bool_default "ok" (decision_reply result) false); reflexivity.
Qed.

Theorem a_fresh_voice_delegation_records_ordinary_input_and_its_receipt :
 forall id (session_value identity_value : D.denote D.nonblank_text)
 (mode_value : Schema.denote (Schema.KEnum "send" ["steer"]))
 (text_value : D.denote D.nonblank_text) value task,
 let session := proj1_sig session_value in let identity := proj1_sig identity_value in
 let mode := proj1_sig mode_value in let text := proj1_sig text_value in
 find_task id value = Some task ->
 WorkspaceBinding.input_available task value = true ->
 task_lifecycle task = Running Idle [] -> task_queued task = [] ->
 no_speech_receipt (delegation_address id session identity) (task_history task) ->
 exists updated,
 find_task id (decision_world (CommandExecution.speech_delegation id session_value identity_value mode_value text_value value)) = Some updated /\
 task_history updated = task_history task ++
   [UserMessage [TextPart text]; SpeechDelegation id session identity mode text] /\
 task_lifecycle updated = Running WantsModel [] /\
 decision_effects (CommandExecution.speech_delegation id session_value identity_value mode_value text_value value) = [].
Proof.
 intros id session_value identity_value [mode Member] text_value value task session identity mode_text text Found Available IdleTask NoQueued Fresh.
 apply absent_durable_speech_receipt in Fresh.
 cbn in mode_text; subst mode_text.
 assert (Text : Tasks.content_nonempty [TextPart text] = true).
 { change (Utf8.nonblank (proj1_sig text_value) || false = true).
   rewrite nonblank_text_has_content; reflexivity. }
 destruct Member as [Mode|[Mode|Impossible]]; try contradiction; subst mode.
 - assert (Delivered : Tasks.input_result Tasks.AppendInput id [TextPart text] value =
     CommandResult.Accepted (CommandResult.Change JNull
       (put_task id (TaskChange.apply (Tasks.receive_changes [TextPart text] task) task) value) [])).
   { rewrite TaskChangesProofs.input_result_expression,Found,IdleTask,Text,Available; reflexivity. }
   unfold CommandExecution.speech_delegation; cbn zeta; fold session identity text; rewrite Found, Fresh.
   cbn [proj1_sig].
   change (String.eqb "send" "steer") with false; cbn [andb]; rewrite Delivered.
   cbn [CommandResult.commit CommandResult.map CommandResult.bind CommandResult.decide CommandResult.resolve
     CommandResult.accept CommandResult.change_world CommandResult.change_value CommandResult.change_effects].
   rewrite (find_put_task id task (TaskChange.apply (Tasks.receive_changes [TextPart text] task) task) value Found).
   eexists; split; [apply find_put_task with (TaskChange.apply (Tasks.receive_changes [TextPart text] task) task); apply find_put_task with task; exact Found|].
   unfold Tasks.receive_changes; rewrite IdleTask,NoQueued.
   repeat split; try reflexivity;
   destruct task as [contract profile settings lifecycle history queued lineage handoff consumed];
   cbn in IdleTask; subst lifecycle; try reflexivity.
   simplify_history. now rewrite <- app_assoc.
 - assert (Steered : Tasks.steer_result id [TextPart text] value =
     CommandResult.Accepted (CommandResult.Change JNull
       (put_task id (with_lifecycle (Running WantsModel [])
         (append_history [UserMessage [TextPart text]] task)) value) [])).
   { apply CommandResult.a_successful_decision_identifies_its_typed_change with (before:=value).
     change (Tasks.steer id [TextPart text] value =
       accept JNull
         (put_task id (with_lifecycle (Running WantsModel []) (append_history [UserMessage [TextPart text]] task)) value) []).
     rewrite TaskChangesProofs.steer_expression; rewrite Found, IdleTask, Text, Available.
     unfold task_activity, task_operations; rewrite !IdleTask.
     cbn [History.interrupted_phase].
     unfold Tasks.inference_effects, task_activity; rewrite IdleTask.
     destruct task as [contract profile settings lifecycle history queued lineage handoff consumed].
     cbn in IdleTask; subst lifecycle; reflexivity. }
   unfold CommandExecution.speech_delegation; cbn zeta; fold session identity text; rewrite Found, Fresh.
   cbn [proj1_sig].
   rewrite String.eqb_refl, Steered; cbn [andb].
   cbn [CommandResult.commit CommandResult.map CommandResult.bind CommandResult.decide CommandResult.resolve
     CommandResult.accept CommandResult.change_world CommandResult.change_value CommandResult.change_effects].
   rewrite (find_put_task id task
     (with_lifecycle (Running WantsModel []) (append_history [UserMessage [TextPart text]] task)) value Found).
   eexists; split.
   + apply find_put_task with
       (with_lifecycle (Running WantsModel []) (append_history [UserMessage [TextPart text]] task)).
     apply find_put_task with task. exact Found.
   + repeat split; try reflexivity.
     destruct task; simplify_history. now rewrite <- app_assoc.
Qed.

Theorem replaying_a_voice_assignment_keeps_the_existing_worker :
 forall id (session_value identity_value : D.denote D.nonblank_text)
 (agent : bool) worker start
 (text_value : D.denote D.nonblank_text) value task,
 let session := proj1_sig session_value in let identity := proj1_sig identity_value in
 let text := proj1_sig text_value in
 find_task id value = Some task ->
 (exists prefix suffix,
   task_history task = prefix ++ SpeechDelegation id session identity (assignment_mode agent) (assignment_reference worker start) :: suffix /\
   no_speech_receipt (delegation_address id session identity) prefix) ->
 let result := CommandExecution.speech_assignment id session_value identity_value agent text_value value in
 decision_world result = value /\ decision_effects result = [] /\
 bool_default "replayed" (value_or_null "result" (decision_reply result)) false = true.
Proof.
 intros id session_value identity_value agent worker start text_value value task session identity text Found
   (prefix & suffix & History & Earlier).
 pose proof (first_durable_speech_receipt (delegation_address id session identity)
   (SpeechDelegation id session identity (assignment_mode agent) (assignment_reference worker start)) task prefix suffix History Earlier eq_refl) as Receipt.
 unfold CommandExecution.speech_assignment; cbn zeta; fold session identity text; rewrite Found, Receipt,
   String.eqb_refl.
 repeat split; reflexivity.
Qed.
