From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json Numbers TextJson.
From Selvedge.Adapters Require Common ProviderCatalog.
From Selvedge.Features Require BoardFilter.
From Selvedge.Interaction.Experience Require Read.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Codec Identity.
From Selvedge.Interaction.Submission Require Fields.
From Selvedge.Browser.Session Require Import Appearance Input Services State.
From Selvedge.Browser.Session Require Configuration Speech.
From Selvedge.Programming Require Import Resource.
From Selvedge.Browser.Scene Require Import Surface Model Construction.
From Selvedge.Browser.Presentation Require Import Projection.
From Selvedge.Browser.Presentation Require Roles Information ModelProfiles ConfigurationForms Navigation.
Import ListNotations.
Open Scope string_scope.

Module Config := Configuration.Config.

Definition settings_root := "/settings".
Definition conversation_titles_label := "对话标题".

Definition section_label section :=
 match section with
 | SettingsGeneral => "常规" | SettingsModels => "模型" | SettingsTools => "连接器"
 | SettingsExtensions => "扩展"
 | SettingsTasks => "任务" | SettingsContext => "上下文" | SettingsConnection => "服务"
 | SettingsArchived => "已归档会话"
 end.
Definition editor_context parent section : node Input.input :=
 information parent "settings-editor-context" Information.Description
   (Navigation.settings_label ++ " / " ++ section_label section).
Definition same_section left right :=
 String.eqb (settings_section_name left) (settings_section_name right).
Inductive settings_group_content :=
| AppearanceSettings
| ConversationSettings (instructions : list string)
| LocalService
| ConfigurationSettings (paths : list (list string))
| ContextSources.

Record settings_section_design := SectionDesign {
 section_primary : option (string * list string);
 section_groups : list (string * string * settings_group_content)
}.

(* The primary collection owns the page's introductory copy and Add action.
   Its entries precede the secondary groups, which follow this reading order. *)
Definition section_design section : settings_section_design :=
 match section with
 | SettingsGeneral => SectionDesign None
   [("appearance", "", AppearanceSettings);
    ("conversation", "对话默认设置", ConversationSettings ["instructions"])]
 | SettingsModels => SectionDesign (Some ("model-configurations", ["profiles"]))
   [("model-services", "", ConfigurationSettings [["chatgpt"]; ["reasoning_evaluators"]])]
 | SettingsTools => SectionDesign (Some ("tool-connections", ["mcp"]))
   [("project-sharing", "", ConfigurationSettings [["chatgpt_plugin"]])]
 | SettingsExtensions => SectionDesign None
   [("tool-sources", "", ConfigurationSettings [["plugins"]; ["skills"]])]
 | SettingsTasks => SectionDesign None
   [("limits", "任务限制", ConfigurationSettings [["max_fork"]; ["max_descendants"]]);
    ("workspaces", "", ConfigurationSettings [["cloud"]; ["execution_environments"]])]
 | SettingsContext => SectionDesign None
   [("compaction", "上下文压缩",
      ConfigurationSettings [["compaction"; "enabled"]; ["compaction"; "background_percent"];
       ["compaction"; "blocking_percent"]; ["compaction"; "idle_lead_ms"]]);
    ("model-limits", "", ConfigurationSettings [["compaction"; "targets"]]);
    ("sources", "上下文来源", ContextSources)]
 | SettingsConnection => SectionDesign None
   [("connection", "", LocalService);
    ("binding", "本机监听", ConfigurationSettings [["host"]; ["port"]]);
    ("remote", "", ConfigurationSettings [["remote"]])]
 | SettingsArchived => SectionDesign None []
 end.

Definition primary_group design :=
 option_map (fun '(key, path) => (key, "", ConfigurationSettings [path])) (section_primary design).

Definition configuration_groups section :=
 let design := section_design section in
 match primary_group design with
 | Some group => group :: section_groups design
 | None => section_groups design
 end.

Definition primary_collection section := option_map snd (section_primary (section_design section)).

Definition same_setting_root (left right : list string) :=
 match left, right with
 | root :: _, candidate :: _ => String.eqb root candidate
 | _, _ => false
 end.

(* Configured families keep their descendants in the same section. The
   conversation instructions are a single setting. Context owns unlisted paths. *)
Definition declares_setting section path :=
 existsb (fun '(_, _, content) =>
   match content with
   | ConversationSettings instructions => String.eqb (Config.setting_key instructions) (Config.setting_key path)
   | ConfigurationSettings paths => existsb (same_setting_root path) paths
   | _ => false
   end) (configuration_groups section).

Definition section_for path :=
 value_or SettingsContext (find (fun section => declares_setting section path) settings_sections).

Definition copy path : string * string :=
 match path with
 | ["instructions"] => ("对话指引", "适用于新建对话。")
 | ["profiles"] => ("模型配置", "选择对话可用的模型及其提供方。")
 | ["chatgpt"] => ("ChatGPT 模型", "允许对话使用 ChatGPT 账号中的模型。")
 | ["reasoning_evaluators"] => ("推理评估器", "用于评估自适应推理结果的服务。")
 | ["mcp"] => ("MCP 服务器", "通过 MCP 连接工具和资源。")
 | ["plugins"] => ("插件", "扩展对话可用的功能。")
 | ["skills"] => ("技能来源", "自动查找服务和项目目录中的技能。可添加 SKILL.md 文件路径。")
 | ["chatgpt_plugin"] => ("ChatGPT 应用连接", "允许 ChatGPT 应用访问选定项目。")
 | ["max_fork"] => ("直接分支上限", "每个对话能创建的直接分支数。")
 | ["max_descendants"] => ("分支总数上限", "从同一根对话派生的全部分支数。")
 | ["cloud"] => ("云端工作区", "通过腾讯云为对话创建工作区。")
 | ["execution_environments"] => ("远程执行连接", "连接变更在本机服务重启后生效。")
 | ["execution_receiver"] => ("远程执行接收器", "让已配对的 Selvedge 主机在这台机器上执行任务。")
 | ["shared_mcp"] => ("远程 MCP 工具", "从已连接的执行环境引入对方导出的 MCP 服务器。")
 | ["compaction"; "enabled"] => ("自动压缩", "接近模型的上下文上限时，摘要较早的内容。")
 | ["compaction"; "background_percent"] => ("后台压缩阈值（%）", "达到阈值后在后台压缩，对话可继续运行。")
 | ["compaction"; "blocking_percent"] => ("等待压缩阈值（%）", "达到阈值后，等压缩完成再发送下一次请求。")
 | ["compaction"; "idle_lead_ms"] => ("空闲提前量（秒）", "在缓存过期前提前多久开始压缩，可精确到 0.001 秒。")
 | ["compaction"; "targets"] => ("模型上下文限制", "按模型配置设置上下文窗口和压缩方式。")
 | ["host"] => ("监听地址", "服务启动时绑定的回环地址。")
 | ["port"] => ("监听端口", "服务启动时使用的端口。填 0 自动选择可用端口。")
 | ["remote"] => ("远程控制中继", "设置配对远程控制设备所用的中继。")
 | _ => (String.concat " / " path, "")
 end.
Definition open_label path :=
 match path with
 | ["chatgpt"] => "配置账号访问" | ["remote"] => "配置中继"
 | ["instructions"] => "编辑指引"
 | ["cloud"] => "配置云端工作区" | ["compaction"; "targets"] => "编辑限制"
 | _ => "编辑" ++ fst (copy path)
 end.
Definition save_label path :=
 match path with
 | ["profiles"] => "保存模型配置" | ["reasoning_evaluators"] => "保存评估器"
 | ["chatgpt"] => "保存账号访问设置" | ["chatgpt_plugin"] => "保存连接"
 | ["mcp"] => "保存服务器" | ["plugins"] => "保存插件" | ["skills"] => "保存来源"
 | ["remote"] => "保存中继" | ["cloud"] => "保存云端设置"
 | ["compaction"; "targets"] => "保存限制"
 | ["instructions"] => "保存指引" | ["host"] => "保存地址" | ["port"] => "保存端口"
 | _ => "保存"
 end.

Definition action parent key label emphasis (enabled : bool) input : node Input.input :=
 declared parent Roles.Button (Control key label emphasis (Input.ServiceInput input)
   (if enabled then Available else Unavailable "当前不可用")).
Definition button parent key label := action parent key label Secondary.
Definition note parent key text : node Input.input := information parent key Information.Description text.
Definition named_region parent key label (children : list (node Input.input)) := region parent key label Roles.Section children.
Definition title_block parent label description controls :=
 let heading := part parent "settings-title" in
 named_region parent "settings-title" ""
   [named_region heading "settings-row" ""
      [named_region heading "settings-copy" ""
         (title heading label :: if String.eqb description "" then [] else [note heading "description" description]);
       named_region heading "settings-controls" "" controls]].
Definition section_group parent key label rows : list (node Input.input) :=
 match rows with
 | [] => []
 | _ => [Node (part parent key) "settings-group" "" Roles.Section Region
       ((if String.eqb label "" then [] else [group_title (part parent key) label]) ++ rows)]
 end.
Definition copy_nodes parent label description : list (node Input.input) :=
 information parent "setting-name" Information.FieldLabel label ::
   (if String.eqb description "" then [] else [note parent "description" description]).
(* A setting owns its name, help, control and any details revealed by that
   control. The row can change columns without moving the details to another
   setting or turning the edit into a navigation destination. *)
Definition row parent key label description controls below : node Input.input :=
 let id := part parent key in
 Node id "settings-item" "" Roles.Section Region
   (Node (part id "row") "settings-row" "" Roles.Section Region
     [named_region id "settings-copy" "" (copy_nodes (part id "settings-copy") label description);
      named_region id "settings-controls" "" controls] :: below).

Definition configuration_field parent key label multiline raw options enabled path :=
 ModelProfiles.field parent key label multiline raw options enabled (Services.EditConfigurationAt path).
Definition active_raw path view :=
 draft <- Configuration.current_draft view ;;
 if Configuration.matches_path path draft then Some (Configuration.draft_input draft) else None.
Definition value_label value :=
 match value with JBool true => "开启" | JBool false => "关闭" | _ => Config.display_value value end.
Definition options_for raw options :=
 let choices := map (fun value => Fields.ChoiceValue (render_json value) (value_label value)) options in
 if existsb (fun value => String.eqb (render_json value) raw) options then choices
 else Fields.ChoiceValue raw "请选择" :: choices.
Definition can_edit path services :=
 Services.connected services && Configuration.can_select path (service_configuration services).

Definition write_status parent view : list (node Input.input) :=
 match Configuration.writing view with
 | Loading _ _ => [information parent "saving" Information.Status "正在保存…"]
 | Failed _ _ reason => [information parent "save-error" Information.Status
    (if String.prefix "remote requires only relay_url:" reason then
      "请输入 HTTPS 中继源地址，例如 https://relay.example.com。地址不能包含路径、查询参数、片段或登录凭据，端口须为默认的 443。"
     else reason)]
 | Loaded _ _ _ => [information parent "saved" Information.Status "设置已保存"]
 | Dormant => []
 end.
Definition is_resettable := Config.can_reset.
Definition reset_button parent entry enabled label :=
 if is_resettable entry then [button parent "restore-default" label enabled Services.ResetConfiguration] else [].
Definition save_enabled view enabled :=
 enabled && Configuration.dirty view && Configuration.can_assign view.
Definition boolean_control parent path label raw (enabled : bool) :=
 let key := "setting-switch" in
 let on := String.eqb raw "true" in
 Node (part parent key) key label Roles.Button
   (Choice ToggleChoice on ""
     (Control key label Secondary (Input.ServiceInput
       (Services.SetConfigurationAt path (if on then "false" else "true")))
       (if enabled then Available else Unavailable "请等待当前设置保存完成"))) [].
Definition compact_setting parent services entry :=
 let path := Config.setting_path entry in
 let key := Config.setting_key path in
 let '(label, description) := copy path in
 let view := service_configuration services in
 let enabled := can_edit path services in
 let draft := active_raw path view in
 let raw := value_or (Config.initial_input entry) draft in
 let id := part parent key in
 let controls := part id "settings-controls" in
 let widget := match Config.setting_input entry with
 | Config.Boolean => boolean_control controls path label (Config.initial_input entry) enabled
 | Config.Number => configuration_field controls "setting-number" label false raw None enabled path
 | Config.Choice options => configuration_field controls "setting-value" label false raw
       (Some (options_for raw options)) enabled path
 | _ => configuration_field controls "setting-value" label false raw None enabled path
 end in
 let defaults := if is_resettable entry && negb (Configuration.dirty view) then
   [button controls "restore-default" "恢复默认" enabled (Services.ResetConfigurationAt path)] else [] in
 let bar := part id "setting-feedback" in
 let updates := match draft with
 | Some _ =>
   (write_status bar view ++
    if Configuration.dirty view then
      [button bar "cancel" "撤销编辑" enabled Services.CancelConfigurationEdit;
       action bar "save" (match Config.setting_input entry with Config.Boolean => "重试保存" | _ => save_label path end)
         Primary (save_enabled view enabled) Services.SetConfiguration]
    else [])%list
 | None => []
 end in
 row parent key label description (widget :: defaults)
   (match updates with [] => [] | _ => [region id "setting-feedback" "" Roles.DialogActions updates] end).

Definition skills_setting parent services entry :=
 let path := Config.setting_path entry in
 let id := part parent (Config.setting_key path) in
 let view := service_configuration services in
 let raw := active_raw path view in
 let enabled := can_edit path services in
 let source := value_or (Config.setting_value entry) (bind raw TextJson.parse_json) in
 let paths := Common.items source in
 let '(label, description) := copy path in
 let footer := part id "setting-feedback" in
 let changes := match raw with
   | Some _ =>
     (write_status footer view ++
      if Configuration.dirty view then
        [button footer "cancel" "撤销编辑" enabled Services.CancelConfigurationEdit;
         declared footer Roles.Button (Control "save" (save_label path) Primary
           (Input.ServiceInput Services.SetConfiguration)
           (if save_enabled view enabled then Available
            else if enabled then Unavailable "请输入完整的技能文件路径"
            else Unavailable "请等待当前操作完成"))]
      else [])%list
   | None => []
   end in
 region parent (Config.setting_key path) label Roles.Section
   (group_title id label :: note id "description" description ::
    ConfigurationForms.value_list id "paths" "" "路径" (JString "") paths enabled JString
      (ConfigurationForms.assign path) ::
    match changes with [] => [] | _ => [region id "setting-feedback" "" Roles.DialogActions changes] end).

Definition child_items path value := value_or [] (Configuration.collection_members path value).
Definition meaningful text := negb (String.eqb text "").
Definition detail_join left right :=
 if meaningful left then if meaningful right then left ++ " · " ++ right else left else right.
Definition item_detail path value :=
 match path with
 | ["profiles"] =>
   let model := Common.text (Common.get value "model") in
   let provider := match ProviderCatalog.backend value with
       | Some registered => ModelProfiles.provider_label registered
       | None => Common.text (Common.get value "provider") end in
   if String.eqb provider (ModelProfiles.provider_label ProviderCatalog.Offline) && String.eqb model "echo" then provider
   else detail_join provider model
 | ["reasoning_evaluators"] => detail_join
     (value_or "vercel" (as_string (Common.get value "provider"))) (Common.text (Common.get value "model"))
 | ["mcp"] | ["plugins"] => Common.text (Common.get value "command")
 | ["execution_environments"] => Common.str value "url"
 | ["chatgpt_plugin"] =>
   let count := List.length (Common.items (Common.get value "project_ids")) in
   show_natural (N.of_nat count) ++ " 个项目"
 | _ => ""
 end.
Definition summary_lines parent path value : list (node Input.input) :=
 match path with
 | ["remote"] => match Common.get value "relay_url" with
      | JString url => [note parent "current-value" url] | _ => [] end
 | ["cloud"] => match Common.get value "tencent_cvm" with
      | JObject _ => [note parent "current-value"
        (detail_join "腾讯云" (Common.text (Common.get (Common.get value "tencent_cvm") "region")))]
      | _ => [] end
 | ["compaction"; "targets"] =>
    map (fun '(index, item) =>
      let id := part parent ("target-summary-" ++ ConfigurationForms.index_label index) in
      Node id "settings-summary-item" "" Roles.Section Region
        (copy_nodes id (Common.text (Common.get item "profile"))
          (match Common.get item "window_tokens" with JNumber amount => amount ++ " 个 token" | _ => "" end)))
      (ConfigurationForms.indexed (Common.items value))
 | _ => map (fun '(index, item) => note parent
      ("item-" ++ ConfigurationForms.index_label index) (Config.display_value item))
      (ConfigurationForms.indexed (Common.items value))
 end.

(* The overview owns the saved values and the entry point. A focused editor
   is a separate layer and returns to the same entry point when it closes. *)
Definition setting_entry_parent path := part settings_root (Config.setting_key path).
Definition edit_item_key name := part "edit" name.
Definition remove_item_key name := part "remove" name.
Definition remove_from_overview path :=
 match path with ["execution_environments"] => true | _ => false end.
Definition editor_trigger path key := part (setting_entry_parent path) key.
Definition editor_button_with_status path key caption label status input : node Input.input :=
 let id := editor_trigger path key in
 Node id "edit-setting" label Roles.Button
   (Activate (Control key label Secondary (Input.ServiceInput input) status))
   [information id "label" Information.OptionLabel caption].
Definition editor_button path key caption label (enabled : bool) input :=
 editor_button_with_status path key caption label
   (if enabled then Available else Unavailable "请先完成当前编辑") input.

Definition account_sign_in_button parent label unavailable (speech : Speech.speech) : node Input.input :=
 let key := "sign-in" in
 declared parent Roles.Button (Control key label Secondary
   (Input.SpeechInput (Speech.Authorize (part parent key)))
   (if Speech.can_authorize speech then Available else Unavailable unavailable)).
Definition sign_in_button parent := account_sign_in_button parent
 "使用 ChatGPT 登录" "当前无法登录".

Definition form_setting parent services speech entry :=
 let path := Config.setting_path entry in
 let key := Config.setting_key path in
 let id := part parent key in
 let saved := Config.setting_value entry in
 let '(label, description) := copy path in
 let description := match path, saved with
   | ["chatgpt"], JBool false => "已关闭 ChatGPT 账号访问。"
   | _, _ => description end in
 let lines := summary_lines (part id "settings-values") path saved in
 row parent key label description
   ((match path, Speech.connections speech with
    | ["chatgpt"], [] => match saved with
      | JBool false => [] | _ => [account_sign_in_button (part id "settings-controls")
         "使用 ChatGPT 登录" "当前无法登录" speech] end
    | _, _ => [] end) ++
    [editor_button path "open" (open_label path) (open_label path)
      (can_edit path services) (Services.SelectConfiguration path)])
   (match lines with [] => [] | _ => [named_region id "settings-values" "" lines] end).

Definition guidance_setting parent services path :=
 let configuration := service_configuration services in
 let status := match Configuration.catalog configuration with
   | Loading _ _ => Unavailable "正在加载服务设置"
   | Loaded _ _ snapshot =>
     match Config.find_setting path snapshot with
     | Some _ => if can_edit path services then Available else Unavailable "请先完成当前编辑"
     | None => Unavailable "服务未提供对话指引"
     end
   | _ => Unavailable "服务设置尚未加载"
   end in
 let '(label, description) := copy path in
 let action := open_label path in
 row parent (Config.setting_key path) label description
   [editor_button_with_status path "open" action action status (Services.SelectConfiguration path)] [].

(* The overview enumerates saved objects. Draft edits and removals become
   visible here after a successful write. *)
Definition collection_add services path item :=
 button (setting_entry_parent path) "begin-add" ("添加" ++ item) (can_edit path services)
   (Services.BeginAddConfigurationItem path).

(* The editable collections inherit empty lists. Resetting a saved empty
   list has no effect on the entries. *)
Definition collection_reset_has_effect entry :=
 is_resettable entry &&
 match Configuration.collection_root (Config.setting_path entry), Config.setting_value entry with
 | Some (Configuration.ObjectEntries None), JObject [] => false
 | Some (Configuration.ObjectEntries (Some wrapper)), JObject [(key, JObject [])] => negb (String.eqb key wrapper)
 | Some (Configuration.ArrayEntries _), value =>
     match Configuration.collection_members (Config.setting_path entry) value with
     |Some _=>false |None=>true end
 (* DEFENSE: Editable snapshots can reflect malformed file contents. Keep
    Reset available for recovery even when there are no readable entries. *)
 | _, _ => true
 end.

Definition collection_controls parent services entry item :=
 let path := Config.setting_path entry in
 collection_add services path item ::
 if collection_reset_has_effect entry then
   [button parent "restore-default" "恢复列表默认值" (can_edit path services)
     (Services.ResetConfigurationAt path)] else [].

Definition collection_setting parent services entry item (page_collection : bool) :=
 let path := Config.setting_path entry in
 let key := Config.setting_key path in
 let id := part parent key in
 let list_id := part id "settings-entries" in
 let header := part id "settings-collection-heading" in
 let view := service_configuration services in
 let enabled := can_edit path services in
 let entries := child_items path (Config.setting_value entry) in
 let '(label, description) := copy path in
 let entry_row '(name, value) :=
   row list_id (part "entry" name) name (item_detail path value)
     ([editor_button path (edit_item_key name) "编辑" ("编辑「" ++ name ++ "」") enabled
        (Services.SelectConfigurationItem path name)] ++
      if remove_from_overview path then
        [editor_button path (remove_item_key name) "移除" ("移除「" ++ name ++ "」") enabled
          (Services.BeginRemoveConfigurationItem path name)]
      else [])%list [] in
 let entries_body := named_region id "settings-entries" label (match entries with
    | [] => [note list_id "description" (if collection_reset_has_effect entry
                then "无法读取" ++ label ++ "列表。"
                else match path with
                  | ["profiles"] => "暂无自定义模型配置。"
                  | _ => "暂无" ++ label ++ "。"
                  end)]
    | _ => map entry_row entries
    end) in
 let feedback := match active_raw path view, Configuration.writing view with
   | Some _, Loading _ _ | Some _, Failed _ _ _ => write_status (part id "feedback") view
   | _, _ => []
   end in
 let heading := if page_collection then [] else
   [named_region id "settings-row" ""
     [named_region header "settings-copy" ""
        [group_title header label; note header "description" description];
      named_region header "settings-controls" "" (collection_controls header services entry item)]] in
 Node id "settings-collection" "" Roles.Section Region
   (heading ++ entries_body :: feedback)%list.

Definition normal_entry parent services speech primary entry :=
 let path := Config.setting_path entry in
 match path, ConfigurationForms.collection_item path with
 | ["skills"], _ => skills_setting parent services entry
 | _, Some item => collection_setting parent services entry item
     (match primary with Some main => String.eqb (Config.setting_key main) (Config.setting_key path)
       | None => false end)
 | _, None => if Configuration.focused_editor entry then form_setting parent services speech entry
           else compact_setting parent services entry
 end.

Definition catalog_entries services :=
 match Configuration.available (service_configuration services) with
 | Some snapshot => Config.entries snapshot | None => [] end.
Definition entries_for_paths services paths :=
 match Configuration.available (service_configuration services) with
 | Some snapshot => flat_map (fun path => match Config.find_setting path snapshot with
       | Some entry => [entry] | None => [] end) paths
 | None => []
 end.

Definition page_heading parent services section :=
 let label := section_label section in
 match primary_collection section with
 | None => title_block parent label "" []
 | Some path =>
   let controls := match entries_for_paths services [path], ConfigurationForms.collection_item path with
     | entry :: _, Some item => collection_controls (part parent "settings-title") services entry item
     | _, _ => [] end in
   title_block parent label (snd (copy path)) controls
 end.

Definition appearance_sample parent key : node Input.input :=
 let sample := part parent key in
 let rail := part sample "theme-sample-rail" in
 let main := part sample "theme-sample-main" in
 let composer := part main "theme-sample-composer" in
 let text parent name value := Node (part parent name) name "" Roles.Content (ReadOnly value) [] in
 region parent key "" Roles.Decorative
   [region sample "theme-sample-rail" "" Roles.Decorative
      [text rail "theme-sample-brand" "Selvedge";
       text rail "theme-sample-task" Navigation.all_conversations_label];
    region sample "theme-sample-main" "" Roles.Decorative
      [text main "theme-sample-title" Navigation.new_conversation_label;
       region main "theme-sample-composer" "" Roles.Decorative
         [text composer "theme-sample-prompt" "输入消息…";
          text composer "theme-sample-send" "↑"]]].

Definition appearance parent current :=
 let section := part parent "theme" in
 let id := part (part section "settings-controls") "theme-options" in
 let themes := [("浅色", Appearance.LightAppearance); ("跟随系统", Appearance.SystemAppearance); ("深色", Appearance.DarkAppearance)] in
 named_region parent "theme" ""
   [group_title section "外观";
    Node id "theme-options" "颜色主题" Roles.Section ChoiceGroup
     (map (fun '(label, theme) =>
        let key := Appearance.appearance_name theme in
        let choice := part id key in
        let light := appearance_sample choice "theme-sample-light" in
        let dark := appearance_sample choice "theme-sample-dark" in
        let samples := match theme with
          | Appearance.LightAppearance => [light]
          | Appearance.DarkAppearance => [dark]
          | Appearance.SystemAppearance => [light; dark]
          end in
        Node choice ("theme-" ++ key) label Roles.Button
          (Choice SingleChoice (String.eqb key (Appearance.appearance_name current)) ""
             (secondary key label (Input.ServiceInput (Services.ChooseAppearance theme))))
          (samples ++ [Node (part choice "theme-choice-label") "theme-choice-label" "" Roles.Content (ReadOnly label) []])%list) themes)].

Definition connection_failure_message := "无法连接到 Selvedge，正在自动重试。".
Definition reconnect_label := "立即重连".

Definition local_connection parent services :=
 let id := part (part parent "local") "settings-controls" in
 match Services.connection services with
 | ConnectionReady _ => row parent "local" "本地服务" ""
      [information id "service-connected" Information.OptionLabel "已连接"] []
 | ConnectionLoading _ => row parent "local" "本地服务" ""
      [information id "service-connecting" Information.Status "连接中"] []
 | ConnectionDormant => row parent "local" "本地服务" "将当前浏览器连接到 Selvedge。"
      [button id "connect" "连接" true Services.Connect] []
 | ConnectionFailed _ reason | ConnectionRetrying _ reason | ConnectionRevoked _ reason =>
      row parent "local" "本地服务" connection_failure_message
        [button id "connect" reconnect_label true Services.Connect]
        [information (part parent "local") "service-error" Information.Description reason]
 end.
Definition overview root parent section services speech groups :=
 let render_group '(key, label, content) :=
   let id := part parent key in
   let render_entries := map (normal_entry id services speech (primary_collection section)) in
   let body :=
     match content with
     | AppearanceSettings => [appearance id (Services.theme services)]
     | ConversationSettings instructions =>
       [guidance_setting id services instructions;
        row id "title-prompts" conversation_titles_label "选择生成标题的模型和提示词。"
           [declared root Roles.Button (secondary "title-prompts" "编辑标题设置"
              (Input.OpenEditor (TitlePrompts ConversationTitles) (part root "title-prompts")))] []]
     | LocalService => [local_connection id services]
     | ConfigurationSettings paths => render_entries (entries_for_paths services paths)
     | ContextSources =>
       let unlisted entry :=
         let path := Config.setting_path entry in
         same_section (section_for path) section && negb (declares_setting section path) in
       render_entries (filter unlisted (catalog_entries services))
     end in
   section_group parent key label body in
 flat_map render_group groups.

Definition catalog_status parent services :=
 let load label := button parent "load-configuration" label (Services.connected services) Services.LoadConfiguration in
 match Configuration.catalog (service_configuration services) with
 | Dormant => if Services.connected services then [load "加载服务设置"]
       else [note parent "connection-needed" "连接本地服务后可编辑设置。"]
 | Loading _ _ => [information parent "loading" Information.Status "正在加载服务设置…"]
 | Failed _ _ reason => [information parent "load-error" Information.Status reason; load "重新加载设置"]
 | Loaded _ _ _ => []
 end.
Definition draft_notice parent services :=
 let view := service_configuration services in
 match Services.requested_settings_section services with
 |Some target =>
   let id := part parent "draft-notice" in
   let saving := Configuration.pending view in
   let dirty := Configuration.has_unsaved_work view in
   let destination := "「" ++ section_label target ++ "」" in
   let message := if saving then "正在保存。保存结束后可以前往" ++ destination ++ "。"
     else if dirty then "有未保存的修改。前往" ++ destination ++ "将丢弃这些修改。"
     else "可以前往" ++ destination ++ "。" in
   [named_region parent "draft-notice" ""
     [information id "description" Information.Status message;
      button id "keep-editing" "留在当前设置" true Services.KeepEditingSettings;
      button id "discard-and-switch" (if dirty then "丢弃修改并切换" else "切换设置") (negb saving)
        Services.DiscardSettingsAndSwitch]]
 |None => []
 end.

Definition navigation parent current : list (node Input.input) :=
 let id := part parent "settings-nav" in
 let section_choice section :=
   let key := settings_section_name section in
   let label := section_label section in
   Node (part id key) "settings-category" label Roles.Button
     (Choice SingleChoice (same_section current section) ""
       (secondary key label (Input.ServiceInput (Services.SelectSettingsSection section)))) [] in
 [Node id "settings-nav" "设置分类" Roles.Section ChoiceGroup
   (map section_choice settings_sections)].

(* The same category choice moves from the rail to the settings heading
   when the rail would take up the document's reading space. *)
Definition compact_navigation parent current :=
 let options := map (fun section => Fields.ChoiceValue (settings_section_name section) (section_label section)) settings_sections in
 named_region parent "settings-mobile-nav" ""
   [Node (part parent "settings-section-picker") "settings-section-picker" "设置分类" Roles.Field
     (ConfigurationField false (settings_section_name current) (Some options) true
       (fun value => option_map (fun section => Input.ServiceInput (Services.SelectSettingsSection section))
         (bind (as_string value) decode_settings_section))) []].
(* Changing the category changes the scroll document. Editing a setting
   within it preserves the document and its scroll position. *)
Definition archived_conversations snapshot parent services :=
 let id := part parent "archived-list" in
 let raw := Services.archived_query services in
 let query := BoardFilter.lower_text (BoardFilter.trim raw) in
 let search := Node (part parent "archived-query") "archived-query" "按标题搜索已归档会话" Roles.Field
   (SearchChoices raw (fun value => option_map
     (fun text => Input.ServiceInput (Services.WriteArchivedQuery text)) (as_string value))) [] in
 search :: match Read.tasks snapshot with
 | None => [information parent "archive-unavailable" Information.Status "暂时无法读取已归档会话。"]
 | Some tasks =>
   let archived:=filter Read.task_archived tasks in
   let counts:=Navigation.title_counts archived in
   let rows := rev (filter (fun task=>
     BoardFilter.contains query (BoardFilter.lower_text (Read.task_title task))) archived) in
   match rows with
   | [] => [information parent "archive-empty" Information.Status
       (if String.eqb query "" then "还没有已归档会话。" else "没有匹配该标题的已归档会话。")]
   | _ => [Node id "archived-list" "已归档会话" Roles.Section Region
       (map (fun task =>
         let key:="archived/"++show_natural(Read.task_id task) in
         let title:=Read.task_title task in
         let action:=Input.OpenArchivedConversation (Read.task_id task) in
         match Navigation.task_identity_hint counts task with
         |None=>declared id Roles.Button (secondary key title action)
         |Some hint=>
           let caption:=title++" · "++hint in
           Node (part id key) key caption Roles.Button (Activate (secondary key caption action))
             [information (part id key) "task-visible-title" Information.OptionLabel title;
              information (part id key) "task-identity" Information.Description hint]
         end) rows)]
   end
 end.

Definition content snapshot root parent section services speech :=
 let id := part parent ("settings-content/" ++ settings_section_name section) in
 let design := section_design section in
 let status := catalog_status id services in
 let header := page_heading id services section in
 (* The primary collection shares the page heading and its controls. *)
 let body := match section, primary_group design, section_groups design with
   | SettingsArchived, _, _ => header :: archived_conversations snapshot id services
   | SettingsGeneral, _, appearance_group :: other_groups =>
       (header :: overview root id section services speech (appearance_group :: other_groups) ++ status)%list
   | _, Some group, groups =>
       named_region id "settings-primary" ""
         (header :: status ++ overview root id section services speech [group]) ::
       overview root id section services speech groups
   | _, _, groups =>
       (header :: status ++ overview root id section services speech groups)%list
   end in
 Node id "settings-content" "" Roles.Section Region body.

Definition view snapshot s :=
 let services := State.service_state s in
 match Services.settings_return services with
 | None => []
 | Some trigger =>
   let root := settings_root in
   let body := part root "body" in
   let section := Services.settings_section services in
   [Node root "settings" Navigation.settings_label Roles.Dialog
      (LayerRegion (LayerBehavior ModalDialog false (State.generation (State.navigation_state s))
        (part root "close") (Services.settings_focus_target trigger) "/main" trigger
        (Input.ServiceInput Services.CloseSettings) true true))
       [dialog_header root
         ([named_region root "settings-identity" ""
           [declared root Roles.Button (secondary "close" "关闭设置" (Input.ServiceInput Services.CloseSettings));
            title root Navigation.settings_label];
          compact_navigation root section] ++ draft_notice root services);
       dialog_body root (navigation body section ++ [content snapshot root body section services (State.speech_state s)])]]
 end.

Definition configuration_action_with_status parent key caption label emphasis status input : node Input.input :=
 let id := part parent key in
 let role := match emphasis with
   | Primary => Roles.PrimaryButton
   | Secondary => Roles.Button
   | Destructive => Roles.DestructiveButton
   end in
 Node id key label role
   (Activate (Control key label emphasis (Input.ServiceInput input) status))
   [information id "label" Information.OptionLabel caption].

Definition configuration_action parent key caption label emphasis (enabled : bool) input :=
 configuration_action_with_status parent key caption label emphasis
   (if enabled then Available else Unavailable "当前不可用") input.

(* The fields describe the object and can scroll. Operations on the whole
   object share the fixed footer with the decision, outside the field order.
   A write's result belongs with the decision that initiated it. *)
Definition configuration_dialog generation id section caption trigger fallback view (show_discard : bool)
  (fields object_actions : list (node Input.input)) primary : node Input.input :=
 let dirty := Configuration.has_unsaved_work view in
 let discard := show_discard && dirty in
 let ready := negb (Configuration.pending view) in
 let footer := part id "actions" in
 let controls := part footer "settings-editor-actions" in
 Node id "settings-configuration-editor" caption Roles.Dialog
   (LayerRegion (LayerBehavior ModalDialog false generation (part id "heading")
     trigger fallback trigger (Input.ServiceInput Services.CancelConfigurationEdit)
     false (ready && negb dirty)))
   [dialog_header id [editor_context id section; title id caption];
    dialog_body id fields;
    dialog_actions id (write_status footer view ++
      [named_region footer "settings-editor-actions" "" (object_actions ++
        [named_region controls "settings-editor-decisions" ""
          [configuration_action id "cancel" (if discard then "放弃" else "取消")
             (if discard then "放弃更改" else "取消") Secondary ready Services.CancelConfigurationEdit;
           primary]])])].

Definition configuration_save id entry view enabled :=
 let status := if save_enabled view enabled then Available
   else Unavailable
     (if negb enabled then "请等待当前操作完成"
      else if negb (Configuration.dirty view) then
        match Config.setting_path entry, Common.items (Config.setting_value entry) with
        | ["compaction"; "targets"], [] => "添加配置项后可以保存"
        | _, _ => "修改设置后可以保存"
        end
      else match Config.setting_path entry with
        | ["compaction"; "targets"] => "请填写有效的模型配置名称与上下文窗口，并检查可选限制"
        | _ => "请修正输入后再保存"
        end) in
 configuration_action_with_status id "save" "保存" "保存" Primary status Services.SetConfiguration.

Definition collection_editor generation id section entry view enabled item : list (node Input.input) :=
 let path := Config.setting_path entry in
 let add := editor_trigger path "begin-add" in
 let remove_on_list := remove_from_overview path in
 let dialog caption trigger := configuration_dialog generation id section caption trigger add view (negb remove_on_list) in
 match Configuration.new_item view with
 | Some (name, value) =>
   [dialog ("新建" ++ item) add
     [ConfigurationForms.new_item_field path id name enabled;
      ConfigurationForms.item_fields path id value view enabled] []
     (configuration_action id "add" "添加" ("添加" ++ item) Primary (enabled && Configuration.can_add_item view)
       Services.SetConfiguration)]
 | None => match Configuration.preferred_item (Configuration.form_editor_current view) with
   | None => []
   | Some name =>
     let saved := child_items path (Config.setting_value entry) in
     let trigger := match lookup name saved with
       | Some _ => editor_trigger path (edit_item_key name) | None => add end in
     match lookup name (Configuration.collection_entries view) with
     | Some source => [dialog ("编辑「" ++ name ++ "」") trigger
         [ConfigurationForms.item_fields path id source view enabled]
         (if remove_on_list then []
           else [ConfigurationForms.button id "remove-item" ("移除" ++ item) enabled (Services.RemoveConfigurationItem name)])
         (configuration_save id entry view enabled)]
     | None =>
       let trigger := if remove_on_list then editor_trigger path (remove_item_key name) else trigger in
       [dialog ("移除「" ++ name ++ "」？") trigger
         [note id "description" (if remove_on_list then
           "本机服务重启后，使用此连接的工作目录将无法访问。"
           else "此" ++ item ++ "将从设置中移除。")] []
         (configuration_action id "confirm-remove" "移除" ("移除" ++ item) Destructive
           (save_enabled view enabled) Services.SetConfiguration)]
     end
   end
 end.

Definition configuration_editor s : list (node Input.input) :=
 let services := State.service_state s in
 let view := service_configuration services in
 match Services.settings_return services, Configuration.editing view with
 | Some _, Some (_, draft, entry) =>
   let path := Config.setting_path entry in
   let section := section_for path in
   if same_section section (Services.settings_section services) && Configuration.focused_editor entry then
     let generation := State.generation (State.navigation_state s) in
     let id := part (part settings_root "configuration-editor") (Config.setting_key path) in
     let raw := Configuration.draft_input draft in
     let enabled := can_edit path services in
     match ConfigurationForms.collection_item path with
     | Some item => collection_editor generation id section entry view enabled item
     | None =>
       let trigger := editor_trigger path "open" in
       let '(label, description) := copy path in
       let fields := match path with
         | ["instructions"] =>
           [note id "description" description;
            named_region id "settings-instructions-field" ""
              [configuration_field id "instructions-text" label true raw None enabled path]]
         | _ => ConfigurationForms.structured_form path id (Config.setting_value entry)
                   (value_or JNull (TextJson.parse_json raw)) view enabled
         end in
       let restore := if Configuration.dirty view then []
                      else reset_button id entry enabled "恢复默认" in
       [configuration_dialog generation id section label trigger (part settings_root "close") view true
         fields restore
         (configuration_save id entry view enabled)]
     end
   else []
 | _, _ => []
 end.
