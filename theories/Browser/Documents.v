From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers Utf8.
From Selvedge.Kernel Require Import Conversation Streams OutputClassification.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity Origin CodeSource.
From Selvedge.Interaction Require HistoryWindow.
From Selvedge.Browser Require HistoryReader.
From Selvedge.Browser Require Import DocumentState DocumentPublication.
From Selvedge.Interaction.Interactive Require Import Types.
From Selvedge.Interaction.Interactive Require Bounds.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.

Record document := Document { viewer:N; provenance:output_origin; markdown:string; complete:bool }.
Definition key namespace doc := content_key namespace (viewer doc) (provenance doc).
Definition code_identity namespace doc ordinal := CodeSource.CodeIdentity
 (CodeSource.Generated namespace (viewer doc) (provenance doc) (complete doc)) ordinal.
Definition document_lifetimes := DocumentState.retention_documents.
Definition discarded_outputs := DocumentState.retention_discarded.
Definition with_document_lifetimes values r :=
 Retention (retention_namespace r) (retention_next_epoch r) values (retention_discarded r).

Definition history_document viewing message:option document:=
 if Selvedge.Kernel.Domain.json_message_assistant message then
  origin<-bind(field "origin" message)decode_origin;;body<-Conversation.json_message_text message;;
  if interactive_origin origin then Some(Document viewing origin body true)else None
 else None.

Definition selected_history_documents viewing world (select : document -> bool) :=
 match find_task viewing world with None=>[]|Some task=>
  fold_right (fun message rest => match history_document viewing message with
   | Some doc => if select doc then doc :: rest else rest
   | None => rest end) [] (items "history" task) end.
Definition history_documents viewing world := selected_history_documents viewing world (fun _ => true).

(* The physical parser reports a contiguous info string from the opening
   fence. A completed source without the marker has no authored state to keep. *)
Definition may_host_interactive_fence source :=
 match String.index 0 OutputClassification.interactive_markdown_language source with
 | Some _ => true | None => false end.
Definition needs_completion (open : list document_lifetime) (doc : document) :=
 existsb (fun stamp => N.eqb (viewer doc) (document_viewer stamp) &&
   same_origin (provenance doc) (document_origin stamp)) open.
Definition retain_completed_source stamp :=
 match document_ending stamp with
 | Types.Complete => may_host_interactive_fence (document_source stamp)
 | Types.Open | Types.Interrupted => true end.

Definition live_documents_with_previews viewing observation previews :=
 flat_map (fun output=>if N.eqb (Streams.output_task output) viewing then
   match find_task viewing (context_world observation) with
   | None=>[]
   | Some task=>match bind (field "model_pending" task) (fun pending=>bind (string_field "mode" pending) decode_mode) with
     | None=>[]
     | Some mode=>map (fun '(part,text)=>Document viewing
         (OutputOrigin (Streams.output_task output) (Streams.output_operation output) part mode) text false)
         (Streams.output_parts output) end end else []) previews.
Definition documents_for_with_previews viewing observation previews :=
 history_documents viewing (context_world observation) ++ live_documents_with_previews viewing observation previews.
Definition documents_for viewing observation :=
 documents_for_with_previews viewing observation
   (match current_task_preview observation viewing with Some preview=>[preview]|None=>[] end).
Definition authoritative_documents observation :=
 if valid_namespace (context_namespace observation)
 then let previews:=current_previews observation in
      filter (fun doc=>interactive_origin (provenance doc))
        (flat_map (fun viewing=>documents_for_with_previews viewing observation previews) (visible_tasks observation))
 else [].
Definition stamp_in_namespace namespace stamp:=
 valid_namespace namespace&&interactive_origin(document_origin stamp)&&
 String.eqb namespace (document_namespace stamp).

Definition stamp_is_current_in observation documents stamp :=
 String.eqb (context_namespace observation) (document_namespace stamp) &&
 existsb (fun doc=>N.eqb (viewer doc) (document_viewer stamp) &&
   same_origin (provenance doc) (document_origin stamp)) documents.
Definition stamp_is_current observation stamp :=
 stamp_is_current_in observation (documents_for (document_viewer stamp) observation) stamp.
Definition unfinished_stamp observation stamp :=
 match document_ending stamp with
 | Types.Complete=>false
 | _=>stamp_in_namespace (context_namespace observation) stamp
 end.
Definition retained_stamps observation r :=
 let viewers:=visible_tasks observation in
 filter (fun stamp=>unfinished_stamp observation stamp &&
   existsb (N.eqb (document_viewer stamp)) viewers && negb (stamp_is_current observation stamp))
   (document_lifetimes r).
Definition task_retained_stamps observation r viewing :=
 let stamps:=filter (fun stamp=>N.eqb (document_viewer stamp) viewing &&
   match document_ending stamp with
   |Types.Open=>String.eqb (context_namespace observation) (document_namespace stamp)
   |_=>unfinished_stamp observation stamp end)
   (document_lifetimes r) in
 match stamps with []=>[]|_=>let current:=documents_for viewing observation in
   filter (fun stamp=>negb (stamp_is_current_in observation current stamp)) stamps end.
Definition visible_documents observation r := authoritative_documents observation ++
 map (fun stamp=>Document (document_viewer stamp) (document_origin stamp) (document_source stamp) false)
   (filter (fun stamp=>negb (document_archived stamp)) (retained_stamps observation r)).
Definition update_stamp source ending archived revealed observed fences stamp:=
 DocumentLifetime(document_namespace stamp)(document_viewer stamp)(document_origin stamp)(document_epoch stamp)
  source ending archived revealed observed fences.

Definition same_ending left right:=match left,right with
 |Types.Open,Types.Open|Types.Complete,Types.Complete|Types.Interrupted,Types.Interrupted=>true|_,_=>false end.

Definition continuous_document prior doc:=
 String.prefix(document_source prior)(markdown doc)&&
 (same_ending(document_ending prior)Types.Open||String.eqb(document_source prior)(markdown doc)).
Definition document_stamp namespace doc s :=
 DocumentMap.find (key namespace doc) (document_index (document_lifetimes s)).

Definition remember_lifetime namespace doc epoch prior :=
 let ending:=if complete doc then Types.Complete else Types.Open in
 let new_lifetime := fun _ =>
   (N.succ epoch,DocumentLifetime namespace(viewer doc)(provenance doc)epoch(markdown doc)ending false false 0[]) in
 match prior with
 |Some previous=>if continuous_document previous doc then
   (epoch,update_stamp(markdown doc)ending false false(document_observed_prefix previous)(document_observations previous)previous)
  else new_lifetime tt
 |None=>new_lifetime tt
 end.

Definition remember_document namespace doc s :=
 let identity:=key namespace doc in
 let '(next_epoch,stamp):=remember_lifetime namespace doc (retention_next_epoch s) (document_stamp namespace doc s) in
 Retention namespace next_epoch (stamp::filter(fun old=>negb(String.eqb identity(document_identity old)))(document_lifetimes s)) (discarded_outputs s).

Definition remember_indexed namespace '(epoch,index,recent) doc :=
 let identity := key namespace doc in
 let '(next_epoch,stamp) := remember_lifetime namespace doc epoch (DocumentMap.find identity index) in
 (next_epoch,DocumentMap.add identity stamp index,identity::recent).

Definition take_remembered (state:list document_lifetime * DocumentMap.t document_lifetime) (identity:string) :=
 let '(values,index) := state in
 match DocumentMap.find identity index with
 |None=>(values,index)
 |Some stamp=>(stamp::values,DocumentMap.remove identity index)
 end.

(* Synchronizing a history visits its lifetimes by key. Keep the most recently
   observed occurrence of each key before the lifetimes outside this batch. *)
Definition remember_documents namespace docs s :=
 match docs with
 | []=>s
 | _=>
   let previous := document_lifetimes s in
   let '(epoch,index,recent) := fold_left (remember_indexed namespace) docs
     (retention_next_epoch s,document_index previous,[]) in
   let '(remembered,untouched) := fold_left take_remembered recent ([],index) in
   Retention namespace epoch
     (List.rev_append remembered
       (filter (fun stamp=>DocumentMap.mem (document_identity stamp) untouched) previous))
     (discarded_outputs s)
 end.
Definition pending_stamp world stamp:=
 let origin:=document_origin stamp in
 match find_task(producer origin)world with None=>false|Some task=>
  match field "model_pending" task with None=>false|Some pending=>
   match natural_field "operation_id" pending,bind(string_field "mode" pending)decode_mode with
   |Some operation,Some mode=>same_origin origin(OutputOrigin(producer origin)operation(part origin)mode)
   |_,_=>false end end end.

(** Absence from a page is inconclusive. A reply that has left the live
    stream can finish anywhere in this producer's committed history. *)
Definition output_key stamp :=
 let origin := document_origin stamp in
 HistoryWindow.output_key (operation origin) (part origin).
Definition output_receipt world stamp :=
 if N.eqb (producer (document_origin stamp)) (document_viewer stamp) then
   row <- find_task (document_viewer stamp) world;;
   answer <- find (fun receipt => String.eqb (text "output" receipt) (output_key stamp))
     (items "history_outputs" row);;
   bool_field "committed" answer
 else None.
Definition absent_from_history world stamp :=
 match output_receipt world stamp with
 | Some committed => negb committed
 | None => match find_task (document_viewer stamp) world with
   | Some row => HistoryWindow.available row && N.eqb (HistoryWindow.start row) 0 && HistoryWindow.at_end row
   | None => false end end.
Definition awaiting_receipt world stamp :=
 match document_ending stamp with
 | Types.Open => interactive_origin (document_origin stamp) &&
   N.eqb (producer (document_origin stamp)) (document_viewer stamp) &&
   negb (pending_stamp world stamp) &&
   match output_receipt world stamp with None => true | Some _ => false end
 | _ => false end.
Definition retain_after_read world stamp :=
 match document_ending stamp with
 | Types.Open => negb (value_or false (output_receipt world stamp))
 | _ => retain_completed_source stamp end.
(** Plain Markdown needs its last visible prefix only until the reader
    observes the committed records. It never owns a fence or an archive. *)
Definition retain_for_reader observation stamp :=
 let world:=context_world observation in
 if interactive_origin (document_origin stamp) then retain_after_read world stamp else
 let task:=document_viewer stamp in
 existsb (N.eqb task) (visible_tasks observation) &&
 (pending_stamp world stamp ||
   match find_task task world with
   |Some row=>N.ltb (HistoryReader.observed row (HistoryWindow.known row)) (HistoryWindow.cursor row)
   |None=>false end).
Definition interrupt_document observation lagged stamp :=
 if same_ending (document_ending stamp) Types.Open && stamp_in_namespace (context_namespace observation) stamp &&
    context_connected observation && negb lagged && negb (pending_stamp (context_world observation) stamp) &&
    absent_from_history (context_world observation) stamp && negb (stamp_is_current observation stamp) then
   Some (update_stamp (document_source stamp) Types.Interrupted (document_archived stamp) (document_revealed stamp)
    (document_observed_prefix stamp) (document_observations stamp) stamp)
 else None.
Definition mark_interrupted observation lagged stamp :=
 value_or stamp (interrupt_document observation lagged stamp).
Definition count_for task counts:nat:=
 match find(fun entry=>N.eqb task(fst entry))counts with Some entry=>snd entry|None=>0 end.

Definition increment_count task counts:=
 (task,S(count_for task counts))::filter(fun entry=>negb(N.eqb task(fst entry)))counts.

Definition archive_stamp stamp:=update_stamp(document_source stamp)(document_ending stamp)true false
 (document_observed_prefix stamp)(document_observations stamp)stamp.

Fixpoint bound_interrupted_acc stamps counts total kept:=match stamps with
 |[]=>kept|stamp::rest=>
  if same_ending(document_ending stamp)Types.Interrupted&&negb(document_archived stamp)then
   if Nat.ltb total Bounds.retained_per_session&&Nat.ltb(count_for(document_viewer stamp)counts)Bounds.retained_per_task
   then bound_interrupted_acc rest (increment_count (document_viewer stamp) counts) (S total) (stamp::kept)
   else bound_interrupted_acc rest counts total (archive_stamp stamp::kept)
  else bound_interrupted_acc rest counts total (stamp::kept) end.
Definition bound_interrupted stamps counts total :=
 List.rev_append (bound_interrupted_acc stamps counts total []) [].

Definition newer_stamp left right:=
 N.ltb(operation(document_origin right))(operation(document_origin left))||
 (N.eqb(operation(document_origin right))(operation(document_origin left))&&N.ltb(part(document_origin right))(part(document_origin left))).

Fixpoint insert_newest stamp stamps:=match stamps with
 |[]=>[stamp]|old::rest=>if newer_stamp stamp old then stamp::stamps else old::insert_newest stamp rest end.

Definition newest stamps:=fold_right insert_newest[]stamps.

Definition retention_order stamps:=
 let '(retained,current):=partition(fun stamp=>same_ending(document_ending stamp)Types.Interrupted)stamps in
 current++newest retained.

Fixpoint trim_archives_acc stamps (bytes:nat) (kept:list document_lifetime) (discarded:list N) :=
 match stamps with
 |[] => (kept,discarded)|stamp::rest=>
  if document_archived stamp then
   let size:=Utf8.byte_length(document_source stamp)in
   if Nat.leb(Nat.add bytes size)Bounds.retained_source_bytes then
    trim_archives_acc rest (Nat.add bytes size) (stamp::kept) discarded
   else trim_archives_acc rest bytes kept (document_viewer stamp::discarded)
  else trim_archives_acc rest bytes (stamp::kept) discarded end.
Definition trim_archives stamps bytes :=
 let '(kept,discarded) := trim_archives_acc stamps bytes [] [] in
 (List.rev_append kept [],List.rev_append discarded []).

Definition add_discarded task counts:=
 let previous:=match find(fun entry=>N.eqb task(fst entry))counts with Some entry=>snd entry|None=>0 end in
 (task,N.succ previous)::filter(fun entry=>negb(N.eqb task(fst entry)))counts.

Definition discarded_count task r:=
 match find(fun entry=>N.eqb task(fst entry))(discarded_outputs r)with
 |Some entry=>snd entry|None=>0 end.
Definition clear_discarded task r:=
 Retention (retention_namespace r) (retention_next_epoch r) (document_lifetimes r)
  (filter(fun entry=>negb(N.eqb task(fst entry)))(discarded_outputs r)).

Definition scoped_retention namespace world r :=
 if String.eqb namespace (retention_namespace r) then
   with_document_lifetimes (filter (fun stamp=>match find_task (document_viewer stamp) world with
     None=>false|Some _=>true end) (document_lifetimes r)) r
 else Retention namespace (retention_next_epoch r) [] [].
Definition limit_retained_documents next ended :=
 let '(kept,discarded):=trim_archives (bound_interrupted (retention_order ended) [] 0) 0 in
 Retention (retention_namespace next) (retention_next_epoch next) kept
   (fold_left (fun counts task=>add_discarded task counts) discarded (discarded_outputs next)).
Definition synchronize_documents observation lagged r :=
 let namespace:=context_namespace observation in
 let r:=scoped_retention namespace (context_world observation) r in
 let previews:=current_previews observation in
 let unfinished:=filter (fun stamp => unfinished_stamp observation stamp) (document_lifetimes r) in
 let open := filter (fun stamp => same_ending (document_ending stamp) Types.Open) unfinished in
 let relevant doc := if may_host_interactive_fence (markdown doc) then true else needs_completion open doc in
 let docs:=if valid_namespace namespace then
   flat_map (fun viewing=>selected_history_documents viewing (context_world observation) relevant ++
     live_documents_with_previews viewing observation previews) (visible_tasks observation) else [] in
 let next:=remember_documents namespace docs r in
 let ended:=filter (retain_for_reader observation)
   (map (mark_interrupted observation lagged) (document_lifetimes next)) in
 limit_retained_documents next ended.

Definition live_documents viewing observation :=
 live_documents_with_previews viewing observation
   (match current_task_preview observation viewing with Some preview=>[preview]|None=>[] end).
Fixpoint same_live_documents left right := match left,right with
 |[],[]=>true
 |doc::ls,other::rs=>same_origin (provenance doc) (provenance other) &&
   String.eqb (markdown doc) (markdown other) && same_live_documents ls rs
 |_,_=>false end.

(** The committed world and visible owners stay fixed across a stream event.
    Only live sources for those viewers can change. *)
Definition synchronize_stream_documents before after lagged viewers retained :=
 let visible := visible_tasks after in
 let viewers := filter (fun task => existsb (N.eqb task) visible) viewers in
 let updates:=fold_right (fun viewing updates=>
   let current:=live_documents viewing after in
   if same_live_documents (live_documents viewing before) current then updates
   else (viewing,current)::updates) [] viewers in
 let next:=remember_documents (context_namespace after) (flat_map snd updates) retained in
 (* A prior lagged observation can leave an open lifetime even when neither
    preview has text. Recheck open lifetimes for the viewers named by the event. *)
 let '(ended,interrupted):=fold_right (fun stamp '(ended,interrupted)=>
   let ending:=if existsb (N.eqb (document_viewer stamp)) viewers
     then interrupt_document after lagged stamp else None in
   match ending with Some final=>(final::ended,true)|None=>(stamp::ended,interrupted) end)
   ([],false) (document_lifetimes next) in
 match updates,interrupted with
 |[],false=>None
 |_,_=>Some (limit_retained_documents next ended)
 end.

Definition eligible_fence namespace doc ordinal s:=match document_stamp namespace doc s with None=>false|Some stamp=>
 negb(document_archived stamp)&&(existsb(N.eqb ordinal)(document_fences stamp)||Nat.ltb(List.length(document_fences stamp))Bounds.interactive_fences_per_document)end.

Definition retained_owner_ordinal identity owner:=
 let prefix:=String.append identity "/fence/"in
 if String.prefix prefix(Types.owner_key owner)then
  let suffix:=substring(String.length prefix)(String.length(Types.owner_key owner))(Types.owner_key owner)in
  ordinal<-parse_natural suffix;;if String.eqb suffix(show_natural ordinal)then Some ordinal else None
 else None.

Definition owner_ordinal namespace doc owner:=retained_owner_ordinal(key namespace doc)owner.

Definition document_key_matches namespace doc owner:=match owner_ordinal namespace doc owner with Some _=>true|None=>false end.

Definition document_owner_ordinal namespace owner s doc:=
 ordinal<-owner_ordinal namespace doc owner;;stamp<-document_stamp namespace doc s;;
   if negb(document_archived stamp)&&N.eqb(Types.epoch owner)(document_epoch stamp)&&existsb(N.eqb ordinal)(document_fences stamp)
   then Some ordinal else None.
Definition document_owns namespace owner s doc:=
 match document_owner_ordinal namespace owner s doc with Some _=>true|None=>false end.

Definition code_identity_for_document namespace doc owner r :=
 option_map (code_identity namespace doc) (document_owner_ordinal namespace owner r doc).

Definition find_document_in observation owner r documents :=
 find (document_owns (context_namespace observation) owner r) documents.
Definition find_document observation owner r :=
 find_document_in observation owner r (visible_documents observation r).
Definition shared_key namespace work:=(show_nat(String.length namespace)++":"++namespace++"/work/"++show_natural work)%string.

Definition owner_candidates r :=
 let index := document_epochs (document_lifetimes r) in
 fun owner => value_or [] (DocumentEpochs.find (Types.epoch owner) index).
Definition stamp_has_owner namespace owner stamp :=
 String.eqb namespace(document_namespace stamp)&&Origin.interactive_origin(document_origin stamp)&&
 match retained_owner_ordinal(document_identity stamp)owner with
 |Some ordinal=>existsb(N.eqb ordinal)(document_fences stamp)|None=>false end.
Definition known_owner observation r:=
 let namespace:=context_namespace observation in
 if valid_namespace namespace&&String.eqb namespace(retention_namespace r) then
   let shared_prefix:=(show_nat(String.length namespace)++":"++namespace++"/work/")%string in
   let candidates:=owner_candidates r in
   fun owner=>
     let shared:=if String.prefix shared_prefix(Types.owner_key owner)then
       let suffix:=substring(String.length shared_prefix)(String.length(Types.owner_key owner))(Types.owner_key owner)in
       match parse_natural suffix with Some work=>String.eqb suffix(show_natural work)|None=>false end else false in
     shared||existsb (stamp_has_owner namespace owner) (candidates owner)
 else fun _=>false.

Definition shared_work observation owner := match context_shared observation with
 |None=>None
 |Some shared=>let namespace:=context_namespace observation in
   if valid_namespace namespace && String.eqb (Types.owner_key owner) (shared_key namespace (DocumentState.shared_work shared)) then
     match find_work (DocumentState.shared_work shared) (context_world observation) with
     |Some found=>match natural_field "revision" found with
       |Some revision=>if N.eqb (Types.epoch owner) revision then Some (DocumentState.shared_work shared) else None
       |None=>None end
     |None=>None end
   else None end.
Definition shared_task observation owner := work<-shared_work observation owner;;
 match context_shared observation with
 |Some shared=>task<-shared_selected_task shared;;
   if task_belongs (Some work) task (context_world observation) then Some task else None
 |None=>None end.
Definition owning_task observation owner r := match find_document observation owner r with
 |Some doc=>if interactive_origin (provenance doc) && complete doc && N.eqb (viewer doc) (producer (provenance doc))
   then Some (viewer doc) else None
 |None=>shared_task observation owner end.
Definition document_external observation doc :=
 valid_namespace (context_namespace observation) && complete doc &&
 external_allowed (context_connected observation) true (viewer doc) (provenance doc).
Definition externally_allowed observation owner r :=
 valid_namespace (context_namespace observation) && context_connected observation &&
 match find_document observation owner r with
 |Some doc=>document_external observation doc
 |None=>match shared_work observation owner with Some _=>true|None=>false end end.
(** A shared definition is identified by the selected work's actual revision;
    it is not a retained Markdown fence and owns no fabricated document stamp. *)
Definition shared_definition observation retained:option Types.input:=
 shared<-context_shared observation;;
 value<-find_work(DocumentState.shared_work shared)(context_world observation);;
 revision<-natural_field "revision" value;;source<-string_field "source" value;;
 let owner:=Types.Owner(shared_key(context_namespace observation)(DocumentState.shared_work shared))revision in
 if String.eqb source ""then None else
 match shared_work observation owner with
 |Some _=>Some(Types.SourceChanged owner source true Types.Complete(externally_allowed observation owner retained))
 |None=>None end.
Definition publication_identity observation owner r :=
 match find_document observation owner r with
 |Some doc=>ordinal<-owner_ordinal (context_namespace observation) doc owner;;
   Some (code_identity (context_namespace observation) doc ordinal)
 |None=>work<-shared_work observation owner;;
   Some (CodeSource.CodeIdentity (CodeSource.SharedDocument (context_namespace observation)
     (shared_key (context_namespace observation) work)) 0) end.
Definition portal_target observation owner r :=
 match find_document observation owner r with
 |Some doc=>ordinal<-owner_ordinal (context_namespace observation) doc owner;;
   Some (DocumentPublication.target_key (code_identity (context_namespace observation) doc ordinal) Preview)
 |None=>option_map work_ui_target (shared_work observation owner) end.
Definition portal_targets_in observation owner r documents :=
 match find_document_in observation owner r documents with
 |Some doc=>match owner_ordinal (context_namespace observation) doc owner with
   |Some ordinal=>map (fun view=>(task_view_scope view,
       DocumentPublication.target_key (code_identity (context_namespace observation) doc ordinal) Preview))
       (filter (fun view=>N.eqb (task_view_task view) (viewer doc)) (context_views observation))
   |None=>[] end
 |None=>match shared_work observation owner with Some work=>[(EmptyString,work_ui_target work)]|None=>[] end end.
Definition portal_targets observation owner r :=
 portal_targets_in observation owner r (visible_documents observation r).
Definition visible_owner_lookup observation r documents :=
 let viewers := visible_tasks observation in
 let candidates := owner_candidates r in
 fun owner =>
 if existsb (fun stamp => negb (document_archived stamp) &&
   existsb (N.eqb (document_viewer stamp)) viewers) (candidates owner)
 then match portal_targets_in observation owner r documents with []=>false|_=>true end
 else match shared_work observation owner with Some _=>true|None=>false end.
Definition visible_owner observation owner r :=
 visible_owner_lookup observation r (visible_documents observation r) owner.
Record fence_observation:=FenceObservation {
 observation_key:string;observation_origin:output_origin;observation_viewer:N;observation_namespace:string;
 observation_prefix:string;observation_code:string;observation_ordinal:N;observation_epoch:N;observation_revision:N;observation_closed:bool }.

Definition decode_fence_observation observation:option fence_observation:=
 document_key<-string_field "document_key" observation;;
 origin<-bind(field "origin" observation)decode_origin;;
 viewing<-bind(field "origin" observation)(natural_field "viewing_task");;
 namespace<-bind(field "origin" observation)(string_field "namespace");;
 prefix<-string_field "input_prefix" observation;;source<-string_field "code_prefix" observation;;
 info<-string_field "raw_info" observation;;kind<-string_field "fence_kind" observation;;
 info_complete<-bool_field "info_complete" observation;;
 ordinal<-natural_field "ordinal" observation;;epoch<-natural_field "epoch" observation;;
 revision<-natural_field "revision" observation;;closed<-bool_field "closed" observation;;
 Some(FenceObservation document_key origin viewing namespace prefix source ordinal epoch revision closed).

Definition decode_observation observation:option fence_observation:=
 if OutputClassification.interactive_markdown_fence_observation observation
 then decode_fence_observation observation else None.

Definition fence_extends observation fence:=
 if N.eqb(observation_ordinal observation)(fence_ordinal fence)then
  String.prefix(fence_code fence)(observation_code observation)&&
  (negb(fence_closed fence)||(observation_closed observation&&String.eqb(fence_code fence)(observation_code observation)))
 else true.
Definition observation_valid namespace observation doc stamp s:=
 String.eqb namespace(observation_namespace observation)&&N.eqb(observation_viewer observation)(viewer doc)&&
 same_origin(observation_origin observation)(provenance doc)&&eligible_fence namespace doc(observation_ordinal observation)s&&
 N.eqb(observation_epoch observation)(document_epoch stamp)&&
 N.leb(observation_revision observation)(N.of_nat(Utf8.byte_length(markdown doc)))&&
 Nat.leb(document_observed_prefix stamp)(Utf8.byte_length(observation_prefix observation))&&
 String.prefix(observation_prefix observation)(markdown doc)&&
 forallb(fence_extends observation)(document_observations stamp).
Definition record_observation observation stamp:=
 let ordinal:=observation_ordinal observation in
 update_stamp(document_source stamp)(document_ending stamp)(document_archived stamp)(document_revealed stamp)
  (Utf8.byte_length(observation_prefix observation))
  (DocumentFence ordinal(observation_code observation)(observation_closed observation)::
   filter(fun fence=>negb(N.eqb ordinal(fence_ordinal fence)))(document_observations stamp))stamp.
(** The history/preview lookup supplies provenance. The callback only supplies
    facts from the physical Markdown parser, including its monotone prefix. *)

Definition observe_document context raw r : option (Types.input * retention) :=
 observation<-decode_observation raw;;
 let namespace:=context_namespace context in
 doc<-find (fun doc=>String.eqb (observation_key observation) (key namespace doc)) (visible_documents context r);;
 stamp<-document_stamp namespace doc r;;
 if observation_valid namespace observation doc stamp r then
   let accepted:=record_observation observation stamp in
   let next:=with_document_lifetimes (accepted::filter
     (fun old=>negb (String.eqb (document_identity stamp) (document_identity old))) (document_lifetimes r)) r in
   let owner:=Types.Owner (CodeSource.owner_key (code_identity namespace doc (observation_ordinal observation))) (document_epoch stamp) in
   let ending:=if String.eqb (observation_prefix observation) (markdown doc) then document_ending stamp else Types.Open in
   Some (Types.SourceChanged owner (observation_code observation) (observation_closed observation) ending (document_external context doc),next)
 else None.
Inductive observation_admission :=
 | MalformedObservation
 | IrrelevantObservation
 | AdmittedObservation (incoming:Types.input) (retained:retention).

(** DEFENSE: physical Markdown reports include ordinary fences and callbacks
    whose document has since been replaced. A well-formed report without a
    current document owner must not change the product or its publication. *)
Definition admit_observation context raw retained :=
 match decode_fence_observation raw with
 | None=>MalformedObservation
 | Some _=>match observe_document context raw retained with
   |None=>IrrelevantObservation
   |Some(incoming,next)=>AdmittedObservation incoming next end
 end.

Definition environment_with_revocation observation lagged revoked := JObject [
 ("world",context_world observation);("namespace",JString (context_namespace observation));
 ("connected",JBool (context_connected observation));("display_lagged",JBool lagged);
 ("revoked",JBool (revoked || negb (valid_namespace (context_namespace observation))));
 ("viewing_tasks",JArray (map number (visible_tasks observation)));("work",optional_id (context_work observation))].
Definition environment observation lagged := environment_with_revocation observation lagged (context_revoked observation).
Definition edit_retained observation identity (toggle:bool) r :=
 match find (fun stamp=>String.eqb identity (document_identity stamp)) (retained_stamps observation r) with
 |None=>r
 |Some stamp=>if toggle then
   if document_archived stamp then with_document_lifetimes (map (fun old=>if String.eqb identity (document_identity old) then
     update_stamp (document_source old) (document_ending old) true (negb (document_revealed old))
       (document_observed_prefix old) (document_observations old) old else old) (document_lifetimes r)) r
   else r
 else with_document_lifetimes (filter (fun stamp=>negb (String.eqb identity (document_identity stamp))) (document_lifetimes r)) r end.
