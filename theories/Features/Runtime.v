From Selvedge.Programming Require InputRoute.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Domain State Scheduler TitleCommit.
From Selvedge.Kernel Require TaskMonitoring Callbacks Conversation.
From Selvedge.Programming Require Import DecisionComposition.
From Selvedge.Generated Require Import Commands.
From Selvedge.Features Require Import Work Board Worktree TaskGraph Remote Chatgpt Compaction TitleRuntime Workflow.
Definition completion_inputs (execute : Scheduler.executor) prepare_root :=
 (Remote.completion_inputs execute prepare_root ++ Worktree.completion_inputs ++ Board.completion_inputs ++
  Chatgpt.completion_inputs ++ Compaction.completion_inputs ++ TitleRuntime.completion_inputs)%list.
Definition after_observed_transition (before:world) (archive_worktrees route_output : DecisionComposition.step)
 (completed : option (N * N)) (answers : option (N * list string))
 (continue : bool) (result:decision) :decision :=
 DecisionComposition.run
 (DecisionComposition.and_then archive_worktrees
 (DecisionComposition.and_then route_output
 (DecisionComposition.and_then (Workflow.after_transition before answers continue)
 (DecisionComposition.and_then (Board.after_transition before continue) (Compaction.after_transition before completed))))) result.
Definition after_context_transition (before:world) :=
 fun completed => after_observed_transition before Worktree.after_transition
   (fun value _ => DecisionComposition.unchanged value) completed None false.
Definition after_model_transition before id ticket outcome :=
 let '(result,(position,(appended,calls))) := Callbacks.model_completion id ticket outcome before in
 let authored := Conversation.authored_outputs id position appended in
 let answers := Conversation.final_output calls authored in
 after_observed_transition before Worktree.after_transition
   (DecisionComposition.and_then (TaskMonitoring.after_model_output id authored)
     (TaskGraph.after_model_output id answers)) None (Some (id,answers)) false result.
Definition after_transition (before:world) := after_context_transition before None.
Definition after_continue before :=
 after_observed_transition before Worktree.after_transition
   (fun value _ => DecisionComposition.unchanged value) None None true.
Definition after_recovery_transition before :=
 after_observed_transition before Worktree.recover_archives
   (fun value _ => DecisionComposition.unchanged value) None None true.
Definition recover (value:world) :world :=
 TitleRuntime.recover (Compaction.recover (Chatgpt.recover (Board.recover value))).
Definition reconfigure := Compaction.reconfigure.
Definition schedules (command:Selvedge.Generated.Commands.command) :bool := match command with
 | Selvedge.Generated.Commands.Cmd_choose_workflow_connection _ => false
 | Selvedge.Generated.Commands.Cmd_configure_title_settings _ | Selvedge.Generated.Commands.Cmd_read_title_settings _
 | Selvedge.Generated.Commands.Cmd_remote_enable _ | Selvedge.Generated.Commands.Cmd_remote_disable _ | Selvedge.Generated.Commands.Cmd_remote_grant _
 | Selvedge.Generated.Commands.Cmd_remote_revoke _ | Selvedge.Generated.Commands.Cmd_remote_status _ => false | _=>true end.
Definition can_schedule_task (id:N) (value:world) :=
 Worktree.execution_ready id value && Compaction.can_schedule_task id value.
Definition finalization := DecisionComposition.compose Selvedge.Features.Compaction.attach_context TitleCommit.enqueue_title.
Definition finish := DecisionComposition.transform finalization.
