From Stdlib Require Import NArith Lia Bool.
From Selvedge.Interaction Require Import HistoryWindow HistoryWindowProofs.
From Selvedge.Browser Require Import HistoryReader.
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

Lemma selection_bounded resident extent dest :
 width resident <= maximum -> width (selection dest extent resident) <= maximum.
Proof.
 intro Bound. assert (page <= maximum) by (unfold page, maximum; lia).
 destruct dest; unfold selection.
 - destruct (_ && _) eqn:Choice.
   + apply andb_true_iff in Choice as [_ Fits]. apply N.leb_le in Fits. exact Fits.
   + rewrite (proj2 (latest_ends_at_commit _)). lia.
 - destruct (_ =? _); [rewrite (proj2 (latest_ends_at_commit _)); lia|exact Bound].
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

Theorem failed_read_waits_for_retry row generation dest :
 has_failure row generation = true ->
 plan row generation dest Synchronize = None /\
 exists request, plan row generation dest Retry = Some request.
Proof. intro Failed. unfold plan. rewrite Failed. split; [reflexivity|eexists; reflexivity]. Qed.

Theorem append_is_contiguous_and_bounded offset previous next count :
 admit_append offset previous next count = true ->
 offset = 0 /\ previous + count = next /\ next <= maximum.
Proof.
 unfold admit_append, complete. cbn [first finish].
 rewrite !andb_true_iff, !N.eqb_eq, N.leb_le. lia.
Qed.
