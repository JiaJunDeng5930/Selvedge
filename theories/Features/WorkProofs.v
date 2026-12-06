From Selvedge.Kernel Require TaskBirth.
From Selvedge.Foundation Require Import RegistryProofs.
From Selvedge.Foundation Require IndexedRegistry.
From Stdlib Require Import String List NArith Lia.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import State Codec Numbers LifecycleProofs.
From Selvedge.Features Require Import Domain State Work WorkUIPatch.
Import ListNotations.
Module F:=Selvedge.Features.Domain.
Module K:=Selvedge.Kernel.State.
Module Slots:=IndexedRegistry.Slots.

(** A stale writer cannot overwrite source, revision, ownership or task state. *)
Theorem stale_ui_is_atomic : forall value id previous patch expected,
 Work.lookup id value = Some previous -> expected <> F.work_ui_revision previous ->
 decision_world (Work.patch_work id patch expected value) = value /\
 decision_effects (Work.patch_work id patch expected value) = [].
Proof.
 intros value id previous patch expected found different.
 unfold Work.patch_work. rewrite found.
 destruct (N.ltb (F.work_ui_revision previous) 4294967295); simpl.
 - apply N.eqb_neq in different. rewrite different. split; reflexivity.
 - split; reflexivity.
Qed.

Theorem admitted_creation_stores_the_new_work : forall value chosen name,
 let id := N.of_nat (List.length (F.feature_works (world_features value))) in
 name = Work.creation_name id chosen ->
 N.ltb id 4294967295 = true ->
 let updated := Work.create chosen value in
 Work.lookup id (decision_world updated) = Some (F.Work name "" 0 false) /\
 F.feature_task_owners (world_features (decision_world updated)) = F.feature_task_owners (world_features value) /\
 F.feature_graphs (world_features (decision_world updated)) = F.feature_graphs (world_features value) /\
 decision_effects updated = [].
Proof.
 intros value chosen name id Name Available; subst name.
 cbv zeta; unfold Work.create; cbv beta zeta; fold id; rewrite Available.
 cbn [decision_world decision_effects]; split.
 - unfold Work.lookup; cbn; apply Selvedge.Foundation.RegistryProofs.registry_lookup_at_appended_index.
 - repeat split; reflexivity.
Qed.

Theorem rename_preserves_shared_ui_and_ownership : forall value id previous name,
 Work.lookup id value = Some previous ->
 let updated := decision_world (Work.rename id name value) in
 Work.lookup id updated = Some (F.Work (proj1_sig name) (F.work_ui_source previous) (F.work_ui_revision previous) (F.work_archived previous)) /\
 F.feature_task_owners (world_features updated) = F.feature_task_owners (world_features value) /\
 F.feature_graphs (world_features updated) = F.feature_graphs (world_features value) /\
 world_tasks updated = world_tasks value.
Proof.
 intros value id previous name Found; cbv zeta.
 unfold Work.rename; rewrite Found; cbn [decision_world]; split.
 - unfold Work.lookup in *; cbn; now apply registry_replace_selected with previous.
 - repeat split; reflexivity.
Qed.

Theorem rename_preserves_other_works : forall value id name other,
 id <> other ->
 Work.lookup other (decision_world (Work.rename id name value)) = Work.lookup other value.
Proof.
 intros value id name other Different; unfold Work.rename.
 destruct (Work.lookup id value); [|reflexivity].
 unfold Work.lookup; cbn; now apply Selvedge.Foundation.RegistryProofs.registry_replace_other.
Qed.

Theorem shared_ui_patch_preserves_other_works : forall value id patch expected other,
 id <> other ->
 Work.lookup other (decision_world (Work.patch_work id patch expected value)) = Work.lookup other value.
Proof.
 intros value id patch expected other Different; unfold Work.patch_work.
 destruct (Work.lookup id value) as [previous|]; [|reflexivity].
 destruct (N.ltb (F.work_ui_revision previous) 4294967295); [|reflexivity].
 destruct (N.eqb expected (F.work_ui_revision previous)); [|reflexivity].
 destruct (WorkUIPatch.apply (F.work_ui_source previous) patch); [|reflexivity].
 unfold Work.lookup; cbn; now apply Selvedge.Foundation.RegistryProofs.registry_replace_other.
Qed.

Theorem shared_ui_patch_preserves_task_ownership : forall value id patch expected owner,
 Work.task_owner owner (decision_world (Work.patch_work id patch expected value)) = Work.task_owner owner value.
Proof.
 intros value id patch expected owner; unfold Work.patch_work.
 destruct (Work.lookup id value) as [previous|]; [|reflexivity].
 destruct (N.ltb (F.work_ui_revision previous) 4294967295); [|reflexivity].
 destruct (N.eqb expected (F.work_ui_revision previous)); [|reflexivity].
 destruct (WorkUIPatch.apply (F.work_ui_source previous) patch); reflexivity.
Qed.
Theorem failed_patch_is_atomic : forall value id previous patch expected reason,
 Work.lookup id value = Some previous ->
 WorkUIPatch.apply (F.work_ui_source previous) patch = WorkUIPatch.Fail reason ->
 decision_world (Work.patch_work id patch expected value) = value /\
 decision_effects (Work.patch_work id patch expected value) = [].
Proof.
 intros value id previous patch expected reason found failed.
 unfold Work.patch_work. rewrite found.
 destruct (N.ltb (F.work_ui_revision previous) 4294967295); [|split;reflexivity].
 destruct (N.eqb expected (F.work_ui_revision previous)); [rewrite failed|]; split; reflexivity.
Qed.
Theorem ui_requires_task_call : forall value patch expected,
 let refused := Work.apply_ui_patch None patch expected value in
 bool_default "ok" (decision_reply refused) true = false /\
 decision_world refused = value /\ decision_effects refused = [].
Proof. intros; repeat split; reflexivity. Qed.
Theorem own_birth_changes_only_ownership : forall origin before
 (owner : Work.owner_scope origin) (birth : TaskBirth.birth_result before) value tasks works,
 with_features (Selvedge.Features.State.with_task_owners
   (F.feature_task_owners (world_features value))
   (world_features (Work.own_birth owner birth value tasks works)))
   (Work.own_birth owner birth value tasks works) = value.
Proof.
 intros origin before owner birth [sequence tasks ticket environment projects features] TasksFrame WorksFrame.
 destruct features; reflexivity.
Qed.
Theorem witnessed_root_birth_records_its_work : forall origin before
 (owner : Work.owner_scope origin) (birth : TaskBirth.birth_result before) value tasks works,
 F.explicit_owner (TaskBirth.birth_id birth)
   (world_features (Work.own_birth owner birth value tasks works)) = Some (Work.owner_identity owner).
Proof.
 intros. unfold F.explicit_owner, F.task_owners_index, Json.reuse_projection.
 cbn [Work.own_birth world_features Selvedge.Features.State.with_task_owners
   F.feature_task_owners F.rebuild_task_ownership fold_right].
 unfold F.assign_task_owner. cbn [F.task_work_ids]. apply Slots.gss.
Qed.
Theorem new_root_ownership_preserves_existing_roots : forall origin before
 (owner : Work.owner_scope origin) (birth : TaskBirth.birth_result before) value tasks works other,
 other <> TaskBirth.birth_id birth ->
 F.explicit_owner other (world_features (Work.own_birth owner birth value tasks works)) =
 F.explicit_owner other (world_features value).
Proof.
 intros origin before owner birth value tasks works other Different.
 unfold F.explicit_owner, F.task_owners_index, Json.reuse_projection.
 cbn [Work.own_birth world_features Selvedge.Features.State.with_task_owners
   F.feature_task_owners F.rebuild_task_ownership fold_right].
 apply Slots.gso. intro Same. apply Different. now apply IndexedRegistry.key_injective.
Qed.

(** Explicit ownership wins; an unassociated fork inherits the closest
    explicitly owned ancestor, rather than assuming only roots have owners. *)
Theorem nearest_ancestor_owns_work : forall value child parent lineage owner,
 F.explicit_owner child value=None ->
 F.explicit_owner parent value=Some owner ->
 F.owner_id child (parent::lineage) value=Some owner.
Proof.
 intros value child parent lineage owner Child Parent.
 unfold F.explicit_owner in Child, Parent.
 unfold F.owner_id. cbn [F.lineage_owner]. now rewrite Child, Parent.
Qed.

(** An admitted exact-context patch changes the one Work-owned source and
    increments its revision. It cannot rewrite membership or Task execution. *)
Theorem admitted_patch_updates_shared_source : forall value id previous patch source,
 Work.lookup id value=Some previous ->
 N.ltb (F.work_ui_revision previous) 4294967295=true ->
 WorkUIPatch.apply (F.work_ui_source previous) patch=WorkUIPatch.Done source ->
 let updated:=decision_world (Work.patch_work id patch (F.work_ui_revision previous) value) in
 Work.lookup id updated=Some (F.Work (F.work_name previous) source (N.succ (F.work_ui_revision previous)) (F.work_archived previous)) /\
 F.feature_task_owners (world_features updated)=F.feature_task_owners (world_features value) /\
 F.feature_graphs (world_features updated)=F.feature_graphs (world_features value) /\
 world_tasks updated=world_tasks value.
Proof.
 intros value id previous patch source found available applied.
 cbv zeta. unfold Work.patch_work. rewrite found,available,N.eqb_refl,applied.
 cbn [decision_world]. split.
 - unfold Work.lookup in *. change
   (registry_at id (replace id (F.Work (F.work_name previous) source
     (N.succ (F.work_ui_revision previous)) (F.work_archived previous)) (F.feature_works (world_features value)))=
     Some (F.Work (F.work_name previous) source (N.succ (F.work_ui_revision previous)) (F.work_archived previous))).
   now apply registry_replace_selected with previous.
 - repeat split; reflexivity.
Qed.
