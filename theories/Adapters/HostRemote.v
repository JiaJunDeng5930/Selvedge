From Stdlib Require Import String List Bool.
Import ListNotations.
From Selvedge.Adapters Require Import Common.
From Selvedge.Host Require RemoteProtocol.
From Selvedge.Programming Require ArgumentDeclaration.
From Selvedge.Host Require Import RemoteConnectorSession RemoteRelaySession RelayAdmission.
From Selvedge.Foundation Require Import BoundedInteger.
Open Scope string_scope.
Definition session_result value := match value with
 | Some value => success value | None => type_error "Invalid remote relay session observation" end.
Definition session_verdict value := session_result (option_map JBool value).
Definition connector_initial := (RemoteConnectorSession.initial,JNull).
Definition connector_step operation state source :=
 let data := RemoteConnectorSession.ready_data state in
 if String.eqb operation "ready" then (state,success (JBool (match data with Some _ => true | None => false end)))
 else if String.eqb operation "connections" then
   (state,success (JArray (match data with
    | Some data => map (fun entry => JString (RemoteConnectorSession.connection_id entry)) (RemoteConnectorSession.connections data)
    | None => [] end)))
 else if String.eqb operation "notice" then
   (state,success (match data with
    | Some data => number (RemoteConnectorSession.notice_sequence data) | None => JNull end))
 else if String.eqb operation "observe" then
   match RemoteConnectorSession.event_of source with
   | Some event => let '(next,action) := RemoteConnectorSession.step state event in
     (next,success (RemoteConnectorSession.action_json action))
   | None => (state,type_error "Invalid remote connector session observation")
   end
 else (state,type_error "Unknown remote connector session operation").
Definition pairing_initial := (RemoteConnectorSession.PairingIdle,JNull).
Definition pairing_step (_ : string) state source :=
 match RemoteConnectorSession.pairing_event_of source with
 | Some event => let next := RemoteConnectorSession.local_pairing_step state event in
   (next,success (JArray (map (ArgumentDeclaration.encode RemoteProtocol.pairing_request_declaration)
      (RemoteConnectorSession.pending_pairing next))))
 | None => (state,type_error "Invalid local remote pairing observation")
 end.
Definition call operation source :=
 if String.eqb operation "control.remote.protocol_contract" then success RemoteProtocol.contract
 else if String.eqb operation "control.remote.safe_integer" then success (match source with
 | JString lexeme => match BoundedInteger.decode_safe_integer lexeme with Some value => JString (show_integer (BoundedInteger.integer_value value)) | None => JNull end
 | _ => JNull end)
 else if existsb (String.eqb operation) ["control.remote.enrollment_credential";"control.remote.relay_route";"control.remote.relay_body";"control.remote.relay_credential";"control.remote.relay_content"] then success (RelayAdmission.call operation source)
 else if String.eqb operation "control.remote.relay" then session_result (RemoteRelaySession.relay_step (get source "state") (get source "event"))
 else if String.eqb operation "control.remote.relay_frame_allowed" then success
   (match RemoteRelaySession.relay_frame_allowed source with Some value => value | None => JNull end)
 else if String.eqb operation "control.remote.relay_request" then success
   (match RemoteRelaySession.forward_request source with Some value => value | None => JNull end)
 else if String.eqb operation "control.remote.relay_controller" then session_result (RemoteRelaySession.install_controller source)
 else if String.eqb operation "control.remote.relay_disconnect" then session_result (RemoteRelaySession.disconnect source)
 else if String.eqb operation "control.remote.host_current" then session_verdict (RemoteRelaySession.relay_host_current source)
 else if String.eqb operation "control.remote.delivery" then session_verdict (RemoteRelaySession.delivery_allowed source)
 else success (JBool false).
