From Stdlib Require Import String List Bool NArith MSetAVL OrdersEx.
From Selvedge.Foundation Require Import Json.
From Selvedge.Programming Require Import Schema DeclarationFields.
From Selvedge.Foundation Require Import CallWire.
From Selvedge.Programming Require ArgumentDeclaration.
Import ListNotations.
Open Scope string_scope.
Module D := ArgumentDeclaration.
Module F := DeclarationFields.

Definition text_fields :=
 [F.required "type" (D.Const (JString "text"));F.required "part" (D.Value KNatural);F.required "text" D.text].
Definition context_fields :=
 [F.required "type" (D.Const (JString "context"));F.required "part" (D.Value KNatural);F.required "value" D.RawObject].
Definition declaration := D.Union [D.Object text_fields;
 D.Object (CallWire.item_declaration CallWire.callback_argument_nesting);D.Object context_fields].
Definition value := D.denote declaration.
Definition decode := D.decode declaration.
Definition encode := D.encode declaration.
Definition text part (contents : D.denote D.text) : value :=
 inl (exist _ (tt,(part,(contents,tt))) eq_refl).
Definition text_from_string part source := option_map (text part)
 (D.decode_text (D.ConstrainedText D.unconstrained_text) source).
Definition call (invocation : CallWire.admitted CallWire.callback_argument_nesting) : value :=
 inr (inl (CallWire.item_of invocation)).
Definition context part (members : list (string * json)) : value :=
 inr (inr (inl (exist _ (tt,(part,(members,tt))) eq_refl))).
Definition items := D.Array declaration.
Definition decode_items := D.decode items.
Definition encode_items := D.encode items.

(** Text and native context share output-part identities. Calls have their own
    string identities. The collection retains both admission and source order. *)
Definition key := (N + string)%type.
Definition key_of (item : value) : key := match item with
 | inl text => inl (fst (snd (proj1_sig text)))
 | inr (inl call) => inr (CallWire.identity (CallWire.of_item call))
 | inr (inr (inl context)) => inl (fst (snd (proj1_sig context)))
 | inr (inr (inr impossible)) => match impossible with end end.

Module Parts := MSetAVL.Make N_as_OT.
Module Calls := MSetAVL.Make String_as_OT.
Local Definition keys := (Parts.t * Calls.t)%type.
Local Definition no_keys : keys := (Parts.empty, Calls.empty).
Local Definition recorded (id : key) (seen : keys) :=
 match id with
 | inl part => Parts.mem part (fst seen)
 | inr call => Calls.mem call (snd seen) end.
Local Definition record_key (id : key) (seen : keys) : keys :=
 match id with
 | inl part => (Parts.add part (fst seen), snd seen)
 | inr call => (fst seen, Calls.add call (snd seen)) end.
Local Definition contains_key (id : key) (seen : keys) :=
 match id with
 | inl part => Parts.In part (fst seen)
 | inr call => Calls.In call (snd seen) end.
Local Lemma recorded_spec id seen : recorded id seen = true <-> contains_key id seen.
Proof. destruct id; cbn [recorded contains_key]; [apply Parts.mem_spec|apply Calls.mem_spec]. Qed.
Local Lemma record_key_spec id other seen :
 contains_key other (record_key id seen) <-> id = other \/ contains_key other seen.
Proof.
 destruct id, other; cbn [record_key contains_key fst snd];
 [rewrite Parts.add_spec| | |rewrite Calls.add_spec]; intuition congruence.
Qed.

Fixpoint distinct_keys (items : list value) (seen : keys) : bool :=
 match items with
 | [] => true
 | item :: rest =>
   let id := key_of item in
   if recorded id seen then false else distinct_keys rest (record_key id seen)
 end.
Local Lemma distinct_keys_spec items seen :
 distinct_keys items seen = true <->
 NoDup (map key_of items) /\ forall id, In id (map key_of items) -> ~ contains_key id seen.
Proof.
 revert seen. induction items as [|item rest IH]; intro seen; cbn [distinct_keys map].
 - firstorder using NoDup_nil.
 - destruct (recorded (key_of item) seen) eqn:Seen.
   + apply recorded_spec in Seen. split; [discriminate|].
     intros [_ Fresh]. exfalso. apply (Fresh (key_of item)); [now left|exact Seen].
   + rewrite IH. split.
     * intros [Unique Fresh]. split.
       -- constructor; [|exact Unique]. intros Duplicate.
          apply (Fresh (key_of item) Duplicate). apply record_key_spec. now left.
       -- intros id [<-|Member] Present.
          ++ apply recorded_spec in Present. congruence.
          ++ apply (Fresh id Member). apply record_key_spec. now right.
     * intros [Unique Fresh]. inversion Unique as [|? ? New Tail]; subst.
       split; [exact Tail|].
       intros id Member Present. apply record_key_spec in Present as [<-|Present].
       -- contradiction.
       -- apply (Fresh id); [now right|exact Present].
Qed.

(** Consuming the batch retains the admitted source order. The sets used
    during admission need not survive the identity check. *)
Record batch := Batch { batch_values : list value; batch_unique : NoDup (map key_of batch_values) }.
Definition empty := Batch [] (NoDup_nil _).
Definition singleton (item : value) : batch.
Proof. refine (Batch [item] _); cbn; constructor; [tauto|constructor]. Defined.
Definition admit_batch items :=
 match Bool.bool_dec (distinct_keys items no_keys) true with
 | left Accepted => Some (Batch items (proj1 (proj1 (distinct_keys_spec items no_keys) Accepted)))
 | right _ => None end.
