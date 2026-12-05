extends CanvasLayer
## Экран колоды (клик по 3D-колоде слева снизу). Сверху — карты колоды (до 16),
## снизу — рука (до 8, меч не считается). Клик по карте колоды — взять её в руку,
## клик по карте руки — отложить в колоду. Так собираешь руку из нужных карт.
## Игра на паузе, пока экран открыт. CLOSE / Esc — закрыть.

const Sfx = preload("res://scripts/game/sfx.gd")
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

var _open := false
var _root: Control
var _deck_title: Label
var _deck_grid: GridContainer
var _hand_title: Label
var _hand_row: HBoxContainer
var _msg: Label
var _tile_size := Vector2(120, 180)


func _ready() -> void:
	layer = 56
	process_mode = Node.PROCESS_MODE_ALWAYS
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
	bg.color = Color(0.03, 0.025, 0.02, 0.94)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(bg)
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 8)
	_root.add_child(box)
	_deck_title = _label("", 44, COL_GOLD)
	box.add_child(_deck_title)
	box.add_child(_label("Click a card to take it into your hand", 22, COL_INK.darkened(0.2)))
	_deck_grid = GridContainer.new()
	_deck_grid.columns = 8
	_deck_grid.add_theme_constant_override("h_separation", 12)
	_deck_grid.add_theme_constant_override("v_separation", 12)
	_deck_grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(_deck_grid)
	var gap := Control.new()
	gap.custom_minimum_size.y = 10
	box.add_child(gap)
	_hand_title = _label("", 38, COL_GOLD)
	box.add_child(_hand_title)
	box.add_child(_label("Click a card to put it back into the deck", 22, COL_INK.darkened(0.2)))
	_hand_row = HBoxContainer.new()
	_hand_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_hand_row.add_theme_constant_override("separation", 12)
	box.add_child(_hand_row)
	_msg = _label("", 24, COL_GOLD)
	_msg.custom_minimum_size.y = 28
	box.add_child(_msg)
	var close_btn := Button.new()
	close_btn.text = "CLOSE"
	close_btn.custom_minimum_size = Vector2(240, 56)
	close_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	close_btn.add_theme_font_override("font", font)
	close_btn.add_theme_font_size_override("font_size", 28)
	close_btn.add_theme_color_override("font_color", COL_GOLD)
	close_btn.add_theme_stylebox_override("normal", _box(Color(0.12, 0.09, 0.07), COL_GOLD.darkened(0.3), 2))
	close_btn.add_theme_stylebox_override("hover", _box(Color(0.2, 0.15, 0.1), COL_GOLD, 2))
	close_btn.add_theme_stylebox_override("pressed", _box(Color(0.25, 0.18, 0.1), COL_GOLD, 2))
	close_btn.pressed.connect(close)
	box.add_child(close_btn)


func open() -> void:
	if _open or session == null or get_tree().paused:
		return
	_open = true
	_msg.text = ""
	_rebuild()
	_root.visible = true
	get_tree().paused = true
	Sfx.play("ui_open")


func close() -> void:
	if not _open:
		return
	_open = false
	_root.visible = false
	get_tree().paused = false
	Sfx.play("ui_close")


func is_open() -> bool:
	return _open


func _unhandled_key_input(event: InputEvent) -> void:
	if _open and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


func _rebuild() -> void:
	for c in _deck_grid.get_children():
		c.queue_free()
	for c in _hand_row.get_children():
		c.queue_free()
	var deck: Array = session.deck
	var hand: Array = session.hand.filter(func(c): return c != session.sword_card)
	_deck_title.text = "DECK   %d / %d" % [deck.size(), session.deck_limit]
	_hand_title.text = "HAND   %d / %d" % [hand.size(), session.hand_limit]
	# Размер карт — по высоте экрана: три ряда карт (2 ряда колоды + рука) + заголовки.
	var vp := get_viewport().get_visible_rect().size
	var th := clampf((vp.y - 330.0) / 3.0, 120.0, 300.0)
	th = minf(th, (vp.x - 140.0) / 8.0 * 1.5)
	_tile_size = Vector2(th / 1.5, th)
	var hand_full: bool = hand.size() >= session.hand_limit
	var deck_full: bool = deck.size() >= session.deck_limit
	if deck.is_empty():
		var l := _label("The deck is empty. Cards that don't fit in your hand land here.", 22, COL_INK.darkened(0.3))
		_deck_grid.add_child(l)
	for i in deck.size():
		_deck_grid.add_child(_tile(deck[i], not hand_full, _take.bind(i)))
	for card in hand:
		_hand_row.add_child(_tile(card, not deck_full, _stash.bind(card)))


func _take(i: int) -> void:
	if session.take_from_deck(i):
		Sfx.play("deal")
		_msg.text = ""
	else:
		Sfx.play("error")
		_msg.text = "Your hand is full."
	_rebuild()


func _stash(card: Resource) -> void:
	if session.put_in_deck(card):
		Sfx.play("card_play")
		_msg.text = ""
	else:
		Sfx.play("error")
		_msg.text = "The deck is full."
	_rebuild()


func _tile(card: Resource, active: bool, on_click: Callable) -> Button:
	var col: Color = RARITY_COLORS[clampi(card.rarity, 0, 3)]
	var b := Button.new()
	b.custom_minimum_size = _tile_size
	b.add_theme_stylebox_override("normal", _box(Color(0.1, 0.08, 0.07), col.darkened(0.25), 2))
	b.add_theme_stylebox_override("hover", _box(Color(0.18, 0.14, 0.1), col.lightened(0.2), 4))
	b.add_theme_stylebox_override("pressed", _box(Color(0.22, 0.16, 0.1), col.lightened(0.3), 4))
	b.add_theme_stylebox_override("disabled", _box(Color(0.06, 0.05, 0.05), col.darkened(0.6), 2))
	b.add_theme_stylebox_override("focus", _box(Color(0.1, 0.08, 0.07), col.darkened(0.25), 2))
	b.tooltip_text = str(card.title)
	b.disabled = not active
	if card.art:
		var art := TextureRect.new()
		art.texture = card.art
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art.set_anchors_preset(Control.PRESET_FULL_RECT)
		art.offset_left = 5
		art.offset_top = 5
		art.offset_right = -5
		art.offset_bottom = -5
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if not active:
			art.modulate = Color(0.45, 0.45, 0.45)
		b.add_child(art)
	else:
		b.text = str(card.title)
	b.pressed.connect(on_click)
	b.mouse_entered.connect(func(): if active: Sfx.play("ui_hover"))
	return b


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
