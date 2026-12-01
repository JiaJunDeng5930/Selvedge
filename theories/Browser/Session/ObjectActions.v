From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers.
From Selvedge.Features Require Domain.
From Selvedge.Programming Require Import Schema.
From Selvedge.Kernel Require Import Commands.
From Selvedge.Generated Require Commands.
From Selvedge.Features Require Domain.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity.
From Selvedge.Programming Require Import Resource.
From Selvedge.Browser.Session Require Import Services.
From Selvedge.Interaction Require CommandAssessment CardDecisions ObjectDecisions.
From Selvedge.Interaction.Experience Require Read.
From Selvedge.Browser.Session Require State Speech.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.
Module G := Selvedge.Generated.Commands.
Module Decisions := ObjectDecisions.

Inductive operation := NativeCommand(command:State.public_command)
| Destination(target:route) | Editor(owner:editor) | SideConversation(task:N)
| InspectCard(card:N).
Inductive status := Available | InFlight | Unavailable(reason:string).
Record action := Action {
 action_key:string; action_label:string; action_operation:operation;
 action_confirmation:option(string*route); action_status:status
}.
Definition command value := match action_operation value with
|NativeCommand command=>Some command
|SideConversation task=>decode_command command_specs(G.encode(G.Cmd_open_side_conversation(G.Build_open_side_conversation task None None)))
|_=>None end.
Definition local key label operation := Action key label operation None Available.
Definition native key label confirmation (generated : G.proposal) :=
 option_map(fun command=>Action key label(NativeCommand command)confirmation Available)
  (decode_command command_specs(G.encode generated)).
Definition singleton {A} (value:option A) := match value with Some value=>[value]|None=>[]end.
Definition confirmation_destination subject := match subject with
|ProjectActions _=>Projects |CardActions _=>Board |GraphActions _=>Graphs
|TaskActions task=>Conversation task end.
Definition confirmation_caption snapshot subject (caption:string) :=
 let name:=match subject with
 |ProjectActions id=>option_map Read.project_name(Read.find_project id snapshot)
 |CardActions id=>option_map Read.card_title(Read.find_card id snapshot)
 |GraphActions id=>option_map Read.graph_name(Read.find_graph id snapshot)
 |TaskActions id=>option_map Read.task_title(Read.find_task id snapshot)
 end in
 match name with Some name=>(caption++"「"++name++"」")%string|None=>caption end.
Definition from_decision label_confirmation subject value :=
 native (Decisions.decision_key value) (Decisions.decision_label value)
  (option_map (fun caption=>(label_confirmation caption,confirmation_destination subject))
    (Decisions.decision_confirmation value))
  (Decisions.decision_proposal value).
Definition add_to_board_key := "board/add".
Definition open_board_card_key := "board/card".
Definition menu_label subject := match subject with
 |TaskActions _=>"对话操作"|ProjectActions _=>"项目操作"
 |CardActions _=>"卡片操作"|GraphActions _=>"任务图操作" end.
Definition fork_label := "创建对话分支".
Definition task_fork_action task := local "fork" fork_label (Editor(Fork task)).
Definition task_board_action snapshot task :=
 match Read.board_cards snapshot with
 |None=>[]
 |Some cards=>match find(fun card=>Read.same_id (Read.card_task card) (Some task))cards with
  |Some card=>[local open_board_card_key "打开关联卡片" (InspectCard(Read.card_id card))]
  |None=>[local add_to_board_key "添加到看板" (Editor(CardForConversation task))] end
 end.
Definition declarations snapshot clock subject :=
 if Decisions.subject_exists snapshot subject then
 let commands := flat_map (fun value=>singleton(from_decision (confirmation_caption snapshot subject) subject value))
   (Decisions.decisions snapshot clock subject) in
 match subject with
 |TaskActions id=>local "compact" "压缩上下文"(Editor(Compact id))::
  (commands++[local "side" "新建侧边对话"(SideConversation id)])
 |ProjectActions id=>local "edit" "编辑项目"(Editor(Project(Some id)))::commands
 |CardActions id=>local "edit" "编辑卡片"(Editor(Card(Some id)))::commands
 |GraphActions id=>local "edit" "Edit task graph"(Editor(graph_editor(Some id)None))::commands
 end else [].
Definition choice_key selected : string := match selected with
|CardDecisions.MoveTo(CardDecisions.EndOfStage stage)=>("move/"++Domain.stage_name stage)%string
|CardDecisions.MoveTo(CardDecisions.BeforeCard _ target _)=>("before/"++show_natural target)%string
|CardDecisions.LinkTo task=>("link/"++show_natural(CardDecisions.target_task task))%string end.
Definition choice_label selected : string := match selected with
|CardDecisions.MoveTo(CardDecisions.EndOfStage stage)=>("移至"++Domain.stage_label stage)%string
|CardDecisions.MoveTo(CardDecisions.BeforeCard _ _ title)=>("移到「"++title++"」之前")%string
|CardDecisions.LinkTo task=>CardDecisions.target_title task end.
Definition choice_caption snapshot selected :=
 let label:=choice_label selected in
 match selected with
 |CardDecisions.LinkTo task=>match Read.card_link_stage (CardDecisions.target_task task) snapshot with
  |Some stage=>(label++" · 预计进入 "++Domain.stage_label stage)%string|None=>label end
 |_=>label end.
Definition choice_declaration snapshot opportunity now selected :=
 native(choice_key selected)(choice_caption snapshot selected)None(CardDecisions.proposal opportunity now selected).
Definition find_choice snapshot clock card decision key :=
 opportunity<-CardDecisions.observe snapshot card;;
 now<-clock;;
 selected<-find(fun candidate=>String.eqb key(choice_key candidate))(CardDecisions.choices decision opportunity);;
 choice_declaration snapshot opportunity now selected.
Definition speech_command_obstruction (command:State.public_command) (s:State.state) :=
 let source:=encode_command command in
 if String.eqb (text "op" source) "archive" then
   bind (natural_field "task_id" source) (fun task=>Speech.archive_obstruction task (Speech.current (State.speech_state s)))
 else None.
Definition availability (s:State.state) value :=match command value with
|None=>match action_operation value with
 |Editor (Card (Some card))=>match State.card_change_obstruction card s with
   |Some reason=>Unavailable reason|None=>Available end
 |_=>Available end
|Some command=>if State.pending_command command s || State.operation_decision_pending command s then InFlight
 else match speech_command_obstruction command s,State.card_command_obstruction command s with
 |Some reason,_ | _,Some reason=>Unavailable reason
 |None,None=>if Services.connected(State.service_state s)then Available
   else Unavailable "Connect to continue" end end.
Definition observe s value :=Action(action_key value)(action_label value)(action_operation value)
 (action_confirmation value)(availability s value).
Definition delete_card_obstruction snapshot (accepted:State.public_command) :=
 let source:=encode_command accepted in
 if String.eqb (text "op" source) "delete_card" then
   match bind (natural_field "card_id" source) (fun id=>Read.find_card id snapshot) with
   |Some card=>if Read.card_deletable card then None
     else Some "正在执行的对话或工作流结束后，才能删除这张卡片。"
   |None=>Some "这张卡片已不存在。" end
 else None.
Definition delete_project_obstruction snapshot (accepted:State.public_command) :=
 let source:=encode_command accepted in
 if String.eqb (text "op" source) "delete_project" then
   match bind (natural_field "project_id" source) (fun id=>Read.find_project id snapshot) with
   |Some project=>Read.project_delete_reason snapshot project
   |None=>Some "这个项目已不存在。" end
 else None.
Definition observe_in snapshot s value :=
 let obstruction command:=match delete_project_obstruction snapshot command with
 |Some reason=>Some reason|None=>delete_card_obstruction snapshot command end in
 match bind (command value) obstruction with
 |None=>observe s value
 |Some reason=>Action(action_key value)(action_label value)(action_operation value)
   (action_confirmation value)(Unavailable reason) end.
Definition items snapshot s subject :=map(observe_in snapshot s)(declarations snapshot(State.now s)subject).
Definition task_control_applies (task:Read.task) key :=
 match key with
  |"interrupt"=>Read.task_working task
  |"unfreeze"=>String.eqb(Read.task_status task)"frozen"
  |"freeze"=>String.eqb(Read.task_status task)"active"
  |"stop"=>String.eqb(Read.task_status task)"active" && Read.task_working task
  |"archive"=>negb(String.eqb(Read.task_status task)"archived")
  |"restore_task"=>Read.task_archived task
  |_=>true end.
Definition task_status_decisions task :=
 filter (fun value =>
   let key := Decisions.decision_key value in
   task_control_applies task key &&
   negb (String.eqb (Read.task_status task) "frozen" && String.eqb key "interrupt"))
   (Decisions.task_decisions (Read.task_id task)).
Definition task_status_labels task := map Decisions.decision_label (task_status_decisions task).
Definition task_status_items s task :=
 map (observe s) (flat_map (fun value => singleton
   (from_decision (fun caption => caption) (TaskActions (Read.task_id task)) value)) (task_status_decisions task)).
Definition task_menu_actions (task:Read.task) (actions:list action) :=
 filter (fun value=>task_control_applies task (action_key value)) actions.
Definition card_action_applies snapshot (card:Read.card) (value:action) :=
 let editable:=negb(Read.card_archived card) in
 match action_key value with
 |"edit"|"pin"=>editable
 |"run"=>editable && match Read.card_task card,Read.ticket_workflow snapshot (Read.card_id card),Read.card_owner card with
   |None,Some _,_|None,None,Domain.ProfileOwner _=>true
   |_,_,_=>false end
 |"regenerate"=>editable && match Read.board_configuration snapshot with
   |Some settings=>negb(String.eqb(Read.board_draft_profile settings)"")
   |None=>true end
 |_=>true end.
Definition menu_items snapshot s subject :=
 let actions:=items snapshot s subject in
 match subject with
 |TaskActions id=>match Read.find_task id snapshot with
  |Some task=>map(observe s)(task_board_action snapshot id)++task_menu_actions task actions
  |None=>[]end
 |CardActions id=>match Read.find_card id snapshot with
   |Some card=>filter (card_action_applies snapshot card) actions
   |None=>[]end
 |_=>actions end.
Definition active_decision s subject := match State.layers(State.navigation_state s),subject with
|layer::_,CardActions card=>match State.layer_panel layer with
 |State.CardDecisionPanel source decision=>if N.eqb source card then Some decision else None
 |_=>None end
|_,_=>None end.
Definition resolve snapshot s subject key :=
 let matching:=fun value=>String.eqb key(action_key value)in
 if String.eqb key add_to_board_key || String.eqb key open_board_card_key then
  option_map(observe s)
  match subject with
  |TaskActions task=>if Decisions.subject_exists snapshot subject then find matching (task_board_action snapshot task) else None
  |_=>None end
 else match subject,active_decision s subject with
 |CardActions card,Some decision=>option_map(observe s)(find_choice snapshot(State.now s)card decision key)
 |_,_=>option_map(observe_in snapshot s)(find matching (declarations snapshot(State.now s)subject))end.

Definition observed_decision state task value :=
 option_map (observe state) (from_decision (fun caption=>caption) (TaskActions task) value).
Definition return_action snapshot state task :=
 action<-bind (Decisions.return_decision snapshot task) (observed_decision state task);;
 let inactive label reason:=Action (action_key action) label (action_operation action)
   (action_confirmation action) (Unavailable reason) in
 Some (match action_status action,Read.task_side_return_status snapshot task with
 |InFlight,_=>action
 |_,Some "ready"=>action
 |_,Some "returned"=>inactive "已追加 · 暂无新内容" "有新的侧边内容时可以再次追加。"
 |_,Some "empty"=>inactive "暂无内容可追加" "侧边对话有内容后即可追加。"
 |_,_=>inactive (action_label action) "暂时无法读取可追加的侧边内容。"
 end).
Definition approval_action state task operation allow :=
 observed_decision state task (Decisions.approval_decision task operation allow).
Definition cancellation_action state task operation :=
 observed_decision state task (Decisions.cancellation_decision task operation).
Definition worktree_retry_action snapshot state task :=
 bind (Decisions.worktree_retry_decision snapshot task) (observed_decision state task).
Definition reading_actions snapshot state task :=
 flat_map (fun value=>singleton(observed_decision state task value))(Decisions.reading_decisions snapshot task).
