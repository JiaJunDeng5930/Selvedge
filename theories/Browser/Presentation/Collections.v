From Selvedge.Kernel Require Commands.
From Stdlib Require Import String List Bool NArith ZArith.
From Selvedge.Foundation Require Import Json Numbers TextJson.
From Selvedge.Programming Require Graphics.
From Selvedge.Kernel Require Domain.
From Selvedge.Features Require Domain BoardFilter.
From Selvedge.Interaction Require CardDecisions ModelSelection.
From Selvedge.Interaction.Experience Require ContextObservation.
From Selvedge.Interaction Require World.
From Selvedge.Interaction.Experience Require Read.
From Selvedge.Interaction.Submission Require Fields GraphAuthoring.
From Selvedge.Interaction.Interactive Require Presentation.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity.
From Selvedge.Browser.Session Require Import Input ObjectActions.
From Selvedge.Browser.Session Require State Authoring Services.
From Selvedge.Browser.Scene Require Import Surface Model Construction.
From Selvedge.Browser.Presentation Require Import Projection Navigation.
From Selvedge.Browser.Presentation Require Editors Roles Information Composition TaskGraphCanvas WorkspaceDetails.
Import ListNotations.
Open Scope string_scope.
Module BoardDomain := Selvedge.Features.Domain.
Definition more parent subject :=declared parent Roles.Button
 (secondary "more" (ObjectActions.menu_label subject)(Input.OpenObjectActions subject(part parent "more"))).
Definition browse_heading {A} parent leading (trailing : list (node A)) :=
 region parent "workspace-browse-heading" "" Roles.Section (leading :: trailing).
Definition projects_page snapshot s parent :=
 let project_list:=projects snapshot in
 let create:=declared parent Roles.PrimaryButton(primary "project/new" "新建项目"(Input.OpenEditor(Identity.Project None)(part parent "project/new")))in
 [browse_heading parent
   (page_region parent Composition.CollectionTitle Composition.HeadingPosition
     [title parent "项目";
      information parent "project-purpose" Information.Description "项目归类对话，并提供默认工作目录和指引。"])
   (match project_list with Some []=>[]|_=>[page_region parent Composition.CollectionActions Composition.HeadingPosition [create]]end);
  page_region parent Composition.ProjectEntries Composition.BodyPosition
   (match project_list,tasks snapshot with
   |Some [],_=>[region parent "project/empty" "" Roles.Section
      [information parent "project/empty-description" Information.Description "还没有项目。";create]]
   |Some values,Some tasks=>
     let current:=current_tasks tasks in
     let hint:=Navigation.task_identity_hint (Navigation.title_counts current) in
     let members:=tasks_by_project current in
     let entries parent:=map (Navigation.project_entry (selected_project snapshot s) s
       (State.location(State.navigation_state s)) parent members hint) in
     let '(archived,active):=partition project_archived values in
     ((match active with
       |[]=>[information parent "project/no-active" Information.Description "没有进行中的项目。"]
       |_=>entries parent active end) ++
      (match archived with
       |[]=>[]
       |_=>let key:=part parent "project/archive-list" in
         [Node key "project/archive-list" "已归档项目" Roles.Content ContentDisclosure
           (entries key archived)] end))%list
   |_,_=>[information parent "unavailable" Information.Description "项目列表不可用。"]end)].
Definition project_conversations s parent (values:list Read.task) :=
 map (task_entry_tree_with Input.OpenCollectionConversation
  (State.location(State.navigation_state s))(State.collapsed_tasks s)parent)(List.rev(forest values)).
Definition project_page snapshot s parent project :=
 let id:=project_id project in
 let workspace:=project_workspace project in
 ([browse_heading parent
   (page_region parent Composition.ProjectTitle Composition.HeadingPosition [title parent(project_name project)])
   [page_region parent Composition.ProjectActions Composition.HeadingPosition
     ((if project_archived project then []
       else [declared parent Roles.Button(secondary "new-task" "在项目中开始对话"(Input.BeginTask(Some id)))]) ++
      [more parent (ProjectActions id)])%list]] ++
 (if project_archived project
  then [information parent "project/archive-status" Information.Status "此项目已归档。"] else []) ++
 [page_region parent Composition.DefaultWorkspace Composition.BodyPosition
   [region parent "workspace-roots" "默认工作目录" Roles.Content
     (information parent "workspace-roots-label" Information.FieldLabel "默认工作目录"::
      WorkspaceDetails.workspace_directory_details parent "工作目录" workspace)];
  page_region parent Composition.ProjectGuidance Composition.BodyPosition
   (match project_instructions project with
    |Some instructions=>[Node(part parent "guidance")"project-guidance" "阅读项目指引" Roles.Content ContentDisclosure
       [Node(part parent "guidance/text")"guidance-text" "" Roles.Content (EmbeddedMarkdown instructions) []]]
    |None=>[read_only parent "guidance" "项目指引" "尚未设置"]
    end);
  page_region parent Composition.ProjectTasks Composition.BodyPosition
   (information parent "project/conversations" Information.GroupTitle "项目中的对话" ::
    match Projection.project_members snapshot id with
    |Some []=>[information parent "tasks-empty" Information.Description "这个项目还没有对话。"]
    |Some values=>let '(archived,current):=partition task_archived values in
     (project_conversations s parent current ++
      match archived with
      |[]=>[]
      |_=>let key:=part parent "project/archived-conversations" in
        [Node key "project/archived-conversations" "已归档对话" Roles.Content ContentDisclosure
          (project_conversations s key archived)] end)%list
    |None=>[information parent "tasks-unavailable" Information.Description "对话列表不可用。"]end)])%list.
Definition elapsed_label seconds:=
 if N.ltb seconds 60 then "刚刚"else if N.ltb seconds 3600 then show_natural(N.div seconds 60)++"分钟前"
 else if N.ltb seconds 86400 then show_natural(N.div seconds 3600)++"小时前"else show_natural(N.div seconds 86400)++"天前".
Definition card_face_from snapshot s activity project value :=
 CardFace (Read.card_id value)(Read.card_identifier value)(Read.card_title value)(Read.card_description value)
  (Read.card_priority value)(Read.card_pinned value)(activity value)
  (Read.card_project_name project (Read.card_project value))(Read.card_labels value)
  (match Read.card_owner value with BoardDomain.Unassigned=>""|owner=>Read.card_owner_label snapshot owner end)
  (match State.now s with
   |Some now=>let updated:=Read.card_updated value in
     if N.eqb updated 0 then "更新时间未知" else elapsed_label(BoardFilter.elapsed now updated)
   |None=>"更新时间待观测"end).
Definition card_face snapshot s :=
 card_face_from snapshot s (Read.card_activity_from (fun id=>World.find_task id snapshot) (Read.ticket_instance snapshot))
   (fun id=>Read.find_project id snapshot).
Definition board_drop_targets parent cards :=
 fold_left (fun targets position=>
   let lane:=part parent (BoardDomain.stage_name (CardDecisions.position_stage position)) in
   let key:=match CardDecisions.position_target position with
    |None=>lane|Some id=>part lane ("card/"++show_natural id) end in
   BindingMap.add key position targets)
   (CardDecisions.board_positions cards) (BindingMap.empty CardDecisions.position).
Definition card_movement_control snapshot s board_parent targets value : meaning Input.input :=
 match State.now s with
 |None=>MovableCard false (fun _=>None)
 |Some now=>
  let id:=Read.card_id value in
  let move position:=
   let action:=Input.CardPlaced id (Read.card_revision value) now
      (BoardDomain.stage_name (CardDecisions.position_stage position)) (CardDecisions.position_target position) in
   if Model.available (domain_availability (Authoring.input_availability snapshot s action)) then Some action else None in
  let archive (_:unit):=if Read.card_archived value then None else
   descriptor<-ObjectActions.resolve snapshot s (CardActions id) "archive";;
   command<-ObjectActions.command descriptor;;
   if Model.available (domain_availability (Authoring.command_availability s command))
   then Some (Input.Command command) else None in
  (* All stage ends share the source card's connection and pending-change checks. *)
  let enabled:=match move (CardDecisions.EndOfStage BoardDomain.Backlog) with
   |Some _=>true|None=>match archive tt with Some _=>true|None=>false end end in
  MovableCard enabled (fun raw=>key<-as_string raw;;
   if String.eqb key (part board_parent "archive-destination") then archive tt else
   position<-BindingMap.find key targets;;
   if CardDecisions.accepts_source id position then move position else None)
 end.
Definition card_conversation (task_at:N->option Read.task) parent value activity :=
 let identity:="card/conversation" in
 match Read.card_task value with
 |None=>if Read.card_archived value then [] else
   [declared parent Roles.Button(secondary identity "关联对话"
     (Input.OpenCardDecision(Read.card_id value)CardDecisions.LinkCard(part parent identity)))]
 |Some task=>
   let open_conversation availability description:=
    Node(part parent identity)identity "打开对话" Roles.Button
      (Activate(Control identity "打开对话" Secondary
        (Input.OpenCollectionConversation task (part parent identity)) availability))
      description in
   match task_at task with
   |Some _=>[open_conversation Available (if String.eqb activity "" then [] else
      [information (part parent identity) "card/conversation-activity" Information.Description activity])]
   (* DEFENSE: A linked conversation can be absent from the current observation. *)
   |None=>[open_conversation(Unavailable "关联的对话不可用") []]
   end
 end.
Definition board_card_key parent id := part parent ("card/"++show_natural id).
Definition card_open_key parent id := part (board_card_key parent id) "open".
Definition card_node snapshot s board_parent targets :=
 let task_at:=Read.board_task_lookup snapshot in
 let activity:=Read.card_activity_from task_at (Read.board_instance_lookup snapshot) in
 let project_at:=World.indexed_lookup "projects" "project_id" snapshot in
 let face_of:=card_face_from snapshot s activity (fun id=>bind (project_at id) Read.observe_project) in
 fun parent value=>
 let id:=Read.card_id value in
 let key:=board_card_key parent id in
 let action_parent:=board_card_key board_parent id in
 let face:=face_of value in
 let title:=Read.card_title value in
 let status:=Model.card_status face in
 (* Card enrichment takes precedence over linked execution in BoardFacts.activity. *)
 let activity:=match Read.card_task value,Read.card_generation value with
  |Some _,Read.Idle=>("",status)
  |_,_=>(status,"")end in
 let card_activity:=fst activity in
 Node key "card" title Roles.Card(CardContent face)
   ([Node(part key "movement")"movement"("Move "++title)Roles.Content(card_movement_control snapshot s board_parent targets value)[];
     declared action_parent Roles.Button(secondary "open"("打开 "++title)
       (Input.OpenInformation(State.CardDetails id)(card_open_key board_parent id)));
     declared action_parent Roles.Button(secondary "more" "卡片操作"(Input.OpenObjectActions(CardActions id)(part action_parent "more")))] ++
     (if String.eqb card_activity "" then [] else
       [information key "card/activity" Information.Description card_activity]) ++
     card_conversation (fun task=>bind (task_at task) Read.observe_task_summary) key value(snd activity))%list.
Definition board_group {A} parent key grouping (children:list(node A)):=Node(part parent key)key ""Roles.Toolbar(BoardGroup grouping)children.
Definition voice_support_card card := State.voice_support_labels (Read.card_labels card).
Definition voice_support_information {A} parent card : list (node A) :=
 [information parent "voice-support-identifier" Information.FieldLabel ("申请编号 "++Read.card_identifier card);
  information parent "voice-support-follow-up" Information.Description
    "以后在「卡片看板」搜索申请编号，打开卡片详情查看维护者在描述中填写的回复。"].
Definition board_toolbar snapshot s parent (empty_working:bool) :=
 let selection:=State.board_selection s in
 let selected:=BoardFilter.tab_name(BoardFilter.filter_tab selection) in
 let tab key label:=Node(part parent("view/"++key))(if String.eqb key "working" then "board/working" else "board/view")label Roles.Button
   (Choice SingleChoice(String.eqb key selected)""
     (secondary("view/"++key)label(Input.BoardTab key)))[] in
 let working:="关联任务执行中"++(if empty_working then "" else
   match bind(State.now s)(count_working snapshot selection)with
   |Some count=>" · "++show_natural count
   |None=>""end) in
 let views:=[("all","全部卡片");("assigned","分配给我");("unassigned","未分配");("working",working)] in
 let filter_key:=part parent "filters" in
 let filters:=Node filter_key "filters" "筛选卡片" Roles.Button
   (Activate (secondary "filters" "筛选卡片" (Input.OpenBoard State.BoardFilters filter_key)))
   [information filter_key "label" Information.OptionLabel "筛选"] in
 [board_group parent "search-area" SearchArea
   [Node(part parent "search")"board-search" "搜索卡片"Roles.Field
     (BoardSearch selection(fun value=>option_map Input.BoardQuery(as_string value)))[];
    filters];
  board_group parent "secondary-actions" SecondaryActions
   [declared parent Roles.Button(secondary "settings" "看板设置"(Input.OpenBoard State.BoardSettings(part parent "settings")));
    Node(part parent "archive-destination")"board/archive" "归档卡片"Roles.Section
     (CardArchive(N.of_nat(List.length(value_or[](archived_cards snapshot)))))
     [declared(part parent "archive-destination")Roles.Button(secondary "open" "归档卡片"(Input.OpenBoard State.ArchivedCards(part(part parent "archive-destination")"open")))]];
  board_group parent "view-choices" ViewChoices
   (map (fun '(key,label)=>tab key label) views ++
    [Node (part parent "board-view-picker") "board-view-picker" "看板视图" Roles.Field
      (ConfigurationField false selected (Some(map (fun '(key,label)=>Fields.ChoiceValue key label) views)) true
        (fun value=>option_map Input.BoardTab(as_string value))) []])].
Definition board_save_notice snapshot s parent (cards:option (list Read.card)) :=
 match Projection.current_board_save snapshot s with
 |Some(receipt,card)=>
     let id:=Read.card_id card in
     let key:=part parent "board-save-receipt" in
     let archived:=Read.card_archived card in
     let support:=voice_support_card card && negb archived in
     let completed:=match Read.ticket_instance snapshot id with
       |Some instance=>String.eqb (text "state" instance) "completed"
       |None=>false end in
     let stage:=BoardDomain.stage_label(Read.card_stage card) in
     let caption:=if support then
       (if State.saved_card_created receipt then "语音入口申请已提交。" else "语音入口申请已更新。") else
       "「"++Read.card_title card++"」"++
       (if archived then "已归档。" else if completed then "工作流已完成，卡片当前位于「"++stage++"」。"
        else "已保存。") in
     let excluded:=value_or false (option_map (fun rows=>negb(existsb (fun row=>N.eqb id(Read.card_id row)) rows)) cards) in
     [region parent "board-save-receipt" "" Roles.Section
       ([information key "board-save-status" Information.Status
         (caption++if excluded && negb archived then "当前筛选未显示这张卡片。" else "")] ++
        (if support then voice_support_information key card else []) ++
        (if archived then [declared key Roles.Button(secondary "open-archive" "查看归档卡片"
          (Input.OpenBoard State.ArchivedCards(part key "open-archive")))]
        else if support then [declared key Roles.Button(secondary "open-support-request" "查看语音入口申请"
          (Input.OpenInformation(State.CardDetails id)(part key "open-support-request")))]
        else if excluded then [declared key Roles.Button(secondary "view-saved-card" "查看已保存的卡片"
          (Input.OpenInformation(State.CardDetails id)(part key "view-saved-card")))] else []))]
 |None=>[]end.
Definition unassigned_filter_choice := (BoardDomain.owner_name BoardDomain.Unassigned,"未分配").
Definition assignee_models snapshot :=
 let profiles:=ModelSelection.selectable_profiles(Selvedge.Interaction.Submission.Observation.catalog snapshot)in
 map(fun profile=>(Selvedge.Features.Domain.owner_name
    (Selvedge.Features.Domain.ProfileOwner(Selvedge.Kernel.Domain.profile_key profile)),
    ContextObservation.localized_profile_label profiles profile))profiles.
Definition board_project_choices snapshot :=
 let projects:=value_or [] (Read.projects snapshot) in
 ("","未分配项目")::map (fun project=>
   (show_natural(project_id project),
    Read.project_choice_label projects "未分配项目" (fun name number=>name++" · "++number) project)) projects.
Definition filter_choices snapshot category :=match category with
|BoardFilter.Status=>map(fun stage=>(Selvedge.Features.Domain.stage_name stage,Selvedge.Features.Domain.stage_label stage))Selvedge.Features.Domain.stages
|BoardFilter.Priority=>map(fun level=>(Selvedge.Features.Domain.priority_name level,Selvedge.Features.Domain.priority_label level))Selvedge.Features.Domain.priorities
|BoardFilter.Date=>[("1","最近 24 小时");("7","最近 7 天");("30","最近 30 天")]
|BoardFilter.Assignee=>("self","我")::unassigned_filter_choice::assignee_models snapshot
|BoardFilter.Creator=>[("self","我")]
|BoardFilter.Project=>board_project_choices snapshot
|BoardFilter.Label=>map(fun value=>(value,value))(nodup string_dec(flat_map Read.card_labels(value_or[](Read.board_cards snapshot))))end.
Definition filter_title category :=match category with
|BoardFilter.Status=>"状态"|BoardFilter.Priority=>"优先级"|BoardFilter.Date=>"更新时间"
|BoardFilter.Assignee=>"负责人"|BoardFilter.Creator=>"创建人"|BoardFilter.Project=>"项目"|BoardFilter.Label=>"标签"end.
Definition board_filter_label snapshot category value :=
 match find (fun choice=>String.eqb value(fst choice)) (filter_choices snapshot category) with
 |Some choice=>snd choice
 (* DEFENSE: A selected label, project, or model can be removed while the filter is active. *)
 |None=>value
 end.
Definition board_filter_summary snapshot selection :=
 flat_map (fun category=>match BoardFilter.filter_values selection category with
 |[]=>[]
 |values=>[(BoardFilter.category_name category, filter_title category++" · "++
   String.concat "、" (map(board_filter_label snapshot category)values))]
 end) BoardFilter.categories.
Definition board_filter_notice parent summary :=
 match summary with
 |[]=>[]
 |_=>[region parent "board/filters-applied" "当前高级筛选" Roles.Section
   [region parent "board/filter-criteria" "" Roles.Content
      (map (fun '(key,label)=>information parent ("board/filter/"++key) Information.Description label) summary);
    declared parent Roles.Button
      (secondary "clear-conditions" "清除高级筛选" Input.BoardClearConditions)]]
 end.
Definition board_page snapshot s parent :=
 let cards:=Projection.visible_cards snapshot s in
 let selection:=State.board_selection s in
 let criteria:=board_filter_summary snapshot selection in
 let empty_filtered:=match cards,criteria with Some [],_::_=>true|_,_=>false end in
 let empty_working:=match cards,BoardFilter.filter_tab(State.board_selection s)with
  |Some [],BoardFilter.Working=>true|_,_=>false end in
 let empty_query:=match cards with
   |Some []=>negb (String.eqb (BoardFilter.normalized_query (State.board_selection s)) "")
   |_=>false end in
 ([browse_heading parent
   (page_region parent Composition.BoardTitle Composition.HeadingPosition
     [title parent "卡片看板"])
   [board_group parent "primary-action" PrimaryAction
     [declared parent Roles.PrimaryButton(primary "card/new" "新建卡片"(Input.NewCard BoardDomain.Backlog(part parent "card/new")))]];
  page_region parent Composition.BoardControls Composition.HeadingPosition(board_toolbar snapshot s parent empty_working)] ++
 board_filter_notice parent criteria ++
 board_save_notice snapshot s parent cards ++
 (if empty_filtered then [information parent "board/filter-empty" Information.Status "没有卡片符合当前筛选。"] else
 if empty_query then [information parent "board/search-empty" Information.Status "没有匹配的卡片。"] else
 if empty_working then [information parent "board/working-empty" Information.Status "没有正在执行的卡片"] else
 [page_region parent Composition.BoardStages Composition.BodyPosition
   (match cards with
    |None=>[information parent "pending" Information.Description "正在加载看板。"]
    |Some cards=>let rows:=card_node snapshot s parent (board_drop_targets parent (value_or[](Read.board_cards snapshot)))in
     map(fun stage=>let key:=part parent(BoardDomain.stage_name stage)in
      let entries:=filter(fun card=>String.eqb(BoardDomain.stage_name(Read.card_stage card))(BoardDomain.stage_name stage))cards in
      Node key "board-lane"(BoardDomain.stage_label stage)Roles.Section
        (BoardLane(BoardDomain.stage_name stage)(N.of_nat(List.length entries)))
        (group_title key(BoardDomain.stage_label stage)::
         declared key Roles.Button(secondary "card/new" ("新建卡片 · "++BoardDomain.stage_label stage)(Input.NewCard stage(part key "card/new")))::
         map(rows key)(Read.display_cards entries)))BoardDomain.stages end)]))%list.
Definition graph_endpoint_label graph name :=
 match Read.graph_endpoint graph name with
 |Some task=>String.concat ""[name;"（对话 #";show_natural task;"）"]
 |None=>String.append name "（不可用）"end.
Definition graph_rule_nodes {A} parent graph:list(node A):=map(fun rule=>let key:=part parent(String.append "rule/"(Read.rule_key rule))in
 region parent(String.append "rule/"(Read.rule_key rule))(Read.rule_key rule)Roles.Section
  (information key "rule-name" Information.FieldLabel (Read.rule_key rule)::map(fun '(ordinal,action)=>read_only key(show_natural(N.of_nat ordinal))"发送规则"
    (String.concat ""[graph_endpoint_label graph(rule_source rule);" → ";graph_endpoint_label graph(Read.action_target action);": ";
     TextJson.render_json(Read.action_message action)]))
   (combine(seq 0(List.length(Read.rule_actions rule)))(Read.rule_actions rule))))
  (graph_rules graph).
Definition graph_receipt_nodes {A} parent graph:list(node A):=map(fun '(ordinal,receipt)=>
 read_only parent(String.append "receipt/"(show_natural(N.of_nat ordinal)))"最近发送结果"
  (String.concat ""["对话 #";show_natural(receipt_source receipt);" → 对话 #";show_natural(receipt_target receipt);
   " (";receipt_rule receipt;"): ";match receipt_reply receipt with JString value=>value|reply=>TextJson.render_json reply end]))
 (combine(seq 0(List.length(graph_receipts graph)))(graph_receipts graph)).
Definition graph_placement parent name label role place children : node Input.input :=
  Node (part parent name) name label role (InteractivePlacement place) children.

Definition graph_task_card snapshot parent placed :=
  let entry := TaskGraphCanvas.entry placed in
  let task := Read.node_task entry in
  let key := part parent (String.append "node/" (Read.node_key entry)) in
  let label := String.concat "" [Read.node_key entry; " · 对话 #"; show_natural task] in
  let placement := Presentation.GraphNode Presentation.RootFontScale
    (TaskGraphCanvas.left placed) (TaskGraphCanvas.top placed)
    (Z.to_N TaskGraphCanvas.node_width) (Z.to_N TaskGraphCanvas.node_height) false in
  Node key "task-graph/node" label Roles.Section (InteractivePlacement placement)
    (match find_task task snapshot with
     | Some entry =>
         let title := task_title entry in
         let project := match task_project entry with
           | Some id => value_or ("项目 #" ++ show_natural id)
               (option_map project_name (find_project id snapshot))
           | None => "未归入项目"
           end in
         let open_key := part key "open" in
         [Node open_key "task-graph/open" title Roles.Button
           (Activate (secondary "open" title (Input.Navigate (Conversation task))))
           [information open_key "task-graph/title" Information.OptionLabel title;
            information open_key "task-graph/project" Information.Description project]]
     | None => [read_only key "status" label "对话不可用"]
     end).

Definition graph_canvas snapshot parent graph :=
  let layout := TaskGraphCanvas.arrange (A:=Input.input) graph in
  let drawing := TaskGraphCanvas.edges layout in
  let viewport := part parent "task-graph/viewport" in
  let canvas := part viewport "task-graph/canvas" in
  let edges := part canvas "edges" in
  graph_placement parent "task-graph/viewport" "任务图画布" Roles.Section
    Presentation.GraphViewport
    [graph_placement viewport "task-graph/canvas" "" Roles.Content
      (Presentation.GraphCanvas Presentation.RootFontScale (Npos (Graphics.width drawing)) (Npos (Graphics.height drawing)))
      (graph_placement canvas "edges" "" Roles.Content Presentation.GraphEdges
        [Node (part edges "drawing") "task-graph/edges" "" Roles.Content (Graphic drawing) []] ::
        map (graph_task_card snapshot canvas) (TaskGraphCanvas.nodes layout))].

Definition graph_node snapshot s parent value :=
 let id:=graph_id value in
 let key:=part parent("graph/"++show_natural id)in
 Node key "task-graph/group" (graph_name value) Roles.Section Region
  ([region key "task-graph/actions" "任务图操作" Roles.Toolbar
    [group_title key (graph_name value);
     declared key Roles.Button(secondary "edit" Editors.graph_edit_label (Input.OpenEditor(graph_editor(Some id)(State.active_work(State.navigation_state s)))(part key "edit")));
     more key(GraphActions id)]] ++
   (match graph_nodes value with
    | [] => [read_only key "nodes" "" "此任务图还没有对话。"]
    | _ => [information key "task-graph/direction" Information.Description
              "来源对话的回复沿箭头传给接收对话。";
            graph_canvas snapshot key value]
    end) ++
   [region key "task-graph/rules" "发送规则" Roles.Section
      (group_title (part key "task-graph/rules") "发送规则" :: graph_rule_nodes key value);
    region key "task-graph/receipts" "最近发送结果" Roles.Section
      (group_title (part key "task-graph/receipts") "最近发送结果" :: graph_receipt_nodes key value)])%list.
Definition workflow_field key value := value_or "" (string_field key value).
Definition workflow_list key value := value_or [] (array_field key value).
Definition workflow_archived value := value_or false (bool_field "archived" value).
Definition active_workflow_definitions snapshot :=
 filter (fun graph=>match bool_field "archived" graph with Some false=>true|_=>false end) (workflow_list "workflows" snapshot).
Definition binding_archived snapshot binding :=
 match natural_field "workflow_id" binding with
 |Some id=>value_or false (option_map workflow_archived (World.find_world "workflows" "workflow_id" id snapshot))
 |None=>false end.
Definition workflow_scope selected value := match selected with
 | None => true | Some id => match natural_field "work_id" value with Some work => N.eqb work id | None => false end end.
Definition same_workflow_canvas first second :=
 forallb (fun key => Json.equal (value_or JNull (field key first)) (value_or JNull (field key second)))
   ["workflow_id";"nodes";"connections"].
Definition active_workflow_path path := match bool_field "active" path with
 | Some active => active | None => false end.
Definition workflow_instance_label id := "实例 #" ++ show_natural id.
Definition inspect_instance parent key label id :=
 secondary key label (Input.OpenInformation (State.WorkflowInstanceDetails id) (part parent key)).
Definition instance_color (id:N) :=
 String.concat "" ["hsl(";show_natural (N.modulo (id * 137) 360); " 72% 49%)"].
Definition workflow_markers snapshot definition node parent : Surface.node Input.input :=
 let markers : list (Surface.node Input.input) := flat_map (fun instance =>
  if match field "definition" instance with Some graph => same_workflow_canvas graph definition | None => false end then
   let active := filter (fun path => String.eqb node (workflow_field "node" path) &&
     active_workflow_path path) (workflow_list "paths" instance) in
   match active, natural_field "instance_id" instance with
   | _ :: _, Some id =>
     let details := String.concat "、" (map (fun path =>
       "#" ++ show_natural (value_or 0%N (natural_field "task_id" path))) active) in
     let key := "instance/" ++ show_natural id in
     let label := workflow_instance_label id ++ " · 对话 " ++ details in
     let control := inspect_instance parent key label id in
     let marker := part parent key in
     [Node marker "workflow-instance-marker" label Roles.Button (Activate control)
       [Node (part marker "dot") "workflow-instance-dot" "" Roles.Decorative
         (ReadOnly (instance_color id)) []]]
   | _, _ => [] end else []) (workflow_list "workflow_instances" snapshot) in
 region parent "workflow-instance-markers" "" Roles.Section markers.
Definition workflow_graph_nodes definition :=
 map (fun node=>Read.GraphNode (workflow_field "key" node) 0%N) (workflow_list "nodes" definition).
Definition workflow_graph_routes definition :=
 map (fun edge=>(workflow_field "source" edge,workflow_field "target" edge)) (workflow_list "connections" definition).
Definition workflow_node_kind definition name :=
 value_or "" (option_map (workflow_field "kind")
   (find (fun node=>String.eqb name (workflow_field "key" node)) (workflow_list "nodes" definition))).
Definition workflow_kind_caption kind :=
 match kind with "entrance"=>"入口"|"exit"=>"出口"|_=>"任务" end.
Definition workflow_canvas snapshot parent geometry (markers : bool) definition :=
 let nodes := workflow_graph_nodes definition in
 let routes := workflow_graph_routes definition in
 let layout := TaskGraphCanvas.arrange_flow (A:=Input.input) geometry true nodes routes in
 let drawing := TaskGraphCanvas.edges layout in
 let viewport := part parent "task-graph/viewport" in
 let canvas := part viewport "task-graph/canvas" in
 let edges := part canvas "edges" in
 region parent "task-graph/viewport" "工作流图" Roles.Section
 [graph_placement viewport "task-graph/canvas" "" Roles.Content
  (Presentation.GraphCanvas Presentation.RootFontScale (Npos (Graphics.width drawing)) (Npos (Graphics.height drawing)))
  (graph_placement canvas "edges" "" Roles.Content Presentation.GraphEdges
   [Node (part edges "drawing") "task-graph/edges" "" Roles.Content (Graphic drawing) []] ::
   map (fun placed =>
     let name := Read.node_key (TaskGraphCanvas.entry placed) in
     let key := part canvas ("node/" ++ name) in
     let kind := workflow_node_kind definition name in
     let caption := workflow_kind_caption kind in
     let title := if markers then
       Node (part key "workflow-node-name") "workflow-node-name" name Roles.Content ContentDisclosure []
       else Node (part key "workflow-preview-name") "workflow-preview-name" name Roles.Content (ReadOnly name) [] in
     Node key "workflow-node" name Roles.Section
      (InteractivePlacement (Presentation.GraphNode Presentation.RootFontScale
        (TaskGraphCanvas.left placed) (TaskGraphCanvas.top placed)
        (Z.to_N (TaskGraphCanvas.card_width geometry)) (Z.to_N (TaskGraphCanvas.card_height geometry)) false))
      ([title; information key ("workflow-node-kind/" ++ kind) Information.Description caption] ++
      if markers then [workflow_markers snapshot definition name key] else [])%list)
   (TaskGraphCanvas.nodes layout))].
Definition workflow_instance_summary parent value :=
 let id := value_or 0%N (natural_field "instance_id" value) in
 let key := "instance/" ++ show_natural id in
 declared parent Roles.Button
   (inspect_instance parent key (workflow_instance_label id ++ " · " ++ Read.workflow_instance_status value) id).
Definition workflow_instances snapshot id :=
 filter (fun value => match natural_field "workflow_id" value with
   | Some origin => N.eqb id origin | None => false end) (workflow_list "workflow_instances" snapshot).
Definition workflow_history snapshot parent id :=
 match rev (workflow_instances snapshot id) with
 |[]=>[information parent "empty" Information.Description "还没有运行记录。"]
 |runs=>map (fun run=>
   let instance := value_or 0%N (natural_field "instance_id" run) in
   let name := "run/"++show_natural instance in
   let key := part parent name in
   let label := workflow_instance_label instance ++ " · " ++ Read.workflow_instance_status run in
   Node key name label Roles.Button (Activate (inspect_instance parent name label instance))
    ([information key "workflow-run-title" Information.OptionLabel label;
      information key "workflow-run-entrance" Information.Description ("入口 · "++workflow_field "entrance" run)] ++
     (match natural_field "started_at" run with
      |Some time=>[information key "workflow-run-time" Information.Description (show_natural time)]
      |None=>[information key "workflow-run-time-unavailable" Information.Description "时间未记录"] end) ++
     [information key "workflow-run-message" Information.Description (workflow_field "message_preview" run)])%list) runs
 end.
Definition workflow_instance_details snapshot parent value :=
 let definition := value_or JNull (field "definition" value) in
 let workflow := workflow_field "name" definition in
 let entrance := workflow_field "entrance" value in
 let disconnected := Read.workflow_instance_skipped_tasks value in
 let task_ids := nodup N.eq_dec (flat_map (fun occurrence =>
   match natural_field "task_id" occurrence with Some task=>[task]|None=>[]end) (workflow_list "tasks" value)) in
 let links := map (fun task =>
   let text := value_or ("对话 #" ++ show_natural task)%string (option_map task_title (find_task task snapshot)) in
   let key := "task/" ++ show_natural task in
   declared parent Roles.Button (secondary key text (Input.InspectWorkflowTask task (part parent key)))) task_ids in
 let results := flat_map (fun path =>
   let suffix := show_natural (value_or 0%N (natural_field "path_id" path)) in
   let node := workflow_field "node" path in
   let route := match string_field "source" path with
     | Some source => String.concat "" [source; " → "; node] | None => node end in
   let label := String.concat "" ["路径 #"; suffix; " · "; route] in
   match string_field "result" path, string_field "reason" path with
   | Some output, _ =>
     let result := part parent ("exit/" ++ suffix) in
     [Node result "workflow-exit-result" ("出口结果 · " ++ label) Roles.Section ContentDisclosure
       [information result "workflow-exit-route" Information.OptionLabel route;
        information result "workflow-exit-path" Information.Description ("出口结果 · 路径 #" ++ suffix);
        read_only result "workflow-exit-output" "出口结果" output]]
   | _, Some reason => [read_only parent ("failure/" ++ suffix) ("阻塞原因 · " ++ label) reason]
   | _, _ => [] end) (workflow_list "paths" value) in
 ([read_only parent "workflow-name" "工作流" workflow;
   information parent "instance-status" Information.Status (Read.workflow_instance_status value)] ++
   (match disconnected with []=>[]|tasks=>
    [information parent "workflow-tasks-not-run" Information.Status
      ("以下任务未执行，从入口「" ++ entrance ++ "」不可到达：" ++ String.concat "、" tasks ++ "。")%string]
    end) ++ links ++ results)%list.
Definition workflow_section_key definition :=
 "workflow/" ++ show_natural (value_or 0%N (natural_field "workflow_id" definition)).
Definition workflow_archive_action parent id (archived restoring : bool) :=
 match Selvedge.Programming.Schema.decode_command Selvedge.Kernel.Commands.command_specs
   (JObject [("op",JString "set_workflow_archived");("workflow_id",number id);("archived",JBool archived)]) with
 |None=>[]
 |Some command=>[declared parent Roles.Button
   (Control "workflow-archive-action"
     (if restoring then "正在恢复…" else if archived then "归档工作流" else "恢复工作流")
     Secondary (Input.RequestCommand command)
     (if restoring then Busy "" else Available))]
 end.
Definition workflow_history_action parent id :=
 declared parent Roles.Button (secondary "workflow-history" "运行记录"
   (Input.OpenInformation (State.WorkflowHistory id) (part parent "workflow-history"))).
Definition archived_workflow_contents snapshot s parent feedback :=
 let definitions := workflow_list "workflows" snapshot in
 let receipt:=match feedback with
 |None=>[]
 |Some result=>match natural_field "restored_workflow" result with
  |Some restored=>match find (fun graph=>value_or false
      (option_map (N.eqb restored) (natural_field "workflow_id" graph))) definitions with
   |Some graph=>[information parent "workflow-restore-receipt" Information.Status
      ("已恢复「" ++ workflow_field "name" graph ++ "」。可在活动工作流中选择。")%string]
   |None=>[]end
  |None=>[Node (part parent "workflow-restore-error") "workflow-restore-error" "" Roles.Alert
    (ReadOnly (Codec.diagnostic_message result)) []]end
 end in
 let row graph :=
   let key:=part parent (workflow_section_key graph) in
   let id:=value_or 0%N (natural_field "workflow_id" graph) in
   region parent (workflow_section_key graph) (workflow_field "name" graph) Roles.Section
     (group_title key (workflow_field "name" graph) ::
       workflow_history_action key id :: workflow_archive_action key id false (State.pending_workflow_restore id s)) in
 (receipt ++ match rev (filter (fun graph=>workflow_archived graph ||
   value_or false (option_map (fun id=>State.pending_workflow_restore id s) (natural_field "workflow_id" graph))) definitions) with
 |[]=>[information parent "empty" Information.Status "没有已归档的工作流。"]
 |archived=>map row archived
 end)%list.
Definition workflow_controls parent definition :=
 let id := value_or 0%N (natural_field "workflow_id" definition) in
 let section := workflow_section_key definition in
 let key := part parent section in
 Node key section "" Roles.Toolbar Region
  (([declared key Roles.Button (secondary "edit-workflow" "编辑工作流"
     (Input.OpenEditor (Identity.WorkflowDefinition (Some id) None) (part key "edit-workflow")));
   declared key Roles.PrimaryButton (primary "start-workflow" "启动工作流"
     (Input.OpenEditor (Identity.WorkflowStart id) (part key "start-workflow")));
   workflow_history_action key id] ++ workflow_archive_action key id true false)%list).
Definition workflow_relationships snapshot parent definition :=
 let key := part parent "workflow-relationships" in
 let row name:=part key ("node/"++name) in
 let routes:=workflow_graph_routes definition in
 let nodes:=workflow_graph_nodes definition in
 let entries:=List.concat (TaskGraphCanvas.columns (List.length nodes) routes nodes) in
 let '(exits,flow):=partition (fun node=>String.eqb "exit" (workflow_node_kind definition (Read.node_key node))) entries in
 region parent "workflow-relationships" "节点与连线" Roles.Section
  (map (fun node =>
     let name:=Read.node_key node in let item:=row name in
     let targets:=nodup string_dec (map snd (filter (fun edge=>String.eqb name (fst edge)) routes)) in
     Node item "workflow-relationship" name Roles.Section Region
       ([group_title item name; information item "node-kind" Information.Description
          (workflow_kind_caption (workflow_node_kind definition name))] ++
        (match targets with
        | [] => []
        | _ => [region item "node-targets" "流向" Roles.Section
          (information item "node-targets-caption" Information.Description "流向" ::
           map (fun target=>Node (part item ("target/"++target)) "workflow-relationship-link" target
             Roles.Button (WorkflowRelationshipLink (row target)) []) targets)]
        end) ++ [workflow_markers snapshot definition name item])%list)
   (flow++exits)%list).
Definition workflow_section snapshot parent compact definition :=
 let id := value_or 0%N (natural_field "workflow_id" definition) in
 let section := workflow_section_key definition in
 let key := part parent section in
 let runs := workflow_instances snapshot id in
 let active_runs := filter (fun instance => existsb active_workflow_path (workflow_list "paths" instance)) runs in
 let archived_definitions := fold_right (fun instance collected => match field "definition" instance with
   | Some graph => if same_workflow_canvas graph definition || existsb (same_workflow_canvas graph) collected
     then collected else graph :: collected
   | None => collected end) [] active_runs in
 region parent section (workflow_field "name" definition) Roles.Section
  ([workflow_canvas snapshot key (TaskGraphCanvas.workflow_geometry compact) true definition;
    workflow_relationships snapshot key definition;
    region key "workflow-preview" "" Roles.Section
     [workflow_canvas snapshot (part key "workflow-preview")
       (TaskGraphCanvas.workflow_preview_geometry (compact && (2 <? List.length (workflow_list "nodes" definition))%nat))
       false definition]] ++
   map (fun '(index, graph) =>
     let version := ("saved/" ++ show_natural (N.of_nat index))%string in
     let name := ("运行中的历史版本 " ++ show_natural (N.of_nat index) ++ " · " ++ workflow_field "name" graph)%string in
     region key version name Roles.Section
       [group_title (part key version) name;
        workflow_canvas snapshot (part key version) (TaskGraphCanvas.workflow_geometry compact) true graph])
     (combine (seq 1 (List.length archived_definitions)) archived_definitions))%list.
Definition ticket_workflow_controls snapshot s parent (card : Read.card) :=
 let id := Read.card_id card in
 let link := Read.ticket_workflow snapshot id in
 let card_args := [("card_id",number id);("revision",number (Read.card_revision card))] in
 let command key caption op fields :=
   match Selvedge.Programming.Schema.decode_command Selvedge.Kernel.Commands.command_specs
     (JObject (("op",JString op) :: fields)) with
   | Some command =>
     let pending := State.pending_command command s in
     let connected := Services.connected (State.service_state s) in
     let request := Input.RequestCommand command in
     let progress := "正在提交…" in
     let control := if pending then Control key progress Secondary request (Busy "")
       else if negb connected then Control key caption Secondary request (Unavailable "正在重新连接服务…")
       else Control key caption Secondary request
         (domain_availability (Authoring.command_availability s command)) in
     [declared parent Roles.Button control]
   | None => [] end in
 let configured : list (node Input.input) := match link with
   | None => []
   | Some value =>
      let workflow := bind (natural_field "workflow_id" value)
        (fun workflow => World.find_world "workflows" "workflow_id" workflow snapshot) in
      let selection := String.concat "" [value_or "" (bind workflow (string_field "name")); " · "; workflow_field "entrance" value] in
      [read_only parent "workflow-entrance" "当前工作流入口" selection] end in
 let options := flat_map (fun graph =>
   let workflow := value_or 0%N (natural_field "workflow_id" graph) in
   flat_map (fun node =>
     if String.eqb (workflow_field "kind" node) "entrance" then
       let entrance := workflow_field "key" node in
       let selected := match link with
         | Some value => match natural_field "workflow_id" value with
           | Some previous => N.eqb previous workflow && String.eqb entrance (workflow_field "entrance" value)
           | None => false end
         | None => false end in
       if selected then [] else command ("workflow-choice/" ++ show_natural workflow ++ "/" ++ entrance)
         (String.concat "" ["选择 ";workflow_field "name" graph; " · ";entrance])
         "configure_ticket_workflow" ([("workflow_id",number workflow);("entrance",JString entrance)] ++ card_args)%list
     else []) (workflow_list "nodes" graph)) (active_workflow_definitions snapshot) in
 match Read.card_task card, Read.card_archived card with
 | None, false => (configured, options)
 | _, _ => (configured, []) end.
Definition relay_creation work parent :=
 declared parent Roles.Button (secondary "graph/new" Editors.graph_creation_label
   (Input.OpenEditor (graph_editor None work) (part parent "graph/new"))).
Definition relay_contents snapshot s parent :=
 let work:=State.active_work(State.navigation_state s) in
 let create:=relay_creation work parent in
 match scoped_graphs work snapshot with
 |Some []=>[region parent "task-graph/empty" "" Roles.Section
    [group_title (part parent "empty-relay-heading") "暂无对话转发";
     information parent "task-graph/empty-description" Information.Description "把来源对话的新回复发送到接收对话。";
     region parent "task-graph/empty-route" "转发方向" Roles.Section
     [Node (part parent "graph/empty-source") "task-graph/empty-endpoint" "" Roles.Content (ReadOnly GraphAuthoring.source_endpoint_label) [];
      Node (part parent "graph/empty-direction") "task-graph/empty-direction" "" Roles.Decorative (Fact "→") [];
      Node (part parent "graph/empty-target") "task-graph/empty-endpoint" "" Roles.Content (ReadOnly GraphAuthoring.target_endpoint_label) []];
     create]]
 |Some entries=>create :: map (graph_node snapshot s parent) entries
 |None=>[read_only parent "unavailable" task_graphs_label "对话转发暂不可用。"]end.
Definition graphs_page snapshot s parent compact :=
 let work:=State.active_work(State.navigation_state s) in
 let definitions:=rev (filter (workflow_scope work) (active_workflow_definitions snapshot)) in
 let create := Input.OpenEditor (Identity.WorkflowDefinition None work) (part parent "workflow/new") in
 let create_workflow:=match definitions with
   |[]=>declared parent Roles.PrimaryButton (primary "workflow/new" "创建工作流" create)
   |_=>declared parent Roles.Button (secondary "workflow/new" "创建工作流" create)
   end in
 let relay:=declared parent Roles.Button
   (secondary "conversation-relays" "对话转发" (Input.OpenInformation State.ConversationRelays (part parent "conversation-relays"))) in
 let management :=
   create_workflow :: (match definitions with []=>[]|_=>[relay]end) ++
   [declared parent Roles.Button (secondary "workflow/archive" "已归档工作流"
     (Input.OpenInformation State.ArchivedWorkflowDefinitions (part parent "workflow/archive")))] in
 [browse_heading parent
   (page_region parent Composition.CollectionTitle Composition.HeadingPosition[title parent task_graphs_label])
   [page_region parent Composition.CollectionActions Composition.HeadingPosition
     (match definitions with
      |[]=>management
      |_=>[Node (part parent "workflow-management") "workflow-management" "任务图管理"
           Roles.Content ContentDisclosure management]
      end)];
  page_region parent Composition.TaskGraphEntries Composition.BodyPosition
   (match definitions with
    |[]=>relay_contents snapshot s parent
    |_=>let key := part parent ("workflow-workspace/" ++ value_or "all" (option_map show_natural work)) in
       let controls := part key "workflow-actions" in
       [Node key "workflow-workspace" "工作流画布" Roles.Section
         (WorkflowWorkspace (map (fun definition => (workflow_section_key definition, workflow_field "name" definition)) definitions))
         (Node controls "workflow-actions" "" Roles.Content Region (map (workflow_controls controls) definitions) ::
          map (workflow_section snapshot key compact) definitions)]
    end)].
