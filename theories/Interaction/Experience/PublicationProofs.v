From Stdlib Require Import Bool List NArith PeanoNat String Lia.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Domain DomainHistoryProofs HistoryReferences State.
From Selvedge.Interaction Require Import HistoryWindow HistoryWindowProofs.
From Selvedge.Interaction.Experience Require Import Publication.
Open Scope string_scope.

Theorem browser_history_page_reads_the_committed_range id start count window tools outputs value task :
 State.find_task id value = Some task ->
 (start <= N.of_nat (Domain.task_history_length task))%N ->
 exists page, task_history_page id start (Some count) window tools outputs value = HistoryPage page /\
 field "history" page = Some (history_json value id
   (firstn (N.to_nat count) (skipn (N.to_nat start) (Domain.task_history task)))).
Proof.
 intros Found Before. unfold task_history_page. rewrite Found, (proj2 (N.ltb_ge _ _) Before).
 eexists. split; [reflexivity|].
 rewrite <- DomainHistoryProofs.task_history_page. reflexivity.
Qed.

(** The reader can assemble any requested passage using only its resident
    records and the range returned by the service. A change of direction
    can reuse either end, and a jump can replace the whole passage. *)
Theorem planned_page_reconstructs_the_committed_passage id value task resident wanted tools outputs :
 State.find_task id value = Some task ->
 (first wanted <= finish wanted <= N.of_nat (Domain.task_history_length task))%N ->
 let plan := read_plan resident wanted in
 let part := requested plan in
 let records := map (HistoryReferences.conversation_message value id) (Domain.task_history task) in
 exists page delivered,
   task_history_page id (first part) (Some (width part)) (Some (first wanted,width wanted))
     tools outputs value = HistoryPage page /\
   field "history" page = Some (JArray delivered) /\
   assemble resident plan (passage resident records) delivered = passage wanted records.
Proof.
 intros Found [Ordered Within] plan part records.
 assert (Fits : (first part <= N.of_nat (Domain.task_history_length task))%N).
 { unfold part, plan, read_plan. destruct (_ && _)%bool; cbn [requested first];
   [|destruct (_ && _)%bool; cbn [requested first]]; lia. }
 destruct (browser_history_page_reads_the_committed_range id (first part) (width part)
   (Some (first wanted,width wanted)) tools outputs value task Found Fits) as [page [Read Messages]].
 exists page, (passage part records). split; [exact Read|]. split.
 - unfold passage, records. now rewrite skipn_map, firstn_map.
 - apply read_plan_preserves_passage.
Qed.

Theorem task_publication_bounds_appended_history inherited task messages appended :
 task_publication_appended inherited task messages = Some appended ->
 (List.length appended <= N.to_nat HistoryWindow.maximum)%nat.
Proof.
 unfold task_publication_appended.
 destruct (negb inherited && Nat.leb (Domain.task_history_length task) (N.to_nat HistoryWindow.maximum) &&
   Nat.leb (List.length messages) (N.to_nat HistoryWindow.maximum))%bool eqn:Included; [|discriminate].
 intros Found. inversion Found; subst appended.
 apply Nat.leb_le. repeat rewrite andb_true_iff in Included. tauto.
Qed.
