extends Node3D
## Бросок настоящих 3D-кубиков (dices/dice_8.tscn, dices/dice_4.tscn) в центр арены.
##
## Кубики в своих сценах сделаны крупными (около 2 м) и бросаются по пробелу.
## Здесь они уменьшаются до размера стола (масштабируются дети тела, а не само тело —
## физика масштаб тела не любит), бросок по пробелу отключается, а бросает их код:
## со стороны игрока к центру арены. Под ареной на время броска появляется
## невидимый пол и стенки, чтобы кубики не улетели со стола.
## Выпавшее число читается рейкастами кубика (их side_value), когда кубик лёг.
##
## roll(dice, title) ждёт клика (если не auto), бросает и возвращает числа.
## Подписи над кубиками — Label3D.

const Sfx = preload("res://scripts/game/sfx.gd")
const SCENES := {
	4: preload("res://dices/dice_4.tscn"),
	8: preload("res://dices/dice_8.tscn"),
}

## Без ожидания клика (для тестов).
@export var auto := false
## Высота кубика — доля радиуса арены.
@export var dice_size := 0.2
## Сколько держать выпавшие кубики на столе после броска, с.
@export var show_time := 1.2
## Если кубик не лёг за это время — читаем как есть (или перебрасываем).
@export var settle_timeout := 4.0

## Центр арены (верх плиток), направление от игрока к врагам и радиус арены.
var center := Vector3.ZERO
var forward := Vector3.FORWARD
var radius := 0.4

var _ui: CanvasLayer
var _title: Label
var _hint: Label
var _waiting_click := false


func _ready() -> void:
	_ui = CanvasLayer.new()
	_ui.layer = 60
	_ui.visible = false
	add_child(_ui)
	_title = _make_label(40, Color(1.0, 0.85, 0.45), 0.2)
	_hint = _make_label(26, Color(1, 1, 1, 0.9), 0.3)


## dice — массив { sides, label, color }; возвращает массив выпавших чисел.
func roll(dice: Array, title: String) -> Array:
	_ui.visible = true
	_title.text = title
	_hint.text = "CLICK TO ROLL"
	if not auto:
		_waiting_click = true
		var t := 0.0
		while _waiting_click:
			t += get_process_delta_time()
			_hint.modulate.a = 0.5 + 0.4 * sin(t * 5.0)
			await get_tree().process_frame
	_hint.text = ""

	var tray := _make_tray()
	var right := forward.cross(Vector3.UP).normalized()
	var bodies: Array[RigidBody3D] = []
	for i in dice.size():
		var body := _make_die(int(dice[i].get("sides", 8)))
		tray.add_child(body)
		# Летят из-за спины героя над его головой и падают в центр арены.
		var side := (i - (dice.size() - 1) / 2.0) * radius * 0.5
		body.global_position = center - forward * radius * 0.45 + right * side + Vector3.UP * _dice_height() * 2.0
		_throw(body)
		bodies.append(body)
		# Стук о стол: первые несколько касаний (дальше кубик уже катится).
		body.contact_monitor = true
		body.max_contacts_reported = 2
		var hits := [0]
		body.body_entered.connect(func(_b):
			hits[0] += 1
			if hits[0] <= 3:
				Sfx.play("dice_land", -3.0 * (hits[0] - 1)))
	Sfx.play("dice_throw")

	# Ждём, пока все лягут, и читаем грани.
	var results: Array = []
	for b in bodies:
		results.append(await _read(b))

	# Подписи над кубиками.
	var labels: Array[Label3D] = []
	for i in bodies.size():
		var l := Label3D.new()
		var cap: String = dice[i].get("label", "")
		l.text = ("%s\n%d" % [cap, results[i]]) if cap != "" else str(results[i])
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.alpha_cut = Label3D.ALPHA_CUT_DISCARD
		l.font_size = 56
		l.pixel_size = 0.0012
		l.outline_size = 14
		l.modulate = dice[i].get("color", Color.WHITE)
		tray.add_child(l)
		l.global_position = bodies[i].global_position + Vector3.UP * _dice_height() * 1.1
		labels.append(l)
	await get_tree().create_timer(show_time).timeout
	tray.queue_free()
	_ui.visible = false
	return results


# ---------------------------------------------------------------- кубики

func _make_die(sides: int) -> RigidBody3D:
	var scene: PackedScene = SCENES.get(sides, SCENES[8])
	var body: RigidBody3D = scene.instantiate()
	body.set_process_input(false)   # в своей сцене кубик бросается по пробелу — здесь нет
	body.freeze = false
	body.continuous_cd = true
	body.gravity_scale = 1.0
	# Размер: по мешу кубика.
	var mesh_h := 1.0
	for m in body.find_children("*", "MeshInstance3D", false, false):
		mesh_h = m.get_aabb().size.y * m.scale.y
	var k := _dice_height() / maxf(0.001, mesh_h)
	# На тёмном столе кубик почти чёрный — слегка подсвечиваем его же текстурой.
	for m in body.find_children("*", "MeshInstance3D", false, false):
		var src: Material = m.material_override
		if src is StandardMaterial3D:
			var mat: StandardMaterial3D = src.duplicate()
			mat.emission_enabled = true
			mat.emission_texture = mat.albedo_texture
			mat.emission = Color.BLACK   # свечение = только текстура (белый тут прибавлялся и выбеливал кубик)
			mat.emission_energy_multiplier = 1.0
			m.material_override = mat
	for c in body.get_children():
		if c is Node3D:
			c.transform = Transform3D(Basis().scaled(Vector3.ONE * k), Vector3.ZERO) * c.transform
	var pm := PhysicsMaterial.new()
	pm.bounce = 0.25
	pm.friction = 0.7
	body.physics_material_override = pm
	body.mass = 0.02
	return body


func _throw(body: RigidBody3D) -> void:
	body.global_basis = Basis.from_euler(Vector3(randf() * TAU, randf() * TAU, randf() * TAU))
	var right := forward.cross(Vector3.UP).normalized()
	body.linear_velocity = (forward * randf_range(0.9, 1.2) + right * randf_range(-0.15, 0.15) + Vector3.UP * 0.5) * radius
	body.angular_velocity = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).normalized() * randf_range(14.0, 22.0)


func _dice_height() -> float:
	return radius * dice_size


## Ждёт, пока кубик ляжет, и возвращает верхнюю грань. Встал на ребро — подбросить.
func _read(body: RigidBody3D) -> int:
	for attempt in 3:
		var t := 0.0
		var still := 0.0
		while t < settle_timeout:
			await get_tree().physics_frame
			t += get_physics_process_delta_time()
			var moving := body.linear_velocity.length() > 0.01 or body.angular_velocity.length() > 0.3
			still = 0.0 if moving and not body.sleeping else still + get_physics_process_delta_time()
			if still > 0.25:
				break
		for rc in body.find_children("*", "RayCast3D", true, false):
			rc.force_raycast_update()
			if rc.is_colliding():
				return int(rc.get("side_value"))
		# Ни одна грань не легла на стол — подбросить ещё раз.
		body.linear_velocity = Vector3.UP * 0.4
		body.angular_velocity = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * 15.0
	var n: int = body.find_children("*", "RayCast3D", true, false).size()
	return randi_range(1, maxi(1, n))


## Невидимый пол на верхней грани арены и четыре стенки вокруг неё.
func _make_tray() -> Node3D:
	var tray := Node3D.new()
	add_child(tray)
	var pm := PhysicsMaterial.new()
	pm.bounce = 0.2
	pm.friction = 0.8
	var right := forward.cross(Vector3.UP).normalized()
	var basis := Basis(right, Vector3.UP, -forward)
	_add_box(tray, pm, Transform3D(basis, center - Vector3.UP * 0.05), Vector3(radius * 3.0, 0.1, radius * 3.0))
	var r := radius * 0.8
	var h := 0.3
	for d in [forward, -forward]:
		_add_box(tray, pm, Transform3D(basis, center + d * (r + 0.05) + Vector3.UP * h / 2.0), Vector3(r * 2.4, h, 0.1))
	for d in [right, -right]:
		_add_box(tray, pm, Transform3D(basis, center + d * (r + 0.05) + Vector3.UP * h / 2.0), Vector3(0.1, h, r * 2.4))
	return tray


func _add_box(parent: Node3D, pm: PhysicsMaterial, xf: Transform3D, size: Vector3) -> void:
	var sb := StaticBody3D.new()
	sb.physics_material_override = pm
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	sb.add_child(cs)
	parent.add_child(sb)
	sb.global_transform = xf


# ---------------------------------------------------------------- подписи

func _input(event: InputEvent) -> void:
	if not _waiting_click:
		return
	var click: bool = event is InputEventMouseButton and event.pressed \
		and event.button_index == MOUSE_BUTTON_LEFT
	var key: bool = event is InputEventKey and event.pressed and not event.echo \
		and event.keycode in [KEY_SPACE, KEY_ENTER, KEY_KP_ENTER]
	if click or key:
		get_viewport().set_input_as_handled()
		_waiting_click = false


func _make_label(font_size: int, color: Color, y: float) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.anchor_right = 1.0
	l.anchor_top = y
	l.anchor_bottom = y
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 10)
	_ui.add_child(l)
	return l
