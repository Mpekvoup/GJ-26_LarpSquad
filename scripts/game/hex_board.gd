extends Node3D
## Гексовое поле: находит гексы прямо в геометрии модели плиток, генерирует уровень,
## рисует туман/подсветку поверх плиток и двигает героя кликом по соседнему гексу.
##
## Управление: ЛКМ по подсвеченному соседнему гексу — шаг героя.
## F6 — показать/скрыть всё поле (отладка).
##
## Сигналы — точки подключения для следующих систем (карты, кости, бой):
##   tile_entered(tile, first_time) — герой встал на тайл (tile — словарь, см. _make_tile)
##   level_started(level)

signal tile_entered(tile: Dictionary, first_time: bool)
signal level_started(level: int)
## Герой приземлился (после шага или перестановки на новый уровень).
signal move_finished

enum TileType { EMPTY, ENEMY, TREASURE, EXIT }
const TYPE_NAMES := ["Empty", "Enemies", "Treasure", "Exit"]

## Модель плиток (одна сетка) — из неё вычисляются центры гексов.
@export var tiles: Node3D
## Фигурка героя.
@export var hero: Node3D
@export var camera: Camera3D
## Вступительный пролёт камеры: пока он идёт, клики по полю игнорируются.
@export var intro: Node

@export_group("Generation")
## 0 — каждый запуск новое поле; любое другое число — одинаковое поле (удобно тестировать).
@export var seed_value := 0
@export var start_level := 1
## Доля тайлов с врагами на 1-м уровне и прибавка за каждый следующий.
@export_range(0.0, 1.0) var enemy_chance := 0.22
@export_range(0.0, 0.2) var enemy_chance_per_level := 0.05
@export_range(0.0, 1.0) var enemy_chance_max := 0.5

@export_group("Hero movement")
@export var hop_time := 0.38
@export var hop_height := 0.07
@export var turn_time := 0.15

@export_group("Debug")
## Показывать все тайлы и их типы без тумана.
@export var reveal_all := false

const DIRS: Array[Vector2i] = [
	Vector2i(1, 0), Vector2i(1, -1), Vector2i(0, -1),
	Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, 1),
]

const COL_FOG := Color(0.0, 0.0, 0.0, 0.62)
const COL_ENEMY := Color(0.85, 0.12, 0.08, 0.32)
const COL_TREASURE := Color(1.0, 0.78, 0.15, 0.4)
const COL_EXIT := Color(0.25, 0.75, 1.0, 0.45)
const COL_VISITED := Color(0.0, 0.0, 0.0, 0.18)
const COL_REACH := Color(0.95, 0.7, 0.35)
const COL_HOVER := Color(1.0, 0.95, 0.75)

var level := 1
var hex_radius := 0.14      ## Радиус гекса до угла, м (вычисляется из модели).
var top_y := 1.07           ## Высота верхней грани плиток в мире.
var tiles_by_axial := {}    ## Vector2i -> Dictionary
var hero_axial := Vector2i.ZERO

var _origin := Vector3.ZERO ## Центр гекса с координатами (0, 0).
var _pivot: Node3D          ## Точка опоры фигурки (в центре подставки).
var _busy := false
var _input_locked := false
## На сколько гексов можно шагнуть следующим ходом (карта Haste увеличивает).
var move_range := 1
var _hover := Vector2i(999, 999)
var _rng := RandomNumberGenerator.new()
var _status: Label
var _hop_from := Vector3.ZERO
var _hop_to := Vector3.ZERO


func _ready() -> void:
	# Героя нужно перевесить на точку опоры, а пока корень сцены собирает детей,
	# двигать узлы между родителями нельзя — поэтому настройка на следующем кадре.
	_setup.call_deferred()


func _setup() -> void:
	if tiles == null or hero == null or camera == null:
		push_error("HexBoard: не назначены tiles / hero / camera")
		return
	if not _detect_hexes():
		push_error("HexBoard: не удалось найти гексы в модели плиток")
		return
	_make_hero_pivot()
	_make_status_label()
	if intro and intro.get("enabled") and intro.has_signal("finished"):
		_input_locked = true
		intro.connect("finished", func(): set_input_locked(false), CONNECT_ONE_SHOT)
	if seed_value != 0:
		_rng.seed = seed_value
	else:
		_rng.randomize()
	level = start_level
	_generate_level()
	_place_hero_instant(hero_axial)
	_enter_tile(hero_axial)


# ---------------------------------------------------------------- поиск гексов

## Центры гексов вычисляются по вершинам верхней грани модели: в каждом углу гекса
## скопление вершин (скос). Так поле само подстроится, если художник перевыгрузит модель.
func _detect_hexes() -> bool:
	var meshes := tiles.find_children("*", "MeshInstance3D", true, false)
	if meshes.is_empty():
		return false
	var mi: MeshInstance3D = meshes[0]
	var verts: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var xf := mi.global_transform
	var world := PackedVector3Array()
	var ymax := -INF
	for v in verts:
		var w := xf * v
		world.append(w)
		ymax = maxf(ymax, w.y)
	top_y = ymax

	# Скопления вершин верхней грани = углы гексов.
	var clusters: Array = []  # [sum: Vector2, count: int]
	for w in world:
		if w.y < ymax - 0.0015:
			continue
		var p := Vector2(w.x, w.z)
		var found := false
		for c in clusters:
			if (c[0] / c[1]).distance_to(p) < 0.03:
				c[0] += p
				c[1] += 1
				found = true
				break
		if not found:
			clusters.append([p, 1])
	var corners: Array[Vector2] = []
	for c in clusters:
		corners.append(c[0] / c[1])
	if corners.size() < 6:
		return false

	# Радиус гекса = типичное расстояние между соседними углами.
	var nn: Array[float] = []
	for a in corners:
		var best := INF
		for b in corners:
			if a != b:
				best = minf(best, a.distance_to(b))
		nn.append(best)
	nn.sort()
	hex_radius = nn[nn.size() / 2]

	# Центр — точка, вокруг которой на расстоянии радиуса стоят все 6 углов.
	var centers: Array[Vector2] = []
	for c in corners:
		for k in 6:
			var ang := deg_to_rad(90.0 + 60.0 * k)
			var cand := c + Vector2(cos(ang), sin(ang)) * hex_radius
			var dup := false
			for e in centers:
				if e.distance_to(cand) < hex_radius * 0.3:
					dup = true
					break
			if dup:
				continue
			var n := 0
			for q in corners:
				if absf(q.distance_to(cand) - hex_radius) < hex_radius * 0.15:
					n += 1
			if n >= 6:
				centers.append(cand)
	if centers.is_empty():
		return false

	# Осевые координаты (гексы «остриём вверх» по оси Z).
	var o := centers[0]
	_origin = Vector3(o.x, top_y, o.y)
	tiles_by_axial.clear()
	for c in centers:
		var ax := _world_to_axial(Vector3(c.x, top_y, c.y))
		tiles_by_axial[ax] = _make_tile(ax, Vector3(c.x, top_y, c.y))
	print("HexBoard: гексов найдено %d, радиус %.3f м" % [tiles_by_axial.size(), hex_radius])
	return true


func _make_tile(ax: Vector2i, center: Vector3) -> Dictionary:
	var t := {
		"axial": ax,
		"center": center,
		"type": TileType.EMPTY,
		"difficulty": 0,      ## 0 — нет врагов, 1..3 — слабые / средние / сильные.
		"visited": false,
		"revealed": false,
		"overlay": null,
		"material": null,
		"ring": null,
	}
	_make_overlay(t)
	return t


func _world_to_axial(p: Vector3) -> Vector2i:
	var x := (p.x - _origin.x) / hex_radius
	var z := (p.z - _origin.z) / hex_radius
	var q := sqrt(3.0) / 3.0 * x - z / 3.0
	var r := 2.0 / 3.0 * z
	return _axial_round(q, r)


func _axial_round(q: float, r: float) -> Vector2i:
	var s := -q - r
	var rq := roundf(q)
	var rr := roundf(r)
	var rs := roundf(s)
	var dq := absf(rq - q)
	var dr := absf(rr - r)
	var ds := absf(rs - s)
	if dq > dr and dq > ds:
		rq = -rr - rs
	elif dr > ds:
		rr = -rq - rs
	return Vector2i(int(rq), int(rr))


static func hex_distance(a: Vector2i, b: Vector2i) -> int:
	var d := a - b
	return (absi(d.x) + absi(d.y) + absi(d.x + d.y)) / 2


func neighbors(ax: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for d in DIRS:
		if tiles_by_axial.has(ax + d):
			out.append(ax + d)
	return out


# ---------------------------------------------------------------- генерация

func _generate_level() -> void:
	var all: Array = tiles_by_axial.keys()
	for ax in all:
		var t: Dictionary = tiles_by_axial[ax]
		t.type = TileType.EMPTY
		t.difficulty = 0
		t.visited = false
		t.revealed = false

	# Старт — случайный тайл, выход — один из самых дальних от старта.
	hero_axial = all[_rng.randi() % all.size()]
	var far: Array = []
	var maxd := 0
	for ax in all:
		maxd = maxi(maxd, hex_distance(ax, hero_axial))
	for ax in all:
		if hex_distance(ax, hero_axial) >= maxi(2, int(maxd * 0.7)):
			far.append(ax)
	var exit_ax: Vector2i = far[_rng.randi() % far.size()]
	tiles_by_axial[exit_ax].type = TileType.EXIT

	# Сокровищницы окружены кольцом врагов.
	var treasure_count := clampi(1 + (level - 1) / 2, 1, 3)
	var treasures: Array[Vector2i] = []
	var tries := 0
	while treasures.size() < treasure_count and tries < 200:
		tries += 1
		var ax: Vector2i = all[_rng.randi() % all.size()]
		if hex_distance(ax, hero_axial) < 3 or hex_distance(ax, exit_ax) < 2:
			continue
		var ok := true
		for other in treasures:
			if hex_distance(ax, other) < 3:
				ok = false
		if not ok:
			continue
		treasures.append(ax)
		var tt: Dictionary = tiles_by_axial[ax]
		tt.type = TileType.TREASURE
		tt.difficulty = 3
		for n in neighbors(ax):
			if n == hero_axial or n == exit_ax:
				continue
			var nt: Dictionary = tiles_by_axial[n]
			if nt.type == TileType.EMPTY:
				nt.type = TileType.ENEMY
				nt.difficulty = _roll_difficulty(1)

	# Остальное — пусто или враги, враги чаще с каждым уровнем.
	var chance := minf(enemy_chance + enemy_chance_per_level * (level - 1), enemy_chance_max)
	for ax in all:
		var t: Dictionary = tiles_by_axial[ax]
		if t.type != TileType.EMPTY or ax == hero_axial:
			continue
		# Рядом со стартом врагов нет — первый шаг всегда безопасный.
		if hex_distance(ax, hero_axial) <= 1:
			continue
		if _rng.randf() < chance:
			t.type = TileType.ENEMY
			t.difficulty = _roll_difficulty(0)

	level_started.emit(level)
	_refresh_all()


## Сила врагов по процентам; с уровнем растёт шанс сильных. bonus сдвигает вверх.
func _roll_difficulty(bonus: int) -> int:
	var strong := clampf(0.05 + 0.07 * (level - 1), 0.0, 0.5)
	var mid := clampf(0.25 + 0.05 * (level - 1), 0.0, 0.45)
	var x := _rng.randf()
	var d := 3 if x < strong else (2 if x < strong + mid else 1)
	return mini(d + bonus, 3)


# ---------------------------------------------------------------- ходы

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F6:
		reveal_all = not reveal_all
		_refresh_all()
		return
	if _busy or _input_locked:
		return
	if event is InputEventMouseMotion:
		_set_hover(_pick(event.position))
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var ax := _pick(event.position)
		if not _busy and not _input_locked and _can_move_to(ax):
			get_viewport().set_input_as_handled()
			move_hero(ax)


func _can_move_to(ax: Vector2i) -> bool:
	if not tiles_by_axial.has(ax):
		return false
	var d := hex_distance(ax, hero_axial)
	return d >= 1 and d <= move_range


## Можно ли сейчас действовать (ходить, разыгрывать карты).
func is_busy() -> bool:
	return _busy or _input_locked


func set_input_locked(value: bool) -> void:
	_input_locked = value
	_refresh_all()


## Дальность следующего шага; после шага сбрасывается в 1.
func set_move_range(value: int) -> void:
	move_range = maxi(1, value)
	_refresh_all()


## Гекс под курсором: луч из камеры пересекается с плоскостью верха плиток.
func _pick(screen_pos: Vector2) -> Vector2i:
	var from := camera.project_ray_origin(screen_pos)
	var dir := camera.project_ray_normal(screen_pos)
	if absf(dir.y) < 1e-5:
		return Vector2i(999, 999)
	var t := (top_y - from.y) / dir.y
	if t < 0.0:
		return Vector2i(999, 999)
	var ax := _world_to_axial(from + dir * t)
	return ax if tiles_by_axial.has(ax) else Vector2i(999, 999)


func _set_hover(ax: Vector2i) -> void:
	if ax == _hover:
		return
	var old := _hover
	_hover = ax
	if tiles_by_axial.has(old):
		_refresh_tile(tiles_by_axial[old])
	if tiles_by_axial.has(ax):
		_refresh_tile(tiles_by_axial[ax])


## Шаг героя на соседний гекс прыжком по дуге. Можно вызывать из других систем
## (например, карта «Рывок»), поэтому проверку соседства делает вызывающий.
func move_hero(ax: Vector2i) -> void:
	if _busy or not tiles_by_axial.has(ax):
		return
	_busy = true
	var from := _pivot.global_position
	var to: Vector3 = tiles_by_axial[ax].center
	var dir := to - from
	var yaw := atan2(-dir.x, -dir.z)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(_pivot, "rotation:y", _closest_angle(_pivot.rotation.y, yaw), turn_time) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_hop_from = from
	_hop_to = to
	tw.tween_method(_hop_step, 0.0, 1.0, hop_time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	await tw.finished
	_pivot.global_position = to
	hero_axial = ax
	move_range = 1
	_busy = false
	move_finished.emit()
	_enter_tile(ax)


func _hop_step(k: float) -> void:
	_pivot.global_position = _hop_from.lerp(_hop_to, k) + Vector3.UP * sin(PI * k) * hop_height


func _enter_tile(ax: Vector2i) -> void:
	var t: Dictionary = tiles_by_axial[ax]
	var first_time: bool = not t.visited
	t.visited = true
	t.revealed = true
	for n in neighbors(ax):
		tiles_by_axial[n].revealed = true
	_refresh_all()
	_update_status(t, first_time)
	tile_entered.emit(t, first_time)
	if t.type == TileType.EXIT:
		_next_level()


func _next_level() -> void:
	_busy = true
	await get_tree().create_timer(0.6).timeout
	level += 1
	_generate_level()
	# Фигурку поднимают со стола и ставят на новый случайный тайл.
	var to: Vector3 = tiles_by_axial[hero_axial].center
	var up := Vector3.UP * 0.18
	var tw := create_tween()
	tw.tween_property(_pivot, "global_position", _pivot.global_position + up, 0.3) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(_pivot, "global_position", to + up, 0.45) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(_pivot, "global_position", to, 0.25) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	await tw.finished
	_busy = false
	move_finished.emit()
	_enter_tile(hero_axial)


# ---------------------------------------------------------------- фигурка

## Корень модели героя стоит в центре стола, а не под ногами, поэтому вращать
## его напрямую нельзя. Вставляем точку опоры в центр подставки и вешаем модель на неё.
func _make_hero_pivot() -> void:
	var box := AABB()
	var first := true
	for m in hero.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = m.global_transform * m.get_aabb()
		box = b if first else box.merge(b)
		first = false
	var base := box.get_center()
	base.y = top_y
	_pivot = Node3D.new()
	_pivot.name = "HeroPivot"
	add_child(_pivot)
	_pivot.global_position = base
	hero.reparent(_pivot, true)


func _place_hero_instant(ax: Vector2i) -> void:
	_pivot.global_position = tiles_by_axial[ax].center


static func _closest_angle(from: float, to: float) -> float:
	return from + wrapf(to - from, -PI, PI)


# ---------------------------------------------------------------- отображение

func _make_overlay(t: Dictionary) -> void:
	var mesh := CylinderMesh.new()
	mesh.radial_segments = 6
	mesh.rings = 1
	mesh.top_radius = hex_radius * 0.9
	mesh.bottom_radius = hex_radius * 0.9
	mesh.height = 0.002
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Обычная прозрачность здесь не видна: постобработка берёт снимок экрана до
	# прозрачных объектов. Alpha hash рисуется вместе с непрозрачными (дизерингом).
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(0, 0, 0, 0)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = t.center + Vector3.UP * 0.002
	t.overlay = mi
	t.material = mat

	# Контур для соседних гексов, куда можно шагнуть.
	var ring := MeshInstance3D.new()
	ring.mesh = _ring_mesh()
	var rmat := StandardMaterial3D.new()
	rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring.material_override = rmat
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.visible = false
	add_child(ring)
	ring.global_position = t.center + Vector3.UP * 0.0035
	t.ring = ring


var _ring_cache: ArrayMesh

## Плоское шестиугольное кольцо (остриём по Z, как гексы модели).
func _ring_mesh() -> ArrayMesh:
	if _ring_cache:
		return _ring_cache
	var outer := hex_radius * 0.9
	var inner := hex_radius * 0.8
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 6:
		var a0 := deg_to_rad(90.0 + 60.0 * i)
		var a1 := deg_to_rad(90.0 + 60.0 * (i + 1))
		var o0 := Vector3(cos(a0), 0, sin(a0)) * outer
		var o1 := Vector3(cos(a1), 0, sin(a1)) * outer
		var i0 := Vector3(cos(a0), 0, sin(a0)) * inner
		var i1 := Vector3(cos(a1), 0, sin(a1)) * inner
		st.add_vertex(o0); st.add_vertex(o1); st.add_vertex(i1)
		st.add_vertex(o0); st.add_vertex(i1); st.add_vertex(i0)
	_ring_cache = st.commit()
	return _ring_cache


func _refresh_all() -> void:
	for ax in tiles_by_axial:
		_refresh_tile(tiles_by_axial[ax])


func _refresh_tile(t: Dictionary) -> void:
	var c := Color(0, 0, 0, 0)
	var seen: bool = t.revealed or reveal_all
	if not seen:
		c = COL_FOG
		# Сокровищница светится даже сквозь туман — она манит, но охраняется.
		if t.type == TileType.TREASURE:
			c = Color(0.55, 0.4, 0.05, 0.45)
	else:
		match t.type:
			TileType.ENEMY: c = COL_ENEMY
			TileType.TREASURE: c = COL_TREASURE
			TileType.EXIT: c = COL_EXIT
		if t.visited and t.type != TileType.EXIT and t.axial != hero_axial:
			c = c.blend(COL_VISITED) if c.a > 0.0 else COL_VISITED
	var reach := not _busy and not _input_locked and _can_move_to(t.axial)
	t.ring.visible = reach
	if reach:
		var hovered: bool = t.axial == _hover
		t.ring.material_override.albedo_color = COL_HOVER if hovered else COL_REACH
		t.ring.scale = Vector3.ONE * (1.04 if hovered else 1.0)
	t.material.albedo_color = c
	t.overlay.visible = c.a > 0.01


func _make_status_label() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_status = Label.new()
	# Левый верхний угол, под счётчиком FPS (низ экрана занят рукой карт).
	_status.position = Vector2(16, 44)
	_status.add_theme_font_size_override("font_size", 18)
	_status.add_theme_color_override("font_outline_color", Color.BLACK)
	_status.add_theme_constant_override("outline_size", 6)
	layer.add_child(_status)


func _update_status(t: Dictionary, first_time: bool) -> void:
	var txt := "Level %d  ·  %s" % [level, TYPE_NAMES[t.type]]
	if t.type == TileType.ENEMY:
		txt += " (strength %d)" % t.difficulty
	if not first_time and t.type != TileType.EMPTY:
		txt += "  ·  already cleared"
	txt += "\nClick a highlighted hex to move, or play a card"
	_status.text = txt
