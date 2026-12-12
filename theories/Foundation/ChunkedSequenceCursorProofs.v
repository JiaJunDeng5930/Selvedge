From Stdlib Require Import List PeanoNat Lia.
From Selvedge.Foundation Require Import ChunkedSequenceProofs ChunkedSequenceCursor.
Open Scope nat_scope.

Lemma block_start_bounds before :
 block_start before <= before /\ before - block_start before <= block_size.
Proof.
 destruct before as [|before]; [unfold block_start, block_size; cbn; lia|].
 unfold block_start. cbn [Nat.pred].
 pose proof (Nat.div_mod before block_size ltac:(unfold block_size; lia)).
 pose proof (Nat.mod_upper_bound before block_size ltac:(unfold block_size; lia)).
 rewrite Nat.mul_comm. lia.
Qed.

Theorem preceding_reads_at_most_one_block before :
 let start := block_start before in
 (start mod block_size + (before - start) + (block_size - 1)) / block_size <= 1.
Proof.
 cbn zeta. assert (Aligned : block_start before mod block_size = 0).
 { unfold block_start. apply Nat.Div0.mod_mul. }
 rewrite Aligned, Nat.add_0_l.
 assert ((before - block_start before + (block_size - 1)) / block_size < 2).
 { apply Nat.Div0.div_lt_upper_bound.
   destruct (block_start_bounds before); unfold block_size in *; lia. }
 lia.
Qed.

Theorem preceding_is_the_next_reversed_window {A} before (sequence : t A) :
 preceding before sequence =
 rev (firstn (before - block_start before) (skipn (block_start before) (contents sequence))).
Proof. unfold preceding. now rewrite range_contents. Qed.

Theorem reverse_windows_partition_the_selected_prefix {A} before (sequence : t A) :
 rev (firstn before (contents sequence)) =
 preceding before sequence ++ rev (firstn (block_start before) (contents sequence)).
Proof.
 destruct (block_start_bounds before) as [Start _].
 rewrite <- (firstn_skipn (block_start before) (firstn before (contents sequence))) at 1.
 rewrite rev_app_distr, firstn_firstn, Nat.min_l by exact Start.
 now rewrite skipn_firstn_comm, preceding_is_the_next_reversed_window.
Qed.

Theorem an_append_preserves_a_selected_window {A} before (sequence : t A) entries :
 before <= length sequence -> preceding before (extend entries sequence) = preceding before sequence.
Proof.
 intro Within. destruct (block_start_bounds before) as [Start _].
 rewrite !preceding_is_the_next_reversed_window, contents_extend, skipn_app.
 rewrite length_contents.
 replace (block_start before - length sequence) with 0 by lia.
 cbn [skipn]. rewrite firstn_app, length_skipn, length_contents.
 replace (before - block_start before - (length sequence - block_start before)) with 0 by lia.
 now rewrite app_nil_r.
Qed.

Theorem a_reversed_window_retains_record_positions {A} before offset (sequence : t A) :
 before <= length sequence -> offset < before - block_start before ->
 nth_error (preceding before sequence) offset = item_at (before - S offset) sequence.
Proof.
 intros Within Offset. destruct (block_start_bounds before) as [Start _].
 rewrite preceding_is_the_next_reversed_window, item_at_contents, nth_error_rev, length_firstn,
   length_skipn, length_contents, Nat.min_l by lia.
 assert (Below : (offset <? before - block_start before) = true) by now apply Nat.ltb_lt.
 rewrite Below, nth_error_firstn.
 assert (Index : (before - block_start before - S offset <? before - block_start before) = true)
   by (apply Nat.ltb_lt; lia).
 rewrite Index, nth_error_skipn. f_equal; lia.
Qed.

Local Lemma exists_blocks_observes_the_suffix {A} (test : A -> bool) (sequence : t A) fuel start :
 length sequence - start <= fuel ->
 exists_blocks test sequence fuel start = existsb test (skipn start (contents sequence)).
Proof.
 revert start. induction fuel as [|fuel IH]; intros start Enough.
 - cbn [exists_blocks]. rewrite skipn_all2; [reflexivity|rewrite length_contents; lia].
 - cbn [exists_blocks]. destruct (Nat.ltb_spec start (length sequence)) as [Within|Beyond].
   2: { rewrite skipn_all2; [reflexivity|now rewrite length_contents]. }
   remember (block_size - start mod block_size) as width eqn:Width.
   assert (Positive : 0 < width).
   { pose proof (Nat.mod_upper_bound start block_size ltac:(unfold block_size; lia)). lia. }
   rewrite range_contents.
   rewrite <- (firstn_skipn width (skipn start (contents sequence))) at 2.
   rewrite existsb_app.
   destruct (existsb test (firstn width (skipn start (contents sequence)))); cbn [orb].
   + reflexivity.
   + rewrite IH by lia. now rewrite skipn_skipn, Nat.add_comm.
Qed.

Theorem exists_after_observes_qualifying_records {A} (test : A -> bool) start (sequence : t A) :
 exists_after test start sequence = existsb test (skipn start (contents sequence)).
Proof. unfold exists_after. apply exists_blocks_observes_the_suffix; lia. Qed.
