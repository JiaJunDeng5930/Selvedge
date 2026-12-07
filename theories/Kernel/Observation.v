From Selvedge.Programming Require RequestTypes.
From Selvedge.Programming Require Variant.
From Selvedge.Kernel Require Import ModelDeclarations.
From Selvedge.Kernel Require RealtimeContext.
From Selvedge.Kernel Require HistoryReferences WorkspaceUses TaskRegistry.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Programming Require Import Schema.
From Selvedge.Kernel Require Import Numbers Domain Codec Context Commands State Tasks ContextUpdates Reasoning ReasoningView ApprovalProtocol ContextSelection WorkspaceBackend Workspace.
From Selvedge.Features Require Import Domain CompactionCodec WorkspaceBinding.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.

Definition indexed {A B : Type} := @Selvedge.Foundation.Registry.indexed A B.
Definition task_owner (id : N) (value : task) (features : Selvedge.Features.Domain.state) := Selvedge.Features.Domain.owner_id id (task_lineage value) features.
Definition operation_status (value : operation) := match operation_stage value with
 | Executing _ | Elevated _ _ => "running"
 | AwaitingApproval _ _ => "awaiting_approval"
 | Granted _ => "approved_waiting_to_run"
 | AfterHooksReady _ _ _ | AwaitingAfterHook _ _ _ _ _ => "result_pending" end.
Definition operation_stage_name (value : operation) := match operation_stage value with
 | Executing _ => "executing" | Elevated _ _ => "elevated_executing"
 | AwaitingApproval _ _ => "approval_pending" | Granted _ => "approval_granted"
 | AfterHooksReady _ _ _ | AwaitingAfterHook _ _ _ _ _ => "result_pending" end.
Definition operation_summary (settings : task_settings) (value : operation) := JObject ([
 ("call",call_json (operation_call value));("context",settings_json settings);
 ("reviewer",match operation_stage value with
 | AwaitingApproval _ reviewer | Granted reviewer | Elevated _ reviewer => Codec.reviewer_json reviewer | _ => JNull end);
 ("operation_id", number (operation_id value)); ("call_id", JString (call_id (operation_call value)));
 ("tool", JString (call_name (operation_call value))); ("status", JString (operation_status value));
 ("announced", JBool (operation_announced value));
 ("stage",JString (operation_stage_name value));
 ("awaitingHuman", JBool (match operation_stage value with AwaitingApproval _ HumanReviewer => true | _ => false end))] ++
 (match operation_stage value with
  | AwaitingApproval _ _ | Granted _ =>
    [("arguments", call_arguments (operation_call value))]
  | Elevated ticket _ => [("execution_ticket", number ticket)]
  | _ => [] end)).
Inductive project_reference :=
 | ProjectConversation (id : N) | ProjectBoardCard | ProjectConnection.
Definition project_conversations id value :=
 WorkspaceUses.project_tasks id (TaskRegistry.workspace_uses (world_task_registry value)).
Definition project_reference_from_conversations (id : N) (value : world) conversations :=
 match conversations with
 | task :: _ => Some (ProjectConversation task)
 | [] => if Selvedge.Features.Domain.board_card_uses_project id
          (Selvedge.Features.Domain.feature_board (world_features value))
        then Some ProjectBoardCard
        else if Selvedge.Features.Domain.sharing_retains_project id
          (Selvedge.Features.Domain.feature_sharing (world_features value))
        then Some ProjectConnection else None end.
Definition project_deletion_reference id value :=
 project_reference_from_conversations id value (project_conversations id value).
Definition project_fields (id : N) (value : project) := [
 ("id", number id); ("project_id", number id); ("name", JString (project_name value));
 ("workspace", workspace_json (project_workspace value)); ("guidance", Guidance.json (Domain.project_guidance value));
 ("archived", JBool (project_archived value));
 ("workspace_resource",optional_number (project_resource value)); ("create_worktree", JBool (project_worktree value))].
Definition project_json (id : N) (value : project) := JObject (project_fields id value).
Definition model_packet (state : world) (request : ModelRequest.t) :=
 let id := ModelRequest.owner request in
 let model := ModelRequest.model (ModelRequest.selection request) in
 let origin := ModelRequest.origin request in
 let settings := task_current_settings origin in
 let history := ModelRequest.history request in
 let scope := ModelRequest.scope request in let reserve := ModelRequest.reserve request in
 let compacted := (0 <? reserve)%N in
 let source := HistoryReferences.model_history state id history in
 let selected := ContextSelection.latest source (if compacted then scope else "") 0 ContextSelection.Original in
 let input := if compacted then ContextSelection.assemble selected source scope
   else ContextSelection.portable_messages_from selected source in
 let checkpoint := match selected with
   | ContextSelection.Replacement length _ _ => Some length | _ => None end in
 Variant.pack ModelDeclarations.request_model [!id;ModelRequest.ticket request;model_json model;
  WorkspaceBinding.execution settings state;
  Reasoning.sampling model (task_current_profile origin);
  input;(0 <? reserve)%N;scope;checkpoint;
  reserve;N.of_nat (List.length history);
  map (fun source => JString (RealtimeContext.name source)) (settings_realtime_context settings);
  map tool_json (contract_tools (task_contract origin));ModelRequest.callable request!].

Definition effect_packet (state : world) (value : effect) := match value with
 | ObserveContext id ticket source =>
   let settings := task_current_settings (ModelRequest.Source.origin source) in
   let '(turn,bindings) := ContextUpdates.discovery_inputs (ModelRequest.Source.history source) in
   Variant.pack ModelDeclarations.observe_context
   [!id;ticket;settings_json settings;WorkspaceBinding.execution settings state;
    turn;map definition_json definitions;map Context.snapshot_json bindings!]
 | RequestModel request => model_packet state request
 | RequestReasoning id ticket source =>
   let origin := ModelRequest.Source.origin source in
   let history := ModelRequest.Source.history source in
   Variant.pack ModelDeclarations.reasoning
   [!id;ticket;model_json (task_current_profile origin);Reasoning.evaluator_history history;
    Reasoning.evaluator_project_context (task_current_settings origin) history!]
 | ExecuteTool id ticket operation tool call settings access => Variant.pack ModelDeclarations.tool
   [!id;ticket;operation;tool_json tool;wire_call_json call;
    JObject [("workspace",workspace_json (settings_workspace settings));("resource",WorkspaceBinding.execution settings state);
      ("sandbox",sandbox_json (settings_sandbox settings));("access",JString (match access with DefaultAccess=>"sandboxed"|ElevatedAccess=>"unrestricted" end))]!]
 | RequestApproval id ticket profile call task => Variant.pack ModelDeclarations.approval
   [!id;ticket;model_json profile;wire_call_json call;settings_json (task_current_settings task);
    ApprovalProtocol.instructions;ApprovalProtocol.user_request_text (task_history task)!]
 | CheckTool id ticket plugin tool call => Variant.pack ModelDeclarations.hook [!id;ticket;plugin;tool_json tool;wire_call_json call!]
 | CheckResult id ticket operation plugin call value error => Variant.pack ModelDeclarations.after_hook [!id;ticket;operation;plugin;wire_call_json call;value;error!]
 | ResetModelSession id => Variant.pack ModelDeclarations.reset_model_session [!id!]
 | CancelTask id => Variant.pack ModelDeclarations.cancel [!id!]
 | CancelTicket id ticket => Variant.pack ModelDeclarations.cancel_ticket [!id;ticket!] | ContinueScheduling => Variant.pack ModelDeclarations.continue [!!]
 | CreateWorktree id root workspace backend => Variant.pack ModelDeclarations.worktree_create [!WorkspaceBackend.to_value backend;id;root;workspace_json workspace!]
 | ArchiveWorktree id source root backend environment => Variant.pack ModelDeclarations.worktree_archive [!WorkspaceBackend.to_value backend;id;root;source;environment!]
 | RequestFeature sent => RequestTypes.encode_packet sent (world_features state)
 | CancelConnectionJob id => Variant.pack ModelDeclarations.chatgpt_cancel [!id!]
 | MaintainContext request => Selvedge.Features.CompactionCodec.effect_packet request
 end.
(* Frame admission and delivery reuse one encoding of the same frozen request.
   Only Task rows and managed workspace records affect its world observations. *)
Definition model_effect_json : world * ModelRequest.t -> json :=
 let encode '(state, request) := Variant.encode_packet (model_packet state request) in
 Json.reuse_projection encode (fun '(previous, old) source cached =>
   let '(state, request) := source in
   if Json.shared_value (task_rows previous) (task_rows state) &&
      Json.shared_value (Selvedge.Features.Domain.feature_worktrees (world_features previous))
        (Selvedge.Features.Domain.feature_worktrees (world_features state)) &&
      Json.shared_value (ModelRequest.origin old) (ModelRequest.origin request) &&
      Json.shared_value (ModelRequest.model (ModelRequest.selection old)) (ModelRequest.model (ModelRequest.selection request)) &&
      N.eqb (ModelRequest.owner old) (ModelRequest.owner request) &&
      N.eqb (ModelRequest.ticket old) (ModelRequest.ticket request) &&
      Json.shared_value (ModelRequest.history old) (ModelRequest.history request) &&
      Json.shared_value (ModelRequest.callable old) (ModelRequest.callable request) &&
      String.eqb (ModelRequest.scope old) (ModelRequest.scope request) &&
      N.eqb (ModelRequest.reserve old) (ModelRequest.reserve request)
   then cached else encode source).
Definition effect_json state value :=
 match value with RequestModel request => model_effect_json (state, request)
 | _ => Variant.encode_packet (effect_packet state value) end.
Definition envelope_with_effects (durable : bool) (reply : json) (effects : list json) := JObject [
 ("durable", JBool durable); ("reply", reply); ("effects", JArray effects)].
Definition envelope (durable : bool) (value : decision) :=
 envelope_with_effects durable (decision_reply value)
   (map (effect_json (decision_world value)) (decision_effects value)).
