From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json OptionList.
From Selvedge.Programming Require Import Schema.
From Selvedge.Interaction Require Import Codec CommandAssessment.
From Selvedge.Browser Require Import Application.
From Selvedge.Kernel Require Streams.
From Selvedge.Interaction Require Origin.
From Selvedge.Interaction.Submission Require Draft.
From Selvedge.Browser.Session Require State Authoring Navigation.
From Selvedge.Browser Require AuditReading DocumentState.
From Selvedge.Interaction.Experience Require Read.
From Selvedge.Interaction.Experience Require Activity Model Observation.
From Selvedge.Interaction.Submission Require Parameters.
From Selvedge.Browser Require Layout.
From Selvedge.Browser.Session Require Import EditorContext.
Import ListNotations.
Open Scope string_scope.
Module EO:=Selvedge.Interaction.Experience.Observation.
Module EM:=Selvedge.Interaction.Experience.Model.
Module SS:=Selvedge.Browser.Session.State.

(** A parser callback without a current document owner cannot drive either
    product preparation or a new publication generation. *)
Theorem irrelevant_document_observation_is_idle request context namespace source raw:
 let state:=Application.prepared_state context in
 Documents.admit_observation
   (Selvedge.Browser.Session.Runtime.context namespace (Application.prepared_world context) state)
   source(SS.document_retention state)=Documents.IrrelevantObservation ->
 Application.input_decision request context namespace (Input.CodeObserved source)raw=
 ((Authoring.keep state,"keep",context),Some false).
Proof. cbn zeta. intros Irrelevant. unfold Application.input_decision. rewrite Irrelevant. reflexivity. Qed.

(** A world refresh may reveal a selected search hit as its history arrives.
    Only the separately correlated authentication receipt owns connection recovery. *)
Theorem ordinary_snapshot_preserves_connection namespace snapshot lagged state:
 let result:=Selvedge.Browser.Session.Runtime.core namespace snapshot lagged Input.Snapshot state in
 Services.connection(SS.service_state(Authoring.result_state result))=
 Services.connection(SS.service_state state) /\
 Forall (fun effect=>string_field "type" effect=Some "scroll_to_message")
   (Authoring.result_effects result).
Proof.
 cbn [Selvedge.Browser.Session.Runtime.core].
 unfold Authoring.resume_history_location.
 destruct (SS.location(SS.navigation_state state));
 destruct (bind (SS.search_return(Navigation.search_state state)) SS.search_origin_message)
   as [[index query]|]; try solve [split; [reflexivity|constructor]].
 unfold Authoring.locate_history_message.
 destruct (DocumentState.find_task _ snapshot) as [value|]; try solve [split; [reflexivity|constructor]].
 destruct (Read.task_history_loaded _ snapshot); try solve [split; [reflexivity|constructor]].
 destruct (nth_error (Selvedge.Interaction.Codec.items "history" value) (N.to_nat index));
   try solve [split; [reflexivity|constructor]].
 destruct (AuditReading.commentary_process (N.to_nat index) (Selvedge.Interaction.Codec.items "history" value)
   (Selvedge.Interaction.Codec.items "operations" value)).
 - unfold Navigation.disclose.
   destruct (Navigation.task_visible (Navigation.set_search_message None state) task).
   + split; [reflexivity|apply Forall_cons; [reflexivity|apply Forall_nil]].
   + split; [reflexivity|apply Forall_cons; [reflexivity|apply Forall_nil]].
 - split; [reflexivity|apply Forall_cons; [reflexivity|apply Forall_nil]].
Qed.

Theorem stale_element_cannot_produce_a_product_input context generation raw incoming:
 natural_field "generation" raw=Some incoming -> incoming<>generation ->
 Application.context_element context generation raw=None.
Proof.
 intros Incoming Different. unfold Application.context_element.
 destruct (Application.prepared_controls context); [|reflexivity].
 unfold Application.resolve_native_element. rewrite Incoming.
 apply N.eqb_neq in Different. simpl. rewrite Different. reflexivity.
Qed.

Theorem live_setting_selection_preserves_the_message_draft snapshot owner assignment state draft:
 Draft.find_draft owner(SS.drafts(SS.authoring_state state))=Some draft ->
 EO.assignment_available snapshot state assignment=EM.Available ->
 Parameters.live_configuration owner(EM.subject_declaration(Activity.assignment_subject assignment))=true ->
 SS.drafts(SS.authoring_state(Authoring.result_state(Authoring.apply_field snapshot owner assignment state)))=
 SS.drafts(SS.authoring_state state).
Proof.
 intros Existing Available Live. unfold Authoring.apply_field.
 rewrite Live. cbn [andb].
 destruct(SS.pending_editor owner state);[reflexivity|].
 unfold Authoring.ensure_draft. rewrite Existing,Available.
 repeat rewrite Live.
 destruct(Values.candidate_command snapshot(SS.now state)(SS.current_draft state owner)assignment)as [command|];simpl;auto.
 unfold Authoring.issue. destruct(SS.pending_command command state); [reflexivity|].
 destruct(SS.card_command_obstruction command state); [reflexivity|].
 destruct(SS.operation_decision_pending command state); reflexivity.
Qed.

Theorem a_pending_command_is_not_executed_twice command purpose state:
 SS.pending_command command state=true ->
 Authoring.result_effects(Authoring.issue command purpose state)=nil.
Proof. intro Pending. unfold Authoring.issue. rewrite Pending. reflexivity. Qed.

Theorem a_card_change_waits_for_its_pending_command command purpose state reason:
 SS.card_command_obstruction command state=Some reason ->
 Authoring.result_effects(Authoring.issue command purpose state)=nil.
Proof.
 intro Pending. unfold Authoring.issue.
 destruct(SS.pending_command command state); [reflexivity|now rewrite Pending].
Qed.

Theorem an_operation_decision_waits_for_its_pending_command command purpose state:
 SS.operation_decision_pending command state=true ->
 Authoring.result_effects(Authoring.issue command purpose state)=nil.
Proof.
 intro Pending. unfold Authoring.issue.
 destruct(SS.pending_command command state); [reflexivity|].
 destruct(SS.card_command_obstruction command state); [reflexivity|now rewrite Pending].
Qed.

(** A rejected raw component event cannot trigger synchronization, IO or a new
    publication generation before its identity has been admitted. *)
Theorem rejected_interactive_input_is_idle request context namespace language raw :
 let state:=Application.prepared_state context in
 Selvedge.Browser.Session.Runtime.native_language namespace (Application.prepared_world context) state language=false ->
 Application.input_decision request context namespace (Input.Interactive language)raw=
 ((Authoring.keep state,"keep",context),None).
Proof. cbn zeta. intro Rejected; unfold Application.input_decision; rewrite Rejected; reflexivity. Qed.

Theorem repeated_native_selection_keeps_its_publication input current updated :
 Json.equal current updated=true ->
 input<>Input.Snapshot -> input<>Input.EnvironmentObserved ->
 Application.input_publication input current updated="keep".
Proof. intros Equal NoSnapshot NoEnvironment; unfold Application.input_publication; destruct input; try contradiction; now rewrite Equal. Qed.

(** Admitting a new world retains the controls and regions of the last publication. *)
Theorem rebasing_a_canonical_prepared_state_agrees_with_prepare request context :
 Application.state request = Some(Application.prepared_state context) ->
 Application.prepared_encoding context = Application.SC.encode_state(Application.prepared_state context) ->
 Application.rebase request context = option_map
   (Application.carry_publication context)
   (Application.prepare request).
Proof.
 intros Same Canonical. unfold Application.rebase, Application.prepare.
 destruct (field "world" request); cbn [bind]; [rewrite Same, Canonical|]; reflexivity.
Qed.

Local Lemma matching_delta_texts namespace key index notices texts :
 let decode := Streams.decode_event_in_namespace (Origin.valid_namespace namespace) namespace in
 Forall2 (fun notice text =>
  decode notice = Some (Streams.Delta key index text) /\ String.eqb text "" = false) notices texts ->
 Streams.traverse (fun notice=>match decode notice with
  |Some (Streams.Delta received part text)=>
    if Streams.key_equal key received && N.eqb index part && negb (String.eqb text "")
    then Some text else None
  |_=>None end) notices = Some texts.
Proof.
 cbn zeta. intro Matching; induction Matching as [|notice text notices texts [Decoded Nonempty] Matching IH]; [reflexivity|].
 cbn [Streams.traverse OptionList.traverse]. unfold Streams.traverse in IH.
 rewrite Decoded, Nonempty, N.eqb_refl.
 assert (Same : Streams.key_equal key key = true).
 { destruct key; unfold Streams.key_equal; cbn. now rewrite !N.eqb_refl. }
 rewrite Same. cbn [andb negb]. now rewrite IH.
Qed.

Theorem stream_delta_batch_preserves_every_notice_in_order namespace key index first second rest texts :
 Forall2 (fun notice text =>
  Streams.decode_event_in_namespace (Origin.valid_namespace namespace) namespace notice =
   Some (Streams.Delta key index text) /\ String.eqb text "" = false) (first::second::rest) texts ->
 decode_stream_deltas namespace (first::second::rest) =
 Some (Streams.Delta key index (String.concat "" texts)).
Proof.
 intro Matching; inversion Matching as [|? text ? suffix [Decoded Nonempty] More]; subst.
 unfold decode_stream_deltas. rewrite Decoded, Nonempty.
 pose proof (matching_delta_texts _ _ _ _ _ More) as Rest.
 cbn zeta in Rest. now rewrite Rest.
Qed.
