From Selvedge.Programming Require CommandResult.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Utf8 TextJson Numbers.
From Selvedge.Kernel Require Import Numbers Domain Codec Context State Tasks History Workspace Inputs Callbacks Limits Observation ApprovalProtocol.
From Selvedge.Generated Require Import Commands.
From Selvedge.Kernel Require ProjectRegistry HistoryReferences Conversation.
From Selvedge.Features Require Import WorkspaceBinding.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.

Definition user_content := Images.user_content.
Definition content_result (message : option (ArgumentDeclaration.denote ContentDeclarations.content_declaration))
 (images : option (ArgumentDeclaration.denote ContentDeclarations.images_declaration)) :=
 match user_content message images with Some contents => CommandResult.Accepted contents
 | None => CommandResult.refuse "invalid_message" "Message parts or image references are invalid" end.
Definition with_content (message : option (ArgumentDeclaration.denote ContentDeclarations.content_declaration))
 (images : option (ArgumentDeclaration.denote ContentDeclarations.images_declaration))
 (run : content -> decision) (value : world) :=
 CommandResult.resolve value run (content_result message images).
Definition creation_base (options : option settings_request) (caller defaults : task_settings) (value : world) :=
 let request := match options with Some request => request | None => empty_settings_request end in
 match project_override request, workspace_override request, WorkspaceBinding.resolve caller value with
 | None, Some space, Some tree => match workspace_of_values space with
   | Some space => if WorkspaceBinding.cloud_intersects space tree then
     Settings (settings_workspace caller) (settings_project caller) (settings_sandbox defaults)
       (settings_approval defaults) (settings_guidance caller) (settings_worktree defaults) (settings_resource caller)
       (settings_realtime_context defaults)
     else defaults
   | None => defaults end
 | _, _, _ => defaults end.
Definition creation_allowed (settings : option settings_request) (selected : task_settings) (caller : option N) (value : world) :=
 match caller with
 | None => true
 | Some id => match find_task id value with
   | None => false
   | Some task => native_creation_allowed settings selected (task_current_settings task) value end end.
Definition resolve_context_start (name : string)
 (effort : option string) (contents : content) (settings : option settings_request) (idle : bool)
 (caller : option N) (value : world) : Tasks.start_resolution :=
 let defaults := WorkspaceBinding.bind_local (creation_defaults (world_environment value)) value in
 let base := match caller with
 | None => defaults
 | Some id => match find_task id value with
   | None => defaults
   | Some task => creation_base settings (task_current_settings task) defaults value end end in
 Tasks.resolve_start name effort contents settings idle base value.
Definition create_project (name : D.denote Workspace.project_name_declaration) (source : D.denote workspace_declaration)
 (guidance : option (D.denote guidance_declaration)) (worktree : option bool)
 (resource : option (D.denote binding_declaration)) (value : world) :=
 match workspace_of_values source with
 | None => reject "invalid_workspace" "Project roots must be distinct absolute canonical paths" value
 | Some workspace =>
   let selected := match resource with Some source => Some (binding_of_values source) | None => WorkspaceBinding.select_resource workspace value end in
   match selected with
   | None => reject "workspace_unavailable" "The workspace does not select one available execution environment" value
   | Some owner =>
     match requested_guidance guidance with
     | None => reject "invalid_project" "Project guidance must describe the selected workspace" value
     | Some guidance =>
     if WorkspaceBinding.resource_ready workspace owner value &&
        guidance_member workspace guidance &&
        N.ltb (ProjectRegistry.live (world_project_registry value)) 256 &&
        N.ltb (next_project value) 4294967295 then
     let id := next_project value in
     let project := Project (proj1_sig name) workspace guidance (match worktree with Some value => value | None => false end)
      (State.next_project_order value) false false owner in
     accept (project_json id project) (append_project project value) []
     else reject "invalid_project" "Project guidance or registry capacity is invalid" value
     end
   end
 end.
Definition update_project (id : N) (name : option (D.denote Workspace.project_name_declaration))
 (workspace_source : option (D.denote workspace_declaration))
 (guidance : option (D.denote guidance_declaration))
 (worktree : option bool) (resource : option (D.denote binding_declaration)) (value : world) :=
 match find_project id value with
 | None => reject "project_not_found" "The project does not exist" value
 | Some project => if project_deleted project then reject "project_not_found" "The project does not exist" value else
   match (match workspace_source with Some source => workspace_of_values source | None => Some (project_workspace project) end) with
   | None => reject "invalid_workspace" "Project roots must be distinct absolute canonical paths" value
   | Some workspace =>
     let selected := match resource, workspace_source with
       | Some source,_ => Some (binding_of_values source)
       | None,Some _ => WorkspaceBinding.select_resource workspace value
       | None,None => Some (project_resource project) end in
     match selected with
     | None => reject "workspace_unavailable" "The workspace does not select one available execution environment" value
     | Some owner =>
       let ready := match resource, workspace_source with None,None => true
         | _,_ => WorkspaceBinding.resource_ready workspace owner value end in
       let name := match name with Some name => proj1_sig name | None => project_name project end in
       match match guidance with Some fields => Guidance.of_values fields
         | None => Some (inherited_guidance workspace (Domain.project_guidance project)) end with
       | None => reject "invalid_project" "Project guidance must describe the selected workspace" value
       | Some guidance =>
       if ready && guidance_member workspace guidance then
       let project := Project name workspace guidance (match worktree with Some value => value | None => project_worktree project end)
        (State.next_project_order value) (project_archived project) false owner in
       accept (project_json id project) (put_project id project value) []
       else reject "invalid_project" "Project guidance is invalid" value
       end
     end
   end
 end.
Definition set_project_archived (id : N) (archived : bool) (value : world) :=
 match find_project id value with
 | Some project => if project_deleted project
   then reject "project_not_found" "The project does not exist" value else
   if Bool.eqb archived (project_archived project)
   then accept (project_json id project) value [] else
   let updated := Project (project_name project) (project_workspace project)
     (Domain.project_guidance project) (project_worktree project) (project_order project)
     archived false (project_resource project) in
   accept (project_json id updated) (put_project id updated value) []
 | None => reject "project_not_found" "The project does not exist" value end.
Definition delete_project (id : N) (value : world) :=
 match find_project id value with
 | None => reject "project_not_empty" "The project must exist and have no references before it can be deleted" value
 | Some project => if project_deleted project then reject "project_not_empty" "The project must exist and have no references before it can be deleted" value else
   match project_deletion_reference id value with
   | Some (ProjectConversation _) => reject "project_not_empty" "A project referenced by a task cannot be deleted" value
   | Some ProjectBoardCard => reject "project_not_empty" "A project referenced by a board card cannot be deleted" value
   | Some ProjectConnection => reject "project_not_empty" "A project referenced by a ChatGPT grant or request cannot be deleted" value
   | None => accept JNull
      (put_project id (Project "" (Workspace [] None) None false (project_order project) false true None) value) []
   end
 end.
Definition speech_transcript (id : N) (session_value item_value : D.denote D.nonblank_text) (speaker : Domain.speaker)
 (completion : speech_completion) (text_value : D.denote D.nonblank_text) (value : world) :=
 let session := proj1_sig session_value in let item := proj1_sig item_value in
 let text := proj1_sig text_value in
 match find_task id value with
 | None => reject "task_not_found" "The target task does not exist" value
 | Some task =>
   match task_speech_receipt (transcript_address id session item) task with
   | Some message => if Json.equal (message_json id message) (message_json id (SpeechTranscript id session item speaker completion text))
     then accept JNull value [] else reject "speech_conflict" "A transcript identity already has different committed content" value
   | None => match task_lifecycle task with
     | Archived _ => reject "task_archived" "Archived tasks cannot accept new speech transcripts" value
     | _ => accept JNull (put_task id (append_history [SpeechTranscript id session item speaker completion text] task) value) [] end
   end
 end.
Definition speech_delegation (id : N) (session_value identity_value : D.denote D.nonblank_text)
 (mode_value : Schema.denote (Schema.KEnum "send" ["steer"]))
 (text_value : D.denote D.nonblank_text) (value : world) :=
 let session := proj1_sig session_value in let identity := proj1_sig identity_value in
 let mode := proj1_sig mode_value in let text := proj1_sig text_value in
 match find_task id value with
 | None => reject "task_not_found" "The target task does not exist" value
 | Some task =>
   let result replayed := JObject [("replayed",JBool replayed)] in
   match task_speech_receipt (delegation_address id session identity) task with
   | Some message => if Json.equal (message_json id message) (message_json id (SpeechDelegation id session identity mode text))
     then accept (result true) value [] else reject "speech_conflict" "A delegation identity already has different committed content" value
   | None =>
     CommandResult.commit value (fun delivered =>
       match find_task id (CommandResult.change_world delivered) with
       | Some task => CommandResult.Change (result false)
           (put_task id (append_history [SpeechDelegation id session identity mode text] task)
             (CommandResult.change_world delivered)) (CommandResult.change_effects delivered)
       | None => delivered end)
       (if String.eqb mode "steer" then Tasks.steer_result id [TextPart text] value
        else Tasks.input_result Tasks.AppendInput id [TextPart text] value)
   end
 end.
Definition return_side (id : N) (value : world) :=
 match find_task id value with
 | None => reject "task_not_found" "The side conversation does not exist" value
 | Some side => match task_lifecycle side with
   | Archived _ => reject "task_archived" "Returning side conversation content requires non-archived source and parent tasks" value
   | _ => match task_side_handoff side with
   | None => reject "not_side_conversation" "The task has no side conversation parent" value
   | Some handoff =>
     let parent := handoff_parent handoff in
     let through := N.of_nat (task_history_length side) in
     (* Side history only grows; birth initializes this cursor, and accepted
        return is the only operation that advances it. *)
     let after := handoff_through handoff in
     let messages := History.side_return_messages after side in
     match messages with
     | [] => reject "no_side_content" "This side conversation has no new content to return" value
     | _ =>
     let transcript := JObject [("side_task_id",number id);("parent_task_id",number parent);
       ("after",number after);("through",number through);
       ("messages",JArray (HistoryReferences.model_history value id messages))] in
     let text := (Conversation.side_return_prefix ++ TextJson.render_json transcript ++ Conversation.side_return_suffix)%string in
     let images := flat_map History.message_images messages in
     CommandResult.commit value (fun delivered => CommandResult.Change
       (JObject [("task_id",number parent);("after",number after);("through",number through)])
       (put_task id (with_side_handoff (advance_side_handoff through handoff) side)
         (CommandResult.change_world delivered))
       (CommandResult.change_effects delivered))
       (Tasks.input_result Tasks.AppendInput parent (TextPart text :: images) value)
     end
   end end end.
Definition handle_send (request : Selvedge.Generated.Commands.send_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 with_content (Selvedge.Generated.Commands.send_message_admitted request) (Selvedge.Generated.Commands.send_images_admitted request) (fun contents => Tasks.send (Selvedge.Generated.Commands.send_task_id request) contents value) value.

Definition handle_steer (request : Selvedge.Generated.Commands.steer_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 with_content (Selvedge.Generated.Commands.steer_message_admitted request) (Selvedge.Generated.Commands.steer_images_admitted request) (fun contents => Tasks.steer (Selvedge.Generated.Commands.steer_task_id request) contents value) value.

Definition handle_freeze (request : Selvedge.Generated.Commands.freeze_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 control_command (Selvedge.Generated.Commands.freeze_task_id request) Freeze value.

Definition handle_unfreeze (request : Selvedge.Generated.Commands.unfreeze_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 control_command (Selvedge.Generated.Commands.unfreeze_task_id request) Unfreeze value.

Definition handle_stop (request : Selvedge.Generated.Commands.stop_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 control_command (Selvedge.Generated.Commands.stop_task_id request) Stop value.

Definition handle_interrupt (request : Selvedge.Generated.Commands.interrupt_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 control_command (Selvedge.Generated.Commands.interrupt_task_id request) Interrupt value.

Definition handle_archive (request : Selvedge.Generated.Commands.archive_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 control_command (Selvedge.Generated.Commands.archive_task_id request) Archive value.
Definition handle_restore_task (request : Selvedge.Generated.Commands.restore_task_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 restore_archive (Selvedge.Generated.Commands.restore_task_task_id request) value.

Definition handle_cancel_operation (request : Selvedge.Generated.Commands.cancel_operation_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 cancel_operation (Selvedge.Generated.Commands.cancel_operation_task_id request) (Selvedge.Generated.Commands.cancel_operation_operation_id request) value.

Definition handle_fork_result (request : Selvedge.Generated.Commands.fork_payload)
 (context : option Tasks.native_call) (value : world) :=
 let entry := match context with
   | Some accepted => Tasks.AcceptedNativeFork (Tasks.native_invocation accepted) (Tasks.native_remaining accepted)
   | None => Tasks.ManualFork end in
 let owner := match context with
   | Some accepted => Tasks.native_owner accepted
   | None => Selvedge.Generated.Commands.fork_task_id request end in
 match traverse Images.message_content (match Selvedge.Generated.Commands.fork_messages_admitted request with Some values => values | None => [] end) with
   | Some messages => Tasks.fork_result entry (match Selvedge.Generated.Commands.fork_settings_origin request with
     |Some source=>if String.eqb (proj1_sig source) "environment" then Tasks.EnvironmentSettings else Tasks.ParentSettings
     |None=>Tasks.ParentSettings end) owner (Selvedge.Generated.Commands.fork_child_count_admitted request) messages (option_map (settings_request_of_values true) (Selvedge.Generated.Commands.fork_settings_admitted request)) value
   | None => CommandResult.refuse "invalid_message" "Child messages contain invalid content parts" end.

Definition handle_fork (request : Selvedge.Generated.Commands.fork_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 CommandResult.decide value (handle_fork_result request context value).

Definition handle_open_side_conversation (request : Selvedge.Generated.Commands.open_side_conversation_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 with_content (Selvedge.Generated.Commands.open_side_conversation_message_admitted request) (Selvedge.Generated.Commands.open_side_conversation_images_admitted request)
   (fun contents => Tasks.open_side (Selvedge.Generated.Commands.open_side_conversation_task_id request) contents value) value.

Definition handle_return_side_conversation (request : Selvedge.Generated.Commands.return_side_conversation_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 return_side (Selvedge.Generated.Commands.return_side_conversation_task_id request) value.

Definition project_git_required (previous : option project) (current : project) :=
 project_worktree current &&
 match previous with
 | None => true
 | Some old => negb (project_worktree old &&
     Workspace.same_primary (project_workspace old) (project_workspace current) &&
     Workspace.same_resource (project_resource old) (project_resource current))
 end.

Definition project_git_matches (evidence : option (D.denote Selvedge.Kernel.Commands.project_worktree_evidence)) (current : project) :=
 match evidence with
 | Some fields =>
   let '(observed, (binding, _)) := proj1_sig fields in
   match workspace_of_values observed, workspace_primary (project_workspace current) with
   | Some workspace, Some _ =>
     Workspace.same_primary workspace (project_workspace current) &&
     Workspace.same_resource (binding_of_values binding) (project_resource current)
   | _, _ => false
   end
 | None => false
 end.

Definition check_project_git id evidence before (candidate : decision) :=
 match find_project id (decision_world candidate) with
 | Some current =>
   if bool_default "ok" (decision_reply candidate) false &&
      project_git_required (find_project id before) current &&
      negb (project_git_matches evidence current)
   then reject "project_worktree_git_required"
     "Default worktrees require a Git repository with an initial commit in the primary workspace" before
   else candidate
 | None => candidate
 end.

Definition handle_create_project (request : Selvedge.Generated.Commands.create_project_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 check_project_git (next_project value)
  (Selvedge.Generated.Commands.create_project_worktree_git_admitted request) value
  (create_project (Selvedge.Generated.Commands.create_project_name_admitted request) (Selvedge.Generated.Commands.create_project_workspace_admitted request) (Selvedge.Generated.Commands.create_project_guidance_admitted request) (Selvedge.Generated.Commands.create_project_create_worktree request) (Selvedge.Generated.Commands.create_project_workspace_binding_admitted request) value).

Definition handle_update_project (request : Selvedge.Generated.Commands.update_project_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 let id := Selvedge.Generated.Commands.update_project_project_id request in
 check_project_git id (Selvedge.Generated.Commands.update_project_worktree_git_admitted request) value
  (update_project id (Selvedge.Generated.Commands.update_project_name_admitted request) (Selvedge.Generated.Commands.update_project_workspace_admitted request) (Selvedge.Generated.Commands.update_project_guidance_admitted request) (Selvedge.Generated.Commands.update_project_create_worktree request) (Selvedge.Generated.Commands.update_project_workspace_binding_admitted request) value).

Definition handle_set_project_archived (request : Selvedge.Generated.Commands.set_project_archived_payload)
 (_context : option N) (value : world) :=
 set_project_archived (Selvedge.Generated.Commands.set_project_archived_project_id request)
  (Selvedge.Generated.Commands.set_project_archived_archived request) value.

Definition handle_delete_project (request : Selvedge.Generated.Commands.delete_project_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 delete_project (Selvedge.Generated.Commands.delete_project_project_id request) value.

Definition handle_review_approval (request : Selvedge.Generated.Commands.review_approval_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 
   let reason := match Selvedge.Generated.Commands.review_approval_reason_admitted request with Some reason => reason | None => ApprovalProtocol.empty_reason end in
   review_approval (Selvedge.Generated.Commands.review_approval_task_id request) (Selvedge.Generated.Commands.review_approval_operation_id request)
    (ApprovalProtocol.human_outcome (String.eqb (proj1_sig (Selvedge.Generated.Commands.review_approval_decision request)) "allow") reason) value.

Definition handle_record_speech_transcript (request : Selvedge.Generated.Commands.record_speech_transcript_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 speech_transcript (Selvedge.Generated.Commands.record_speech_transcript_task_id request) (Selvedge.Generated.Commands.record_speech_transcript_session_id_admitted request) (Selvedge.Generated.Commands.record_speech_transcript_item_id_admitted request)
   (if String.eqb (proj1_sig (Selvedge.Generated.Commands.record_speech_transcript_speaker request)) "user" then UserSpeaker else AssistantSpeaker)
   (if String.eqb (proj1_sig (Selvedge.Generated.Commands.record_speech_transcript_completion request)) "completed" then SpeechCompleted else SpeechInterrupted) (Selvedge.Generated.Commands.record_speech_transcript_text_admitted request) value.

Definition speech_assignment id (session_value identity_value : D.denote D.nonblank_text)
 (agent : bool) (text_value : D.denote D.nonblank_text) value :=
 let session := proj1_sig session_value in let identity := proj1_sig identity_value in
 let text := proj1_sig text_value in
 let result worker start replay := JObject [("worker_id",number worker);("after",number start);("replayed",JBool replay)] in
 match find_task id value with
 | None => reject "task_not_found" "The voice conversation no longer exists" value
 | Some parent =>
   match task_speech_receipt (delegation_address id session identity) parent with
   | Some (SpeechDelegation _ _ _ previous payload) =>
     if String.eqb (assignment_mode agent) previous
     then accept (JObject (("replayed",JBool true) :: delegation_fields previous payload)) value []
     else reject "speech_conflict" "This voice assignment has already been accepted" value
   | Some _ => reject "speech_conflict" "This voice request already has a recipient" value
   | None =>
     let worker := next_task value in
     CommandResult.decide value (Tasks.parallel_conversation (fun child =>
       (* The assignment contains the question and unverified background.
          Only subsequent work can supply a result to the caller. *)
       let start := N.of_nat (task_history_length child) in
       let receipt := SpeechDelegation id session identity (assignment_mode agent) (assignment_reference worker start) in
       CommandResult.Change (result worker start false)
         (append_task child (put_task id (append_history [receipt] parent) value)) [])
       (negb agent) id [TextPart text] value)
   end
 end.

Definition handle_accept_speech_delegation (request : Selvedge.Generated.Commands.accept_speech_delegation_payload)
 (context : option Tasks.native_call) (value : world) : decision :=
 let id := Selvedge.Generated.Commands.accept_speech_delegation_task_id request in
 let session := Selvedge.Generated.Commands.accept_speech_delegation_session_id_admitted request in
 let item := Selvedge.Generated.Commands.accept_speech_delegation_delegation_id_admitted request in
 let contents := Selvedge.Generated.Commands.accept_speech_delegation_message_admitted request in
 let mode := proj1_sig (Selvedge.Generated.Commands.accept_speech_delegation_mode request) in
 match mode with
 | "send" => speech_delegation id session item (exist _ "send" (or_introl eq_refl)) contents value
 | "steer" => speech_delegation id session item (exist _ "steer" (or_intror (or_introl eq_refl))) contents value
 | _ => speech_assignment id session item (String.eqb mode "agent") contents value end.
