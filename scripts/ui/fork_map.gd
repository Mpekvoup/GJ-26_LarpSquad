extends CanvasLayer
## Развилка после уровня: карта с тропами — налево, (прямо) и направо.
##
## choose(level, options) — показать карту и ждать выбора; возвращает индекс тропы
## слева направо. options — 2 или 3 словаря {title, text, icon, color}
## (их собирает hex_board._fork_options(); посередине — аукцион). Тропы прорисовываются пунктиром от
## фигурки героя, наведение подсвечивает путь, клик / ←→ + Enter — выбор,
## после выбора фишка героя идёт по тропе и карта гаснет.

signal _picked(index: int)

const Sfx = preload("res://scripts/game/sfx.gd")
const COL_INK := Color(0.85, 0.76, 0.6)
const COL_FAINT := Color(0.85, 0.76, 0.6, 0.25)
const COL_GOLD := Color(1.0, 0.78, 0.3)
const COL_BG := Color(0.03, 0.025, 0.02, 0.93)
const NODE_R := 40.0

var font: Font

var _root: Control
var _options: Array = []
var _level := 1
var _open := false
var _chosen := -1
var _hover := -1
var _hover_k: Array[float] = [0.0, 0.0, 0.0]
var _draw_t := 0.0      ## 0..1 — насколько прорисованы тропы
var _walk := 0.0        ## 0..1 — фишка героя на выбранной тропе
var _alpha := 0.0
var _time := 0.0


func _ready() -> void:
	layer = 40
	if font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["Palatino Linotype", "Constantia", "Georgia", "Times New Roman", "serif"])
		sf.font_weight = 700
		font = sf
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.visible = false
	_root.draw.connect(_draw_map)
	_root.gui_input.connect(_on_gui_input)
	add_child(_root)


## Показать развилку и дождаться выбора тропы. Возвращает 0 (налево) или 1 (направо).
func choose(level: int, options: Array) -> int:
	_options = options
	_level = level
	_chosen = -1
	_hover = -1
	_hover_k = [0.0, 0.0, 0.0]
	_draw_t = 0.0
	_walk = 0.0
	_alpha = 0.0
	_open = true
	_root.visible = true
	Sfx.play("ui_open")
	var tw := create_tween()
	tw.tween_property(self, "_alpha", 1.0, 0.35)
	tw.tween_property(self, "_draw_t", 1.0, 0.9).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	var i: int = await _picked
	_chosen = i
	Sfx.play("ui_click")
	# Фишка героя идёт по выбранной тропе, затем карта гаснет.
	var walk := create_tween()
	walk.tween_property(self, "_walk", 1.0, 0.8).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	walk.tween_interval(0.25)
	walk.tween_property(self, "_alpha", 0.0, 0.35)
	await walk.finished
	_open = false
	_root.visible = false
	Sfx.play("ui_close")
	return i


func is_open() -> bool:
	return _open


func _process(delta: float) -> void:
	if not _open:
		return
	_time += delta
	for k in _options.size():
		var target := 1.0 if (k == _hover or k == _chosen) else 0.0
		_hover_k[k] = move_toward(_hover_k[k], target, delta * 6.0)
	_root.queue_redraw()


func _unhandled_key_input(event: InputEvent) -> void:
	if not _open or _chosen >= 0 or _draw_t < 0.6:
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var k := (event as InputEventKey).keycode
	var last := _options.size() - 1
	if k in [KEY_LEFT, KEY_A]:
		_set_hover(0 if _hover < 0 else maxi(0, _hover - 1))
	elif k in [KEY_RIGHT, KEY_D]:
		_set_hover(last if _hover < 0 else mini(last, _hover + 1))
	elif k in [KEY_UP, KEY_W] and last == 2:
		_set_hover(1)
	elif k in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE] and _hover >= 0:
		_picked.emit(_hover)
	else:
		return
	get_viewport().set_input_as_handled()


func _on_gui_input(event: InputEvent) -> void:
	if _chosen >= 0 or _draw_t < 0.6:
		return
	if event is InputEventMouseMotion:
		_set_hover(_side_at((event as InputEventMouseMotion).position))
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var s := _side_at((event as InputEventMouseButton).position)
		if s >= 0:
			_picked.emit(s)


func _set_hover(i: int) -> void:
	if i != _hover and i >= 0:
		Sfx.play("ui_hover")
	_hover = i


## Тропа под курсором: ближайший по горизонтали узел (выше стартовой точки).
func _side_at(p: Vector2) -> int:
	var c := _layout()
	if p.y > c.start.y + NODE_R * 1.5:
		return -1
	var best := -1
	var best_d := INF
	for i in c.ends.size():
		var d := absf(p.x - (c.ends[i] as Vector2).x)
		if d < best_d:
			best_d = d
			best = i
	return best


func _layout() -> Dictionary:
	var size := _root.size
	var cx := size.x * 0.5
	var start := Vector2(cx, size.y * 0.72)
	var ends: Array = []
	if _options.size() >= 3:
		var dx := minf(size.x * 0.3, 520.0)
		ends = [Vector2(cx - dx, size.y * 0.5), Vector2(cx, size.y * 0.44), Vector2(cx + dx, size.y * 0.5)]
	else:
		var dx := minf(size.x * 0.22, 380.0)
		ends = [Vector2(cx - dx, size.y * 0.46), Vector2(cx + dx, size.y * 0.46)]
	return {"start": start, "ends": ends}


func _bez(a: Vector2, b: Vector2, t: float) -> Vector2:
	# Тропа выходит вверх от героя и уводит вбок к узлу.
	var ctrl := Vector2(a.x + (b.x - a.x) * 0.1, b.y + (a.y - b.y) * 0.45)
	var u := 1.0 - t
	return a * u * u + ctrl * 2.0 * u * t + b * t * t


# ---------------------------------------------------------------- рисование

func _draw_map() -> void:
	if _options.size() < 2:
		return
	var a := _alpha
	var size := _root.size
	_root.draw_rect(Rect2(Vector2.ZERO, size), Color(COL_BG, COL_BG.a * a))
	var c := _layout()
	var start: Vector2 = c.start
	# Едва заметная «бумажная» сетка точек — карта подземелья.
	var step := 46.0
	for gx in range(int(size.x / step) + 1):
		for gy in range(int(size.y / step) + 1):
			var p := Vector2(gx * step + (step * 0.5 if gy % 2 == 1 else 0.0), gy * step)
			_root.draw_circle(p, 1.3, Color(COL_INK, 0.07 * a))
	# Заголовок.
	_text("THE PATH SPLITS", Vector2(size.x * 0.5, size.y * 0.11), 44, Color(COL_GOLD, a))
	_text("Level %d — choose your way" % _level, Vector2(size.x * 0.5, size.y * 0.11 + 40), 20, Color(COL_INK, 0.8 * a))
	# Тропы.
	for i in _options.size():
		var end: Vector2 = c.ends[i]
		var opt: Dictionary = _options[i]
		var col: Color = opt.get("color", COL_INK)
		var h: float = _hover_k[i]
		var dim := 0.35 if (_chosen >= 0 and _chosen != i) else 1.0
		var line_col := COL_FAINT.lerp(col, h)
		line_col.a *= a * dim
		var n := 44
		var drawn := int(n * _draw_t)
		var dash_shift := int(_time * 8.0) % 2 if h > 0.5 else 0
		for s in drawn:
			if (s + dash_shift) % 2 == 1:
				continue
			var p0 := _bez(start, end, float(s) / n)
			var p1 := _bez(start, end, float(s + 1) / n)
			_root.draw_line(p0, p1, line_col, 4.0 + 3.0 * h, true)
		# Узел тропы и подпись появляются, когда тропа дорисована.
		var k := clampf((_draw_t - 0.75) / 0.25, 0.0, 1.0)
		if k <= 0.0:
			continue
		var r := NODE_R * (0.6 + 0.4 * k) * (1.0 + 0.12 * h)
		var na := a * k * dim
		_root.draw_circle(end, r * 1.5, Color(col, (0.12 + 0.18 * h + 0.06 * sin(_time * 3.0 + i)) * na))
		_root.draw_circle(end, r, Color(0.08, 0.06, 0.05, 0.95 * na))
		_root.draw_arc(end, r, 0.0, TAU, 48, Color(col.lerp(Color.WHITE, 0.2 * h), na), 3.0, true)
		_icon(str(opt.get("icon", "")), end, r * 0.55, Color(col, na))
		var side := "<  LEFT" if i == 0 else ("RIGHT  >" if i == _options.size() - 1 else "STRAIGHT")
		_text(side, end + Vector2(0, -r - 100), 15, Color(COL_INK, 0.6 * na))
		_text(str(opt.get("title", "")), end + Vector2(0, -r - 70), 26, Color(col.lerp(COL_INK, 0.35 - 0.35 * h), na))
		_text(str(opt.get("text", "")), end + Vector2(0, -r - 32), 18, Color(COL_INK, 0.85 * na), 320.0)
	# Герой: стартовая точка, после выбора — фишка, идущая по тропе.
	var hero := start
	if _chosen >= 0:
		hero = _bez(start, c.ends[_chosen], _walk)
	_root.draw_circle(start, 14.0, Color(COL_GOLD, 0.25 * a))
	_root.draw_circle(hero, 11.0, Color(COL_GOLD, a))
	_root.draw_arc(hero, 15.0 + 2.0 * sin(_time * 4.0), 0.0, TAU, 32, Color(COL_GOLD, 0.6 * a), 2.0, true)
	if _chosen < 0:
		_text("YOU", start + Vector2(0, 42), 16, Color(COL_GOLD, 0.8 * a))
		_text("Click a path   or   A / D  then  Enter", Vector2(size.x * 0.5, size.y * 0.9), 16, Color(COL_INK, 0.55 * a * _draw_t))


func _text(s: String, center: Vector2, size: int, col: Color, width := 0.0) -> void:
	if col.a <= 0.01:
		return
	var w := width if width > 0.0 else font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x + 4.0
	if width > 0.0:
		# Многострочный текст по центру.
		var lines := font.get_multiline_string_size(s, HORIZONTAL_ALIGNMENT_CENTER, w, size)
		var pos := Vector2(center.x - w * 0.5, center.y - lines.y * 0.5 + size * 0.8)
		_root.draw_multiline_string_outline(font, pos, s, HORIZONTAL_ALIGNMENT_CENTER, w, size, -1, 6, Color(0, 0, 0, col.a))
		_root.draw_multiline_string(font, pos, s, HORIZONTAL_ALIGNMENT_CENTER, w, size, -1, col)
		return
	var p := Vector2(center.x - w * 0.5, center.y + size * 0.35)
	_root.draw_string_outline(font, p, s, HORIZONTAL_ALIGNMENT_CENTER, w, size, 6, Color(0, 0, 0, col.a))
	_root.draw_string(font, p, s, HORIZONTAL_ALIGNMENT_CENTER, w, size, col)


## Простые нарисованные значки троп.
func _icon(kind: String, c: Vector2, s: float, col: Color) -> void:
	var dark := Color(0.08, 0.06, 0.05, col.a)
	match kind:
		"moon":
			_root.draw_circle(c, s, col)
			_root.draw_circle(c + Vector2(s * 0.45, -s * 0.25), s * 0.85, dark)
		"skull":
			_root.draw_circle(c + Vector2(0, -s * 0.15), s * 0.8, col)
			_root.draw_rect(Rect2(c + Vector2(-s * 0.45, s * 0.3), Vector2(s * 0.9, s * 0.5)), col)
			_root.draw_circle(c + Vector2(-s * 0.32, -s * 0.15), s * 0.22, dark)
			_root.draw_circle(c + Vector2(s * 0.32, -s * 0.15), s * 0.22, dark)
			for k in 3:
				_root.draw_line(c + Vector2(-s * 0.25 + k * s * 0.25, s * 0.45), c + Vector2(-s * 0.25 + k * s * 0.25, s * 0.8), dark, 2.0)
		"chest":
			_root.draw_rect(Rect2(c + Vector2(-s, -s * 0.15), Vector2(s * 2.0, s * 0.95)), col)
			_root.draw_rect(Rect2(c + Vector2(-s, -s * 0.65), Vector2(s * 2.0, s * 0.42)), col.darkened(0.2))
			_root.draw_rect(Rect2(c + Vector2(-s * 0.16, -s * 0.3), Vector2(s * 0.32, s * 0.4)), dark)
		"heart":
			_root.draw_circle(c + Vector2(-s * 0.45, -s * 0.2), s * 0.52, col)
			_root.draw_circle(c + Vector2(s * 0.45, -s * 0.2), s * 0.52, col)
			_root.draw_colored_polygon(PackedVector2Array([c + Vector2(-s * 0.95, 0.0), c + Vector2(s * 0.95, 0.0), c + Vector2(0, s * 0.95)]), col)
		"auction":
			# Молоток аукциониста над монетой.
			_root.draw_circle(c + Vector2(0, s * 0.45), s * 0.55, col)
			_root.draw_circle(c + Vector2(0, s * 0.45), s * 0.32, dark)
			var hx := Transform2D(-0.6, c + Vector2(s * 0.1, -s * 0.35))
			_root.draw_set_transform_matrix(hx)
			_root.draw_rect(Rect2(Vector2(-s * 0.55, -s * 0.25), Vector2(s * 1.1, s * 0.5)), col)
			_root.draw_rect(Rect2(Vector2(-s * 0.1, s * 0.25), Vector2(s * 0.2, s * 0.75)), col)
			_root.draw_set_transform_matrix(Transform2D.IDENTITY)
		"card":
			var pts := PackedVector2Array()
			for v in [Vector2(-0.6, -0.9), Vector2(0.6, -0.9), Vector2(0.6, 0.9), Vector2(-0.6, 0.9)]:
				pts.append(c + (v as Vector2).rotated(0.25) * s)
			_root.draw_colored_polygon(pts, col)
			_root.draw_circle(c, s * 0.25, dark)
		_:
			_root.draw_circle(c, s * 0.5, col)
