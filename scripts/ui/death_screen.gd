extends CanvasLayer
## Экран смерти.
##
## show_death(cause, stats): экран медленно темнеет с красными краями,
## «YOU DIED» проявляется из крупного размытого в чёткий и вздрагивает,
## под ним — кто убил и по очереди строки статистики, потом кнопки
## TRY AGAIN (перезапуск) и MAIN MENU. Пробел / Enter — тоже «заново».

const MENU_SCENE := "res://StsartMenu/start.tscn"
const Sfx = preload("res://scripts/game/sfx.gd")
const COL_RED := Color(0.75, 0.06, 0.04)
const COL_TEXT := Color(0.92, 0.85, 0.75)

var font: Font
var _bg: ColorRect
var _edge: ColorRect
var _title: Label
var _cause: Label
var _stats: VBoxContainer
var _buttons: HBoxContainer
var _fade: ColorRect
var _ready_input := false
var _leaving := false


func _ready() -> void:
	layer = 55
	visible = false
	if font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["Palatino Linotype", "Constantia", "Georgia", "Times New Roman", "serif"])
		sf.font_weight = 700
		font = sf

	_bg = ColorRect.new()
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg.color = Color(0.02, 0.0, 0.0, 0.0)
	_bg.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_bg)

	# Красные края: та же виньетка, что при ударе, только постоянная.
	_edge = ColorRect.new()
	_edge.set_anchors_preset(Control.PRESET_FULL_RECT)
	_edge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vm := ShaderMaterial.new()
	vm.shader = preload("res://shaders/hit_vignette.gdshader")
	vm.set_shader_parameter("low", 0.0)
	vm.set_shader_parameter("hit", 0.0)
	_edge.material = vm
	add_child(_edge)

	var col := VBoxContainer.new()
	col.set_anchors_preset(Control.PRESET_FULL_RECT)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 14)
	add_child(col)

	_title = _label("YOU DIED", 110, COL_RED, 18)
	col.add_child(_title)
	_cause = _label("", 28, COL_TEXT, 8)
	col.add_child(_cause)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 18)
	col.add_child(spacer)

	_stats = VBoxContainer.new()
	_stats.alignment = BoxContainer.ALIGNMENT_CENTER
	_stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stats.add_theme_constant_override("separation", 4)
	col.add_child(_stats)

	var spacer2 := Control.new()
	spacer2.custom_minimum_size = Vector2(0, 26)
	col.add_child(spacer2)

	_buttons = HBoxContainer.new()
	_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	_buttons.add_theme_constant_override("separation", 28)
	col.add_child(_buttons)
	_buttons.add_child(_button("TRY AGAIN", _restart))
	_buttons.add_child(_button("MAIN MENU", _to_menu))
	_buttons.modulate.a = 0.0

	_fade = ColorRect.new()
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.color = Color(0, 0, 0, 0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_fade)


## stats — массив строк вида ["Depth reached", "2"].
func show_death(cause: String, stats: Array) -> void:
	visible = true
	Sfx.play("death")
	_cause.text = cause
	_cause.modulate.a = 0.0
	for c in _stats.get_children():
		c.queue_free()
	var rows: Array[Control] = []
	for s in stats:
		var row := _label("%s   %s" % [s[0], s[1]], 22, COL_TEXT.darkened(0.15), 6)
		row.modulate.a = 0.0
		_stats.add_child(row)
		rows.append(row)

	# Фон темнеет, края наливаются красным.
	var tw := create_tween().set_parallel(true)
	tw.tween_property(_bg, "color:a", 0.82, 1.4).set_trans(Tween.TRANS_SINE)
	tw.tween_method(func(v): _edge.material.set_shader_parameter("low", v), 0.0, 1.0, 1.4)

	# Заголовок: из огромного и прозрачного — в нормальный, с толчком.
	_title.modulate.a = 0.0
	await get_tree().process_frame
	_title.pivot_offset = _title.size / 2.0
	_title.scale = Vector2.ONE * 1.8
	var tt := create_tween()
	tt.tween_interval(0.5)
	tt.set_parallel(true)
	tt.tween_property(_title, "modulate:a", 1.0, 0.9)
	tt.tween_property(_title, "scale", Vector2.ONE * 0.96, 1.1).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tt.chain().tween_property(_title, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	await tt.finished

	create_tween().tween_property(_cause, "modulate:a", 1.0, 0.5)
	await get_tree().create_timer(0.35).timeout
	for i in rows.size():
		var r := rows[i]
		r.pivot_offset = r.size / 2.0
		r.scale = Vector2(1.0, 0.4)
		var rt := create_tween().set_parallel(true)
		rt.tween_property(r, "modulate:a", 1.0, 0.3)
		rt.tween_property(r, "scale", Vector2.ONE, 0.3).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		await get_tree().create_timer(0.18).timeout

	await get_tree().create_timer(0.3).timeout
	create_tween().tween_property(_buttons, "modulate:a", 1.0, 0.5)
	_ready_input = true
	# Заголовок медленно «дышит», пока игрок решает.
	var br := create_tween().set_loops()
	br.tween_property(_title, "modulate", Color(1.25, 1.0, 1.0), 1.4).set_trans(Tween.TRANS_SINE)
	br.tween_property(_title, "modulate", Color(0.8, 0.8, 0.8), 1.4).set_trans(Tween.TRANS_SINE)


func _input(event: InputEvent) -> void:
	if not visible or not _ready_input:
		return
	if event is InputEventKey and event.pressed and not event.echo \
			and event.keycode in [KEY_SPACE, KEY_ENTER, KEY_KP_ENTER]:
		get_viewport().set_input_as_handled()
		_restart()


func _restart() -> void:
	await _leave()
	get_tree().reload_current_scene()


func _to_menu() -> void:
	await _leave()
	if ResourceLoader.exists(MENU_SCENE):
		get_tree().change_scene_to_file(MENU_SCENE)
	else:
		get_tree().reload_current_scene()


func _leave() -> void:
	if _leaving:
		await get_tree().create_timer(10.0).timeout   # второй клик — ничего не делаем
		return
	_leaving = true
	_ready_input = false
	var tw := create_tween()
	tw.tween_property(_fade, "color:a", 1.0, 0.6).set_trans(Tween.TRANS_SINE)
	await tw.finished


func _label(text: String, size: int, color: Color, outline: int) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", outline)
	return l


func _button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(210, 52)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", font)
	b.add_theme_font_size_override("font_size", 22)
	b.add_theme_color_override("font_color", COL_TEXT)
	b.add_theme_color_override("font_hover_color", Color(1.0, 0.85, 0.5))
	for st in ["normal", "hover", "pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.08, 0.02, 0.02, 0.9) if st == "normal" else Color(0.22, 0.05, 0.03, 0.95)
		sb.border_color = Color(0.7, 0.2, 0.1) if st == "normal" else Color(1.0, 0.6, 0.3)
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(4)
		b.add_theme_stylebox_override(st, sb)
	b.pressed.connect(func(): Sfx.play("ui_click"))
	b.pressed.connect(cb)
	return b
