From Stdlib Require Import List.
From Selvedge.Foundation Require OptionList.
Import ListNotations.

Local Lemma traverse_reversed_accepts {A B} (parse : A -> option B) values outputs :
 Forall2 (fun value output => parse value = Some output) values outputs ->
 forall reversed, OptionList.traverse_reversed parse values reversed = Some (rev_append reversed outputs).
Proof.
 intros Accepted. induction Accepted as [|value output values outputs Head Tail IH]; intros reversed.
 - reflexivity.
 - cbn. now rewrite Head, IH.
Qed.

Lemma traverse_accepts_in_order {A B} (parse : A -> option B) values outputs :
 Forall2 (fun value output => parse value = Some output) values outputs ->
 OptionList.traverse parse values = Some outputs.
Proof. intro Accepted. exact (traverse_reversed_accepts parse values outputs Accepted []). Qed.
