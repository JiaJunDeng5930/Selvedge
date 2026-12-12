From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers.
From Selvedge.Interaction Require Import Codec.
Open Scope string_scope.

(** All positions refer to committed records, including records that have no
    visible row. A window owns [first, finish), never a renumbered transcript.
    The same limit bounds a page and the span for which it requests evidence. *)
Definition maximum : N := 256%N.
Definition output_key (operation part : N) := show_natural operation ++ "/" ++ show_natural part.
Record interval := Interval { first : N; finish : N }.
Definition width span := (finish span - first span)%N.
Definition contains span position := (N.leb (first span) position && N.ltb position (finish span))%bool.
Definition lookup {A} start position (rows : list A) :=
 if N.leb start position then nth_error rows (N.to_nat (position - start)) else None.

Definition start row := value_or 0%N (natural_field "history_start" row).
Definition known row :=
 let offset := start row in
 Interval offset (offset + N.of_nat (List.length (items "history" row)))%N.
Definition cursor row := value_or 0%N (natural_field "cursor" row).
Definition available row := negb (flag "history_pending" row).
Definition at_end row := N.eqb (finish (known row)) (cursor row).
Definition message row position := lookup (start row) position (items "history" row).

(** Install one contiguous page by reusing the known intersection. If a new
    focus needs both sides of a smaller cached interval, read it in one call. *)
Record transfer := Transfer {
 requested : interval;
 kept : interval;
 prepend : bool
}.
Definition read_plan known wanted :=
 let left := N.max (first known) (first wanted) in
 let right := N.min (finish known) (finish wanted) in
 if N.ltb left right && N.eqb left (first wanted) then
   Transfer (Interval right (finish wanted)) (Interval left right) false
 else if N.ltb left right && N.eqb right (finish wanted) then
   Transfer (Interval (first wanted) left) (Interval left right) true
 else Transfer wanted (Interval (first wanted) (first wanted)) false.

Definition reuse_offset resident transfer := (first (kept transfer) - first resident)%N.
Definition reuse_count transfer := width (kept transfer).
