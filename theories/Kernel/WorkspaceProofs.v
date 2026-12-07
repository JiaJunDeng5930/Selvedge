From Stdlib Require Import String List Bool NArith Lia Sorting.Permutation Sorting.Sorted Sorting.SetoidList.
From Selvedge.Foundation Require Import Json.
From Selvedge.Foundation Require DependencyIndex IndexedRegistry IndexedRegistryProofs Registry RegistryProofs.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
From Selvedge.Kernel Require Import Numbers Domain State Codec Workspace CommandExecution Queries LifecycleProofs Observation.
From Selvedge.Kernel Require ProjectRegistry TaskRegistry WorkspaceUses.
From Selvedge.Features Require Import WorkspaceBinding.
From Selvedge.Interaction.Experience Require Publication.
Import ListNotations.
Open Scope string_scope.

(* Projects are birth defaults. Updating their registry never rewrites the
   execution settings or history of tasks already created from those defaults. *)
Theorem creating_a_project_preserves_all_existing_tasks : forall name workspace guidance worktree resource value,
 world_tasks (decision_world
  (CommandExecution.create_project name workspace guidance worktree resource value)) = world_tasks value.
Proof.
 intros name workspace guidance worktree resource value; unfold CommandExecution.create_project.
 destruct (workspace_of_values workspace) as [space|]; [|reflexivity].
 destruct (match resource with Some source => Some (binding_of_values source)
  | None => WorkspaceBinding.select_resource space value end); [|reflexivity].
 destruct (requested_guidance guidance); [|reflexivity].
 repeat match goal with
 | |- context [if ?condition then _ else _] => destruct condition
 end; reflexivity.
Qed.

Theorem updating_a_project_preserves_all_existing_tasks : forall id name workspace guidance worktree resource value,
 world_tasks (decision_world
  (CommandExecution.update_project id name workspace guidance worktree resource value)) = world_tasks value.
Proof.
 intros id name workspace guidance worktree resource value; unfold CommandExecution.update_project.
 destruct (find_project id value) as [previous|]; [|reflexivity].
 destruct (project_deleted previous); [reflexivity|].
 destruct (match workspace with
  | Some source => workspace_of_values source | None => Some (project_workspace previous) end)
  as [space|]; [|reflexivity].
 destruct (match resource, workspace with
  | Some source,_ => Some (binding_of_values source)
  | None,Some _ => WorkspaceBinding.select_resource space value
  | None,None => Some (project_resource previous) end) as [owner|]; [|reflexivity].
 destruct (match guidance with Some fields => Guidance.of_values fields
   | None => Some (inherited_guidance space (Domain.project_guidance previous)) end); [|reflexivity].
 repeat match goal with
 | |- context [if ?condition then _ else _] => destruct condition
 end; reflexivity.
Qed.

Theorem an_accepted_project_update_uses_the_requested_worktree_preference :
 forall id name workspace guidance requested resource value previous,
 find_project id value = Some previous ->
 bool_default "ok" (decision_reply
  (CommandExecution.update_project id name workspace guidance requested resource value)) false = true ->
 exists updated,
  find_project id (decision_world
   (CommandExecution.update_project id name workspace guidance requested resource value)) = Some updated /\
  project_worktree updated =
   match requested with Some selected => selected | None => project_worktree previous end.
Proof.
 intros id name workspace guidance requested resource value previous Found Accepted.
 unfold CommandExecution.update_project in Accepted |- *; rewrite Found in Accepted |- *.
 destruct (project_deleted previous); [discriminate|].
 destruct (match workspace with
  | Some source => workspace_of_values source | None => Some (project_workspace previous) end)
  as [space|]; [|discriminate].
 destruct (match resource, workspace with
  | Some source,_ => Some (binding_of_values source)
  | None,Some _ => WorkspaceBinding.select_resource space value
  | None,None => Some (project_resource previous) end) as [owner|]; [|discriminate].
 destruct (match guidance with Some fields => Guidance.of_values fields
   | None => Some (inherited_guidance space (Domain.project_guidance previous)) end); [|discriminate].
 match type of Accepted with context [if ?allowed then _ else _] =>
   destruct allowed; [|discriminate] end.
 eexists; split.
 - eapply find_project_after_put; exact Found.
 - reflexivity.
Qed.

Theorem changing_project_archival_preserves_all_existing_tasks : forall id archived value,
 world_tasks (decision_world (CommandExecution.set_project_archived id archived value)) = world_tasks value.
Proof.
 intros; unfold CommandExecution.set_project_archived.
 destruct (find_project id value) as [project|]; [|reflexivity].
 destruct (project_deleted project); [reflexivity|].
 destruct (Bool.eqb archived (project_archived project)); reflexivity.
Qed.

Theorem deleting_a_project_preserves_all_existing_tasks : forall id value,
 world_tasks (decision_world (CommandExecution.delete_project id value)) = world_tasks value.
Proof.
 intros; unfold CommandExecution.delete_project.
 destruct (find_project id value) as [previous|]; [|reflexivity].
 destruct (project_deleted previous); [reflexivity|].
 destruct (project_deletion_reference id value) as [[]|]; reflexivity.
Qed.

Theorem a_deleted_project_is_unavailable_to_the_public_query : forall id value,
 bool_default "ok" (decision_reply (CommandExecution.delete_project id value)) false = true ->
 exists code reason,
 Queries.read_project id (decision_world (CommandExecution.delete_project id value)) =
 State.failure code reason.
Proof.
 intros id value Accepted; unfold CommandExecution.delete_project in Accepted |- *.
 destruct (find_project id value) as [previous|] eqn:Found; [|discriminate].
 destruct (project_deleted previous); [discriminate|].
 destruct (project_deletion_reference id value) as [[]|]; [discriminate..|].
 unfold Queries.read_project.
 cbn [accept decision_world]. rewrite (find_project_after_put id value previous _ Found).
 do 2 eexists; reflexivity.
Qed.

(* An edit with the newest display position appears first in the project list. *)
Theorem newest_project_is_presented_first table newest :
 let candidates := map (fun '(address, value) => (N.pred (N.pos address), value))
   (IndexedRegistry.Slots.elements (ProjectRegistry.live_rows (ProjectRegistry.rows table))) in
 In newest candidates ->
 (forall item, In item candidates -> item = newest \/
   (project_order (snd item) < project_order (snd newest))%N) ->
 exists rest, ProjectRegistry.ordered table = newest :: rest.
Proof.
 cbn zeta. set (entries := map _ _). intros Present Newest.
 unfold ProjectRegistry.ordered, ProjectRegistry.arrange_live_rows, reuse_observation.
 change (exists rest, ProjectRegistry.Ordered.sort entries = newest :: rest).
 pose proof (ProjectRegistry.Ordered.Permuted_sort entries) as Preserved.
 assert (Transitive : forall left middle right,
   ProjectRegistry.DisplayOrder.leb left middle = true ->
   ProjectRegistry.DisplayOrder.leb middle right = true ->
   ProjectRegistry.DisplayOrder.leb left right = true).
 { intros left middle right. rewrite !ProjectRegistry.DisplayOrder.leb_spec. lia. }
 pose proof (ProjectRegistry.Ordered.StronglySorted_sort entries Transitive) as Ordered.
 apply (Permutation_in newest Preserved) in Present.
 destruct (ProjectRegistry.Ordered.sort entries) as [|head tail]; [contradiction|].
 destruct (Newest head (Permutation_in head (Permutation_sym Preserved) (or_introl eq_refl))) as [->|Earlier].
 - now exists tail.
 - destruct Present as [Same|Present]; [now rewrite Same in Earlier; lia|].
   inversion Ordered as [|? ? _ All]; subst.
   apply Forall_forall with (x:=newest) in All; [|exact Present].
   apply ProjectRegistry.DisplayOrder.leb_spec in All. lia.
Qed.

Theorem query_and_snapshot_use_the_same_project_order : forall value,
 Queries.projects_json value = Publication.projects_json value.
Proof. reflexivity. Qed.

Theorem moving_a_project_discards_unselected_guidance : forall id value project raw workspace owner,
 find_project id value = Some project ->
 project_deleted project = false -> workspace_of_values raw = Some workspace ->
 WorkspaceBinding.select_resource workspace value = Some owner ->
 WorkspaceBinding.resource_ready workspace owner value = true ->
 guidance_member workspace (Domain.project_guidance project) = false ->
 let result := decision_reply (CommandExecution.update_project id None (Some raw) None None None value) in
 bool_default "ok" result false = true /\
 field "guidance" (value_or_null "result" result) = Some JNull.
Proof.
 intros id value project raw workspace owner Found Live Parsed Selected Ready Unselected; cbn zeta.
 unfold CommandExecution.update_project; rewrite Found, Live, Parsed, Selected.
 unfold inherited_guidance; rewrite Unselected.
 rewrite Ready; split; reflexivity.
Qed.

Local Definition belongs_to project current :=
 match settings_project (task_current_settings current) with
 | Some owner => N.eqb owner project | None => false end.

Local Lemma project_address_matches project current :
 existsb (Pos.eqb (WorkspaceUses.project_key project)) (WorkspaceUses.task_addresses current) =
 belongs_to project current.
Proof.
 apply eq_true_iff_eq. rewrite existsb_exists.
 assert (Other : ~ In (WorkspaceUses.project_key project)
   ((if task_archived current then [] else WorkspaceUses.addresses
       (settings_workspace (contract_settings (task_contract current)))
       (settings_resource (contract_settings (task_contract current)))) ++
     map WorkspaceUses.ancestor_key (task_lineage current))%list).
 { intros Present; apply in_app_or in Present as [Workspace|Lineage].
   - destruct (task_archived current); [contradiction|].
     unfold WorkspaceUses.addresses, WorkspaceUses.directory_addresses, reuse_observation in Workspace.
     destruct (settings_resource (contract_settings (task_contract current))); cbn [In] in Workspace.
     + destruct Workspace as [Resource|Directory]; [discriminate|].
       apply in_map_iff in Directory as [path [Different _]]; discriminate.
     + apply in_map_iff in Workspace as [path [Different _]]; discriminate.
   - apply in_map_iff in Lineage as [ancestor [Different _]]; discriminate. }
 unfold WorkspaceUses.task_addresses, belongs_to.
 destruct (settings_project (task_current_settings current)) as [owner|]; cbn [In].
 - rewrite N.eqb_eq. split.
   + intros [address [[Same|Present] Match]]; apply Pos.eqb_eq in Match; rewrite <- Match in *.
     * unfold WorkspaceUses.project_key in Same. injection Same as Same.
       now apply IndexedRegistry.key_injective in Same.
     * contradiction.
   + intros ->. exists (WorkspaceUses.project_key project). split; [now left|apply Pos.eqb_refl].
 - split; [intros [address [Present Match]]; apply Pos.eqb_eq in Match; subst address; contradiction|discriminate].
Qed.

Local Lemma lookup_project_conversation value project id :
 DependencyIndex.lookup (WorkspaceUses.project_key project) id
   (TaskRegistry.workspace_uses (world_task_registry value)) =
 match IndexedRegistry.lookup id (task_rows value) with
 | Some current => if belongs_to project current then Some id else None
 | None => None end.
Proof.
 unfold task_rows. rewrite (TaskRegistry.workspace_uses_agree (world_task_registry value)).
 destruct (IndexedRegistry.lookup id (TaskRegistry.rows (world_task_registry value)));
  [now rewrite project_address_matches|reflexivity].
Qed.

Module ProjectSlots := IndexedRegistry.Slots.

Local Lemma project_scope_entry value project scope address id :
 ProjectSlots.find (WorkspaceUses.project_key project) (TaskRegistry.workspace_uses (world_task_registry value)) = Some scope ->
 In (address, id) (ProjectSlots.elements scope) ->
 address = IndexedRegistry.key id /\
 exists current, IndexedRegistry.lookup id (task_rows value) = Some current /\ belongs_to project current = true.
Proof.
 intros Scope Present.
 set (position := N.pred (N.pos address)).
 assert (Address : IndexedRegistry.key position = address).
 { assert (Encoded : N.pos (IndexedRegistry.key position) = N.pos address).
   { unfold position, IndexedRegistry.key. rewrite N.succ_pos_spec, N.succ_pred; [reflexivity|discriminate]. }
   now injection Encoded. }
 pose proof (lookup_project_conversation value project position) as Found.
 unfold DependencyIndex.lookup in Found. rewrite Scope, Address, (ProjectSlots.elements_complete _ _ _ Present) in Found.
 destruct (IndexedRegistry.lookup position (task_rows value)) as [current|] eqn:Current; [|discriminate].
 destruct (belongs_to project current) eqn:Selected; [|discriminate].
 inversion Found; subst id; eauto.
Qed.

Local Lemma project_conversations_are_distinct value project : NoDup (project_conversations project value).
Proof.
 unfold project_conversations, WorkspaceUses.project_tasks, DependencyIndex.members, DependencyIndex.values.
 destruct (ProjectSlots.find _ _) as [scope|] eqn:Scope; [|constructor].
 pose proof (ProjectSlots.elements_3w scope) as Distinct.
 assert (Entries : forall address id, In (address,id) (ProjectSlots.elements scope) -> address = IndexedRegistry.key id).
 { intros address id Present. exact (proj1 (project_scope_entry value project scope address id Scope Present)). }
 clear Scope. induction Distinct as [|[address id] rest Absent Distinct IH]; cbn; constructor.
 - intros [item [Same Present]]%in_map_iff. destruct item as [other current]; cbn in Same; subst current.
   apply Absent. apply InA_alt. exists (other,id); split; [|exact Present].
   change (address = other). rewrite (Entries address id), (Entries other id); simpl; auto.
 - apply IH. intros address' id' Present. apply Entries. now right.
Qed.

Local Lemma project_conversation_membership value project id :
 In id (project_conversations project value) <->
 exists current, IndexedRegistry.lookup id (task_rows value) = Some current /\ belongs_to project current = true.
Proof.
 split.
 - unfold project_conversations, WorkspaceUses.project_tasks, DependencyIndex.members, DependencyIndex.values.
   destruct (ProjectSlots.find _ _) as [scope|] eqn:Scope; [|contradiction].
   intros [[address current] [Same Present]]%in_map_iff. cbn in Same; subst current.
   exact (proj2 (project_scope_entry value project scope address id Scope Present)).
 - intros [current [Found Selected]]. unfold project_conversations, WorkspaceUses.project_tasks.
   apply DependencyIndex.lookup_in_members with (source:=id).
   now rewrite lookup_project_conversation, Found, Selected.
Qed.

Local Definition selected_positions select start (tasks : list task) :=
 map fst (filter (fun entry => select (snd entry)) (Registry.indexed pair start tasks)).

Local Lemma selected_positions_membership select values start id :
 In id (selected_positions select start values) <->
 exists offset current, Registry.registry_at offset values = Some current /\
   select current = true /\ id = (start + offset)%N.
Proof.
 unfold selected_positions. rewrite in_map_iff. split.
 - intros [[identity current] [Same [Present Selected]%filter_In]]. cbn in *. subst identity.
   apply RegistryProofs.indexed_members_have_actual_positions in Present as [offset [item [Found Entry]]].
   injection Entry as Identity Current. subst item. exists offset,current. now repeat split.
 - intros [offset [current [Found [Selected ->]]]]. exists ((start + offset)%N,current); split; [reflexivity|].
   apply filter_In. split; [|exact Selected].
   eapply RegistryProofs.registry_lookup_is_member.
   now apply RegistryProofs.registry_lookup_at_numbered_map.
Qed.

Local Lemma selected_positions_are_distinct select values start : NoDup (selected_positions select start values).
Proof.
 revert start. induction values as [|current values IH]; intros start; [constructor|].
 unfold selected_positions at 1. cbn [Registry.indexed filter snd]. destruct (select current); [|apply IH].
 cbn [map fst]. constructor; [|apply IH].
 intro Present. apply selected_positions_membership in Present as [offset [item [Found [Selected Same]]]]. lia.
Qed.

Local Lemma selected_positions_count select values start :
 List.length (selected_positions select start values) = List.length (filter select values).
Proof.
 revert start. induction values as [|current values IH]; intro start; [reflexivity|].
 unfold selected_positions at 1. cbn [Registry.indexed filter snd].
 destruct (select current); cbn [map length];
  fold (selected_positions select (N.succ start) values); now rewrite IH.
Qed.

Theorem project_query_reports_current_bindings : forall value id project,
 In (id, project) (ProjectRegistry.ordered (world_project_registry value)) ->
 exists summary, In summary (Queries.projects_json value) /\
 field "task_count" summary = Some (number (N.of_nat (List.length (filter (belongs_to id) (world_tasks value))))) /\
 field "root_count" summary = Some (number (N.of_nat
  (List.length (workspace_roots (project_workspace project))))) /\
 field "primary_root" summary = Some (optional_string (workspace_primary (project_workspace project))).
Proof.
 intros value id project Present.
 exists (Publication.project_summary_json value id project); split.
 - unfold Queries.projects_json, Publication.projects_json.
   apply in_map_iff; exists (id,project); split; [reflexivity|exact Present].
 - split; [|split; reflexivity].
   assert (Selected : Permutation (project_conversations id value) (selected_positions (belongs_to id) 0 (world_tasks value))).
   { apply NoDup_Permutation; [apply project_conversations_are_distinct|apply selected_positions_are_distinct|].
     intros task. rewrite project_conversation_membership, selected_positions_membership. split.
     - intros [current [Found Within]]. exists task,current. rewrite N.add_0_l.
       unfold world_tasks. rewrite IndexedRegistryProofs.contents_lookup. auto.
     - intros [offset [current [Found [Within At]]]]. rewrite N.add_0_l in At; subst offset.
       exists current. unfold world_tasks in Found. now rewrite IndexedRegistryProofs.contents_lookup in Found. }
   unfold Publication.project_summary_json. rewrite (Permutation_length Selected), selected_positions_count; reflexivity.
Qed.

Theorem reviewer_delegation_ignores_display_metadata : forall child parent other_child other_parent,
 profile_key child = profile_key other_child -> profile_key parent = profile_key other_parent ->
 profile_provider child = profile_provider other_child -> profile_provider parent = profile_provider other_parent ->
 profile_model child = profile_model other_child -> profile_model parent = profile_model other_parent ->
 profile_reasoning child = profile_reasoning other_child -> profile_reasoning parent = profile_reasoning other_parent ->
 profile_reasoning_options child = profile_reasoning_options other_child ->
 profile_reasoning_options parent = profile_reasoning_options other_parent ->
 Workspace.approval_bound (ReviewWith child) (ReviewWith parent) =
 Workspace.approval_bound (ReviewWith other_child) (ReviewWith other_parent).
Proof. intros; unfold Workspace.approval_bound, Workspace.same_reviewer_profile; congruence. Qed.
Theorem a_project_change_requiring_git_rejects_unverified_selection id evidence before candidate current :
 find_project id (decision_world candidate) = Some current ->
 bool_default "ok" (decision_reply candidate) false = true ->
 CommandExecution.project_git_required (find_project id before) current = true ->
 CommandExecution.project_git_matches evidence current = false ->
 decision_world (CommandExecution.check_project_git id evidence before candidate) = before /\
 bool_default "ok" (decision_reply (CommandExecution.check_project_git id evidence before candidate)) false = false.
Proof.
 intros Found Accepted Required Unverified.
 unfold CommandExecution.check_project_git. now rewrite Found, Accepted, Required, Unverified.
Qed.
