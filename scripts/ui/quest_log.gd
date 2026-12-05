extends CanvasLayer
## Квесты уровня справа на экране — по врагам и сундукам, что стоят на доске.
##
## На старте уровня смотрит на доску: какие враги там есть (слизни, волки,
## гоблины), есть ли усиленные стаи и сколько сундуков — и выдаёт по квесту
## на каждое. Строки въезжают справа по очереди.
## Победа над стаей на арене / открытый сундук двигают счётчик (строка
## вздрагивает, цифра подпрыгивает). Квест выполнен: галочка, золотая вспышка,
## текст зачёркивается, всплывает «+ CARD», строка уезжает, остальные
## подтягиваются вверх. Награду выдаёт GameSession по сигналу quest_completed.

signal quest_completed(quest: Dictionary)

const WIDTH := 300.0
const ROW_H := 46.0
const GAP := 6.0
const COL_GOLD := Color(1.0, 0.78, 0.3)
const Sfx = preload("res://scripts/game/sfx.gd")
const COL_TEXT := Color(0.95, 0.88, 0.75)
const COL_DONE := Color(0.6, 1.0, 0.55)
## Больше квестов на «убей N» не просим, даже если врагов больше.
const MAX_GOAL := 3

var board: Node3D
var battle: Node3D
var font: Font

var _root: Control
var _title: Label
var _quests: Array[Dictionary] = []
var _gen := 0   ## поколение квестов: старые анимации не трогают новый уровень


func _ready() -> void:
	layer = 11
	if font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["Palatino Linotype", "Constantia", "Georgia", "Times New Roman", "serif"])
		sf.font_weight = 700
		font = sf
	_root = Control.new()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.anchor_left = 1.0
	_root.anchor_right = 1.0
	_root.offset_left = -WIDTH - 16.0
	_root.offset_right = -16.0
	_root.offset_top = 132.0
	add_child(_root)
	_title = _label("QUESTS", 20, COL_GOLD)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_title.size = Vector2(WIDTH, 26)
	_title.modulate.a = 0.0
	_root.add_child(_title)


func setup(b: Node3D, bt: Node3D) -> void:
	board = b
	battle = bt
	board.level_started.connect(_on_level_started)
	board.tile_entered.connect(_on_tile_entered)
	if battle:
		battle.group_defeated.connect(_on_group_defeated)


# ---------------------------------------------------------------- события

func _on_level_started(_level: int) -> void:
	_gen += 1
	var gen := _gen
	# Невыполненные квесты прошлого уровня тихо уезжают.
	for q in _quests:
		_slide_out(q.row, 0.0)
	_quests.clear()

	var by_strength := {}
	var strong := 0
	for e in board.enemies.values():
		by_strength[e.strength] = by_strength.get(e.strength, 0) + 1
		if e.get("group_type", 0) == board.GroupType.STRONG:
			strong += 1
	var chests := 0
	for t in board.tiles_by_axial.values():
		if t.type == board.TileType.TREASURE:
			chests += 1

	for s in [1, 2, 3]:
		if by_strength.has(s):
			var n: int = mini(by_strength[s], MAX_GOAL)
			_add("slay", "Slay the %s" % board.enemy_name(s), n, s, 0.2 + 0.15 * s)
	if strong > 0:
		_add("strong", "Break a strong pack", 1, 0, 0.6)
	if chests > 0:
		_add("chest", "Open the chest" if chests == 1 else "Open the chests", chests, 0, 0.45)

	# Первый уровень — ждём, пока пройдут пролёт камеры и вступление DM.
	while is_instance_valid(board) and (board.get("_input_locked") or board.is_busy()):
		await get_tree().process_frame
		if gen != _gen:
			return
	await get_tree().create_timer(0.35).timeout
	if gen == _gen:
		_appear()


func _on_group_defeated(group: Dictionary) -> void:
	for q in _quests:
		var hit: bool = (q.kind == "slay" and q.strength == group.strength) \
			or (q.kind == "strong" and group.get("type", 0) == board.GroupType.STRONG)
		if hit:
			_progress(q)


func _on_tile_entered(tile: Dictionary, first_time: bool) -> void:
	if first_time and tile.type == board.TileType.TREASURE:
		for q in _quests:
			if q.kind == "chest":
				_progress(q)


# ---------------------------------------------------------------- квесты

func _add(kind: String, text: String, goal: int, strength: int, rare: float) -> void:
	var q := {
		"kind": kind, "text": text, "goal": goal, "count": 0,
		"strength": strength, "rare": rare, "done": false,
	}
	_build_row(q)
	_quests.append(q)


func _progress(q: Dictionary) -> void:
	if q.done:
		return
	q.count = mini(q.count + 1, q.goal)
	q.counter.text = "%d/%d" % [q.count, q.goal]
	var row: Control = q.row
	# Цифра подпрыгивает и вспыхивает, строка дёргается влево.
	var c: Label = q.counter
	c.pivot_offset = c.size / 2.0
	var tw := create_tween().set_parallel(true)
	tw.tween_property(c, "scale", Vector2.ONE * 1.6, 0.08)
	tw.tween_property(c, "modulate", Color(2, 2, 2), 0.08)
	tw.chain().tween_property(c, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(c, "modulate", Color.WHITE, 0.3)
	var nudge := create_tween()
	nudge.tween_property(row, "position:x", -10.0, 0.07)
	nudge.tween_property(row, "position:x", 0.0, 0.25).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	if q.count >= q.goal:
		_complete(q)
	else:
		Sfx.play("quest_tick")


func _complete(q: Dictionary) -> void:
	q.done = true
	var gen := _gen
	var row: PanelContainer = q.row
	var icon: Label = q.icon
	var text: Label = q.label
	var strike: ColorRect = q.strike
	var shine: ColorRect = q.shine

	await get_tree().create_timer(0.25).timeout
	Sfx.play("quest_done")
	if not is_instance_valid(row):
		return
	# Галочка вместо ромбика.
	icon.text = "✓"
	icon.pivot_offset = icon.size / 2.0
	icon.scale = Vector2.ZERO
	icon.add_theme_color_override("font_color", COL_DONE)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(icon, "scale", Vector2.ONE * 1.5, 0.15).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.chain().tween_property(icon, "scale", Vector2.ONE, 0.15)
	# Золотая вспышка по строке и блик слева направо.
	row.self_modulate = Color(2.2, 1.8, 0.9)
	create_tween().tween_property(row, "self_modulate", Color.WHITE, 0.6)
	shine.visible = true
	shine.position.x = -60.0
	var sw := create_tween()
	sw.tween_property(shine, "position:x", WIDTH + 20.0, 0.45).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	sw.tween_callback(func(): shine.visible = false)
	# Зачёркивание текста.
	var w: float = minf(font.get_string_size(text.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x, text.size.x)
	strike.size.x = 0.0
	strike.position.y = text.size.y / 2.0 - 1.0
	strike.visible = true
	create_tween().tween_property(strike, "size:x", w, 0.3).set_delay(0.15).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	text.add_theme_color_override("font_color", COL_TEXT.darkened(0.35))
	q.counter.add_theme_color_override("font_color", COL_DONE)
	_float_text(row, "+ CARD")

	quest_completed.emit(q)

	# Немного повисит выполненным — и уезжает, остальные подтягиваются.
	await get_tree().create_timer(1.6).timeout
	if gen != _gen or not is_instance_valid(row):
		return
	_quests.erase(q)
	_slide_out(row, 0.0)
	_layout(0.35)
	if _quests.is_empty():
		_title.text = "ALL QUESTS DONE"
		_title.add_theme_color_override("font_color", COL_DONE)
		var tt := create_tween()
		tt.tween_interval(1.5)
		tt.tween_property(_title, "modulate:a", 0.0, 0.5)


# ---------------------------------------------------------------- анимации

## Заголовок проявляется, строки въезжают справа по очереди.
func _appear() -> void:
	_title.text = "QUESTS"
	_title.add_theme_color_override("font_color", COL_GOLD)
	_title.position.y = 0.0
	var tt := create_tween().set_parallel(true)
	tt.tween_property(_title, "modulate:a", 1.0 if not _quests.is_empty() else 0.0, 0.3)
	_layout(0.0)
	for i in _quests.size():
		var row: Control = _quests[i].row
		row.position.x = WIDTH + 40.0
		row.modulate.a = 0.0
		row.visible = true
		var tw := create_tween().set_parallel(true)
		tw.tween_property(row, "position:x", 0.0, 0.45).set_delay(0.15 + 0.12 * i) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(row, "modulate:a", 1.0, 0.25).set_delay(0.15 + 0.12 * i)
		# Короткий блик по только что появившейся строке.
		var shine: ColorRect = _quests[i].shine
		shine.visible = true
		shine.position.x = -60.0
		var sw := create_tween()
		sw.tween_interval(0.45 + 0.12 * i)
		sw.tween_property(shine, "position:x", WIDTH + 20.0, 0.4).set_trans(Tween.TRANS_SINE)
		sw.tween_callback(func(): shine.visible = false)


## Расставить строки сверху вниз (с анимацией, если time > 0).
func _layout(time: float) -> void:
	for i in _quests.size():
		var row: Control = _quests[i].row
		var y := 32.0 + i * (ROW_H + GAP)
		if time <= 0.0:
			row.position.y = y
		else:
			create_tween().tween_property(row, "position:y", y, time) \
				.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _slide_out(row: Control, delay: float) -> void:
	if not is_instance_valid(row):
		return
	var tw := create_tween().set_parallel(true)
	tw.tween_property(row, "position:x", WIDTH + 40.0, 0.35).set_delay(delay) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tw.tween_property(row, "modulate:a", 0.0, 0.35).set_delay(delay)
	tw.chain().tween_callback(row.queue_free)


## Надпись всплывает над строкой и тает.
func _float_text(row: Control, text: String) -> void:
	var l := _label(text, 18, COL_GOLD)
	l.size = Vector2(120, 24)
	_root.add_child(l)
	l.position = row.position + Vector2(-100.0, 10.0)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(l, "position:y", l.position.y - 36.0, 0.9).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(l, "modulate:a", 0.0, 0.9).set_delay(0.3)
	tw.chain().tween_callback(l.queue_free)


# ---------------------------------------------------------------- строки

func _build_row(q: Dictionary) -> void:
	var row := PanelContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.clip_contents = true
	row.size = Vector2(WIDTH, ROW_H)
	row.custom_minimum_size = Vector2(WIDTH, ROW_H)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.045, 0.03, 0.85)
	sb.border_color = Color(COL_GOLD, 0.55)
	sb.set_border_width_all(1)
	sb.border_width_left = 4
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	row.add_theme_stylebox_override("panel", sb)
	row.visible = false
	_root.add_child(row)

	var box := HBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 10)
	row.add_child(box)

	var icon := _label("◆", 18, COL_GOLD)
	icon.custom_minimum_size = Vector2(20, 0)
	icon.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(icon)

	var text := _label(q.text, 18, COL_TEXT)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.clip_text = true
	box.add_child(text)
	# Линия зачёркивания поверх текста (видна, когда квест выполнен).
	var strike := ColorRect.new()
	strike.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strike.color = Color(1.0, 0.92, 0.8, 0.95)
	strike.size = Vector2(0, 2)
	strike.position = Vector2(0, ROW_H / 2.0)
	strike.visible = false
	text.add_child(strike)

	var counter := _label("0/%d" % q.goal, 18, COL_GOLD)
	counter.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	counter.custom_minimum_size = Vector2(40, 0)
	box.add_child(counter)

	# Блик: светлая наклонная полоса, пробегает по строке при появлении/выполнении.
	var shine := ColorRect.new()
	shine.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shine.color = Color(1.0, 0.9, 0.6, 0.35)
	shine.size = Vector2(36, ROW_H * 2.0)
	shine.position = Vector2(-60, -ROW_H * 0.5)
	shine.rotation = 0.35
	shine.visible = false
	shine.top_level = false
	row.add_child(shine)
	# PanelContainer растягивает детей на всю строку — блик вне контейнера-раскладки.
	row.sort_children.connect(func():
		shine.size = Vector2(36, ROW_H * 2.0)
		shine.position.y = -ROW_H * 0.5)

	q.row = row
	q.icon = icon
	q.label = text
	q.counter = counter
	q.strike = strike
	q.shine = shine


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
	return l
