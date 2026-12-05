extends CanvasLayer
## Синяя мана для спелл-карт (Fireball, Sneak, Ricochet, Dodge) — только на арене.
##
## Ряд синих сфер слева сверху. Мана копится после каждой атаки героя
## (меч, лук, рогатка); спеллы её тратят. set_mana(cur, max) — обновить;
## новая сфера наливается с «пульсом», потраченная гаснет, при нехватке
## маны полоска трясётся и мигает красным (deny()).

const COL_FULL := Color(0.25, 0.55, 1.0)
const COL_CORE := Color(0.75, 0.9, 1.0)
const COL_EMPTY := Color(0.05, 0.08, 0.18, 0.85)
const COL_RIM := Color(0.45, 0.7, 1.0)
const ORB := 15.0      ## радиус сферы, px
const GAP := 10.0

var font: Font
var _root: Control
var _orbs: Control
var _label: Label
var _cur := 0
var _max := 5
var _fill: Array[float] = []     ## 0..1 налитость каждой сферы (плавно)
var _pulse: Array[float] = []    ## вспышка при наполнении
var _deny := 0.0
var _time := 0.0
var _shown := false


func _ready() -> void:
	layer = 10
	_root = Control.new()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.position = Vector2(16, 60)
	_root.modulate.a = 0.0
	add_child(_root)
	_label = Label.new()
	_label.text = "MANA"
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_size_override("font_size", 16)
	_label.add_theme_color_override("font_color", COL_RIM)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 6)
	if font:
		_label.add_theme_font_override("font", font)
	_root.add_child(_label)
	_orbs = Control.new()
	_orbs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_orbs.position = Vector2(0, 24)
	_orbs.draw.connect(_draw_orbs)
	_root.add_child(_orbs)
	_resize()


## Показать/спрятать (на арене — видно, на доске — нет).
func set_shown(v: bool) -> void:
	if v == _shown:
		return
	_shown = v
	create_tween().tween_property(_root, "modulate:a", 1.0 if v else 0.0, 0.35)


func set_mana(cur: int, max_mana: int) -> void:
	if max_mana != _max:
		_max = max_mana
		_resize()
	var old := _cur
	_cur = clampi(cur, 0, _max)
	for i in range(old, _cur):
		_pulse[i] = 1.0   # новые сферы вспыхивают
	_label.text = "MANA  %d / %d" % [_cur, _max]


## Маны не хватает: тряска и красная вспышка.
func deny() -> void:
	_deny = 1.0


func _resize() -> void:
	_fill.resize(_max)
	_pulse.resize(_max)
	_orbs.custom_minimum_size = Vector2(_max * (ORB * 2.0 + GAP), ORB * 2.0 + 8.0)


func _process(delta: float) -> void:
	_time += delta
	for i in _max:
		var target := 1.0 if i < _cur else 0.0
		_fill[i] = move_toward(_fill[i], target, delta * (4.0 if target > _fill[i] else 6.0))
		_pulse[i] = move_toward(_pulse[i], 0.0, delta * 2.0)
	_deny = move_toward(_deny, 0.0, delta * 2.5)
	_root.position.x = 16.0 + sin(_time * 60.0) * 7.0 * _deny
	_orbs.queue_redraw()


func _draw_orbs() -> void:
	for i in _max:
		var c := Vector2(ORB + i * (ORB * 2.0 + GAP), ORB + 4.0)
		var f: float = _fill[i]
		var p: float = _pulse[i]
		var r := ORB * (1.0 + 0.35 * p)
		# Ореол у полных сфер — мягко «дышит».
		if f > 0.05:
			var glow := 0.25 + 0.1 * sin(_time * 3.0 + i)
			_orbs.draw_circle(c, r * 1.45, Color(COL_FULL, glow * f + 0.5 * p))
		_orbs.draw_circle(c, r, COL_EMPTY)
		if f > 0.0:
			var col := COL_FULL.lerp(Color(1.0, 0.3, 0.25), _deny * 0.8)
			_orbs.draw_circle(c, r * f, col)
			_orbs.draw_circle(c + Vector2(-r * 0.25, -r * 0.25) * f, r * 0.45 * f, Color(COL_CORE, 0.8))
		var rim := COL_RIM.lerp(Color(1.0, 0.3, 0.25), _deny)
		_orbs.draw_arc(c, r, 0.0, TAU, 32, rim, 2.0, true)
