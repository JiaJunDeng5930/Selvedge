From Stdlib Require Import List.
From Selvedge.Kernel Require Import Domain.
Import ListNotations.
Definition notice (value : operation) : message :=
 let invocation := operation_call value in
 FunctionProgress (call_id invocation) (operation_id value) (call_name invocation)
   (match operation_stage value with
    | AwaitingApproval _ HumanReviewer => AwaitingHumanDecision
    | AwaitingApproval _ (ModelReviewer _) => AwaitingReviewerDecision
    | Granted _ => ApprovedToRun
    | _ => AwaitingSettlement end).

(** A notice closes the original provider call. From that point on the
    completion addresses the published operation instead. *)
Definition advance (value : operation) : operation * option message :=
 match operation_result_route value with
 | ProviderCall =>
   (Operation (operation_id value) (operation_call value) PublishedOperation (operation_stage value),
    Some (notice value))
 | PublishedOperation => (value,None)
 end.
Definition collect (values : list operation) : list operation * list message :=
 fold_right (fun value rest =>
   let '(next,receipt) := advance value in
   (next :: fst rest, match receipt with Some item => item :: snd rest | None => snd rest end))
   ([],[]) values.
