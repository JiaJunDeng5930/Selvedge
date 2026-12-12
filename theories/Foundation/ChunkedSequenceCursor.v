From Stdlib Require Import List PeanoNat.
From Selvedge.Foundation Require Import ChunkedSequence.
Open Scope nat_scope.

(* An exclusive position can address the open block or any sealed block.
   A step reads only the part of that block preceding the position. *)
Definition block_start (before : nat) := (Nat.pred before / block_size) * block_size.
Definition blocks_before (before : nat) := (before + (block_size - 1)) / block_size.
Definition preceding {A} (before : nat) (sequence : t A) :=
 let start := block_start before in
 rev (range start (before - start) sequence).

Fixpoint exists_blocks {A} (test : A -> bool) (sequence : t A) fuel start :=
 match fuel with
 | O => false
 | S remaining => if start <? length sequence then
   let width := block_size - start mod block_size in
   if existsb test (range start width sequence) then true
   else exists_blocks test sequence remaining (start + width)
   else false
 end.

Definition exists_after {A} (test : A -> bool) start (sequence : t A) :=
 exists_blocks test sequence (length sequence - start) start.
