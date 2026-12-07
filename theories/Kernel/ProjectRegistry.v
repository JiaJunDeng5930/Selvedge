From Stdlib Require Import List Bool NArith Sorting.Mergesort.
From Selvedge.Foundation Require IndexedRegistry DependencyIndex.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Domain.
Open Scope N_scope.

Record t := ProjectTable {
 rows : IndexedRegistry.t project;
 live : N;
 order : N
}.
Definition empty := ProjectTable IndexedRegistry.empty 0 0.
Definition lookup id table := IndexedRegistry.lookup id (rows table).
Definition next table := IndexedRegistry.next (rows table).
Definition contents table := IndexedRegistry.contents (rows table).
Definition next_order table := N.succ (order table).
Definition live_row count value := if project_deleted value then count else N.succ count.
Definition retired_row count value := if project_deleted value then count else N.pred count.
Definition append value table := ProjectTable (IndexedRegistry.append value (rows table))
 (live_row (live table) value) (N.max (order table) (project_order value)).
Definition put id value table := match lookup id table with
 | None => table
 | Some old => ProjectTable (IndexedRegistry.put id value (rows table))
   (live_row (retired_row (live table) old) value) (N.max (order table) (project_order value))
 end.
Definition from_list values := fold_left (fun current value => append value current) values empty.

Module DisplayOrder.
 Definition t := (N * project)%type.
 Definition leb (left right : t) :=
  (N.ltb (project_order (snd right)) (project_order (snd left)) ||
   (N.eqb (project_order (snd left)) (project_order (snd right)) && N.leb (fst left) (fst right)))%bool.
 Lemma leb_spec left right : leb left right = true <->
  project_order (snd right) < project_order (snd left) \/
  (project_order (snd left) = project_order (snd right) /\ fst left <= fst right).
 Proof. unfold leb. now rewrite orb_true_iff, andb_true_iff, N.ltb_lt, N.eqb_eq, N.leb_le. Qed.
 Lemma leb_total : forall left right, leb left right = true \/ leb right left = true.
 Proof.
  intros left right. rewrite !leb_spec.
  destruct (N.lt_trichotomy (project_order (snd left)) (project_order (snd right))) as [Earlier|[Same|Later]].
  - right; now left.
  - destruct (N.le_ge_cases (fst left) (fst right)); [left|right]; right; auto.
  - left; now left.
 Qed.
End DisplayOrder.
Module Ordered := Mergesort.Sort DisplayOrder.

Definition live_rows := DependencyIndex.project (IndexedRegistry.Slots.empty project)
 (fun id value live => if project_deleted value then live
   else IndexedRegistry.Slots.add (IndexedRegistry.key id) value live)
 (fun id value live => if project_deleted value then live
   else IndexedRegistry.Slots.remove (IndexedRegistry.key id) live).

Definition lookup_live id table :=
 IndexedRegistry.Slots.find (IndexedRegistry.key id) (live_rows (rows table)).

Definition arrange_live_rows := reuse_observation (fun live : IndexedRegistry.Slots.t project =>
 Ordered.sort (map (fun '(address, value) => (N.pred (N.pos address), value))
   (IndexedRegistry.Slots.elements live))).

Definition ordered table := arrange_live_rows (live_rows (rows table)).
