extends CanvasLayer
## Меню паузы в игре: кнопка MENU слева сверху или Esc.
##
## Игра встаёт на паузу (get_tree().paused), экран темнеет, сверху выезжает
## панель: RESUME, MAIN MENU (в стартовое меню), QUIT (выйти из игры сразу).
## Esc ещё раз / RESUME — назад в игру. Пока DM говорит, Esc пропускает его
## реплики (dm_dialogue.gd), а меню не открывается. После смерти меню не нужно —
## там свой экран.

const MENU_SCENE := "res://StsartMenu/start.tscn"
const Sfx = preload("res://scripts/game/sfx.gd")
const COL_TEXT := Color(0.92, 0.85, 0.75)
const COL_GOLD := Color(1.0, 0.78, 0.3)

## GameSession: чтобы не открывать меню после смерти героя.
var session: Node
var font: Font

var _open := false
var _leaving := false
var _button: Button
var _dim: ColorRect
var _panel: PanelContainer
var _fade: ColorRect


func _ready() -> void:
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS
	if font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["Palatino Linotype", "Constantia", "Georgia", "Times New Roman", "serif"])
		sf.font_weight = 700
		font = sf

	# Кнопка меню слева сверху (под счётчиком FPS).
	_button = _make_button("MENU", Vector2(120, 36), 16)
	_button.position = Vector2(12, 15)
	_button.pressed.connect(toggle)
	add_child(_button)

	_dim = ColorRect.new()
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.color = Color(0.0, 0.0, 0.0, 0.0)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_dim.visible = false
	add_child(_dim)

	_panel = PanelContainer.new()
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -170
	_panel.offset_right = 170
	_panel.offset_top = -170
	_panel.offset_bottom = 170
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.035, 0.025, 0.95)
	sb.border_color = Color(COL_GOLD, 0.7)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(25)
	_panel.add_theme_stylebox_override("panel", sb)
	_panel.visible = false
	add_child(_panel)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 14)
	_panel.add_child(col)
	var title := Label.new()
	title.text = "PAUSED"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", font)
	title.add_theme_font_size_override("font_size", 40)
	title.add_theme_color_override("font_color", COL_GOLD)
	title.add_theme_color_override("font_outline_color", Color.BLACK)
	title.add_theme_constant_override("outline_size", 10)
	col.add_child(title)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 6)
	col.add_child(gap)
	for spec in [["RESUME", toggle], ["MAIN MENU", _to_menu], ["QUIT", _quit]]:
		var b := _make_button(spec[0], Vector2(260, 52), 22)
		if spec[0] != "RESUME":
			b.pressed.connect(func(): Sfx.play("ui_click"))
		b.pressed.connect(spec[1])
		col.add_child(b)

	_fade = ColorRect.new()
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.color = Color(0, 0, 0, 0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_fade)


func _process(_delta: float) -> void:
	# После смерти кнопка меню не нужна (там свой экран с теми же кнопками).
	_button.visible = not _dead() and not _leaving


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		toggle()


func toggle() -> void:
	if _leaving or (_dead() and not _open):
		return
	_open = not _open
	get_tree().paused = _open
	Sfx.play("ui_open" if _open else "ui_close")
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
	if _open:
		_dim.visible = true
		_panel.visible = true
		_panel.pivot_offset = _panel.size / 2.0
		_panel.scale = Vector2.ONE * 0.85
		_panel.modulate.a = 0.0
		tw.tween_property(_dim, "color:a", 0.6, 0.2)
		tw.tween_property(_panel, "modulate:a", 1.0, 0.18)
		tw.tween_property(_panel, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	else:
		tw.tween_property(_dim, "color:a", 0.0, 0.15)
		tw.tween_property(_panel, "modulate:a", 0.0, 0.12)
		tw.tween_property(_panel, "scale", Vector2.ONE * 0.9, 0.12)
		tw.chain().tween_callback(func():
			if not _open:
				_dim.visible = false
				_panel.visible = false)


func _to_menu() -> void:
	if await _leave():
		get_tree().paused = false
		if ResourceLoader.exists(MENU_SCENE):
			get_tree().change_scene_to_file(MENU_SCENE)
		else:
			get_tree().reload_current_scene()


func _quit() -> void:
	get_tree().quit()


## Затемнение перед сменой сцены; false — уже уходим (повторный клик).
func _leave() -> bool:
	if _leaving:
		return false
	_leaving = true
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(_fade, "color:a", 1.0, 0.45).set_trans(Tween.TRANS_SINE)
	await tw.finished
	return true


func _dead() -> bool:
	return session != null and session.has_method("is_dead") and session.is_dead()


func _make_button(text: String, size: Vector2, font_size: int) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = size
	b.size = size
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", font)
	b.add_theme_font_size_override("font_size", font_size)
	b.add_theme_color_override("font_color", COL_TEXT)
	b.add_theme_color_override("font_hover_color", Color(1.0, 0.88, 0.55))
	b.add_theme_color_override("font_pressed_color", COL_GOLD)
	for st in ["normal", "hover", "pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.09, 0.05, 0.03, 0.85) if st == "normal" else Color(0.2, 0.11, 0.05, 0.95)
		sb.border_color = Color(COL_GOLD, 0.45) if st == "normal" else COL_GOLD
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(4)
		b.add_theme_stylebox_override(st, sb)
	return b
