From Stdlib Require Import String.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Context Domain Compaction Conversation ContextSelection.
From Selvedge.Adapters Require Import Common Rpc Configuration Http Effects Audio AccountTransport BrowserAdapters BrowserObservations Plugins Evaluator Accounts Web Backends BackendResponses.
From Selvedge.Adapters Require Import HostDispatch HostResources HostRemote HostRemoteTransport HostContext HostProcess HostAudio.
Open Scope string_scope.

Definition dispatch_initial := HostDispatch.dispatch_initial.
Definition dispatch_step := HostDispatch.dispatch_step.
Definition rpc_initial := Rpc.initial.
Definition rpc_step := Rpc.call.
Definition audio_session_initial := HostAudio.session_initial.
Definition audio_session_step := HostAudio.session.
Definition audio_transport_initial := HostAudio.transport_initial.
Definition audio_transport_step := HostAudio.transport.
Definition remote_transport_initial := HostRemoteTransport.transport_initial.
Definition remote_transport_step := HostRemoteTransport.transport_step.
Definition connector_initial := HostRemote.connector_initial.
Definition connector_step := HostRemote.connector_step.
Definition pairing_initial := HostRemote.pairing_initial.
Definition pairing_step := HostRemote.pairing_step.
Definition local_resource_initial := HostResources.local_initial.
Definition local_resource_step := HostResources.local_step.
Definition cloud_resource_initial := HostResources.cloud_initial.
Definition cloud_resource_step := HostResources.cloud_step.
Definition browser_live_stream_initial := BrowserAdapters.host_stream_initial.
Definition browser_live_stream_step := BrowserAdapters.host_stream_step.
Definition provider_stream_initial := BackendResponses.begin_stream.
Definition provider_stream_step := BackendResponses.advance_stream.

Definition call (operation : string) (source : json) : json :=
  if starts operation "control.resource" then HostResources.call operation source
  else if starts operation "control.remote" then HostRemote.call operation source
  else if starts operation "control.context" then HostContext.call operation source
  else if starts operation "control.process" then HostProcess.call operation source
  else if starts operation "control.audio" then HostAudio.call operation source
  else if starts operation "account." then Accounts.call operation source
  else if starts operation "web." then Web.call operation source
  else if starts operation "backend." then Backends.call ContextSelection.target_messages operation source
  else if starts operation "config." then Configuration.call
    Context.definitions_json (Domain.environment_instructions Domain.empty_environment)
    operation source
  else if starts operation "http." then Http.call operation source
  else if starts operation "effect." then Effects.call operation source
  else if String.eqb operation "browser.observation" then BrowserObservations.call operation source
  else if starts operation "browser." then BrowserAdapters.call operation source
  else if starts operation "audio." then Audio.call
    AccountTransport.catalog_transport
    Selvedge.Kernel.Domain.json_message_assistant Conversation.json_message_content operation source
  else if starts operation "plugin." then Plugins.call operation source
  else if starts operation "evaluator." then Evaluator.call operation source
  else failure "Error" ("Unknown host model operation: " ++ operation).
