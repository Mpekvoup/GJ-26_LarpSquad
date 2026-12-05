extends CanvasLayer
## Реплики Dungeon Master'а сверху экрана с эффектом печатной машинки:
## жирный текст капсом без плашки, под ним стрелка, которая показывает на DM.
##   play(lines) — разговор: клик / пробел / Enter — допечатать или следующая реплика,
##                 Esc — пропустить весь разговор. В конце сигнал finished.
##   say(text)   — короткое замечание во время игры: печатается, висит и само гаснет.
##                 Если что-то уже показывается, встаёт в очередь.
## Текст вступления редактируется в инспекторе (intro_lines).

signal finished

enum Mode { IDLE, TALK, SAY }

@export var speaker := "Dungeon Master"
## Вступительный разговор (HexBoard запускает его после пролёта камеры).
@export_multiline var intro_lines: PackedStringArray = [
	"This is my table.",
	"Find the way down. The weathervane points to it, or to gold if you click it.",
	"Play your cards wisely. Let us begin.",
]
@export var chars_per_second := 40.0
@export var text_color := Color(1.0, 0.43, 0.16)
@export var font_size := 36
## Свой шрифт (.ttf / .otf). Пусто — системный жирный шрифт с засечками из Windows.
@export var font: Font
## Кто говорит — на него показывает стрелка (маска DM на столе).
@export var speaker_target: Node3D
## Голос DM: звучит, пока печатается реплика (клип зациклен, каждый раз с нового места).
@export var voice: AudioStream = preload("res://assets/audio/u_kd8rp665k9-sans-voice-298734.mp3")
@export var voice_pitch := 0.4
@export var voice_volume_db := -4.0

var _panel: VBoxContainer
var _text: Label
var _arrow: Node2D
var _hint: Label
var _mode := Mode.IDLE
var _lines: Array[String] = []
var _says: Array = []      ## [text, hold]
var _typing := false
var _shown := 0.0
var _hold := 0.0
var _fade: Tween
var _voice: AudioStreamPlayer
var _voice_tw: Tween


func _ready() -> void:
	layer = 20
	_build()
	_voice = AudioStreamPlayer.new()
	_voice.stream = voice
	_voice.pitch_scale = voice_pitch
	_voice.volume_db = voice_volume_db
	add_child(_voice)
	_panel.hide()
	get_viewport().size_changed.connect(_layout)


func is_talking() -> bool:
	return _mode == Mode.TALK


func play(lines: PackedStringArray) -> void:
	_lines.clear()
	for l in lines:
		_lines.append(l)
	_mode = Mode.TALK
	_next_line()


func say(text: String, hold := 2.6) -> void:
	if _mode == Mode.IDLE:
		_start_say(text, hold)
	else:
		_says.append([text, hold])
		# Не копим длинный хвост старых сообщений.
		while _says.size() > 3:
			_says.pop_front()


func _next_line() -> void:
	if _lines.is_empty():
		_mode = Mode.IDLE
		_panel.hide()
		finished.emit()
		if not _says.is_empty():
			var s: Array = _says.pop_front()
			_start_say(s[0], s[1])
		return
	_type(_lines.pop_front())


func _start_say(text: String, hold: float) -> void:
	_mode = Mode.SAY
	_hold = hold
	_type(text)


func _type(text: String) -> void:
	if _fade:
		_fade.kill()
	_panel.modulate.a = 1.0
	_panel.show()
	_text.text = text.to_upper()
	_text.visible_characters = 0
	_shown = 0.0
	_typing = true
	_voice_start()
	_hint.modulate.a = 0.0
	_layout()
	_layout.call_deferred()


func _finish_typing() -> void:
	_typing = false
	_text.visible_characters = -1
	_voice_stop()


## Голос: с случайного места клипа, чуть разная высота — реплики звучат по-разному.
func _voice_start() -> void:
	if _voice == null or _voice.stream == null:
		return
	if _voice_tw:
		_voice_tw.kill()
	_voice.volume_db = voice_volume_db
	_voice.pitch_scale = voice_pitch * randf_range(0.95, 1.05)
	_voice.play(randf() * maxf(0.0, _voice.stream.get_length() - 0.5))


func _voice_stop() -> void:
	if _voice == null or not _voice.playing:
		return
	if _voice_tw:
		_voice_tw.kill()
	_voice_tw = create_tween()
	_voice_tw.tween_property(_voice, "volume_db", -40.0, 0.12)
	_voice_tw.tween_callback(_voice.stop)


func _end_say() -> void:
	_mode = Mode.IDLE
	if not _says.is_empty():
		var s: Array = _says.pop_front()
		_start_say(s[0], s[1])
		return
	_fade = create_tween()
	_fade.tween_property(_panel, "modulate:a", 0.0, 0.5)
	_fade.tween_callback(_panel.hide)


func _process(delta: float) -> void:
	if _typing:
		_shown += delta * chars_per_second
		var total := _text.get_total_character_count()
		_text.visible_characters = mini(int(_shown), total)
		if int(_shown) >= total:
			_finish_typing()
	elif _mode == Mode.SAY:
		_hold -= delta
		if _hold <= 0.0:
			_end_say()
	if _mode == Mode.TALK and not _typing:
		_hint.modulate.a = 0.45 + 0.35 * sin(Time.get_ticks_msec() / 220.0)
	if _panel.visible:
		_aim_arrow()


func _input(event: InputEvent) -> void:
	if _mode != Mode.TALK:
		return
	var skip: bool = event is InputEventKey and event.pressed and not event.echo \
		and event.keycode == KEY_ESCAPE
	var advance: bool = (event is InputEventMouseButton and event.pressed \
		and event.button_index == MOUSE_BUTTON_LEFT) \
		or (event is InputEventKey and event.pressed and not event.echo \
		and event.keycode in [KEY_SPACE, KEY_ENTER, KEY_KP_ENTER])
	if not (skip or advance):
		return
	get_viewport().set_input_as_handled()
	if skip:
		_lines.clear()
		_typing = false
		_voice_stop()
		_next_line()
	elif _typing:
		_finish_typing()
	else:
		_next_line()


# ---------------------------------------------------------------- вид

func _build() -> void:
	if font == null:
		var sf := SystemFont.new()
		# Шрифты из стандартной поставки Windows 10 — ничего ставить не нужно.
		sf.font_names = PackedStringArray(["Palatino Linotype", "Constantia", "Georgia", "Times New Roman", "serif"])
		sf.font_weight = 700
		font = sf

	_panel = VBoxContainer.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_theme_constant_override("separation", 0)
	add_child(_panel)

	_text = _label("", font_size, text_color, 12)
	_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Раскладка строк считается по всему тексту сразу — при печати ничего не прыгает.
	_text.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
	_panel.add_child(_text)

	_hint = _label("CLICK ▸     ESC — SKIP", 16, Color(1.0, 0.8, 0.62), 4)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.modulate.a = 0.0
	_panel.add_child(_hint)

	# Стрелка-«хвостик» реплики: треугольник остриём вниз (+Y) с чёрной обводкой.
	_arrow = Node2D.new()
	_panel.add_child(_arrow)
	var outline := Polygon2D.new()
	outline.polygon = PackedVector2Array([Vector2(-15, -4), Vector2(15, -4), Vector2(0, 22)])
	outline.color = Color.BLACK
	_arrow.add_child(outline)
	var fill := Polygon2D.new()
	fill.polygon = PackedVector2Array([Vector2(-10, -1), Vector2(10, -1), Vector2(0, 16)])
	fill.color = text_color
	_arrow.add_child(fill)


func _label(text: String, size: int, color: Color, outline: int) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", outline)
	return l


func _layout() -> void:
	if _panel == null:
		return
	var view := get_viewport().get_visible_rect().size
	var width := minf(1100.0, view.x - 40.0)
	_text.custom_minimum_size.x = width
	_panel.size = Vector2(width, 0)
	_panel.position = Vector2((view.x - width) / 2.0, 12.0)


## Стрелка под текстом поворачивается к маске DM и слегка покачивается.
func _aim_arrow() -> void:
	var base := Vector2(_panel.size.x / 2.0, _panel.size.y + 6.0)
	var bob := sin(Time.get_ticks_msec() / 180.0) * 3.0
	var angle := 0.0
	var cam := get_viewport().get_camera_3d()
	if speaker_target and cam:
		var p := _target_point()
		if not cam.is_position_behind(p):
			var dir := cam.unproject_position(p) - (_panel.position + base)
			# Остриё смотрит вниз (+Y), поэтому угол отсчитываем от вертикали.
			angle = clampf(atan2(-dir.x, dir.y), -1.2, 1.2)
	_arrow.rotation = angle
	_arrow.position = base + Vector2(-sin(angle), cos(angle)) * bob


func _target_point() -> Vector3:
	var box := AABB()
	var first := true
	for m in speaker_target.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = m.global_transform * m.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return speaker_target.global_position if first else box.get_center()
