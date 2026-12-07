From Stdlib Require Import String List Bool NArith FSets.FMapAVL Structures.OrderedTypeEx.
From Selvedge.Foundation Require Import Json Numbers TextJson JsonObjects CallWire ModelWire.
From Selvedge.Adapters Require Import Common ProviderCatalog OutputObservations.
From Selvedge.Programming Require Import AdapterResult.
Import ListNotations.
Open Scope string_scope.
Open Scope N_scope.

Inductive provider_output := ToolCall (invocation : CallWire.admitted CallWire.callback_argument_nesting)
  | ContextItem (members : list (string * json)) (markdown_fences : OutputObservations.fences).
Definition encode_output scope index value := match value with
  | ToolCall invocation => ModelWire.encode (ModelWire.call invocation)
  | ContextItem members markdown_fences => match scope with
    | Some consumer => ModelWire.encode (ModelWire.context index [
        ("type",JString "provider_receipt");("scope",consumer);("item",JObject members);
        ("markdown_fences",OutputObservations.encode_fences markdown_fences)])
    | None => OutputObservations.provider_observation index members markdown_fences end end.
Definition message_part part := is_object part &&
  ((String.eqb (str part "type") "output_text" && is_text (get part "text")) ||
   (String.eqb (str part "type") "refusal" && is_text (get part "refusal"))).
Definition parse_output (profile item : json) (observations : OutputObservations.fences) : outcome provider_output :=
  if negb (is_object item) then reject "Provider returned an invalid output item"
  else if String.eqb (str item "type") "function_call" then
    if account profile && negb (JsonObjects.equivalent (get item "namespace") (JString local_tool_namespace))
      then reject "ChatGPT returned a function call outside the local tool namespace"
    else match CallWire.from_text CallWire.callback_argument_nesting
      (str item "call_id") (str item "name") (str item "arguments") with
    | Some invocation => Accepted (ToolCall invocation)
    | None => reject "Provider returned a malformed function call" end
  else if String.eqb (str item "type") "message" then
    if String.eqb (str item "role") "assistant" && is_array (get item "content") &&
       forallb message_part (items (get item "content")) then Accepted (ContextItem (object_fields item) observations)
    else reject "Provider returned an unsupported assistant message"
  else if existsb (String.eqb (str item "type")) ["reasoning";"compaction"] then
    Accepted (ContextItem (object_fields item) [])
  else reject ("Unsupported provider output type: " ++ display_field item "type").
Fixpoint output_items profile scope values observations coordinates index reversed : outcome (list json) :=
  match values,observations with
  | value :: rest,markdown_fences :: remaining =>
    let coordinate := match coordinates with [] => index | first :: _ => nat_value first end in
    match parse_output profile value markdown_fences with
    | Accepted parsed => output_items profile scope rest remaining (tl coordinates) (index + 1)
        (encode_output scope coordinate parsed :: reversed)
    | Rejected code message => Rejected code message
    end
  | _,_ => Accepted (rev reversed)
  end.
Definition output source :=
  match array_field "output" source,
    ArgumentDeclaration.decode (ArgumentDeclaration.Array OutputObservations.fences_declaration)
      (get source "markdown_observations") with
  (* Provider output and its host observations share the same map order. *)
  | Some values,Some observations => render_outcome JArray
      (output_items (get source "profile") (field "receipt_scope" source)
        values observations (items (get source "output_indices")) 0 [])
  | _,_ => err "Completed response requires output and Markdown fence observations" end.

Module CompletedItems := FMapAVL.Make OrderedTypeEx.N_as_OT.
Record response_stream := ResponseStream {
  output_started : bool;
  completed_items : CompletedItems.t json;
  next_completed_index : N
}.
Definition empty_stream := ResponseStream false (CompletedItems.empty json) 0.
Definition with_output_started started state :=
  ResponseStream started state.(completed_items) state.(next_completed_index).
Definition remember_completed index value state :=
  ResponseStream true (CompletedItems.add index value state.(completed_items))
    (N.max state.(next_completed_index) (N.succ index)).

Inductive stream_action := Continue | TextDelta (index : N) (value : string)
  | Terminal (output indices : json) | StreamFailure (message : string) (recoverable : bool).
Definition encode_action (action : stream_action) := success (JObject
  (match action with
  | Continue => [("action",JString "continue")]
  | TextDelta index value => [("action",JString "delta");("text",JString value);("index",number index)]
  | Terminal output indices => [("action",JString "terminal");("output",output);("output_indices",indices)]
  | StreamFailure message recoverable => [("action",JString "failure");("message",JString message);
      ("recoverable",JBool recoverable)] end)).
Definition conflicts_at state index value :=
  match CompletedItems.find index state.(completed_items) with
  | Some previous => negb (JsonObjects.equivalent previous value)
  | None => false
  end.
Definition exposed event state := with_output_started
  (state.(output_started) || (is_text (get event "type") &&
    (contains_text ".delta" (str event "type") || String.eqb (str event "type") "response.output_item.added"))) state.
Definition terminal_action event state :=
  let output := get (get event "response") "output" in
  match output with
  | JArray (_ :: _) => Terminal output (JArray [])
  | _ => match CompletedItems.elements state.(completed_items) with
    | [] => Terminal output (JArray [])
    | values => Terminal (JArray (map snd values)) (JArray (map (fun entry => number (fst entry)) values))
    end
  end.
Definition step (event : json) (state : response_stream) : response_stream * stream_action :=
  let state := exposed event state in let kind := str event "type" in
  if String.eqb kind "response.output_text.delta" then
    (state, match wire_natural (get event "output_index") with
      | Some index => if is_text (get event "delta") then TextDelta index (str event "delta") else Continue
      | None => Continue end)
  else if String.eqb kind "response.output_item.done" then
    let value := get event "item" in
    match wire_natural (get event "output_index"), is_object value with
    | Some index, true =>
      if conflicts_at state index value then
        (with_output_started true state,StreamFailure "Provider returned conflicting completed output items" false)
      else (remember_completed index value state,Continue)
    | _, _ => (state,StreamFailure "Provider returned an invalid completed output item" false) end
  else if String.eqb kind "response.completed" then
    (state,if String.eqb (str (get event "response") "status") "completed" then terminal_action event state
      else StreamFailure "Terminal model response is not completed" false)
  else if existsb (String.eqb kind) ["error";"response.failed";"response.incomplete"] then
    let problem:=if String.eqb kind "error" then event else get (get event "response") "error" in
    let code:=str problem "code" in
    let message:=if existsb (fun prefix=>String.prefix prefix code) ["invalid_image";"image_";"unsupported_image"]
      then "模型未能读取图片。请尝试将图片另存为 PNG 或 JPEG 后重新上传。"
      else if String.eqb kind "response.incomplete" then "模型回复没有完成。你可以继续对话或重新发送。"
      else "模型未能完成回复。请重试。如果只有带图的消息失败，请另存并重新上传图片。" in
    (state,StreamFailure message
      (negb state.(output_started) && negb (String.eqb kind "response.incomplete") &&
       String.eqb code "context_length_exceeded"))
  else (state,Continue).

Definition codex_event (event : json) (state : response_stream) : json :=
  let kind := str event "type" in
  (* Codex SSE permits item events without a coordinate. These events are
     delivered in sequence. Explicit coordinates still go through admission. *)
  if (String.eqb kind "response.output_item.done" || String.eqb kind "response.output_text.delta") &&
     negb (has event "output_index") then set event "output_index" (number state.(next_completed_index))
  else if String.eqb kind "response.completed" then
    let response := get event "response" in
    if is_text (get response "id") && negb (String.eqb (str response "id") "") then
      let response := if has response "status" then response else set response "status" (JString "completed") in
      let response := if has response "output" then response else set response "output" (JArray []) in
      set event "response" response
    else event
  else if String.eqb kind "error" && negb (has event "code") then
    set event "code" (get (get event "error") "code")
  else event.

Record provider_stream := ProviderStream {
  use_codex_events : bool;
  compacting_context : bool;
  response : response_stream
}.
Definition begin_stream source :=
  (ProviderStream (boolean_field source "account") (boolean_field source "compaction") empty_stream,JNull).
Definition provider_event (session : provider_stream) event :=
  if session.(use_codex_events) then codex_event event session.(response) else event.
Definition advance_stream (session : provider_stream) (event : json) :=
  let '(next,action) := step (provider_event session event) session.(response) in
  let action := if session.(compacting_context) then
    match action with TextDelta _ _ => Continue | _ => action end else action in
  (ProviderStream session.(use_codex_events) session.(compacting_context) next,encode_action action).
