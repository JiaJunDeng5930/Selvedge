From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Programming Require Import Schema.
From Selvedge.Kernel Require Import InputDecoder State.
From Selvedge.Generated Require Import Commands.
From Selvedge.Features Require Import Remote.
Open Scope string_scope.
Module G := Selvedge.Generated.Commands.

Theorem completion_rejects_non_root_observations : forall execute select value request admitted prepared observations,
 G.admit (Remote.intent request) = Some admitted ->
 Remote.root_task_command (G.admitted_value admitted) = false ->
 exists code reason,
 Remote.complete_request execute select true request
   (Schema.of_tuple (Remote.preparation_fields true) (prepared,(Some observations,tt))) value =
 (negb (Remote.observation_command (G.admitted_value admitted)),false,
   reject code reason value).
Proof.
 intros execute select value request admitted prepared observations Admitted Root.
 unfold Remote.complete_request; rewrite Admitted; cbn beta iota zeta delta [Schema.head Schema.tail Schema.of_tuple].
 unfold Remote.execute_remote, Remote.observations_allowed.
 rewrite Root; eexists; eexists; reflexivity.
Qed.
