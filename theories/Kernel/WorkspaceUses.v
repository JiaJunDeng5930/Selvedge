From Stdlib Require Import String Ascii List NArith Bool.
From Selvedge.Foundation Require DependencyIndex DependencyIndexBatch IndexedRegistry IndexedRegistryProofs KeyedScope.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Domain.
Import ListNotations.
Open Scope string_scope.

Definition t := DependencyIndex.t N.
Definition empty : t := IndexedRegistry.Slots.empty _.
Definition resource_key owner := xO (IndexedRegistry.key owner).
Definition project_key project := xI (xI (xO (IndexedRegistry.key project))).
Definition ancestor_key ancestor := xI (xI (xI (IndexedRegistry.key ancestor))).
Definition directory_key machine root :=
 xI (xO (DependencyIndex.text_address ((match machine with None => "0" | Some name => "1" ++ name end) ++
   String (ascii_of_nat 0) root))).
Fixpoint enclosing_directories (prefix path : string) :=
 match path with
 | EmptyString => [prefix]
 | String character rest =>
   let next := enclosing_directories (prefix ++ String character EmptyString) rest in
   if Ascii.eqb character "/"%char
   then prefix :: next
   else next
 end.
Definition directory_addresses := reuse_observation (fun space : workspace =>
 map (directory_key (workspace_environment space))
  (flat_map (enclosing_directories EmptyString) (workspace_roots space))).
Definition addresses (space : workspace) resource :=
 let directories := directory_addresses space in
 match resource with None => directories | Some owner => resource_key owner :: directories end.
Definition update := KeyedScope.reselect.

Definition resource_users owner (current : t) := DependencyIndex.members (resource_key owner) current.
Definition directory_users machine root (current : t) := DependencyIndex.members (directory_key machine root) current.
Definition project_tasks project (current : t) := DependencyIndex.members (project_key project) current.
Definition ancestor_tasks ancestor (current : t) := DependencyIndex.members (ancestor_key ancestor) current.
Definition task_addresses (current : task) :=
 let resource_uses := if task_archived current then [] else
   let settings := contract_settings (task_contract current) in
   addresses (settings_workspace settings) (settings_resource settings) in
 let dependencies := (resource_uses ++ map ancestor_key (task_lineage current))%list in
 match settings_project (task_current_settings current) with
 | Some project => project_key project :: dependencies | None => dependencies end.
Definition same_project (left right : task) :=
 match settings_project (task_current_settings left), settings_project (task_current_settings right) with
 | Some l, Some r => N.eqb l r | None, None => true | _, _ => false end.
Definition replace_task id previous current uses :=
 match previous with
 | Some old =>
   if same_project old current && Bool.eqb (task_archived old) (task_archived current) &&
      shared_value (task_lineage old) (task_lineage current) && shared_value (task_contract old) (task_contract current)
   then uses
   else update true id (task_addresses current) (update false id (task_addresses old) uses)
 | None => update true id (task_addresses current) uses
 end.

Definition lookup_after_update := KeyedScope.lookup_reselect.

Local Lemma append_empty value : value ++ "" = value.
Proof. induction value; cbn; [reflexivity|now rewrite IHvalue]. Qed.
Local Lemma append_assoc first second third : (first ++ second) ++ third = first ++ (second ++ third).
Proof. induction first; cbn; [reflexivity|now rewrite IHfirst]. Qed.
Local Lemma containing_directory_exact path prefix :
 In (prefix ++ path) (enclosing_directories prefix path).
Proof.
 revert prefix. induction path as [|character rest IH]; intro prefix.
 - rewrite append_empty. now left.
 - cbn [enclosing_directories].
   specialize (IH (prefix ++ String character EmptyString)).
   rewrite append_assoc in IH.
   change (In (prefix ++ String character rest) (enclosing_directories (prefix ++ String character "") rest)) in IH.
   destruct (Ascii.eqb character "/"%char); cbn [In]; auto.
Qed.
Local Lemma containing_directory_at_separator root tail prefix :
 In (prefix ++ root) (enclosing_directories prefix ((root ++ "/") ++ tail)).
Proof.
 revert prefix. induction root as [|character rest IH]; intro prefix.
 - rewrite append_empty. now left.
 - cbn [String.append enclosing_directories].
   specialize (IH (prefix ++ String character EmptyString)).
   rewrite append_assoc in IH.
   change (In (prefix ++ String character rest)
     (enclosing_directories (prefix ++ String character "") ((rest ++ "/") ++ tail))) in IH.
   destruct (Ascii.eqb character "/"%char); cbn [In]; auto.
Qed.
Local Lemma prefix_has_suffix candidate path :
 String.prefix candidate path = true -> exists rest, path = candidate ++ rest.
Proof.
 revert path. induction candidate as [|head rest IH]; intros path Prefix; [now exists path|].
 destruct path as [|next tail]; [discriminate|].
 cbn [String.prefix] in Prefix. destruct (Ascii.ascii_dec head next) as [->|]; [|discriminate].
 destruct (IH tail Prefix) as [suffix ->]. now exists suffix.
Qed.
Lemma directory_address_selected space resource root :
 existsb (fun path => String.eqb root path || String.prefix (root ++ "/") path) (workspace_roots space) = true ->
 In (directory_key (workspace_environment space) root) (addresses space resource).
Proof.
 intro Found. unfold addresses, directory_addresses, reuse_observation.
 assert (Present : In (directory_key (workspace_environment space) root)
     (map (directory_key (workspace_environment space)) (flat_map (enclosing_directories EmptyString) (workspace_roots space)))).
 { apply existsb_exists in Found. destruct Found as [path [Root Within]].
   apply in_map. apply in_flat_map. exists path. split; [exact Root|].
   apply Bool.orb_true_iff in Within as [Same|Prefix].
   - apply String.eqb_eq in Same. subst path. exact (containing_directory_exact root "").
   - destruct (prefix_has_suffix _ _ Prefix) as [suffix ->].
     exact (containing_directory_at_separator root suffix ""). }
 destruct resource; cbn [In]; auto.
Qed.

Definition agrees rows (uses : t) :=
 forall key id, DependencyIndex.lookup key id uses =
 match IndexedRegistry.lookup id rows with
 | Some task => if existsb (Pos.eqb key) (task_addresses task) then Some id else None
 | None => None
 end.
Lemma empty_agrees : agrees IndexedRegistry.empty empty.
Proof.
 intros key id. unfold DependencyIndex.lookup, IndexedRegistry.lookup, empty.
 cbn [IndexedRegistry.empty IndexedRegistry.entries].
 now rewrite !IndexedRegistry.Slots.gempty.
Qed.
Theorem a_task_with_an_ancestor_is_selected rows uses id task ancestor :
 agrees rows uses ->
 IndexedRegistry.lookup id rows = Some task ->
 In ancestor (task_lineage task) ->
 In id (ancestor_tasks ancestor uses).
Proof.
 intros Agrees Found Ancestor. unfold ancestor_tasks.
 apply DependencyIndex.lookup_in_members with (source:=id).
 rewrite Agrees, Found.
 assert (Present : existsb (Pos.eqb (ancestor_key ancestor)) (task_addresses task) = true).
 { apply existsb_exists. exists (ancestor_key ancestor). split; [|apply Pos.eqb_refl].
   unfold task_addresses.
   destruct (settings_project (task_current_settings task)); [right|];
   apply in_or_app; right; now apply in_map. }
 now rewrite Present.
Qed.
Lemma append_agrees rows uses task : agrees rows uses ->
 agrees (IndexedRegistry.append task rows)
   (update true (IndexedRegistry.next rows) (task_addresses task) uses).
Proof.
 intros Consistent key id. rewrite lookup_after_update.
 destruct (N.eqb_spec id (IndexedRegistry.next rows)) as [->|Different].
 - rewrite IndexedRegistryProofs.lookup_append_new, Consistent.
   destruct (existsb (Pos.eqb key) (task_addresses task)); [reflexivity|].
   destruct (IndexedRegistry.lookup (IndexedRegistry.next rows) rows) as [previous|] eqn:Found; [|reflexivity].
   exfalso. apply (N.lt_irrefl (IndexedRegistry.next rows)).
   apply (IndexedRegistry.filled rows (IndexedRegistry.next rows)). now exists previous.
 - rewrite IndexedRegistryProofs.lookup_append_before by congruence.
   now rewrite Bool.andb_false_r, Consistent.
Qed.
Lemma replace_agrees rows uses id task : agrees rows uses ->
 (id < IndexedRegistry.next rows)%N ->
 agrees (IndexedRegistry.put id task rows)
   (replace_task id (IndexedRegistry.lookup id rows) task uses).
Proof.
 intros Consistent Present key reader.
 unfold replace_task. destruct (IndexedRegistry.lookup id rows) as [old|] eqn:Found.
 - unfold shared_value. repeat rewrite Bool.andb_false_r.
   repeat rewrite lookup_after_update.
   destruct (N.eqb_spec reader id) as [->|Different].
   + rewrite IndexedRegistryProofs.lookup_put_present by exact Present.
     rewrite !Bool.andb_true_r, Consistent, Found.
     destruct (existsb (Pos.eqb key) (task_addresses task)),
       (existsb (Pos.eqb key) (task_addresses old)); reflexivity.
   + rewrite IndexedRegistryProofs.lookup_put_other by congruence.
     now rewrite !Bool.andb_false_r, Consistent.
 - exfalso. apply (IndexedRegistry.filled rows id) in Present.
   destruct Present as [value Existing]. unfold IndexedRegistry.lookup in Found. congruence.
Qed.

Definition restore_uses rows : t :=
 DependencyIndexBatch.build_index (map (fun '(address,task) => (N.pred (N.pos address), task_addresses task))
   (IndexedRegistry.Slots.elements (IndexedRegistry.entries rows))).

Local Lemma address_of_identity address : IndexedRegistry.key (N.pred (N.pos address)) = address.
Proof.
 unfold IndexedRegistry.key.
 assert (Encoded : N.pos (N.succ_pos (N.pred (N.pos address))) = N.pos address).
 { rewrite N.succ_pos_spec, N.succ_pred; [reflexivity|discriminate]. }
 now injection Encoded.
Qed.

Theorem restored_uses_agree rows : agrees rows (restore_uses rows).
Proof.
 intros key id. unfold restore_uses. rewrite DependencyIndexBatch.build_index_lookup.
 set (records := map (fun '(address,task) => (N.pred (N.pos address), task_addresses task))
   (IndexedRegistry.Slots.elements (IndexedRegistry.entries rows))).
 set (matches := fun '(owner,addresses) => (N.eqb owner id && existsb (Pos.eqb key) addresses)%bool).
 assert (Scope : existsb matches records = true <->
   exists current, IndexedRegistry.lookup id rows = Some current /\
   existsb (Pos.eqb key) (task_addresses current) = true).
 { rewrite existsb_exists. split.
   - intros [[owner addresses] [Member Within]].
     apply in_map_iff in Member as [[address task] [Row InRows]].
     cbn in Row. inversion Row; subst owner addresses.
     unfold matches in Within. apply andb_true_iff in Within as [Identity Selected].
     apply N.eqb_eq in Identity. subst id.
     exists task. split; [|exact Selected].
     change (IndexedRegistry.Slots.find (IndexedRegistry.key (N.pred (N.pos address))) (IndexedRegistry.entries rows) = Some task).
     rewrite address_of_identity. now apply IndexedRegistry.Slots.elements_complete.
   - intros [current [Found Selected]].
     exists (id,task_addresses current). split.
     + unfold records. apply in_map_iff. exists (IndexedRegistry.key id,current). split.
       * change ((N.pred (N.pos (IndexedRegistry.key id)), task_addresses current) =
          (id, task_addresses current)).
         unfold IndexedRegistry.key. now rewrite N.succ_pos_spec, N.pred_succ.
       * now apply IndexedRegistry.Slots.elements_correct.
     + unfold matches. now rewrite N.eqb_refl. }
 destruct (IndexedRegistry.lookup id rows) as [task|] eqn:Found;
 destruct (existsb matches records) eqn:Matches; try reflexivity.
 - destruct (proj1 Scope eq_refl) as [current [Same Selected]]. inversion Same; subst current. now rewrite Selected.
 - destruct (existsb (Pos.eqb key) (task_addresses task)) eqn:Addresses; [|reflexivity].
   exfalso. assert (Impossible : false = true) by (apply Scope; eauto). discriminate.
 - destruct (proj1 Scope eq_refl) as [current [Impossible _]]. discriminate.
Qed.
