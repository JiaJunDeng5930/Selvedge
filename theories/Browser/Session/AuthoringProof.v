From Stdlib Require Import String List Bool NArith.
From Selvedge.Interaction Require Import Codec.
From Selvedge.Programming Require Resource.
From Selvedge.Browser.Session Require Services.
From Selvedge.Interaction.Submission Require Draft.
From Selvedge.Browser.Session Require State Authoring Observation Speech.
From Selvedge.Interaction.Submission Require Command.
Module SS:=Selvedge.Browser.Session.State.

Theorem a_draft_cannot_submit_while_its_dictation_is_unsettled snapshot draft trigger state reason:
 Speech.submission_obstruction (Draft.owner draft) (SS.speech_state state) = Some reason ->
 Authoring.result_effects (Authoring.issue_draft snapshot draft trigger state) = nil.
Proof.
 intro Waiting. unfold Authoring.issue_draft, Authoring.submission_obstruction.
 destruct (negb (Services.connected (SS.service_state state))); [reflexivity|].
 destruct (SS.pending_editor (Draft.owner draft) state ||
   Services.blocks (Draft.owner draft) (SS.service_state state)); [reflexivity|].
 now rewrite Waiting.
Qed.

Theorem unavailable_context_rejects_directory_edits snapshot owner change state configuration reason:
 Selvedge.Interaction.Submission.Parameters.editable owner
   Selvedge.Interaction.Submission.Fields.WorkspaceDirectories=true ->
 change<>Selvedge.Browser.Session.Input.InheritWorkspace ->
 Observation.draft_context(SS.current_draft state owner)=Some configuration ->
 Observation.context_preview snapshot configuration=
   Selvedge.Interaction.Context.ContextUnavailable reason ->
 Authoring.change_workspace snapshot owner change state=Authoring.fail state reason.
Proof.
 intros Editable Edit Configuration Preview.
 unfold Authoring.change_workspace. rewrite Editable.
 destruct change;try contradiction;
 unfold Observation.workspace_for_edit, Selvedge.Interaction.Submission.Observation.workspace_for_edit;
 unfold Observation.draft_context in Configuration;
 unfold Observation.context_preview in Preview;
 rewrite Configuration,Preview;reflexivity.
Qed.

Theorem unavailable_workspace_closes_skill_mentions previous mention:
 Authoring.workspace_mention previous None mention=Selvedge.Interaction.SkillMention.Inactive.
Proof. reflexivity. Qed.
Theorem changed_workspace_resets_the_skill_highlight previous workspace trigger selected:
 Authoring.same_skill_workspace previous(Some workspace)=false ->
 Authoring.workspace_mention previous(Some workspace)(Selvedge.Interaction.SkillMention.Suggesting trigger selected)=
 Selvedge.Interaction.SkillMention.Suggesting trigger 0.
Proof. intro Changed; unfold Authoring.workspace_mention; now rewrite Changed. Qed.

Theorem completed_directory_observation_retains_the_captured_request
 snapshot ticket raw state request workspace guidance:
 find(fun resource=>match resource with Resource.Loading actual _=>N.eqb ticket actual|_=>false end)
  (Services.preparations(SS.service_state state))=Some(Resource.Loading ticket request) ->
 Command.admit_directories raw=Some(workspace,guidance) ->
 Authoring.directories_completed snapshot ticket(inr raw)state=
 Authoring.keep(SS.with_services(Services.with_preparations
  (map(Resource.settle ticket(inr(Services.DirectoryObservation workspace guidance)))
   (Services.preparations(SS.service_state state)))(SS.service_state state))state).
Proof.
 intros Pending Admitted. unfold Authoring.directories_completed.
 rewrite Pending,Admitted. reflexivity.
Qed.

(** Git receipts settle the ticketed observation without rewriting the
    selected environment or any other draft field. *)
Theorem git_observation_settles_only_the_workspace_check snapshot ticket outcome state :
 Authoring.service_step snapshot(Services.WorkspaceGitCompleted ticket outcome)state=
 Authoring.keep(SS.with_services(Services.with_workspace_git
  (Resource.settle ticket outcome(Services.workspace_git(SS.service_state state)))
  (SS.service_state state))state).
Proof. reflexivity. Qed.

Theorem a_blocked_directory_choice_does_not_change_the_draft snapshot state:
 Observation.directory_selection_allowed(Observation.directory_preview snapshot state)=false ->
 Authoring.service_step snapshot Services.ChooseDirectory state=Authoring.keep state.
Proof.
 intro Blocked. unfold Authoring.service_step, Authoring.directory_input_allowed.
 destruct (Services.directory(SS.service_state state)); try reflexivity.
 now rewrite Blocked, Bool.andb_false_r.
Qed.

Theorem completion_of_an_older_revision_preserves_the_newer_editor
 snapshot captured navigation layer trigger outcome state:
 Authoring.draft_current captured state=false ->
 Authoring.result_state(Authoring.complete_draft snapshot captured navigation layer trigger outcome state)=state.
Proof.
 intro Older. unfold Authoring.complete_draft. rewrite Older.
 destruct(Authoring.completion_success outcome);[rewrite Bool.andb_false_r|];reflexivity.
Qed.
