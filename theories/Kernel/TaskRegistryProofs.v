From Stdlib Require Import List NArith Sorting.Permutation Sorting.Sorted SetoidList.
From Selvedge.Foundation Require IndexedRegistry.
From Selvedge.Kernel Require Import Domain TaskRegistry.
Import ListNotations.
Open Scope N_scope.

Lemma address_identity address : key (N.pred (N.pos address)) = address.
Proof.
 assert (Same : N.pos (key (N.pred (N.pos address))) = N.pos address).
 { unfold key, IndexedRegistry.key. rewrite N.succ_pos_spec. apply N.succ_pred. discriminate. }
 now injection Same.
Qed.
Lemma identity_address id : N.pred (N.pos (key id)) = id.
Proof. unfold key, IndexedRegistry.key. now rewrite N.succ_pos_spec, N.pred_succ. Qed.

Theorem selected_entries_are_ordered scope :
 Sorted (fun left right => N.leb (fst left) (fst right) = true) (selected_entries scope).
Proof. apply Ordered.Sorted_sort. Qed.

Theorem selected_entry_matches_its_index id task scope :
 In (id,task) (selected_entries scope) <-> index_at id scope = Some task.
Proof.
 unfold selected_entries, index_at.
 split; intros Selected.
 - apply (Permutation_in (id,task) (Permutation_sym (Ordered.Permuted_sort _))) in Selected.
   apply in_map_iff in Selected as [[address current] [Same Member]].
   inversion Same; subst.
   change (Slots.find (key (N.pred (N.pos address))) scope = Some task).
   rewrite address_identity.
   apply Slots.find_1, Slots.elements_2, InA_alt.
   exists (address,task); split; [split;reflexivity|exact Member].
 - apply (Permutation_in (id,task) (Ordered.Permuted_sort _)).
   apply in_map_iff. exists (key id,task); split; [now rewrite identity_address|].
   apply Slots.find_2, Slots.elements_1, InA_alt in Selected.
   destruct Selected as [[address current] [[Identity Same] Member]].
   change (key id = address) in Identity. cbn in Same.
   now subst.
Qed.

Theorem selected_scope_matches_the_task_rows accepts entries scope id task :
 agrees accepts entries scope ->
 In (id,task) (selected_entries scope) <->
 IndexedRegistry.lookup id entries = Some task /\ accepts task = true.
Proof.
 intros Agrees. rewrite selected_entry_matches_its_index, Agrees. unfold eligible.
 destruct (IndexedRegistry.lookup id entries) as [current|] eqn:Found; [|split;[discriminate|intros [Missing _]; discriminate]].
 destruct (accepts current) eqn:Accepts; split; intros Selected.
 - inversion Selected; subst. auto.
 - now destruct Selected as [Same _].
 - discriminate.
 - destruct Selected as [Same Enabled]. inversion Same; subst; congruence.
Qed.

Lemma empty_title_scope_agrees unissued : title_requests_agree unissued empty.
Proof. intro id. apply empty_scope_agrees. Qed.

Lemma append_title_scope_agrees unissued task table :
 title_requests_agree unissued table ->
 title_requests_agree unissued (append (unissued (IndexedRegistry.next (rows table))) task table).
Proof.
 intros Agrees id. cbn [append title_requests rows].
 destruct (N.eq_dec (IndexedRegistry.next (rows table)) id) as [<-|Different].
 - now rewrite index_task_at, IndexedRegistryProofs.lookup_append_new.
 - rewrite index_task_at_other by exact Different.
   rewrite IndexedRegistryProofs.lookup_append_before by (intro Same; apply Different; symmetry; exact Same).
   apply Agrees.
Qed.

Lemma replace_title_scope_agrees unissued task table id :
 title_requests_agree unissued table ->
 title_requests_agree unissued (replace_if_present (unissued id) id task table).
Proof.
 intros Agrees other. unfold replace_if_present.
 destruct (N.ltb_spec0 id (IndexedRegistry.next (rows table))) as [Present|]; [|apply Agrees].
 cbn [title_requests rows]. destruct (N.eq_dec id other) as [<-|Different].
 - now rewrite index_task_at, IndexedRegistryProofs.lookup_put_present.
 - rewrite index_task_at_other, IndexedRegistryProofs.lookup_put_other by exact Different.
   apply Agrees.
Qed.

Lemma extend_title_scope_agrees unissued tasks table :
 title_requests_agree unissued table -> title_requests_agree unissued (extend unissued tasks table).
Proof.
 revert table. induction tasks as [|task rest IH]; intros table Agrees; [exact Agrees|].
 cbn [extend fold_left]. apply IH, append_title_scope_agrees, Agrees.
Qed.

Theorem restored_title_scope_agrees unissued tasks :
 title_requests_agree unissued (from_list unissued tasks).
Proof. apply extend_title_scope_agrees, empty_title_scope_agrees. Qed.

Theorem title_scope_matches_the_unissued_task unissued table id task :
 title_requests_agree unissued table ->
 In (id, task) (selected_entries (title_requests table)) <->
 IndexedRegistry.lookup id (rows table) = Some task /\ (unissued id && title_candidate task)%bool = true.
Proof.
 intros Agrees. rewrite selected_entry_matches_its_index, Agrees. unfold eligible.
 destruct (IndexedRegistry.lookup id (rows table)) as [current|]; [|intuition discriminate].
 destruct (unissued id && title_candidate current)%bool eqn:Candidate; split.
 - intro Same. inversion Same; subst. auto.
 - now intros [Same _].
 - discriminate.
 - intros [Same Eligible]. inversion Same; subst. congruence.
Qed.
