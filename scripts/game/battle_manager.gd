extends Node3D
## Бой на арене: один большой гекс на месте поля подземелья.
##
## Отвечает за:
##   - запуск и завершение боя (поле скрывается, арена появляется, и наоборот);
##   - регистрацию напавших групп и их очередь (register());
##   - создание врагов текущей группы на арене;
##   - проверку, что группа уничтожена, и выход следующей;
##   - возвращение на карту, когда побеждены все группы.
##
## Каждый треугольник на карте — группа:
##   NORMAL — 3 обычных врага; STRONG — 1 большой + 2 маленьких (обычных).
## Группа хранится отдельно: тип, враги (вид, HP, урон), состояние.
##
## Начало боя: герой и враги бросают d8 — у кого больше, тот ходит первым.
## Если первым ходит герой, он бросает d4: столько урона добавится к первому удару.
## Гоблины (сила 3) с шансом goblin_parry_chance парируют удар.
##
## Ход: карта меча, потом клик по врагу — герой бьёт (атака из GameSession), затем каждый живой враг
## бьёт героя (минус защита), затем враги на скрытой карте делают шаг —
## кто дошёл до героя, встаёт в очередь (вторая арена не запускается).
## Арена — модель big_boy.glb с материалом плиток; игрок и враги — заглушки
## (цилиндр и призмы).

signal battle_started
signal battle_finished
## Группа побеждена (GameSession выдаёт награду).
signal group_defeated(group: Dictionary)

enum State { QUEUED, FIGHTING, DEFEATED }

@export var board: Node3D
@export var session: Node
@export var camera: Camera3D
## Модель арены (один большой гекс). Ставится на место плиток поля
## и получает тот же материал, что плитки основной игры.
@export var arena_model: PackedScene = preload("res://assets/models/arena/big_boy.glb")

@export_group("Enemy stats (s — сила треугольника 1..3)")
## Обычный: HP = s + normal_hp_bonus, урон = ceil(s / 2).
@export var normal_hp_bonus := 1
## Большой: HP = big_hp_base + 2 * s, урон = s.
@export var big_hp_base := 3
## Шанс сбежать с арены картой Sneak.
@export_range(0.0, 1.0) var escape_chance := 0.5
## Надпись сверху на арене (имя группы, номер, подсказка). По умолчанию скрыта.
@export var show_header := false
## Шанс, что гоблин (сила 3) парирует удар героя (урон по нему — 0).
@export_range(0.0, 1.0) var goblin_parry_chance := 0.3
## Полёт камня из рогатки, с (стрела — почти вдвое быстрее).
@export var shot_time := 0.5
## Бросок d8 на инициативу в начале боя (и d4 бонуса, если герой ходит первым).
@export var roll_initiative := true
## Прыжок-выпад при ударе: время туда (и столько же обратно), высота дуги — доля радиуса арены.
@export var lunge_time := 0.24
@export var lunge_height := 0.18
## Время полёта огненного шара (карта Fireball), с.
@export var fireball_time := 0.45

const COL_EDGE := Color(1.0, 0.45, 0.15)
const COL_PLAYER := Color(1.0, 0.75, 0.3)
const FreakModels = preload("res://scripts/game/freak_models.gd")
const COL_ENEMY := Color(0.8, 0.1, 0.05)
const COL_HOVER := Color(1.0, 0.6, 0.3)
## Имена боссов (по виду: мини / супер).
const BOSS_NAMES := {"mini": "The Goblin Warlord", "super": "The Dread King"}
const COL_FIRE := Color(1.0, 0.3, 0.05)
const COL_POISON := Color(0.55, 1.0, 0.2)
const COL_ARROW := Color(0.55, 1.0, 0.6)
const COL_STONE := Color(1.0, 0.8, 0.45)
const Sfx = preload("res://scripts/game/sfx.gd")
const CardData = preload("res://scripts/game/cards/card_data.gd")

var active := false
## Очередь групп; первая — текущая.
var groups: Array[Dictionary] = []
var _waiting := false
var _wave := 0
var _hover: Dictionary = {}

var _center := Vector3.ZERO
var _radius := 0.5
var _forward := Vector3.FORWARD   ## от игрока к DM, по столу
var _right := Vector3.RIGHT
var _player: Node3D
var _ui: CanvasLayer
var _title: Label
var _hint: Label
var _blink: CanvasLayer   ## моргание при входе на арену и выходе с неё
var _dice: Node3D        ## бросок 3D-кубиков в центр арены (инициатива и бонус)


func _ready() -> void:
	visible = false
	_build_ui()
	_blink = preload("res://scripts/ui/blink.gd").new()
	add_child(_blink)
	_dice = preload("res://scripts/game/dice_thrower.gd").new()
	add_child(_dice)


## Можно ли сейчас бить врагов и играть карты.
func awaiting_input() -> bool:
	return active and _waiting


## Напавший треугольник: начинает бой или встаёт в очередь текущего.
func register(enemy: Dictionary) -> void:
	board.take_enemy(enemy)
	if enemy.has("boss"):
		_say("%s blocks the way down!" % BOSS_NAMES[enemy.boss])
	groups.append(_make_group(enemy))
	if active:
		_update_ui()
		_say("Another pack joins the fight.")
		return
	_start()


# ---------------------------------------------------------------- группы

func _make_group(enemy: Dictionary) -> Dictionary:
	if enemy.has("boss"):
		return _make_boss_group(enemy)
	var s: int = clampi(enemy.strength, 1, 3)
	var type: int = enemy.get("group_type", board.GroupType.NORMAL)
	var kinds := ["normal", "normal", "normal"]
	if type == board.GroupType.STRONG:
		kinds = ["big", "normal", "normal"]
	var units: Array[Dictionary] = []
	for k in kinds:
		var hp: int = (big_hp_base + 2 * s) if k == "big" else (s + normal_hp_bonus)
		var dmg: int = s if k == "big" else ceili(s / 2.0)
		units.append({"kind": k, "hp": hp, "max_hp": hp, "dmg": dmg, "node": null, "label": null})
	return {
		"type": type,
		"strength": s,
		"name": board.enemy_name(s),
		"units": units,
		"state": State.QUEUED,
		"source": enemy,   ## треугольник с карты
	}


## Босс: мини — один крупный гоблин; супер — ещё крупнее, с двумя гоблинами-стражами.
## Здоровье растёт с этажом. Боссов не оглушить, а с их арены не сбежать.
func _make_boss_group(enemy: Dictionary) -> Dictionary:
	var kind: String = enemy.boss
	var lvl: int = board.level
	var units: Array[Dictionary] = []
	if kind == "super":
		var hp := 26 + 2 * lvl
		units.append({"kind": "boss", "size_k": 0.3, "hp": hp, "max_hp": hp, "dmg": 4, "node": null, "label": null})
		for i in 2:
			var mhp := 3 + normal_hp_bonus
			units.append({"kind": "normal", "hp": mhp, "max_hp": mhp, "dmg": 2, "node": null, "label": null})
	else:
		var hp := 12 + lvl
		units.append({"kind": "boss", "size_k": 0.22, "hp": hp, "max_hp": hp, "dmg": 3, "node": null, "label": null})
	return {
		"type": board.GroupType.NORMAL,
		"strength": 3,
		"name": BOSS_NAMES[kind],
		"boss": kind,
		"units": units,
		"state": State.QUEUED,
		"source": enemy,
	}


## Идёт бой с боссом (с такой арены не сбежать).
func is_boss_fight() -> bool:
	return active and groups.any(func(g): return g.has("boss"))


func _current() -> Dictionary:
	return groups[0] if not groups.is_empty() else {}


func _alive(g: Dictionary) -> Array:
	return g.units.filter(func(u): return u.hp > 0)


# ---------------------------------------------------------------- бой

## Вход на арену: игрок моргает, и пока глаза закрыты, поле сменяется ареной.
## Новые нападающие во время моргания уже встают в очередь (active = true).
func _start() -> void:
	active = true
	_wave = 0
	board.begin_fight()
	await _blink.close_eyes()
	board.set_map_visible(false)
	_build_arena()
	visible = true
	_ui.visible = show_header
	battle_started.emit()
	_next_group()
	_waiting = false   # бить можно, когда глаза открылись и кубики брошены
	await _blink.open_eyes()
	if roll_initiative:
		await _initiative()
	if not active or session.is_dead():
		return
	_waiting = true


## Бросок d8 на инициативу (ничья — перебросить). Победил герой — бросает d4
## на бонус к первому удару; победили враги — они бьют первыми.
func _initiative() -> void:
	var g := _current()
	var gname := str(g.name)
	var r: Array = [0, 0]
	while r[0] == r[1]:
		r = await _dice.roll([
			{"sides": 8, "label": "YOU", "color": Color(1.0, 0.85, 0.45)},
			{"sides": 8, "label": gname.to_upper(), "color": Color(1.0, 0.45, 0.35)},
		], "ROLL FOR INITIATIVE")
		if r[0] == r[1]:
			_say("A tie! Roll again.")
	if r[0] > r[1]:
		_say("You strike first!")
		var b: Array = await _dice.roll([
			{"sides": 4, "label": "BONUS", "color": Color(1.0, 0.85, 0.45)},
		], "ROLL FOR EXTRA DAMAGE")
		session.first_strike_bonus = b[0]
		session._refresh_ui()
		_say("+%d damage on your first strike." % b[0])
	else:
		_say("The %s strike first!" % gname.to_lower())
		await get_tree().create_timer(0.5).timeout
		await _enemy_attack()


func _next_group() -> void:
	var g := _current()
	g.state = State.FIGHTING
	_wave += 1
	_spawn_units(g)
	_update_ui()
	_waiting = true


func _turn(target: Dictionary) -> void:
	_waiting = false
	_set_hover({})
	var g := _current()
	# Удар мечом: обычный — по цели, с Ricochet — по всем живым врагам группы.
	# Гоблины могут парировать (каждый бросает отдельно).
	var strike: Dictionary = session.next_strike()
	var targets: Array = _alive(g) if strike.all else [target]
	# Урона «гарантом» нет: каждый удар героя — бросок d4 + бонус карты (Fireball +2).
	if not strike.has("damage"):
		strike.damage = await _roll_damage(strike)
	var state := {"parried": false}   # словарь: лямбда меняет его по ссылке
	var kind: String = strike.get("kind", "sword")
	if kind == "fire":
		# Fireball: герой бросает огненный шар с места, взрыв наносит урон (парировать нельзя).
		await _cast_fireballs(targets, strike.damage)
	elif kind == "arrow" or kind == "stone":
		# Лук / рогатка: выстрел с места, снаряд оставляет светящуюся струю.
		await _cast_shots(targets, strike.damage, kind)
	else:
		# Меч: прыжок к цели и слеш; с Ricochet — от врага к врагу без возврата, домой в конце.
		await _sword_chain(targets, g, strike.damage, state)
	if state.parried:
		_say("The goblin parries your blow!" if targets.size() == 1 else "Some goblins parry your blow!")
	# Обычная атака (не спелл) заряжает синюю ману.
	if kind != "fire" and is_instance_valid(_player):
		var got: int = session.gain_mana()
		if got > 0:
			Sfx.play("quest_tick", 2.0, 1.4)
			_popup_at(_player.global_position + Vector3.UP * _radius * 0.32, "+%d MANA" % got, Color(0.4, 0.7, 1.0))
	# Отрава (карта Poison) жжёт врагов в конце хода героя.
	await _poison_tick(g)
	# Если кто-то погиб — даём эффекту исчезновения доиграть.
	await get_tree().create_timer(0.55 if _alive(g).is_empty() else 0.15).timeout
	if _alive(g).is_empty():
		await _group_done()
		return
	# Ответ живых врагов.
	await _enemy_attack()
	if session.is_dead():
		return
	# Враги на скрытой карте подходят ближе; дошедшие регистрируются в очередь.
	await board.arena_tick()
	_update_ui()
	session.return_sword()   # меч снова в руке
	_waiting = true


## Бросок d4 на урон (сам, без клика, коротко). Возвращает бросок + бонус.
func _roll_damage(strike: Dictionary) -> int:
	var bonus: int = strike.get("bonus", 0)
	var kind: String = strike.get("kind", "sword")
	var names := {"sword": "SWORD", "fire": "FIREBALL", "arrow": "BOW", "stone": "SLINGSHOT"}
	var cols := {"sword": Color(1.0, 0.85, 0.45), "fire": Color(1.0, 0.5, 0.25), "arrow": COL_ARROW, "stone": COL_STONE}
	var label: String = names.get(kind, "DMG")
	if bonus > 0:
		label += " +%d" % bonus
	var was_auto: bool = _dice.auto
	var was_time: float = _dice.show_time
	_dice.auto = true
	_dice.show_time = 0.55
	var r: Array = await _dice.roll([{"sides": strike.get("dice", 4), "label": label, "color": cols.get(kind, Color.WHITE)}], "ROLL FOR DAMAGE")
	_dice.auto = was_auto
	_dice.show_time = was_time
	var roll: int = r[0] if not r.is_empty() else randi_range(1, 4)
	var total := roll + bonus
	if is_instance_valid(_player):
		_popup_at(_player.global_position + Vector3.UP * _radius * 0.32,
			("%d DMG" % total) if bonus == 0 else ("%d+%d = %d DMG" % [roll, bonus, total]), Color(1.0, 0.85, 0.45))
	return total


## Удары мечом по целям подряд: прыжок к первой, слеш, прыжок к следующей (ниже и быстрее),
## слеш... и прыжок обратно домой только после последней.
func _sword_chain(targets: Array, g: Dictionary, damage: int, state: Dictionary) -> void:
	var home := _player.global_position
	var face_home := _player.rotation.y
	var h := _radius * lunge_height
	for i in targets.size():
		var u: Dictionary = targets[i]
		if not is_instance_valid(u.node):
			continue
		var from := _player.global_position
		var target: Vector3 = u.node.global_position
		var flat := Vector3(target.x - from.x, 0.0, target.z - from.z)
		var reach := _unit_size(u) + _radius * 0.06
		var dest := from + flat.normalized() * maxf(0.0, flat.length() - reach) if flat.length() > 0.001 else from
		_face(_player, target)
		var first := i == 0
		await _arc(_player, [], [], from, dest, h * (1.0 if first else 0.7), lunge_time * (1.0 if first else 0.75))
		# Удар: слеш виден всегда, даже если гоблин парирует.
		var parry: bool = g.strength >= 3 and randf() < goblin_parry_chance
		_slash(u, i, parry)
		Sfx.play("swing")
		if parry:
			Sfx.play("parry")
			state.parried = true
			_popup(u, "PARRY!", Color(0.6, 0.85, 1.0))
		else:
			u.hp -= damage
			Sfx.play("hit")
			_popup(u, "-%d" % damage, Color(1.0, 0.4, 0.3))
			_update_unit(u)
			if u.hp > 0:
				_knockback(u.node, from)
		if i < targets.size() - 1:
			await get_tree().create_timer(0.07).timeout
	await _arc(_player, [], [], _player.global_position, home, h * 0.6, lunge_time * 1.1)
	if is_instance_valid(_player):
		_player.global_position = home
		_player.rotation.y = face_home


## Слеш меча: светлая дуга-полумесяц проносится по врагу, искры и вспышка.
## Направление чередуется (i), чтобы цепочка рикошета не выглядела одинаково.
## parry — дуга голубая, «звон» о клинок.
func _slash(u: Dictionary, i: int, parry: bool) -> void:
	if not is_instance_valid(u.node):
		return
	var r := _radius
	var size := _unit_size(u)
	var at: Vector3 = u.node.global_position + Vector3.UP * size * 1.2
	var pivot := Node3D.new()
	add_child(pivot)
	# Чуть ближе к камере — дуга поверх врага и героя.
	pivot.global_position = at + (camera.global_position - at).normalized() * size * 2.0
	# Плоскость дуги параллельна экрану — слеш всегда читается.
	pivot.global_basis = camera.global_basis.orthonormalized()
	var col := Color(0.7, 0.9, 1.0) if parry else Color(1.0, 0.97, 0.88)
	var sweep := Node3D.new()
	pivot.add_child(sweep)
	var outer := MeshInstance3D.new()
	outer.mesh = _arc_mesh(size * 2.6, size * 0.75, 150.0)
	outer.material_override = _flat_mat(Color(1.0, 0.55, 0.2) if not parry else Color(0.3, 0.6, 1.0))
	outer.position.z = -0.002
	sweep.add_child(outer)
	var inner := MeshInstance3D.new()
	inner.mesh = _arc_mesh(size * 2.55, size * 0.4, 150.0)
	inner.material_override = _flat_mat(col)
	sweep.add_child(inner)
	# Дуга наклонена по диагонали; направление взмаха — то сверху, то снизу.
	var dirs := [-1.0, 1.0]
	var d: float = dirs[i % 2]
	var tilt := deg_to_rad(randf_range(25.0, 45.0)) * d
	sweep.rotation.z = tilt - deg_to_rad(80.0) * d
	sweep.scale = Vector3.ONE * 0.7
	var light := OmniLight3D.new()
	light.light_color = col
	light.light_energy = 3.0
	light.omni_range = r * 0.5
	pivot.add_child(light)
	var tw := pivot.create_tween()
	tw.set_parallel(true)
	tw.tween_property(sweep, "rotation:z", tilt + deg_to_rad(40.0) * d, 0.11).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(sweep, "scale", Vector3.ONE * 1.1, 0.11)
	tw.chain().tween_property(sweep, "scale", Vector3(1.25, 0.05, 1.0), 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(light, "light_energy", 0.0, 0.2)
	tw.chain().tween_callback(pivot.queue_free)
	# Искры от удара.
	var sp := _sparks(r * 0.012, 0.35, 18, true)
	sp.initial_velocity_min = r * 0.6
	sp.initial_velocity_max = r * 1.3
	sp.spread = 180.0
	sp.gravity = Vector3.DOWN * r * 3.0
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1))
	g.set_color(1, col if parry else Color(1.0, 0.6, 0.2))
	sp.color_ramp = g
	add_child(sp)
	sp.global_position = at
	sp.emitting = true


## Плоская дуга-полумесяц в плоскости XY: радиус radius, толщина в середине width,
## концы сходят на нет, угол arc_deg.
func _arc_mesh(radius: float, width: float, arc_deg: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.BACK)
	var n := 20
	var a0 := deg_to_rad(90.0 - arc_deg / 2.0)
	var a1 := deg_to_rad(90.0 + arc_deg / 2.0)
	var prev_o := Vector3.ZERO
	var prev_i := Vector3.ZERO
	for k in n + 1:
		var t := float(k) / n
		var a := lerpf(a0, a1, t)
		var w := width * pow(sin(PI * t), 0.8)
		var dir := Vector3(cos(a), sin(a), 0.0)
		var o := dir * radius - Vector3.UP * radius * 0.6
		var ii := dir * (radius - w) - Vector3.UP * radius * 0.6
		if k > 0:
			st.add_vertex(prev_o); st.add_vertex(o); st.add_vertex(ii)
			st.add_vertex(prev_o); st.add_vertex(ii); st.add_vertex(prev_i)
		prev_o = o
		prev_i = ii
	return st.commit()


func _flat_mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_color = c
	return m


## Враг погиб: белая вспышка, подскок и сжатие в точку с разворотом, вверх уходят тёмные искры-души.
func _vanish(u: Dictionary) -> void:
	var node: Node3D = u.node
	if not is_instance_valid(node) or node.has_meta("vanishing"):
		return
	node.set_meta("vanishing", true)
	Sfx.play("enemy_defeat")
	if is_instance_valid(u.label):
		u.label.visible = false
	var m: StandardMaterial3D = node.get_meta("mat") if node.has_meta("mat") else null
	var r := _radius
	var s0 := node.scale
	var tw := node.create_tween()
	# Вспышка — после слеша, чтобы удар успел прочитаться.
	tw.tween_interval(0.12)
	tw.tween_callback(func():
		if m:
			m.emission_enabled = true
			m.emission = Color(1.0, 0.92, 0.8)
			m.emission_energy_multiplier = 0.7)
	tw.set_parallel(true)
	tw.tween_property(node, "scale", Vector3(s0.x * 0.8, s0.y * 1.35, s0.z * 0.8), 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(node, "global_position", node.global_position + Vector3.UP * r * 0.06, 0.12)
	tw.chain().tween_property(node, "scale", Vector3.ONE * 0.001, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tw.tween_property(node, "rotation:y", node.rotation.y + PI * 1.5, 0.25)
	tw.chain().tween_callback(func():
		var p := _sparks(r * 0.018, 0.8, 26, true)
		p.initial_velocity_min = r * 0.15
		p.initial_velocity_max = r * 0.5
		p.direction = Vector3.UP
		p.spread = 50.0
		p.gravity = Vector3.UP * r * 0.8
		var g := Gradient.new()
		g.set_color(0, Color(1.0, 0.9, 0.8))
		g.set_color(1, Color(0.35, 0.1, 0.45))
		p.color_ramp = g
		add_child(p)
		p.global_position = node.global_position
		p.emitting = true
		node.visible = false)
	tw.tween_interval(0.05)
	tw.tween_callback(node.queue_free)


## Герой погиб на арене: фигурка падает навзничь.
func hero_down() -> void:
	if not is_instance_valid(_player):
		return
	_waiting = false
	var tw := _player.create_tween()
	tw.tween_property(_player, "rotation:x", -PI / 2.0 * 0.95, 0.5).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)


## Удар всех живых врагов текущей группы по герою (минус защита).
func _enemy_attack() -> void:
	# Карта Dodge: враги всё равно прыгают, но все промахиваются; заряд тратится.
	var dodged: bool = session.dodge
	if dodged:
		session.dodge = false
		session._refresh_ui()
		_say("You dodge their attack!")
	# Враги прыгают на героя по одному; каждый удар — свой урон (и своя вспышка).
	for u in _alive(_current()):
		# Оглушённый рогаткой пропускает свой удар (один раз).
		if u.get("stunned", false):
			u.stunned = false
			_popup(u, "STUNNED", COL_STONE)
			_stun_wobble(u.node)
			await get_tree().create_timer(0.25).timeout
			continue
		var dmg: int = maxi(0, u.dmg - session.defense_bonus)
		var hit := func() -> void:
			var above := _player.global_position + Vector3.UP * _radius * 0.35
			if dodged:
				Sfx.play("dodge")
				_popup_at(above, "MISS", Color(0.7, 0.9, 1.0))
				return
			Sfx.play("hurt" if dmg > 0 else "shield")
			_popup_at(above, "-%d" % dmg if dmg > 0 else "BLOCK", Color(1.0, 0.25, 0.2) if dmg > 0 else Color(0.7, 0.8, 1.0))
			session.take_damage(dmg, str(_current().get("name", "monsters")).to_lower())
		Sfx.play("enemy_lunge")
		await _lunge(u.node, [u.label], _player.global_position, _radius * 0.12, hit)
		if session.is_dead():
			return
		await get_tree().create_timer(0.06).timeout


## Прыжок-выпад: фигурка взлетает по дуге к цели, останавливается в reach от неё,
## вызывает on_hit (урон) и прыгает обратно. extra — узлы, что летят вместе с ней (подписи).
func _lunge(node: Node3D, extra: Array, target: Vector3, reach: float, on_hit: Callable) -> void:
	if not is_instance_valid(node):
		on_hit.call()
		return
	var home := node.global_position
	var flat := Vector3(target.x - home.x, 0.0, target.z - home.z)
	var dist := flat.length()
	var dest := home + flat.normalized() * maxf(0.0, dist - reach) if dist > 0.001 else home
	var offsets: Array[Vector3] = []
	for e in extra:
		offsets.append(e.global_position - home if is_instance_valid(e) else Vector3.ZERO)
	var face_home := node.rotation.y
	_face(node, target)
	var h := _radius * lunge_height
	# Туда: присед-разгон, дуга, удар.
	await _arc(node, extra, offsets, home, dest, h, lunge_time)
	on_hit.call()
	# Отскок обратно — ниже и чуть дольше.
	await _arc(node, extra, offsets, dest, home, h * 0.6, lunge_time * 1.1)
	if is_instance_valid(node):
		node.global_position = home
		node.rotation.y = face_home


func _arc(node: Node3D, extra: Array, offsets: Array[Vector3], from: Vector3, to: Vector3, h: float, time: float) -> void:
	var t := 0.0
	while t < 1.0:
		await get_tree().process_frame
		if not is_instance_valid(node):
			return
		t = minf(1.0, t + get_process_delta_time() / time)
		var k := ease(t, -1.8)   # медленно в начале и конце
		var p := from.lerp(to, k) + Vector3.UP * sin(PI * t) * h
		node.global_position = p
		for i in extra.size():
			if is_instance_valid(extra[i]):
				extra[i].global_position = p + offsets[i]


# ---------------------------------------------------------------- огненный шар

## Герой подскакивает, замахиваясь, и бросает по шару в каждую цель (с Ricochet — во всех).
## Ждёт, пока долетит последний.
func _cast_fireballs(targets: Array, damage: int) -> void:
	if targets.is_empty():
		return
	var face_home := _player.rotation.y
	_face(_player, targets[0].node.global_position)
	# Замах: короткий подскок на месте.
	var home := _player.global_position
	await _arc(_player, [], [], home, home, _radius * 0.1, 0.16)
	Sfx.play("fire_cast")
	for i in targets.size():
		var u: Dictionary = targets[i]
		var hit := func() -> void:
			if u.hp <= 0 or not is_instance_valid(u.node):
				return
			u.hp -= damage
			_popup(u, "-%d" % damage, Color(1.0, 0.55, 0.15))
			_update_unit(u)
			if u.hp > 0:
				_knockback(u.node, home)
		_fireball(u.node, hit)   # без await: шары летят параллельно
		if i < targets.size() - 1:
			await get_tree().create_timer(0.1).timeout
	# Ждём последний шар (полёт + взрыв).
	await get_tree().create_timer(fireball_time + 0.25).timeout
	if is_instance_valid(_player):
		_player.global_position = home
		_player.rotation.y = face_home


## Один огненный шар: летит дугой от руки героя к врагу, оставляя огненный след,
## на месте — взрыв и on_hit (урон).
func _fireball(target: Node3D, on_hit: Callable) -> void:
	var r := _radius
	var from := _player.global_position + Vector3.UP * r * 0.32 + (target.global_position - _player.global_position).normalized() * r * 0.08
	var ball := Node3D.new()
	add_child(ball)
	ball.global_position = from
	var core := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = r * 0.045
	sm.height = r * 0.09
	core.mesh = sm
	core.material_override = _glow_mat(Color(1.0, 0.7, 0.2), 4.0)
	ball.add_child(core)
	var shell := MeshInstance3D.new()
	var sm2 := SphereMesh.new()
	sm2.radius = r * 0.07
	sm2.height = r * 0.14
	shell.mesh = sm2
	shell.material_override = _glow_mat(Color(1.0, 0.25, 0.02), 2.0)
	shell.transparency = 0.0
	ball.add_child(shell)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.45, 0.1)
	light.light_energy = 2.0
	light.omni_range = r * 0.6
	ball.add_child(light)
	# След: искры остаются в мире позади шара.
	var trail := _sparks(r * 0.02, 0.35, 60, false)
	trail.local_coords = false
	trail.initial_velocity_min = r * 0.05
	trail.initial_velocity_max = r * 0.2
	trail.spread = 180.0
	trail.gravity = Vector3.UP * r * 0.6
	ball.add_child(trail)
	trail.emitting = true

	var t := 0.0
	var h := r * 0.25
	while t < 1.0:
		await get_tree().process_frame
		if not is_instance_valid(ball):
			return
		t = minf(1.0, t + get_process_delta_time() / fireball_time)
		var to: Vector3 = (target.global_position + Vector3.UP * r * 0.12) if is_instance_valid(target) else from
		ball.global_position = from.lerp(to, t) + Vector3.UP * sin(PI * t) * h
		var pulse := 1.0 + 0.15 * sin(t * 40.0)
		shell.scale = Vector3.ONE * pulse
	var at := ball.global_position
	# Шар гаснет, след догорает сам.
	core.visible = false
	shell.visible = false
	light.visible = false
	trail.emitting = false
	get_tree().create_timer(trail.lifetime + 0.1).timeout.connect(ball.queue_free)
	_explosion(at)
	Sfx.play("explosion")
	on_hit.call()


## Взрыв: вспышка света, огненный шар раздувается и схлопывается, разлёт искр и дыма.
func _explosion(at: Vector3) -> void:
	var r := _radius
	var root := Node3D.new()
	add_child(root)
	root.global_position = at
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.5, 0.15)
	light.light_energy = 8.0
	light.omni_range = r * 1.4
	root.add_child(light)
	# Огненная сфера: жёлтое ядро внутри, красная оболочка снаружи.
	var parts: Array[MeshInstance3D] = []
	for spec in [[0.3, Color(1.0, 0.25, 0.03), 2.5], [0.19, Color(1.0, 0.8, 0.3), 5.0]]:
		var mi := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = r * spec[0]
		sm.height = r * spec[0] * 2.0
		sm.radial_segments = 16
		sm.rings = 8
		mi.mesh = sm
		mi.material_override = _glow_mat(spec[1], spec[2])
		mi.scale = Vector3.ONE * 0.1
		root.add_child(mi)
		parts.append(mi)
	var tw := root.create_tween().set_parallel(true)
	for mi in parts:
		tw.tween_property(mi, "scale", Vector3.ONE * 1.2, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(light, "light_energy", 0.0, 0.5).set_delay(0.08)
	tw.chain().tween_interval(0.06)
	for k in parts.size():
		(tw.chain() if k == 0 else tw).tween_property(parts[k], "scale", Vector3.ONE * 0.01, 0.28).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tw.chain().tween_interval(0.8)
	tw.chain().tween_callback(root.queue_free)
	# Искры во все стороны.
	var sparks := _sparks(r * 0.025, 0.6, 50, true)
	sparks.initial_velocity_min = r * 0.8
	sparks.initial_velocity_max = r * 1.8
	sparks.spread = 180.0
	sparks.gravity = Vector3.DOWN * r * 3.0
	root.add_child(sparks)
	sparks.emitting = true
	# Тёмный дым поднимается.
	var smoke := _sparks(r * 0.05, 0.9, 14, true)
	smoke.initial_velocity_min = r * 0.15
	smoke.initial_velocity_max = r * 0.35
	smoke.spread = 60.0
	smoke.direction = Vector3.UP
	smoke.gravity = Vector3.UP * r * 0.3
	var sg := Gradient.new()
	sg.set_color(0, Color(0.35, 0.12, 0.05))
	sg.set_color(1, Color(0.05, 0.03, 0.02))
	smoke.color_ramp = sg
	root.add_child(smoke)
	smoke.emitting = true


## Цвет подсветки цели — по выбранной карте атаки.
func _aim_color() -> Color:
	if session == null or session.armed == null or session.armed == session.sword_card:
		return COL_HOVER
	match session.armed.effect:
		CardData.Effect.BOW: return COL_ARROW
		CardData.Effect.SLINGSHOT: return COL_STONE
	return COL_FIRE


# ---------------------------------------------------------------- лук и рогатка

## Выстрел с места: герой натягивает тетиву / раскручивает рогатку и пускает по снаряду
## в каждую цель (с Ricochet — во всех). Ждёт, пока долетит последний.
func _cast_shots(targets: Array, damage: int, kind: String) -> void:
	if targets.is_empty():
		return
	var arrow := kind == "arrow"
	var face_home := _player.rotation.y
	var home := _player.global_position
	_face(_player, targets[0].node.global_position)
	# Замах: лук — откинуться назад (натянуть), рогатка — подскок с раскруткой.
	if not arrow:
		Sfx.play("sling")
	var tpos: Vector3 = targets[0].node.global_position
	var back: Vector3 = -(tpos - home).normalized() * _radius * 0.03
	back.y = 0.0
	var tw := _player.create_tween()
	if arrow:
		tw.tween_property(_player, "global_position", home + back, 0.18).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	else:
		tw.tween_property(_player, "rotation:y", _player.rotation.y + TAU, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	await tw.finished
	var time := shot_time * (0.7 if arrow else 1.0)
	# Один снаряд; с Ricochet он отскакивает от врага к врагу (каждый отскок быстрее и ниже).
	var from: Variant = null   # null — из рук героя
	for i in targets.size():
		var u: Dictionary = targets[i]
		if not is_instance_valid(u.node):
			continue
		var src: Vector3 = home if from == null else from
		var done := [false]
		var hit := func() -> void:
			done[0] = true
			if u.hp <= 0 or not is_instance_valid(u.node):
				return
			u.hp -= damage
			Sfx.play("arrow_hit" if arrow else "stone_hit")
			_popup(u, "-%d" % damage, COL_ARROW if arrow else COL_STONE)
			if i > 0:
				_popup_at(u.label.global_position + Vector3.UP * 0.07, "RICOCHET x%d" % (i + 1), Color(1.0, 0.85, 0.35))
			if not arrow and u.hp > 0 and u.kind != "boss":
				u.stunned = true
			_update_unit(u)
			if u.hp > 0:
				_knockback(u.node, src)
				if not arrow:
					_stun_wobble(u.node)
		if i == 0:
			Sfx.play("bow" if arrow else "swing", 0.0, 1.0 if arrow else 1.4)
			if is_instance_valid(_player):
				_player.create_tween().tween_property(_player, "global_position", home, 0.12)
		else:
			Sfx.play("swing", -3.0, 1.9)   # свист отскока
		var target_pos: Vector3 = u.node.global_position + Vector3.UP * _radius * 0.1
		_shot(u.node, kind, time * (1.0 if i == 0 else 0.6), hit, from)
		while not done[0]:
			await get_tree().process_frame
		from = target_pos
		if i < targets.size() - 1:
			await get_tree().create_timer(0.05).timeout
	await get_tree().create_timer(0.4).timeout
	if is_instance_valid(_player):
		_player.global_position = home
		_player.rotation.y = face_home


## Один снаряд со струёй-шлейфом.
## arrow — стрела летит почти прямо и быстро, за ней длинный светящийся бирюзовый луч;
## stone — камень летит высокой дугой и кувыркается, за ним пыльная песочная струя.
## from_pos — откуда летит (отскок рикошета от прошлого врага); null — из рук героя.
func _shot(target: Node3D, kind: String, time: float, on_hit: Callable, from_pos: Variant = null) -> void:
	var r := _radius
	var arrow := kind == "arrow"
	var bounce := from_pos != null
	var from: Vector3 = from_pos if bounce else _player.global_position + Vector3.UP * r * 0.3 + (target.global_position - _player.global_position).normalized() * r * 0.06
	var proj := Node3D.new()
	add_child(proj)
	proj.global_position = from
	var body := Node3D.new()
	proj.add_child(body)
	if arrow:
		# Древко + наконечник + оперение, ось стрелы — по -Z (look_at).
		var shaft := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = r * 0.006
		cm.bottom_radius = r * 0.006
		cm.height = r * 0.2
		shaft.mesh = cm
		shaft.rotation.x = PI / 2.0
		shaft.material_override = _glow_mat(Color(0.95, 1.0, 0.9), 1.5)
		body.add_child(shaft)
		var head := MeshInstance3D.new()
		var hm := CylinderMesh.new()
		hm.top_radius = 0.0
		hm.bottom_radius = r * 0.018
		hm.height = r * 0.045
		head.mesh = hm
		head.rotation.x = -PI / 2.0
		head.position.z = -r * 0.11
		head.material_override = _glow_mat(COL_ARROW, 4.0)
		body.add_child(head)
		for k in 2:
			var fin := MeshInstance3D.new()
			var fm := QuadMesh.new()
			fm.size = Vector2(r * 0.035, r * 0.05)
			fin.mesh = fm
			fin.position.z = r * 0.085
			fin.rotation = Vector3(PI / 2.0, k * PI / 2.0, 0.0)
			fin.material_override = _flat_mat(Color(0.4, 0.9, 0.5))
			body.add_child(fin)
	else:
		var stone := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = r * 0.035
		sm.height = r * 0.06
		sm.radial_segments = 7
		sm.rings = 4
		stone.mesh = sm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.55, 0.52, 0.48)
		mat.roughness = 1.0
		mat.emission_enabled = true
		mat.emission = Color(1.0, 0.75, 0.4)
		mat.emission_energy_multiplier = 0.35
		stone.mesh.material = mat
		body.add_child(stone)
	var light := OmniLight3D.new()
	light.light_color = COL_ARROW if arrow else COL_STONE
	light.light_energy = 1.4 if arrow else 0.6
	light.omni_range = r * 0.4
	proj.add_child(light)

	# Струя: лента из последних позиций снаряда, повёрнутая к камере, гаснет к хвосту.
	var streak := MeshInstance3D.new()
	var im := ImmediateMesh.new()
	streak.mesh = im
	streak.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var smat := StandardMaterial3D.new()
	smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Непрозрачная: постобработка игры видит только непрозрачное (screen_texture),
	# поэтому струя «гаснет» сужением и цветом к хвосту, а не прозрачностью.
	smat.cull_mode = BaseMaterial3D.CULL_DISABLED
	smat.vertex_color_use_as_albedo = true
	smat.vertex_color_is_srgb = true
	streak.material_override = smat
	streak.top_level = true   # вершины — в мировых координатах
	add_child(streak)
	streak.global_transform = Transform3D.IDENTITY
	var points: Array[Vector3] = []
	var max_pts := 60 if arrow else 22
	var width := r * (0.055 if arrow else 0.06)
	var head_col := Color(0.75, 1.0, 0.8) if arrow else Color(0.9, 0.72, 0.45)
	var tail_col := Color(0.05, 0.55, 0.3) if arrow else Color(0.45, 0.32, 0.2)

	# Пыль/искры, что осыпаются со струи.
	var dust := _sparks(r * (0.008 if arrow else 0.014), 0.4, 40, false)
	dust.local_coords = false
	dust.initial_velocity_min = r * 0.02
	dust.initial_velocity_max = r * 0.1
	dust.spread = 180.0
	dust.gravity = (Vector3.UP * r * 0.2) if arrow else (Vector3.DOWN * r * 0.6)
	var dg := Gradient.new()
	dg.set_color(0, Color(0.85, 1.0, 0.9) if arrow else Color(0.8, 0.65, 0.45))
	dg.set_color(1, Color(0.1, 0.6, 0.35) if arrow else Color(0.35, 0.28, 0.2))
	dust.color_ramp = dg
	dust.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	proj.add_child(dust)
	dust.emitting = true

	var h := r * ((0.08 if bounce else 0.04) if arrow else (0.12 if bounce else 0.2))
	var t := 0.0
	var prev := from
	while t < 1.0:
		await get_tree().process_frame
		if not is_instance_valid(proj):
			return
		t = minf(1.0, t + get_process_delta_time() / time)
		var to: Vector3 = (target.global_position + Vector3.UP * r * 0.1) if is_instance_valid(target) else from
		var k := t if arrow else ease(t, 0.9)
		var p := from.lerp(to, k) + Vector3.UP * sin(PI * t) * h
		proj.global_position = p
		if arrow and p.distance_to(prev) > 0.00001:
			body.look_at(p + (p - prev), Vector3.UP)
		elif not arrow:
			body.rotation += Vector3(0.5, 0.3, 0.2)   # камень кувыркается
		prev = p
		points.push_front(p)
		if points.size() > max_pts:
			points.pop_back()
		_draw_streak(im, points, width, head_col, tail_col)
	var at := proj.global_position
	proj.queue_free()
	_impact(at, kind)
	on_hit.call()
	# Хвост струи догоняет точку попадания и тает.
	while points.size() > 1:
		await get_tree().process_frame
		if not is_instance_valid(streak):
			return
		points.pop_back()
		if points.size() > 1:
			points.pop_back()
		_draw_streak(im, points, width, head_col, tail_col)
	streak.queue_free()


## Перерисовать ленту струи по точкам (первая — голова).
func _draw_streak(im: ImmediateMesh, points: Array[Vector3], width: float, head: Color, tail: Color) -> void:
	im.clear_surfaces()
	if points.size() < 2:
		return
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var n := points.size()
	for i in n:
		var p: Vector3 = points[i]
		var dir: Vector3 = (points[maxi(i - 1, 0)] - points[mini(i + 1, n - 1)])
		if dir.length() < 0.00001:
			dir = Vector3.FORWARD
		var to_cam := (camera.global_position - p).normalized()
		var side := dir.cross(to_cam).normalized()
		var f := float(i) / float(n - 1)
		var w := width * (1.0 - f) * (1.0 - f * 0.3)
		var c := head.lerp(tail, f)
		im.surface_set_color(c)
		im.surface_add_vertex(p + side * w)
		im.surface_set_color(c)
		im.surface_add_vertex(p - side * w)
	im.surface_end()


## Попадание: стрела — бирюзовая вспышка-кольцо и искры; камень — облачко пыли и звёздочки.
func _impact(at: Vector3, kind: String) -> void:
	var r := _radius
	var arrow := kind == "arrow"
	var root := Node3D.new()
	add_child(root)
	root.global_position = at
	var light := OmniLight3D.new()
	light.light_color = COL_ARROW if arrow else COL_STONE
	light.light_energy = 4.0 if arrow else 2.0
	light.omni_range = r * 0.8
	root.add_child(light)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = r * 0.05
	tm.outer_radius = r * 0.065
	ring.mesh = tm
	ring.material_override = _glow_mat(COL_ARROW if arrow else Color(0.9, 0.75, 0.5), 3.0 if arrow else 1.0)
	root.add_child(ring)
	ring.global_basis = camera.global_basis.orthonormalized() * Basis(Vector3.RIGHT, PI / 2.0)
	ring.scale = Vector3.ONE * 0.3
	var tw := root.create_tween().set_parallel(true)
	tw.tween_property(ring, "scale", Vector3.ONE * (2.4 if arrow else 1.8), 0.3).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tw.tween_property(light, "light_energy", 0.0, 0.35)
	tw.chain().tween_property(ring, "scale", Vector3.ONE * 0.01, 0.12)
	tw.chain().tween_interval(0.7)
	tw.chain().tween_callback(root.queue_free)
	var p := _sparks(r * (0.016 if arrow else 0.03), 0.5 if arrow else 0.8, 30 if arrow else 18, true)
	p.initial_velocity_min = r * (0.6 if arrow else 0.2)
	p.initial_velocity_max = r * (1.3 if arrow else 0.5)
	p.spread = 180.0
	p.gravity = Vector3.DOWN * r * (2.0 if arrow else 0.4)
	var g := Gradient.new()
	g.set_color(0, Color(0.9, 1.0, 0.95) if arrow else Color(0.85, 0.75, 0.6))
	g.set_color(1, Color(0.1, 0.7, 0.4) if arrow else Color(0.4, 0.32, 0.25))
	p.color_ramp = g
	root.add_child(p)
	p.emitting = true


## Оглушение: фигурка качается, над ней кружат три звёздочки.
func _stun_wobble(node: Node3D) -> void:
	if not is_instance_valid(node):
		return
	var r := _radius
	var tw := node.create_tween()
	for k in 4:
		tw.tween_property(node, "rotation:z", 0.18 if k % 2 == 0 else -0.18, 0.09)
	tw.tween_property(node, "rotation:z", 0.0, 0.09)
	var stars := Node3D.new()
	add_child(stars)
	stars.global_position = node.global_position + Vector3.UP * (r * 0.05 + _unit_size_of(node) * 2.2)
	for k in 3:
		var l := Label3D.new()
		l.text = "★"
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.font_size = 48
		l.pixel_size = 0.0012
		l.outline_size = 8
		l.modulate = Color(1.0, 0.9, 0.3)
		var a := TAU * k / 3.0
		l.position = Vector3(cos(a), 0.0, sin(a)) * r * 0.06
		stars.add_child(l)
	var st := stars.create_tween().set_parallel(true)
	st.tween_property(stars, "rotation:y", TAU * 1.5, 0.9)
	st.chain().tween_callback(stars.queue_free)


func _unit_size_of(node: Node3D) -> float:
	for u in _alive(_current()):
		if u.node == node:
			return _unit_size(u)
	return _radius * 0.05


## Враг отлетает от удара назад (от точки from) и возвращается на место.
func _knockback(node: Node3D, from: Vector3) -> void:
	if not is_instance_valid(node):
		return
	var home := node.global_position
	var d := home - from
	d.y = 0.0
	var push := d.normalized() * _radius * 0.07 + Vector3.UP * _radius * 0.03
	var tw := node.create_tween()
	tw.tween_property(node, "global_position", home + push, 0.08).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(node, "global_position", home, 0.3).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)


## Огненные частицы-сферы (цвет — от жёлтого к красному, если не задан свой).
func _sparks(size: float, life: float, amount: int, one_shot: bool) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.one_shot = one_shot
	p.explosiveness = 0.95 if one_shot else 0.0
	p.amount = amount
	p.lifetime = life
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.2
	var curve := Curve.new()
	curve.add_point(Vector2(0, 1))
	curve.add_point(Vector2(1, 0))
	p.scale_amount_curve = curve
	var sm := SphereMesh.new()
	sm.radius = size
	sm.height = size * 2.0
	sm.radial_segments = 6
	sm.rings = 3
	var mat := _glow_mat(Color.WHITE, 2.0)
	mat.emission_enabled = false   # цвет частиц — из color_ramp (вершинный цвет)
	mat.vertex_color_use_as_albedo = true
	sm.material = mat
	p.mesh = sm
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 0.9, 0.4))
	g.set_color(1, Color(0.9, 0.15, 0.02))
	p.color_ramp = g
	if one_shot:
		p.finished.connect(p.queue_free)
	return p


func _glow_mat(c: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	return m


## Повернуть фигурку лицом к точке (как HexBoard: «лицо» смотрит по -Z).
func _face(node: Node3D, point: Vector3) -> void:
	var d := point - node.global_position
	d.y = 0.0
	if d.length() > 0.0001:
		node.rotation.y = atan2(-d.x, -d.z)


## Всплывающая надпись над врагом (урон, парирование): поднимается и гаснет.
func _popup(u: Dictionary, text: String, color: Color) -> void:
	if not is_instance_valid(u.node):
		return
	_popup_at(u.label.global_position + Vector3.UP * 0.03, text, color)


## Карта Poison: герой бросает флакон в центр группы — зелёный всплеск,
## каждый живой враг отравлен на turns ходов (dmg урона в конце каждого хода героя).
func throw_poison(dmg: int, turns: int) -> void:
	var g := _current()
	if g.is_empty() or not is_instance_valid(_player):
		return
	var foes := _alive(g)
	if foes.is_empty():
		return
	var to := Vector3.ZERO
	for u in foes:
		to += (u.node as Node3D).global_position
	to /= foes.size()
	var from := _player.global_position + Vector3.UP * _radius * 0.12
	var flask := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = _radius * 0.035
	sph.height = _radius * 0.07
	flask.mesh = sph
	flask.material_override = _flat_mat(COL_POISON)
	add_child(flask)
	flask.global_position = from
	Sfx.play("swing", 0.0, 1.6)
	var tw := create_tween()
	var h := _radius * 0.35
	tw.tween_method(func(k: float):
		if is_instance_valid(flask):
			flask.global_position = from.lerp(to, k) + Vector3.UP * sin(PI * k) * h
			flask.rotation.z = k * TAU * 1.5, 0.0, 1.0, 0.45)
	await tw.finished
	flask.queue_free()
	Sfx.play("stone_hit", 0.0, 0.7)
	Sfx.play("fire_cast", -6.0, 0.6)
	_poison_splash(to)
	for u in foes:
		if u.hp > 0:
			u.poison = turns
			u.poison_dmg = dmg
			_popup(u, "POISONED", COL_POISON)
			_tint_poison(u, true)


## Зелёный всплеск флакона: вспышка света и расходящееся светящееся кольцо по полу.
func _poison_splash(at: Vector3) -> void:
	var r := _radius
	var root := Node3D.new()
	add_child(root)
	root.global_position = at + Vector3.UP * 0.01
	var light := OmniLight3D.new()
	light.light_color = COL_POISON
	light.light_energy = 3.0
	light.omni_range = r * 1.0
	root.add_child(light)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = r * 0.08
	tm.outer_radius = r * 0.1
	ring.mesh = tm
	ring.material_override = _glow_mat(COL_POISON, 2.0)
	root.add_child(ring)
	ring.scale = Vector3.ONE * 0.2
	var tw := root.create_tween().set_parallel(true)
	tw.tween_property(ring, "scale", Vector3(5.0, 1.0, 5.0), 0.45).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tw.tween_property(light, "light_energy", 0.0, 0.6)
	tw.chain().tween_property(ring, "scale", Vector3(5.0, 0.01, 5.0), 0.15)
	tw.chain().tween_callback(root.queue_free)


## Конец хода героя: отравленные теряют здоровье.
func _poison_tick(g: Dictionary) -> void:
	var any := false
	for u in g.units:
		if u.hp <= 0 or u.get("poison", 0) <= 0:
			continue
		any = true
		u.poison -= 1
		u.hp -= int(u.get("poison_dmg", 1))
		_popup(u, "-%d" % int(u.get("poison_dmg", 1)), COL_POISON)
		if u.poison <= 0 and u.hp > 0:
			_tint_poison(u, false)
		_update_unit(u)
	if any:
		Sfx.play("hurt", -8.0, 1.5)
		await get_tree().create_timer(0.35).timeout


## Зелёное свечение отравленного врага.
func _tint_poison(u: Dictionary, on: bool) -> void:
	if not is_instance_valid(u.node) or not (u.node as Node).has_meta("mat"):
		return
	var m: StandardMaterial3D = u.node.get_meta("mat")
	if on:
		m.emission = COL_POISON
		m.emission_energy_multiplier = 0.45
	elif u.kind != "boss":
		m.emission = Color.BLACK
		m.emission_energy_multiplier = 0.0


## Всплывашка «+N MANA» над героем (жертва карты, мана за атаку).
func mana_popup(n: int) -> void:
	if n > 0 and is_instance_valid(_player):
		_popup_at(_player.global_position + Vector3.UP * _radius * 0.32, "+%d MANA" % n, Color(0.4, 0.7, 1.0))


func _popup_at(start: Vector3, text: String, color: Color) -> void:
	var l := Label3D.new()
	l.text = text
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.alpha_cut = Label3D.ALPHA_CUT_DISCARD
	l.font_size = 64
	l.pixel_size = 0.0012
	l.outline_size = 14
	l.modulate = color
	add_child(l)
	l.global_position = start
	var tw := l.create_tween()
	tw.tween_property(l, "global_position", start + Vector3.UP * 0.06, 0.9).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tw.tween_callback(l.queue_free)


func _group_done() -> void:
	var g: Dictionary = groups.pop_front()
	g.state = State.DEFEATED
	for u in g.units:
		if is_instance_valid(u.node) and not u.node.has_meta("vanishing"):
			u.node.queue_free()
		if is_instance_valid(u.label):
			u.label.queue_free()
	board.remove_enemy(g.source)
	group_defeated.emit(g)
	await get_tree().create_timer(0.4).timeout
	if session.is_dead():
		return
	if not groups.is_empty():
		_next_group()
		session.return_sword()
		return
	_finish()


## Попытка побега картой Sneak: с шансом escape_chance бой заканчивается,
## иначе враги перекрывают путь и бой идёт дальше. Возвращает, удалось ли.
## Анимация: герой пригибается и рывком бежит к краю арены, оставляя дым.
## Удалось — растворяется в клубе дыма; нет — врезается в невидимую стену
## (враги перекрыли путь), отлетает обратно, враги злорадно подпрыгивают.
func try_escape() -> bool:
	if not active or not _waiting or not is_instance_valid(_player):
		return false
	_waiting = false
	_set_hover({})
	var ok := randf() < escape_chance
	var home := _player.global_position
	var face_home := _player.rotation.y
	var r := _radius
	# Бежим от врагов: от их центра через героя, к краю арены.
	var away := -_forward
	var foes := _alive(_current())
	if not foes.is_empty():
		var c := Vector3.ZERO
		for u in foes:
			c += u.node.global_position
		c /= foes.size()
		var d := home - c
		d.y = 0.0
		if d.length() > 0.001:
			away = d.normalized()
	var edge := home + away * r * (0.55 if ok else 0.32)
	_face(_player, edge)
	# Присед.
	var s0 := _player.scale
	var tw := _player.create_tween()
	tw.tween_property(_player, "scale", Vector3(s0.x * 1.15, s0.y * 0.75, s0.z * 1.15), 0.12)
	tw.tween_property(_player, "scale", s0, 0.08)
	await tw.finished
	if not is_instance_valid(_player):
		return false
	Sfx.play("dodge")
	var smoke := _smoke(r * 0.035, 0.6, 50, false)
	_player.add_child(smoke)
	smoke.emitting = true
	await _arc(_player, [], [], home, edge, r * 0.04, 0.32)
	if not is_instance_valid(_player):
		return false
	smoke.emitting = false
	if ok:
		# Клуб дыма, герой крутится и исчезает.
		Sfx.play("enemy_lunge", 2.0, 0.7)
		var puff := _smoke(r * 0.09, 1.0, 45, true)
		puff.initial_velocity_min = r * 0.15
		puff.initial_velocity_max = r * 0.45
		puff.spread = 180.0
		add_child(puff)
		puff.global_position = edge + Vector3.UP * r * 0.08
		puff.emitting = true
		var vt := _player.create_tween().set_parallel(true)
		vt.tween_property(_player, "rotation:y", _player.rotation.y + TAU * 2.0, 0.4).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		vt.tween_property(_player, "scale", s0 * 0.01, 0.4).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
		_popup_at(edge + Vector3.UP * r * 0.3, "ESCAPED!", Color(0.75, 0.8, 1.0))
		await get_tree().create_timer(0.75).timeout
		escape()
		return true
	# Неудача: удар о стену — красная вспышка-кольцо, отлёт назад, тряска.
	Sfx.play("parry")
	Sfx.play("hurt", -6.0)
	_wall_flash(edge + away * r * 0.04 + Vector3.UP * r * 0.08, away)
	_popup_at(edge + Vector3.UP * r * 0.3, "BLOCKED!", Color(1.0, 0.35, 0.25))
	_say("They block your way!")
	await _arc(_player, [], [], edge, home, r * 0.08, 0.35)
	if is_instance_valid(_player):
		_player.global_position = home
		_player.rotation.y = face_home
	# Враги подпрыгивают на месте — «не уйдёшь».
	for u in foes:
		if is_instance_valid(u.node):
			var p0: Vector3 = u.node.global_position
			var jt: Tween = u.node.create_tween()
			jt.tween_property(u.node, "global_position", p0 + Vector3.UP * r * 0.06, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			jt.tween_property(u.node, "global_position", p0, 0.18).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	await get_tree().create_timer(0.35).timeout
	if active and not session.is_dead():
		_waiting = true
	return false


## Серый дым (частицы без тени).
func _smoke(size: float, life: float, amount: int, one_shot: bool) -> CPUParticles3D:
	var p := _sparks(size, life, amount, one_shot)
	p.local_coords = false
	p.direction = Vector3.UP
	p.spread = 70.0
	p.initial_velocity_min = _radius * 0.05
	p.initial_velocity_max = _radius * 0.15
	p.gravity = Vector3.UP * _radius * 0.25
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var g := Gradient.new()
	g.set_color(0, Color(0.75, 0.75, 0.8))
	g.set_color(1, Color(0.18, 0.17, 0.2))
	p.color_ramp = g
	return p


## Невидимая стена вспыхивает красным шестиугольником там, где герой в неё врезался.
func _wall_flash(at: Vector3, normal: Vector3) -> void:
	var r := _radius
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.radial_segments = 6
	cm.rings = 1
	cm.top_radius = r * 0.08
	cm.bottom_radius = r * 0.08
	cm.height = r * 0.004
	mi.mesh = cm
	mi.material_override = _glow_mat(Color(1.0, 0.2, 0.1), 3.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = at
	# Плоскость стены поперёк пути героя.
	mi.global_basis = Basis.looking_at(normal, Vector3.UP) * Basis(Vector3.RIGHT, PI / 2.0)
	mi.scale = Vector3.ONE * 0.3
	var tw := mi.create_tween()
	tw.tween_property(mi, "scale", Vector3.ONE * 1.3, 0.12).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_interval(0.12)
	tw.tween_property(mi, "scale", Vector3(1.6, 1.0, 0.01), 0.18)
	tw.tween_callback(mi.queue_free)
	var sp := _sparks(r * 0.014, 0.4, 24, true)
	sp.initial_velocity_min = r * 0.4
	sp.initial_velocity_max = r * 0.9
	sp.spread = 180.0
	sp.gravity = Vector3.DOWN * r * 2.0
	add_child(sp)
	sp.global_position = at
	sp.emitting = true
	if camera:
		var c0 := camera.h_offset
		var st := camera.create_tween()
		for k in 4:
			st.tween_property(camera, "h_offset", c0 + (0.012 if k % 2 == 0 else -0.012), 0.04)
		st.tween_property(camera, "h_offset", c0, 0.04)


## Побег с арены (карта Sneak): бой заканчивается без наград,
## все группы (текущая и очередь) возвращаются на карту.
func escape() -> void:
	if not active:
		return
	for g in groups:
		for u in g.units:
			if is_instance_valid(u.node):
				u.node.queue_free()
			if is_instance_valid(u.label):
				u.label.queue_free()
		board.return_enemy(g.source)
	groups.clear()
	_say("You vanish into the shadows.")
	_finish()


## Выход с арены — снова моргание; поле «оживает», когда глаза открылись.
func _finish() -> void:
	_waiting = false
	await _blink.close_eyes()
	active = false
	visible = false
	_ui.visible = false
	if is_instance_valid(_player):
		_player.queue_free()
	board.set_map_visible(true)
	battle_finished.emit()
	await _blink.open_eyes()
	board.end_fight()


func _say(text: String) -> void:
	if session and session.dialogue:
		session.dialogue.say(text)


# ---------------------------------------------------------------- ввод

func _unhandled_input(event: InputEvent) -> void:
	if not active:
		return
	if event is InputEventMouseMotion:
		_set_hover(_pick(event.position) if _waiting else {})
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
		if not _waiting:
			return
		var u := _pick(event.position)
		if u.is_empty():
			return
		if session.armed == null:
			_say("Pick an attack card first: sword, fireball, bow or slingshot.")
			return
		_turn(u)


## Враг под курсором: ближайший по экрану в пределах его видимого размера.
func _pick(pos: Vector2) -> Dictionary:
	var best: Dictionary = {}
	var best_d := INF
	for u in _alive(_current()):
		var p: Vector3 = u.node.global_position + Vector3.UP * 0.02
		if camera.is_position_behind(p):
			continue
		var sp := camera.unproject_position(p)
		var size: float = _unit_size(u)
		var edge := camera.unproject_position(p + _right * size)
		var d := pos.distance_to(sp)
		if d <= maxf(24.0, sp.distance_to(edge) * 1.3) and d < best_d:
			best_d = d
			best = u
	return best


## Подсветка цели; если заряжен Ricochet — подсвечиваются все враги группы.
func _set_hover(u: Dictionary) -> void:
	if is_same(u, _hover):
		return
	_hover = u
	var g := _current()
	if not g.is_empty():
		var all: bool = not u.is_empty() and session != null and session.ricochet
		for x in g.units:
			if is_instance_valid(x.node):
				var lit: bool = x.hp > 0 and (is_same(x, u) or all)
				var m: StandardMaterial3D = x.node.get_meta("mat")
				m.emission = _aim_color() if lit else Color.BLACK
				m.emission_energy_multiplier = 0.6 if lit else 0.0
	Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if not u.is_empty() else Input.CURSOR_ARROW)


# ---------------------------------------------------------------- арена (заглушки)

func _build_arena() -> void:
	var seat: Transform3D = camera.get("_seat") if camera.get("_seat") != null else camera.global_transform
	_forward = -seat.basis.z
	_forward.y = 0.0
	_forward = _forward.normalized()
	_right = _forward.cross(Vector3.UP).normalized()

	for c in get_children():
		if c != _ui and c != _blink and c != _dice:
			c.queue_free()
	# Модель арены — в тех же координатах, что и плитки поля.
	var arena: Node3D = arena_model.instantiate()
	add_child(arena)
	arena.global_transform = board.tiles.global_transform
	var tile_mat := _tiles_material()
	var box := AABB()
	var first := true
	for m in arena.find_children("*", "MeshInstance3D", true, false):
		if tile_mat:
			m.material_override = tile_mat
		var b: AABB = m.global_transform * m.get_aabb()
		box = b if first else box.merge(b)
		first = false
	# Фигуры стоят на верхней грани; радиус — до ближайшей стороны гекса.
	_center = box.get_center()
	_center.y = box.end.y - 0.011
	_radius = minf(box.size.x, box.size.z) / 2.0
	_dice.center = Vector3(_center.x, box.end.y, _center.z)
	_dice.forward = _forward
	_dice.radius = _radius
	# Игрок — копия фигурки героя с поля, у ближнего к игроку края, лицом к врагам.
	_player = Node3D.new()
	add_child(_player)
	_player.global_position = _center - _forward * _radius * 0.55 + Vector3.UP * 0.011
	_player.rotation.y = atan2(-_forward.x, -_forward.z)  # как поворачивает фигурку HexBoard
	if board.hero:
		var figure: Node3D = board.hero.duplicate()
		_player.add_child(figure)
		figure.transform = board.hero.transform  # смещение модели от точки опоры, как на поле
		figure.visible = true


func _spawn_units(g: Dictionary) -> void:
	# Большой (или первый) по центру дальней стороны, остальные по бокам.
	var spots := [Vector2(0.0, 0.5), Vector2(-0.45, 0.2), Vector2(0.45, 0.2)]
	for i in g.units.size():
		var u: Dictionary = g.units[i]
		var size := _unit_size(u)
		var pos: Vector3 = _center + _right * spots[i].x * _radius + _forward * spots[i].y * _radius
		# Фигурка врага (модели «The FREAKS») стоит на арене мордой к игроку.
		var mi: Node3D = FreakModels.make(g.strength, i, size * 2.4)
		add_child(mi)
		mi.global_position = pos + Vector3.UP * 0.011
		mi.rotation.y = atan2(_forward.x, _forward.z)
		if u.kind == "boss" and mi.has_meta("mat"):
			var bm: StandardMaterial3D = mi.get_meta("mat")
			bm.emission = Color(0.7, 0.2, 1.0) if g.get("boss") == "super" else Color(1.0, 0.3, 0.05)
			bm.emission_energy_multiplier = 0.5
		var label := Label3D.new()
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.alpha_cut = Label3D.ALPHA_CUT_DISCARD   # обычная прозрачность пропадает в постобработке
		label.font_size = 48
		label.pixel_size = 0.0012
		label.outline_size = 12
		label.modulate = Color.WHITE
		add_child(label)
		label.global_position = pos + Vector3.UP * (size * 2.4 + 0.04)
		u.node = mi
		u.label = label
		_update_unit(u)


func _update_unit(u: Dictionary) -> void:
	if u.hp <= 0:
		_vanish(u)
		if is_same(_hover, u):
			_set_hover({})
		return
	var tag := "BOSS" if u.kind == "boss" else ("BIG" if u.kind == "big" else "")
	u.label.text = "%s %d/%d" % [tag, u.hp, u.max_hp]


## Материал плиток основного поля (с их текстурой).
func _tiles_material() -> Material:
	for m in board.tiles.find_children("*", "MeshInstance3D", true, false):
		var mat: Material = m.get_active_material(0)
		if mat:
			return mat
	return null


func _unit_size(u: Dictionary) -> float:
	if u.has("size_k"):
		return _radius * float(u.size_k)
	return _radius * (0.16 if u.kind == "big" else 0.1)


func _add_mesh(mesh: Mesh, color: Color, pos: Vector3, glow: float) -> MeshInstance3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.8
	if glow > 0.0:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = glow
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.set_meta("mat", mat)
	add_child(mi)
	mi.global_position = pos
	return mi


# ---------------------------------------------------------------- подписи

func _build_ui() -> void:
	_ui = CanvasLayer.new()
	_ui.layer = 9
	_ui.visible = false
	add_child(_ui)
	_title = _label(22, COL_EDGE, 110)
	_hint = _label(14, Color(1, 0.85, 0.7, 0.85), 142)
	_hint.text = "PICK AN ATTACK CARD, CLICK AN ENEMY  ·  RIGHT-CLICK A CARD: SACRIFICE IT FOR +1 MANA"


func _label(size: int, color: Color, y: float) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.anchor_right = 1.0
	l.offset_top = y
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
	_ui.add_child(l)
	return l


func _update_ui() -> void:
	var g := _current()
	if g.is_empty():
		return
	var kind := "1 big + 2 small" if g.type == board.GroupType.STRONG else "3 enemies"
	_title.text = "%s (%s)  ·  GROUP %d / %d" % [str(g.name).to_upper(), kind, _wave, _wave + groups.size() - 1]
