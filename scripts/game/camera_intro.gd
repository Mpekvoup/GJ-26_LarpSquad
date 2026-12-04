extends Node
## Вступительный пролёт камеры: сцена появляется из чёрного, камера стартует
## выше и дальше от стола и плавно опускается на место игрока.
## Конечная точка — та позиция камеры, что стоит в сцене (её и двигаем в редакторе).
## Пока идёт пролёт, управление камерой (table_camera.gd) отключено.

## Пролёт закончился — игроку можно управлять (на него подписано гексовое поле).
signal finished

@export var camera: Camera3D
## Включить/выключить пролёт (например, чтобы быстро тестировать сцену).
@export var enabled := true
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


func _ready() -> void:
	if not enabled or camera == null:
		return
	_end = camera.global_transform
	_start = Transform3D(Basis(), start_position).looking_at(start_look_at, Vector3.UP)
	camera.global_transform = _start
	_set_camera_control(false)

	var layer := CanvasLayer.new()
	layer.layer = 100
	var fade := ColorRect.new()
	fade.color = Color.BLACK
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(fade)
	add_child(layer)

	var tween := create_tween().set_parallel(true)
	tween.tween_property(fade, "color:a", 0.0, fade_in_time) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.tween_method(_apply, 0.0, 1.0, duration) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	await tween.finished

	layer.queue_free()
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
