From Stdlib Require Import List Bool NArith PeanoNat Lia.
From Selvedge.Interaction Require Import HistoryWindow.
Open Scope N_scope.

(** The statement uses the positions sent over HTTP and passed to slice.
    Its specification is a passage in the one committed sequence. *)
Section Passage.
Context {A : Type}.
Definition passage span (records : list A) :=
 firstn (N.to_nat (width span)) (skipn (N.to_nat (first span)) records).
Definition assemble resident transfer (local delivered : list A) :=
 let reused := firstn (N.to_nat (reuse_count transfer))
   (skipn (N.to_nat (reuse_offset resident transfer)) local) in
 if prepend transfer then delivered ++ reused else reused ++ delivered.

Lemma passage_split a b c (records : list A) :
 a <= b -> b <= c ->
 passage (Interval a b) records ++ passage (Interval b c) records =
 passage (Interval a c) records.
Proof.
 intros. unfold passage, width. cbn [first finish].
 pose proof (firstn_skipn (N.to_nat (b-a))
    (firstn (N.to_nat (c-a)) (skipn (N.to_nat a) records))) as Join.
 rewrite firstn_firstn, skipn_firstn_comm, skipn_skipn in Join.
 replace (Nat.min _ _) with (N.to_nat (b-a)) in Join by lia.
 replace (N.to_nat (c-a) - N.to_nat (b-a))%nat with (N.to_nat (c-b)) in Join by lia.
 replace (N.to_nat (b-a) + N.to_nat a)%nat with (N.to_nat b) in Join by lia.
 exact Join.
Qed.

Lemma passage_reuse resident sub (records : list A) :
 first resident <= first sub -> first sub <= finish sub -> finish sub <= finish resident ->
 firstn (N.to_nat (width sub)) (skipn (N.to_nat (first sub - first resident)) (passage resident records)) =
 passage sub records.
Proof.
 intros. unfold passage, width.
 rewrite skipn_firstn_comm, skipn_skipn, firstn_firstn. f_equal; [lia|]. f_equal. lia.
Qed.

Theorem read_plan_preserves_passage resident wanted (records : list A) :
 let transfer := read_plan resident wanted in
 assemble resident transfer (passage resident records) (passage (requested transfer) records) =
 passage wanted records.
Proof.
 destruct resident as [a b],wanted as [c d].
 unfold read_plan. cbn [first finish].
 destruct ((N.max a c <? N.min b d) && (N.max a c =? c)) eqn:Right.
 - apply andb_true_iff in Right as [Lt Same]. apply N.ltb_lt in Lt. apply N.eqb_eq in Same.
   unfold assemble, reuse_count, reuse_offset. cbn [prepend requested kept]. rewrite Same.
   rewrite passage_reuse by (cbn [first finish]; lia). apply passage_split; lia.
 - destruct ((N.max a c <? N.min b d) && (N.min b d =? d)) eqn:Left.
   + apply andb_true_iff in Left as [Lt Same]. apply N.ltb_lt in Lt. apply N.eqb_eq in Same.
     unfold assemble, reuse_count, reuse_offset. cbn [prepend requested kept]. rewrite Same.
     rewrite passage_reuse by (cbn [first finish]; lia). apply passage_split; lia.
   + unfold assemble, reuse_count, reuse_offset, width. cbn [prepend requested kept first finish].
     now rewrite N.sub_diag.
Qed.

Theorem lookup_uses_committed_position span position (records : list A) :
 contains span position = true ->
 lookup (first span) position (passage span records) = nth_error records (N.to_nat position).
Proof.
 unfold contains. rewrite andb_true_iff. intros [Lower Upper].
 unfold lookup, passage, width. rewrite Lower, nth_error_firstn.
 apply N.leb_le in Lower. apply N.ltb_lt in Upper.
 destruct (Nat.ltb _ _) eqn:Inside.
 - rewrite nth_error_skipn. f_equal. lia.
 - apply Nat.ltb_ge in Inside. lia.
Qed.
End Passage.

Theorem read_plan_bounds resident wanted :
 first wanted <= finish wanted ->
 let transfer := read_plan resident wanted in
 first wanted <= first (requested transfer) /\
 finish (requested transfer) <= finish wanted /\
 width (requested transfer) + reuse_count transfer = width wanted.
Proof.
 destruct resident as [a b], wanted as [c d].
 unfold read_plan, reuse_count, width. cbn [first finish]. intro.
 repeat match goal with
 | |- context [if ?test then _ else _] =>
   let Case := fresh in destruct test eqn:Case;
   [apply andb_true_iff in Case as [? ?]; rewrite N.ltb_lt, N.eqb_eq in * | ]
 end; cbn [kept requested first finish]; lia.
Qed.
