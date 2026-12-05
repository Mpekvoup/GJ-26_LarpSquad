extends Node3D
## Зажигает свечи на столе: находит в моделях свечей кончики фитилей (самые высокие
## точки каждой свечи) и ставит туда огонёк, а на каждую группу свечей — тёплый свет.
## Огоньки и свет мерцают.

## Модели свечей (узлы из модели окружения). В одной модели может быть несколько свечей.
@export var candle_meshes: Array[NodePath] = []
@export var light_color := Color(1.0, 0.62, 0.28)
@export var light_energy := 0.03
@export var light_range := 0.6
@export var flame_size := 0.018
@export var flicker_amount := 0.25

var _lights: Array[OmniLight3D] = []
var _flames: Array[Node3D] = []
var _noise := FastNoiseLite.new()
var _t := 0.0


func _ready() -> void:
	_noise.seed = randi()
	for path in candle_meshes:
		var mi := get_node_or_null(path) as MeshInstance3D
		if mi == null:
			push_warning("Candles: нет узла %s" % path)
			continue
		var tips := _find_wicks(mi)
		if tips.is_empty():
			continue
		var center := Vector3.ZERO
		for p in tips:
			_add_flame(p)
			center += p
		center /= tips.size()
		var l := OmniLight3D.new()
		l.light_color = light_color
		l.light_energy = light_energy
		l.omni_range = light_range
		l.omni_attenuation = 1.6
		l.shadow_enabled = false
		add_child(l)
		l.global_position = center + Vector3.UP * 0.04
		_lights.append(l)


## Кончики фитилей: делим вершины на столбики по сетке 1 см и берём столбики,
## которые выше всех соседей в радиусе ~2 см и заметно выше подставки.
func _find_wicks(mi: MeshInstance3D) -> Array[Vector3]:
	var xf := mi.global_transform
	var cells := {}   # Vector2i -> Vector3 (самая высокая вершина в клетке)
	var ymin := INF
	var ymax := -INF
	for s in mi.mesh.get_surface_count():
		for v in mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
			var w: Vector3 = xf * v
			ymin = minf(ymin, w.y)
			ymax = maxf(ymax, w.y)
			var c := Vector2i(floori(w.x / 0.01), floori(w.z / 0.01))
			if not cells.has(c) or cells[c].y < w.y:
				cells[c] = w
	var peaks: Array[Vector3] = []
	# Выше подставки хотя бы на 4 см — иначе края плоской тарелки тоже «вершины».
	var min_h := ymin + 0.04
	for c in cells:
		var p: Vector3 = cells[c]
		if p.y < min_h:
			continue
		var is_peak := true
		for dx in range(-2, 3):
			for dz in range(-2, 3):
				var n: Vector2i = c + Vector2i(dx, dz)
				if n != c and cells.has(n) and cells[n].y > p.y:
					is_peak = false
		if is_peak:
			peaks.append(p)
	# У толстой свечи бортик вокруг фитиля тоже «вершина». Берём сначала самые
	# высокие точки и отбрасываем всё, что ближе 3.5 см к уже принятому фитилю.
	peaks.sort_custom(func(a, b): return a.y > b.y)
	var out: Array[Vector3] = []
	for p in peaks:
		var dup := false
		for q in out:
			if Vector2(q.x, q.z).distance_to(Vector2(p.x, p.z)) < 0.035:
				dup = true
		if not dup:
			out.append(p)
	return out


func _add_flame(tip: Vector3) -> void:
	var root := Node3D.new()
	add_child(root)
	root.global_position = tip
	var mesh := SphereMesh.new()
	mesh.radius = flame_size * 0.5
	mesh.height = flame_size * 1.8
	mesh.radial_segments = 8
	mesh.rings = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.85, 0.5, 0.18)
	var core := MeshInstance3D.new()
	core.mesh = mesh
	core.material_override = mat
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	core.position.y = flame_size * 0.85
	root.add_child(core)
	_flames.append(root)


func _process(delta: float) -> void:
	_t += delta * 8.0
	for i in _lights.size():
		var n := _noise.get_noise_1d(_t * 10.0 + i * 37.0)
		_lights[i].light_energy = light_energy * (1.0 + n * flicker_amount)
	for i in _flames.size():
		var n := _noise.get_noise_1d(_t * 12.0 + i * 53.0 + 500.0)
		_flames[i].scale = Vector3(1.0 - n * 0.15, 1.0 + n * 0.35, 1.0 - n * 0.15)
		_flames[i].rotation.z = n * 0.15
