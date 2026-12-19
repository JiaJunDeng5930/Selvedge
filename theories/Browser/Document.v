From Selvedge.Interaction.Submission Require Draft DraftCodec.
From Stdlib Require Import Ascii String List Bool Arith NArith ZArith.
From Selvedge.Foundation Require Import Json TextJson Numbers.
From Selvedge.Browser Require Import DOM Focus Layout Appearance ControlPurpose ControlContent SemanticAppearance InteractiveAppearance Observation.
From Selvedge.Interaction Require Import CodeSource.
From Selvedge.Browser Require Import CodeBlock DocumentPublication ToolAppearance.
From Selvedge.Programming Require Import Graphics.
From Selvedge.Browser Require Import NavigationIdentity.
From Selvedge.Interaction Require Import Audit Identity.
From Selvedge.Browser.Session Require Appearance.
From Selvedge.Interaction.Submission Require Fields Parameters.
From Selvedge.Features Require BoardFilter Domain.
From Selvedge.Kernel Require Images.
From Selvedge.Interaction.Interactive Require Expand Vocabulary Presentation Local State.
From Selvedge.Browser.Presentation Require Roles Information Composition Gesture.
From Selvedge.Browser.Scene Require Model Surface.
Module NativeAppearance := Selvedge.Browser.Appearance.
Import ListNotations.
Open Scope string_scope.
Open Scope list_scope.
Module S := Surface.
Module IP := Selvedge.Interaction.Interactive.Presentation.
Module UX := Selvedge.Interaction.Experience.Model.
Definition text_number n := show_natural n.
Definition card_title_parts (text : string) : list DOM.node :=
 let separator := " · "%string in
 match String.index 0 separator text with
 | Some boundary =>
   let after := boundary + String.length separator in
   if (0 <? boundary)%nat && (after <? String.length text)%nat then
     let segment value := DOM.Element "" "span" [("data-card-title-part","")] [] [] (JObject []) [DOM.Text value] in
     [segment (String.substring 0 (after - 1) text); DOM.Text " ";
      segment (String.substring after (String.length text) text)]
   else [DOM.Text text]
 | None => [DOM.Text text]
 end.
Definition flag (value:bool) := if value then "true" else "false".
Definition empty := JObject [].
Definition reading_history_block key index children :=
 DOM.Element (key++"/reading-block/"++show_nat index)%string "div"
   [("data-reading-block","")] [] [] empty children.
Fixpoint reading_history_blocks key index count pending blocks (children : list DOM.node) :=
 match children with
 | [] => List.rev_append blocks (List.rev pending)
 | [tail] => List.rev_append blocks (List.rev_append pending [tail])
 | child :: rest =>
   let pending := child :: pending in
   if Nat.eqb (S count) 64 then
     reading_history_blocks key (S index) 0 []
       (reading_history_block key index (List.rev pending) :: blocks) rest
   else reading_history_blocks key index (S count) pending blocks rest
 end.
Definition task_row_native_key key := (key++"/row")%string.
Definition event key generation name kind gesture :=
 DOM.Binding name kind (DOM.ElementTarget key (Gesture.gesture_name gesture) generation).
Definition disabled (flag:bool) := if flag then [] else [("disabled","disabled")].
Fixpoint attribute_value (name:string) (attributes:list(string*string)) :=
 match attributes with
 | [] => None
 | (key,value)::rest => if String.eqb name key then Some value else attribute_value name rest
 end.
Definition without_attribute (name:string) (attributes:list(string*string)) :=
 filter (fun attribute=>negb(String.eqb name (fst attribute))) attributes.
Definition native_field_properties (kind:string) : list(string*string) :=
 [("appearance",if String.eqb kind "range" then "auto" else "none")].
Definition set_style (name value:string) (styles:list(string*string)) :=
 (name,value)::without_attribute name styles.
Definition help_describedby key (help:bool) (attributes:list(string*string)) :=
 if help then
   let described:=attribute_value "aria-describedby" attributes in
   let references:=String.append (String.append key "/help")
     (match described with Some ids=>if String.eqb ids "" then "" else String.append " " ids|None=>"" end) in
   ("aria-describedby",references)::without_attribute "aria-describedby" attributes
 else attributes.
Definition control_attributes {A} (focusable:bool) (action:Model.control A) :=
 let available:=Model.available(Model.control_availability action) in
 [("aria-label",Model.control_label action)] ++
 (match Model.control_availability action with Model.Busy _=>[("aria-busy","true")]|_=>[]end) ++
 (if available then [] else if focusable then [("aria-disabled","true");("tabindex","-1")] else disabled false).
Definition svg_artwork box path paint width :=
 [DOM.Element "" "svg" [("viewBox",box);("width","16");("height","16");("aria-hidden","true")]
 [("flex","none");("inline-size","var(--control-icon-size,16px)");("block-size","var(--control-icon-size,16px)")] [] empty [DOM.Element "" "path"
 ([("d",path);("stroke-linecap","round");("stroke-linejoin","round")] ++
 match paint with NativeAppearance.Filled=>[("fill","currentColor")]
 |NativeAppearance.Outline=>[("fill","none");("stroke","currentColor");("stroke-width",width)]end) [] [] empty []]].
Definition artwork name := match NativeAppearance.find_symbol name with None=>[]|Some symbol=>
 svg_artwork "0 0 20 20" (NativeAppearance.symbol_path symbol) (NativeAppearance.symbol_paint symbol) "1.4"
 end.
Definition glyph name := if String.eqb name "spinner" then
 [DOM.Element "" "span" [("data-interactive-motion-glyph","");("aria-hidden","true")]
 [("inline-size","16px");("block-size","16px");("flex","none")] [] empty (artwork name)] else artwork name.
Definition task_tool_observation (face:S.task_tool_face) :=
 [("data-tool-task",text_number(S.task_tool_task face));("data-tool-identity",S.task_tool_call face)].
Definition task_history_status key (face:option S.task_tool_face) :=
 DOM.Element (key++"/status")%string "span" [("data-tool-status","")] [] [] empty
 (match face with
 |Some value=>match S.task_tool_status value with
   |S.ToolRunning=>
    [DOM.Element (key++"/running")%string "span" [("data-tool-running","");("role","status");("aria-label","正在运行")] [] [] empty
     [DOM.Element "" "span" [("data-tool-spinner","");("aria-hidden","true")] [] [] empty [];
      DOM.Element (key++"/time")%string "time" ([("data-tool-elapsed","");("aria-hidden","true")]++task_tool_observation value)
       [] [] empty []]]
   |S.ToolFailed=>
    [DOM.Element "" "span" [("data-tool-failed","");("role","img");("aria-label","调用失败")] [] [] empty (glyph "task-alert")]
   |S.ToolApprovalFailed=>
    [DOM.Element "" "span" [("data-tool-failed","");("role","img");("aria-label","审批失败")] [] [] empty (glyph "task-alert")]
   |S.ToolApprovalDenied=>
    [DOM.Element "" "span" [("data-tool-approval-denied","")] [] [] empty
      [DOM.Text "审批已拒绝 · 未执行"]]
   |S.ToolQuiet=>[]end
 |None=>[]end).
Definition agent_attribution key role : list DOM.node :=
 match role with
 |Roles.AssistantMessage=>
  [DOM.Element (key++"/agent")%string "div" [("data-agent-attribution","");("aria-hidden","true")] [] [] empty
    [DOM.Element (key++"/agent/mark")%string "span" [("data-selvedge-mark","")] [] [] empty [DOM.Text "S"];
     DOM.Text "Selvedge"]]
 |_=>[]end.
Definition task_history_icon key symbol image :=
 let drawing:=match ToolAppearance.path symbol with
  |Some path=>svg_artwork "0 0 24 24" path NativeAppearance.Outline "2"
  |None=>glyph symbol end in
 DOM.Element (key++"/icon")%string "span"
  [("data-task-history-icon","");("data-task-icon-name",symbol);("aria-hidden","true")] [] [] empty
  (drawing++match image with
   |Some src=>[DOM.Element (key++"/icon/image")%string "img" [("src",src);("alt","");("data-task-tool-image","")]
      [] [] empty []]
   |None=>[]end).
Definition task_history_chevron (expanded:bool) :=
 DOM.Element "" "span" [("data-task-history-chevron","");("aria-hidden","true")] [] [] empty
  (glyph (if expanded then "chevron-down" else "chevron-right")).
Definition task_tool_header key (face:S.task_tool_face) :=
 let label:=S.task_tool_label face in
 [task_history_icon key (S.task_tool_symbol face) (S.task_tool_icon face);
  DOM.Element "" "code" [("data-tool-argument","");("data-overflow-label",label)] [] [] empty
    (ControlContent.single_line_content [DOM.Text label]);
  task_history_status key (Some face)].
Definition task_history_face key (face:S.task_tool_face) expanded :=
 let face_key:=NavigationIdentity.key_part (key++"/face")%string (S.task_tool_call face) in
 DOM.Element face_key "span" [("data-task-history-face","");("data-task-history-call",S.task_tool_call face)] [] [] empty
  (task_tool_header face_key face++[task_history_chevron expanded]).
Definition task_process_heading key title expanded :=
 DOM.Element (key++"/heading")%string "span" [("data-task-history-face","");("data-task-process-heading","")] [] [] empty
  [task_history_icon key "brain" None;
   DOM.Element "" "span" [("data-task-history-title","")] [] [] empty [DOM.Text title];
   task_history_status key None;
   task_history_chevron expanded].
Definition task_tool_output key (face:S.task_tool_face) output (expanded:bool) :=
 let live:=S.task_tool_running face in
 DOM.Element (key++"/output")%string "pre"
  [("data-tool-output","");("tabindex","0");("role","region");("aria-label",(S.task_tool_name face++"的输出")%string)] [] [] empty
  (if live then [DOM.Element (key++"/live-output")%string "code"
    (("data-tool-live-output","")::task_tool_observation face) [] [] empty []]
   else [DOM.Element (key++"/result")%string "code" [] [] [] empty (if expanded then [DOM.Text output] else [])]).
Definition task_history_element {A} key generation attrs (card:S.task_history_card) (expanded:bool)
 (action:Model.control A) children :=
 let panel:=(key++"/details")%string in
 let button name labels header:=
  DOM.Element (key++"/"++name)%string "button" ([(name,"");("type","button");
    ("aria-expanded",flag expanded);("aria-controls",panel)]++labels)
   [] [event key generation "click" "activate" Gesture.Press] empty header in
 let details body:=DOM.Element panel "div" (([("id",panel);("data-task-history-panel","")]++
    if expanded then [] else [("inert","")])) [] [] empty
   [DOM.Element (panel++"/body")%string "div" [("data-task-history-body","")] [] [] empty body] in
 let state:=[("data-task-history-expanded",flag expanded)] in
 match card with
 |S.TaskProcessCard running latest=>
  let title:=Model.control_label action in
  let '(face,labels):=match (if expanded then None else latest) with
   |Some tool=>(task_history_face key tool false,[("aria-label",(title++" · "++S.task_tool_label tool)%string)])
   |None=>(task_process_heading key title expanded,[]) end in
  DOM.Element key "section" (attrs++[("data-task-process-shell","")]) [] [] empty
   (agent_attribution key Roles.AssistantMessage++
   [DOM.Element (key++"/process")%string "section" (("data-task-process","")::("data-task-process-running",flag running)::state) [] [] empty
     [button "data-task-process-toggle" labels [face];details children]])
 |S.TaskToolGroupCard face count=>
  let heading:=if expanded then
    DOM.Element (key++"/heading")%string "span" [("data-task-history-face","")] [] [] empty
      [task_history_icon key "task-tool" None;
       DOM.Element "" "span" [("data-task-history-title","")] [] [] empty
        [DOM.Text (text_number count++" 次工具调用")%string];
       task_history_chevron expanded]
    else task_history_face key face false in
  let remaining:=if expanded && N.ltb (N.of_nat (List.length children)) count then
     [DOM.Element (key++"/continuation")%string "p" [] [] [] empty
       [DOM.Text "此组还有未加载的调用。可在对话中查看更早或更晚的记录。"]] else [] in
  DOM.Element key "section" (attrs++(("data-tool-group","")::state)) [] [] empty
   [button "data-tool-group-toggle" [] [heading];details (children++remaining)]
 |S.TaskToolCallCard face output=>
  DOM.Element key "section" (attrs++(("data-tool-call","")::state)) [] [] empty
   [button "data-tool-call-toggle" [] (task_tool_header key face);
    details [task_tool_output key face output expanded]]
 end.

Definition checkbox_hit_extent :=
 let target:=Typography.px Layout.base_motor_minimum in
 [("inline-size",target);("min-inline-size",target);("block-size",target);("min-block-size",target)].
Definition checkbox_mark key styles (checked inactive:bool) :=
 DOM.Element key "span" [("aria-hidden","true");("data-checkbox-mark","")]
  (styles++[("display","grid");("place-items","center");("inline-size","16px");("block-size","16px");
   ("min-inline-size","16px");("min-block-size","16px");("padding","0");
   ("pointer-events","none");("opacity",if inactive then "var(--control-disabled-opacity,0.4)"else"1");
   ("--control-icon-size","14px")]) [] empty (if checked then glyph "check" else []).
Definition checkbox_target (env : Layout.environment) key (field:DOM.node) :=
 match field with
 |DOM.Element field_key tag attributes styles events metadata children=>
  let checked:=match attribute_value "checked" attributes with Some _=>true|None=>false end in
  let inactive:=match attribute_value "disabled" attributes with Some _=>true|None=>false end in
  DOM.Element (String.append key "/checkbox-target") "span" [("data-control-target","checkbox")]
   ([("display","grid");("place-items","center");("position","relative");
    ("flex","none");("cursor",if inactive then "default"else"pointer")]++checkbox_hit_extent)
   [] empty
   [DOM.Element field_key tag attributes
     (styles++[("position","absolute");("inset","0");("inline-size","100%");("block-size","100%");
       ("min-block-size","0");("margin","0");("padding","0");("border","0");("background","transparent")])
     events metadata children;
    checkbox_mark (String.append key "/checkbox-visual") styles checked inactive]
 | _=>field end.
Definition interactive_status env (activity : bool) key attribute message :=
  let tier := if activity then Typography.ActivityPrimary else Typography.Body in
  DOM.Element key "output" [(attribute,"");("role","status");("title",message)]
    [("display","block");("block-size",Typography.px (Typography.line_height (Layout.root_font_size_milli env) tier));
     ("flex","none");("min-inline-size","0");("white-space","nowrap");
     ("overflow","hidden");("text-overflow","ellipsis")]
    [] empty [DOM.Text message].
Definition table_properties : list (string * string) :=
  [("display","table");("table-layout","auto");("border-collapse","collapse");
   ("inline-size","max-content");("max-inline-size","none")].
Definition table_cell_properties : list (string * string) :=
  [("min-inline-size","100px");("inline-size","auto");("max-inline-size","240px");
   ("overflow-wrap","anywhere");("vertical-align","top")].
Definition control_children {A} (action:Model.control A) (children:list DOM.node) :=
 match children with []=>[DOM.Text (Model.control_label action)]|_=>children end.
Definition common key semantic label role := [("id",key);("data-logical-key",semantic);("data-semantic-key",semantic);
 ("data-surface-role",Roles.role_name role)] ++
 (match role with Roles.Main|Roles.Heading|Roles.Dialog|Roles.Menu=>[("tabindex","-1")]|_=>[]end) ++
 (match role with Roles.Alert=>[("role","alert")]
   |Roles.Decorative=>[("aria-hidden","true")]|_=>[]end) ++
 (if String.eqb label "" then [] else [("aria-label",label)]).
(* Local navigation and dialog headings must not introduce page banner landmarks. *)
Definition role_tag role := match role with
 | Roles.GlobalNavigation _ | Roles.Navigation | Roles.WorkTabs => "nav"
 | Roles.CompactHeader | Roles.CompactNavigationMenu => "nav"
 | Roles.NavigationHeader | Roles.DialogHeader => "div"
 | Roles.Main => "main" | Roles.Heading => "h2"
 | Roles.Section | Roles.Activity | Roles.Approval => "section"
  | Roles.UserMessage | Roles.AssistantMessage | Roles.MonitoredMessage => "article"
 | Roles.Decorative => "span"
  | Roles.Dialog => "dialog" | Roles.DialogActions => "footer" | _ => "div" end.
Definition text_tag role := match role with
 | Information.IntroductionTitle => "h1" | Information.SurfaceTitle=>"h2"
 | Information.GroupTitle=>"h3" | Information.Status=>"output" | _=>"span" end.
Definition directory_path_segment text :=
 DOM.Element "" "span" [("data-path-segment","")] [] [] (JObject []) [DOM.Text text].
Fixpoint directory_path_parts (chunk path : string) : list DOM.node :=
 match path with
 |EmptyString=>if String.eqb chunk "" then [] else [directory_path_segment chunk]
 |String char rest=>
   let chunk:=String.append chunk (String char EmptyString) in
   if Ascii.eqb char "/"%char then
     directory_path_segment chunk :: DOM.Element "" "wbr" [] [] [] (JObject []) [] :: directory_path_parts "" rest
   else directory_path_parts chunk rest
 end.
Definition command_source_text reversed :=
 DOM.Text (String.string_of_list_ascii (rev reversed)).
Fixpoint command_word_parts (source : string) (chunk : list ascii) (parts : list DOM.node) :=
 match source with
 | EmptyString => rev (command_source_text chunk :: parts)
 | String byte rest =>
   let chunk := byte :: chunk in
   if Ascii.eqb byte "_"%char || Ascii.eqb byte "-"%char then
     command_word_parts rest []
      (DOM.Element "" "wbr" [] [] [] (JObject []) [] :: command_source_text chunk :: parts)
   else command_word_parts rest chunk parts
 end.
Definition add_command_word (reversed : list ascii) (parts : list DOM.node) :=
 match reversed with
 | [] => parts
 | _ => DOM.Element "" "span" [("data-approval-command-word","")] [] [] (JObject [])
      (command_word_parts (String.string_of_list_ascii (rev reversed)) [] []) :: parts
 end.
Fixpoint command_line_words (source : string) (word : list ascii) (parts : list DOM.node) :=
 match source with
 | EmptyString => rev (add_command_word word parts)
 | String byte rest =>
   if existsb (Ascii.eqb byte) [" "%char; ascii_of_nat 9; ascii_of_nat 13] then
     match word, rest with
     | _ :: _, String last EmptyString =>
       (* Keep the terminal backslash beside its preceding word when that word wraps. *)
       if Ascii.eqb last (ascii_of_nat 92) then rev (add_command_word (last :: byte :: word) parts)
       else command_line_words rest [] (DOM.Text (String byte EmptyString) :: add_command_word word parts)
     | _, _ => command_line_words rest [] (DOM.Text (String byte EmptyString) :: add_command_word word parts)
     end
   else command_line_words rest (byte :: word) parts
 end.
Definition command_source_line reversed ending :=
 DOM.Element "" "span" [("data-approval-command-line","")] [] [] (JObject [])
   (command_line_words (String.string_of_list_ascii (rev reversed)) [] [] ++ ending).
Fixpoint command_source_parts (source : string) (line : list ascii) (parts : list DOM.node) :=
 match source with
 | EmptyString =>
   match line, parts with
   | [], _ :: _ => rev parts
   | _, _ => rev (command_source_line line [] :: parts)
   end
 | String byte rest =>
   if Ascii.eqb byte (ascii_of_nat 10) then
     let '(text, separator) := match line with
     | last :: previous =>
       if Ascii.eqb last (ascii_of_nat 13) then (previous, String last (String byte EmptyString))
       else (line, String byte EmptyString)
     | [] => (line, String byte EmptyString)
     end in
     command_source_parts rest [] (command_source_line text [DOM.Text separator] :: parts)
   else command_source_parts rest (byte :: line) parts
 end.
Definition native_string value := match value with
 | JString value=>value | JNull=>"" | value=>render_json value end.
Definition native_checked value := match value with JBool value=>value|_=>false end.
Definition physical_markdown tier kind wrapper_key markdown_key text complete metadata : DOM.node :=
 DOM.Element wrapper_key "div" [("class","physical-markdown")]
  (NativeAppearance.markdown_properties tier kind) [] (JObject [])
  [DOM.Markdown markdown_key text complete metadata].
Definition selection_json text (value:option Draft.selection) := match value with
 |None=>JNull|Some value=>match DraftCodec.native_selection text value with Some value=>value|None=>JNull end end.
Definition choices parent selected values := map (fun value => DOM.Element
 (NavigationIdentity.key_part parent ("option/" ++ Fields.choice_value_of value)) "option"
 ([("value",Fields.choice_value_of value)] ++
 if String.eqb selected (Fields.choice_value_of value) then [("selected","selected")] else [])
 [] [] empty [DOM.Text (Fields.choice_label value)]) values.
Definition descriptions {A}(children:list(S.node A)) := String.concat " "
 (map S.node_key (filter(fun child=>match S.node_meaning child with
 |S.InformationText Information.FieldValue|S.InformationText Information.Description=>true
 |S.Region=>String.eqb(S.semantic_key child)"choice-consequences"
 |_=>false end)children)).
Definition fact_content {A} (values:list(S.node A)) :=
 match values with
 |[value]=>match S.node_meaning value with S.ReadOnly _|S.Fact _=>true|_=>false end
 |[label;value]=>match S.node_meaning label,S.node_meaning value with
   |S.InformationText Information.FieldLabel,S.ReadOnly _
   |S.InformationText Information.FieldLabel,S.Fact _=>true|_,_=>false end
 |_=>false end.
Definition editor_border_width (field:Fields.field) :=
 match field with Fields.MessageText|Fields.CardTitle|Fields.CardDescription=>0|_=>1 end.
Definition editor_insets (activity:bool) (field:Fields.field) :=
 match field with Fields.MessageText=>Enclosure.Insets 0 0
 |_=>let insets:=Enclosure.spacing Enclosure.Field in
   Enclosure.Insets (Enclosure.inline_inset insets) (if activity then 0 else Enclosure.block_inset insets) end.
Definition editor_content_edges activity field :=
 2*(Enclosure.block_inset(editor_insets activity field)+editor_border_width field).
Definition editor {A} env (activity:bool) key label generation owner field (value:Model.edit_control A) attributes styles :=
 let styles:=styles++native_field_properties "" in
 let native:=Parameters.native_value field (Model.editing_observation value) in
 let text:=match Model.editing_buffer value with Some raw=>raw|None=>native_string native end in
 let enabled:=Model.available (Model.editing_availability value) in
 let events:=match Model.editing_input value with None=>[]|Some _=>
 [event key generation "input" "value" Gesture.Change] end in
 let metadata:=JObject [("field_session",JObject [("owner",Identity.encode_editor owner);("source",JString text)]);
 ("selection",selection_json text (Model.editing_selection value));
 ("composer_binding",JBool(match field,Model.editing_selection_input value with
   Fields.MessageText,Some _=>true|_,_=>false end))] in
 let attrs:=attributes ++ [("aria-label",label)] ++
 (match field with
 |Fields.MessageText=>[("placeholder",match owner with Identity.NewTask _=>"你想完成什么？"|_=>"输入消息…"end);
   ("data-focus-alias","composer-message")]
 |Fields.CardLabels=>[("placeholder","每行一个标签")]
 |Fields.WorkName=>[("aria-required","true")]
 |Fields.ProjectName=>[("placeholder",Parameters.project_name_prompt);("aria-required","true")]
 |Fields.CardTitle=>[("placeholder",Parameters.card_title_prompt)]
 |_=>[]end) ++ disabled enabled in
 if ControlPurpose.toggle_widget field(Model.editing_observation value) then
 let checked:=Parameters.native_checked field(Model.editing_observation value)in
 checkbox_target env key (DOM.Element key "input"
 (attrs ++ [("type","checkbox")] ++
 match checked with Some true=>[("checked","checked")]|Some false=>[]
 (* DEFENSE: an unavailable context has no observed boolean. The native
    checkbox must not present it as an editable false value. *)
 |None=>[("disabled","disabled");("indeterminate","true")]end)
 styles (match Model.editing_input value with None=>[]|Some _=>[event key generation "change" "checked" Gesture.Change] end) metadata [])
 else match Model.editing_entry value with
 | Fields.Choice=>DOM.Element key "select" (attrs ++ [("value",text)]) styles
 (match Model.editing_input value with None=>[]|Some _=>[event key generation "change" "value" Gesture.Change] end)
 metadata (choices key text (Model.editing_choices value))
 | Fields.Multiline | Fields.StructuredText=>DOM.Element key "textarea"
 (attrs ++ [("value",text);("data-field-entry","multiline")] ++
  (match Model.editing_entry value with Fields.StructuredText=>[("wrap","off")]|_=>[]end))
 (styles ++ [("field-sizing","content")] ++
 (match field with
 |Fields.MessageText=>[("min-block-size",Typography.px
   (Layout.input_line_height (Layout.parameters env) * Layout.writing_lines))]
 |Fields.CardLabels=>[("min-block-size",Typography.px
   (editor_content_edges activity field+Layout.input_line_height (Layout.parameters env)))]
 |_=>[]end) ++
 [("max-block-size",Typography.px (editor_content_edges activity field+
   Layout.input_line_height (Layout.parameters env) *
   (Layout.input_maximum_height (Layout.parameters env) / Layout.input_line_height (Layout.parameters env))))]) events metadata []
 | Fields.PositiveInteger=>DOM.Element key "input"
 (attrs ++ [("type","number");("min","1");("step","1");("value",text)]) styles events metadata []
 | Fields.DisplayOnly=>DOM.Element key "span" attrs styles [] empty [DOM.Text text]
 | Fields.SingleLine=>DOM.Element key "input" (attrs ++ [("type","text");("value",text)]) styles events metadata []
 | Fields.MultipleChoices=>DOM.Element key "select" (attrs++[("multiple","multiple")]) styles
 (match Model.editing_input value with None=>[]|Some _=>[event key generation "change" "values" Gesture.Change]end) metadata
 (map(fun choice=>let choice_value:=Fields.choice_value_of choice in
 DOM.Element (String.append key(String.append "/" choice_value)) "option"
 ([("value",choice_value)]++match native with JArray values=>if existsb(fun value=>match value with JString text=>String.eqb choice_value text|_=>false end)values then[("selected","selected")]else[]|_=>[]end)
 [] [] empty [DOM.Text(Fields.choice_label choice)])(Model.editing_choices value))
 | Fields.DirectoryCollection|Fields.FileCollection=>DOM.Element key "div" attrs styles [] empty []
 end.
Definition interactive_editor {A} env key label generation (component:option IP.component)
 (value:IP.editor A) attrs styles :=
 let properties:=Some(IP.component_properties(IP.editing_component value)) in
 let component_tag:=Vocabulary.component_tag(Expand.description(IP.component_properties(IP.editing_component value))) in
 let styles:=styles++native_field_properties (if String.eqb component_tag "slider" then "range" else "") in
 let text:=if String.eqb component_tag "slider" || String.eqb component_tag "select"
   then native_string (IP.editing_value value)
   else match IP.editing_raw value with Some raw=>raw|None=>native_string (IP.editing_value value) end in
 let enabled:=IP.editing_enabled value in
 let attrs:=attrs ++ [("aria-label",label);("data-prefix-field","true")] ++ disabled enabled ++
 (match IP.editing_validation value with Some _=>[("aria-invalid","true");("aria-describedby",String.append key "/validation")]|None=>[] end) in
 let events name kind:=match IP.editing_receive value with None=>[]|Some _=>[event key generation name kind Gesture.Change] end in
 let schema:=Local.shape_json(IP.editing_shape value) in
 let constraints:=fold_right (fun name rest=>match field name schema with
 |Some JNull|None=>rest|Some value=>(name,native_string value)::rest end) [] ["min";"max";"step"] in
 let identity:=JObject (Selvedge.Interaction.Interactive.Types.event_fields
     (IP.component_event (IP.editing_component value)) ++
   [("state",JString (match IP.component_binding (IP.editing_component value) with Expand.FieldLink id _=>id|_=>"" end));
    ("schema",schema); ("tag",JString component_tag)]) in
 let metadata:=JObject [("field_session",JObject [("owner",identity);("source",JString text)])] in
 if String.eqb component_tag "checkbox" then checkbox_target env key (DOM.Element key "input"
 (attrs ++ [("type","checkbox")] ++ if native_checked (IP.editing_value value) then [("checked","checked")] else [])
 (styles ++ SemanticAppearance.toggle_properties env) (events "change" "checked") metadata [])
 else if String.eqb component_tag "select" then
 let options:=match array_field "options" schema with Some values=>values|None=>[] end in
 DOM.Element key "select" (attrs ++ [("value",text)]) styles (events "change" "value") metadata
 (map (fun option=>let label:=match string_field "label" option with Some s=>s|None=>native_string option end in
 let option_value:=match field "value" option with Some v=>native_string v|None=>native_string option end in
 DOM.Element (key++"/"++option_value)%string "option" [("value",option_value)] [] [] empty [DOM.Text label]) options)
 else if String.eqb component_tag "textarea" then
 let compact_height:=Typography.px (16+2*Layout.input_line_height(Layout.parameters env)) in
 DOM.Element key "textarea" (attrs ++ [("value",text);("data-field-entry","multiline")])
 (styles++[("block-size",compact_height);("min-block-size",compact_height);("resize","vertical")])
 (events "input" "value") metadata []
 else DOM.Element key "input" (attrs ++ [("type",if String.eqb component_tag "slider" then "range" else "text");("value",text)] ++
 (if String.eqb component_tag "number-input" then ("inputmode","decimal")::map(fun property=>(String.append "data-number-" (fst property),snd property))constraints else constraints))
 styles (events "input" "value") metadata [].
Definition label_field env activity key label (beside:bool) (field:DOM.node) :=
 let caption:=DOM.Element (String.append key "/field-label") "span" []
   (NativeAppearance.information_properties env activity Information.FieldLabel) [] empty [DOM.Text label] in
 DOM.Element (String.append key "/field-wrapper") (if beside then "label"else"div") []
 (Layout.member_properties env activity false ++[("display","flex");
 ("flex-direction",if beside then "row"else"column");
 ("inline-size","100%");("max-inline-size","100%")] ++
 (if beside then [("align-items","center")] else [])) [] empty
 (if beside then [field;caption] else [caption;field]).
Definition graphic_tone color := ("var(--color-token-" ++ match color with
 |Graphics.Neutral=>"text-primary"|Graphics.Accent=>"icon-accent"|Graphics.Success=>"text-success"
 |Graphics.Warning=>"text-warning"|Graphics.Danger=>"text-danger"|Graphics.Muted=>"text-secondary" end ++ ")")%string.
Definition graphic_primitive {A} generation (value:Graphics.primitive A) :=
 let element key tag attrs events children:=DOM.Element key tag attrs [] events empty children in
 let position x y:=[("x",show_integer x);("y",show_integer y)] in
 match value with
 |Graphics.Line x y u v color=>element "" "line" [("x1",show_integer x);("y1",show_integer y);("x2",show_integer u);("y2",show_integer v);("stroke",graphic_tone color)] [] []
 |Graphics.CubicCurve x y c1x c1y c2x c2y u v arrow color=>element "" "path"
 [("d",Graphics.curve_path x y c1x c1y c2x c2y u v arrow);("fill","none");("stroke",graphic_tone color);("stroke-width","1.5")] [] []
 |Graphics.StrokePath data color=>element "" "path" [("d",data);("fill","none");("stroke",graphic_tone color);("stroke-width","2")] [] []
 |Graphics.FilledPath data color=>element "" "path" [("d",data);("fill",graphic_tone color)] [] []
 |Graphics.Rectangle x y w h color=>element "" "rect" (position x y ++ [("width",text_number w);("height",text_number h);("fill",graphic_tone color)]) [] []
 |Graphics.Circle x y radius color=>element "" "circle" [("cx",show_integer x);("cy",show_integer y);("r",text_number radius);("fill",graphic_tone color)] [] []
 |Graphics.Label x y anchor text color fitted=>element "" "text"
  (position x y ++ [("text-anchor",Graphics.label_anchor_name anchor);("fill",graphic_tone color)]++
   match fitted with Some width=>[("textLength",text_number (Npos width));("lengthAdjust","spacingAndGlyphs")]
   |None=>[]end) [] [DOM.Text text]
 |Graphics.Hitbox key x y w h label _=>element key "rect" (position x y ++ [("width",text_number w);("height",text_number h);("fill","transparent");("tabindex","0");("role","button");("aria-label",label)]) [event key generation "click" "activate" Gesture.Press;event key generation "keydown" "press_key" Gesture.Press] []
 end.
Definition layer_metadata {A} key (behavior:Model.layer_behavior A) :=
 JObject [("layer",JObject [("modal",JBool (Model.modal_layer behavior));
 ("identity",JString key);("occurrence",JNumber (text_number(Model.layer_occurrence behavior)));
 ("initial",JString (Model.layer_initial_attention behavior));
 ("return",JString (Model.layer_return_attention behavior));
 ("fallback",JString (Model.layer_fallback_attention behavior));
 ("outside",JBool (Model.layer_outside behavior));("escape",JBool (Model.layer_escape behavior))])].
Module C := ControlPurpose.
Inductive area := OutsideArea|PageArea|CreationArea|ComposerArea|ToolbarArea|DialogArea|DialogActionsArea|MenuArea|NavigationArea|WorkStripArea|WorkCollectionArea
 |TouchNavigationArea|BoardLaneArea|BoardViewArea|CardArea|CollectionArea|CodeArea|ChoiceGroupArea.
Definition area_for {A} inherited role (meaning:S.meaning A) := match meaning with
 |S.BoardLane _ _=>BoardLaneArea|S.WorkspaceCollection _ _=>CollectionArea|S.CodeFacts _=>CodeArea
 |S.PageBody (Composition.Creation _)=>CreationArea
 |S.PageBody _=>PageArea
 |S.NavigationRegion NavigationIdentity.TasksDrawer _=>TouchNavigationArea
 |S.ActionUnit _ _=>ComposerArea
 |S.ActivityGroup _ _ _ behavior|S.LayerRegion behavior=>
   match Model.layer_presentation behavior with Model.AnchoredMenu|Model.ComposerMenu=>MenuArea|_=>DialogArea end
 |S.ChoiceGroup|S.DecisionGroup _ _=>match inherited with MenuArea=>MenuArea|_=>ChoiceGroupArea end
 |S.BoardGroup S.ViewChoices|S.BoardGroup S.SearchArea=>BoardViewArea
 |S.BoardGroup S.SecondaryActions|S.BoardGroup S.PrimaryAction=>ToolbarArea
 |_=>match role with Roles.Composer|Roles.ComposerActions=>ComposerArea
 |Roles.Main=>PageArea|Roles.CodeBlock=>CodeArea|Roles.Field=>CollectionArea
 |Roles.Toolbar=>match inherited with ComposerArea=>ComposerArea|_=>ToolbarArea end
 |Roles.DialogActions=>match inherited with MenuArea=>MenuArea|_=>DialogActionsArea end
 |Roles.Dialog|Roles.Details=>match inherited with MenuArea=>MenuArea|_=>DialogArea end|Roles.Menu=>MenuArea
 |Roles.GlobalNavigation _=>NavigationArea
 |Roles.Navigation=>match inherited with TouchNavigationArea=>TouchNavigationArea|_=>NavigationArea end
 |Roles.WorkTabs=>WorkStripArea|Roles.WorkTabGroup=>WorkCollectionArea
 |Roles.CompactHeader|Roles.CompactNavigationMenu|Roles.CompactNavigationEntry _=>TouchNavigationArea
 |Roles.Card=>CardArea|_=>inherited end end.
Definition heading_properties env (activity:bool) context :=
 Typography.properties (Layout.root_font_size_milli env)
  (if activity then Typography.ActivityPrimary else match context with
    |CreationArea=>Typography.Display|PageArea=>Typography.Title|_=>Typography.Section end)
  Typography.Medium.
Definition purpose_icon purpose := let purpose:=C.action_purpose purpose in match purpose with
 |C.OpenPanel "inspector" _ true=>Some "inspector-close"
 |C.StartVoice=>Some "waveform"
 |C.MessageSubmission=>Some "arrow-up"|C.CreateItem=>Some "plus"|C.ProjectTaskCreation=>Some "conversation"
 |C.WorkCreation=>Some "plus"|C.EditItem=>Some "pencil"|C.NavigateTo icon|C.OpenPanel icon _ _=>Some icon
 |C.ApplicationSettings _=>Some "settings"|C.GlobalDestinations _=>Some "menu-lines"
 |C.ForkTask=>Some "branch"|C.CompactTask=>Some "compact"
 |C.OpenCardDetails _=>Some "columns"
 |C.MoreActions _=>Some "more-dots"|C.WorkspacePicker _=>Some "folder"
 |C.Dismiss|C.AbortOperation=>Some "close-cross"
 |C.ActivityBack=>Some "chevron-left"
 |C.StopExecution|C.InterruptExecution=>Some "stop-square"|C.PauseExecution=>Some "pause-bars"
 |C.ResumeExecution=>Some "play-triangle"|C.ApprovalDecision true=>Some "check"
 |C.ApprovalDecision false|C.RemoveValue=>Some "close-cross"|C.DeleteItem=>Some "trash"
 |C.ArchiveItem true=>Some "restore"|C.ArchiveItem false=>Some "archive-box"
 |C.PinItem _=>Some "pin"|C.Regenerate|C.RetryTransfer=>Some "refresh"
 |C.CopyPath=>Some "copy-sheets"
 |C.CopyCode state=>Some(match state with CodeBlock.Idle=>"copy-sheets"|CodeBlock.Pending _=>"spinner"
 |CodeBlock.Feedback _ true=>"check"|CodeBlock.Feedback _ false=>"warning"end)
 |C.WrapCode _=>Some "wrap-lines"|C.Latest=>Some "arrow-down"
 |C.ToggleNavigation expanded=>Some(if expanded then "sidebar-close" else "sidebar")
 |C.ResetDefaults=>Some "undo"|C.PreviewFile=>Some "preview"|C.DownloadFile=>Some "download"
 |C.Connect true _=>Some "spinner"|_=>None end.
Definition icon_only purpose area := let purpose:=C.action_purpose purpose in match purpose,area with
 |C.WorkCreation,DialogArea|C.WorkCreation,DialogActionsArea|C.WorkCreation,TouchNavigationArea|C.WorkCreation,MenuArea
 |C.Dismiss,DialogActionsArea|C.OpenPanel "filter-funnel" _ _,BoardViewArea=>false
 |C.WorkCreation,_|C.EditItem,NavigationArea|C.EditItem,TouchNavigationArea
 |C.ForkTask,PageArea|C.ForkTask,DialogArea
 |C.MessageSubmission,ComposerArea|C.Dismiss,_|C.MoreActions _,_|C.Latest,_|C.ToggleNavigation _,_
 |C.ActivityBack,_
 |C.ProjectTaskCreation,NavigationArea|C.ProjectTaskCreation,TouchNavigationArea|C.CreateItem,BoardLaneArea
 |C.OpenPanel "inspector" _ _,ToolbarArea|C.OpenPanel "settings" _ _,_|C.ApplicationSettings _,_|C.GlobalDestinations _,_|C.OpenPanel "filter-funnel" _ _,_
 |C.OpenPanel "archive-box" _ _,ToolbarArea|C.CopyPath,_|C.CopyCode _,CodeArea|C.WrapCode _,CodeArea
 |C.RemoveValue,CollectionArea|C.StopExecution,ToolbarArea|C.PauseExecution,ToolbarArea
 |C.ResumeExecution,ToolbarArea|C.InterruptExecution,ToolbarArea=>true|_,_=>false end.

Record control_geometry := ControlGeometry {
  target_width : nat; target_height : nat; control_radius : nat;
  control_insets : Enclosure.insets; control_gap : nat
}.
Definition geometry_for purpose area (icon choice supporting : bool) :=
  let purpose:=C.action_purpose purpose in
  if choice then ControlGeometry 0 28 6 (Enclosure.spacing Enclosure.OptionControl) 8 else
  if supporting then ControlGeometry 0 32 6 (Enclosure.Insets 8 0) 8 else
  if icon then match purpose, area with
  | C.MessageSubmission, ComposerArea => ControlGeometry 32 32 16 (Enclosure.spacing Enclosure.IconControl) 0
  | C.ProjectTaskCreation, NavigationArea => ControlGeometry 24 24 6 (Enclosure.spacing Enclosure.IconControl) 0
  | _, _ => ControlGeometry 32 32 8 (Enclosure.spacing Enclosure.IconControl) 0 end
  else match purpose, area with
  | C.ChooseValue _, ComposerArea | C.WorkspacePicker _, ComposerArea =>
      ControlGeometry 0 28 6 (Enclosure.spacing Enclosure.TextControl) 6
  | _, MenuArea => ControlGeometry 0 28 6 (Enclosure.spacing Enclosure.TextControl) 6
  | _, NavigationArea => ControlGeometry 0 29 6 (Enclosure.spacing Enclosure.NavigationRow) 6
  | _, _ => ControlGeometry 0 32 8 (Enclosure.spacing Enclosure.TextControl) 6 end.
Definition navigation_target env role area :=
  let compact := match Layout.observe_capacity env with Some (false, _) => true | _ => false end in
  match area, role with
  | TouchNavigationArea, _ | _, Roles.CompactNavigationEntry _
  | _, Roles.GlobalNavigationEntry _ true => true
  | NavigationArea, _ => compact
  | _, _ => false end.
Definition icon_control purpose area role :=
  match role, C.action_purpose purpose with
  | Roles.GlobalNavigationEntry _ true, _ => true
  | Roles.CompactNavigationEntry _, _
  | Roles.NavigationEntry _, C.ApplicationSettings _ => false
  | _, _ => icon_only purpose area end.
Definition control_geometry_properties env (activity : bool) role area purpose icon choice supporting :=
  let value := geometry_for purpose area icon choice supporting in
  let scale := fun amount => if activity then match amount with
    | 0 => 0 | S _ => Typography.scaled (Layout.root_font_size_milli env) amount end else amount in
  let motor := if activity then Layout.motor_minimum env else Layout.base_motor_minimum in
  let touch := navigation_target env role area in
  let height := Nat.max (if touch then Layout.touch_minimum env else motor)
    (if activity then Nat.max motor (target_height value)
     else scale (target_height value)) in
  let edges := if activity then
    (if icon then Enclosure.Insets 0 0 else Enclosure.Insets 8 6)
    else control_insets value in
  [("min-inline-size",Typography.px motor);
   ("min-block-size",Typography.px height);
   ("border-radius",Typography.px (scale (control_radius value)));
   ("padding-inline",Typography.px (scale (Enclosure.inline_inset edges)));
   ("padding-block",Typography.px (scale (Enclosure.block_inset edges)));
   ("gap",Typography.px (scale (if activity && negb icon then 8 else control_gap value)));
   ("align-items",if activity && choice then "flex-start"else"center");
   ("justify-content","center");("white-space",if choice then "normal"else"nowrap");
   ("--control-icon-size",Typography.px (scale 16))] ++
  if icon then
    let width := Nat.max (if touch then Layout.touch_minimum env else motor)
      (if activity then Nat.max motor (target_width value)
       else scale (target_width value)) in
    [("inline-size",Typography.px width); ("block-size",Typography.px height); ("flex","none")]
  else [].
Definition meaning_geometry {A} (describe : A -> C.purpose) env activity role area (meaning:S.meaning A) :=
  let properties action choice supporting :=
    let purpose := describe (Model.control_input action) in
    let activity := activity || supporting || match role with
      | Roles.GlobalNavigationEntry _ _ | Roles.CompactNavigationEntry _
      | Roles.CompactWorkScope _ _ | Roles.NavigationEntry _ | Roles.WorkOverviewButton _ => true
      | _ => false end in
    control_geometry_properties env activity role area purpose (icon_control purpose area role) choice supporting in
  match role, meaning with
  | Roles.WorkOverviewButton _, _ =>
      [("min-block-size",Typography.px (Typography.scaled (Layout.root_font_size_milli env) 36))]
  | Roles.WorkTab _, _ | _, S.WorkChoice _ _ _ =>
      [("min-inline-size",Typography.px Layout.base_motor_minimum)]
  | _, S.Activate action | _, S.SettingEntry _ _ action | _, S.ActionCommit _ _ action
  | _, S.PanelToggle _ action | _, S.SkillSuggestion _ action => properties action false false
  | _, S.SupportingControl _ _ _ action => properties action false true
  | _, S.Choice _ _ _ action => properties action
      (match area with BoardViewArea=>false|_=>true end) false
  | _, _ => [] end.
Definition purpose_attributes purpose := match purpose with
 |C.WorkCreation=>[("aria-haspopup","dialog")]
 |C.DialogTrigger _ expanded=>[("aria-haspopup","dialog");("aria-expanded",flag expanded)]
 |C.AuthoredAction=>[("data-prefix-action","true")]
 |C.MoreActions expanded|C.ChooseValue expanded|C.WorkspacePicker expanded=>[("aria-haspopup","true");("aria-expanded",flag expanded)]
 |C.OpenPanel _ menu expanded=>[("aria-haspopup",if menu then "menu"else"dialog");("aria-expanded",flag expanded)]
 |C.ActivityDestination=>[("data-activity-destination","")]
 |C.ShowActivity expanded|C.ToggleNavigation expanded=>[("aria-expanded",flag expanded)]
 |C.ApplicationSettings expanded|C.GlobalDestinations expanded=>[("aria-haspopup","dialog");("aria-expanded",flag expanded);("data-focus-alias","settings-return")]
 |C.Connect true _|C.CopyCode(CodeBlock.Pending _)=>[("aria-busy","true");("data-feedback","working");("data-interactive-motion","spin")]
 |C.Connect false (Some _)=>[("aria-invalid","true");("data-feedback","failed")]
 |C.CopyCode(CodeBlock.Feedback _ success)=>[("data-feedback",if success then "succeeded"else"failed")]++
   if success then []else[("aria-invalid","true")]
 |C.SelectedOption checked=>[("aria-checked",flag checked)]
 |C.PinItem pinned|C.AutomaticScheduling pinned|C.WrapCode pinned=>[("aria-pressed",flag pinned)]
 |_=>[]end.
Definition navigation_attributes role := match role with
 |Roles.WorkTab selected=>("aria-current",flag selected)::
   if selected then [("data-reveal-on-layout","true")] else []
 |Roles.GlobalNavigationEntry selected _|Roles.CompactNavigationEntry selected
 |Roles.NavigationEntry selected=>[("aria-current",flag selected)]
 |Roles.CompactWorkScope _ _=>[("aria-current","true")]
 |_=>[]end.
Definition control_styles purpose role := let purpose:=C.action_purpose purpose in match purpose,role with
 |C.OpenPanel icon _ _,Roles.GlobalNavigationEntry _ _=>
 if String.eqb icon "settings" then [("margin-block-start","auto")]else[]
 |C.ApplicationSettings _,Roles.GlobalNavigationEntry _ _=>[("margin-block-start","auto")]
 |_,Roles.CompactNavigationEntry _=>[("inline-size","100%");("justify-content","start")]
 |C.ActivityDestination,_=>[("inline-size","100%");("justify-content","space-between");("text-align","start")]
 |_,_=>[]end.
Definition word_break_attributes := [("data-chinese-word-breaks","")].
Definition navigation_title key label word_breaks children :=
 DOM.Element key "span"
  ([("data-navigation-slot","title")]++ControlContent.single_line_attributes label)
  (ControlContent.single_line_properties++[("flex","1 1 0%");("text-align","start")]) [] empty
  [ControlContent.box "" "span" (("data-single-line-content","")::word_breaks) []
    (match children with []=>[DOM.Text label]|_=>children end)].
Definition navigation_glyph key slot attrs content :=
 DOM.Element key "span" (("data-navigation-slot",slot)::attrs)
  [("display","inline-grid");("place-items","center");("inline-size","16px");
   ("block-size","16px");("flex","none")] [] empty content.
Definition face_children purpose area role label children :=
 let purpose:=C.action_purpose purpose in
 let text:=match children with []=>
   [ControlContent.single_line_span "" [("data-overflow-label",label)] [("min-inline-size","0")] label]
   |_=>children end in
 let icon:=match purpose_icon purpose with Some name=>glyph name|None=>[]end in
 match role with
 |Roles.WorkTab _=>[navigation_title "" label [] children]
 |Roles.WorkOverviewButton count=>artwork "columns"++[DOM.Text(text_number count)]
 |Roles.CompactWorkScope title _=>
   artwork "columns"++
   [ControlContent.single_line_span "" (ControlContent.single_line_attributes title)
     (ControlContent.single_line_properties++[("flex","1 1 0%");("text-align","start")]) title]++
   artwork "chevron-down"
 |Roles.GlobalNavigationEntry _ compact=>if compact then icon else icon++[navigation_title "" label [] children]
 |Roles.CompactNavigationEntry _=>
   [navigation_glyph "" "leading" [] icon;navigation_title "" label [] children]
 |Roles.NavigationEntry _=>match purpose,area with
   |C.NavigateTo "home",NavigationArea=>
    [DOM.Element "" "span" [("data-selvedge-mark","");("aria-hidden","true")] [] [] empty [DOM.Text "S"];
     DOM.Element "" "span" [] [("font-weight","600")] [] empty [DOM.Text "Selvedge"]]
   |_,_=>match icon with []=>[]|_=>[navigation_glyph "" "leading" [] icon]end++
    [navigation_title "" label [] children] end
 |_=>match purpose with
 |C.ChooseValue _|C.WorkspacePicker _=>icon++text++artwork "chevron-down"
 |C.ActivityDestination=>text++artwork "chevron-right"
 |C.Dismiss=>match area with DialogActionsArea=>text|_=>icon end
 |C.ShowActivity expanded=>artwork(if expanded then "chevron-down"else "chevron-right")++text
 |C.SelectedOption checked=>text++if checked then artwork "check"else[]
 |C.NavigateTo _=>icon++match role with Roles.GlobalNavigationEntry _ true=>[]|_=>text end
 |_=>if icon_only purpose area then icon else icon++text end end.
Definition choice_content env (activity : bool) key (selected : bool) (leading content : list DOM.node) :=
 let scale amount:=if activity then Typography.scaled(Layout.root_font_size_milli env)amount else amount in
 (match leading with []=>[]|_=>
 [DOM.Element (key++"/choice-leading")%string "span" [("aria-hidden","true")]
   [("display","flex");("align-items","center");("justify-content","center");
    ("inline-size",Typography.px(scale 20));("block-size",Typography.px(scale 20));("flex","none")]
   [] empty leading] end) ++
 [DOM.Element (key++"/choice-text")%string "span" []
   [("display","flex");("flex-direction","column");("gap",Typography.px(scale 2));
    ("flex","1 1 0%");("min-inline-size","0");("text-align","start")] [] empty content;
  DOM.Element (key++"/choice-mark")%string "span" [("aria-hidden","true");("data-choice-mark","")]
   [("display","flex");("align-items","center");("justify-content","center");
    ("inline-size",Typography.px(scale 20));("block-size",Typography.px(scale 20));
    ("--control-icon-size",Typography.px(scale 16));("flex","none")]
   [] empty (if selected then glyph "check" else [])].
Fixpoint commit_key {A} (value:S.node A) : option string :=
 match S.node_meaning value with S.ActionCommit _ _ _=>Some (S.node_key value)
 | _=>(fix search (nodes:list(S.node A)):=match nodes with []=>None|head::tail=>
 match commit_key head with Some key=>Some key|None=>search tail end end) (S.node_children value) end.
Fixpoint describe_action (control reason : string) (value : DOM.node) : DOM.node :=
 match value with
 |DOM.Element key tag attributes styles events metadata children=>
  if String.eqb key control then
   let ids:=match attribute_value "aria-describedby" attributes with
     |Some existing=>(reason++" "++existing)%string |None=>reason end in
   DOM.Element key tag (("aria-describedby",ids)::without_attribute "aria-describedby" attributes)
     styles events metadata children
  else DOM.Element key tag attributes styles events metadata (map (describe_action control reason) children)
 |_=>value end.
Definition component_context {A} (current:option IP.component) (meaning:S.meaning A) :=
 match meaning with S.InteractiveNode value=>Some value|_=>current end.
Definition source_context {A} (current:S.meaning A) (meaning:S.meaning A) :=
 match meaning with
 | S.ActivityRow _ | S.ActivityGroup _ _ _ _ | S.LayerRegion _ | S.NavigationRegion _ _ => meaning
 | S.Region | S.InformationText _ => current
 | _ => match current with S.ActivityRow S.SupportingRow => current | _ => meaning end end.
Definition card_movement {A} (values:list(S.node A)) :=
 fold_right(fun value rest=>match S.node_meaning value with
 |S.MovableCard true _=>Some(S.node_key value)|_=>rest end)None values.
Definition card_drag generation (movement:option string) :=
 match movement with None=>empty|Some key=>JObject[("place_action",
   DOM.input_json(DOM.ElementTarget key(Gesture.gesture_name Gesture.Place)generation))]end.
Definition card_part {A} (describe:A->C.purpose) (more:bool) (values:list(S.node A*DOM.node)) :=
 fold_right(fun pair rest=>let '(original,native):=pair in
 match S.node_meaning original with
 |S.Activate control=>match C.action_purpose(describe(Model.control_input control))with
   |C.MoreActions _=>if more then native::rest else rest
   |C.OpenCardDetails _=>if more then rest else native::rest
   |_=>rest end
 |_=>rest end)[]values.
Definition task_notice_content notice := match notice with
 |S.NoticeRunning=>("running","spinner","运行中")
 |S.NoticeWaiting=>("waiting","clock","等待审批")
 |S.NoticeFailure=>("failure","warning","执行出错")
 |S.NoticePaused=>("paused","pause-bars","已暂停")
 |S.NoticeStopped=>("stopped","stop-square","已停止")
 |S.NoticeArchived=>("archived","archive-box","已归档")
 end.
Definition native_field_stretches {A} (meaning:S.meaning A) :=
 match meaning with
 | S.Edit _ subject control =>
   negb (ControlPurpose.toggle_widget (UX.subject_declaration subject)
     (Model.editing_observation control))
 | S.InteractiveEdit _ _ control =>
   match IP.editing_shape control with Local.Boolean=>false|_=>true end
 | S.HistorySearchQuery _ _ _ | S.HistorySearchScope _ _ _ _
 | S.SearchChoices _ _ | S.BoardSearch _ _ | S.BoardProfile _ _ _ _ _ _
 | S.ReceiveFile _ _ _ | S.EnterDirectory _ _ _ _ | S.ConfigurationField _ _ _ _ _ => true
 | _ => false end.
Definition native_field_width {A} env (activity:bool) (meaning:S.meaning A) :=
 let inline_edges:=match meaning with S.Edit _ subject _=>
   let field:=UX.subject_declaration subject in
   2*(Enclosure.inline_inset(editor_insets false field)+editor_border_width field)
 |_=>2*(Enclosure.inline_inset(Enclosure.spacing Enclosure.Field)+1) end in
 if negb activity && native_field_stretches meaning then
   [("inline-size","100%");("min-inline-size",Typography.px
      (Layout.metric_advance(Layout.body_metric(Layout.font_metrics env))+inline_edges));("align-self","stretch")]
 else [].
(* Content alignment belongs to the container. Intrinsic controls retain their
   own width when that container stretches its other children. *)
Definition native_node_dimensions {A} role current_area (meaning:S.meaning A) :=
 let intrinsic := match meaning with
 | S.Activate _ | S.ActionCommit _ _ _ | S.PanelToggle _ _
 | S.SupportingControl _ _ _ _ | S.SkillSuggestion _ _ => true
 | S.InformationText _ | S.Fact _ | S.ReadOnly _ => false
 | S.Choice _ _ _ _ => match current_area with BoardViewArea=>true|_=>false end
 | _ => match role with Roles.UserMessage => true | _ => false end end in
 [("inline-size",if intrinsic then "fit-content"else"100%");("block-size","fit-content")] ++
 match role with
 | Roles.UserMessage => [("align-self","flex-end")]
 | _ => [] end.
Definition navigation_child_properties {A} (source:S.meaning A) role : list(string*string) :=
 match source with
 |S.NavigationRegion NavigationIdentity.TasksDrawer _=>match role with
   |Roles.DialogHeader=>[("padding","0");("gap","0")]
   |Roles.DialogBody=>[("padding","0");("gap","0");("min-block-size","0");("overflow","hidden")]
   |Roles.Navigation=>[("inline-size","100%");("block-size","100%");
     ("min-block-size","0");("flex","1 1 auto")]
   |_=>[]end
 |_=>[]end.
Definition node_styles {A} (describe:A->C.purpose) env activity (source:S.meaning A) role
    (meaning:S.meaning A) current_area (supporting responsive:bool) :=
let styles:=NativeAppearance.role_properties_at env activity role ++
 native_node_dimensions role current_area meaning ++
 (match meaning with S.LayerRegion behavior|S.NavigationRegion _ behavior|S.ActivityGroup _ _ _ behavior=>match Model.layer_presentation behavior with
 |Model.AnchoredMenu|Model.ComposerMenu|Model.AnchoredDialog=>
  let above:=match meaning with S.ActivityGroup _ _ _ _=>true|_=>false end in
  let trailing:=match Model.layer_presentation behavior with Model.AnchoredDialog=>true|_=>false end in
  [("position","fixed");("inset","auto");
  ("--layer-clearance",Typography.px(Layout.layer_clearance env));
  ("--layer-gap",Typography.px(Layout.layer_unit env));
  ("position-area",if trailing then "bottom span-left" else if above then "top span-right" else "bottom span-right");
  ("position-try-fallbacks",if trailing then "flip-block, flip-inline, flip-block flip-inline, --native-menu-confined"
    else "flip-block, --native-menu-confined");
  ("position-try-order","normal");("align-self",if above then "end" else "start");("justify-self",if trailing then "end" else "start");
  ((if above then "bottom" else "top"),"calc(var(--layer-gap) - var(--layer-clearance))");
  ((if trailing then "right" else "left"),"calc(0px - var(--layer-clearance))");
  ("margin",Typography.px(Layout.layer_clearance env));("block-size","fit-content")]
 |Model.TrailingDetails=>if Model.layer_beside behavior then [("inline-size",Typography.px(Layout.details_width(Layout.parameters env)));("flex","none")] else []
 |Model.ModalDialog=>[]end|_=>[]end) ++ SemanticAppearance.meaning_properties env activity meaning ++
 meaning_geometry describe env activity role current_area meaning ++ SemanticAppearance.source_properties env source meaning ++
 (match meaning with S.ActionUnit _ _=>NativeAppearance.aggregate_focus_properties role|_=>[]end) ++
 (match meaning,current_area with
  |S.Choice _ selected _ _,BoardViewArea=>
    NativeAppearance.style_properties env (NativeAppearance.button_style(NativeAppearance.ChoicePaint selected)) ++
    [("min-inline-size",Typography.px Layout.base_motor_minimum);("justify-content","center")]
  |S.Choice _ true _ _,MenuArea=>[]
  |S.Choice _ true _ _,_=>[("--control-rest-background","transparent")]
  |_,_=>[]end) ++
 (match role with
 |Roles.CompactHeader=>[("block-size",Typography.px(Layout.touch_minimum env));
  ("min-block-size",Typography.px(Layout.touch_minimum env));("flex","none");("overflow","hidden")]
 |Roles.WorkTabs=>[("display","flex");("flex-direction","row");("align-items","flex-end");
  ("padding-block-start",Typography.px(Typography.scaled(Layout.root_font_size_milli env)4));
  ("block-size",Typography.px(Typography.scaled(Layout.root_font_size_milli env)44));
  ("min-block-size",Typography.px(Typography.scaled(Layout.root_font_size_milli env)44));("flex","none");("overflow","hidden")]
 |Roles.WorkTabGroup=>[("display","flex");("flex-direction","row");("flex","1");("min-inline-size","0");("overflow-x","auto")]
 |Roles.WorkTab selected=>[("position","relative");("flex",match current_area with WorkCollectionArea=>"1 0 auto"|_=>"0 1 auto"end);
 ("min-inline-size",Typography.px(Typography.scaled(Layout.root_font_size_milli env)96));
 ("max-inline-size",Typography.px(Typography.scaled(Layout.root_font_size_milli env)
   (match current_area with WorkCollectionArea=>232|_=>152 end)));
 ("block-size",Typography.px(Typography.scaled(Layout.root_font_size_milli env)40))] ++
 (if selected then [("border-end-start-radius","0");("border-end-end-radius","0")] else [])
 |Roles.WorkOverviewButton _=>[("margin-inline-start","auto")]
 |Roles.CompactWorkScope _ _=>[("min-inline-size","0");("justify-content","space-between")]++
   (match current_area with TouchNavigationArea=>[("flex","1")]|_=>[("inline-size","100%");("flex","none")]end)
 |Roles.GlobalNavigationEntry _ false=>[("display","flex");("flex-direction","column");("align-items","center");("justify-content","center");("inline-size","100%")]
 |Roles.GlobalNavigation true=>[("inline-size","fit-content");("block-size","100%");("min-block-size","0");("flex","none")]
 |Roles.GlobalNavigation false=>[("inline-size","100%");("min-block-size","0");("flex","none");("margin-block-start","auto")]
 |Roles.Navigation=>[("inline-size",Typography.px(Layout.navigation_width(Layout.parameters env)));
   ("block-size","100%");("min-block-size","0");("flex","none");("overflow","hidden")]
 |Roles.Main=>[("flex","1");("min-inline-size","0")] |_=>[] end) ++
 (match meaning with S.SummaryList=>[("list-style","none");("padding","0");("margin","0")]|S.InteractiveNode c=>InteractiveAppearance.component_properties env c
 |S.InteractivePlacement p=>InteractiveAppearance.placement_properties env p|_=>[] end) ++
 native_field_width env activity meaning ++
 ControlContent.node_properties env activity role meaning ++
 (match role,current_area with
  |Roles.Toolbar,ComposerArea=>[("align-self","flex-start");("gap",Typography.px Layout.composer_clearance)]
  |Roles.ComposerActions,_=>[("inline-size","100%")]
  |_,_=>[]end) ++
 (if supporting then ControlContent.support_row_properties
  else if responsive then Layout.row_properties Layout.Vertical ++
    [("inline-size","100%");("min-inline-size","0")] else []) in
 let styles:=match meaning with
 |S.LayerRegion behavior|S.NavigationRegion _ behavior|S.ActivityGroup _ _ _ behavior=>
   if Model.modal_layer behavior then
    let clearance:=match meaning with S.NavigationRegion NavigationIdentity.WorkOverview _=>Layout.work_overview_clearance|_=>Layout.layer_clearance env end in
    let viewport_width:=Nat.sub(Layout.viewport_width env)(2*clearance) in
    let reading_width:=match meaning with S.ActivityGroup _ _ _ _=>
      SemanticAppearance.surface_maximum_width env|S.NavigationRegion NavigationIdentity.WorkOverview _=>
      2*Layout.reading_maximum_width(Layout.parameters env)|_=>Layout.dialog_reading_width env end in
    let maximum_width:=Nat.min reading_width viewport_width in
    let maximum_height:=Nat.sub(Layout.viewport_height env)(2*clearance) in
    match Model.layer_presentation behavior with
    |Model.AnchoredMenu|Model.ComposerMenu=>
     (* The position area is the available side of the trigger; constrain a tall
        menu to that area so every action remains reachable by scrolling. *)
     set_style "max-block-size" (Typography.px maximum_height)
      (set_style "max-inline-size" (Typography.px viewport_width)
       (set_style "overflow" "auto" styles))
    |_=>set_style "max-block-size" ("calc(100dvb - "++Typography.px(2*clearance)++")")%string
      (set_style "max-inline-size" (Typography.px maximum_width)
       (set_style "overflow" "hidden" styles)) end
   else styles
 |_=>styles end in
 let styles:=match meaning with S.NavigationRegion NavigationIdentity.WorkOverview _=>
   set_style "max-inline-size" (Typography.px(Layout.work_overview_width env))
    (set_style "max-block-size" (Typography.px(Layout.work_overview_height env)) styles)
 |S.NavigationRegion NavigationIdentity.TasksDrawer _=>styles++Layout.modal_navigation_properties env++
   [("background",NativeAppearance.background NativeAppearance.NavigationPaint NativeAppearance.Rest)]
 |_=>styles end in
 styles ++ navigation_child_properties source role ++ match role,meaning with
 |Roles.Heading,S.InformationText Information.NavigationCaption=>[]
 |Roles.Heading,_=>heading_properties env activity current_area
 |Roles.Alert,_=>
   match meaning with S.InformationText _=>NativeAppearance.alert_color_properties
   |_=>NativeAppearance.alert_properties env end
 |_,_=>[]end.

Fixpoint surface_heading {A} (value:S.node A) : option string :=
 match S.node_meaning value with
 |S.InformationText Information.SurfaceTitle=>Some(S.node_key value)
 |_=>(fix search (nodes:list(S.node A)):=match nodes with []=>None|head::tail=>
   match surface_heading head with Some key=>Some key|None=>search tail end end)(S.node_children value)end.
(** A reader can move between a side window and the main conversation. Its
    message identity remains the source's identity, independent of that view. *)
Definition reading_identity {A}(value:S.node A) := match S.node_meaning value with
 |S.PublishedText document=>CodeSource.source_key(DocumentPublication.published_code_source document)
 |S.RichText source _=>CodeSource.source_key source
 |S.MonitoredText source _ _ _ _ _ _=>CodeSource.source_key source
 |_=>S.semantic_key value end.

(** Group headings and their indented members are separate enclosures. *)
Definition is_group_heading {A} (value:S.node A) := match S.node_meaning value with
 |S.InformationText Information.GroupTitle|S.ActivityRow S.ObjectHeading=>true|_=>false end.
Definition group_heading_keys {A} (key:string) (values:list(S.node A)) : string :=
 match filter is_group_heading values with
 |[]=>String.append key "/heading"|headings=>String.concat " "(map S.node_key headings)end.
Definition grouped_content {A} env activity (key label:string) (grouped:bool)
 (values:list(S.node A)) (children:list DOM.node) :=
 let paired:=combine values children in
 let headings:=map snd(filter(fun pair=>is_group_heading(fst pair))paired)in
 (match headings with []=>if String.eqb label "" then [] else
   [DOM.Element(String.append key "/heading")"h3"[("id",String.append key "/heading")]
    (NativeAppearance.information_properties env activity Information.GroupTitle)[]empty[DOM.Text label]]
 |headings=>headings end)++
 [DOM.Element(String.append key "/@members")"div"[]
  ((if grouped then Layout.group_properties env activity else Layout.member_properties env activity true)++
   [("padding-inline",Typography.px(Layout.nesting_inset(Layout.hierarchy_for env activity)));("min-inline-size","0")])
  []empty(map snd(filter(fun pair=>negb(is_group_heading(fst pair)))paired))].

Definition compile_element {A} (describe:A->C.purpose) env generation inherited_area activity (source:S.meaning A) view component (value:S.node A) (children:list DOM.node) : DOM.node :=
 let key:=S.node_key value in let label:=S.node_label value in
 let meaning:=S.node_meaning value in let role:=S.node_role value in
 let single_line:=match source,meaning with
  |S.PageRegion Composition.ConversationTitle _,S.InformationText Information.SurfaceTitle
  |S.PageRegion Composition.ProjectTitle _,S.InformationText Information.SurfaceTitle
  |S.WorkChoice _ _ _,S.InformationText _
  |_,S.InformationText Information.NavigationCaption=>true
  |_,S.InformationText Information.FieldValue=>String.eqb (S.semantic_key value) "name"
  |_,S.InformationText _=>existsb (String.eqb (S.semantic_key value))
     ["side/parent";"task-graph/title";"task-graph/project";"attachment-name"]
  |_,_=>false end in
 let current_area:=area_for inherited_area role meaning in
 let activity:=match meaning with S.ActivityGroup _ _ _ _|S.ActivityRow _=>true
  |_=>match role with Roles.Button|Roles.SelectedButton=>match current_area with
      |NavigationArea|TouchNavigationArea=>true|_=>activity end
     |_=>activity end end in
 let authored_children:=children in
 let children:=match ControlContent.container_content describe glyph env key label role meaning (S.node_children value) children with Some content=>content|None=>children end in
 let supporting:=match role with Roles.Toolbar=>ControlContent.support_row(S.node_children value)|_=>false end in
 let voice_disclosure:=String.eqb(S.semantic_key value)"speech-controls" in
 let responsive:=negb voice_disclosure && SemanticAppearance.responsive_row activity source role meaning in
 let attrs:=common key (S.semantic_key value)
   (match meaning with S.TaskRow _ _ _ _|S.WorkflowWorkspace _=>""|_=>label end) role ++
 (match role,meaning with
 |Roles.Navigation,_=>[("data-workspace-sidebar","")]
 |Roles.NavigationHeader,_=>[("data-workspace-navigation","header")]
 |Roles.GlobalNavigation true,_=>[("data-workspace-sidebar","");("data-workspace-navigation","shortcuts")]
 |Roles.GlobalNavigation false,_=>[("data-workspace-navigation","global")]
 |Roles.NavigationCollection,S.Region=>
   if String.eqb(S.semantic_key value)"contents" then [("data-workspace-navigation","collection")]else[]
 |Roles.NavigationSection,S.Region=>
   if String.eqb(S.semantic_key value)"work-destinations" then [("data-workspace-navigation","destinations")]else[]
 |_,S.PageRegion Composition.ConversationHeader _=>[("data-workspace-heading","")]
 |_,S.LayerRegion behavior=>match Model.layer_presentation behavior with
   |Model.TrailingDetails=>[("data-workspace-side","")]|_=>[]end
 |_,_=>[]end) ++
 (match meaning with
 |S.LayerRegion behavior|S.NavigationRegion _ behavior|S.ActivityGroup _ _ _ behavior=>
   if Model.modal_layer behavior then match surface_heading value with
     Some heading=>[("aria-labelledby",heading)]|None=>[]end else []
 |_=>[]end) ++
 (if single_line then ControlContent.single_line_attributes label else []) ++
 (if String.eqb (S.semantic_key value) "task-commentary" then [("data-task-commentary","")] else []) ++
 (match meaning with S.ActionUnit _ _=>[("data-focus-owner","aggregate")]|_=>[]end) ++
 (match role with
  | Roles.Timeline => [("tabindex","0")]
  | Roles.ApprovalQueue => [("role","region");("tabindex","0")]
  | Roles.UserMessage | Roles.AssistantMessage | Roles.MonitoredMessage | Roles.Activity =>
    [("data-reading-anchor","true");("data-reading-identity",reading_identity value)]
  | Roles.Composer => [("data-composer-dock","true");("data-focus-owner","aggregate")]
  | _ => [] end) ++
 (if supporting then ControlContent.support_row_attributes key
  else if responsive then [("data-native-responsive-row",key);("data-native-row-direction","column")] else []) in
 let styles:=node_styles describe env activity source role meaning current_area supporting responsive in
 let styles:=match role,meaning with
 |Roles.NavigationCollection,S.Region=>if String.eqb(S.semantic_key value)"contents" then
   styles++[("min-block-size","0");("overflow-y","auto");("flex","1 1 auto")]else styles
 |_,_=>styles end in
 let collection_field:=match meaning with S.WorkspaceCollection _ _=>true
  |S.Region=>existsb(fun child=>match S.node_meaning child with
      S.ReceiveFile _ _ _=>true|_=>false end)(S.node_children value)
  |_=>false end in
 let styles:=if collection_field then match meaning with S.WorkspaceCollection _ _=>styles|_=>styles++[("gap","8px")]end else styles in
 let styles:=match role with Roles.Menu=>if existsb(fun child=>match S.node_meaning child with
  S.DecisionGroup _ _|S.ObjectGroup _|S.WorkspaceCollection _ _=>true|_=>false end)(S.node_children value)
  then styles++[("gap",Typography.px(Layout.group_gap(Layout.hierarchy_for env activity)))]else styles|_=>styles end in
 let styles:=match role with
 |Roles.WorkTabGroup=>styles++[("max-inline-size",Typography.px
   (List.length(S.node_children value)*Typography.scaled(Layout.root_font_size_milli env)232))]
 |_=>styles end in
 let '(attrs,styles):=match role,meaning with
 |Roles.Content,S.Region=>
   let facts:=S.node_children value in
   if fact_content facts then
    let attrs:=match facts with [ _;_ ]=>("data-labelled-fact","")::attrs|_=>attrs end in
    (attrs,styles++[("display","flex");("flex-direction","column");("gap","4px")])
   else (attrs,styles)
 |_,_=>(attrs,styles) end in
 let element tag extra events metadata content:=
 let field_styles:=if String.eqb tag "input" || String.eqb tag "textarea" || String.eqb tag "select"
   then native_field_properties (match attribute_value "type" extra with Some kind=>kind|None=>"" end)
   else [] in
 DOM.Element key tag (attrs++extra) (styles++field_styles) events metadata content in
 let button (submit:bool) action extra:=
 let purpose:=describe(Model.control_input action)in
 let status_action:=match source,C.action_purpose purpose with
   |S.TaskRow _ _ (Some notice) _,C.MoreActions _=>Some(task_notice_content notice)
   |_,_=>None end in
 let focusable:=match status_action with Some _=>true|None=>
  andb (icon_control purpose current_area role) (match role with Roles.NavigationEntry _=>false|_=>true end)end in
 let available:=Model.available(Model.control_availability action) in
 let property_help:=match meaning with S.SettingEntry _ property _|S.SupportingControl _ _ property _=>Some(UX.property_help property)|_=>None end in
 let type_:=(if andb submit available then "submit" else "button") in
 let events:=if available then [event key generation "click" "activate" Gesture.Press] else [] in
 let summary_choice:=match S.node_children value with
 |[mark]=>let marker:=S.semantic_key mark in
   if String.eqb marker "interactive-markdown/summary-choice-selected" then Some (S.node_key mark,true)
   else if String.eqb marker "interactive-markdown/summary-choice" then Some (S.node_key mark,false)
   else None
 |_=>None end in
 let extra:=match S.node_children value with
 |[status]=>if String.eqb (S.semantic_key status) "card/conversation-activity"
    then ("aria-describedby",S.node_key status)::extra else extra
 |speaker::[excerpt]=>if String.eqb (S.semantic_key speaker) "result-speaker" &&
                           String.eqb (S.semantic_key excerpt) "result-excerpt"
   then ("aria-describedby",S.node_key excerpt)::extra else extra
 |_=>extra end in
 let linked_status:=find (fun child=>String.eqb (S.semantic_key child) "card/conversation-activity")
   (S.node_children value) in
 let help:=match Model.control_availability action with
 |Model.Unavailable reason|Model.Busy reason=>reason
 |_=>match purpose,role with
   |C.StartVoice,_=>Model.control_label action
   |C.Connect true _,_=>"Connecting"
   |C.Connect false(Some reason),_=>reason
   |_,Roles.WorkOverviewButton count=>("Work overview · "++text_number count++" tab(s)")%string
   |_,_=>if focusable || match summary_choice with Some _=>true|None=>false end
          then Model.control_label action else "" end end in
 let has_help:=negb(String.eqb help "") in
 let describe_help:=has_help && negb(String.eqb help (Model.control_label action)) in
 let extra:=match summary_choice with Some (_,selected)=>("aria-pressed",flag selected)::extra|_=>extra end in
 let extra:=match status_action with
  |Some(kind,_,_)=>("data-navigation-slot","status")::("data-task-notice",kind)::extra
  |None=>extra end in
 DOM.Element key "button" (attrs++[("type",type_)] ++control_attributes (focusable || negb available) action++
 (match property_help with Some name=>[("aria-label",name)]|None=>[]end)++
 (match role with Roles.WorkOverviewButton count=>[("aria-label",("Work overview · "++text_number count++" tab(s)")%string)]
 |_=>[]end)++
 (if has_help then [("data-help",help)]else[])++
 purpose_attributes purpose++navigation_attributes role++help_describedby key describe_help extra)
 (styles++control_styles purpose role++
 (match summary_choice with Some _=>checkbox_hit_extent++[("padding","0")]|None=>[]end)++
 (match source with S.TaskRow _ _ _ _=>[("display","flex");("flex-direction","row");("align-items","center");("inline-size","100%");("min-inline-size",Typography.px(Layout.motor_minimum env));("padding","0");("gap",Typography.px(ControlContent.navigation_following env))]|_=>[]end)++match source,C.action_purpose purpose with S.CardContent _,C.OpenCardDetails _=>
 [("background","transparent");("border","0");("text-align","left");("font-weight","600");("white-space","nowrap");("overflow","hidden");("text-overflow","ellipsis")]|_,_=>[]end)
 events empty
 ((match summary_choice with
 |Some (mark,selected)=>[checkbox_mark mark
   (NativeAppearance.role_properties_at env activity Roles.Field++SemanticAppearance.toggle_properties env)
   selected (negb available)]
 |None=>match ControlContent.face_content env key glyph meaning (S.node_children value) with Some content=>content|None=>
 match source,C.action_purpose purpose with S.CardContent face,C.OpenCardDetails card=>
 if N.eqb card(Model.card_identity face)then[DOM.Text(Model.card_title face)]
 else face_children purpose current_area role(Model.control_label action)children
 |S.WorkChoice _ _ _,_=>artwork "columns"++children
 |S.TaskRow _ _ _ _,C.NavigateTo _=>
   let word_breaks:=match current_area with NavigationArea|TouchNavigationArea=>[]|_=>word_break_attributes end in
   match S.node_children value,children with
   |heading::_::[], heading_node::identity::[]=>
     [navigation_title (key++"/title-slot")%string (S.node_label heading) word_breaks [heading_node];identity]
   |_,_=>[navigation_title (key++"/title-slot")%string (Model.control_label action) word_breaks children] end
 |S.TaskRow _ _ _ _,C.MoreActions _=>
   match status_action with Some(_,symbol,_)=>glyph symbol|None=>[]end
 |_,_=>match linked_status with
  |Some _=>glyph "conversation"++
      [DOM.Element (key++"/caption")%string "span" [("data-linked-conversation-caption","")]
        [] [] empty (DOM.Text label::children)]
  |None=>match meaning with
   |S.Choice _ selected _ _=>match current_area with
    |BoardViewArea=>face_children purpose current_area role(Model.control_label action)authored_children
    |_=>choice_content env activity key selected
      (match purpose with C.BoardFilterChoice category value=>
        match ControlContent.board_filter_glyph category value with Some name=>glyph name|None=>[]end|_=>[]end)
      (match authored_children with []=>[DOM.Text(Model.control_label action)]|_=>authored_children end)end
   |S.WorkChoice _ selected _=>choice_content env activity key selected []
      (match authored_children with []=>[DOM.Text(Model.control_label action)]|_=>authored_children end)
   |_=>face_children purpose current_area role(Model.control_label action)children end end end end end) ++
 (match role with Roles.WorkTab false=>
  [DOM.Element(key++"/separator")%string "span" [("aria-hidden","true")]
   [("position","absolute");("inset-inline-end","0");("inset-block-start","50%");
    ("transform","translateY(-50%)");("inline-size","1px");
    ("block-size",Typography.px(Typography.scaled(Layout.root_font_size_milli env)18));
    ("background",NativeAppearance.token "--color-token-border-default");("pointer-events","none")] [] empty []]
  |_=>[]end) ++
 (if describe_help then [DOM.Element (String.append key "/help") "span"
   [("id",String.append key "/help");("class","visually-hidden")] [] [] empty
   [DOM.Text help]] else []))in
 match meaning with
 |S.InformationText info=>
   let task_title:=String.eqb (S.semantic_key value) "task-visible-title" &&
     match current_area with NavigationArea|TouchNavigationArea=>false|_=>true end in
   if String.eqb (S.semantic_key value) "workflow-run-time"
   then element "time" [("data-epoch-seconds",label)] [] empty []
   else element (text_tag info) ([("tabindex",
     if String.eqb (S.semantic_key value) "workflow-disconnected-task-names" then "0" else "-1")] ++
     (if task_title || String.eqb (S.semantic_key value) "title-prompts/help" then word_break_attributes else []) ++
   match info with Information.Status=>[("role","status")]|_=>[]end) [] empty
   (if single_line then match source with
    |S.PageRegion Composition.ProjectTitle _=>
      [ControlContent.box "" "span" (("data-single-line-content","")::word_break_attributes) [] [DOM.Text label]]
    |_=>ControlContent.single_line_content [DOM.Text label] end
    else if existsb (String.eqb (S.semantic_key value)) ["full-path";"project-path-description"]
    then directory_path_parts "" label else [DOM.Text label])
 |S.ReadOnly text=>if String.eqb (S.semantic_key value) "workflow-instance-dot" then
   DOM.Element key "span" (attrs++[("aria-hidden","true")])
     (styles++[("display","block");("background-color",text)]) [] empty []
   else if String.eqb (S.semantic_key value) "workflow-preview-name" then
     element "button" [("type","button")] [] empty
       [DOM.Element (key++"/text")%string "span" [("data-workflow-preview-text","")] [] [] empty [DOM.Text text];
        DOM.Element (key++"/chevron")%string "span" [("data-workflow-preview-chevron","");("aria-hidden","true")] [] [] empty []]
   else element "span" [] [] empty [DOM.Text text]
 |S.HistoryMatch before matched after=>element "span" [] [] empty
 [DOM.Text before;DOM.Element "" "mark" [] [] [] empty [DOM.Text matched];DOM.Text after]
 |S.Fact text=>if String.eqb (S.semantic_key value) "approval-command-source" then
   element "code" [] [] empty (command_source_parts text [] [])
 else let caption:=if String.eqb text ""then "—"else text in
 element "span"
 [] [] empty
 (if String.eqb (S.semantic_key value) "directory-path-value"
  then directory_path_parts "" text
  else if String.eqb (S.semantic_key value) "card-title-value" then card_title_parts caption
  else [DOM.Text caption])
 |S.ExternalLink url=>element "a"
 [("href",url);("target","_blank");("rel","noopener noreferrer")] [] empty [DOM.Text label]
 |S.ActionFeedback _ _ message=>element "p"
 (match role with Roles.Alert=>[("aria-live","assertive")]|_=>[("role","status")]end)
 [] empty [DOM.Text message]
 |S.DirectoryBrowserLocation path=>element "p" [] [] empty [DOM.Text path]
 |S.PublishedText document=>element (role_tag role) [] [] empty
 (List.app (agent_attribution key role)
 (physical_markdown (if activity then Typography.ActivityPrimary else Typography.Body) NativeAppearance.PublishedMarkdown
 (String.append key "/@physical-markdown") (message_markdown_key key)
 (DocumentPublication.published_text document)
 (match DocumentPublication.published_ending document with
 Selvedge.Interaction.Interactive.Types.Open=>false|_=>true end)
 (match DocumentPublication.encode_document document with JObject fields=>JObject(("view",Observation.encode_view view)::fields)|metadata=>metadata end)::children))
 |S.RichText provenance text=>element (role_tag role) [] [] empty
 (List.app (agent_attribution key role)
 (physical_markdown (if activity then Typography.ActivityPrimary else Typography.Body) NativeAppearance.PublishedMarkdown
 (String.append key "/@physical-markdown") (message_markdown_key key) text
 (match provenance with CodeSource.Generated _ _ _ complete=>complete|_=>true end)
 (JObject [("source",CodeSource.encode_source provenance);("view",Observation.encode_view view)])::children))
 |S.MonitoredText provenance tone author avatar text joins_previous joins_next=>
   element "article" [("data-monitored-tone",show_natural tone);
     ("data-monitored-continuation",flag joins_previous);("data-monitored-continues",flag joins_next)] [] empty
   ((if joins_next then [] else
     [DOM.Element (key++"/sender-avatar") "span" [("data-monitored-avatar","");("aria-hidden","true")] [] [] empty [DOM.Text avatar]]) ++
    [DOM.Element (key++"/bubble") "div" [("data-monitored-bubble","")] [] [] empty
     ((if joins_previous then [] else
       [DOM.Element (key++"/sender-name") "div" [("data-monitored-author","")] [] [] empty [DOM.Text author]]) ++
      [physical_markdown Typography.Body NativeAppearance.PublishedMarkdown
       (key++"/@physical-markdown") (message_markdown_key key) text true
       (JObject [("source",CodeSource.encode_source provenance);("view",Observation.encode_view view)])])])
 |S.EmbeddedMarkdown text=>physical_markdown (if activity then Typography.ActivityPrimary else Typography.Body) NativeAppearance.EmbeddedMarkdown
 (String.append key "/@physical-markdown") key text true empty
 |S.CodeFacts facts=>
 let who:=CodeBlock.presented_identity facts in
 let target part:=Observation.physical_target view (DocumentPublication.target_key who part) in
 element "div" [("data-code-owner",CodeSource.key who)] []
 (JObject[("code",JObject[("identity",CodeSource.encode_identity who);("view",Observation.encode_view view);("text",JString(CodeBlock.presented_literal facts))])])
 [DOM.Element (target DocumentPublication.Frame) "div" [("data-code-frame","true")] [] [] empty
 [DOM.Element (target DocumentPublication.Toolbar) "div" [] [] [] empty [];
 DOM.Element (target DocumentPublication.Source) "pre" [] [] [] empty
 [DOM.Element (target DocumentPublication.Body) "code" [] [] [] empty [DOM.Text(CodeBlock.presented_literal facts)]]]]
 |S.InteractiveRegion policy=>DOM.Mount (Observation.physical_target view (DocumentPublication.target_key (DocumentPublication.fence_identity policy) DocumentPublication.Preview))
   (interactive_status env activity (String.append key "/@pending") "data-interactive-pending" "正在更新显示" :: children)
 |S.Activate action=>button false action
   (match C.action_purpose(describe(Model.control_input action)),current_area with
    |C.WorkCreation,MenuArea=>[("role","menuitem")]|_,_=>[]end)
 |S.SettingEntry _ _ action|S.SupportingControl _ _ _ action=>button false action
 (let described:=descriptions(S.node_children value)in if String.eqb described ""then[]else[("aria-describedby",described)])
 |S.ActionCommit _ _ action=>button true action []
 |S.WorkChoice _ selected action=>button false action
 ([("role",match current_area with MenuArea=>"menuitemradio"|_=>"radio"end);("aria-checked",flag selected)] ++
  let described:=descriptions(S.node_children value)in if String.eqb described ""then[]else[("aria-describedby",described)])
 |S.Choice kind selected description action=>button false action
 ([("role",match current_area,kind with MenuArea,S.SingleChoice=>"menuitemradio"|MenuArea,S.MultipleChoice=>"menuitemcheckbox"|_,S.SingleChoice=>"radio"|_,S.MultipleChoice=>"checkbox"|_,S.ToggleChoice=>"switch" end);("aria-checked",flag selected)] ++
 let described:=descriptions(S.node_children value)in if String.eqb described ""then[]else[("aria-describedby",described)])
 |S.PanelToggle expanded action=>
   let native:=button false action [("aria-expanded",flag expanded)] in
   if String.eqb (S.semantic_key value) "interactive-markdown/source-disclosure" then
     ControlContent.replace_content
       [("data-source-disclosure","");("data-help",Model.control_label action)] [] [] native
   else match source with
   |S.TaskRow _ _ _ _=>ControlContent.replace_content [] [] [] native
   |_=>native end
 |S.Edit owner subject value=>
 let field_attrs:=attrs ++ match current_area,UX.subject_declaration subject with
 |ComposerArea,Fields.MessageText=>[("data-focus-owner","embedded")]|_,_=>[]end in
 let native:=match editor env activity key label generation owner (UX.subject_declaration subject) value field_attrs styles with
 |DOM.Element key tag attrs styles events (JObject fields) content=>DOM.Element key tag attrs styles events
 (JObject(("key_input",JBool(match Model.editing_key_input value with Some _=>true|None=>false end))::("editor",Identity.encode_editor owner)::("selection_enabled",JBool(match Model.editing_selection_input value with Some _=>true|None=>false end))::fields)) content|native=>native end in
 match UX.subject_declaration subject,Model.editing_entry value with
 |Fields.MessageText,Fields.Multiline=>native
 |_,_=>label_field env activity key label
 (ControlPurpose.toggle_widget(UX.subject_declaration subject)(Model.editing_observation value)) native end
 |S.InteractiveEdit _ _ value=>
 let input:=interactive_editor env key label generation component value attrs styles in
 let slider:=String.eqb (Vocabulary.component_tag(Expand.description(IP.component_properties
   (IP.editing_component value)))) "slider" in
 let field:=if slider then DOM.Element (String.append key "/slider") "div" [("data-interactive-slider","")] [] [] empty
   [DOM.Element (String.append key "/slider-heading") "div" []
    [("display","flex");("justify-content","space-between");("gap","8px");("align-items","baseline")] [] empty
    [DOM.Element (String.append key "/field-label") "span" []
      (NativeAppearance.information_properties env activity Information.FieldLabel) [] empty [DOM.Text label];
     DOM.Element (String.append key "/current-value") "output" [("aria-hidden","true")]
      [("font-variant-numeric","tabular-nums")] [] empty [DOM.Text(native_string(IP.editing_value value))]];
    input]
   else label_field env activity key label (match IP.editing_shape value with Local.Boolean=>true|_=>false end) input in
 DOM.Element (String.append key "/enclosure") "div" []
 [("display","flex");("flex-direction","column");("gap","6px")] [] empty
 (field ::
 match IP.editing_validation value with None=>[]|Some message=>
 [DOM.Element (String.append key "/validation") "output" [("id",String.append key "/validation");("role","status")]
 [("color",NativeAppearance.token "--interactive-tone-danger")] [] empty [DOM.Text message]]end)
 |S.HistorySearchQuery query _ confirm=>element "input" [("type","search");("value",query);("placeholder",label)]
 ([event key generation "input" "value" Gesture.Change] ++
  if Model.available(Model.control_availability confirm)
  then [event key generation "keydown" "confirm" Gesture.Press] else []) empty []
 |S.HistorySearchScope project selected values _=>label_field env activity key label false
 (element "select" [("value",match selected with None=>""|Some n=>text_number n end)]
 [event key generation "change" "value" Gesture.Change] empty (choices key (match selected with None=>""|Some n=>text_number n end) values))
 |S.BoardSearch selection _=>element "input" [("type","search");("value",BoardFilter.filter_query selection);("placeholder","搜索")] [event key generation "input" "value" Gesture.Search] empty []
 |S.SearchChoices query _=>element "input" [("type","search");("value",query);("placeholder",label)] [event key generation "input" "value" Gesture.Search] empty []
 |S.EffortRange options=>
 let visible:=S.visible_efforts options in
 let labels:=map(fun entry=>Model.control_label(snd entry))visible in
 let last:=Nat.pred(List.length visible)in
 let selected:=Nat.min last(fold_right(fun (entry:bool*Model.control A) index=>
   if fst entry then 0%nat else Nat.succ index)0%nat visible)in
 let show_index:=fun index=>text_number(N.of_nat index)in
 DOM.Element (key++"/effort")%string "div" [("data-model-effort","")] [] [] empty
 [DOM.Element (key++"/caption")%string "span" [("data-model-effort-caption","");("aria-hidden","true")] [] [] empty [DOM.Text label];
 DOM.Element (key++"/track")%string "div" [("data-model-effort-track","")]
  [("--effort-index",show_index selected);("--effort-last",show_index(Nat.max 1 last))] [] empty
  [DOM.Element (key++"/marks")%string "div" [("data-effort-marks","");("aria-hidden","true")] [] [] empty
     (map(fun _=>DOM.Element "" "span" [] [] [] empty [])labels);
   element "input"
     ([("type","range");("min","0");("max",show_index last);("step","1");("value",show_index selected);
       ("data-model-effort-range","");("aria-valuetext",nth selected labels "");
       ("data-effort-labels",TextJson.render_json(JArray(map JString labels)))]++
      disabled(Nat.ltb 0 last))
     (if Nat.ltb 0 last then [event key generation "change" "value" Gesture.Change] else []) empty []];
  DOM.Element (key++"/effort-labels")%string "div" [("data-model-effort-labels","");("aria-hidden","true")] [] [] empty
    (map(fun text=>DOM.Element "" "span" [] [] [] empty [DOM.Text text])labels)]
 |S.ReceiveFile owner enabled _=>
 (* The native chooser remains the real input target. A label presents its
    paperclip face without exposing the browser's filename widget. *)
 let icon_only:=match owner,inherited_area with
 |Identity.Card _,_|Identity.CardForConversation _,_=>false
 |_,ComposerArea=>true|_,_=>false end in
 let images_only:=match owner with Identity.NewTask _|Identity.Message _=>true|_=>false end in
 let advice:=if images_only then "添加图片 · PNG、JPEG、GIF 或 WebP · 单张最多 10 MiB" else label in
 DOM.Element (key++"/@file-picker")%string "label" ([("for",key);("data-file-picker","")]++
  if enabled then (if icon_only then [("title",advice)] else [])
  else [("title","Unavailable in the current state")])
 ([("position","relative");("display","inline-flex");("align-items","center");
   ("justify-content","center");("gap","6px");("border-radius","6px");
   ("min-inline-size","32px");("min-block-size","32px");("flex","none");
   ("opacity",if enabled then "1"else"0.4");("cursor",if enabled then "pointer"else"default")]) [] empty
 ((artwork "paperclip" ++
    (if icon_only then [] else [DOM.Text label])) ++
 [DOM.Element key "input" (attrs++[("type","file");("multiple","")]++
   (if images_only then [("accept",String.concat "," Images.mime_types)] else [])++
   (if enabled then [("aria-description",advice)] else [("aria-description","附件暂不可用")])++disabled enabled)
   [("position","absolute");("inset","0");("inline-size","100%");("block-size","100%");
    ("opacity","0");("padding","0");("border","0");("cursor","inherit")]
   [event key generation "change" "files" Gesture.Attach] empty []])
 |S.ConfigurationField multiline text options enabled _=>
   let attrs := [("aria-label",label);("value",text)] ++ disabled enabled in
   let control := match options with
    | Some options => element "select" attrs
      [event key generation "change" "value" Gesture.Change] empty (choices key text options)
    | None =>
        if multiline then
          DOM.Element key "textarea" (attrs ++ [("rows","4")])
            (styles ++ native_field_properties "" ++ [("resize","vertical")])
            [event key generation "input" "value" Gesture.Change] empty []
        else element "input" (("type","text") :: attrs)
          [event key generation "input" "value" Gesture.Change] empty []
    end in
   label_field env activity key label false control
 |S.EnterDirectory _ text _ confirm=>label_field env activity key label false
 (element "input" [("type","text");("value",text)]
 ([event key generation "input" "value" Gesture.Directory] ++match confirm with Some _=>[event key generation "keydown" "confirm" Gesture.ConfirmDirectory]|None=>[] end) empty [])
 |S.BoardProfile automatic selected values enabled busy _=>label_field env activity key label false (element "select"
 ([("value",selected);("data-automatic",flag automatic);("aria-busy",flag busy)]++(if busy then[("title","This action is pending");("aria-description","This action is pending")]else if enabled then[]else[("title","Unavailable in the current state");("aria-description","Unavailable in the current state")])++disabled (enabled && negb busy))
 [event key generation "change" "value" Gesture.SelectBoardProfile] empty
 ((if String.eqb selected "" then
   [DOM.Element (NavigationIdentity.key_part key "prompt") "option"
    [("value","");("disabled","");("selected","")] [] [] empty [DOM.Text "请选择模型"]] else []) ++
  choices key selected values))
 |S.ActionUnit _ _=>
 let control:=commit_key value in
 let children:=match control,find (fun node=>String.eqb (S.semantic_key node) "editor-commit-reason")
   (S.node_children value) with
 |Some button,Some reason=>map (describe_action button (S.node_key reason)) children
 |_,_=>children end in
 element "form" [("novalidate","novalidate")]
 (match control with Some key=>[event key generation "submit" "submit" Gesture.Press]|None=>[] end) empty children
 |S.LayerRegion behavior|S.NavigationRegion _ behavior|S.ActivityGroup _ _ _ behavior=>
 element (if Model.modal_layer behavior then "dialog" else "aside")
 ([("role",if Model.modal_layer behavior then "dialog" else "complementary");("aria-modal",flag (Model.modal_layer behavior))] ++
 match Model.layer_presentation behavior with
 |Model.AnchoredMenu=>[("data-anchor",Model.layer_anchor behavior);("data-native-layer","menu")]
 |Model.ComposerMenu=>[("data-anchor",Model.layer_anchor behavior);("data-native-layer","menu");("data-composer-menu","true")]
 |Model.AnchoredDialog=>[("data-anchor",Model.layer_anchor behavior);("data-native-layer","anchored-dialog")]
 |_=>[]end)
 [event key generation "cancel" "dismiss" Gesture.Dismiss] (layer_metadata key behavior)
 (* The native dialog supplies inertness and focus isolation; its content keeps
    the menu role required by the choices it contains. *)
 (match meaning, Model.layer_presentation behavior with
 |S.NavigationRegion NavigationIdentity.GlobalMenu _,_=>children
 |_,(Model.AnchoredMenu|Model.ComposerMenu)=>
   [DOM.Element (key++"/menu")%string "div" [("role","menu");("aria-label",label)]
    [("display","flex");("flex-direction","column");("gap","inherit")] [] empty children]
  |_,_=>children end)
 |S.Graphic plot=>DOM.Element key "svg" (attrs++[("viewBox",("0 0 "++text_number (Npos (Graphics.width plot))++" "++text_number (Npos (Graphics.height plot)))%string);("role","img");("stroke-linecap","round");("stroke-linejoin","round");
 ("width",text_number(Npos(Graphics.width plot)));("height",text_number(Npos(Graphics.height plot)))])
 (styles++[("max-inline-size","none");("flex","none")]) [] empty (map (graphic_primitive generation) (Graphics.primitives plot))
 |S.Image src alternative=>element "img" [("src",src);("alt",alternative)] [] empty []
 |S.Table caption headings rows=>DOM.Element key "table" attrs (styles++table_properties) [] empty
 ([DOM.Element (key++"/caption")%string "caption" [] [] [] empty [DOM.Text caption];
 DOM.Element (key++"/head")%string "thead" [] [] [] empty [DOM.Element "" "tr" [] [] [] empty
 (map(fun text=>DOM.Element "" "th" [("scope","col")] table_cell_properties [] empty [DOM.Text text])headings)];
 DOM.Element (key++"/body")%string "tbody" [] [] [] empty
 (map(fun row=>DOM.Element "" "tr" [] [] [] empty (map(fun text=>DOM.Element "" "td" [] table_cell_properties [] empty [DOM.Text text])row))rows)])
 |S.InteractivePlacement placement=>element "div"
   (match placement with
    |IP.ChartViewport=>[("data-chart-viewport","");("tabindex","0");("role","region")]
    |_=>[] end) [] empty children
 |S.ReadingTimeline task_view reader_generation=>element "section"
 [("data-reading-root","true");("data-task-id",text_number(NavigationIdentity.task_view_task task_view));
  ("data-reader-generation",text_number reader_generation)] [] empty
   (reading_history_blocks key 0 0 [] [] children)
 |S.PageBody page=>DOM.Element key (role_tag role) attrs (styles++Layout.page_properties env page) [] empty children
 |S.PageRegion region position=>
   let region_attr:=[("data-page-region",Composition.region_name region)] in
   match region with
   |Composition.BoardControls=>
     let button direction label icon:=DOM.Element (key++"/"++direction)%string "button"
       [("type","button");("data-board-scroll",direction);
        ("aria-label",label);("title",label)] [] [] empty (glyph icon) in
     let stage_option stage:=let name:=Selvedge.Features.Domain.stage_name stage in
       DOM.Element (key++"/stage/"++name)%string "option" [("value",name)] [] [] empty
         [DOM.Text (Selvedge.Features.Domain.stage_label stage)] in
     let stage_select:=DOM.Element (key++"/jump-to-stage")%string "select"
       [("data-board-stage-jump","");("aria-label","跳到状态列")] [] [] empty
       (DOM.Element (key++"/choose-stage")%string "option" [("value","")] [] [] empty
         [DOM.Text "跳到列"] :: map stage_option Selvedge.Features.Domain.stages) in
     element (role_tag role) region_attr [] empty (children++
       [DOM.Element (key++"/scroll")%string "div" [("data-board-scroll-controls","");("hidden","")] [] [] empty
         [stage_select; button "previous" "向左查看更多状态列" "chevron-left";
          button "next" "向右查看更多状态列" "chevron-right"]])
   |Composition.BoardStages=>
     element "section" ([("tabindex","0");("aria-label","看板状态列")]++region_attr) [] empty children
   |_=>element (role_tag role) region_attr [] empty children end
 |S.BoardGroup grouping=>element "div" (ControlContent.board_group_attributes grouping) [] empty children
 |S.MovableCard _ _=>DOM.Text ""
 |S.InteractiveNode c=>
 let properties:=IP.component_properties c in
 let tag:=Vocabulary.component_tag(Expand.description properties) in
 let motion:=Expand.property_text "motion" properties in
 let common:=[("data-interactive-component",tag);
 ("data-interactive-key",key);("data-interactive-transition",Expand.property_text "transition" properties)] in
 let children:=if String.eqb tag "resource-view"
   then interactive_status env activity (String.append key "/@stale") "data-interactive-stale" "连接已断开，显示上次同步状态"::children
   else children in
 let row_attributes:=if String.eqb tag "row-layout" then
  let row_children:=S.node_children value in
  let row_action child:=match S.node_meaning child with
   |S.InteractiveNode component=>match IP.component_binding component with
     |Expand.ActionLink action _=>Some action|_=>None end
   |_=>None end in
  let all_actions accept:=match row_children with
   |_::_::_=>forallb (fun child=>match row_action child with Some action=>accept action|None=>false end) row_children
   |_=>false end in
  let animated:=existsb (fun child=>match S.node_meaning child with
  |S.InteractiveNode component=>let props:=IP.component_properties component in
    let effect:=Expand.property_text "motion" props in
    String.eqb effect "pulse" || String.eqb effect "spin" ||
    String.eqb (Expand.property_text "transition" props) "status"
  |_=>false end) row_children in
  if animated then [("data-native-responsive-row",key);("data-native-equal-columns","");("data-native-row-direction","column")]
  else if all_actions (fun action=>match action with State.Copy _ | State.Draft _ | State.Navigate _=>true|_=>false end)
   then [("data-interactive-action-group","utilities")]
  else ("data-native-responsive-row",key)::
   (match row_children with first::_=>match row_action first with
    |Some (State.Assign target _)=>
      if all_actions (fun action=>match action with State.Assign other _=>String.eqb target other|_=>false end)
      then [("data-interactive-action-group","adjustments")] else []
    |_=>[] end|[]=>[] end)
  else [] in
 let native:=element (role_tag role)
 (common ++ row_attributes) [] empty children in
 if String.eqb motion "spin" then
 DOM.Element (String.append key "/motion") "div" [("data-interactive-motion",motion)]
 [("display","flex");("flex-direction","row");("gap","6px");("align-items","center");("min-inline-size","0")]
 [] empty (glyph "spinner"++[native])
 else match native with DOM.Element key tag attrs styles events metadata children=>
 DOM.Element key tag (("data-interactive-motion",motion)::attrs) styles events metadata children|other=>other end
 |S.InteractiveTable table=>DOM.Element key "table" attrs (styles++table_properties) [] empty
 [DOM.Element (key++"/caption")%string "caption" [] [] [] empty [DOM.Text(IP.table_caption table)];
 DOM.Element (key++"/head")%string "thead" [] [] [] empty [DOM.Element "" "tr" [] [] [] empty
 (map(fun column=>let identity:=IP.column_key key column in
 let order:=IP.column_order column in
 let heading:=DOM.Text(IP.column_heading column) in
 DOM.Element identity "th"
 ([("scope","col");("aria-sort",match order with None=>"none"|Some true=>"descending"|Some false=>"ascending" end)]++
  if IP.column_numeric column then [("data-numeric-cell","")] else []) table_cell_properties [] empty
 (match IP.column_sort column with None=>[heading]|Some _=>
 let indicator:=glyph(match order with None=>"chevrons-up-down"|Some true=>"arrow-down"|Some false=>"arrow-up" end) in
 [DOM.Element (identity++"/control")%string "button" ([("type","button");("data-prefix-action","true")]++disabled(IP.column_enabled column))
 (NativeAppearance.role_properties env Roles.Button) [event identity generation "click" "activate" Gesture.Press] empty
 (if IP.column_numeric column then indicator++[heading] else heading::indicator)]end)) (IP.table_columns table))];
 DOM.Element (key++"/body")%string "tbody" [] [] [] empty
 (map(fun row=>let row_key:=NavigationIdentity.key_part key(IP.row_identity row) in
  DOM.Element row_key "tr" [] [] [] empty
   (map(fun '(column,cell)=>DOM.Element(IP.column_key row_key column)"td"
     (if IP.cell_numeric cell then [("data-numeric-cell","")] else [])
     table_cell_properties [] empty [DOM.Text(IP.cell_text cell)])
    (combine(IP.table_columns table)(IP.row_values row))))(IP.table_rows table))]
 |S.TaskHistoryCard card expanded action=>task_history_element key generation attrs card expanded action children
 |S.ActivityContent expanded audit=>element "section" [("data-expanded",flag expanded)] [] empty
 (children ++ if expanded then map(fun face=>
 let face_key:=String.append key (String.append "/audit/" (text_number(Audit.face_occurrence face))) in
 let source:=Audit.face_source face in
 let titled:=match Audit.face_kind face with
  |Audit.Diagnostic=>negb (String.eqb label (Audit.face_title face))
  |_=>true end in
 let body:=match Audit.approval_fields source with
 |Some fields=>
   [DOM.Element "" "dl" [("data-approval-history-fields","")] [] [] empty
    (flat_map (fun '(caption,value)=>
      [DOM.Element "" "dt" [] [] [] empty [DOM.Text caption];
       DOM.Element "" "dd" [] [] [] empty [DOM.Text value]]) fields);
    DOM.Element (face_key++"/source") "details" [("data-approval-history-source","")] [] [] empty
     [DOM.Element "" "summary" [] [] [] empty [DOM.Text "查看原始审批记录"];
      DOM.Element "" "pre" [] [] [] empty [DOM.Text(TextJson.render_json source)]]]
 |None=>[physical_markdown Typography.Support NativeAppearance.PublishedMarkdown (String.append face_key "/@physical-markdown") ""
   (Audit.detail source) true (JObject [])] end in
 DOM.Element face_key "section" [] [] [] empty
 ((if titled then [DOM.Element "" "h4" [] [] [] empty [DOM.Text(Audit.face_title face)]] else [])++body))audit else [])
 |S.SummaryList=>element "ul" [("role","list")]
 [] empty (map(fun child=>DOM.Element "" "li" [] [] [] empty [child])children)
 |S.SkillSuggestions field expanded active=>DOM.Element key "div"
 (attrs++[("role","listbox");("data-anchor",field)]++if expanded then[]else[("hidden","")])
 (styles++[("position","fixed");("position-try-fallbacks","flip-block");
 ("left","anchor(left, 16px)");("bottom","anchor(top, 96px)");("margin-bottom","6px");
 ("inline-size","anchor-size(width, min(32rem, calc(100vw - 32px)))");
 ("max-inline-size","calc(100vw - 24px)");("max-block-size","min(18rem, 45vh)");
 ("overflow-y","auto");("padding","4px");("z-index","1000");
 ("border","1px solid var(--color-token-border-light)");("border-radius","10px");
 ("background","var(--color-token-main-surface-primary)");("color","var(--color-token-text-primary)");
 ("box-shadow","0 6px 24px #0002")]) [] empty children
 |S.SkillSuggestion selected action=>DOM.Element key "button"
 (attrs++[("type","button");("role","option");("tabindex","-1");
 ("aria-selected",flag selected);("data-retain-focus","true");("data-reveal-on-layout",flag selected)]++control_attributes false action)
 (styles++[("display","flex");("flex-direction","column");("gap","2px");("inline-size","100%");
 ("padding","8px 12px");("text-align","left");("border","0");("border-radius","6px");
 ("background",if selected then "var(--color-token-main-surface-tertiary)"else"transparent");("cursor","pointer")])
 [event key generation "click" "activate" Gesture.Press] empty children
 |S.DecisionGroup _ decision=>element "section"
   ([("role","radiogroup");("data-decision-field",UX.subject_name(UX.decision_subject decision));
    ("aria-labelledby",group_heading_keys key(S.node_children value))]++
    match descriptions(S.node_children value) with
    |""=>[]|description=>[("aria-describedby",description)]end) [] empty
   (grouped_content env activity key(UX.decision_question decision)false(S.node_children value)children)
 |S.ChoiceGroup=>element "section" [("role","radiogroup")] [] empty children
 |S.PageContext conversation=>element (role_tag role) [("data-view",match conversation with Some v=>NavigationIdentity.task_view_scope v|None=>"" end)] [] empty children
 |S.ProjectGroup project selected expanded=>element (role_tag role) [("data-project-id",text_number project);("data-expanded",flag expanded)] [] empty children
 |S.TaskRow task status _ selected=>
 let paired:=combine(S.node_children value)children in
 let nested (pair:S.node A*DOM.node):=match S.node_meaning(fst pair)with S.TaskChildren _=>true|_=>false end in
 let disclosure:=existsb(fun child=>match S.node_meaning child with
   S.PanelToggle _ _=>true|_=>false end)(S.node_children value) in
 let row_control (pair:S.node A*DOM.node):=match S.node_role(fst pair),snd pair with
  |Roles.NavigationEntry _,DOM.Element button_key "button" attrs styles events metadata content=>
   if disclosure then snd pair else
   let marker:=DOM.Element (key++"/marker")%string "span"
     [("data-task-marker","");("aria-hidden","true")] [] [] empty [] in
   DOM.Element button_key "button" attrs styles events metadata (marker::content)
  |_,_=>snd pair end in
 let row:=DOM.Element (task_row_native_key key) "div"
   [("data-task-tree-row","");("data-task-status",status);("data-reveal-on-layout",flag selected)]
   [("display","flex");("align-items","center");("min-inline-size","0")] [] empty
   (map row_control (filter(fun pair=>negb(nested pair))paired)) in
 element "div" [("data-task-id",text_number task);("data-task-tree-entry","")] [] empty
 (row::map snd(filter nested paired))
 |S.ObjectGroup object=>element "section"
   [("aria-labelledby",group_heading_keys key(S.node_children value))][]empty
   (grouped_content env activity key label true(S.node_children value)children)
 |S.WorkspaceCollection _ _=>element "section"
   ([("tabindex","-1")] ++
    if String.eqb label "" then [] else [("aria-labelledby",group_heading_keys key(S.node_children value))])[]empty
   (grouped_content env activity key label false(S.node_children value)children)
 |S.BoardLane stage count=>element (role_tag role)
   [("data-board-stage",stage);("data-drop-target",key);
    ("aria-label",(label++"，"++text_number count++" 张卡片")%string)] [] empty children
 |S.CardArchive count=>element (role_tag role) [("data-card-archive",text_number count);("data-drop-target",key)] [] empty children
 |S.TaskChildren task=>element "div"[("role","group");("aria-label",label);("data-task-parent",text_number task);("data-task-branches","")][]empty children
 |S.EditorOptions required=>DOM.Element key "details"
   (attrs++[("data-editor-options","")]++(if required then [("data-editor-options-required","")]else[]))
   [("min-inline-size","0")] [] empty
   [DOM.Element (key++"/summary")%string "summary" (if required then [("inert","")]else[]) [] [] empty [DOM.Text label];
    DOM.Element (key++"/body")%string "div" [("data-editor-options-body","")]
      [] [] empty children]
 |S.ContentDisclosure=>
   let '(summary, body) :=
     if String.eqb (S.semantic_key value) "workflow-exit-result" then
       (firstn 2 children, skipn 2 children)
     else if String.eqb (S.semantic_key value) "directory-path" then
       ([ControlContent.single_line_span "" (ControlContent.single_line_attributes label)
         ControlContent.single_line_properties label], children)
     else ([DOM.Text label], children) in
   DOM.Element key "details" (attrs++[("data-content-disclosure","")]) styles [] empty
     (DOM.Element (key++"/summary")%string "summary" [] [] [] empty summary::body)
 |S.WorkflowWorkspace targets=>
   let canvas:=(key++"/viewport")%string in
   let '(toolbars, graphs):=match children with first::rest=>([first],rest)|[]=>([],[]) end in
   let control action caption title := DOM.Element (key++"/zoom/"++action)%string "button"
      [("type","button");("data-workflow-zoom",action);("aria-label",title);("title",title)] [] [] empty [DOM.Text caption] in
   let node_name_panel panel attributes := DOM.Element panel "div"
     (attributes++[("role","region");("aria-label","完整节点名称");("tabindex","-1")]) [] [] empty
     [DOM.Element (panel++"/name")%string "span" [("data-workflow-full-name","")] [] [] empty [];
      DOM.Element (panel++"/close")%string "button" [("type","button");("data-workflow-close-name","");
        ("aria-label","关闭完整节点名称")] [] [] empty (glyph "close-cross")] in
   element "div" [("data-workflow-workspace","")] [] empty
    [DOM.Element (key++"/controls")%string "div" [("data-workflow-viewport-controls","")] [] [] empty
       [DOM.Element (key++"/selector")%string "div" [("data-workflow-selection","")] [] [] empty
         [DOM.Element (key++"/selected-name")%string "span"
           [("data-workflow-selected-name","");("data-overflow-label","");("aria-hidden","true")]
           [] [] empty (ControlContent.single_line_content []);
          DOM.Element (key++"/target")%string "select" [("data-workflow-target","");("aria-label","定位工作流")] [] [] empty
           (map (fun '(target,name)=>DOM.Element (key++"/target/"++target)%string "option"
              [("value",target)] [] [] empty [DOM.Text name]) targets)];
        control "out" "−" "缩小画布"; control "in" "+" "放大画布"; control "fit" "适应画布" "适应工作流";
        control "all" "全部工作流" "查看所有工作流";
        control "actions" "操作" "显示工作流操作";
        control "list" "节点与连线" "节点与连线";
        control "diagram" "画布" "返回工作流画布"];
     DOM.Element (key++"/actions")%string "div" [("data-workflow-actions","")] [] [] empty
       (control "reading-actions" "工作流操作" "工作流操作" :: toolbars);
     node_name_panel (key++"/node-name")%string [("data-workflow-node-detail","")];
     DOM.Element canvas "div" [("data-workflow-canvas","");("role","region");("aria-label",label);("tabindex","0")]
       [] [] empty [DOM.Element (canvas++"/plane")%string "div" [("data-workflow-plane","")] [] [] empty
         (map (fun '((target,name), graph)=>
          DOM.Element (canvas++"/tile/"++target)%string "div" [("data-workflow-tile",target)] [] [] empty
           [DOM.Element (canvas++"/overview/"++target)%string "button" [("type","button");("data-workflow-open",target)]
             [] [] empty [ControlContent.single_line_span "" (ControlContent.single_line_attributes name) [] name];
            DOM.Element (canvas++"/preview-body/"++target)%string "div" [("data-workflow-preview-body","")] [] [] empty [graph];
            node_name_panel (canvas++"/node-name/"++target)%string [("data-workflow-preview-detail","")]])
          (combine targets graphs))]]
 |S.WorkflowEditorJump targets=>
   DOM.Element (key++"/anchor")%string "div" [("data-workflow-editor-anchor","")] [] [] empty
     [element "select" [("data-workflow-editor-jump","")] [] empty
       (DOM.Element (key++"/placeholder")%string "option" [("value","")] [] [] empty [DOM.Text label] ::
        map (fun '(target,name)=>DOM.Element (key++"/"++target)%string "option"
          [("value",target)] [] [] empty [DOM.Text name]) targets)]
 |S.WorkflowRelationshipLink target=>
   element "button" [("type","button");("data-workflow-relationship-link",target)] [] empty
     ([DOM.Element "" "span" [] [] [] empty [DOM.Text label]] ++ glyph "chevron-right")%list
 |S.Region=>if voice_disclosure then
   DOM.Element key "details" (attrs++[("data-voice-controls","")])
     [("min-inline-size","0")] [] empty
    [DOM.Element (key++"/summary")%string "summary" [("aria-label",label);("title",label)] [] [] empty (artwork "microphone");
      DOM.Element (key++"/controls")%string "div" [("data-voice-controls-body","")]
       (styles++[("flex-wrap","wrap");("block-size","auto")]) [] empty children]
  else if String.eqb (S.semantic_key value) "workflow-relationship" then
   element "section" [("data-workflow-relationship-node",key);("tabindex","-1")] [] empty children
  else if String.eqb (S.semantic_key value) "workflow-disconnected-tasks" then
   element "div" [] [] empty (children ++
     [DOM.Element (key++"/show-connections")%string "button"
       [("type","button");("data-workflow-show-connections","")] [] [] empty [DOM.Text "去添加连线"]])%list
  else if String.eqb(S.semantic_key value)"composer/accessories" then
   element (role_tag role) [] [] empty
    (children ++ [DOM.Element (key++"/draft-size")%string "label" [("data-draft-expansion","")] [] [] empty
     [DOM.Element (key++"/draft-size/input")%string "input"
       [("type","checkbox");("role","switch");("aria-label","展开草稿")] [] [] empty [];
      DOM.Element (key++"/draft-size/expand")%string "span" [("aria-hidden","true")] [] [] empty [DOM.Text "展开草稿"];
      DOM.Element (key++"/draft-size/contract")%string "span" [("aria-hidden","true")] [] [] empty [DOM.Text "收起草稿"]]])%list
  else element (if String.eqb(S.semantic_key value)"choice-consequences" then "span" else role_tag role)
   (if String.eqb (S.semantic_key value) "project-directory-input" &&
       existsb (fun child=>String.eqb (S.semantic_key child) "unadded-directory") (S.node_children value)
    then [("data-reveal-on-layout","true")] else []) [] empty children
 |S.ActivityRow _|S.WorkspaceMember _ _ _
 |S.ActionExplanation _ _|S.ProjectChooser _|S.DirectoryRow _ _
 |S.ContextSummary _=>element (role_tag role) [] [] empty children
 |S.CardContent face=>
 let movement:=card_movement(S.node_children value)in
 let movable:=match movement with Some _=>true|None=>false end in
 let text part value:=DOM.Element (key++"/"++part)%string "span" [("data-card-field",part)]
 (NativeAppearance.information_properties env false Information.Description) [] empty [DOM.Text value]in
 let optional part value:=if String.eqb value ""then[]else[text part value]in
 let row part (responsive:bool) content:=DOM.Element(key++"/"++part)%string "div"
 ([("data-card-row",part)]++if responsive then[("data-native-responsive-row",(key++"/"++part)%string)]else[])
 (Layout.row_properties(if responsive then Layout.Vertical else Layout.Horizontal)++[("gap",Typography.px(Typography.scaled(Layout.root_font_size_milli env)12));("min-inline-size","0")]) [] empty content in
 let paired:=combine(S.node_children value)children in
 let opened:=card_part describe false paired in
 let slot name:=map snd (filter(fun pair=>String.eqb(S.semantic_key(fst pair))name)paired)in
 let conversation:=slot "card/conversation" in
 let grip:=if movable then
   [DOM.Element (key++"/grip")%string "span" [("data-card-grip","");("title","拖动卡片");("aria-hidden","true")]
     [] [] empty (glyph "grip")] else [] in
 let labels:=Model.card_labels face in
 let remaining:=List.length (skipn 3 labels) in
 let context:=optional "project"(Model.card_project face)++
   map(fun label=>DOM.Element "" "span" [] (NativeAppearance.information_properties env false Information.Description) [] empty [DOM.Text label])(firstn 3 labels)++
   (match remaining with 0=>[]|_=>[text "more-labels" ("另有 "++show_natural (N.of_nat remaining)++" 个标签")%string]end)in
 DOM.Element key "article" (attrs++[("data-card-id",text_number(Model.card_identity face));("data-card-title",Model.card_title face);
 ("draggable",flag movable);("data-drop-target",key)]) styles [] (card_drag generation movement)
 ([row "actions" false [DOM.Element(key++"/open-group")%string "div" [][("flex","1");("min-inline-size","0")][]empty
 (match opened with []=>[DOM.Text(Model.card_title face)]|_=>opened end);
 row "more-group" false(card_part describe true paired)];
 row "metadata" false
 ([text "reference"(Model.card_reference face)]++optional "updated"(Model.card_updated face)++grip++
 (match Model.card_priority face with Selvedge.Features.Domain.NoPriority=>[]
  |priority=>[text "priority"(Selvedge.Features.Domain.priority_label priority)]end)++
 (if Model.card_pinned face then[text "pinned" "置顶"]else[])++
 optional "owner"(Model.card_owner face)++slot "card/activity")]++
 optional "description"(Model.card_description face)++
 (match context with []=>[]|_=>[row "context" true context]end)++
 (match conversation with []=>[]|_=>[row "conversation" false conversation]end))
 end.
Fixpoint compile_node {A} (describe:A->C.purpose) env generation inherited_area activity (source:S.meaning A) view component (value:S.node A) : DOM.node :=
 compile_element describe env generation inherited_area activity source view component value
  (map (compile_node describe env generation
    (area_for inherited_area (S.node_role value) (S.node_meaning value))
    (match S.node_meaning value with S.ActivityGroup _ _ _ _|S.ActivityRow _=>true|_=>activity end)
    (source_context source (S.node_meaning value))
    (match S.node_meaning value with S.PageContext current=>current|_=>view end)
    (component_context component (S.node_meaning value))) (S.node_children value)).
Fixpoint target_updates {A} view (value:S.node A) : list DOM.target_update :=
 let current_view:=match S.node_meaning value with S.PageContext current=>current|_=>view end in
 let children:=flat_map (target_updates current_view) (S.node_children value) in
 match S.node_meaning value with
 |S.SkillSuggestions field expanded active=>DOM.UpdateTarget field
 [("role","combobox");("aria-expanded",flag expanded);("aria-autocomplete","list");("aria-haspopup","listbox");
 ("aria-controls",if expanded then S.node_key value else "");
 ("aria-activedescendant",if expanded then match active with Some key=>key|None=>""end else "")] []::children
 |S.InteractiveRegion policy=>
 DOM.UpdateTarget (Observation.physical_target current_view (DocumentPublication.target_key (DocumentPublication.fence_identity policy) DocumentPublication.Source))
 [] (DocumentPublication.source_properties policy)::
 DOM.UpdateTarget (Observation.physical_target current_view (DocumentPublication.target_key (DocumentPublication.fence_identity policy) DocumentPublication.Frame))
 (DocumentPublication.frame_attributes policy)
 (DocumentPublication.frame_properties policy)::children
 |_=>children end.
Definition surface_scopes {A}(values:list(S.node A)) : list Focus.scope :=
 Focus.Document::flat_map(fun node=>match S.node_meaning node with
 |S.LayerRegion behavior|S.NavigationRegion _ behavior|S.ActivityGroup _ _ _ behavior=>
 if Model.modal_layer behavior then [Focus.Temporary (S.node_key node)
 (Model.layer_initial_attention behavior) (Model.layer_return_attention behavior)
 (Model.layer_fallback_attention behavior) (Some(Model.layer_occurrence behavior))]else[]
 |_=>[]end)values.
Definition is_navigation {A}(value:S.node A) :=
 match S.node_role value with Roles.Navigation|Roles.GlobalNavigation true=>true|_=>false end.
Definition is_header {A}(value:S.node A) := match S.node_role value with Roles.CompactHeader=>true|_=>false end.
Definition beside_layer {A}(value:S.node A) := match S.node_meaning value with
 |S.LayerRegion behavior|S.NavigationRegion _ behavior|S.ActivityGroup _ _ _ behavior=>negb(Model.modal_layer behavior)|_=>false end.
Definition beside_key {A} (surface:S.surface A) := String.append (S.workspace_key surface) "/beside".

Definition compile_document {A} (describe:A->C.purpose) env generation (surface:S.surface A) : DOM.document :=
 let all:=S.base surface ++ S.overlays surface in
 let compile:=compile_node describe env generation OutsideArea false S.Region None None in
 let base:=S.base surface in
 let headers:=filter is_header base in
 let navigation:=filter is_navigation base in
 let main:=filter(fun value=>negb(is_header value || is_navigation value))base in
 let beside:=filter beside_layer (S.overlays surface) in
 let layers:=filter(fun value=>negb(beside_layer value))(S.overlays surface) in
 let theme:=NativeAppearance.theme_name (S.surface_appearance surface) (Layout.system_dark env) in
 DOM.Document
 (DOM.Element "selvedge" "div" [("data-selvedge-root","true")]
 (NativeAppearance.root_properties env ++ [("display","flex");("flex-direction","row");("block-size","100%");("min-block-size","0")]) [] empty
 [DOM.Element (S.workspace_key surface) "div" [("data-measure-region","workspace")]
 [("display","flex");("flex-direction","column");("flex","1");("min-inline-size","0");("min-block-size","0")] [] empty
 (map compile headers ++ [DOM.Element "workspace-body" "div" []
 [("display","flex");("flex-direction","row");("flex","1");("min-inline-size","0");("min-block-size","0")] [] empty
 (map compile navigation ++ [DOM.Element "main-layout" "div" [("data-measure-region","main")]
 [("display","flex");("flex-direction","row");("flex","1");("min-inline-size","0");("min-block-size","0")]
 [] empty (map compile main ++ [DOM.Element (beside_key surface) "div" []
 [("display","contents")] [] empty (map compile beside)])])]);
 DOM.Element (String.append(S.workspace_key surface)"/overlays") "div" [("data-layer-stack","true")]
 [] [] empty (map compile layers)])
 "Selvedge" generation false
 (DOM.UpdateTarget "@document/root" [("data-theme",theme)] (NativeAppearance.document_properties env theme)::
  flat_map (target_updates None) all) (surface_scopes(S.modal_nodes surface)).
Definition recovery root generation reason : DOM.document := DOM.Document
 (DOM.Element "@browser/utility" "section"[("role","alert");("aria-label","无法显示界面")]
 (Typography.properties root Typography.Body Typography.Regular++
 [("display","flex");("flex-direction","column");("gap","12px");("padding","16px");
 ("block-size","100dvh");("overflow-y","auto");("min-inline-size","0");
 ("overflow-wrap","anywhere");
 ("color","var(--color-token-text-primary)");("background","var(--color-token-bg-primary)")]) [] empty
 [DOM.Element "@browser/utility/message" "p"[][][]empty[DOM.Text "无法显示界面。请重试。"];
 DOM.Element "@browser/utility/retry" "button"
 [("type","button");("aria-label","重试显示");("title","重试显示")]
 [("display","inline-flex");("align-items","center");("justify-content","center");
  ("min-inline-size","32px");("min-block-size","32px");("flex","none");("align-self","flex-start")]
 [DOM.Binding "click" "retry_render" DOM.RetryRendering] empty[DOM.Text "重试显示"];
 DOM.Element "@browser/utility/diagnostic" "details"[][][]empty
  [DOM.Element "@browser/utility/summary" "summary"[][][]empty[DOM.Text "错误详情"];
   DOM.Text reason]])
 "Selvedge" generation true [] [].
