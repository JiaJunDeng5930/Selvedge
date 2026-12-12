From Stdlib Require Import List PeanoNat Lia.
From Selvedge.Foundation Require Import ChunkedSequenceEditProofs.
From Selvedge.Foundation Require ChunkedSequence ChunkedSequenceProofs Json.
From Selvedge.Kernel Require Import Domain.
From Selvedge.Kernel Require History.
Import ListNotations.

(** A fork with no new input retains the existing conversation in order. *)
Theorem insert_before_last_message_retains_earlier_history receipt last history prefix :
 chronological_history history = prefix ++ [last] ->
 chronological_history (insert_before_last_message receipt last history) =
 prefix ++ [receipt; last].
Proof.
 intro Source. unfold insert_before_last_message, observe_messages, Json.reuse_transition.
 change (ChunkedSequence.contents
   (ChunkedSequence.append last (ChunkedSequence.replace_last receipt history)) =
   prefix ++ [receipt; last]).
 rewrite ChunkedSequenceProofs.contents_append, (replace_last_preserves_prefix history prefix last receipt Source).
 now rewrite <- app_assoc.
Qed.

(** The Gallina interpreter discards the value written into the extraction
    cache. Read the key and transition closure from the production definition
    here so that the theorem still checks the value it actually supplies. *)
Local Definition inserted_history_cache receipt last history :
 ChunkedSequence.t message * history_observation :=
 ltac:(
   let body := eval cbv beta zeta delta [insert_before_last_message]
     in (insert_before_last_message receipt last history) in
   lazymatch body with
   | fst (observe_messages ?before ?next ?advance) =>
       exact (next, fst (advance (history_observation_at before)))
   end).

Local Lemma observe_last_remembers_previous_facts prefix last history :
 chronological_history history = prefix ++ [last] ->
 preceding_history_facts (history_observation_at history) =
 current_history_facts (fold_left observe_history_entry prefix empty_history_observation).
Proof.
 intro Source.
 change (preceding_history_facts
   (fold_left observe_history_entry (chronological_history history) empty_history_observation) =
   current_history_facts (fold_left observe_history_entry prefix empty_history_observation)).
 now rewrite Source, fold_left_app.
Qed.

Local Lemma an_entry_uses_only_the_previous_current_facts prior entry :
 let current := current_history_facts prior in
 observe_history_entry (HistoryObservation current current) entry = observe_history_entry prior entry.
Proof. now destruct prior. Qed.

Theorem inserting_before_the_final_message_caches_the_rebuilt_history_observation receipt last history prefix :
 chronological_history history = prefix ++ [last] ->
 inserted_history_cache receipt last history =
  (insert_before_last_message receipt last history,
   history_observation_at (insert_before_last_message receipt last history)).
Proof.
 intro Source.
 pose proof (insert_before_last_message_retains_earlier_history receipt last history prefix Source) as Updated.
 unfold inserted_history_cache. f_equal; try reflexivity.
 change (observe_history_entry (observe_history_entry
    (HistoryObservation (preceding_history_facts (history_observation_at history))
       (preceding_history_facts (history_observation_at history))) receipt) last =
   fold_left observe_history_entry (chronological_history (insert_before_last_message receipt last history))
     empty_history_observation).
 rewrite Updated, fold_left_app, (observe_last_remembers_previous_facts prefix last history Source).
 cbn [fold_left]. now rewrite an_entry_uses_only_the_previous_current_facts.
Qed.

Local Lemma history_terminal_item history prefix last :
 chronological_history history = prefix ++ [last] ->
 ChunkedSequence.item_at (Nat.pred (ChunkedSequence.length history)) history = Some last.
Proof.
 intro Source.
 rewrite ChunkedSequenceProofs.item_at_contents, <- ChunkedSequenceProofs.length_contents.
 change (nth_error (chronological_history history)
   (Nat.pred (List.length (chronological_history history))) = Some last).
 rewrite Source, length_app. cbn [List.length].
 replace (Nat.pred (List.length prefix + 1)) with (List.length prefix) by lia.
 rewrite nth_error_app2 by lia. now rewrite Nat.sub_diag.
Qed.

(** The condition is the successful final-user branch of the actual fork
    operation. Its returned sequence is also the key of the rebuilt cache. *)
Theorem a_fork_inserts_its_receipt_before_the_final_user_message receipt history contents :
 ChunkedSequence.item_at (Nat.pred (ChunkedSequence.length history)) history = Some (UserMessage contents) ->
 exists prefix,
   chronological_history history = prefix ++ [UserMessage contents] /\
   chronological_history (History.fork_receipt_without_input receipt history) = prefix ++ [receipt; UserMessage contents] /\
   inserted_history_cache receipt (UserMessage contents) history =
    (History.fork_receipt_without_input receipt history,
     history_observation_at (History.fork_receipt_without_input receipt history)).
Proof.
 intro Terminal.
 remember (chronological_history history) as prior eqn:Before.
 induction prior as [|last prefix _] using rev_ind.
 - rewrite ChunkedSequenceProofs.item_at_contents in Terminal.
   change (nth_error (chronological_history history) (Nat.pred (ChunkedSequence.length history)) = Some (UserMessage contents)) in Terminal.
   rewrite <- Before in Terminal. now destruct (Nat.pred (ChunkedSequence.length history)).
 - symmetry in Before.
   pose proof (history_terminal_item history prefix last Before) as Selected.
   rewrite Terminal in Selected. injection Selected as <-.
   exists prefix. split; [reflexivity|].
   unfold History.fork_receipt_without_input. rewrite Terminal. split.
   + now apply insert_before_last_message_retains_earlier_history.
   + exact (inserting_before_the_final_message_caches_the_rebuilt_history_observation
       receipt (UserMessage contents) history prefix Before).
Qed.
