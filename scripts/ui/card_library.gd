extends CanvasLayer
## Библиотека карт: все карты игры с подробным описанием.
##
## Кнопка CARDS слева сверху (рядом с MENU) или клавиша L — открыть/закрыть,
## Esc — закрыть. Игра на паузе, пока библиотека открыта.
## Слева — сетка карт (арт), справа — выбранная карта: арт, редкость, цена в мане,
## где играется, точный урон и подробности (DETAILS), сколько таких карт в руке.

const CardData = preload("res://scripts/game/cards/card_data.gd")
const Sfx = preload("res://scripts/game/sfx.gd")
const RARITY_NAMES := ["COMMON", "RARE", "EPIC", "LEGENDARY"]
const RARITY_COLORS := [
	Color(0.55, 0.52, 0.48),
	Color(0.2, 0.55, 1.0),
	Color(0.68, 0.28, 1.0),
	Color(1.0, 0.62, 0.08),
]
const COL_INK := Color(0.88, 0.8, 0.66)
const COL_GOLD := Color(1.0, 0.78, 0.3)
const COL_MANA := Color(0.4, 0.7, 1.0)

## Где играется карта и подробности по эффекту.
const WHERE := {
	CardData.Effect.STRENGTH: "Board or arena",
	CardData.Effect.SHIELD: "Board or arena",
	CardData.Effect.HEAL: "Board or arena",
	CardData.Effect.HASTE: "Board only (hidden in the arena)",
	CardData.Effect.SNEAK: "Board or arena",
	CardData.Effect.INSIGHT: "Board only (hidden in the arena)",
	CardData.Effect.RICOCHET: "Arena only",
	CardData.Effect.FIREBALL: "Arena only — attack",
	CardData.Effect.SWORD: "Arena only — attack",
	CardData.Effect.DODGE: "Arena only",
	CardData.Effect.SLINGSHOT: "Arena only — attack",
	CardData.Effect.BOW: "Arena only — attack",
	CardData.Effect.POISON: "Arena only",
}
const DETAILS := {
	CardData.Effect.STRENGTH: "Adds {v} damage to your sword strikes until the end of the next fight.",
	CardData.Effect.SHIELD: "Each enemy hit on you deals {v} less damage until the end of the next fight. Play it before a fight or in the middle of one.",
	CardData.Effect.HEAL: "Restores {v} HP, up to your maximum. Can't be played at full health.",
	CardData.Effect.HASTE: "Your next move can reach up to {v} hexes away. The hexes in between are skipped, enemies on them included.",
	CardData.Effect.SNEAK: "On the board: enemies can't see you for {v} steps, and stepping onto an enemy gives a 50% chance to slip past without a fight.\nIn the arena: a 50% chance to escape the fight. The card is spent either way. Doesn't work against bosses.",
	CardData.Effect.INSIGHT: "Reveals the whole dungeon, enemies and chests included, for {v} move. Then the fog returns.",
	CardData.Effect.RICOCHET: "Your next attack hits every enemy in the group. The sword jumps from enemy to enemy, arrows and stones bounce between them, fire explodes on each.",
	CardData.Effect.FIREBALL: "Hurls a fireball at one enemy. Damage: D4 + {v}. It can't be parried. The card is spent.",
	CardData.Effect.SWORD: "Your basic attack, always in your hand and back after every turn. Damage: D4 + {v}. Goblins can parry it.",
	CardData.Effect.DODGE: "The next enemy attack on you misses.",
	CardData.Effect.SLINGSHOT: "Slings a stone at one enemy. Damage: D4 + {v}. The target is stunned and skips its next attack. Bosses can't be stunned. The card is spent.",
	CardData.Effect.POISON: "Throws a flask at the whole group. Every enemy in it is poisoned and takes {v} damage at the end of each of your turns, for 3 turns. Works on bosses too.",
	CardData.Effect.BOW: "Looses an arrow at one enemy. Damage: D4 + {v}. It can't be parried. The card is spent.",
}
const TIPS := "Every attack rolls a D4 for damage.   ·   Attacks charge 1 blue mana, spells spend it.\nRight-click a card in a fight to burn it for +1 mana (not the sword).   ·   Hand limit: 8 cards."

## GameSession: колода (card_pool) и рука.
var session: Node
var font: Font

var _open := false
var _button: Button
var _root: Control
var _grid: GridContainer
var _art: TextureRect
var _title: Label
var _meta: Label
var _where: Label
var _text: Label
var _owned: Label
var _tiles: Array = []   ## [Button, CardData]
var _selected: Resource


func _ready() -> void:
	layer = 55   # поверх кнопки MENU (меню паузы — слой 50)
	process_mode = Node.PROCESS_MODE_ALWAYS
	if font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["Palatino Linotype", "Constantia", "Georgia", "Times New Roman", "serif"])
		sf.font_weight = 700
		font = sf
	_button = Button.new()
	_button.text = "CARDS"
	_button.position = Vector2(140, 15)
	_button.custom_minimum_size = Vector2(120, 36)
	_style_button(_button, 16)
	_button.pressed.connect(toggle)
	add_child(_button)
	_build()


func toggle() -> void:
	if _open:
		close()
	else:
		open()


func open() -> void:
	# Поверх меню паузы не открываем (там игра уже на паузе).
	if _open or session == null or session.is_dead() or get_tree().paused:
		return
	_open = true
	_fill()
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


func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var k := (event as InputEventKey).keycode
	if k == KEY_L or (k == KEY_ESCAPE and _open):
		toggle()
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- вид

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.visible = false
	add_child(_root)
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.025, 0.02, 0.95)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(bg)

	var outer := VBoxContainer.new()
	outer.set_anchors_preset(Control.PRESET_FULL_RECT)
	outer.offset_left = 60
	outer.offset_right = -60
	outer.offset_top = 30
	outer.offset_bottom = -24
	outer.add_theme_constant_override("separation", 16)
	_root.add_child(outer)

	var top := HBoxContainer.new()
	outer.add_child(top)
	var head := _label("CARD LIBRARY", 40, COL_GOLD)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	top.add_child(head)
	var close_btn := Button.new()
	close_btn.text = "CLOSE  [L]"
	close_btn.custom_minimum_size = Vector2(160, 44)
	_style_button(close_btn, 18)
	close_btn.pressed.connect(close)
	top.add_child(close_btn)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 36)
	outer.add_child(body)

	# Слева — сетка карт.
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_stretch_ratio = 1.1
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	_grid = GridContainer.new()
	_grid.columns = 4
	_grid.add_theme_constant_override("h_separation", 12)
	_grid.add_theme_constant_override("v_separation", 12)
	scroll.add_child(_grid)

	# Справа — подробности выбранной карты.
	var detail := HBoxContainer.new()
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.add_theme_constant_override("separation", 24)
	body.add_child(detail)
	_art = TextureRect.new()
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_art.custom_minimum_size = Vector2(260, 390)
	_art.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	detail.add_child(_art)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 10)
	detail.add_child(info)
	_title = _label("", 34, COL_GOLD)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	info.add_child(_title)
	_meta = _label("", 18, COL_INK)
	_meta.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	info.add_child(_meta)
	_where = _label("", 18, COL_INK.darkened(0.15))
	_where.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	info.add_child(_where)
	_text = _label("", 20, COL_INK)
	_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.custom_minimum_size.x = 380
	info.add_child(_text)
	_owned = _label("", 18, COL_GOLD.darkened(0.1))
	_owned.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	info.add_child(_owned)

	var tips := _label(TIPS, 16, COL_INK.darkened(0.3))
	outer.add_child(tips)


## Карты колоды по порядку: атаки, потом остальное; внутри — по редкости.
func _fill() -> void:
	for t in _tiles:
		t[0].queue_free()
	_tiles.clear()
	var cards: Array = session.card_pool.duplicate()
	cards.sort_custom(func(a, b):
		var aa := _is_attack(a)
		var ba := _is_attack(b)
		if aa != ba:
			return aa
		if a.rarity != b.rarity:
			return a.rarity < b.rarity
		return str(a.title) < str(b.title))
	for card in cards:
		var b := Button.new()
		b.custom_minimum_size = Vector2(118, 177)
		var col: Color = RARITY_COLORS[clampi(card.rarity, 0, 3)]
		b.add_theme_stylebox_override("normal", _box(Color(0.1, 0.08, 0.07), col.darkened(0.3), 2))
		b.add_theme_stylebox_override("hover", _box(Color(0.16, 0.12, 0.09), col, 3))
		b.add_theme_stylebox_override("pressed", _box(Color(0.2, 0.15, 0.1), col.lightened(0.3), 4))
		b.add_theme_stylebox_override("focus", _box(Color(0.2, 0.15, 0.1), col.lightened(0.3), 4))
		if card.art:
			var art := TextureRect.new()
			art.texture = card.art
			art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			art.set_anchors_preset(Control.PRESET_FULL_RECT)
			art.offset_left = 6
			art.offset_top = 6
			art.offset_right = -6
			art.offset_bottom = -6
			art.mouse_filter = Control.MOUSE_FILTER_IGNORE
			b.add_child(art)
		else:
			b.text = str(card.title)
		b.pressed.connect(_select.bind(card))
		b.mouse_entered.connect(func(): Sfx.play("ui_hover"))
		_grid.add_child(b)
		_tiles.append([b, card])
	_select(_selected if _selected in cards else cards[0])


func _select(card: Resource) -> void:
	_selected = card
	_art.texture = card.art
	_title.text = str(card.title)
	var r: int = clampi(card.rarity, 0, 3)
	_title.add_theme_color_override("font_color", RARITY_COLORS[r].lerp(COL_GOLD, 0.3))
	var meta: String = RARITY_NAMES[r]
	if card.mana_cost > 0:
		meta += "   ·   costs %d blue mana" % card.mana_cost
	else:
		meta += "   ·   free"
	_meta.text = meta
	_where.text = "Where: " + str(WHERE.get(card.effect, ""))
	var text: String = str(DETAILS.get(card.effect, card.get_text()))
	if card.value <= 0:
		text = text.replace(" + {v}", "")   # «D4 + 0» → «D4»
	text = text.replace("{v}", str(card.value))
	_text.text = text
	var n: int = session.hand.count(card)
	var nd: int = session.deck.count(card)
	_owned.text = "In your hand: %d   ·   In your deck: %d" % [n, nd]
	for t in _tiles:
		var sel: bool = t[1] == card
		t[0].modulate = Color.WHITE if sel else Color(0.75, 0.75, 0.75)
	Sfx.play("card_select")


func _is_attack(c: Resource) -> bool:
	return c.effect in [CardData.Effect.SWORD, CardData.Effect.FIREBALL, CardData.Effect.BOW, CardData.Effect.SLINGSHOT]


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


func _style_button(b: Button, size: int) -> void:
	b.add_theme_font_override("font", font)
	b.add_theme_font_size_override("font_size", size)
	b.add_theme_color_override("font_color", COL_GOLD)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_stylebox_override("normal", _box(Color(0.08, 0.06, 0.05, 0.85), COL_GOLD.darkened(0.4), 2))
	b.add_theme_stylebox_override("hover", _box(Color(0.16, 0.12, 0.08, 0.9), COL_GOLD, 2))
	b.add_theme_stylebox_override("pressed", _box(Color(0.2, 0.15, 0.1, 0.9), COL_GOLD, 2))
	b.add_theme_stylebox_override("focus", _box(Color(0.08, 0.06, 0.05, 0.85), COL_GOLD.darkened(0.4), 2))


func _box(bg: Color, border: Color, w: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(w)
	s.set_corner_radius_all(6)
	return s
