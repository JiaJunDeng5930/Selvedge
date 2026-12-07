From Stdlib Require Import List PeanoNat NArith.
From Selvedge.Foundation Require IndexedRegistry IndexedRegistryProofs OptionList.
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
