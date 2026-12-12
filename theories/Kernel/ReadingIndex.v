From Stdlib Require Import String List Bool NArith FMapAVL OrderedTypeEx.
From Selvedge.Foundation Require IndexedRegistry.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
Import ListNotations.

Module Positions := IndexedRegistry.Slots.
Module Calls := FMapAVL.Make OrderedTypeEx.String_as_OT.
Definition lookup {A} position (values : Positions.t A) :=
 Positions.find (IndexedRegistry.key position) values.
Definition put {A} position (value : A) values :=
 Positions.add (IndexedRegistry.key position) value values.

Inductive approval := ApprovalDenied | ApprovalFailed.
Inductive outcome := Progress | ProviderResult | PublishedResult | ExecutionReceipt.
Inductive activity := Ordinary | Failed | ExecutionFailed | Interrupted.
Inductive event :=
 | Hidden
 | Spoken (monitored_sender : option N)
 | Explain
 | Invoke (id : string)
 | Result (id : string) (kind : outcome) (otherwise : activity)
 | Approval (id : string) (decision : option approval)
 | Support (kind : activity).

Record evidence := Evidence {
 provider_result : option N;
 published_result : option N;
 execution_receipt : option N;
 approval_decision : option approval
}.
Definition no_evidence := Evidence None None None None.
Definition evidence_at address (values : Positions.t evidence) :=
 match lookup address values with Some value => value | None => no_evidence end.
Definition record_outcome position kind before :=
 match kind with
 | Progress => before
 | ProviderResult => set provider_result (fun _ => Some position) before
 | PublishedResult => set published_result (fun _ => Some position) before
 | ExecutionReceipt => set execution_receipt (fun _ => Some position) before
 end.

Inductive occurrence :=
 | Speech (sender : option N) (previous : option N)
 | Commentary (process : N)
 | Tool (process group : N) (id : string) (previous_call : option N)
 | Supporting (process group : N).
Record process := Process {
 process_ended : bool;
 process_failed : bool;
 process_interrupted : bool;
 process_latest_call : option N
}.
Definition empty_process := Process false false false None.

Inductive run :=
 | ToolRun (last count : N)
 | SupportingRun (last : N) (failure : option N).
Record layout := Layout {
 occurrences : Positions.t occurrence;
 speech_next : Positions.t N;
 processes : Positions.t process;
 runs : Positions.t run;
 last_occurrence : option (N * occurrence)
}.
Definition empty_layout :=
 Layout (Positions.empty occurrence) (Positions.empty N) (Positions.empty process)
   (Positions.empty run) None.
Definition remember position value before :=
 set occurrences (put position value)
   (set last_occurrence (fun _ => Some (position,value)) before).
Definition process_at id before :=
 match lookup id (processes before) with Some value => value | None => empty_process end.
Definition process_of value :=
 match value with
 | Speech _ _ => None
 | Commentary process | Tool process _ _ _ | Supporting process _ => Some process
 end.
Definition open_process position before :=
 match last_occurrence before with
 | Some (_,previous) => match process_of previous with Some id => id | None => position end
 | None => position end.

Definition speak position sender before :=
 let '(previous, before) := match last_occurrence before with
 | Some (prior,Speech previous _) =>
   (previous, match sender with Some id => set speech_next (put prior id) before | None => before end)
 | Some (_,prior) =>
   (None,match process_of prior with
    | Some process => set processes (put process (set process_ended (fun _ => true) (process_at process before))) before
    | None => before end)
 | None => (None,before) end in
 remember position (Speech sender previous) before.
Definition explain position before :=
 let process := open_process position before in
 remember position (Commentary process) before.
Definition invoke position id before :=
 let process := open_process position before in
 let details := process_at process before in
 let '(group,count) := match last_occurrence before with
 | Some (_,Tool _ group _ _) => (group,match lookup group (runs before) with
     | Some (ToolRun _ count) => N.succ count | _ => 1%N end)
 | _ => (position,1%N) end in
 remember position (Tool process group id (process_latest_call details))
  (set runs (put group (ToolRun position count))
   (set processes (put process (set process_latest_call (fun _ => Some position) details)) before)).

Definition support position (kind : activity) (before : layout) :=
 let process := open_process position before in
 let details := process_at process before in
 let '(group,prior) := match last_occurrence before with
 | Some (_,Supporting _ group) =>
   (group,match lookup group (runs before) with
     | Some (SupportingRun _ failure) => failure | _ => None end)
 | _ => (position,None) end in
 let '(details,failure) := match kind with
 | Ordinary => (details,prior)
 | Failed => (details,Some position)
 | ExecutionFailed => (set process_failed (fun _ => true) details,Some position)
 | Interrupted => (set process_interrupted (fun _ => true) details,prior) end in
 remember position (Supporting process group)
  (set runs (put group (SupportingRun position failure))
   (set processes (put process details) before)).

Record reading := Reading {
 reading_calls : Calls.t N;
 reading_evidence : Positions.t evidence;
 reading_layout : layout;
 reading_side : option (N * N * layout * layout);
 side_starts : Positions.t N;
 anchor_order : IndexedRegistry.t N;
 position_ranks : Positions.t N
}.
Definition empty :=
 Reading (Calls.empty N) (Positions.empty evidence) empty_layout None (Positions.empty N)
  IndexedRegistry.empty (Positions.empty N).

Definition on_layout (edit : layout -> layout) before :=
 set reading_layout edit
  (set reading_side (option_map (fun '(owner,start,source,discussion) =>
    (owner,start,source,edit discussion))) before).
Definition start_side owner start before :=
 set reading_side (fun _ => Some (owner,start,reading_layout before,empty_layout))
  (set side_starts (fun starts => match lookup owner starts with
   | Some prior => put owner (N.min prior start) starts
   | None => put owner start starts end) before).

Definition apply_event position value before :=
 match value with
 | Hidden => before
 | Spoken sender => on_layout (speak position sender) before
 | Explain => on_layout (explain position) before
 | Invoke id => on_layout (invoke position id)
    (set reading_calls (Calls.add id position) before)
 | Result id kind otherwise =>
   match Calls.find id (reading_calls before) with
   | Some address => match kind with
     | Progress => before
     | _ => set reading_evidence
       (fun evidence => put address (record_outcome position kind (evidence_at address evidence)) evidence) before end
   | None => on_layout (support position otherwise) before end
 | Approval id decision =>
   let before := match decision,Calls.find id (reading_calls before) with
   | Some decision,Some address => set reading_evidence (fun evidence =>
       put address (set approval_decision (fun _ => Some decision) (evidence_at address evidence)) evidence) before
   | _,_ => before end in
   on_layout (support position (match decision with Some _ => Failed | None => Ordinary end)) before
 | Support kind => on_layout (support position kind) before
 end.

Definition add position value before :=
 let rank := IndexedRegistry.next (anchor_order before) in
 let next := apply_event position value before in
 let anchors := match lookup position (occurrences (reading_layout next)) with
 | Some _ => IndexedRegistry.append position (anchor_order next)
 | None => anchor_order next end in
 Reading (reading_calls next) (reading_evidence next) (reading_layout next)
  (reading_side next) (side_starts next) anchors (put position rank (position_ranks next)).

Definition rank_at position reading :=
 match lookup position (position_ranks reading) with
 | Some rank => rank | None => IndexedRegistry.next (anchor_order reading) end.
Definition preceding position reading :=
 match rank_at position reading with
 | N0 => None
 | Npos rank => IndexedRegistry.lookup (N.pred (Npos rank)) (anchor_order reading)
 end.
Definition following position reading :=
 IndexedRegistry.lookup (rank_at position reading) (anchor_order reading).

Definition reading_for_side owner position before :=
 match reading_side before with
 | Some (side,start,source,discussion) =>
   if N.eqb owner side then Some (if N.ltb position start then source else discussion) else None
 | None => None end.
