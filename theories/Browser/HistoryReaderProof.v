From Stdlib Require Import NArith Lia Bool String.
From Selvedge.Interaction Require Import Codec HistoryWindow HistoryWindowProofs.
Open Scope string_scope.
From Selvedge.Browser Require Import HistoryReader.
From Selvedge.Foundation Require Import Json JsonProofs.
Open Scope N_scope.

Theorem latest_ends_at_commit extent :
 finish (newest extent) = extent /\ width (newest extent) = N.min page extent.
Proof. unfold newest, width. cbn [first finish]. lia. Qed.

Theorem search_opens_at_original_position row position :
 position < cursor row ->
 contains (requested_window row (known row) (Locate position) Synchronize) position = true.
Proof.
 intro Present. unfold requested_window, current, selection.
 destruct (contains (known row) position) eqn:Here; [exact Here|].
 unfold contains, around, page. cbn [first finish].
 change (96 / 2) with 48. rewrite andb_true_iff, N.leb_le, N.ltb_lt. lia.
Qed.

Lemma adjacent_bounded resident extent way :
 width (adjacent extent resident way) <= maximum.
Proof.
 destruct way; unfold width, adjacent; cbn [finish first]; lia.
Qed.

Lemma selection_bounded resident row dest :
 width resident <= maximum -> width (selection dest row resident) <= maximum.
Proof.
 intro Bound. assert (page <= maximum) by (unfold page, maximum; lia).
 destruct dest; unfold selection.
 - destruct (_ && _) eqn:Choice.
   + apply andb_true_iff in Choice as [_ Fits]. apply N.leb_le in Fits. exact Fits.
   + rewrite (proj2 (latest_ends_at_commit _)). lia.
 - destruct (_ =? _).
   2: { destruct (_ && _) eqn:Choice; [|exact Bound].
        apply andb_true_iff in Choice as [_ Fits]. apply N.leb_le in Fits. exact Fits. }
   unfold resume.
   remember (value_or Json.JNull (Json.field "history_resume" row)) as saved.
   destruct (natural_field "start" saved), (natural_field "count" saved);
     unfold width, newest; cbn [first finish]; lia.
 - destruct (contains _ _); [exact Bound|]. unfold width, around. cbn [first finish]. lia.
Qed.

Theorem reader_bounds_resident_span row resident dest action :
 width resident <= maximum ->
 width (requested_window row resident dest action) <= maximum.
Proof.
 intro Bound. assert (page <= maximum) by (unfold page, maximum; lia).
 assert (width (current row resident dest) <= maximum) as Current.
 { unfold current. destruct dest; try apply selection_bounded; auto.
   destruct (_ && _); [|now apply selection_bounded].
   destruct (preceding row); [|exact Bound].
   destruct (List.forallb _ _); [rewrite (proj2 (latest_ends_at_commit _)); lia|exact Bound]. }
 destruct action as [|way|]; [exact Current| |exact Current].
 unfold requested_window, extend. destruct way.
 - destruct (preceding row); [|apply adjacent_bounded].
   destruct (_ <? _); [rewrite (proj2 (latest_ends_at_commit _)); lia|apply adjacent_bounded].
 - destruct (following row); [|apply adjacent_bounded].
   destruct (_ <=? _); [unfold width; cbn [first finish]; lia|apply adjacent_bounded].
Qed.

(** Moving one page in either direction reads only the newly exposed records,
    even after enough scrolling to evict the far end of the excerpt. *)
Lemma adjacent_transfer extent resident way :
 first resident <= finish resident -> finish resident <= extent ->
 width (requested (read_plan resident (adjacent extent resident way))) <= page.
Proof.
 intros. assert (page < maximum) by (unfold page, maximum; lia).
 destruct resident as [a b]. cbn [first finish] in *.
 destruct way; unfold read_plan, adjacent, width; cbn [first finish];
 repeat match goal with
 | |- context [if ?test then _ else _] =>
   let Case := fresh in destruct test eqn:Case;
   [rewrite andb_true_iff, N.ltb_lt, N.eqb_eq in Case |
    rewrite andb_false_iff, N.ltb_ge, N.eqb_neq in Case]
 end; cbn [requested first finish]; lia.
Qed.

Theorem scrolling_reads_at_most_one_page row resident way :
 first resident <= finish resident -> finish resident <= cursor row ->
 width (requested (read_plan resident (requested_window row resident Stay (Extend way)))) <= page.
Proof.
 intros. unfold requested_window, extend. destruct way.
 - destruct (preceding row) as [prior|]; [|now apply adjacent_transfer].
   destruct (_ <? _) eqn:Gap; [|now apply adjacent_transfer].
   apply N.ltb_lt in Gap. unfold adjacent in Gap. cbn [first] in Gap.
   apply N.le_trans with (m := width (newest (N.succ prior))).
   + pose proof (read_plan_bounds resident (newest (N.succ prior))
       ltac:(unfold newest; cbn [first finish]; lia)) as Budget. cbn zeta in Budget. lia.
   + rewrite (proj2 (latest_ends_at_commit _)). lia.
 - destruct (following row) as [later|]; [|now apply adjacent_transfer].
   destruct (_ <=? _) eqn:Gap; [|now apply adjacent_transfer].
   unfold read_plan, width. cbn [first finish].
   repeat match goal with
   | |- context [if ?test then _ else _] =>
     let Case := fresh in destruct test eqn:Case;
     [rewrite andb_true_iff, N.ltb_lt, N.eqb_eq in Case|]
   end; cbn [requested first finish]; lia.
Qed.

Theorem failed_read_waits_for_retry row generation dest outputs :
 has_failure row generation = true ->
 plan row generation dest Synchronize outputs = None /\
 exists request, plan row generation dest Retry outputs = Some request.
Proof. intro Failed. unfold plan, blocked. rewrite Failed. split; [reflexivity|eexists; reflexivity]. Qed.


Theorem receipt_identifies_both_ranges expected delivered :
 valid_receipt expected delivered = true ->
 (forall name, List.In name receipt_identity ->
    exists supplied, field name expected = Some supplied /\ field name delivered = Some supplied) /\
 natural_field "length" delivered = natural_field "limit" expected /\
 exists before after, natural_field "cursor" expected = Some before /\
   natural_field "cursor" delivered = Some after /\ before <= after.
Proof.
 unfold valid_receipt. rewrite andb_true_iff. intros [Identity Counts].
 split.
 - intros name Member. rewrite List.forallb_forall in Identity.
   specialize (Identity name Member). unfold receipt_field in Identity.
   destruct (field name expected) as [lhs|], (field name delivered) as [rhs|]; try discriminate.
   apply equal_reflects_equality in Identity. subst. eexists. auto.
 - destruct (natural_field "limit" expected), (natural_field "length" delivered),
     (natural_field "cursor" expected), (natural_field "cursor" delivered); try discriminate.
   rewrite !andb_true_iff, N.eqb_eq, N.leb_le in Counts.
   destruct Counts as [[[Same Earlier] _] _]. subst. split; [reflexivity|].
   do 2 eexists. auto.
Qed.
