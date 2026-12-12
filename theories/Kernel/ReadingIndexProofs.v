From Stdlib Require Import List NArith.
From Selvedge.Foundation Require IndexedRegistry.
From Selvedge.Kernel Require Import ReadingIndex.

Theorem a_late_result_is_observed_only_at_its_invocation before position id kind support occurrence :
 Calls.find id (reading_calls before) = Some occurrence ->
 let after := add position (Result id kind support) before in
 reading_layout after = reading_layout before /\
 reading_side after = reading_side before /\
 evidence_at occurrence (reading_evidence after) =
   record_outcome position kind (evidence_at occurrence (reading_evidence before)).
Proof.
 destruct before as [calls results current side starts anchors ranks]. intro Found. unfold add, apply_event. rewrite Found.
 destruct kind; cbn; repeat split;
 try (unfold evidence_at, lookup, put; now rewrite Positions.gss).
Qed.

Local Lemma on_layout_keeps_evidence edit value :
 reading_evidence (on_layout edit value) = reading_evidence value.
Proof. now destruct value. Qed.
Local Lemma on_layout_edits_layout edit value :
 reading_layout (on_layout edit value) = edit (reading_layout value).
Proof. now destruct value. Qed.

Theorem an_approval_records_its_disposition_at_the_invocation before position id decision occurrence :
 Calls.find id (reading_calls before) = Some occurrence ->
 approval_decision (evidence_at occurrence
  (reading_evidence (add position (Approval id (Some decision)) before))) = Some decision.
Proof.
 destruct before as [calls results current side starts anchors ranks].
 intro Found. unfold add, apply_event. rewrite Found.
 cbn [reading_evidence]. rewrite on_layout_keeps_evidence.
 cbn. unfold evidence_at, lookup, put. now rewrite Positions.gss.
Qed.

Local Lemma remember_adds_only_the_selected_occurrence position value before :
 occurrences (remember position value before) = put position value (occurrences before).
Proof. now destruct before. Qed.
Local Lemma invoke_adds_only_the_selected_occurrence position id before :
 exists invocation,
 occurrences (invoke position id before) = put position invocation (occurrences before).
Proof.
 unfold invoke. destruct (last_occurrence before) as [[position' previous]|]; try destruct previous;
  rewrite remember_adds_only_the_selected_occurrence;
  destruct before; eexists; reflexivity.
Qed.

Theorem a_tool_keeps_its_position_when_later_work_is_grouped before first next id following :
 lookup first (occurrences (reading_layout before)) = Some following ->
 first <> next ->
 lookup first (occurrences (reading_layout (add next (Invoke id) before))) = Some following.
Proof.
 intros Found Distinct.
 unfold add, apply_event. cbn [reading_layout].
 rewrite on_layout_edits_layout.
 destruct before as [calls results current side starts anchors ranks].
 change (lookup first (occurrences (invoke next id current)) = Some following).
 destruct (invoke_adds_only_the_selected_occurrence next id current) as [call Occurrences].
 rewrite Occurrences.
 unfold lookup, put in *. rewrite Positions.gso; [exact Found|].
 intro Same. apply Distinct. now apply IndexedRegistry.key_injective.
Qed.
