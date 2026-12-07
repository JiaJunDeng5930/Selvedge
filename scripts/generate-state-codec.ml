(** Derive the stored state wire shape and typed OCaml codec from the public
    extracted types loaded by the compiler. Erased dependent values require
    an adapter that preserves and re-admits their declaration-dependent data. *)
open Types

type shape =
  | Primitive of string
  | List of shape
  | Option of shape
  | Tuple of shape list
  | Ref of int

type fields = (string * shape) list

type node =
  | Record of string * fields
  | Variant of string * (string * shape list) list
  | Adapter of string * shape

let adapters = [
  "Guidance.t", ("guidance-json-1", "Guidance.json", "Guidance.parse");
  "ContextTypes.context_key", ("context-key-1", "Persistence.encode_context_key", "Persistence.decode_context_key");
  "ContextTypes.snapshot", ("context-snapshot-1", "Persistence.encode_context_snapshot", "Persistence.decode_context_snapshot");
  "BoardClock.t", ("board-clock-1", "Persistence.encode_board_clock", "Persistence.decode_board_clock");
  "ChatgptArguments.arguments", ("chatgpt-arguments-1", "ChatgptArguments.encode", "Persistence.decode_chatgpt_arguments");
  "Titles.instruction", ("title-instruction-1", "Persistence.encode_title_instruction", "Persistence.decode_title_instruction");
  "Codec.settings_request", ("settings-request-1", "Persistence.encode_settings_request", "Persistence.decode_settings_request");
  "ConnectionGrants.Grants.t", ("connection-grants-1", "Persistence.encode_connection_grants", "Persistence.decode_connection_grants");
]

let fail reason = failwith ("Cannot derive stored state: " ^ reason)
let lookup env name =
  let longident = Longident.unflatten (String.split_on_char '.' name) |> Option.get in
  let _, value = Env.lookup_value ~use:false ~loc:Location.none longident env in
  value.val_type

let rec shape_text = function
  | Primitive name -> name
  | List item -> "list(" ^ shape_text item ^ ")"
  | Option item -> "option(" ^ shape_text item ^ ")"
  | Tuple items -> "(" ^ String.concat "," (List.map shape_text items) ^ ")"
  | Ref index -> "#" ^ string_of_int index

let order_named name values = List.sort (fun left right -> String.compare (name left) (name right)) values
let label field = Ident.name field.ld_id
let constructor case = Ident.name case.cd_id
let module_name path = match path with
  | Path.Pdot (owner, _) -> Path.name owner
  | _ -> fail ("unnamed module for " ^ Path.name path)

let derive env root =
  let indices = Hashtbl.create 128 and nodes = Hashtbl.create 128 in
  let register key build = match Hashtbl.find_opt indices key with
    | Some id -> Ref id
    | None ->
        let id = Hashtbl.length indices in
        Hashtbl.add indices key id;
        Hashtbl.add nodes id (build ());
        Ref id in
  let rec visit parameters ty = match get_desc ty with
    | Tvar _ -> (match List.assoc_opt (get_id ty) parameters with
        | Some shape -> shape
        | None -> fail "unbound type parameter")
    | Ttuple items -> Tuple (List.map (visit parameters) items)
    | Tconstr (path, arguments, _) ->
        let name = Path.name path in
        (try match List.assoc_opt name adapters, name, arguments with
         | Some (version, encode, _), _, [] -> register name (fun () ->
             match get_desc (lookup env encode) with
             | Tarrow (_, _, wire_type, _) -> Adapter (version, visit [] wire_type)
             | _ -> fail ("invalid adapter " ^ encode))
         | _, ("bool" | "char" | "string" | "unit"), [] -> Primitive name
         | _, ("Big_int_Z.big_int" | "Z.t"), [] -> Primitive "big_int"
         | _, "list", [item] -> List (visit parameters item)
         | _, "option", [item] -> Option (visit parameters item)
         | _ ->
             let arguments = List.map (visit parameters) arguments in
             let declaration = Env.find_type path env in
             let parameters = List.combine (List.map get_id declaration.type_params) arguments in
             let visit = visit parameters in
             let key = name ^ "[" ^ String.concat ";" (List.map shape_text arguments) ^ "]" in
             match declaration.type_kind, declaration.type_manifest with
             | Type_abstract, Some manifest -> visit manifest
             | Type_record (fields, _), _ -> register key (fun () ->
                 Record (module_name path, List.map (fun field -> label field, visit field.ld_type) (order_named label fields)))
             | Type_variant (cases, _), _ -> register key (fun () ->
                 Variant (module_name path, List.map (fun case ->
                   let items = match case.cd_args, case.cd_res with
                     | Cstr_tuple items, None -> items
                     | _ -> fail ("unsupported constructor " ^ name ^ "." ^ constructor case) in
                   constructor case, List.map visit items) (order_named constructor cases)))
             | _ -> fail ("opaque or non-data type " ^ name)
         with Failure message -> failwith (message ^ "\n  in " ^ name))
    | _ -> fail ("unsupported type " ^ Format.asprintf "%a" Printtyp.type_expr ty)
  in
  let root = visit [] root in
  root, Array.init (Hashtbl.length nodes) (Hashtbl.find nodes)

let variables items = List.mapi (fun index item -> "value" ^ string_of_int index, item) items
let tuple names = match names with [] -> "()" | [name] -> name | _ -> "(" ^ String.concat ", " names ^ ")"
let sequence = function [] -> "()" | values -> String.concat "; " values
let ctor owner name args = owner ^ "." ^ name ^ (if args = [] then "" else " " ^ tuple args)
let qualified owner name = owner ^ "." ^ name

let rec codec_name direction = function
  | Primitive name -> "Wire." ^ direction ^ "_" ^ name
  | List item -> "(Wire." ^ direction ^ "_list " ^ codec_name direction item ^ ")"
  | Option item -> "(Wire." ^ direction ^ "_option " ^ codec_name direction item ^ ")"
  | Ref index -> direction ^ "_" ^ string_of_int index
  | Tuple items ->
      let items = variables items in
      let pattern = tuple (List.map fst items) in
      if direction = "write" then
        "(fun output " ^ pattern ^ " -> " ^ sequence (List.map (fun (name, item) -> codec_name "write" item ^ " output " ^ name) items) ^ ")"
      else
        "(fun reader -> " ^ String.concat "" (List.map (fun (name, item) -> "let " ^ name ^ " = " ^ codec_name "read" item ^ " reader in ") items) ^ pattern ^ ")"

let conjunction = function [] -> "true" | tests -> String.concat " && " tests

let rec comparison = function
  | Primitive name -> "Wire.same_" ^ name
  | List item -> "(Wire.same_list " ^ comparison item ^ ")"
  | Option item -> "(Wire.same_option " ^ comparison item ^ ")"
  | Ref index -> "same_" ^ string_of_int index
  | Tuple items ->
      let left, right = List.mapi (fun index _ -> "left" ^ string_of_int index) items,
        List.mapi (fun index _ -> "right" ^ string_of_int index) items in
      "(fun " ^ tuple left ^ " " ^ tuple right ^ " -> " ^
      conjunction (List.map2 (fun item (a, b) -> comparison item ^ " " ^ a ^ " " ^ b)
        items (List.combine left right)) ^ ")"

let adapter_functions version =
  let _, (_, encode, decode) = List.find (fun (_, (candidate, _, _)) -> candidate = version) adapters in
  encode, decode

let write_body = function
  | Record (owner, fields) -> sequence (List.map (fun (name, item) -> codec_name "write" item ^ " output value." ^ qualified owner name) fields)
  | Variant (owner, cases) -> "match value with\n" ^ String.concat "\n" (List.mapi (fun index (name, items) ->
      let items = variables items in
      "  | " ^ ctor owner name (List.map fst items) ^ " -> " ^
      sequence (("Wire.write_length output " ^ string_of_int index) ::
        List.map (fun (name, item) -> codec_name "write" item ^ " output " ^ name) items)) cases)
  | Adapter (version, shape) -> let encode, _ = adapter_functions version in
      codec_name "write" shape ^ " output (" ^ encode ^ " value)"

let read_values items tail =
  String.concat "" (List.map (fun (name, item) -> "let " ^ name ^ " = " ^ codec_name "read" item ^ " reader in ") items) ^ tail
let read_body = function
  | Record (owner, fields) ->
      let items = variables (List.map snd fields) in
      let assignments = List.map2 (fun (field, _) (value, _) -> qualified owner field ^ " = " ^ value) fields items in
      read_values items ("{ " ^ String.concat "; " assignments ^ " }")
  | Variant (owner, cases) -> "match Wire.read_length reader with\n" ^ String.concat "\n" (List.mapi (fun index (name, items) ->
      let items = variables items in
      "  | " ^ string_of_int index ^ " -> " ^ read_values items (ctor owner name (List.map fst items))) cases)
      ^ "\n  (* DEFENSE: An unknown tag cannot select a constructor in this version. *)\n  | _ -> raise Wire.Invalid_state"
  | Adapter (version, shape) -> let _, decode = adapter_functions version in
      "match " ^ decode ^ " (" ^ codec_name "read" shape ^ " reader) with Some value -> value | None -> raise Wire.Invalid_state"

let same_body shape =
  let compare = match shape with
  | Record (owner, fields) -> conjunction (List.map (fun (name, item) ->
      let field = qualified owner name in comparison item ^ " left." ^ field ^ " right." ^ field) fields)
  | Variant (owner, cases) ->
      let paired (name, items) =
        let names prefix = List.mapi (fun index _ -> prefix ^ string_of_int index) items in
        let left = names "a" and right = names "b" in
        "| " ^ ctor owner name left ^ ", " ^ ctor owner name right ^ " -> " ^
        conjunction (List.map2 (fun item (a, b) -> comparison item ^ " " ^ a ^ " " ^ b)
          items (List.combine left right)) in
      "match left, right with " ^ String.concat " " (List.map paired cases) ^
      (if List.length cases = 1 then "" else " | _ -> false")
  | Adapter (version, shape) ->
      let encode, _ = adapter_functions version in
      comparison shape ^ " (" ^ encode ^ " left) (" ^ encode ^ " right)" in
  "left == right || (" ^ compare ^ ")"

let schema_text = function
  | Record (_, fields) -> "record " ^ String.concat "," (List.map (fun (name, item) -> name ^ ":" ^ shape_text item) fields)
  | Variant (_, cases) -> "variant " ^ String.concat "," (List.map (fun (name, items) -> name ^ shape_text (Tuple items)) cases)
  | Adapter (version, shape) -> "adapter " ^ version ^ " " ^ shape_text shape

let persisted_manifest roots nodes =
  let indices = Hashtbl.create 128 and pending = Queue.create () in
  let rec reference = function
    | Primitive _ as value -> value
    | List item -> List (reference item)
    | Option item -> Option (reference item)
    | Tuple items -> Tuple (List.map reference items)
    | Ref old ->
        match Hashtbl.find_opt indices old with
        | Some id -> Ref id
        | None ->
            let id = Hashtbl.length indices in
            Hashtbl.add indices old id;
            Queue.add (id, old) pending;
            Ref id
  in
  let shape = function
    | Record (owner, fields) -> Record (owner, List.map (fun (name, item) -> name, reference item) fields)
    | Variant (owner, cases) -> Variant (owner, List.map (fun (name, items) -> name, List.map reference items) cases)
    | Adapter (version, wire) -> Adapter (version, reference wire)
  in
  let roots = List.map (fun (name, item) -> name ^ " " ^ shape_text (reference item)) roots in
  let definitions = ref [] in
  while not (Queue.is_empty pending) do
    let id, previous = Queue.take pending in
    let definition = string_of_int id ^ " " ^ schema_text (shape nodes.(previous)) in
    definitions := definition :: !definitions
  done;
  roots @ List.rev !definitions

let write_file filename write =
  let output = open_out filename in
  Fun.protect ~finally:(fun () -> close_out output) (fun () -> write output)

let world_fields root nodes =
  match root with
  | Ref index -> (match nodes.(index) with
      | Record (owner, fields) -> owner, fields
      | _ -> fail "kernel world is not a record")
  | _ -> fail "kernel world has no record declaration"

let () =
  let directory = Sys.argv.(1) and zarith = Sys.argv.(2) in
  Clflags.include_dirs := [directory; zarith];
  Compmisc.init_path ();
  let env = Compmisc.initial_env () in
  let root, nodes = derive env (lookup env (Sys.argv.(3) ^ ".selvedge_kernel_initial")) in
  let owner, fields = world_fields root nodes in
  let task = match Array.to_list (Array.mapi (fun index node -> match node with
    | Record (_, fields) when List.mem_assoc "task_messages" fields -> Some (Ref index)
    | _ -> None) nodes) |> List.filter_map Fun.id with
    | [task] -> task
    | _ -> fail "kernel state must contain one task record declaration" in
  let task_owner, task_fields = world_fields task nodes in
  let history_field = "task_messages" in
  let _, history_fields = world_fields (List.assoc history_field task_fields) nodes in
  let history = List.assoc "pending" history_fields in
  let contract = List.assoc "task_contract" task_fields in
  let contract_field = qualified task_owner "task_contract" in
  let metadata = List.filter (fun (field, _) -> not (List.mem field [history_field; "task_contract"])) task_fields in
  let feature_owner, feature_fields = world_fields (List.assoc "world_features" fields) nodes in
  let compaction_owner, compaction_fields = world_fields (List.assoc "feature_compaction" feature_fields) nodes in
  let compaction_controls = List.remove_assoc "maintenance_entries" compaction_fields in
  let remote = List.assoc "feature_remote" feature_fields in
  let remote_owner, remote_fields = world_fields remote nodes in
  let remote_controls = List.remove_assoc "remote_receipts" remote_fields in
  let receipt = match List.assoc "remote_receipts" remote_fields with
    | List item -> item
    | _ -> fail "kernel remote receipts must be a list" in
  let receipt_owner, receipt_fields = world_fields receipt nodes in
  let receipt_key, receipt_payload = List.partition (fun (name, _) ->
    List.mem name ["remote_controller"; "remote_epoch"; "remote_request"]) receipt_fields in
  let graphs = List.assoc "feature_graphs" feature_fields in
  let graphs_owner, graphs_fields = world_fields graphs nodes in
  let graph = match List.assoc "graph_entries" graphs_fields with
    | List (Tuple [_; row]) -> row
    | _ -> fail "kernel graphs must have identified rows" in
  let _, project_fields = world_fields (List.assoc "world_project_registry" fields) nodes in
  let board_owner, board_fields = world_fields (List.assoc "feature_board" feature_fields) nodes in
  let _, workflow_fields = world_fields (List.assoc "feature_instances" feature_fields) nodes in
  let sparse_row slots =
    match slots with
    | Ref ref_id -> (match nodes.(ref_id) with
      | Variant (_, cases) -> (match List.assoc "Node" cases with
        | [_; Option row; _] -> row
        | _ -> fail "unexpected stored registry node")
      | _ -> fail "unexpected stored registry table")
    | _ -> fail "unexpected stored registry entries" in
  let dense_row registry =
    let _, registry_fields = world_fields registry nodes in
    sparse_row (List.assoc "entries" registry_fields) in
  let entities = [
    "project", dense_row (List.assoc "rows" project_fields);
    "card", dense_row (List.assoc "board_card_registry" board_fields);
    "workflow", dense_row (List.assoc "rows" workflow_fields);
    "work", dense_row (List.assoc "feature_works" feature_fields);
    "workflow_definition", dense_row (List.assoc "feature_workflows" feature_fields);
    "work_owner", Primitive "big_int";
    "compaction_entry", sparse_row (List.assoc "maintenance_entries" compaction_fields)
  ] in
  let title = match Array.to_list (Array.mapi (fun index node -> match node with
    | Variant (_, cases) when List.mem_assoc "TitlePending" cases -> Some (Ref index)
    | _ -> None) nodes) |> List.filter_map Fun.id with
    | [title] -> title
    | _ -> fail "kernel state must contain one title state declaration" in
  let shared_features = List.filter (fun (name, _) ->
    not (List.mem name ["feature_titles"; "feature_instances"; "feature_board"; "feature_works";
      "feature_workflows"; "feature_task_owners"; "feature_compaction"; "feature_remote"])) feature_fields in
  let board_metadata = List.remove_assoc "board_card_registry" board_fields in
  let feature_prefix = qualified owner "world_features" ^ "." in
  let board_prefix = feature_prefix ^ qualified feature_owner "feature_board" ^ "." in
  let compaction_prefix = feature_prefix ^ qualified feature_owner "feature_compaction" ^ "." in
  let remote_path = feature_prefix ^ qualified feature_owner "feature_remote" in
  let shared = List.filter (fun (name, _) ->
    not (List.mem name ["world_task_registry"; "world_project_registry"; "world_sequence"; "world_features"])) fields in
  let sections = List.map (fun (name, shape) -> qualified owner name, shape) shared
    @ List.map (fun (name, shape) -> feature_prefix ^ qualified feature_owner name, shape) shared_features
    @ List.map (fun (name, shape) -> board_prefix ^ qualified board_owner name, shape) board_metadata
    @ List.map (fun (name, shape) -> remote_path ^ "." ^ qualified remote_owner name, shape) remote_controls
    @ List.map (fun (name, shape) -> compaction_prefix ^ qualified compaction_owner name, shape) compaction_controls in
  write_file (Filename.concat directory "state-shape.txt") (fun output ->
    let roots = List.map (fun (name, shape) -> "task metadata " ^ name, shape) metadata
      @ ["task contract", contract; "task history", history; "task title", title;
         "receipt key", Tuple (List.map snd receipt_key);
         "receipt payload", Tuple (List.map snd receipt_payload)]
      @ List.map (fun (name, shape) -> "section " ^ name, shape) sections
      @ List.map (fun (name, shape) -> "entity " ^ name, shape) entities in
    Printf.fprintf output "selvedge-state-wire-6\nordered task history prefixes\n";
    List.iter (Printf.fprintf output "%s\n") (persisted_manifest roots nodes));
  write_file (Filename.concat directory "stored_state.ml") (fun output ->
    Printf.fprintf output "(* Generated from the extracted kernel world. *)\nmodule Wire = State_wire\n";
    let emit direction arguments body = Array.iteri (fun index node ->
      Printf.fprintf output "%s %s_%d %s = %s\n" (if index = 0 then "let rec" else "and") direction index arguments (body node)) nodes in
    emit "write" "output value" write_body;
    emit "read" "reader" read_body;
    emit "same" "left right" same_body;
    Printf.fprintf output "let same_world = %s\nlet same_task = %s\n" (comparison root) (comparison task);
    Printf.fprintf output "let task_messages value = value.%s\n" (qualified task_owner history_field);
    Printf.fprintf output "let encode write value = let output = Buffer.create 4_096 in write output value; Buffer.contents output\n";
    Printf.fprintf output "let decode_exn read bytes =\n  let reader = Wire.start bytes in\n  let value = read reader in\n  (* DEFENSE: Trailing bytes cannot belong to the stored record. *)\n  if Wire.remaining reader = 0 then value else raise Wire.Invalid_state\n";
    Printf.fprintf output "let encode_task_metadata = encode (fun output value -> %s)\n"
      (write_body (Record (task_owner, metadata)));
    Printf.fprintf output "let same_task_contract left right = %s left.%s right.%s\n"
      (comparison contract) contract_field contract_field;
    Printf.fprintf output "let encode_task_contract = encode (fun output value -> %s output value.%s)\n"
      (codec_name "write" contract) contract_field;
    Printf.fprintf output "let decode_task_contract_exn = decode_exn %s\n" (codec_name "read" contract);
    Printf.fprintf output "let encode_history = encode %s\nlet decode_history_exn = decode_exn %s\n"
      (codec_name "write" history) (codec_name "read" history);
    Printf.fprintf output "let encode_title = encode %s\nlet decode_title_exn = decode_exn %s\n"
      (codec_name "write" title) (codec_name "read" title);
    List.iter (fun (name, shape) ->
      Printf.fprintf output
        "let encode_%s = encode %s\nlet read_%s = %s\nlet decode_%s_exn = decode_exn read_%s\n"
        name (codec_name "write" shape) name (codec_name "read" shape) name name) entities;
    let policy = List.assoc "maintenance_policy" compaction_controls in
    Printf.fprintf output "let read_compaction_policy = %s\nlet encode_compaction_policy = encode %s\n"
      (codec_name "read" policy) (codec_name "write" policy);
    Printf.fprintf output "let read_graph = %s\nlet encode_graphs next entries = encode %s { %s = next; %s = entries }\n"
      (codec_name "read" graph) (codec_name "write" graphs) (qualified graphs_owner "graph_next")
      (qualified graphs_owner "graph_entries");
    Printf.fprintf output "let read_remote = %s\n" (codec_name "read" remote);
    Printf.fprintf output "let remote_receipts state = state.%s\nlet world_receipts value = remote_receipts value.%s\n"
      (qualified remote_owner "remote_receipts") remote_path;
    Printf.fprintf output "let encode_remote_controls value = [ %s ]\n"
      (String.concat "; " (List.map (fun (name, shape) ->
        "encode " ^ codec_name "write" shape ^ " value." ^ qualified remote_owner name) remote_controls));
    let receipt_parts name fields =
      Printf.fprintf output "let encode_receipt_%s = encode (fun output value -> %s)\n"
        name (write_body (Record (receipt_owner, fields)));
      Printf.fprintf output "let decode_receipt_%s = decode_exn %s\n" name
        (codec_name "read" (Tuple (List.map snd fields))) in
    receipt_parts "key" receipt_key;
    receipt_parts "payload" receipt_payload;
    let field_names fields = tuple (List.map fst fields) in
    Printf.fprintf output "let decode_receipt_exn key data =\n  let %s = decode_receipt_key key in\n  let %s = decode_receipt_payload data in\n  { %s }\n"
      (field_names receipt_key) (field_names receipt_payload)
      (String.concat "; " (List.map (fun (name, _) -> qualified receipt_owner name ^ " = " ^ name) receipt_fields));
    let items = variables (List.map snd metadata) in
    let assignments = List.map2 (fun (field, _) (name, _) -> qualified task_owner field ^ " = " ^ name)
      metadata items in
    let assignments = (qualified task_owner history_field ^ " = history") ::
      (contract_field ^ " = contract") :: assignments in
    Printf.fprintf output "let decode_task_exn bytes contract history =\n  decode_exn (fun reader -> %s) bytes\n"
      (read_values items ("{ " ^ String.concat "; " assignments ^ " }"));
    Printf.fprintf output "let shared_writes before value =\n  let updates = ref [] in\n";
    List.iteri (fun id (name, shape) ->
      Printf.fprintf output
        "  (match before with Some previous when %s previous.%s value.%s -> ()\n   | _ -> updates := (%d, encode %s value.%s) :: !updates);\n"
        (comparison shape) name name id (codec_name "write" shape) name) sections;
    Printf.fprintf output "  List.rev !updates\n";
    Printf.fprintf output "let restore_exn sections ~sequence ~tasks ~titles ~projects ~cards ~workflows ~work_definitions ~workflow_definitions ~work_owners ~compaction_entries ~remote_receipts =\n";
    Printf.fprintf output "  (* DEFENSE: A truncated or additional section cannot reconstruct this world. *)\n";
    Printf.fprintf output "  if Array.length sections <> %d then raise Wire.Invalid_state;\n" (List.length sections);
    List.iteri (fun id (_, shape) -> Printf.fprintf output "  let value%d = decode_exn %s sections.(%d) in\n"
      id (codec_name "read" shape) id) sections;
    let assignments_for owner offset fields =
      List.mapi (fun index (name, _) -> Printf.sprintf "%s = value%d" (qualified owner name) (offset + index)) fields in
    let board_assignments = (qualified board_owner "board_card_registry" ^ " = cards") ::
      assignments_for board_owner (List.length shared + List.length shared_features) board_metadata in
    let board = "{ " ^ String.concat "; " board_assignments ^ " }" in
    let remote_assignments = (qualified remote_owner "remote_receipts" ^ " = remote_receipts") ::
      assignments_for remote_owner (List.length shared + List.length shared_features + List.length board_metadata) remote_controls in
    let remote = "{ " ^ String.concat "; " remote_assignments ^ " }" in
    let compaction_assignments = (qualified compaction_owner "maintenance_entries" ^ " = compaction_entries") ::
      assignments_for compaction_owner (List.length sections - List.length compaction_controls) compaction_controls in
    let compaction = "{ " ^ String.concat "; " compaction_assignments ^ " }" in
    let feature_assignments = (qualified feature_owner "feature_titles" ^ " = titles") ::
      (qualified feature_owner "feature_board" ^ " = " ^ board) ::
      (qualified feature_owner "feature_instances" ^ " = workflows") ::
      (qualified feature_owner "feature_works" ^ " = work_definitions") ::
      (qualified feature_owner "feature_workflows" ^ " = workflow_definitions") ::
      (qualified feature_owner "feature_task_owners" ^ " = work_owners") ::
      (qualified feature_owner "feature_compaction" ^ " = " ^ compaction) ::
      (qualified feature_owner "feature_remote" ^ " = " ^ remote) ::
      assignments_for feature_owner (List.length shared) shared_features in
    let features = "{ " ^ String.concat "; " feature_assignments ^ " }" in
    let assignments = (qualified owner "world_task_registry" ^ " = tasks") ::
      (qualified owner "world_project_registry" ^ " = projects") ::
      (qualified owner "world_sequence" ^ " = sequence") ::
      (qualified owner "world_features" ^ " = " ^ features) :: assignments_for owner 0 shared in
    Printf.fprintf output "  { %s }\n" (String.concat "; " assignments))
