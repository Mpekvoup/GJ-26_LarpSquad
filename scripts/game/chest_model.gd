extends RefCounted
## Сундук-сокровищница на гексе (assets/models/chest/chest.glb).
##
## make(height) — фигурка сундука высотой height, стоит дном в нуле, слегка
## светится золотом и «дышит», чтобы его было видно на тёмном столе.
## open(chest) — сундук подпрыгивает, трясётся, вспыхивает, из него летят
## золотые искры, потом он уходит в стол и удаляется.

const PATH := "res://assets/models/chest/chest.glb"
const GOLD := Color(1.0, 0.78, 0.3)

static var _scene: PackedScene


static func make(height: float) -> Node3D:
	var root := Node3D.new()
	root.name = "Chest"
	var model := _instantiate()
	if model == null:
		return root
	var holder := Node3D.new()
	holder.name = "Model"
	root.add_child(holder)
	holder.add_child(model)

	# Подгоняем по габаритам меша: высота = height, дно на нуле, центр по XZ в нуле.
	var box := _aabb(model, Transform3D.IDENTITY)
	var k := height / maxf(0.0001, box.size.y)
	var c := box.get_center()
	holder.scale = Vector3.ONE * k
	holder.position = Vector3(-c.x, -box.position.y, -c.z) * k

	# Лёгкое золотое свечение по своей же текстуре — на тёмном столе сундук виден.
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		for s in mi.mesh.get_surface_count():
			var src := mi.get_active_material(s)
			if src is StandardMaterial3D:
				var mat: StandardMaterial3D = src.duplicate()
				mat.emission_enabled = true
				mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				mat.emission_texture = mat.albedo_texture
				mat.emission = GOLD
				mat.emission_energy_multiplier = 0.12
				mi.set_surface_override_material(s, mat)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	var light := OmniLight3D.new()
	light.name = "Glow"
	light.light_color = GOLD
	light.omni_range = height * 2.6
	light.light_energy = 0.2
	light.shadow_enabled = false
	light.position = Vector3.UP * height * 1.8
	root.add_child(light)

	root.set_meta("height", height)
	_breathe.call_deferred(root)
	return root


## Медленное «дыхание» света, пока сундук не открыт.
static func _breathe(root: Node3D) -> void:
	if not is_instance_valid(root) or not root.is_inside_tree():
		return
	var light := root.get_node_or_null("Glow") as OmniLight3D
	if light == null:
		return
	var tw := root.create_tween().set_loops()
	tw.tween_property(light, "light_energy", 0.4, 1.1).set_trans(Tween.TRANS_SINE)
	tw.tween_property(light, "light_energy", 0.12, 1.1).set_trans(Tween.TRANS_SINE)
	root.set_meta("breathe", tw)


## Открыть сундук: он вылетает из-под героя над его головой (lift — на сколько
## выше стола), крутится, вспыхивает, сыплет искрами и лопается в воздухе.
static func open(root: Node3D, lift: float) -> void:
	if not is_instance_valid(root) or not root.is_inside_tree():
		return
	if root.has_meta("breathe"):
		var b: Tween = root.get_meta("breathe")
		if b and b.is_valid():
			b.kill()
	root.visible = true
	var h: float = root.get_meta("height", 0.08)
	var light := root.get_node_or_null("Glow") as OmniLight3D
	var base := root.position
	var s0 := root.scale
	var top := base + Vector3.UP * lift

	var tw := root.create_tween()
	# Вылет вверх с разворотом.
	tw.set_parallel(true)
	tw.tween_property(root, "position", top, 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(root, "scale", s0 * 1.35, 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(root, "rotation:y", root.rotation.y + TAU, 0.6).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.set_parallel(false)
	# Тряска в воздухе: «сейчас откроется».
	for i in 4:
		tw.tween_property(root, "rotation:z", 0.16 if i % 2 == 0 else -0.16, 0.05)
	tw.tween_property(root, "rotation:z", 0.0, 0.05)
	# Вспышка и искры.
	tw.tween_callback(func(): _burst(root, h))
	tw.set_parallel(true)
	tw.tween_property(root, "scale", s0 * 1.6, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if light:
		tw.tween_property(light, "light_energy", 4.0, 0.12)
		tw.tween_property(light, "omni_range", h * 7.0, 0.12)
	tw.set_parallel(false)
	tw.tween_interval(0.12)
	# Лопается: сжимается в точку и гаснет.
	tw.set_parallel(true)
	tw.tween_property(root, "scale", Vector3.ONE * 0.001, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	if light:
		tw.tween_property(light, "light_energy", 0.0, 0.5)
	tw.set_parallel(false)
	tw.tween_interval(0.3)
	tw.tween_callback(root.queue_free)


## Золотые искры из сундука.
static func _burst(root: Node3D, h: float) -> void:
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.explosiveness = 0.9
	p.amount = 40
	p.lifetime = 0.9
	p.direction = Vector3.UP
	p.spread = 35.0
	p.initial_velocity_min = h * 7.0
	p.initial_velocity_max = h * 12.0
	p.gravity = Vector3.DOWN * h * 22.0
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.2
	var mesh := SphereMesh.new()
	mesh.radius = h * 0.06
	mesh.height = h * 0.12
	mesh.radial_segments = 6
	mesh.rings = 3
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.85, 0.35)
	mesh.material = mat
	p.mesh = mesh
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 0.95, 0.6))
	grad.set_color(1, Color(1.0, 0.5, 0.1))
	p.color_ramp = grad
	root.get_parent().add_child(p)
	p.global_position = root.global_position + Vector3.UP * h * 0.7
	p.emitting = true
	p.finished.connect(p.queue_free)


# ---------------------------------------------------------------- загрузка

static func _instantiate() -> Node3D:
	if _scene == null and ResourceLoader.exists(PATH):
		_scene = load(PATH) as PackedScene
	if _scene:
		return _scene.instantiate() as Node3D
	# Модель ещё не импортирована редактором — грузим .glb напрямую.
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(ProjectSettings.globalize_path(PATH), state) != OK:
		push_warning("Chest: не удалось загрузить " + PATH)
		return null
	return doc.generate_scene(state) as Node3D


## Габариты всех мешей узла в системе координат xf (узел ещё не в дереве).
static func _aabb(node: Node, xf: Transform3D) -> AABB:
	var out := AABB()
	var first := true
	var t := xf
	if node is Node3D:
		t = xf * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh:
		var b: AABB = t * (node as MeshInstance3D).mesh.get_aabb()
		out = b
		first = false
	for ch in node.get_children():
		var cb := _aabb(ch, t)
		if cb.size == Vector3.ZERO:
			continue
		out = cb if first else out.merge(cb)
		first = false
	return out
