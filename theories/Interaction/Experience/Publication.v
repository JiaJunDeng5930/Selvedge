From Selvedge.Features Require Workflow WorkflowTypes CompactionTypes.
From Stdlib Require Import String Ascii List NArith ZArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Foundation Require BoundedInteger IndexedRegistry ScopedRegistry DependencyIndex ByteStrings.
From Selvedge.Programming Require ArgumentDeclaration.
From Selvedge.Kernel Require Import Numbers Domain Codec Context State Tasks ContextUpdates Observation Workspace.
From Selvedge.Kernel Require ContextTypes FeatureRequestAdmission WorkspaceUses TaskRegistry ProjectRegistry.
From Selvedge.Kernel Require Conversation History HistoryReferences Streams.
From Selvedge.Interaction Require HistoryWindow TaskHistory.
From Selvedge.Features Require BoardFacts CompactionCodec Observation.
From Selvedge.Features Require CardScope Work WorkOwnership.

Module Features := Selvedge.Features.Observation.

Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.
Open Scope bool_scope.

(** Public commands, events and the browser snapshot use the same Task and
    Project facts. The snapshot includes the detail needed to read them locally. *)
Definition awaiting_human (value : task) := existsb (fun operation =>
 match operation_stage operation with AwaitingApproval _ HumanReviewer => true | _ => false end) (task_operations value).
Definition status_label (value : task) := match task_lifecycle value with
 | Running (WaitingForInput _ _) _ => "Waiting for input"
 | Running _ _ => if task_busy value then "Working" else "Ready"
 | Frozen _ _ => "Paused" | Stopped _ _ => "Stopped" | Archived _ => "Archived" end.
From Selvedge.Kernel Require RealtimeContext.

(** Task observations include the frozen context consumed by the experience layer;
    the model-tool settings codec remains the narrower protocol it already owns. *)
Definition experience_approval_json (value : approval_policy) :=
  match value with
  | ReviewWith reviewer => match approval_json value with
    | JObject fields => JObject (fields ++ [("reviewer", profile_json reviewer)])
    | value => value end
  | _ => approval_json value end.
Definition experience_settings_json (value : task_settings) :=
  match settings_json value with
  | JObject fields => JObject (set_field "approval" (experience_approval_json (settings_approval value))
      fields ++ [("guidance", Guidance.json (settings_guidance value));
      ("create_worktree", JBool (settings_worktree value));
      ("realtime_context", RealtimeContext.sources_json (settings_realtime_context value))])
  | value => value
  end.
Definition task_label_fields id value features := [
 ("work_id", optional_number (task_owner id value features));
 ("title", JString (Features.task_title id value features))].
Definition title_changes before after :=
 let titles value := Selvedge.Features.Domain.feature_titles (world_features value) in
 IndexedRegistry.diff_trie shared_value shared_value (titles before) (titles after) 0 1 [].
Definition named_title_ids (changes : list (IndexedRegistry.difference Selvedge.Features.Domain.title_state)) :=
 map (IndexedRegistry.difference_id _) (filter (fun change =>
   let previous := match IndexedRegistry.difference_before _ change with
     | Some status => Features.named_title status | None => None end in
   match previous, Features.named_title (IndexedRegistry.difference_after _ change) with
   | None, None => false | Some old, Some current => negb (String.eqb old current) | _, _ => true end) changes).
Definition task_summary_with_cursor (include_cursor : bool) (id : N) (value : task) (features : Selvedge.Features.Domain.state) := JObject ([
 ("id", number id); ("parent", optional_number (hd_error (task_lineage value)));
 ("side_parent", optional_number (task_side_parent value));
 ("side_return_status", optional_string (History.side_return_status id value));
 ("profile", JString (profile_key (task_current_profile value)));
 ("execution_profile", profile_json (task_current_profile value));
 ("provider", JString (profile_provider (task_current_profile value)));
 ("model", JString (profile_model (task_current_profile value)));
 ("reasoning", JString (profile_reasoning (task_current_profile value)));
 ("status", JString (task_status value)); ("status_label", JString (status_label value)); ("controls", JArray (Tasks.available_controls (task_lifecycle value)));
 ("phase", JString (Domain.activity_name (task_activity value)))] ++
 (if include_cursor then [("cursor", number (N.of_nat (task_history_length value)))] else []) ++
 [("queued", number (N.of_nat (List.length (task_queued value))));
 ("operations", JArray (map (operation_summary (task_current_settings value)) (task_operations value)));
 ("plugins", JArray (contract_plugins (task_contract value)));
 ("settings", experience_settings_json (task_current_settings value));
 ("max_fork", number (contract_max_fork (task_contract value)));
 ("max_descendants", number (contract_max_descendants (task_contract value)));
 ("control", JString (task_status value)); ("working", JBool (task_busy value));
 ("awaitingHuman", JBool (awaiting_human value));
 ("pendingMessages", number (N.of_nat (List.length (task_queued value))));
 ("statusLabel", JString (status_label value))] ++ task_label_fields id value features).
Definition task_summary := task_summary_with_cursor true.
Definition tool_catalog_json tools := JArray (map tool_json tools).
Definition history_json value id history := JArray (map (HistoryReferences.conversation_message value id) history).
Definition context_json messages := JArray (map Context.snapshot_json (ContextUpdates.bindings messages)).
Definition task_context_json (value : task) := context_json (task_history value).
Definition output_receipt id task (address : N * N) :=
 JObject [("output", JString (HistoryWindow.output_key (fst address) (snd address)));
   ("committed", JBool (task_committed_output id address task))].
Inductive history_page := HistoryMissing | InvalidHistoryCursor | HistoryPage (payload : json).
Definition task_history_page id (start : N) (count : option N) (window : option (N * N))
 (include_tools : bool) outputs (value : world) : history_page :=
 match find_task id value with
 | None => HistoryMissing
 | Some task =>
   let cursor := N.of_nat (task_history_length task) in
   (* DEFENSE: An admitted coordinate can exceed the selected committed cursor. *)
   if N.ltb cursor start then InvalidHistoryCursor else
   let messages := match count with
     | Some limit => task_history_range (N.to_nat start) (N.to_nat limit) task
     | None => task_history_after (N.to_nat start) task end in
   HistoryPage (JObject ([("task_id", number id); ("after", number start); ("cursor", number cursor);
      ("history", history_json value id messages)] ++
     (match outputs with [] => [] | _ => [("outputs", JArray (map (output_receipt id task) outputs))] end) ++
     (if include_tools then [("tools", tool_catalog_json (contract_tools (task_contract task)))] else []) ++
     (match window with
      | Some (offset, size) => [("history_evidence", TaskHistory.window_evidence_json value id task
          (N.to_nat offset) (N.to_nat size))]
      | None => [] end)))
 end.
Definition browser_history_coordinate (maximum : N) (source : string) : option N :=
 (* DEFENSE: Query strings can contain an unbounded decimal or a different spelling. *)
 if Nat.leb (String.length source) (String.length (show_natural maximum)) then
   match parse_natural source with
   | Some value => if String.eqb source (show_natural value) && N.leb value maximum
     then Some value else None
   | None => None end
 else None.
Definition browser_history_offset := browser_history_coordinate (Z.to_N BoundedInteger.safe_integer_limit).
Definition optional_browser_history_offset (source : json) : option (option N) :=
 match source with
 | JNull => Some None
 | JString text => option_map (@Some N) (browser_history_offset text)
 | _ => None end.
Definition browser_history_tools (source : json) : option bool :=
 match source with
 | JNull | JString "1" => Some true
 | JString "0" => Some false
 | _ => None end.
Definition browser_history_output (source : json) : option (N * N) :=
 match source with
 | JString key =>
   match ByteStrings.split_separators ["/"%char] key with
   | [(op, Some _);(ordinal, None)] =>
     match browser_history_offset op, browser_history_offset ordinal with
     | Some operation, Some part => Some (operation,part)
     | _, _ => None end
   | _ => None end
 | _ => None end.
Definition browser_history_outputs query :=
 match array_field "outputs" query with
 | Some keys => if Nat.leb (List.length keys) Streams.maximum_parts
   then traverse browser_history_output keys else None
 | None => None end.
Definition browser_history_read (query : json) (value : world) : json :=
 let invalid := JObject [("status", JString "invalid")] in
 let page id start count window tools outputs :=
   match task_history_page id start count window tools outputs value with
   | HistoryMissing => JObject [("status", JString "missing")]
   | InvalidHistoryCursor => invalid
   | HistoryPage history => JObject [("status", JString "page"); ("value", history)] end in
 match browser_history_coordinate ArgumentDeclaration.maximum_natural (text_default "task" query ""),
       browser_history_offset (text_default "after" query ""),
       optional_browser_history_offset (value_or_null "limit" query),
       optional_browser_history_offset (value_or_null "window_start" query),
       optional_browser_history_offset (value_or_null "window_limit" query),
       browser_history_tools (value_or_null "tools" query), browser_history_outputs query with
 | Some id, Some start, Some count, Some window_start, Some window_limit, Some tools, Some outputs =>
   match count, window_start, window_limit with
   | None, None, None => page id start None None tools outputs
   | Some size, None, None => if N.leb size HistoryWindow.maximum
     then page id start count (Some (start, size)) tools outputs else invalid
   | Some size, Some offset, Some width =>
     if N.leb width HistoryWindow.maximum && N.leb offset start &&
        N.leb (start + size)%N (offset + width)%N
     then page id start count (Some (offset, width)) tools outputs else invalid
   | _, _, _ => invalid end
 | _, _, _, _, _, _, _ => invalid end.
Definition history_preview_messages (hits : json) (value : world) :=
 match hits with
 | JArray entries => JArray (map (fun hit =>
   match natural_field "id" (value_or_null "task" hit), natural_field "message_index" hit with
   | Some id, Some offset =>
     match find_task id value with
     | Some task => match task_history_at (N.to_nat offset) task with
       | Some message => HistoryReferences.conversation_message value id message
       | None => JNull end
     | None => JNull end
   | _, _ => JNull end) entries)
 | _ => JArray [] end.
Definition task_snapshot_with_payload (include_history include_tools include_context include_history_facts : bool)
 (id : N) (value : task) (before : world) :=
 match task_summary_with_cursor include_history_facts id value (world_features before) with
 | JObject fields =>
 let busy:=task_busy value in
 let observed:=if include_history_facts then task_history_observation value else empty_history_observation in
 let failed:=negb busy && history_execution_failed observed in
 JObject (fields ++
 (if include_tools then [("tools", tool_catalog_json (contract_tools (task_contract value)))] else []) ++
 [("lineage", JArray (map number (task_lineage value)));
 ("queued_messages", JArray (map content_json (task_queued value)));
 ("archive_restore", JString (Tasks.archive_restore_status_name (Tasks.archive_restore_status_of value before)));
 ("guidance",Guidance.json (settings_guidance (task_current_settings value)))] ++
 (if include_context then [("context", task_context_json value)] else []) ++
 (if include_history_facts then [("has_assistant_reply", JBool (history_has_assistant_reply observed));
 ("execution_failed", JBool failed);
 ("card_link_stage", JString (Selvedge.Features.Domain.stage_name
   (BoardFacts.stage_after_execution BoardFacts.initial_link_stage busy (fun _=>failed))))] else []) ++
 [("model_pending", match task_activity value with AskingModel ticket callable mode =>
  JObject [("operation_id",number ticket);("ticket",number ticket);("mode",JString (output_mode_name mode));("callable",JArray (map JString callable))]
 | _ => JNull end)] ++
 if include_history then [("history", history_json before id (task_history value))] else [])
 | value => value end.
Definition task_snapshot := task_snapshot_with_payload true true true true.
Definition project_reference_json reference :=
 match reference with
 | None => JNull
 | Some (ProjectConversation id) => JObject [("kind",JString "conversation");("task_id",number id)]
 | Some ProjectBoardCard => JObject [("kind",JString "card")]
 | Some ProjectConnection => JObject [("kind",JString "connection")] end.
Definition project_summary_fields id value count reference :=
 project_fields id value ++ [
 ("root_count", number (N.of_nat (List.length (workspace_roots (project_workspace value)))));
 ("primary_root", optional_string (workspace_primary (project_workspace value)));
 ("task_count", number count); ("sort_order", number (project_order value));
 ("deletion_reference", project_reference_json reference)].
Definition project_summary_json (state : world) (id : N) (value : project) :=
 let conversations := project_conversations id state in
 JObject (project_summary_fields id value (N.of_nat (List.length conversations))
  (project_reference_from_conversations id state conversations)).
Definition project_publication_at id value :=
 match ProjectRegistry.lookup_live id (world_project_registry value) with
 | Some current => project_summary_json value id current
 | None => JNull
 end.
Definition projects_json (value : world) :=
 map (fun '(id, project) => project_summary_json value id project)
   (ProjectRegistry.ordered (world_project_registry value)).
Definition graph_snapshot id graph :=
 match Features.graph_json id graph with JObject fields=>JObject(fields++
  [("work_id",optional_number(Selvedge.Features.Domain.graph_work graph))])
 |other=>other end.
Definition fork_observation (include_capacity:bool) (id:N)(task:task)(value:world):json:=JObject(
 [("parent_ready",JBool(Tasks.fork_parent_ready Tasks.ManualFork task))] ++
 if include_capacity then [("capacities",JArray(map(fun ancestor=>match Tasks.ancestor_capacity value ancestor with
  |None=>JNull|Some(descendants,limit)=>JObject[("descendants",number descendants);("limit",number limit)]end)
  (id::task_lineage task)))] else []).
Definition side_children_json id value :=
 let uses := TaskRegistry.workspace_uses (world_task_registry value) in
 JArray (flat_map (fun child =>
   match find_task child value with
   | Some current => match task_side_parent current with
     | Some parent => if N.eqb id parent then [number child] else []
     | None => [] end
   | None => [] end) (WorkspaceUses.ancestor_tasks id uses)).
Definition task_snapshot_fields_in_world include_history include_tools include_context include_history_facts include_capacity id task value :=
 match task_snapshot_with_payload include_history include_tools include_context include_history_facts id task value with
 |JObject fields=>JObject(fields++[("fork",fork_observation include_capacity id task value)] ++
    if include_capacity then [("side_children",side_children_json id value)] else [])
 |result=>result end.
Definition task_snapshot_in_world := task_snapshot_fields_in_world true false true true true.
Definition task_outline id task value :=
 match task_snapshot_fields_in_world false false false true true id task value with
 | JObject fields => JObject (fields ++ if Nat.eqb (task_history_length task) 0
     then [("history", JArray [])] else [("history_pending", JBool true)])
 | observed => observed end.
Definition task_publication_includes_context (previous : option task) (appended : option (list message)) :=
 match previous, appended with
 | None, _ => true
 | _, Some messages => ContextUpdates.history_changes_bindings messages
 | _, None => false end.
Definition task_publication_appended (inherited : bool) (task : task) (messages : list message) :=
 let limit := N.to_nat HistoryWindow.maximum in
 if negb inherited && Nat.leb (task_history_length task) limit && Nat.leb (List.length messages) limit
 then Some messages else None.
Definition task_publication (previous : option task) (appended : option (list message))
 (fork_affected : unit -> bool) id (current : task) (value : world) :=
 let born := match previous with None => true | Some _ => false end in
 let history_facts := match previous,appended with
   | None,_ | _,Some _ => true
   | Some earlier,None => xorb (task_busy earlier) (task_busy current) end in
 task_snapshot_fields_in_world false false false history_facts
  (if born then true else fork_affected tt) id current value.

Definition task_publication_references (include_capacity:bool) id task value :=
 JObject (task_label_fields id task (world_features value) ++
   if include_capacity then [("fork", fork_observation true id task value);
     ("side_children",side_children_json id value)] else []).
Record task_reference_change := TaskReferenceChange {
 reference_id : N;
 reference_task : task;
 reference_summary_changed : bool;
 reference_capacity_changed : bool
}.

Record task_impact := TaskImpact {
 changed_task_rows : list (IndexedRegistry.difference task);
 changed_title_rows : list (IndexedRegistry.difference Selvedge.Features.Domain.title_state);
 changed_work_owners : list (IndexedRegistry.difference N);
 changed_task_references : list task_reference_change;
 changed_fork_ancestors : IndexedRegistry.Slots.t unit
}.
Definition identity_set ids :=
 fold_left (fun set id => IndexedRegistry.Slots.add (IndexedRegistry.key id) tt set)
  ids (IndexedRegistry.Slots.empty unit).
Definition identities (ids : list N) :=
 let keys := map fst (IndexedRegistry.Slots.elements (identity_set ids)) in
 map (fun address => N.pred (N.pos address)) (ScopedRegistry.Ordered.sort keys).

Definition affected (set : IndexedRegistry.Slots.t unit) id :=
 match IndexedRegistry.Slots.find (IndexedRegistry.key id) set with Some _ => true | None => false end.
Definition capacity_affected (ancestors : IndexedRegistry.Slots.t unit) id (current : task) :=
 affected ancestors id || existsb (affected ancestors) (task_lineage current).
Definition fork_affected (impact : task_impact) := capacity_affected (changed_fork_ancestors impact).
Definition changed_row_id := IndexedRegistry.difference_id task.
Definition born_ancestors (change : IndexedRegistry.difference task) :=
 match IndexedRegistry.difference_before task change with
 | Some _ => [] | None => task_lineage (IndexedRegistry.difference_after task change) end.
Definition lineage_dependents before id :=
 id :: WorkspaceUses.ancestor_tasks id (TaskRegistry.workspace_uses (world_task_registry before)).
Definition task_references_in before after ancestors changed candidates :=
 flat_map (fun id =>
   if affected changed id then [] else
   match find_task id before with
   | None => []
   | Some current =>
     let summary := negb (Json.equal
       (JObject (task_label_fields id current (world_features before)))
       (JObject (task_label_fields id current (world_features after)))) in
     let capacity := capacity_affected ancestors id current in
     if summary || capacity then [TaskReferenceChange id current summary capacity] else []
   end) candidates.
Definition commit_task_impact (same_task : task -> task -> bool) (before after : world) : option task_impact :=
 let owners value := WorkOwnership.assignments
   (Selvedge.Features.Domain.feature_task_owners (world_features value)) in
 match IndexedRegistry.changes shared_value same_task (task_rows before) (task_rows after),
       title_changes before after,
       IndexedRegistry.diff_trie shared_value shared_value (owners before) (owners after) 0 1 [] with
 | Some rows, Some titles, Some assignments =>
   let forks := flat_map born_ancestors rows in
   let ancestors := identity_set forks in
   let dependencies := map (IndexedRegistry.difference_id N) assignments ++ forks in
   let candidates := identities (named_title_ids titles ++ flat_map (lineage_dependents before) (identities dependencies)) in
   let references := task_references_in before after ancestors
     (identity_set (map changed_row_id rows)) candidates in
   Some (TaskImpact rows titles assignments references ancestors)
 | _, _, _ => None
 end.
Definition summary_tasks (impact : task_impact) :=
 TaskRegistry.Ordered.sort
  (map (fun change => (changed_row_id change,IndexedRegistry.difference_after task change)) (changed_task_rows impact) ++
   map (fun change => (reference_id change,reference_task change))
     (filter reference_summary_changed (changed_task_references impact))).

(* Keep image bytes on the shared display catalog. Task contracts and provider
   requests carry the ordinary tool metadata. *)
Definition display_tool_json tool :=
 match tool_icon tool, tool_json tool with
 | Some source, JObject fields => JObject (fields ++ [("icon",JString source)])
 | _, value => value end.

(** A card preview depends on the admitted board revision, queue, drafting
    eligibility and linked execution activity. Use the same observation for
    live publication and for the world actually used to assess a proposal. *)
Definition card_fact value id card := JArray [
 number id;
 number (Selvedge.Features.Domain.card_revision card);
 JBool (BoardFacts.busy card value);
 JBool (BoardFacts.has_workflow id value);
 JBool (BoardFacts.workflow_in_progress id value)].
Definition card_save_properties (value : world) :=
 Selvedge.Features.Observation.board_properties value ++ [
  ("identity_available", JBool (N.ltb (IndexedRegistry.next (BoardFacts.rows value)) 4294967295));
  ("drafting_profiles", JArray (map (fun profile => JString (profile_key profile))
    (filter FeatureRequestAdmission.ordinary_profile (environment_profiles (world_environment value)))))].
Definition card_save_facts (value : world) := JObject
 (("cards", JArray (map (fun '(id,card) => card_fact value id card) (BoardFacts.retained_rows value))) ::
  ("projects", JArray (map (fun item => number (fst item))
    (filter (fun item => negb (project_deleted (snd item)))
      (indexed (fun id project => (id,project)) 0 (world_projects value))))) ::
  card_save_properties value).

Theorem card_save_facts_ignore_journal_cursor value cursor :
 card_save_facts (with_sequence cursor value) = card_save_facts value.
Proof. destruct value; reflexivity. Qed.

Definition catalog_publication_fields (value : world) := [
 ("defaults", JObject [("settings",experience_settings_json (Tasks.creation_defaults (world_environment value)))]);
 ("profiles", JArray (map profile_json (environment_profiles (world_environment value))));
 ("tools", JArray (map display_tool_json (environment_tools (world_environment value))))].
Definition card_publication_at id value :=
 match CardScope.lookup id value with
 | Some card => JObject [("card",Features.card_json_in_world value id card);("facts",card_fact value id card)]
 | None => JNull
 end.
Definition workflow_instance_at id value :=
 match Workflow.lookup_instance id value with Some instance => Workflow.instance_json value id instance | None => JNull end.
Definition work_publication_at id value :=
 match Work.lookup id value with
 | Some work => Features.work_json id work | None => JNull end.
Definition workflow_definition_at id value :=
 match Workflow.lookup_graph id value with
 | Some definition => Workflow.graph_json id definition | None => JNull end.
Definition project_publication_fields (value : world) := [
 ("projects", JArray (projects_json value))].
Module F := Selvedge.Features.Domain.
Record publication_change := PublicationChange {
 publication_before : world;
 publication_after : world;
 board_metadata_changed : bool;
 catalog_changed : bool
}.
Record publication_field := PublicationField {
 publication_name : string;
 publication_read : world -> json;
 publication_delta : world -> json;
 publication_affected : publication_change -> bool
}.
Definition shared_field name read affected := PublicationField name read read affected.
Definition feature_changed {A} (select : F.state -> A) (change : publication_change) :=
 negb (shared_value (select (world_features (publication_before change)))
   (select (world_features (publication_after change)))).
Definition feature_field {A} name (select : F.state -> A) (encode : A -> json) :=
 shared_field name (fun value => encode (select (world_features value))) (feature_changed select).

Definition live_publication_projections : list publication_field := [
 shared_field "sequence" (fun value => number (world_sequence value)) (fun _ => true);
 PublicationField "compaction" (fun value => Selvedge.Features.CompactionCodec.state_json
   (fun id => find_task id value) (F.feature_compaction (world_features value)))
   (fun value => JObject [("policy", Selvedge.Features.CompactionCodec.policy_json
     (CompactionTypes.maintenance_policy (F.feature_compaction (world_features value))))])
   (feature_changed (fun features => CompactionTypes.maintenance_policy (F.feature_compaction features)));
 feature_field "title_settings" F.feature_title_settings Selvedge.Features.Observation.title_settings_json;
 shared_field "works" (fun value => JArray (indexed Features.work_json 0
   (IndexedRegistry.contents (Work.work_registry value)))) (fun _ => false);
 feature_field "graphs" (fun features => F.graph_entries (F.feature_graphs features))
   (fun graphs => JArray (map (fun '(id,graph) => graph_snapshot id graph) graphs));
 PublicationField "board" Selvedge.Features.Observation.board_json_in_world
   (fun value => JObject (Selvedge.Features.Observation.board_properties value)) board_metadata_changed;
 PublicationField "card_save_facts" card_save_facts (fun value => JObject (card_save_properties value))
   (fun change => board_metadata_changed change || catalog_changed change);
 shared_field "workflows" Workflow.definitions_json (fun _ => false);
 shared_field "workflow_instances" Workflow.instances_json (fun _ => false);
 shared_field "ticket_workflows" Workflow.ticket_bindings_json
   (fun change => feature_changed F.feature_ticket_instances change || feature_changed F.feature_ticket_workflows change);
 feature_field "worktrees" F.feature_worktrees (fun trees => JArray (map Features.worktree_json trees));
 feature_field "remote" F.feature_remote Features.remote_json].

Definition project_field value (projection : publication_field) :=
 (publication_name projection, publication_read projection value).
Definition select_publication (keep : publication_field -> bool) value :=
 map (project_field value) (filter keep live_publication_projections).

Definition live_publication_fields (selected : string -> bool) (value : world) :=
 select_publication (fun projection => selected (publication_name projection)) value.

Theorem live_publication_fields_select_exactly selected value :
 live_publication_fields selected value =
 filter (fun field => selected (fst field)) (live_publication_fields (fun _ => true) value).
Proof.
 unfold live_publication_fields, select_publication.
 generalize live_publication_projections as projections.
 induction projections as [|[key project delta affected] rest IH]; cbn [filter map publication_name]; [reflexivity|].
 unfold project_field at 2. cbn [fst publication_name publication_read].
 destruct (selected key); cbn [map]; now rewrite IH.
Qed.

Definition shared_publication_fields selected (catalog_changed projects_changed : bool) value :=
 live_publication_fields selected value
 ++ (if catalog_changed then catalog_publication_fields value else [])
 ++ (if projects_changed then project_publication_fields value else []).
Definition shared_publication_patch before after board catalog :=
 let change := PublicationChange before after board catalog in
 JObject (map (fun projection => (publication_name projection, publication_delta projection after))
   (filter (fun projection => publication_affected projection change) live_publication_projections) ++
   (if catalog then catalog_publication_fields after else [])).
Definition publication_project task := settings_project (task_current_settings task).
Definition add_optional {A} (optional : option A) (rest : list A) :=
 match optional with Some value => value::rest | None => rest end.
Definition project_affected_by_task (row : IndexedRegistry.difference task) :=
 let prior := match IndexedRegistry.difference_before _ row with
   | Some task => publication_project task | None => None end in
 let current := publication_project (IndexedRegistry.difference_after _ row) in
 if Workspace.same_resource prior current then [] else add_optional prior (add_optional current []).
Definition project_affected_by_card (edit : IndexedRegistry.difference (option F.card)) :=
 let project card := match card with Some current => F.draft_project (F.card_contents current) | None => None end in
 let prior := project (match IndexedRegistry.difference_before _ edit with Some card => card | None => None end) in
 let current := project (IndexedRegistry.difference_after _ edit) in
 if Workspace.same_resource prior current then [] else add_optional prior (add_optional current []).
Definition task_card_dependents current row := BoardFacts.linked_card_ids (changed_row_id row) current.
Definition active_task_changed (row : IndexedRegistry.difference task) :=
 match IndexedRegistry.difference_before _ row with
 | Some previous => xorb (task_busy previous) (task_busy (IndexedRegistry.difference_after _ row))
 | None => true end.
Definition linked_profile_changes before after card_edits task_edits :=
 let edited_cards := flat_map (fun edit =>
   add_optional (BoardFacts.linked_card_profile (IndexedRegistry.difference_after _ edit))
   (add_optional (match IndexedRegistry.difference_before _ edit with
     | Some card => BoardFacts.linked_card_profile card | None => None end) [])) card_edits in
 let activity := flat_map (fun row => flat_map (fun card =>
   add_optional (match IndexedRegistry.lookup card (BoardFacts.rows after) with
     | Some candidate => BoardFacts.linked_card_profile candidate | None => None end) [])
   (task_card_dependents after row)) (filter active_task_changed task_edits) in
 let profiles := fold_left (fun set name => IndexedRegistry.Slots.add (DependencyIndex.text_address name) name set)
   (edited_cards ++ activity) (IndexedRegistry.Slots.empty string) in
 filter (fun name =>
   let owner := F.ProfileOwner name in
   xorb (BoardFacts.has_active_card owner before) (BoardFacts.has_active_card owner after))
   (map snd (IndexedRegistry.Slots.elements profiles)).

Definition board_metadata_affected before after :=
 let board value := BoardFacts.registry value in
 let old := board before in let current := board after in
 negb (Bool.eqb (F.board_automatic old) (F.board_automatic current) &&
   String.eqb (F.board_draft_profile old) (F.board_draft_profile current) &&
   shared_value (F.board_order old) (F.board_order current)).
Definition instance_rows value := ScopedRegistry.rows (F.feature_instances (world_features value)).
Definition instance_affected_card (edit : IndexedRegistry.difference Workflow.execution) :=
 WorkflowTypes.instance_card (IndexedRegistry.difference_after _ edit).
Record commit_impact := CommitImpact {
 task_changes : task_impact;
 project_changes : list (IndexedRegistry.difference project);
 card_changes : list (IndexedRegistry.difference (option F.card));
 instance_changes : list (IndexedRegistry.difference Workflow.execution);
 work_changes : list (IndexedRegistry.difference F.work);
 workflow_changes : list (IndexedRegistry.difference (option Workflow.graph));
 compaction_changes : list (IndexedRegistry.difference CompactionTypes.entry);
 publish_projects : list N;
 publish_cards : list N;
 publish_instances : list N;
 publish_compaction : list N;
 publish_shared : unit -> json
}.
Definition commit_publication (same_task : task -> task -> bool) (before after : world) : option commit_impact :=
 let changes := fun A => @IndexedRegistry.changes A shared_value shared_value in
 let compaction value := F.feature_compaction (world_features value) in
 match commit_task_impact same_task before after,
       changes _ (ProjectRegistry.rows (world_project_registry before)) (ProjectRegistry.rows (world_project_registry after)),
       changes _ (BoardFacts.rows before) (BoardFacts.rows after),
       changes _ (instance_rows before) (instance_rows after),
       changes _ (Work.work_registry before) (Work.work_registry after),
       changes _ (Workflow.definition_registry before) (Workflow.definition_registry after),
       CompactionTypes.maintenance_changes (compaction before) (compaction after) with
 | Some tasks, Some projects, Some cards, Some instances, Some works, Some workflows, Some maintenance =>
   let changed := changed_task_rows tasks in
   let board_changed := board_metadata_affected before after in
   let catalog_changed := negb (shared_value (world_environment before) (world_environment after)) in
   let auto_changed := xorb (F.board_automatic (BoardFacts.registry before)) (F.board_automatic (BoardFacts.registry after)) in
   let queued := if auto_changed then flat_map (fun profile => BoardFacts.queued_card_ids profile after)
       (BoardFacts.queue_profiles after) else [] in
   let affected_cards := identities
     (map (IndexedRegistry.difference_id _) cards ++ flat_map (fun edit => add_optional (instance_affected_card edit) []) instances ++
      flat_map (task_card_dependents after) changed ++
      flat_map (fun name => BoardFacts.unlinked_card_ids name after) (linked_profile_changes before after cards changed) ++
      queued) in
   let sharing_changed := negb (shared_value (F.feature_sharing (world_features before))
     (F.feature_sharing (world_features after))) in
   let affected_projects := if sharing_changed
     then map fst (ProjectRegistry.ordered (world_project_registry after)) else [] in
   Some (CommitImpact tasks projects cards instances works workflows maintenance
     (identities (map (IndexedRegistry.difference_id _) projects ++ flat_map project_affected_by_task changed ++
       flat_map project_affected_by_card cards ++ affected_projects))
     affected_cards
     (identities (map (IndexedRegistry.difference_id _) instances ++
        flat_map (fun row => Workflow.task_instances (changed_row_id row) after) changed))
     (identities (map (IndexedRegistry.difference_id _) maintenance ++
       filter (fun id => match CompactionTypes.maintenance_at id (compaction after) with
        | Some _ => true | None => false end) (map changed_row_id changed)))
     (fun _ => shared_publication_patch before after board_changed catalog_changed))
 | _,_,_,_,_,_,_ => None
 end.
Definition world_using_task_projection project (tasks : list task) (value : world) :=
 JObject (("tasks", JArray (indexed (fun id task => project id task value) 0 tasks))
   :: shared_publication_fields (fun _ => true) true true value).
Definition world_outline (value : world) := world_using_task_projection task_outline (world_tasks value) value.
Definition world_observation (value : world) :=
 let tasks := world_tasks value in
 (world_using_task_projection task_snapshot_in_world tasks value,
  map (fun task => contract_tools (task_contract task)) tasks).
Definition world_json (value : world) := fst (world_observation value).
