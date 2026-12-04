extends Node
## Партия игрока: здоровье, рука карт, баффы, награды за тайлы и временный бой.
## Слушает гексовое поле (HexBoard) и управляет рукой карт (card_hand.gd).
##
## Бой ведёт BattleManager (battle_manager.gd) на отдельной арене: сюда приходит
## только встреча с треугольником, урон по герою и награда за каждую группу.
## Баффы атаки/защиты держатся весь бой и сгорают после него.
##
## Награды — тоже заглушка до бросков костей: шанс редкой карты растёт со сложностью.

const CardData = preload("res://scripts/game/cards/card_data.gd")
const CardHand = preload("res://scripts/ui/card_hand.gd")
const DmDialogue = preload("res://scripts/ui/dm_dialogue.gd")

@export var board: Node3D
## Бой на арене (battle_manager.gd).
@export var battle: Node3D
## Реплики DM сверху экрана; если не назначено — создаётся само.
@export var dialogue: CanvasLayer
## Все карты, которые могут выпасть.
@export var card_pool: Array[Resource] = []

@export_group("Hero")
@export var max_hp := 12
@export var base_attack := 3
@export var hand_limit := 5
@export var start_hand := 3

@export_group("Rewards")
## Шанс, что награда за врагов будет редкой, для силы 1 / 2 / 3.
@export var rare_chance_by_strength := PackedFloat32Array([0.15, 0.35, 0.55])
@export var treasure_cards := 2
@export_range(0.0, 1.0) var treasure_rare_chance := 0.7

var hp := 12
var hand: Array = []
var attack_bonus := 0
var defense_bonus := 0

var _rng := RandomNumberGenerator.new()
var _hand_ui: CardHand
var _stats: Label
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
	board.enemy_encountered.connect(_resolve_enemy)
	board.level_started.connect(_on_level_started)
	board.move_finished.connect(_refresh_ui)
	if battle:
		battle.group_defeated.connect(_on_group_defeated)
		battle.battle_finished.connect(_on_battle_finished)
	# Стартовая рука — разные обычные карты, без повторов.
	var commons := card_pool.filter(func(c): return c.rarity == CardData.Rarity.COMMON)
	commons.shuffle()
	for i in start_hand:
		hand.append(commons[i] if i < commons.size() else _random_card(0.0))
	_refresh_ui()


func _process(_delta: float) -> void:
	# Карты активны, только когда игрок может ходить.
	if _hand_ui and board:
		var free: bool = battle.awaiting_input() if _in_battle() else not board.is_busy()
		_hand_ui.set_enabled(not _dead and free)


# ---------------------------------------------------------------- карты

## Разыгрывание карты молча: эффект виден по статам справа сверху.
## Сообщение — только если карту сейчас сыграть нельзя.
func play_card(index: int) -> void:
	if _dead or index < 0 or index >= hand.size():
		return
	if (_in_battle() and not battle.awaiting_input()) or (not _in_battle() and board.is_busy()):
		return
	var card: CardData = hand[index]
	if _in_battle() and card.effect == CardData.Effect.HASTE:
		_show("Not in the middle of a fight")
		return
	match card.effect:
		CardData.Effect.STRENGTH:
			attack_bonus += card.value
		CardData.Effect.SHIELD:
			defense_bonus += card.value
		CardData.Effect.HEAL:
			if hp >= max_hp:
				_show("HP is already full")
				return
			hp = mini(max_hp, hp + card.value)
		CardData.Effect.HASTE:
			if board.move_range > 1:
				_show("Haste is already active")
				return
			board.set_move_range(card.value)
		CardData.Effect.SNEAK:
			if _in_battle():
				# В бою Sneak — попытка побега с арены (50 на 50); карта тратится в любом случае.
				hand.remove_at(index)
				battle.try_escape()
				_refresh_ui()
				return
			if board.hidden_steps > 0:
				_show("You are already hidden")
				return
			board.set_hidden(card.value)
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
		board.TileType.TREASURE:
			_show("Treasure!  " + _give_cards(treasure_cards, treasure_rare_chance))
		board.TileType.EXIT:
			_show("Found the way down...")
	_refresh_ui()


## Встреча с треугольником — в бой (или в очередь уже идущего боя).
func _resolve_enemy(enemy: Dictionary) -> void:
	if _dead:
		return
	battle.register(enemy)


func _in_battle() -> bool:
	return battle != null and battle.active


func _on_group_defeated(group: Dictionary) -> void:
	var s: int = group.strength
	var rare: float = rare_chance_by_strength[s - 1] if s - 1 < rare_chance_by_strength.size() else 0.5
	_show("The %s are beaten.  %s" % [str(group.name).to_lower(), _give_cards(1, rare)])
	_refresh_ui()


func _on_battle_finished() -> void:
	attack_bonus = 0
	defense_bonus = 0
	_refresh_ui()


## Для BattleManager.
func attack() -> int:
	return base_attack + attack_bonus


func is_dead() -> bool:
	return _dead


func take_damage(amount: int) -> void:
	if _dead or amount <= 0:
		return
	hp = maxi(0, hp - amount)
	if hp <= 0:
		_die("monsters")
		return
	_refresh_ui()


func _die(enemy_name: String) -> void:
	_dead = true
	board.set_input_locked(true)
	_show("The %s got you. The Dungeon Master laughs..." % enemy_name, 4.0)
	_refresh_ui()
	await get_tree().create_timer(3.0).timeout
	get_tree().reload_current_scene()


# ---------------------------------------------------------------- интерфейс

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)

	# 3D-карты висят на камере: всегда в кадре, и на них действует постобработка.
	_hand_ui = CardHand.new()
	_hand_ui.card_clicked.connect(play_card)
	var cam: Camera3D = board.camera if board else get_viewport().get_camera_3d()
	_hand_ui.camera = cam
	cam.add_child.call_deferred(_hand_ui)
	# Карты раздаются, когда камера закончила подлёт к столу.
	var intro: Node = board.intro if board else null
	if intro and intro.get("enabled") and intro.has_signal("finished"):
		intro.connect("finished", _hand_ui.deal, CONNECT_ONE_SHOT)
	else:
		_hand_ui.deal.call_deferred()

	_stats = Label.new()
	_stats.anchor_left = 1.0
	_stats.anchor_right = 1.0
	_stats.offset_left = -320
	_stats.offset_right = -16
	_stats.offset_top = 12
	_stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_stats, 18)
	layer.add_child(_stats)

	if dialogue == null:
		dialogue = DmDialogue.new()
		add_child(dialogue)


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
		if board and board.hidden_steps > 0:
			flags.append("Hidden")
		if not flags.is_empty():
			lines.append("  ·  ".join(flags))
		lines.append("Cards %d / %d" % [hand.size(), hand_limit])
		_stats.text = "\n".join(lines)


## Сообщение игроку — репликой DM сверху экрана.
func _show(text: String, time := 2.6) -> void:
	dialogue.say(text, time)
