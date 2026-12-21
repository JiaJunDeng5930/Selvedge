From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers.
From Selvedge.Programming Require Import Schema.
From Selvedge.Features Require Domain BoardFacts Titles.
From Selvedge.Kernel Require Domain.
From Selvedge.Browser.Session Require Services Speech.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity Context SkillMention.
From Selvedge.Browser.Session Require Import Input.
From Selvedge.Interaction.Experience Require Model Activity Observation Read.
From Selvedge.Interaction.Submission Require Draft GraphAuthoring Initialize.
From Selvedge.Interaction.Submission Require Observation.
From Selvedge.Browser.Session Require State Observation Authoring ObjectActions.
From Selvedge.Interaction.Submission Require Fields Parameters.
From Selvedge.Browser.Scene Require Import Surface Model Construction Composer.
From Selvedge.Browser.Presentation Require Import ServiceControls Projection.
From Selvedge.Browser.Presentation Require Roles Information Settings WorkflowForms.
From Selvedge.Browser.Session Require Import EditorContext.
Import ListNotations.
Open Scope string_scope.
Module UX := Selvedge.Interaction.Experience.Model.
Module Session := Selvedge.Browser.Session.State.
Module Observe := Selvedge.Interaction.Experience.Observation.

Definition graph_creation_label := "创建对话转发".
Definition graph_edit_label := "编辑对话转发".
Definition server_workspace_label := "服务端".
Definition editor_title e := match e with
|NewTask _=>"New conversation"|Message _=>"Message"
|Identity.Project None=>"新建项目"|Identity.Project(Some _)=>"编辑项目"|Card None=>"新建卡片"|Card(Some _)=>"编辑卡片"
|CardForConversation _=>"添加到看板"
|Fork _=>ObjectActions.fork_label|Compact _=>"压缩上下文"
|WorkflowDefinition None _=>"创建工作流"|WorkflowDefinition (Some _) _=>"编辑工作流"|WorkflowStart _=>"启动工作流"
|TaskGraph None _=>graph_creation_label|TaskGraph(Some _) _=>graph_edit_label
|WorkName None=>"新建工作组"|WorkName(Some _) =>"重命名工作组"
|TitlePrompts ConversationTitles=>Settings.conversation_titles_label
|TitlePrompts BoardTitles=>"卡片提示词" end.
Definition editor_title_for draft e :=
 if Session.voice_support_draft draft then "申请语音入口" else editor_title e.
Definition submit_label snapshot draft e :=
 if Session.voice_support_draft draft then "提交申请" else
 match Draft.contents draft with
|Draft.MessageBody _ _ Fields.Steer=>
 if Observe.delivery_responding(Observe.delivery_task snapshot e)
 then Observe.delivery_label Fields.Steer else "发送"
|_=>match e with
|NewTask _=>"发送新对话"|Message _=>"发送"|Identity.Project None=>"创建项目"|Identity.Project(Some _)=>"保存"|Card None=>"创建卡片"
|CardForConversation _=>"添加卡片"
|WorkflowDefinition None _=>"创建工作流"|WorkflowDefinition (Some _) _=>"保存"|WorkflowStart _=>"启动工作流"
|TaskGraph None _=>graph_creation_label|TaskGraph(Some _) _=>"保存"|Fork _=>"创建分支"|Card(Some _)=>"保存"
|WorkName None=>"创建工作组"|WorkName(Some _)=>"保存"
|Compact _=>"压缩"|TitlePrompts _=>"保存"end end.
Definition draft_feedback d :=match Draft.draft_feedback d with
|Draft.Rejected _ diagnostic=>Some(Codec.diagnostic_message diagnostic)
|Draft.WorkspaceRejected _ reason=>Some reason|_=>None end.
Definition commit_role {e}(unit:UX.action_unit e)(feedback:option string) :=
 if UX.action_pending unit then Roles.PrimaryButton else
 match feedback with Some _=>Roles.DestructiveButton|None=>Roles.PrimaryButton end.
Definition visible_obstruction_code {e} (cause:option(UX.obstruction e)) :=
 match cause with Some value=>[UX.obstruction_code value]|None=>[]end.
Definition assessment_availability {e}(value:UX.assessment e)(visible:list string) :=
 match UX.assessment_outcome value with
 |UX.PreparationReady=>Available
 |UX.DirectoryObservationRequired _=>NeedsDirectoryObservation
 |UX.PreparationBlocked first rest=>
   let obstructions:=match visible with []=>first::rest
     |_=>filter(fun cause=>negb(existsb(String.eqb(UX.obstruction_code cause))visible))(first::rest)end in
   Unavailable (String.concat " · " (map UX.obstruction_message obstructions))
 end.
Definition unit_availability {e}(unit:UX.action_unit e)(assessment:UX.assessment e) visible:availability:=
 if UX.action_pending unit then Busy "" else assessment_availability assessment visible.
Definition field_control snapshot (s:Session.state) {e}(subject:UX.subject e) :=
 EditControl(Observe.entry snapshot s subject)(Observe.observe_subject snapshot s subject)
  None(Observe.choices snapshot s subject)
  (match UX.subject_declaration subject with Fields.MessageText=>Draft.message_selection(Session.current_draft s e)|_=>None end) Available(if Parameters.editable e(UX.subject_declaration subject)then Some(Input.assign_subject subject)else None)
  (match UX.subject_declaration subject with Fields.MessageText=>Some(Input.selection_input subject)|_=>None end)
  (match UX.subject_declaration subject with Fields.MessageText=>
    let skills:=Selvedge.Browser.Session.Authoring.skill_view snapshot s e in
    Some(Input.skill_key e(Selvedge.Browser.Session.Authoring.skill_mention skills)(Selvedge.Browser.Session.Authoring.skill_items skills))
   |_=>None end).
Definition workspace_observation value := match value with
|Fields.WorkspaceValue workspace=>Some(workspace,false)
|Fields.CommittedContextValue _ settings _=>Some(Domain.settings_workspace settings,true)
|Fields.ContextValue(Context.ProspectiveContext _ _ selected _ _ _) _=>match selected with
 |Context.InheritedWorkspace workspace=>Some(workspace,true)|Context.EnteredWorkspace workspace=>Some(workspace,false)end
|_=>None end.
Definition assignment_node {e} parent identity label (subject:UX.subject e) incoming :=
 match Input.assign_subject subject incoming with
 |Some input=>declared parent Roles.Button(secondary identity label input)
 |None=>read_only parent identity label "This value does not satisfy the field contract"end.
Definition workspace_directory_controls snapshot s parent e (workspace : Domain.workspace)
 (directories : list (node Input.input)) : list (node Input.input) :=
 let current:=Domain.workspace_environment workspace in
 let machines:=Selvedge.Interaction.Submission.Observation.shared_execution_environments snapshot in
 match machines,current with
 |[],None=>directories
 |_,_=>
    let machines:=match current with
     |Some id=>if existsb (String.eqb id) machines then machines else id::machines
     |None=>machines end in
    let options:=Fields.ChoiceValue "" server_workspace_label::map (fun id=>Fields.ChoiceValue id id) machines in
    let receive value:=id<-as_string value;;
      Some(Input.ChooseWorkspaceMachine e (if String.eqb id "" then None else Some id)) in
    Node(part parent "workspace-machine-picker")"workspace-machine-picker" "目录所在机器" Roles.Field
     (ConfigurationField false (value_or "" current) (Some options)
       (negb(Session.pending_editor e s)) receive)[]::
    match directories with
    |[]=>[]
    |_=>[region parent "selected-directories" "已选目录" Roles.Section
     (group_title (part parent "selected-directories") "已选目录"::directories)]
    end
 end.
Definition workspace_field snapshot (s:Session.state) {e} parent(subject:UX.subject e) :=
 match workspace_observation(Observe.observe_subject snapshot s subject)with
 |None=>region parent "unavailable" "Working directories" Roles.Section
  [information parent "label" Information.FieldLabel "Working directories";
   information parent "status" Information.Status "Workspace observations unavailable"]
 |Some(workspace,inherited)=>let collection:=UX.Collection workspace inherited in
  let roots:=Domain.workspace_roots workspace in
  Node parent "workspace-collection" "Working directories"Roles.Section(WorkspaceCollection e collection)
   (workspace_directory_controls snapshot s parent e workspace
    (map(fun path=>let key:=part parent path in
    Node key "workspace-member"path Roles.Section(WorkspaceMember e collection path)
     [read_only key "path" "Directory"path;
      information key "primary-state" Information.Status(if match Domain.workspace_primary workspace with Some primary=>String.eqb path primary|None=>false end then "Primary directory"else"");
      assignment_node key "remove" "Remove directory" subject(JArray(map JString(filter(fun root=>negb(String.eqb root path))roots)));
      match UX.admit_subject e "primary_root"with
       |Some primary=>assignment_node key "primary" "Use as primary"primary(JString path)
       |None=>read_only key "primary" "Primary directory"path end])roots) ++
    [declared parent Roles.Button(secondary "browse" "Add directory"
      (Input.ServiceInput(Services.OpenDirectory e(value_or ""(Domain.workspace_primary workspace))(part parent "browse")(Domain.workspace_environment workspace))))])%list end.
Definition field_node snapshot s e parent field :=
 match UX.admit_subject e(Parameters.name field)with
 |None=>None
 |Some subject=>let identity:=part parent(Parameters.name field)in
  Some(match Parameters.entry_for field with
   |Fields.DirectoryCollection=>workspace_field snapshot s identity subject
   |Fields.FileCollection=>ServiceControls.files e identity s "添加附件"
   |_=>Node identity(Parameters.name field)(Parameters.label field)Roles.Field(Edit e subject(field_control snapshot s subject))[]end)
 end.
Definition obstruction_nodes {e} parent(cause:UX.obstruction e):list(node Input.input):=
 let key:=part parent("repair/"++UX.obstruction_code cause)in
 ([Node key "property-repair"(UX.obstruction_message cause)Roles.Alert(ReadOnly(UX.obstruction_message cause))[]]++
 if String.eqb(UX.obstruction_code cause)"workspace_observation_failed"then
 [declared key Roles.Button(secondary "retry" "Retry"(Input.RetryWorkspace e(part key "retry")))]else[])%list.
Definition graph_handoff body :=
 match body with
 |Draft.TaskGraphBody _ _ parsed _=>bind parsed GraphAuthoring.observe_handoff
 |_=>None end.
Definition visible_field_obstruction {e} (outcome:UX.assessment_result e) :=
 cause<-Observe.attention_obstruction outcome;;
 match UX.obstruction_target cause with
 |UX.RepairField subject=>Some(subject,cause)
 |UX.RepairEditor=>None end.
Definition commit_reason {e} parent (assessment:UX.assessment e) (inline_fields:list Fields.field) : list(node Input.input) :=
 match visible_field_obstruction(UX.assessment_outcome assessment)with
 |Some(subject,cause)=>
   (* A project directory entry already displays its own instruction. Ordinary
      editor footers retain the reason when the browser scrolls its field away. *)
   let field:=UX.subject_declaration subject in
   if String.eqb(UX.obstruction_code cause)Observe.unadded_project_directory_code ||
      existsb (fun candidate=>if Parameters.field_eq_dec candidate field then true else false) inline_fields then []
   else let role:=match field with Fields.CreateWorktree=>Information.Status|_=>Information.Description end in
   [information parent "editor-commit-reason" role (UX.obstruction_message cause)]
 |None=>[]end.
Definition draft_placeholder_obstructions {e} draft (assessment:UX.assessment e) : list string :=
 let placeholder:=match Draft.contents draft with
 |Draft.ProjectBody _ "" _ _=>Some Parameters.project_name_prompt
 |Draft.CardBody _ _ card false _ _=>
   if String.eqb (Selvedge.Features.Domain.draft_title card) "" then Some(Parameters.card_title_prompt++"。") else None
 |_=>None end in
 match placeholder with
 |Some text=>map (@UX.obstruction_code e)
   (filter (fun cause=>String.eqb (UX.obstruction_message cause) text)
     (Observe.assessment_obstructions (UX.assessment_outcome assessment)))
 |None=>[]end.
Definition commit_status {e} parent (unit:UX.action_unit e) : list(node Input.input) :=
 if UX.action_pending unit then
   [information parent "editor-commit-status" Information.Status "正在提交…"]
 else [].
Definition field_nodes snapshot (s:Session.state) e parent fields :=
 let obstruction:=visible_field_obstruction(UX.assessment_outcome(Observe.observe_assessment snapshot s e))in
 fold_right(fun field rest=>match field_node snapshot s e parent field with
 |Some node=>node::((match obstruction with
  |Some(subject,cause)=>if Parameters.field_eq_dec(UX.subject_declaration subject)field
     then obstruction_nodes parent cause else[]
  |None=>[]end)++rest)%list
 |None=>rest end)[]fields.
Definition property_button (snapshot:json) (s:Session.state) e parent (property:UX.property e) :=
 let identity:="composer/"++match UX.property_kind_of property with
 |UX.ProjectProperty=>"project"|UX.WorkspaceProperty=>"workspace"|UX.PermissionsProperty=>"permissions"
 |UX.ModelProperty=>"model"|UX.DeliveryProperty=>"delivery"end in
 Composer.supporting_control parent(Observe.property_support(Observe.action_unit_for s e)property)property
  (secondary identity(UX.property_label property)(Input.OpenActivity e(Activity.PropertyActivity(UX.property_kind_of property))(part parent identity))).
Definition property_controls snapshot (s:Session.state) e parent properties :=
 flat_map(fun property=>property_button snapshot s e parent property::
  match Observe.property_obstruction property(UX.assessment_outcome(Observe.observe_assessment snapshot s e))with
  |Some cause=>let run_environment:=match UX.obstruction_target cause with
     |UX.RepairField subject=>match UX.subject_declaration subject with Fields.TaskEnvironment=>true|_=>false end
     |UX.RepairEditor=>false end in
   if run_environment || String.eqb(UX.obstruction_code cause)"model_not_found" then []
   else obstruction_nodes parent cause
  |None=>[]end)
 (filter(fun property=>Observe.support_visible(Observe.property_support(Observe.action_unit_for s e)property))properties).
Definition composer_tools snapshot (s:Session.state) e parent :=
 let selected property:=match UX.property_kind_of property with
 |UX.ModelProperty|UX.PermissionsProperty|UX.DeliveryProperty=>true|_=>false end in
 property_controls snapshot s e parent(filter selected(Observe.observe_properties snapshot s e)).
Definition workspace_machine workspace := value_or server_workspace_label (Domain.workspace_environment workspace).
Definition creation_workspace snapshot (s:Session.state) e parent (property:UX.property e) :=
 let draft:=Session.current_draft s e in
 let key:="composer/workspace" in
 let caption:=if Selvedge.Browser.Session.Observation.cloud_workspace_requested draft then "腾讯云 CVM"
   else match Selvedge.Browser.Session.Observation.workspace_for_edit snapshot draft with
   |inr workspace=>workspace_machine workspace
   |inl _=>"Workspace" end in
 let subject:=UX.property_subject property in
 let display:=UX.Property UX.WorkspaceProperty subject (UX.property_members property)
   (UX.PresentInformation (UX.SummaryValue subject (UX.TextValue caption)) None) (UX.property_help property) in
 Composer.supporting_control parent (Observe.property_support(Observe.action_unit_for s e)display) display
   (secondary key "Workspace" (Input.OpenActivity e run_environment_request (part parent key))).
Definition creation_worktree snapshot (s:Session.state) e parent :=
 let draft:=Session.current_draft s e in
 let checked:=Selvedge.Browser.Session.Observation.worktree_selected draft in
 let availability:=if Selvedge.Browser.Session.Observation.cloud_workspace_requested draft then
     Unavailable "云机器启动时检出项目。"
   else if checked then Available else
   match Selvedge.Interaction.Submission.Observation.workspace_git_problem snapshot
     (Services.workspace_git(Session.service_state s))draft with
   |None=>Available|Some problem=>Unavailable(Observe.run_environment_git_message problem)end in
 subject<-UX.admit_subject e(Parameters.name Fields.TaskEnvironment);;
 action<-Input.assign_subject subject (JString(if checked then "current" else "local"));;
 let key:=part parent "worktree" in
 let label:="临时工作树" in
 Some(Node key "creation-worktree" label Roles.Button
   (Choice ToggleChoice checked "" (Control "worktree" label Secondary action availability))[]).
Definition creation_context snapshot (s:Session.state) e parent :=
 let controls:=flat_map(fun property=>match UX.property_kind_of property with
   |UX.ProjectProperty=>[property_button snapshot s e parent property]
   |UX.WorkspaceProperty=>[creation_workspace snapshot s e parent property]
   |_=>[]end)(Observe.observe_properties snapshot s e)in
 let draft:=Session.current_draft s e in
 let environment_source:=match Selvedge.Interaction.Submission.Observation.draft_preview snapshot draft with
  |Context.ProspectiveContext (Context.ProjectDefaults _) _ (Context.InheritedWorkspace workspace) _ _ _=>
    if Selvedge.Browser.Session.Observation.cloud_workspace_requested draft then [] else
    [information parent "project-workspace-source" Information.Description
      ("沿用项目的工作目录 · "++workspace_machine workspace++
        (if Selvedge.Browser.Session.Observation.worktree_selected draft
         then " · 新建临时工作树" else " · 使用当前目录"))]
  |_=>[]end in
 region parent "composer/context" "任务工作环境" Roles.Toolbar
   (controls++(match creation_worktree snapshot s e parent with Some toggle=>[toggle]|None=>[]end)++environment_source)%list.
Definition assessment_nodes {e} parent (assessment:UX.assessment e):node Input.input :=
 Node(part parent "assessment")"assessment" ""Roles.Content(ActionExplanation e assessment)
  (match Observe.action_obstruction(UX.assessment_outcome assessment)with
  |Some cause=>[read_only parent "reason" ""(UX.obstruction_message cause)]|None=>[]end).
Definition skill_option_key parent index:=part parent("skill/"++show_natural(N.of_nat index)).
Definition skill_nodes snapshot s e parent :=
 let view:=Selvedge.Browser.Session.Authoring.skill_view snapshot s e in
 let mention:=Selvedge.Browser.Session.Authoring.skill_mention view in
 match mention with SkillMention.Suggesting _ _=>
 let items:=Selvedge.Browser.Session.Authoring.skill_items view in
 let matches:=SkillMention.mention_candidates items mention in
 let highlighted:=SkillMention.highlighted_choice items mention in
 let indexed:=combine (seq 0 (List.length matches)) matches in
 let active:=option_map (fun item=>skill_option_key parent (fst item)) highlighted in
 let entries:=map(fun item=>let '(index,skill):=item in let key:=skill_option_key parent index in
  let selected:=match active with Some current=>String.eqb key current|None=>false end in
  Node key "skill-option"(SkillMention.skill_name skill)
   (if selected then Roles.SelectedButton else Roles.Button)
   (SkillSuggestion selected(secondary "select"(SkillMention.skill_name skill)(Input.SkillSelected e(SkillMention.skill_path skill))))
   [information key "name" Information.OptionLabel(SkillMention.skill_name skill);
    information key "description" Information.Description(SkillMention.skill_description skill);
    information key "path" Information.FieldValue(SkillMention.skill_path skill)])indexed in
 let empty:=match entries with _::_=>[]|[]=>
  [information parent "skills-status" Information.Status
   (match Selvedge.Browser.Session.Authoring.skill_error view with
    |Some reason=>"Could not load skills: "++reason
    |None=>if Selvedge.Browser.Session.Authoring.skill_loading view||Selvedge.Browser.Session.Authoring.skill_unrequested view then "正在读取技能…"else"没有匹配的技能"end)]end in
 [Node(part parent "skill-completion")"skill-completion" "Skills"Roles.Menu
   (SkillSuggestions(part parent "message")true active)(List.app entries empty)]
 |_=>[Node(part parent "skill-completion")"skill-completion" "Skills"Roles.Menu
   (SkillSuggestions(part parent "message")false None)[]]end.
Definition message_submission_status (received:bool) :=
 if received then "消息已提交，正在同步…" else "正在提交消息…".
Definition composer_view snapshot (s:Session.state) e parent :=
 match UX.admit_subject e "message"with
 |None=>None
 |Some subject=>let assessment:=Observe.observe_assessment snapshot s e in
 let unit:=Observe.action_unit_for s e in
 let feedback:=draft_feedback(Session.current_draft s e)in
 let message_label:=match e with NewTask _=>"Task"|_=>"Message"end in
 let submitting:=UX.action_pending unit in
 let status:=message_submission_status (Selvedge.Browser.Session.Authoring.received_draft_submission e s) in
 let speech:=Session.speech_state s in
 let availability:=match unit_availability unit assessment
   (visible_obstruction_code (Observe.action_obstruction (UX.assessment_outcome assessment))) with
 |Busy reason=>Busy reason
 |normal=>match Speech.submission_obstruction e speech with
   |Some _=>Unavailable ""|None=>normal end end in
 let label:=if submitting then status else submit_label snapshot(Session.current_draft s e)e in
 let commit:=Control "submit" label Primary(Input.Submit e(part parent "submit"))availability in
 let '(failed, files):=partition (fun item=>match node_role item with Roles.Alert=>true|_=>false end)
   (ServiceControls.file_items e parent s) in
 let guidance:=match Observe.action_obstruction (UX.assessment_outcome assessment) with
   |Some cause=>if String.eqb (UX.obstruction_message cause) Observe.attachment_transfer_message then []
                else [assessment_nodes parent assessment]
   |None=>[assessment_nodes parent assessment]end in
 let attachments:=match List.app failed files with
  |[]=>[]|items=>[region parent "attachments" "Attachments" Roles.Section items]end in
 let tools:=composer_tools snapshot s e parent in
 let start:=if Speech.free speech then ServiceControls.voice_start s e speech else None in
 Some(Composer.composer parent message_label(commit_role unit feedback)unit subject(field_control snapshot s subject)
  (attachments++guidance++skill_nodes snapshot s e parent++
   (match Speech.connections speech, ServiceControls.editor_notice speech with
    |[],_|_,""=>[]
    |_,notice=>
      [region parent "speech-notice" "语音提示" Roles.Alert
        [information parent "speech-message" Information.Status notice]] end))%list
  (ServiceControls.file_picker e parent s "添加附件" ::
   ((if ServiceControls.voice_in_timeline e speech then [] else
     ServiceControls.speech_controls s e (Draft.revision (Session.current_draft s e)) parent speech start ::
       ServiceControls.voice_shortcut parent start)++
    ServiceControls.active_speech_controls e parent speech))%list
  tools assessment commit feedback)end.

(** Product sections reference the shared parameter declaration; they do not
    repeat field types, codecs, validation or assignments. *)
Definition execution_section :=("Execution context",Parameters.context_fields).
Definition model_section :=("模型",Parameters.model_fields).
Definition editor_sections e :=match e with
|NewTask _=>[("Message",[Fields.MessageText]);model_section;execution_section;("Workspace",[Fields.TaskEnvironment])]
|Message _=>[("Message",[Fields.MessageText;Fields.DeliveryIntent]);model_section;
 ("Permissions",[Fields.SandboxMode;Fields.NetworkAccess;Fields.ApprovalPolicy;Fields.ApprovalReviewer])]
|Card id=>([("Work",[Fields.CardTitle;Fields.CardDescription]);
 ("Organization",[Fields.CardStage;Fields.CardPriority;Fields.CardOwner;Fields.CardProject;Fields.CardLabels]);
 ("Attachments",[Fields.CardAttachments])]++match id with
 |None=>[("Creation options",[Fields.ContinueCapture;Fields.AssistedCapture;Fields.AssistanceProfile])]|Some _=>[]end)%list
|Fork _=>[("Fork",[Fields.ForkCount;Fields.ForkMessages]);execution_section]
|TaskGraph _ _|WorkflowDefinition _ _=>[("Task graph",[Fields.TaskGraphDeclaration])]
|Compact _|WorkflowStart _=>[]
|Identity.Project _|CardForConversation _|WorkName _|TitlePrompts _=>[]end.
Definition field_section snapshot s e parent name fields:=
 Node(part parent name)name name Roles.Section(ObjectGroup(UX.group_owner e fields))
  (group_title(part parent name)name::field_nodes snapshot s e parent fields).
Definition editor_options {A} parent key label (children:list(node A)) :=
 Node(part parent key)key label Roles.Section (EditorOptions false) children.
Definition card_editor snapshot s e parent (target:Identity.card_subject) :=
 let linked task:=read_only parent "linked-conversation" "关联对话"
   (value_or ("对话 #"++show_natural task)(option_map task_title(find_task task snapshot))) in
 let source:=match target with
 |Identity.BoardCard id=>match bind (bind id (fun card=>Read.find_card card snapshot)) Read.card_task with
   |Some task=>[linked task]
   |None=>[]end
 |Identity.ConversationCard task=>
  List.app [linked task] (
  match Read.card_link_stage task snapshot with
  |Some stage=>List.app [read_only parent "destination-stage" "预计进入"(Selvedge.Features.Domain.stage_label stage)]
   (match stage with
   |Selvedge.Features.Domain.InReview=>[information parent "destination-reason" Information.Description "对话当前未运行。"]
   |_=>[]end)
  |None=>[] end) end in
 let stage:=match target with Identity.BoardCard _=>[Fields.CardStage]|_=>[]end in
 let pair key fields:=Node(part parent key)"card-option-pair" "" Roles.Content Region
   (field_nodes snapshot s e parent fields)in
 let destination:=match target with
  |Identity.BoardCard None=>[pair "destination" [Fields.CardStage;Fields.CardProject]]
  |_=>[] end in
 let details:=List.app
   (match target with
    |Identity.BoardCard None=>[pair "classification" [Fields.CardPriority];pair "ownership" [Fields.CardOwner]]
    |_=>[pair "classification" (List.app stage [Fields.CardPriority]);pair "ownership" [Fields.CardOwner;Fields.CardProject]]
    end)
   (field_nodes snapshot s e parent [Fields.CardLabels]) in
 let assistance:=match target with
  |Identity.BoardCard None=>match Draft.contents(Session.current_draft s e)with
      |Draft.CardBody _ _ _ true _ _=>[Fields.AssistedCapture;Fields.AssistanceProfile]
      |_=>[Fields.AssistedCapture] end
  |_=>[]end in
 let content:=Node(part parent "card-content")"card-content" "" Roles.Content Region
   (field_nodes snapshot s e parent [Fields.CardDescription;Fields.CardAttachments]) in
 (source++field_nodes snapshot s e parent [Fields.CardTitle]++destination++[content]++
 field_nodes snapshot s e parent assistance++
 [editor_options parent "card-options" "更多卡片选项" details])%list.
Definition fork_editor snapshot s e parent task :=
 let source:=value_or ("对话 #"++show_natural task)(option_map task_title(find_task task snapshot)) in
 [read_only parent "fork-source" "来源对话" source;
  information parent "fork-history" Information.Description "分支会继承这条对话当前的历史。";
  editor_options parent "fork-options" "分支选项"
   [field_section snapshot s e parent "分支" [Fields.ForkCount;Fields.ForkMessages];
    field_section snapshot s e parent "运行设置" Parameters.context_fields]].
Definition handoff_choices (available:list task) :=
 map(fun task=>
  let id:=task_id task in
  let title:=task_title task in
  let duplicated:=existsb(fun other=>negb(N.eqb id(task_id other))&&
   String.eqb title(task_title other))available in
  let value:=show_natural id in
  Fields.ChoiceValue value (if duplicated then title++" · #"++value else title))available.
Definition graph_input parent key label text options (receive:json->option Input.input) :=
 Node(part parent key)key label Roles.Field(ConfigurationField false text options true receive)[].
Definition graph_endpoint parent key label (available:list Fields.choice_value) selected other receive :=
 let excluded:=value_or ""(option_map show_natural other) in
 let choices:=Fields.ChoiceValue "" "选择对话"::
   filter(fun choice=>negb(String.eqb excluded(Fields.choice_value_of choice)))available in
 graph_input parent key label (value_or ""(option_map show_natural selected))(Some choices)
   (fun value=>text<-as_string value;;
    if String.eqb text "" then receive None else
    id<-parse_natural text;;
    if existsb(fun choice=>String.eqb text(Fields.choice_value_of choice))choices
    then receive(Some id)else None).
Definition handoff_fields snapshot e parent work (handoff:GraphAuthoring.handoff) :=
 let name:=GraphAuthoring.handoff_name handoff in
 let source:=GraphAuthoring.handoff_source handoff in
 let target:=GraphAuthoring.handoff_target handoff in
 match UX.admit_subject e (Parameters.name Fields.TaskGraphDeclaration) with
 |None=>[]
 |Some subject=>
  let assign name source target:=Input.assign_subject subject(JString(GraphAuthoring.render_declaration
    (GraphAuthoring.handoff_declaration(GraphAuthoring.Handoff name source target)))) in
  graph_input parent "handoff-name" GraphAuthoring.handoff_name_label name None
    (fun value=>name<-as_string value;;assign name source target)::
  match Observe.handoff_conversations snapshot work with
  |Some(inr available)=>
    let choices:=handoff_choices available in
    [region parent "handoff-route" "转发方向" Roles.Section
      [graph_endpoint parent "handoff-source" GraphAuthoring.source_endpoint_label choices source target (fun id=>assign name id target);
       Node(part parent "handoff-direction")"handoff-direction" "" Roles.Content(Fact "新回复 →")[];
       graph_endpoint parent "handoff-target" GraphAuthoring.target_endpoint_label choices target source (fun id=>assign name source id)]]
  |Some(inl shortage)=>
    information parent "handoff-needs-conversations" Information.Description shortage::
    match e with
    |TaskGraph None _=>[declared parent Roles.Button(secondary "handoff-new-conversation" "新建对话" Input.BeginGraphConversation)]
    |_=>[]end
  |None=>[information parent "handoff-conversations-unavailable" Information.Description Observe.handoff_conversations_loading]
  end
 end.
Definition graph_editor snapshot s e parent (graph:option N) work :=
 let declaration:=field_nodes snapshot s e parent [Fields.TaskGraphDeclaration] in
 (* Select the editor from the saved graph so changing JSON cannot replace the
    active textarea. An existing graph always keeps its own Work scope. *)
 let picker_scope:=match graph with
  |None=>Some work
  |Some id=>match bind (Initialize.materialize_body snapshot None e) graph_handoff with
    |Some _=>option_map graph_work (find_graph id snapshot)
    |None=>None end
  end in
 match picker_scope with
 |None=>declaration
 |Some scope=>
   let body:=Draft.contents(Session.current_draft s e) in
   let quick:=match graph_handoff body with
    |Some handoff=>handoff_fields snapshot e parent scope handoff
    |None=>match body with
      |Draft.TaskGraphBody _ _ (Some _) _=>
        [information parent "handoff-custom" Information.Description "自定义转发规则在 JSON 定义中编辑。"]
      |_=>[]end
    end in
   (quick++[editor_options parent "graph-options" "高级配置" declaration])%list
 end.
Definition title_prompt_reset snapshot s scope parent : list (node Input.input) :=
 let owner := TitlePrompts scope in
 let default := Titles.instruction_text (match scope with
  |ConversationTitles=>Titles.default_instructions|BoardTitles=>Titles.default_board_instructions end) in
 match UX.admit_subject owner (Parameters.name (Parameters.title_prompt_field scope)) with
 |Some subject=>match Observe.observe_subject snapshot s subject, Input.assign_subject subject (JString default) with
  |Fields.TextValue value, Some input=>if String.eqb value default then [] else
   let label := match scope with
    |ConversationTitles=>"恢复默认" ++ Parameters.label (Parameters.title_prompt_field scope)
    |BoardTitles=>"恢复默认卡片提示词" end in
   [declared parent Roles.Button(Control "title-prompts/reset" label Secondary input
     (if UX.action_pending (Observe.action_unit_for s owner) then Unavailable "请等待当前操作完成" else Available))]
  |_,_=>[] end
 |None=>[] end.
Definition title_prompt_fields snapshot s scope parent :=
 let owner := TitlePrompts scope in
 let prompt := part parent "title-prompt" in
 (match scope with
  |ConversationTitles=>field_nodes snapshot s owner parent [Fields.AgentTitleProfile]
  |BoardTitles=>[] end ++
  [region parent "title-prompt" "" Roles.Section
    (field_nodes snapshot s owner prompt [Parameters.title_prompt_field scope] ++
     title_prompt_reset snapshot s scope prompt)])%list.
Definition section_nodes snapshot s e parent :=
 match e with
 |Card id=>card_editor snapshot s e parent (Identity.BoardCard id)
 |CardForConversation task=>card_editor snapshot s e parent (Identity.ConversationCard task)
 |Fork task=>fork_editor snapshot s e parent task
 |WorkflowStart id=>WorkflowForms.start snapshot s parent e id
 |TaskGraph graph work=>graph_editor snapshot s e parent graph work
 |Compact _=>field_nodes snapshot s e parent [Fields.CompactionSummary]
 |WorkName _=>field_nodes snapshot s e parent [Fields.WorkName]
 |TitlePrompts scope=>title_prompt_fields snapshot s scope parent
 |_=>map(fun '(name,fields)=>field_section snapshot s e parent name fields)(editor_sections e)
 end.
Definition title_prompt_help e parent : list (node Input.input) := match e with
|TitlePrompts ConversationTitles=>
 [information parent "title-prompts/help" Information.Description
   "对话标题根据首条消息生成。标题最多 36 个字符，更改只影响之后的生成。"]
|TitlePrompts BoardTitles=>
 [information parent "title-prompts/help" Information.Description
   "新建时勾选模型整理，会生成标题和描述。重新生成标题时保留描述。"]
|_=>[]end.
Definition reconnect_notice (s:Session.state) parent name : list (node Input.input) :=
 match Services.connection_failure (Services.connection (Session.service_state s)) with
 |None=>[]
 |Some _=>
   let key:=part parent name in
   [region parent name "服务连接" Roles.Section
     [information key "connection-status" Information.Status Settings.connection_failure_message;
      declared key Roles.Button (secondary "connect" Settings.reconnect_label (Input.ServiceInput Services.Connect))]]
 end.

Definition continuing_card_notice snapshot s draft occurrence parent : list (node Input.input) :=
 match Draft.contents draft,Projection.current_board_save snapshot s with
 |Draft.CardBody (Identity.BoardCard None) _ _ _ _ true,Some(receipt,card)=>
   if Session.saved_card_created receipt &&
      value_or false (option_map (N.eqb occurrence) (Session.board_save_editor receipt)) then
     [information parent "card-capture-receipt" Information.Status
       ("已创建「"++Read.card_title card++"」，位于「"++
        Selvedge.Features.Domain.stage_label(Read.card_stage card)++"」列。")]
   else []
 |_,_=>[]
 end.
Definition editor_view snapshot (s:Session.state) (e:Identity.editor) occurrence (parent:string) : list (node Input.input) :=
 let draft:=Session.current_draft s e in
 let assessment : UX.assessment e :=match e with
 |WorkflowStart _=>
   let outcome:=match Observe.draft_requirements snapshot s e with
   |cause::rest=>UX.PreparationBlocked cause rest
   |[]=>UX.PreparationReady end in
   UX.Assessment (UX.ActionIdentity (Draft.revision draft))
    (if Services.connected (Session.service_state s) then outcome
     else Observe.restrict_outcome "正在重新连接服务…" outcome)
 |_=>Observe.observe_assessment snapshot s e end in
 let unit : UX.action_unit e :=Observe.action_unit_for s e in
 let busy:=UX.action_pending unit in
 let progress:=match e with
 |WorkflowStart _=>match find (Authoring.pending_for_editor e) (Session.awaiting(Session.authoring_state s)) with
   |Some entry=>match Session.outcome_unknown entry with
      |Some _=>"启动结果待确认。可在运行记录中查看。"
      |None=>if Session.request_received entry then "服务已收到请求，正在等待启动确认…" else "正在等待启动回执…" end
   |None=>"正在提交…" end
 |_=>"正在提交…" end in
 let visible_cause : option (UX.obstruction e) :=match e with
  |WorkflowStart _=>hd_error(Observe.assessment_obstructions (UX.assessment_outcome assessment))
  |_=>Observe.attention_obstruction (UX.assessment_outcome assessment)end in
 let availability:=unit_availability unit assessment
   (visible_obstruction_code visible_cause++draft_placeholder_obstructions draft assessment)%list in
 let status : list (node Input.input) :=match e with
 |WorkflowStart workflow=>if busy then
   ([information parent "editor-commit-status" Information.Status progress] ++
   (match find (Authoring.pending_for_editor e) (Session.awaiting(Session.authoring_state s)) with
   |Some entry=>match Session.outcome_unknown entry with
      |Some _=>[declared parent Roles.Button(secondary "check-workflow-run" "查看运行记录"
        (Input.OpenInformation (Session.WorkflowHistory workflow) (part parent "check-workflow-run")))]
      |None=>[] end
   |None=>[] end))%list
   else []
 |Card (Some _)=>match Session.pending_card_save e s with
   |Some entry=>[information parent "editor-commit-status" Information.Status
     (match Session.outcome_unknown entry with
      |Some _=>"保存结果待确认。可关闭编辑器后在看板查看。"
      |None=>"正在保存卡片…" end)]
   |None=>[] end
 |_=>commit_status parent unit end in
 let submit:=Control "submit"(submit_label snapshot draft e)Primary(Input.Submit e(part parent "submit"))
  availability in
 let support := Session.voice_support_draft draft in
 let '(fields, creation_notice) :=
    if support then (field_nodes snapshot s e parent [Fields.CardTitle;Fields.CardDescription], [])
    else match e with
    |WorkflowDefinition id work=>
      let '(fields, notice) := WorkflowForms.definition snapshot s parent e id work in
      let key := "workflow-options" in
      let repair := WorkflowForms.definition_needs_repair draft in
      ((fields ++ [Node (part parent key) key (if repair then "修正 JSON 定义" else "高级选项")
        Roles.Section (EditorOptions repair) (field_nodes snapshot s e parent [Fields.TaskGraphDeclaration])])%list, notice)
    |_=> (section_nodes snapshot s e parent, [])
    end in
 let reason : list (node Input.input) :=match e,Draft.draft_feedback draft with
 |WorkflowStart _,_|_,Draft.DuplicateWorkflowNodeName _ _=>[]
 |_,_=>commit_reason parent assessment
    (match e with WorkflowDefinition _ _=>
      match visible_cause with
      |Some cause=>if String.eqb (UX.obstruction_code cause) Observe.workflow_node_model_required_code
                  then [Fields.TaskGraphDeclaration] else []
      |None=>[]end
    |_=>[]end) end in
 let consequence : list (node Input.input) :=if UX.action_pending unit || support then [] else match e with
 |Card card=>match Observe.card_save_consequence snapshot s card draft with
  |Some BoardFacts.SaveLinked|None=>[]
  |Some value=>[information parent "card-save-consequence" Information.Description
   (match value with
    |BoardFacts.SaveManual=>"只保存卡片。对话需要手动启动。"
    |BoardFacts.SaveNeedsStage=>"只保存卡片。移到「待办」可自动排队。"
    |BoardFacts.SaveStarts=>"保存后会尝试启动对话。"
    |BoardFacts.SaveQueues=>"保存后自动排队，轮到这张卡片时尝试启动对话。"
    |BoardFacts.SaveWaitsForModel=>"保存后进入队列，等模型空闲再尝试启动对话。"
    |BoardFacts.SaveDrafts=>"保存后先生成卡片内容，暂不启动对话。"
    |BoardFacts.SaveDraftsThenQueues=>"保存后先生成卡片内容，成功后自动排队。"
    |BoardFacts.SaveLinked=>""end)] end
 |_=>[]end in
 let assessment_feedback : list (node Input.input) :=match e with
 |WorkflowStart _=>
   match busy,visible_cause with
   |false,Some cause=>if String.eqb (UX.obstruction_code cause) Observe.empty_message_code then [] else
     [information parent "workflow-start-feedback" Information.Description (UX.obstruction_message cause)]
   |_,_=>[] end
 |_=>[assessment_nodes parent assessment] end in
 let feedback:=match e,Draft.draft_feedback draft with
 |WorkflowStart _,Draft.Rejected _ diagnostic=>
   if busy then None else Some(value_or (Codec.diagnostic_message diagnostic) (string_field "message" diagnostic))
 |_,_=>draft_feedback draft end in
 let guidance := if support then
   [information parent "voice-support-guidance" Information.Description
     "提交后申请会进入待处理。请记下申请编号，之后在卡片看板查阅维护者回复。"]
   else continuing_card_notice snapshot s draft occurrence parent in
 let body : list (node Input.input) := (reconnect_notice s parent "editor-reconnect" ++ title_prompt_help e parent ++ guidance ++
   fields ++
   assessment_feedback ++
   Composer.action_feedback parent unit feedback)%list in
 let context : list (node Input.input) := match e with
   |TitlePrompts ConversationTitles=>[Settings.editor_context parent Services.SettingsGeneral]
   |_=>[]end in
 let capture : list (node Input.input) :=if support then [] else match e with
   |Card None=>field_nodes snapshot s e parent [Fields.ContinueCapture]
   |_=>[]end in
 let caption := editor_title_for draft e in
 [dialog_header parent (context ++ [title parent caption]);
  Node parent "editor" caption Roles.Section(ActionUnit e unit)
   (dialog_body parent body::
    [dialog_actions parent
      (creation_notice ++ reason ++ status ++
       consequence ++ capture ++ [declared parent Roles.Button(Control "cancel"
        (match e with WorkflowStart _=>if busy then "关闭" else "取消"
         |Card _|CardForConversation _|TaskGraph _ _|WorkflowDefinition _ _|Fork _|Compact _|WorkName _|TitlePrompts _=>"取消"|_=>"Cancel"end) Secondary Input.ClosePanel
         (if Session.card_save_in_progress e s then Unavailable "请等待卡片保存完成。" else Available))] ++
       [Node(part parent "submit")"submit"(control_label submit)
         (commit_role unit(draft_feedback draft))(ActionCommit e assessment submit)[]])%list])].
