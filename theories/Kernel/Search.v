From Stdlib Require Import String Ascii List Bool NArith.
From Selvedge.Foundation Require Import Json Utf8.
From Selvedge.Foundation Require ChunkedSequence ChunkedSequenceCursor TextJson OptionList.
From Selvedge.Kernel Require Import Numbers Domain Codec Conversation Observation State Pagination.
From Selvedge.Kernel Require SearchPosition TaskRegistry WorkspaceUses.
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
Definition lower := TextJson.translate_bytes (fun byte => String (lower_ascii byte) EmptyString).
Definition contains (query text : string) :=
 match String.index 0 query text with Some _ => true | None => false end.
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
 match json_message_role wire with
 | Some role => if existsb (String.eqb role) ["user";"assistant"] then
   option_map (fun text => (role,text)) (as_string (json_message_content wire)) else None
 | None => None end.
Record page_selection := PageSelection {
  remaining_offset : N;
  remaining_limit : N;
  reversed_hits : list json;
  lookahead : option SearchPosition.position
}.
Definition another_match page := match lookahead page with Some _ => true | None => false end.

(* Skipped matches and the lookahead match need no result presentation. *)
Definition select_match position (build : unit -> json) page :=
 if another_match page then page
 else if negb (N.eqb (remaining_offset page) 0) then
  PageSelection (N.pred (remaining_offset page)) (remaining_limit page) (reversed_hits page) None
 else if N.eqb (remaining_limit page) 0 then
  PageSelection 0 0 (reversed_hits page) (Some position)
 else PageSelection 0 (N.pred (remaining_limit page)) (build tt :: reversed_hits page) None.

Definition first_text := OptionList.find_map (fun message => option_map snd (readable message)).

Fixpoint earlier_block_text fuel before history :=
 match fuel with
 | O => ""
 | S remaining =>
   match first_text (ChunkedSequenceCursor.preceding before history) with
   | Some text => text
   | None => earlier_block_text remaining (ChunkedSequenceCursor.block_start before) history
   end end.

Definition earlier_text history before older :=
 match first_text older with
 | Some text => text
 | None => earlier_block_text (ChunkedSequenceCursor.blocks_before before) before history
 end.

Definition newer_text (newer : option (N * string)) :=
 match newer with Some (_,text) => text | None => "" end.

Definition text_at position task :=
 match task_history_at (N.to_nat position) task with
 | Some message => option_map (fun '(_,text) => (position,text)) (readable message)
 | None => None end.

Definition message_match summary query normalized index role text before after :=
 JObject [("task",summary);("message_index",number index);
  ("role",JString role);("snippet",JString (snippet query normalized text));
  ("before",JString (context_prefix 180 before));("after",JString (context_prefix 180 after))].

Definition scan_message (normalize : string -> string) query (summary : unit -> json)
 task index message (older : unit -> string) newer page : option (N * string) * page_selection :=
 match readable message with
 | None => (newer,page)
 | Some (role,text) =>
   let normalized := normalize text in
   let result := if contains query normalized then
     select_match (SearchPosition.MessageAt task index (option_map fst newer))
       (fun _ => message_match (summary tt) query normalized index role text (older tt) (newer_text newer)) page
     else page in
   (Some (index,text),result)
 end.

(* The position counts committed records, including records excluded from search. *)
Fixpoint scan_messages normalize query summary task history block_start before messages newer page :=
 match messages with
 | [] => (newer,page)
 | message :: older =>
   if another_match page then (newer,page) else
   let index := N.pred before in
   let '(next_text,next_page) := scan_message normalize query summary task index message
     (fun _ => earlier_text history block_start older) newer page in
   scan_messages normalize query summary task history block_start index older next_text next_page
 end.

Fixpoint scan_blocks normalize query summary task history fuel before newer page :=
 match fuel with
 | O => page
 | S remaining => if another_match page then page else
   let start := ChunkedSequenceCursor.block_start before in
   let '(next_text,next_page) := scan_messages normalize query summary task history start (N.of_nat before)
     (ChunkedSequenceCursor.preceding before history) newer page in
   scan_blocks normalize query summary task history remaining start next_text next_page
 end.

Definition selected (project work : option N) (id : N) (task : task) (value : world) :=
 (match project with None => true | Some id => match settings_project (task_current_settings task) with Some actual => N.eqb actual id | None => false end end) &&
 (match work with None => true | Some owner => match task_owner id task (world_features value) with Some actual => N.eqb actual owner | None => false end end).

Definition history_start id task resume : nat * option (N * string) :=
 let length := task_history_length task in
 match resume with
 | Some (resume_task,index,newer) => if N.eqb id resume_task then
   (Nat.min (N.to_nat (N.succ index)) length,
    match newer with Some position => text_at position task | None => None end)
   else (length,None)
 | None => (length,None) end.

Definition collect_history normalize query project work id task value resume page :=
 if selected project work id task value then
  let history := task_messages task in
  let '(before,newer) := history_start id task resume in
  let summary := Json.reuse_observation
    (fun _ : unit => Publication.task_summary id task (world_features value)) in
  scan_blocks normalize query summary id history (ChunkedSequenceCursor.blocks_before before) before newer page
 else page.

Definition collect_title query project work id task value page :=
 if selected project work id task value &&
  contains query (lower (Features.Observation.task_title id task (world_features value))) then
  select_match (SearchPosition.TitleAt id) (fun _ => JObject [("kind",JString "title");
    ("task",Publication.task_summary id task (world_features value))]) page
 else page.

Fixpoint collect_tasks visit before (tasks : list (N * task)) page :=
 match tasks with
 | [] => page
 | (id,task) :: rest =>
   if another_match page then page else
   collect_tasks visit before rest (if N.ltb id before then visit id task page else page)
 end.

Fixpoint collect_task_rows visit value fuel before page :=
 match fuel with
 | O => page
 | S remaining =>
   if another_match page then page else
   let id := N.pred before in
   match find_task id value with
   | Some task => collect_task_rows visit value remaining id (visit id task page)
   | None => page end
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
 let delivered := (after + limit)%N in
 State.success (JObject [("hits",JArray (rev_append (reversed_hits page) []));("after",number after);
  ("has_more",JBool (another_match page));
  ("next_after",if another_match page then number delivered else JNull);
  ("next_cursor",match lookahead page with
   | Some position => JString (SearchPosition.encode (SearchPosition.Cursor delivered position))
   | None => JNull end)]).

Definition search_tasks (project work : option N) (value : world) : option (list (N * task)) :=
 match project,work with
 | None,None => None
 | None,Some owner => Some (rev (Work.task_candidates owner value))
 | Some id,_ =>
   let uses := TaskRegistry.workspace_uses (world_task_registry value) in
   let task_ids := WorkspaceUses.project_tasks id uses in
   let entries := flat_map (fun task_id =>
     match find_task task_id value with Some task => [(task_id,task)] | None => [] end) task_ids in
   Some (rev (TaskRegistry.Ordered.sort entries))
 end.

Definition collect_tasks_before value scope visit before page :=
 match scope with
 | Some tasks => collect_tasks visit before tasks page
 | None => let upper := N.min before (next_task value) in
   collect_task_rows visit value (N.to_nat upper) upper page end.

Definition search_page query project work after resume limit (include_titles : bool) value :=
 let normalize := normalize_for query in
 let tasks := search_tasks project work value in
 let visit := collect_tasks_before value tasks in
 let page := PageSelection (match resume with None => after | Some _ => 0 end) limit [] None in
 let titles := if include_titles then
   let collect := visit (fun id task => collect_title query project work id task value) in
   match resume with
   | Some (SearchPosition.MessageAt _ _ _) => page
   | Some (SearchPosition.TitleAt id) => collect (N.succ id) page
   | None => collect (next_task value) page end
   else page in
 let '(before,resume_message) := match resume with
   | Some (SearchPosition.MessageAt id index newer) => (N.succ id,Some (id,index,newer))
   | _ => (next_task value,None) end in
 visit (fun id task => collect_history normalize query project work id task value resume_message) before titles.

Definition search (query : string) (project work after : option N) (cursor : option string)
 (size : Pagination.size Pagination.search_limit) (include_titles : bool) (value : world) :=
 let limit := proj1_sig size in
 let project_exists := match project with None => true | Some id =>
   match find_project id value with Some entry => negb (project_deleted entry) | None => false end end in
 let work_exists := match work with None => true | Some id =>
   match Work.lookup id value with Some _ => true | None => false end end in
 if negb project_exists then State.failure "project_not_found" "The project does not exist" else
 if negb work_exists then State.failure "work_not_found" "The Work does not exist" else
 let query := trim query in
 match Utf8.scalar_count query with
 | Some length => if valid_length length then
   let query := lower query in
   match after,cursor with
   | Some _,Some _ => State.failure "invalid_search" "Use either cursor or after for search pagination"
   | None,Some token =>
     let history_length id := option_map (fun task => N.of_nat (task_history_length task)) (find_task id value) in
     match SearchPosition.decode (next_task value) history_length token with
     | Some cursor =>
       let after := SearchPosition.delivered cursor in
       page_reply (search_page query project work after (Some (SearchPosition.resume_at cursor)) limit include_titles value)
         after limit
     | None => State.failure "invalid_search" "Use the cursor returned by the previous search page"
     end
   | _,None => let after := match after with Some count => count | None => 0%N end in
     page_reply (search_page query project work after None limit include_titles value) after limit
   end
   else State.failure "invalid_search" "Search requires a query of 1..240 characters"
 | None => State.failure "invalid_search" "Search query must contain valid Unicode" end.
