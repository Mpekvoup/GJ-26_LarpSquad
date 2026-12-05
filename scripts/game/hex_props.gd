extends RefCounted
## Декор на гексах: камни (assets/models/props/stones.fbx — три камня L/M/S)
## и кусты (bush.fbx). make(rng, height) — случайный камень или куст, стоит дном
## в нуле, по центру XZ, случайно повёрнут. pop_in(node) — вырастает из стола,
## когда гекс открывается из тумана.

const STONES := "res://assets/models/props/stones.fbx"
const BUSH := "res://assets/models/props/bush.fbx"

static var _meshes := {}   ## путь → [{mesh, aabb}]


## Случайный декор. bush_chance — доля кустов (остальное — камни).
static func make(rng: RandomNumberGenerator, height: float, bush_chance := 0.5) -> Node3D:
	var bush := rng.randf() < bush_chance
	var list: Array = _load_meshes(BUSH if bush else STONES)
	var root := Node3D.new()
	root.name = "Bush" if bush else "Stone"
	if list.is_empty():
		return root
	var pick: Dictionary = list[rng.randi() % list.size()]
	var mi := MeshInstance3D.new()
	mi.mesh = pick.mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var basis: Basis = pick.basis
	var box: AABB = Transform3D(basis, Vector3.ZERO) * (pick.mesh as Mesh).get_aabb()
	# Камни мельче кустов; немного разброса по размеру.
	var h := height * (1.0 if bush else rng.randf_range(0.7, 1.0)) * rng.randf_range(0.85, 1.15)
	var k := h / maxf(0.0001, box.size.y)
	var c := box.get_center()
	mi.transform = Transform3D(basis.scaled(Vector3.ONE * k), Vector3(-c.x, -box.position.y, -c.z) * k)
	root.add_child(mi)
	root.rotation.y = rng.randf() * TAU
	root.set_meta("scale", root.scale)
	return root


## Вырасти из стола с лёгким пружинящим перелётом.
static func pop_in(node: Node3D, delay := 0.0) -> void:
	if not is_instance_valid(node) or not node.is_inside_tree():
		return
	var s0: Vector3 = node.get_meta("scale", Vector3.ONE)
	node.scale = Vector3(s0.x, 0.01, s0.z) * 0.6
	var tw := node.create_tween()
	if delay > 0.0:
		tw.tween_interval(delay)
	tw.tween_property(node, "scale", s0, 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Меши из модели (с её материалами), один раз на файл.
static func _load_meshes(path: String) -> Array:
	if _meshes.has(path):
		return _meshes[path]
	var out: Array = []
	var root: Node = null
	if ResourceLoader.exists(path):
		var ps := load(path) as PackedScene
		if ps:
			root = ps.instantiate()
	if root == null:
		# Модель ещё не импортирована редактором — читаем .fbx напрямую.
		var doc := FBXDocument.new()
		var state := FBXState.new()
		if doc.append_from_file(ProjectSettings.globalize_path(path), state) == OK:
			root = doc.generate_scene(state)
	if root == null:
		push_warning("HexProps: не удалось загрузить " + path)
	else:
		for m in root.find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi.mesh == null:
				continue
			# Материалы модели прикручиваем к самому мешу, чтобы копия их унаследовала.
			var mesh: Mesh = mi.mesh
			for s in mesh.get_surface_count():
				var mat := mi.get_active_material(s)
				if mat and mesh.surface_get_material(s) == null:
					mesh.surface_set_material(s, mat)
			# Поворот/масштаб узлов модели (FBX часто повёрнут из Z-up) — без сдвига.
			var b := Basis()
			var n: Node = mi
			while n != null and n != root:
				if n is Node3D:
					b = (n as Node3D).transform.basis * b
				n = n.get_parent()
			out.append({"mesh": mesh, "basis": b})
		root.free()
	_meshes[path] = out
	return out
