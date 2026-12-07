From Stdlib Require Import String List Bool NArith Sorting.Sorted
  FSets.FMapFacts Structures.OrderedTypeEx.
From Selvedge.Foundation Require Import Json JsonObjects TextJson CallWire NumbersProofs.
From Selvedge.Kernel Require Import ContextSelection.
From Selvedge.Adapters Require Import Common ProviderCatalog BackendHistory BackendRequests BackendResponses RetryAfter BackendRetry Backends Api.
Import ListNotations.
Open Scope string_scope.
Open Scope N_scope.

Local Lemma contains_projected {A : Type} (project : A -> json) values expected :
 contains (map project values) expected =
 existsb (fun value => JsonObjects.equivalent (project value) expected) values.
Proof. unfold contains. induction values; cbn [map existsb]; [reflexivity|now rewrite IHvalues]. Qed.

Lemma admitted_reasoning_retains_the_committed_request_effort : forall effect profile reasoning,
 BackendRequests.admit_reasoning effect profile = AdapterResult.Accepted (Some reasoning) ->
 reasoning = JObject [("effort",BackendRequests.request_effort effect)].
Proof.
 intros effect profile reasoning Admitted.
 unfold BackendRequests.admit_reasoning in Admitted.
 repeat match type of Admitted with
 | context [if ?condition then _ else _] => destruct condition end;
 inversion Admitted; reflexivity.
Qed.

Theorem public_requests_use_the_committed_request_effort : forall source effect input reasoning,
 BackendRequests.prepare_effect (get source "effect") = AdapterResult.Accepted effect ->
 BackendRequests.effect_input ContextSelection.target_messages effect (get source "profile") =
   AdapterResult.Accepted input ->
 BackendRequests.admit_reasoning effect (get source "profile") = AdapterResult.Accepted (Some reasoning) ->
 Api.call "backend.request" source = success
   (BackendRequests.encode_request (get source "profile")
     (BackendRequests.construct_request effect
       (input ++ BackendRequests.realtime_items effect (get source "realtime"))%list
       (Some (JObject [("effort",BackendRequests.request_effort effect)]))
       (BackendRequests.output_limit effect))).
Proof.
 intros source effect input reasoning Prepared Input Reasoning.
 apply admitted_reasoning_retains_the_committed_request_effort in Reasoning as Value.
 subst reasoning.
 change (Api.call "backend.request" source)
   with (BackendRequests.request ContextSelection.target_messages source).
 unfold BackendRequests.request; rewrite Prepared; cbn [AdapterResult.bind].
 rewrite Input; cbn [AdapterResult.bind]; rewrite Reasoning; reflexivity.
Qed.

Theorem adaptive_account_requests_require_supported_baseline_and_effort : forall effect profile reasoning,
 account profile = true ->
 is_array (get (get profile "model_info") "supported_reasoning_levels") = true ->
 is_object (get (get effect "model") "adaptive_reasoning") = true ->
 independent_kind (str effect "kind") = false ->
 BackendRequests.admit_reasoning effect profile = AdapterResult.Accepted (Some reasoning) ->
 let levels := map (fun level => get level "effort")
   (items (get (get profile "model_info") "supported_reasoning_levels")) in
 contains levels (BackendRequests.request_effort effect) = true /\
 contains levels (BackendRequests.effective_effort effect) = true.
Proof.
 intros effect profile reasoning Account Levels Adaptive TaskRequest Admitted levels.
 unfold BackendRequests.admit_reasoning in Admitted.
 rewrite Account, Levels, Adaptive, TaskRequest, andb_false_r in Admitted.
 cbn [andb negb orb] in Admitted.
 rewrite <- !contains_projected in Admitted.
 fold levels in Admitted.
 destruct (contains levels (request_effort effect) && contains levels (effective_effort effect)) eqn:Supported;
   [now apply andb_true_iff in Supported|discriminate].
Qed.

Module CompletedFacts := FMapFacts.WFacts_fun OrderedTypeEx.N_as_OT CompletedItems.
Definition stepped_response session event := response (fst (Api.provider_stream_step session event)).
Definition stream_reply session event := get (snd (Api.provider_stream_step session event)) "value".

Local Lemma finalized_step state event index :
 str event "type" = "response.output_item.done" ->
 wire_natural (get event "output_index") = Some index ->
 is_object (get event "item") = true ->
 conflicts_at state index (get event "item") = false ->
 step event state = (remember_completed index (get event "item") state,Continue).
Proof.
 intros Kind Index Item New. unfold step. rewrite Kind. cbn -[wire_natural conflicts_at].
 rewrite Index, Item. change (conflicts_at (exposed event state) index (get event "item") = false) in New.
 rewrite New. reflexivity.
Qed.

Theorem public_stream_step_preserves_provider_order : forall session event,
 Sorted (fun left right => fst left < fst right)
   (CompletedItems.elements (completed_items (stepped_response session event))).
Proof. intros. apply CompletedItems.elements_3. Qed.

Theorem public_finalized_output_retains_every_item : forall session event index,
 let observed := provider_event session event in
 str observed "type" = "response.output_item.done" ->
 wire_natural (get observed "output_index") = Some index ->
 is_object (get observed "item") = true ->
 conflicts_at (response session) index (get observed "item") = false ->
 str (stream_reply session event) "action" = "continue" /\
 CompletedItems.find index (completed_items (stepped_response session event)) = Some (get observed "item") /\
 forall other, index <> other ->
 CompletedItems.find other (completed_items (stepped_response session event)) =
 CompletedItems.find other (completed_items (response session)).
Proof.
 intros session event index observed Kind Index Item Admitted.
 unfold stream_reply, stepped_response, Api.provider_stream_step, advance_stream. fold observed.
 rewrite (finalized_step (response session) observed index Kind Index Item Admitted).
 destruct (compacting_context session).
 all: split; [reflexivity|]; split.
 all: try (apply CompletedFacts.add_eq_o; reflexivity).
 all: intros other Different; now apply CompletedFacts.add_neq_o.
Qed.

Theorem public_conflicting_finalized_output_fails : forall session event previous index,
 let observed := provider_event session event in
 str observed "type" = "response.output_item.done" ->
 wire_natural (get observed "output_index") = Some index ->
 is_object (get observed "item") = true ->
 CompletedItems.find index (completed_items (response session)) = Some previous ->
 JsonObjects.equivalent previous (get observed "item") = false ->
 str (stream_reply session event) "action" = "failure" /\
 get (stream_reply session event) "recoverable" = JBool false.
Proof.
 intros session event previous index observed Kind Index Item Found Different.
 unfold stream_reply, Api.provider_stream_step, advance_stream. fold observed.
 unfold step. rewrite Kind. cbn -[wire_natural conflicts_at]. rewrite Index, Item.
 unfold conflicts_at. change (CompletedItems.find index
   (completed_items (exposed observed (response session))) = Some previous) in Found.
 rewrite Found, Different. destruct (compacting_context session); split; reflexivity.
Qed.

Theorem public_completed_response_preserves_durable_output : forall session event first rest,
 let observed := provider_event session event in
 str observed "type" = "response.completed" ->
 str (get observed "response") "status" = "completed" ->
 get (get observed "response") "output" = JArray (first :: rest) ->
 str (stream_reply session event) "action" = "terminal" /\
 get (stream_reply session event) "output" = JArray (first :: rest).
Proof.
 intros session event first rest observed Kind Status Output.
 unfold stream_reply, Api.provider_stream_step, advance_stream. fold observed.
 unfold step. rewrite Kind. cbn -[terminal_action]. rewrite Status, String.eqb_refl.
 unfold terminal_action. rewrite Output. destruct (compacting_context session); split; reflexivity.
Qed.

Theorem public_completed_response_retains_finalized_output : forall session event first rest,
 let observed := provider_event session event in
 str observed "type" = "response.completed" ->
 str (get observed "response") "status" = "completed" ->
 (get (get observed "response") "output" = JNull \/
  get (get observed "response") "output" = JArray []) ->
 CompletedItems.elements (completed_items (response session)) = first :: rest ->
 str (stream_reply session event) "action" = "terminal" /\
 get (stream_reply session event) "output" = JArray (map snd (first :: rest)) /\
 get (stream_reply session event) "output_indices" =
   JArray (map (fun entry => number (fst entry)) (first :: rest)).
Proof.
 intros session event first rest observed Kind Status Output Retained.
 unfold stream_reply, Api.provider_stream_step, advance_stream. fold observed.
 unfold step. rewrite Kind. cbn -[terminal_action]. rewrite Status, String.eqb_refl.
 unfold terminal_action.
 change (CompletedItems.elements (completed_items (exposed observed (response session))) = first :: rest) in Retained.
 destruct Output as [Output|Output]; rewrite Output, Retained;
   destruct (compacting_context session); repeat split; reflexivity.
Qed.

Theorem public_nonterminal_events_cannot_release_durable_output : forall session event,
 let observed := provider_event session event in
 str observed "type" <> "response.completed" ->
 str (stream_reply session event) "action" <> "terminal".
Proof.
 intros session event observed Nonterminal.
 unfold stream_reply, Api.provider_stream_step, advance_stream. fold observed.
 unfold step.
 destruct (String.eqb (str observed "type") "response.output_text.delta");
   [destruct (wire_natural (get observed "output_index"));
     destruct (is_text (get observed "delta"))|];
   try (destruct (compacting_context session); discriminate).
 destruct (String.eqb (str observed "type") "response.output_item.done").
 - destruct (wire_natural (get observed "output_index")); destruct (is_object (get observed "item"));
     try (destruct (conflicts_at _ _ _)); destruct (compacting_context session); discriminate.
 - apply String.eqb_neq in Nonterminal. rewrite Nonterminal.
   destruct (existsb (String.eqb (str observed "type")) ["error";"response.failed";"response.incomplete"]);
     destruct (compacting_context session); discriminate.
Qed.

Theorem public_frozen_account_rejects_another_identity : forall source,
  text (get (get source "profile") "bound_account_id") <> "" ->
  JsonObjects.equivalent (get (get source "profile") "bound_account_id")
    (get (get source "authorization") "account_id") = false ->
  exists message, Api.call "backend.authorization" source = err message.
Proof.
 intros source bound different; exists "This task belongs to a different ChatGPT account; restore that account or create a new task"; change (authorization source = err
    "This task belongs to a different ChatGPT account; restore that account or create a new task").
 unfold authorization;apply String.eqb_neq in bound;now rewrite bound,different.
Qed.
Theorem public_matching_account_is_usable : forall source,
  JsonObjects.equivalent (get (get source "profile") "bound_account_id")
    (get (get source "authorization") "account_id") = true ->
  exists accepted, Api.call "backend.authorization" source = success accepted.
Proof. intros source matching;exists JNull;change (authorization source = success JNull);unfold authorization;
 rewrite matching;cbn;now rewrite andb_false_r. Qed.
Theorem public_nonempty_environment_credential_is_admitted : forall source,
  is_text (get source "key") = true -> str source "key" <> "" ->
  exists accepted, Api.call "backend.credentials" source = success accepted.
Proof. intros source typed nonempty;exists JNull;change (credentials source = success JNull);
 unfold credentials;apply String.eqb_neq in nonempty;now rewrite typed,nonempty. Qed.
Theorem public_empty_environment_credential_fails_before_io : forall source,
  str source "key" = "" ->
  exists message, Api.call "backend.credentials" source = err message.
Proof. intros source empty; exists ("Set " ++ display_field (get source "profile") "api_key_env" ++ " to use this provider"); change (credentials source = err
    ("Set " ++ display_field (get source "profile") "api_key_env" ++ " to use this provider"));
 unfold credentials;rewrite empty;cbn;now rewrite andb_false_r. Qed.
Theorem public_http_context_limit_recovers_before_output : forall source,
 get (get (Api.call "backend.http_failure" source) "value") "recoverable" = JBool true <->
 JsonObjects.equivalent (get source "status") (number 400) = true /\
 str source "code" = "context_length_exceeded" /\ boolean_field source "output_started" = false.
Proof.
 intro source.
 change (get (get (Api.call "backend.http_failure" source) "value") "recoverable") with
   (JBool (JsonObjects.equivalent (get source "status") (number 400) &&
   String.eqb (str source "code") "context_length_exceeded" &&
   negb (boolean_field source "output_started"))).
 split.
 - intro Equal; injection Equal as Equal.
   apply andb_true_iff in Equal as [Failure Started].
   apply andb_true_iff in Failure as [Status Code].
   apply String.eqb_eq in Code; apply negb_true_iff in Started; auto.
 - intros [Status [Code Started]]. apply String.eqb_eq in Code.
   now rewrite Status, Code, Started.
Qed.
Theorem public_aborted_connection_does_not_retry : forall source,
  boolean_field source "error_present" = true -> boolean_field source "aborted" = true ->
  Api.call "backend.retry" source = retry_action "abort" false.
Proof. intros source error aborted;change (retry source = retry_action "abort" false);unfold retry;now rewrite error,aborted. Qed.
Theorem public_exhausted_response_retry_stops : forall source,
  boolean_field source "error_present" = false ->
  attempt_available source = false -> Api.call "backend.retry" source = retry_action "stop" false.
Proof. intros source error exhausted;change (retry source = retry_action "stop" false);unfold retry;
 rewrite error,exhausted;cbn;now rewrite andb_false_r. Qed.
Theorem public_excessive_retry_after_cancels_response : forall source delay,
  boolean_field source "error_present" = false ->
  contains (items (get (get source "policy") "statuses")) (get source "status") = true ->
  attempt_available source = true -> header_delay source = Some delay ->
  delay_exceeds_integer delay (num (get source "policy") "max_retry_after_ms") = true ->
  exists message, Api.call "backend.retry" source = retry_failure message true false.
Proof. intros source delay error status available header budget; exists ("Model request failed with HTTP " ++ display_field source "status" ++ "; Retry-After exceeds the retry budget"); change (retry source = retry_failure
    ("Model request failed with HTTP " ++ display_field source "status" ++ "; Retry-After exceeds the retry budget") true false);
 unfold retry;now rewrite error,status,available,header,budget. Qed.
Theorem public_admitted_retry_keeps_the_header_minimum : forall source delay,
  boolean_field source "error_present" = false ->
  contains (items (get (get source "policy") "statuses")) (get source "status") = true ->
  attempt_available source = true -> header_delay source = Some delay ->
  delay_exceeds_integer delay (num (get source "policy") "max_retry_after_ms") = false ->
  Api.call "backend.retry" source = continue source true (maximum_delay (base_delay source) delay).
Proof. intros source delay error status available header budget;change (retry source = continue source true (maximum_delay (base_delay source) delay));
 unfold retry,chosen_delay;now rewrite error,status,available,header,budget. Qed.
Definition account_function_output arguments namespace := JObject [
  ("profile",JObject [("provider",JString "chatgpt")]);
  ("markdown_observations",JArray [JArray []]);
  ("output",JArray [JObject [("type",JString "function_call");("namespace",JString namespace);
    ("call_id",JString "call-1");("name",JString "read_work");("arguments",JString arguments)]])].
Theorem public_foreign_function_namespace_is_rejected : forall arguments namespace,
  namespace <> local_tool_namespace ->
  exists message, Api.call "backend.output" (account_function_output arguments namespace) = err message.
Proof.
  intros arguments namespace foreign. eexists.
  apply String.eqb_neq in foreign.
  change (Api.call "backend.output" (account_function_output arguments namespace))
    with (BackendResponses.output (account_function_output arguments namespace)).
  cbn -[CallWire.parse_arguments]. rewrite foreign. reflexivity.
Qed.
(** This law covers every construction and provider registration. The true
    index leaves no place for a helper request to carry tool authority. *)
Theorem independent_requests_have_no_tool_authority : forall profile
  (request : BackendRequests.response_request true),
  let body := BackendRequests.encode_request profile request in
  get body "tools" = (if BackendRequests.responses_lite profile then JNull else JArray []) /\
  (account profile = true -> forall item, In item (items (get body "input")) ->
    BackendRequests.inline_tool_declaration item = false).
Proof.
 intros profile request; cbv zeta; split.
 - unfold BackendRequests.encode_request, BackendRequests.encode_authority, BackendRequests.responses_lite.
   destruct (account profile), (boolean_field (get profile "model_info") "use_responses_lite"),
     (BackendRequests.response_format request);
     reflexivity.
 - intros Account item Member. unfold BackendRequests.encode_request in Member.
   rewrite Account in Member.
   change (In item (BackendRequests.codex_input profile (BackendRequests.response_input request)
     (BackendRequests.response_instructions request) (BackendRequests.responses_lite profile) [])) in Member.
   unfold BackendRequests.codex_input in Member; cbn [List.app] in Member.
   apply filter_In in Member as [_ NoDeclaration].
   now apply negb_true_iff in NoDeclaration.
Qed.
