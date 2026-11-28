From Stdlib Require Import String List Bool NArith.
From Selvedge.Adapters Require Import Common.
Import ListNotations.
Open Scope string_scope.
Open Scope N_scope.

Inductive request_stage := WaitingForPeer (prepare_result : bool) | MaterializingResult.
Record rpc_state := RpcState {
  requests : list (N * request_stage);
  next_id : N;
  failed : bool;
  closing : bool
}.
Definition initial := RpcState [] 1 false false.
Definition owns_stage (accept : request_stage -> bool) (id : N) (state : rpc_state) :=
 existsb (fun '(owner,stage) => N.eqb id owner && accept stage) state.(requests).
Definition pending_stage (stage : request_stage) := match stage with WaitingForPeer _ => true | _ => false end.
Definition preparable_stage (stage : request_stage) := match stage with WaitingForPeer true => true | _ => false end.
Definition materializing_stage (stage : request_stage) := match stage with MaterializingResult => true | _ => false end.
Definition identities (accept : request_stage -> bool) (state : rpc_state) :=
 map fst (filter (fun request => accept (snd request)) state.(requests)).
Definition pending := identities pending_stage.
Definition materializing := identities materializing_stage.
Definition retire (id : N) (calls : list (N * request_stage)) :=
 filter (fun request => negb (N.eqb (fst request) id)) calls.
Definition with_requests (calls : list (N * request_stage)) state :=
 RpcState calls state.(next_id) state.(failed) state.(closing).

Record rpc_action := RpcAction {
  action_kind : string;
  action_state : rpc_state;
  action_payload : list (string * json)
}.
Definition unchanged (kind : string) (state : rpc_state) (payload : list (string * json)) :=
  RpcAction kind state payload.
Definition consume (kind : string) (state : rpc_state) (id : N) (payload : list (string * json)) :=
  RpcAction kind (with_requests (retire id state.(requests)) state) (("id", number id)::payload).
Definition reserve_materialization (state : rpc_state) (id : N) (value : json) :=
  RpcAction "prepare" (with_requests ((id,MaterializingResult) :: retire id state.(requests)) state)
   [("id",number id);("value",value)].
Definition rpc_decision := (rpc_state * json)%type.
Definition encode_action (action : rpc_action) : rpc_decision :=
  (action.(action_state),success (JObject (("action",JString action.(action_kind)) :: action.(action_payload)))).
(* DEFENSE: A peer can return an unrelated identifier or a late response after its request retired. *)
Definition correlate (state : rpc_state) (id : json) : option N :=
  match wire_natural id with
  | Some value => if owns_stage pending_stage value state then Some value else None
  | None => None
  end.
Definition label (source : json) := str source "label".
Definition name (source : json) := str source "name".
Definition request_message (state : rpc_state) (source : json) :=
  JObject ([("jsonrpc", JString "2.0"); ("id", number state.(next_id))] ++
    optional (has source "method") "method" (get source "method") ++
    optional (has source "params") "params" (get source "params")).
Definition notification_message (source : json) :=
  JObject ([("jsonrpc", JString "2.0")] ++
    optional (has source "method") "method" (get source "method") ++
    optional (has source "params") "params" (get source "params")).
Definition reject_action (state : rpc_state) (id : N) (message : string) :=
  consume "reject" state id [("error", JString message)].
Definition response (state : rpc_state) (source message : json) (id : N) : rpc_action :=
  if Bool.eqb (has message "result") (has message "error")
  then reject_action state id (label source ++ " response must have exactly one of result or error")
  else if has message "result"
  then if owns_stage preparable_stage id state then reserve_materialization state id (get message "result")
    else consume "resolve" state id [("value",get message "result")]
  else let error := get message "error" in
    if is_object error then
      if has error "message" then
        match as_string (get error "message") with
        | Some text => reject_action state id (label source ++ " " ++ name source ++ ": " ++ text)
        | None => reject_action state id ("Malformed " ++ label source ++ " error response")
        end
      else reject_action state id (label source ++ " " ++ name source ++ ": request failed")
    else reject_action state id ("Malformed " ++ label source ++ " error response").
Definition peer_message (state : rpc_state) (message : json) (method : string) :=
  if has message "id" then
    unchanged "write" state [("message", JObject
      ([("jsonrpc",JString "2.0");("id",get message "id")] ++
        if String.eqb method "ping" then [("result",JObject [])]
        else [("error",JObject [("code",JNumber "-32601");
                  ("message",JString "Client method is not supported")])]))]
  else unchanged "notify" state [("message",message)].
Definition message (state : rpc_state) (source : json) : rpc_decision :=
  let message := get source "message" in
  (* DEFENSE: Stdio peers can send values other than JSON-RPC 2.0 objects. *)
  if is_object message && String.eqb (str message "jsonrpc") "2.0" then
    encode_action (match as_string (get message "method") with
      | Some method => peer_message state message method
      | None => match correlate state (get message "id") with
        | Some id => response state source message id
        | None => unchanged "ignore" state []
        end
      end)
  else (state,err ("Malformed " ++ label source ++ " JSON-RPC message")).
Definition request_limit : N := 128.
Definition request (state : rpc_state) (source : json) : rpc_decision :=
  if boolean_field source "aborted" then encode_action (unchanged "abort" state [])
  else if state.(failed) then encode_action (unchanged "external_failure" state [])
  (* Retired response tokens retain their physical capacity until their
     interpreter has actually stopped; cancellation cannot bypass this bound. *)
  else if N.of_nat (List.length (pending state)) + num source "working" <? request_limit then
    (* DEFENSE: A long-lived connection can exhaust exact JavaScript request ids. *)
    if state.(next_id) <? 9007199254740991 then
      let active := RpcState
        (state.(requests) ++ [(state.(next_id),WaitingForPeer (boolean_field source "preparable"))])
        (N.succ state.(next_id)) state.(failed) state.(closing) in
      encode_action (RpcAction "request" active [("id",number state.(next_id));
          ("message",request_message state source)])
    else (state,err (label source ++ " request identity exhausted"))
  else (state,err (label source ++ " request queue is full")).
Definition write (state : rpc_state) (source : json) : rpc_decision :=
  if state.(failed) then encode_action (unchanged "external_failure" state [])
  else if state.(closing) then (state,err (label source ++ " " ++ name source ++ " is closed"))
  else if num source "bytes" <=? num source "frameLimit" then
    if num source "queuedBytes" + num source "bytes" <=? 2 * num source "frameLimit"
    then encode_action (unchanged "write" state [])
    else (state,err (label source ++ " outbound queue is full"))
  else (state,failure "range" (label source ++ " request exceeds frame limit")).
Definition cancellation (state : rpc_state) (source : json) (id : N) (timeout : bool) :=
  let reason := if timeout then "Deadline exceeded" else "Client cancelled" in
  let error := if timeout
    then label source ++ " request timed out after " ++ diagnostic (get source "timeoutMs") ++
      " milliseconds; its external outcome may be unknown"
    else label source ++ " request cancelled" in
  consume "cancel" state id [("error",JString error);
    ("externalReason",JBool (negb timeout && boolean_field source "externalReason"));
    ("message", JObject [("jsonrpc",JString "2.0");
      ("method",JString "notifications/cancelled");
      ("params",JObject [("requestId",number id);("reason",JString reason)])])].
Definition retirement (state : rpc_state) (source : json) : rpc_decision :=
  let id := get source "id" in
  if owns_stage (fun _ => true) (nat_value id) state then
    let timeout := String.eqb (str source "reason") "timeout" in
    encode_action (cancellation state source (nat_value id) timeout)
  else encode_action (unchanged "ignore" state []).
Definition prepared (state : rpc_state) (source : json) : rpc_decision :=
  let id := get source "id" in
  (* DEFENSE: Timeout, cancellation and process close can retire an admitted
     materialization while its physical file operation is still finishing. *)
  if owns_stage materializing_stage (nat_value id) state then
    if boolean_field source "ok" then encode_action (consume "resolve" state (nat_value id) [("value",get source "value")])
    else encode_action (reject_action state (nat_value id)
      (label source ++ " " ++ name source ++ ": " ++ str source "error"))
  else encode_action (unchanged "ignore" state []).
Definition lifecycle (state : rpc_state) (source : json) :=
  let failing := String.eqb (str source "event") "failure" in
  if failing && state.(failed)
  then encode_action (unchanged "ignore" state [])
  else
    let stopped := RpcState [] state.(next_id) (failing || state.(failed)) (negb failing || state.(closing)) in
    encode_action (RpcAction (if failing then "fail" else "close") stopped
    [("retired",JArray (map number (pending state ++ materializing state)));
     ("error",JString (label source ++ " connection closed"))]).
Definition exit (state : rpc_state) (source : json) :=
  let signal := get source "signal" in let code := get source "code" in
  if state.(closing) then encode_action (unchanged "ignore" state [])
    else encode_action (unchanged "fail" state [("error",JString
      (label source ++ " " ++ name source ++ " exited (" ++
        diagnostic (match signal with JNull => code | _ => signal end) ++ ")"))]).
Definition call (operation : string) (state : rpc_state) (source : json) : rpc_decision :=
    if String.eqb operation "rpc.available" then (state,success (JBool (negb state.(failed) && negb state.(closing))))
    else if String.eqb operation "rpc.request" then request state source
    else if String.eqb operation "rpc.notification" then encode_action (unchanged "write" state [("message",notification_message source)])
    else if String.eqb operation "rpc.write" then write state source
    else if String.eqb operation "rpc.frame" then
      if num source "bytes" <=? num source "frameLimit" then (state,success JNull)
      else (state,err (label source ++ " frame exceeds limit"))
    else if String.eqb operation "rpc.message" then message state source
    else if String.eqb operation "rpc.prepared" then prepared state source
    else if String.eqb operation "rpc.finish" then encode_action
      (match correlate state (get source "id") with
       | None => unchanged "ignore" state []
       | Some id => consume "finish" state id [] end)
    else if String.eqb operation "rpc.retire" then retirement state source
    else if String.eqb operation "rpc.lifecycle" then lifecycle state source
    else if String.eqb operation "rpc.exit" then exit state source
    else (state,err ("Unknown host model operation: " ++ operation)).
