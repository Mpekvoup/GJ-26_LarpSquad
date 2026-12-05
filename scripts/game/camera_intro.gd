extends Node
## Вступление игры.
##
## С заставкой (head_scene): полная темнота, в центре кадра — только светящаяся
## голова Dungeon Master'а. Камера медленно наезжает, DM говорит приветствие
## (welcome_lines; клик — дальше, Esc — пропустить). Потом герой моргает —
## и открывает глаза уже за столом (позиция камеры из сцены).
## Без заставки: старый пролёт — сцена из чёрного, камера опускается к столу.
## Пока идёт вступление, управление камерой (table_camera.gd) отключено.

const Blink = preload("res://scripts/ui/blink.gd")
const Sfx = preload("res://scripts/game/sfx.gd")

## Вступление закончилось — игроку можно управлять (на него подписано гексовое поле).
signal finished

@export var camera: Camera3D
## Включить/выключить вступление (например, чтобы быстро тестировать сцену).
@export var enabled := true

@export_group("DM head cutscene")
## Заставка с головой DM в темноте перед столом.
@export var head_scene := true
## Голова DM (пусто — узел DealerMask рядом в сцене).
@export var dm_head: Node3D
## Реплики DM (пусто — узел Dialogue рядом в сцене).
@export var dialogue: Node
@export_multiline var welcome_lines: PackedStringArray = [
	"Welcome, traveler...",
	"Few find their way into my dungeon. Fewer find their way out.",
	"Sit. Let us play.",
]
## Насколько близко камера к голове (в размерах головы) в начале и в конце наезда.
@export var head_distance_start := 2.0
@export var head_distance_end := 1.35
@export var head_fade_in := 1.8
## Свет на лицо (тёплый снизу) и контровой сзади — слабые: в темноте светятся в основном глаза.
@export var face_light := 0.18
@export var rim_light := 0.25
## Яркость свечения глаз во время заставки (от и до пульсации).
@export var eye_glow_min := 2.2
@export var eye_glow_max := 3.6

@export_group("Fly-in (without cutscene)")
## Откуда стартует камера.
@export var start_position := Vector3(0.0, 3.6, 6.0)
## Куда она смотрит в начале пролёта.
@export var start_look_at := Vector3(0.0, 1.1, -0.3)
## Длительность пролёта, сек.
@export var duration := 3.2
## За сколько секунд экран проявляется из чёрного.
@export var fade_in_time := 1.2

var _start: Transform3D
var _end: Transform3D
var _layer: CanvasLayer
var _fade: ColorRect


func _ready() -> void:
	if not enabled or camera == null:
		return
	_end = camera.global_transform
	_set_camera_control(false)
	_layer = CanvasLayer.new()
	_layer.layer = 100
	_fade = ColorRect.new()
	_fade.color = Color.BLACK
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_layer.add_child(_fade)
	add_child(_layer)
	if dm_head == null:
		dm_head = get_parent().get_node_or_null("DealerMask")
	if dialogue == null:
		dialogue = get_parent().get_node_or_null("Dialogue")
	if head_scene and dm_head:
		_head_cutscene.call_deferred()
	else:
		_fly_in()


# ---------------------------------------------------------------- заставка с головой DM

func _head_cutscene() -> void:
	# Ждём кадр-другой: интерфейс игры (карты, статы, квесты) создаётся в _ready других узлов.
	await get_tree().process_frame
	await get_tree().process_frame
	var dark := _go_dark()
	var box := _head_box()
	var c := box.get_center()
	var size := maxf(box.size.y, box.size.x)
	# Голова смотрит на игрока (+Z): камера перед ней, чуть выше глаз.
	var far := Transform3D(Basis(), c + Vector3(0, size * 0.12, size * head_distance_start)).looking_at(c, Vector3.UP)
	var near := Transform3D(Basis(), c + Vector3(0, size * 0.04, size * head_distance_end)).looking_at(c, Vector3.UP)
	camera.global_transform = far
	var lights := _head_lights(c, size)
	# Глаза горят ярче, чем за столом.
	var glow_was := [dm_head.get("glow_min"), dm_head.get("glow_max")]
	if glow_was[0] != null:
		dm_head.set("glow_min", eye_glow_min)
		dm_head.set("glow_max", eye_glow_max)

	# Проявление из тьмы и медленный наезд на голову всё время, пока DM говорит.
	var push := create_tween()
	push.tween_method(func(t: float): camera.global_transform = far.interpolate_with(near, t), 0.0, 1.0, 14.0) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	var fade := create_tween()
	fade.tween_property(_fade, "color:a", 0.0, head_fade_in).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	await fade.finished
	await get_tree().create_timer(0.4).timeout
	if dialogue and dialogue.has_method("play") and not welcome_lines.is_empty():
		dialogue.call("play", welcome_lines)
		await dialogue.finished
	else:
		await get_tree().create_timer(2.0).timeout
	await get_tree().create_timer(0.3).timeout

	# Моргание: пока глаза закрыты — свет и стол возвращаются, камера уже за столом.
	var blink: CanvasLayer = Blink.new()
	add_child(blink)
	blink.close_time = 0.3
	blink.hold_time = 0.35
	blink.open_time = 0.9
	await blink.close_eyes()
	push.kill()
	for l in lights:
		l.queue_free()
	_restore(dark)
	if glow_was[0] != null:
		dm_head.set("glow_min", glow_was[0])
		dm_head.set("glow_max", glow_was[1])
	camera.global_transform = _end
	_layer.queue_free()
	await blink.open_eyes()
	blink.queue_free()
	_set_camera_control(true)
	finished.emit()


## Темнота: прячем всё в сцене, кроме головы DM и камеры, весь свет и интерфейс
## (реплики DM остаются). Возвращает, что спрятали, чтобы потом вернуть.
func _go_dark() -> Array:
	var hidden: Array = []
	for n in get_parent().get_children():
		if n == dm_head or n == camera:
			continue
		if n is Node3D and (n as Node3D).visible:
			(n as Node3D).visible = false
			hidden.append(n)
	for n in get_tree().root.find_children("*", "CanvasLayer", true, false):
		if n == _layer or n == dialogue or not (n as CanvasLayer).visible:
			continue
		(n as CanvasLayer).visible = false
		hidden.append(n)
	# Карты висят на камере — их тоже не видно, пока не раздадут.
	for n in camera.get_children():
		if n is Node3D and n.name != "PostProcess" and (n as Node3D).visible:
			(n as Node3D).visible = false
			hidden.append(n)
	return hidden


func _restore(hidden: Array) -> void:
	for n in hidden:
		if is_instance_valid(n):
			n.visible = true


func _head_box() -> AABB:
	var box := AABB(dm_head.global_position, Vector3.ONE * 0.2)
	var first := true
	for m in dm_head.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		var b: AABB = mi.global_transform * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box


## Свет только на голову: тёплый снизу-спереди (как от свечи) и холодный контровой сзади.
func _head_lights(c: Vector3, size: float) -> Array:
	var key := OmniLight3D.new()
	key.light_color = Color(1.0, 0.55, 0.25)
	key.light_energy = face_light
	key.omni_range = size * 2.2
	key.omni_attenuation = 1.6
	get_parent().add_child(key)
	key.global_position = c + Vector3(0.0, -size * 0.55, size * 0.9)
	var rim := OmniLight3D.new()
	rim.light_color = Color(0.45, 0.4, 0.9)
	rim.light_energy = rim_light
	rim.omni_range = size * 1.8
	get_parent().add_child(rim)
	rim.global_position = c + Vector3(size * 0.4, size * 0.6, -size * 0.7)
	return [key, rim]


# ---------------------------------------------------------------- старый пролёт

func _fly_in() -> void:
	_start = Transform3D(Basis(), start_position).looking_at(start_look_at, Vector3.UP)
	camera.global_transform = _start
	var tween := create_tween().set_parallel(true)
	tween.tween_property(_fade, "color:a", 0.0, fade_in_time) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.tween_method(_apply, 0.0, 1.0, duration) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	await tween.finished
	_layer.queue_free()
	camera.global_transform = _end
	_set_camera_control(true)
	finished.emit()


func _apply(t: float) -> void:
	camera.global_transform = _start.interpolate_with(_end, t)


func _set_camera_control(on: bool) -> void:
	camera.set_process(on)
	camera.set_process_unhandled_input(on)
	if on:
		# Свободная камера хранит свои углы — синхронизируем их с конечной позой.
		if "_yaw" in camera:
			camera.set("_yaw", camera.rotation.y)
		if "_pitch" in camera:
			camera.set("_pitch", camera.rotation.x)
