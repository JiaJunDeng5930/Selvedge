open Js_of_ocaml

(* Native indexOf returns byte positions when both operands use the raw representation. *)
let index start query source =
  let available = Big_int_Z.big_int_of_int (String.length source) in
  if Big_int_Z.gt_big_int start available then None else
    let offset = Big_int_Z.int_of_big_int start in
    let found = Js.Unsafe.meth_call (Js.bytestring source) "indexOf"
      [|Js.Unsafe.inject (Js.bytestring query); Js.Unsafe.inject offset|] in
    if found < 0 then None else Some (Big_int_Z.big_int_of_int found)

let translate transform =
  let compile = Js.Unsafe.pure_js_expr {|
    (function (table) {
      const changed = [];
      for (let byte = 0; byte < table.length; byte++) {
        if (table[byte] !== String.fromCharCode(byte)) {
          changed.push("\\x" + byte.toString(16).padStart(2, "0"));
        }
      }
      if (changed.length === 0) return source => source;
      const pattern = new RegExp("[" + changed.join("") + "]", "g");
      const replace = character => table[character.charCodeAt(0)];
      return source => source.replace(pattern, replace);
    })
  |} in
  let table = Js.array (Array.init 256 (fun byte -> Js.bytestring (transform (Char.chr byte)))) in
  let replace = Js.Unsafe.fun_call compile [|Js.Unsafe.inject table|] in
  fun text -> Js.to_bytestring (Js.Unsafe.fun_call replace [|Js.Unsafe.inject (Js.bytestring text)|])

let split_separators separators =
  let compile = Js.Unsafe.pure_js_expr {|
    (function (separators) {
      const escaped = separators.map(byte => "\\x" + byte.toString(16).padStart(2, "0"));
      const pattern = new RegExp("([" + escaped.join("") + "])");
      return source => source.split(pattern);
    })
  |} in
  let separators = Js.array (Array.of_list (List.map Char.code separators)) in
  let split = Js.Unsafe.fun_call compile [|Js.Unsafe.inject separators|] in
  fun source ->
    let raw = Js.Unsafe.fun_call split [|Js.Unsafe.inject (Js.bytestring source)|] in
    let spans = Js.to_array raw in
    let last = Array.length spans - 1 in
    let rec collect offset pieces =
      if offset < 0 then pieces
      else
        let separator =
          if offset = last then None else Some (Js.to_bytestring spans.(offset + 1)).[0]
        in
        collect (offset - 2) ((Js.to_bytestring spans.(offset), separator) :: pieces)
    in
    collect last []

(* Gallina strings contain bytes. TextDecoder admits the same Unicode scalars
   and retains a leading BOM as ordinary text. ASCII needs no intermediate buffer. *)
let decode = Js.Unsafe.pure_js_expr {|
  (function () {
    const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
    const nonAscii = /[^\x00-\x7f]/;
    return source => {
      if (!nonAscii.test(source)) return source;
      const bytes = new Uint8Array(source.length);
      for (let offset = 0; offset < bytes.length; offset++) bytes[offset] = source.charCodeAt(offset);
      try {
        return decoder.decode(bytes);
      } catch (error) {
        // DEFENSE: TextDecoder rejects invalid UTF-8 at the admitted byte boundary.
        if (error instanceof TypeError) return null;
        throw error;
      }
    };
  })()
|}

let decoded source = Js.Opt.to_option (Js.Unsafe.fun_call decode [|Js.Unsafe.inject (Js.bytestring source)|])
let well_formed source = Option.is_some (decoded source)
let utf16_units source = Option.map (fun text ->
  Big_int_Z.big_int_of_int (Js.Unsafe.get text "length")) (decoded source)

let scalar_count source =
  let count = Js.Unsafe.pure_js_expr {|
    (function (text) {
      let scalars = text.length;
      for (let offset = 0; offset < text.length; offset++) {
        if ((text.charCodeAt(offset) & 0xfc00) === 0xdc00) scalars--;
      }
      return scalars;
    })
  |} in
  Option.map (fun text -> Big_int_Z.big_int_of_int (Js.Unsafe.fun_call count [|Js.Unsafe.inject text|]))
    (decoded source)

let chunks source =
  let split = Js.Unsafe.pure_js_expr {|
    (function (source, text) {
      const chunks = [];
      let nextByte = 0;
      for (let offset = 0; offset < text.length;) {
        const scalar = text.codePointAt(offset);
        const width = scalar < 0x80 ? 1 : scalar < 0x800 ? 2 : scalar < 0x10000 ? 3 : 4;
        chunks.push([scalar, source.slice(nextByte, nextByte + width)]);
        nextByte += width;
        offset += width === 4 ? 2 : 1;
      }
      return chunks;
    })
  |} in
  Option.map (fun text ->
    let rows = Js.Unsafe.fun_call split [|Js.Unsafe.inject (Js.bytestring source); Js.Unsafe.inject text|] in
    Array.fold_right (fun row chunks ->
      let scalar = Big_int_Z.big_int_of_int (Js.Unsafe.get row 0) in
      let bytes = Js.to_bytestring (Js.Unsafe.get row 1) in
      (scalar, bytes) :: chunks) (Js.to_array rows) []) (decoded source)
