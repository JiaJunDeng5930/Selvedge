From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers.
From Selvedge.Programming Require Import Schema.
From Selvedge.Kernel Require Import Commands Streams.
From Selvedge.Features Require BoardFilter.
From Selvedge.Interaction Require Import Codec Identity.
From Selvedge.Browser.Session Require Import Services Speech.
From Selvedge.Programming Require Import Resource.
From Selvedge.Interaction Require Import SkillMention.
From Selvedge.Browser Require Import DocumentState.
From Selvedge.Interaction.Submission Require Import Draft DraftCodec.
From Selvedge.Browser.Session Require Import State.
From Selvedge.Browser.Session Require NavigationCodec.
From Selvedge.Interaction.Interactive Require Codec.
Import ListNotations.
Open Scope string_scope.
Module IC := Selvedge.Interaction.Interactive.Codec.
Definition encode_purpose value:=match value with
|DraftSubmission draft generation layer trigger=>JObject[("kind",JString "draft");("draft",encode_draft draft);("generation",number generation);("layer",number layer);("trigger",JString trigger)]
|ConfirmationSubmission generation occurrence=>JObject[("kind",JString "confirmation");("generation",number generation);("occurrence",number occurrence)]
|LiveConfiguration draft occurrence remember=>JObject[("kind",JString "configuration");("draft",encode_draft draft);("occurrence",optional_id occurrence);("remember_model",JBool remember)]
|ProjectPreference draft command generation layer trigger=>JObject[("kind",JString "project_preference");("draft",encode_draft draft);("command",encode_command command);("generation",number generation);("layer",number layer);("trigger",JString trigger)]
|DirectSubmission=>JObject[("kind",JString "direct")]
|MenuSubmission occurrence=>JObject[("kind",JString "menu");("occurrence",number occurrence)]
|WorkflowRestoreSubmission occurrence=>JObject[("kind",JString "workflow_restore");("occurrence",number occurrence)]
|SideCreation parent generation layer trigger=>JObject[("kind",JString "side");("parent",number parent);("generation",number generation);("layer",number layer);("trigger",JString trigger)]
|SearchSubmission query project work submitted=>JObject[("kind",JString "search");("ticket",number submitted);("query",JString query);("project",optional_id project);("work",optional_id work)]
|LanguageSubmission editor owner path ticket=>JObject[("kind",JString "language");("editor",encode_editor editor);("owner",Selvedge.Interaction.Interactive.Types.encode_owner owner);("path",JString path);("ticket",number ticket)]end.
Definition decode_purpose value:=match string_field "kind" value with
|Some "draft"=>draft<-bind(field "draft" value)decode_draft;;generation<-natural_field "generation" value;;trigger<-string_field "trigger" value;;layer<-natural_field "layer" value;;Some(DraftSubmission draft generation layer trigger)
|Some "confirmation"=>generation<-natural_field "generation" value;;occurrence<-natural_field "occurrence" value;;Some(ConfirmationSubmission generation occurrence)
|Some "configuration"=>draft<-bind(field "draft" value)decode_draft;;occurrence<-bind(field "occurrence" value)decode_id;;remember<-bool_field "remember_model" value;;Some(LiveConfiguration draft occurrence remember)
|Some "project_preference"=>draft<-bind(field "draft" value)decode_draft;;command<-bind(field "command" value)(decode_command command_specs);;generation<-natural_field "generation" value;;layer<-natural_field "layer" value;;trigger<-string_field "trigger" value;;Some(ProjectPreference draft command generation layer trigger)
|Some "direct"=>Some DirectSubmission
|Some "menu"=>option_map MenuSubmission(natural_field "occurrence" value)
|Some "workflow_restore"=>option_map WorkflowRestoreSubmission(natural_field "occurrence" value)
|Some "side"=>parent<-natural_field "parent" value;;generation<-natural_field "generation" value;;trigger<-string_field "trigger" value;;layer<-natural_field "layer" value;;Some(SideCreation parent generation layer trigger)
|Some "search"=>query<-string_field "query" value;;project<-bind(field "project" value)decode_id;;work<-bind(field "work" value)decode_id;;submitted<-natural_field "ticket" value;;Some(SearchSubmission query project work submitted)
|Some "language"=>editor<-bind(field "editor" value)decode_editor;;owner<-bind(field "owner" value)Selvedge.Interaction.Interactive.Types.decode_owner;;path<-string_field "path" value;;ticket<-natural_field "ticket" value;;Some(LanguageSubmission editor owner path ticket)
|_=>None end.
Definition encode_pending value:=JObject[("ticket",number(ticket value));("command",encode_command(accepted_command value));
 ("purpose",encode_purpose(purpose value));("request_received",JBool(request_received value));
 ("outcome_unknown",DraftCodec.optional_value JString(outcome_unknown value))].
Definition decode_pending value:=ticket<-natural_field "ticket" value;;command<-bind(field "command" value)(decode_command command_specs);;
 purpose<-bind(field "purpose" value)decode_purpose;;received<-bool_field "request_received" value;;
 unknown<-bind(field "outcome_unknown" value)(DraftCodec.parse_optional as_string);;Some(Pending ticket command purpose received unknown).
Definition encode_search_page value:=JObject[
 ("ticket",number(search_page_ticket value));("reply",search_reply value);
 ("path",JArray(map JString(search_page_path value)))].
Definition decode_search_page value:=ticket<-natural_field "ticket" value;;
 reply<-field "reply" value;;path<-list_field as_string "path" value;;Some(SearchPage ticket reply path).
Definition encode_search_target value:=match value with
 |SearchFromQuery=>JNull |SearchFromPager path=>JArray(map JString path) end.
Definition decode_search_target value:=match value with
 |JNull=>Some SearchFromQuery
 |JArray values=>option_map SearchFromPager(traverse as_string values)
 |_=>None end.
Definition encode_search_attempt value:=
 match value with
 |SearchPending ticket target=>JObject[("kind",JString "pending");("ticket",number ticket);("target",encode_search_target target)]
 |SearchFailed target=>JObject[("kind",JString "failed");("target",encode_search_target target)] end.
Definition decode_search_attempt value:=target<-bind(field "target" value)decode_search_target;;
 match string_field "kind" value with
 |Some "pending"=>ticket<-natural_field "ticket" value;;Some(SearchPending ticket target)
 |Some "failed"=>Some(SearchFailed target)
 |_=>None end.
Definition encode_search_message (value:N*string):=JObject[
 ("index",number(fst value));("query",JString(snd value))].
Definition decode_search_message value:=index<-natural_field "index" value;;
 query<-string_field "query" value;;Some(index,query).
Definition encode_search_origin value:=JObject[
 ("work",optional_id(search_origin_work value));("hit",JString(search_origin_hit value));
 ("message",DraftCodec.optional_value encode_search_message(search_origin_message value))].
Definition decode_search_origin value:=work<-bind(field "work" value)decode_id;;
 hit<-string_field "hit" value;;
 message<-bind(field "message" value)(DraftCodec.parse_optional decode_search_message);;
 Some(SearchOrigin work hit message).
Definition encode_search value:=JObject[("query",JString(keyword value));
 ("project",optional_id(project_filter value));("work",optional_id(work_filter value));
 ("result",DraftCodec.optional_value encode_search_page(search_result value));
 ("request",DraftCodec.optional_value encode_search_attempt(search_request value));
 ("return",DraftCodec.optional_value encode_search_origin(search_return value));
 ("editing",JBool(search_editing value))].
Definition decode_search value:=query<-string_field "query" value;;
 project<-bind(field "project" value)decode_id;;work<-bind(field "work" value)decode_id;;
 result<-bind(field "result" value)(DraftCodec.parse_optional decode_search_page);;
 request<-bind(field "request" value)(DraftCodec.parse_optional decode_search_attempt);;
 origin<-bind(field "return" value)(DraftCodec.parse_optional decode_search_origin);;
 editing<-bool_field "editing" value;;
 Some(Search query project work result request origin editing).
Definition encode_skill_request value:=JObject[("editor",encode_editor(skill_editor value));("workspace",Selvedge.Kernel.Codec.workspace_json(skill_workspace value))].
Definition decode_skill_request value:=e<-bind(field "editor" value)decode_editor;;workspace<-bind(field "workspace" value)Selvedge.Kernel.Codec.parse_workspace;;Some(SkillRequest e workspace).
Definition encode_mention_entry value:=JObject[("editor",encode_editor(fst value));("mention",SkillMention.encode_mention(snd value))].
Definition decode_mention_entry value:=e<-bind(field "editor" value)decode_editor;;mention<-bind(field "mention" value)SkillMention.decode_mention;;Some(e,mention).
Definition encode_approval_receipt value:=JObject[("task_id",number(approval_task value));("visit",number(approval_visit value));("allowed",JBool(approval_allowed value))].
Definition decode_approval_receipt value:=task<-natural_field "task_id" value;;visit<-natural_field "visit" value;;allowed<-bool_field "allowed" value;;Some(ApprovalReceipt task visit allowed).
Definition encode_board_save value:=JObject[("card_id",number(saved_card value));("visit",number(board_save_visit value));
 ("editor",optional_id(board_save_editor value));("created",JBool(saved_card_created value))].
Definition decode_board_save value:=card<-natural_field "card_id" value;;visit<-natural_field "visit" value;;
 editor<-id_field "editor" value;;created<-bool_field "created" value;;Some(BoardSaveReceipt card visit editor created).
(* Visiting a conversation retains its draft and reading position. Reuse an
   unchanged collection across events, and its immutable records when an edit
   replaces the list. Both projections use the public state codecs. *)
Definition encode_retained_records {A : Type} (encode : A -> json) :=
 let record_json := Json.reuse_by_reference encode in
 Json.reuse_observation (fun records => JArray (map record_json records)).
Definition encode_drafts := encode_retained_records encode_draft.
Definition encode_readers := encode_retained_records NavigationCodec.encode_reader.
Definition encode_authoring value:=JObject[("drafts",encode_drafts (drafts value));("next",number(next value));("pending",JArray(map encode_pending(awaiting value)));("search",encode_search(history_search value));("skills",JArray(map(encode_resource encode_skill_request(fun skills=>JArray(map SkillMention.encode_skill skills)))(skill_catalogs value)));("mentions",JArray(map encode_mention_entry(mentions value)));("draft_model_manual",JBool(draft_model_manual value));("last_approval",match last_approval value with Some receipt=>encode_approval_receipt receipt|None=>JNull end);("last_board_save",match last_board_save value with Some receipt=>encode_board_save receipt|None=>JNull end)].
Definition decode_authoring value:=drafts<-list_field decode_draft "drafts" value;;next<-natural_field "next" value;;pending<-list_field decode_pending "pending" value;;search<-bind(field "search" value)decode_search;;skills<-list_field(decode_resource decode_skill_request(fun value=>values<-as_array value;;traverse SkillMention.decode_skill values))"skills" value;;mentions<-list_field decode_mention_entry "mentions" value;;manual<-bool_field "draft_model_manual" value;;approval<-bind(field "last_approval" value)(DraftCodec.parse_optional decode_approval_receipt);;board_save<-bind(field "last_board_save" value)(DraftCodec.parse_optional decode_board_save);;Some(Authoring drafts next pending search skills mentions manual approval board_save).
Definition encode_state value:=JObject[("navigation",NavigationCodec.encode_navigation(navigation_state value));("authoring",encode_authoring(authoring_state value));("services",Services.encode_services(service_state value));("speech",Speech.encode_speech(speech_state value));("streams",Streams.state_json(stream_state value));("readers",encode_readers (readers value));("interactive",IC.encode_state(interactive_state value));("board",BoardFilter.encode(board_selection value));("documents",DocumentState.encode_retention(document_retention value));("collapsed_projects",JArray(map number(collapsed_projects value)));("collapsed_tasks",JArray(map number(collapsed_tasks value)));("now",optional_id(now value));("next_layer",number(next_layer value))].
Definition decode_state value:=navigation<-bind(field "navigation" value)NavigationCodec.decode_navigation;;authoring<-bind(field "authoring" value)decode_authoring;;services<-bind(field "services" value)Services.decode_services;;speech<-bind(field "speech" value)Speech.decode_speech;;streams<-bind(field "streams" value)Streams.decode_state;;readers<-list_field NavigationCodec.decode_reader "readers" value;;interactive<-bind(field "interactive" value)IC.decode_state;;board<-bind(field "board" value)(fun raw=>Some(BoardFilter.decode raw));;documents<-bind(field "documents" value)DocumentState.decode_retention;;collapsed<-list_field natural "collapsed_projects" value;;tasks<-list_field natural "collapsed_tasks" value;;now<-bind(field "now" value)decode_id;;next_layer<-natural_field "next_layer" value;;Some(State navigation authoring services speech streams readers interactive board documents collapsed tasks now next_layer).
