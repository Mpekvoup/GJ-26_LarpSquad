extends Node
## Партия игрока: здоровье, рука карт, баффы, награды за тайлы и временный бой.
## Слушает гексовое поле (HexBoard) и управляет рукой карт (card_hand.gd).
##
## Бой ведёт BattleManager (battle_manager.gd) на отдельной арене: сюда приходит
## только встреча с треугольником, урон по герою и награда за каждую группу.
## Баффы атаки/защиты держатся весь бой и сгорают после него.
##
## Награды — тоже заглушка до бросков костей: шанс редкой карты растёт со сложностью.

## Героя ударили (HeartGauge: вспышка, виньетка, тряска).
signal damaged(amount: int)

const CardData = preload("res://scripts/game/cards/card_data.gd")
const CardHand = preload("res://scripts/ui/card_hand.gd")
const DmDialogue = preload("res://scripts/ui/dm_dialogue.gd")
const QuestLog = preload("res://scripts/ui/quest_log.gd")
const DeathScreen = preload("res://scripts/ui/death_screen.gd")
const PauseMenu = preload("res://scripts/ui/pause_menu.gd")
const Sfx = preload("res://scripts/game/sfx.gd")
const ForkMap = preload("res://scripts/ui/fork_map.gd")
const Auction = preload("res://scripts/ui/auction.gd")
const CardLibrary = preload("res://scripts/ui/card_library.gd")
const CardDeck = preload("res://scripts/ui/card_deck.gd")
const DeckScreen = preload("res://scripts/ui/deck_screen.gd")
const ManaBar = preload("res://scripts/ui/mana_bar.gd")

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
@export var hand_limit := 8
## Колода (3D-стопка слева снизу): сюда уходят награды, не влезшие в руку.
@export var deck_limit := 16
@export var start_hand := 3

@export_group("Rewards")
## Шанс, что награда за врагов будет редкой, для силы 1 / 2 / 3.
@export var rare_chance_by_strength := PackedFloat32Array([0.15, 0.35, 0.55])
## Какая доля «редких» наград — эпик и легендарка (остальное — просто редкие).
@export_range(0.0, 1.0) var epic_share := 0.25
@export_range(0.0, 1.0) var legendary_share := 0.15
@export var treasure_cards := 2
@export_range(0.0, 1.0) var treasure_rare_chance := 0.7

var hp := 12
var hand: Array = []
var deck: Array = []   ## карты в колоде (до deck_limit)
var _deck3d: Node3D
var _deck_screen: Node
var attack_bonus := 0
var defense_bonus := 0
## Заряд на следующий удар в бою (карта Ricochet).
var ricochet := false
## Бонус к первому удару боя: d4, если герой выиграл бросок d8 на инициативу.
var first_strike_bonus := 0
## Карта Dodge: следующая атака врагов по герою промахивается.
var dodge := false
## Выбранная карта атаки (меч или Fireball): следующий клик по врагу — удар ею.
var armed: CardData = null
## Меч поднят — для совместимости (то же, что armed == sword_card).
var sword_ready: bool:
	get: return armed != null and armed == sword_card
## Карта меча — всегда в руке (первой), в награды не выпадает.
var sword_card: CardData

var _rng := RandomNumberGenerator.new()
var _hand_ui: CardHand
var _shown: Array = []   ## карты, показанные в руке (на арене без BOARD_ONLY)
var _stats: Label
var _skip_next_tile := false
var _dead := false
var _quests: QuestLog
var _death: DeathScreen
## Для экрана смерти: сколько стай побеждено и сундуков открыто.
var _packs_slain := 0
## Синяя мана для спелл-карт на арене: копится за атаки, обнуляется после боя.
@export var max_mana := 5
@export var mana_per_attack := 1
var mana := 0
var _mana_ui: CanvasLayer
var _chests_opened := 0


## Карты, которые добавляются в колоду из кода (не надо трогать сцену).
const EXTRA_CARDS := [
	preload("res://data/cards/slingshot.tres"),
	preload("res://data/cards/bow.tres"),
	preload("res://data/cards/poison.tres"),
]
## Карты атаки: выбираются кликом, бьют кликом по врагу.
const ATTACKS := [CardData.Effect.SWORD, CardData.Effect.FIREBALL, CardData.Effect.SLINGSHOT, CardData.Effect.BOW]
const BOARD_ONLY := [CardData.Effect.HASTE, CardData.Effect.INSIGHT]   ## не влияют на бой — на арене скрыты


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
	board.path_chosen.connect(_on_path_chosen)
	board.move_finished.connect(_refresh_ui)
	if battle:
		battle.group_defeated.connect(_on_group_defeated)
		battle.battle_finished.connect(_on_battle_finished)
		battle.battle_started.connect(_refresh_ui)
	# Квесты уровня справа (по врагам и сундукам на доске).
	_quests = QuestLog.new()
	add_child(_quests)
	_quests.setup(board, battle)
	_quests.quest_completed.connect(_on_quest_completed)
	# Новые карты (рогатка, лук) — добавляем в колоду, если их нет в сцене.
	for c in EXTRA_CARDS:
		if not card_pool.has(c):
			card_pool.append(c)
	# Меч — постоянная карта, первой в руке.
	for c in card_pool:
		if c.effect == CardData.Effect.SWORD:
			sword_card = c
	if sword_card:
		hand.append(sword_card)
	# Стартовая рука — разные обычные карты, без повторов (меч не считается).
	var commons := _reward_pool().filter(func(c): return c.rarity == CardData.Rarity.COMMON)
	commons.shuffle()
	for i in start_hand:
		hand.append(commons[i] if i < commons.size() else _random_card(0.0))
	_refresh_ui()


func _process(_delta: float) -> void:
	# Карты активны, только когда игрок может ходить.
	if _hand_ui and board:
		var free: bool = battle.awaiting_input() if _in_battle() else not board.is_busy()
		_hand_ui.set_enabled(not _dead and free)
		if _deck3d:
			_deck3d.set_enabled(not _dead and free)
	if _mana_ui:
		_mana_ui.set_shown(_in_battle() and not _dead)


# ---------------------------------------------------------------- карты

## Разыгрывание карты молча: эффект виден по статам справа сверху.
## Сообщение — только если карту сейчас сыграть нельзя.
func play_card(index: int) -> void:
	if _dead or index < 0 or index >= hand.size():
		return
	if (_in_battle() and not battle.awaiting_input()) or (not _in_battle() and board.is_busy()):
		return
	var card: CardData = hand[index]
	# Спелл на арене требует ману (выбор Fireball — тоже; тратится при броске).
	if _in_battle() and card.mana_cost > 0 and mana < card.mana_cost and armed != card:
		_show("Not enough mana: %d needed. Attack to charge it." % card.mana_cost)
		Sfx.play("error")
		if _mana_ui:
			_mana_ui.deny()
		return
	if _in_battle() and card.effect in [CardData.Effect.HASTE, CardData.Effect.INSIGHT]:
		_show("Not in the middle of a fight")
		Sfx.play("error")
		return
	if not _in_battle() and (card.effect in ATTACKS or card.effect in [CardData.Effect.RICOCHET, CardData.Effect.DODGE, CardData.Effect.POISON]):
		_show("Only in a fight")
		Sfx.play("error")
		return
	if card.effect in ATTACKS:
		# Карта атаки не тратится по клику: она выбирается (или снимается), удар — кликом по врагу.
		arm(null if armed == card else card)
		return
	match card.effect:
		CardData.Effect.STRENGTH:
			attack_bonus += card.value
		CardData.Effect.SHIELD:
			defense_bonus += card.value
			Sfx.play("shield")
		CardData.Effect.HEAL:
			if hp >= max_hp:
				_show("HP is already full")
				Sfx.play("error")
				return
			hp = mini(max_hp, hp + card.value)
			Sfx.play("heal")
		CardData.Effect.HASTE:
			if board.move_range > 1:
				_show("Haste is already active")
				return
			board.set_move_range(card.value)
		CardData.Effect.SNEAK:
			if _in_battle() and battle.is_boss_fight():
				_show("There is no running from this fight.")
				Sfx.play("error")
				return
			if _in_battle():
				# В бою Sneak — попытка побега с арены (50 на 50); карта тратится в любом случае.
				spend_mana(card.mana_cost)
				hand.remove_at(index)
				battle.try_escape()
				_refresh_ui()
				return
			if board.hidden_steps > 0:
				_show("You are already hidden")
				return
			board.set_hidden(card.value)
		CardData.Effect.INSIGHT:
			if board.insight_steps > 0:
				_show("The eye is already open")
				return
			board.set_insight(card.value)
			_show("The eye opens... for one move.")
		CardData.Effect.RICOCHET:
			if ricochet:
				_show("Ricochet is already charged")
				return
			ricochet = true
		CardData.Effect.POISON:
			battle.throw_poison(card.value, 3)
		CardData.Effect.DODGE:
			if dodge:
				_show("Dodge is already ready")
				return
			dodge = true
	if card.effect not in [CardData.Effect.HEAL, CardData.Effect.SHIELD]:
		Sfx.play("card_play")
	if _in_battle():
		spend_mana(card.mana_cost)
	hand.remove_at(index)
	_refresh_ui()


## Карты, которые видно в руке: на арене — только те, что влияют на бой
## (Haste и Insight работают лишь на доске и прячутся до конца боя).
func _visible_hand() -> Array:
	if not _in_battle():
		return hand.duplicate()
	return hand.filter(func(c): return c.effect not in BOARD_ONLY)


## Клик по карте в руке: индекс видимой карты → индекс в hand.
func _on_card_clicked(i: int) -> void:
	if i >= 0 and i < _shown.size():
		play_card(hand.find(_shown[i]))


## Подсказка при наведении на карту в бою: что делают левый и правый клик.
func _card_hint(i: int) -> String:
	if _dead or not _in_battle() or i < 0 or i >= _shown.size():
		return ""
	var card: CardData = _shown[i]
	var use := "LEFT CLICK — USE"
	if card.mana_cost > 0 and mana < card.mana_cost and armed != card:
		use = "LEFT CLICK — USE (needs %d mana)" % card.mana_cost
	var sac := "RIGHT CLICK — SACRIFICE  +1 MANA"
	if card == sword_card:
		sac = "The sword cannot be sacrificed"
	elif mana >= max_mana:
		sac = "RIGHT CLICK — SACRIFICE (mana is full)"
	return use + "
" + sac


## Правый клик по карте на арене: карта сгорает и даёт 1 ману. Меч не жертвуется.
func _on_card_sacrificed(i: int) -> void:
	if _dead or i < 0 or i >= _shown.size():
		return
	if not _in_battle():
		_show("Sacrifice cards for mana only in a fight.")
		Sfx.play("error")
		return
	if not battle.awaiting_input():
		return
	var card: CardData = _shown[i]
	if card == sword_card:
		_show("The sword cannot be sacrificed.")
		Sfx.play("error")
		return
	if mana >= max_mana:
		_show("Your mana is already full.")
		Sfx.play("error")
		if _mana_ui:
			_mana_ui.deny()
		return
	if armed == card:
		arm(null)
	_hand_ui.burn(card)
	hand.erase(card)
	var got := gain_mana(1)
	Sfx.play("fire_cast", -4.0, 1.5)
	Sfx.play("quest_tick", 2.0, 1.4)
	battle.mana_popup(got)
	_refresh_ui()


## Клик по колоде: экран колоды (только на доске, не посреди боя).
func _on_deck_clicked() -> void:
	if _dead:
		return
	if _in_battle():
		_show("Not in the middle of a fight.")
		Sfx.play("error")
		return
	_deck_screen.open()


## Взять карту из колоды в руку. false — рука полна.
func take_from_deck(i: int) -> bool:
	if i < 0 or i >= deck.size() or _card_count() >= hand_limit:
		return false
	hand.append(deck[i])
	deck.remove_at(i)
	_refresh_ui()
	return true


## Отложить карту из руки в колоду (меч нельзя). false — колода полна.
func put_in_deck(card: CardData) -> bool:
	if card == sword_card or not hand.has(card) or deck.size() >= deck_limit:
		return false
	if armed == card:
		arm(null)
	hand.erase(card)
	deck.append(card)
	_refresh_ui()
	return true


func add_card(card: CardData) -> bool:
	if _card_count() >= hand_limit:
		return false
	hand.append(card)
	return true


## Карт в руке без меча (лимит руки меч не занимает).
func _card_count() -> int:
	return hand.filter(func(c): return c != sword_card).size()


## Карты, которые могут выпасть: всё, кроме меча.
func _reward_pool() -> Array:
	return card_pool.filter(func(c): return c.effect != CardData.Effect.SWORD)


func set_sword_ready(value: bool) -> void:
	arm(sword_card if value else null)


## Выбрать карту атаки (меч / Fireball) или снять выбор (null).
func arm(card: CardData) -> void:
	armed = card if card != null and hand.has(card) else null
	if _hand_ui:
		_hand_ui.set_selected(armed)
	if armed:
		var lines := {
			CardData.Effect.SWORD: "Choose your target.",
			CardData.Effect.FIREBALL: "Where should the fire go?",
			CardData.Effect.SLINGSHOT: "Pick a head to bonk.",
			CardData.Effect.BOW: "Take aim.",
		}
		_show(lines.get(armed.effect, "Choose your target."), 1.6)
		Sfx.play("draw_sword" if armed == sword_card else "card_select")


## Меч возвращается в руку после удара (выезжает снизу, как новая карта).
func return_sword() -> void:
	if sword_card and not hand.has(sword_card):
		hand.insert(0, sword_card)
		_refresh_ui()


## Случайная карта: rare_chance — шанс чего-то не обычного; из него
## legendary_share — легендарка, epic_share — эпик, остальное — редкая.
func _random_card(rare_chance: float) -> CardData:
	var r := _rng.randf()
	var want: int = CardData.Rarity.COMMON
	if r < rare_chance * legendary_share:
		want = CardData.Rarity.LEGENDARY
	elif r < rare_chance * (legendary_share + epic_share):
		want = CardData.Rarity.EPIC
	elif r < rare_chance:
		want = CardData.Rarity.RARE
	# Если карт такой редкости нет — берём ближайшую попроще.
	var all := _reward_pool()
	for tier in range(want, -1, -1):
		var pool := all.filter(func(c): return c.rarity == tier)
		if not pool.is_empty():
			return pool[_rng.randi() % pool.size()]
	return all[_rng.randi() % all.size()]


## Выдать карты наградой; возвращает текст для сообщения.
func _give_cards(count: int, rare_chance: float) -> String:
	var got: Array[String] = []
	var lost := 0
	var to_deck: Array[String] = []
	for i in count:
		var c := _random_card(rare_chance)
		if add_card(c):
			got.append(c.title)
		elif deck.size() < deck_limit:
			# Рука полна — карта уходит в колоду.
			deck.append(c)
			to_deck.append(c.title)
		else:
			lost += 1
	var txt := ""
	if not got.is_empty():
		txt = "Got: " + ", ".join(got)
	if not to_deck.is_empty():
		txt += ("  ·  " if txt else "") + "to the deck: " + ", ".join(to_deck)
	if lost > 0:
		txt += ("  ·  " if txt else "") + "hand and deck are full, %d card(s) lost" % lost
	return txt


# ---------------------------------------------------------------- тайлы

## Тропа с развилки: Shrine лечит, Card Cache даёт случайную карту.
## (Враги и сундуки тропы уже учтены доской при генерации уровня.)
func _on_path_chosen(path: Dictionary) -> void:
	var heal: int = path.get("heal", 0)
	if heal > 0:
		hp = mini(max_hp, hp + heal)
		Sfx.play("heal")
	if path.get("card", 0) > 0:
		var c: CardData = _random_card(0.3)
		if c and add_card(c):
			Sfx.play("deal")
			_show("You found a card: %s." % c.title)
		else:
			_show("Your hand is full, the card stays behind.")
	_refresh_ui()


func _on_level_started(level: int) -> void:
	# Стартовый тайл уровня — не событие, награду за него не даём.
	_skip_next_tile = true
	if level > 1:
		_show("Level %d" % level)
		Sfx.play("level")
	match board.boss_for_level(level):
		"mini": _show("A warlord guards the way down. Beat him to descend.", 3.5)
		"super": _show("The Dread King waits at the stairs. Prepare yourself.", 3.5)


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
			_chests_opened += 1
			_show("Treasure!  " + _give_cards(treasure_cards, treasure_rare_chance))
		board.TileType.EXIT:
			_show("The way down!")
	_refresh_ui()


## Встреча с треугольником — в бой (или в очередь уже идущего боя).
func _resolve_enemy(enemy: Dictionary) -> void:
	if _dead:
		return
	battle.register(enemy)


func _in_battle() -> bool:
	return battle != null and battle.active


func _on_group_defeated(group: Dictionary) -> void:
	_packs_slain += 1
	# Босс: больше карт и лучше; за супербосса ещё и лечение.
	if group.has("boss"):
		var superb: bool = group.boss == "super"
		if superb:
			hp = mini(max_hp, hp + 10)
			Sfx.play("heal")
		_show("%s falls!  %s" % [group.name, _give_cards(3 if superb else 2, 1.0 if superb else 0.6)], 3.5)
		_refresh_ui()
		return
	var s: int = group.strength
	var rare: float = rare_chance_by_strength[s - 1] if s - 1 < rare_chance_by_strength.size() else 0.5
	_show("The %s are beaten.  %s" % [str(group.name).to_lower(), _give_cards(1, rare)])
	_refresh_ui()


## Квест выполнен — награда картой.
func _on_quest_completed(q: Dictionary) -> void:
	if _dead:
		return
	_show("Quest done: %s.  %s" % [q.text, _give_cards(1, q.rare)])
	_refresh_ui()


func _on_battle_finished() -> void:
	attack_bonus = 0
	defense_bonus = 0
	ricochet = false
	first_strike_bonus = 0
	dodge = false
	mana = 0
	_update_mana()
	set_sword_ready(false)
	return_sword()
	_refresh_ui()


## Урон мечом (без зарядов Fireball и бонуса первого удара).
func attack() -> int:
	return (sword_card.value if sword_card else 0) + attack_bonus


## Удар мечом на арене: урон и бьёт ли он всех (Ricochet). Заряды карт тратятся,
## меч уходит из руки до конца хода (return_sword()).
func next_strike() -> Dictionary:
	var card: CardData = armed if armed else sword_card
	var kind := "sword"
	if card != null:
		match card.effect:
			CardData.Effect.FIREBALL: kind = "fire"
			CardData.Effect.SLINGSHOT: kind = "stone"
			CardData.Effect.BOW: kind = "arrow"
	# Урон = бросок d4 (кидает арена) + бонус. Бонус карты — value (Fireball +2),
	# у меча ещё баффы атаки; у снарядов баффы меча не действуют.
	var bonus: int = attack() if kind == "sword" else card.value
	if kind == "fire":
		spend_mana(card.mana_cost)
	var strike := {"bonus": bonus + first_strike_bonus, "dice": 4, "all": ricochet, "kind": kind, "fire": kind == "fire"}
	first_strike_bonus = 0
	ricochet = false
	arm(null)
	hand.erase(card)   # меч вернётся после хода, Fireball потрачен
	_refresh_ui()
	return strike


## Мана за атаку (зовёт арена после удара мечом / луком / рогаткой). Возвращает прибавку.
func gain_mana(amount := -1) -> int:
	var add := mana_per_attack if amount < 0 else amount
	var before := mana
	mana = mini(max_mana, mana + add)
	_update_mana()
	return mana - before


func spend_mana(amount: int) -> void:
	if amount <= 0:
		return
	mana = maxi(0, mana - amount)
	_update_mana()


func _update_mana() -> void:
	if _mana_ui:
		_mana_ui.set_mana(mana, max_mana)


func is_dead() -> bool:
	return _dead


func take_damage(amount: int, source := "monsters") -> void:
	if _dead or amount <= 0:
		return
	hp = maxi(0, hp - amount)
	damaged.emit(amount)
	if hp <= 0:
		_die(source)
		return
	_refresh_ui()


func _die(enemy_name: String) -> void:
	_dead = true
	board.set_input_locked(true)
	arm(null)
	if _in_battle():
		battle.hero_down()
	_refresh_ui()
	# Фигурка падает, сердце гаснет — и только потом экран смерти.
	await get_tree().create_timer(1.1).timeout
	if _quests:
		_quests.visible = false
	if _hand_ui:
		create_tween().tween_property(_hand_ui, "position:y", _hand_ui.position.y - 0.4, 0.6) 			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	_death.show_death("The %s got you." % enemy_name, [
		["Depth reached", "level %d" % board.level],
		["Packs slain", str(_packs_slain)],
		["Chests opened", str(_chests_opened)],
		["Cards in hand", str(_card_count())],
	])


# ---------------------------------------------------------------- интерфейс

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)

	# 3D-карты висят на камере: всегда в кадре, и на них действует постобработка.
	_hand_ui = CardHand.new()
	_hand_ui.card_clicked.connect(_on_card_clicked)
	_hand_ui.card_sacrificed.connect(_on_card_sacrificed)
	_hand_ui.hint_provider = _card_hint
	var cam: Camera3D = board.camera if board else get_viewport().get_camera_3d()
	_hand_ui.camera = cam
	cam.add_child.call_deferred(_hand_ui)
	# Колода слева снизу: парит на камере, клик — экран колоды.
	_deck3d = CardDeck.new()
	_deck3d.camera = cam
	_deck3d.max_cards = deck_limit
	_deck3d.clicked.connect(_on_deck_clicked)
	cam.add_child.call_deferred(_deck3d)
	_deck_screen = DeckScreen.new()
	_deck_screen.session = self
	add_child(_deck_screen)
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

	_mana_ui = ManaBar.new()
	add_child(_mana_ui)
	_update_mana.call_deferred()

	_death = DeathScreen.new()
	add_child(_death)

	# Развилка после уровня: две тропы, налево и направо.
	if board:
		var fork: Node = ForkMap.new()
		add_child(fork)
		board.fork_map = fork
		var auction: Node = Auction.new()
		auction.session = self
		add_child(auction)
		board.auction_ui = auction

	# Меню паузы (кнопка MENU / Esc): продолжить, в главное меню, выйти.
	# Библиотека карт: кнопка CARDS рядом с MENU, клавиша L.
	var library: Node = CardLibrary.new()
	library.session = self
	add_child(library)

	var pause := PauseMenu.new()
	pause.session = self
	add_child(pause)


func _style_label(l: Label, size: int) -> void:
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)


func _refresh_ui() -> void:
	if _deck3d:
		_deck3d.set_count(deck.size())
	if _hand_ui:
		_shown = _visible_hand()
		_hand_ui.set_cards(_shown)
	if _stats:
		var lines := ["HP %d / %d" % [hp, max_hp]]
		var flags: Array[String] = []
		if attack_bonus > 0:
			flags.append("DMG +%d" % attack_bonus)
		if defense_bonus > 0:
			flags.append("DEF +%d" % defense_bonus)
		if board and board.move_range > 1:
			flags.append("Haste %d" % board.move_range)
		if board and board.hidden_steps > 0:
			flags.append("Hidden")
		if board and board.insight_steps > 0:
			flags.append("Insight")
		if ricochet:
			flags.append("Ricochet")
		if dodge:
			flags.append("Dodge")
		if first_strike_bonus > 0:
			flags.append("First strike +%d" % first_strike_bonus)
		if not flags.is_empty():
			lines.append("  ·  ".join(flags))
		_stats.text = "\n".join(lines)


## Сообщение игроку — репликой DM сверху экрана.
func _show(text: String, time := 2.6) -> void:
	dialogue.say(text, time)
