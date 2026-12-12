From Stdlib Require Import List PeanoNat NArith Lia.
From Selvedge.Foundation Require IndexedRegistry IndexedRegistryProofs IndexedRegistryChangesProofs.
From Selvedge.Foundation Require Import ChunkedSequenceProofs.
Import ListNotations.
Open Scope nat_scope.

Local Lemma minimum_difference_bounds {A} (changes : list (IndexedRegistry.difference A)) :
 forall limit,
 let boundary := fold_left (fun first row => N.min first (IndexedRegistry.difference_id _ row)) changes limit in
 (boundary <= limit)%N /\ forall row, In row changes -> (boundary <= IndexedRegistry.difference_id _ row)%N.
Proof.
 induction changes as [|first rest IH]; intro limit; cbn [fold_left].
 - split; [apply N.le_refl|intros row []].
 - destruct (IH (N.min limit (IndexedRegistry.difference_id _ first))) as [Within Later].
   split.
   + eapply N.le_trans; [exact Within|apply N.le_min_l].
   + intros row [Equal|Present].
     * subst row. eapply N.le_trans; [exact Within|apply N.le_min_r].
     * now apply Later.
Qed.

Local Lemma before_selected_differences {A} same_tree same_block (before after : IndexedRegistry.t A) limit id :
 (forall a b, same_tree a b = true -> a = b) ->
 (forall a b, same_block a b = true -> a = b) ->
 (id < match IndexedRegistry.changes same_tree same_block before after with
       | Some changed => fold_left (fun first row => N.min first (IndexedRegistry.difference_id _ row)) changed limit
       | None => 0%N end)%N ->
 IndexedRegistry.lookup id before = IndexedRegistry.lookup id after.
Proof.
 intros Trees Blocks. destruct (IndexedRegistry.changes same_tree same_block before after) as [changed|] eqn:Selected;
   intro Before; [|lia].
 eapply IndexedRegistryChangesProofs.changes_preserves_omitted_lookups; [exact Trees|exact Blocks|exact Selected|].
 intros row Present. destruct (minimum_difference_bounds changed limit) as [_ First].
 specialize (First row Present). lia.
Qed.

Local Lemma shared_block_boundary_limit {A} same_tree same_block (left right : IndexedRegistry.t (list A)) :
 (shared_block_boundary same_tree same_block left right <= N.min (IndexedRegistry.next left) (IndexedRegistry.next right))%N.
Proof.
 unfold shared_block_boundary. destruct (N.leb (IndexedRegistry.next left) (IndexedRegistry.next right));
   cbn beta iota zeta; destruct (IndexedRegistry.changes _ _ _ _) as [changed|]; try lia;
   exact (proj1 (minimum_difference_bounds changed _)).
Qed.

Local Lemma blocks_before_boundary_are_equal {A} same_tree same_block (left right : IndexedRegistry.t (list A)) id :
 (forall a b, same_tree a b = true -> a = b) ->
 (forall a b, same_block a b = true -> a = b) ->
 (id < shared_block_boundary same_tree same_block left right)%N ->
 IndexedRegistry.lookup id left = IndexedRegistry.lookup id right.
Proof.
 intros Trees Blocks. unfold shared_block_boundary.
 destruct (N.leb (IndexedRegistry.next left) (IndexedRegistry.next right)); cbn beta iota zeta; intro Within.
 - eapply before_selected_differences; eauto.
 - symmetry. eapply before_selected_differences; eauto.
Qed.

Local Lemma firstn_collected {A} (registry : IndexedRegistry.t A) count : forall start total,
 count <= total ->
 firstn count (IndexedRegistry.collect registry start total) = IndexedRegistry.collect registry start count.
Proof.
 induction count as [|count IH]; intros start [|total] Bound; try reflexivity; try lia.
 cbn [IndexedRegistry.collect]. destruct (IndexedRegistry.lookup start registry); cbn [firstn]; [|reflexivity].
 f_equal. apply IH. lia.
Qed.

Local Lemma collected_blocks_agree {A} (left right : IndexedRegistry.t A) count : forall start,
 (forall id, id < count -> IndexedRegistry.lookup (start + N.of_nat id)%N left =
   IndexedRegistry.lookup (start + N.of_nat id)%N right) ->
 IndexedRegistry.collect left start count = IndexedRegistry.collect right start count.
Proof.
 induction count as [|count IH]; intros start Agree; cbn [IndexedRegistry.collect]; [reflexivity|].
 pose proof (Agree 0 ltac:(lia)) as Initial. rewrite N.add_0_r in Initial.
 rewrite Initial. destruct (IndexedRegistry.lookup start right); [|reflexivity].
 f_equal. apply IH. intros id Within.
 replace (N.succ start + N.of_nat id)%N with (start + N.of_nat (S id))%N by lia.
 apply Agree. lia.
Qed.

Local Lemma indexed_block_prefix_agrees {A} (left right : IndexedRegistry.t A) count :
 count <= List.length (IndexedRegistry.contents left) ->
 count <= List.length (IndexedRegistry.contents right) ->
 (forall id, id < count -> IndexedRegistry.lookup (N.of_nat id) left = IndexedRegistry.lookup (N.of_nat id) right) ->
 firstn count (IndexedRegistry.contents left) = firstn count (IndexedRegistry.contents right).
Proof.
 intros Left Right Agree.
 rewrite <- (Nat2N.id (List.length (IndexedRegistry.contents left))), IndexedRegistryProofs.contents_length in Left.
 rewrite <- (Nat2N.id (List.length (IndexedRegistry.contents right))), IndexedRegistryProofs.contents_length in Right.
 unfold IndexedRegistry.contents at 1 2. rewrite !firstn_collected by assumption.
 apply collected_blocks_agree. intros id Within. rewrite !N.add_0_l. now apply Agree.
Qed.

Local Lemma sealed_blocks_are_history_prefix {A} (chunks : list (list A)) tail count :
 Forall (fun block => List.length block = block_size) chunks ->
 count <= List.length chunks ->
 firstn (count * block_size) (flatten chunks tail) = flatten (firstn count chunks) [].
Proof.
 intros Full Within.
 assert (FullPrefix : Forall (fun block => List.length block = block_size) (firstn count chunks)).
 { rewrite <- (firstn_skipn count chunks) in Full at 1. now apply Forall_app in Full as [Full _]. }
 assert (PrefixLength : List.length (flatten (firstn count chunks) []) = count * block_size).
 { rewrite flatten_length by exact FullPrefix. rewrite firstn_length_le by exact Within. now rewrite Nat.add_0_r. }
 assert (Split : flatten chunks tail = flatten (firstn count chunks) [] ++ flatten (skipn count chunks) tail).
 { rewrite <- (flatten_append_tail (firstn count chunks) [] (flatten (skipn count chunks) tail)).
   cbn [app]. unfold flatten. now rewrite <- fold_right_app, firstn_skipn. }
 rewrite Split, <- PrefixLength, firstn_app, firstn_all, Nat.sub_diag. now rewrite app_nil_r.
Qed.

Local Lemma checked_records_agree {A} same (left right : list A) :
 (forall a b, same a b = true -> a = b) ->
 firstn (shared_records same left right) left = firstn (shared_records same left right) right.
Proof.
 intro Sound. revert right. induction left as [|first rest IH]; intros [|other tail]; cbn [shared_records firstn]; try reflexivity.
 destruct (same first other) eqn:Equal; [|reflexivity]. apply Sound in Equal. subst other. cbn [firstn]. f_equal. apply IH.
Qed.

Local Lemma checked_records_fit {A} same (left right : list A) :
 shared_records same left right <= List.length left.
Proof.
 revert right. induction left as [|first rest IH]; intros [|other tail]; cbn [shared_records List.length]; try lia.
 destruct (same first other); [apply le_n_S, IH|lia].
Qed.

Local Lemma firstn_from_its_suffix {A} (records : list A) start count :
 start <= List.length records ->
 firstn (start + count) records = firstn start records ++ firstn count (skipn start records).
Proof.
 intro Within. rewrite <- (firstn_skipn start records) at 1.
 rewrite <- (firstn_length_le records Within) at 1. apply firstn_app_2.
Qed.

Theorem shared_prefix_retains_equal_messages {A} same_tree same_blocks same_records (left right : t A) :
 (forall a b, same_tree a b = true -> a = b) ->
 (forall a b, same_blocks a b = true -> a = b) ->
 (forall a b, same_records a b = true -> a = b) ->
 let count := shared_prefix same_tree same_blocks same_records left right in
 List.length (firstn count (contents left)) = count /\
 firstn count (contents left) = firstn count (contents right).
Proof.
 intros Trees Blocks Records. unfold shared_prefix.
 set (boundary := shared_block_boundary same_tree same_blocks (blocks left) (blocks right)).
 set (sealed := N.to_nat boundary). set (offset := sealed * block_size).
 set (border := shared_records same_records (range offset block_size left) (range offset block_size right)).
 pose proof (shared_block_boundary_limit same_tree same_blocks (blocks left) (blocks right)) as Bound.
 fold boundary in Bound.
 assert (LeftWithin : sealed <= List.length (IndexedRegistry.contents (blocks left))).
 { pose proof (IndexedRegistryProofs.contents_length (blocks left)) as Count.
   pose proof (N.le_min_l (IndexedRegistry.next (blocks left)) (IndexedRegistry.next (blocks right))).
   unfold sealed. lia. }
 assert (RightWithin : sealed <= List.length (IndexedRegistry.contents (blocks right))).
 { pose proof (IndexedRegistryProofs.contents_length (blocks right)) as Count.
   pose proof (N.le_min_r (IndexedRegistry.next (blocks left)) (IndexedRegistry.next (blocks right))).
   unfold sealed. lia. }
 assert (SharedBlocks : firstn sealed (IndexedRegistry.contents (blocks left)) =
                       firstn sealed (IndexedRegistry.contents (blocks right))).
 { apply indexed_block_prefix_agrees; [exact LeftWithin|exact RightWithin|]. intro id. intro Within.
   eapply blocks_before_boundary_are_equal; [exact Trees|exact Blocks|]. unfold sealed in Within. lia. }
 assert (SharedPrefix : firstn offset (contents left) = firstn offset (contents right)).
 { unfold offset, contents. rewrite !sealed_blocks_are_history_prefix by (first [apply blocks_full|assumption]).
   now rewrite SharedBlocks. }
 assert (OffsetLeft : offset <= List.length (contents left)).
 { unfold offset, contents. rewrite flatten_length by apply blocks_full. nia. }
 assert (OffsetRight : offset <= List.length (contents right)).
 { unfold offset, contents. rewrite flatten_length by apply blocks_full. nia. }
 pose proof (checked_records_fit same_records (range offset block_size left) (range offset block_size right)) as Limit.
 fold border in Limit. rewrite range_contents in Limit.
 assert (BorderFits : border <= block_size) by (eapply Nat.le_trans; [exact Limit|apply firstn_le_length]).
 assert (SharedBorder : firstn border (skipn offset (contents left)) = firstn border (skipn offset (contents right))).
 { pose proof (checked_records_agree same_records (range offset block_size left) (range offset block_size right) Records) as Agree.
   fold border in Agree. rewrite !range_contents, !firstn_firstn, Nat.min_l in Agree by exact BorderFits. exact Agree. }
 split.
 - apply firstn_length_le.
   assert (Enough : border <= List.length (skipn offset (contents left))) by
     (eapply Nat.le_trans; [exact Limit|rewrite length_firstn; apply Nat.le_min_r]).
   rewrite length_skipn in Enough. lia.
 - rewrite !firstn_from_its_suffix by assumption. now rewrite SharedPrefix, SharedBorder.
Qed.
