From Stdlib Require Import List PeanoNat NArith Lia.
From Selvedge.Foundation Require IndexedRegistry IndexedRegistryProofs.
From Selvedge.Foundation Require Export ChunkedSequence.
Import ListNotations.
Open Scope nat_scope.

Lemma flatten_append_tail {A} (chunks : list (list A)) tail more :
 flatten chunks (tail ++ more) = flatten chunks tail ++ more.
Proof. unfold flatten. induction chunks as [|chunk rest IH]; cbn [fold_right]; [reflexivity|]. rewrite IH, app_assoc; reflexivity. Qed.

Lemma contents_append {A} (sequence : t A) entry :
 contents (append entry sequence) = contents sequence ++ [entry].
Proof.
 unfold append, contents.
 destruct (fills_block (S (pending_length sequence)));
 cbn [blocks pending].
 - rewrite IndexedRegistryProofs.contents_append. unfold flatten. rewrite fold_right_app.
   cbn [fold_right rev]. rewrite app_nil_r. apply flatten_append_tail.
 - cbn [rev]. apply flatten_append_tail.
Qed.

Lemma contents_extend {A} (entries : list A) (sequence : t A) :
 contents (extend entries sequence) = contents sequence ++ entries.
Proof.
 unfold extend. revert sequence. induction entries as [|entry rest IH]; intro sequence; cbn [fold_left].
 - now rewrite app_nil_r.
 - rewrite IH, contents_append, <- app_assoc. reflexivity.
Qed.

Lemma contents_from_list {A} (entries : list A) : contents (from_list entries) = entries.
Proof. unfold from_list. rewrite contents_extend. reflexivity. Qed.

Lemma flatten_length {A} (chunks : list (list A)) tail :
 Forall (fun block => List.length block = block_size) chunks ->
 List.length (flatten chunks tail) = List.length chunks * block_size + List.length tail.
Proof.
 unfold flatten. intro Full. induction Full; cbn [fold_right List.length Nat.mul]; [reflexivity|].
 rewrite length_app, IHFull, H, Nat.add_assoc. reflexivity.
Qed.

Lemma length_contents {A} (sequence : t A) :
 List.length (contents sequence) = length sequence.
Proof.
 unfold contents, length. rewrite flatten_length by apply blocks_full.
 rewrite length_rev, pending_length_matches.
 rewrite <- IndexedRegistryProofs.contents_length, Nat2N.id. reflexivity.
Qed.

Local Lemma skipn_head {A} (values : list A) position :
 skipn position values =
 match nth_error values position with Some value => value :: skipn (S position) values | None => [] end.
Proof.
 revert values. induction position; intros [|value rest]; cbn; try reflexivity.
 now apply IHposition.
Qed.

Local Lemma registry_lookup_nth {A} (values : list A) position :
 Registry.registry_at (N.of_nat position) values = nth_error values position.
Proof.
 revert values. induction position as [|position IH]; intros [|value values]; try reflexivity.
 cbn [Registry.registry_at nth_error]. rewrite Nat2N.inj_succ.
 assert (Positive : N.eqb (N.succ (N.of_nat position)) 0 = false) by (apply N.eqb_neq; lia).
 now rewrite Positive, N.pred_succ, IH.
Qed.

Local Lemma collect_window {A} (registry : IndexedRegistry.t A) start count :
 IndexedRegistry.collect registry (N.of_nat start) count =
 firstn count (skipn start (IndexedRegistry.contents registry)).
Proof.
 revert start. induction count as [|count IH]; intro start; [reflexivity|].
 cbn [IndexedRegistry.collect].
 rewrite <- IndexedRegistryProofs.contents_lookup.
 rewrite registry_lookup_nth.
 rewrite (skipn_head (IndexedRegistry.contents registry) start) at 1.
 destruct (nth_error (IndexedRegistry.contents registry) start); [|reflexivity].
 cbn [firstn]. now rewrite <- Nat2N.inj_succ, IH.
Qed.

Local Lemma flatten_split {A} (chunks more : list (list A)) tail :
 flatten (chunks ++ more) tail = flatten chunks (flatten more tail).
Proof. unfold flatten. apply fold_right_app. Qed.

Local Lemma flatten_skip_blocks {A} (chunks : list (list A)) tail skipped :
 Forall (fun block => List.length block = block_size) chunks ->
 skipped <= List.length chunks ->
 skipn (skipped * block_size) (flatten chunks tail) = flatten (skipn skipped chunks) tail.
Proof.
 revert chunks. induction skipped as [|skipped IH].
 - reflexivity.
 - intros [|chunk chunks] Full Bound; [cbn in Bound; lia|].
   inversion Full as [|? ? Size More]; subst.
   change (skipn (block_size + skipped * block_size) (chunk ++ flatten chunks tail) =
     flatten (skipn skipped chunks) tail).
   rewrite skipn_app, skipn_all2 by lia.
   cbn [app]. rewrite Size.
   replace (block_size + skipped * block_size - block_size) with (skipped * block_size) by lia.
   apply IH; [exact More|cbn in Bound; lia].
Qed.

Local Lemma firstn_skipn_app_within {A} (left right : list A) start count :
 start + count <= List.length left ->
 firstn count (skipn start (left ++ right)) = firstn count (skipn start left).
Proof.
 intro Within. rewrite skipn_app.
 replace (start - List.length left) with 0 by lia.
 cbn [skipn]. rewrite firstn_app, length_skipn.
 replace (count - (List.length left - start)) with 0 by lia.
 now rewrite app_nil_r.
Qed.

Local Lemma flatten_window {A} (chunks : list (list A)) tail offset count covered :
 Forall (fun block => List.length block = block_size) chunks ->
 offset + count <= covered * block_size ->
 firstn count (skipn offset (flatten (firstn covered chunks)
    (if List.length chunks <? covered then tail else []))) =
 firstn count (skipn offset (flatten chunks tail)).
Proof.
 intros Full Coverage. destruct (Nat.ltb_spec (List.length chunks) covered) as [All|Prefix].
 - rewrite (firstn_all2 (n:=covered) chunks) by lia. reflexivity.
 - assert (Split : flatten chunks tail =
     flatten (firstn covered chunks) [] ++ flatten (skipn covered chunks) tail).
   { rewrite <- flatten_append_tail. cbn [app].
     rewrite <- flatten_split, firstn_skipn. reflexivity. }
   rewrite Split. apply eq_sym, firstn_skipn_app_within.
   rewrite flatten_length.
   + rewrite length_firstn, Nat.min_l by lia. lia.
   + clear Coverage Prefix Split. revert chunks Full.
     induction covered; intros [|chunk chunks] Full; cbn; auto.
     inversion Full; auto.
Qed.

Local Lemma skipn_sum {A} (values : list A) first extra :
 skipn extra (skipn first values) = skipn (first + extra) values.
Proof.
 revert values. induction first as [|first IH]; intros [|value rest]; cbn; try reflexivity; auto.
 destruct extra; reflexivity.
Qed.

Local Lemma skipn_preserves_blocks {A} (chunks : list (list A)) first :
 Forall (fun block => List.length block = block_size) chunks ->
 Forall (fun block => List.length block = block_size) (skipn first chunks).
Proof.
 revert chunks. induction first as [|first IH].
 - intros chunks Full. exact Full.
 - intros [|chunk chunks] Full; [constructor|].
   cbn [skipn]. apply IH. now inversion Full.
Qed.

Theorem range_contents {A} (sequence : t A) start count :
 range start count sequence = firstn count (skipn start (contents sequence)).
Proof.
 unfold range. destruct (Nat.ltb_spec start (length sequence)) as [Within|Past].
 2: { rewrite skipn_all2 by now rewrite length_contents. now destruct count. }
 remember (start / block_size) as first eqn:First.
 remember (start mod block_size) as offset eqn:Offset.
 remember ((offset + count + (block_size - 1)) / block_size) as covered eqn:Covered.
 pose proof (Nat.div_mod start block_size ltac:(unfold block_size; lia)) as Start.
 rewrite <- First, <- Offset in Start.
 pose proof (Nat.mod_upper_bound (offset + count + (block_size - 1)) block_size ltac:(unfold block_size; lia)) as Remainder.
 pose proof (Nat.div_mod (offset + count + (block_size - 1)) block_size ltac:(unfold block_size; lia)) as Span.
 rewrite <- Covered in Span.
 assert (Coverage : offset + count <= covered * block_size) by (unfold block_size in *; lia).
 pose proof (pending_short sequence) as Short.
 unfold length in Within.
 rewrite collect_window.
 rewrite <- IndexedRegistryProofs.contents_length, Nat2N.id in Within |- *.
 set (all := IndexedRegistry.contents (blocks sequence)) in *.
 assert (Bound : first <= List.length all) by (unfold block_size in *; lia).
 assert (Tail : (List.length all <? first + covered) = (List.length (skipn first all) <? covered)).
 { rewrite length_skipn.
   destruct (Nat.ltb_spec (List.length all) (first + covered)),
     (Nat.ltb_spec (List.length all - first) covered); try reflexivity; lia. }
 rewrite Tail, flatten_window by (try exact Coverage; apply skipn_preserves_blocks, blocks_full).
 rewrite <- flatten_skip_blocks by (try exact Bound; apply blocks_full).
 rewrite Nat.mul_comm in Start. rewrite skipn_sum, <- Start. reflexivity.
Qed.

Theorem after_contents {A} (sequence : t A) start :
 after start sequence = skipn start (contents sequence).
Proof.
 unfold after. rewrite range_contents, firstn_all2; [reflexivity|].
 now rewrite length_skipn, length_contents.
Qed.

Theorem item_at_contents {A} (sequence : t A) index :
 item_at index sequence = nth_error (contents sequence) index.
Proof.
 unfold item_at. rewrite range_contents, skipn_head.
 now destruct (nth_error (contents sequence) index).
Qed.
