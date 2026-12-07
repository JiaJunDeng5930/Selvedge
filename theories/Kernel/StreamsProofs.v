From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Utf8 TextMetricsProofs TextJsonRoundtripUtf8 TextJsonRoundtripTokens.
From Selvedge.Kernel Require Import Streams.
Import ListNotations.

Lemma key_equal_true : forall left right, key_equal left right = true <-> left = right.
Proof.
  intros [task ticket] [other_task other_ticket]. unfold key_equal;cbn.
  rewrite andb_true_iff,!N.eqb_eq. split;[intros [-> ->];reflexivity|intro H;inversion H;auto].
Qed.
Lemma updated_stream_keeps_identity : forall delta config entry index text updated,
  update_part delta config entry index text = Some updated ->
  stream_identity updated = stream_identity entry.
Proof.
  intros delta config entry index text updated H. unfold update_part in H.
  match type of H with context[if ?accepted then Some _ else None] => destruct accepted end;inversion H;reflexivity.
Qed.
Theorem stream_update_preserves_all_invocation_identities : forall delta config key index text streams,
  map stream_identity (fst (update delta config key index text streams)) = map stream_identity streams.
Proof.
  intros delta config key index text streams. induction streams as [|entry rest IH];cbn;auto.
  destruct (key_equal (stream_identity entry) key).
  - destruct (update_part delta config entry index text) eqn:updated;cbn;[|reflexivity].
    apply updated_stream_keeps_identity in updated. now rewrite updated.
  - destruct (update delta config key index text rest) eqn:tail;cbn in *.
    rewrite IH. reflexivity.
Qed.
Theorem finishing_a_stream_preserves_every_unrelated_invocation : forall config key streams entry,
  In entry (fst (step config (Finish key) streams)) <->
  In entry streams /\ stream_identity entry <> key.
Proof.
  intros config key streams entry. cbn. rewrite filter_In,negb_true_iff.
  split.
  - intros [member different]. split;[exact member|].
    intro E. assert (same : key_equal (stream_identity entry) key = true) by (apply key_equal_true;exact E).
    rewrite same in different;discriminate.
  - intros [member different]. split;[exact member|].
    destruct (key_equal (stream_identity entry) key) eqn:same;[|reflexivity].
    apply key_equal_true in same. contradiction.
Qed.
Theorem browser_restoration_preserves_the_complete_snapshot : forall restored previous,
  step browser_configuration (Restore restored) previous = (normalized_state restored,true).
Proof. reflexivity. Qed.

Theorem unadmitted_namespace_preserves_stream_state : forall config valid namespace source received streams,
  string_field "namespace" source = Some received ->
  (valid = false \/ received <> namespace) ->
  match decode_event_in_namespace valid namespace source with
  | Some notice => step config notice streams
  | None => (streams,false)
  end = (streams,false).
Proof.
  intros config valid namespace source received streams Namespace Unadmitted.
  unfold decode_event_in_namespace. rewrite Namespace.
  destruct valid eqn:Valid;cbn;[|reflexivity].
  destruct (String.eqb received namespace) eqn:Same;cbn;[|reflexivity].
  apply String.eqb_eq in Same. destruct Unadmitted as [Invalid|Foreign];[discriminate|contradiction].
Qed.

Open Scope string_scope.

Local Lemma put_part_value parts index text :
 part_value (put_part (StreamPart index text) parts) index = Some text.
Proof.
 induction parts as [|[other previous] rest IH]; cbn [put_part part_index].
 - unfold part_value; cbn. now rewrite N.eqb_refl.
 - destruct (N.eqb other index) eqn:Same;
   unfold part_value in *; cbn [find part_index part_text]; rewrite ?Same, ?N.eqb_refl; auto.
Qed.

Local Lemma put_part_overwrite parts index first second :
 put_part (StreamPart index second) (put_part (StreamPart index first) parts) =
 put_part (StreamPart index second) parts.
Proof.
 induction parts as [|[other previous] rest IH]; cbn [put_part part_index].
 - now rewrite N.eqb_refl.
 - destruct (N.eqb other index) eqn:Same; cbn [put_part part_index]; rewrite ?Same, ?N.eqb_refl; [reflexivity|now rewrite IH].
Qed.

Local Lemma accepted_joined_delta_preserves_sequential_update entry index previous first second final :
 part_value (stream_parts entry) index = Some previous ->
 Utf8.well_formed previous = true -> Utf8.well_formed first = true -> Utf8.well_formed second = true ->
 update_part true browser_configuration entry index (first ++ second) = Some final ->
 exists middle,
  update_part true browser_configuration entry index first = Some middle /\
  update_part true browser_configuration middle index second = Some final.
Proof.
 intros Present Previous First Second Accepted.
 unfold update_part in Accepted. rewrite Present, string_append_assoc in Accepted.
 cbn [browser_configuration bounded negb] in Accepted.
 rewrite orb_true_r, andb_true_r in Accepted.
 destruct (text_within_budget ((previous ++ first) ++ second)) eqn:FinalBudget in Accepted; [|discriminate].
 inversion Accepted; subst final.
 assert (FirstBudget : text_within_budget (previous ++ first) = true).
 { unfold text_within_budget in *. eapply utf16_budget_accepts_valid_prefix; eauto using well_formed_append. }
 eexists; split.
 - unfold update_part. rewrite Present. cbn [browser_configuration bounded negb].
   now rewrite orb_true_r, andb_true_r, FirstBudget.
 - unfold update_part. cbn [stream_parts stream_identity browser_configuration bounded negb].
   rewrite put_part_value, orb_true_r, andb_true_r, FinalBudget, put_part_overwrite. reflexivity.
Qed.

Local Lemma concat_empty_cons text rest :
 String.concat "" (text::rest) = text ++ String.concat "" rest.
Proof. assert (Empty : text ++ "" = text) by (induction text; cbn; congruence).
 destruct rest; cbn [String.concat String.append]; [now rewrite Empty|reflexivity]. Qed.

Local Lemma joined_deltas_valid texts :
 Forall (fun text => Utf8.well_formed text = true) texts ->
 Utf8.well_formed (String.concat "" texts) = true.
Proof.
 induction texts as [|text rest IH]; intros Valid; [reflexivity|].
 inversion Valid; subst. rewrite concat_empty_cons. now apply well_formed_append; [|apply IH].
Qed.

(** For an existing part, acceptance of a joined response implies admission of
    every non-replaced intermediate prefix and yields the same stored part. *)
Theorem accepted_joined_deltas_preserve_sequential_updates rest first entry index previous final :
 part_value (stream_parts entry) index = Some previous ->
 Utf8.well_formed previous = true ->
 Forall (fun text => Utf8.well_formed text = true) (first::rest) ->
 update_part true browser_configuration entry index (String.concat "" (first::rest)) = Some final ->
 fold_left (fun current text =>
  match current with
  |Some value=>update_part true browser_configuration value index text
  |None=>None
  end) (first::rest) (Some entry) = Some final.
Proof.
 revert first entry previous final; induction rest as [|second rest IH];
 intros first entry previous final Present Previous Valid Joined.
 - exact Joined.
 - inversion Valid as [|? ? First Suffix]; subst.
   rewrite concat_empty_cons in Joined.
   destruct (accepted_joined_delta_preserves_sequential_update _ _ _ _ _ _ Present Previous First
     (joined_deltas_valid _ Suffix) Joined) as [middle [Middle Final]].
   assert (Retained : part_value (stream_parts middle) index = Some (previous ++ first)).
   { unfold update_part in Middle. rewrite Present in Middle.
     destruct (_ || _) eqn:Admitted in Middle; [|discriminate].
     inversion Middle. apply put_part_value. }
   cbn [fold_left]. rewrite Middle.
   eapply IH; eauto using well_formed_append.
Qed.
