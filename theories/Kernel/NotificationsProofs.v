From Selvedge.Kernel Require Import DomainHistoryProofs.
From Selvedge.Programming Require Variant.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json JsonProofs JsonObjectsProofs RegistryProofs.
From Selvedge.Kernel Require Import Domain Inputs State Observation Notifications Delivery.
From Selvedge.Kernel Require TaskRegistry TaskRegistryProofs.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.
Theorem unchanged_remote_transport_authority_needs_no_reconciliation before after :
 remote_transport_authority before = remote_transport_authority after ->
 remote_reconciliation_needed before after = false.
Proof. unfold remote_reconciliation_needed. intros Equal. now rewrite Equal, equal_is_reflexive. Qed.
Theorem unchanged_commands_have_no_notifications : forall command before reply,
 Notifications.envelope true true (Some (UserCommand command)) before
   (Decision before reply []) = Observation.envelope true (Decision before reply []).
Proof.
 intros command before reply.
 assert (NoEvents : flat_map (fun '(owner,current) => Notifications.task_events before owner current before)
   (plugin_tasks before) = []).
 { rewrite flat_map_concat_map.
   apply concat_nil_Forall,Forall_forall; intros events Member.
   apply in_map_iff in Member as [[owner current] [Same Member]]; subst events.
   unfold plugin_tasks in Member.
   apply (TaskRegistryProofs.selected_scope_matches_the_task_rows _ _ _ _ _
     (TaskRegistry.notification_recipients_agree (world_task_registry before))) in Member as [Found _].
   change (find_task owner before = Some current) in Found.
   unfold Notifications.task_events. destruct (contract_plugins (task_contract current)); [reflexivity|].
   rewrite Found,JsonProofs.equal_is_reflexive. unfold Notifications.history_events.
   now rewrite Nat2N.id, task_history_suffix, task_history_count, skipn_all. }
 unfold Notifications.envelope,Notifications.envelope_with,Notifications.batch,Notifications.batch_for.
 change (match (flat_map (fun '(owner,current) => Notifications.task_events before owner current before)
   (plugin_tasks before) ++ [])%list with
 | [] => Observation.envelope true (Decision before reply [])
 | notices => if Delivery.fits_json (Notifications.enriched_envelope true (Decision before reply []) notices)
   then Notifications.enriched_envelope true (Decision before reply []) notices
   else Observation.envelope true (Decision before reply []) end = Observation.envelope true (Decision before reply [])).
 now rewrite NoEvents.
Qed.

Local Opaque Notifications.batch Observation.effect_json Delivery.fits_json.

Theorem a_noncommitting_observation_has_no_notification_batch : forall durable source before result,
 Notifications.envelope durable false source before result = Observation.envelope durable result.
Proof. intros; unfold Notifications.envelope,Notifications.envelope_with; destruct durable; reflexivity. Qed.
Theorem a_query_has_no_notification_batch : forall admitted source before result,
 Notifications.envelope false admitted source before result = Observation.envelope false result.
Proof. reflexivity. Qed.
Theorem notification_envelopes_preserve_the_committed_reply : forall durable admitted source before result,
 field "reply" (Notifications.envelope durable admitted source before result) = Some (decision_reply result).
Proof.
 intros; unfold Notifications.envelope,Notifications.envelope_with; destruct (durable && admitted); [|reflexivity].
 destruct (Notifications.batch source before result); [reflexivity|].
 destruct (Delivery.fits_json _); reflexivity.
Qed.
Theorem notification_envelopes_preserve_the_durability_flag : forall durable admitted source before result,
 field "durable" (Notifications.envelope durable admitted source before result) = Some (JBool durable).
Proof.
 intros; unfold Notifications.envelope,Notifications.envelope_with; destruct (durable && admitted); [|reflexivity].
 destruct (Notifications.batch source before result); [reflexivity|].
 destruct (Delivery.fits_json _); reflexivity.
Qed.
Theorem publication_notices_preserve_all_business_effects : forall durable admitted result notices,
 let effects := map (Observation.effect_json (decision_world result)) (decision_effects result) in
 field "effects" (Notifications.envelope_with durable admitted result notices) = Some (JArray effects) \/
 exists notification,
   field "effects" (Notifications.envelope_with durable admitted result notices) =
     Some (JArray (effects ++ [notification])) /\
   JsonObjects.equivalent notification (JObject [("kind",JString "plugin_events");
     ("events",JArray (notices tt))]) = true.
Proof.
 intros. unfold Notifications.envelope_with; destruct (durable && admitted); [|left; reflexivity].
 destruct (notices tt) eqn:Batch; [left; reflexivity|].
 destruct (Delivery.fits_json _); [right|left; reflexivity].
 eexists; split; [reflexivity|].
 cbn -[JsonObjects.equivalent]; unfold Variant.encode_packet,Variant.pack,Variant.encode;
   cbn -[JsonObjects.equivalent].
 rewrite map_id. apply equivalent_is_reflexive.
Qed.
Theorem notification_envelopes_preserve_all_business_effects : forall durable admitted source before result,
 let effects := map (Observation.effect_json (decision_world result)) (decision_effects result) in
 field "effects" (Notifications.envelope durable admitted source before result) = Some (JArray effects) \/
 exists notification,
   field "effects" (Notifications.envelope durable admitted source before result) =
     Some (JArray (effects ++ [notification])) /\
   JsonObjects.equivalent notification (JObject [("kind",JString "plugin_events");
     ("events",JArray (Notifications.batch source before result))]) = true.
Proof. intros. apply publication_notices_preserve_all_business_effects. Qed.
Theorem oversized_notification_batch_leaves_the_complete_base_envelope : forall source before result,
 Delivery.fits_json (Notifications.enriched_envelope true result (Notifications.batch source before result)) = false ->
 Notifications.envelope true true source before result = Observation.envelope true result.
Proof.
 intros source before result Overflow. unfold Notifications.envelope,Notifications.envelope_with; cbn [andb].
 destruct (Notifications.batch source before result) eqn:Batch; [reflexivity|].
 rewrite Overflow. reflexivity.
Qed.
Theorem a_fitting_base_envelope_remains_within_the_output_budget : forall durable admitted source before result,
 Delivery.fits durable result = true ->
 Delivery.fits_json (Notifications.envelope durable admitted source before result) = true.
Proof.
 intros durable admitted source before result Base. unfold Notifications.envelope,Notifications.envelope_with.
 destruct (durable && admitted); [|exact Base].
 destruct (Notifications.batch source before result) as [|notice rest]; [exact Base|].
 destruct (Delivery.fits_json (Notifications.enriched_envelope durable result (notice :: rest))) eqn:Enriched;
   [exact Enriched|exact Base].
Qed.
