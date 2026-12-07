From Stdlib Require Import List Bool NArith.
From Selvedge.Foundation Require Import RegistryProofs.
From Selvedge.Foundation Require IndexedRegistry.
From Selvedge.Kernel Require Import State.
From Selvedge.Kernel Require TaskRegistry.

Theorem identity_allocation_advances_its_supply : forall space value,
 let '(identity, allocated) := allocate_identity space value in
 (next_identity space value <= identity)%N /\
 (identity < next_identity space allocated)%N.
Proof.
 intros [] value; split; auto using N.le_refl, N.lt_succ_diag_r.
Qed.

Local Lemma address_selects_task id address :
 address = IndexedRegistry.key id <-> N.pred (N.pos address) = id.
Proof.
 unfold IndexedRegistry.key. split.
 - intros ->. now rewrite N.succ_pos_spec, N.pred_succ.
 - intros <-. assert (Positive : N.pos (N.succ_pos (N.pred (N.pos address))) = N.pos address).
   { rewrite N.succ_pos_spec, N.succ_pred; [reflexivity|discriminate]. }
   now injection Positive.
Qed.

Local Lemma replacing_found_task world id before after queried :
 find_task queried world = Some before ->
 find_task queried (put_task id after world) = Some (if N.eqb queried id then after else before).
Proof.
 intros Found. rewrite !find_task_as_list in *. rewrite world_tasks_updated.
 destruct (N.eqb_spec queried id) as [->|Different].
 - eapply registry_replace_selected; exact Found.
 - now rewrite registry_replace_other by congruence.
Qed.

Theorem active_task_edits_reach_the_selected_task edit value id task :
 find_task id value = Some task ->
 find_task id (edit_active_tasks edit value) =
 Some (if TaskRegistry.active_candidate task then (match edit id task with Some replacement => replacement | None => task end) else task).
Proof.
 intros Found. unfold edit_active_tasks. rewrite IndexedRegistry.Slots.fold_1.
 set (table := world_task_registry value).
 set (entries := IndexedRegistry.Slots.elements (TaskRegistry.active table)).
 set (key := IndexedRegistry.key id).
 set (selected := fun entry : positive * Domain.task => Pos.eqb (fst entry) key).
 set (install := fun current (entry : positive * Domain.task) =>
   let owner := N.pred (N.pos (fst entry)) in
   match edit owner (snd entry) with
   | Some replacement => put_task owner replacement current | None => current end).
 change (find_task id (fold_left install entries value) =
  Some (if TaskRegistry.active_candidate task then
    match edit id task with Some replacement => replacement | None => task end else task)).
 assert (Active : IndexedRegistry.Slots.find key (TaskRegistry.active table) =
  if TaskRegistry.active_candidate task then Some task else None).
 { unfold key, table. change (TaskRegistry.index_at id (TaskRegistry.active (world_task_registry value)) =
    if TaskRegistry.active_candidate task then Some task else None).
   rewrite (TaskRegistry.active_agrees (world_task_registry value)).
   change (TaskRegistry.eligible TaskRegistry.active_candidate (find_task id value) =
    if TaskRegistry.active_candidate task then Some task else None).
   now rewrite Found. }
 assert (Membership : existsb selected entries = TaskRegistry.active_candidate task).
 { apply eq_true_iff_eq. rewrite existsb_exists. split.
   - intros [[address current] [Present Match]]. apply Pos.eqb_eq in Match; cbn in Match; subst address.
     apply IndexedRegistry.Slots.elements_complete in Present. rewrite Active in Present.
     destruct (TaskRegistry.active_candidate task); congruence.
   - intros Eligible. exists (key,task). split; [|apply Pos.eqb_refl].
     unfold entries. apply IndexedRegistry.Slots.elements_correct. now rewrite Active, Eligible. }
 assert (Read : forall address current, In (address,current) entries -> address = key -> current = task).
 { intros address current Present ->. unfold entries in Present.
   apply IndexedRegistry.Slots.elements_complete in Present. rewrite Active in Present.
   destruct (TaskRegistry.active_candidate task); congruence. }
 assert (Across : forall rows before prior,
  (forall address current, In (address,current) rows -> address = key -> current = task) ->
  find_task id before = Some prior ->
  find_task id (fold_left install rows before) =
   Some (if existsb selected rows then (match edit id task with Some replacement => replacement | None => prior end) else prior)).
 { induction rows as [|[address current] rest IH]; intros before prior Consistent Present; [exact Present|].
   cbn [fold_left existsb].
   assert (Tail : forall address' current', In (address',current') rest -> address' = key -> current' = task).
   { intros address' current' Present' Same. exact (Consistent address' current' (or_intror Present') Same). }
   change (find_task id (fold_left install rest (install before (address,current))) =
    Some (if Pos.eqb address key || existsb selected rest then (match edit id task with Some replacement => replacement | None => prior end) else prior)).
   destruct (Pos.eqb_spec address key) as [Same|Different].
   - assert (Current : current = task) by (exact (Consistent address current (or_introl eq_refl) Same)).
     subst current.
     apply address_selects_task in Same. unfold install at 2; cbn [fst snd]; rewrite Same.
     destruct (edit id task) as [replacement|] eqn:Edit.
     + rewrite (IH (put_task id replacement before) replacement Tail).
       * rewrite ?Edit. now destruct (existsb selected rest).
       * rewrite replacing_found_task with (before:=prior) by exact Present. now rewrite N.eqb_refl.
     + rewrite (IH before prior Tail Present), ?Edit. now destruct (existsb selected rest).
   - unfold install at 2; cbn [fst snd]. apply IH; [exact Tail|].
     destruct (edit (N.pred (N.pos address)) current) as [replacement|]; [|exact Present].
     rewrite replacing_found_task with (before:=prior) by exact Present.
     destruct (N.eqb_spec id (N.pred (N.pos address))); [|reflexivity].
     exfalso. apply Different, address_selects_task. congruence. }
 now rewrite (Across entries value task Read Found), Membership.
Qed.
