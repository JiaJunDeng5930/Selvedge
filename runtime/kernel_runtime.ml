open Js_of_ocaml
module Model = KernelModel
module Json = Json_io.Make(Model)

let initial () = Model.selvedge_kernel_initial
let shared_writes before next =
  Stored_state.shared_writes before next
  |> List.map (fun (id, data) -> Js.Unsafe.obj [|
       "id", Js.Unsafe.inject (Js.number_of_float (float_of_int id));
       "data", Js.Unsafe.inject (Js.bytestring data) |])
  |> Array.of_list |> Js.array
let initial_shared () = shared_writes None (initial ())

module History_offsets = Map.Make(struct
  type t = Big_int_Z.big_int
  let compare = Big_int_Z.compare_big_int
end)

let stored_number row key = Js.float_of_number (Js.Unsafe.get row key)
let stored_offset row key = Big_int_Z.big_int_of_string (Printf.sprintf "%.0f" (stored_number row key))
let stored_bytes row = Js.to_bytestring (Js.Unsafe.get row "data")

let history_inheritances rows =
  Array.mapi (fun id row -> match Js.Opt.to_option (Js.Unsafe.get row "inherited") with
    | None -> None
    | Some reference ->
        let owner = int_of_float (stored_number reference "parent") in
        let count = stored_offset reference "length" in
        (* DEFENSE: A stored prefix must be owned by an earlier restored Task. *)
        if owner < 0 || owner >= id then raise State_wire.Invalid_state;
        Some (owner, count)) rows

let history_checkpoints inheritances =
  (* Plan descendants' cutoffs before restoring Tasks in identity order. *)
  let required = Array.make (Array.length inheritances) History_offsets.empty in
  for id = Array.length inheritances - 1 downto 0 do
    Option.iter (fun (parent, count) ->
      (* A cutoff inside an inherited prefix belongs to its source Task. *)
      let lower, _, _ = History_offsets.split count required.(id) in
      required.(parent) <- History_offsets.fold History_offsets.add lower
        (History_offsets.add count () required.(parent))) inheritances.(id)
  done;
  required

let split_history_chunk count messages =
  let rec split remaining reversed messages =
    if remaining = 0 then List.rev reversed, messages else
    match messages with
    | first :: rest -> split (remaining - 1) (first :: reversed) rest
    (* DEFENSE: A corrupt stored chunk cannot supply a declared checkpoint beyond its contents. *)
    | [] -> raise State_wire.Invalid_state in
  split count [] messages

let append_restored_chunk references (history, checkpoints, pending) chunk =
  let messages = Stored_state.decode_history_exn (stored_bytes chunk) in
  let start = Model.selvedge_kernel_history_length history in
  (* DEFENSE: Stored history must be contiguous and each chunk must add messages. *)
  if stored_number chunk "start" <> Big_int_Z.float_of_big_int start || messages = []
    then raise State_wire.Invalid_state;
  references := Model.selvedge_kernel_append_history_references messages !references;
  match pending with
  | [] -> Model.selvedge_kernel_extend_history messages history, checkpoints, pending
  | _ ->
      let finish = Big_int_Z.add_int_big_int (List.length messages) start in
      let rec install history checkpoints position messages = function
        | (cutoff, ()) :: rest when Big_int_Z.eq_big_int cutoff finish ->
            let history = Model.selvedge_kernel_extend_history messages history in
            history, History_offsets.add cutoff history checkpoints, rest
        | (cutoff, ()) :: rest when Big_int_Z.lt_big_int cutoff finish ->
            let distance = Big_int_Z.int_of_big_int (Big_int_Z.sub_big_int cutoff position) in
            let prefix, suffix = split_history_chunk distance messages in
            let history = Model.selvedge_kernel_extend_history prefix history in
            install history (History_offsets.add cutoff history checkpoints) cutoff suffix rest
        | pending -> Model.selvedge_kernel_extend_history messages history, checkpoints, pending in
      install history checkpoints start messages pending

let restore_tasks contracts rows =
  let inheritances = history_inheritances rows in
  let required = history_checkpoints inheritances in
  let installed = Array.make (Array.length rows) History_offsets.empty in
  let checkpoint owner cutoff =
    match History_offsets.find_opt cutoff installed.(owner) with
    | Some history -> history
    (* DEFENSE: The parent Task must contain every committed cutoff it supplies. *)
    | None -> raise State_wire.Invalid_state in
  let references = ref Model.selvedge_kernel_empty_history_references in
  let tasks = Array.to_list (Array.mapi (fun id row ->
    let inherited, checkpoints, pending = match inheritances.(id) with
      | None -> Model.selvedge_kernel_empty_history, History_offsets.empty, required.(id)
      | Some (owner, count) ->
          let inherited = checkpoint owner count in
          let lower, at_cutoff, pending = History_offsets.split count required.(id) in
          let checkpoints = History_offsets.mapi (fun cutoff () -> checkpoint owner cutoff) lower in
          let checkpoints = match at_cutoff with
            | Some () -> History_offsets.add count inherited checkpoints | None -> checkpoints in
          inherited, checkpoints, pending in
    let history, checkpoints, pending = Array.fold_left (append_restored_chunk references)
      (inherited, checkpoints, History_offsets.bindings pending) (Js.to_array (Js.Unsafe.get row "history")) in
    (* DEFENSE: The Task record retains its expected length even if its last chunk is missing. *)
    if pending <> [] || not (Big_int_Z.eq_big_int (stored_offset row "length") (Model.selvedge_kernel_history_length history))
      then raise State_wire.Invalid_state;
    let task = Stored_state.decode_task_exn (stored_bytes row) contracts.(int_of_float (stored_number row "contract")) history in
    Option.iter (fun (owner, _) ->
      (* DEFENSE: A stored prefix may point to an earlier Task outside this Task's lineage. *)
      match Model.selvedge_kernel_history_parent task with
      | Some parent when Big_int_Z.eq_big_int parent (Big_int_Z.big_int_of_int owner) -> ()
      | _ -> raise State_wire.Invalid_state) inheritances.(id);
    installed.(id) <- checkpoints;
    task
  ) rows) in
  tasks, !references

let restore_state sequence shared tasks titles entities contracts receipts =
  try
    let contracts = Array.map (fun contract -> Stored_state.decode_task_contract_exn (Js.to_bytestring contract))
      (Js.to_array contracts) in
    let tasks, references = restore_tasks contracts (Js.to_array tasks) in
    let sequence = Big_int_Z.big_int_of_string (Js.to_string sequence) in
    let sections = Array.map Js.to_bytestring (Js.to_array shared) in
    let titles = Model.selvedge_kernel_title_registry_restore
      (Array.to_list (Array.map (fun row ->
        stored_offset row "id", Stored_state.decode_title_exn (stored_bytes row))
        (Js.to_array titles))) in
    let tasks = Model.selvedge_kernel_task_registry_restore titles tasks in
    let entities = Js.to_array entities in
    let rows kind decode = Array.to_list (Array.map (fun data -> decode (Js.to_bytestring data))
      (Js.to_array entities.(kind))) in
    let projects = Model.selvedge_kernel_project_registry_restore (rows 0 Stored_state.decode_project_exn) in
    let cards = Model.selvedge_kernel_card_registry_restore (rows 1 Stored_state.decode_card_exn) in
    let workflows = Model.selvedge_kernel_workflow_registry_restore (rows 2 Stored_state.decode_workflow_exn) in
    let work_definitions = Model.selvedge_kernel_work_registry_restore (rows 3 Stored_state.decode_work_exn) in
    let workflow_definitions = Model.selvedge_kernel_workflow_definition_registry_restore
      (rows 4 Stored_state.decode_workflow_definition_exn) in
    let sparse_rows kind decode = Array.to_list (Array.map (fun row ->
        stored_offset row "id", decode (stored_bytes row)) (Js.to_array entities.(kind))) in
    let work_owners = Model.selvedge_kernel_work_ownership_restore
      (sparse_rows 5 Stored_state.decode_work_owner_exn) in
    let compaction_entries = Model.selvedge_kernel_compaction_registry_restore
      (sparse_rows 6 Stored_state.decode_compaction_entry_exn) in
    let remote_receipts = Array.to_list (Array.map (fun row ->
      Stored_state.decode_receipt_exn (Js.to_bytestring (Js.Unsafe.get row "key")) (stored_bytes row))
      (Js.to_array receipts)) in
    let restored = Stored_state.restore_exn sections ~sequence ~tasks ~titles ~projects ~cards ~workflows
      ~work_definitions ~workflow_definitions ~work_owners ~compaction_entries ~remote_receipts in
    if Model.selvedge_kernel_history_references_valid restored references then Js.Unsafe.inject restored
    else Js.Unsafe.inject Js.null
  with State_wire.Invalid_state -> Js.Unsafe.inject Js.null

type ('task, 'message) task_change = {
  id : int;
  previous : 'task option;
  task : 'task;
  inherited : (Big_int_Z.big_int * Big_int_Z.big_int) option;
  history : (int * 'message list) option;
}

let changed_task before id previous task =
  let history = Stored_state.task_messages task in
  let inherited = match previous, Model.selvedge_kernel_history_parent task with
    | None, Some parent ->
        (match Model.selvedge_kernel_task_for_history parent before with
         | None -> None
         | Some source ->
             let count = Model.selvedge_kernel_inherited_history_length (Stored_state.task_messages source) history in
             if Big_int_Z.eq_big_int count Big_int_Z.zero_big_int then None else Some (parent,count))
    | _, _ -> None in
  let appended = match previous with
    | Some old when Stored_state.task_messages old == history -> None
    | _ ->
        (* The immutable prefix is already durable, including on the Task that originated it. *)
        let start = match previous, inherited with
          | Some old, _ -> Model.selvedge_kernel_history_length (Stored_state.task_messages old)
          | None, Some (_, count) -> count
          | None, None -> Big_int_Z.zero_big_int in
        let messages = Model.selvedge_kernel_task_history_since start task in
        match messages with
        | [] ->
            (* DEFENSE: A shortened committed history cannot be written as an append. *)
            if not (Big_int_Z.eq_big_int (Model.selvedge_kernel_history_length history) start)
              then invalid_arg "The committed task history cannot shrink";
            None
        | _ -> Some (Big_int_Z.int_of_big_int start, messages) in
  {id; previous; task; inherited; history = appended}

let changed_tasks before impact =
  List.map (fun change ->
    changed_task before (Big_int_Z.int_of_big_int change.IndexedRegistry.difference_id)
      change.IndexedRegistry.difference_before change.IndexedRegistry.difference_after)
    impact.Publication.changed_task_rows
  |> List.sort (fun left right -> Stdlib.Int.compare left.id right.id)

let inherited_row = function
  | None -> Js.Unsafe.inject Js.null
  | Some (parent,count) -> Js.Unsafe.inject (Js.Unsafe.obj [|
      "parent", Js.Unsafe.inject (Js.number_of_float (Big_int_Z.float_of_big_int parent));
      "length", Js.Unsafe.inject (Js.number_of_float (Big_int_Z.float_of_big_int count)) |])

let task_writes changes =
  let number value = Js.Unsafe.inject (Js.number_of_float (float_of_int value)) in
  List.map (fun change ->
    let history = match change.history with
      | None -> Js.Unsafe.inject Js.null
      | Some (start, messages) -> Js.Unsafe.inject (Js.Unsafe.obj [|
          "start", number start; "length", number (List.length messages);
          "data", Js.Unsafe.inject (Js.bytestring (Stored_state.encode_history messages)) |]) in
    let contract = match change.previous with
      | Some before when Stored_state.same_task_contract before change.task -> Js.Unsafe.inject Js.null
      | _ -> Js.Unsafe.inject (Js.bytestring (Stored_state.encode_task_contract change.task)) in
    Js.Unsafe.obj [| "id", number change.id; "history", history; "contract", contract;
      "inherited", inherited_row change.inherited;
      "born", Js.Unsafe.inject (Js.bool (Option.is_none change.previous));
      "data", Js.Unsafe.inject (Js.bytestring (Stored_state.encode_task_metadata change.task)) |]) changes
  |> Array.of_list |> Js.array

let title_writes impact =
  List.map (fun change -> Js.Unsafe.obj [|
    "id", Js.Unsafe.inject (Js.number_of_float (Big_int_Z.float_of_big_int change.IndexedRegistry.difference_id));
    "data", Js.Unsafe.inject (Js.bytestring (Stored_state.encode_title change.IndexedRegistry.difference_after))
  |]) impact.Publication.changed_title_rows |> Array.of_list |> Js.array

let entity_writes impact =
  let rows kind encode changes =
    List.map (fun change -> Js.Unsafe.obj [|
      "kind", Js.Unsafe.inject (Js.number_of_float (float_of_int kind));
      "id", Js.Unsafe.inject (Js.number_of_float (Big_int_Z.float_of_big_int change.IndexedRegistry.difference_id));
      "data", Js.Unsafe.inject (Js.bytestring (encode change.IndexedRegistry.difference_after)) |]) changes in
  rows 0 Stored_state.encode_project impact.Publication.project_changes @
  rows 1 Stored_state.encode_card impact.Publication.card_changes @
  rows 2 Stored_state.encode_workflow impact.Publication.instance_changes @
  rows 3 Stored_state.encode_work impact.Publication.work_changes @
  rows 4 Stored_state.encode_workflow_definition impact.Publication.workflow_changes @
  rows 5 Stored_state.encode_work_owner impact.Publication.task_changes.Publication.changed_work_owners @
  rows 6 Stored_state.encode_compaction_entry impact.Publication.compaction_changes
  |> Array.of_list |> Js.array

let row id text =
  Js.Unsafe.obj [| "id", Js.Unsafe.inject (Js.number_of_float (float_of_int id));
    "text", Js.Unsafe.inject (Js.string text) |]
let publish_ids ids project value =
  List.map (fun id -> row (Big_int_Z.int_of_big_int id) (Json.stringify (project id value))) ids

let receipt_writes before next =
  let previous = Stored_state.world_receipts before in
  let current = Stored_state.world_receipts next in
  let key receipt = Js.bytestring (Stored_state.encode_receipt_key receipt) in
  if previous == current then Js.Unsafe.inject Js.null
  else match current with
    | receipt :: tail when tail == previous ->
        Js.Unsafe.inject (Js.Unsafe.obj [|
          "append", Js.Unsafe.inject (Js.Unsafe.obj [|
            "key", Js.Unsafe.inject (key receipt);
            "data", Js.Unsafe.inject (Js.bytestring (Stored_state.encode_receipt_payload receipt)) |])
        |])
    | _ ->
        (* Removing receipts preserves the identity and order of retained records. *)
        let rec removed keys previous current =
          if previous == current then keys else
          match previous, current with
          | item :: rest, retained :: tail when item == retained -> removed keys rest tail
          | item :: rest, _ -> removed (key item :: keys) rest current
          | [], [] -> keys
          (* DEFENSE: A non-append change must not publish unknown receipt rows. *)
          | [], _ :: _ -> invalid_arg "Persisting a remote receipt requires an append" in
        match removed [] previous current with
        | [] -> Js.Unsafe.inject Js.null
        | keys -> Js.Unsafe.inject (Js.Unsafe.obj [|
            "remove", Js.Unsafe.inject (Js.array (Array.of_list keys)) |])

let storage before next impact changes =
  Js.Unsafe.obj [| "shared", Js.Unsafe.inject (shared_writes (Some before) next);
    "tasks", Js.Unsafe.inject (task_writes changes);
    "entities", Js.Unsafe.inject (entity_writes impact);
    "titles", Js.Unsafe.inject (title_writes impact.Publication.task_changes);
    "receipts", receipt_writes before next |]
let decode_input source number_text =
  Json.of_js_exn source ~number_text:(fun value ->
    Js.Unsafe.fun_call number_text [| value |])
let observe_outline world = Js.string (Json.stringify (Model.selvedge_kernel_world_outline world))
let observe_history input world =
  Js.string (Json.stringify (Model.selvedge_kernel_browser_history_read input world))
let observe_preview_messages hits world =
  Js.string (Json.stringify (Model.selvedge_kernel_history_preview_messages hits world))
let observe world =
  let program, task_tools = Model.selvedge_kernel_world_observation world in
  let catalogs = Js.Unsafe.new_obj (Js.Unsafe.pure_js_expr "Map") [||] in
  let texts = ref [] in
  let next = ref 0 in
  let catalog_id tools =
    let key = Js.Unsafe.inject tools in
    match Js.Optdef.to_option (Js.Unsafe.meth_call catalogs "get" [| key |]) with
    | Some id -> id
    | None ->
        let id = Js.number_of_float (float_of_int !next) in
        incr next;
        texts := Js.string (Json.stringify (Model.selvedge_kernel_tool_catalog_json tools)) :: !texts;
        ignore (Js.Unsafe.meth_call catalogs "set" [| key; Js.Unsafe.inject id |]);
        id in
  let references = List.map catalog_id task_tools in
  Js.Unsafe.obj [|
    "programText", Js.Unsafe.inject (Js.string (Json.stringify program));
    "toolCatalogs", Js.Unsafe.inject (Js.array (Array.of_list (List.rev !texts)));
    "taskToolCatalogs", Js.Unsafe.inject (Js.array (Array.of_list references))
  |]

type publication_detail = {
  task_id : int;
  through : Big_int_Z.big_int;
  context : bool;
  tools : bool;
  complete_after : Big_int_Z.big_int option;
  outline_after : Big_int_Z.big_int option;
}

let update_details changes =
  List.filter_map (fun change ->
    let context = Model.selvedge_kernel_task_publication_includes_context
      change.previous (Option.map snd change.history) in
    let tools = Option.is_none change.previous in
    let complete_after = match change.inherited with
      | Some _ -> Some Big_int_Z.zero_big_int
      | None -> Option.map (fun (start, _) -> Big_int_Z.big_int_of_int start) change.history in
    if context || tools || Option.is_some complete_after then
      let outline_after = Option.bind change.history (fun (start, messages) ->
        Option.map (fun _ -> Big_int_Z.big_int_of_int start) (Model.selvedge_kernel_task_publication_appended
          (Option.is_some change.inherited) change.task messages)) in
      let through = Model.selvedge_kernel_history_length (Stored_state.task_messages change.task) in
      Some { task_id = change.id; through; context; tools; complete_after; outline_after }
    else None
  ) changes

let render_update_details details world visible =
  let visible = Js.Opt.to_option visible in
  (* The retained coordinates select the original prefix in the current Task. *)
  let publish {task_id; through; context; tools; complete_after; outline_after} =
    let complete = Option.is_none visible in
    let published = match visible with
      | None -> true
      | Some tasks -> Js.to_bool (Js.Unsafe.meth_call tasks "has"
        [| Js.Unsafe.inject (Js.string (string_of_int task_id)) |]) in
    let context = complete && context in
    let after = if complete then complete_after else outline_after in
    if not (published && (context || tools || Option.is_some after)) then None else
      let identity = Big_int_Z.big_int_of_int task_id in
      let task = match Model.selvedge_kernel_task_for_history identity world with
        | Some task -> task
        (* DEFENSE: A full increment cannot be supplied if a published Task loses its identity. *)
        | None -> invalid_arg "Missing Task for a committed publication" in
      let result = Js.Unsafe.obj [| "id", Js.Unsafe.inject (Js.number_of_float (float_of_int task_id)) |] in
      let set name value = Js.Unsafe.set result name (Js.string (Json.stringify value)) in
      if context then set "contextText" (Model.selvedge_kernel_task_context_publication through task);
      if tools then set "toolsText" (Model.selvedge_kernel_task_tools_publication task);
      Option.iter (fun start -> set "appendedText"
        (Model.selvedge_kernel_complete_history_publication world identity task start through)) after;
      Some result in
  List.filter_map publish details
  |> Array.of_list |> Js.array

let observe_patch next impact changes =
  let task_impact = impact.Publication.task_changes in
  let observe_row project id task world =
    Json.stringify (project (Big_int_Z.big_int_of_int id) task world) in
  let fork_changed id task =
    Model.selvedge_kernel_task_fork_affected task_impact (Big_int_Z.big_int_of_int id) task in
  let tasks = List.map (fun change ->
    let appended_messages = Option.map snd change.history in
    let project = Model.selvedge_kernel_task_publication change.previous appended_messages
      (fun () -> fork_changed change.id change.task) in
    row change.id (observe_row project change.id change.task next)) changes in
  let references = List.map (fun change ->
    let id = Big_int_Z.int_of_big_int change.Publication.reference_id in
    let task = change.Publication.reference_task in
    let observe = observe_row
      (Model.selvedge_kernel_task_publication_references change.Publication.reference_capacity_changed) in
    row id (observe id task next)) task_impact.Publication.changed_task_references in
  Js.Unsafe.obj [|
    "shared", Js.Unsafe.inject (Js.string (Json.stringify (impact.Publication.publish_shared ())));
    "projects", Js.Unsafe.inject (Js.array (Array.of_list
      (publish_ids impact.Publication.publish_projects Model.selvedge_kernel_project_publication_at next)));
    "cards", Js.Unsafe.inject (Js.array (Array.of_list
      (publish_ids impact.Publication.publish_cards Model.selvedge_kernel_card_publication_at next)));
    "workflowInstances", Js.Unsafe.inject (Js.array (Array.of_list
      (publish_ids impact.Publication.publish_instances Model.selvedge_kernel_workflow_instance_at next)));
    "works", Js.Unsafe.inject (Js.array (Array.of_list
      (publish_ids (List.map (fun change -> change.IndexedRegistry.difference_id) impact.Publication.work_changes)
        Model.selvedge_kernel_work_publication_at next)));
    "workflowDefinitions", Js.Unsafe.inject (Js.array (Array.of_list
      (publish_ids (List.map (fun change -> change.IndexedRegistry.difference_id) impact.Publication.workflow_changes)
        Model.selvedge_kernel_workflow_definition_at next)));
    "compactionTasks", Js.Unsafe.inject (Js.array (Array.of_list
      (publish_ids impact.Publication.publish_compaction Model.selvedge_kernel_compaction_publication_at next)));
    "tasks", Js.Unsafe.inject (Js.array (Array.of_list tasks));
    "references", Js.Unsafe.inject (Js.array (Array.of_list references))
  |]
let packet input world =
  match Model.selvedge_kernel_journal_publication Stored_state.same_world Stored_state.same_task input world with
  (* DEFENSE: Archival retains task and title identities; deletion cannot publish a partial commit. *)
  | None -> invalid_arg "The committed task or title registry cannot lose an identity"
  | Some ((next, envelope), impact) ->
    let records, update, details = match impact with
      | None -> Js.Unsafe.inject Js.null, Js.Unsafe.inject Js.null, Js.Unsafe.inject Js.null
      | Some impact ->
        let changes = changed_tasks world impact.Publication.task_changes in
        let details = update_details changes in
        Js.Unsafe.inject (storage world next impact changes),
        Js.Unsafe.inject (observe_patch next impact changes),
        (match details with [] -> Js.Unsafe.inject Js.null
         | _ -> Js.Unsafe.inject (Js.wrap_callback (render_update_details details))) in
    Js.Unsafe.obj [|
      "world", Js.Unsafe.inject next;
      "storage", records;
      "programUpdate", update;
      "programUpdateDetails", details;
      "reconcileRemote", Js.Unsafe.inject (Js.bool (world != next && Model.selvedge_kernel_remote_reconciliation_needed world next));
      "envelope", Js.Unsafe.inject (Js.string (Json.stringify envelope))
    |]
let assess input world =
  Js.Unsafe.obj [| "envelope", Js.Unsafe.inject
    (Js.string (Json.stringify (Model.selvedge_kernel_assess input world))) |]
let () = Js.Unsafe.set Js.Unsafe.global "__selvedgeKernel" (Js.Unsafe.obj [|
  "initial", Js.Unsafe.inject (Js.wrap_callback initial);
  "decodeInput", Js.Unsafe.inject (Js.wrap_callback decode_input);
  "packet", Js.Unsafe.inject (Js.wrap_callback packet);
  "initialShared", Js.Unsafe.inject (Js.wrap_callback initial_shared);
  "restoreState", Js.Unsafe.inject (Js.wrap_callback restore_state);
  "observe", Js.Unsafe.inject (Js.wrap_callback observe);
  "observeOutline", Js.Unsafe.inject (Js.wrap_callback observe_outline);
  "observeHistory", Js.Unsafe.inject (Js.wrap_callback observe_history);
  "observePreviewMessages", Js.Unsafe.inject (Js.wrap_callback observe_preview_messages);
  "assess", Js.Unsafe.inject (Js.wrap_callback assess)
|])
