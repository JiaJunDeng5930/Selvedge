From Stdlib Require Import String List NArith.
From Selvedge.Host Require DispatchRegistry.
From Selvedge.Adapters Require Import Common HostDispatch.
Open Scope string_scope.

Theorem dispatch_step_returns_its_next_state source current observation next actions :
 observation_of source = Some observation ->
 DispatchRegistry.step current observation = (next,actions) ->
 dispatch_step "step" current source = (next,success (JArray (map primitive_json actions))).
Proof. intros Admitted Next. unfold dispatch_step. now rewrite Admitted,Next. Qed.

Theorem refused_dispatch_observation_keeps_the_registered_handles source current :
 observation_of source = None ->
 fst (dispatch_step "step" current source) = current.
Proof. intro Refused. unfold dispatch_step; now rewrite Refused. Qed.
