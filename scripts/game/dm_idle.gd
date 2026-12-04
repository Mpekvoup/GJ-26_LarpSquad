extends Node3D
## Dungeon Master за ширмой: глаза светятся жёлто-красным и пульсируют,
## а сам DM постоянно чуть покачивается (idle) — туда-сюда, вверх-вниз, наклоны.
## Висит на узле DealerMask (внутри — Mask и Eyes).

## Узел с моделью глаз (её материалы получают свечение).
@export var eyes: Node3D
@export var glow_color := Color(1.0, 0.42, 0.08)
## Яркость свечения: от и до (пульсация). Выше ~1.5 включается ореол (glow) окружения.
@export var glow_min := 0.8
@export var glow_max := 1.6
@export var pulse_speed := 1.4
## Насколько далеко DM качается, м и градусы.
@export var sway_distance := 0.018
@export var bob_distance := 0.008
@export var tilt_degrees := 3.0
@export var sway_speed := 0.25

var _mats: Array[StandardMaterial3D] = []
var _light: OmniLight3D
var _base: Vector3
var _t := 0.0


func _ready() -> void:
	_base = position
	_t = randf() * 10.0
	if eyes == null:
		return
	for m in eyes.find_children("*", "MeshInstance3D", true, false):
		var src: Material = m.get_active_material(0)
		var mat: StandardMaterial3D = (src.duplicate() if src is StandardMaterial3D else StandardMaterial3D.new())
		mat.emission_enabled = true
		mat.emission = glow_color
		# Светятся те же места, что окрашены в текстуре (оранжевые части глаз).
		if mat.albedo_texture:
			mat.emission_texture = mat.albedo_texture
		mat.emission_energy_multiplier = glow_min
		m.material_override = mat
		_mats.append(mat)
	# Тёплый отсвет от глаз на ширму и маску.
	_light = OmniLight3D.new()
	_light.light_color = glow_color
	_light.light_energy = 0.05
	_light.omni_range = 0.45
	_light.shadow_enabled = false
	eyes.add_child(_light)
	var box := AABB()
	var first := true
	for m in eyes.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = m.global_transform * m.get_aabb()
		box = b if first else box.merge(b)
		first = false
	_light.global_position = box.get_center() + Vector3(0, 0, 0.12)


func _process(delta: float) -> void:
	_t += delta
	# Покачивание: две синусоиды разной частоты — движение не выглядит механическим.
	var s := _t * sway_speed * TAU
	position = _base + Vector3(
		sin(s) * sway_distance + sin(s * 2.3) * sway_distance * 0.25,
		sin(s * 1.7) * bob_distance,
		0.0)
	rotation.z = deg_to_rad(tilt_degrees) * sin(s * 0.9 + 0.7)
	rotation.y = deg_to_rad(tilt_degrees) * 0.6 * sin(s * 0.55)
	# Пульсация свечения глаз.
	var k := 0.5 + 0.5 * sin(_t * pulse_speed * TAU)
	var energy := lerpf(glow_min, glow_max, k * k)
	for mat in _mats:
		mat.emission_energy_multiplier = energy
	if _light:
		_light.light_energy = 0.03 + 0.04 * k
