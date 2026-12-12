From Stdlib Require Import List PeanoNat NArith.
From Selvedge.Foundation Require IndexedRegistry IndexedRegistryProofs OptionList.
From Selvedge.Foundation Require Registry RegistryProofs.
Import ListNotations.
Open Scope nat_scope.

Definition block_size := 64.

(** Sealed blocks hold consecutive records in order. Only the open block is
    reversed, so adding a record shares the prior blocks and the open prefix. *)
Record t (A : Type) := Sequence {
 blocks : IndexedRegistry.t (list A);
 pending : list A;
 pending_length : nat;
 pending_length_matches : List.length pending = pending_length;
 pending_short : pending_length < block_size;
 blocks_full : Forall (fun block => List.length block = block_size)
   (IndexedRegistry.contents blocks)
}.
Arguments blocks {A}.
Arguments pending {A}.
Arguments pending_length {A}.
Arguments pending_length_matches {A}.
Arguments pending_short {A}.
Arguments blocks_full {A}.

Definition empty {A} : t A.
Proof.
 refine (@Sequence A IndexedRegistry.empty [] 0 eq_refl _ _).
 - apply Nat.lt_0_succ.
 - constructor.
Defined.

Definition length {A} (value : t A) := N.to_nat (IndexedRegistry.next (blocks value)) * block_size + pending_length value.
Definition flatten {A} (blocks : list (list A)) (tail : list A) := fold_right (@app A) tail blocks.
Definition contents {A} (value : t A) := flatten (IndexedRegistry.contents (blocks value)) (rev (pending value)).

Definition fills_block (count : nat) : {count = block_size} + {count <> block_size}.
Proof.
 destruct (Nat.eqb count block_size) eqn:Equal.
 - left. now apply Nat.eqb_eq.
 - right. now apply Nat.eqb_neq.
Defined.

Definition append {A} (entry : A) (sequence : t A) : t A.
Proof.
 destruct (fills_block (S (pending_length sequence))) as [Full|Available].
 - refine (@Sequence A (IndexedRegistry.append (rev (entry :: pending sequence)) (blocks sequence))
     [] 0 eq_refl _ _).
   + apply Nat.lt_0_succ.
   + rewrite IndexedRegistryProofs.contents_append. apply Forall_app. split; [apply blocks_full|].
     constructor; [|constructor].
     rewrite length_rev. cbn [List.length]. now rewrite pending_length_matches.
 - refine (@Sequence A (blocks sequence) (entry :: pending sequence)
     (S (pending_length sequence)) _ _ (blocks_full sequence)).
   + cbn [List.length]. now rewrite pending_length_matches.
   + assert (Room : S (pending_length sequence) <= block_size) by
       (apply (pending_short sequence)).
     apply Nat.le_lteq in Room as [Short|Full].
     * exact Short.
     * contradiction.
Defined.

Definition extend {A} (entries : list A) (sequence : t A) :=
 fold_left (fun current entry => append entry current) entries sequence.
Definition from_list {A} (entries : list A) := extend entries empty.

Local Lemma replaced_block_is_full {A} (full : list A -> Prop) position block rows :
 Forall full rows -> full block -> Forall full (Registry.replace position block rows).
Proof.
 intros Full Replacement. revert position.
 induction Full; intro position; cbn [Registry.replace]; [constructor|].
 destruct (N.eqb position 0); constructor; auto.
Qed.

Definition replace_last {A} (entry : A) (sequence : t A) : t A.
Proof.
 destruct (pending sequence) as [|previous rest] eqn:Pending.
 - set (last_block := N.pred (IndexedRegistry.next (blocks sequence))).
   destruct (IndexedRegistry.lookup last_block (blocks sequence)) as [block|] eqn:Found;
     [|exact sequence].
   destruct (rev block) as [|last prefix] eqn:Reversed; [exact sequence|].
   refine (@Sequence A (IndexedRegistry.put last_block (rev (entry :: prefix)) (blocks sequence))
     (pending sequence) (pending_length sequence) (pending_length_matches sequence)
     (pending_short sequence) _).
   rewrite IndexedRegistryProofs.contents_put. apply replaced_block_is_full; [apply blocks_full|].
   rewrite length_rev. cbn [List.length].
   assert (Size : List.length block = block_size).
   { pose proof (blocks_full sequence) as Full. rewrite Forall_forall in Full.
     apply Full. rewrite <- IndexedRegistryProofs.contents_lookup in Found.
     eapply RegistryProofs.registry_lookup_is_member; exact Found. }
   rewrite <- (length_rev block), Reversed in Size. exact Size.
 - refine (@Sequence A (blocks sequence) (entry :: rest) (pending_length sequence)
     _ (pending_short sequence) (blocks_full sequence)).
   rewrite <- pending_length_matches, Pending. reflexivity.
Defined.

Definition range {A} (start count : nat) (sequence : t A) :=
 if start <? length sequence then
 let first := start / block_size in
 let offset := start mod block_size in
 let covered := (offset + count + (block_size - 1)) / block_size in
 let selected := IndexedRegistry.collect (blocks sequence) (N.of_nat first) covered in
 let tail := if N.to_nat (IndexedRegistry.next (blocks sequence)) <? first + covered
             then rev (pending sequence) else [] in
 firstn count (skipn offset (flatten selected tail))
 else [].
Definition item_at {A} (index : nat) (sequence : t A) := hd_error (range index 1 sequence).
Definition after {A} (start : nat) (sequence : t A) := range start (length sequence - start) sequence.

Definition shared_block_boundary {A} same_tree same_block (left right : IndexedRegistry.t (list A)) :=
 let limit := N.min (IndexedRegistry.next left) (IndexedRegistry.next right) in
 let '(before, after) := if N.leb (IndexedRegistry.next left) (IndexedRegistry.next right)
   then (left, right) else (right, left) in
 match IndexedRegistry.changes same_tree same_block before after with
 | Some changed => fold_left (fun first row => N.min first (IndexedRegistry.difference_id _ row)) changed limit
 (* DEFENSE: A registry can contain redundant empty nodes. A shape rejected by
    the insertion-only difference admits no shared sealed blocks. *)
 | None => 0%N end.

Fixpoint shared_records {A} (same : A -> A -> bool) (left right : list A) :=
 match left, right with
 | first :: rest, second :: tail => if same first second then S (shared_records same rest tail) else 0
 | _, _ => 0
 end.

Definition shared_prefix {A} same_tree same_blocks same_records (left right : t A) :=
 let offset := N.to_nat (shared_block_boundary same_tree same_blocks (blocks left) (blocks right)) * block_size in
 offset + shared_records same_records (range offset block_size left) (range offset block_size right).

Fixpoint find_blocks {A B} (observe : A -> option B) count start (sequence : t A) :=
 match count with
 | O => OptionList.find_map observe (rev (pending sequence))
 | S rest => match IndexedRegistry.lookup start (blocks sequence) with
   | None => OptionList.find_map observe (rev (pending sequence))
   | Some block => match OptionList.find_map observe block with
     | Some result => Some result
     | None => find_blocks observe rest (N.succ start) sequence
     end
   end
 end.
Definition find_map {A B} (observe : A -> option B) (sequence : t A) :=
 find_blocks observe (N.to_nat (IndexedRegistry.next (blocks sequence))) 0%N sequence.
