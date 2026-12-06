From Stdlib Require Import String List Bool NArith.
From Selvedge.Programming Require CommandResult DecisionComposition.
From Selvedge.Foundation Require Import Json.
From Selvedge.Foundation Require IndexedRegistry.
From Selvedge.Kernel Require Import Numbers Domain State Inputs.
From Selvedge.Kernel Require Import TaskScope TaskRegistry.
From Selvedge.Kernel Require Import DeferredCommit.
From Selvedge.Features Require Import TitleRuntime.
Import ListNotations.
Module Reference := TaskScope.

Definition plan := FeatureRequestAdmission.resolved_title.
Definition reference := @FeatureRequestAdmission.title_reference.
Arguments reference {before}.
Definition title_profiles_available before :=
 let profiles := environment_profiles (world_environment before) in
 match Selvedge.Features.Domain.title_agent_profile
   (Selvedge.Features.Domain.feature_title_settings (world_features before)) with
 | Some key => match FeatureRequestAdmission.explicit_title_profile key profiles with
   | Some _ => true | None => false end
 | None => existsb FeatureRequestAdmission.capable_profile profiles end.
Module Slots := IndexedRegistry.Slots.
Arguments Slots.Leaf {A}.
Arguments Slots.Node {A} _ _ _.

(** Each trie node remembers the least eligible relative key. The low bit
    distinguishes its children, so ascending Task IDs need numeric order. *)
Inductive title_selection := NoTitle | TitleChoice (first : positive) (even odd : title_selection).
Definition first_choice value := match value with NoTitle => None | TitleChoice first _ _ => Some first end.
Definition first_child even odd :=
 match first_choice even, first_choice odd with
 | Some even, Some odd => Some (if Pos.leb (xO even) (xI odd) then xO even else xI odd)
 | Some even, None => Some (xO even)
 | None, Some odd => Some (xI odd)
 | None, None => None end.
Definition title_node (allowed : task -> bool) value even odd :=
 let first := match value with
   | Some task => if allowed task then Some xH else first_child even odd
   | None => first_child even odd end in
 match first with Some key => TitleChoice key even odd | None => NoTitle end.

Fixpoint refresh_titles allowed (before : Slots.t task) cached (current : Slots.t task) {struct current} :=
 if shared_value before current then cached else
 match current with
 | Slots.Leaf => NoTitle
 | Slots.Node even value odd =>
   let '(previous_even, previous_odd) := match before with
     | Slots.Leaf => (Slots.Leaf, Slots.Leaf) | Slots.Node even _ odd => (even, odd) end in
   let '(cached_even, cached_odd) := match cached with
     | NoTitle => (NoTitle, NoTitle) | TitleChoice _ even odd => (even, odd) end in
   title_node allowed value
    (refresh_titles allowed previous_even cached_even even)
    (refresh_titles allowed previous_odd cached_odd odd)
 end.
Definition can_title agent profiles task :=
 match FeatureRequestAdmission.title_profile_for (task_current_profile task) agent profiles with
 | Some _ => true | None => false end.
Definition title_selection_for : option string * list profile * Slots.t task -> title_selection :=
 let observe '(agent, profiles, tasks) := refresh_titles (can_title agent profiles) Slots.Leaf NoTitle tasks in
 reuse_projection observe (fun '(agent, profiles, previous) source cached =>
   let '(next_agent, next_profiles, current) := source in
   if shared_value agent next_agent && shared_value profiles next_profiles
   then refresh_titles (can_title next_agent next_profiles) previous cached current
   else observe source).
Definition resolve_waiting before requests :=
 let agent := Selvedge.Features.Domain.title_agent_profile
   (Selvedge.Features.Domain.feature_title_settings (world_features before)) in
 let selection := title_selection_for (agent, environment_profiles (world_environment before), requests) in
 match first_choice selection with
 | Some key => FeatureRequestAdmission.resolve_title (N.pred (N.pos key)) before
 | None => None end.
Definition resolve (before : world) :=
 resolve_waiting before (if title_profiles_available before
   then TaskRegistry.title_requests (world_task_registry before) else Slots.Leaf).
Definition input (decoded : option Inputs.input) (before : world) :=
 match decoded with Some Continue => resolve before | _ => None end.
Definition candidate {before : world} (request : plan before) :=
 DeferredCommit.continue_result before (CommandResult.Accepted (TitleRuntime.issue request)).
Definition enqueue_title : DecisionComposition.transformation := fun _ value effects =>
 (value,match resolve value with Some _ => effects ++ [ContinueScheduling] | None => effects end).
