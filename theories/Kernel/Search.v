From Stdlib Require Import String Ascii List Bool NArith.
From Selvedge.Foundation Require Import Json Utf8.
From Selvedge.Kernel Require Import Numbers Domain Codec Conversation Observation State Pagination.
From Selvedge.Kernel Require TaskRegistry WorkspaceUses.
From Selvedge.Features Require Work.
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
Record page_selection := PageSelection {
  remaining_offset : N;
  remaining_limit : N;
  reversed_hits : list json;
  another_match : bool
}.

(* Skipped matches and the lookahead match need no result presentation. *)
Definition select_match (build : unit -> json) page :=
 if another_match page then page
 else if negb (N.eqb (remaining_offset page) 0) then
  PageSelection (N.pred (remaining_offset page)) (remaining_limit page) (reversed_hits page) false
 else if N.eqb (remaining_limit page) 0 then
  PageSelection 0 0 (reversed_hits page) true
 else PageSelection 0 (N.pred (remaining_limit page)) (build tt :: reversed_hits page) false.

Fixpoint earlier_text messages :=
 match messages with
 | [] => ""
 | message :: rest => match readable message with
   | Some (_,text) => text
   | None => earlier_text rest end
 end.

Definition message_match summary query normalized index role text before after :=
 JObject [("task",summary);("message_index",number index);
  ("role",JString role);("snippet",JString (snippet query normalized text));
  ("before",JString (context_prefix 180 before));("after",JString (context_prefix 180 after))].

Definition scan_message (normalize : string -> string) query (summary : unit -> json)
 index message older newer page : string * page_selection :=
 match readable message with
 | None => (newer,page)
 | Some (role,text) =>
   let normalized := normalize text in
   let result := if contains query normalized then
     select_match (fun _ => message_match (summary tt) query normalized index role text (earlier_text older) newer) page
     else page in
   (text,result)
 end.

(* The position counts committed records, including records excluded from search. *)
Fixpoint scan_messages (normalize : string -> string) query summary index messages newer page :=
 match messages with
 | [] => page
 | message :: older =>
   if another_match page then page else
   let next_index := N.pred index in
   let '(next_text,next_page) := scan_message normalize query summary next_index message older newer page in
   scan_messages normalize query summary next_index older next_text next_page
 end.

Definition selected (project work : option N) (id : N) (task : task) (value : world) :=
 (match project with None => true | Some id => match settings_project (task_current_settings task) with Some actual => N.eqb actual id | None => false end end) &&
 (match work with None => true | Some owner => match task_owner id task (world_features value) with Some actual => N.eqb actual owner | None => false end end).
Definition collect_history normalize query project work id task value page :=
 if selected project work id task value then
  let history := task_history task in
  let summary := Json.reuse_observation
    (fun _ : unit => Publication.task_summary id task (world_features value)) in
  scan_messages normalize query summary (N.of_nat (List.length history)) (rev_append history []) "" page
 else page.

Definition collect_title query project work id task value page :=
 if selected project work id task value &&
  contains query (lower (Features.Observation.task_title id task (world_features value))) then
  select_match (fun _ => JObject [("kind",JString "title");
    ("task",Publication.task_summary id task (world_features value))]) page
 else page.

Fixpoint collect_tasks (visit : N -> task -> page_selection -> page_selection) tasks page :=
 match tasks with
 | [] => page
 | (id,task) :: rest =>
   if another_match page then page else collect_tasks visit rest (visit id task page)
 end.

Fixpoint drop_space (chunks : list (N * string)) :=
 match chunks with [] => [] | (scalar,_) :: rest => if Utf8.whitespace scalar then drop_space rest else chunks end.
Definition trim (text : string) := match Utf8.chunks text with
 | None => text
 | Some chunks =>
   let from_end := rev_append (drop_space chunks) [] in
   Utf8.render_chunks (rev_append (drop_space from_end) [])
 end.
Definition valid_length (length : nat) := Nat.leb 1 length && Nat.leb length 240.
Definition valid_query (text : string) :=
 match Utf8.scalar_count (trim text) with Some length => valid_length length | None => false end.
Definition page_reply page after limit :=
 State.success (JObject [("hits",JArray (rev_append (reversed_hits page) []));("after",number after);
  ("has_more",JBool (another_match page));
  ("next_after",if another_match page then number (after+limit)%N else JNull)]).

Definition search_tasks (project work : option N) (value : world) : list (N * task) :=
 match project,work with
 | None,None => rev_append (indexed (fun id task => (id,task)) 0 (world_tasks value)) []
 | None,Some owner => rev_append (Work.task_candidates owner value) []
 | Some id,_ =>
   let uses := TaskRegistry.workspace_uses (world_task_registry value) in
   let task_ids := WorkspaceUses.project_tasks id uses in
   let entries := flat_map (fun task_id =>
     match find_task task_id value with Some task => [(task_id,task)] | None => [] end) task_ids in
   rev_append (TaskRegistry.Ordered.sort entries) []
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
   let query := lower query in
   let normalize := normalize_for query in
   let tasks := search_tasks project work value in
   let page := PageSelection after limit [] false in
   let titles := if include_titles then
     collect_tasks (fun id task => collect_title query project work id task value) tasks page
     else page in
   let messages := collect_tasks (fun id task => collect_history normalize query project work id task value) tasks titles in
   page_reply messages after limit
   else State.failure "invalid_search" "Search requires a query of 1..240 characters"
 | None => State.failure "invalid_search" "Search query must contain valid Unicode" end.
