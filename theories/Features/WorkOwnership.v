From Stdlib Require Import List Bool NArith.
From Selvedge.Foundation Require DependencyIndex IndexedRegistry.
Import ListNotations.

Module Slots := IndexedRegistry.Slots.

Definition selected_work task (rows : Slots.t N) := Slots.find (IndexedRegistry.key task) rows.

Definition agrees rows (scope : DependencyIndex.t N) :=
 forall work task,
 DependencyIndex.lookup (IndexedRegistry.key work) task scope =
 match selected_work task rows with
 | Some current => if N.eqb current work then Some task else None
 | None => None end.

Record t := Ownership {
 assignments : Slots.t N;
 by_work : DependencyIndex.t N;
 assignments_agree : agrees assignments by_work
}.

Definition empty : t.
Proof.
 refine (Ownership (Slots.empty _) (Slots.empty _) _).
 intros work task. unfold DependencyIndex.lookup, selected_work. now rewrite !Slots.gempty.
Defined.

Definition owner_of task ownership := selected_work task (assignments ownership).
Definition assigned_to work ownership := DependencyIndex.members (IndexedRegistry.key work) (by_work ownership).

Definition without_assignment task ownership :=
 match owner_of task ownership with
 | Some old => DependencyIndex.exclude (IndexedRegistry.key old) task (by_work ownership)
 | None => by_work ownership end.

Local Lemma without_assignment_lookup task ownership work reader :
 DependencyIndex.lookup (IndexedRegistry.key work) reader (without_assignment task ownership) =
 if N.eqb reader task then None else DependencyIndex.lookup (IndexedRegistry.key work) reader (by_work ownership).
Proof.
 unfold without_assignment, owner_of.
 destruct (selected_work task (assignments ownership)) as [old|] eqn:Found.
 - rewrite DependencyIndex.lookup_exclude. destruct (N.eqb_spec reader task) as [->|Different].
   + rewrite andb_true_r. rewrite (assignments_agree ownership), Found.
     destruct (Pos.eqb_spec (IndexedRegistry.key work) (IndexedRegistry.key old)) as [Same|Other]; [reflexivity|].
     destruct (N.eqb_spec old work) as [->|_]; [contradiction|reflexivity].
   + now rewrite andb_false_r.
 - destruct (N.eqb_spec reader task) as [->|Different]; [|reflexivity].
   now rewrite (assignments_agree ownership), Found.
Qed.

Definition assign (task work : N) (ownership : t) : t.
Proof.
 refine (Ownership (Slots.add (IndexedRegistry.key task) work (assignments ownership))
   (DependencyIndex.include (IndexedRegistry.key work) task task (without_assignment task ownership)) _).
 intros selected reader. rewrite DependencyIndex.lookup_include, without_assignment_lookup.
 unfold selected_work. destruct (N.eqb_spec reader task) as [->|Different].
 - rewrite Slots.gss, andb_true_r.
   destruct (Pos.eqb_spec (IndexedRegistry.key selected) (IndexedRegistry.key work)) as [Same|Other].
   + apply IndexedRegistry.key_injective in Same. subst selected. now rewrite N.eqb_refl.
   + destruct (N.eqb_spec work selected) as [->|_]; [contradiction|reflexivity].
 - rewrite Slots.gso by (intro Same; apply Different; now apply IndexedRegistry.key_injective in Same).
   rewrite andb_false_r. apply (assignments_agree ownership).
Defined.

Definition restore entries := fold_left (fun ownership '(task,work) => assign task work ownership) entries empty.
