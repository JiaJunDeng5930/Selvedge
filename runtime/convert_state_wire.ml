open Js_of_ocaml

let decode_section read value =
  let reader = State_wire.start (Js.to_bytestring value) in
  let records = State_wire.read_list read reader in
  (* DEFENSE: An incomplete or trailing legacy record cannot be converted. *)
  if State_wire.remaining reader <> 0 then raise State_wire.Invalid_state;
  records

let dense_section decoder encoder bytes =
  try
    let rows = decode_section decoder bytes |> List.map (fun row -> Js.bytestring (encoder row)) in
    Js.Unsafe.inject (Js.array (Array.of_list rows))
  with State_wire.Invalid_state -> Js.Unsafe.inject Js.null

let work_owners bytes =
  let read_owner reader =
    let task = State_wire.read_big_int reader in
    let work = State_wire.read_big_int reader in
    task, work in
  try
    let rows = decode_section read_owner bytes |> List.map (fun (task, work) -> Js.Unsafe.obj [|
        "id", Js.Unsafe.inject (Js.string (Big_int_Z.string_of_big_int task));
        "owner", Js.Unsafe.inject (Js.string (Big_int_Z.string_of_big_int work));
        "data", Js.Unsafe.inject (Js.bytestring (Stored_state.encode_work_owner work)) |]) in
    Js.Unsafe.inject (Js.array (Array.of_list rows))
  with State_wire.Invalid_state -> Js.Unsafe.inject Js.null

let compaction bytes =
  try
    let reader = State_wire.start (Js.to_bytestring bytes) in
    let entries = State_wire.read_list (fun reader ->
      let id = State_wire.read_big_int reader in
      let entry = Stored_state.read_compaction_entry reader in
      Js.Unsafe.obj [|
        "id", Js.Unsafe.inject (Js.string (Big_int_Z.string_of_big_int id));
        "data", Js.Unsafe.inject (Js.bytestring (Stored_state.encode_compaction_entry entry)) |]) reader in
    let now = State_wire.read_big_int reader in
    let policy = Stored_state.read_compaction_policy reader in
    let timer = State_wire.read_big_int reader in
    (* DEFENSE: An incomplete or trailing legacy compaction record cannot be converted. *)
    if State_wire.remaining reader <> 0 then raise State_wire.Invalid_state;
    let integer value = Js.bytestring (Stored_state.encode State_wire.write_big_int value) in
    Js.Unsafe.inject (Js.Unsafe.obj [|
      "entries", Js.Unsafe.inject (Js.array (Array.of_list entries));
      "controls", Js.Unsafe.inject (Js.array [| integer now;
        Js.bytestring (Stored_state.encode_compaction_policy policy); integer timer |]) |])
  with State_wire.Invalid_state -> Js.Unsafe.inject Js.null

let remote bytes =
  try
    let state = Stored_state.decode_exn Stored_state.read_remote (Js.to_bytestring bytes) in
    let controls = List.map Js.bytestring (Stored_state.encode_remote_controls state) in
    let receipts = List.map (fun receipt -> Js.Unsafe.obj [|
      "key", Js.Unsafe.inject (Js.bytestring (Stored_state.encode_receipt_key receipt));
      "data", Js.Unsafe.inject (Js.bytestring (Stored_state.encode_receipt_payload receipt)) |])
      (Stored_state.remote_receipts state) in
    Js.Unsafe.inject (Js.Unsafe.obj [|
      "controls", Js.Unsafe.inject (Js.array (Array.of_list controls));
      "receipts", Js.Unsafe.inject (Js.array (Array.of_list receipts)) |])
  with State_wire.Invalid_state -> Js.Unsafe.inject Js.null

let graphs bytes =
  try
    let slots = decode_section (State_wire.read_option Stored_state.read_graph) bytes in
    let rec collect id entries = function
      | [] -> Js.bytestring (Stored_state.encode_graphs (Big_int_Z.big_int_of_int id) (List.rev entries))
      | None :: rest -> collect (id + 1) entries rest
      | Some graph :: rest -> collect (id + 1) ((Big_int_Z.big_int_of_int id,graph) :: entries) rest in
    Js.Unsafe.inject (collect 0 [] slots)
  with State_wire.Invalid_state -> Js.Unsafe.inject Js.null

let () = Js.Unsafe.set Js.Unsafe.global "__selvedgeStateConversion" (Js.Unsafe.obj [|
  "workDefinitions", Js.Unsafe.inject (Js.wrap_callback
    (dense_section Stored_state.read_work Stored_state.encode_work));
  "workflowDefinitions", Js.Unsafe.inject (Js.wrap_callback
    (dense_section Stored_state.read_workflow_definition Stored_state.encode_workflow_definition));
  "workOwners", Js.Unsafe.inject (Js.wrap_callback work_owners);
  "compaction", Js.Unsafe.inject (Js.wrap_callback compaction);
  "remote", Js.Unsafe.inject (Js.wrap_callback remote);
  "graphs", Js.Unsafe.inject (Js.wrap_callback graphs)
|])
