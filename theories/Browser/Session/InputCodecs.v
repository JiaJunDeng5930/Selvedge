From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers.
From Selvedge.Interaction Require Import Codec Identity.
From Selvedge.Browser.Session Require Import Input Services Speech.
From Selvedge.Browser.Session Require State NavigationCodec.
From Selvedge.Interaction.Interactive Require Types.
From Selvedge.Browser Require HistoryReader.
Import ListNotations.
Open Scope string_scope.
Definition service_receipts := ["connect";"command_assessed";"workspace_git_completed";"cloud_repository_completed";
 "model_preference_restored";"storage_problem";"authenticated";"disconnected";
 "retry_connection";"uploaded";"previewed";"directory_listed";
 "service_configuration_loaded";"service_configuration_written"].
Definition speech_receipts := ["audio_capabilities";"audio_capabilities_failed";"audio_microphone_available";
 "audio_login_browser_opened";"audio_login_code_received";"audio_login_finished";"audio_login_copy_finished";
 "audio_captured";"audio_transcribed";"voice_task_created";"voice_ready";"voice_observed";"voice_text";"voice_work";"voice_settled";
 "audio_failed";"audio_ended";"audio_released"].
(** Runtime receipts settle retained, typed requests. User actions are resolved
    from the current semantic surface; no arbitrary command/editor input codec
    is exported to native controls. *)
Definition decode_runtime value:option Input.input:=
 kind<-string_field "type" value;;
 if existsb(String.eqb kind)service_receipts then option_map Input.ServiceInput(Services.decode_service_input value)else
 if existsb(String.eqb kind)speech_receipts then option_map Input.SpeechInput(Speech.decode_input value)else
 match kind with
 |"snapshot"=>Some Input.Snapshot
 |"environment_observed"=>Some Input.EnvironmentObserved
 |"clock_observed"=>option_map Input.ClockObserved(natural_field "now" value)
 |"completed"=>ticket<-natural_field "ticket" value;;outcome<-Services.decode_outcome(fun value=>Some value)value;;Some(Input.Completed ticket outcome)
 |"completion_received"=>option_map Input.CompletionReceived (natural_field "ticket" value)
 |"completion_unknown"=>ticket<-natural_field "ticket" value;;reason<-string_field "error" value;;Some(Input.CompletionUnknown ticket reason)
 |"completion_failed"=>ticket<-natural_field "ticket" value;;reason<-string_field "error" value;;body<-field "body" value;;
   Some(if String.eqb(text "code"(value_or JNull(field "error" body)))"command_not_submitted"
     then Input.Completed ticket(inr body)else Input.CompletionUnknown ticket reason)
 |"native_failed"=>option_map Input.NativeFailed(string_field "error" value)
 |"browser_history_back"=>Some Input.ReturnToHistorySearch
 |"browser_collection_back"=>origin<-NavigationCodec.decode_collection_return value;;
   Some(Input.RestoreCollection origin)
 |"browser_collection_forward"=>origin<-NavigationCodec.decode_collection_return value;;
   task<-natural_field "task_id" value;;
   Some(Input.ReopenCollectionConversation origin task)
 |"open_conversation_link"=>option_map Input.OpenConversationLink(natural_field "task_id" value)
 |"open_voice_support"=>Some Input.OpenVoiceSupport
 |"browser_history_forward"=>task<-natural_field "task_id" value;;trigger<-string_field "trigger" value;;
   Some(Input.OpenHistoryResult task (natural_field "message_index" value) trigger)
 |"directories_completed"=>ticket<-natural_field "ticket" value;;outcome<-Services.decode_outcome(fun value=>Some value)value;;Some(Input.DirectoriesCompleted ticket outcome)
 |"skill_catalog"=>ticket<-natural_field "ticket" value;;catalog<-field "skills" value;;Some(Input.SkillsLoaded ticket(inr catalog))
 |"skills_loaded"|"skill_catalog_loaded"=>ticket<-natural_field "ticket" value;;catalog<-field "value" value;;Some(Input.SkillsLoaded ticket(inr catalog))
 |"skills_failed"|"skill_catalog_failed"=>ticket<-natural_field "ticket" value;;reason<-string_field "error" value;;Some(Input.SkillsLoaded ticket(inl reason))
 |"stream"=>option_map Input.Stream(field "value" value)
 |"code_observed"=>Some(Input.CodeObserved value)
 |"interactive"=>option_map Input.Interactive(bind(field "input" value)Types.decode_input)
 |"appearance_restored"=>option_map Input.AppearanceRestored(bind(string_field "value" value)Appearance.decode_appearance)
 |"history_edge"=>task<-natural_field "task" value;;generation<-natural_field "generation" value;;
   earlier<-bool_field "earlier" value;;
   Some(Input.ReadPage task generation (HistoryReader.Extend (if earlier then HistoryReader.Earlier else HistoryReader.Later)))
 |"read_timeline"=>task<-natural_field "task" value;;generation<-natural_field "generation" value;;intent<-bind(field "intent" value)NavigationCodec.decode_reading;;Some(Input.ReadTimeline task generation intent)
 |_=>None end.
