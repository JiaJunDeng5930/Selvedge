From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Numbers Domain Codec State ModelRequest ContextTypes Images Conversation.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.

Include ModelRequest.LeaseState.

Definition operation_result (operation : operation) (result : json) (error : bool) : message :=
 match operation_result_route operation with
 | ProviderCall => FunctionOutput (call_id (operation_call operation)) result error
 | PublishedOperation => OperationResult (operation_id operation) (operation_call operation) result error
 end.
Definition cancelled_operation (operation : operation) : message :=
 let outcome := match operation_stage operation with
 | AwaitingApproval _ _ | Granted _ => failure "cancelled"
   "Cancellation requested before execution. The operation did not start and made no external changes."
 | Executing _ | Elevated _ _ => failure "cancelled"
   "Cancellation requested. The operation may already have made changes; those changes are not undone."
 | AfterHooksReady _ _ _ | AwaitingAfterHook _ _ _ _ _ => failure "cancelled"
   "Cancellation requested after execution. The execution receipt remains in history; result processing stopped and neither the tool nor its callback will be repeated."
 end in operation_result operation outcome true.
Definition interrupted_result (code reason : string) (operation : operation) : message :=
 let outcome := match operation_stage operation with
 | AwaitingApproval _ _ => failure "approval_interrupted"
   "The approval request was interrupted before Bash execution. No command was started. Submit a new request if the operation is still needed."
 | Granted _ => failure "approval_expired"
   "The one-operation grant expired before Bash execution. No command was started. A fresh request and approval are required."
 | AfterHooksReady _ _ _ | AwaitingAfterHook _ _ _ _ _ => failure "after_hook_interrupted"
   ("Result processing was interrupted. The execution receipt remains in history; neither the tool nor its callback is repeated. " ++ reason)
 | Executing _ | Elevated _ _ => failure code reason end in
 operation_result operation outcome true.
Definition inherited_call (parent : N) (invocation : call) (operation : option (N * result_route)) :=
 InheritedCall parent (call_id invocation) (call_name invocation) operation.
Definition pending_invocations (phase : activity) := match phase with
 | PendingCalls calls => calls
 | WaitingForInput invocation remaining => invocation :: remaining
 | ReadyForHooks invocation _ remaining | CheckingHook _ _ invocation _ remaining => invocation :: remaining
 | _ => [] end.
Definition snapshot_operations (parent : N) (value : task) :=
 task_history value ++ map (fun operation => inherited_call parent (operation_call operation)
   (Some (operation_id operation,operation_result_route operation))) (task_operations value).
Definition snapshot_history (parent : N) (value : task) :=
 snapshot_operations parent value ++
 map (fun invocation => inherited_call parent invocation None) (pending_invocations (task_activity value)).
Definition parent_context (change : context_change) :=
 let key := match change with Introduce value | Amend value _ _ => snapshot_key value | Remove key _ => key end in
 String.eqb (definition_kind (key_definition key)) "task_lifecycle".
Definition returned_content (value : message) :=
 match value with
 | ContextObservation change => negb (parent_context change)
 | SideConversationBirth _ _ _ => false
 | _ => true end.

Definition side_return_messages through (source : task) :=
 filter returned_content (skipn (N.to_nat through) (task_history source)).

Definition side_return_status id (source : task) :=
 match task_side_handoff source with
 | None => None
 | Some handoff =>
   let through := handoff_through handoff in
   Some (match side_return_messages through source with
   | _ :: _ => "ready"
   | [] =>
     let already_returned := existsb (fun item => match item with
       | SideConversationBirth owner _ start => N.eqb owner id && N.ltb start through
       | _ => false end) (task_history source) in
     if already_returned then "returned" else "empty"
   end)
 end.

Definition message_images (value : message) := match value with
 | UserMessage parts => Images.only_images parts
 | FunctionOutput _ result _ | OperationResult _ _ result _ => Images.result_images result
 | _ => [] end.

Definition fork_receipt_history (receipt : message) (history : list message) :=
 match rev history with
 | UserMessage contents :: rest => rev rest ++ [receipt; UserMessage contents]
 | _ => history ++ [receipt] end.

Definition cancelled_call (value : call) := FunctionOutput (call_id value)
 (match call_origin value with
 | InitialAttempt => failure "cancelled_before_execution" "This tool was cancelled before dispatch"
 | RecoveryAttempt => failure "outcome_unknown" "This tool may already have run; cancellation does not undo it" end) true.
Inductive user_interruption := ContextInterrupted | ModelInterrupted | ReasoningInterrupted.
Definition user_interruption_message interruption :=
 match interruption with
 | ContextInterrupted => "Context observation interrupted by the user; no model request was sent"
 | ModelInterrupted => "Model request interrupted by the user"
 | ReasoningInterrupted => "Reasoning evaluation interrupted by the user; no model request was sent"
 end.
(* These receipts keep the existing conversation history representation. *)
Definition read_user_interruption message :=
 find (fun interruption => String.eqb message (user_interruption_message interruption))
   [ContextInterrupted; ModelInterrupted; ReasoningInterrupted].
Definition interrupted_phase (phase : activity) := match phase with
 | PendingCalls _ | ReadyForHooks _ _ _ | WaitingForInput _ _ => map cancelled_call (pending_invocations phase)
 | CheckingHook _ _ invocation _ remaining =>
   FunctionOutput (call_id invocation) (failure "hook_cancelled"
    "Authorization was interrupted; the tool was not dispatched. The plugin callback may already have run.") true :: map cancelled_call remaining
 | ObservingContext _ _ _ => [FailureMessage (user_interruption_message ContextInterrupted)]
 | AskingModel _ _ _ => [FailureMessage (user_interruption_message ModelInterrupted)]
 | EvaluatingReasoning _ _ => [FailureMessage (user_interruption_message ReasoningInterrupted)]
 | Idle | WantsModel | ReadyForModel => [] end.
