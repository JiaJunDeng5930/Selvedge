From Stdlib Require Import List Bool NArith MSetAVL OrdersEx.
From Selvedge.Foundation Require Import Json.
From Selvedge.Foundation Require IndexedRegistry.
From Selvedge.Features Require Import CompactionTypes.
Import ListNotations.
Open Scope N_scope.

Module Coordinates := PairOrderedType N_as_OT N_as_OT.
Module Deadlines := MSetAVL.Make Coordinates.

Definition coordinate (owner : N) (entry : entry) :=
 match entry_cache entry, entry_job entry with
 | Some cache, NoJob =>
   if (entry_maintained entry <? entry_useful entry) &&
      (entry_attempted entry <? entry_useful entry)
   then Some (cache_deadline cache, owner) else None
 | _, _ => None
 end.

Definition insert owner entry deadlines :=
 match coordinate owner entry with
 | Some key => Deadlines.add key deadlines
 | None => deadlines
 end.

Definition update deadlines (change : IndexedRegistry.difference entry) :=
 let owner := IndexedRegistry.difference_id _ change in
 let deadlines := match IndexedRegistry.difference_before _ change with
   | Some previous => match coordinate owner previous with
     | Some key => Deadlines.remove key deadlines
     | None => deadlines end
   | None => deadlines end in
 insert owner (IndexedRegistry.difference_after _ change) deadlines.

Definition index : Entries.t entry -> Deadlines.t :=
 let rebuild source := Entries.fold
   (fun address entry deadlines => insert (N.pred (N.pos address)) entry deadlines)
   source Deadlines.empty in
 reuse_projection rebuild (fun before after deadlines =>
   match IndexedRegistry.diff_trie shared_value shared_value before after 0 1 [] with
   | Some changes => fold_left update changes deadlines
   | None => rebuild after
   end).

Fixpoint owners_through (lower : option N) (through : N) (tree : Deadlines.Raw.t) (rest : list N) :=
 match tree with
 | Deadlines.Raw.Leaf => rest
 | Deadlines.Raw.Node _ smaller (deadline, owner) larger =>
   if through <? deadline then owners_through lower through smaller rest
   else if match lower with Some bound => deadline <=? bound | None => false end
     then owners_through lower through larger rest
     else owners_through lower through smaller (owner :: owners_through lower through larger rest)
 end.

Fixpoint next_available (through : N) (available : N -> bool) (tree : Deadlines.Raw.t) : option N :=
 match tree with
 | Deadlines.Raw.Leaf => None
 | Deadlines.Raw.Node _ smaller (deadline, owner) larger =>
   if deadline <=? through then next_available through available larger
   else match next_available through available smaller with
     | Some earliest => Some earliest
     | None => if available owner then Some deadline else next_available through available larger
     end
 end.

Definition owners lower through entries :=
 owners_through lower through (Deadlines.this (index entries)) [].
Definition next through available entries :=
 next_available through available (Deadlines.this (index entries)).
