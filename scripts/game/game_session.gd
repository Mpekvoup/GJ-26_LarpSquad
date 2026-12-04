extends Node
## Партия игрока: здоровье, рука карт, баффы, награды за тайлы и временный бой.
## Слушает гексовое поле (HexBoard) и управляет рукой карт (card_hand.gd).
##
## Бой — ЗАГЛУШКА до нормальной боевой системы: решается сразу при входе на тайл.
##   У врага HP = 2 + 2*сила, урон за раунд = сила. Герой бьёт первым.
##   Раундов = ceil(HP врага / атака); враг успевает ударить (раундов - 1) раз,
##   каждый удар уменьшается на защиту. Баффы атаки/защиты сгорают после боя.
##
## Награды — тоже заглушка до бросков костей: шанс редкой карты растёт со сложностью.

const CardData = preload("res://scripts/game/cards/card_data.gd")
const CardHand = preload("res://scripts/ui/card_hand.gd")
const ENEMY_NAMES := ["", "Slimes", "Wolves", "Goblins"]

@export var board: Node3D
## Все карты, которые могут выпасть.
@export var card_pool: Array[Resource] = []

@export_group("Hero")
@export var max_hp := 12
@export var base_attack := 3
@export var hand_limit := 5
@export var start_hand := 3

@export_group("Rewards")
## Шанс найти потерянную карту на пустом тайле.
@export_range(0.0, 1.0) var lost_card_chance := 0.25
## Шанс, что награда за врагов будет редкой, для силы 1 / 2 / 3.
@export var rare_chance_by_strength := PackedFloat32Array([0.15, 0.35, 0.55])
@export var treasure_cards := 2
@export_range(0.0, 1.0) var treasure_rare_chance := 0.7

var hp := 12
var hand: Array = []
var attack_bonus := 0
var defense_bonus := 0
var sneak := false

var _rng := RandomNumberGenerator.new()
var _hand_ui: CardHand
var _stats: Label
var _message: Label
var _message_tween: Tween
var _skip_next_tile := false
var _dead := false


func _ready() -> void:
	_rng.randomize()
	hp = max_hp
	_build_ui()
	if board == null:
		push_error("GameSession: не назначено поле (board)")
		return
	board.tile_entered.connect(_on_tile_entered)
	board.level_started.connect(_on_level_started)
	board.move_finished.connect(_refresh_ui)
	# Стартовая рука — разные обычные карты, без повторов.
	var commons := card_pool.filter(func(c): return c.rarity == CardData.Rarity.COMMON)
	commons.shuffle()
	for i in start_hand:
		hand.append(commons[i] if i < commons.size() else _random_card(0.0))
	_refresh_ui()


func _process(_delta: float) -> void:
	# Карты активны, только когда игрок может ходить.
	if _hand_ui and board:
		_hand_ui.set_enabled(not _dead and not board.is_busy())


# ---------------------------------------------------------------- карты

func play_card(index: int) -> void:
	if _dead or board.is_busy() or index < 0 or index >= hand.size():
		return
	var card: CardData = hand[index]
	match card.effect:
		CardData.Effect.STRENGTH:
			attack_bonus += card.value
			_show("Strength: +%d attack in the next fight" % card.value)
		CardData.Effect.SHIELD:
			defense_bonus += card.value
			_show("Shield: +%d defense in the next fight" % card.value)
		CardData.Effect.HEAL:
			if hp >= max_hp:
				_show("HP is already full")
				return
			var before := hp
			hp = mini(max_hp, hp + card.value)
			_show("Healed %d HP" % (hp - before))
		CardData.Effect.HASTE:
			if board.move_range > 1:
				_show("Haste is already active")
				return
			board.set_move_range(card.value)
			_show("Haste: your next step reaches %d hexes" % card.value)
		CardData.Effect.SNEAK:
			if sneak:
				_show("Sneak is already active")
				return
			sneak = true
			_show("Sneak: the next enemy tile is passed without a fight")
	hand.remove_at(index)
	_refresh_ui()


func add_card(card: CardData) -> bool:
	if hand.size() >= hand_limit:
		return false
	hand.append(card)
	return true


func _random_card(rare_chance: float) -> CardData:
	var want_rare := _rng.randf() < rare_chance
	var pool: Array = []
	for c in card_pool:
		if (c.rarity == CardData.Rarity.RARE) == want_rare:
			pool.append(c)
	if pool.is_empty():
		pool = card_pool
	return pool[_rng.randi() % pool.size()]


## Выдать карты наградой; возвращает текст для сообщения.
func _give_cards(count: int, rare_chance: float) -> String:
	var got: Array[String] = []
	var lost := 0
	for i in count:
		var c := _random_card(rare_chance)
		if add_card(c):
			got.append(c.title)
		else:
			lost += 1
	var txt := ""
	if not got.is_empty():
		txt = "Got: " + ", ".join(got)
	if lost > 0:
		txt += ("  ·  " if txt else "") + "hand is full, %d card(s) lost" % lost
	return txt


# ---------------------------------------------------------------- тайлы

func _on_level_started(level: int) -> void:
	# Стартовый тайл уровня — не событие, награду за него не даём.
	_skip_next_tile = true
	if level > 1:
		_show("Level %d" % level)


func _on_tile_entered(tile: Dictionary, first_time: bool) -> void:
	if _skip_next_tile:
		_skip_next_tile = false
		_refresh_ui()
		return
	if not first_time:
		_refresh_ui()
		return
	match tile.type:
		board.TileType.EMPTY:
			if _rng.randf() < lost_card_chance:
				_show("Found a lost card!  " + _give_cards(1, 0.0))
		board.TileType.ENEMY:
			_resolve_enemies(tile)
		board.TileType.TREASURE:
			_show("Treasure!  " + _give_cards(treasure_cards, treasure_rare_chance))
		board.TileType.EXIT:
			_show("Found the way down...")
	_refresh_ui()


func _resolve_enemies(tile: Dictionary) -> void:
	var s: int = clampi(tile.difficulty, 1, 3)
	var enemy_name: String = ENEMY_NAMES[s]
	if sneak:
		sneak = false
		_show("Snuck past the %s" % enemy_name.to_lower())
		return
	var enemy_hp := 2 + 2 * s
	var atk := base_attack + attack_bonus
	var rounds := ceili(float(enemy_hp) / float(atk))
	var hit := maxi(0, s - defense_bonus)
	var damage := (rounds - 1) * hit
	attack_bonus = 0
	defense_bonus = 0
	hp -= damage
	if hp <= 0:
		hp = 0
		_die(enemy_name)
		return
	var rare: float = rare_chance_by_strength[s - 1] if s - 1 < rare_chance_by_strength.size() else 0.5
	var reward := _give_cards(1, rare)
	_show("Beat the %s (strength %d), took %d damage.  %s" % [enemy_name.to_lower(), s, damage, reward])


func _die(enemy_name: String) -> void:
	_dead = true
	board.set_input_locked(true)
	_show("The %s got you. The Dungeon Master laughs..." % enemy_name.to_lower(), 4.0)
	_refresh_ui()
	await get_tree().create_timer(3.0).timeout
	get_tree().reload_current_scene()


# ---------------------------------------------------------------- интерфейс

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)

	_hand_ui = CardHand.new()
	layer.add_child(_hand_ui)
	_hand_ui.card_clicked.connect(play_card)

	_stats = Label.new()
	_stats.anchor_left = 1.0
	_stats.anchor_right = 1.0
	_stats.offset_left = -320
	_stats.offset_right = -16
	_stats.offset_top = 12
	_stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_stats, 18)
	layer.add_child(_stats)

	_message = Label.new()
	_message.anchor_left = 0.5
	_message.anchor_right = 0.5
	_message.offset_left = -360
	_message.offset_right = 360
	_message.offset_top = 128
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.modulate.a = 0.0
	_style_label(_message, 20)
	layer.add_child(_message)


func _style_label(l: Label, size: int) -> void:
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)


func _refresh_ui() -> void:
	if _hand_ui:
		_hand_ui.set_cards(hand)
	if _stats:
		var lines := ["HP %d / %d" % [hp, max_hp]]
		var atk := "ATK %d" % base_attack
		if attack_bonus > 0:
			atk += " (+%d)" % attack_bonus
		if defense_bonus > 0:
			atk += "   DEF +%d" % defense_bonus
		lines.append(atk)
		var flags: Array[String] = []
		if board and board.move_range > 1:
			flags.append("Haste %d" % board.move_range)
		if sneak:
			flags.append("Sneak")
		if not flags.is_empty():
			lines.append("  ·  ".join(flags))
		lines.append("Cards %d / %d" % [hand.size(), hand_limit])
		_stats.text = "\n".join(lines)


func _show(text: String, time := 2.6) -> void:
	_message.text = text
	if _message_tween:
		_message_tween.kill()
	_message.modulate.a = 1.0
	_message_tween = create_tween()
	_message_tween.tween_interval(time)
	_message_tween.tween_property(_message, "modulate:a", 0.0, 0.6)
