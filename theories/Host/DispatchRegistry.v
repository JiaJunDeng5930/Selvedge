From Stdlib Require Import List NArith.
From Selvedge.Foundation Require DependencyIndex IndexedRegistry KeyedScope ScopedRegistry.
From Selvedge.Host Require Import Dispatch.
Import ListNotations.

Definition task_address owner := xO (IndexedRegistry.key owner).
Definition request_address name := xI (DependencyIndex.text_address name).
Definition addresses (entry : running) :=
 request_address (key entry) ::
 (match task entry with Some owner => [task_address owner] | None => [] end).
Definition registry := KeyedScope.t addresses.
Record t := Control { stopped : bool; last_handle : N; entries : registry }.
Definition initial := Control false 0 (KeyedScope.empty addresses).
Definition lookup id (state : t) := KeyedScope.lookup id (KeyedScope.rows (entries state)).
Definition newest_first (values : list running) (state : t) :=
 let handles := rev (ScopedRegistry.Ordered.sort (map (fun entry => IndexedRegistry.key (handle entry)) values)) in
 flat_map (fun address =>
   match lookup (N.pred (N.pos address)) state with Some entry => [entry] | None => [] end) handles.
Definition active_in scope state := match scope with
 | NoHandles => []
 | AllHandles => newest_first (KeyedScope.contents (entries state)) state
 | HandleOf generation => match lookup generation state with Some entry => [entry] | None => [] end
 | HandlesOfTask owner => newest_first (KeyedScope.members (task_address owner) (entries state)) state
 | HandlesOfKey name => newest_first (KeyedScope.members (request_address name) (entries state)) state end.
Definition selected (before : t) observed :=
 State (stopped before) (last_handle before) (active_in (scope observed) before).

Definition install (current : registry) (entry : running) :=
 KeyedScope.put (handle entry) entry current.
Definition install_selected before observed next :=
 match observed with
 | Complete generation => match lookup generation before with
   | Some _ => KeyedScope.remove generation (entries before) | None => entries before end
 | Launch _ _ _ _ | Settlement _ _ => fold_left install (active next) (entries before)
 | _ => entries before end.
Definition step (before : t) (observed : observation) : t * list primitive :=
 let '(next,actions) := Dispatch.step (selected before observed) observed in
 (Control (retired next) (next_handle next) (install_selected before observed next), actions).

Theorem registered_handle_is_in_its_request_scope state id entry :
 lookup id state = Some entry ->
 In entry (KeyedScope.members (request_address (key entry)) (entries state)).
Proof. intro Found. eapply KeyedScope.selected_member; [exact Found|now left]. Qed.

Theorem registered_handle_is_in_its_task_scope state id entry owner :
 lookup id state = Some entry -> task entry = Some owner ->
 In entry (KeyedScope.members (task_address owner) (entries state)).
Proof.
 intros Found Owned. eapply KeyedScope.selected_member; [exact Found|].
 unfold addresses. rewrite Owned. now right; left.
Qed.
