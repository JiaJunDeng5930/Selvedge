module type Model = sig
  type json =
    | JNull
    | JBool of bool
    | JNumber of string
    | JString of string
    | JArray of json list
    | JObject of (string * json) list
  val selvedge_parse_json : string -> json option
  val selvedge_render_json : json -> string
  val selvedge_input_nesting : Big_int_Z.big_int
  val selvedge_input_nesting_error : string
  val selvedge_consume_input_nesting : Big_int_Z.big_int -> Big_int_Z.big_int option
end

module Make (M : Model) = struct
  let raise_input_exn name message =
    let module Js = Js_of_ocaml.Js in
    let error : Js.error Js.t = Js.Unsafe.new_obj
      (Js.Unsafe.get Js.Unsafe.global name) [| Js.Unsafe.inject (Js.string message) |] in
    Js.Js_error.raise_ (Js.Js_error.of_error error)

  let parse text =
    match M.selvedge_parse_json text with
    | Some value -> value
    (* DEFENSE: Public callers can supply malformed JSON text. The Gallina
       decoder decides admission; this boundary reports its rejection. *)
    | None -> raise_input_exn "TypeError" "Invalid domain JSON input"
  let stringify = M.selvedge_render_json

  (* Canonical JavaScript JSON values cross through constructors, never through
     the extracted runtime's private representation. Raw text still uses parse. *)
  let string_of_js_exn value =
    (* DEFENSE: JavaScript permits lone UTF-16 surrogates; conversion to UTF-8
       would otherwise replace a value that the Gallina JSON parser rejects. *)
    if Js_of_ocaml.Js.to_bool
         (Js_of_ocaml.Js.Unsafe.meth_call value "isWellFormed" [||])
    then Js_of_ocaml.Js.to_string value
    else raise_input_exn "TypeError" "Invalid domain JSON input"

  let number_of_text_exn text =
    (* DEFENSE: A structured caller may provide a malformed number token;
       the existing Gallina parser remains its lexical authority. *)
    match M.selvedge_parse_json (Js_of_ocaml.Js.to_string text) with
    | Some (M.JNumber _ as number) -> number
    | _ -> raise_input_exn "TypeError" "Invalid domain JSON input"

  let input_child nesting =
    match M.selvedge_consume_input_nesting nesting with
    | Some remaining -> remaining
    (* DEFENSE: Public structured callers can supply a value deeper than the admitted input budget. *)
    | None -> raise_input_exn "RangeError" M.selvedge_input_nesting_error

  let omitted value =
    match Js_of_ocaml.Js.to_string (Js_of_ocaml.Js.typeof value) with
    | "undefined" | "function" | "symbol" -> true
    | _ -> false

  let rec of_js_at_exn nesting value ~number_text ~object_cache =
    let child_nesting = input_child nesting in
    let child item = of_js_at_exn child_nesting item ~number_text ~object_cache in
    let module Js = Js_of_ocaml.Js in
    match Js.to_string (Js.typeof value) with
    | "string" -> M.JString (string_of_js_exn (Js.Unsafe.coerce value))
    | "boolean" -> M.JBool (Js.to_bool (Js.Unsafe.coerce value))
    | "number" | "bigint" ->
      (match Js.Optdef.to_option (number_text value) with
       | Some text -> number_of_text_exn text
       | None -> raise_input_exn "TypeError" "Invalid domain JSON input")
    | "object" ->
      if Js.Unsafe.strict_equals value Js.null then M.JNull
      else
        object_cache nesting value (fun () ->
         match Js.Optdef.to_option (number_text value) with
         | Some text -> number_of_text_exn text
         | None ->
           if Js.to_bool (Js.Unsafe.fun_call
               (Js.Unsafe.pure_js_expr "Array.isArray") [| value |]) then
             M.JArray (Array.fold_right (fun item items ->
               (if omitted item then child (Js.Unsafe.inject Js.null) else child item) :: items)
               (Js.to_array (Js.Unsafe.coerce value)) [])
           else
             M.JObject (Array.fold_right (fun key fields ->
               let item = Js.Unsafe.get value key in
               if omitted item then fields else (string_of_js_exn key, child item) :: fields)
               (Js.to_array (Js.object_keys (Js.Unsafe.coerce value))) []))
    (* DEFENSE: Omitted values have no top-level JSON representation. *)
    | _ -> raise_input_exn "TypeError" "Invalid domain JSON input"
  let of_js_exn value ~number_text =
    of_js_at_exn M.selvedge_input_nesting value ~number_text ~object_cache:(fun _ _ read -> read ())

  let utf8_decoder =
    let module Js = Js_of_ocaml.Js in
    Js.Unsafe.new_obj (Js.Unsafe.get Js.Unsafe.global "TextDecoder")
      [| Js.Unsafe.inject (Js.string "utf-8");
         Js.Unsafe.inject (Js.Unsafe.obj [| "ignoreBOM", Js.Unsafe.inject Js._true |]) |]

  let utf8_to_js value =
    let module Js = Js_of_ocaml.Js in
    let bytes = Js_of_ocaml.Typed_array.Bytes.to_uint8Array (Bytes.unsafe_of_string value) in
    Js.Unsafe.meth_call utf8_decoder "decode" [| Js.Unsafe.inject bytes |]

  let js_array_map transform values =
    let result = Js_of_ocaml.Js.array [||] in
    List.iteri (fun index value ->
      Js_of_ocaml.Js.array_set result index (transform value)) values;
    result

  let rec to_js number value =
    let module Js = Js_of_ocaml.Js in
    match value with
    | M.JNull -> Js.Unsafe.inject Js.null
    | M.JBool value -> Js.Unsafe.inject (Js.bool value)
    | M.JNumber token -> Js.Unsafe.fun_call number [| Js.Unsafe.inject (Js.string token) |]
    | M.JString value -> utf8_to_js value
    | M.JArray values ->
      Js.Unsafe.inject (js_array_map (to_js number) values)
    | M.JObject fields ->
      (* fromEntries creates own data properties, including "__proto__". *)
      let entry (key, value) = Js.array [| utf8_to_js key; to_js number value |] in
      Js.Unsafe.fun_call (Js.Unsafe.pure_js_expr "Object.fromEntries")
        [| Js.Unsafe.inject (js_array_map entry fields) |]

  (* An immutable JSON object can retain its decoded form at the same depth.
     Bind the cache to one input family and one numeric interpretation. *)
  let immutable_object_cache () =
    let module Js = Js_of_ocaml.Js in
    let table = Js.Unsafe.new_obj (Js.Unsafe.pure_js_expr "WeakMap") [||] in
    fun nesting value read ->
      let remaining = Big_int_Z.int_of_big_int nesting in
      match Js.Optdef.to_option (Js.Unsafe.meth_call table "get" [| value |]) with
      | Some (depth, cached) when depth = remaining -> cached
      | _ ->
          let decoded = read () in
          ignore (Js.Unsafe.meth_call table "set" [| value; Js.Unsafe.inject (remaining, decoded) |]);
          decoded

  let immutable_value_decoder () =
    let object_cache = immutable_object_cache () in
    fun nesting value ~number_text ->
      of_js_at_exn nesting value ~number_text ~object_cache

end
