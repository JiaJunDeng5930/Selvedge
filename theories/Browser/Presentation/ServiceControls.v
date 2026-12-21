From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers TextJson.
From Selvedge.Adapters Require Common.
From Selvedge.Features Require Domain.
From Selvedge.Kernel Require WorkspaceBackend.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity.
From Selvedge.Interaction Require World.
From Selvedge.Interaction.Experience Require Model.
From Selvedge.Interaction.Experience Require ContextObservation.
From Selvedge.Interaction.Experience Require Observation.
From Selvedge.Browser.Session Require Import Appearance Input.
From Selvedge.Programming Require Import Resource.
From Selvedge.Browser.Session Require Import Services Speech.
From Selvedge.Interaction Require Import Attachments.
From Selvedge.Interaction.Submission Require Draft Fields.
From Selvedge.Interaction.Submission Require Observation.
From Selvedge.Browser.Session Require Configuration.
From Selvedge.Browser.Session Require State Authoring.
From Selvedge.Browser.Session Require Observation.
From Selvedge.Browser.Scene Require Import Surface Model Construction.
From Selvedge.Browser.Presentation Require Import Projection.
From Selvedge.Browser.Presentation Require Roles Information Settings.
Import ListNotations.
Open Scope string_scope.
Module SO := Selvedge.Browser.Session.Observation.
Module Submission := Selvedge.Interaction.Submission.Observation.
Module Experience := Selvedge.Interaction.Experience.Observation.

Definition speech_button parent id label (enabled:bool) event :=
 declared parent Roles.Button(Control("speech/"++id)label Secondary(Input.SpeechInput event)
  (if enabled then Available else Unavailable "音频功能正在使用中")).
Definition speech_status parent text:node Input.input:=information parent "speech/status" Information.Status text.
Definition active_voice_label phase (input_muted output_muted:bool) :=
 match phase with
 |Speech.ReadyToSpeak=>if input_muted then "麦克风已静音" else "可以说话"
 |Speech.HearingSpeech=>if input_muted then "麦克风已静音" else "正在听你说话"
 |Speech.ProcessingSpeech=>"正在处理刚才的话"
 |Speech.PlayingReply=>if output_muted then "对方正在回复 · 扬声器已静音" else "对方正在说话"
 end.
Definition voice_actions parent (input_muted output_muted:bool) :=
 [speech_button parent "microphone"(if input_muted then "取消麦克风静音"else"麦克风静音")true Speech.ToggleInputMute;
  speech_button parent "speaker"(if output_muted then "开启扬声器"else"扬声器静音")true Speech.ToggleOutputMute;
  speech_button parent "end" "结束语音对话"true Speech.EndVoice].
Definition voice_in_timeline owner speech :=
 match Speech.current speech with
 |Speech.Voice _ task _ _ _=>same_editor owner (Message task)
 |_=>false end.
Definition active_speech_controls owner parent (speech:Speech.speech) :=
 let cancel label:=speech_button parent "cancel-inline" label true Speech.Cancel in
 match Speech.current speech with
 |Speech.Acquiring _ origin _=>if same_editor owner origin then [cancel "开麦中 · 取消"] else []
 |Speech.Recording _ _=>[speech_button parent "finish" "录音中 · 停止" true Speech.FinishDictation]
 |Speech.Transcribing _ target=>if same_editor owner (Speech.target_editor target)
   then [speech_status parent "转写完成或取消后可发送草稿。";cancel "转写中 · 取消"] else []
 |Speech.Retained target _=>if same_editor owner (Speech.target_editor target)
   then [speech_button parent "insert-inline" "添加听写" true Speech.InsertTranscript] else []
 |_=>[]end.
Definition begin_voice_availability speech realtime :=
 match Speech.microphone_available speech with
 |None=>Unavailable "正在检查麦克风是否可用。"
 |Some false=>Unavailable Speech.microphone_unavailable
 |Some true=>match Speech.capability_status speech with
   |Speech.CheckingCapabilities=>Unavailable "正在检查音频连接。"
   |Speech.FailedCapabilities=>Unavailable "无法检查音频连接，请刷新后重试。"
   |Speech.CheckedCapabilities=>match Speech.eligible realtime speech with
     |Some _=>Available
     |None=>Unavailable (if realtime then "请选择支持实时语音的连接。" else "请选择支持听写的连接。")end
   end
 end.
Definition voice_start s e speech :=
 let audio:=begin_voice_availability speech true in
 match e with
 |Message task=>Some (Input.SpeechInput (Speech.BeginVoice task),audio)
 |NewTask _=>Some (Input.BeginVoiceNew e,match audio with
   |Available=>domain_availability(Authoring.new_voice_availability s e)
   |reason=>reason end)
 |_=>None end.
Definition voice_shortcut parent (start:option (Input.input * availability)) :=
 match start with
 |Some (action,Available)=>[declared parent Roles.Button
    (secondary "speech/live" "开始 GPT Live 语音对话" action)]
 |_=>[]end.
Definition editor_notice speech :=
 match Speech.current speech with
 |Speech.Voice _ _ _ _ _|Speech.EndingVoice _ _=>""|_=>Speech.notice speech end.
Definition speech_controls s e revision parent (speech:Speech.speech) start :=
 let draft:=match Draft.contents (State.current_draft s e) with
   |Draft.NewTaskBody message _ _ _ _ _ | Draft.MessageBody _ message _=>Draft.text_value message
   |_=>"" end in
 let free:=Speech.free speech in
 let choices:=match Speech.current speech with Speech.Voice _ _ _ _ _=>[]|_=>
  match Speech.microphone_available speech, Speech.capability_status speech, Speech.connections speech with
 |None,_,_|Some false,_,_=>[]
 |Some true,Speech.CheckingCapabilities,_=>[information parent "speech/connection-status" Information.Status "正在检查音频连接…"]
 |Some true,Speech.FailedCapabilities,_=>[information parent "speech/connection-status" Information.Status "无法检查音频连接，请刷新后重试。"]
 |Some true,Speech.CheckedCapabilities,[]=>[Settings.sign_in_button (part parent "speech") speech]
 |Some true,Speech.CheckedCapabilities,values=>map(fun connection=>let selected:=match Speech.selected speech with Some selected=>String.eqb selected(Speech.connection_id connection)|None=>false end in
   declared parent(if selected then Roles.SelectedButton else Roles.Button)
    (Control(String.append "speech/connection/"(Speech.connection_id connection))(Speech.connection_label connection)Secondary
      (Input.SpeechInput(Speech.Select(Speech.connection_id connection)))
      (if negb free then
        Unavailable (if selected then "当前音频连接" else "完成本次语音操作后可切换连接。")
       else if Speech.asr connection||Speech.voice connection then Available else Unavailable "音频连接暂不可用")))values end end in
 let cancel label:=speech_button parent "cancel"label true Speech.Cancel in
 let activity:=match Speech.current speech with
 |Speech.Idle|Speech.VoiceFinished _ _=>List.app[declared parent Roles.Button(Control "speech/dictate" "听写" Secondary
     (Input.SpeechInput(Speech.BeginDictation e revision))(begin_voice_availability speech false))]
   (match start with
    |Some (action,availability)=>[declared parent Roles.Button
       (Control "speech/start-voice" "开始语音对话" Secondary action availability)]
    |None=>[]end)
 |Speech.Acquiring _ _ _=>[speech_status parent "正在请求麦克风权限…";cancel "取消"]
 |Speech.Recording _ _=>[speech_status parent "正在录音…";cancel "取消"]
 |Speech.Transcribing _ _=>[speech_status parent "正在转写…";cancel "取消"]
 |Speech.Retained _ transcript=>[read_only parent "speech/transcript" "草稿有改动，已保留转写"transcript;
   speech_button parent "insert" "追加到原草稿"true Speech.InsertTranscript;
   speech_button parent "dismiss" "丢弃转写"true Speech.DismissTranscript]
 |Speech.CreatingTask _ _ _ _=>[speech_status parent "正在准备麦克风和语音对话…";cancel "取消语音对话"]
 |Speech.ConnectingVoice _ _=>[speech_status parent "正在连接语音…";cancel "取消语音对话"]
 |Speech.EndingVoice _ _=>[]
 |Speech.Voice _ _ input_muted output_muted phase=>
   speech_status parent (active_voice_label phase input_muted output_muted)::voice_actions parent input_muted output_muted end in
 region parent "speech-controls" "语音输入"Roles.Toolbar
  (List.app choices(List.app
   (match Speech.microphone_available speech with
    |Some false=>[information parent "speech-microphone-unavailable" Information.Description Speech.microphone_unavailable] ++
      (if String.eqb draft "" then [] else
       [information parent "voice-draft-transfer" Information.Description "未发送的文字留在当前标签页。切换前可以复制，到新标签页粘贴。";
        declared parent Roles.Button (secondary "copy-voice-draft" "复制文字草稿" (Input.CopyDraft draft))]) ++
      [
      Node(part parent "speech-microphone-help") "speech-microphone-help" "查看如何打开语音入口"
        Roles.Content (ExternalLink ("/voice-help.html?draft="++(if String.eqb draft "" then "0" else "1")++
          match e with |Message task=>"&conversation="++show_natural task|_=>""end)) []]
    |_=>[]end)(List.app activity(List.app
   (if String.eqb(editor_notice speech)""then[]else[read_only parent "speech-notice" "语音"(editor_notice speech)])
   [speech_button parent "refresh" "刷新音频连接"free Speech.Refresh])))).
Definition attachment_node e parent (file:Domain.attachment) :=
 let id:=Domain.attachment_id file in
 let key:=part parent("attachment/"++id)in
 region parent("attachment/"++id)(Domain.attachment_name file)Roles.Card
 ((if String.prefix "image/" (Domain.attachment_mime file)then
    [Node(part key "image")"image-preview"(Domain.attachment_name file)Roles.Content
      (Image("/api/board/attachments/"++id)(Domain.attachment_name file))[]]
   else [])++
  [information key "attachment-name" Information.OptionLabel (Domain.attachment_name file);
  declared key Roles.Button(secondary "preview" "预览"(Input.ServiceInput(Services.OpenPreview file(part key "preview"))));
  declared key Roles.Button(secondary "download" "下载"(Input.ServiceInput(Services.Download file)));
  declared key Roles.Button(secondary "remove" "移除"(Input.RemoveAttachment e id))]).
Definition draft_files d :=match Draft.contents d with
|Draft.NewTaskBody message _ _ _ _ _|Draft.MessageBody _ message _=>Draft.text_images message
|Draft.CardBody _ _ card _ _ _=>Domain.draft_attachments card|_=>[]end.
Definition upload_node (connected:bool) parent (upload:resource Services.upload_request Domain.attachment) :=match upload with
|Resource.Loading ticket request=>
 let name:=file_name(Services.upload_file request) in
 Some(region parent("upload/"++show_natural ticket)"正在上传"Roles.Activity
  [read_only parent("upload/"++show_natural ticket++"/name")"正在上传"name;
   declared parent Roles.Button(secondary("cancel-upload/"++show_natural ticket)"取消上传并移除附件"(Input.ServiceInput(Services.CancelUpload ticket)))])
|Resource.Failed ticket request reason=>
 let retryable:=Services.upload_can_retry reason in
 let caption:=file_name(Services.upload_file request) in
 Some(region parent("upload/"++show_natural ticket)"上传失败"Roles.Alert
  ([read_only parent("upload-error/"++show_natural ticket)caption
     (value_or "上传未完成。可以重试，或移除附件继续编辑。" (Services.upload_repair reason));
    declared parent Roles.Button(secondary("remove-upload/"++show_natural ticket)"移除附件"(Input.ServiceInput(Services.CancelUpload ticket)))] ++
   (if retryable then [declared parent Roles.Button(Control("retry-upload/"++show_natural ticket)"重试上传" Secondary
     (Input.ServiceInput(Services.RetryUpload ticket))(if connected then Available else Unavailable "重新连接后重试上传"))] else []))%list)
|_=>None end.
Definition file_picker e parent s caption :=
 Node(part parent "attach")"attach" caption Roles.Field
  (ReceiveFile e (Services.connected(State.service_state s)) (Input.attach_files e))[].
Definition file_items e parent s :=
 let services:=State.service_state s in
 let connected:=Services.connected services in
 (map(attachment_node e parent)(draft_files(State.current_draft s e))++
   fold_right(fun upload rest=>match Services.upload_owner upload,upload_node connected parent upload with
    |Some owner,Some node=>if same_editor e owner then node::rest else rest|_,_=>rest end)[](Services.uploads services))%list.
Definition files e parent s caption :=
 region parent "attachments" caption Roles.Section
  (file_picker e parent s caption :: file_items e parent s).
Definition settings := Settings.view.

Definition account_login_view s : list(node Input.input) :=
 match Speech.sign_in(State.speech_state s)with
 |None=>[]
 |Some dialog=>
  let parent:="/account-sign-in" in
  let trigger:=Speech.login_trigger dialog in
  let fallback:=match Services.settings_return(State.service_state s)with
    |Some _=>part Settings.settings_root "close"|None=>"/main" end in
  let close:=Input.SpeechInput Speech.CloseLogin in
  let button key label emphasis action:=
    declared parent Roles.Button(Control key label emphasis(Input.SpeechInput action)Available) in
  let choose key label emphasis method:=button key label emphasis(Speech.ChooseLogin method)in
  let description key text:=information parent key Information.Description text in
  let status text:=information parent "status" Information.Status text in
  let code_key:=part(part parent "device-code")"value" in
  let methods:=button "methods" "Other sign-in methods" Secondary Speech.ReturnToMethods in
  let '(body, actions):=match Speech.login_stage dialog with
   |Speech.ChooseMethod=>(
     [region parent "login-methods" "Sign-in methods" Roles.Section
       [region parent "device-method" "" Roles.Section
         [choose "device" "Use a device code" Primary Speech.DeviceCode;
          description "device-help" "Recommended when Selvedge runs on a remote machine."];
        region parent "browser-method" "" Roles.Section
         [choose "browser" "Continue in a browser tab" Secondary Speech.BrowserTab;
          description "browser-help" "Use this when Selvedge runs on this computer or its callback port is forwarded."]]],
     [button "cancel" "取消" Secondary Speech.CloseLogin])
   |Speech.StartingLogin _ _=>([status "Starting sign-in…"],[button "cancel" "取消" Secondary Speech.CloseLogin])
   |Speech.BrowserOpened _=>(
     [status "Complete sign-in in the ChatGPT tab, then return here."],
     [button "close" "Close" Secondary Speech.CloseLogin;methods])
   |Speech.DeviceCodeShown _ url code expires copied=>(
     ([description "instructions" "Open ChatGPT verification and enter the code below. Only enter it on auth.openai.com.";
       Node(part parent "verification")"device-verification" "Open ChatGPT verification" Roles.Content(ExternalLink url)[];
       region parent "device-code-actions" "" Roles.Toolbar
        [read_only parent "device-code" "Device code" code;
         button "copy" "Copy code" Secondary (Speech.CopyLoginCode code_key)];
       description "expiry" (String.append "Expires " expires);
       description "security" "If prompted, enable device code authorization in your ChatGPT security settings.";
       status "Waiting for authorization…"] ++
       [information parent "copy-status" Information.Status
         (match copied with
          |Some true=>"Code copied."
          |Some false=>"Copy the selected code, or enter it manually."
          |None=>"" end)])%list,
     [button "cancel" "取消" Secondary Speech.CloseLogin;methods])
   |Speech.SignInFailed method reason=>(
     [status reason],
     [button "close" "Close" Secondary Speech.CloseLogin;
      methods;
      choose "retry" "Try again" Primary method])
   |Speech.SignedIn=>(
     [status "Signed in to ChatGPT."],[button "done" "Done" Primary Speech.CloseLogin])
   end in
  [Node parent "account-sign-in" "Sign in with ChatGPT" Roles.Dialog
    (LayerRegion(LayerBehavior ModalDialog false(Speech.login_occurrence dialog)
      (part parent "heading") trigger fallback trigger close false true))
    [dialog_header parent[title parent "Sign in with ChatGPT"];dialog_body parent body;dialog_actions parent actions]]
 end.

Theorem settings_preserves_return_attention snapshot s trigger :
 Services.settings_return (State.service_state s) = Some trigger ->
 exists tree, settings snapshot s = [tree] /\
 option_map layer_return_attention (layer_region (node_meaning tree)) =
   Some (Services.settings_focus_target trigger).
Proof.
 intros Open. unfold settings, Settings.view. rewrite Open.
 eexists. split; reflexivity.
Qed.

Definition directory_backend snapshot owner := match Identity.editor_task owner with
 |None=>Some WorkspaceBackend.Local
 |Some task=>settings<-ContextObservation.task_settings task snapshot;;
  match Selvedge.Kernel.Domain.settings_resource settings with
  |None=>Some WorkspaceBackend.Local
  |Some workspace=>value<-World.find_world "worktrees" "task_id" workspace snapshot;;
   bind(string_field "backend" value)WorkspaceBackend.decode
  end
 end.
Definition directory_git_status preview := match preview with
 |None=>None
 |Some SO.AwaitingDirectory=>Some("按 Enter 或点「前往」打开输入的目录。")
 |Some(SO.PreviewDirectory _ primary problem)=>Some(
  (if primary then "" else "将作为辅助目录添加。")++
  match problem with
  |None=>"可作为 Git 工作树的主目录。"
  |Some Submission.GitCheckPending=>"正在检查此目录是否支持 Git 工作树…"
  |Some Submission.GitCheckFailed=>"无法检查此目录是否支持 Git 工作树。"
  |Some _=>if primary then "主目录须位于包含提交的 Git 仓库中。"
    else "此目录不能用作 Git 工作树的主目录。" end)
 end.
Definition directory_view snapshot s :=
 let services:=State.service_state s in
 match Services.directory services with
 |Resource.Dormant=>[]
 |resource=>match resource_ticket resource,resource_request resource with
  |Some ticket,Some request=>match Services.directory_add_occurrence request with Some _=>[]|None=>
   let parent:="/directory-browser"in
   let owner:=Services.directory_editor request in
   let preview:=SO.directory_preview snapshot s in
   let git_status:=directory_git_status preview in
   let draft:=State.current_draft s owner in
   let source:=if SO.cloud_workspace_configured snapshot && SO.cloud_workspace_requested draft then
    [information parent "cloud-workspace-source" Information.Description(Experience.cloud_source_caption snapshot draft)]
    else[]in
   let caption:=match Services.directory_environment request with
    |Some id=>"选择 "++id++" 上的目录"
    |None=>match directory_backend snapshot owner with
      |Some WorkspaceBackend.Local=>"选择 Selvedge 主机上的目录"
      |Some WorkspaceBackend.TencentCvm=>"选择对话云端工作区中的目录"
      |None=>"选择目录" end end in
   let loading:="正在读取目录…" in
   let content:=match resource with
    |Resource.Loading _ _=>[information parent "loading" Information.Status loading]
    |Resource.Failed _ _ code=>
      region parent "failure" "" Roles.Alert [information parent "failure-detail" Information.Description(Services.directory_error_message code)]::
      (match Services.directory_previous request with None=>[]|Some path=>
       [declared parent Roles.Button(secondary "previous" ("返回上一个可用目录")
        (Input.ServiceInput(Services.VisitDirectory path)))]end)
    |Resource.Loaded _ _ catalog=>let entries:=Selvedge.Interaction.Codec.items "entries" catalog in
      (map(fun entry=>declared parent Roles.Button(secondary("directory/"++text "path" entry)(text "name" entry)
       (Input.ServiceInput(Services.VisitDirectory(text "path" entry)))))entries++
      (if flag "truncated" catalog then[information parent "truncated" Information.Description
        ("目录列表仅显示部分结果。")]else
        match entries,preview with
        |[],Some SO.AwaitingDirectory=>[]
        |[],_=>[information parent "empty-folders" Information.Status
          ("此目录没有子目录。")]
        |_,_=>[]end))%list
    |_=>[]end in
   let current_folder:=match resource with Resource.Loaded _ _ catalog=>
     match string_field "path" catalog with
     |Some path=>[information parent "directory-current-name" Information.GroupTitle
       (Selvedge.Interaction.Experience.Model.directory_basename path)]
     |None=>[]end
     |_=>[]end in
   let parent_path:=match resource with
     |Resource.Loaded _ _ catalog=>string_field "parent" catalog
     |_=>None end in
   let parent_action:=declared parent Roles.Button
    (Control "parent" ("上一级") Secondary
     (Input.ServiceInput(match parent_path with Some path=>Services.VisitDirectory path|None=>Services.GoDirectory end))
     (match parent_path with Some _=>Available|None=>Unavailable "" end)) in
   let choose_availability:=match resource with
     |Resource.Loaded _ _ _=>if SO.directory_selection_allowed preview
      then Available else Unavailable ""
     |Resource.Loading _ _=>Busy ""
     |Resource.Failed _ _ _|Resource.Dormant=>Unavailable "" end in
   let navigation:=region parent "directory-location-actions" ("目录导航") Roles.Section
        [parent_action;
         Node(part parent "location")"directory-location" ("目录路径") Roles.Field
          (EnterDirectory owner (Services.directory_location services)
           (fun value=>option_map(fun path=>Input.ServiceInput(Services.WriteDirectoryLocation path))(as_string value))
           (Some(Input.ServiceInput Services.GoDirectory)))[];
         declared parent Roles.Button(secondary "go" ("前往")(Input.ServiceInput Services.GoDirectory))] in
   let checks:=((match resource,git_status with Resource.Loaded _ _ _,Some status=>
    [information parent "directory-git-status" Information.Status status]|_,_=>[]end)++
    (match preview with Some(SO.PreviewDirectory _ _ (Some Submission.GitCheckFailed))=>
     [declared parent Roles.Button(secondary "retry-git" ("重试 Git 检查")(Input.ServiceInput Services.GoDirectory))]|_=>[]end))%list in
   [Node parent "directory-browser" caption Roles.Dialog
    (LayerRegion(LayerBehavior ModalDialog false ticket (part parent "location")
     (Services.directory_trigger request)"/main"(Services.directory_trigger request)
     (Input.ServiceInput Services.CloseDirectory)true true))
    [dialog_header parent [title parent caption];
     dialog_body parent((source++navigation::
      [region parent "folders" ("子目录") Roles.Section (current_folder++content);
       region parent "directory-check" "" Roles.Section checks])%list);
     dialog_actions parent
      [declared parent Roles.Button(secondary "cancel" ("取消")(Input.ServiceInput Services.CloseDirectory));
       declared parent Roles.PrimaryButton(Control "choose" ("使用此目录") Secondary
        (Input.ServiceInput Services.ChooseDirectory) choose_availability)]]] end
  |_,_=>[]end end.
Definition preview_view s :=match Services.preview(State.service_state s)with
|Resource.Dormant=>[]
|resource=>match resource_ticket resource,resource_request resource with
 |Some ticket,Some request=>let parent:="/file-preview"in
  let body:=match resource with
    |Resource.Loading _ _=>[read_only parent "loading" "预览" "正在加载预览…"]
    |Resource.Failed _ _ reason=>[read_only parent "failure" "Preview failed"reason]
    |Resource.Loaded _ _ url=>if String.prefix "image/"(asset_mime(Services.preview_file request))then
      [Node(part parent "image")"preview-image" ""Roles.Content(Image url(asset_name(Services.preview_file request)))[]]else []
    |_=>[]end in
  [Node parent "file-preview"(asset_name(Services.preview_file request))Roles.Dialog
   (LayerRegion(LayerBehavior ModalDialog false ticket parent(Services.preview_trigger request)"/main"(Services.preview_trigger request)
    (Input.ServiceInput Services.ClosePreview)true true))
   ([dialog_header parent [title parent(asset_name(Services.preview_file request));
     declared parent Roles.Button(secondary "close" "Close preview"(Input.ServiceInput Services.ClosePreview))]] ++
    (match body with []=>[]|_=>[dialog_body parent body]end) ++
    [dialog_actions parent[declared parent Roles.Button
      (Control "download" "下载" Secondary(Input.ServiceInput(Services.Download(Services.preview_file request)))
       (match resource with Resource.Loaded _ _ _=>Available|_=>Unavailable "The preview is not ready"end))]])%list]
 |_,_=>[]end end.
