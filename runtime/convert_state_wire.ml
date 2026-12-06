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

let () = Js.Unsafe.set Js.Unsafe.global "__selvedgeStateConversion" (Js.Unsafe.obj [|
  "workDefinitions", Js.Unsafe.inject (Js.wrap_callback
    (dense_section Stored_state.read_work Stored_state.encode_work));
  "workflowDefinitions", Js.Unsafe.inject (Js.wrap_callback
    (dense_section Stored_state.read_workflow_definition Stored_state.encode_workflow_definition));
  "workOwners", Js.Unsafe.inject (Js.wrap_callback work_owners)
|])
