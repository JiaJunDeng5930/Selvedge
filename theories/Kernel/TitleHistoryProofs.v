From Stdlib Require Import String List NArith PeanoNat Lia.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Domain DomainHistoryProofs.
Import ListNotations.
Open Scope nat_scope.

Definition earlier_records_are_ineligible (observe : message -> option string) (records : list message) before :=
 forall index entry, index < before -> nth_error records index = Some entry -> observe entry = None.

Definition earliest_position (observe : message -> option string) records selected :=
 match selected with
 | Some position => exists entry text,
     nth_error records (N.to_nat position) = Some entry /\ observe entry = Some text /\
     earlier_records_are_ineligible observe records (N.to_nat position)
 | None => earlier_records_are_ineligible observe records (List.length records) end.

Local Lemma appending_retains_the_earliest_position observe records entry selected :
 earliest_position observe records selected ->
 earliest_position observe (records ++ [entry])
   (remember_first_position observe entry (N.of_nat (List.length records)) selected).
Proof.
 destruct selected as [position|]; cbn [earliest_position remember_first_position]; intro Earliest.
 - destruct Earliest as [old [text [At [Read Earlier]]]].
   assert (BeforeEnd : N.to_nat position < List.length records).
   { apply nth_error_Some. congruence. }
   exists old,text. split; [now rewrite nth_error_app1|].
   split; [exact Read|]. intros index item Below AtItem.
   rewrite nth_error_app1 in AtItem by lia. now apply (Earlier index item).
 - destruct (observe entry) as [text|] eqn:Read; cbn [option_map earliest_position].
   + rewrite Nat2N.id. exists entry,text. split.
     * rewrite nth_error_app2 by lia. now rewrite Nat.sub_diag.
     * split; [exact Read|]. intros index item Below AtItem.
       rewrite nth_error_app1 in AtItem by exact Below. now apply (Earliest index item).
   + intros index item Below AtItem. rewrite length_app in Below. cbn [List.length] in Below.
     destruct (Nat.lt_ge_cases index (List.length records)) as [Earlier|AtEnd].
     * rewrite nth_error_app1 in AtItem by exact Earlier. now apply (Earliest index item).
     * rewrite nth_error_app2 in AtItem by exact AtEnd.
       replace (index - List.length records) with 0 in AtItem by lia.
       inversion AtItem; subst. exact Read.
Qed.

Local Lemma title_positions_follow_the_committed_order records :
 let observed := current_history_facts (fold_left observe_history_entry records empty_history_observation) in
 facts_length observed = N.of_nat (List.length records) /\
 earliest_position request_text records (facts_first_request observed) /\
 earliest_position spoken_title records (facts_first_spoken_title observed).
Proof.
 induction records as [|entry records [Length [Request Spoken]]] using rev_ind.
 - cbn. repeat split; intros index item Before; lia.
 - rewrite fold_left_app.
   cbn [fold_left observe_history_entry current_history_facts facts_length facts_first_request facts_first_spoken_title].
   rewrite Length. split.
   + rewrite length_app, Nat2N.inj_add. cbn [List.length N.of_nat]. lia.
   + split; apply appending_retains_the_earliest_position; assumption.
Qed.

Definition earliest_text (observe : message -> option string) records selected :=
 match selected with
 | Some text => exists index entry,
     nth_error records index = Some entry /\ observe entry = Some text /\
     earlier_records_are_ineligible observe records index
 | None => earlier_records_are_ineligible observe records (List.length records) end.

Local Lemma reading_an_earliest_position_returns_its_text observe position task :
 earliest_position observe (task_history task)
   (position (current_history_facts (task_history_observation task))) ->
 earliest_text observe (task_history task) (first_history_text observe position task).
Proof.
 unfold first_history_text. destruct (position (current_history_facts (task_history_observation task))) as [index|];
   cbn [earliest_position earliest_text]; [|tauto].
 intros [entry [text [At [Read Earlier]]]]. rewrite task_history_item, At, Read.
 exists (N.to_nat index),entry. now repeat split.
Qed.

Theorem first_request_selects_the_earliest_eligible_text task :
 exists selected, earliest_text request_text (task_history task) selected /\
 task_first_request task = match selected with Some text => text | None => ""%string end.
Proof.
 exists (first_history_text request_text facts_first_request task). split; [|reflexivity].
 apply reading_an_earliest_position_returns_its_text.
 exact (proj1 (proj2 (title_positions_follow_the_committed_order (task_history task)))).
Qed.

Theorem first_spoken_title_selects_the_earliest_eligible_text task :
 earliest_text spoken_title (task_history task) (task_first_spoken_title task).
Proof.
 apply reading_an_earliest_position_returns_its_text.
 exact (proj2 (proj2 (title_positions_follow_the_committed_order (task_history task)))).
Qed.
