From Stdlib Require Import String List Bool NArith.
From Selvedge.Adapters Require Import Common Rpc.
Import ListNotations.
Open Scope string_scope.
Open Scope N_scope.

Lemma owns_stage_is_membership accept id state :
 owns_stage accept id state = true <-> In id (identities accept state).
Proof.
 unfold owns_stage, identities. rewrite existsb_exists, in_map_iff.
 split.
 - intros [[owner stage] [Present Matches]]. cbn in Matches.
   apply andb_true_iff in Matches as [Owner Phase]. apply N.eqb_eq in Owner.
   subst owner. exists (id,stage). split; [reflexivity|]. now apply filter_In.
 - intros [[owner stage] [Owner Present]]. cbn in Owner. subst owner.
   apply filter_In in Present as [Present Phase]. exists (id,stage). split; [exact Present|].
   cbn in *. now rewrite N.eqb_refl, Phase.
Qed.

Theorem correlation_matches_the_pending_numeric_value : forall state observed id,
 correlate state observed = Some id <-> wire_natural observed = Some id /\ In id (pending state).
Proof.
 intros state observed id. unfold correlate.
 destruct (wire_natural observed) as [value|] eqn:Decoded.
 - destruct (owns_stage pending_stage value state) eqn:Pending.
   + split.
     * intros Same; inversion Same; subst id. split; [reflexivity|].
       now apply owns_stage_is_membership.
     * now intros [Same _].
   + split; [discriminate|]. intros [Same Present]. inversion Same; subst id.
     apply owns_stage_is_membership in Present. congruence.
 - split; [discriminate|intros [Impossible _]; discriminate].
Qed.

Definition retire_ids id := filter (fun owner => negb (N.eqb owner id)).
Lemma projected_retirement accept id state :
 identities accept (with_requests (retire id (requests state)) state) =
 retire_ids id (identities accept state).
Proof.
 unfold identities, with_requests, retire, retire_ids. cbn [requests].
 induction (requests state) as [|[owner phase] rest IH]; [reflexivity|].
 cbn [filter fst snd]. destruct (N.eqb owner id) eqn:Owner, (accept phase) eqn:Phase;
   cbn [filter fst snd map negb]; rewrite ?Owner, ?Phase; cbn [negb map fst]; now rewrite ?IH.
Qed.

Theorem consumed_identity_cannot_remain_pending : forall id ids,
 ~ In id (retire_ids id ids).
Proof.
 intros id ids Present. unfold retire_ids in Present.
 apply filter_In in Present as [_ Present]. now rewrite N.eqb_refl in Present.
Qed.

Theorem unrelated_pending_identity_is_preserved : forall id other ids,
 other <> id -> (In other (retire_ids id ids) <-> In other ids).
Proof.
 intros id other ids Different. unfold retire_ids. rewrite filter_In.
 split; [tauto|]. intro Present. split; [exact Present|].
 now apply negb_true_iff, N.eqb_neq.
Qed.

Lemma consume_pending state kind id payload :
 pending (action_state (consume kind state id payload)) = retire_ids id (pending state).
Proof. apply projected_retirement. Qed.

Lemma reserve_pending state id value :
 pending (action_state (reserve_materialization state id value)) = retire_ids id (pending state).
Proof.
 change (identities pending_stage (with_requests (retire id (requests state)) state) = retire_ids id (pending state)).
 apply projected_retirement.
Qed.

Theorem response_consumes_exactly_its_correlated_identity : forall state source message id,
 pending (action_state (response state source message id)) = retire_ids id (pending state).
Proof.
 intros state source message id. unfold response.
 destruct (Bool.eqb (has message "result") (has message "error")); [apply consume_pending|].
 destruct (has message "result"); [destruct (owns_stage preparable_stage id state); [apply reserve_pending|apply consume_pending]|].
 destruct (is_object (get message "error")); [|apply consume_pending].
 destruct (has (get message "error") "message"); [|apply consume_pending].
 destruct (as_string (get (get message "error") "message")); apply consume_pending.
Qed.

Theorem materialization_reserves_and_removes_its_pending_identity state id value :
 ~ In id (pending (action_state (reserve_materialization state id value))) /\
 In id (materializing (action_state (reserve_materialization state id value))).
Proof.
 split; [rewrite reserve_pending; apply consumed_identity_cannot_remain_pending|left; reflexivity].
Qed.

Theorem unreserved_materialization_cannot_settle state source :
 owns_stage materializing_stage (nat_value (get source "id")) state = false ->
 prepared state source = encode_action (unchanged "ignore" state []).
Proof. intro Missing. unfold prepared. now rewrite Missing. Qed.

Theorem consumed_materialization_cannot_remain_active state id kind payload :
 ~ In id (materializing (action_state (consume kind state id payload))).
Proof.
 change (~ In id (identities materializing_stage (with_requests (retire id (requests state)) state))).
 rewrite projected_retirement. apply consumed_identity_cannot_remain_pending.
Qed.

Theorem unissued_response_cannot_settle : forall state source,
 is_object (get source "message") = true ->
 str (get source "message") "jsonrpc" = "2.0" ->
 as_string (get (get source "message") "method") = None ->
 correlate state (get (get source "message") "id") = None ->
 message state source = encode_action (unchanged "ignore" state []).
Proof.
 intros state source shape version method identity.
 unfold message. rewrite shape, version. cbn. now rewrite method, identity.
Qed.
