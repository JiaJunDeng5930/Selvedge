From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Domain State Observation ContextSelection ReasoningView.
From Selvedge.Kernel Require HistoryReferences.
Import ListNotations.
Open Scope string_scope.
Theorem selected_model_request_uses_the_measured_scope : forall value request,
 (0 <? ModelRequest.reserve request)%N = true ->
 field "history" (Observation.effect_json value (RequestModel request)) =
 Some (JArray (ContextSelection.target_messages
   (HistoryReferences.model_history value (ModelRequest.owner request) (ModelRequest.history request))
   (ModelRequest.scope request))).
Proof.
 intros value request Positive.
 unfold Observation.effect_json; cbn; rewrite Positive, !map_id; reflexivity.
Qed.
Theorem unselected_model_request_uses_portable_context : forall value request,
 ModelRequest.reserve request = 0%N ->
 field "history" (Observation.effect_json value (RequestModel request)) =
 Some (JArray (ContextSelection.portable_messages
   (HistoryReferences.model_history value (ModelRequest.owner request) (ModelRequest.history request)))).
Proof.
 intros value request Zero.
 unfold Observation.effect_json; cbn; rewrite Zero; cbn; rewrite map_id; reflexivity.
Qed.
Theorem model_request_preserves_the_frozen_reserve : forall value request,
 field "output_reserve_tokens" (Observation.effect_json value (RequestModel request)) =
 Some (Numbers.number (ModelRequest.reserve request)).
Proof.
 intros; unfold Observation.effect_json;
 destruct (0 <? ModelRequest.reserve request)%N; reflexivity.
Qed.
Theorem model_request_uses_its_unique_callable_set : forall value request,
 field "callable" (Observation.effect_json value (RequestModel request)) =
 Some (JArray (map JString (ModelRequest.callable request))).
Proof.
 intros; unfold Observation.effect_json;
 destruct (0 <? ModelRequest.reserve request)%N; reflexivity.
Qed.
Theorem evaluator_history_obeys_its_transport_budget : forall history,
 ReasoningView.fits (ReasoningView.history history) = true.
Proof.
 intros; unfold ReasoningView.history.
 repeat match goal with |- context [if ?condition then _ else _] =>
   let Checked := fresh "Checked" in destruct condition eqn:Checked end;
 try assumption; vm_compute; reflexivity.
Qed.
