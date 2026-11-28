From Selvedge.Programming Require CommandResult InputRoute.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json JsonObjects.
From Selvedge.Programming Require Import Schema.
From Selvedge.Foundation Require Import TextJson Utf8 RemoteIdentity.
From Selvedge.Kernel Require Import Domain State Numbers Codec Configuration Scheduler Commands.
From Selvedge.Kernel Require CommandDeclarations.
From Selvedge.Generated Require Import Commands.
From Selvedge.Features Require Import Domain State.
From Selvedge.Features Require Observation.
Import ListNotations.
Open Scope string_scope.
Open Scope N_scope.
Module D := ArgumentDeclaration.
Module F := Selvedge.Features.Domain.
Module G := Selvedge.Generated.Commands.
Module KCommands := Selvedge.Kernel.Commands.
Module C := CommandResult.

Definition registry value := Selvedge.Features.Domain.feature_remote (world_features value).
Definition store replacement value := with_features (Selvedge.Features.State.with_remote replacement (world_features value)) value.
Definition identifier_valid := RemoteIdentity.request_valid.
Definition payload_valid source := N.of_nat (String.length (TextJson.render_json source)) <=? 65536.
Definition find_grant controller state := find (fun grant => String.eqb controller (Selvedge.Features.Domain.grant_controller grant)) (Selvedge.Features.Domain.remote_grants state).
Definition remove_grants controller := filter (fun grant => negb (String.eqb controller (Selvedge.Features.Domain.grant_controller grant))).
Definition remove_receipts controller := filter (fun receipt => negb (String.eqb controller (Selvedge.Features.Domain.remote_controller receipt))).
Definition grant_json := Selvedge.Features.Observation.grant_json.
Definition status state := JObject [("enabled",JBool (Selvedge.Features.Domain.remote_enabled state));
 ("grants",JArray (map grant_json (Selvedge.Features.Domain.remote_grants state)));
 ("receipt_count",number (N.of_nat (List.length (Selvedge.Features.Domain.remote_receipts state))));("receipt_limit",number 1024)].
Definition rights_of_values (values : D.denote CommandArguments.permissions_declaration) :=
 let '(read,(control,(configure,(approve,_)))) := proj1_sig values in
 F.Rights read control configure approve.
Definition local_only value := reject "remote_local_only" "Remote administration is available only to the local owner" value.
Definition admin_enabled enabled value :=
 let state:=registry value in
 let state:=Selvedge.Features.Domain.Remote enabled (Selvedge.Features.Domain.remote_grants state) (Selvedge.Features.Domain.remote_next_epoch state) (Selvedge.Features.Domain.remote_receipts state) in
 accept (status state) (store state value) [].
Definition grant (controller : D.denote RemoteIdentity.controller_declaration)
 (rights : F.rights) value :=
 let controller := proj1_sig controller in
 let state:=registry value in
 if negb (remote_next_epoch state <=? RemoteIdentity.max_epoch) then
   reject "remote_epochs_exhausted" "Remote grant epochs are exhausted" value else
 if match find_grant controller state with Some _=>true | None=>N.of_nat (List.length (Selvedge.Features.Domain.remote_grants state)) <? 64 end then
 let issued:=Selvedge.Features.Domain.RemoteGrant (ControllerId controller) (GrantEpoch (Selvedge.Features.Domain.remote_next_epoch state)) rights in
 let next:=Selvedge.Features.Domain.Remote (Selvedge.Features.Domain.remote_enabled state) (issued::remove_grants controller (Selvedge.Features.Domain.remote_grants state))
   (N.succ (Selvedge.Features.Domain.remote_next_epoch state)) (remove_receipts controller (Selvedge.Features.Domain.remote_receipts state)) in
 accept (grant_json issued) (store next value) []
 else reject "remote_grants_full" "At most 64 controllers can be granted; revoke an existing controller first" value.
Definition revoke (controller : D.denote RemoteIdentity.controller_declaration) value :=
 let controller := proj1_sig controller in
 let state:=registry value in
 let next:=Selvedge.Features.Domain.Remote (Selvedge.Features.Domain.remote_enabled state) (remove_grants controller (Selvedge.Features.Domain.remote_grants state))
   (Selvedge.Features.Domain.remote_next_epoch state) (remove_receipts controller (Selvedge.Features.Domain.remote_receipts state)) in
 accept JNull (store next value) [].
Definition handle_remote_status (_payload : Selvedge.Generated.Commands.remote_status_payload)
 (caller : option N) (value : world) : json :=
 match caller with None => Selvedge.Kernel.State.success (status (registry value))
 | Some _ => decision_reply (local_only value) end.
Definition admin_command (change : world -> decision) (caller : option N) (value : world) :=
 match caller with None => change value | Some _ => local_only value end.
Definition handle_remote_enable (_payload : Selvedge.Generated.Commands.remote_enable_payload)
 (caller : option N) (value : world) : decision := admin_command (admin_enabled true) caller value.
Definition handle_remote_disable (_payload : Selvedge.Generated.Commands.remote_disable_payload)
 (caller : option N) (value : world) : decision := admin_command (admin_enabled false) caller value.
Definition handle_remote_grant (payload : Selvedge.Generated.Commands.remote_grant_payload)
 (caller : option N) (value : world) : decision :=
 admin_command (grant (G.remote_grant_controller_id_admitted payload)
   (rights_of_values (G.remote_grant_permissions_admitted payload))) caller value.
Definition handle_remote_revoke (payload : Selvedge.Generated.Commands.remote_revoke_payload)
 (caller : option N) (value : world) : decision :=
 admin_command (revoke (G.remote_revoke_controller_id_admitted payload)) caller value.
Definition selected_settings settings := match settings with None | Some JNull | Some (JObject [])=>false | _=>true end.
Definition read_rights := Selvedge.Features.Domain.Rights true false false false.
Definition control_rights := Selvedge.Features.Domain.Rights false true false false.
Definition configure_rights := Selvedge.Features.Domain.Rights false false true false.
Definition required_rights command : option Selvedge.Features.Domain.rights := match command with
 | Selvedge.Generated.Commands.Cmd_read _ | Selvedge.Generated.Commands.Cmd_list _ | Selvedge.Generated.Commands.Cmd_describe _ | Selvedge.Generated.Commands.Cmd_list_projects _
 | Selvedge.Generated.Commands.Cmd_list_worktrees _ | Selvedge.Generated.Commands.Cmd_read_worktree _ | Selvedge.Generated.Commands.Cmd_read_project _
 | Selvedge.Generated.Commands.Cmd_list_cards _ | Selvedge.Generated.Commands.Cmd_read_card _
 | Selvedge.Generated.Commands.Cmd_list_task_graphs _ | Selvedge.Generated.Commands.Cmd_read_task_graph _ => Some read_rights
 | Selvedge.Generated.Commands.Cmd_create p => Some (Selvedge.Features.Domain.Rights false true (selected_settings (Selvedge.Generated.Commands.create_settings p)) false)
 | Selvedge.Generated.Commands.Cmd_fork p => Some (Selvedge.Features.Domain.Rights false true (selected_settings (Selvedge.Generated.Commands.fork_settings p) ||
     match Selvedge.Generated.Commands.fork_settings_origin p with
     |Some origin=>String.eqb(proj1_sig origin)"environment"|None=>false end) false)
 | Selvedge.Generated.Commands.Cmd_create_idle p => Some (Selvedge.Features.Domain.Rights false true (selected_settings (Selvedge.Generated.Commands.create_idle_settings p) ||
     match Selvedge.Generated.Commands.create_idle_create_worktree p with Some enabled=>enabled | None=>false end) false)
 | Selvedge.Generated.Commands.Cmd_create_workspace_task _ | Selvedge.Generated.Commands.Cmd_create_worktree_task _ | Selvedge.Generated.Commands.Cmd_create_task_graph _ | Selvedge.Generated.Commands.Cmd_update_task_graph _
 | Selvedge.Generated.Commands.Cmd_delete_task_graph _ => Some (Selvedge.Features.Domain.Rights false true true false)
 | Selvedge.Generated.Commands.Cmd_retry_worktree_archive _ | Selvedge.Generated.Commands.Cmd_send _ | Selvedge.Generated.Commands.Cmd_steer _ | Selvedge.Generated.Commands.Cmd_cancel_operation _
 | Selvedge.Generated.Commands.Cmd_freeze _ | Selvedge.Generated.Commands.Cmd_unfreeze _ | Selvedge.Generated.Commands.Cmd_stop _ | Selvedge.Generated.Commands.Cmd_interrupt _ | Selvedge.Generated.Commands.Cmd_archive _
 | Selvedge.Generated.Commands.Cmd_compact _ | Selvedge.Generated.Commands.Cmd_create_card _ | Selvedge.Generated.Commands.Cmd_update_card _ | Selvedge.Generated.Commands.Cmd_move_card _
 | Selvedge.Generated.Commands.Cmd_archive_card _ | Selvedge.Generated.Commands.Cmd_restore_card _ | Selvedge.Generated.Commands.Cmd_delete_card _ | Selvedge.Generated.Commands.Cmd_run_card _
 | Selvedge.Generated.Commands.Cmd_link_card _ | Selvedge.Generated.Commands.Cmd_regenerate_card_title _ | Selvedge.Generated.Commands.Cmd_pin_card _ => Some control_rights
 | Selvedge.Generated.Commands.Cmd_review_approval _ => Some (Selvedge.Features.Domain.Rights false false false true)
 | Selvedge.Generated.Commands.Cmd_configure_task_execution _ | Selvedge.Generated.Commands.Cmd_create_project _ | Selvedge.Generated.Commands.Cmd_update_project _
 | Selvedge.Generated.Commands.Cmd_delete_project _ | Selvedge.Generated.Commands.Cmd_board_settings _ => Some configure_rights
 | _=>None end.
Definition rights_allow required granted :=
 (negb (Selvedge.Features.Domain.may_read required) || Selvedge.Features.Domain.may_read granted) &&
 (negb (Selvedge.Features.Domain.may_control required) || Selvedge.Features.Domain.may_control granted) &&
 (negb (Selvedge.Features.Domain.may_configure required) || Selvedge.Features.Domain.may_configure granted) &&
 (negb (Selvedge.Features.Domain.may_approve required) || Selvedge.Features.Domain.may_approve granted).
Record request := Request { controller:controller_id; epoch:RemoteIdentity.grant_epoch; request_id:RemoteIdentity.request_id; intent:json }.
Definition key_matches request receipt := String.eqb (controller request) (Selvedge.Features.Domain.remote_controller receipt) &&
 N.eqb (epoch request) (Selvedge.Features.Domain.remote_epoch receipt) && String.eqb (request_id request) (Selvedge.Features.Domain.remote_request receipt).
Definition check_grant required controller epoch state : C.result F.rights :=
 if negb (Selvedge.Features.Domain.remote_enabled state) then C.refuse "remote_disabled" "Remote control is disabled on this host"
 else match find_grant controller state with
 | None=>C.refuse "remote_controller_revoked" "This controller has no active local grant"
 | Some grant=>if negb (N.eqb epoch (Selvedge.Features.Domain.grant_epoch grant)) then C.refuse "remote_grant_expired" "This device grant generation is no longer current"
   else if rights_allow required (Selvedge.Features.Domain.grant_rights grant) then C.Accepted (F.grant_rights grant)
   else C.refuse "remote_permission_denied" "This device grant does not permit this operation"
 end.
Definition check required controller epoch state :=
 C.map (fun _=>tt) (check_grant required controller epoch state).
Definition admit_receipt request state : C.result (option json) :=
 if negb (identifier_valid (request_id request) && payload_valid (intent request))
 then C.refuse "remote_invalid_request" "Remote request identity or intent exceeds the current protocol bounds" else
 match find (key_matches request) (F.remote_receipts state) with
 | Some receipt=>if JsonObjects.equivalent (intent request) (F.remote_intent receipt) then C.Accepted (Some (F.remote_reply receipt))
   else C.refuse "remote_request_conflict" "This request ID was already committed with different intent"
 | None=>if N.of_nat (List.length (F.remote_receipts state)) <? 1024 then C.Accepted None
   else C.refuse "remote_receipts_full" "Retained command receipts are full; revoke or replace this device grant before issuing a new request"
 end.
Definition authorize required request state :=
 C.bind (check required (controller request) (epoch request) state) (fun _=>admit_receipt request state).
Definition observation_command command :=
 match required_rights command with
 | Some _ => CommandDeclarations.read_only (Schema.command_name (G.declared_command command))
 | None => false end.
Definition with_command_rights {A} command (decide : F.rights -> C.result A) := match required_rights command with
 | None=>C.refuse "remote_command_forbidden" "Remote access cannot invoke this local management command"
 | Some rights=>decide rights end.
Definition command_authority command request state : C.result (F.rights * option json) :=
 with_command_rights command (fun required=>
   C.bind (check_grant required (controller request) (epoch request) state)
    (fun granted=>if observation_command command then C.Accepted (granted,None)
      else C.map (fun receipt=>(granted,receipt)) (admit_receipt request state))).
Definition authorize_command command request state :=
 C.map snd (command_authority command request state).
Definition prepared_rights required granted : C.result unit :=
 if rights_allow required granted then C.Accepted tt
 else C.refuse "remote_permission_denied" "This device grant does not permit this operation".
Definition probe_reply authorization value := match authorization with
 | C.Rejected reason=>C.reject value reason
 | C.Accepted None=>accept JNull value []
 | C.Accepted (Some reply)=>accept (JObject [("replayed",JBool true);("reply",reply)]) value [] end.
Definition retain request reply state := Selvedge.Features.Domain.Remote (Selvedge.Features.Domain.remote_enabled state) (Selvedge.Features.Domain.remote_grants state)
 (Selvedge.Features.Domain.remote_next_epoch state) (Selvedge.Features.Domain.RemoteReceipt (controller request) (epoch request) (request_id request)
   (intent request) reply :: Selvedge.Features.Domain.remote_receipts state).
Definition record_result request before result :=
 if payload_valid (decision_reply result) then
 let committed:=if bool_default "ok" (decision_reply result) false then result
   else Decision before (decision_reply result) [] in
 (* The command owns other domain coordinates; this transition owns the grant
    registry and appends its receipt to the capability snapshot it authorized. *)
 Decision (store (retain request (decision_reply committed) (registry before))
   (decision_world committed)) (decision_reply committed) (decision_effects committed)
 else reject "remote_reply_limit" "The command reply exceeds remote receipt retention limits; no command or effect was committed" before.
Definition root_task_command (command : G.command) :=
 KCommands.root_task_creation (G.encode command).
Definition configuration_allowed (original : G.command) configuration :=
 is_null configuration || root_task_command original.
Definition prepared_world configuration value : option world := match configuration with
 | JNull=>Some value
 | _=>option_map (fun environment=>with_environment environment value) (Configuration.parse_environment configuration) end.
Definition schedules (command : G.command) result := bool_default "ok" (decision_reply result) false &&
 match command with Selvedge.Generated.Commands.Cmd_create_idle _=>false | _=>true end.
Definition execute_remote_with (execute:Scheduler.executor)
 (select : json -> G.command -> world -> option decision)
 prepared configuration request original value : bool*bool*decision :=
 let query:=observation_command original in
 let denied code reason:=(negb query,false,reject code reason value) in
 (* Check even for queries, whose execution deliberately skips prepared worlds. *)
 if configuration_allowed original configuration then match command_authority original request (registry value) with
 | C.Rejected reason=>denied (C.refusal_code reason) (C.refusal_message reason)
 | C.Accepted (_,Some reply)=>(negb query,false,Decision value reply [])
 | C.Accepted (granted,None)=>match Selvedge.Generated.Commands.admit prepared with
     | Some admitted=>let command:=Selvedge.Generated.Commands.admitted_value admitted in if configuration_allowed command configuration then
       (* DEFENSE: A native prepared command can name another operation; only the original operation may execute. *)
       if String.eqb (command_name (Selvedge.Generated.Commands.declared_command original)) (command_name (Selvedge.Generated.Commands.declared_command command)) then
       (* Preparation can add configuration rights. The device and epoch
          were already admitted against this same immutable registry. *)
       match with_command_rights command
         (fun rights=>prepared_rights rights granted) with
       | C.Rejected reason=>denied (C.refusal_code reason) (C.refusal_message reason)
       | C.Accepted _=>if query then let result:=execute command None value in
         (false,false,Decision value (decision_reply result) []) else match select configuration command value with
         | None=>denied "invalid_input" "The prepared remote environment is malformed"
         | Some result=>let result:=record_result request value result in (true,schedules command result,result)
         end end
       else denied "remote_intent_mismatch" "The prepared remote command must retain the original operation"
       (* DEFENSE: Native callers can submit same-name task graphs whose prepared nodes no longer create the root task named by the intent. *)
       else denied "invalid_input" "Remote environment observations are limited to task creation"
     | None=>denied "invalid_input" "The prepared remote command is malformed" end
 end else denied "invalid_input" "Remote environment observations are limited to task creation".
Definition execute_remote (execute:Scheduler.executor) :=
 execute_remote_with execute (fun configuration command value =>
   option_map (execute command None) (prepared_world configuration value)).
Definition request_coordinates :=
 [Field "controller_id" KText;Field "grant_epoch" KNatural;Field "request_id" KText;Field "intent" KJson].
Definition preparation_fields (prepared : bool) :=
 if prepared then [Field "command" KJson;Field "configuration" KJson] else [].
Definition request_schema (prepared : bool) := List.app request_coordinates (preparation_fields prepared).
Definition request_with_fields (extra : schema) (values : Schema.fields (request_coordinates ++ extra)%list) :=
 let controller := Schema.head values in let values := Schema.tail values in
 let epoch := Schema.head values in let values := Schema.tail values in
 let id := Schema.head values in let values := Schema.tail values in
 (Request (ControllerId controller) (GrantEpoch epoch) (RequestId id) (Schema.head values),Schema.tail values).
Definition request_from_values prepared := request_with_fields (preparation_fields prepared).
Definition complete_request (execute : Scheduler.executor) (prepared : bool) (request : request)
 (observations : Schema.fields (preparation_fields prepared)) value : bool * bool * decision :=
 match Selvedge.Generated.Commands.admit (intent request) with
 | None => (false,false,reject "invalid_input" "Malformed original remote command" value)
 | Some admitted => let command := Selvedge.Generated.Commands.admitted_value admitted in
   (if prepared as observed return Schema.fields (preparation_fields observed) -> bool * bool * decision
    then fun fields => execute_remote execute (Schema.head fields) (Schema.head (Schema.tail fields)) request command value
    else fun _ => (false,false,probe_reply (authorize_command command request (registry value)) value)) observations
 end.
Definition request_handler execute prepared fields :=
 let '(request,observations) := request_from_values prepared fields in
 Some (complete_request execute prepared request observations).
Definition creation_fields := [Field "command" KJson; Field "creation_facts" KJson].
Definition creation_input (execute : Scheduler.executor)
 (select : json -> G.command -> world -> option decision) :=
 InputRoute.object "remote_root_command" (request_coordinates ++ creation_fields)%list
   (fun fields =>
     let '(request, observed) := request_with_fields creation_fields fields in
     Some (fun value =>
       match G.admit (intent request) with
       | Some admitted => execute_remote_with execute select (Schema.head observed)
           (Schema.head (Schema.tail observed)) request (G.admitted_value admitted) value
       | None => (false,false,reject "invalid_input" "Malformed original remote command" value)
       end)).
Definition completion_inputs (execute : Scheduler.executor) := [
 InputRoute.object "remote_check" [Field "controller_id" KText;Field "grant_epoch" KNatural]
   (fun fields => Some (fun value => (false,false,
     C.resolve value (fun _=>accept JNull value [])
       (check read_rights (Schema.head fields) (Schema.head (Schema.tail fields)) (registry value)))));
 InputRoute.object "remote_probe" (request_schema false) (request_handler execute false);
 InputRoute.object "remote_command" (request_schema true) (request_handler execute true)].
