From Selvedge.Programming Require DecisionComposition.
From Selvedge.Programming Require InputRoute.
From Selvedge.Programming Require CommitPacket.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json TextJson.
From Selvedge.Foundation Require ChunkedSequence IndexedRegistry.
From Selvedge.Kernel Require TaskRegistry.
From Selvedge.Kernel Require ProjectRegistry.
From Selvedge.Foundation Require ScopedRegistry.
From Selvedge.Kernel Require ContextUpdates.
From Selvedge.Kernel Require HistoryReferences.
From Selvedge.Generated Require Import Commands.
From Selvedge.Kernel Require Import Numbers Domain Codec State Inputs InputDecoder Queries CommandExecution
 Callbacks HookCallbacks Scheduler Recovery Observation Notifications Delivery Limits.
From Selvedge.Kernel Require Import CommandHandlers ForkCommit.
From Selvedge.Kernel Require CreationCommit NativeForkCommit TerminalSettlement.
From Selvedge.Kernel Require CreationFacts.
From Selvedge.Kernel Require DeferredCommit.
From Selvedge.Kernel Require BoardCommit ConnectionCommit CompactionCommit TitleCommit RequestDelivery.
From Selvedge.Features Require Import Runtime.
From Selvedge.Features Require Board BoardFacts WorkOwnership.
From Selvedge.Features Require Remote Compaction Worktree.
From Selvedge.Interaction Require UserCommand.
From Selvedge.Interaction.Experience Require Publication.
Import ListNotations.
Open Scope string_scope.
Definition initial := State.initial.
Definition task_registry_restore titles := TaskRegistry.from_list (State.title_unissued titles).
Definition project_registry_restore := ProjectRegistry.from_list.
Definition card_registry_restore := @IndexedRegistry.from_list (option Selvedge.Features.Domain.card).
Definition workflow_registry_restore (instances : list Selvedge.Features.Workflow.execution) :=
 fold_left (fun registry entry => ScopedRegistry.append entry registry) instances
  (ScopedRegistry.empty (@Selvedge.Features.WorkflowTypes.instance_in_progress Selvedge.Features.Domain.graph_message)).
Definition work_registry_restore := @IndexedRegistry.from_list Selvedge.Features.Domain.work.
Definition workflow_definition_registry_restore := @IndexedRegistry.from_list (option Selvedge.Features.Workflow.graph).
Definition work_ownership_restore := WorkOwnership.restore.
Definition compaction_registry_restore (entries : list (N * Selvedge.Features.CompactionTypes.entry)) :=
 fold_left (fun rows '(id, entry) => IndexedRegistry.Slots.add (IndexedRegistry.key id) entry rows)
   entries (IndexedRegistry.Slots.empty Selvedge.Features.CompactionTypes.entry).
Definition title_registry_restore (entries : list (N * Selvedge.Features.Domain.title_state)) :=
 fold_left (fun titles '(id, title) => IndexedRegistry.Slots.add (IndexedRegistry.key id) title titles)
  entries (IndexedRegistry.Slots.empty Selvedge.Features.Domain.title_state).
Definition world_json := Publication.world_json.
Definition world_observation := Publication.world_observation.
Definition world_outline := Publication.world_outline.
Definition tool_catalog_json := Publication.tool_catalog_json.
Definition card_publication_at := Publication.card_publication_at.
Definition workflow_instance_at := Publication.workflow_instance_at.
Definition work_publication_at := Publication.work_publication_at.
Definition workflow_definition_at := Publication.workflow_definition_at.
Definition project_publication_at := Publication.project_publication_at.
Definition compaction_publication_at id value :=
 match Compaction.find_entry id (Compaction.registry value) with
 | Some entry => Selvedge.Features.CompactionCodec.entry_json id (find_task id value) entry
 | None => JNull
 end.
Definition task_publication := Publication.task_publication.
Definition task_publication_includes_context := Publication.task_publication_includes_context.
Definition task_publication_appended := Publication.task_publication_appended.
Definition task_context_publication (through : N) task :=
 Publication.context_json (task_history_range 0 (N.to_nat through) task).
Definition task_tools_publication task := Publication.tool_catalog_json (contract_tools (task_contract task)).
Definition task_history_since := task_history_after.
Definition empty_history := @ChunkedSequence.empty message.
Definition extend_history := extend_messages.
Definition history_length := @ChunkedSequence.length message.
Definition history_parent value := hd_error (task_lineage value).
Definition task_for_history := find_task.
Definition inherited_history_length :=
 @ChunkedSequence.shared_prefix message (@shared_value (IndexedRegistry.Slots.t (list message)))
  (@shared_value (list message)) (@shared_value message).
Definition browser_history_read := Publication.browser_history_read.
Definition history_preview_messages := Publication.history_preview_messages.
Definition complete_history_publication value id task (start through : N) :=
 Publication.history_json value id (task_history_range (N.to_nat start) (N.to_nat (through - start)%N) task).
Definition empty_history_references := HistoryReferences.empty_physical_references.
Definition append_history_references := @HistoryReferences.append_physical_references.
Definition history_references_valid := @HistoryReferences.validate_physical_references.
Definition task_publication_references := Publication.task_publication_references.
Definition task_fork_affected := Publication.fork_affected.
Definition remote_reconciliation_needed := Notifications.remote_reconciliation_needed.
Definition query := CommandHandlers.query.
Definition command_schedules (command : Selvedge.Generated.Commands.command) (result : decision) :=
 bool_default "ok" (decision_reply result) false &&
 match command with
 | Selvedge.Generated.Commands.Cmd_create_idle _ | Selvedge.Generated.Commands.Cmd_record_speech_transcript _ => false
 | Selvedge.Generated.Commands.Cmd_accept_speech_delegation _ => negb (bool_default "replayed" (value_or_null "result" (decision_reply result)) false)
 | _ => Selvedge.Features.Runtime.schedules command end.
Definition execute_domain (command : Selvedge.Generated.Commands.command) (context : option Tasks.native_call) (value : world) : decision :=
 let caller := option_map Tasks.native_owner context in
 match query command caller value with
 | Some reply => Decision value reply []
 | None => CommandHandlers.execute command context value
 end.
Definition card_save_consequence (command:Selvedge.Generated.Commands.command) (result:decision) := match command with
 |Cmd_create_card _|Cmd_update_card _=>
  match UserCommand.feedback_of (decision_reply result) with
  |Some (UserCommand.Accepted reply)=>
   match natural_field "card_id" reply with
   |Some id=>Board.save_consequence id (decision_world result)|None=>None end
  |_=>None end
 |_=>None end.
(* Assess against the worker's authoritative immutable world. The hypothetical
   decision is discarded: no world, scheduler work or IO effect is committed. *)
Definition assess (source : json) (value : world) : json :=
 let '(candidate,consequence,facts) := match Selvedge.Generated.Commands.admit (value_or_null "command" source) with
 | Some admitted => let command:=Selvedge.Generated.Commands.admitted_value admitted in
   let result:=execute_domain command None value in
   let facts := match command with
     | Cmd_create_card _ | Cmd_update_card _ => Publication.card_save_facts value
     | _ => JNull end in
   (decision_reply result,card_save_consequence command result,facts)
 | None => (State.failure "invalid_input" (InputDecoder.command_diagnostic (value_or_null "command" source)),None,JNull)
 end in
 let '(admitted, refusal) := UserCommand.assessment candidate in
 JObject [("editor",value_or_null "editor" source);("revision",value_or_null "revision" source);
   ("sequence",number (world_sequence value));("admitted",JBool admitted);
   ("card_save_facts",facts);
   ("refusal",refusal);("card_save_consequence",match consequence with
   |Some value=>JString(BoardFacts.save_consequence_name value)|None=>JNull end)].
Definition schedule_command (command : Selvedge.Generated.Commands.command) (value : world) (result : decision) :=
 if command_schedules command result then Selvedge.Features.Runtime.after_transition value result else result.
Definition execute_command (command : Selvedge.Generated.Commands.command) (context : option Tasks.native_call) (value : world) :=
 schedule_command command value (execute_domain command context value).
Definition mutation_transition (command : Selvedge.Generated.Commands.command)
 (run : option Tasks.native_call -> world -> decision) (value : world) :=
 let result := schedule_command command value (run None value) in
 (true,command_schedules command result,Some (UserCommand command),result).
Definition observed_creation facts command (value : world) :=
 CreationFacts.select facts (execute_domain command None) value.
Definition remote_creation raw command (value : world) :=
 option_map (fun facts => observed_creation facts command value) (CreationFacts.parse raw).
Definition configure_catalog environment policy before :=
 let catalog := Compaction.catalog_changed before environment in
 match policy with
 | None => (false,catalog)
 | Some (replacement,now) =>
   let '(_,schedules,maintenance) := Compaction.configure_policy replacement now (decision_world catalog) in
   (schedules,DecisionComposition.follow catalog maintenance)
 end.
Definition core_transition (source : Inputs.input) (value : world) :=
 match source with
 | UserCommand command => execute_command command None value
 | RootCommand command facts => schedule_command command value (observed_creation facts command value)
 | Configure environment =>
   let result := Selvedge.Features.Runtime.reconfigure (with_environment environment value) in
   Decision (decision_world result) (success JNull) (decision_effects result)
 | ConfigureCatalog environment policy => snd (configure_catalog environment policy value)
 | ContextCompleted id ticket observations diagnostic => Selvedge.Features.Runtime.after_context_transition value (Some (id,ticket))
   (Callbacks.context_completed id ticket observations diagnostic value)
 | ModelCompleted id ticket outcome => Selvedge.Features.Runtime.after_model_transition value id ticket outcome
 | ReasoningCompleted id ticket outcome => Selvedge.Features.Runtime.after_transition value (Callbacks.reasoning_completed id ticket outcome value)
 | ToolCompleted id ticket result error => Selvedge.Features.Runtime.after_transition value (Callbacks.tool_completed id ticket result error value)
 | HookCompleted id ticket outcome => Selvedge.Features.Runtime.after_transition value (HookCallbacks.hook_completed id ticket outcome value)
 | AfterCompleted id operation ticket outcome => Selvedge.Features.Runtime.after_transition value (HookCallbacks.after_completed id operation ticket outcome value)
 | ApprovalCompleted id ticket outcome => Selvedge.Features.Runtime.after_transition value (Callbacks.approval_completed id ticket outcome value)
 | Recover => Selvedge.Features.Runtime.after_recovery_transition value (Recovery.recover (Selvedge.Features.Runtime.recover value))
 | Continue => Selvedge.Features.Runtime.after_continue value (accept JNull value [])
 end.
Definition input_route := (Inputs.input + (world -> bool * bool * decision))%type.
Definition input_routes := DeclarationRegistry.declare (@InputRoute.identity input_route)
 (List.map (InputRoute.map (@inl Inputs.input (world -> bool * bool * decision))) InputDecoder.inputs ++
  List.map (InputRoute.map (@inr Inputs.input (world -> bool * bool * decision)))
    (Queries.audio_history_input :: Worktree.owner_input :: Compaction.policy_input ::
       Selvedge.Features.Runtime.completion_inputs execute_domain remote_creation)).
Definition decode := InputRoute.decode input_routes.
Definition core_input (decoded : option input_route) := match decoded with
 | Some (inl input) => Some input | _ => None end.
Definition transition_decoded (decoded : option input_route) (source : json) (value : world)
 : bool * bool * option Inputs.input * decision :=
 match decoded with
 | Some (inl (UserCommand command)) => match CommandHandlers.interpret command false with
   | CommandHandlers.Observation run => (false,false,Some (UserCommand command),Decision value (run None value) [])
   | CommandHandlers.Mutation run => mutation_transition command run value end
 | Some (inl (RootCommand command facts as input)) =>
   let result := core_transition input value in
   (true,command_schedules command result,Some input,result)
 | Some (inl (ConfigureCatalog environment policy as input)) =>
   let '(schedules,result) := configure_catalog environment policy value in
   (true,schedules,Some input,if schedules then Selvedge.Features.Runtime.after_transition value result else result)
 | Some (inl input) => (true,match input with Configure _ => false | _ => true end,Some input,core_transition input value)
 | Some (inr complete) =>
   let '(durable,schedules,result) := complete value in
   (durable,schedules,None,if schedules then Selvedge.Features.Runtime.after_transition value result else result)
 | None => (false,false,None,reject "invalid_input"
     (match InputRoute.selected input_routes source with
      | Some entry => InputDecoder.diagnostic entry source
      | None => "Unknown input kind or malformed domain callback" end) value)
 end.
Definition callback_input (source : option Inputs.input) :=
 match source with
 | Some (UserCommand _) | Some (RootCommand _ _) | Some (Configure _) | Some (ConfigureCatalog _ _) | Some Recover | Some Continue => false
 | _ => true end.
Definition preparation (schedules : bool) (source : option Inputs.input) : DecisionComposition.transformation :=
 if schedules then
   if callback_input source then RequestDelivery.deferral
   else RequestDelivery.scheduling execute_command Selvedge.Features.Runtime.can_schedule_task
 else fun _ value effects => (value,effects).
Definition prepare schedules source := DecisionComposition.transform (preparation schedules source).
Definition manual_fork_input (decoded : option Inputs.input) : option Selvedge.Generated.Commands.fork_payload :=
 match decoded with
 | Some (UserCommand (Selvedge.Generated.Commands.Cmd_fork request)) => Some request
 | _ => None
 end.
Definition native_fork_input (decoded : option Inputs.input) (value : world) :=
 match decoded with Some input => NativeForkCommit.resolve input value | None => None end.
Definition terminal_settlement_input (decoded : option Inputs.input) (value : world) :=
 match decoded with Some input => TerminalSettlement.resolve input value | None => None end.
Definition deferred_candidate (decoded : option Inputs.input) (value : world)
 : option (Inputs.input * decision) :=
 match BoardCommit.input decoded with
 | Some request => Some (UserCommand (Selvedge.Generated.Commands.Cmd_create_card request), BoardCommit.candidate request value)
 | None => match ConnectionCommit.input decoded with
 | Some request => Some (UserCommand (Selvedge.Generated.Commands.Cmd_chatgpt_exec request), ConnectionCommit.candidate request value)
 | None => match decoded with
 | Some (UserCommand (Selvedge.Generated.Commands.Cmd_compact request)) =>
   Some (UserCommand (Selvedge.Generated.Commands.Cmd_compact request), CompactionCommit.candidate request value)
 | _ => match native_fork_input decoded value with
 | Some accepted => Some (Continue, NativeForkCommit.candidate accepted)
 | None => match TitleCommit.input decoded value with
 | Some accepted => Some (Continue, TitleCommit.candidate accepted)
 | None => match terminal_settlement_input decoded value with
 | Some accepted => Some (TerminalSettlement.source accepted, TerminalSettlement.candidate accepted)
 | None => None
 end end end end end end.
Definition select_change (decoded : option Inputs.input) (value : world)
 (ordinary : unit -> bool * bool * option Inputs.input * decision) : CommitPacket.selected :=
 match manual_fork_input decoded with
 | Some request => ForkCommit.select request value
 | None => match CreationCommit.input decoded with
 | Some request => CreationCommit.select request value
 | None => match deferred_candidate decoded value with
 | Some (input,candidate) => DeferredCommit.select true (Some input) value candidate
 | None =>
 let '(durable,schedules,input,result) := ordinary tt in
 DeferredCommit.select durable input value (prepare schedules input result)
 end end end.
(** The actual interpretation separates observation from mutation before any
    transaction selector can run. An observation supplies only its reply;
    world, effects and durability are fixed by this shared construction. *)
Definition select (source : json) (value : world) : CommitPacket.selected :=
 let received := decode source in
 match received with
 | Some (inl (RootCommand (Cmd_create request) facts as input)) =>
   CommitPacket.choose true (Some input) (Delivery.deliver_with_status true
     (CreationFacts.select facts (CreationCommit.candidate request) value) value)
 | Some (inl (UserCommand command)) => match CommandHandlers.interpret command false with
   | CommandHandlers.Observation run =>
     DeferredCommit.select false (Some (UserCommand command)) value (Decision value (run None value) [])
   | CommandHandlers.Mutation run =>
     select_change (Some (UserCommand command)) value (fun _ => mutation_transition command run value)
   end
 | _ => select_change (core_input received) value (fun _ => transition_decoded received source value)
 end.
Definition packet (source : json) (value : world) : world * json :=
 if Delivery.fits_json source then
 CommitPacket.finalize value (select source value)
 else (value,Observation.envelope false (reject "invalid_input" "The complete input exceeds the native frame bound" value)).

Definition journal_packet same_image (source : json) (value : world) : world * json :=
 if Delivery.fits_json source then
   CommitPacket.journal_finalize same_image value (select source value)
 else (value,Observation.envelope false (reject "invalid_input" "The complete input exceeds the native frame bound" value)).


Definition journal_publication same_image same_task (source : json) (value : world) :=
 if Delivery.fits_json source then
   CommitPacket.journal_publication same_image same_task value (select source value)
 else Some (value,Observation.envelope false (reject "invalid_input" "The complete input exceeds the native frame bound" value),None).
