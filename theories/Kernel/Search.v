From Stdlib Require Import String Ascii List Bool NArith.
From Selvedge.Foundation Require Import Json Utf8.
From Selvedge.Kernel Require Import Numbers Domain Codec Conversation Observation State Pagination.
From Selvedge.Kernel Require TaskRegistry WorkspaceUses.
From Selvedge.Interaction.Experience Require Publication.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.
Definition lower_ascii (c : ascii) :=
 match c with
 | Ascii b0 b1 b2 b3 b4 false true false =>
   (* A–Z have low five bits 1–26. Setting bit five preserves every other bit. *)
   if (if b4 then negb (b3 && (b2 || (b1 && b0))) else b0 || b1 || b2 || b3)
   then Ascii b0 b1 b2 b3 b4 true true false else c
 | _ => c end.
(* Reconstruct once after folding, so long admitted transcripts do not require
   one compiler stack frame per byte. *)
Definition lower (s : string) := String.string_of_list_ascii
 (List.rev_append (fold_left (fun acc c => lower_ascii c :: acc) (String.list_ascii_of_string s) []) []).
Fixpoint contains (query text : string) :=
 if String.prefix query text then true else
 match text with EmptyString => false | String _ rest => contains query rest end.
Fixpoint context_prefix (limit : nat) (text : string) : string :=
 match limit, text with
 | S remaining, String _ _ => match Utf8.decode_one text with
   | Some chunk => Utf8.encoded chunk ++ context_prefix remaining (Utf8.remaining chunk)
   | None => "" end
 | _, _ => "" end.
Fixpoint drop_context (count : nat) (text : string) : string :=
 match count with
 | O => text
 | S remaining => match Utf8.decode_one text with
   | Some chunk => drop_context remaining (Utf8.remaining chunk)
   | None => "" end end.
Fixpoint match_offset (query text : string) (offset : nat) : nat :=
 if String.prefix query text then offset else match text with
 | EmptyString => offset
 | String character rest => match_offset query rest
   (if Nat.leb 128 (nat_of_ascii character) && Nat.ltb (nat_of_ascii character) 192 then offset else S offset)
 end.
Definition snippet (query normalized text : string) :=
 context_prefix 320 (drop_context (match_offset query normalized 0 - 80) text).
(* Only an ASCII letter in the already lowered query can match a byte that
   ASCII case folding would change. Other queries scan the original text. *)
Definition normalize_for (query : string) : string -> string :=
 if existsb (fun character=>let code:=nat_of_ascii character in
    Nat.leb 97 code && Nat.leb code 122) (String.list_ascii_of_string query)
 then lower else fun text=>text.
Definition readable (message : message) :=
 let wire := Codec.message_json 0 message in
 match json_message_role wire,as_string (json_message_content wire) with
 | Some role,Some text => if existsb (String.eqb role) ["user";"assistant"] then Some (role,text) else None
 | _,_ => None end.
Fixpoint newer_context (messages : list message) : list (option (string * string) * string) * string :=
 match messages with
 | [] => ([],"")
 | message :: rest => let '(annotated,newer) := newer_context rest in
   match readable message with
   | Some (role,text) =>
     ((Some (role,text),newer) :: annotated,text)
   | None => ((None,newer) :: annotated,newer) end
 end.
Definition scan_message (normalize : string -> string) (query : string) (summary : json)
 (state : N * string * list json) (annotation : option (string * string) * string) :=
   let '(index,before,hits) := state in let '(readable_text,after) := annotation in
   match readable_text with
   | None => (N.succ index,before,hits)
   | Some (role,text) =>
     let normalized := normalize text in
     (N.succ index,text,
      if contains query normalized then
      JObject [("task",summary);("message_index",number index);
       ("role",JString role);("snippet",JString (snippet query normalized text));
       ("before",JString (context_prefix 180 before));("after",JString (context_prefix 180 after))] :: hits else hits)
   end.
Definition history_hits (query : string) (id : N) (task : task) (features : Features.Domain.state) :=
 let '(annotations,_) := newer_context (task_history task) in
 let query := lower query in
 let '(_,_,hits) := fold_left (scan_message (normalize_for query) query (Publication.task_summary id task features)) annotations (0%N,"",[]) in hits.
Definition selected (project work : option N) (id : N) (task : task) (value : world) :=
 (match project with None => true | Some id => match settings_project (task_current_settings task) with Some actual => N.eqb actual id | None => false end end) &&
 (match work with None => true | Some owner => match task_owner id task (world_features value) with Some actual => N.eqb actual owner | None => false end end).
Definition task_hits (query : string) (project work : option N) (id : N) (task : task) (value : world) :=
 if selected project work id task value
 then history_hits query id task (world_features value) else [].
Definition title_hit (query : string) (id : N) (task : task) (features : Features.Domain.state) :=
 if contains (lower query) (lower (Features.Observation.task_title id task features))
 then Some (JObject [("kind", JString "title"); ("task", Publication.task_summary id task features)])
 else None.
Definition title_hits (query : string) (project work : option N) (id : N) (task : task) (value : world) :=
 if selected project work id task value then
   match title_hit query id task (world_features value) with Some hit => [hit] | None => [] end
 else [].
Fixpoint drop_space (chunks : list (N * string)) :=
 match chunks with [] => [] | (scalar,_) :: rest => if Utf8.whitespace scalar then drop_space rest else chunks end.
Definition trim (text : string) := match Utf8.chunks text with
 | None => text | Some chunks => Utf8.render_chunks (rev (drop_space (rev (drop_space chunks)))) end.
Definition valid_length (length : nat) := Nat.leb 1 length && Nat.leb length 240.
Definition valid_query (text : string) :=
 match Utf8.scalar_count (trim text) with Some length => valid_length length | None => false end.
Definition page_remaining (remaining : list json) (after limit : N) :=
 let more := N.ltb limit (N.of_nat (List.length remaining)) in
 State.success (JObject [("hits", JArray (firstn (N.to_nat limit) remaining)); ("after", number after);
  ("has_more", JBool more); ("next_after", if more then number (after+limit)%N else JNull)]).
Definition page (hits : list json) (after limit : N) :=
 page_remaining (if N.leb after (N.of_nat (List.length hits)) then skipn (N.to_nat after) hits else []) after limit.
Definition search_tasks (project : option N) (value : world) : list (N * task) :=
 match project with
 | None => rev (indexed (fun id task => (id,task)) 0 (world_tasks value))
 | Some id =>
   let uses := TaskRegistry.workspace_uses (world_task_registry value) in
   let task_ids := WorkspaceUses.project_tasks id uses in
   let entries := flat_map (fun task_id =>
     match find_task task_id value with Some task => [(task_id,task)] | None => [] end) task_ids in
   rev (TaskRegistry.Ordered.sort entries)
 end.
Definition search (query : string) (project work : option N) (after : N)
 (size : Pagination.size Pagination.search_limit) (include_titles : bool) (value : world) :=
 let limit := proj1_sig size in
 let project_exists := match project with None => true | Some id =>
   match find_project id value with Some entry => negb (project_deleted entry) | None => false end end in
 let work_exists := match work with None => true | Some id =>
   match registry_at id (Features.Domain.feature_works (world_features value)) with Some _ => true | None => false end end in
 if negb project_exists then State.failure "project_not_found" "The project does not exist" else
 if negb work_exists then State.failure "work_not_found" "The Work does not exist" else
 let query := trim query in
 match Utf8.scalar_count query with
 | Some length => if valid_length length then
   let tasks := search_tasks project value in
   let titles := if include_titles then
     flat_map (fun entry => title_hits query project work (fst entry) (snd entry) value) tasks else [] in
   let messages := flat_map (fun entry => task_hits query project work (fst entry) (snd entry) value) tasks in
   page (titles ++ messages) after limit
   else State.failure "invalid_search" "Search requires a query of 1..240 characters"
 | None => State.failure "invalid_search" "Search query must contain valid Unicode" end.
