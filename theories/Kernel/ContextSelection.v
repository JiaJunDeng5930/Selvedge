From Stdlib Require Import String Ascii List Bool NArith.
From Selvedge.Foundation Require Import Json JsonObjects.
From Selvedge.Foundation Require ModelWire OptionList.
From Selvedge.Kernel Require Import Domain Codec Conversation Numbers ContextTypes ContextUpdates.
Import ListNotations.
Open Scope string_scope.
Open Scope N_scope.

Inductive portable_role := PortableUser | PortableAssistant.
Record portable_message := PortableMessage { portable_speaker : portable_role; portable_text : string }.
Inductive artifact :=
| PortableArtifact (first : portable_message) (rest : list portable_message)
| NativeArtifact (scope_head : ascii) (scope_tail : string) (first : json) (rest : list json).

Definition portable_message_json (message : portable_message) :=
 JObject [("role", JString (match portable_speaker message with PortableUser => "user" | PortableAssistant => "assistant" end));
          ("content", JString (portable_text message))].
Definition decode_portable_message (value : json) : option portable_message :=
 match string_field "role" value, string_field "content" value with
 | Some "user", Some text => Some (PortableMessage PortableUser text)
 | Some "assistant", Some text => Some (PortableMessage PortableAssistant text)
 | _, _ => None end.
Definition decode_portable_messages := OptionList.traverse decode_portable_message.
Definition decode_artifact (value : json) : option artifact :=
 match string_field "format" value, field "items" value with
 | Some "portable", Some (JArray (first :: rest)) =>
   match decode_portable_message first, decode_portable_messages rest with
   | Some message, Some messages => Some (PortableArtifact message messages)
   | _, _ => None end
 | Some "native", Some (JArray (first :: rest)) =>
   match string_field "scope" value with
   | Some (String head tail) => Some (NativeArtifact head tail first rest)
   | _ => None end
 | _, _ => None end.
Definition artifact_items (value : artifact) :=
 match value with PortableArtifact first rest => map portable_message_json (first :: rest)
 | NativeArtifact _ _ first rest => first :: rest end.
Definition artifact_format (value : artifact) :=
 match value with PortableArtifact _ _ => "portable" | NativeArtifact _ _ _ _ => "native" end.
Definition artifact_json (value : artifact) := JObject
 (List.app [("format", JString (artifact_format value)); ("items", JArray (artifact_items value))]
  match value with PortableArtifact _ _ => []
  | NativeArtifact head tail _ _ => [("scope", JString (String head tail))] end).
Definition consumes (value : artifact) (scope : string) :=
 match value with PortableArtifact _ _ => true | NativeArtifact head tail _ _ => String.eqb (String head tail) scope end.
Inductive selection :=
| Original
| Replacement (source_length : N) (replacement : artifact) (tracked_context : list json).
Definition select_event (position : N) (scope : string) (message : json) (previous : selection) :=
 if String.eqb (text_default "role" message "") "context_replacement" then
 let content := value_or_null "content" message in
 match natural_field "source_length" content, decode_artifact content, array_field "tracked_context" content with
 | Some source, Some value, Some tracked =>
   if (source <=? position) && consumes value scope
   then Replacement source value tracked
   else previous
 | _, _, _ => previous end
 else previous.
Fixpoint latest (messages : list json) (scope : string) (position : N) (previous : selection) :=
 match messages with [] => previous | message :: rest => latest rest scope (N.succ position) (select_event position scope message previous) end.

Definition parts_text (parts : list json) :=
 fold_right (fun part rest => String.append (Conversation.provider_part_text part) rest) "" parts.
Definition readable_context (value : json) : list json :=
 let item := Selvedge.Kernel.Domain.provider_value value in
 match string_field "type" item with
 | Some "message" => [JObject [("role", value_or_null "role" item); ("content", JString (parts_text (array_default "content" item)))]]
 | Some "reasoning" => [JObject [("role", JString "assistant"); ("content", JString (parts_text (array_default "summary" item)))]]
 | _ => [] end.
Definition scoped_message (scope : string) (message : json) :=
 match string_field "role" message with
 | Some "context_replacement" => []
 | Some "model_context" =>
   let value := value_or_null "content" message in
   if String.eqb (text_default "type" value "") "provider_receipt" &&
      negb (String.eqb scope "") && String.eqb (text_default "scope" value "") scope then
      [JObject [("role", JString "model_context"); ("content", Selvedge.Kernel.Domain.provider_value value)]]
   else readable_context value
 | _ => [message] end.
Definition scoped_messages (messages : list json) (scope : string) := flat_map (scoped_message scope) messages.
Definition image_parts (value : json) :=
 let parts := match value with JArray parts => parts | _ => array_default "content" value end in
 filter (fun part => String.eqb (text_default "type" part "") "image") parts.
Definition reasoning_configuration (message : json) :=
 String.eqb (text_default "role" message "") "task_context" &&
 String.eqb (text_default "type" message "") "reasoning_configuration".
Definition fixed_message (message : json) :=
 match string_field "role" message with
 | Some "task_context" =>
   if reasoning_configuration message || String.eqb (text_default "type" message "") "context_change"
   then [] else [message]
 | Some "user" | Some "function_output" | Some "operation_result" =>
   match image_parts (value_or_null "content" message) with
   | [] => []
   | parts => [JObject [("role", JString "user"); ("content", JArray parts)]] end
 | _ => [] end.
Definition fixed (messages : list json) := flat_map fixed_message messages.
Definition retained_messages (messages : list json) :=
 filter (fun message => negb (String.eqb (text_default "role" message "") "context_replacement")) messages.
Definition replacement_prefix source value tracked messages :=
 (tracked ++ fixed (firstn (N.to_nat source) messages) ++ artifact_items value)%list.
Definition assemble (selected : selection) (messages : list json) (scope : string) :=
 match selected with
 | Original => scoped_messages messages scope
 | Replacement source value tracked => (replacement_prefix source value tracked messages ++
   scoped_messages (skipn (N.to_nat source) messages) scope)%list end.
Definition target_messages (messages : list json) (scope : string) := assemble (latest messages scope 0 Original) messages scope.
Definition portable_messages_from (selected : selection) (messages : list json) :=
 match selected with
 | Original => messages
 | Replacement source value tracked => (replacement_prefix source value tracked messages ++
   retained_messages (skipn (N.to_nat source) messages))%list end.
Definition portable_messages messages := portable_messages_from (latest messages "" 0 Original) messages.
Definition history_json (owner : N) (history : list message) := map (Codec.message_json owner) history.
Definition record_call_output (outputs : ModelWire.Calls.t) (message : message) :=
 match message with
 | FunctionOutput identity _ _ | FunctionProgress identity _ _ _ | InheritedCall _ identity _ _
 | OperationResult _ (Call identity _ _ _) _ _ | ForkReceipt _ (Call identity _ _ _) _ =>
   ModelWire.Calls.add identity outputs
 | _ => outputs end.
Definition call_outputs (history : list message) :=
 fold_left record_call_output history ModelWire.Calls.empty.
Definition has_output (history : list message) (id : string) :=
 ModelWire.Calls.mem id (call_outputs history).
Definition is_invocation (message : message) := match message with FunctionCall _ => true | _ => false end.
Definition settled_calls (snapshot whole : list message) :=
 if existsb is_invocation snapshot then
   let outputs := call_outputs whole in
   forallb (fun message => match message with
     | FunctionCall invocation => ModelWire.Calls.mem (call_id invocation) outputs
     | _ => true end) snapshot
 else true.
(* A replacement removes this prefix from provider input. Its call outputs must
   therefore occur inside the same prefix, rather than only in a later suffix. *)
Definition closed_prefix (history : list message) := settled_calls history history.
Definition portable (summary : string) := PortableArtifact
 (PortableMessage PortableUser ("Task continuation summary (fallible; original records remain available through read_task):" ++ String (Ascii.ascii_of_nat 10) summary)) [].
Definition tracked_introductions (history : list message) :=
 map (fun value => Codec.message_json 0 (ContextObservation (Introduce value)))
   (ContextUpdates.bindings history).
(* The replacement record is appended after its captured prefix. Its immutable
   baseline is derived at that boundary, before any intervening suffix changes. *)
Definition record (history : list message) (value : artifact) := ContextReplacement
 (JObject ([("source_length", number (N.of_nat (List.length history)));
            ("tracked_context", JArray (tracked_introductions history))] ++
   match artifact_json value with JObject fields => fields | _ => [] end)%list).
Definition history_extends (snapshot current : list message) :=
 (* Owner is a projection parameter, not part of an individual task's history.
    Both sides use the same owner when comparing that task's captured prefix. *)
 let source := history_json 0 snapshot in
 Nat.leb (List.length source) (List.length current) &&
 JsonObjects.equivalent (JArray source) (JArray (firstn (List.length source) (history_json 0 current))).
Definition adoption_messages (snapshot : list message) (candidate : artifact) (current : list message) :=
 if history_extends snapshot current then [record snapshot candidate] else [].
Definition append_adoption (current appended : list message) :=
 match appended with [] => current | _ => (current ++ appended)%list end.
Definition adopt (snapshot : list message) (candidate : artifact) (current : list message) :=
 append_adoption current (adoption_messages snapshot candidate current).
