From Stdlib Require Import String.
From Selvedge.Adapters Require Import Common.
From Selvedge.Adapters Require Workspaces.
From Selvedge.Host Require Import Resources LocalResources CloudResources WorkspaceRecovery.
Open Scope string_scope.
Definition encode_local (plan : LocalResources.plan) :=
 (LocalResources.next_state plan,LocalResources.encode_plan plan).
Definition local_initial source := encode_local (LocalResources.begin source).
Definition local_step operation state source :=
 if String.eqb operation "receipt" then
  (state,success (Workspaces.worktree_receipt_json (LocalResources.state_json state)))
 else if String.eqb operation "step" then
  match LocalResources.decode_observation source with
  | Some observation => let '(next,display) := encode_local (LocalResources.step state observation) in (next,success display)
  | None => (state,type_error "Invalid local resource controller observation")
  end
 else (state,type_error "Unknown local resource control operation").
Definition cloud_initial source :=
 let receipt := get source "receipt" in
 let result := if boolean_field source "recover" then CloudResources.recover receipt else CloudResources.start receipt in
 (fst result,CloudResources.encode_result result).
Definition cloud_step operation state source :=
 if String.eqb operation "receipt" then (state,success (CloudResources.durable_state state))
 else if String.eqb operation "step" then
  match CloudResources.decode_observation source with
  | Some observation => let result := CloudResources.step state observation in
    (fst result,success (CloudResources.encode_result result))
  | None => (state,type_error "Invalid cloud resource controller observation")
  end
 else (state,type_error "Unknown cloud resource control operation").
Definition call (operation : string) (source : json) : json :=
  if String.eqb operation "control.resource.recovery" then success (WorkspaceRecovery.plan (get source "entry") (get source "receipt"))
  else if String.eqb operation "control.resource.ssh" then
    match CloudResources.ssh_call source with Some plan=>success plan | None=>type_error "Invalid cloud SSH readiness observation" end
  else if String.eqb operation "control.resource.git_admit" then
    if LocalResources.git_admitted source then success JNull else type_error "Managed worktree canonical root or Git registration does not match"
  else if String.eqb operation "control.resource.classify" then success (LocalResources.local_classification source)
  else if String.eqb operation "control.resource.request" then success (Resources.provider_request source)
  else if String.eqb operation "control.resource.provider" then success (Resources.provider source)
  else type_error "Unknown resource control operation".
