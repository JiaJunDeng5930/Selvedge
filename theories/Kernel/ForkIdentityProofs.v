From Stdlib Require Import String List Bool NArith MSetFacts OrdersEx PeanoNat Lia.
From Selvedge.Foundation Require Import FreshNames FreshNamesProofs.
From Selvedge.Foundation Require Json ModelWire.
From Selvedge.Kernel Require Import Domain History ContextSelection Tasks.
From Selvedge.Kernel Require Numbers.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.
Module CallFacts := MSetFacts.WFactsOn String_as_OT ModelWire.Calls.

Local Definition longer_name earlier later :=
 if Nat.leb (String.length earlier) (String.length later) then later else earlier.
Local Lemma longer_name_associates first second third :
 longer_name first (longer_name second third) = longer_name (longer_name first second) third.
Proof.
 unfold longer_name.
 destruct (Nat.leb (String.length first) (String.length second)) eqn:First;
 destruct (Nat.leb (String.length second) (String.length third)) eqn:Second;
 destruct (Nat.leb (String.length first) (String.length third)) eqn:Outer;
 rewrite ?First, ?Second, ?Outer; try reflexivity.
 all: repeat match goal with
  | Eq : Nat.leb _ _ = true |- _ => apply Nat.leb_le in Eq
  | Eq : Nat.leb _ _ = false |- _ => apply Nat.leb_gt in Eq
  end; lia.
Qed.
Local Lemma longest_name_append earlier later :
 longest_name (earlier ++ later) = longer_name (longest_name earlier) (longest_name later).
Proof.
 induction earlier as [|first rest IH].
 - reflexivity.
 - change (longer_name first (longest_name (rest ++ later)) =
     longer_name (longer_name first (longest_name rest)) (longest_name later)).
   rewrite IH. apply longer_name_associates.
Qed.
Local Lemma longest_singleton name : longest_name [name] = name.
Proof. now destruct name. Qed.

Definition fork_message_call_ids item :=
 match history_call_identity item with Some id => [id] | None => [] end.
Definition fork_call_ids task :=
 flat_map fork_message_call_ids (task_history task) ++ Tasks.fork_live_call_ids task.
Local Definition longest_history_name history :=
 longest_name (flat_map fork_message_call_ids history).
Local Definition longest_call_observed history before :=
 facts_longest_call_name (current_history_facts before) =
 (String.length (longest_history_name history),longest_history_name history).

Local Lemma longer_name_with_empty name : longer_name name "" = name.
Proof. now destruct name. Qed.

Local Lemma remember_call_name_selects name item :
 remember_longest_call_name (String.length name,name) item =
 let selected := longer_name name (longest_name (fork_message_call_ids item)) in
 (String.length selected,selected).
Proof.
 unfold remember_longest_call_name, fork_message_call_ids.
 destruct (history_call_identity item) as [id|].
 - rewrite longest_singleton. unfold longer_name. cbn [fst].
   now destruct (Nat.leb (String.length name) (String.length id)).
 - cbn [longest_name]. now rewrite longer_name_with_empty.
Qed.

Local Lemma observe_call_name_appends history observed entry :
 longest_call_observed history observed ->
 longest_call_observed (history ++ [entry]) (observe_history_entry observed entry).
Proof.
 unfold longest_call_observed.
 intro Previous.
 change (remember_longest_call_name (facts_longest_call_name (current_history_facts observed)) entry =
   (String.length (longest_history_name (history ++ [entry])),longest_history_name (history ++ [entry]))).
 rewrite Previous, remember_call_name_selects.
 unfold longest_history_name. rewrite flat_map_app, longest_name_append.
 cbn [flat_map]. now rewrite app_nil_r.
Qed.
Local Lemma observe_call_names history entries observed :
 longest_call_observed history observed ->
 longest_call_observed (history ++ entries) (fold_left observe_history_entry entries observed).
Proof.
 revert history observed.
 induction entries as [|item rest IH]; intros history observed Previous.
 - now rewrite app_nil_r.
 - cbn [fold_left].
   change (longest_call_observed (history ++ ([item] ++ rest))
     (fold_left observe_history_entry rest (observe_history_entry observed item))).
   rewrite app_assoc. apply IH. now apply observe_call_name_appends.
Qed.

Lemma task_longest_call_name_matches_the_original_history task :
 task_longest_call_name task = longest_history_name (task_history task).
Proof.
 unfold task_longest_call_name, task_history_observation, history_observation_at, observe_messages, Json.reuse_transition.
 cbn [snd].
 change (snd (facts_longest_call_name (current_history_facts
   (fold_left observe_history_entry (task_history task) empty_history_observation))) =
   longest_history_name (task_history task)).
 pose proof (observe_call_names [] (task_history task) empty_history_observation eq_refl) as Found.
 cbn [app longest_call_observed] in Found. now rewrite Found.
Qed.

(** The shorter input to the same name selection preserves every character,
    including the later winner among equal-length names. *)
Theorem manual_fork_identity_selects_the_same_name ticket task :
 Tasks.manual_fork_identity ticket task =
 fresh_name ("manual-fork-" ++ Numbers.number_text ticket ++ "-") (fork_call_ids task).
Proof.
 unfold Tasks.manual_fork_identity, fresh_name, fork_call_ids.
 rewrite task_longest_call_name_matches_the_original_history, longest_name_append.
 reflexivity.
Qed.

Theorem manual_fork_identity_fresh : forall ticket task identity,
 In identity (fork_call_ids task) ->
 Tasks.manual_fork_identity ticket task <> identity.
Proof.
 intros ticket task identity Present.
 rewrite manual_fork_identity_selects_the_same_name.
 apply FreshNamesProofs.fresh_name_is_fresh; [discriminate|exact Present].
Qed.

Theorem manual_fork_identity_fresh_history : forall ticket task message identity,
 In message (task_history task) ->
 In identity (fork_message_call_ids message) ->
 Tasks.manual_fork_identity ticket task <> identity.
Proof.
 intros ticket task message identity Message Identity.
 apply manual_fork_identity_fresh.
 unfold fork_call_ids, Tasks.fork_live_call_ids; apply in_or_app; left.
 apply in_flat_map; exists message; auto.
Qed.

Theorem manual_fork_identity_fresh_pending : forall ticket task invocation,
 In invocation (History.pending_invocations (task_activity task)) ->
 Tasks.manual_fork_identity ticket task <> call_id invocation.
Proof.
 intros ticket task invocation Present; apply manual_fork_identity_fresh.
 unfold fork_call_ids, Tasks.fork_live_call_ids; apply in_or_app; right.
 apply in_or_app; left; apply in_map; exact Present.
Qed.

Theorem manual_fork_identity_fresh_operation : forall ticket task operation,
 In operation (task_operations task) ->
 Tasks.manual_fork_identity ticket task <> call_id (operation_call operation).
Proof.
 intros ticket task operation Present; apply manual_fork_identity_fresh.
 unfold fork_call_ids, Tasks.fork_live_call_ids; apply in_or_app; right.
 apply in_or_app; right; apply in_map_iff.
 exists operation; split; [reflexivity|exact Present].
Qed.

Lemma fork_receipt_preserves_other_output : forall history invocation owner branch identity,
 call_id invocation <> identity ->
 ContextSelection.has_output
   (history ++ [FunctionCall invocation; ForkReceipt owner invocation branch]) identity =
 ContextSelection.has_output history identity.
Proof.
 intros history invocation owner branch identity Different.
 unfold ContextSelection.has_output, ContextSelection.call_outputs. rewrite fold_left_app.
 destruct invocation. cbn [fold_left ContextSelection.record_call_output].
 now apply CallFacts.add_neq_b.
Qed.

Theorem manual_fork_receipt_preserves_operation_output :
 forall ticket task operation owner branch arguments,
 In operation (task_operations task) ->
 let invocation := Call (Tasks.manual_fork_identity ticket task) "fork_task" arguments InitialAttempt in
 ContextSelection.has_output
   (task_history task ++ [FunctionCall invocation; ForkReceipt owner invocation branch])
   (call_id (operation_call operation)) =
 ContextSelection.has_output (task_history task) (call_id (operation_call operation)).
Proof.
 intros ticket task operation owner branch arguments Present; cbn zeta.
 apply fork_receipt_preserves_other_output.
 now apply manual_fork_identity_fresh_operation.
Qed.
