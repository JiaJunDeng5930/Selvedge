From Stdlib Require Import List String Bool NArith.
From Selvedge.Browser.Session Require Input.
From Selvedge.Interaction Require Identity.
From Selvedge.Generated Require Commands.
From Selvedge.Browser.Session Require State Navigation.
From Selvedge.Interaction.Experience Require HistoryObservation.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
From Selvedge.Browser Require NavigationIdentity.
Import ListNotations.

Theorem editing_history_search_discards_previous_result state query project work:
 State.location(State.navigation_state state)=NavigationIdentity.HistorySearch ->
 State.history_search(State.authoring_state
  (Navigation.result_state(Navigation.edit_search query project work state)))=
 State.Search query project work None None None false.
Proof.
 intro Location. unfold Navigation.edit_search. rewrite Location.
 reflexivity.
Qed.

Theorem submitted_history_search_uses_shared_bounded_query state direction target:
 State.location(State.navigation_state state)=NavigationIdentity.HistorySearch ->
 Navigation.search_obstruction state=None ->
 let search:=State.history_search(State.authoring_state state)in
 let ticket:=State.next(State.authoring_state state)in
 Navigation.search_target direction search=Some target ->
 Navigation.submit_search direction state=
 Navigation.generated(Commands.Cmd_search_history(Commands.Build_search_history
  (State.keyword search)(State.project_filter search)(State.work_filter search)None(Some 20%N)(Some true)(hd_error(State.target_cursors target))))
  (State.SearchSubmission(State.keyword search)(State.project_filter search)(State.work_filter search)ticket)
  (Navigation.set_search(State.Search(State.keyword search)(State.project_filter search)(State.work_filter search)
    (State.search_result search)(Some(State.SearchPending ticket target))None(State.search_editing search))state).
Proof. intros Location Ready. cbn zeta. intro Cursor. unfold Navigation.submit_search. now rewrite Location, Ready, Cursor. Qed.

Theorem a_pending_history_search_does_not_submit_twice state after:
 State.location(State.navigation_state state)=NavigationIdentity.HistorySearch ->
 State.pending_search state=true ->
 Navigation.submit_search after state=Navigation.keep state.
Proof.
 intros Location Pending. unfold Navigation.submit_search, Navigation.search_obstruction.
 now rewrite Location, Pending.
Qed.

Theorem a_lost_search_reply_retains_the_visible_page_and_retry_target snapshot state ticket target reason:
 let current:=Navigation.search_state state in
 State.search_request current=Some(State.SearchPending ticket target) ->
 exists retained,
   Navigation.complete snapshot
     (State.SearchSubmission(State.keyword current)(State.project_filter current)(State.work_filter current)ticket)
     (inl reason) state=Some(Navigation.keep(Navigation.set_search retained state)) /\
   State.search_result retained=State.search_result current /\
   State.search_editing retained=State.search_editing current /\
   Navigation.search_target Input.RetrySearchPage retained=Some target.
Proof.
 cbn zeta. intro Pending. exists (Navigation.finish_search ticket target (inl reason) (Navigation.search_state state)).
 split; [|repeat split]. cbn [Navigation.complete]. rewrite Pending, String.eqb_refl, N.eqb_refl.
 destruct (State.project_filter (Navigation.search_state state)), (State.work_filter (Navigation.search_state state));
   cbn [Navigation.same_work]; now rewrite ?N.eqb_refl.
Qed.

Theorem an_accepted_search_page_installs_its_results_and_cursor current ticket target reply result:
 HistoryObservation.search_result reply=inr result ->
 let updated:=Navigation.finish_search ticket target (inr reply) current in
 State.search_result updated=Some(State.SearchPage ticket reply (State.target_cursors target)) /\
 State.search_request updated=None /\
 State.search_editing updated=match target with
   |State.SearchFromQuery=>false|State.SearchFromPager _=>State.search_editing current end.
Proof. intro Accepted. unfold Navigation.finish_search. rewrite Accepted. repeat split. Qed.

Lemma reader_for_task state task :
 State.reading_task(Navigation.reader_for state task)=task.
Proof.
 unfold Navigation.reader_for.
 destruct(find(fun reader=>N.eqb task(State.reading_task reader))(State.readers state))eqn:found.
 - apply find_some in found. destruct found as [_ owned].
   apply N.eqb_eq in owned. symmetry. exact owned.
 - reflexivity.
Qed.

Lemma selection_intent_invalidates_prior_generation state :
 N.eqb(State.generation(State.navigation_state state))
  (State.generation(State.navigation_state(Navigation.selection_intent state)))=false.
Proof.
 unfold Navigation.selection_intent,State.with_navigation. cbn.
 apply N.eqb_neq. apply N.neq_succ_diag_r.
Qed.

Theorem new_selection_intent_prevents_work_completion_selection state layer :
 Navigation.foreground_current (State.generation(State.navigation_state state)) layer
  (Navigation.selection_intent state)=false.
Proof.
 unfold Navigation.foreground_current.
 rewrite selection_intent_invalidates_prior_generation. reflexivity.
Qed.

Theorem new_selection_intent_prevents_side_completion_selection snapshot state parent layer trigger outcome :
 Navigation.outcome_success outcome=true ->
 Navigation.complete snapshot
  (State.SideCreation parent(State.generation(State.navigation_state state))layer trigger)outcome
  (Navigation.selection_intent state)=Some(Navigation.keep(Navigation.selection_intent state)).
Proof.
 intro Success. cbn[Navigation.complete]. rewrite Success. cbn.
 rewrite selection_intent_invalidates_prior_generation. reflexivity.
Qed.
Lemma reader_for_stored state reader :
 Navigation.reader_for(Navigation.store_reader reader state)(State.reading_task reader)=reader.
Proof.
 unfold Navigation.reader_for, Navigation.store_reader, State.with_readers.
 destruct state. cbn. rewrite N.eqb_refl. reflexivity.
Qed.
Theorem obsolete_read_timeline_preserves_session snapshot state task generation intent :
 Navigation.task_visible state task=false \/
 N.eqb generation(State.reader_generation(Navigation.reader_for state task))=false ->
 Navigation.step snapshot(Input.ReadTimeline task generation intent)state=Some(Navigation.keep state).
Proof.
 intros [invisible|obsolete]; cbn[Navigation.step];unfold Navigation.read_current.
 - rewrite invisible. reflexivity.
 - rewrite obsolete, andb_false_r. reflexivity.
Qed.
Theorem current_read_timeline_sets_position snapshot state task intent :
 Navigation.task_visible state task=true ->
 exists next,
 Navigation.step snapshot(Input.ReadTimeline task
   (State.reader_generation(Navigation.reader_for state task))intent)state=Some next /\
 State.reader_position(Navigation.reader_for(Navigation.result_state next)task)=intent.
Proof.
 intro visible. cbn[Navigation.step]. unfold Navigation.read_current.
 rewrite visible,N.eqb_refl. cbn.
 eexists. split;[reflexivity|]. cbn[Navigation.keep].
 set (reader:=set State.reader_position(fun _=>intent)(Navigation.reader_for state task)).
 assert(owned:State.reading_task reader=task).
 { unfold reader. cbn. apply reader_for_task. }
 change (State.reader_position(Navigation.reader_for(Navigation.store_reader reader state)task)=intent).
 rewrite <-owned,reader_for_stored. unfold reader. cbn. reflexivity.
Qed.
