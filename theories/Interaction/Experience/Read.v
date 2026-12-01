From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers.
From Selvedge.Kernel Require Codec Domain Images Guidance Conversation.
From Selvedge.Features Require BoardFilter BoardParameters Domain.
From Selvedge.Interaction Require Import Codec Identity.
From Selvedge.Interaction Require Attachments Audit World ModelSelection.
From Selvedge.Interaction.Experience Require ContextObservation.
From Selvedge.Interaction.Submission Require Observation GraphAuthoring.
Import ListNotations.
Open Scope string_scope.
Module KernelDomain := Selvedge.Kernel.Domain.
Module KernelCodec := Selvedge.Kernel.Codec.
Module BoardDomain := Selvedge.Features.Domain.

(** These observations select business information from the published world.
    Each entry decides which facts to present and how to present them. *)
Record task := ObservedTask {
 task_id : N; task_title : string; task_status : string; task_caption : string;
 task_working : bool; task_project : option N; task_work : option N; task_parent : option N;
 task_awaiting_human : bool; task_execution_failed : bool
}.
Definition observe_task_with_failure (include_failure:bool) value :=
 id<-natural_field "id" value;;name<-string_field "title" value;;
 status<-string_field "status" value;;
 if existsb(String.eqb status)["active";"frozen";"stopped";"archived"]then
 caption<-string_field "status_label" value;;working<-bool_field "working" value;;
 settings<-field "settings" value;;project<-id_field "project_id" settings;;
 work<-id_field "work_id" value;;parent<-id_field "parent" value;;
 Some(ObservedTask id name status caption working project work parent
   (flag "awaitingHuman" value) (if include_failure then flag "execution_failed" value else false))else None.
Definition observe_task_summary := observe_task_with_failure false.
Definition observe_task := observe_task_with_failure true.
Definition tasks snapshot := bind (World.task_rows snapshot) (traverse observe_task).
Definition find_task id snapshot := bind(World.find_task id snapshot)observe_task.
Definition task_history_loaded id snapshot :=
 match World.find_task id snapshot with
 | Some task => negb (flag "history_pending" task)
 | None => false end.
Definition same_id lhs rhs := match lhs,rhs with
|None,None=>true|Some lhs,Some rhs=>N.eqb lhs rhs|_,_=>false end.
Definition task_archived (value:task) := String.eqb (task_status value) "archived".
Definition archive_restore snapshot id :=
 bind (World.find_task id snapshot) (string_field "archive_restore").
Definition project_tasks selected := filter(fun value=>same_id selected(task_project value)).
Definition work_tasks selected :=
 filter (fun value=>match selected with None=>true|Some work=>same_id(Some work)(task_work value)end).

Inductive project_reference := ProjectConversation (id:N) | ProjectBoardCard | ProjectConnection.
Definition observe_project_reference value :=
 reference<-field "deletion_reference" value;;
 kind<-string_field "kind" reference;;
 match kind with
 |"conversation"=>option_map ProjectConversation(natural_field "task_id" reference)
 |"card"=>Some ProjectBoardCard
 |"connection"=>Some ProjectConnection
 |_=>None end.
Record project := ObservedProject {
 project_id : N; project_name : string; project_workspace : KernelDomain.workspace;
 project_guidance : Guidance.t; project_archived : bool;
 project_deletion_reference : option project_reference
}.
Definition observe_project value :=
 id<-natural_field "project_id" value;;name<-string_field "name" value;;
 workspace<-bind(field "workspace" value)KernelCodec.parse_workspace;;
 guidance<-bind(field "guidance" value)(KernelCodec.parse_guidance workspace);;
 archived<-bool_field "archived" value;;
 Some(ObservedProject id name workspace guidance archived (observe_project_reference value)).
Definition projects snapshot := list_field observe_project "projects" snapshot.
Definition project_choice_label projects empty_label (display:string->string->string) project :=
 let id:=project_id project in let name:=project_name project in
 if String.eqb name empty_label ||
   existsb (fun other=>negb(N.eqb id (project_id other)) && String.eqb name (project_name other)) projects
 then display name ("#"++show_natural id)++(if project_archived project then " · 已归档" else "")
 else name.
Definition find_project id snapshot :=
 bind(World.find_world "projects" "project_id" id snapshot)observe_project.
Definition project_delete_reason snapshot project :=
 match project_deletion_reference project with
 |Some(ProjectConversation id)=>
   let label:=show_natural id in
   let named:=match find_task id snapshot with Some task=>task_title task++"（#"++label++"）" |None=>"对话 #"++label end in
   Some("仍有关联对话「"++named++"」，无法删除。")
 |Some ProjectBoardCard=>Some "仍有关联卡片，无法删除。"
 |Some ProjectConnection=>Some "仍有关联的 ChatGPT 授权或执行记录，无法删除。"
 |None=>None end.
Definition guidance_instructions guidance :=
 match Guidance.json guidance with JNull=>None|value=>string_field "instructions" value end.
Definition project_instructions value := guidance_instructions(project_guidance value).

Record work := ObservedWork { work_id : N; work_name : string; work_source : string; work_archived : bool }.
Definition observe_work value := id<-natural_field "work_id" value;;
 name<-string_field "name" value;;source<-string_field "source" value;;
 archived<-bool_field "archived" value;;Some(ObservedWork id name source archived).
Definition works snapshot := list_field observe_work "works" snapshot.
Definition find_work id snapshot := bind(World.find_work id snapshot)observe_work.

Record committed_context := CommittedContext {
 context_project : option N; context_project_name : option string;
 context_workspace : KernelDomain.workspace; context_guidance : Guidance.t;
 context_filesystem : string; context_network : string; context_approval : string
}.
Definition approval_description snapshot approval := match approval with
 |KernelDomain.FullAccess=>"无需审批"|KernelDomain.AskForApproval=>"询问"
 |KernelDomain.ReviewWith reviewer=>"自动审批 · "++ContextObservation.profile_label(Observation.catalog snapshot)reviewer end.
Definition filesystem_description sandbox approval :=
 ContextObservation.sandbox_summary sandbox approval "完全访问" (fun limited=>
  match KernelDomain.sandbox_access limited with KernelDomain.ReadOnly=>"只读"|KernelDomain.WorkspaceWrite=>"工作目录内可写"end).
Definition network_description sandbox approval :=
 ContextObservation.sandbox_summary sandbox approval "允许" (fun limited=>
  if KernelDomain.sandbox_network limited then "允许"else"受限").
Definition task_context id snapshot :=
 settings<-ContextObservation.task_settings id snapshot;;
 let project:=KernelDomain.settings_project settings in
 let sandbox:=KernelDomain.settings_sandbox settings in
 let approval:=KernelDomain.settings_approval settings in
 Some(CommittedContext project (bind project(fun id=>option_map project_name(find_project id snapshot)))
   (KernelDomain.settings_workspace settings)(KernelDomain.settings_guidance settings)
   (filesystem_description sandbox approval)
   (network_description sandbox approval)(approval_description snapshot approval)).
Definition context_guidance_root context := string_field "workspace"(Guidance.json(context_guidance context)).
Definition context_guidance_revision context := string_field "revision"(Guidance.json(context_guidance context)).
Definition context_instructions context := guidance_instructions(context_guidance context).

Record task_operation := TaskOperation {
 operation_id : N; operation_tool : string; operation_call_id : string;
 operation_stage : string; operation_status : string; operation_arguments : option json;
 operation_human : bool; operation_directory : option string; operation_environment : option string;
 operation_reviewer : option string
}.
Definition observe_operation snapshot value :=
 id<-natural_field "operation_id" value;;tool<-string_field "tool" value;;
 call_id<-string_field "call_id" value;;stage<-string_field "stage" value;;
 status<-string_field "status" value;;human<-bool_field "awaitingHuman" value;;
 let workspace:=bind(field "context" value)(field "workspace") in
 let directory:=bind workspace (string_field "primary_root") in
 let environment:=bind workspace (string_field "environment") in
 let reviewer:=bind(bind(field "reviewer" value)(field "profile"))KernelCodec.parse_profile in
 Some(TaskOperation id tool call_id stage status (bind(field "call" value)(field "arguments"))
  human directory environment(option_map(fun profile=>ContextObservation.profile_label(Observation.catalog snapshot)profile)reviewer)).
Definition task_operations id snapshot :=
 bind(World.find_task id snapshot)(list_field(observe_operation snapshot)"operations").
Definition operation_awaiting_approval operation :=
 String.eqb "approval_pending"(operation_stage operation).
Definition pending_approvals operations := filter operation_awaiting_approval operations.

Record task_worktree := TaskWorktree {
 worktree_status : string; worktree_caption : string; worktree_source : string;
 worktree_root : option string; worktree_message : string
}.
Definition worktree_status_caption status := match status with
 |"creating"=>"正在创建工作区…"
 |"creating_archived"=>"正在创建工作区以完成归档…"
 |"ready"=>"工作区已就绪"
 |"create_failed"=>"工作区创建失败"
 |"archiving"=>"正在归档工作区…"
 |"archived"=>"工作区已归档"
 |"archive_failed"=>"工作区归档失败"
 |_=>"" end.
Definition observe_worktree value :=
 status<-string_field "status" value;;source<-string_field "source_root" value;;
 root<-field "root" value;;message<-string_field "message" value;;
 Some(TaskWorktree status(worktree_status_caption status)source(as_string root)message).
Definition task_workspace id snapshot :=
 bind(World.find_world "worktrees" "task_id" id snapshot)observe_worktree.

Record task_details := TaskDetails {
 task_detail_model : string; task_detail_reasoning : string;
 task_detail_queued : list string
}.
Definition observe_task_details value :=
 model<-string_field "model" value;;reasoning<-string_field "reasoning" value;;
 queued<-list_field (fun value=>option_map KernelDomain.content_text(Images.parse_content value)) "queued_messages" value;;
 Some(TaskDetails model reasoning queued).
Definition task_details_for id snapshot :=
 bind(World.find_task id snapshot)observe_task_details.
Definition observed_side_parent := natural_field "side_parent".
Definition task_side_parent snapshot task :=
 value<-World.find_task task snapshot;;
 observed_side_parent value.
Definition task_side_return_status snapshot task :=
 value<-World.find_task task snapshot;;
 string_field "side_return_status" value.
Definition side_children snapshot parent :=
 let observe value:=entry<-observe_task value;;Some (task_id entry, observed_side_parent value) in
 option_map (fun entries=>map fst (filter (fun entry=>same_id (Some parent) (snd entry)) entries))
   (bind (World.task_rows snapshot) (traverse observe)).
Definition task_timeline id snapshot :=
 value<-World.find_task id snapshot;;
 option_map(Audit.retained 0)(array_field "history" value).

Definition board_value snapshot := field "board" snapshot.
Definition card_link_stage task snapshot :=
 value<-World.find_task task snapshot;;
 bind(string_field "card_link_stage" value)BoardParameters.stage.

Inductive generation := Idle | Generating | GenerationFailed(reason:string).
Definition observe_generation value := match string_field "status" value with
 |Some "idle"=>Some Idle|Some "running"=>Some Generating
 |Some "failed"=>option_map GenerationFailed(string_field "reason" value)|_=>None end.
Definition generation_caption generation := match generation with
 |Idle=>""|Generating=>"正在生成。原始请求已保存；本次生成完成前不能编辑或移动任务。"
 |GenerationFailed reason=>reason end.
Definition generation_status generation := match generation with
 |Idle=>"idle"|Generating=>"running"|GenerationFailed _=>"failed" end.
Record card := ObservedCard {
 card_id : N; card_identifier : string; card_title : string; card_description : string;
 card_stage : BoardDomain.board_stage; card_priority : BoardDomain.priority;
 card_revision : N; card_pinned : bool; card_archived : bool; card_activity : string;
 card_project : option N; card_owner : BoardDomain.owner; card_labels : list string;
 card_updated : N; card_start_error : string; card_generation : generation;
 card_attachments : list Attachments.attachment; card_task : option N;
 card_deletable : bool
}.
Definition observe_card value :=
 id<-natural_field "card_id" value;;identifier<-string_field "identifier" value;;
 title<-string_field "title" value;;description<-string_field "description" value;;
 stage<-bind(string_field "status" value)BoardParameters.stage;;
 priority<-bind(string_field "priority" value)BoardParameters.priority;;
 revision<-natural_field "revision" value;;pinned<-bool_field "pinned" value;;archived<-bool_field "archived" value;;
 activity<-string_field "activity" value;;project<-bind(string_field "project" value)BoardParameters.optional_project;;
 owner<-bind(string_field "assignee" value)BoardParameters.owner;;labels<-list_field as_string "labels" value;;
 updated<-bind(string_field "updated_at" value)parse_natural;;start_error<-string_field "start_error" value;;
 generation<-bind(field "enrichment" value)observe_generation;;
 attachments<-list_field Attachments.decode_attachment "attachments" value;;task<-id_field "task_id" value;;
 deletable<-bind(field "capabilities" value)(bool_field "delete");;
 Some(ObservedCard id identifier title description stage priority revision pinned archived activity project owner labels
  updated start_error generation attachments task deletable).
Definition board_cards snapshot := bind(board_value snapshot)(list_field observe_card "cards").
Definition find_card id snapshot := value<-board_value snapshot;;
 bind(World.find_world "cards" "card_id" id value)observe_card.
Definition ticket_workflow snapshot id :=
 World.find_world "ticket_workflows" "card_id" id snapshot.
Definition find_workflow_instance snapshot id :=
 World.find_world "workflow_instances" "instance_id" id snapshot.
Definition ticket_instance snapshot id :=
 bind (bind (ticket_workflow snapshot id) (natural_field "instance_id")) (find_workflow_instance snapshot).
Definition workflow_instance_skipped_tasks value :=
 match field "definition" value,string_field "entrance" value with
 |Some definition,Some entrance=>GraphAuthoring.workflow_unreachable_tasks definition [entrance]
 |_,_=>[]end.
Definition workflow_instance_status value :=
 match string_field "state" value with
 |Some "completed"=>match workflow_instance_skipped_tasks value with
   |[]=>"已完成"|_=>"已完成 · 有任务未执行" end
 |Some "blocked"=>"已阻塞"|_=>"进行中" end.
Definition card_activity_from (task_at instance_at:N->option json) card:=
 match instance_at (card_id card) with
 |Some instance=>workflow_instance_status instance
 |None=>
 let name:=card_activity card in
 if String.eqb name "completed" then
  match bind(card_task card)task_at with
  |Some task=>if flag "has_assistant_reply" task
    then "对话已完成"else "对话已就绪"
  |None=>"" end
 else value_or "未开始"
 (option_map snd(find(fun entry=>String.eqb name(fst entry))
 [("generating","生成中");("draft_failed","生成失败");("queued","排队中");("working","工作中");
  ("evaluating","评估推理等级");("compacting","整理上下文");("awaiting_approval","等待授权");
  ("failed","运行失败");("interrupted","已中断");("paused","已暂停");("archived","会话已归档")]))
 end.
Definition board_task_lookup snapshot id := World.find_task id snapshot.
Definition board_instance_lookup snapshot :=
 let ticket_at:=World.indexed_lookup "ticket_workflows" "card_id" snapshot in
 let instance_at:=World.indexed_lookup "workflow_instances" "instance_id" snapshot in
 fun id=>ticket<-ticket_at id;; instance<-natural_field "instance_id" ticket;; instance_at instance.
Definition card_activity_label snapshot :=
 card_activity_from (board_task_lookup snapshot) (board_instance_lookup snapshot).
Definition card_owner_label snapshot owner:=match owner with
|BoardDomain.Unassigned=>"未分配"|BoardDomain.Self=>"我"
|BoardDomain.ProfileOwner key=>match ModelSelection.observed_profile snapshot key with
 |Some profile=>ContextObservation.profile_label(ModelSelection.selectable_profiles(Observation.catalog snapshot))profile
 |None=>"模型 "++key++" 不可用"end end.
Definition card_project_name (project_at:N->option project) selected := match selected with
 |Some id=>match project_at id with
  |Some project=>project_name project|None=>"项目 #"++show_natural id++" 不可用"end|None=>""end.
Definition ordered_cards snapshot :=
 value<-board_value snapshot;;order<-list_field natural "order" value;;
 traverse (World.indexed_lookup "cards" "card_id" value) order.
Definition visible_card_values snapshot selection now :=
 values<-ordered_cards snapshot;;
 Some(BoardFilter.apply_in_world selection now values snapshot).
Definition visible_cards snapshot selection now :=
 values<-visible_card_values snapshot selection now;;traverse observe_card values.
Definition display_cards (cards:list card) := List.app (filter card_pinned cards) (filter(fun value=>negb(card_pinned value))cards).
Definition archived_cards snapshot := option_map(filter card_archived)(board_cards snapshot).
Definition count_working snapshot selection now :=
 option_map(fun cards=>N.of_nat(List.length cards))
  (visible_card_values snapshot (BoardFilter.set_tab "working" selection) now).
Record board_settings := BoardSettings { board_automatic : bool; board_draft_profile : string }.
Definition board_configuration snapshot :=
 value<-board_value snapshot;;automatic<-bool_field "automatic" value;;
 profile<-string_field "draft_profile" value;;Some(BoardSettings automatic profile).

Record graph_node := GraphNode { node_key : string; node_task : N }.
Record graph_action := GraphAction { action_target : string; action_message : json }.
Record graph_rule := GraphRule { rule_key : string; rule_source : string; rule_actions : list graph_action }.
Record graph_receipt := GraphReceipt {
 receipt_source : N; receipt_target : N; receipt_rule : string; receipt_reply : json
}.
Record graph := ObservedGraph {
 graph_id : N; graph_name : string; graph_work : option N;
 graph_nodes : list graph_node; graph_rules : list graph_rule; graph_receipts : list graph_receipt
}.
Definition observe_graph_node value :=
 key<-string_field "key" value;;task<-natural_field "task_id" value;;Some(GraphNode key task).
Definition observe_graph_action value :=
 target<-string_field "target" value;;message<-field "message" value;;Some(GraphAction target message).
Definition observe_graph_rule value :=
 key<-string_field "key" value;;source<-string_field "source" value;;
 actions<-list_field observe_graph_action "actions" value;;Some(GraphRule key source actions).
Definition observe_graph_receipt value :=
 source<-natural_field "source" value;;target<-natural_field "target" value;;
 rule<-string_field "rule" value;;reply<-field "reply" value;;Some(GraphReceipt source target rule reply).
Definition observe_graph value :=
 id<-natural_field "graph_id" value;;name<-string_field "name" value;;work<-id_field "work_id" value;;
 nodes<-list_field observe_graph_node "nodes" value;;rules<-list_field observe_graph_rule "rules" value;;
 receipts<-list_field observe_graph_receipt "receipts" value;;Some(ObservedGraph id name work nodes rules receipts).
Definition graphs snapshot := list_field observe_graph "graphs" snapshot.
Definition find_graph id snapshot := bind(World.find_world "graphs" "graph_id" id snapshot)observe_graph.
Definition graph_endpoint value name :=
 option_map node_task(find(fun node=>String.eqb name(node_key node))(graph_nodes value)).
