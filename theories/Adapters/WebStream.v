From Stdlib Require Import String List Bool NArith Ascii.
From Selvedge.Foundation Require ByteStrings.
From Selvedge.Adapters Require Import WebCommon ProviderCatalog.
Import ListNotations.
Open Scope string_scope.
Open Scope N_scope.

Record stream_state := StreamState {
  pending : string; event_data : list string; event_bytes : N; event_name : string;
  after_cr : bool }.
Record stream_work := StreamWork { current : stream_state; frames : list json; stream_error : string }.
Definition write_state state := JObject [("pending",JString state.(pending));
  ("data",JArray (map JString state.(event_data)));("size",number state.(event_bytes));
  ("name",JString state.(event_name));("after_cr",JBool state.(after_cr))].
Definition work_json work := success (JObject ([("state",write_state work.(current));
  ("frames",JArray work.(frames))] ++ optional (negb (String.eqb work.(stream_error) "")) "error" (JString work.(stream_error)))).
Definition stream_fail work message := StreamWork work.(current) work.(frames) message.
Definition leading_space value := match value with String character rest =>
  if Ascii.eqb character " "%char then rest else value | _ => value end.
(* SSE fields end at the first colon. A field without a colon has an empty
   value; this includes the bare "event" and "data" fields. *)
Fixpoint field_parts (line : string) : string * string := match line with
  | EmptyString => ("", "")
  | String first rest => if Ascii.eqb first ":"%char then ("", leading_space rest)
      else let '(name,value) := field_parts rest in (String first name,value) end.

Definition normalized_name value := if String.eqb value "" then "message" else value.
Definition emit_frame state := match state.(event_data) with [] => [] | _ =>
  [JObject [("event",JString state.(event_name));("data",JString (String.concat "
" state.(event_data)))]] end.
Definition process_line (line : string) (work : stream_work) maximum :=
  let state := work.(current) in
  let work := StreamWork (StreamState line state.(event_data) state.(event_bytes) state.(event_name) false) work.(frames) work.(stream_error) in
  if String.eqb line "" then StreamWork (StreamState "" [] 0 "message" false)
    (List.app work.(frames) (emit_frame state)) work.(stream_error)
  else let cleared := StreamState "" state.(event_data) state.(event_bytes) state.(event_name) false in
  let '(name,part) := field_parts line in
  if String.eqb name "event" then
    let size := state.(event_bytes) + N.of_nat (String.length line) + 1 in
    if size <=? maximum then StreamWork
      (StreamState "" state.(event_data) size (normalized_name part) false) work.(frames) ""
    else stream_fail work "SSE event exceeds the configured limit"
  else if String.eqb name "data" then
    let size := state.(event_bytes) + N.of_nat (String.length part) + 1 in
    if size <=? maximum then StreamWork
      (StreamState "" (List.app state.(event_data) [part]) size state.(event_name) false) work.(frames) ""
    else stream_fail work "SSE event exceeds the configured limit"
  else StreamWork cleared work.(frames) "".
Definition set_after_cr work value := let state := work.(current) in
  StreamWork (StreamState state.(pending) state.(event_data) state.(event_bytes) state.(event_name) value)
    work.(frames) work.(stream_error).
Definition carriage_return := String (ascii_of_nat 13) EmptyString.
(* A reversed local line buffer makes each scalar transition linear in its UTF-8
   width. Overflow never splits a scalar into malformed output bytes. The
   serialized state contains only the actual pending text, never a second counter. *)
Definition scan_character maximum (buffer : (list ascii * N) * stream_work) (character : N * string) :=
  let '(reversed,bytes,work) := buffer in let character := snd character in
  if negb (String.eqb work.(stream_error) "") then buffer
  else if work.(current).(after_cr) && String.eqb character "
" then (reversed,bytes,set_after_cr work false)
  else let work := set_after_cr work false in
  if String.eqb character "
" || String.eqb character carriage_return then
    let line := String.string_of_list_ascii (List.rev_append reversed []) in
    let next := set_after_cr (process_line line work maximum) (String.eqb character carriage_return) in
    if String.eqb next.(stream_error) "" then ([],0,next) else (reversed,bytes,next)
  else let bytes := bytes + N.of_nat (String.length character) in
    let reversed := fold_left (fun result byte => byte::result) (list_ascii_of_string character) reversed in
    let next := if bytes <=? maximum then work else stream_fail work "SSE line exceeds the configured limit" in
    (reversed,bytes,next).
Definition scan chunk reversed bytes work maximum :=
  fold_left (scan_character maximum) chunk (reversed,bytes,work).

Definition sse_step_characters (state : stream_state) (chunk : string) (maximum : N) :=
  let initial := StreamWork state [] "" in
    let reversed := fold_left (fun result byte => byte::result) (list_ascii_of_string state.(pending)) [] in
    match Utf8.chunks chunk with
    | None => err "Invalid ChatGPT Web JSON source"
    | Some characters =>
    let '(reversed,_,work) := scan characters reversed (N.of_nat (String.length state.(pending))) initial maximum in
    let pending := String.string_of_list_ascii (List.rev_append reversed []) in
    let state := work.(current) in
    work_json (StreamWork (StreamState pending state.(event_data) state.(event_bytes) state.(event_name) state.(after_cr)) work.(frames) work.(stream_error)) end.

Definition line_pieces := ByteStrings.split_separators ["010"%char; "013"%char].

Definition append_span maximum (work : stream_work) (span : string) :=
 if String.eqb span "" then Some work
 else let state := work.(current) in
 let line := state.(pending) ++ span in
 if N.of_nat (String.length line) <=? maximum then
   Some (StreamWork (StreamState line state.(event_data) state.(event_bytes) state.(event_name) false)
     work.(frames) work.(stream_error))
 (* DEFENSE: On an oversized line the original scan retains exactly through
    the first scalar that exceeds the budget, including that scalar. *)
 else None.

Definition end_line maximum (work : stream_work) (separator : ascii) :=
 if work.(current).(after_cr) && Ascii.eqb separator "010"%char then set_after_cr work false
 else set_after_cr (process_line work.(current).(pending) work maximum) (Ascii.eqb separator "013"%char).

Definition scan_piece maximum (prior : option stream_work) (piece : string * option ascii) :=
 match prior with
 | None => None
 | Some work =>
   if String.eqb work.(stream_error) "" then
     match append_span maximum work (fst piece) with
     | None => None
     | Some added => Some (match snd piece with
       | None => added
       | Some separator => end_line maximum added separator
       end)
     end
   else Some work
 end.

Definition sse_step (state : stream_state) (chunk : string) (maximum : N) :=
 if Utf8.well_formed chunk then
   match fold_left (scan_piece maximum) (line_pieces chunk) (Some (StreamWork state [] "")) with
   | Some work => work_json work
   | None => sse_step_characters state chunk maximum
   end
 else err "Invalid ChatGPT Web JSON source".

Fixpoint trim_chunks (values : list (N * string)) := match values with
  | [] => [] | item::rest => if Utf8.whitespace (fst item) then trim_chunks rest else values end.
Definition trim_header value := match Utf8.chunks value with
  | Some chunks =>
    Utf8.render_chunks (List.rev (trim_chunks (List.rev (trim_chunks chunks))))
  | None => value end.
Fixpoint content_type_prefix source := match source with EmptyString => EmptyString
  | String first rest => if Ascii.eqb first ";"%char then EmptyString else String first (content_type_prefix rest) end.
Definition headers version content_type :=
  if negb (is_null version || String.eqb (text version) "chatgpt-web.v1")
  then err "ChatGPT Web protocol version does not match v1"
  else if is_null content_type then success (JString "sse")
  else match ProviderCatalog.lower_ascii (trim_header (content_type_prefix (text content_type))) with
    | "application/json" => success (JString "json") | "text/event-stream" => success (JString "sse")
    | _ => err "ChatGPT Web did not return JSON or SSE" end.
