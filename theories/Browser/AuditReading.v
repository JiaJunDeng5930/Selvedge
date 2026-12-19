From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers.
From Selvedge.Foundation Require TextJson.
From Selvedge.Foundation Require Utf8.
From Selvedge.Kernel Require Import Conversation Streams.
From Selvedge.Kernel Require ReadingIndex.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity Origin CodeSource Audit.
From Selvedge.Interaction Require HistoryWindow TaskHistory.
From Selvedge.Interaction.Experience Require Read.
From Selvedge.Browser Require Import DocumentPublication DocumentState Documents ToolAppearance.
From Selvedge.Programming Require Import Graphics.
From Selvedge.Interaction.Interactive Require Import Types State.
From Selvedge.Browser.Interactive Require Render.
From Selvedge.Browser.Scene Require Import Surface.
From Selvedge.Browser.Presentation Require Import Roles.
From Selvedge.Browser.Scene Require Import Model.
From Selvedge.Browser.Presentation Require Import Information.
Import ListNotations.
Open Scope string_scope.
Module S := Selvedge.Browser.Scene.Surface.
Module R := Selvedge.Browser.Presentation.Roles.
Module M := Selvedge.Browser.Scene.Model.
Record actions (Action:Type) := ReadingActions {
 reading_disclosure:N->N->N->bool->Action;
 reading_interactive:Types.input->Action;
 reading_retained:string->bool->Action
}.
Arguments ReadingActions {Action}.
Arguments reading_disclosure {Action}.
Arguments reading_interactive {Action}.
Arguments reading_retained {Action}.
Definition control {A} key label (input:A) :=
 S.Node key "conversation/control" label R.Button
  (S.Activate (M.Control key label M.Secondary input M.Available)) [].
Definition fact {A} key value : S.node A := S.Node key "conversation/fact" "" R.Content (S.Fact value) [].
Definition is_monitored_output message := String.eqb (text "role" message) "monitored_output".
Definition monitored_source message :=
 if is_monitored_output message then bind (field "origin" message) (natural_field "producer_task")
 else None.
Definition source_for namespace task occurrence message :=
 match (if is_monitored_output message then None
   else bind (field "origin" message) Origin.decode_origin) with
 |Some origin=>CodeSource.Generated namespace task origin true
 |None=>CodeSource.Message task occurrence end.
Definition history_target namespace task occurrence message:=
 NavigationIdentity.task_view_key(NavigationIdentity.PrimaryTask task)
  (CodeSource.source_key(source_for namespace task occurrence message)).
Definition scope_meaning {A} view (meaning:S.meaning A) :=
 match meaning with S.Graphic drawing=>S.Graphic (Graphics.map_keys (NavigationIdentity.task_view_key view) drawing)
 |_=>meaning end.
Fixpoint in_view {A} view (node:S.node A) : S.node A :=
 let 'S.Node key semantic label role meaning children:=node in
 S.Node (NavigationIdentity.task_view_key view key) semantic label role (scope_meaning view meaning)
  (map (in_view view) children).
Definition attachments {A} (on_interactive:Types.input->A) context retained interactive source :=
 match source with
 |CodeSource.Generated namespace viewer origin closed=>
   let document:=Documents.Document viewer origin "" closed in
   fold_right (fun block rest=>
     match Documents.code_identity_for_document namespace document block.(block_owner) retained with
     |Some identity=>S.map_node on_interactive (Render.fence_for identity block (Documents.environment context false))::rest
     |None=>rest end) [] interactive.(blocks)
 |_=>[] end.
Definition reading {A} source value retained : S.meaning A :=
 match source with
 |CodeSource.Generated namespace viewer origin closed=>
   if Origin.interactive_origin origin then
   match Documents.document_stamp namespace (Documents.Document viewer origin value closed) retained with
   |Some stamp=>S.PublishedText (DocumentPublication.PublishedDocument
      (document_namespace stamp) (document_viewer stamp) (document_origin stamp)
      (document_epoch stamp) (document_source stamp) (document_ending stamp))
   |None=>S.RichText source value end else S.RichText source value
 |_=>S.RichText source value end.
Definition returned_side_text world task message : option string :=
 match string_field "role" message, array_field "content" message with
 |Some "user", Some (first::attachments) =>
   raw<-string_field "text" first;;
   let prefix:=Conversation.side_return_prefix in
   let suffix:=Conversation.side_return_suffix in
   if String.prefix prefix raw then
     let start:=String.length prefix in
     let body_length:=(String.length raw - start - String.length suffix)%nat in
     if String.eqb (String.substring (start + body_length)%nat (String.length suffix) raw) suffix then
       value<-TextJson.parse_json (String.substring start body_length raw);;
       source<-natural_field "side_task_id" value;;
       parent<-natural_field "parent_task_id" value;;
       messages<-array_field "messages" value;;
       let ancestors:=value_or [] (bind (DocumentState.find_task task world) (array_field "lineage")) in
       if N.eqb parent task ||
          existsb (fun value=>match natural value with Some id=>N.eqb parent id|None=>false end) ancestors then
         let lines:=flat_map (fun item=>
           let role:=Conversation.json_message_role item in
           match role, Conversation.json_message_text item with
           |Some "user",Some content=>["**用户**";content]
           |Some "assistant",Some content=>["**助手**";content]
           |Some "error",Some _=>["**" ++ Audit.title item ++ "**";Audit.detail item]
           |_,_=>[] end) messages in
         let label:=("**从侧边对话 #"++show_natural source++" 追加**")%string in
         Some (String.concat "

" (label::
           (match lines with []=>["已追加执行上下文。"]|_=>lines end) ++
           [value_or "" (Conversation.public_markdown (JArray attachments))])%list)
       else None
     else None
   else None
 |_,_=>None end.
Definition speech {A} action context retained interactive task occurrence message : S.node A :=
 let source:=source_for (context_namespace context) task occurrence message in
 let key:=CodeSource.source_key source in
 let returned:=returned_side_text (context_world context) task message in
 let spoken:=String.eqb (value_or "" (string_field "role" message)) "speech_transcript" in
 S.Node key (match returned with Some _=>"side-return/"|None=>if spoken then
   if String.eqb (value_or "" (string_field "speaker" message)) "assistant" then "voice-reply/" else "voice-user/"
   else "message/"end ++ show_natural occurrence) "Message"
  (match returned with Some _=>R.Activity|None=>
   if Selvedge.Kernel.Domain.json_message_assistant message ||
    String.eqb (value_or "" (Conversation.json_message_role message)) "assistant"
   then R.AssistantMessage else R.UserMessage end)
  (reading source (value_or (value_or "" (Conversation.json_message_text message))
    returned) retained)
  (attachments action context retained interactive source).
Definition group_with_reading {A} (action:actions A) context retained interactive task disclosures history observed (entry:Audit.group) : S.node A :=
 match entry with
 |Audit.Spoken (occurrence,message)=>speech action.(reading_interactive) context retained interactive task (N.of_nat occurrence) message
 |Audit.Activity first rest=>let entries:=first::rest in
   let identity:=value_or (N.of_nat (fst first)) (natural_field "group" observed) in
   let attention:=value_or (Audit.attention entries) (natural_field "attention" observed) in
   let disclosure:=(4 * identity + 3)%N in
   let expanded:=Audit.disclosed disclosure disclosures attention in
   let key:="task/"++show_natural task++"/activity/"++show_natural identity in
   let summary:=match string_field "group_summary" observed with
    |Some summary=>summary
    |None=>Audit.summary history entries end in
   S.Node key ("activity/"++show_natural identity) summary R.Activity
    (S.ActivityContent expanded (Audit.faces history entries))
    [S.Node (key++"/disclosure") "activity-disclosure" summary R.Button
      (S.Activate (M.Control "disclosure" summary M.Secondary
        (action.(reading_disclosure) task disclosure attention (negb expanded)) M.Available)) []]
 end.
Definition preview_source context output part :=
 let task:=Streams.output_task output in
 match DocumentState.find_task task (context_world context) with
 |Some record=>match bind (field "model_pending" record) (fun pending=>bind (string_field "mode" pending) Origin.decode_mode) with
   |Some mode=>CodeSource.Generated (context_namespace context) task
      (Origin.OutputOrigin task (Streams.output_operation output) part mode) false
   |None=>CodeSource.StreamingPart task (Streams.output_operation output) part end
 |None=>CodeSource.StreamingPart task (Streams.output_operation output) part end.
Definition preview_node {A} retained source value (children : list (S.node A)) : S.node A :=
 S.Node (CodeSource.source_key source) "generated-output" "Agent output" R.AssistantMessage
  (reading source value retained) children.
Definition preview {A} action context retained interactive output part : S.node A :=
 let '(ordinal,value):=part in let source:=preview_source context output ordinal in
 preview_node retained source value (attachments action context retained interactive source).
Definition retained_part {A} (action:actions A) context retained interactive stamp : list (S.node A) :=
 let identity:=DocumentState.document_identity stamp in
 let source:=CodeSource.Generated (document_namespace stamp) (document_viewer stamp) (document_origin stamp) false in
 let visible:=negb (document_archived stamp) || document_revealed stamp in
 let notice:=if document_archived stamp then "未完成显示已收起" else
   match document_ending stamp with Interrupted=>"回复已中断，仅在本次会话保留"|_=>"输出同步中（仅在本次会话保留）" end in
 List.app [S.Node (identity++"/unfinished-notice") "unfinished-notice" notice R.Content S.Region
   (List.app [fact (identity++"/unfinished-label") notice]
    (List.app (if document_archived stamp then
      [control (identity++"/archived-source") (if visible then "收起源码" else "展开源码")
        (action.(reading_retained) identity true)] else [])
     [control (identity++"/dismiss-unfinished") "关闭未完成回复" (action.(reading_retained) identity false)]))]
 (if visible then [S.Node identity "generated-output" "Interrupted output" R.AssistantMessage (reading source (document_source stamp) retained)
   (attachments action.(reading_interactive) context retained interactive source)] else []).
Definition task_messages_in world task :=
 value_or [] (option_map (items "history") (DocumentState.find_task task world)).
Definition task_messages context task := task_messages_in (context_world context) task.
Definition has_history context task :=
 Audit.has_reading (task_messages context task).
Definition history_card_address index level := (4 * N.of_nat index + level)%N.
Definition history_card_control {A} (action:actions A) task key label index level (default:bool) disclosures :=
 let address:=history_card_address index level in
 let open_card:=Audit.disclosed address disclosures (if default then 1%N else 0%N) in
 (open_card,M.Control key label M.Secondary (action.(reading_disclosure) task address 0%N (negb open_card)) M.Available).

Definition tool_definition context task (name:string) :=
 let named:=fun tool=>String.eqb name (text "name" tool) in
 match find named (items "tools" (context_world context)) with
 |Some tool=>Some tool
 |None=>bind (DocumentState.find_task task (context_world context))
    (fun task_record=>find named (items "tools" task_record)) end.
Definition call_face context task name command id status :=
 let '(label,argument,symbol,icon):=
   if String.eqb name "bash" then
     (name,command,ToolAppearance.shell_symbol command,None)
   else match ToolAppearance.native_symbol name with
   |Some symbol=>(if String.eqb name "fork_task" then "创建对话分支" else name,"",symbol,None)
   |None=>match tool_definition context task name with
     |Some tool=>match bind (field "source" tool) (string_field "name"),
                       bind (field "source" tool) (string_field "server") with
       |Some remote,Some _=>(remote,"","plug",string_field "icon" tool)
       |_,_=>(name,"","task-tool",None) end
     |None=>(name,"","task-tool",None) end end in
 S.TaskToolFace task id label argument symbol icon status.
Definition call_status approval (running failed : bool) :=
 match approval with
 |Some ReadingIndex.ApprovalDenied=>S.ToolApprovalDenied
 |Some ReadingIndex.ApprovalFailed=>S.ToolApprovalFailed
 |None=>if running then S.ToolRunning else if failed then S.ToolFailed else S.ToolQuiet
 end.
Definition invocation_face context task (invocation:TaskHistory.invocation) :=
 let failed:=value_or false (option_map (fun result=>Audit.failed(snd result)) (TaskHistory.invocation_result invocation)) in
 let source:=snd (TaskHistory.invocation_entry invocation) in
 let command:=text "command" (value_or JNull (field "arguments" (value_or JNull (field "content" source)))) in
 call_face context task (Audit.call_name source) command (TaskHistory.invocation_id invocation)
   (call_status (TaskHistory.invocation_approval invocation) (TaskHistory.invocation_running invocation) failed).
Definition observed_call_face context task raw :=
 name<-string_field "name" raw;;
 id<-string_field "id" raw;;
 let operation:=if flag "latest" raw then
   task_record<-DocumentState.find_task task (context_world context);;
   find (fun operation=>String.eqb id (text "call_id" operation)) (items "operations" task_record)
   else None in
 Some (call_face context task name (text "command" raw) id
   (call_status (Selvedge.Kernel.Domain.approval_disposition raw)
     (TaskHistory.operation_running operation) (flag "failed" raw))).

Definition result_text (entry:TaskHistory.entry) :=
 let source:=snd entry in
 let contents:=value_or JNull (field "content" source) in
 match string_field "stdout" contents,string_field "stderr" contents with
 |Some stdout,Some stderr=>
   let failure:=text "message" (value_or JNull (field "error" contents)) in
   String.concat "
" (filter (fun line=>negb(String.eqb line "")) [stdout;stderr;failure])
 |_,_=>match contents with JString output=>output | value=>TextJson.render_json value end end.
Definition invocation_details (invocation:TaskHistory.invocation) :=
 match TaskHistory.invocation_result invocation with
 |Some result=>match TaskHistory.invocation_receipt invocation with
   |Some receipt=>result_text result++"

执行回执
"++result_text receipt
   |None=>result_text result end
 |None=>"" end.

Definition tool_card {A} (action:actions A) context task disclosures invocation : S.node A :=
 let index:=fst(TaskHistory.invocation_entry invocation) in
 let face:=invocation_face context task invocation in
 let key:="tool-call/"++show_nat index in
 let '(expanded,toggle):=history_card_control action task key (S.task_tool_label face) index 2%N false disclosures in
 S.Node key "tool-call" (S.task_tool_label face) R.Content
   (S.TaskHistoryCard (S.TaskToolCallCard face (if expanded then invocation_details invocation else "")) expanded toggle) [].

Definition latest_tool (calls:list TaskHistory.invocation) := hd_error (rev calls).

Definition reading_at index (facts:ReadingIndex.Positions.t json) :=
 value_or JNull (ReadingIndex.lookup (N.of_nat index) facts).
Definition step_entry step :=
 match step with
 |TaskHistory.Commentary entry|TaskHistory.Supporting entry _=>entry
 |TaskHistory.Tools first _=>TaskHistory.invocation_entry first end.
Definition process_step {A} (action:actions A) context retained interactive task disclosures history facts step : S.node A :=
 let observed:=reading_at (fst (step_entry step)) facts in
 match step with
 |TaskHistory.Commentary entry=>
   let spoken:=speech action.(reading_interactive) context retained interactive task (N.of_nat(fst entry)) (snd entry) in
   S.Node (S.node_key spoken) "task-commentary" (S.node_label spoken) (S.node_role spoken)
     (S.node_meaning spoken) (S.node_children spoken)
 |TaskHistory.Tools first rest=>
   let loaded:=N.of_nat (S (List.length rest)) in
   let count:=N.max loaded (value_or loaded (natural_field "tool_count" observed)) in
   if N.ltb 1 count then
     let calls:=first::rest in
     let index:=value_or (fst (TaskHistory.invocation_entry first))
       (option_map N.to_nat (natural_field "group" observed)) in
     let key:="tool-group/"++show_nat index in
     let face:=match bind (field "group_head" observed) (observed_call_face context task) with
     |Some face=>face
     |None=>invocation_face context task (value_or first (latest_tool calls)) end in
     let label:=S.task_tool_label face in
     let '(expanded,toggle):=history_card_control action task key label index 1%N false disclosures in
     S.Node key "tool-group" label R.Content (S.TaskHistoryCard (S.TaskToolGroupCard face count) expanded toggle)
       (map (tool_card action context task disclosures) calls)
   else tool_card action context task disclosures first
 |TaskHistory.Supporting first rest=>
   group_with_reading action context retained interactive task disclosures history observed (Audit.Activity first rest)
 end.
Definition steps_outside_approval context steps :=
 flat_map (fun step=>match step with
 |TaskHistory.Tools first rest=>
   match filter (fun invocation=>negb (value_or false
    (option_map Read.operation_awaiting_approval
      (bind (TaskHistory.invocation_operation invocation) (Read.observe_operation (context_world context))))))
     (first::rest) with
   |[]=>[]
   |visible::others=>[TaskHistory.Tools visible others] end
 |_=>[step] end) steps.
Definition waiting_for_input task world :=
 value_or false (option_map (fun task => String.eqb (text "phase" task) "waiting_for_input")
   (DocumentState.find_task task world)).
Definition monitored_node {A} context task occurrence message id previous next : S.node A :=
 let title := bind (DocumentState.find_task id (context_world context)) (string_field "title") in
 let author := value_or ("会话 #" ++ show_natural id) title in
 let avatar := value_or "#" (bind title (Utf8.take 1)) in
 let source := CodeSource.Message task occurrence in
 let joins other := value_or false (option_map (N.eqb id) other) in
 S.Node (CodeSource.source_key source) ("message/" ++ show_natural occurrence) author R.MonitoredMessage
   (S.MonitoredText source (N.modulo id 5) author avatar
     (value_or "" (Conversation.json_message_text message)) (joins previous) (joins next)) [].
Definition task_history_node {A} (action:actions A) context retained interactive task disclosures history facts inherited entry : S.node A :=
 match entry with
 |TaskHistory.Speech (index,message)=>match monitored_source message with
   |Some id=>let observed:=reading_at index facts in
     monitored_node context task (N.of_nat index) message id
      (natural_field "previous_sender" observed) (natural_field "next_sender" observed)
   |None=>speech action.(reading_interactive) context retained interactive task (N.of_nat index) message end
 |TaskHistory.Process index steps ended=>
   let visible:=steps_outside_approval context steps in
   let observed:=match steps with []=>JNull|step::_=>reading_at (fst (step_entry step)) facts end in
   let ongoing:=negb (ended || inherited) in
   let paused:=ongoing && value_or false (option_map
     (fun task=>String.eqb (Read.task_status task) "frozen")
     (Read.find_task task (context_world context))) in
   let waiting:=ongoing && waiting_for_input task (context_world context) in
   let running:=ongoing && negb waiting && value_or false
     (option_map (flag "working") (DocumentState.find_task task (context_world context))) in
   let title:=if inherited && negb ended then "来源对话的处理记录" else
     if paused then "处理已暂停" else if waiting then "等待输入" else if running then "处理中…"
     else if flag "interrupted" observed then "处理已停止"
     else if flag "failed" observed then "处理失败" else "处理完成" in
   let key:="task-process/"++show_nat index in
   let '(expanded,toggle):=history_card_control action task key title index 0%N ongoing disclosures in
   let latest:=if running then bind (field "process_head" observed) (observed_call_face context task) else None in
   match steps,visible with
   |_::_,[]=>S.Node key "approval-history-gap" "" R.Decorative S.Region []
   |_,_=>S.Node key key title R.Activity (S.TaskHistoryCard (S.TaskProcessCard running latest) expanded toggle)
    (map (process_step action context retained interactive task disclosures history facts) visible)
   end
 end.
Definition history {A} (action:actions A) context retained interactive view disclosures : list (S.node A) :=
 let task:=NavigationIdentity.task_view_task view in
 let record:=value_or JNull (DocumentState.find_task task (context_world context)) in
 match field "history_evidence" record with
 |None=>[]
 |Some evidence=>
   let messages:=items "history" record in
   let operations:=items "operations" record in
   let side:=match view with NavigationIdentity.PrimaryTask _=>false|NavigationIdentity.SideTask _=>true end in
   let '(source,discussion):=TaskHistory.project_window (N.to_nat (HistoryWindow.start record)) messages operations evidence side in
   let render inherited projected:=map (fun entry=>in_view view
     (task_history_node action context retained interactive task disclosures messages
       (TaskHistory.window_occurrences projected) inherited entry)) (TaskHistory.window_sections projected) in
   let '(spoken,written):=partition (fun entry=>match entry with
     |TaskHistory.Speech (_,message)=>String.eqb (text "role" message) "speech_transcript"
     |_=>false end) (TaskHistory.window_sections discussion) in
   let discussion:=match spoken,written with
   |[],_|_,[]=>render false discussion
   |_,_=>let render_entry entry:=in_view view
       (task_history_node action context retained interactive task disclosures messages
         (TaskHistory.window_occurrences discussion) false entry) in
     List.app (map render_entry written)
       [S.Node (NavigationIdentity.task_view_key view "voice-history") "voice-history"
         ("GPT Live · "++show_nat (List.length spoken)++" 段转写") R.Section S.ContentDisclosure (map render_entry spoken)]
   end in
   match render true source with
   |[]=>discussion
   |source=>S.Node (NavigationIdentity.task_view_key view "side-context") "side-context" "展开来源对话"
       R.Section S.ContentDisclosure source :: discussion
   end
 end.

Definition commentary_process_in record (index : nat) :=
 match field "history_evidence" record with
 |Some evidence=>
   row<-HistoryWindow.lookup (HistoryWindow.start record) (N.of_nat index) (items "rows" evidence);;
   let row:=TaskHistory.window_row false row in
   if String.eqb (text "kind" row) "commentary" then
     option_map (fun process=>(4 * process)%N) (natural_field "process" row)
   else None
 |None=>None
 end.

Inductive reply :=
 | AwaitingReply
 | LiveReply (output:Streams.live_output) (first:N*string) (rest:list(N*string)).
Definition task_reply context task :=
 match current_task_preview context task with
 |Some output=>match Streams.output_parts output with
   |first::rest=>LiveReply output first rest
   |[]=>AwaitingReply
   end
 |None=>AwaitingReply
 end.
Definition reply_nodes {A} (action:actions A) context retained interactive task : list (S.node A) :=
 match task_reply context task with
 |AwaitingReply=>[]
 |LiveReply output first rest=>
   map (preview action.(reading_interactive) context retained interactive output) (first::rest)
 end.
Definition unfinished_nodes {A} (action:actions A) context retained interactive task : list (S.node A) :=
 let '(waiting,ended):=partition (fun stamp=>Documents.same_ending (document_ending stamp) Open)
   (Documents.task_retained_stamps context retained task) in
 let previews:=map (fun stamp=>
   let source:=CodeSource.Generated (document_namespace stamp) (document_viewer stamp) (document_origin stamp) false in
   preview_node retained source (document_source stamp)
     (attachments action.(reading_interactive) context retained interactive source)) (rev waiting) in
 List.app (match flat_map (retained_part action context retained interactive) ended with
 |[]=>[]
 |parts=>[S.Node "unfinished-replies" "unfinished-replies" "未完成回复" R.Content S.Region
   parts]
 end) previews.
Definition task_reading_tail {A} (action:actions A) context retained interactive view : list (S.node A) :=
 let task:=NavigationIdentity.task_view_task view in
 map (in_view view) (List.app (unfinished_nodes action context retained interactive task)
   (reply_nodes action context retained interactive task)).

Fixpoint same_items {A} (equal:A->A->bool) (left right:list A) :=
 match left,right with
 |[],[]=>true
 |item::rest,value::tail=>equal item value && same_items equal rest tail
 |_,_=>false end.
Definition same_reply before after task :=
 match task_reply before task,task_reply after task with
 |AwaitingReply,AwaitingReply=>true
 |LiveReply previous first rest,LiveReply next next_first next_rest=>
   let same_part '(index,source) '(other,following):=
     N.eqb index other && String.eqb source following &&
     String.eqb (CodeSource.source_key (preview_source before previous index))
       (CodeSource.source_key (preview_source after next other)) in
   same_part first next_first && same_items same_part rest next_rest
 |_,_=>false end.
Definition same_retained_reply before after :=
 String.eqb (document_identity before) (document_identity after) &&
 N.eqb (document_epoch before) (document_epoch after) &&
 Documents.same_ending (document_ending before) (document_ending after) &&
 Bool.eqb (document_archived before) (document_archived after) &&
 Bool.eqb (document_revealed before) (document_revealed after) &&
 String.eqb (document_source before) (document_source after).
Definition task_reply_changed before before_retention after after_retention task :=
 negb (same_reply before after task &&
   same_items same_retained_reply (Documents.task_retained_stamps before before_retention task)
     (Documents.task_retained_stamps after after_retention task)).
Definition shared_ui {A} (on_interactive:Types.input->A) context retained interactive : list (S.node A) :=
 fold_right (fun block rest=>match Documents.shared_work context block.(block_owner),
   Documents.publication_identity context block.(block_owner) retained with
 |Some _,Some identity=>S.map_node on_interactive
   (Render.shared_for identity block (Documents.environment context false))::rest
 |_,_=>rest end) [] interactive.(blocks).
