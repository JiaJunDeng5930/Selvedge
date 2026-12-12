From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers.
From Selvedge.Programming Require Import Schema.
From Selvedge.Kernel Require Import Commands Streams.
From Selvedge.Features Require BoardFilter.
From Selvedge.Interaction.Interactive Require Types State.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity SkillMention.
From Selvedge.Browser.Session Require Import Services Speech.
From Selvedge.Programming Require Import Resource.
From Selvedge.Browser Require Import DocumentState.
From Selvedge.Interaction Require CardDecisions.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
From Selvedge.Interaction.Experience Require Import Model Activity.
From Selvedge.Interaction.Submission Require Import Draft.
Import ListNotations.
Open Scope string_scope.
Definition public_command := command_value command_specs.
Definition voice_support_label := "语音入口申请"%string.
Definition voice_support_labels labels := existsb (String.eqb voice_support_label) labels.
Definition voice_support_draft draft :=
 match Draft.contents draft with
 |Draft.CardBody (Identity.BoardCard None) _ card _ _ _ =>
   voice_support_labels (Selvedge.Features.Domain.draft_labels card)
 |_=>false
 end.

Inductive information_panel := TaskDetails (task : N) | CardDetails (card : N)
| WorkflowInstanceDetails (instance : N)
| WorkflowHistory (workflow : N)
| ArchivedWorkflowDefinitions
| ConversationRelays
| TaskContext (task : N) | PropertySource (owner : editor) (request : activity_request).
Inductive board_panel := BoardSettings | BoardFilters | ArchivedCards.
Definition card_decision_kinds := [CardDecisions.MoveCard; CardDecisions.LinkCard].
Definition card_decision_key decision := match decision with
 |CardDecisions.MoveCard=>"move"|CardDecisions.LinkCard=>"link"end.
Inductive panel := PropertyPanel (owner : editor) (request : activity_request)
| EditorPanel (owner : editor)
| BoardSettingsPanel | BoardFiltersPanel | ArchivedCardsPanel
| SideConversationPanel(task:N)
| NavigationPanel (kind : navigation_panel)
| ObjectActionsPanel (subject : object_subject)
| CardDecisionPanel (card : N) (decision : CardDecisions.kind)
| InformationPanel (kind : information_panel)
| Confirmation (command : public_command) (caption : string) (destination : route).
Record layer := Layer {
  layer_panel : panel;
  layer_trigger : string;
  layer_initial_attention : string;
  layer_query : string;
  layer_occurrence : N;
  layer_source_expanded : bool;
  layer_decision_field : option Fields.field;
  layer_parameter_buffer : option string;
  layer_feedback : option json;
  layer_pending : bool
}.
Inductive navigation_visibility := AutomaticNavigation | OpenNavigation | ClosedNavigation.
Inductive collection_origin :=
| CollectionEntry (source : route) (trigger : string)
| CardDetailsEntry (card : N) (card_trigger link_trigger query : string).
Definition collection_route origin := match origin with
 |CollectionEntry source _=>source
 |CardDetailsEntry _ _ _ _=>Board end.
Record navigation := Navigation {
  location : route;
  active_work : option N;
  visits : list (option N * route);
  navigation_intent : navigation_visibility;
  desktop_task_list_visible : bool;
  generation : N;
  layers : list layer;
  collection_return : option collection_origin
}.
Definition side_task n:=fold_right(fun layer rest=>match layer_panel layer with
|SideConversationPanel task=>Some task|_=>rest end)None(layers n).
Inductive pending_purpose := DraftSubmission (snapshot : draft) (navigation_generation layer_generation : N) (trigger : string)
| ConfirmationSubmission (navigation_generation occurrence : N)
| LiveConfiguration (snapshot : draft) (view_occurrence : option N) (remember_model:bool)
| ProjectPreference (snapshot : draft) (prepared : public_command) (navigation_generation layer_generation : N) (trigger : string)
| DirectSubmission
| MenuSubmission (occurrence : N)
| WorkflowRestoreSubmission (occurrence : N)
| SideCreation (parent navigation_generation layer_generation:N)(trigger:string)
| SearchSubmission(query:string)(project work:option N)(search_ticket:N)
| LanguageSubmission (editor : Identity.editor) (owner : Selvedge.Interaction.Interactive.Types.owner) (path : string) (ticket : N).
Record pending := Pending { ticket : N; accepted_command : public_command; purpose : pending_purpose;
  request_received : bool; outcome_unknown : option string }.
Definition receive_request requested current :=
 if N.eqb requested (ticket current) then
  Pending (ticket current) (accepted_command current) (purpose current) true (outcome_unknown current)
 else current.
Definition unknown_outcome requested reason current :=
 if N.eqb requested (ticket current) then
  Pending (ticket current) (accepted_command current) (purpose current) (request_received current) (Some reason)
 else current.
Record search_page := SearchPage {
  search_page_ticket : N;
  search_reply : json;
  (* The current page's input cursor comes first, followed by earlier pages.
     The first page has no cursor. *)
  search_page_path : list string
}.
(** Submitting the query and paging back to the first page both have an
    empty cursor path. Feedback belongs beside the control the reader used. *)
Inductive search_target :=
| SearchFromQuery
| SearchFromPager (path : list string).
Definition target_cursors target := match target with
 | SearchFromQuery => [] | SearchFromPager path => path end.
Inductive search_attempt :=
| SearchPending (ticket : N) (target : search_target)
| SearchFailed (target : search_target).
Record search_origin := SearchOrigin {
  search_origin_work : option N;
  search_origin_hit : string;
  search_origin_message : option (N * string)
}.
Record search := Search {
  keyword : string;
  project_filter : option N;
  work_filter : option N;
  search_result : option search_page;
  search_request : option search_attempt;
  search_return : option search_origin;
  search_editing : bool
}.
Definition search_cursors value := match search_result value with
 | Some page => search_page_path page | None => [] end.
Record skill_request := SkillRequest { skill_editor : editor; skill_workspace : Selvedge.Kernel.Domain.workspace }.
Record approval_receipt := ApprovalReceipt { approval_task:N; approval_visit:N; approval_allowed:bool }.
Record board_save_receipt := BoardSaveReceipt {
 saved_card:N; board_save_visit:N; board_save_editor:option N; saved_card_created:bool
}.
Record authoring := Authoring {
  drafts : list draft;
  next : N;
  awaiting : list pending;
  history_search : search;
  skill_catalogs : list (resource skill_request (list SkillMention.skill));
  mentions : list (editor * SkillMention.mention_state);
  draft_model_manual : bool;
  last_approval : option approval_receipt;
  last_board_save : option board_save_receipt
}.
Inductive reading_intent := FollowingLatest | ReadingHistory.
Record reader := Reader { reading_task : N; reader_generation : N;
 reader_position : reading_intent; disclosures : list (N * N * bool) }.
Record state := State {
  navigation_state : navigation;
  authoring_state : authoring;
  service_state : Services.services;
  speech_state : Speech.speech;
  stream_state : Streams.state;
  readers : list reader;
  interactive_state : Selvedge.Interaction.Interactive.State.state;
  board_selection : BoardFilter.filter;
  document_retention : DocumentState.retention;
  collapsed_projects : list N;
  collapsed_tasks : list N;
  now : option N;
  next_layer : N
}.
Definition pending_editor owner state:=existsb(fun pending=>match purpose pending with
|DraftSubmission value _ _ _|LiveConfiguration value _ _|ProjectPreference value _ _ _ _=>same_editor owner(Draft.owner value)
|LanguageSubmission editor _ _ _=>same_editor owner editor
|_=>false end)(awaiting(authoring_state state)).
Definition pending_command command state:=existsb(fun pending=>CommandAssessment.same_command command(accepted_command pending))(awaiting(authoring_state state)).
Definition card_command_target (command : public_command) :=
 let source:=Schema.encode_command command in
 (* Commands carrying a card revision share the same concurrency boundary. *)
 match Codec.natural_field "revision" source with
 |Some _=>Codec.natural_field "card_id" source
 |None=>None end.
Definition card_change_obstruction card state :=
 match find (fun entry=>match card_command_target (accepted_command entry) with
  |Some owner=>N.eqb owner card|None=>false end) (awaiting (authoring_state state)) with
 |Some entry=>Some (match outcome_unknown entry with
  |None=>"正在更新这张卡片，请稍候。"
  |Some _=>"卡片更新结果待确认。请刷新看板查看当前状态。" end)
 |None=>None end.
Definition card_command_obstruction command state :=
 match card_command_target command with
 |Some card=>card_change_obstruction card state
 |None=>None end.
Definition operation_decision_target (command : public_command) :=
 let source:=Schema.encode_command command in
 match Codec.text "op" source with
 |"review_approval"|"cancel_operation"=>
   match Codec.natural_field "task_id" source,Codec.natural_field "operation_id" source with
   |Some task,Some operation=>Some(task,operation)|_,_=>None end
 |_=>None end.
Definition pending_operation_decision task operation state :=
 find (fun entry=>match operation_decision_target (accepted_command entry) with
   |Some(owner,target)=>N.eqb task owner && N.eqb operation target|None=>false end)
   (awaiting (authoring_state state)).
Definition operation_decision_pending command state :=
 match operation_decision_target command with
 |Some(task,operation)=>match pending_operation_decision task operation state with
   |Some _=>true|None=>false end
 |None=>false end.
Definition workflow_restore_target (command : public_command) :=
 let source:=Schema.encode_command command in
 match Codec.text "op" source,bool_field "archived" source with
 |"set_workflow_archived",Some false=>Codec.natural_field "workflow_id" source
 |_,_=>None end.
Definition pending_workflow_restore workflow state :=
 existsb (fun entry=>match workflow_restore_target (accepted_command entry) with
  |Some target=>N.eqb target workflow|None=>false end)
  (awaiting (authoring_state state)).
Definition pending_card_save owner state :=
 match owner with
 |Identity.Card (Some _) => find (fun entry=>match purpose entry with
   |DraftSubmission draft _ _ _=>same_editor owner (Draft.owner draft)
   |_=>false end) (awaiting (authoring_state state))
 |_=>None end.
Definition card_save_in_progress owner state :=
 match pending_card_save owner state with
 |Some entry=>match outcome_unknown entry with None=>true|Some _=>false end
 |None=>false end.
Definition pending_side_returns state :=
 flat_map (fun entry=>
   let source:=Schema.encode_command(accepted_command entry)in
   if String.eqb (Codec.text "op" source) "return_side_conversation" then
     match Codec.natural_field "task_id" source with Some task=>[task]|None=>[]end
   else []) (awaiting (authoring_state state)).
Definition workflow_start_card (command : public_command) :=
 let source:=Schema.encode_command command in
 if String.eqb (Codec.text "op" source) "start_ticket_workflow"
 then Codec.natural_field "card_id" source else None.
Definition pending_ticket_start card state :=
 find (fun pending=>match workflow_start_card (accepted_command pending) with
  |Some owner=>N.eqb owner card|None=>false end)(awaiting(authoring_state state)).
Definition pending_search state:=existsb(fun pending=>match purpose pending with
 |SearchSubmission _ _ _ _=>true|_=>false end)(awaiting(authoring_state state)).
Definition initial := State
  (Navigation Start None [] AutomaticNavigation true 0 [] None)
  (Authoring [] 0 [] (Search "" None None None None None false) [] [] false None None)
  Services.initial Speech.initial [] [] Selvedge.Interaction.Interactive.State.initial
  BoardFilter.empty DocumentState.initial_retention [] [] None 0.
Definition with_navigation value := set navigation_state (fun _=>value).
Definition with_authoring value := set authoring_state (fun _=>value).
Definition with_services value := set service_state (fun _=>value).
Definition with_speech value := set speech_state (fun _=>value).
Definition with_streams value := set stream_state (fun _=>value).
Definition with_readers value := set readers (fun _=>value).
Definition with_retention value := set document_retention (fun _=>value).
Definition with_interactive_state value := set interactive_state (fun _=>value).
Definition with_board value state :=
 with_authoring (set last_board_save (fun _=>None) (authoring_state state))
   (set board_selection (fun _=>value) state).
Definition with_collapsed value := set collapsed_projects (fun _=>value).
Definition with_collapsed_tasks value := set collapsed_tasks (fun _=>value).
Definition with_now value := set now (fun _=>value).
Definition with_next_layer value := set next_layer (fun _=>value).
Definition save_draft value state := with_authoring
 (set drafts (Draft.store_draft value) (authoring_state state))state.
Definition current_draft s e := match find_draft e (drafts (authoring_state s)) with
| Some draft => draft | None => new_draft e end.
