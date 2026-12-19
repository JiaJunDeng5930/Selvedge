From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Programming Require Import Schema.
From Selvedge.Features Require Import BoardFilter.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity CardDecisions.
From Selvedge.Browser.Session Require Import Input Services Speech ObjectActions.
From Selvedge.Browser.Session Require State Navigation Authoring.
From Selvedge.Interaction.Experience Require Model Activity.
From Selvedge.Browser Require ControlPurpose.
From Selvedge.Browser.Session Require Import EditorContext.
Import ListNotations.
Open Scope string_scope.
Module SS:=Selvedge.Browser.Session.State.
Module P:=Selvedge.Browser.ControlPurpose.
Definition route_symbol route:=match route with
|Start=>"home"|GraphConversation _ _|Conversation _=>"conversation"|SharedUI _ _=>"columns"|Projects|ProjectHome _=>"folder"
|Board=>"columns"|Graphs=>"branch"|HistorySearch=>"search"end.
Definition editor_purpose owner:=match owner with
|Identity.Project None|Identity.Card None|Identity.CardForConversation _|Identity.TaskGraph None _|Identity.WorkName None=>P.CreateItem
|Identity.NewTask _|Identity.Message _=>P.MessageSubmission
|Identity.WorkflowStart _=>P.NavigateTo "play-triangle"
|Identity.Fork _=>P.ForkTask|Identity.Compact _=>P.CompactTask|_=>P.EditItem end.
Definition command_purpose (command:SS.public_command):=let source:=Schema.encode_command command in
 match string_field "op" source with
 |Some "stop"=>P.StopExecution|Some "freeze"=>P.PauseExecution|Some "unfreeze"=>P.ResumeExecution
 |Some "interrupt"=>P.InterruptExecution|Some "cancel_operation"=>P.AbortOperation
 |Some "review_approval"=>P.ApprovalDecision(String.eqb (text "decision" source) "allow")
 |Some "archive"|Some "archive_card"|Some "delete_work"=>P.ArchiveItem false
 |Some "restore_card"|Some "restore_task"=>P.ArchiveItem true
 |Some "delete_project"|Some "delete_card"|Some "delete_task_graph"=>P.DeleteItem
 |Some "pin_card"=>P.PinItem(negb(flag "pinned" source))
 |Some "board_settings"=>P.AutomaticScheduling(negb(flag "automatic" source))
 |Some "regenerate_card_title"=>P.Regenerate
 |Some "run_card"=>P.ResumeExecution
 |Some "open_side_conversation"=>P.NavigateTo "conversation"
 |_=>P.NamedAction end.
Definition activity_expanded owner request state:=match State.layers(State.navigation_state state)with
|layer::_=>match State.layer_panel layer with State.PropertyPanel actual requested=>
 same_editor owner actual&&String.eqb(Navigation.request_key request)(Navigation.request_key requested)|_=>false end|[]=>false end.
Definition panel_open trigger state := existsb
 (fun layer=>String.eqb trigger (State.layer_trigger layer))
 (State.layers(State.navigation_state state)).
Definition editor_open owner state:=existsb(fun layer=>match State.layer_panel layer with
 |State.EditorPanel actual=>same_editor owner actual|_=>false end)(State.layers(State.navigation_state state)).
Definition describe snapshot state input:P.purpose:=match input with
|Input.Submit owner _=>editor_purpose owner
|Input.SpeechInput (Speech.BeginVoice _)|Input.BeginVoiceNew _=>P.StartVoice
|Input.NewCard _ trigger=>P.DialogTrigger P.CreateItem (panel_open trigger state)
|Input.CreateWork=>P.WorkCreation
|Input.BeginTask None=>P.CreateItem|Input.BeginTask(Some _)=>P.ProjectTaskCreation
|Input.BeginGraphConversation=>P.CreateItem|Input.ReturnToGraphSetup=>P.NamedAction
|Input.OpenEditor owner trigger=>P.DialogTrigger(editor_purpose owner)(panel_open trigger state)
|Input.Navigate route=>P.NavigateTo(route_symbol route)
|Input.OpenCollectionConversation task _=>P.NavigateTo(route_symbol(Conversation task))
|Input.OpenObjectActions subject _=>P.MoreActions(match State.layers(State.navigation_state state)with
 |layer::_=>match State.layer_panel layer with State.ObjectActionsPanel actual=>if Identity.object_subject_eq_dec subject actual then true else false|_=>false end|[]=>false end)
|Input.MenuAction subject key trigger=>match ObjectActions.resolve snapshot state subject key with
 |Some action=>match ObjectActions.command action with Some command=>command_purpose command|None=>match ObjectActions.action_operation action with
  ObjectActions.Editor owner=>P.DialogTrigger(editor_purpose owner)(editor_open owner state)
 |ObjectActions.Destination route=>P.NavigateTo(route_symbol route)
 |ObjectActions.InspectCard card=>P.OpenCardDetails card
 |_=>P.NamedAction end end|None=>P.NamedAction end
|Input.Command command=>command_purpose command
|Input.Confirmation command _ _ trigger=>P.DialogTrigger(command_purpose command)(panel_open trigger state)
|Input.OpenNavigation kind trigger=>match kind with GlobalMenu=>P.GlobalDestinations(panel_open trigger state)
 |WorkOverview=>P.OpenPanel "columns" true (panel_open trigger state)|TasksDrawer=>P.OpenPanel "conversation" false (panel_open trigger state) end
|Input.OpenBoard kind trigger=>P.OpenPanel(match kind with State.BoardSettings=>"settings"|State.BoardFilters=>"filter-funnel"|State.ArchivedCards=>"archive-box"end)false (panel_open trigger state)
|Input.OpenCardDecision _ CardDecisions.MoveCard trigger=>P.OpenPanel "columns" false (panel_open trigger state)
|Input.BoardToggle category value=>match BoardFilter.parse_category category with
 |Some category=>P.BoardFilterChoice category value|None=>P.NamedAction end
|Input.OpenInformation(SS.CardDetails card) trigger=>P.DialogTrigger(P.OpenCardDetails card)(panel_open trigger state)
|Input.OpenInformation(SS.WorkflowInstanceDetails _|SS.WorkflowHistory _|SS.ArchivedWorkflowDefinitions|SS.ConversationRelays) trigger=>
 P.DialogTrigger P.NamedAction (panel_open trigger state)
|Input.OpenInformation(SS.TaskDetails task) _=>P.OpenPanel "inspector" false
 (match State.layers(State.navigation_state state)with
  |layer::_=>match State.layer_panel layer with
    |State.InformationPanel(State.TaskDetails actual)=>N.eqb task actual|_=>false end
  |[]=>false end)
|Input.OpenInformation _ trigger=>P.OpenPanel "inspector" false(panel_open trigger state)
|Input.OpenActivity owner request _=>let expanded:=activity_expanded owner request state in
 if is_run_environment_request request then P.OpenPanel "settings" true expanded else
 match request with Activity.WorkspaceActivity|Activity.PropertyActivity Selvedge.Interaction.Experience.Model.WorkspaceProperty=>P.WorkspacePicker expanded
 |_=>P.ChooseValue expanded end
|Input.ActivityAssignment _ _ _=>P.SelectedOption false
|Input.ApplyAssignment _ assignment|Input.ApplyWorkflowNode _ assignment _=>
 match Model.subject_declaration(Activity.assignment_subject assignment)with
 |Fields.SandboxMode|Fields.ApprovalPolicy=>
   match Schema.encode_value (Model.subject_kind(Activity.assignment_subject assignment))
     (Activity.assignment_value assignment)with JNull=>P.ResetDefaults|_=>P.NamedAction end
 |_=>P.NamedAction end
|Input.ActivityFocus _ _ None=>P.ActivityBack
|Input.ActivityFocus _ _ (Some _)|Input.InspectSource _ _ _|Input.TogglePropertySource _ _=>P.ActivityDestination
|Input.ActivityComplete _=>P.ActivityBack
|Input.BeginSide _ trigger|Input.ShowSide _ trigger|Input.InspectWorkflowTask _ trigger=>
 P.DialogTrigger(P.OpenPanel "conversation"false false)(panel_open trigger state)
|Input.ClosePanel=>P.Dismiss|Input.CloseSide=>P.Dismiss
|Input.NavigationExpanded _=>P.ToggleNavigation(Navigation.expanded_for false state)
|Input.TaskListVisible _=>P.ToggleNavigation(State.desktop_task_list_visible(State.navigation_state state))
|Input.ToggleProjectGroup project=>P.ProjectDisclosure project
|Input.ReturnToHistorySearch=>P.ActivityBack
|Input.ReturnToCollection=>P.NavigateTo "chevron-left"
|Input.FollowLatest _=>P.Latest
|Input.CopyPath _=>P.CopyPath
|Input.RemoveAttachment _ _|Input.ActivityWorkspaceChange _ (Input.RemoveDirectory _)=>P.RemoveValue
|Input.RetryWorkspace _ _=>P.NamedAction
|Input.ServiceInput input=>match input with
 |Services.Connect|Services.RetryConnection _=>
   let connection:=Services.connection(State.service_state state)in
   match connection with
   |Services.ConnectionLoading _=>P.Connect true None
   |_=>P.Connect false (Services.connection_failure connection) end
 |Services.OpenSettings|Services.OpenModelSettings _=>P.ApplicationSettings(Services.settings_open(State.service_state state))
 |Services.CloseSettings|Services.ClosePreview=>P.Dismiss|Services.CloseDirectory=>P.NamedAction
 |Services.RetryUpload _=>P.RetryTransfer
 |Services.CancelUpload _=>P.AbortOperation|Services.OpenPreview _ _=>P.PreviewFile|Services.Download _=>P.DownloadFile
 |Services.OpenDirectory _ _ trigger _=>P.OpenPanel "folder"false
  (match Selvedge.Programming.Resource.resource_request(Services.directory(State.service_state state))with
   |Some request=>String.eqb trigger(Services.directory_trigger request)|None=>false end)|_=>P.NamedAction end
|Input.SetDisclosure _ _ _ expanded=>P.ShowActivity(negb expanded)
|Input.RetainedOutput _ true=>P.NamedAction
|Input.RetainedOutput _ false=>P.Dismiss
|Input.Interactive _=>P.AuthoredAction
|_=>P.NamedAction end.
