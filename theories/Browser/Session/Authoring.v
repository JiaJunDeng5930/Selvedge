From Stdlib Require Import String Ascii List Bool NArith ZArith.
From Selvedge.Foundation Require Import Json Numbers.
From Selvedge.Programming Require Import Schema.
From Selvedge.Foundation Require Import TextJson.
From Selvedge.Kernel Require Import Commands Streams Images.
From Selvedge.Kernel Require Domain Codec ModelCapabilities.
From Selvedge.Generated Require Commands.
From Selvedge.Interaction Require CardDecisions.
From Selvedge.Features Require Domain BoardFilter Titles.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity.
From Selvedge.Browser.Session Require Import Input.
From Selvedge.Programming Require Import Resource.
From Selvedge.Browser.Session Require Import Services Speech ObjectActions.
From Selvedge.Interaction Require Import SkillMention CommandAssessment.
From Selvedge.Browser Require Import DocumentState AuditReading.
From Selvedge.Browser Require Documents HistoryReader.
From Selvedge.Interaction Require HistoryWindow.
From Selvedge.Interaction.Submission Require Import Draft.
From Selvedge.Browser.Session Require Import State.
From Selvedge.Interaction.Submission Require DraftCodec.
From Selvedge.Browser.Session Require Observation Navigation NavigationCodec.
From Selvedge.Interaction.Submission Require Initialize.
From Selvedge.Interaction.Submission Require Fields Parameters Values Command.
From Selvedge.Interaction.Submission Require Observation.
From Selvedge.Interaction.Experience Require Model Activity Observation Read.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
From Selvedge.Browser.Session Require Import EditorContext.
From Selvedge.Interaction Require UserCommand.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.
Module EM := Selvedge.Interaction.Experience.Model.
Module SS := Selvedge.Browser.Session.State.
Module EO := Selvedge.Interaction.Experience.Observation.
Module SO := Selvedge.Browser.Session.Observation.
Module FO := Selvedge.Interaction.Submission.Observation.
Record result:=Result{result_state:SS.state;result_effects:list json;
 result_error:option json;result_visible_error:bool}.
Definition keep state:=Result state [] None false.
Definition fail state reason:=Result state [] (Some(JString reason))false.
Definition fail_diagnostic state diagnostic:=Result state [](Some diagnostic)false.
Definition alert_diagnostic state diagnostic:=Result state [](Some diagnostic)true.
Definition emit kind fields:=JObject(("type",JString kind)::fields).
Definition focus key:=emit "focus"[("key",JString key)].
Definition changed state effects:=Result state effects None false.
Definition adopt_service decision state:=
 changed(SS.with_services(Services.service_state decision)state)
 (map Services.encode_effect(Services.service_effects decision)).
Definition ensure_draft snapshot owner state:=match Draft.find_draft owner(SS.drafts(SS.authoring_state state))with
|Some _=>state|None=>match Initialize.materialize snapshot(Services.model_preference(SS.service_state state))owner with
 Some value=>SS.save_draft value state|None=>state end end.
Definition reopen_draft snapshot owner state:=
 match Draft.find_draft owner(SS.drafts(SS.authoring_state state))with
 |Some previous=>match Draft.draft_feedback previous with
  |Draft.Accepted _ _=>match owner with
   |Identity.NewTask _=>SS.save_draft(Draft.Draft(N.succ(Draft.revision previous))
     (Draft.contents previous)Draft.Editing(Draft.directory_entry previous)(Draft.message_selection previous))state
   |_=>match Initialize.materialize snapshot(Services.model_preference(SS.service_state state))owner with
    |Some fresh=>SS.save_draft(Draft.Draft(N.succ(Draft.revision previous))(Draft.contents fresh)Draft.Editing "" None)state
    |None=>state end end
  |_=>state end
 |None=>match Initialize.materialize snapshot(Services.model_preference(SS.service_state state))owner with
   |Some fresh=>let fresh:=if Navigation.discard_draft_on_dismiss owner
     then Draft.Draft(SS.next_layer state)(Draft.contents fresh)Draft.Editing "" None
     else fresh in SS.save_draft fresh state
   |None=>state end end.
Definition pending_for_editor owner pending:=match SS.purpose pending with
|SS.DraftSubmission draft _ _ _|SS.LiveConfiguration draft _ _|SS.ProjectPreference draft _ _ _ _=>
 same_editor owner(Draft.owner draft)
|_=>false end.
Definition has_draft_submission owner matches state :=
 existsb (fun pending=>match SS.purpose pending with
 |SS.DraftSubmission draft _ _ _=>same_editor owner(Draft.owner draft) && matches pending
 |_=>false end) (SS.awaiting(SS.authoring_state state)).
Definition received_draft_submission owner := has_draft_submission owner SS.request_received.
(** Dismissing an editor ends its draft and owned browser requests. The
    layer ticket reserves a revision for the next draft of the same owner. *)
Definition discard_editor owner state:=
 let authoring:=SS.authoring_state state in
 let previous:=Draft.find_draft owner(SS.drafts authoring)in
 let next_layer:=match previous with
  |Some draft=>N.max(N.succ(Draft.revision draft))(N.succ(SS.next_layer state))
  |None=>N.succ(SS.next_layer state)end in
 let retained pending:=match owner,SS.purpose pending with
  (* A sent workflow launch still owns its receipt after the dialog closes. *)
  |Identity.WorkflowStart _,SS.DraftSubmission _ _ _ _=>true
  |_,_=>negb(pending_for_editor owner pending) end in
 let authoring:=set SS.awaiting
  (fun _=>filter retained (SS.awaiting authoring))
  (set SS.drafts(fun drafts=>filter(fun draft=>negb(same_editor owner(Draft.owner draft)))drafts)authoring)in
 let services:=SS.service_state state in
 let services:=fold_left(fun services resource=>match resource_ticket resource with
  |Some ticket=>Services.forget_preparation ticket services|None=>services end)
  (filter(Services.preparation_owned owner)(Services.preparations services))services in
 adopt_service(Services.cancel_editor owner services)
  (SS.with_next_layer next_layer(SS.with_authoring authoring state)).
Definition issue command purpose state:=
 (* DEFENSE: Two visible controls or interactive owners can submit the same
    command before its first IO receipt; only the first owns execution. *)
 if SS.pending_command command state then fail state "This command is already pending."else
 match SS.card_command_obstruction command state with
 |Some reason=>fail state reason
 |None=>
 if SS.operation_decision_pending command state then fail state "正在提交这条请求的处理决定。"else
 let authoring:=SS.authoring_state state in let ticket:=SS.next authoring in
 let authoring:=set SS.next(fun _=>N.succ ticket)
 (set SS.awaiting(fun pending=>pending++[SS.Pending ticket command purpose false None])authoring)in
 changed(SS.with_authoring authoring state)
 [emit "command"[("ticket",number ticket);("command",Schema.encode_command command);
  ("read_only",JBool(match purpose with SS.SearchSubmission _ _ _ _=>true|_=>false end))]]
 end.
Definition current_preparation draft state:=find(SO.matching_directory draft)(Services.preparations(SS.service_state state)).
Definition ensure_workspace draft state:=match Draft.explicit_workspace draft with
|None=>keep state
|Some workspace=>match current_preparation draft state with
 |Some(Resource.Loaded _ _ _)|Some(Resource.Loading _ _)=>keep state
 |Some(Resource.Failed _ _ _)=>keep state
 |_=>let services:=SS.service_state state in let ticket:=Services.next_ticket services in
  let request:=Services.Preparation draft in
  let services:=Services.with_next(N.succ ticket)(Services.with_preparations
   (Resource.Loading ticket request::filter(fun resource=>negb(Services.preparation_owned(Draft.owner draft)resource))(Services.preparations services))services)in
  changed(SS.with_services services state)
   [Services.encode_effect(Services.ObserveDirectories ticket(Selvedge.Kernel.Codec.workspace_json workspace)(Draft.owner draft))]end end.
Definition current_command state draft:=match current_preparation draft state with
 |Some(Resource.Loaded _ _ observation)=>Command.observed_command(SS.now state)draft
   (Services.observed_workspace observation,Services.observed_guidance observation)
 |_=>Command.command(SS.now state)draft end.
Definition current_voice_command state draft:=match current_preparation draft state with
 |Some(Resource.Loaded _ _ observation)=>Command.observed_voice_command draft(Services.observed_workspace observation,Services.observed_guidance observation)
 |_=>Command.voice_command draft end.
Definition command_availability (state:SS.state) command:EM.availability:=
 if SS.pending_command command state then EM.Unavailable "This command is already pending."
 else if SS.operation_decision_pending command state then EM.Unavailable "正在提交这条请求的处理决定。"
 else match SS.card_command_obstruction command state with
 |Some reason=>EM.Unavailable reason
 |None=>if Services.connected(SS.service_state state)then EM.Available
   else EM.Unavailable "Connect to continue." end.
Definition new_voice_availability (state:SS.state) owner:=
 match current_voice_command state (SS.current_draft state owner) with
 |Some command=>command_availability state command
 |None=>EM.Unavailable "Create the cloud task before starting voice."end.
Definition observed_command_availability snapshot state command :=
 match ObjectActions.delete_card_obstruction snapshot command with
 |Some reason=>EM.Unavailable reason
 |None=>command_availability state command end.
Definition request_command state command:=
 if negb(Services.connected(SS.service_state state))then fail state "正在重新连接服务…" else
 match SS.workflow_restore_target command,SS.layers(SS.navigation_state state) with
 |Some workflow,layer::_=>match SS.layer_panel layer with
  |SS.InformationPanel SS.ArchivedWorkflowDefinitions=>
   if SS.pending_workflow_restore workflow state then keep state else
   let occurrence:=SS.layer_occurrence layer in
   let updated:=Navigation.modify_top occurrence
     (fun current=>Some(set SS.layer_feedback(fun _=>None)current))state in
   issue command (SS.WorkflowRestoreSubmission occurrence) (Navigation.result_state updated)
  |_=>issue command SS.DirectSubmission state end
 |_,_=>issue command SS.DirectSubmission state end.
Definition submission_obstruction snapshot draft state:option string:=
 if negb(Services.connected(SS.service_state state))then Some "Connect to continue."else
 let owner:=Draft.owner draft in
 if SS.pending_editor owner state || Services.blocks owner(SS.service_state state)then
  Some "Wait for the current submission or file transfer to finish."else
 match Speech.submission_obstruction owner(SS.speech_state state) with
 |Some reason=>Some reason
 |None=>match EO.draft_requirements snapshot state owner with
  |cause::_=>Some(EM.obstruction_message cause)
  |[]=>None end end.
Definition issue_draft snapshot draft trigger state:=
 match submission_obstruction snapshot draft state with
 |Some reason=>fail state reason
 |None=>match current_command state draft with
 |None=>fail state "The draft does not form a valid command."
 |Some command=>
  let generation:=SS.generation(SS.navigation_state state)in let layer:=SS.next_layer state in
  match SO.worktree_preference snapshot state draft with
  |None=>issue command(SS.DraftSubmission draft generation layer trigger)state
  |Some update=>issue update(SS.ProjectPreference draft command generation layer trigger)state end end end.
Definition submit snapshot owner trigger state:=
 let state:=ensure_draft snapshot owner state in
 match Draft.find_draft owner(SS.drafts(SS.authoring_state state))with
 |None=>fail state "The object being edited is no longer available."
 |Some draft=>
  let '(draft,state):=match owner,Draft.draft_feedback draft with
   |Identity.WorkflowStart _,Draft.Rejected _ _=>
     let draft:=Draft.with_feedback Draft.Editing draft in (draft,SS.save_draft draft state)
   |_,_=>(draft,state) end in
  issue_draft snapshot draft trigger state end.
Definition set_mention owner mention state:=SS.with_authoring
 (set SS.mentions(fun values=>(owner,mention)::filter(fun value=>negb(same_editor owner(fst value)))values)
  (SS.authoring_state state))state.
Definition mention_for owner state:=match find(fun value=>same_editor owner(fst value))(SS.mentions(SS.authoring_state state))with
|Some value=>snd value|None=>SkillMention.Inactive end.
Definition draft_text draft:=match Draft.contents draft with
|Draft.NewTaskBody value _ _ _ _ _|Draft.MessageBody _ value _=>Some value|_=>None end.
Definition with_text value draft:=match Draft.contents draft with
|Draft.NewTaskBody previous profile reasoning configuration mode work=>Some(Draft.with_body(Draft.NewTaskBody value profile reasoning configuration mode work)draft)
|Draft.MessageBody task previous delivery=>Some(Draft.with_body(Draft.MessageBody task value delivery)draft)|_=>None end.
Definition attachment_list draft:=match Draft.contents draft with
|Draft.NewTaskBody text _ _ _ _ _|Draft.MessageBody _ text _=>Draft.text_images text
|Draft.CardBody _ _ card _ _ _=>Selvedge.Features.Domain.draft_attachments card|_=>[]end.
Definition with_attachments files draft:=match Draft.contents draft with
|Draft.NewTaskBody text _ _ _ _ _|Draft.MessageBody _ text _=>with_text(Draft.Text(Draft.text_value text)files)draft
|Draft.CardBody card revision value assist profile keep=>Some(Draft.with_body(Draft.CardBody card revision
 (Selvedge.Features.Domain.CardDraft(Selvedge.Features.Domain.draft_title value)(Selvedge.Features.Domain.draft_description value)
 (Selvedge.Features.Domain.draft_stage value)(Selvedge.Features.Domain.draft_priority value)(Selvedge.Features.Domain.draft_owner value)
 (Selvedge.Features.Domain.draft_project value)(Selvedge.Features.Domain.draft_labels value)files)assist profile keep)draft)
|_=>None end.
Definition attached snapshot owner file state:=let state:=ensure_draft snapshot owner state in
 let draft:=SS.current_draft state owner in
 if existsb(fun current=>String.eqb(asset_id current)(asset_id file))(attachment_list draft)then state else
 match with_attachments(attachment_list draft++[file])draft with Some draft=>SS.save_draft draft state|None=>state end.
Definition valid_image_attachment file:=Images.valid_image_asset
 (Images.image_json(Selvedge.Kernel.Domain.ImageAsset
  (Selvedge.Features.Domain.attachment_id file)
  (Selvedge.Features.Domain.attachment_mime file)
  (Selvedge.Features.Domain.attachment_bytes file)
  Selvedge.Kernel.Domain.ImageAuto)).
Definition admitted_upload input state:=match input with
|Services.Uploaded ticket(inr file)=>
 match find(Resource.ticket_matches ticket)(Services.uploads(SS.service_state state))with
 |Some(Resource.Loading _ request)=>match Services.upload_editor request with
  |Identity.NewTask _|Identity.Message _=>if valid_image_attachment file then input else
    Services.Uploaded ticket(inl Services.upload_image_problem)
  |_=>input end
 |_=>input end
|_=>input end.
Definition skill_request_current snapshot state owner request:=
 same_editor owner(SS.skill_editor request)&&match SO.workspace_for snapshot(SS.current_draft state owner)with
 |Some workspace=>Json.equal(Selvedge.Kernel.Codec.workspace_json workspace)(Selvedge.Kernel.Codec.workspace_json(SS.skill_workspace request))|None=>false end.
Definition skill_resource snapshot state owner:=find(fun resource=>match resource_request resource with
|Some request=>skill_request_current snapshot state owner request|None=>false end)(SS.skill_catalogs(SS.authoring_state state)).
Definition same_skill_workspace first second:=match first,second with
 |None,None=>true|Some first,Some second=>Json.equal(Selvedge.Kernel.Codec.workspace_json first)(Selvedge.Kernel.Codec.workspace_json second)
 |_,_=>false end.
Definition workspace_mention previous current mention:=match current with
 |None=>SkillMention.Inactive
 |Some _=>if same_skill_workspace previous current then mention else
   match mention with SkillMention.Suggesting trigger _=>SkillMention.Suggesting trigger 0|_=>mention end end.
Definition skill_workspace_for owner state:=
 match find(fun resource=>match resource_request resource with
 |Some request=>same_editor owner(SS.skill_editor request)|None=>false end)(SS.skill_catalogs(SS.authoring_state state))with
 |Some resource=>option_map SS.skill_workspace(resource_request resource)|None=>None end.
Definition current_mention snapshot state owner:=workspace_mention(skill_workspace_for owner state)
 (SO.workspace_for snapshot(SS.current_draft state owner))(mention_for owner state).
Record skill_view_data:=SkillView{skill_mention:SkillMention.mention_state;skill_items:list SkillMention.skill;
 skill_loading:bool;skill_error:option string;skill_unrequested:bool}.
Definition skill_view snapshot state owner:=
 let resource:=skill_resource snapshot state owner in
 SkillView(current_mention snapshot state owner)(match resource with Some(Resource.Loaded _ _ values)=>values|_=>[]end)
 (match resource with Some(Resource.Loading _ _)=>true|_=>false end)
 (match resource with Some(Resource.Failed _ _ reason)=>Some reason|_=>match SO.workspace_for snapshot(SS.current_draft state owner)with Some _=>None|None=>Some "The selected workspace is not available."end end)
 (match resource with None|Some Resource.Dormant=>true|_=>false end).
Definition refresh_skill_catalog owner state:=
 let authoring:=SS.authoring_state state in
 SS.with_authoring(set SS.skill_catalogs(fun resources=>filter(fun resource=>match resource_request resource with
  |Some request=>negb(same_editor owner(SS.skill_editor request))|None=>true end)resources)authoring)state.
Definition load_skills snapshot owner (explicit:bool) state:=
 let state:=ensure_draft snapshot owner state in
 let draft:=SS.current_draft state owner in
 match draft_text draft,SO.workspace_for snapshot draft with
 |Some text,Some workspace=>
 let state:=set_mention owner(current_mention snapshot state owner)state in
 let state:=if explicit then match mention_for owner state with
  |SkillMention.Suggesting _ _=>state
  |_=>refresh_skill_catalog owner(set_mention owner(SkillMention.Suggesting(SkillMention.Trigger(String.length(Draft.text_value text))(String.length(Draft.text_value text))"")0)state)end else state in
 match skill_resource snapshot state owner with
 |Some(Resource.Loading _ _)|Some(Resource.Loaded _ _ _)|Some(Resource.Failed _ _ _)=>keep state
 |_=>let authoring:=SS.authoring_state state in let ticket:=SS.next authoring in
  let request:=SS.SkillRequest owner workspace in
  let authoring:=set SS.next(fun _=>N.succ ticket)(set SS.skill_catalogs
   (fun resources=>Resource.Loading ticket request::filter(fun resource=>match resource_request resource with
    |Some request=>negb(same_editor owner(SS.skill_editor request))|None=>true end)resources)authoring)in
  changed(SS.with_authoring authoring state)
  [emit "skill_catalog"(Identity.task_observation_fields owner[("ticket",number ticket);("editor",encode_editor owner);("workspace",Selvedge.Kernel.Codec.workspace_json workspace)])]end
 |Some _,None=>keep(refresh_skill_catalog owner(set_mention owner SkillMention.Inactive state))
 |None,_=>fail state "A message is required for skills."end.

Definition append first second:=Result(result_state second)(result_effects first++result_effects second)
 (match result_error second with Some error=>Some error|None=>result_error first end)
 (result_visible_error first||result_visible_error second).

(** Catalog requests already own their observed workspace. Reuse that context
    to reset the highlight and refresh suggestions when the workspace changes. *)
Definition synchronize_skills snapshot state:=fold_left(fun result entry=>
 let state:=result_state result in let owner:=fst entry in
 let previous:=skill_workspace_for owner state in
 let current:=SO.workspace_for snapshot(SS.current_draft state owner)in
 let mention:=workspace_mention previous current(mention_for owner state)in
 append result(match current with
 |None=>let state:=refresh_skill_catalog owner state in
   keep(match mention_for owner state with SkillMention.Inactive=>state|_=>set_mention owner SkillMention.Inactive state end)
 |Some _=>if same_skill_workspace previous current then keep state else
   match mention with
   |SkillMention.Suggesting _ _=>load_skills snapshot owner false
     (refresh_skill_catalog owner(set_mention owner mention state))
   |_=>keep(match previous with Some _=>refresh_skill_catalog owner state|None=>state end)end
 end)) (SS.mentions(SS.authoring_state state))(keep state).
Definition splice start finish insert text:=String.append(String.substring 0 start text)(String.append insert(String.substring finish(String.length text)text)).
Definition message_focus state owner:=match owner with
|Identity.Message task=>match find(fun view=>N.eqb task(NavigationIdentity.task_view_task view))(Navigation.visible_task_views state)with
 |Some view=>NavigationIdentity.message_key view|None=>""end
|_=>NavigationIdentity.key_part(NavigationIdentity.editor_key owner)"message"end.
Definition choose_skill snapshot owner path state:=
 let view:=skill_view snapshot state owner in
 match skill_mention view,draft_text(SS.current_draft state owner),find(fun skill=>String.eqb path(SkillMention.skill_path skill))(skill_items view)with
 |SkillMention.Suggesting trigger _,Some text,Some skill=>
  let inserted:=SkillMention.insert(Draft.text_value text)trigger skill in
  match with_text(Draft.Text(SkillMention.insertion_text inserted)(Draft.text_images text))(SS.current_draft state owner)with
  |Some draft=>changed(set_mention owner SkillMention.Inactive(SS.save_draft draft state))
    [focus(message_focus state owner);emit "selection_bytes"[("key",JString(message_focus state owner));("start",number(N.of_nat(SkillMention.insertion_caret inserted)));("end",number(N.of_nat(SkillMention.insertion_caret inserted)))]]
  |None=>fail state "This object does not contain a message."end
 |_,_,_=>fail state "The skill suggestion is no longer current."end.
Definition locate_history_message snapshot task index query state:=
 match DocumentState.find_task task snapshot with
   |None=>fail state "The history task is no longer available."
   |Some value=>if HistoryReader.installed value index then
    let state:=Navigation.set_search_message None state in
    match HistoryWindow.message value index with
    |None=>fail state "The history message is no longer available."
    |Some message=>let key:=AuditReading.history_target(DocumentState.retention_namespace(SS.document_retention state))task index message in
      let state:=match AuditReading.commentary_process_in value (N.to_nat index) with
       |Some enclosing=>Navigation.result_state (Navigation.disclose task enclosing 0%N true state)
       |None=>state end in
      changed state[emit "scroll_to_message"[("key",JString key);("markdown_key",JString(message_markdown_key key));
        ("query",JString query);("message_index",number index);("task_id",number task);
        ("reader_generation",number(SS.reader_generation(Navigation.reader_for state task)))]]end
    else keep(Navigation.set_search_message(Some(index,query))state)
 end.
Definition reading_destination task state :=
 match SS.location(SS.navigation_state state),
   bind(SS.search_return(Navigation.search_state state))SS.search_origin_message with
 |NavigationIdentity.Conversation selected,Some(index,_) =>
    if N.eqb selected task then HistoryReader.Locate index else
    if Navigation.return_latest state task then HistoryReader.Stay else HistoryReader.Latest
 |_,_=>if Navigation.return_latest state task then HistoryReader.Stay else HistoryReader.Latest end.
Definition pending_outputs snapshot state :=
 if Services.connected (SS.service_state state)
 then filter (Documents.awaiting_receipt snapshot) (DocumentState.retention_documents (SS.document_retention state))
 else [].
Definition output_keys task waiting :=
 map Documents.output_key (firstn Streams.maximum_parts
   (filter (fun stamp => N.eqb task (DocumentState.document_viewer stamp)) waiting)).
Definition history_request row task state action outputs :=
 HistoryReader.plan row (SS.reader_generation (Navigation.reader_for state task))
   (reading_destination task state) action outputs.
Definition reading_view snapshot state waiting (visible : bool) task :=
 let selected := DocumentState.find_task task snapshot in
 let outputs := output_keys task waiting in
 let generation := SS.reader_generation (Navigation.reader_for state task) in
 let request := bind selected (fun row => if visible then
   history_request row task state HistoryReader.Synchronize outputs
   else HistoryReader.resolve_outputs row generation outputs) in
 JObject [("task_id",number task);
  ("generation",number generation); ("visible",JBool visible);
  ("has_later",JBool (value_or false (option_map HistoryReader.has_later selected)));
  ("following",JBool (negb (Navigation.return_latest state task)));
  ("bookmark",if Navigation.return_latest state task then
    value_or JNull (option_map HistoryReader.bookmark selected) else JNull);
  ("request",value_or JNull request)].
Definition reading_views snapshot state :=
 let waiting := pending_outputs snapshot state in
 let visible := map NavigationIdentity.task_view_task (Navigation.visible_task_views state) in
 let hidden := filter (fun task => negb (existsb (N.eqb task) visible))
   (nodup N.eq_dec (map DocumentState.document_viewer waiting)) in
 map (reading_view snapshot state waiting true) visible ++
 map (reading_view snapshot state waiting false) hidden.
Definition read_page snapshot state task generation action :=
 if Navigation.task_visible state task &&
    N.eqb generation (SS.reader_generation (Navigation.reader_for state task)) then
   match bind (DocumentState.find_task task snapshot) (fun row =>
     history_request row task state action (output_keys task (pending_outputs snapshot state))) with
   |Some page=>changed state [emit "read_history" [("task_id",number task);("request",page)]]
   |None=>keep state end
 else keep state.

Definition resume_history_location snapshot state:=
 match SS.location(SS.navigation_state state),
  bind(SS.search_return(Navigation.search_state state))SS.search_origin_message with
 |NavigationIdentity.Conversation task,Some(index,query)=>locate_history_message snapshot task index query state
 |_,_=>keep state end.
Definition adopt_navigation snapshot decision:=
 fold_left(fun result effect=>let state:=result_state result in
 append result(match effect with
 |Navigation.Attend target=>changed state[focus target]
 |Navigation.AttendCollection target=>changed state[emit "focus"[("key",JString target);("reveal_content",JBool true)]]
 |Navigation.EnsureDraft owner=>keep(reopen_draft snapshot owner state)
 |Navigation.CancelEditor owner=>discard_editor owner state
 |Navigation.Issue command purpose=>issue command purpose state
 |Navigation.PushHistoryResult task index trigger=>changed state[emit "push_history_result"
   [("task_id",number task);("message_index",match index with Some id=>number id|None=>JNull end);
    ("trigger",JString trigger)]]
 |Navigation.LeaveHistoryResult=>changed state[emit "leave_history_result"[]]
 |Navigation.PushCollectionConversation origin task=>changed state[emit "push_collection_conversation"
   [("origin",NavigationCodec.encode_collection_return origin);("task_id",number task)]]
 |Navigation.LeaveCollectionConversation=>changed state[emit "leave_collection_conversation"[]]
 |Navigation.FollowTaskLatest task=>match find(fun view=>N.eqb task(NavigationIdentity.task_view_task view))(Navigation.visible_task_views state)with
   |Some view=>
     let follow:=emit "follow_latest"[("key",JString(NavigationIdentity.task_view_key view "timeline"))] in
     let recover:=match DocumentState.find_task task snapshot with
     |Some row=>if HistoryReader.has_failure row (SS.reader_generation (Navigation.reader_for state task)) then
        let known:=HistoryWindow.known row in
        let request:=HistoryReader.encode_request HistoryReader.Synchronize known
          (HistoryReader.current row known HistoryReader.Latest) row
          (output_keys task (pending_outputs snapshot state)) in
        [emit "read_history" [("task_id",number task);("request",request)]]
       else []
     |None=>[] end in
     changed state (follow::recover)
   |None=>keep state end
 |Navigation.LocateHistoryMessage task index query=>locate_history_message snapshot task index query state end))
 (Navigation.result_effects decision)(Result(Navigation.result_state decision)[](Navigation.result_error decision)false).
Definition draft_current snapshot state:=match Draft.find_draft(Draft.owner snapshot)(SS.drafts(SS.authoring_state state))with
|Some current=>N.eqb(Draft.revision current)(Draft.revision snapshot)|None=>false end.
Definition clear_accepted reply draft:=
 let body:=match Draft.contents draft with
 |Draft.NewTaskBody message profile reasoning configuration mode work=>Draft.NewTaskBody Draft.empty_text profile reasoning configuration mode work
 |Draft.MessageBody task message delivery=>Draft.MessageBody task Draft.empty_text delivery
 |Draft.CardBody (Identity.BoardCard None) revision value assist profile true=>Draft.CardBody (Identity.BoardCard None) 0
  (Selvedge.Features.Domain.CardDraft "" ""(Selvedge.Features.Domain.draft_stage value)(Selvedge.Features.Domain.draft_priority value)
   (Selvedge.Features.Domain.draft_owner value)(Selvedge.Features.Domain.draft_project value)(Selvedge.Features.Domain.draft_labels value)[])assist profile true
 |body=>body end in
 Draft.Draft(N.succ(Draft.revision draft))body(Draft.Accepted(Draft.revision draft)reply)(Draft.directory_entry draft)
 (match Draft.contents draft with Draft.NewTaskBody _ _ _ _ _ _|Draft.MessageBody _ _ _=>None|_=>Draft.message_selection draft end).
Definition completion_success (outcome:sum string json):=match outcome with inr reply=>UserCommand.accepted reply|_=>false end.
Definition completion_value (outcome:sum string json):=match outcome with inr reply=>UserCommand.result reply|_=>None end.
Definition completion_error (outcome:sum string json):=Selvedge.Interaction.Codec.command_failure outcome.
Definition completion_message outcome:=Selvedge.Interaction.Codec.diagnostic_message(completion_error outcome).
Definition complete_draft snapshot captured navigation layer trigger outcome state:=
 let current:=draft_current captured state in
 if completion_success outcome then
 let reply:=value_or JNull(completion_value outcome)in
 let state:=if current then
   let state:=SS.save_draft(clear_accepted reply captured)state in
   (* Completing global creation releases its manual selection so later
      remembered execution choices can become the next creation default. *)
   let state:=match Draft.owner captured with
    |Identity.NewTask None=>SS.with_authoring(set SS.draft_model_manual(fun _=>false)(SS.authoring_state state))state
    |_=>state end in
   match Draft.contents captured with
   |Draft.NewTaskBody _ _ _ _ _ _|Draft.MessageBody _ _ _=>
     set_mention(Draft.owner captured)SkillMention.Inactive state
   |_=>state end
  else state in
 let foreground:=Navigation.foreground_current navigation layer state in
 let state:=if foreground && current then
   match SS.location(SS.navigation_state state), Draft.contents captured with
   |NavigationIdentity.Board,Draft.CardBody (Identity.BoardCard existing) _ _ _ _ _=>
     let id:=match existing with Some card=>Some card|None=>natural_field "card_id" reply end in
     let editor:=option_map SS.layer_occurrence (hd_error(SS.layers(SS.navigation_state state))) in
     match id with
      |Some card=>SS.with_authoring(set SS.last_board_save
        (fun _=>Some(SS.BoardSaveReceipt card navigation editor (match existing with None=>true|Some _=>false end)))
        (SS.authoring_state state))state
      |None=>state end
   |_,_=>state end
  else state in
 if foreground && current then match Draft.contents captured with
 |Draft.NewTaskBody _ _ _ _ _ _=>match natural_field "task_id" reply with
   |Some task=>adopt_navigation snapshot(match SS.location(SS.navigation_state state)with
     |NavigationIdentity.GraphConversation _ _=>Navigation.return_to_graph_setup snapshot state
     |_=>Navigation.visit snapshot(NavigationIdentity.Conversation task)state end)
   |None=>fail state "Task creation did not return its task identity."end
 |Draft.MessageBody task message _=>match Command.side_question(Draft.text_value message)with
   |Some _=>if Navigation.task_visible state task then match natural_field "task_id" reply with
     |Some side=>adopt_navigation snapshot(Navigation.open_side_window side trigger state)
     |None=>fail state "Side conversation creation did not return its task identity."end else keep state
   |None=>
     (* A message sent while discussing a passage leaves that passage open.
        The reader can still explicitly return to the latest output. *)
     let reading_together:=match Speech.current(SS.speech_state state)with
       |Speech.ConnectingVoice _ owner|Speech.Voice _ owner _ _ _|Speech.EndingVoice _ owner=>
          N.eqb task owner && Navigation.return_latest state task
       |_=>false end in
     if reading_together then keep state else adopt_navigation snapshot(Navigation.follow_latest task state)end
 |Draft.ForkBody _ _ _ _=>match list_field natural "children" reply with
   |Some(task::_)=>adopt_navigation snapshot(Navigation.visit snapshot(NavigationIdentity.Conversation task)state)
   | _=>fail state "分支创建结果缺少新对话编号。" end
 |Draft.CardBody (Identity.BoardCard None) _ _ _ _ true=>changed state[focus(NavigationIdentity.key_part(NavigationIdentity.editor_key(Identity.Card None))"title")]
 |Draft.WorkNameBody None _=>match SS.layers(SS.navigation_state state)with
  |top::_=>match SS.layer_panel top with
   |SS.EditorPanel(Identity.WorkName None)=>match natural_field "work_id" reply with
    |Some work=>adopt_navigation snapshot(Navigation.select_work snapshot(Some work)state)
    |None=>fail state "创建工作组的结果缺少工作组编号。"end
   |_=>keep state end
  |[]=>keep state end
 |Draft.WorkflowStartBody _ _=>match natural_field "instance_id" reply, SS.layers(SS.navigation_state state) with
  |Some instance, top::_=>adopt_navigation snapshot
    (Navigation.handoff (Navigation.open_panel(SS.InformationPanel(SS.WorkflowInstanceDetails instance))) top state)
  |_,_=>keep state end
 |Draft.WorkflowDefinitionBody _ _ _=>match natural_field "workflow_id" reply with
  |Some workflow=>
    let closed:=Navigation.close_panel state in
    let section:=NavigationIdentity.key_part "/main" ("workflow/"++show_natural workflow) in
    changed (Navigation.result_state closed) [focus(NavigationIdentity.key_part section "start-workflow")]
  |None=>adopt_navigation snapshot(Navigation.close_panel state) end
 |_=>match SS.layers(SS.navigation_state state)with
   |top::_=>match SS.layer_panel top with SS.EditorPanel owner|SS.PropertyPanel owner _=>if same_editor owner(Draft.owner captured)then adopt_navigation snapshot(Navigation.close_panel state)else keep state|_=>keep state end
   |[]=>keep state end end else keep state
 else let diagnostic:=completion_error outcome in
 let feedback:=if String.eqb (Selvedge.Interaction.Codec.text "code" diagnostic) "command_not_submitted" then
   match Draft.contents captured with
   |Draft.NewTaskBody _ _ _ _ _ _|Draft.ProjectBody _ _ _ _|Draft.ForkBody _ _ _ _=>
      Draft.WorkspaceRejected(Draft.revision captured)(Selvedge.Interaction.Codec.diagnostic_message diagnostic)
   |_=>Draft.Rejected(Draft.revision captured)diagnostic end
   else Draft.Rejected(Draft.revision captured)diagnostic in
 let state:=if current then SS.save_draft(Draft.with_feedback feedback captured)state else state in
 fail_diagnostic state diagnostic.
Definition model_picker_layer (layer:SS.layer) :=
 match SS.layer_panel layer with
 |SS.PropertyPanel owner request=>match EO.request_kind owner request,SS.layer_decision_field layer with
   |Some EM.ModelProperty,None|Some EM.ModelProperty,Some Fields.ModelProfile=>
      negb(SS.layer_source_expanded layer)
   |_,_=>false end
 |_=>false end.
Definition complete snapshot (executed:SS.public_command) purpose outcome state:=match purpose with
|SS.DraftSubmission captured navigation layer trigger=>Some(complete_draft snapshot captured navigation layer trigger outcome state)
|SS.LiveConfiguration captured occurrence remember=>
 let remembered:=if completion_success outcome&&remember then match Draft.owner captured with
  |Identity.Message task=>match SO.task_profile task snapshot,DocumentState.find_task task snapshot with
   |Some profile,Some observed=>match (match string_field "reasoning"(Schema.encode_command executed)with Some requested=>Some requested|None=>string_field "reasoning" observed end)with
    |Some reasoning=>let key:=Selvedge.Kernel.Domain.profile_key profile in
      changed(SS.with_services(Services.with_model_preference(Some(key,reasoning))(SS.service_state state))state)
       [emit "persist_model_preference"[("profile",JString key);("reasoning",JString reasoning)]]
    |None=>keep state end|_,_=>keep state end|_=>keep state end else keep state in
 let state:=result_state remembered in
 let state:=if completion_success outcome then state else
   if draft_current captured state then SS.save_draft(Draft.with_feedback(Draft.Rejected(Draft.revision captured)(completion_error outcome))captured)state else state in
 Some(append remembered(match occurrence with
 |None=>if completion_success outcome then keep state else fail_diagnostic state(completion_error outcome)
 |Some occurrence=>match SS.layers(SS.navigation_state state)with
 |top::_=>if N.eqb occurrence(SS.layer_occurrence top)then
   if completion_success outcome then adopt_navigation snapshot(
    if model_picker_layer top then
      let navigation:=SS.navigation_state state in
      let ready:=set SS.layer_pending(fun _=>false)top in
      Navigation.leave_request occurrence(Draft.owner captured)
        (SS.with_navigation(set SS.layers(fun layers=>ready::tl layers)navigation)state)
    else match SS.layer_decision_field top with
    |Some _=>Navigation.leave_request occurrence(Draft.owner captured)state|None=>Navigation.close_panel state end)
   else let navigation:=SS.navigation_state state in
    let diagnostic:=completion_error outcome in
    let top:=set SS.layer_pending(fun _=>false)(set SS.layer_feedback(fun _=>Some diagnostic)top)in
    fail_diagnostic(SS.with_navigation(set SS.layers(fun layers=>match layers with []=>[]|_::rest=>top::rest end)navigation)state)diagnostic
   else keep state|[]=>keep state end end))
|SS.DirectSubmission=>Some(if completion_success outcome then
  let source:=Schema.encode_command executed in
  match SS.operation_decision_target executed with
  |Some(task,_)=>if Navigation.task_visible state task &&
      String.eqb (Selvedge.Interaction.Codec.text "op" source) "review_approval" then
    let receipt:=SS.ApprovalReceipt task (SS.reader_generation(Navigation.reader_for state task))
      (String.eqb (Selvedge.Interaction.Codec.text "decision" source) "allow")in
    keep(SS.with_authoring(set SS.last_approval(fun _=>Some receipt)(SS.authoring_state state))state)
   else keep state
  |None=>keep state end
  else alert_diagnostic state(completion_error outcome))
|SS.MenuSubmission occurrence=>
 let owns_panel:=match SS.layers(SS.navigation_state state)with
  |layer::_=>N.eqb occurrence(SS.layer_occurrence layer)|[]=>false end in
 Some(if completion_success outcome then
  if owns_panel then adopt_navigation snapshot(Navigation.close_panel state)else keep state
  else let diagnostic:=completion_error outcome in
   if owns_panel then adopt_navigation snapshot(Navigation.modify_top occurrence
    (fun layer=>Some(set SS.layer_feedback(fun _=>Some diagnostic)layer))state)
   else alert_diagnostic state diagnostic)
|SS.WorkflowRestoreSubmission occurrence=>
 let success:=completion_success outcome in
 let feedback:=if success then
   option_map (fun workflow=>JObject[("restored_workflow",number workflow)]) (SS.workflow_restore_target executed)
   else Some(completion_error outcome) in
 let current:=Navigation.modify_top occurrence
   (fun layer=>Some(set SS.layer_feedback(fun _=>feedback)layer))state in
 let updated:=Navigation.result_state current in
 Some(if success then match SS.layers(SS.navigation_state updated) with
  |layer::_=>if N.eqb(SS.layer_occurrence layer)occurrence then
    changed updated [focus(NavigationIdentity.key_part (Navigation.panel_key(SS.layer_panel layer)) "workflow-restore-receipt")]
    else keep updated
  |[]=>keep updated end
 else alert_diagnostic updated (completion_error outcome))
|SS.ProjectPreference captured command generation layer trigger=>Some(if completion_success outcome then
  (* The prepared command belongs to the captured draft. The host checks
     its canonical workspace again when creating the worktree. *)
  issue command(SS.DraftSubmission captured generation layer trigger)state
  else complete_draft snapshot captured generation layer trigger outcome state)
|_=>None end.
Definition apply_field snapshot (owner:editor) (assignment:Activity.assignment owner) state:=
 if Parameters.live_configuration owner(EM.subject_declaration(Activity.assignment_subject assignment)) && SS.pending_editor owner state
 then fail state "Wait for the current configuration change to finish."else
 let state:=ensure_draft snapshot owner state in
 let current:=SS.current_draft state owner in
 match EO.assignment_available snapshot state assignment with
 |EM.Unavailable reason=>fail state reason
 |EM.Available=>
 let field:=EM.subject_declaration(Activity.assignment_subject assignment)in
 if Parameters.live_configuration owner field then
 match Values.candidate_command snapshot(SS.now state)current assignment with
 |Some command=>issue command
   (SS.LiveConfiguration current None(match field with Fields.ModelProfile|Fields.ReasoningEffort=>true|_=>false end))state
 |None=>fail state "This configuration change is not valid."end
 else match Values.apply_assignment snapshot current assignment with
 |None=>fail state "The field value is not valid for this object."
 |Some updated=>let state:=SS.save_draft updated state in
  let state:=if Parameters.field_eq_dec field Fields.MessageText then set_mention owner SkillMention.Inactive state else state in
  let state:=SS.with_services(Services.forget_assessment owner(SS.service_state state))state in
  match owner,field,Draft.contents updated with
  |Identity.NewTask _,Fields.ModelProfile,Draft.NewTaskBody _ profile reasoning _ _ _
  |Identity.NewTask _,Fields.ReasoningEffort,Draft.NewTaskBody _ profile reasoning _ _ _=>
    let state:=SS.with_services(Services.with_model_preference(Some(profile,reasoning))(SS.service_state state))state in
    let state:=match owner with Identity.NewTask None=>SS.with_authoring(set SS.draft_model_manual(fun _=>true)(SS.authoring_state state))state|_=>state end in
    changed state[emit "persist_model_preference"[("profile",JString profile);("reasoning",JString reasoning)]]
  |_,_,_=>keep state end end end.
Definition activity_owner occurrence state:=match SS.layers(SS.navigation_state state)with
|layer::_=>if N.eqb occurrence(SS.layer_occurrence layer)then match SS.layer_panel layer with
 |SS.PropertyPanel owner request=>Some(owner,request)
 |SS.EditorPanel(Identity.Project project)=>Some(Identity.Project project,Activity.PropertyActivity EM.ProjectProperty)
 |_=>None end else None|[]=>None end.
Definition apply_activity snapshot occurrence (owner:editor) (assignment:Activity.assignment owner) state:=
 if Parameters.live_configuration owner(EM.subject_declaration(Activity.assignment_subject assignment)) && SS.pending_editor owner state
 then fail state "Wait for the current configuration change to finish."else
 match activity_owner occurrence state with
 |Some(actual,request)=>if same_editor owner actual then
 let current:=SS.current_draft state owner in
 let subject:=Activity.assignment_subject assignment in
 if EditorContext.is_run_environment_request request && SO.worktree_selected current &&
   Json.equal (Schema.encode_value (EM.subject_kind subject) (Activity.assignment_value assignment)) (JString "current")
 then keep state else
 if Parameters.live_configuration owner(EM.subject_declaration(Activity.assignment_subject assignment))then
 match EO.assignment_available snapshot state assignment with
 |EM.Unavailable reason=>fail state reason
 |EM.Available=>match Values.candidate_command snapshot(SS.now state)current assignment with
  |None=>fail state "This choice cannot form a configuration command."
  |Some command=>
    let navigation:=SS.navigation_state state in
    let navigation:=set SS.layers(fun layers=>match layers with []=>[]|layer::rest=>set SS.layer_pending(fun _=>true)(set SS.layer_feedback(fun _=>None)layer)::rest end)navigation in
    issue command(SS.LiveConfiguration current(Some occurrence)(match EM.subject_declaration(Activity.assignment_subject assignment)with Fields.ModelProfile|Fields.ReasoningEffort=>true|_=>false end))(SS.with_navigation navigation state)
  end end
 else let updated:=apply_field snapshot owner assignment state in
 match result_error updated with
 |Some _=>updated
 |None=>
  if EditorContext.is_run_environment_request request then updated else
  if match SS.layers(SS.navigation_state state)with top::_=>model_picker_layer top|[]=>false end
  then append updated(adopt_navigation snapshot(Navigation.leave_request occurrence owner(result_state updated)))
  else
  match EditorContext.activity_completion snapshot state owner request with
  |EO.ApplyAndDismiss=>let closed:=Navigation.close_panel(result_state updated)in
    let closed:=match owner,request with
    |Identity.NewTask _,Activity.PropertyActivity EM.ProjectProperty=>
      let closed:=match SS.layers(SS.navigation_state(Navigation.result_state closed))with
       |top::_=>if EditorContext.run_environment_panel owner(SS.layer_panel top)
         then Navigation.close_panel(Navigation.result_state closed)else closed
       |[]=>closed end in
      set Navigation.result_effects(fun _=>[Navigation.Attend(message_focus(Navigation.result_state closed)owner)])closed
    |_,_=>closed end in
    append updated(adopt_navigation snapshot closed)
  |EO.ApplyAndReturn=>append updated(adopt_navigation snapshot(Navigation.leave_request occurrence owner(result_state updated)))
  |_=>updated end end
 else keep state|None=>keep state end.
Definition clear_directory_entry owner (state:SS.state) :=
 let state:=SS.save_draft(set Draft.directory_entry(fun _=>"")(SS.current_draft state owner))state in
 SS.with_navigation(set SS.layers(fun layers=>match layers with
  |layer::rest=>match SS.layer_panel layer with
    |SS.PropertyPanel actual _|SS.EditorPanel actual=>if same_editor owner actual then
       set SS.layer_parameter_buffer(fun _=>None)layer::rest else layers
    |_=>layers end|[]=>[]end)(SS.navigation_state state))state.
Definition change_workspace snapshot owner change state:=
 if Parameters.editable owner Fields.WorkspaceDirectories then
 let draft:=SS.current_draft state owner in
 match change with Input.InheritWorkspace=>match SO.draft_context draft with
  |Some configuration=>let configuration:=Values.with_context_workspace None configuration in
    keep(SS.save_draft(Draft.with_body(Values.with_configuration configuration(Draft.contents draft))draft)state)
  |None=>fail state "The committed workspace cannot be inherited again."end
 |change=>match SO.workspace_for_edit snapshot draft with
  |inl reason=>fail state reason
  |inr workspace=>let body:=Draft.contents draft in
   let updated:=match change with
    |Input.AddDirectory path _=>Values.add_workspace_directory snapshot body workspace path
    |Input.RemoveDirectory path=>let roots:=Selvedge.Kernel.Domain.workspace_roots workspace in
     Values.update_body snapshot body Fields.WorkspaceDirectories
      (JArray(map JString(filter(fun root=>negb(String.eqb path root))roots)))
    |Input.ChoosePrimaryDirectory path=>Values.update_body snapshot body Fields.WorkspacePrimary(JString path)
    |Input.InheritWorkspace=>None end in
   match updated with
   |Some body=>let updated:=SS.save_draft(Draft.with_body body draft)state in
    let updated:=match change with Input.AddDirectory _ _=>clear_directory_entry owner updated
      |_=>updated end in keep updated
   |None=>fail state "The working directory change is not valid."end end end
 else fail state "A running task keeps its committed workspace.".
Definition directory_editor_ready owner state:=
 match Draft.find_draft owner(SS.drafts(SS.authoring_state state))with
 |Some _=>negb(SS.pending_editor owner state)&&Parameters.editable owner Fields.WorkspaceDirectories&&
   existsb(fun field=>if Parameters.field_eq_dec field Fields.WorkspaceDirectories then true else false)(Parameters.fields owner)
 |None=>false end.
Definition validate_project_directory snapshot owner occurrence path field state :=
 if directory_editor_ready owner state then
 match SO.workspace_for_edit snapshot (SS.current_draft state owner) with
 |inl reason=>fail state reason
 |inr workspace=>adopt_service
   (Services.begin_directory owner path (value_or "" field) None (Selvedge.Kernel.Domain.workspace_environment workspace)
     (Some occurrence) (SS.service_state state)) state
 end else keep state.
Definition on_current_workspace_machine snapshot state owner environment :=
 match SO.workspace_for_edit snapshot (SS.current_draft state owner) with
 |inr workspace=>Selvedge.Kernel.Workspace.same_environment workspace
    (Selvedge.Kernel.Domain.ExecutionWorkspace [] None environment)
 |inl _=>false end.
Definition choose_workspace_machine snapshot owner environment state :=
 if directory_editor_ready owner state then
 let draft:=SS.current_draft state owner in
 match SO.workspace_for_edit snapshot draft with
 |inl reason=>fail state reason
 |inr workspace=>
   if Selvedge.Kernel.Workspace.same_environment workspace
     (Selvedge.Kernel.Domain.ExecutionWorkspace [] None environment)
   then keep state else
   match Values.choose_workspace_environment snapshot (Draft.contents draft) workspace environment with
   |Some body=>keep(clear_directory_entry owner (SS.save_draft(Draft.with_body body draft)state))
   |None=>fail state "The workspace machine is unavailable." end
 end else keep state.
Definition directory_input_allowed snapshot input state:=match input with
 |Services.OpenDirectory owner _ _ environment=>directory_editor_ready owner state &&
   on_current_workspace_machine snapshot state owner environment
 |Services.ChooseDirectory=>match Services.directory(SS.service_state state)with
  |Resource.Loaded _ request _=>directory_editor_ready(Services.directory_editor request)state &&
    on_current_workspace_machine snapshot state (Services.directory_editor request) (Services.directory_environment request) &&
    SO.directory_selection_allowed(SO.directory_preview snapshot state)
  |_=>false end
 |Services.VisitDirectory _|Services.GoDirectory|Services.DirectoryListed _ _|Services.WriteDirectoryLocation _=>
  match Services.directory(SS.service_state state)with
  |Resource.Loading _ request|Resource.Loaded _ request _|Resource.Failed _ request _=>
   directory_editor_ready(Services.directory_editor request)state &&
   on_current_workspace_machine snapshot state (Services.directory_editor request) (Services.directory_environment request) &&
   (match Services.directory_add_occurrence request with
    |Some occurrence=>match activity_owner occurrence state with
      |Some(owner,_)=>same_editor owner (Services.directory_editor request)|None=>false end
    |None=>true end)
  |Resource.Dormant=>false end
 |_=>true end.
Definition service_step snapshot input state:=
 (* DEFENSE: A directory dialog can outlive a submission that makes its editor busy. *)
 if directory_input_allowed snapshot input state then
 let state:=match input with
 |Services.OpenSettings|Services.OpenModelSettings _=>let navigation:=SS.navigation_state state in
   let state:=match SS.layers navigation with
    |layer::rest=>match SS.layer_panel layer with SS.NavigationPanel GlobalMenu=>
      SS.with_next_layer(N.succ(SS.next_layer state))(SS.with_navigation(set SS.layers(fun _=>rest)navigation)state)
     |_=>state end|[]=>state end in
   SS.with_navigation(set SS.generation N.succ(SS.navigation_state state))state
 |Services.CloseSettings=>SS.with_navigation(set SS.generation N.succ(SS.navigation_state state))state
 |Services.GoDirectory=>match SO.directory_preview snapshot state with
  |Some(SO.PreviewDirectory _ _ _)=>
    SS.with_services(Services.with_workspace_git Resource.Dormant(SS.service_state state))state
  |_=>state end
 |_=>state end in
 let previous_connection:=Services.connection(SS.service_state state)in
 let decision:=Services.service_step(admitted_upload input state)(SS.service_state state)in
 let state:=SS.with_services(Services.service_state decision)state in
 let state:=match Services.attached decision with Some(owner,file)=>attached snapshot owner file state|None=>state end in
 (* DEFENSE: Stale connection receipts emit neither authentication nor owned
    reconnect effects and must not retire the current microphone session. *)
 let signal:=match input with
 |Services.Authenticated _ (inr _)=>match Services.connection_attempt previous_connection,Services.connection(Services.service_state decision)with
  |Some _,Services.ConnectionReady _=>Some Speech.Refresh|_,_=>None end
 |_=>if existsb(fun effect=>match input,effect with
    |_,Services.Authenticate _=>true
    |Services.Disconnected _ _ _,Services.Reconnect _ _=>true
    |_,_=>false end)(Services.service_effects decision)then Some Speech.Cancel else None end in
 let initial:=match signal with
 |Some input=>let speech:=Speech.speech_step input(SS.speech_state state)in
   changed(SS.with_speech(Speech.speech_state speech)state)(map Speech.encode_effect(Speech.speech_effects speech))
 |None=>keep state end in
 fold_left(fun result effect=>match effect with
 |Services.DirectoryChosen owner path=>append result(change_workspace snapshot owner(Input.AddDirectory path None)(result_state result))
 |Services.DirectoryValidated owner occurrence typed canonical=>
   let state:=result_state result in
   match activity_owner occurrence state,SS.layers(SS.navigation_state state)with
   |Some(current,_),layer::_=>if same_editor owner current &&
      String.eqb typed (value_or "" (SS.layer_parameter_buffer layer)) then
      append result (change_workspace snapshot owner (Input.AddDirectory canonical None) state) else result
   |_,_=>result end
 |_=>append result(changed(result_state result)[Services.encode_effect effect])end)
 (Services.service_effects decision)initial else keep state.
Definition directories_completed (snapshot:json) ticket outcome state:=
 let services:=SS.service_state state in
 match find(fun resource=>match resource with Resource.Loading actual _=>N.eqb ticket actual|_=>false end)(Services.preparations services)with
 |Some(Resource.Loading _ request)=>
  let admitted:=match outcome with inl reason=>inl reason|inr value=>match Command.admit_directories value with
   |Some(workspace,guidance)=>inr(Services.DirectoryObservation workspace guidance)
   |None=>inl "The directory observation did not contain a valid workspace and guidance."end end in
  let resources:=map(Resource.settle ticket admitted)(Services.preparations services)in
  let state:=SS.with_services(Services.with_preparations resources services)state in
  match admitted with
  |inl reason=>let captured:=Services.preparation_draft request in
    let state:=if draft_current captured state then SS.save_draft(Draft.with_feedback(Draft.WorkspaceRejected(Draft.revision captured)reason)captured)state else state in
    fail state reason
  |inr _=>keep state end
 | _=>keep state end.
Definition append_transcript source text :=
 let newline:=ascii_of_nat 10 in
 match String.get (Nat.pred (String.length source)) source,String.get 0 text with
 |Some last,Some first=>
   if Ascii.eqb last newline || Ascii.eqb first newline then String.append source text
   else String.append source (String newline text)
 |_,_=>String.append source text end.
Definition insert_transcript (snapshot:json) (explicit:bool) capture text state:=
 let owner:=Speech.target_editor capture in
 if SS.pending_editor owner state then
  SS.with_speech(Speech.with_notice "请等当前提交完成，再插入转写。"(SS.speech_state state))state else
 let draft:=SS.current_draft state owner in
 match draft_text draft with
 |None=>state
 |Some message=>if explicit || N.eqb(Speech.target_revision capture)(Draft.revision draft)then
  let source:=Draft.text_value message in
  let updated_text:=if explicit then append_transcript source text else
    splice (N.to_nat(Speech.selection_start capture)) (N.to_nat(Speech.selection_end capture)) text source in
  match with_text(Draft.Text updated_text(Draft.text_images message))draft with
  |Some updated=>SS.save_draft updated(SS.with_speech(Speech.acknowledge(SS.speech_state state))state)|None=>state end
 else SS.with_speech(Speech.with_notice "草稿已改动。可将保留的转写追加到原草稿。"(SS.speech_state state))state end.
Definition speech_step snapshot input state:=
 let decision:=Speech.speech_step input(SS.speech_state state)in
 let state:=SS.with_speech(Speech.speech_state decision)state in
 let state:=match Speech.transcript decision with
 |Some(capture,text)=>insert_transcript snapshot(match input with Speech.InsertTranscript=>true|_=>false end)capture text state|None=>state end in
 changed state(map Speech.encode_effect(Speech.speech_effects decision)).
Definition skills_loaded ticket outcome state:=
 let admitted:=match outcome with inl reason=>inl reason|inr value=>match as_array value with
 |Some values=>match traverse SkillMention.decode_skill values with Some values=>inr values|None=>inl "The skill catalog contains an invalid entry."end
 |None=>match array_field "skills" value with Some values=>match traverse SkillMention.decode_skill values with Some values=>inr values|None=>inl "The skill catalog contains an invalid entry."end|None=>inl "The skill catalog observation is missing its entries."end end end in
 keep(SS.with_authoring(set SS.skill_catalogs(map(Resource.settle ticket admitted))(SS.authoring_state state))state).
Definition step snapshot input state:option result:=match input with
|Input.ApplyAssignment owner assignment=>Some(apply_field snapshot owner assignment state)
|Input.ApplyWorkflowNode owner assignment target=>
 let updated:=apply_field snapshot owner assignment state in
 Some(match result_error updated with
 |Some _=>updated
 |None=>append updated (changed (result_state updated) [focus target]) end)
|Input.RejectDuplicateWorkflowNodeName owner index name=>
 let draft:=SS.current_draft state owner in
 let edited:=Draft.with_body (Draft.contents draft) draft in
 Some (keep (SS.save_draft (Draft.with_feedback (Draft.DuplicateWorkflowNodeName index name) edited) state))
|Input.ActivityAssignment occurrence owner assignment=>Some(apply_activity snapshot occurrence owner assignment state)
|Input.ActivityWorkspaceChange occurrence change=>Some(match activity_owner occurrence state with
 |Some((Identity.Project _ as owner),_)=>match change with
   |Input.AddDirectory path field=>validate_project_directory snapshot owner occurrence path field state
   |_=>change_workspace snapshot owner change state end
 |Some(owner,_)=>change_workspace snapshot owner change state|None=>keep state end)
|Input.ChooseWorkspaceMachine owner environment=>Some(choose_workspace_machine snapshot owner environment state)
|Input.ActivityComplete occurrence=>Some(match activity_owner occurrence state with
 |Some(owner,request)=>if EditorContext.activity_complete snapshot state owner request then
   match SS.layers(SS.navigation_state state)with
   |top::_=>match EditorContext.activity_completion snapshot state owner request with
    |EO.CommitOrDiscard=>submit snapshot owner(SS.layer_trigger top)state
    |EO.ApplyAndDismiss=>adopt_navigation snapshot(Navigation.close_panel state)
    |EO.ReturnToOwner|EO.ApplyAndReturn=>adopt_navigation snapshot(Navigation.leave_request occurrence owner state)end
   |[]=>keep state end
   else fail state "Complete the required setting before closing this activity."|None=>keep state end)
|Input.Submit owner trigger=>Some(submit snapshot owner trigger state)
|Input.RetryWorkspace owner trigger=>let draft:=Draft.with_feedback Draft.Editing(SS.current_draft state owner)in
 let state:=SS.save_draft draft state in
 let services:=Services.with_preparations(filter(fun resource=>negb(Services.preparation_owned owner resource))(Services.preparations(SS.service_state state)))(SS.service_state state)in
 Some(ensure_workspace draft (SS.with_services services state))
|Input.DirectoriesCompleted ticket outcome=>Some(directories_completed snapshot ticket outcome state)
|Input.ServiceInput input=>Some(service_step snapshot input state)
|Input.SpeechInput input=>Some(speech_step snapshot input state)
|Input.AppearanceRestored appearance=>Some(keep(SS.with_services(Services.with_theme appearance(SS.service_state state))state))
|Input.AttachFiles owner files=>Some(fold_left(fun result file=>append result(service_step snapshot(Services.AddFile owner file)(result_state result)))files(keep state))
|Input.RemoveAttachment owner identity=>let draft:=SS.current_draft state owner in
 Some(match with_attachments(filter(fun file=>negb(String.eqb identity(asset_id file)))(attachment_list draft))draft with Some draft=>keep(SS.save_draft draft state)|None=>keep state end)
|Input.LoadSkills owner explicit=>Some(load_skills snapshot owner explicit state)
|Input.SkillsLoaded ticket outcome=>Some(skills_loaded ticket outcome state)
|Input.SkillSelected owner path=>Some(choose_skill snapshot owner path state)
|Input.EditorSelection owner caret finish direction composing change=>
 let draft:=SS.current_draft state owner in
 Some(match draft_text draft with
 |Some text=>match Draft.selection_from_bytes(Draft.text_value text)caret finish direction with
 |None=>keep state
 |Some selection=>let state:=SS.save_draft(Draft.with_selection(Some selection)draft)state in
  match change with Input.SelectionBlurred=>keep(set_mention owner(SkillMention.dismiss_mention(mention_for owner state))state)
  |_=>let previously_open:=match current_mention snapshot state owner with SkillMention.Suggesting _ _=>true|_=>false end in
   let mention:=SkillMention.observe_mention(Draft.text_value text)(N.to_nat caret)(N.to_nat finish)composing(current_mention snapshot state owner)in
   let state:=set_mention owner mention state in match mention with
   |SkillMention.Suggesting trigger _=>match change with
    |Input.SelectionFocused=>load_skills snapshot owner false(refresh_skill_catalog owner(set_mention owner(SkillMention.Suggesting trigger 0)state))
    |_=>load_skills snapshot owner false(if previously_open then state else refresh_skill_catalog owner state)end
   |_=>keep state end end end
 |None=>keep state end)
|Input.SkillMove owner offset=>let view:=skill_view snapshot state owner in
 Some(keep(set_mention owner(SkillMention.move_mention(Z.ltb offset 0)(skill_items view)(skill_mention view))state))
|Input.SkillDismiss owner=>Some(keep(set_mention owner(SkillMention.dismiss_mention(mention_for owner state))state))
|Input.ClockObserved now=>Some(keep(SS.with_now(Some now)state))
|_=>None end.
Definition visible_editors state:=
 let navigation:=SS.navigation_state state in
 let main:=match SS.location navigation with
 |NavigationIdentity.Start|NavigationIdentity.GraphConversation _ _=>[Identity.NewTask(SS.active_work navigation)]
 |_=>[]end in
 let tasks:=map(fun view=>Identity.Message(NavigationIdentity.task_view_task view))(Navigation.visible_task_views state)in
 let layers:=fold_right(fun layer rest=>match SS.layer_panel layer with
 |SS.EditorPanel owner|SS.PropertyPanel owner _=>owner::rest|_=>rest end)[](SS.layers navigation)in
 fold_right(fun owner rest=>if existsb(same_editor owner)rest then rest else owner::rest)[](main++tasks++layers).
Definition resolve_creation_model snapshot state:=
 let owner:=Identity.NewTask(SS.active_work(SS.navigation_state state))in
 let state:=ensure_draft snapshot owner state in
 let draft:=SS.current_draft state owner in
 match Draft.contents draft with
 |Draft.NewTaskBody message profile reasoning configuration mode work=>
  let chosen:=match work with Some _=>true|None=>SS.draft_model_manual(SS.authoring_state state)end in
  if chosen && ModelSelection.valid_preference snapshot(profile,reasoning)then state else
  match Initialize.initial_model snapshot(Services.model_preference(SS.service_state state))with
  |Some(selected,effort)=>SS.save_draft(Draft.Draft(Draft.revision draft)
    (Draft.NewTaskBody message selected effort configuration mode work)(Draft.draft_feedback draft)(Draft.directory_entry draft)(Draft.message_selection draft))state
  |None=>state end
 |_=>state end.
Definition ensure_workspace_git snapshot state:=
 let owner:=Identity.NewTask(SS.active_work(SS.navigation_state state))in
 let services:=SS.service_state state in
 let draft:=match find(fun owner=>match owner with Identity.Project _=>true|_=>false end)(visible_editors state)with
  |Some project=>let edited:=SS.current_draft state project in
    if SO.worktree_required snapshot edited then edited else SS.current_draft state owner
  |None=>SS.current_draft state owner end in
 match SO.directory_preview snapshot state with Some SO.AwaitingDirectory=>keep state|preview=>
 let selected:=match preview with
  |Some(SO.PreviewDirectory request _ _)=>Some request
  |_=>if SO.cloud_workspace_requested draft then None else SO.workspace_git_request snapshot draft end in
 match selected with
 |None=>keep(SS.with_services(Services.with_workspace_git Resource.Dormant services)state)
 |Some request=>
  if SO.workspace_git_request_matches request (Services.workspace_git services) then keep state else
  let ticket:=Services.next_ticket services in
  changed(SS.with_services(Services.with_next(N.succ ticket)
    (Services.with_workspace_git(Resource.Loading ticket request)services))state)
    [Services.encode_effect(Services.ObserveWorkspaceGit ticket request)]end end.
Definition ensure_cloud_repository snapshot state:=
 let services:=SS.service_state state in
 let owner:=Identity.NewTask(SS.active_work(SS.navigation_state state))in
 let selected:=if existsb(same_editor owner)(visible_editors state)then
  let draft:=SS.current_draft state owner in
  match FO.cloud_source_selection snapshot(EditorContext.directory_result state draft)draft with
  |Some(inr source)=>Some(FO.GitRequest owner (FO.cloud_primary source) None)|_=>None end
 else None in
 match selected with
 |None=>match Services.cloud_repository services with Resource.Dormant=>keep state
   |_=>keep(SS.with_services(Services.with_cloud_repository Resource.Dormant services)state)end
 |Some request=>if SO.workspace_git_request_matches request (Services.cloud_repository services)then keep state else
  let ticket:=Services.next_ticket services in
  changed(SS.with_services(Services.with_next(N.succ ticket)
    (Services.with_cloud_repository(Resource.Loading ticket request)services))state)
    [Services.encode_effect(Services.ObserveCloudRepository ticket (FO.git_primary request))]end.
Definition prepare snapshot state:=
 let state:=resolve_creation_model snapshot state in
 let prepared:=fold_left(fun result owner=>let state:=ensure_draft snapshot owner(result_state result)in
 append result(ensure_workspace (SS.current_draft state owner) state))
 (visible_editors state)(keep state)in
 let prepared:=append prepared(ensure_workspace_git snapshot(result_state prepared))in
 append prepared(ensure_cloud_repository snapshot(result_state prepared)).
Definition input_command snapshot state input:option SS.public_command:=
 let raw:=match input with
 |Input.BoardProfile profile=>match field "board" snapshot with
  |Some board=>option_map(fun automatic=>JObject[("op",JString "board_settings");("automatic",JBool automatic);("draft_profile",JString profile)])(bool_field "automatic" board)
  |None=>None end
 |Input.CardPlaced card revision observed status before=>Some(Selvedge.Generated.Commands.encode(CardDecisions.move_proposal card revision observed status before))
 |Input.CardField card revision name value=>Some(JObject[("op",JString "update_card");("card_id",number card);("revision",number revision);(name,value)])
 |_=>None end in
 match raw with
 |Some raw=>Schema.decode_command command_specs raw
 |None=>match Navigation.step snapshot input state with
  |Some decision=>fold_right(fun effect rest=>match effect with Navigation.Issue command _=>Some command|_=>rest end)None(Navigation.result_effects decision)
  |None=>None end end.
Definition input_availability snapshot state input:EM.availability:=
 match input with Input.SubmitHistorySearch _=>match Navigation.search_obstruction state with
 |None=>EM.Available|Some reason=>EM.Unavailable reason end|_=>
 match input_command snapshot state input with
 |Some command=>observed_command_availability snapshot state command
 |None=>EM.Available end end.

(** The card editor can describe the likely effect of saving. This observation
    does not participate in submission or in the service's command decision. *)
Definition has_card_save_preview (draft : Draft.draft) :=
 match Draft.contents draft with
 | Draft.CardBody (Identity.BoardCard id) _ value assisted _ _ =>
   (match id with None => assisted | Some _ => false end) ||
   (match Selvedge.Features.Domain.draft_owner value with Selvedge.Features.Domain.ProfileOwner _ => true | _ => false end)
 | _ => false end.

Definition refresh_card_save snapshot input state:=match input with
 |Input.Submit ((Identity.Card card) as owner) _=>
  let draft:=SS.current_draft state owner in
  if has_card_save_preview draft then
    match natural_field "sequence" snapshot, field "card_save_facts" snapshot, current_command state draft with
    |Some sequence,Some facts,Some command=>adopt_service
       (Services.ensure_assessment card (Draft.revision draft) sequence facts command (SS.service_state state)) state
    |_,_,_=>keep state end
  else keep state
 |_=>keep state end.
Definition refresh snapshot inputs state:=
 fold_left(fun result input=>append result(refresh_card_save snapshot input(result_state result)))inputs(keep state).
