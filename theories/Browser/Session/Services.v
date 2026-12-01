From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers TextJson.
From Selvedge.Programming Require Import Schema.
From Selvedge.Interaction Require Export Attachments.
From Selvedge.Browser.Session Require Export Appearance.
From Selvedge.Browser.Session Require Configuration.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity.
From Selvedge.Programming Require Import Resource.
From Selvedge.Interaction Require Import ModelSelection.
From Selvedge.Interaction.Submission Require Draft DraftCodec Observation.
From Selvedge.Interaction Require CommandAssessment.
From Selvedge.Kernel Require Images.
From Selvedge.ThirdParty.RecordUpdate Require Import RecordUpdate.
Import ListNotations.
Open Scope string_scope.

Record upload_request := UploadRequest { upload_editor:editor; upload_file:selected_file }.
Definition encode_upload a := JObject[("editor",encode_editor(upload_editor a));("file",encode_file(upload_file a))].
Definition decode_upload j := e <- bind(field "editor" j) decode_editor ;; f <- bind(field "file" j) decode_file ;; Some(UploadRequest e f).
Record preview_request := PreviewRequest { preview_file:attachment; preview_trigger:string }.
Definition encode_preview p := JObject[("file",encode_attachment(preview_file p));("trigger",JString(preview_trigger p))].
Definition decode_preview j := f <- bind(field "file" j) decode_attachment ;; t <- string_field "trigger" j ;; Some(PreviewRequest f t).
Record directory_request := DirectoryRequest { directory_editor:editor; directory_path:string;
 directory_trigger:string; directory_previous:option string; directory_environment:option string;
 directory_add_occurrence:option N }.
Definition directory_environment_fields (environment : option string) :=
 match environment with Some id=>[("environment",JString id)] |None=>[]end.
Definition decode_directory_environment j :=
 match field "environment" j with
 |None=>Some None |Some value=>option_map (@Some string) (as_string value) end.
Definition encode_directory d := JObject
 ([("editor",encode_editor(directory_editor d));("path",JString(directory_path d));
   ("trigger",JString(directory_trigger d));("previous",DraftCodec.optional_value JString(directory_previous d));
   ("add_occurrence",DraftCodec.optional_value number(directory_add_occurrence d))]++
  directory_environment_fields (directory_environment d))%list.
Definition decode_directory j := e<-bind(field "editor" j)decode_editor;;p<-string_field "path" j;;
 t<-string_field "trigger" j;;previous<-bind(field "previous" j)(DraftCodec.parse_optional as_string);;
 environment<-decode_directory_environment j;;
 occurrence<-bind(field "add_occurrence" j)(DraftCodec.parse_optional natural);;
 Some(DirectoryRequest e p t previous environment occurrence).
Definition directory_entry_schema := [Schema.Field "name" Schema.KText;Schema.Field "path" Schema.KText].
Definition directory_catalog_schema := [Schema.Field "ok" Schema.KBool;Schema.Field "path" Schema.KText;
 Schema.Field "parent" Schema.KJson;Schema.Field "entries" (Schema.KArray Schema.KJson);
 Schema.Field "truncated" Schema.KBool].
Definition valid_directory_entry value := match Schema.decode directory_entry_schema value with
 |Some _=>negb(String.eqb(text "name" value)"")&&Json.starts_with "/"(text "path" value)
 |None=>false end.
Definition decode_directory_catalog value : option json :=
 match Schema.decode directory_catalog_schema value with
 |None=>None
 |Some _=>if flag "ok" value && Json.starts_with "/"(text "path" value) &&
   (match field "parent" value with Some JNull=>true
    |Some(JString path)=>Json.starts_with "/" path|_=>false end) &&
   forallb valid_directory_entry(items "entries" value)
   then Some value else None end.
Definition directory_unavailable := "directory_unavailable".
Definition directory_error_message code := match code with
 |"ENOENT"=>"找不到这个目录，请检查路径。"
 |"ENOTDIR"=>"这个路径不是目录。"
 |"EACCES"|"EPERM"=>"无法访问此目录，请检查权限。"
 |_=>"无法读取目录，请检查路径或稍后再试。"
 end.
(** A failed directory resource retains the observed code for presentation. *)
Definition directory_response value : sum string json :=
 match decode_directory_catalog value with
 |Some catalog=>inr catalog
 |None=>match Schema.decode [Schema.Field "ok" Schema.KBool;Schema.Field "error" Schema.KText;
    Schema.OmittableField "errno" Schema.KText] value with
   |Some _=>if negb(flag "ok" value)then inl(value_or directory_unavailable(string_field "errno" value))
    else inl directory_unavailable
   |None=>inl directory_unavailable end end.
Record preparation := Preparation { preparation_draft:Draft.draft }.
Record directory_observation := DirectoryObservation {
 observed_workspace:Selvedge.Kernel.Domain.workspace; observed_guidance:json }.
Definition encode_preparation p := DraftCodec.encode_draft(preparation_draft p).
Definition decode_preparation j := option_map Preparation (DraftCodec.decode_draft j).
Definition encode_directory_observation value:=JObject[("workspace",Selvedge.Kernel.Codec.workspace_json(observed_workspace value));("guidance",observed_guidance value)].
Definition decode_directory_observation value:=workspace<-bind(field "workspace" value)Selvedge.Kernel.Codec.parse_workspace;;guidance<-field "guidance" value;;
 match Selvedge.Kernel.Codec.parse_guidance workspace guidance with Some _=>Some(DirectoryObservation workspace guidance)|None=>None end.
Definition encode_git_request (r:Observation.git_request) := JObject
 ([("editor",encode_editor(Observation.git_editor r));("primary",JString(Observation.git_primary r))]++
 directory_environment_fields (Observation.git_environment r)).
Definition decode_git_request j := e<-bind(field "editor" j)decode_editor;;p<-string_field "primary" j;;
 environment<-decode_directory_environment j;;Some(Observation.GitRequest e p environment).
Inductive connection_observation :=
| ConnectionDormant
| ConnectionLoading (ticket:N)
| ConnectionReady (ticket:N)
| ConnectionFailed (ticket:N) (reason:string)
| ConnectionRetrying (ticket:N) (reason:string)
| ConnectionRevoked (ticket:N) (reason:string).
Definition connection_ticket observation := match observation with
 |ConnectionDormant=>None
 |ConnectionLoading ticket|ConnectionReady ticket|ConnectionFailed ticket _
 |ConnectionRetrying ticket _|ConnectionRevoked ticket _=>Some ticket end.
Definition connection_attempt observation := match observation with
 |ConnectionLoading ticket|ConnectionRetrying ticket _=>Some ticket|_=>None end.
Definition connection_active observation := match observation with
 |ConnectionLoading _|ConnectionRetrying _ _|ConnectionReady _=>true|_=>false end.
Definition connection_failure observation := match observation with
 |ConnectionFailed _ reason|ConnectionRetrying _ reason|ConnectionRevoked _ reason=>Some reason
 |_=>None end.
Definition connection_revoked observation := match observation with ConnectionRevoked _ _=>true|_=>false end.
Definition connection_matches ticket observation := match connection_ticket observation with
 |Some current=>N.eqb ticket current|None=>false end.
Definition encode_connection observation := match observation with
 |ConnectionDormant=>JObject[("status",JString "idle")]
 |ConnectionLoading ticket=>JObject[("status",JString "loading");("ticket",number ticket);("request",JNull)]
 |ConnectionReady ticket=>JObject[("status",JString "ready");("ticket",number ticket);("request",JNull);("value",JNull)]
 |ConnectionFailed ticket reason=>JObject[("status",JString "failed");("ticket",number ticket);("request",JNull);("error",JString reason)]
 |ConnectionRetrying ticket reason=>JObject[("status",JString "retrying");("ticket",number ticket);("error",JString reason)]
 |ConnectionRevoked ticket reason=>JObject[("status",JString "revoked");("ticket",number ticket);("request",JNull);("error",JString reason)] end.
Definition decode_connection value := match string_field "status" value with
 |Some "idle"=>Some ConnectionDormant
 |Some "loading"=>ticket<-natural_field "ticket" value;;request<-bind(field "request" value)(fun j=>match j with JNull=>Some tt|_=>None end);;Some(ConnectionLoading ticket)
 |Some "ready"=>ticket<-natural_field "ticket" value;;request<-bind(field "request" value)(fun j=>match j with JNull=>Some tt|_=>None end);;result<-bind(field "value" value)(fun j=>match j with JNull=>Some tt|_=>None end);;Some(ConnectionReady ticket)
 |Some "failed"=>ticket<-natural_field "ticket" value;;request<-bind(field "request" value)(fun j=>match j with JNull=>Some tt|_=>None end);;reason<-string_field "error" value;;Some(ConnectionFailed ticket reason)
 |Some "retrying"=>ticket<-natural_field "ticket" value;;reason<-string_field "error" value;;Some(ConnectionRetrying ticket reason)
 |Some "revoked"=>ticket<-natural_field "ticket" value;;request<-bind(field "request" value)(fun j=>match j with JNull=>Some tt|_=>None end);;reason<-string_field "error" value;;Some(ConnectionRevoked ticket reason)
 |_=>None end.
Inductive SettingsSection :=
| SettingsGeneral | SettingsModels | SettingsTools | SettingsExtensions
| SettingsTasks | SettingsContext | SettingsConnection | SettingsArchived.
Definition settings_sections :=
  [SettingsGeneral; SettingsModels; SettingsTools; SettingsExtensions;
   SettingsTasks; SettingsContext; SettingsConnection; SettingsArchived].
Definition settings_section_name section :=
  match section with
  | SettingsGeneral => "general"
  | SettingsModels => "models"
  | SettingsTools => "tools"
  | SettingsExtensions => "extensions"
  | SettingsTasks => "tasks"
  | SettingsContext => "context"
  | SettingsConnection => "connection"
  | SettingsArchived => "archived-conversations"
  end.
Definition decode_settings_section name :=
  find (fun section => String.eqb (settings_section_name section) name)
    settings_sections.
Record services := Services {
  connection:connection_observation; settings_return:option string; settings_section:SettingsSection;
  requested_settings_section:option SettingsSection;
  theme:appearance; next_ticket:N;
  uploads:list(resource upload_request attachment); preview:resource preview_request string;
  directory:resource directory_request json; directory_location:string;
  model_preference:option (string * string); storage_problem:option string;
  preparations:list(resource preparation directory_observation); workspace_git:resource Observation.git_request bool;
  cloud_repository:resource Observation.git_request bool;
  command_assessments:list(resource CommandAssessment.request CommandAssessment.observation);
  service_configuration:Configuration.state; archived_query:string }.
Definition initial := Services ConnectionDormant None SettingsGeneral None SystemAppearance 0 [] Dormant Dormant "" None None [] Dormant Dormant [] Configuration.initial "".
Definition connected s := match connection s with ConnectionReady _ => true | _ => false end.
Definition retained_file_handles s := flat_map(fun resource=>match resource with
 |Loading _ request|Failed _ request _=>[file_handle(upload_file request)]
 |_=>[]end)(uploads s).
Definition settings_focus_target trigger :=
  if String.eqb trigger "nav/settings" || String.eqb trigger "global-navigation-toggle"
  then "settings-return" else trigger.
Definition settings_open s := match settings_return s with Some _=>true|None=>false end.
Definition with_connection c s := set connection (fun _ => c) s.
Definition with_configuration value s := set service_configuration (fun _ => value) s.
Definition request_settings_section section s := set requested_settings_section (fun _ => section) s.
Definition with_settings_section section s := set settings_section (fun _ => section) (request_settings_section None s).
Definition with_settings_return trigger s :=
  set settings_return (fun _ => trigger)
    (match trigger with None => request_settings_section None (with_configuration (Configuration.cancel (service_configuration s)) s) | Some _ => s end).
Definition with_theme t s := set theme (fun _ => t) s.
Definition with_next n s := set next_ticket (fun _ => n) s.
Definition with_uploads u s := set uploads (fun _ => u) s.
Definition with_preview p s := set preview (fun _ => p) s.
Definition with_directory d location s := set directory_location (fun _ => location) (set directory (fun _ => d) s).
Definition directory_path_check occurrence owner path s :=
 let pending:=directory s in
 match resource_request pending with
 |Some request=>match directory_add_occurrence request with
   |Some current=>if N.eqb current occurrence && same_editor owner(directory_editor request) &&
      String.eqb path(directory_path request) then pending else Dormant
   |None=>Dormant end
 |None=>Dormant end.
Definition cancel_directory_path_check occurrence s :=
 match bind(resource_request(directory s)) directory_add_occurrence with
 |Some current=>if N.eqb current occurrence then with_directory Dormant "" s else s
 |None=>s end.
Definition with_model_preference value s := set model_preference (fun _ => value) s.
Definition with_storage_problem value s := set storage_problem (fun _ => value) s.
Definition with_preparations ps s := set preparations (fun _ => ps) s.
Definition with_workspace_git value s := set workspace_git (fun _ => value) s.
Definition with_cloud_repository value s := set cloud_repository (fun _ => value) s.
Definition with_command_assessments values s := set command_assessments (fun _ => values) s.
Definition owned_assessment := CommandAssessment.owned_assessment.
Definition forget_assessment e s :=
 match e with
 | Card owner => with_command_assessments
    (filter (fun resource => negb (owned_assessment owner resource)) (command_assessments s)) s
 | _ => s end.
Definition preparation_owned e (resource:resource preparation directory_observation) :=match resource_request resource with
|Some request=>same_editor e(Draft.owner(preparation_draft request))|None=>false end.
Definition forget_preparation ticket s :=
 with_preparations(filter(fun resource=>
 match resource_ticket resource with Some actual=>negb(N.eqb ticket actual)|None=>true end)(preparations s))s.
Definition upload_owner (r:resource upload_request attachment) := match r with Dormant=>None|Loading _ a|Loaded _ a _|Failed _ a _=>Some(upload_editor a) end.
Definition blocks e s := existsb(fun r=>match upload_owner r with Some owner=>same_editor e owner|None=>false end)(uploads s).
Definition connection_ticket_matches (t:N) (observation:connection_observation) := connection_matches t observation.
Definition forget_upload t s := with_uploads(filter(fun r=>negb(ticket_matches t r))(uploads s))s.
Inductive service_input :=
| CommandAssessed(ticket:N)(outcome:sum string CommandAssessment.observation)
| RestoreModelPreference(raw:string) | StorageProblem(message:string) | DismissStorageProblem
| WorkspaceGitCompleted(ticket:N)(outcome:sum string bool)
| CloudRepositoryCompleted(ticket:N)(outcome:sum string bool) | RefreshCloudRepository(owner:editor)
| OpenSettings | OpenModelSettings(trigger:string) | CloseSettings | SelectSettingsSection(section:SettingsSection)
| KeepEditingSettings | DiscardSettingsAndSwitch
| OpenArchivedSettings(trigger:string) | WriteArchivedQuery(query:string)
| LoadConfiguration | SelectConfiguration(path:list string)
| EditConfigurationAt(path:list string)(raw:string) | CancelConfigurationEdit
| SelectConfigurationItem(path:list string)(name:string) | BeginAddConfigurationItem(path:list string)
| BeginRemoveConfigurationItem(path:list string)(name:string)
| EditConfigurationItemName(raw:string)
| EditConfigurationItemValue(value:json) | RemoveConfigurationItem(name:string)
| EditModelProfileField(field raw:string)
| ShowConfigurationDetails(show:bool)
| SetConfiguration | SetConfigurationAt(path:list string)(raw:string)
| ResetConfiguration | ResetConfigurationAt(path:list string)
| ConfigurationLoaded(ticket:N)(outcome:sum string Configuration.Config.snapshot)
| ConfigurationWritten(ticket:N)(outcome:sum string Configuration.Config.snapshot)
| Connect | Authenticated(ticket:N)(outcome:sum string unit)
| Disconnected(ticket:N)(reason:string)(revoked:bool) | RetryConnection(ticket:N) | ChooseAppearance(value:appearance)
| AddFile(owner:editor)(file:selected_file) | RetryUpload(ticket:N) | CancelUpload(ticket:N)
| Uploaded(ticket:N)(outcome:sum string attachment)
| OpenPreview(file:attachment)(trigger:string) | Previewed(ticket:N)(outcome:sum string string) | ClosePreview
| Download(file:attachment) | OpenDirectory(owner:editor)(path trigger:string)(environment:option string)
| WriteDirectoryLocation(value:string) | VisitDirectory(path:string) | GoDirectory
| DirectoryListed(ticket:N)(outcome:sum string json) | ChooseDirectory | CloseDirectory.
Inductive service_effect :=
| AssessCommand(ticket sequence:N)(request:CommandAssessment.request)
| Authenticate(ticket:N) | Reconnect(ticket:N)(milliseconds:N) | InvalidateSource
| ReadConfiguration(ticket:N) | WriteConfiguration(ticket:N)(request:json)
| SaveAppearance(value:appearance) | Upload(ticket:N)(request:upload_request) | AbortUpload(ticket:N)
| FetchPreview(ticket:N)(file:attachment) | ReleasePreview(url:string) | DownloadFile(file:attachment)
| ObserveDirectories(ticket:N)(workspace:json)(owner:editor) | ObserveWorkspaceGit(ticket:N)(request:Observation.git_request)
| ObserveCloudRepository(ticket:N)(primary:string)
| ListDirectory(ticket:N)(path:string)(owner:editor)(environment:option string) | DirectoryChosen(owner:editor)(path:string)
| DirectoryValidated(owner:editor)(occurrence:N)(typed canonical:string) | Focus(trigger:string).
Record service_result := ServiceResult { service_state:services; service_effects:list service_effect; attached:option(editor*attachment) }.
Definition keep s := ServiceResult s [] None.
Definition effects s es := ServiceResult s es None.
Definition ensure_assessment owner revision sequence facts command s :=
  let current := existsb (CommandAssessment.already_observed owner revision sequence facts command)
    (command_assessments s) in
  if current then keep s else
    let ticket:=next_ticket s in let request:=CommandAssessment.Request owner revision facts command in
    effects(with_next(N.succ ticket)(with_command_assessments
      (Loading ticket request::filter(fun resource=>negb(owned_assessment owner resource))(command_assessments s))s))
      [AssessCommand ticket sequence request].
Definition release_preview s := match preview s with Loaded _ _ url=>[ReleasePreview url]|_=>[]end.
Definition abort_uploads (resources:list(resource upload_request attachment)) :=
 flat_map(fun resource=>match resource with Loading ticket _=>[AbortUpload ticket]|_=>[]end)resources.
Definition cancel_editor e s :=
 let s:=forget_assessment e s in
 let s:=with_preparations(filter(fun resource=>negb(preparation_owned e resource))(preparations s))s in
 let s:=match directory s with Loading _ request|Loaded _ request _|Failed _ request _=>
   if same_editor e(directory_editor request)then with_directory Dormant "" s else s|Dormant=>s end in
 let '(discarded,remaining):=partition(fun resource=>match upload_owner resource with
   |Some owner=>same_editor e owner|None=>false end)(uploads s)in
 effects(with_uploads remaining s)(abort_uploads discarded).
Definition end_connection reason s :=
  let aborts:=abort_uploads(uploads s)in
  let failed:=map(fun r=>match r with Loading ticket request=>Failed ticket request reason|_=>r end)(uploads s)in
  (* A connection owns in-flight transfers and admission observations. Its
     replacement must not attach old receipts to the next authenticated world. *)
  effects(with_command_assessments[](with_preview Dormant(with_uploads failed s)))
    (aborts++release_preview s).
Definition connect s :=
  let ended:=end_connection "Connection replaced" s in
  let clean:=service_state ended in let t:=next_ticket clean in
  let attempt:=match connection_failure(connection s)with
    |Some reason=>ConnectionRetrying t reason|None=>ConnectionLoading t end in
  effects(with_next(N.succ t)(with_connection attempt clean))
    (service_effects ended++[Authenticate t]).
Definition configuration_read s :=
  let view := service_configuration s in
  if settings_open s && connected s &&
     negb (Configuration.reading view || Configuration.pending view || Configuration.dirty view) then
    let ticket := next_ticket s in
    effects (with_next (N.succ ticket) (with_configuration (Configuration.begin_read ticket) s))
      [ReadConfiguration ticket]
  else keep s.
Definition auth_result t (result:sum string unit) s :=
  match connection_attempt(connection s)with
  | Some u => if N.eqb t u then
      match result with
      | inr _ =>
          let ready := with_connection (ConnectionReady t) s in
          match Configuration.catalog (service_configuration ready) with
          | Dormant => configuration_read ready
          | _ => keep ready
          end
      | inl error =>
          (* The notice describes the outage. Individual attempts can fail in different ways. *)
          let reason:=value_or error(connection_failure(connection s))in
          effects (with_connection (ConnectionFailed t reason) s) [Reconnect t 1000]
      end
    else keep s
  | None=>keep s end.
Definition upload_image_problem := "请选择 PNG、JPEG、GIF 或 WebP 图片。".
Definition upload_size_problem := "单个附件不能超过 10 MiB，请选择较小的文件。".
Definition upload_file_problem e f :=
 if N.ltb Images.image_byte_limit (file_bytes f) then Some upload_size_problem else
 match e with
 |NewTask _|Message _=>
   if existsb (String.eqb (file_mime f)) ["";"application/octet-stream"] || passive_mime (file_mime f)
   then None else Some upload_image_problem
 |_=>None end.
Definition upload_repair reason :=
 if String.eqb reason upload_image_problem || String.eqb reason upload_size_problem then Some reason else
 match reason with
 |"invalid_png"=>Some "PNG 图片无法读取。请重新导出，或换一张图片。"
 |"png_pixel_limit"=>Some "PNG 图片像素过多。请缩小图片后上传。"
 |_=>None end.
Definition upload_can_retry reason :=
 match upload_repair reason with None=>true|Some _=>false end.
Definition begin_upload e f s := let t:=next_ticket s in
  let r:=UploadRequest e f in
  let updated:=with_next (N.succ t) s in
  match upload_file_problem e f with
  |Some reason=>keep (with_uploads (Failed t r reason :: uploads s) updated)
  |None=>effects(with_uploads(Loading t r::uploads s)updated)[Upload t r]
  end.
Definition retry_upload t s :=
  if connected s then match find(ticket_matches t)(uploads s) with
  | Some(Failed _ a reason) => if upload_can_retry reason then
     begin_upload(upload_editor a)(upload_file a)(forget_upload t s) else keep s
  | _=>keep s end else keep s.
Definition finish_upload t result s :=
  match find(ticket_matches t)(uploads s) with
  | Some(Loading _ a) => match result with
    | inl error=>keep(with_uploads(map(settle t (inl error))(uploads s))s)
    | inr value=>ServiceResult(forget_upload t s)[] (Some(upload_editor a,value)) end
  | _=>keep s end.
Definition begin_directory e path trigger previous environment occurrence s := let t:=next_ticket s in
  effects(with_next(N.succ t)(with_directory(Loading t (DirectoryRequest e path trigger previous environment occurrence))path s))
    [ListDirectory t path e environment].
Definition visit_directory path s :=
 let browsing:=directory s in
 match resource_request browsing with
 |None=>keep s
 |Some request=>let previous:=match browsing with
   |Loaded _ _ catalog=>string_field "path" catalog
   |_=>directory_previous request end in
  begin_directory(directory_editor request)path(directory_trigger request)previous(directory_environment request)None s
 end.
Definition configuration_write (reset:bool) s :=
  let view := service_configuration s in
  if settings_open s && connected s && negb (Configuration.pending view) then
    match Configuration.editing view with
    | Some (snapshot, draft, entry) =>
        let change := if reset then
          if Configuration.Config.can_reset entry
          then Some Configuration.Config.Reset else None
        else option_map Configuration.Config.Assign (Configuration.assignment entry draft view) in
        match change with
        | Some change =>
            let ticket := next_ticket s in
            effects (with_next (N.succ ticket) (with_configuration (Configuration.begin_write ticket view) s))
              [WriteConfiguration ticket (Configuration.Config.request snapshot entry change)]
        | None => keep s
        end
    | None => keep s
    end
  else keep s.
Definition write_configuration_at path view reset s :=
  match Configuration.current_draft view with
  | Some draft => if Configuration.matches_path path draft
      then configuration_write reset (with_configuration view s) else keep s
  | None => keep s
  end.
Definition open_settings section trigger s :=
 if settings_open s then keep s else
 configuration_read (with_settings_section section (with_settings_return (Some trigger) s)).
Definition service_step input s :=
  match input with
  | CommandAssessed ticket outcome =>
      let settle_assessment r:=match r with Loading current request=>
        if N.eqb ticket current then match outcome with
        |inl reason=>Failed current request reason
        |inr observation=>
          (* DEFENSE: An IO completion can name an action other than the one
             captured by its ticket; it must not become that action's verdict. *)
          if CommandAssessment.correlated request observation then Loaded current request observation
          else Failed current request "The action assessment reply does not match its request"
        end else r|_=>r end in
      keep(with_command_assessments(map settle_assessment(command_assessments s))s)
  | WorkspaceGitCompleted t outcome => keep(with_workspace_git(settle t outcome(workspace_git s))s)
  | CloudRepositoryCompleted t outcome => keep(with_cloud_repository(settle t outcome(cloud_repository s))s)
  | RefreshCloudRepository owner => match resource_request(cloud_repository s)with
    |Some current=>if same_editor (Observation.git_editor current) owner then keep(with_cloud_repository Dormant s)else keep s
    |None=>keep s end
  | RestoreModelPreference raw =>
      match bind (TextJson.parse_json raw) ModelSelection.decode_preference with
      |Some preference => keep (with_model_preference (Some preference) s)
      |None => keep (with_storage_problem (Some "无法恢复本地模型偏好：存储内容无效。") s) end
  | StorageProblem message => keep (with_storage_problem (Some message) s)
  | DismissStorageProblem => keep (with_storage_problem None s)
  | OpenSettings => open_settings SettingsGeneral "nav/settings" s
  | OpenModelSettings trigger => open_settings SettingsModels trigger s
  | OpenArchivedSettings trigger =>
      keep (with_settings_section SettingsArchived (with_settings_return (Some trigger) s))
  | WriteArchivedQuery query =>
      match settings_open s, settings_section s with
      | true, SettingsArchived => keep (set archived_query (fun _ => query) s)
      | _, _ => keep s
      end
  | CloseSettings=>effects(with_settings_return None s)(match settings_return s with Some trigger=>[Focus(settings_focus_target trigger)]|None=>[]end)
  | SelectSettingsSection section =>
      if settings_open s then
        let view := service_configuration s in
        if String.eqb (settings_section_name section) (settings_section_name (settings_section s))
        then keep (request_settings_section None s)
        else if Configuration.has_unsaved_work view || Configuration.pending view
        then keep (request_settings_section (Some section) s)
        else keep (with_settings_section section (with_configuration (Configuration.cancel view) s))
      else keep s
  | KeepEditingSettings => keep (request_settings_section None s)
  | DiscardSettingsAndSwitch =>
      match requested_settings_section s with
      |Some section=>if Configuration.pending (service_configuration s) then keep s else
        keep (with_settings_section section (with_configuration (Configuration.cancel (service_configuration s)) s))
      |None=>keep s
      end
  | LoadConfiguration => configuration_read s
  | SelectConfiguration path => keep (with_configuration (Configuration.select path (service_configuration s)) s)
  | EditConfigurationAt path raw => keep (with_configuration (Configuration.write_input_at path raw (service_configuration s)) s)
  | CancelConfigurationEdit => keep (with_configuration (Configuration.cancel (service_configuration s)) s)
  | SelectConfigurationItem path name =>
      keep (with_configuration (Configuration.edit_at path (Configuration.select_item name) (service_configuration s)) s)
  | BeginAddConfigurationItem path =>
      keep (with_configuration (Configuration.edit_at path Configuration.begin_add_item (service_configuration s)) s)
  | BeginRemoveConfigurationItem path name =>
      keep (with_configuration (Configuration.edit_at path (Configuration.begin_remove_item name) (service_configuration s)) s)
  | EditConfigurationItemName raw =>
      keep (with_configuration (Configuration.edit_item_name raw (service_configuration s)) s)
  | EditConfigurationItemValue value =>
      keep (with_configuration (Configuration.replace_item_value value (service_configuration s)) s)
  | RemoveConfigurationItem name =>
      keep (with_configuration (Configuration.remove_item name (service_configuration s)) s)
  | EditModelProfileField field raw =>
      keep (with_configuration (Configuration.edit_model_profile_field field raw (service_configuration s)) s)
  | ShowConfigurationDetails show =>
      keep (with_configuration (Configuration.show_details show (service_configuration s)) s)
  | SetConfiguration => configuration_write false s
  | SetConfigurationAt path raw =>
      write_configuration_at path (Configuration.write_input_at path raw (service_configuration s)) false s
  | ResetConfiguration => configuration_write true s
  | ResetConfigurationAt path =>
      write_configuration_at path (Configuration.select path (service_configuration s)) true s
  | ConfigurationLoaded ticket result =>
      keep (with_configuration (Configuration.read_finished ticket result (service_configuration s)) s)
  | ConfigurationWritten ticket result =>
      keep (with_configuration (Configuration.write_finished ticket result (service_configuration s)) s)
  | Connect=>connect s
  | Authenticated t r=>auth_result t r s
  | Disconnected t error revoked=>if connection_active(connection s)&&connection_ticket_matches t(connection s)then
      let ended:=end_connection error s in
      let reason:=value_or error(connection_failure(connection s))in
      let observation:=if revoked then ConnectionRevoked t reason else ConnectionFailed t reason in
      effects(with_connection observation(service_state ended))
        (service_effects ended++(if revoked then [InvalidateSource] else [])++[Reconnect t 1000])else keep s
  | RetryConnection t=>match connection s with
      |ConnectionFailed u _|ConnectionRevoked u _=>if N.eqb t u then connect s else keep s
      |_=>keep s end
  | ChooseAppearance a=>effects(with_theme a s)[SaveAppearance a]
  | AddFile e f=>if connected s then begin_upload e f s else keep s | RetryUpload t=>retry_upload t s
  | CancelUpload t=>effects(forget_upload t s)(match find(ticket_matches t)(uploads s)with Some(Loading _ _)=>[AbortUpload t]|_=>[]end)
  | Uploaded t r=>finish_upload t r s
  | OpenPreview f trigger=>let t:=next_ticket s in effects(with_next(N.succ t)(with_preview(Loading t(PreviewRequest f trigger))s))(release_preview s++[FetchPreview t f])
  | Previewed t r=>match preview s with
    | Loading current _=>if N.eqb t current then keep(with_preview(settle t r(preview s))s)else
      (* DEFENSE: A replaced preview fetch can return its allocated object URL after the new request owns the panel. *)
      effects s(match r with inr url=>[ReleasePreview url]|inl _=>[]end)
    |_=>
      (* DEFENSE: Closing a preview cannot synchronously stop its pending fetch from allocating an object URL. *)
      effects s(match r with inr url=>[ReleasePreview url]|inl _=>[]end)end
  | ClosePreview=>effects(with_preview Dormant s)(release_preview s++match preview s with Loading _ p|Loaded _ p _|Failed _ p _=>[Focus(preview_trigger p)]|Dormant=>[]end)
  | Download f=>effects s[DownloadFile f]
  | OpenDirectory e path trigger environment=>begin_directory e path trigger None environment None s
  | WriteDirectoryLocation v=>keep(with_directory(directory s)v s)
  | VisitDirectory path=>visit_directory path s
  | GoDirectory=>visit_directory(directory_location s)s
  | DirectoryListed t r=>let ready:=settle t r(directory s)in
    match directory s,ready with
    |Loading _ request,Loaded _ _ catalog=>
     let canonical:=text "path" catalog in
     match directory_add_occurrence request with
     |Some occurrence=>effects(with_directory Dormant "" s)
       [DirectoryValidated(directory_editor request)occurrence(directory_path request)canonical;Focus(directory_trigger request)]
     |None=>let location:=directory_location s in
       keep(with_directory ready (if String.eqb location(directory_path request)then canonical else location) s) end
    |Loading _ request,Failed _ _ _=>
     let next:=with_directory ready(directory_location s)s in
     match directory_add_occurrence request with
     |Some _=>effects next [Focus(directory_trigger request)]|None=>keep next end
    |_,_=>keep(with_directory ready(directory_location s)s) end
  | ChooseDirectory=>match directory s with Loaded _ r catalog=>effects(with_directory Dormant "" s)[DirectoryChosen(directory_editor r)(text "path" catalog);Focus(directory_trigger r)]|_=>keep s end
  | CloseDirectory=>effects(with_directory Dormant "" s)(match directory s with Loading _ r|Loaded _ r _|Failed _ r _=>[Focus(directory_trigger r)]|Dormant=>[]end)
  end.
Definition encode_unit (_:unit):json:=JNull.
Definition decode_unit(j:json):option unit:=match j with JNull=>Some tt|_=>None end.
Definition encode_services s := JObject[("connection",encode_connection(connection s));("settings_return",match settings_return s with None=>JNull|Some trigger=>JString trigger end);("settings_section", JString (settings_section_name (settings_section s)));("appearance",JString(appearance_name(theme s)));("next",number(next_ticket s));("uploads",JArray(map(encode_resource encode_upload encode_attachment)(uploads s)));("preview",encode_resource encode_preview JString(preview s));("directory",encode_resource encode_directory(fun j=>j)(directory s));("directory_location",JString(directory_location s));("preparations",JArray(map(encode_resource encode_preparation encode_directory_observation)(preparations s)));("workspace_git",encode_resource encode_git_request JBool(workspace_git s));
  ("cloud_repository",encode_resource encode_git_request JBool(cloud_repository s));
  ("command_assessments",JArray(map(encode_resource CommandAssessment.encode_request CommandAssessment.encode_observation)(command_assessments s)));("model_preference",match model_preference s with None=>JNull|Some value=>preference_json value end);("storage_problem",match storage_problem s with None=>JNull|Some message=>JString message end);("service_configuration", Configuration.encode (service_configuration s));("archived_query", JString (archived_query s));
  ("requested_settings_section", match requested_settings_section s with Some section=>JString (settings_section_name section)|None=>JNull end)].
Definition decode_services j :=
  c<-bind(field "connection" j)decode_connection;;o<-bind(field "settings_return" j)(fun value=>match value with JNull=>Some None|JString trigger=>Some(Some trigger)|_=>None end);;
  section<-bind(string_field "settings_section" j)decode_settings_section;;
  a<-bind(string_field "appearance" j)decode_appearance;;n<-natural_field "next" j;;
  u<-list_field(decode_resource decode_upload decode_attachment)"uploads" j;;
  p<-bind(field "preview" j)(decode_resource decode_preview as_string);;
  d<-bind(field "directory" j)(decode_resource decode_directory decode_directory_catalog);;
  l<-string_field "directory_location" j;;pref<-bind(field "model_preference" j)(fun value=>match value with JNull=>Some None|_=>option_map (@Some (string*string))(decode_preference value)end);;problem<-bind(field "storage_problem" j)(fun value=>match value with JNull=>Some None|JString message=>Some(Some message)|_=>None end);;ps<-list_field(decode_resource decode_preparation decode_directory_observation) "preparations" j;;git<-bind(field "workspace_git" j)(decode_resource decode_git_request as_bool);;
  cloud<-bind(field "cloud_repository" j)(decode_resource decode_git_request as_bool);;
  assessments<-list_field(decode_resource CommandAssessment.decode_request CommandAssessment.decode_observation)"command_assessments" j;;configuration<-bind(field "service_configuration" j)Configuration.decode;;
  query<-string_field "archived_query" j;;
  requested<-bind(field "requested_settings_section" j)(fun value=>match value with
    |JNull=>Some None|JString name=>option_map (@Some SettingsSection)(decode_settings_section name)|_=>None end);;
  Some(Services c o section requested a n u p d l pref problem ps git cloud assessments configuration query).
Definition encode_effect e :=
  let effect kind fields:=JObject(("type",JString kind)::fields)in
  match e with
  | AssessCommand t sequence request=>effect "assess_command"
     [("ticket",number t);("request",CommandAssessment.encode_http_request sequence request)]
  | InvalidateSource=>effect "invalidate_source"[]
  | Authenticate t=>effect "authenticate"[("ticket",number t)]
  | Reconnect t delay=>effect "schedule_reconnect"[("ticket",number t);("milliseconds",number delay)]
  | ReadConfiguration t=>effect "read_service_configuration"[("ticket",number t)]
  | WriteConfiguration t body=>effect "write_service_configuration"[("ticket",number t);("body",body)]
  | SaveAppearance a=>effect "save_appearance"[("value",JString(appearance_name a))]
  | Upload t a=>effect "upload"[("ticket",number t);("editor",encode_editor(upload_editor a));("file",encode_file(upload_file a))]
  | AbortUpload t=>effect "abort_upload"[("ticket",number t)]
  | FetchPreview t a=>effect "preview"[("ticket",number t);("file",encode_attachment a)]
  | ReleasePreview url=>effect "release_preview"[("url",JString url)]
  | DownloadFile a=>effect "download"[("file",encode_attachment a)]
  | ObserveDirectories t workspace e=>effect "observe_directories"(task_observation_fields e[("ticket",number t);("workspace",workspace)])
  | ObserveWorkspaceGit t request=>effect "workspace_git"(task_observation_fields (Observation.git_editor request)
    ([("ticket",number t);("primary",JString(Observation.git_primary request))]++
     directory_environment_fields (Observation.git_environment request)))
  | ObserveCloudRepository t primary=>effect "cloud_repository"[("ticket",number t);("primary",JString primary)]
  | ListDirectory t p e environment=>effect "list_directory"(task_observation_fields e
    ([("ticket",number t);("path",JString p)]++directory_environment_fields environment))
  | DirectoryChosen e p=>effect "directory_chosen"[("editor",encode_editor e);("path",JString p)]
  | DirectoryValidated e occurrence typed canonical=>effect "directory_validated"
    [("editor",encode_editor e);("occurrence",number occurrence);("entered",JString typed);("path",JString canonical)]
  | Focus t=>effect "focus"[("key",JString t)]end.
Definition decode_outcome {A} (decode:json->option A) (j:json) : option(sum string A):=
  ok<-bool_field "ok" j;;if ok then v<-bind(field "value" j)decode;;Some(inr v)else e<-string_field "error" j;;Some(inl e).
Definition decode_directory_outcome value :=
 outcome<-decode_outcome(fun value=>Some value)value;;
 Some(match outcome with inl _=>inl directory_unavailable|inr catalog=>directory_response catalog end).
Definition decode_configuration_outcome value :=
 outcome <- decode_outcome (fun value => Some value) value ;;
 Some (match outcome with
 | inl reason => inl reason
 | inr reply => match Configuration.Config.decode_snapshot reply with
   | Some snapshot => inr snapshot
   (* DEFENSE: The browser can remain open while a newer service release changes the response. *)
   | None => inl "The service returned an invalid configuration snapshot"
   end
 end).
Definition service_input_decoders : list (string * (json -> option service_input)) := [
  ("service_configuration_loaded", fun j => t<-natural_field "ticket" j;;outcome<-decode_configuration_outcome j;;Some(ConfigurationLoaded t outcome));
  ("service_configuration_written", fun j => t<-natural_field "ticket" j;;outcome<-decode_configuration_outcome j;;Some(ConfigurationWritten t outcome));
  ("command_assessed", fun j => t<-natural_field "ticket" j;;outcome<-decode_outcome CommandAssessment.decode_observation j;;Some(CommandAssessed t outcome));
  ("workspace_git_completed", fun j => t<-natural_field "ticket" j;;outcome<-decode_outcome as_bool j;;Some(WorkspaceGitCompleted t outcome));
  ("cloud_repository_completed", fun j => t<-natural_field "ticket" j;;outcome<-decode_outcome as_bool j;;Some(CloudRepositoryCompleted t outcome));
  ("refresh_cloud_repository", fun j => owner<-bind(field "editor" j)decode_editor;;Some(RefreshCloudRepository owner));
  ("model_preference_restored", fun j => option_map RestoreModelPreference (string_field "value" j));
  ("storage_problem", fun j => option_map StorageProblem (string_field "message" j));
  ("dismiss_storage_problem", fun _ => Some DismissStorageProblem);
  ("open_settings", fun j => Some OpenSettings);
  ("close_settings", fun j => Some CloseSettings);
  ("connect", fun j => Some Connect);
  ("authenticated", fun j => t<-natural_field "ticket" j;;r<-decode_outcome decode_unit j;;Some(Authenticated t r));
  ("disconnected", fun j => t<-natural_field "ticket" j;;r<-string_field "error" j;;revoked<-bool_field "revoked" j;;Some(Disconnected t r revoked));
  ("retry_connection", fun j => t<-natural_field "ticket" j;;Some(RetryConnection t));
  ("appearance", fun j => a<-bind(string_field "value" j)decode_appearance;;Some(ChooseAppearance a));
  ("add_file", fun j => e<-bind(field "editor" j)decode_editor;;f<-bind(field "file" j)decode_file;;Some(AddFile e f));
  ("retry_upload", fun j => t<-natural_field "ticket" j;;Some(RetryUpload t));
  ("cancel_upload", fun j => t<-natural_field "ticket" j;;Some(CancelUpload t));
  ("uploaded", fun j => t<-natural_field "ticket" j;;r<-decode_outcome decode_attachment j;;Some(Uploaded t r));
  ("open_preview", fun j => a<-bind(field "file" j)decode_attachment;;t<-string_field "trigger" j;;Some(OpenPreview a t));
  ("previewed", fun j => t<-natural_field "ticket" j;;r<-decode_outcome as_string j;;Some(Previewed t r));
  ("close_preview", fun j => Some ClosePreview);
  ("download", fun j => a<-bind(field "file" j)decode_attachment;;Some(Download a));
  ("open_directory", fun j => e<-bind(field "editor" j)decode_editor;;p<-string_field "path" j;;t<-string_field "trigger" j;;environment<-decode_directory_environment j;;Some(OpenDirectory e p t environment));
  ("write_directory", fun j => v<-string_field "value" j;;Some(WriteDirectoryLocation v));
  ("visit_directory", fun j => p<-string_field "path" j;;Some(VisitDirectory p));
  ("go_directory", fun j => Some GoDirectory);
  ("directory_listed", fun j => t<-natural_field "ticket" j;;r<-decode_directory_outcome j;;Some(DirectoryListed t r));
  ("choose_directory", fun j => Some ChooseDirectory);
  ("close_directory", fun j => Some CloseDirectory)
].
Definition decode_service_input j :=
  let fallback (_ : unit) := None in
  match string_field "type" j with
  | Some name => match find (fun entry => String.eqb (fst entry) name) service_input_decoders with
      | Some (_, decode) => decode j | None => fallback tt end
  | None => fallback tt
  end.
