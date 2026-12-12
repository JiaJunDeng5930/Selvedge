From Stdlib Require Import String Ascii List Bool NArith PeanoNat Lia.
From Selvedge.Foundation Require Import Json JsonObjectsProofs.
From Selvedge.Foundation Require ChunkedSequence ChunkedSequenceCursor ChunkedSequenceCursorProofs.
From Selvedge.Kernel Require Import Numbers Domain Codec Conversation Search.
From Selvedge.Kernel Require SearchPosition State.
Import ListNotations.
Open Scope string_scope.

Theorem lowercase_changes_exactly_the_uppercase_ascii_range : forall character,
 Search.lower_ascii character =
  let code := nat_of_ascii character in
  if Nat.leb 65 code && Nat.leb code 90 then ascii_of_nat (code+32) else character.
Proof. intros [b0 b1 b2 b3 b4 b5 b6 b7]; destruct b0,b1,b2,b3,b4,b5,b6,b7; reflexivity. Qed.

Theorem rejected_scope_contributes_no_history : forall normalize query project work id task value resume page,
 Search.selected project work id task value = false ->
 Search.collect_history normalize query project work id task value resume page = page.
Proof. intros; unfold Search.collect_history; rewrite H; reflexivity. Qed.

Theorem rejected_scope_contributes_no_titles : forall query project work id task value page,
 Search.selected project work id task value = false ->
 Search.collect_title query project work id task value page = page.
Proof. intros; unfold Search.collect_title; rewrite H; reflexivity. Qed.

Theorem a_matching_visible_record_has_its_original_position :
 forall normalize query summary task index before after message role text capacity delivered,
 Search.readable message = Some (role,text) ->
 Search.contains query (normalize text) = true ->
 (0 < capacity)%N ->
 exists hit,
 Search.scan_message normalize query summary task index message before after
  (Search.PageSelection 0 capacity delivered None) =
  (Some (index,text),Search.PageSelection 0 (N.pred capacity) (hit::delivered) None) /\
 field "task" hit = Some (summary tt) /\
 field "message_index" hit = Some (number index) /\
 JsonObjects.equivalent hit
  (JObject [("task",summary tt);("message_index",number index);
    ("role",JString role);("snippet",JString (Search.snippet query (normalize text) text));
    ("before",JString (Search.context_prefix 180 (before tt)));
    ("after",JString (Search.context_prefix 180 (Search.newer_text after)))]) = true.
Proof.
 intros until delivered. intros Read Matched Space.
 assert (Available : N.eqb capacity 0 = false) by (apply N.eqb_neq; lia).
 unfold Search.scan_message. rewrite Read, Matched.
 unfold Search.select_match. cbn. rewrite Available.
 eexists; repeat split; try reflexivity.
 apply equivalent_is_reflexive.
Qed.

Theorem provider_speech_uses_the_conversation_decoder : forall origin value,
 Selvedge.Kernel.Domain.provider_assistant_message value = true ->
 Search.readable (ModelContext origin value) = Some ("assistant",Conversation.provider_text value).
Proof.
 intros; unfold Search.readable.
 assert (Role : Conversation.json_message_role (Codec.message_json 0 (ModelContext origin value)) = Some "assistant").
 { change ((if Selvedge.Kernel.Domain.provider_assistant_message value then Some "assistant" else None) = Some "assistant").
   rewrite H; reflexivity. }
 assert (Text : as_string (Conversation.json_message_content (Codec.message_json 0 (ModelContext origin value))) =
  Some (Conversation.provider_text value)) by reflexivity.
 rewrite Role, Text; reflexivity.
Qed.

Theorem a_delivered_prefix_leaves_exactly_the_next_page :
 forall (delivered : list (SearchPosition.position * (unit -> json))) limit,
 fold_left (fun page '(position,result) => Search.select_match position result page) delivered
   (Search.PageSelection (N.of_nat (List.length delivered)) limit [] None) =
 Search.PageSelection 0 limit [] None.
Proof.
 intros delivered limit. induction delivered as [|[position hit] rest IH]; [reflexivity|].
 replace (N.of_nat (List.length ((position,hit) :: rest))) with (N.succ (N.of_nat (List.length rest)))
   by (simpl length; symmetry; apply Nat2N.inj_succ).
 cbn [fold_left].
 assert (Skip : Search.select_match position hit
     (Search.PageSelection (N.succ (N.of_nat (List.length rest))) limit [] None) =
   Search.PageSelection (N.of_nat (List.length rest)) limit [] None).
 { unfold Search.select_match.
   cbn [Search.another_match Search.lookahead Search.remaining_offset Search.remaining_limit Search.reversed_hits].
   assert (Positive : N.eqb (N.succ (N.of_nat (List.length rest))) 0 = false)
     by (apply N.eqb_neq; lia).
   now rewrite Positive, N.pred_succ. }
 now rewrite Skip.
Qed.

Theorem the_first_undelivered_match_establishes_the_continuation position build delivered :
 Search.select_match position build (Search.PageSelection 0 0 delivered None) =
 Search.PageSelection 0 0 delivered (Some position).
Proof. reflexivity. Qed.

Theorem a_message_continuation_seeks_to_its_original_record id task index newer :
 (N.to_nat index < task_history_length task)%nat ->
 hd_error (ChunkedSequenceCursor.preceding
   (fst (Search.history_start id task (Some (id,index,newer)))) (task_messages task)) =
 task_history_at (N.to_nat index) task.
Proof.
 intro InHistory. unfold Search.history_start. rewrite N.eqb_refl. cbn [fst].
 rewrite N2Nat.inj_succ, Nat.min_l by lia.
 change (nth_error (ChunkedSequenceCursor.preceding (S (N.to_nat index)) (task_messages task)) 0 =
   task_history_at (N.to_nat index) task).
 rewrite ChunkedSequenceCursorProofs.a_reversed_window_retains_record_positions.
 - unfold task_history_at. f_equal; lia.
 - exact InHistory.
 - unfold ChunkedSequenceCursor.block_start. cbn [Nat.pred].
   pose proof (Nat.div_mod (N.to_nat index) ChunkedSequence.block_size
     ltac:(unfold ChunkedSequence.block_size; lia)).
   rewrite Nat.mul_comm. lia.
Qed.

Theorem a_filled_page_stops_before_reading_another_window
 normalize query summary task history fuel before newer offset limit delivered position :
 Search.scan_blocks normalize query summary task history fuel before newer
   (Search.PageSelection offset limit delivered (Some position)) =
 Search.PageSelection offset limit delivered (Some position).
Proof. now destruct fuel. Qed.

Local Lemma scoped_scan_only_visits_earlier_tasks visit other before tasks :
 (forall id task page, (id < before)%N -> visit id task page = other id task page) ->
 forall page, Search.collect_tasks visit before tasks page = Search.collect_tasks other before tasks page.
Proof.
 intro Agrees. induction tasks as [|[id task] rest IH]; intro page; cbn [Search.collect_tasks]; [reflexivity|].
 destruct (Search.another_match page); [reflexivity|].
 destruct (N.ltb_spec0 id before) as [Earlier|Newer]; [rewrite Agrees by exact Earlier|]; apply IH.
Qed.

Local Lemma dense_scan_only_visits_earlier_tasks visit other value fuel before page :
 (fuel <= N.to_nat before)%nat ->
 (forall id task next, (id < before)%N -> visit id task next = other id task next) ->
 Search.collect_task_rows visit value fuel before page = Search.collect_task_rows other value fuel before page.
Proof.
 revert before page. induction fuel as [|fuel IH]; intros before page Enough Agrees; [reflexivity|].
 cbn [Search.collect_task_rows]. destruct (Search.another_match page); [reflexivity|].
 destruct (State.find_task (N.pred before) value) as [task|]; [|reflexivity].
 assert (Earlier : (N.pred before < before)%N).
 { destruct before as [|before]; [cbn in Enough; lia|]. now apply N.lt_pred_l. }
 rewrite Agrees by exact Earlier. apply IH.
 - rewrite N2Nat.inj_pred; lia.
 - intros id candidate next Lower. apply Agrees. lia.
Qed.

Theorem a_task_scan_respects_its_position_boundary value scope visit other before page :
 (forall id task next, (id < before)%N -> visit id task next = other id task next) ->
 Search.collect_tasks_before value scope visit before page =
 Search.collect_tasks_before value scope other before page.
Proof.
 intro Agrees. destruct scope as [tasks|]; unfold Search.collect_tasks_before.
 - now apply scoped_scan_only_visits_earlier_tasks.
 - apply dense_scan_only_visits_earlier_tasks; [lia|].
   intros id task next Earlier. apply Agrees. eapply N.lt_le_trans; [exact Earlier|apply N.le_min_l].
Qed.
