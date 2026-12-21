From Selvedge.Programming Require CommandDeclarations.
From Selvedge.Programming Require CommandFields.
From Selvedge.Programming Require ArgumentDeclaration InputRoute.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Programming Require Import Schema.
From Selvedge.Kernel Require Import Numbers Domain Codec Commands Context State Observation NativeTools Limits Search Pagination.
From Selvedge.Generated Require Import Commands.
From Selvedge.Kernel Require HistoryReferences.
From Selvedge.Kernel Require Import DomainHistoryProofs.
From Selvedge.Interaction.Experience Require Publication.
Import ListNotations.
Open Scope string_scope.
Definition default_n (value : option N) (fallback : N) := match value with Some value => value | None => fallback end.
Definition read_task (id after : N) (size : Pagination.size Pagination.history_limit) (value : world) :=
 let limit := proj1_sig size in
 match find_task id value with
 | None => State.failure "task_not_found" "The target task does not exist"
 | Some task =>
   let length := N.of_nat (task_history_length task) in
   if N.leb after length then
   State.success (JObject [("task", Publication.task_summary id task (world_features value));
    ("after", number after); ("cursor", number length); ("has_more", JBool (N.ltb (after+limit)%N length));
    ("messages", JArray (map (HistoryReferences.public_message value id)
      (task_history_range (N.to_nat after) (N.to_nat limit) task)))])
   else State.failure "invalid_page" "History cursor exceeds the current history"
 end.

(** Worker lifetimes are independent of the visible history page. Use the
    existing durable receipt index, excluding the parent's inherited receipts.
    Resume near each result without replaying its entire chain of tool calls. *)
Definition speech_workers (id : N) (parent : task) (value : world) :=
 SpeechReceipts.fold (fun _ entry acc => match entry with
 | SpeechDelegation owner _ _ mode payload =>
   if N.eqb owner id then
     let reference := JObject (delegation_fields mode payload) in
     match natural_field "worker_id" reference, natural_field "after" reference with
     | Some worker,Some start => match find_task worker value with
       | Some child => JObject [("worker_id",number worker);("mode",JString mode);
           ("after",number (N.max start (N.of_nat (task_history_length child - 8))))] :: acc
       | None => acc end
     | _,_ => acc end
   else acc
 | _ => acc end) (observed_speech_receipts (task_history_observation parent)) [].
Definition read_audio_context (id : N) (value : world) :=
 match find_task id value with
 | None => State.failure "task_not_found" "The target task does not exist"
 | Some task =>
   let cursor := task_history_length task in
   let recent := task_history_after (cursor - N.to_nat Pagination.history_limit) task in
   State.success (JObject [("cursor",number (N.of_nat cursor));("workers",JArray (speech_workers id task value));
     ("messages",JArray (map (HistoryReferences.public_message value id) recent))])
 end.

Definition audio_history_input : InputRoute.t (world -> bool * bool * decision) :=
 InputRoute.object "read_audio_context" [Field "task_id" KJson]
  (fun fields => option_map (fun id value =>
     (false,false,Decision value (read_audio_context (proj1_sig id) value) []))
    (ArgumentDeclaration.decode CommandArguments.identity (Schema.head fields))).

Theorem audio_history_reads_one_task id value task :
 find_task id value = Some task ->
 let history := task_history task in
 let cursor := List.length history in
 read_audio_context id value = State.success (JObject [("cursor",number (N.of_nat cursor));("workers",JArray (speech_workers id task value));
   ("messages",JArray (map (HistoryReferences.public_message value id)
     (skipn (cursor - N.to_nat Pagination.history_limit) history))) ]).
Proof.
 intros found. unfold read_audio_context.
 now rewrite found, task_history_count, task_history_suffix.
Qed.
Definition describe := JObject [
 ("commands", JArray (map (fun command => let name := CommandFields.wire_name (Selvedge.Kernel.Commands.declared_wire command) in
 JObject [("name", JString name);
 ("description", JString (Selvedge.Kernel.Commands.command_description name));
 ("schema", Selvedge.Programming.CommandDeclarations.command_schema command)]) Selvedge.Kernel.Commands.command_declarations));
 ("limits", Limits.boundary_limits); ("plugins", JObject [("protocolVersion", JString "selvedge-plugin-2");
  ("max_plugins", number Limits.plugin_limit); ("events", JArray (map JString Limits.plugin_events))])].
Definition list_tasks (value : world) := State.success (JObject [
 ("tasks", JArray (indexed (fun id task => Publication.task_summary id task (world_features value)) 0 (world_tasks value)));
 ("profiles", JArray (map profile_json (environment_profiles (world_environment value))));
 ("tools", JArray (map tool_json (environment_tools (world_environment value))));
 ("plugins", JArray (environment_plugins (world_environment value)));
 ("compaction",Selvedge.Features.CompactionCodec.state_json (fun id => find_task id value) (Features.Domain.feature_compaction (world_features value)));
 ("max_fork", number (environment_max_fork (world_environment value)));
 ("max_descendants", number (environment_max_descendants (world_environment value))) ]).
Definition read_project (id : N) (value : world) :=
 match find_project id value with
 | Some project => if project_deleted project then State.failure "project_not_found" "The project does not exist"
   else State.success (project_json id project)
 | None => State.failure "project_not_found" "The project does not exist" end.
Definition projects_json (value : world) :=
 Publication.projects_json value.
Definition handle_describe (_payload : Selvedge.Generated.Commands.describe_payload)
 (_caller : option N) (value : world) : json :=
 State.success describe.

Definition handle_list (_payload : Selvedge.Generated.Commands.list_payload)
 (_caller : option N) (value : world) : json :=
 list_tasks value.

Definition handle_read (request : Selvedge.Generated.Commands.read_payload)
 (_caller : option N) (value : world) : json :=
 read_task (Selvedge.Generated.Commands.read_task_id request) (default_n (Selvedge.Generated.Commands.read_after request) 0) (Pagination.selected (Selvedge.Generated.Commands.read_limit_admitted request) Pagination.history_default) value.

Definition handle_search_history (request : Selvedge.Generated.Commands.search_history_payload)
 (_caller : option N) (value : world) : json :=
 Search.search (Selvedge.Generated.Commands.search_history_query request) (Selvedge.Generated.Commands.search_history_project_id request) (Selvedge.Generated.Commands.search_history_work_id request)
   (Selvedge.Generated.Commands.search_history_after request) (Selvedge.Generated.Commands.search_history_cursor request)
   (Pagination.selected (Selvedge.Generated.Commands.search_history_limit_admitted request) Pagination.default_search_size)
   (match Selvedge.Generated.Commands.search_history_include_titles request with Some enabled => enabled | None => false end) value.

Definition handle_list_projects (_payload : Selvedge.Generated.Commands.list_projects_payload)
 (_caller : option N) (value : world) : json :=
 State.success (JArray (projects_json value)).

Definition handle_read_project (request : Selvedge.Generated.Commands.read_project_payload)
 (_caller : option N) (value : world) : json :=
 read_project (Selvedge.Generated.Commands.read_project_project_id request) value.
