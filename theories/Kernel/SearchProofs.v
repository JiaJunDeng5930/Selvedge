From Stdlib Require Import String Ascii List Bool NArith PeanoNat Lia.
From Selvedge.Foundation Require Import Json JsonObjectsProofs.
From Selvedge.Kernel Require Import Numbers Domain Codec Conversation Search Queries.
From Selvedge.Generated Require Import Commands.
Import ListNotations.
Open Scope string_scope.

Theorem lowercase_changes_exactly_the_uppercase_ascii_range : forall character,
 Search.lower_ascii character =
  let code := nat_of_ascii character in
  if Nat.leb 65 code && Nat.leb code 90 then ascii_of_nat (code+32) else character.
Proof. intros [b0 b1 b2 b3 b4 b5 b6 b7]; destruct b0,b1,b2,b3,b4,b5,b6,b7; reflexivity. Qed.

Theorem rejected_scope_contributes_no_history : forall normalize query project work id task value page,
 Search.selected project work id task value = false ->
 Search.collect_history normalize query project work id task value page = page.
Proof. intros; unfold Search.collect_history; rewrite H; reflexivity. Qed.

Theorem rejected_scope_contributes_no_titles : forall query project work id task value page,
 Search.selected project work id task value = false ->
 Search.collect_title query project work id task value page = page.
Proof. intros; unfold Search.collect_title; rewrite H; reflexivity. Qed.

Theorem a_matching_visible_record_has_its_original_position :
 forall normalize query summary index before after message role text capacity delivered,
 Search.readable message = Some (role,text) ->
 Search.contains query (normalize text) = true ->
 (0 < capacity)%N ->
 exists hit,
 Search.scan_message normalize query summary index message before after
  (Search.PageSelection 0 capacity delivered false) =
  (text,Search.PageSelection 0 (N.pred capacity) (hit::delivered) false) /\
 field "task" hit = Some (summary tt) /\
 field "message_index" hit = Some (number index) /\
 JsonObjects.equivalent hit
  (JObject [("task",summary tt);("message_index",number index);
    ("role",JString role);("snippet",JString (Search.snippet query (normalize text) text));
    ("before",JString (Search.context_prefix 180 (Search.earlier_text before)));
    ("after",JString (Search.context_prefix 180 after))]) = true.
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
 forall (delivered : list (unit -> json)) limit,
 fold_left (fun page result => Search.select_match result page) delivered
   (Search.PageSelection (N.of_nat (List.length delivered)) limit [] false) =
 Search.PageSelection 0 limit [] false.
Proof.
 intros delivered limit. induction delivered as [|hit rest IH]; [reflexivity|].
 replace (N.of_nat (List.length (hit :: rest))) with (N.succ (N.of_nat (List.length rest)))
   by (simpl length; symmetry; apply Nat2N.inj_succ).
 cbn [fold_left].
 assert (Skip : Search.select_match hit
     (Search.PageSelection (N.succ (N.of_nat (List.length rest))) limit [] false) =
   Search.PageSelection (N.of_nat (List.length rest)) limit [] false).
 { unfold Search.select_match.
   cbn [Search.another_match Search.remaining_offset Search.remaining_limit Search.reversed_hits].
   assert (Positive : N.eqb (N.succ (N.of_nat (List.length rest))) 0 = false)
     by (apply N.eqb_neq; lia).
   now rewrite Positive, N.pred_succ. }
 now rewrite Skip.
Qed.
