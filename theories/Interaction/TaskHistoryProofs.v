From Stdlib Require Import String List PeanoNat NArith.
From Selvedge.Foundation Require Json Numbers NumbersProofs.
From Selvedge.Kernel Require Import Domain Codec.
From Selvedge.Kernel Require ReadingIndex.
From Selvedge.Interaction Require Import TaskHistory.
From Selvedge.Interaction Require HistoryWindow.
Module Wire := Selvedge.Interaction.Codec.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.

Local Definition step_entries item := match item with
 | Commentary message => [message]
 | Tools first rest => map invocation_entry (first :: rest)
 | Supporting first rest => first :: rest end.

Theorem progress_is_not_a_settled_result before position id operation tool stage :
 let progress := reading_event (FunctionProgress id operation tool stage) in
 ReadingIndex.reading_evidence (ReadingIndex.add position progress before) =
 ReadingIndex.reading_evidence before.
Proof.
 destruct before as [calls results current side starts anchors ranks].
 cbn [reading_event]. unfold ReadingIndex.add, ReadingIndex.apply_event.
 cbn [ReadingIndex.reading_calls ReadingIndex.reading_evidence].
 destruct (ReadingIndex.Calls.find id calls); reflexivity.
Qed.
Local Definition section_entries item := match item with
 | Speech message => [message]
 | Process _ steps _ => flat_map step_entries steps end.
Local Definition event_entries (event : option window_event) := match event with
 | Some (WindowSpeech message) => [message]
 | Some (WindowActivity _ activity) => [activity_entry activity]
 | None => [] end.

Local Lemma prepend_step_keeps_anchor : forall item tail,
 flat_map step_entries (prepend_step item tail) = activity_entry item :: flat_map step_entries tail.
Proof.
 intros item [|next tail]; [now destruct item|now destruct item, next].
Qed.

(** The production grouping keeps the admitted occurrence at its original
    position. A result shown inside an invocation changes its details but
    does not supply another position. *)
Theorem grouping_preserves_visible_history_positions operations source item observed tail :
 flat_map section_entries (window_sections (project_occurrence operations source item observed tail)) =
 event_entries (decode_occurrence operations source item observed) ++ flat_map section_entries (window_sections tail).
Proof.
 unfold project_occurrence.
 destruct (decode_occurrence operations source item observed) as [[speech|process activity]|].
 - reflexivity.
 - destruct (window_sections tail) as [|[speech|previous steps ended] rest];
     cbn [window_sections event_entries flat_map section_entries];
     try (rewrite prepend_step_keeps_anchor; reflexivity).
   destruct (Nat.eqb process previous); cbn [window_sections flat_map section_entries];
     now rewrite prepend_step_keeps_anchor.
 - reflexivity.
Qed.

Local Fixpoint window_anchors operations source side heads process groups position messages rows :=
 match messages,rows with
 | message::rest,row::following =>
   event_entries (decode_occurrence operations source (position,message)
     (include_row_groups heads process groups (window_row side row))) ++
   window_anchors operations source side heads process groups (S position) rest following
 | _,_ => [] end.

Local Lemma discussion_positions_have_no_source operations raw side cutoff heads process groups :
 forall messages rows position, (cutoff <= position)%nat ->
 fst (project_window_rows operations raw side cutoff heads process groups position messages rows) = empty_window.
Proof.
 induction messages as [|message rest IH]; intros [|row rows] position Within; try reflexivity.
 cbn [project_window_rows]. rewrite (proj2 (Nat.ltb_ge position cutoff) Within).
 destruct (project_window_rows operations raw side cutoff heads process groups (S position) rest rows) as [source discussion] eqn:Rest.
 specialize (IH rows (S position) (Nat.le_trans _ _ _ Within (Nat.le_succ_diag_r position))).
 now rewrite Rest in IH.
Qed.

Theorem the_source_discussion_boundary_preserves_visible_history_positions operations raw side cutoff heads process groups :
 forall messages rows position,
 let '(source,discussion) := project_window_rows operations raw side cutoff heads process groups position messages rows in
 flat_map section_entries (window_sections source ++ window_sections discussion) =
 window_anchors operations raw side heads process groups position messages rows.
Proof.
 induction messages as [|message rest IH]; intros [|row rows] position; try reflexivity.
 cbn [project_window_rows window_anchors].
 destruct (project_window_rows operations raw side cutoff heads process groups (S position) rest rows) as [source discussion] eqn:Rest.
 specialize (IH rows (S position)). rewrite Rest in IH.
 destruct (Nat.ltb position cutoff) eqn:Earlier.
 - rewrite flat_map_app, grouping_preserves_visible_history_positions.
   now rewrite <- app_assoc, <- flat_map_app, IH.
 - apply Nat.ltb_ge in Earlier.
   pose proof (discussion_positions_have_no_source operations raw side cutoff heads process groups rest rows
     (S position) (Nat.le_trans _ _ _ Earlier (Nat.le_succ_diag_r position))) as NoSource.
   rewrite Rest in NoSource. cbn [fst] in NoSource. subst source.
   cbn [window_sections empty_window app] in IH |- *.
   now rewrite grouping_preserves_visible_history_positions, IH.
Qed.

Local Lemma one_observation_per_position {A B C} (step : list A * B * C -> nat -> list A * B * C) :
 (forall state position, List.length (fst (fst (step state position))) =
   S (List.length (fst (fst state)))) ->
 forall positions initial,
 List.length (fst (fst (fold_left step positions initial))) =
 (List.length positions + List.length (fst (fst initial)))%nat.
Proof.
 intros One positions.
 induction positions as [|first rest IH]; intro initial; [reflexivity|].
 cbn [fold_left List.length]. rewrite IH, One, Nat.add_succ_r. reflexivity.
Qed.

(** The public observation supplies exactly one row for each original position
    in the selected range, including hidden positions. *)
Theorem the_reading_window_observes_the_selected_positions world id task start count :
 List.length (Selvedge.Interaction.Codec.items "rows" (window_evidence_json world id task start count)) =
 Nat.min count (task_history_length task - start).
Proof.
 unfold window_evidence_json.
 match goal with
 | |- context [fold_left ?observe (seq ?first ?length) ?initial] =>
   pose proof (one_observation_per_position observe) as Count;
   specialize (Count ltac:(
     intros [[rows primary] side] position;
     cbn [fst snd];
     repeat match goal with
     | |- context [occurrence_json ?details ?fuel ?reading ?active ?source ?span ?layout ?index ?groups] =>
       destruct (occurrence_json details fuel reading active source span layout index groups)
     | |- context [ReadingIndex.reading_for_side ?owner ?index ?reading] =>
       destruct (ReadingIndex.reading_for_side owner index reading)
     end;
     reflexivity));
   specialize (Count (seq first length) initial);
   destruct (fold_left observe (seq first length) initial) as [[rows primary] side]
 end.
 cbn [fst snd List.length] in Count. rewrite length_seq, Nat.add_0_r in Count.
 change (List.length (rev rows) = Nat.min count (task_history_length task - start)).
 now rewrite length_rev.
Qed.

(** The wire can refer to an already loaded record by its original position.
    Outside the window, the same observation carries that record's value. *)
Theorem reading_evidence_preserves_its_original_message span source (item : entry) :
 (HistoryWindow.contains span (N.of_nat (fst item)) = true ->
  source (N.of_nat (fst item)) = Some (snd item)) ->
 decode_entry source (entry_json span item) = Some item.
Proof.
 destruct item as [position message]. cbn [fst snd].
 intro Inside.
 assert (Coordinate : Wire.natural_field "position" (entry_json span (position,message)) = Some (N.of_nat position)).
 { unfold entry_json. cbn [fst snd].
   destruct (HistoryWindow.contains span (N.of_nat position));
     change (Numbers.parse_natural (Numbers.show_natural (N.of_nat position)) = Some (N.of_nat position));
     apply NumbersProofs.natural_print_parse. }
 unfold decode_entry. rewrite Coordinate. cbn [Wire.bind].
 unfold entry_json. cbn [fst snd].
 destruct (HistoryWindow.contains span (N.of_nat position)) eqn:Selected.
 - change (Wire.bind (source (N.of_nat position)) (fun raw => Some (N.to_nat (N.of_nat position), raw)) =
     Some (position,message)).
   rewrite (Inside eq_refl), Nat2N.id. reflexivity.
 - change (Some (N.to_nat (N.of_nat position),message) = Some (position,message)).
   now rewrite Nat2N.id.
Qed.

Theorem approval_survives_window_publication source span latest id references active local item :
 invocation_approval (decode_call active local item (call_json source span latest id references)) =
 ReadingIndex.approval_decision references.
Proof.
 unfold call_json. destruct (selected_results source references).
 now destruct (ReadingIndex.approval_decision references) as [[]|].
Qed.

(** A result processor can change a tool outcome. The reader sees the
    published result, plus the receipt exactly when the outcomes differ.
    It needs only the messages in its own window to resolve both positions. *)
Theorem an_execution_receipt_is_disclosed_only_if_distinct_from_the_result
 (source local : N -> option Json.json) span latest id references active item
 final original result receipt :
 result_positions references = (Some final, Some original) ->
 source final = Some result -> source original = Some receipt ->
 (forall position, HistoryWindow.contains span position = true -> local position = source position) ->
 let call := decode_call active local item (call_json source span latest id references) in
 let outcome := (N.to_nat final, result) in
 let execution := (N.to_nat original, receipt) in
 invocation_result call = Some outcome /\
 invocation_receipt call = (if same_outcome outcome execution then None else Some execution).
Proof.
 intros Positions Final Original Local.
 assert (Read : forall position message, source position = Some message ->
   decode_entry local (entry_json span (N.to_nat position,message)) = Some (N.to_nat position,message)).
 { intros position message Available. apply reading_evidence_preserves_its_original_message.
   cbn [fst snd]. rewrite N2Nat.id. intro Inside. now rewrite Local. }
 unfold call_json, selected_results. rewrite Positions.
 cbn [Wire.bind]. unfold lookup_entry. rewrite Final, Original.
 cbn [option_map]. destruct (same_outcome (N.to_nat final,result) (N.to_nat original,receipt)).
 - split; [exact (Read _ _ Final)|reflexivity].
 - split; [exact (Read _ _ Final)|exact (Read _ _ Original)].
Qed.
