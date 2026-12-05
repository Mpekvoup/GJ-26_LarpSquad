extends Node3D
## Здоровье героя на столе и на экране.
##
## Сердце с иглами из модели стола (GAME JAM: Cube + Plane_003..005) снимается
## со стола и подвешивается на цепи справа. Оно бьётся (двойной удар «тук-тук»)
## и светится; чем меньше HP, тем чаще бьётся и ярче светится.
## Удар по герою: экран вздрагивает, вспыхивает красная виньетка, сердце качается.
## Когда HP мало, виньетка остаётся по краям и пульсирует в такт сердцу.

@export var table: Node3D
@export var session: Node
## Точка, где цепь крепится наверху (за кадром), и высота центра сердца.
@export var hang_point := Vector3(0.8, 2.6, 0.3)
@export var heart_y := 1.45
@export var heart_scale := 0.8
## Пульс при полном и почти нулевом здоровье, ударов в минуту.
@export var bpm_full := 55.0
@export var bpm_low := 170.0
## Ниже этой доли HP на экране держится виньетка.
@export_range(0.0, 1.0) var low_hp_ratio := 0.4
@export var glow_color := Color(1.0, 0.2, 0.15)
@export var shake_strength := 0.035

const HEART_MESHES := ["Cube", "Plane_003", "Plane_004", "Plane_005"]
const Sfx = preload("res://scripts/game/sfx.gd")
## Как часто тихо повторяется тревога, пока HP мало, с.
const ALARM_EVERY := 7.0

var _pivot: Node3D      ## точка подвеса: всё качается вокруг неё
var _heart: Node3D      ## сердце с иглами
var _glow_mat: StandardMaterial3D
var _light: OmniLight3D
var _vignette: ShaderMaterial
var _camera: Camera3D
var _phase := 0.0
var _beat := 0.0
var _hit := 0.0
var _swing := 0.0
var _swing_vel := 0.0
var _time := 0.0
var _last_hp := -1
var _was_low := false
var _alarm_t := 0.0


func _ready() -> void:
	_build_vignette()
	_build.call_deferred()
	if session and session.has_signal("damaged"):
		session.damaged.connect(_on_damaged)


## Удар по герою: вспышка, тряска, сердце дёргается.
func _on_damaged(_amount: int) -> void:
	_hit = 1.0
	_swing_vel += (0.9 if randf() < 0.5 else -0.9)


func _process(delta: float) -> void:
	_time += delta
	var ratio := 1.0
	if session:
		ratio = clampf(float(session.hp) / maxf(1.0, float(session.max_hp)), 0.0, 1.0)
	var dead: bool = session != null and session.is_dead()

	# Пульс: чем меньше HP, тем чаще (и чуть сильнее).
	var bpm := lerpf(bpm_low, bpm_full, ratio)
	if not dead:
		_phase = fmod(_phase + delta * bpm / 60.0, 1.0)
	_beat = 0.0 if dead else _heartbeat(_phase)
	_hit = move_toward(_hit, 0.0, delta * 2.2)
	var danger := 1.0 - ratio

	# Сердце: свет и размер в такт, качание на цепи (пружина + лёгкий ветерок).
	if _heart:
		var glow := (0.5 + 2.2 * _beat) * (1.0 + 1.2 * danger) + 3.0 * _hit
		if dead:
			glow = 0.05
		_glow_mat.emission_energy_multiplier = glow
		_light.light_energy = (0.15 + 0.9 * _beat) * (1.0 + danger) + 1.5 * _hit
		if dead:
			_light.light_energy = 0.0
		_heart.scale = Vector3.ONE * heart_scale * (1.0 + (0.07 + 0.05 * danger) * _beat)
		_swing_vel += (-_swing * 14.0 - _swing_vel * 2.2) * delta
		_swing += _swing_vel * delta
		_pivot.rotation.z = _swing + sin(_time * 1.1) * 0.015
		_pivot.rotation.x = sin(_time * 0.8) * 0.01

	# Экран: виньетка от удара и при малом HP, тряска камеры.
	var low := clampf((low_hp_ratio - ratio) / maxf(0.01, low_hp_ratio), 0.0, 1.0) if not dead else 1.0
	# Тревога: громко — когда HP упало ниже порога, потом тихо раз в несколько секунд.
	var is_low := ratio < low_hp_ratio and not dead
	if is_low and not _was_low:
		Sfx.play("low_health")
		_alarm_t = ALARM_EVERY
	elif is_low:
		_alarm_t -= delta
		if _alarm_t <= 0.0:
			_alarm_t = ALARM_EVERY
			Sfx.play("low_health_loop")
	_was_low = is_low
	_vignette.set_shader_parameter("hit", _hit)
	_vignette.set_shader_parameter("low", low)
	_vignette.set_shader_parameter("beat", _beat)
	if _camera:
		var s := shake_strength * _hit * _hit
		_camera.h_offset = randf_range(-s, s)
		_camera.v_offset = randf_range(-s, s)


## Двойной удар сердца: сильный «тук» и слабее «тук» сразу за ним.
func _heartbeat(p: float) -> float:
	var a := exp(-pow((p - 0.06) / 0.05, 2.0))
	var b := 0.65 * exp(-pow((p - 0.26) / 0.06, 2.0))
	return maxf(a, b)


# ---------------------------------------------------------------- сборка

func _build() -> void:
	if session and session.get("board") and session.board.camera:
		_camera = session.board.camera
	if table == null:
		return
	var parts: Array[MeshInstance3D] = []
	for n in HEART_MESHES:
		var m := table.get_node_or_null(n) as MeshInstance3D
		if m:
			parts.append(m)
	if parts.is_empty():
		push_warning("HeartGauge: сердце (Cube) в модели стола не найдено")
		return

	# Центр сердца — по самому сердцу (Cube), иглы держатся на своих местах относительно него.
	var c: Vector3 = (parts[0].global_transform * parts[0].get_aabb()).get_center()
	var half := (parts[0].global_transform * parts[0].get_aabb()).size.y * 0.5 * heart_scale

	_pivot = Node3D.new()
	_pivot.name = "HeartPivot"
	add_child(_pivot)
	_pivot.global_position = hang_point
	_heart = Node3D.new()
	_heart.name = "Heart"
	_pivot.add_child(_heart)
	_heart.global_position = Vector3(hang_point.x, heart_y, hang_point.z)
	_heart.rotation.y = -0.5   # повернуть лицом к игроку
	for m in parts:
		var g: Transform3D = m.global_transform
		m.reparent(_heart, false)
		m.transform = Transform3D(g.basis, g.origin - c)
	_heart.scale = Vector3.ONE * heart_scale

	# Свечение: только само сердце; цвет свечения умножается на текстуру.
	var src: Material = parts[0].get_active_material(0)
	_glow_mat = (src.duplicate() if src is StandardMaterial3D else StandardMaterial3D.new())
	_glow_mat.emission_enabled = true
	_glow_mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	_glow_mat.emission_texture = _glow_mat.albedo_texture
	_glow_mat.emission = glow_color
	parts[0].material_override = _glow_mat

	_light = OmniLight3D.new()
	_light.light_color = glow_color
	_light.omni_range = 0.9
	_light.shadow_enabled = false
	_heart.add_child(_light)

	_build_chain(Vector3(hang_point.x, heart_y + half * 0.8, hang_point.z), hang_point)


## Цепь из звеньев-торов от верха сердца до точки подвеса; звенья чередуются на 90°.
func _build_chain(from: Vector3, to: Vector3) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.6, 0.56, 0.5)
	mat.metallic = 0.4
	mat.roughness = 0.45
	var link := TorusMesh.new()
	link.inner_radius = 0.011
	link.outer_radius = 0.02
	link.rings = 12
	link.ring_segments = 6
	var step := 0.032
	var count := int(from.distance_to(to) / step)
	for i in count + 1:
		var mi := MeshInstance3D.new()
		mi.mesh = link
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_pivot.add_child(mi)
		mi.global_position = from + Vector3.UP * step * i
		# Тор лежит в плоскости XZ — ставим его на ребро; каждое второе звено повёрнуто.
		mi.rotation = Vector3(PI / 2.0, (PI / 2.0) * (i % 2), 0.0)
		mi.scale = Vector3(1.0, 1.0, 1.6)   # вытянутое звено


# ---------------------------------------------------------------- экран

func _build_vignette() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 40
	add_child(layer)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette = ShaderMaterial.new()
	_vignette.shader = preload("res://shaders/hit_vignette.gdshader")
	rect.material = _vignette
	layer.add_child(rect)
