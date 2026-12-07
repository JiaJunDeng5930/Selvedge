From Stdlib Require Import List NArith ZArith OrdersEx.
From Selvedge.Foundation Require ByteStrings Json Numbers TextJson TextMetrics Utf8.
From Stdlib Require Export Extraction ExtrOcamlBasic ExtrOcamlNativeString ExtrOcamlNatBigInt ExtrOcamlZBigInt.
Extraction Language OCaml.
(* Extracted modules must not shadow native modules used by string mappings. *)
Extraction Blacklist String List.
Extract Constant ByteStrings.split_separators => "Byte_strings.split_separators".
Extract Constant TextJson.translate_bytes => "Byte_strings.translate".
(* Repeated frame checks can share a history array. Retain the size only as
   long as the immutable list is reachable, and count short rows directly. *)
Extract Constant TextJson.reuse_array_size =>
 "(let module Js = Js_of_ocaml.Js in
   let sizes = Js.Unsafe.new_obj (Js.Unsafe.pure_js_expr ""WeakMap"") [||] in
   fun values measure -> match values with
   | _ :: _ :: _ :: _ :: _ :: _ :: _ :: _ :: _ ->
       let key = Js.Unsafe.inject values in
       (match Js.Optdef.to_option (Js.Unsafe.meth_call sizes ""get"" [| key |]) with
        | Some bytes -> bytes
        | None -> let bytes = measure () in
          ignore (Js.Unsafe.meth_call sizes ""set"" [| key; Js.Unsafe.inject bytes |]); bytes)
   | _ -> measure ())".
Extract Constant TextJson.utf8_count => "Byte_strings.scalar_count".
Extract Constant TextMetrics.utf16_units => "Byte_strings.utf16_units".
Extract Constant Utf8.chunks => "Byte_strings.chunks".
Extract Constant Utf8.scalar_count => "Byte_strings.scalar_count".
Extract Constant Utf8.well_formed => "Byte_strings.well_formed".
Extract Constant Json.same_reference => "(==)".
Extract Constant Json.shared_value => "(==)".
Extract Constant Json.reuse_observation =>
 "(fun observe ->
   let cached = ref None in fun source ->
   match !cached with
   | Some (prior, result) when prior == source -> result
   | _ -> let result = observe source in cached := Some (source, result); result)".
Extract Constant Json.reuse_projection =>
 "(fun observe advance ->
   let cached = ref None in fun source ->
   match !cached with
   | Some (prior, result) when prior == source -> result
   | previous ->
       let result = match previous with
         | None -> observe source
         | Some (prior, result) -> advance prior source result in
       cached := Some (source, result); result)".
Extract Constant Json.reuse_transition =>
 "(fun observe ->
   let module Js = Js_of_ocaml.Js in
   let cache = Js.Unsafe.new_obj (Js.Unsafe.pure_js_expr ""WeakMap"") [||] in
   fun before after advance ->
   let prior = match Js.Optdef.to_option
     (Js.Unsafe.meth_call cache ""get"" [| Js.Unsafe.inject before |]) with
     | Some projection -> projection
     | None -> observe before in
   let projection, result = advance prior in
   ignore (Js.Unsafe.meth_call cache ""set"" [| Js.Unsafe.inject after; Js.Unsafe.inject projection |]);
   result)".

(* Native strings report their byte length without recursively copying suffixes.
   Convert that representable native length to the exact extracted nat. *)
Extract Constant String.length => "(fun s -> Big_int_Z.big_int_of_int (Stdlib.String.length s))".
Extract Constant String.index => "Byte_strings.index".
(* The extracted number is already arbitrary-precision. Format it directly
   instead of reconstructing the inductive binary and decimal digits. *)
Extract Constant Numbers.show_natural => "Big_int_Z.string_of_big_int".
(* Ordered control keys compare lexicographically by byte in both runtimes.
   Native comparison avoids allocating the two suffixes for each common byte. *)
Extract Constant String.compare => "(fun a b -> let order = Stdlib.String.compare a b in if order = 0 then Eq else if order < 0 then Lt else Gt)".
Extract Constant OrdersEx.String_as_OT.compare =>
 "(fun a b -> let order = Stdlib.String.compare a b in if order = 0 then Eq else if order < 0 then Lt else Gt)".
(* Native tail traversal avoids a frame per cell; every increment remains an
   arbitrary-precision natural rather than a machine-integer accumulator. *)
Extract Constant List.length => "(fun xs -> Stdlib.List.fold_left (fun count _ -> Big_int_Z.succ_big_int count) Big_int_Z.zero_big_int xs)".
(* The extracted inductive reverse appends at every step. The native version
   accumulates the reversed list in one tail traversal. *)
Extract Constant List.rev => "Stdlib.List.rev".
(* A right fold retains one JavaScript frame per cell in both the extracted
   and native definitions. Traverse the reversed input with a tail fold. *)
Extract Constant List.fold_right =>
 "(fun combine initial values -> Stdlib.List.fold_left (fun result value -> combine value result) initial (Stdlib.List.rev values))".
Extract Constant List.partition => "Stdlib.List.partition".
Extract Constant List.filter => "Stdlib.List.filter".
Extract Constant List.app =>
 "(fun left right -> Stdlib.List.rev_append (Stdlib.List.rev left) right)".
Extract Constant List.map =>
 "(fun transform values -> Stdlib.List.rev (Stdlib.List.rev_map transform values))".
Extract Constant List.flat_map =>
 "(fun expand values -> Stdlib.List.rev (Stdlib.List.fold_left (fun reversed value -> Stdlib.List.rev_append (expand value) reversed) [] values))".
(** Peano elimination overflowed the JS stack on ordinary surrogate escapes.
    These standard arbitrary-precision representations preserve natural and
    signed integer values; no machine-integer bounds are assumed. *)
Extract Constant N.of_nat => "(fun n -> n)".
Extract Constant N.to_nat => "(fun n -> n)".
Extract Constant Pos.of_succ_nat => "Big_int_Z.succ_big_int".
Extract Constant Pos.to_nat => "(fun n -> n)".
Extract Constant Z.of_nat => "(fun n -> n)".
Extract Constant Z.to_nat => "(fun n -> Big_int_Z.max_big_int Big_int_Z.zero_big_int n)".
Extract Constant Nat.div => "(fun n d -> if Big_int_Z.sign_big_int d = 0 then Big_int_Z.zero_big_int else Big_int_Z.div_big_int n d)".
Extract Constant Nat.modulo => "(fun n d -> if Big_int_Z.sign_big_int d = 0 then n else Big_int_Z.mod_big_int n d)".
(* Layout uses thousandths of pixels. Peano min/max repeatedly traversed those
   magnitudes during rendering and blocked native browser input delivery. *)
Extract Constant Nat.min => "Big_int_Z.min_big_int".
Extract Constant Nat.max => "Big_int_Z.max_big_int".
(* Decimal natural admission reaches Init.Nat.tail_mul through of_uint_acc;
   its repeated successor loop also blocked these same browser actions. *)
Extract Constant Init.Nat.tail_mul => "Big_int_Z.mult_big_int".

(* Gallina substring clips both bounds to the available byte string. Clip exact
   natural indices before converting these representable native bounds. *)
Extract Constant String.substring => "(fun start count text -> let length = Stdlib.String.length text in if Big_int_Z.ge_big_int start (Big_int_Z.big_int_of_int length) then Stdlib.String.empty else let offset = Big_int_Z.int_of_big_int start in let available = length - offset in let clipped = Big_int_Z.min_big_int count (Big_int_Z.big_int_of_int available) in Stdlib.String.sub text offset (Big_int_Z.int_of_big_int clipped))".

(* Native byte conversions avoid eight arbitrary-precision bit steps
   on every UTF-8 byte while retaining the standard eight-bit modulo semantics. *)
Extract Constant Ascii.nat_of_ascii => "(fun c -> Big_int_Z.big_int_of_int (Stdlib.Char.code c))".
Extract Constant Ascii.ascii_of_nat => "(fun n -> Stdlib.Char.chr (Big_int_Z.int_of_big_int (Big_int_Z.mod_big_int n (Big_int_Z.big_int_of_int 256))))".
