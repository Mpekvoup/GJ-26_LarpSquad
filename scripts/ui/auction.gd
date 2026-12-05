extends CanvasLayer
## Аукцион — средняя тропа на развилке. Простой экран: твои карты в ряд,
## клик по карте — продать её за случайные обычные карты:
##   обычная → 1, редкая → 1, эпическая → 2, легендарная → 4.
## Меч не продаётся. Если после обмена рука переполнится (лимит руки), карта
## неактивна. LEAVE — уйти и начать следующий уровень.
##   await auction.run()   (session — GameSession, его рука меняется напрямую)

signal _done

const Sfx = preload("res://scripts/game/sfx.gd")
## Сколько обычных карт дают за карту по редкости: COMMON, RARE, EPIC, LEGENDARY.
const TRADE := [1, 1, 2, 4]
const RARITY_NAMES := ["COMMON", "RARE", "EPIC", "LEGENDARY"]
const RARITY_COLORS := [
	Color(0.55, 0.52, 0.48),
	Color(0.2, 0.55, 1.0),
	Color(0.68, 0.28, 1.0),
	Color(1.0, 0.62, 0.08),
]
const COL_INK := Color(0.85, 0.76, 0.6)
const COL_GOLD := Color(1.0, 0.78, 0.3)

var session: Node
var font: Font

var _root: Control
var _row: HBoxContainer
var _msg: Label


func _ready() -> void:
	layer = 40
	if font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["Palatino Linotype", "Constantia", "Georgia", "Times New Roman", "serif"])
		sf.font_weight = 700
		font = sf
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.visible = false
	add_child(_root)
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.025, 0.02, 0.93)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(bg)

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 22)
	_root.add_child(box)
	box.add_child(_label("AUCTION", 48, COL_GOLD))
	box.add_child(_label("Click a card to trade it for random common cards\nCommon → 1   ·   Rare → 1   ·   Epic → 2   ·   Legendary → 4", 20, COL_INK))
	_row = HBoxContainer.new()
	_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_row.add_theme_constant_override("separation", 14)
	box.add_child(_row)
	_msg = _label("", 20, COL_GOLD)
	_msg.custom_minimum_size.y = 30
	box.add_child(_msg)
	var leave := Button.new()
	leave.text = "LEAVE"
	leave.custom_minimum_size = Vector2(200, 50)
	leave.add_theme_font_override("font", font)
	leave.add_theme_font_size_override("font_size", 22)
	leave.add_theme_stylebox_override("normal", _box(Color(0.12, 0.09, 0.07), COL_GOLD.darkened(0.3), 2))
	leave.add_theme_stylebox_override("hover", _box(Color(0.2, 0.15, 0.1), COL_GOLD, 2))
	leave.add_theme_stylebox_override("pressed", _box(Color(0.25, 0.18, 0.1), COL_GOLD, 2))
	leave.add_theme_color_override("font_color", COL_GOLD)
	leave.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	leave.pressed.connect(func():
		Sfx.play("ui_click")
		_done.emit())
	box.add_child(leave)


## Открыть аукцион и ждать, пока игрок уйдёт (LEAVE).
func run() -> void:
	_msg.text = ""
	_rebuild()
	_root.visible = true
	_root.modulate.a = 0.0
	create_tween().tween_property(_root, "modulate:a", 1.0, 0.3)
	Sfx.play("ui_open")
	await _done
	var tw := create_tween()
	tw.tween_property(_root, "modulate:a", 0.0, 0.25)
	await tw.finished
	_root.visible = false
	Sfx.play("ui_close")


func _rebuild() -> void:
	for c in _row.get_children():
		c.queue_free()
	var cards: Array = session.hand.filter(func(c): return c != session.sword_card)
	if cards.is_empty():
		_row.add_child(_label("You have nothing to sell.", 20, COL_INK))
		return
	for card in cards:
		_row.add_child(_tile(card))


## Карта-кнопка: арт, название, редкость и сколько за неё дадут.
func _tile(card: Resource) -> Button:
	var r: int = clampi(card.rarity, 0, 3)
	var n: int = TRADE[r]
	var room: bool = session._card_count() - 1 + n <= session.hand_limit
	var col: Color = RARITY_COLORS[r]
	var b := Button.new()
	b.custom_minimum_size = Vector2(140, 270)
	b.disabled = not room
	b.add_theme_stylebox_override("normal", _box(Color(0.1, 0.08, 0.07), col.darkened(0.2), 2))
	b.add_theme_stylebox_override("hover", _box(Color(0.18, 0.14, 0.1), col.lightened(0.2), 4))
	b.add_theme_stylebox_override("pressed", _box(Color(0.22, 0.16, 0.1), col.lightened(0.3), 4))
	b.add_theme_stylebox_override("disabled", _box(Color(0.06, 0.05, 0.05), col.darkened(0.6), 2))
	b.tooltip_text = "" if room else "No room in your hand"
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 8
	v.offset_right = -8
	v.offset_top = 8
	v.offset_bottom = -8
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", 4)
	b.add_child(v)
	if card.art:
		var art := TextureRect.new()
		art.texture = card.art
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art.custom_minimum_size = Vector2(124, 170)
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if not room:
			art.modulate = Color(0.4, 0.4, 0.4)
		v.add_child(art)
	v.add_child(_label(str(card.title), 18, COL_INK if room else COL_INK.darkened(0.5)))
	v.add_child(_label(RARITY_NAMES[r], 13, col))
	v.add_child(_label(("→ %d card" % n) + ("s" if n > 1 else "") if room else "hand full", 16, COL_GOLD if room else COL_INK.darkened(0.5)))
	b.pressed.connect(_trade.bind(card))
	b.mouse_entered.connect(func(): if room: Sfx.play("ui_hover"))
	return b


func _trade(card: Resource) -> void:
	var n: int = TRADE[clampi(card.rarity, 0, 3)]
	if session._card_count() - 1 + n > session.hand_limit:
		Sfx.play("error")
		return
	session.hand.erase(card)
	var got: Array[String] = []
	for i in n:
		var c: Resource = session._random_card(0.0)
		session.hand.append(c)
		got.append(str(c.title))
	session._refresh_ui()
	Sfx.play("chest")
	Sfx.play("deal")
	_msg.text = "%s sold for: %s" % [card.title, ", ".join(got)]
	_rebuild()


func _label(text: String, size: int, col: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 5)
	return l


func _box(bg: Color, border: Color, w: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(w)
	s.set_corner_radius_all(6)
	return s
