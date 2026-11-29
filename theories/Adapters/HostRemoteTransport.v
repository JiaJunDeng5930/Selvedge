From Selvedge.Programming Require Variant.
From Stdlib Require Import String List Bool NArith.
From Selvedge.Adapters Require Import Common.
From Selvedge.Programming Require Import Schema.
From Selvedge.Host Require Import RemoteTransport.
From Selvedge.Kernel Require Import ModelResultDeclarations.
Import ListNotations.
Open Scope string_scope.
Open Scope N_scope.

Definition status_packet s := match s with
 | Stopped g => Variant.pack remote_stopped [!g!]
 | Connecting g _ => Variant.pack remote_connecting [!g!]
 | Negotiating g _ => Variant.pack remote_negotiating [!g!]
 | Online g _ => Variant.pack remote_online [!g!]
 | Retrying g _ deadline => Variant.pack remote_retrying [!g;deadline!]
 | AuthenticationFailed g => Variant.pack remote_auth_failed [!g!] end.
Definition status_json s := Variant.encode_packet (status_packet s).
Definition action_packet action := match action with
 | Connect n => Variant.pack remote_connect [!n!]
 | SendHello => Variant.pack remote_send_hello [!!]
 | RetryAt n deadline => Variant.pack remote_retry [!n;deadline!]
 | HeartbeatAt n deadline => Variant.pack remote_heartbeat [!n;deadline!]
 | Ping => Variant.pack remote_ping [!!]
 | Retire => Variant.pack remote_retire [!!]
 | MarkAuthenticationFailed => Variant.pack remote_mark_auth_failed [!!] end.
Definition action_json action := Variant.encode_packet (action_packet action).
Definition observation_of := Variant.decode_cases remote_observation_decoders.
Definition settings_of source := Settings (num source "retry_base") (num source "retry_max")
 (num source "heartbeat") (num source "heartbeat_timeout").
Definition transport_initial := (initial,JNull).
Definition transport_step operation state source :=
 if String.eqb operation "running" then (state,success (JBool (running state)))
 else if String.eqb operation "status" then (state,success (status_json state))
 else if String.eqb operation "observe" then
   match observation_of (get source "observation") with
   | None => (state,type_error "Invalid remote transport observation")
   | Some observation =>
     let '(next,actions) := step (settings_of (get source "settings")) state observation in
     (next,success (JArray (map action_json actions)))
   end
 else (state,type_error "Unknown remote transport operation").
