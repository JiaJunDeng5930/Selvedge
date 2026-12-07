From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers TextJson.
From Selvedge.Kernel Require Import Conversation.
From Selvedge.Kernel Require History.
From Selvedge.Interaction Require Import Codec.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.

Definition speech message := existsb(String.eqb(value_or ""(Conversation.json_message_role message)))["user";"assistant";"monitored_output"].
Definition hidden message := String.eqb(text "role" message)"speech_delegation_receipt".
Definition user_interruption message :=
 if String.eqb (text "role" message) "error"
 then Selvedge.Kernel.Domain.read_user_interruption (text "content" message) else None.
Definition interrupted message := match user_interruption message with Some _=>true|None=>false end.
Definition execution_error message := String.eqb (text "role" message) "error" && negb (interrupted message).
Definition failed message :=
 let decision:=text "decision"(value_or JNull(field "content" message))in
 flag "is_error" message || execution_error message ||
 (existsb(String.eqb(text "role" message))["approval_record";"hook_record";"after_record"] &&
  existsb(String.eqb decision)["deny";"failed"]).
Inductive group := Spoken(entry:nat*json) | Activity(first:nat*json)(rest:list(nat*json)).
Definition entries g := match g with Spoken entry=>[entry]|Activity first rest=>first::rest end.
Definition prepend index message tail :=
 if hidden message then tail else if speech message then Spoken(index,message)::tail else
 match tail with Activity first rest::tail=>Activity(index,message)(first::rest)::tail
 |tail=>Activity(index,message)[]::tail end.
Fixpoint groups index messages := match messages with []=>[]|message::rest=>prepend index message(groups(S index)rest)end.
Fixpoint latest_failure (entries:list(nat*json)) : option nat := match entries with []=>None|(index,message)::rest=>
 match latest_failure rest with Some index=>Some index|None=>if failed message then Some index else None end end.
Definition attention entries := match latest_failure entries with None=>0%N|Some index=>N.of_nat(S index)end.
Definition operation_count (entries:list(nat*json)) := List.length(filter(fun entry=>String.eqb(text "role"(snd entry))"function_call")entries).
Fixpoint retained index messages := match messages with []=>[]|message::rest=>
 if hidden message then retained(S index)rest else (index,message)::retained(S index)rest end.

(** Grouping changes disclosure boundaries, never event order or payloads. *)
Theorem grouping_preserves_events : forall messages index,
 flat_map entries(groups index messages)=retained index messages.
Proof.
 induction messages as [|message rest IH];intros index;simpl;auto.
 unfold prepend. destruct(hidden message);auto.
 destruct(speech message);simpl;rewrite ?IH;auto.
 destruct(groups(S index)rest)as [|g tail]eqn:Tail;simpl in *.
 - now rewrite <-IH,Tail.
 - destruct g;simpl in *;now rewrite <-IH,Tail.
Qed.

Open Scope string_scope.

(** Internal context contributes to execution and to the audit, but it is not
    an event a reader needs to follow the conversation. *)
Definition readable_activity message :=
 failed message || interrupted message ||
 match text "role" message with
 |"function_call"|"function_output"|"operation_result"|"tool_receipt"
 |"approval_record"|"fork_result"|"inherited_call"|"context_replacement"=>true
 |"task_context"=>String.eqb (text "type" message) "environment_notice" &&
   negb (String.eqb (text "content" message) "")
 |_=>false end.
Definition reading_group (value:group) :=
 match value with
 |Spoken _=>[value]
 |Activity first rest=>match filter (fun entry=>readable_activity(snd entry)) (first::rest) with
   |[]=>[]|entry::tail=>[Activity entry tail] end
 end.
Definition reading_groups index messages := flat_map reading_group (groups index messages).
Definition has_reading messages :=
 existsb (fun message=>negb (hidden message) && (speech message || readable_activity message)) messages.

(** Audit faces retain the admitted event. *)
Inductive kind := ToolInvocation | ToolResult | Reasoning | ContextChange
 | PermissionDecision | Diagnostic | TaskRelation.
Definition kind_of message := match text "role" message with
 |"function_call"=>ToolInvocation
 |"function_output"|"operation_result"|"tool_receipt"|"after_record"=>ToolResult
 |"reasoning_record"=>Reasoning|"approval_record"|"hook_record"=>PermissionDecision
 |"error"=>Diagnostic|"fork_result"|"inherited_call"=>TaskRelation|_=>ContextChange end.
Definition call_name message := text "name" (value_or JNull (field "content" message)).
Definition approval_outcome message := value_or JNull (field "content" message).
Definition approval_title message := match text "decision" (approval_outcome message) with
 |"allow"=>"已批准"|"deny"=>"已拒绝"|"failed"=>"审批失败"|_=>"审批记录"end.
Definition approval_fields message :=
 if String.eqb (text "role" message) "approval_record" then
 let call:=value_or JNull (field "call" message) in
 let arguments:=value_or JNull (field "arguments" call) in
 Some (filter (fun entry=>negb (String.eqb (snd entry) ""))
  [("命令",text "command" arguments);("申请理由",text "justification" arguments);
   ("审批说明",text "reason" (approval_outcome message))]) else None.
Definition title message := match text "role" message with
 |"function_call"=>call_name message|"function_output"=>"Tool output"
 |"operation_result"=>text "tool" message
 |"tool_receipt"=>text "name" (value_or JNull (field "call" message))
 |"error"=>if interrupted message then "执行已停止" else "执行错误"
 |"reasoning_record"=>"Reasoning: "++text "effort" (value_or JNull (field "content" message))
 |"hook_record"=>"Tool permission check"
 |"approval_record"=>approval_title message
 |"after_record"=>"Tool result processing"|"fork_result"=>"Task fork"
 |"inherited_call"=>"调用由父任务处理"
 |"context_replacement"=>"Context compacted"|"model_context"=>"Model activity"
 |"task_context"=>"Execution environment"
 |_=>"Activity" end.
Record face := Face { face_occurrence:N; face_kind:kind; face_title:string; face_source:json }.
Definition native_fork_invocation receipt message :=
 String.eqb (text "role" message) "function_call" &&
 match string_field "call_id" receipt,
   string_field "id" (value_or JNull (field "content" message)),
   string_field "name" (value_or JNull (field "content" message)) with
 |Some receipt_id,Some invocation_id,Some name=>
   String.eqb receipt_id invocation_id && String.eqb name "fork_task"
 |_,_,_=>false end.
Definition fork_result_source history message :=
 if String.eqb (text "role" message) "function_output" &&
    String.eqb (text "receipt_kind" message) "fork_result" &&
    existsb (native_fork_invocation message) history
 then Codec.replace "role" (JString "fork_result") message else message.
Definition faces history values := map (fun entry=>
 let source:=fork_result_source history (snd entry) in
 Face (N.of_nat (fst entry)) (kind_of source) (title source) source) values.
Definition result_detail message := (if flag "is_error" message then "Error" else "Result")++"
"++
 render_json (value_or JNull (field "content" message)).
Definition detail message := match text "role" message with
 |"function_call"=>call_name message++"
"++
   render_json (value_or JNull (field "arguments" (value_or JNull (field "content" message))))
 |"function_output"=>result_detail message
 |"inherited_call"=>text "content" message
 |"fork_result"=>"Task fork · call "++text "call_id" message++"\n"++
   render_json (value_or JNull (field "content" message))
 |"operation_result"=>text "tool" message++"
"++result_detail message
 |"tool_receipt"=>text "name" (value_or JNull (field "call" message))++"
"++result_detail message
 |"hook_record"|"after_record"|"model_context"=>render_json (value_or JNull (field "content" message))
 |"error"=>match user_interruption message with
    |Some Selvedge.Kernel.Domain.ContextInterrupted=>"已停止读取上下文，消息尚未发给模型。"
    |Some Selvedge.Kernel.Domain.ModelInterrupted=>"已停止等待模型回复。"
    |Some Selvedge.Kernel.Domain.ReasoningInterrupted=>"已停止评估推理强度，消息尚未发给模型。"
    |None=>match field "content" message with Some (JString value)=>value|_=>title message end
    end
 |"context_replacement"=>"Context compacted; original conversation retained."
 |"task_context"=>text "content" message
 |_=>title message end.
Definition summary history values :=
 match latest_failure values with
 |Some occurrence=>match find (fun entry=>Nat.eqb occurrence (fst entry)) values with
   |Some entry=>let source:=fork_result_source history (snd entry) in
     if existsb (String.eqb (text "role" source)) ["error";"approval_record"]
     then title source else "Failed: "++title source
   |None=>"执行错误" end
 |None=>match filter (fun entry=>String.eqb (text "role" (snd entry)) "function_call") values with
   |[entry]=>"Tool call: "++call_name (snd entry)
   |_::_::_=>Numbers.show_nat (operation_count values)++" tool calls"
   |[]=>match rev values with
     |[]=>"Activity"|entry::_=>title (fork_result_source history (snd entry)) end
   end
 end.
Definition disclosed (group:N) (values:list(N*N*bool)) (attention:N) :=
 match find (fun entry=>let '(id,_,_):=entry in N.eqb group id) values with
 |Some (_,_,expanded)=>expanded|None=>negb (N.eqb attention 0) end.
