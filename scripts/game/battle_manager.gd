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
## Ход: клик по врагу — герой бьёт (атака из GameSession), затем каждый живой враг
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

const COL_EDGE := Color(1.0, 0.45, 0.15)
const COL_PLAYER := Color(1.0, 0.75, 0.3)
const COL_ENEMY := Color(0.8, 0.1, 0.05)
const COL_HOVER := Color(1.0, 0.6, 0.3)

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
var _player: MeshInstance3D
var _ui: CanvasLayer
var _title: Label
var _hint: Label


func _ready() -> void:
	visible = false
	_build_ui()


## Можно ли сейчас бить врагов и играть карты.
func awaiting_input() -> bool:
	return active and _waiting


## Напавший треугольник: начинает бой или встаёт в очередь текущего.
func register(enemy: Dictionary) -> void:
	board.take_enemy(enemy)
	groups.append(_make_group(enemy))
	if active:
		_update_ui()
		_say("Another pack joins the fight. It waits its turn...")
		return
	_start()


# ---------------------------------------------------------------- группы

func _make_group(enemy: Dictionary) -> Dictionary:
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


func _current() -> Dictionary:
	return groups[0] if not groups.is_empty() else {}


func _alive(g: Dictionary) -> Array:
	return g.units.filter(func(u): return u.hp > 0)


# ---------------------------------------------------------------- бой

func _start() -> void:
	active = true
	_wave = 0
	board.begin_fight()
	board.set_map_visible(false)
	_build_arena()
	visible = true
	_ui.visible = true
	battle_started.emit()
	_next_group()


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
	# Удар героя.
	target.hp -= session.attack()
	_update_unit(target)
	await get_tree().create_timer(0.3).timeout
	if _alive(g).is_empty():
		await _group_done()
		return
	# Ответ живых врагов.
	var total := 0
	for u in _alive(g):
		total += maxi(0, u.dmg - session.defense_bonus)
	session.take_damage(total)
	if session.is_dead():
		return
	# Враги на скрытой карте подходят ближе; дошедшие регистрируются в очередь.
	await board.arena_tick()
	_update_ui()
	_waiting = true


func _group_done() -> void:
	var g: Dictionary = groups.pop_front()
	g.state = State.DEFEATED
	for u in g.units:
		if is_instance_valid(u.node):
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
		return
	_finish()


## Попытка побега картой Sneak: с шансом escape_chance бой заканчивается,
## иначе враги перекрывают путь и бой идёт дальше. Возвращает, удалось ли.
func try_escape() -> bool:
	if not active:
		return false
	if randf() < escape_chance:
		escape()
		return true
	_say("They block your way! There is no escape this time.")
	return false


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
	_say("You vanish into the shadows. The monsters are left snarling at nothing.")
	_finish()


func _finish() -> void:
	active = false
	_waiting = false
	visible = false
	_ui.visible = false
	if is_instance_valid(_player):
		_player.queue_free()
	board.set_map_visible(true)
	battle_finished.emit()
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
		if not u.is_empty():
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


func _set_hover(u: Dictionary) -> void:
	if is_same(u, _hover):
		return
	if not _hover.is_empty() and is_instance_valid(_hover.node):
		_hover.node.get_meta("mat").emission = COL_ENEMY
	_hover = u
	if not u.is_empty():
		u.node.get_meta("mat").emission = COL_HOVER
	Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if not u.is_empty() else Input.CURSOR_ARROW)


# ---------------------------------------------------------------- арена (заглушки)

func _build_arena() -> void:
	var seat: Transform3D = camera.get("_seat") if camera.get("_seat") != null else camera.global_transform
	_forward = -seat.basis.z
	_forward.y = 0.0
	_forward = _forward.normalized()
	_right = _forward.cross(Vector3.UP).normalized()

	for c in get_children():
		if c != _ui:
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
	# Игрок — цилиндр у ближнего к игроку края.
	var body := CylinderMesh.new()
	body.top_radius = _radius * 0.07
	body.bottom_radius = _radius * 0.09
	body.height = 0.07
	_player = _add_mesh(body, COL_PLAYER, _center - _forward * _radius * 0.55 + Vector3.UP * 0.046, 0.3)


func _spawn_units(g: Dictionary) -> void:
	# Большой (или первый) по центру дальней стороны, остальные по бокам.
	var spots := [Vector2(0.0, 0.5), Vector2(-0.45, 0.2), Vector2(0.45, 0.2)]
	for i in g.units.size():
		var u: Dictionary = g.units[i]
		var size := _unit_size(u)
		var prism := PrismMesh.new()
		prism.size = Vector3(size * 2.0, size * 2.0, size * 0.8)
		var pos: Vector3 = _center + _right * spots[i].x * _radius + _forward * spots[i].y * _radius
		var mi := _add_mesh(prism, COL_ENEMY, pos + Vector3.UP * (0.011 + size * 0.4), 0.5)
		# Лежит на столе, остриём к игроку.
		mi.look_at(mi.global_position - Vector3.UP, -_forward)
		var label := Label3D.new()
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.alpha_cut = Label3D.ALPHA_CUT_DISCARD   # обычная прозрачность пропадает в постобработке
		label.font_size = 48
		label.pixel_size = 0.0012
		label.outline_size = 12
		label.modulate = Color.WHITE
		add_child(label)
		label.global_position = pos + Vector3.UP * (size + 0.05)
		u.node = mi
		u.label = label
		_update_unit(u)


func _update_unit(u: Dictionary) -> void:
	if u.hp <= 0:
		u.node.visible = false
		u.label.visible = false
		if is_same(_hover, u):
			_set_hover({})
		return
	u.label.text = "%s %d/%d" % ["BIG" if u.kind == "big" else "", u.hp, u.max_hp]


## Материал плиток основного поля (с их текстурой).
func _tiles_material() -> Material:
	for m in board.tiles.find_children("*", "MeshInstance3D", true, false):
		var mat: Material = m.get_active_material(0)
		if mat:
			return mat
	return null


func _unit_size(u: Dictionary) -> float:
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
	_hint.text = "CLICK AN ENEMY TO STRIKE  ·  STRENGTH / SHIELD / HEAL CARDS WORK"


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
