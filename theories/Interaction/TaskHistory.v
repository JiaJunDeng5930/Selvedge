From Stdlib Require Import String List Bool Arith NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Foundation Require Import JsonObjects.
From Selvedge.Foundation Require ListCount.
From Selvedge.Kernel Require Domain.
From Selvedge.Kernel Require HistoryReferences ReadingIndex.
From Selvedge.Foundation Require Import Numbers.
From Selvedge.Interaction Require Import Codec.
From Selvedge.Interaction Require Audit HistoryWindow.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.

Definition entry := (nat * json)%type.

Record invocation := Invocation {
 invocation_entry : entry;
 invocation_id : string;
 invocation_running : bool;
 invocation_result : option entry;
 invocation_receipt : option entry;
 invocation_operation : option json;
 invocation_approval : option ReadingIndex.approval
}.

Inductive step :=
 | Commentary (message : entry)
 | Tools (first : invocation) (rest : list invocation)
 | Supporting (first : entry) (rest : list entry).
Inductive section :=
 | Speech (message : entry)
 | Process (identity : nat) (steps : list step) (ended : bool).

Module Calls := ReadingIndex.Calls.

Definition index_operation calls operation :=
 match string_field "call_id" operation with
 | Some id => Calls.add id operation calls
 | None => calls end.

(** Prefer the published outcome. A receipt can stand in for a missing
    outcome, or explain how a reported outcome differs from execution. *)
Definition result_positions references :=
 let receipt := ReadingIndex.execution_receipt references in
 match ReadingIndex.published_result references, ReadingIndex.provider_result references with
 | Some result, _ | None, Some result => (Some result, receipt)
 | None, None => (receipt, None) end.

Definition same_outcome (left right : entry) :=
 let left := snd left in let right := snd right in
 Bool.eqb (flag "is_error" left) (flag "is_error" right) &&
 JsonObjects.equivalent (value_or JNull (field "content" left)) (value_or JNull (field "content" right)).

Definition operation_running (operation : option json) :=
 match operation with Some value => String.eqb (text "status" value) "running" | None => false end.

Inductive activity := Explain (message : entry) | Invoke (call : invocation) | Support (message : entry).
Definition activity_entry item := match item with
 | Explain entry | Support entry => entry
 | Invoke call => invocation_entry call end.

Definition prepend_step item tail :=
 match item, tail with
 | Explain message, _ => Commentary message :: tail
 | Invoke call, Tools first rest :: next => Tools call (first :: rest) :: next
 | Invoke call, _ => Tools call [] :: tail
 | Support message, Supporting first rest :: next => Supporting message (first :: rest) :: next
 | Support message, _ => Supporting message [] :: tail end.

(** Only the current operation for this occurrence can affect its live face.
    Provider call IDs are transport identities and can reappear in later
    invocations, whose work must stay at the later occurrence. *)
Definition latest_invocation reading position id :=
 match ReadingIndex.Calls.find id (ReadingIndex.reading_calls reading) with
 | Some latest => N.eqb position latest
 | None => false end.
Definition lookup_entry (source : N -> option json) position :=
 option_map (fun value => (N.to_nat position,value)) (source position).
Definition selected_results source references :=
 let '(result,receipt) := result_positions references in
 match bind result (lookup_entry source), bind receipt (lookup_entry source) with
 | Some outcome, Some original => (Some outcome, if same_outcome outcome original then None else Some original)
 | observed, _ => (observed, None) end.

Definition json_option {A} (encode : A -> json) value :=
 match value with Some value => encode value | None => JNull end.
Definition entry_json span (item : entry) :=
 let position := N.of_nat (fst item) in
 JObject ([("position",number position)] ++
   if HistoryWindow.contains span position then [] else [("message",snd item)]).
Definition approval_json status :=
 JString (match status with ReadingIndex.ApprovalDenied => "deny" | ReadingIndex.ApprovalFailed => "failed" end).
Definition call_json source span latest id references :=
 let '(result,receipt) := selected_results source references in
 JObject [("id",JString id);("latest",JBool latest);
  ("decision",json_option approval_json (ReadingIndex.approval_decision references));
  ("result",json_option (entry_json span) result);("receipt",json_option (entry_json span) receipt)].
Definition head_json source latest item id references :=
 let command := bind (field "content" (snd item)) (fun content => bind (field "arguments" content) (string_field "command")) in
 let result := bind (fst (result_positions references)) source in
 JObject [("position",number (N.of_nat (fst item)));("name",JString (Audit.call_name (snd item)));
  ("command",json_option JString command);("id",JString id);
  ("latest",JBool latest);
  ("decision",json_option approval_json (ReadingIndex.approval_decision references));
  ("failed",JBool (value_or false (option_map Audit.failed result)))].

Definition awaiting_at reading (approvals : Calls.t unit) position id :=
 latest_invocation reading position id &&
 match Calls.find id approvals with Some _ => true | None => false end.
Fixpoint recent_call fuel reading approvals layout group position :=
 match fuel,position with
 | S rest,Some position =>
   match ReadingIndex.lookup position (ReadingIndex.occurrences layout) with
   | Some (ReadingIndex.Tool _ contained id previous) =>
     if value_or true (option_map (N.eqb contained) group) then
       if awaiting_at reading approvals position id then
         recent_call rest reading approvals layout group previous
       else Some (position,id,previous)
     else None
   | _ => None end
 | _,_ => None end.
Definition head_position (selected : option (N * string * option N)) :=
 json_option (fun '(position,_,_) => number position) selected.
Definition process_json fuel reading approvals layout process :=
 let details := ReadingIndex.process_at process layout in
 let latest := if ReadingIndex.process_ended details then None
   else recent_call fuel reading approvals layout None (ReadingIndex.process_latest_call details) in
 [("process",number process);("ended",JBool (ReadingIndex.process_ended details));
  ("failed",JBool (ReadingIndex.process_failed details));("interrupted",JBool (ReadingIndex.process_interrupted details));
  ("process_head",head_position latest)].
Definition in_approval_for_group reading layout group (approval : string * unit) :=
 match ReadingIndex.Calls.find (fst approval) (ReadingIndex.reading_calls reading) with
 | Some position => match ReadingIndex.lookup position (ReadingIndex.occurrences layout) with
   | Some (ReadingIndex.Tool _ run _ _) => N.eqb run group
   | _ => false end
 | None => false end.
Definition tool_run_json fuel reading approvals layout group :=
 match ReadingIndex.lookup group (ReadingIndex.runs layout) with
 | Some (ReadingIndex.ToolRun last count) =>
   let latest := recent_call fuel reading approvals layout (Some group) (Some last) in
   let hidden := ListCount.count (in_approval_for_group reading layout group) (Calls.elements approvals) in
   [("group",number group);("tool_count",number (count - N.of_nat hidden));("group_head",head_position latest)]
 | _ => [] end.
Definition supporting_run_json source layout group :=
 match ReadingIndex.lookup group (ReadingIndex.runs layout) with
 | Some (ReadingIndex.SupportingRun last failure) =>
   let latest := value_or last failure in
   [("group",number group);
    ("group_summary",json_option (fun source => JString (Audit.summary [] [source])) (lookup_entry source latest));
    ("attention",number (value_or 0%N (option_map N.succ failure)))]
 | _ => [] end.

Record window_groups := WindowGroups {
 process_observations : ReadingIndex.Positions.t json;
 run_observations : ReadingIndex.Positions.t json
}.
Definition no_groups := WindowGroups (ReadingIndex.Positions.empty json) (ReadingIndex.Positions.empty json).
Definition include_group identify observe (values : ReadingIndex.Positions.t json) :=
 match ReadingIndex.lookup identify values with
 | Some _ => values
 | None => ReadingIndex.put identify (JObject (observe identify)) values
 end.
Definition groups_json groups :=
 let values := fun table => JArray (map snd (ReadingIndex.Positions.elements table)) in
 JObject [("processes",values (process_observations groups));("groups",values (run_observations groups))].

Definition occurrence_json (include_call : bool) fuel reading approvals source span layout position groups :=
 let process := fun process_id => include_group process_id (process_json fuel reading approvals layout)
   (process_observations groups) in
 match ReadingIndex.lookup position (ReadingIndex.occurrences layout) with
 | None => (JNull,groups)
 | Some occurrence =>
   match occurrence with
   | ReadingIndex.Speech _ previous =>
     (JObject [("kind",JString "speech");("previous_sender",json_option number previous);
      ("next_sender",json_option number (ReadingIndex.lookup position (ReadingIndex.speech_next layout)))],groups)
   | ReadingIndex.Commentary process_id =>
     (JObject [("kind",JString "commentary");("process",number process_id)],
      WindowGroups (process process_id) (run_observations groups))
   | ReadingIndex.Tool process_id group id _ =>
     let details := if include_call then
       [("call",call_json source span (latest_invocation reading position id) id
          (ReadingIndex.evidence_at position (ReadingIndex.reading_evidence reading)))]
     else [] in
     (JObject ([("kind",JString "tool");("process",number process_id);("group",number group)] ++ details),
      WindowGroups (process process_id)
        (include_group group (tool_run_json fuel reading approvals layout) (run_observations groups)))
   | ReadingIndex.Supporting process_id group =>
     (JObject [("kind",JString "support");("process",number process_id);("group",number group)],
      WindowGroups (process process_id)
        (include_group group (supporting_run_json source layout) (run_observations groups)))
   end
 end.

Definition group_heads reading source primary side :=
 let include key heads '(address, observation) :=
   match natural_field key observation with
   | Some position =>
     match ReadingIndex.lookup position heads with
     | Some _ => heads
     | None =>
       match ReadingIndex.lookup position (ReadingIndex.occurrences (ReadingIndex.reading_layout reading)),
             lookup_entry source position with
       | Some (ReadingIndex.Tool _ _ id _), Some item =>
         ReadingIndex.put position (head_json source (latest_invocation reading position id) item id
           (ReadingIndex.evidence_at position (ReadingIndex.reading_evidence reading))) heads
       | _,_ => heads end
     end
   | None => heads end in
 let collect key values heads := fold_left (include key) (ReadingIndex.Positions.elements values) heads in
 let observe groups heads := collect "group_head" (run_observations groups)
   (collect "process_head" (process_observations groups) heads) in
 JArray (map snd (ReadingIndex.Positions.elements
   (observe side (observe primary (ReadingIndex.Positions.empty json))))).
Definition waiting_operations operations :=
 fold_left (fun approvals (operation : Domain.operation) =>
   match Domain.operation_stage operation with
   | Domain.AwaitingApproval _ _ => Calls.add (Domain.call_id (Domain.operation_call operation)) tt approvals
   | _ => approvals end) operations (Calls.empty unit).
Definition window_evidence_json world id (task : Domain.task) start count :=
 let reading := Domain.task_reading_index task in
 let source := fun position => option_map (HistoryReferences.conversation_message world id)
   (Domain.task_history_at (N.to_nat position) task) in
 let active := Domain.task_operations task in
 let approvals := waiting_operations active in
 let fuel := S (List.length active) in
 let length := Nat.min count (Domain.task_history_length task - start) in
 let span := HistoryWindow.Interval (N.of_nat start) (N.of_nat (start + length)) in
 let '(reversed, primary, side) := fold_left (fun '(rows,primary,side) index =>
   let position := N.of_nat index in
   let row := fun include_call layout => occurrence_json include_call fuel reading approvals source span layout position in
   let '(item,primary) := row true (ReadingIndex.reading_layout reading) primary in
   match ReadingIndex.reading_for_side id position reading with
   | Some layout =>
     let '(clipped,side) := row false layout side in
     let item := match item,clipped with
      | JNull,JNull => JNull
      | _,_ => JObject [("primary",item);("side",clipped)] end in
     (item :: rows,primary,side)
   | None => (item :: rows,primary,side) end) (seq start length) ([],no_groups,no_groups) in
 JObject [("start",number (N.of_nat start));
   ("side_start",json_option number (ReadingIndex.lookup id (ReadingIndex.side_starts reading)));
   ("preceding",json_option number (ReadingIndex.preceding (N.of_nat start) reading));
   ("following",json_option number (ReadingIndex.following (N.of_nat (start+length)) reading));
   ("rows",JArray (rev reversed));("primary_groups",groups_json primary);("side_groups",groups_json side);
   ("heads",group_heads reading source primary side)].

Definition decode_entry (source : N -> option json) value :=
 position <- natural_field "position" value;;
 message <- match field "message" value with Some item => Some item | None => source position end;;
 Some (N.to_nat position,message).
Definition decode_call operations source item raw :=
 let id := text "id" raw in
 let operation := if flag "latest" raw then Calls.find id operations else None in
 Invocation item id (operation_running operation)
  (bind (field "result" raw) (decode_entry source)) (bind (field "receipt" raw) (decode_entry source))
  operation (Domain.approval_disposition raw).

Record window_projection := WindowProjection {
 window_sections : list section;
 window_occurrences : ReadingIndex.Positions.t json
}.
Definition empty_window := WindowProjection [] (ReadingIndex.Positions.empty json).
Inductive window_event :=
 | WindowSpeech (item : entry)
 | WindowActivity (process : nat) (item : activity).
Definition decode_occurrence operations source (item : entry) row :=
 match text "kind" row with
 | "speech" => Some (WindowSpeech item)
 | kind =>
   let activity := match kind with
   | "commentary" => Some (Explain item)
   | "tool" => option_map (fun evidence => Invoke (decode_call operations source item evidence)) (field "call" row)
   | "support" => Some (Support item)
   | _ => None end in
   process <- natural_field "process" row;;
   option_map (WindowActivity (N.to_nat process)) activity
 end.
Definition project_occurrence operations source item row tail :=
 match decode_occurrence operations source item row with
 | None => tail
 | Some occurrence =>
   let sections := window_sections tail in
   let next := match occurrence with
   | WindowSpeech item => Speech item :: sections
   | WindowActivity process activity =>
     match sections with
     | Process next steps ended :: rest =>
       if Nat.eqb process next
       then Process process (prepend_step activity steps) ended :: rest
       else Process process (prepend_step activity []) (flag "ended" row) :: sections
     | _ => Process process (prepend_step activity []) (flag "ended" row) :: sections end
   end in
   WindowProjection next (ReadingIndex.put (N.of_nat (fst item)) row (window_occurrences tail))
 end.

Definition window_row (side : bool) raw :=
 if side then match field "side" raw with
 | Some (JObject fields) =>
   match bind (field "primary" raw) (field "call") with
   | Some call => JObject (fields ++ [("call",call)])
   | None => JObject fields end
 | Some value => value
 | None => raw end
 else value_or raw (field "primary" raw).
Definition decode_groups key observed :=
 fold_left (fun values group => match natural_field key group with
  | Some id => ReadingIndex.put id group values | None => values end)
  observed (ReadingIndex.Positions.empty json).
Definition group_fields key heads values row :=
 match bind (natural_field key row) (fun id => ReadingIndex.lookup id values) with
 | Some (JObject fields) =>
   flat_map (fun '(name,value) =>
     if String.eqb name key then []
     else if String.eqb name "process_head" || String.eqb name "group_head" then
       match bind (natural value) (fun id => ReadingIndex.lookup id heads) with
       | Some head => [(name,head)]
       | None => [] end
     else [(name,value)]) fields
 | _ => [] end.
Definition include_row_groups heads process groups row :=
 match row with
 | JObject fields => JObject (fields ++ group_fields "process" heads process row ++ group_fields "group" heads groups row)
 | _ => row end.
Fixpoint project_window_rows operations source side cutoff heads process groups position messages rows :=
 match messages,rows with
 | message::rest,row::following =>
   let '(inherited,discussion) := project_window_rows operations source side cutoff heads process groups (S position) rest following in
   let row := include_row_groups heads process groups (window_row side row) in
   if Nat.ltb position cutoff then (project_occurrence operations source (position,message) row inherited,discussion)
   else (inherited,project_occurrence operations source (position,message) row discussion)
 | _,_ => (empty_window,empty_window) end.
Definition project_window start messages operations observed (side : bool) :=
 let cutoff := if side then value_or 0%nat (option_map N.to_nat (natural_field "side_start" observed)) else 0%nat in
 let active := fold_left index_operation operations (Calls.empty json) in
 let '(_, observed_messages) := fold_left (fun '(position, seen) message =>
   (N.succ position,ReadingIndex.put position message seen)) messages
   (N.of_nat start,ReadingIndex.Positions.empty json) in
 let declared := value_or JNull (field (if side then "side_groups" else "primary_groups") observed) in
 project_window_rows active (fun position => ReadingIndex.lookup position observed_messages) side cutoff (decode_groups "position" (items "heads" observed))
   (decode_groups "process" (items "processes" declared))
   (decode_groups "group" (items "groups" declared)) start messages (items "rows" observed).
