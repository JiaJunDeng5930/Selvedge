From Stdlib Require Import String List Bool NArith Numbers.DecimalString.
From Selvedge.Foundation Require Import Json.
From Selvedge.Foundation Require IndexedRegistry ScopedRegistry KeyedScope DependencyIndex.
From Selvedge.Programming Require Import Schema RequestEnvelope FiniteChoice.
From Selvedge.Features Require WorkflowTypes TaskMonitoringTypes.
From Selvedge.Features Require Import Titles CompactionTypes ConnectionGrants BoardClock.
From Selvedge.Kernel Require Import Domain ChatgptArguments WorkspaceBackend Codec.
From Selvedge.Kernel Require WorkspaceUses.
From Selvedge.Foundation Require Export RemoteIdentity.
Import ListNotations.

Inductive board_stage := Backlog | Todo | InProgress | InReview | Completed | Blocked.
Inductive priority := NoPriority | Low | Medium | High | Urgent.
Inductive owner := Unassigned | Self | ProfileOwner (profile : string).
Definition owner_eq_dec : forall left right : owner, {left = right} + {left <> right}.
Proof. decide equality; apply String.string_dec. Defined.
Record attachment := Attachment { attachment_id : string; attachment_name : string;
 attachment_mime : string; attachment_path : string; attachment_bytes : N }.
Record card_draft := CardDraft { draft_title : string; draft_description : string;
 draft_stage : board_stage; draft_priority : priority; draft_owner : owner;
 draft_project : option N; draft_labels : list string; draft_attachments : list attachment }.
Inductive enrichment := NoEnrichment | Enriching (request : RequestEnvelope.t bool) | EnrichmentFailed (reason : string).
Record card := Card { card_revision : N; card_contents : card_draft;
 card_task : option N; card_archived : bool; card_created_at : BoardClock.t; card_updated_at : BoardClock.t;
 card_enrichment : enrichment; card_start_error : string; card_pinned : bool }.
Definition card_created card := BoardClock.value (card_created_at card).
Definition card_updated card := BoardClock.value (card_updated_at card).
Record board := Board { board_card_registry : IndexedRegistry.t (option card); board_order : list N;
 board_automatic : bool; board_draft_profile : string; board_pending_profiles : list string }.
Definition board_cards value := IndexedRegistry.contents (board_card_registry value).
Definition board_card_uses_project (id : N) (value : board) :=
 existsb (fun item => match item with
 | Some card => match draft_project (card_contents card) with
   | Some project => N.eqb id project | None => false end
 | None => false end) (board_cards value).
Definition work_name_declaration := ArgumentDeclaration.Text
 (ArgumentDeclaration.TextConstraints 1 ArgumentDeclaration.maximum_natural 4096 false false false None).
Definition work_creation_name_declaration := ArgumentDeclaration.Union
 [ArgumentDeclaration.Const (JString ""%string);work_name_declaration].
Record work := Work { work_name : string; work_ui_source : string; work_ui_revision : N; work_archived : bool }.
Inductive graph_message := GraphOutput | GraphLiteral (text : string) | GraphConcat (parts : list graph_message).
Record graph_action := GraphAction { action_target : string; action_message : graph_message }.
Record graph_rule := GraphRule { rule_key : string; rule_source : string; rule_actions : list graph_action }.
Inductive graph_node := ExistingNode (key : string) (task : N)
 | SpawnNode (key profile reasoning : string) (message : content) (settings : Codec.settings_request).
Record resolved_node := ResolvedNode { node_key : string; node_task : N }.
Record graph_receipt := GraphReceipt { receipt_source : N; receipt_rule : string;
 receipt_target : N; receipt_reply : json }.
Record task_graph := TaskGraph { graph_work : option N; graph_name : string; graph_nodes : list resolved_node;
 graph_rules : list graph_rule; graph_receipts : list graph_receipt }.
Inductive worktree_status := Creating | CreatingArchived | Ready | CreationFailed | Archiving | ArchiveFailed | WorktreeArchived.
Inductive tree_phase := TreeCreating (request : RequestEnvelope.owned bool)
 | TreeReady (root primary : string)
 | TreeCreateFailed (root : option string) (reason : string)
 | TreeArchiving (request : RequestEnvelope.owned (string * string))
 | TreeArchiveFailed (root primary reason : string)
 | TreeArchived (root : option string) (primary : string).
Record worktree_contents := WorktreeContents {
 contents_source : string; contents_phase : tree_phase; contents_backend : WorkspaceBackend.backend
}.
Record worktree := WorktreeEntry { worktree_task : N; worktree_contents_value : worktree_contents }.
Definition Worktree owner source phase backend := WorktreeEntry owner (WorktreeContents source phase backend).
Definition worktree_source value := contents_source (worktree_contents_value value).
Definition worktree_phase value := contents_phase (worktree_contents_value value).
Definition worktree_backend value := contents_backend (worktree_contents_value value).
Definition with_worktree_phase (phase : tree_phase) (value : worktree) :=
 Worktree (worktree_task value) (worktree_source value) phase (worktree_backend value).
Definition worktree_state (value:worktree) := match worktree_phase value with
 | TreeCreating (RequestEnvelope.Owned false)=>Creating | TreeCreating (RequestEnvelope.Owned true)=>CreatingArchived | TreeReady _ _=>Ready
 | TreeCreateFailed _ _=>CreationFailed | TreeArchiving _=>Archiving
 | TreeArchiveFailed _ _ _=>ArchiveFailed | TreeArchived _ _=>WorktreeArchived end.
Definition worktree_root (value:worktree) := match worktree_phase value with
 | TreeCreating _=>None | TreeCreateFailed root _ | TreeArchived root _=>root
 | TreeReady root _ | TreeArchiving (RequestEnvelope.Owned (root,_)) | TreeArchiveFailed root _ _=>Some root end.
Definition worktree_target_primary (value:worktree) := match worktree_phase value with
 | TreeReady _ primary | TreeArchiving (RequestEnvelope.Owned (_,primary)) | TreeArchiveFailed _ primary _ | TreeArchived _ primary=>primary | _=>""%string end.
Definition worktree_message (value:worktree) := match worktree_phase value with
 | TreeCreateFailed _ message | TreeArchiveFailed _ _ message=>message | _=>""%string end.
Record rights := Rights { may_read : bool; may_control : bool; may_configure : bool; may_approve : bool }.
Definition rights_fields := [Field "read"%string KBool; Field "control"%string KBool;
 Field "configure"%string KBool; Field "approve"%string KBool].
Record remote_grant := RemoteGrant { grant_controller : controller_id; grant_epoch : RemoteIdentity.grant_epoch; grant_rights : rights }.
Record remote_receipt := RemoteReceipt { remote_controller : controller_id; remote_epoch : RemoteIdentity.grant_epoch;
 remote_request : RemoteIdentity.request_id; remote_intent : json; remote_reply : json }.
Record remote := Remote { remote_enabled : bool; remote_grants : list remote_grant;
 remote_next_epoch : N; remote_receipts : list remote_receipt }.
Definition connection_grant := ConnectionGrants.grant.
Definition connection_id := ConnectionGrants.identity.
Definition connection_projects := ConnectionGrants.projects.
Definition connection_sandbox := ConnectionGrants.grant_sandbox.
Inductive job_status := JobRunning | JobFinished (value : json) (error : bool) | JobInterrupted (reason : string).
Record connection_job := ConnectionJob { job_connection : N; job_project : N;
 job_request : string; job_arguments : ChatgptArguments.arguments;
 job_workspace : workspace; job_resource : option N; job_sandbox : sandbox; job_state : job_status }.
Definition job_arguments_json job := ChatgptArguments.encode (job_arguments job).
Definition job_addresses (entry : N * connection_job) :=
 let job := snd entry in WorkspaceUses.project_key (job_project job) ::
 match job_state job with
 | JobRunning => WorkspaceUses.addresses (job_workspace job) (job_resource job)
 | _ => [] end.
Record connection_state := ConnectionState { sharing_authorities : ConnectionGrants.Grants.t;
 sharing_job_registry : KeyedScope.t job_addresses; sharing_next : N }.
Definition sharing_jobs value := KeyedScope.contents (sharing_job_registry value).
Definition sharing_grants value := ConnectionGrants.Grants.values (sharing_authorities value).
Definition sharing_retains_project (id : N) (value : connection_state) :=
 existsb (ConnectionGrants.admits_project id) (sharing_grants value) ||
 match KeyedScope.members (WorkspaceUses.project_key id) (sharing_job_registry value) with
 | [] => false | _ => true end.
Record title_settings := TitleSettings { title_revision : N;
 title_task_instructions : Titles.instruction; title_agent_instructions : Titles.instruction;
 title_agent_profile : option string }.
Definition title_task_prompt value := Titles.instruction_text (title_task_instructions value).
Definition title_agent_prompt value := Titles.instruction_text (title_agent_instructions value).
Inductive title_state := TitlePending (request : RequestEnvelope.t (profile * string)) | Named (text : string) | TitleFailed (reason : string).
Record state := State {
 feature_board : board;
 feature_works : list work;
 feature_task_owners : list (N * N);
 feature_graphs : list (option task_graph);
 feature_worktrees : list worktree;
 feature_remote : remote;
 feature_sharing : connection_state;
 feature_titles : IndexedRegistry.Slots.t title_state;
 feature_title_settings : title_settings;
 feature_compaction : CompactionTypes.state;
 feature_workflows : list (option (@WorkflowTypes.definition graph_message));
 feature_instances : ScopedRegistry.t (@WorkflowTypes.instance_in_progress graph_message);
 feature_ticket_workflows : list (N * WorkflowTypes.invocation);
 feature_ticket_instances : list (N * N);
 feature_task_monitoring : TaskMonitoringTypes.registry
}.
Definition initial := State (Board IndexedRegistry.empty [] false ""%string []) [] [] [] []
 (Remote false [] 1 []) (ConnectionState ConnectionGrants.Grants.empty (KeyedScope.empty job_addresses) 0) (IndexedRegistry.Slots.empty title_state)
 (TitleSettings 0 Titles.default_board_instructions Titles.default_instructions None) CompactionTypes.initial []
 (ScopedRegistry.empty (@WorkflowTypes.instance_in_progress graph_message)) [] []
 (KeyedScope.empty TaskMonitoringTypes.observers).

Definition resource_json (tree : worktree) := JObject [
 ("task_id"%string, JNumber (show_natural (worktree_task tree)));
 ("backend"%string, JString (WorkspaceBackend.name (worktree_backend tree)))].
Definition reference_execution (owner : option N) (value : state) :=
 match owner with
 | Some id => match find (fun tree => N.eqb id (worktree_task tree)) (feature_worktrees value) with
   | Some tree => resource_json tree | None => JNull end
 | None => JNull end.

Definition stage_name (value : board_stage) := match value with
 | Backlog => "backlog"%string | Todo => "todo"%string | InProgress => "in_progress"%string
 | InReview => "in_review"%string | Completed => "done"%string | Blocked => "blocked"%string end.
Definition stage_choices := FiniteChoice.declare stage_name Backlog
 [Todo; InProgress; InReview; Completed; Blocked].
Definition stages := FiniteChoice.first stage_choices :: FiniteChoice.rest stage_choices.
Definition stage_label (value : board_stage) := match value with
 | Backlog => "待规划"%string | Todo => "待办"%string | InProgress => "进行中"%string
 | InReview => "待审核"%string | Completed => "已完成"%string | Blocked => "已阻塞"%string end.
Definition priority_name (value : priority) := match value with
 | NoPriority => "none"%string | Low => "low"%string | Medium => "medium"%string
 | High => "high"%string | Urgent => "urgent"%string end.
Definition priority_choices := FiniteChoice.declare priority_name NoPriority [Low; Medium; High; Urgent].
Definition priorities := FiniteChoice.first priority_choices :: FiniteChoice.rest priority_choices.
Definition priority_label (value : priority) := match value with
 | NoPriority => "无"%string | Low => "低"%string | Medium => "中"%string
 | High => "高"%string | Urgent => "紧急"%string end.

Definition decimal_text (value:N) := NilZero.string_of_uint (N.to_uint value).
Definition owner_name (value:owner) := match value with
 | Unassigned=>"none"%string | Self=>"self"%string
 | ProfileOwner name=>String.append "profile/" name end.
Record task_ownership := TaskOwnership {
 task_work_ids : IndexedRegistry.Slots.t N;
 explicitly_owned_tasks : DependencyIndex.t N
}.
Definition no_task_owners :=
 TaskOwnership (IndexedRegistry.Slots.empty _) (IndexedRegistry.Slots.empty _).
Definition assign_task_owner '(task,work) ownership :=
 let task_key := IndexedRegistry.key task in
 let previous := IndexedRegistry.Slots.find task_key (task_work_ids ownership) in
 let prior := explicitly_owned_tasks ownership in
 let assignments := match previous with
   | Some work => DependencyIndex.exclude (IndexedRegistry.key work) task prior
   | None => prior end in
 TaskOwnership (IndexedRegistry.Slots.add task_key work (task_work_ids ownership))
   (DependencyIndex.include (IndexedRegistry.key work) task task assignments).
Definition rebuild_task_ownership := fold_right assign_task_owner no_task_owners.
Definition task_owners_index : list (N * N) -> task_ownership :=
 Json.reuse_projection rebuild_task_ownership
   (fun before current ownership => match current with
    | assignment::rest =>
      if Json.shared_value before rest then assign_task_owner assignment ownership
      else rebuild_task_ownership current
    | [] => no_task_owners end).
Definition explicit_owner id value :=
 IndexedRegistry.Slots.find (IndexedRegistry.key id)
   (task_work_ids (task_owners_index (feature_task_owners value))).
Definition explicit_tasks_for_work work value :=
 DependencyIndex.members (IndexedRegistry.key work)
   (explicitly_owned_tasks (task_owners_index (feature_task_owners value))).
Fixpoint lineage_owner lineage (owners : IndexedRegistry.Slots.t N) :=
 match lineage with
 | []=>None
 | member::rest=>
   match IndexedRegistry.Slots.find (IndexedRegistry.key member) owners with
   | Some owner=>Some owner
   | None=>lineage_owner rest owners
   end
 end.
Definition owner_id id lineage value :=
 lineage_owner (id::lineage) (task_work_ids (task_owners_index (feature_task_owners value))).
