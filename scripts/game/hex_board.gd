extends Node3D
## Гексовое поле: находит гексы прямо в геометрии модели плиток, генерирует уровень,
## рисует метки поверх плиток и двигает героя кликом по соседнему гексу.
##
## Что видно на поле:
##   туман войны — тёмные гексы: где герой не был и рядом с которыми не проходил.
##   враги — красные треугольники (под туманом не видны). Остриё смотрит на героя.
##           Яркие — «проснулись» (герой ближе enemy_sight) и идут к нему.
##           Тусклые — спят (герой далеко).
##   сокровищница — золотой квадрат; выход — синий гекс. Оба скрыты и выглядят как
##           пустые гексы, пока герой не встанет рядом.
##   флюгер на столе (модель художника) — показывает примерное направление к выходу
##           или к ближайшей сокровищнице. Наведи — обводка, клик — выбор цели.
##
## Ход: герой шагает → если на тайле враг, бой → события тайла → проснувшиеся враги
## делают шаг к герою; кто дошёл до героя — бой.
##
## Управление: ЛКМ по подсвеченному гексу — шаг героя. F6 — показать скрытое (отладка).
##
## Сигналы:
##   tile_entered(tile, first_time) — герой встал на тайл (tile — словарь, см. _make_tile)
##   enemy_encountered(enemy)       — встреча с врагом; GameSession решает бой
##                                    и вызывает remove_enemy(), если враг побеждён
##   level_started(level), move_finished

signal tile_entered(tile: Dictionary, first_time: bool)
signal level_started(level: int)
## Ход закончился (герой приземлился, враги сходили) — можно действовать.
signal move_finished
signal enemy_encountered(enemy: Dictionary)
## Бой на арене закончился (BattleManager вызывает end_fight()).
signal fight_over
## Выбрана тропа на развилке (словарь из _fork_options) — сессия лечит / даёт карту.
signal path_chosen(path: Dictionary)

enum TileType { EMPTY, TREASURE, EXIT }
const TYPE_NAMES := ["Empty", "Treasure", "Exit"]
const ENEMY_NAMES := ["", "Slimes", "Wolves", "Goblins"]
## Свечение боссов на доске: мини — красно-оранжевое, супер — фиолетовое.
const BOSS_GLOW := {"mini": Color(1.0, 0.3, 0.05), "super": Color(0.7, 0.2, 1.0)}
## Каждый треугольник — группа: NORMAL — 3 обычных врага, STRONG — 1 большой + 2 маленьких.
enum GroupType { NORMAL, STRONG }

## Модель плиток (одна сетка) — из неё вычисляются центры гексов.
@export var tiles: Node3D
## Фигурка героя.
@export var hero: Node3D
@export var camera: Camera3D
## Вступительный пролёт камеры: пока он идёт, клики по полю игнорируются.
@export var intro: Node
## Реплики DM (dm_dialogue.gd): после пролёта камеры играется вступительный разговор.
@export var dialogue: Node
## Стрелка флюгера на столе (узел из модели окружения) — показывает на выход.
@export var weathervane_arrow: Node3D
## Включить, если стрелка показывает хвостом, а не остриём.
@export var weathervane_flip := false
## Остальные части флюгера (шест, буквы) — тоже обводятся и кликаются.
@export var weathervane_parts: Array[NodePath] = []
@export var weathervane_outline_color := Color(1.0, 0.55, 0.2)
## Яркость подсветки наконечника стрелки.
@export var weathervane_glow_energy := 0.25

@export_group("Generation")
## 0 — каждый запуск новое поле; любое другое число — одинаковое поле (удобно тестировать).
@export var seed_value := 0
@export var start_level := 1
## Доля тайлов с врагами на 1-м уровне и прибавка за каждый следующий.
@export_range(0.0, 1.0) var enemy_chance := 0.27
@export_range(0.0, 0.2) var enemy_chance_per_level := 0.05
@export_range(0.0, 1.0) var enemy_chance_max := 0.5
## Враги появляются не ближе этого числа гексов от старта — чтобы не напали
## в первые ходы (они просыпаются в пределах enemy_sight).
@export var enemy_min_distance := 5
## Минимум врагов на уровне: enemy_min_count + номер уровня.
@export var enemy_min_count := 4
## Боссы сторожат выход: мини-босс на каждом mini_boss_every-м этаже,
## супербосс на каждом super_boss_every-м (он важнее, если совпали).
@export var mini_boss_every := 2
@export var super_boss_every := 5
## Шанс усиленной группы (1 большой + 2 маленьких) и прибавка за уровень.
@export_range(0.0, 1.0) var strong_group_chance := 0.3
@export_range(0.0, 0.3) var strong_group_chance_per_level := 0.1

@export_group("Enemies")
## Ходят ли враги к герою. Выключено — стоят на месте, бой только если наступить на них.
@export var enemies_move := false
## Шанс, что Sneak проведёт через гекс врага без боя.
@export_range(0.0, 1.0) var sneak_chance := 0.5
## Враги ближе этого числа гексов идут к герою (по шагу за его шаг).
@export var enemy_sight := 3
@export var enemy_hop_time := 0.3

@export_group("Hero movement")
@export var hop_time := 0.38
@export var hop_height := 0.07
@export var turn_time := 0.15
## Можно за один ход вернуться на любой гекс, где уже были (они тоже подсвечиваются).
@export var free_travel := true

@export_group("Chest")
## Высота сундука — доля радиуса гекса; доворот модели вокруг Y (если смотрит не туда).
@export var chest_height := 0.8
## На какую высоту (в радиусах гекса) сундук взлетает над героем при открытии.
@export var chest_lift := 2.6
@export var chest_yaw := 0.0

@export_group("Props")
## Декор на гексах: камень или куст в каждом (hex_props.gd).
@export_range(0.0, 1.0) var prop_chance := 1.0
## Доля кустов среди декора (остальное — камни).
@export_range(0.0, 1.0) var bush_chance := 0.5
## Высота куста в радиусах гекса (камни ниже) и сдвиг от центра к углу гекса.
@export var prop_height := 0.42
@export_range(0.0, 0.8) var prop_offset := 0.58

@export_group("Debug")
## Показать скрытые выход и сокровищницы.
@export var reveal_all := false

const DIRS: Array[Vector2i] = [
	Vector2i(1, 0), Vector2i(1, -1), Vector2i(0, -1),
	Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, 1),
]

const COL_EXIT := Color(0.25, 0.75, 1.0, 0.55)
const COL_VISITED := Color(0.0, 0.0, 0.0, 0.2)
const COL_REACH := Color(0.95, 0.7, 0.35)
const COL_HOVER := Color(1.0, 0.95, 0.75)
const FreakModels = preload("res://scripts/game/freak_models.gd")
const ChestModel = preload("res://scripts/game/chest_model.gd")
const Sfx = preload("res://scripts/game/sfx.gd")
const HexProps = preload("res://scripts/game/hex_props.gd")
const COL_ENEMY_AWAKE := Color(0.9, 0.12, 0.06)
const COL_ENEMY_IDLE := Color(0.38, 0.05, 0.04)
const COL_GOLD := Color(1.0, 0.76, 0.18)
## Туман войны: гексы, где герой не был и рядом с которыми не проходил.
const COL_FOG := Color(0.0, 0.0, 0.0, 0.62)

var level := 1
var hex_radius := 0.14      ## Радиус гекса до угла, м (вычисляется из модели).
var top_y := 1.07           ## Высота верхней грани плиток в мире.
var tiles_by_axial := {}    ## Vector2i -> Dictionary
## Враги: Vector2i -> { axial, strength (1..3), node }.
var enemies := {}
var hero_axial := Vector2i.ZERO
var exit_axial := Vector2i.ZERO
## Карта-развилка (scripts/ui/fork_map.gd), её ставит GameSession. Нет — уровень сразу следующий.
var fork_map: Node
## Экран аукциона (scripts/ui/auction.gd) — средняя тропа развилки; ставит GameSession.
var auction_ui: Node
## Тропа, выбранная на развилке: меняет генерацию следующего уровня.
var _path := {}

## Средняя тропа развилки — всегда аукцион (обмен карт), уровень после него обычный.
const AUCTION_PATH := {"id": "auction", "title": "AUCTION", "text": "Trade your cards for new ones",
	"icon": "auction", "color": Color(0.95, 0.85, 0.5)}

## Боковые тропы развилки: на каждой развилке две разные случайные.
const PATHS := [
	{"id": "calm", "title": "QUIET TUNNEL", "text": "Fewer monsters roam here", "icon": "moon",
		"color": Color(0.55, 0.75, 1.0), "enemies": -2},
	{"id": "den", "title": "MONSTER DEN", "text": "More monsters, but one more chest", "icon": "skull",
		"color": Color(1.0, 0.4, 0.3), "enemies": 2, "treasure": 1},
	{"id": "vault", "title": "OLD VAULT", "text": "An extra chest, guarded by tougher packs", "icon": "chest",
		"color": Color(1.0, 0.78, 0.3), "treasure": 1, "strong": 0.25},
	{"id": "shrine", "title": "SHRINE", "text": "Rest at the shrine: restore 4 HP", "icon": "heart",
		"color": Color(1.0, 0.45, 0.6), "heal": 4},
	{"id": "cache", "title": "CARD CACHE", "text": "Find a random card on the way", "icon": "card",
		"color": Color(0.6, 1.0, 0.6), "card": 1},
]
## На сколько гексов можно шагнуть следующим ходом (карта Haste увеличивает).
var move_range := 1
## Сколько следующих шагов враги не видят героя (карта Sneak): они не ходят и
## выглядят спящими. Замечают героя снова после этого шага.
var hidden_steps := 0
## Карта Insight: столько ходов видно всё поле, потом туман возвращается.
var insight_steps := 0
## Идёт бой на арене: ход поля ждёт end_fight().
var in_fight := false

var _origin := Vector3.ZERO ## Центр гекса с координатами (0, 0).
var _pivot: Node3D          ## Точка опоры фигурки (в центре подставки).
var _busy := false
var _input_locked := false
var _hover := Vector2i(999, 999)
var _rng := RandomNumberGenerator.new()
var _status: Label
var _hop_from := Vector3.ZERO
var _hop_to := Vector3.ZERO
var _vane: Node3D           ## Точка опоры стрелки флюгера.
var _vane_target := 0.0
var _vane_spin := 0.0       ## Лишние обороты при смене уровня («ветер переменился»).

enum VaneMode { EXIT, TREASURE }
## Куда показывает флюгер: на выход или на ближайшую несобранную сокровищницу.
var vane_mode := VaneMode.EXIT
var _vane_meshes: Array[MeshInstance3D] = []
var _vane_outlines: Array[StandardMaterial3D] = []
var _vane_hover := false
var _vane_menu: PanelContainer
var _vane_buttons: Array[Button] = []
## Пока на флюгер ни разу не нажали, он зовёт к себе: пульсирует обводкой,
## огонёк на стрелке разгорается, а над ним покачивается «!».
var _vane_attention := true
var _vane_grow: Array[float] = []
var _vane_glow: OmniLight3D
var _vane_marker: Label3D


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
	_make_weathervane()
	# Пока идёт пролёт камеры и вступительный разговор, ходить нельзя.
	_input_locked = true
	if intro and intro.get("enabled") and intro.has_signal("finished"):
		intro.connect("finished", _start_intro_dialogue, CONNECT_ONE_SHOT)
	else:
		_start_intro_dialogue.call_deferred()
	if seed_value != 0:
		_rng.seed = seed_value
	else:
		_rng.randomize()
	level = start_level
	_generate_level()
	_place_hero_instant(hero_axial)
	_enter_tile(hero_axial)


func _start_intro_dialogue() -> void:
	var lines: PackedStringArray = dialogue.get("intro_lines") if dialogue else PackedStringArray()
	if lines.is_empty():
		set_input_locked(false)
		return
	dialogue.connect("finished", func(): set_input_locked(false), CONNECT_ONE_SHOT)
	dialogue.call("play", lines)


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
		"visited": false,
		"revealed": false,    ## Скрытое (выход, сокровищница) уже замечено.
		"overlay": null,
		"material": null,
		"ring": null,
		"marker": null,       ## Золотой квадрат сокровищницы.
		"prop": null,         ## Камень или куст у края гекса.
		"prop_shown": false,
	}
	_make_overlay(t)
	return t


func _world_to_axial(p: Vector3) -> Vector2i:
	var x := (p.x - _origin.x) / hex_radius
	var z := (p.z - _origin.z) / hex_radius
	var q := sqrt(3.0) / 3.0 * x - z / 3.0
	var r := 2.0 / 3.0 * z
	return _axial_round(q, r)


## Смещение в мире для осевого вектора (обратное к _world_to_axial).
func _axial_to_offset(ax: Vector2i) -> Vector3:
	return Vector3(sqrt(3.0) * (ax.x + ax.y / 2.0), 0.0, 1.5 * ax.y) * hex_radius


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
		t.visited = false
		t.revealed = false
		if t.marker:
			t.marker.queue_free()
			t.marker = null
		if t.prop:
			t.prop.queue_free()
			t.prop = null
		t.prop_shown = false
	_clear_enemies()

	# Старт — случайный тайл ближе к краю поля (от него далеко до другого края —
	# там место для врагов), выход — самый дальний от старта гекс.
	var edge: Array = all.filter(func(a): return _farthest(a) >= enemy_min_distance + 2)
	if edge.is_empty():
		edge = all
	hero_axial = edge[_rng.randi() % edge.size()]
	var far: Array = []
	var maxd := 0
	for ax in all:
		maxd = maxi(maxd, hex_distance(ax, hero_axial))
	for ax in all:
		if hex_distance(ax, hero_axial) == maxd:
			far.append(ax)
	exit_axial = far[_rng.randi() % far.size()]
	tiles_by_axial[exit_axial].type = TileType.EXIT

	# Сокровищницы — подальше от старта, выхода и друг от друга.
	var treasure_count := clampi(1 + (level - 1) / 2 + int(_path.get("treasure", 0)), 1, 4)
	var treasures: Array[Vector2i] = []
	var tries := 0
	while treasures.size() < treasure_count and tries < 200:
		tries += 1
		var ax: Vector2i = all[_rng.randi() % all.size()]
		if hex_distance(ax, hero_axial) < 3 or hex_distance(ax, exit_axial) < 2:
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
		tt.marker = _make_treasure_marker(tt.center)

	# Остальные враги бродят; с каждым уровнем их больше.
	var chance := minf(enemy_chance + enemy_chance_per_level * (level - 1), enemy_chance_max)
	for ax in all:
		var t: Dictionary = tiles_by_axial[ax]
		if t.type != TileType.EMPTY or ax == hero_axial or enemies.has(ax):
			continue
		# Рядом со стартом врагов нет — первые ходы безопасные.
		if hex_distance(ax, hero_axial) < enemy_min_distance:
			continue
		if _rng.randf() < chance:
			_spawn_enemy(ax, _roll_difficulty(0))
	# Дальняя зона меньше всего поля — добираем врагов до минимума.
	var spots: Array = all.filter(func(x): return tiles_by_axial[x].type == TileType.EMPTY 		and not enemies.has(x) and hex_distance(x, hero_axial) >= enemy_min_distance)
	spots.shuffle()
	var want := maxi(1, enemy_min_count + level + int(_path.get("enemies", 0)))
	# Тихая тропа: лишних бродячих врагов убираем до нужного числа.
	while enemies.size() > want:
		var ax: Vector2i = enemies.keys()[_rng.randi() % enemies.size()]
		enemies[ax].node.queue_free()
		enemies.erase(ax)
	while enemies.size() < want and not spots.is_empty():
		_spawn_enemy(spots.pop_back(), _roll_difficulty(0))

	# Босс встаёт на выход: чтобы спуститься, его надо победить.
	var boss := boss_for_level(level)
	if boss != "":
		_spawn_boss(exit_axial, boss)

	_spawn_props()
	_vane_spin = TAU * 2.0
	level_started.emit(level)
	_refresh_all()


## Камень или куст на каждом гексе — у одного из углов, чтобы не мешать фигуркам в центре.
func _spawn_props() -> void:
	var prng := RandomNumberGenerator.new()
	prng.seed = _rng.randi()
	for ax in tiles_by_axial:
		var t: Dictionary = tiles_by_axial[ax]
		if prng.randf() >= prop_chance:
			continue
		var prop := HexProps.make(prng, hex_radius * prop_height, bush_chance)
		add_child(prop)
		# Углы гекса (остриём по Z): 30° + 60°·k от оси X.
		var a := deg_to_rad(30.0 + 60.0 * prng.randi_range(0, 5)) + prng.randf_range(-0.25, 0.25)
		var off := Vector3(cos(a), 0.0, sin(a)) * hex_radius * prop_offset * prng.randf_range(0.9, 1.05)
		prop.global_position = t.center + off
		prop.visible = false
		t.prop = prop


## Расстояние от гекса до самого дальнего гекса поля.
func _farthest(ax: Vector2i) -> int:
	var m := 0
	for other in tiles_by_axial:
		m = maxi(m, hex_distance(ax, other))
	return m


## Сила врагов по процентам; с уровнем растёт шанс сильных. bonus сдвигает вверх.
func _roll_difficulty(bonus: int) -> int:
	var strong := clampf(0.05 + 0.07 * (level - 1) + float(_path.get("strong", 0.0)), 0.0, 0.7)
	var mid := clampf(0.25 + 0.05 * (level - 1), 0.0, 0.45)
	var x := _rng.randf()
	var d := 3 if x < strong else (2 if x < strong + mid else 1)
	return mini(d + bonus, 3)


# ---------------------------------------------------------------- враги

func _spawn_enemy(ax: Vector2i, strength: int) -> void:
	var strong_p := strong_group_chance + strong_group_chance_per_level * (level - 1)
	var group: int = GroupType.STRONG if _rng.randf() < strong_p else GroupType.NORMAL
	var node := _make_enemy_marker(strength, group == GroupType.STRONG)
	node.global_position = tiles_by_axial[ax].center
	enemies[ax] = {"axial": ax, "strength": strength, "group_type": group, "node": node}


## Какой босс на этаже: "super", "mini" или "" (нет босса).
func boss_for_level(l: int) -> String:
	if super_boss_every > 0 and l % super_boss_every == 0:
		return "super"
	if mini_boss_every > 0 and l % mini_boss_every == 0:
		return "mini"
	return ""


## Босс — крупный гоблин со свечением, стоит на месте и не ходит.
func _spawn_boss(ax: Vector2i, kind: String) -> void:
	var h := hex_radius * (1.05 if kind == "mini" else 1.4)
	var node: Node3D = FreakModels.make(3, 0, h)
	add_child(node)
	node.global_position = tiles_by_axial[ax].center
	node.set_meta("boss_glow", BOSS_GLOW[kind])
	enemies[ax] = {"axial": ax, "strength": 3, "group_type": GroupType.NORMAL, "node": node, "boss": kind}


func _clear_enemies() -> void:
	for e in enemies.values():
		e.node.queue_free()
	enemies.clear()


## Убрать врага с поля (побеждён или обойдён картой Sneak).
func remove_enemy(enemy: Dictionary) -> void:
	var ax: Vector2i = enemy.axial
	if enemies.get(ax) == enemy:
		enemies.erase(ax)
	var node: Node3D = enemy.node
	if is_instance_valid(node):
		var tw := create_tween()
		tw.tween_property(node, "scale", Vector3(1.3, 0.05, 1.3), 0.25) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
		tw.tween_callback(node.queue_free)
	_refresh_enemies()


## Враг уходит с поля в бой: гекс освобождается, метка прячется.
func take_enemy(enemy: Dictionary) -> void:
	if enemies.get(enemy.axial) == enemy:
		enemies.erase(enemy.axial)
	if is_instance_valid(enemy.node):
		enemy.node.visible = false


## Вернуть врага на карту (герой сбежал с арены картой Sneak):
## на свободный гекс рядом с героем, чтобы не стоять с ним на одном.
func return_enemy(enemy: Dictionary) -> void:
	var spot: Vector2i = enemy.axial
	if spot == hero_axial or enemies.has(spot):
		var free := neighbors(hero_axial).filter(func(n): return not enemies.has(n) and tiles_by_axial[n].type == TileType.EMPTY)
		if free.is_empty():
			free = tiles_by_axial.keys().filter(func(n): return not enemies.has(n) and n != hero_axial)
		spot = free[_rng.randi() % free.size()]
	enemy.axial = spot
	enemies[spot] = enemy
	if is_instance_valid(enemy.node):
		enemy.node.global_position = tiles_by_axial[spot].center
		enemy.node.visible = true


func begin_fight() -> void:
	in_fight = true


func end_fight() -> void:
	in_fight = false
	_refresh_all()
	fight_over.emit()


## Скрыть/показать всю карту подземелья (плитки, метки, героя, подписи).
func set_map_visible(v: bool) -> void:
	visible = v
	tiles.visible = v
	_status.visible = v
	if not v:
		_set_vane_hover(false)
		_vane_menu.hide()


## Шаг врагов во время боя: кто дошёл до героя — новая группа в очередь боя.
func arena_tick() -> void:
	var arrived: Array = await _enemy_move()
	for e in arrived:
		enemy_encountered.emit(e)


static func enemy_name(strength: int) -> String:
	return ENEMY_NAMES[clampi(strength, 1, 3)]


func _is_awake(e: Dictionary) -> bool:
	return hidden_steps <= 0 and hex_distance(e.axial, hero_axial) <= enemy_sight


## Спрятать героя от врагов на steps шагов.
## Карта Insight: всё поле видно steps ходов (тайлы при этом не считаются
## открытыми — после хода туман возвращается).
func set_insight(steps: int) -> void:
	insight_steps = maxi(0, steps)
	_refresh_all()


func _sees_all() -> bool:
	return reveal_all or insight_steps > 0


func set_hidden(steps: int) -> void:
	hidden_steps = maxi(0, steps)
	_refresh_enemies()


## Проснувшиеся враги делают по шагу к герою. Кто дошёл до героя — бой.
func _enemy_phase() -> void:
	var arrived: Array = await _enemy_move()
	# Все дошедшие регистрируются сразу — одним боем, по группе на треугольник.
	for e in arrived:
		if _input_locked:
			return
		enemy_encountered.emit(e)
	if in_fight:
		await fight_over


func _enemy_move() -> Array:
	if not enemies_move:
		return []
	var movers: Array = enemies.values().filter(func(e): return _is_awake(e) and e.axial != hero_axial and not e.has("boss"))
	# Ближние ходят первыми, чтобы не загораживать дорогу задним.
	movers.sort_custom(_closer_to_hero)
	var tw: Tween = null
	var arrived: Array = []
	for e in movers:
		var best_d := hex_distance(e.axial, hero_axial)
		var options: Array[Vector2i] = []
		for n in neighbors(e.axial):
			if enemies.has(n):
				continue
			var d := hex_distance(n, hero_axial)
			if d < best_d:
				best_d = d
				options = [n]
			elif d == best_d and not options.is_empty():
				options.append(n)
		if options.is_empty():
			continue
		var to: Vector2i = options[_rng.randi() % options.size()]
		enemies.erase(e.axial)
		e.axial = to
		# На гекс героя могут запрыгнуть несколько треугольников — там их не храним.
		if to != hero_axial:
			enemies[to] = e
		if tw == null:
			tw = create_tween().set_parallel(true)
		var node: Node3D = e.node
		tw.tween_method(_enemy_hop.bind(node, node.global_position, tiles_by_axial[to].center),
			0.0, 1.0, enemy_hop_time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		if to == hero_axial:
			arrived.append(e)
	if tw:
		Sfx.play("enemy_step")
		await tw.finished
	_refresh_enemies()
	return arrived


func _closer_to_hero(a: Dictionary, b: Dictionary) -> bool:
	return hex_distance(a.axial, hero_axial) < hex_distance(b.axial, hero_axial)


func _enemy_hop(k: float, node: Node3D, from: Vector3, to: Vector3) -> void:
	node.global_position = from.lerp(to, k) + Vector3.UP * sin(PI * k) * hop_height * 0.6


## Цвет и разворот врагов: остриё смотрит на героя, проснувшиеся ярче.
func _refresh_enemies() -> void:
	if _pivot == null:
		return
	for e in enemies.values():
		var node: Node3D = e.node
		var dir: Vector3 = _pivot.global_position - node.global_position
		if dir.length_squared() > 1e-6:
			node.rotation.y = atan2(-dir.x, -dir.z)
		# Под туманом врага не видно.
		node.visible = _sees_all() or tiles_by_axial[e.axial].revealed
		# Враг, который видит героя, слегка светится красным.
		var mat: StandardMaterial3D = node.get_meta("mat")
		if node.has_meta("boss_glow"):
			mat.emission = node.get_meta("boss_glow")
			mat.emission_energy_multiplier = 0.6
			continue
		var awake := _is_awake(e)
		mat.emission = COL_ENEMY_AWAKE if awake else Color.BLACK
		mat.emission_energy_multiplier = 0.35 if awake else 0.0


# ---------------------------------------------------------------- ходы

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F6:
		reveal_all = not reveal_all
		_refresh_all()
		return
	if _input_locked:
		return
	if event is InputEventMouseMotion:
		var on_vane := _vane_hit(event.position)
		_set_vane_hover(on_vane)
		if not _busy:
			_set_hover(Vector2i(999, 999) if on_vane else _pick(event.position))
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		# Клик мимо открытого меню флюгера — просто закрыть его.
		if _vane_menu and _vane_menu.visible:
			_vane_menu.hide()
			get_viewport().set_input_as_handled()
			return
		if _vane_hit(event.position):
			_open_vane_menu(event.position)
			get_viewport().set_input_as_handled()
			return
		if _busy:
			return
		var ax := _pick(event.position)
		if not _busy and not _input_locked and _can_move_to(ax):
			get_viewport().set_input_as_handled()
			move_hero(ax)


func _can_move_to(ax: Vector2i) -> bool:
	if not tiles_by_axial.has(ax) or ax == hero_axial:
		return false
	if hex_distance(ax, hero_axial) <= move_range:
		return true
	# На любой гекс, где уже были, можно вернуться за один ход.
	return free_travel and tiles_by_axial[ax].visited


## Путь до цели по уже пройденным гексам (в обход врагов), без стартового гекса.
## Пусто — такого пути нет (например, после прыжка Haste между гексами разрыв).
func _visited_path(from: Vector2i, to: Vector2i) -> Array[Vector2i]:
	var prev := {from: from}
	var queue: Array[Vector2i] = [from]
	while not queue.is_empty():
		var cur: Vector2i = queue.pop_front()
		if cur == to:
			break
		for n in neighbors(cur):
			if prev.has(n):
				continue
			var ok: bool = n == to or (tiles_by_axial[n].visited and not enemies.has(n))
			if ok:
				prev[n] = cur
				queue.append(n)
	var path: Array[Vector2i] = []
	if not prev.has(to):
		return path
	var c := to
	while c != from:
		path.push_front(c)
		c = prev[c]
	return path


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


## Ход героя: прыжок на гекс, бой/событие тайла, затем ход врагов.
## Проверку дальности делает вызывающий (клик или другие системы).
func move_hero(ax: Vector2i) -> void:
	if _busy or not tiles_by_axial.has(ax):
		return
	_busy = true
	_refresh_all()
	# Возврат на дальний пройденный гекс — бежим туда короткими прыжками по пройденным.
	var path: Array[Vector2i] = [ax]
	if hex_distance(ax, hero_axial) > move_range and tiles_by_axial[ax].visited:
		var p := _visited_path(hero_axial, ax)
		if not p.is_empty():
			path = p
	var step_time: float = hop_time if path.size() == 1 else hop_time * 0.55
	for step in path:
		await _hop_to_tile(step, step_time)
	hero_axial = ax
	move_range = 1
	# Шаг в тени: враги его не заметили, но после этого шага снова видят героя.
	var sneaking := hidden_steps > 0
	await _enter_tile(ax)
	# Ход сделан — видение Insight гаснет, туман возвращается.
	if insight_steps > 0:
		insight_steps -= 1
		_refresh_all()
	if tiles_by_axial[ax].type == TileType.EXIT and not _input_locked:
		hidden_steps = 0
		return  # дальше работает _next_level
	if sneaking:
		hidden_steps -= 1
	elif not _input_locked:
		await _enemy_phase()
	_busy = false
	_refresh_all()
	move_finished.emit()


## Один прыжок фигурки на гекс (с поворотом в сторону прыжка).
func _hop_to_tile(ax: Vector2i, time: float) -> void:
	var from := _pivot.global_position
	var to: Vector3 = tiles_by_axial[ax].center
	var dir := to - from
	var yaw := atan2(-dir.x, -dir.z)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(_pivot, "rotation:y", _closest_angle(_pivot.rotation.y, yaw), minf(turn_time, time)) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_hop_from = from
	_hop_to = to
	tw.tween_method(_hop_step, 0.0, 1.0, time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	await tw.finished
	_pivot.global_position = to
	Sfx.play("step")   # приземление на гекс


func _hop_step(k: float) -> void:
	_pivot.global_position = _hop_from.lerp(_hop_to, k) + Vector3.UP * sin(PI * k) * hop_height


func _enter_tile(ax: Vector2i) -> void:
	var t: Dictionary = tiles_by_axial[ax]
	var first_time: bool = not t.visited
	# Сундук открывается (анимация) и больше не прячется туманом/посещением.
	if first_time and t.type == TileType.TREASURE and t.marker:
		var chest: Node3D = t.marker
		t.marker = null
		ChestModel.open(chest, hex_radius * chest_lift)
		Sfx.play("chest_creak")
		get_tree().create_timer(0.75).timeout.connect(func(): Sfx.play("chest"))   # вспышка — звон монет
	t.visited = true
	t.revealed = true
	# Скрытое замечаешь, только встав рядом.
	for n in neighbors(ax):
		tiles_by_axial[n].revealed = true
	_refresh_all()
	_update_status(t)
	# Карта Sneak: шанс sneak_chance пройти гекс врага без боя.
	var sneak_try: bool = enemies.has(ax) and hidden_steps > 0 and not enemies[ax].has("boss")
	if sneak_try and _rng.randf() < sneak_chance:
		_say("You slip past the %s." % enemy_name(enemies[ax].strength).to_lower())
	elif enemies.has(ax):
		if sneak_try:
			_say("The %s spot you!" % enemy_name(enemies[ax].strength).to_lower())
		enemy_encountered.emit(enemies[ax])
		if in_fight:
			await fight_over
		if _input_locked:
			return  # герой погиб
	tile_entered.emit(t, first_time)
	if t.type == TileType.EXIT:
		_next_level()


## Тропы развилки слева направо: случайная, аукцион (если есть экран), случайная.
func _fork_options() -> Array:
	var pool: Array = PATHS.duplicate()
	var out: Array = []
	for k in 2:
		out.append(pool.pop_at(_rng.randi() % pool.size()))
	if auction_ui:
		out.insert(1, AUCTION_PATH)
	return out


func _next_level() -> void:
	_busy = true
	await get_tree().create_timer(0.6).timeout
	# Развилка: две тропы — налево и направо, каждая меняет следующий уровень.
	_path = {}
	if fork_map and fork_map.has_method("choose"):
		var opts := _fork_options()
		var i: int = await fork_map.choose(level + 1, opts)
		_path = opts[i]
		path_chosen.emit(_path)
		if _path.get("id") == "auction" and auction_ui and auction_ui.has_method("run"):
			await auction_ui.run()
	level += 1
	hidden_steps = 0
	insight_steps = 0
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
	await _enter_tile(hero_axial)
	move_finished.emit()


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


# ---------------------------------------------------------------- флюгер

## Флюгер — модель художника на столе (стрелка — узел weathervane_arrow).
## Стрелку вешаем на точку опоры в её центре и крутим вокруг вертикали.
## Показывает на выход грубо: по одному из шести направлений гекса, и ещё
## покачивается на «ветру».
func _make_weathervane() -> void:
	if weathervane_arrow == null:
		return
	_vane = Node3D.new()
	_vane.name = "WeathervanePivot"
	weathervane_arrow.get_parent().add_child(_vane)
	_vane.global_position = weathervane_arrow.global_position
	weathervane_arrow.reparent(_vane, true)

	# Наконечник стрелки подсвечен маленьким тёплым светом — крутится вместе с ней,
	# так направление видно даже в темноте.
	var glow := OmniLight3D.new()
	glow.name = "ArrowheadGlow"
	glow.light_color = weathervane_outline_color
	glow.light_energy = weathervane_glow_energy
	glow.omni_range = 0.14
	glow.omni_attenuation = 1.2
	glow.shadow_enabled = false
	_vane.add_child(glow)
	glow.position = Vector3(0.0, 0.035, 0.16 if weathervane_flip else -0.16)
	_vane_glow = glow

	# Обводка «вывернутой оболочкой»: та же геометрия чуть раздута, видны только
	# задние грани. Вешается как material_overlay только при наведении.
	var nodes: Array[Node] = [weathervane_arrow]
	for path in weathervane_parts:
		var n := get_node_or_null(path)
		if n:
			nodes.append(n)
	for n in nodes:
		var list := n.find_children("*", "MeshInstance3D", true, false)
		if n is MeshInstance3D:
			list.append(n)
		for m in list:
			var mat := StandardMaterial3D.new()
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.cull_mode = BaseMaterial3D.CULL_FRONT
			mat.grow = true
			# grow задаётся в единицах модели — делим на масштаб, чтобы в мире было ~4 мм.
			mat.grow_amount = 0.004 / maxf(0.0001, m.global_transform.basis.get_scale().x)
			mat.albedo_color = weathervane_outline_color
			_vane_meshes.append(m)
			_vane_outlines.append(mat)
			_vane_grow.append(mat.grow_amount)
	_make_vane_menu()

	# Значок над флюгером — висит, пока на флюгер не нажали.
	_vane_marker = Label3D.new()
	_vane_marker.text = "!"
	_vane_marker.font_size = 96
	_vane_marker.pixel_size = 0.002
	_vane_marker.outline_size = 24
	_vane_marker.modulate = Color(1.0, 0.85, 0.3)
	_vane_marker.outline_modulate = Color(0.08, 0.02, 0.0)
	_vane_marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_vane_marker.shaded = false
	_vane_marker.alpha_cut = Label3D.ALPHA_CUT_DISCARD   # прозрачность пропадает в постобработке
	add_child(_vane_marker)


## Курсор над флюгером. Без физики: в экранных координатах проверяем расстояние
## до шеста (вертикальный отрезок от стола до стрелки) и до узла стрелки наверху.
## Буквы и сама стрелка большие — по ним хитбокс накрыл бы соседние гексы.
func _vane_hit(pos: Vector2) -> bool:
	if _vane == null:
		return false
	var top := _vane.global_position
	var bottom := Vector3(top.x, top_y - 0.05, top.z)
	if camera.is_position_behind(top) or camera.is_position_behind(bottom):
		return false
	var a := camera.unproject_position(bottom)
	var b := camera.unproject_position(top)
	var near := Geometry2D.get_closest_point_to_segment(pos, a, b)
	return pos.distance_to(near) <= 10.0 or pos.distance_to(b) <= 18.0


func _set_vane_hover(on: bool) -> void:
	if on == _vane_hover:
		return
	_vane_hover = on
	for i in _vane_meshes.size():
		_vane_outlines[i].albedo_color = weathervane_outline_color
		_vane_outlines[i].grow_amount = _vane_grow[i]
		_vane_meshes[i].material_overlay = _vane_outlines[i] if on else null
	Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if on else Input.CURSOR_ARROW)


func _make_vane_menu() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 15
	add_child(layer)
	_vane_menu = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.012, 0.01, 0.92)
	sb.border_color = weathervane_outline_color.darkened(0.2)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	_vane_menu.add_theme_stylebox_override("panel", sb)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_vane_menu.add_child(box)
	var title := Label.new()
	title.text = "The weathervane seeks..."
	title.add_theme_color_override("font_color", weathervane_outline_color)
	title.add_theme_font_size_override("font_size", 15)
	box.add_child(title)
	for mode in [VaneMode.EXIT, VaneMode.TREASURE]:
		var b := Button.new()
		b.add_theme_font_size_override("font_size", 16)
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.pressed.connect(_choose_vane.bind(mode))
		box.add_child(b)
		_vane_buttons.append(b)
	_vane_menu.hide()
	layer.add_child(_vane_menu)


func _open_vane_menu(at: Vector2) -> void:
	_stop_vane_attention()
	_vane_buttons[0].text = ("▸ " if vane_mode == VaneMode.EXIT else "   ") + "Show the exit"
	_vane_buttons[1].text = ("▸ " if vane_mode == VaneMode.TREASURE else "   ") + "Show the treasure"
	_vane_buttons[1].disabled = _nearest_treasure() == Vector2i(999, 999)
	_vane_menu.reset_size()
	_vane_menu.show()
	var view := get_viewport().get_visible_rect().size
	var size := _vane_menu.get_combined_minimum_size()
	_vane_menu.position = Vector2(
		clampf(at.x - size.x / 2.0, 8.0, view.x - size.x - 8.0),
		clampf(at.y - size.y - 16.0, 8.0, view.y - size.y - 8.0))


func _choose_vane(mode: int) -> void:
	_vane_menu.hide()
	if mode == vane_mode:
		return
	vane_mode = mode
	_vane_spin = TAU  # стрелка делает оборот — видно, что цель сменилась
	_update_vane_target()
	_update_status(tiles_by_axial[hero_axial])
	_say("The weathervane seeks gold." if mode == VaneMode.TREASURE \
		else "The weathervane seeks the way down.")


## Ближайшая к герою несобранная сокровищница (или 999,999, если нет).
func _nearest_treasure() -> Vector2i:
	var best := Vector2i(999, 999)
	var best_d := 1 << 30
	for t in tiles_by_axial.values():
		if t.type == TileType.TREASURE and not t.visited:
			var d := hex_distance(t.axial, hero_axial)
			if d < best_d:
				best_d = d
				best = t.axial
	return best


func _say(text: String) -> void:
	if dialogue and dialogue.has_method("say"):
		dialogue.call("say", text)


func _update_vane_target() -> void:
	if _vane == null:
		return
	var goal_ax := exit_axial
	if vane_mode == VaneMode.TREASURE:
		var tr := _nearest_treasure()
		if tr == Vector2i(999, 999):
			# Золото собрано — флюгер сам возвращается к выходу.
			vane_mode = VaneMode.EXIT
			_say("No more gold here.")
		else:
			goal_ax = tr
	if goal_ax == hero_axial:
		return
	var want := _axial_to_offset(goal_ax - hero_axial)
	var best := Vector3.FORWARD
	var best_dot := -INF
	for d in DIRS:
		var v := _axial_to_offset(d).normalized()
		var dot := v.dot(want.normalized())
		if dot > best_dot:
			best_dot = dot
			best = v
	_vane_target = atan2(-best.x, -best.z) + (PI if weathervane_flip else 0.0)


func _process(delta: float) -> void:
	if _vane == null:
		return
	var t := Time.get_ticks_msec() / 1000.0
	var wobble := sin(t * 1.3) * 0.12 + sin(t * 3.7) * 0.05
	_vane_spin = maxf(0.0, _vane_spin - delta * 6.0)
	var goal := _vane_target + wobble + _vane_spin
	_vane.rotation.y = lerp_angle(_vane.rotation.y, goal, minf(1.0, delta * 4.0)) \
		if _vane_spin <= 0.0 else goal
	if _vane_attention:
		_pulse_vane(t)


## Флюгер зовёт к себе: обводка дышит (толщина и яркость), огонёк ярче,
## значок «!» над ним покачивается.
func _pulse_vane(t: float) -> void:
	var k := 0.5 + 0.5 * sin(t * 3.2)
	if not _vane_hover:
		for i in _vane_meshes.size():
			_vane_outlines[i].albedo_color = weathervane_outline_color * lerpf(0.45, 1.25, k)
			_vane_outlines[i].grow_amount = _vane_grow[i] * lerpf(0.6, 1.6, k)
			_vane_meshes[i].material_overlay = _vane_outlines[i]
	if _vane_glow:
		_vane_glow.light_energy = weathervane_glow_energy * lerpf(1.0, 3.5, k)
	if _vane_marker:
		_vane_marker.global_position = _vane.global_position + Vector3.UP * (0.17 + 0.02 * sin(t * 2.4))


func _stop_vane_attention() -> void:
	if not _vane_attention:
		return
	_vane_attention = false
	if _vane_marker:
		_vane_marker.queue_free()
		_vane_marker = null
	if _vane_glow:
		_vane_glow.light_energy = weathervane_glow_energy
	for i in _vane_meshes.size():
		_vane_outlines[i].albedo_color = weathervane_outline_color
		_vane_outlines[i].grow_amount = _vane_grow[i]
		_vane_meshes[i].material_overlay = _vane_outlines[i] if _vane_hover else null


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


## Враг-заглушка: плоский треугольник, остриё по -Z (разворачивается к герою).
## Чем сильнее враг, тем он крупнее и выше; усиленная группа ещё выше.
## Фигурка врага (модели «The FREAKS», см. freak_models.gd). Сильнее — крупнее,
## усиленная группа (1 большой + 2 малых) — ещё заметно крупнее.
func _make_enemy_marker(strength: int, strong := false) -> Node3D:
	var h := hex_radius * (0.55 + 0.08 * strength) * (1.35 if strong else 1.0)
	var root: Node3D = FreakModels.make(strength, _rng.randi(), h)
	add_child(root)
	return root


## Сокровищница: сундук (chest_model.gd), повёрнут к игроку.
func _make_treasure_marker(center: Vector3) -> Node3D:
	var chest: Node3D = ChestModel.make(hex_radius * chest_height)
	add_child(chest)
	chest.global_position = center
	var to_cam := camera.global_position - center
	chest.rotation.y = atan2(to_cam.x, to_cam.z) + chest_yaw
	chest.visible = false
	return chest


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
	_refresh_enemies()
	_update_vane_target()


func _refresh_tile(t: Dictionary) -> void:
	var c := Color(0, 0, 0, 0)
	var seen: bool = t.revealed or _sees_all()
	if not seen:
		c = COL_FOG
	elif t.type == TileType.EXIT:
		c = COL_EXIT
	elif t.visited and t.axial != hero_axial:
		c = COL_VISITED
	if t.marker:
		t.marker.visible = seen and not t.visited
	# Декор виден только без тумана; впервые открывшись — вырастает из стола.
	if t.prop:
		t.prop.visible = seen
		if seen and not t.prop_shown:
			t.prop_shown = true
			HexProps.pop_in(t.prop, randf() * 0.15)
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
	# Левый нижний угол: сверху реплики DM, по центру внизу рука карт.
	_status.anchor_top = 1.0
	_status.anchor_bottom = 1.0
	_status.offset_left = 16
	_status.offset_top = -58
	_status.add_theme_font_size_override("font_size", 15)
	_status.add_theme_color_override("font_outline_color", Color.BLACK)
	_status.add_theme_constant_override("outline_size", 5)
	layer.add_child(_status)


func _update_status(t: Dictionary) -> void:
	var seek := "exit" if vane_mode == VaneMode.EXIT else "treasure"
	_status.text = "Level %d  ·  %s  ·  weathervane: %s\nClick a glowing hex to move" \
		% [level, TYPE_NAMES[t.type], seek]
