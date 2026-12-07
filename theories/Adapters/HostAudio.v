From Stdlib Require Import String List NArith.
From Selvedge.Adapters Require Import Common Audio.
From Selvedge.Host Require Import AudioState AudioSession AudioConnection AudioTransport.
From Selvedge.Kernel Require Import Conversation.
Import ListNotations.
Open Scope string_scope.

Definition session_initial (source : json) := (AudioSession.initial source,JNull).
Definition session_phase (state : AudioSession.session_state) := match AudioSession.phase state with
 | AudioSession.Connecting => "connecting" | AudioSession.Ready => "ready"
 | AudioSession.Stopping => "stopping" | AudioSession.Closed => "closed" end.
Definition session_step (state : AudioSession.session_state) (observed : json) :=
  let kind := str observed "kind" in
  let observation := if String.eqb kind "event" then Some (AudioSession.Event (get observed "event"))
    else if String.eqb kind "ack" then Some (AudioSession.JournalAck (get observed "token") (get observed "reply"))
    else if String.eqb kind "journal_failed" then Some (AudioSession.JournalFailed (str observed "message"))
    else if String.eqb kind "stop" then Some AudioSession.Stop
    else if String.eqb kind "progress" then Some AudioSession.ProgressRequested
    else if String.eqb kind "progress_failed" then Some (AudioSession.ProgressFailed (num observed "token") (str observed "message"))
    else if String.eqb kind "delivered" then Some (AudioSession.ProgressDelivered (num observed "token"))
    else if String.eqb kind "creation_failed" then Some AudioSession.CreationFailed
    else if String.eqb kind "connected" then Some AudioSession.Connected
    else if String.eqb kind "page" then
      let updates := Audio.task_progress Selvedge.Kernel.Domain.json_message_assistant Conversation.json_message_content (get observed "page") in
      Some (AudioSession.ProgressPage (num observed "token") (get observed "page") updates) else None in
  match observation with None => (state,type_error "Unknown audio session observation") | Some observation =>
    let '(next,effects) := AudioSession.step state (get observed "generation") observation in
    (next,success (JArray (map (AudioSession.primitive_json next) effects))) end.
Definition session operation state source :=
 if String.eqb operation "observe" then session_step state source
 else if String.eqb operation "task_matches" then (state,success (JBool (equal (AudioSession.task_id state) source)))
 else if String.eqb operation "stop_result" then (state,success (AudioSession.stop_result state))
 else if String.eqb operation "status" then
   (state,success (JObject [("owner",AudioSession.owner state);
     ("phase",JString (session_phase state));
     ("exists",JBool (match AudioSession.phase state with AudioSession.Closed => false | _ => true end))]))
 else (state,type_error "Unknown audio session operation").
Definition connection_observation (observed : json) :=
  let attempt := num observed "attempt" in let kind := str observed "kind" in
  if String.eqb kind "open" then Some (AudioConnection.Opened attempt)
    else if String.eqb kind "upgrade" then Some (AudioConnection.UpgradeRejected attempt (num observed "status"))
    else if String.eqb kind "error" then Some (AudioConnection.SocketFailed attempt (str observed "message"))
    else if String.eqb kind "close" then Some (AudioConnection.SocketClosed attempt (num observed "code"))
    else if String.eqb kind "message" then Some (AudioConnection.ProviderMessage attempt (get observed "value"))
    else if String.eqb kind "retry" then Some (AudioConnection.RetryElapsed attempt) else None.
Definition transport_initial source :=
 let '(state,actions) := AudioTransport.begin (AudioTransport.initial source) in (state,JArray actions).
Definition transport_step (state : AudioTransport.transport_state) (observed : json) :=
  let kind := str observed "kind" in
  let observation := if String.eqb kind "ack" then Some (AudioTransport.EmitAck (num observed "token"))
    else if String.eqb kind "failed" then Some (AudioTransport.EmitFailed (num observed "token"))
    else if String.eqb kind "stop" then Some (AudioTransport.GracefulStop (str observed "message"))
    else if String.eqb kind "startup_timeout" then Some (AudioTransport.StartupTimeout (str observed "message"))
    else option_map AudioTransport.Arrival (connection_observation observed) in
  match observation with None => (state,type_error "Unknown audio transport observation") | Some observation =>
    let '(next,actions) := AudioTransport.step state observation in
    (next,success (JArray actions)) end.
Definition transport operation state source :=
 if String.eqb operation "observe" then transport_step state source
 else if String.eqb operation "live" then (state,success (JBool
   (match AudioTransport.phase state with AudioTransport.Live => true | _ => false end)))
 else if String.eqb operation "closed" then (state,success (JBool
   (match AudioTransport.phase state with AudioTransport.Closed => true | _ => false end)))
 else (state,type_error "Unknown audio transport operation").
Definition call (operation : string) (source : json) : json :=
  if String.eqb operation "control.audio.headers" then
    success (JObject [("OpenAI-Alpha",JString "quicksilver=v2");("Thread-Id",JString (decimal (num source "task_id")));("Session-Id",get source "id")])
  else type_error ("Unknown audio control operation: " ++ operation).
