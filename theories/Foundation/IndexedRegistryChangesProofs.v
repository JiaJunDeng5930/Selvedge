From Stdlib Require Import List NArith Bool Lia.
From Selvedge.Foundation Require Import IndexedRegistry.
Import ListNotations.
Open Scope N_scope.

Local Definition node_even {A} (tree : Slots.t A) :=
 match tree with Slots.Leaf => Slots.Leaf | Slots.Node even _ _ => even end.
Local Definition node_entry {A} (tree : Slots.t A) :=
 match tree with Slots.Leaf => None | Slots.Node _ entry _ => entry end.
Local Definition node_odd {A} (tree : Slots.t A) :=
 match tree with Slots.Leaf => Slots.Leaf | Slots.Node _ _ odd => odd end.
Local Definition address_id low place (address : positive) := N.pred (low + place * N.pos address).
Local Definition has_difference_at {A} id (rows : list (difference A)) :=
 exists row, In row rows /\ difference_id _ row = id.
Local Definition record_slot {A} (same : A -> A -> bool) id before after rows :=
 match before, after with
 | None, None => Some rows
 | Some _, None => None
 | Some prior, Some current => if same prior current then Some rows
   else Some (Difference A id (Some prior) current :: rows)
 | None, Some current => Some (Difference A id None current :: rows)
 end.

Local Lemma record_slot_observations {A} (same : A -> A -> bool) id before after seen recorded :
 (forall a b, same a b = true -> a = b) ->
 record_slot same id before after seen = Some recorded ->
 incl seen recorded /\ (~ has_difference_at id recorded -> before = after).
Proof.
 intros Sound. destruct before as [prior|], after as [current|]; cbn [record_slot]; try discriminate.
 - destruct (same prior current) eqn:Same; intro Recorded; inversion Recorded; subst recorded.
   + split; [apply incl_refl|]. intros _. now rewrite (Sound _ _ Same).
   + split.
     * intros row Present; now right.
     * intro Missing. exfalso. apply Missing. eexists; split; [now left|reflexivity].
 - intro Recorded; inversion Recorded; subst recorded. split.
   + intros row Present; now right.
   + intro Missing. exfalso. apply Missing. eexists; split; [now left|reflexivity].
 - intro Recorded; inversion Recorded; subst recorded. split; [apply incl_refl|reflexivity].
Qed.

Local Lemma diff_node_observations {A} same_tree same_value (before : Slots.t A)
 even entry odd low place seen :
 diff_trie same_tree same_value before (Slots.Node even entry odd) low place seen =
 if same_tree before (Slots.Node even entry odd) then Some seen else
 match record_slot same_value (N.pred (low + place)) (node_entry before) entry seen with
 | None => None
 | Some current =>
   match diff_trie same_tree same_value (node_odd before) odd (low + place) (N.double place) current with
   | None => None
   | Some updated => diff_trie same_tree same_value (node_even before) even low (N.double place) updated
   end
 end.
Proof. destruct before as [|b_even [value|] b_odd]; destruct entry; reflexivity. Qed.

Local Lemma address_id_even low place address :
 address_id low place (xO address) = address_id low (N.double place) address.
Proof.
 unfold address_id. change (N.pred (low + place * N.double (N.pos address)) =
   N.pred (low + N.double place * N.pos address)).
 f_equal. rewrite !N.double_spec. nia.
Qed.
Local Lemma address_id_odd low place address :
 address_id low place (xI address) = address_id (low + place) (N.double place) address.
Proof.
 unfold address_id. change (N.pred (low + place * N.succ_double (N.pos address)) =
   N.pred (low + place + N.double place * N.pos address)).
 f_equal. rewrite (N.succ_double_spec (N.pos address)), (N.double_spec place). nia.
Qed.
Local Lemma address_id_root low place : address_id low place xH = N.pred (low + place).
Proof. unfold address_id. now rewrite N.mul_1_r. Qed.

Local Lemma lookup_in_even {A} (before : Slots.t A) address :
 Slots.find (xO address) before = Slots.find address (node_even before).
Proof. destruct before; [destruct address|]; reflexivity. Qed.
Local Lemma lookup_in_odd {A} (before : Slots.t A) address :
 Slots.find (xI address) before = Slots.find address (node_odd before).
Proof. destruct before; [destruct address|]; reflexivity. Qed.
Local Lemma lookup_in_root {A} (before : Slots.t A) : Slots.find xH before = node_entry before.
Proof. now destruct before. Qed.

Local Lemma omitted_difference_retained {A} (before after : list (difference A)) id :
 incl before after -> ~ has_difference_at id after -> ~ has_difference_at id before.
Proof.
 intros Includes Missing [row [Present Same]]. apply Missing. exists row. auto.
Qed.

Local Lemma diff_trie_preserves_omitted_lookups {A} same_tree same_value (after : Slots.t A) :
 (forall a b, same_tree a b = true -> a = b) ->
 (forall a b, same_value a b = true -> a = b) ->
 forall before low place seen result,
 diff_trie same_tree same_value before after low place seen = Some result ->
 incl seen result /\ forall address, ~ has_difference_at (address_id low place address) result ->
   Slots.find address before = Slots.find address after.
Proof.
 intros Trees Values. induction after as [|even IHe entry odd IHo]; intros before low place seen result Selected.
 - cbn [diff_trie] in Selected.
   destruct (same_tree before Slots.Leaf) eqn:Shared.
   + apply Trees in Shared. subst before. inversion Selected; subst result. split; [apply incl_refl|reflexivity].
   + destruct before; inversion Selected; subst result. split; [apply incl_refl|reflexivity].
 - rewrite diff_node_observations in Selected.
   destruct (same_tree before (Slots.Node even entry odd)) eqn:Shared.
   + apply Trees in Shared. subst before. inversion Selected; subst result. split; [apply incl_refl|reflexivity].
   + destruct (record_slot same_value (N.pred (low + place)) (node_entry before) entry seen)
      as [current|] eqn:Slot; [|discriminate].
     destruct (diff_trie same_tree same_value (node_odd before) odd (low + place) (N.double place) current)
      as [updated|] eqn:Odd; [|discriminate].
     destruct (record_slot_observations _ _ _ _ _ _ Values Slot) as [KeepSlot ReadSlot].
     destruct (IHo _ _ _ _ _ Odd) as [KeepOdd ReadOdd].
     destruct (IHe _ _ _ _ _ Selected) as [KeepEven ReadEven].
     assert (KeepCurrent : incl current result) by (eapply incl_tran; [exact KeepOdd|exact KeepEven]).
     split; [eapply incl_tran; [exact KeepSlot|exact KeepCurrent]|].
     intros [address|address|] Missing.
     * rewrite lookup_in_odd, address_id_odd in *. cbn [Slots.find].
       apply ReadOdd. eapply omitted_difference_retained; [exact KeepEven|exact Missing].
     * rewrite lookup_in_even, address_id_even in *. cbn [Slots.find]. now apply ReadEven.
     * rewrite lookup_in_root, address_id_root in *. cbn [Slots.find].
       apply ReadSlot. eapply omitted_difference_retained; [exact KeepCurrent|exact Missing].
Qed.

Theorem changes_preserves_omitted_lookups {A} same_tree same_value (before after : t A) rows id :
 (forall a b, same_tree a b = true -> a = b) ->
 (forall a b, same_value a b = true -> a = b) ->
 changes same_tree same_value before after = Some rows ->
 (forall row, In row rows -> difference_id _ row <> id) ->
 lookup id before = lookup id after.
Proof.
 intros Trees Values Selected Missing. unfold changes in Selected. unfold lookup.
 destruct (diff_trie_preserves_omitted_lookups _ _ _ Trees Values _ _ _ _ _ Selected) as [_ Found].
 apply Found. unfold address_id, key. rewrite N.add_0_l, N.mul_1_l, N.succ_pos_spec, N.pred_succ.
 intros [row [Present Same]]. exact (Missing row Present Same).
Qed.
