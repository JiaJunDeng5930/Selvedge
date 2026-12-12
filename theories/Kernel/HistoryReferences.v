From Stdlib Require Import String List Bool.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Domain State.
From Selvedge.Kernel Require Codec Conversation.
Import ListNotations.
Open Scope string_scope.

Definition resolve (value : world) (reference : output_reference) :=
 let owner := referenced_task reference in
 match find_task owner value with
 | Some source =>
   match task_history_at (referenced_position reference) source with
   | Some entry => Conversation.authored_output owner entry
   | None => None end
 | None => None end.

Definition reference_valid (value : world) (reference : output_reference) :=
 match resolve value reference with
 | Some (origin, _) => match origin_assistant_phase origin with Some _ => true | None => false end
 | None => false end.

Definition collect_reference (observed : list output_reference) (item : message) :=
 match item with MonitoredOutput reference => reference :: observed | _ => observed end.

Local Lemma collect_reference_selects_monitor_output reference seen item :
 In reference (collect_reference seen item) <-> In reference seen \/ item = MonitoredOutput reference.
Proof.
 destruct item; cbn [collect_reference In]; try (split;
   [intro Present; now left | intros [Present|Impossible]; [exact Present|discriminate]]).
 split.
 - intros [Same|Present]; [right; now subst|now left].
 - intros [Present|Same]; [now right|left; now injection Same].
Qed.

Local Lemma collect_chunk_selects_monitor_outputs reference chunk seen :
 In reference (fold_left collect_reference chunk seen) <->
 In reference seen \/ In (MonitoredOutput reference) chunk.
Proof.
 revert seen. induction chunk as [|item rest IH]; intro seen; cbn [fold_left In].
 - tauto.
 - rewrite IH, collect_reference_selects_monitor_output. tauto.
Qed.

(** The index records messages decoded from physical chunks. Shared history
    already belongs to an earlier chunk and adds no second observation. *)
Record physical_references (messages : list message) := PhysicalReferences {
 observed_references : list output_reference;
 observed_references_exact : forall reference,
   In reference observed_references <-> In (MonitoredOutput reference) messages
}.
Arguments observed_references {messages}.
Arguments observed_references_exact {messages}.

Definition empty_physical_references : physical_references [].
Proof. refine (PhysicalReferences [] [] _). intro; reflexivity. Defined.

Definition append_physical_references {before} (chunk : list message) (observed : physical_references before)
 : physical_references (before ++ chunk).
Proof.
 refine (PhysicalReferences _ (fold_left collect_reference chunk (observed_references observed)) _).
 intro reference. rewrite collect_chunk_selects_monitor_outputs, observed_references_exact, in_app_iff. reflexivity.
Defined.

Definition validate_physical_references {messages} value (observed : physical_references messages) :=
 forallb (reference_valid value) (observed_references observed).

Theorem restored_references_check_every_physical_monitor_output {messages} value
 (observed : physical_references messages) :
 validate_physical_references value observed = true <->
 forall reference, In (MonitoredOutput reference) messages -> reference_valid value reference = true.
Proof.
 unfold validate_physical_references. rewrite forallb_forall.
 split; intros Valid reference Present; apply Valid.
 - exact (proj2 (observed_references_exact observed reference) Present).
 - exact (proj1 (observed_references_exact observed reference) Present).
Qed.

Theorem a_shared_prefix_uses_already_collected_references {source} (observed : physical_references source)
 prefix suffix reference :
 source = (prefix ++ suffix)%list -> In (MonitoredOutput reference) prefix ->
 In reference (observed_references observed).
Proof.
 intros -> Present. apply (proj2 (observed_references_exact observed reference)), in_or_app. now left.
Qed.

Definition monitored_json value reference :=
 match resolve value reference with
 | Some (origin,text) => Codec.output_message_json true "monitored_output" origin (JString text)
 (* DEFENSE: A structurally valid stored reference can name a missing history entry. *)
 | None => JObject [("role",JString "error");("content",JString "The referenced monitored output is missing.")]
 end.
Definition model_message value := Codec.message_json_with_reference (monitored_json value) false Codec.wire_call_json.
Definition model_history value owner := map (model_message value owner).
Definition public_message value := Codec.message_json_with_reference (monitored_json value) false Codec.call_json.
Definition conversation_message value := Codec.message_json_with_reference (monitored_json value) true Codec.call_json.
