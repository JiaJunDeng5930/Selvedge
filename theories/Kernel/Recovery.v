From Stdlib Require Import String List NArith Bool.
From Selvedge.Kernel Require TaskResult.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Numbers Domain State.
From Selvedge.Kernel Require Import TaskChange.
From Selvedge.Kernel Require Import Tasks.
From Selvedge.Kernel Require Import OperationEvent.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.
Definition recovery_changes (owner : N) (value : task) :=
 (match task_operations value with
  | [] => []
  | operations => [TaskChange.AppendHistory (Tasks.unknown_operations operations); TaskChange.ClearOperations]
  end) ++
 match task_activity value with
 | ObservingContext _ _ _ | AskingModel _ _ _ | EvaluatingReasoning _ _ =>
   [TaskChange.ChangePhase WantsModel]
 | CheckingHook _ plugin invocation _ remaining =>
   TaskResult.result_changes (OperationEvent.plan owner
     (OperationEvent.BeforeInterrupted plugin invocation remaining) value) value
 | Idle => if Nat.eqb (List.length (task_operations value)) 0
   then [] else [TaskChange.ChangePhase WantsModel]
 | _ => [] end.
Definition recovery_update (owner : N) (value : task) :=
 match recovery_changes owner value with
 | [] => None
 | changes => Some (TaskChange.apply changes value) end.
Definition recover_task (owner : N) (value : task) :=
 match recovery_update owner value with Some replacement => replacement | None => value end.
Definition recover (value : world) :=
 accept JNull (edit_active_tasks recovery_update value) [].
