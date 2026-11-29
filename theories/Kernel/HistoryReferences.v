From Stdlib Require Import String List.
From Selvedge.Foundation Require Import Json.
From Selvedge.Kernel Require Import Domain State.
From Selvedge.Kernel Require Codec Conversation.
Import ListNotations.
Open Scope string_scope.

Definition resolve (value : world) (reference : output_reference) :=
 let owner := referenced_task reference in
 match find_task owner value with
 | Some source =>
   match nth_error (task_history source) (referenced_position reference) with
   | Some entry => Conversation.authored_output owner entry
   | None => None end
 | None => None end.

Definition valid (value : world) :=
 forallb (fun task =>
  forallb (fun item => match item with
   | MonitoredOutput reference => match resolve value reference with
     | Some (origin,_) => match origin_assistant_phase origin with Some _ => true | None => false end
     | None => false end
   | _ => true end) (task_history task)) (world_tasks value).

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
