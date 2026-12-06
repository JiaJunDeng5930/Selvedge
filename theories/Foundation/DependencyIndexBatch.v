(** Build existing dependency scopes by collecting the identities that share
    each address before installing that address in the persistent trie. *)
From Stdlib Require Import List Bool NArith Sorting.SetoidList.
From Stdlib Require FSets.FMapAVL FSets.FMapFacts Structures.OrderedTypeEx.
From Selvedge.Foundation Require DependencyIndex IndexedRegistry.
Import ListNotations.

Module Slots := IndexedRegistry.Slots.
Module Buckets := FMapAVL.Make OrderedTypeEx.Positive_as_OT.
Module Facts := FMapFacts.WFacts_fun OrderedTypeEx.Positive_as_OT Buckets.

Local Definition include_row id address (groups : Buckets.t (Slots.t N)) :=
 let members := match Buckets.find address groups with Some members => members | None => Slots.empty N end in
 Buckets.add address (Slots.add (IndexedRegistry.key id) id members) groups.

Local Definition build_groups rows :=
 fold_left (fun groups '(id,addresses) =>
   fold_left (fun groups address => include_row id address groups) addresses groups)
  rows (Buckets.empty (Slots.t N)).

Definition build_index rows : DependencyIndex.t N :=
 Buckets.fold (fun address members index => Slots.add address members index)
  (build_groups rows) (Slots.empty _).

Local Definition grouped_member address id (groups : Buckets.t (Slots.t N)) :=
 match Buckets.find address groups with
 | Some members => Slots.find (IndexedRegistry.key id) members
 | None => None end.

Local Lemma include_row_lookup id address selected owner groups :
 grouped_member selected owner (include_row id address groups) =
 if Pos.eqb address selected && N.eqb id owner then Some id else grouped_member selected owner groups.
Proof.
 unfold grouped_member, include_row.
 destruct (Pos.eqb_spec address selected) as [->|Different].
 - rewrite Facts.add_eq_o by reflexivity.
   destruct (N.eqb_spec id owner) as [->|Other]; [apply Slots.gss|].
   rewrite Slots.gso by (intro Same; apply Other; symmetry; now apply IndexedRegistry.key_injective).
   destruct (Buckets.find selected groups); [reflexivity|apply Slots.gempty].
 - now rewrite Facts.add_neq_o by exact Different.
Qed.

Local Lemma group_addresses_lookup id addresses selected owner groups :
 grouped_member selected owner
   (fold_left (fun groups address => include_row id address groups) addresses groups) =
 if (existsb (Pos.eqb selected) addresses && N.eqb id owner)%bool
 then Some id else grouped_member selected owner groups.
Proof.
 revert groups. induction addresses as [|address rest IH]; intro groups; [reflexivity|].
 cbn [fold_left existsb]. rewrite IH, include_row_lookup, (Pos.eqb_sym address selected).
 destruct (existsb (Pos.eqb selected) rest), (Pos.eqb selected address), (N.eqb id owner); reflexivity.
Qed.

Local Lemma group_rows_lookup rows selected owner groups :
 grouped_member selected owner (fold_left (fun groups '(id,addresses) =>
   fold_left (fun groups address => include_row id address groups) addresses groups) rows groups) =
 if existsb (fun '(id,addresses) => (N.eqb id owner && existsb (Pos.eqb selected) addresses)%bool) rows
 then Some owner else grouped_member selected owner groups.
Proof.
 revert groups. induction rows as [|[id addresses] rest IH]; intro groups; [reflexivity|].
 cbn [fold_left existsb]. rewrite IH, group_addresses_lookup.
 destruct (N.eqb_spec id owner) as [->|Other];
 destruct (existsb (Pos.eqb selected) addresses),
   (existsb (fun '(key,addresses) => (N.eqb key owner && existsb (Pos.eqb selected) addresses)%bool) rest);
 reflexivity.
Qed.

Local Lemma in_bucket_entries (groups : Buckets.t (Slots.t N)) address bucket :
 In (address, bucket) (Buckets.elements groups) <-> Buckets.find address groups = Some bucket.
Proof.
 rewrite <- Facts.find_mapsto_iff, Facts.elements_mapsto_iff, InA_alt. split.
 - intros Present. exists (address,bucket). split; [split; reflexivity|exact Present].
 - intros [[current members] [[Same Value] Present]]. cbn in Same, Value. now subst current members.
Qed.

Local Lemma fold_group_find (groups : Buckets.t (Slots.t N)) address :
 Slots.find address (Buckets.fold (fun key members index => Slots.add key members index) groups
   (Slots.empty (Slots.t N))) = Buckets.find address groups.
Proof.
 rewrite Buckets.fold_1.
 set (expected := Buckets.find address groups).
 set (entries := Buckets.elements groups).
 assert (Consistent : forall subset, incl subset entries -> forall members,
   In (address,members) subset -> expected = Some members).
 { intros subset Included members Present. apply in_bucket_entries, Included, Present. }
 assert (Through : forall subset initial, incl subset entries -> Slots.find address initial = expected ->
   Slots.find address (fold_left (fun index p => Slots.add (fst p) (snd p) index) subset initial) = expected).
 { induction subset as [|[key members] rest IH]; intros initial Included Initial; [exact Initial|].
   cbn [fold_left fst snd]. apply IH.
   - intros pair Present. apply Included. now right.
   - destruct (Pos.eq_dec address key) as [->|Different].
     + rewrite Slots.gss. symmetry. eapply Consistent; [exact Included|now left].
     + now rewrite Slots.gso. }
 destruct expected as [bucket|] eqn:Expected.
 - assert (Present : In (address,bucket) entries) by (apply in_bucket_entries; exact Expected).
   apply in_split in Present as [first [after Shape]].
   rewrite Shape, fold_left_app. cbn [fold_left fst snd]. apply Through.
   + intros item Present. rewrite Shape. apply in_or_app. now right; right.
   + rewrite Slots.gss. reflexivity.
 - apply Through; [apply incl_refl|apply Slots.gempty].
Qed.

Theorem build_index_lookup rows address owner :
 DependencyIndex.lookup address owner (build_index rows) =
 if existsb (fun '(id,addresses) => (N.eqb id owner && existsb (Pos.eqb address) addresses)%bool) rows
 then Some owner else None.
Proof.
 unfold DependencyIndex.lookup, build_index. rewrite fold_group_find.
 change (grouped_member address owner (build_groups rows) =
  if existsb (fun '(id,addresses) => (N.eqb id owner && existsb (Pos.eqb address) addresses)%bool) rows
  then Some owner else None).
 unfold build_groups. rewrite group_rows_lookup. unfold grouped_member.
 now rewrite Facts.empty_o.
Qed.
