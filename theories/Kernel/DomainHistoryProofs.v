From Stdlib Require Import List.
From Selvedge.Foundation Require ChunkedSequenceProofs.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Domain.

Lemma chronological_history_extend entries history :
 chronological_history (extend_messages entries history) = (chronological_history history ++ entries)%list.
Proof. apply ChunkedSequenceProofs.contents_extend. Qed.

Lemma task_history_with_history history value :
 task_history (with_history history value) = history.
Proof.
 destruct value. apply ChunkedSequenceProofs.contents_from_list.
Qed.

Lemma task_history_append messages value :
 task_history (append_history messages value) = (task_history value ++ messages)%list.
Proof.
 destruct value. apply ChunkedSequenceProofs.contents_extend.
Qed.

Lemma task_history_count value :
 task_history_length value = List.length (task_history value).
Proof. symmetry; apply ChunkedSequenceProofs.length_contents. Qed.

Lemma task_history_page start count value :
 task_history_range start count value = firstn count (skipn start (task_history value)).
Proof. apply ChunkedSequenceProofs.range_contents. Qed.

Lemma task_history_suffix start value :
 task_history_after start value = skipn start (task_history value).
Proof. apply ChunkedSequenceProofs.after_contents. Qed.

Lemma task_history_item position value :
 task_history_at position value = nth_error (task_history value) position.
Proof. apply ChunkedSequenceProofs.item_at_contents. Qed.

Ltac simplify_history :=
 unfold task_history, chronological_history, reuse_observation;
 cbn -[ChunkedSequence.contents ChunkedSequence.extend ChunkedSequence.append ChunkedSequence.from_list];
 repeat first
   [ rewrite ChunkedSequenceProofs.contents_from_list
   | rewrite ChunkedSequenceProofs.contents_extend
   | rewrite ChunkedSequenceProofs.contents_append ].

(** Incremental extraction can retain this observation at the identity of the
    new immutable sequence. Rebuilding it at restoration has the same meaning. *)
Theorem append_observes_only_new_history_from_the_previous_observation entries history :
 history_observation_at (extend_messages entries history) =
 fold_left observe_history_entry entries (history_observation_at history).
Proof.
 unfold history_observation_at, observe_messages, reuse_transition.
 change (fold_left observe_history_entry
   (chronological_history (extend_messages entries history)) empty_history_observation =
   fold_left observe_history_entry entries
     (fold_left observe_history_entry (chronological_history history) empty_history_observation)).
 now rewrite chronological_history_extend, fold_left_app.
Qed.

Local Lemma same_output_address a b : OutputAddress.eq a b <-> a = b.
Proof.
 destruct a as [owner [ticket part]], b as [owner' [ticket' part']].
 change (owner = owner' /\ (ticket = ticket' /\ part = part') <->
   (owner,(ticket,part)) = (owner',(ticket',part'))).
 split; [intros [-> [-> ->]]|intros H; inversion H]; auto.
Qed.

Local Lemma recorded_outputs address entries previous :
 CommittedOutputs.In address
   (facts_outputs (current_history_facts (fold_left observe_history_entry entries previous))) <->
 In (Some address) (map interactive_output_address entries) \/
 CommittedOutputs.In address (facts_outputs (current_history_facts previous)).
Proof.
 revert previous. induction entries as [|entry rest IH]; intros previous; cbn [fold_left map In].
 - tauto.
 - rewrite IH.
   cbn [current_history_facts facts_outputs observe_history_entry].
   unfold remember_output. destruct (interactive_output_address entry) as [selected|].
   + rewrite CommittedOutputs.add_spec, same_output_address.
     assert (Some selected = Some address <-> address = selected) by (split; intro Eq; inversion Eq; auto).
     tauto.
   + assert (None <> Some address) by discriminate. tauto.
Qed.

(** Resolve a live part independently of the reader's current history window. *)
Theorem task_committed_output_exact owner part task :
 task_committed_output owner part task = true <->
 exists entry, In entry (task_history task) /\ interactive_output_address entry = Some (owner,part).
Proof.
 unfold task_committed_output.
 change (task_history_observation task) with (fold_left observe_history_entry (task_history task) empty_history_observation).
 rewrite CommittedOutputs.mem_spec, recorded_outputs, in_map_iff.
 cbn [current_history_facts facts_outputs empty_history_observation empty_history_facts].
 split.
 - intros [[entry [Address Present]]|Empty].
   + exists entry. auto.
   + exact (False_ind _ (CommittedOutputs.empty_spec Empty)).
 - intros [entry [Present Address]]. left. exists entry. auto.
Qed.
