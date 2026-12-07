From Stdlib Require Import List NArith.
From Selvedge.Foundation Require ChunkedSequence.
From Selvedge.Programming Require Import Focus.
From Selvedge.Kernel Require Import Domain State.
From Selvedge.Kernel Require OperationPublication.
From Selvedge.Kernel Require Import TaskScope.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
Import ListNotations.
Open Scope list_scope.

Inductive status := RunningStatus | FrozenStatus | StoppedStatus | ArchivedStatus.

(** Task operations can update execution progress and append receipts.  They
    cannot replace history or rewrite the creation contract and ancestry. *)
Record mutable := Mutable {
 current_lifecycle : lifecycle;
 current_queued : list content;
 current_model_cursor : nat
}.
Definition task_parts (value : task) :=
 ((Mutable (task_lifecycle value) (task_queued value) (task_model_cursor value),
   task_messages value),
  (task_contract value, task_current_profile value, task_current_settings value,
   task_lineage value, task_side_handoff value)).
Definition from_parts
 (parts : (mutable * ChunkedSequence.t message) * (contract * profile * task_settings * list N * option side_handoff)) :=
 let '((current,history),(contract,profile,settings,lineage,handoff)) := parts in
 Task contract profile settings
   (current_lifecycle current) history (current_queued current) lineage handoff
   (current_model_cursor current).
Definition task_focus : Focus.t task (mutable * ChunkedSequence.t message).
Proof.
 refine (Focus.Focus _ _ _ task_parts from_parts _ _).
 - intros []; reflexivity.
 - intros [[[] history] [[[[contract profile] settings] lineage] handoff]]; reflexivity.
Defined.

Record edit := BuildEdit {
 transition : mutable -> mutable * option (list message)
}.
Definition Edit (update : mutable -> mutable) (appended : option (list message)) :=
 BuildEdit (fun current => (update current,appended)).
Definition update (change : edit) (current : mutable) := fst (transition change current).
Definition modify (change : mutable -> mutable) := Edit change None.
Definition ChangeStatus (next : status) := modify (fun current =>
 let '(phase,operations) := match current_lifecycle current with
 | Running phase operations | Frozen phase operations | Stopped phase operations => (phase,operations)
 | Archived operations => (Idle,operations) end in
 set current_lifecycle (fun _ => match next with
 | RunningStatus => Running phase operations | FrozenStatus => Frozen phase operations
 | StoppedStatus => Stopped phase operations | ArchivedStatus => Archived operations end) current).
Definition ChangePhase (next : activity) := modify (fun current =>
 set current_lifecycle (change_activity next) current).
Definition AppendHistory (messages : list message) := Edit (fun current => current) (Some messages).
Definition ReplaceQueued (messages : list content) := modify (set current_queued (fun _ => messages)).
Definition AppendQueued (message : content) := modify (set current_queued (fun queued => queued ++ [message])).
Definition ChangeModelCursor (cursor : nat) := modify (set current_model_cursor (fun _ => cursor)).
Definition operation_change (change : list operation -> list operation) := modify
 (set current_lifecycle (change_operations change)).
Definition AddOperation (operation : operation) := operation_change (fun operations => operations ++ [operation]).
Definition ChangeOperationStage (identity : N) (stage : operation_state) := operation_change
 (map (fun operation => if N.eqb identity (operation_id operation)
   then Operation (operation_id operation) (operation_call operation) (operation_result_route operation) stage
   else operation)).
Definition RemoveOperation (identity : N) := operation_change
 (filter (fun operation => negb (N.eqb identity (operation_id operation)))) .
Definition ClearOperations := operation_change (fun _ => []).
Definition PublishOperations := BuildEdit (fun current =>
 let '(operations,notices) := OperationPublication.collect
   (lifecycle_operations (current_lifecycle current)) in
 (set current_lifecycle (change_operations (fun _ => operations)) current,Some notices)).
Definition edit_parts (change : edit) (parts : mutable * ChunkedSequence.t message) :=
 let '(current,appended) := transition change (fst parts) in
 (current, match appended with
   | Some messages => ChunkedSequence.extend messages (snd parts) | None => snd parts end).
Definition apply_edit (change : edit) := Focus.modify task_focus (edit_parts change).
Definition apply (changes : list edit) (current : task) :=
 fold_left (fun task change => apply_edit change task) changes current.
Record plan (before : world) := Plan {
 target : TaskScope.task_reference before;
 changes : list edit
}.
Arguments target {before}.
Arguments changes {before}.
Definition interpret {before} (change : plan before) :=
 put_task (TaskScope.owner (target change))
   (apply (changes change) (TaskScope.selected (target change))) before.

(** Reconfiguration is an explicit operation on a selected task.  Ordinary
    progress edits never receive these fields, including when new edits are
    defined outside this module.  The command owner supplies admitted settings. *)
Definition configure {before} (target : TaskScope.task_reference before)
 (profile : profile) (settings : task_settings) (receipt : option (list message)) :=
 let current := with_execution profile settings (TaskScope.selected target) in
 put_task (TaskScope.owner target)
   (match receipt with Some messages => append_history messages current | None => current end) before.
