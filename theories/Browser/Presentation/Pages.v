From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers Utf8.
From Selvedge.Programming Require Import Schema.
From Selvedge.Foundation Require Import TextJson.
From Selvedge.Kernel Require Commands Domain Search.
From Selvedge.Generated Require Commands.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity Context.
From Selvedge.Browser.Session Require Import Input ObjectActions.
From Selvedge.Browser Require Import AuditReading Documents.
From Selvedge.Browser Require HistoryReader.
From Selvedge.Interaction.Experience Require Model Observation Read HistoryObservation Activity.
From Selvedge.Interaction.Submission Require Draft.
From Selvedge.Browser.Session Require State Observation Navigation Services Authoring Speech.
Module SessionNavigation := Selvedge.Browser.Session.Navigation.
From Selvedge.Interaction.Submission Require Fields.
From Selvedge.Browser.Scene Require Import Surface Model Construction.
From Selvedge.Browser.Presentation Require Import Projection Editors Navigation Collections.
From Selvedge.Browser.Presentation Require Roles Information Composition WorkspaceDetails ServiceControls.
From Selvedge.Browser.Session Require Import EditorContext.
Import ListNotations.
Open Scope string_scope.
Module Observe := Selvedge.Interaction.Experience.Observation.
Module SessionObserve := Selvedge.Browser.Session.Observation.
Module UX := Selvedge.Interaction.Experience.Model.
Module G := Selvedge.Generated.Commands.
Definition missing {A} parent message:list(node A) :=[page_region parent Composition.UnavailableMessage Composition.BodyPosition
 [read_only parent "unavailable-message" "Unavailable"message]].
Definition run_environment_configuring (s:State.state) owner :=
 match State.layers(State.navigation_state s)with
 |top::_=>run_environment_panel owner(State.layer_panel top)|[]=>false end.
Definition creation_composer snapshot (s:State.state) parent :=
 let e:=NewTask(State.active_work(State.navigation_state s))in
 let owner:=editor_key e in
 let status:=if run_environment_configuring s e then [] else match Observe.run_environment_problem_for snapshot s (State.current_draft s e) with
  |Some problem=>[information parent "run-environment-status" Information.Status(Observe.environment_problem_message problem)]
  |None=>[]end in
 page_region parent Composition.ComposerInput Composition.BodyPosition
   (Editors.creation_context snapshot s e owner::
     ((match Editors.composer_view snapshot s e owner with Some composer=>[composer]|None=>[]end)++status))%list.
Definition creation_introduction s parent :=
 let graph_return:=match State.location(State.navigation_state s)with
  |GraphConversation _ _=>
   [declared parent Roles.Button(secondary "return-to-graph" "返回任务图" Input.ReturnToGraphSetup)]
  |_=>[]end in
 page_region parent Composition.CreationIntroduction Composition.BodyPosition
   (information parent "creation/title" Information.IntroductionTitle Navigation.new_conversation_label::graph_return).
Definition creation_page snapshot s parent :=
 [creation_introduction s parent; creation_composer snapshot s parent].
Definition creating_conversation_page parent (message:Draft.text) received : list(node Input.input) :=
 let pending:=part parent "pending-conversation" in
 [Node pending "pending-conversation" "Conversation" Roles.Section (PageContext None)
  [page_region pending Composition.ConversationHeader Composition.HeadingPosition
    [page_region pending Composition.ConversationTitle Composition.HeadingPosition
      [title pending Navigation.new_conversation_label]];
   page_region pending Composition.TimelineContent Composition.BodyPosition
    [region pending "pending-conversation-reading" "Conversation" Roles.Section
     (let text:=Draft.text_value message in
      (if String.eqb text "" then [] else
       [region pending "pending-user-message" "Message" Roles.UserMessage
        [Node(part pending "message-text")"message-text" "" Roles.Content (ReadOnly text)[]]])++
      [information pending "pending-first-reply" Information.Status (Editors.message_submission_status received)])]]].
Definition approval_availability value:=match ObjectActions.action_status value with
|ObjectActions.Available=>Available|ObjectActions.InFlight=>Busy "正在提交这条请求的处理决定。"
|ObjectActions.Unavailable reason=>Unavailable reason end.
Definition approval_argument_label name := match name with
 | "command" => "命令" | "justification" => "申请理由" | other => other end.
Definition approval_argument {A} parent name value : node A :=
 let text := match value with JString text=>text|_=>TextJson.render_json value end in
 let label := approval_argument_label name in
 let field := "argument/"++name in
 if String.eqb name "command" then
   let key := part parent field in
   region parent field label Roles.Content
     [information key "label" Information.FieldLabel label;
      Node (part key "command-source") "approval-command-source" "" Roles.Content (Fact text) []]
 else read_only parent field label text.
Definition approval_arguments {A} parent operation:list(node A):=match Read.operation_arguments operation with
|Some(JObject arguments)=>map(fun '(name,value)=>approval_argument parent name value)arguments
|Some value=>[read_only parent "arguments" "Arguments"(TextJson.render_json value)]|None=>[]end.
Definition operation_cancel_control s task parent id :=
 match ObjectActions.cancellation_action s task id with
 |Some action=>match ObjectActions.command action with
  |Some command=>[declared parent Roles.Button(Control(ObjectActions.action_key action)(ObjectActions.action_label action)Secondary
    (Input.Command command)(approval_availability action))]|None=>[]end
 |None=>[]end.
Definition approval_node s task parent operation :=
 let id:=Read.operation_id operation in
 let key:=part parent("approval/"++show_natural id)in
 let human:=Read.operation_human operation in
 let pending:=State.pending_operation_decision task id s in
 let status:=match pending with
 |Some entry=>match State.outcome_unknown entry with
   |Some _=>"审批结果待确认"
   |None=>"正在提交审批决定…"
   end
 |None=>if human then"需要审批"else"自动审批中"
 end in
 let status_node:=information key "approval-status" Information.Status status in
 let '(command,other_arguments):=partition
   (fun argument=>String.eqb (semantic_key argument) "argument/command")
   (approval_arguments key operation) in
 let decisions:=if human then flat_map(fun allow=>match ObjectActions.approval_action s task id allow with
    |Some action=>match ObjectActions.command action with
     |Some command=>[declared key(if allow then Roles.PrimaryButton else Roles.Button)
       (Control(ObjectActions.action_key action)(ObjectActions.action_label action)Secondary(Input.Command command)(approval_availability action))]
     |None=>[]end|None=>[]end)[false;true] else [] in
 Node key "approval" status Roles.Approval Region
  [region key "approval-heading" "" Roles.Section
     [group_title key(Read.operation_tool operation);status_node];
    region key "approval-details" "待执行内容" Roles.ApprovalQueue
     (command ++
      (match Read.operation_environment operation with
       |Some environment=>[read_only key "workspace-machine" "执行机器" environment]|None=>[]end) ++
      (match Read.operation_directory operation with
       |Some directory=>[read_only key "directory" "工作目录" directory]|None=>[]end) ++
      other_arguments ++
      if human then [] else [read_only key "reviewer" "审批模型"
       (value_or "审批模型暂不可用"(Read.operation_reviewer operation))]);
    region key "approval-actions" "审批决定" Roles.Toolbar
       (decisions++operation_cancel_control s task key id)].
Definition approvals s task parent operations :=
 match Read.pending_approvals operations with []=>[]|first::rest=>
  [page_region parent Composition.ApprovalDecisions Composition.DockPosition
   [Node (part parent("approval-queue/"++show_natural(Read.operation_id first))) "approval-queue" "待审批请求"
     Roles.ApprovalQueue Region (map(approval_node s task parent)(first::rest))]]end.
Definition reader_disclosures task s :=State.disclosures(SessionNavigation.reader_for s task).
Definition reading_actions := AuditReading.ReadingActions Input.SetDisclosure Input.Interactive Input.RetainedOutput.
Definition worktree_feedback {A} snapshot task parent:list(node A):=match Read.task_workspace task snapshot with
|None=>[]|Some value=>match Read.worktree_status value with
 |"creating"|"creating_archived"|"archiving"=>[information parent "worktree/status" Information.Status(Read.worktree_caption value)]
 |"create_failed"|"archive_failed"=>[region parent "worktree/error" "Workspace" Roles.Alert
   [read_only (part parent "worktree/error") "message" "Workspace"(String.concat ": "[Read.worktree_caption value;Read.worktree_message value])]]
 |_=>[]end end.
Definition worktree_details snapshot s task parent:=match Read.task_workspace task snapshot with
|None=>[]|Some value=>List.app
 [read_only parent "worktree/status" "工作区状态"(Read.worktree_caption value);
  WorkspaceDetails.directory_details parent "worktree/source" "源仓库"(Read.worktree_source value)]
 (List.app
  (match Read.worktree_root value with None=>[]|Some root=>
   let roots:=value_or [] (option_map (fun context=>Domain.workspace_roots(Read.context_workspace context))
     (Read.task_context task snapshot)) in
   if existsb (String.eqb root) roots then [] else [WorkspaceDetails.directory_details parent "worktree/root" "托管工作区" root] end)
 (List.app(if String.eqb(Read.worktree_message value)""then[]else[read_only parent "worktree/error" "工作区"(Read.worktree_message value)])
  (match ObjectActions.worktree_retry_action snapshot s task with
   |Some action=>match ObjectActions.command action with
    |Some command=>[declared parent Roles.Button(Control(ObjectActions.action_key action)(ObjectActions.action_label action)Secondary(Input.Command command)(approval_availability action))]
   |None=>[]end|None=>[]end)))end.
Definition show_side_control parent task : node Input.input :=
 declared parent Roles.Button(secondary "side/show" "打开侧对话"
   (Input.ShowSide task(part parent "side/show"))).
Definition task_side_controls snapshot s task parent:=match ObjectActions.return_action snapshot s task with
|None=>match Read.side_children snapshot task with
       |Some [child]=>[show_side_control parent child]|_=>[]end
|Some action=>List.app
 (match ObjectActions.command action with
  |Some command=>[declared parent Roles.Button(Control(ObjectActions.action_key action)(ObjectActions.action_label action)Secondary(Input.Command command)(approval_availability action))]|None=>[]end)
 [show_side_control parent task]end.
Definition discarded_unfinished_notice s task parent:=
 let count:=Documents.discarded_count task(State.document_retention s)in
 if N.eqb count 0 then [] else
 let key:=part parent "discarded-unfinished" in
 [region parent "discarded-unfinished" "未完成回复" Roles.Alert
  [information key "discarded-unfinished-count" Information.Description
    ("已有 "++show_natural count++" 条未完成回复因会话容量限制被移除。");
   declared key Roles.Button(secondary "clear-discarded-unfinished" "清除此提示"(Input.ClearDiscarded task))]].
Definition task_discarded_notice s task parent :=
 region parent "discarded-unfinished-slot" "" Roles.Content
   (discarded_unfinished_notice s task parent).
Definition task_details_label := "任务详情".
Definition task_details_control s task parent :=
 let expanded:=existsb(fun layer=>match State.layer_panel layer with
  |State.InformationPanel(State.TaskDetails actual)=>N.eqb task actual|_=>false end)
  (State.layers(State.navigation_state s))in
 Node(part parent "details")"details" task_details_label Roles.Button
  (PanelToggle expanded(secondary "details" task_details_label
    (Input.OpenInformation(State.TaskDetails task)(part parent "details"))))[].
Definition run_control snapshot s (task:Read.task) parent key :=
 match ObjectActions.resolve snapshot s (TaskActions(Read.task_id task)) key with
 |Some action=>match ObjectActions.command action with
  |Some command=>let control:=Control key (ObjectActions.action_label action) Secondary
    (Input.Command command)(approval_availability action)in
   [declared parent Roles.Button control]
  |None=>[]end
 |None=>[]end.
Definition task_run_controls snapshot s (task:Read.task) parent :=
 let status:=Read.task_status task in
 let working:=Read.task_working task && negb(String.eqb status "archived") in
 let paused:=String.eqb status "frozen" in
 let owner:=Message(Read.task_id task) in
 let submitting:=negb(String.eqb status "active") &&
   Authoring.has_draft_submission owner (fun _=>true) s in
 ((if submitting then [information parent "run-status" Information.Status
   (Editors.message_submission_status (Authoring.received_draft_submission owner s))]
  else match status with
   |"active"=>if working && negb (Read.task_awaiting_human task)
      then [information parent "run-status" Information.Status "执行中"] else []
   |"frozen"=>[information parent "run-status" Information.Status "已暂停"]
   |"stopped"=>[information parent "run-status" Information.Status "已停止"]
   |"archived"=>[information parent "run-status" Information.Status "已归档"]
   |_=>[information parent "run-status" Information.Status(Read.task_caption task)] end)++
 (if paused then run_control snapshot s task parent "unfreeze" else [])++
 (if working then run_control snapshot s task parent "interrupt" else []))%list.
Definition task_details_controls s task parent (hidden : bool) :=
 if hidden then [] else [task_details_control s task parent].
Definition archive_restore_control snapshot s task parent :=
 match Read.archive_restore snapshot (task_id task) with
 | Some "available" => run_control snapshot s task parent "restore_task"
 | Some "settling" => [information parent "archive-restore-status" Information.Status
     "正在结束执行。完成后可以恢复会话。"]
 | Some "workspace_unavailable" => [information parent "archive-restore-status" Information.Status
     "原工作环境暂不可用。可以在这里阅读历史记录。"]
 | _ => []
 end.
Definition archived_settings_action parent label :=
 declared parent Roles.Button (secondary "open-archived-settings" label
  (Input.ServiceInput (Services.OpenArchivedSettings (part parent "open-archived-settings")))).
Definition task_actions_with_details snapshot s task parent hide_details (has_return:bool) :=
 let id:=task_id task in
 page_region parent Composition.TaskActions Composition.HeadingPosition
  (task_run_controls snapshot s task parent++
   task_details_controls s id parent hide_details++
   (if task_archived task then
     archive_restore_control snapshot s task parent ++
     (if has_return then [] else [archived_settings_action parent "返回已归档会话"])
    else [Collections.more parent(TaskActions id)])++
   task_side_controls snapshot s id parent).
Definition task_has_composer s task :=negb(task_archived task)||
 match option_map Draft.contents (Draft.find_draft(Message(task_id task))(State.drafts(State.authoring_state s))) with
 |Some (Draft.MessageBody _ message _)=>
   negb (String.eqb (Draft.text_value message) "") ||
   match Draft.text_images message with []=>false|_=>true end
 |_=>false end.
Definition task_composer_mounted snapshot s view :=
 match find_task (NavigationIdentity.task_view_task view) snapshot with
 |Some task=>task_has_composer s task
 |None=>false end.
Definition approval_composer_receipt s parent task : list (node Input.input) :=
 let state:=State.authoring_state s in
 let submitting:=existsb(fun request=>match State.operation_decision_target(State.accepted_command request)with
  |Some(owner,_)=>N.eqb owner task|None=>false end)(State.awaiting state)in
 if submitting then [] else match State.last_approval state with
 |Some receipt=>if N.eqb task(State.approval_task receipt) &&
      N.eqb (State.reader_generation(SessionNavigation.reader_for s task))(State.approval_visit receipt) then
    let key:=part parent "approval-receipt" in
    [region parent "approval-receipt" "" Roles.Section
      [information key "approval-outcome" Information.Status
        (if State.approval_allowed receipt then "审批已批准。" else "审批已拒绝。");
       declared key Roles.Button (secondary "review" "查看处理记录"(Input.FollowLatest task))]]
   else []
 |None=>[]end.
Definition task_composer snapshot s view parent task :=
 let owner:=Message(task_id task)in
 if task_has_composer s task then match Editors.composer_view snapshot s owner(NavigationIdentity.task_view_key view(editor_key owner))with
 |Some composer=>Some(page_region parent Composition.ComposerInput Composition.DockPosition
   (approval_composer_receipt s parent (task_id task)++[composer]))
 |None=>None end else None.
Definition conversation_composer snapshot s view parent :=
 bind(find_task(NavigationIdentity.task_view_task view)snapshot)(task_composer snapshot s view parent).
Definition fork_history_control view :=
 let action:=ObjectActions.task_fork_action(NavigationIdentity.task_view_task view)in
 match ObjectActions.action_operation action with
 |ObjectActions.Editor owner=>let key:="fork-current-history" in
  let parent:=NavigationIdentity.task_view_scope view in
  [declared parent Roles.Button(Control key (ObjectActions.action_label action) Secondary
    (Input.OpenEditor owner(part parent key))(approval_availability action))]
 |_=>[]end.
Definition conversation_return_controls s view parent :=
 match view with
 |SideTask _=>[]
 |PrimaryTask _=>match State.search_return(SessionNavigation.search_state s),
    option_map State.collection_route (State.collection_return(State.navigation_state s)) with
  |Some _,_=>[declared parent Roles.Button
      (secondary "return-to-search" "返回搜索结果" Input.ReturnToHistorySearch)]
  |None,Some(ProjectHome _)=>[declared parent Roles.Button
      (secondary "return-to-collection" "返回项目" Input.ReturnToCollection)]
  |None,Some Board=>[declared parent Roles.Button
      (secondary "return-to-collection" "返回看板" Input.ReturnToCollection)]
  |_,_=>[]end end.
Definition task_title_region snapshot s task parent : node Input.input :=
 page_region parent Composition.ConversationTitle Composition.HeadingPosition
   (title parent(visible_task_title s task)::worktree_feedback snapshot(task_id task)parent).
Definition task_header snapshot s view parent task hide_details :=
 let returns:=conversation_return_controls s view parent in
 let has_return:=match returns with []=>false|_=>true end in
 page_region parent Composition.ConversationHeader Composition.HeadingPosition
   (returns ++
    (if has_return && task_archived task then [archived_settings_action parent "查看全局归档"] else []) ++
    [task_title_region snapshot s task parent;
     task_actions_with_details snapshot s task parent hide_details has_return]).
Definition voice_activity s parent (view : NavigationIdentity.task_view) : node Input.input :=
 let speech:=State.speech_state s in
 let task:=NavigationIdentity.task_view_task view in
 let status message:=[information parent "voice-completion" Information.Status message] in
 let contents:=match Speech.current speech with
 |Speech.ConnectingVoice _ owner=>if N.eqb owner task then
    status "正在连接语音…" else []
 |Speech.Voice _ owner mic speaker phase=>if N.eqb owner task then
    let key:=part parent "voice-call-controls" in
    [region parent "voice-call-controls" "语音控制" Roles.Toolbar
      (information key "voice-call-phase" Information.Status ("GPT Live · "++ServiceControls.active_voice_label phase mic speaker) ::
       List.app (ServiceControls.voice_actions key mic speaker)
         (if String.eqb (Speech.notice speech) "" then [] else
           [information key "voice-work" Information.Status (Speech.notice speech)]))] else []
 |Speech.EndingVoice _ owner=>if N.eqb owner task then
    [information parent "voice-saving" Information.Status "语音对话已结束，正在将收到的转写写入对话…"] else []
 |Speech.VoiceFinished owner saved=>if N.eqb owner task then
    match saved with
    |Some N0=>status "语音对话已结束。本次没有可保存的转写。"
    |Some count=>status ("语音对话已结束。已保存 "++show_natural count++" 段转写，可在对话中查看。")
    |None=>status "语音对话已结束。无法确认转写是否保存。" end
    else []
 |_=>[]end in
 Node (NavigationIdentity.task_view_key view "voice-activity") "voice-activity" "" Roles.Content Region contents.
Definition voice_reading s parent task : list (node Input.input) :=
 let speech:=State.speech_state s in
 let captured:=Speech.live_text speech in
 if String.eqb captured "" then [] else
 match Speech.current speech with
 |Speech.Voice _ owner _ _ _=>if N.eqb owner task then [read_only parent "voice-live" "实时转写" captured] else []
 |Speech.EndingVoice _ owner=>if N.eqb owner task then [read_only parent "voice-live" "待保存的转写" captured] else []
 |Speech.VoiceFinished owner None=>if N.eqb owner task then
    [read_only parent "voice-unconfirmed-text" "最后收到的转写" captured;
     declared parent Roles.Button(secondary "copy-voice-transcript" "复制最后收到的转写"(Input.CopyDraft captured))] else []
 |_=>[]end.
Definition load_history s task parent key label action :=
 let generation:=State.reader_generation (SessionNavigation.reader_for s task) in
 declared parent Roles.Button (secondary key label (Input.ReadPage task generation action)).
Definition history_failure s task parent row :=
 if HistoryReader.has_failure row (State.reader_generation (SessionNavigation.reader_for s task)) then
  let label:=match HistoryReader.failed_action row with
   |HistoryReader.Extend HistoryReader.Earlier=>"未能加载更早的记录。"
   |HistoryReader.Extend HistoryReader.Later=>"未能加载后续记录。"
   |_=>"未能加载对话记录。" end in
  let key:=part parent "history-error" in
  [region parent "history-error" "对话记录" Roles.Section
    [information key "history-error-message" Information.Status label;
     load_history s task key "history-retry" "重试加载" HistoryReader.Retry]]
 else [].
Definition page_control s task parent row way :=
 if HistoryReader.blocked row (State.reader_generation (SessionNavigation.reader_for s task))
   (HistoryReader.Extend way) then [] else
 match way with
 | HistoryReader.Earlier =>
   if HistoryReader.has_earlier row then
     [load_history s task parent "history-earlier" "加载更早的记录" (HistoryReader.Extend way)] else []
 | HistoryReader.Later =>
   if HistoryReader.has_later row then
     [load_history s task parent "history-later" "加载后续记录" (HistoryReader.Extend way)] else []
 end.
Definition timeline_tail snapshot s view parent task has_history :=
 let row:=value_or JNull (DocumentState.find_task (task_id task) snapshot) in
 let context:=document_context snapshot s in
 let reply:=AuditReading.task_reading_tail reading_actions context
   (State.document_retention s) (State.interactive_state s) view in
 (* A newer outline can announce completion before this reader receives
    the records. Keep the visible preview until that same page takes over. *)
 let content:=if HistoryReader.has_later row then
   match HistoryReader.following row,reply with
   |None,_::_=>reply
   |Some _,_::_=>
      if HistoryReader.fits_tail row (HistoryWindow.known row) &&
         negb (HistoryReader.has_failure row (State.reader_generation (SessionNavigation.reader_for s (task_id task))))
      then reply else
      let more:=page_control s (task_id task) parent row HistoryReader.Later in
      match Speech.current (State.speech_state s) with
      |Speech.Voice _ owner _ _ _=>if N.eqb owner (task_id task) then List.app more reply else more
      |_=>more end
   |_,_=>page_control s (task_id task) parent row HistoryReader.Later end else
 let has_reading:=has_history || negb (Nat.eqb (List.length reply) 0) in
 let fork:=if has_reading && negb (Read.task_working task) then fork_history_control view else [] in
 (reply ++ voice_reading s parent (task_id task) ++ fork)%list in
 Node (NavigationIdentity.task_view_key view "timeline-tail") "timeline-tail" "" Roles.Content Region content.
Definition task_timeline_tail snapshot s view parent task :=
 timeline_tail snapshot s view parent task
   (AuditReading.has_history (document_context snapshot s) (task_id task)).
Definition task_latest_action s task parent : list (node Input.input) :=
 if SessionNavigation.return_latest s task then
 [page_region parent Composition.LatestAction Composition.BodyPosition
   [declared parent Roles.Button(secondary "latest" "返回最新消息"(Input.FollowLatest task))]]
 else [].
Definition task_timeline snapshot s view parent task :=
 let id:=task_id task in
 let row:=value_or JNull (DocumentState.find_task id snapshot) in
 let problem:=history_failure s id parent row in
 if negb (Read.task_history_loaded id snapshot) then
  page_region parent Composition.TimelineContent Composition.BodyPosition
    (match problem with []=>[information parent "history-request-progress" Information.Status "正在加载对话…"]|_=>problem end)
 else
 let history:=AuditReading.history reading_actions (document_context snapshot s)
   (State.document_retention s) (State.interactive_state s) view (reader_disclosures id s) in
 let has_history:=match history with []=>false|_=>true end in
 let tail:=timeline_tail snapshot s view parent task has_history in
 page_region parent Composition.TimelineContent Composition.BodyPosition
   (problem ++ [voice_activity s parent view;
     task_discarded_notice s id parent;
     Node(NavigationIdentity.task_view_key view "timeline")"timeline" "Conversation"Roles.Timeline
      (ReadingTimeline view(State.reader_generation(SessionNavigation.reader_for s id)))(List.app (page_control s id parent row HistoryReader.Earlier) (List.app history [tail]));
     information parent "reading-initial-status" Information.Status "正在加载对话…"] ++
    task_latest_action s id parent).
Definition task_contents snapshot s view parent task hide_details :=
 let id:=task_id task in
 let operations:=value_or[](Read.task_operations id snapshot)in
 ((match view with PrimaryTask _=>[task_header snapshot s view parent task hide_details]|SideTask _=>[]end) ++
 [task_timeline snapshot s view parent task] ++
 approvals s id parent operations ++
 match task_composer snapshot s view parent task with Some composer=>[composer]|None=>[]end)%list.
Definition conversation_page_with_details snapshot s view parent hide_details :=
 match find_task(NavigationIdentity.task_view_task view)snapshot with
 |None=>[page_region parent Composition.UnavailableMessage Composition.BodyPosition
   [region parent "conversation-unavailable" "" Roles.Section
     ([title parent "Conversation unavailable";
      information parent "conversation-unavailable-message" Information.Description "This task no longer exists."]++
       conversation_return_controls s view parent)]]
 |Some task=>[Node(part parent "conversation")"conversation" ""Roles.Section(PageContext(Some view))
  (task_contents snapshot s view parent task hide_details)]end.
Definition conversation_page snapshot s view parent := conversation_page_with_details snapshot s view parent false.
Definition history_scope (project:bool) selected choices parent :=
 Node(part parent(if project then"history/project"else"history/work"))"history-scope"(if project then"项目"else"工作组")Roles.Field
  (HistorySearchScope project selected choices(fun value=>
   selected<-(match value with JString ""=>Some None|JString value=>option_map(@Some N)(parse_natural value)|_=>Identity.decode_id value end);;
   Some(Input.ChooseHistoryScope project selected))) [].
Definition history_result_text parent name query width text : node Input.input :=
 let folded:=Search.lower text in
 let meaning:=
   match Utf8.chunks text with
   | Some chunks=>if negb (Nat.eqb width 0) && Search.contains query folded then
      let offset:=Search.match_offset query folded 0 in
      let rest:=skipn offset chunks in
      HistoryMatch (Utf8.render_chunks (firstn offset chunks))
        (Utf8.render_chunks (firstn width rest)) (Utf8.render_chunks (skipn width rest))
     else ReadOnly text
   | None=>ReadOnly text
   end in
 Node (part parent name) name "" Roles.Content meaning [].
Definition history_result_button availability parent label input children : node Input.input :=
 Node (part parent "open") "open" label Roles.Button
   (Activate (observe_control availability(secondary "open" label input))) children.
Definition history_hit_task hit :=
 match hit with
 |HistoryObservation.TitleMatch task|HistoryObservation.MessageMatch task _=>task end.
(* Moving the current hit's group to the front retains the first hit's
   position, while prepending the hit preserves the order within its group. *)
Definition history_result_groups hits : list (Read.task * list HistoryObservation.history_hit) :=
 fold_right (fun hit groups=>
   let task:=history_hit_task hit in
   let '(same,others):=List.partition
     (fun group=>N.eqb (Read.task_id task) (Read.task_id (fst group))) groups in
   (task,hit::flat_map snd same)::others) [] hits.
Definition history_message_result availability parent query width id title hit :=
 let index:=HistoryObservation.hit_message hit in
 let key:=part parent("hit/"++show_natural id++"/"++show_natural index)in
 let speaker:=match HistoryObservation.hit_speaker hit with
  |Domain.UserSpeaker=>"用户"|Domain.AssistantSpeaker=>"助手" end in
 let excerpt:=match HistoryObservation.hit_preview hit with
   |Some text=>if String.eqb text title then
    Node (part key "result-excerpt") "result-excerpt" "" Roles.Content (ReadOnly "跳到这条消息") []
   else history_result_text key "result-excerpt" query width text
   |None=>Node (part key "result-excerpt") "result-excerpt" "" Roles.Content
      (ReadOnly "在消息原文中找到匹配") []
   end in
 history_result_button availability key (title++" · "++speaker) (Input.OpenHistoryResult id(Some index)(part key "open"))
  [Node (part key "result-speaker") "result-speaker" "" Roles.Content (ReadOnly speaker) []; excerpt].
Definition history_conversation_result availability parent query width
  (group:Read.task * list HistoryObservation.history_hit) :=
 let '(task,hits):=group in
 let id:=Read.task_id task in
 let title:=Read.task_title task in
 let key:=part parent("conversation/"++show_natural id)in
 let title_key:=part parent("hit/"++show_natural id++"/title")in
 let title_node:=if existsb (fun hit=>match hit with HistoryObservation.TitleMatch _=>true|_=>false end) hits then
   history_result_button availability title_key title (Input.OpenHistoryResult id None(part title_key "open"))
     [history_result_text title_key "result-title" query width title]
  else information key "result-title" Information.GroupTitle title in
 let messages:=flat_map (fun hit=>match hit with
   |HistoryObservation.TitleMatch _=>[]
   |HistoryObservation.MessageMatch _ message=>[history_message_result availability parent query width id title message]
   end) hits in
 region key "result" "" Roles.Card (title_node::messages).
Definition history_page snapshot s parent :=
 let search:=SessionNavigation.search_state s in
 let page:=State.search_result search in
 let results_parent:=match page with None=>parent|Some result=>
   part parent("search-page/"++show_natural(State.search_page_ticket result))end in
 let pending:=State.pending_search s in
 let reconnect:=Editors.reconnect_notice s parent "history-reconnect" in
 let availability input:=if pending then Busy "" else
   domain_availability(Selvedge.Browser.Session.Authoring.input_availability snapshot s input)in
 let from_pager:=match State.search_request search with
   |Some(State.SearchPending _ (State.SearchFromPager _))|Some(State.SearchFailed (State.SearchFromPager _))=>true
   |_=>false end in
 let feedback:=if pending then [information parent "history-searching" Information.Status "正在搜索对话…"] else
   match State.search_request search,reconnect with
   |Some(State.SearchFailed _),[]=>match page with
     |None=>[information parent "search-error" Information.Status "未能完成搜索，请重试。"]
     |Some _=>[information parent "search-error" Information.Status
         (if from_pager then "未能加载目标页，请重试。" else "搜索失败，仍显示上次结果。");
       declared parent Roles.Button(observe_control availability
         (secondary "history/retry-page" (if from_pager then "重试加载此页" else "重试搜索")
           (Input.SubmitHistorySearch Input.RetrySearchPage)))] end
   |_,_=>[] end in
 let submit:=observe_control availability(primary "history/submit" "搜索"(Input.SubmitHistorySearch Input.FirstSearchPage))in
 let project_choices:=Fields.ChoiceValue "" "全部"::map(fun p=>Fields.ChoiceValue(show_natural(project_id p))(project_name p))(value_or[](projects snapshot))in
 let work_choices:=Fields.ChoiceValue "" "全部"::map(fun w=>Fields.ChoiceValue(show_natural(work_id w))(work_name w))(value_or[](works snapshot))in
 [browse_heading parent
   (page_region parent Composition.CollectionTitle Composition.HeadingPosition[title parent "搜索对话"]) [];
  page_region parent Composition.CollectionActions Composition.HeadingPosition
   ([Node(part parent "history/query")"history-query" "标题或消息关键词"Roles.Field
     (HistorySearchQuery(State.keyword search)(fun value=>option_map Input.WriteHistoryQuery(as_string value))submit)[];
    history_scope true(State.project_filter search)project_choices parent;
    history_scope false(State.work_filter search)work_choices parent;
    declared parent Roles.PrimaryButton submit]++reconnect);
  region parent "history-query-summary" "" Roles.Section
   (if State.search_editing search then [] else
    match option_map (fun result=>HistoryObservation.search_result(State.search_reply result)) page with
    |Some(inr result)=>match HistoryObservation.hits result with
      |[]=>[]
      |_=>[information parent "history-query-keyword" Information.Description
         ("关键词 · "++State.keyword search);
        declared parent Roles.Button(secondary "history-query-edit" "修改搜索条件"
          (Input.FocusHistoryQuery(part parent "history/query")))] end
    |_=>[]
    end);
  page_region results_parent Composition.HistoryResults Composition.BodyPosition
   (((if from_pager then [] else feedback)++match page with
   |None=>[]
   |Some result=>match HistoryObservation.search_result(State.search_reply result)with
    |inr result=>
     let query:=Search.lower(Search.trim(State.keyword search))in
     let width:=value_or 0 (Utf8.scalar_count query) in
     let filtered:=match State.project_filter search,State.work_filter search with None,None=>false|_,_=>true end in
     ((match HistoryObservation.hits result with
       |[]=>[region parent "history-empty" "" Roles.Content
         ([information parent "history-empty-status" Information.Status "没有匹配结果"] ++
          if filtered then [declared parent Roles.Button
            (observe_control availability(secondary "history/clear-filters" "清除筛选"(Input.ClearHistoryFilters)))] else [])%list]
       |hits=>map (history_conversation_result (fun _=>if pending then Busy "" else Available)
         results_parent query width) (history_result_groups hits) end)++
      (match State.search_cursors search with []=>[]|_::_=>
        [declared parent Roles.Button(observe_control availability
          (secondary "history/previous" "上一页"(Input.SubmitHistorySearch Input.PreviousSearchPage)))] end)++
      match HistoryObservation.next_cursor result with
      |Some _=>[declared parent Roles.Button(observe_control availability(secondary "history/more" "更多结果"(Input.SubmitHistorySearch Input.NextSearchPage)))]|None=>[]end)%list
    |inl _=>[]end end)++if from_pager then feedback else [])%list].
Definition shared_page snapshot s work parent :=
 match find_work work snapshot with
 |None=>missing parent "This Work no longer exists"
 |Some work=>[browse_heading parent
   (page_region parent Composition.SharedTitle Composition.HeadingPosition [title parent "共享 UI"])
   [information parent "work-name" Information.Description (work_name work)];
   page_region parent Composition.SharedContent Composition.BodyPosition
    (AuditReading.shared_ui Input.Interactive (document_context snapshot s)
      (State.document_retention s) (State.interactive_state s))]end.
Definition page_contents snapshot s pending parent hide_details compact_graphs :=match pending with
|Some (message,received)=>creating_conversation_page parent message received
|None=>match State.location(State.navigation_state s)with
|Start|GraphConversation _ _=>creation_page snapshot s parent
|Conversation task=>conversation_page_with_details snapshot s(PrimaryTask task)parent hide_details
|Projects=>Collections.projects_page snapshot s parent
|ProjectHome id=>match find_project id snapshot with Some project=>Collections.project_page snapshot s parent project|None=>missing parent "This project no longer exists"end
|Board=>Collections.board_page snapshot s parent
|Graphs=>Collections.graphs_page snapshot s parent compact_graphs|HistorySearch=>history_page snapshot s parent
|SharedUI work task=>shared_page snapshot s work parent end end.
Definition page_kind_with snapshot s (pending:option Draft.text) :=match pending with
|Some _=>Composition.Conversation false false
|None=>match State.location(State.navigation_state s)with
|Start|GraphConversation _ _=>Composition.Creation true
|Conversation task=>match find_task task snapshot with
 |None=>Composition.Unavailable
 |Some value=>Composition.Conversation(task_has_composer s value)
   (match Read.pending_approvals(value_or[](Read.task_operations(task_id value)snapshot))with []=>false|_=>true end)end
|Projects=>Composition.ProjectCollection
|ProjectHome id=>match find_project id snapshot with Some _=>Composition.ProjectOverview|None=>Composition.Unavailable end
|Board=>Composition.TaskBoard|Graphs=>Composition.TaskGraphCollection
|HistorySearch=>Composition.HistorySearchCollection
|SharedUI work _=>match find_work work snapshot with Some _=>Composition.SharedInterface|None=>Composition.Unavailable end end end.
Definition page_kind snapshot s :=page_kind_with snapshot s (SessionNavigation.creating_conversation s).
Definition main_with_details snapshot s hide_details compact_graphs :=
 let pending:=SessionNavigation.creating_conversation_submission s in
 Node "/main" "main" "Main content"Roles.Main(PageBody(page_kind_with snapshot s (option_map fst pending)))
  (page_contents snapshot s pending "/main" hide_details compact_graphs).
