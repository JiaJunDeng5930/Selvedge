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
