extends Control
## Главное меню: Start Game запускает основную сцену игры, Quit закрывает игру.
## По нажатию Start Game кнопки гаснут, камера фона наезжает на костёр,
## экран уходит в чёрное, и только потом загружается сцена игры
## (там камера сама прилетает к столу, см. scripts/game/camera_intro.gd).

## Сцена, в которую переходим по кнопке Start Game.
@export_file("*.tscn") var game_scene := "res://scenes/distortion.tscn"
## Длительность ухода в чёрное перед сменой сцены, сек.
@export var transition_time := 1.4
## Насколько камера фона подаётся вперёд во время перехода, м.
@export var camera_push := 2.0

## За сколько секунд музыка меню плавно появляется при запуске.
@export var music_fade_in := 1.5

@onready var _start_button: Button = $MarginContainer/VBoxContainer/StartGame
@onready var _quit_button: Button = $MarginContainer/VBoxContainer/QuitGame

var _transitioning := false
var _music: AudioStreamPlayer


func _ready() -> void:
	_start_button.pressed.connect(_on_start_pressed)
	_quit_button.pressed.connect(_on_quit_pressed)
	#_start_button.grab_focus()

	# Музыка лежит в сцене меню (узел MenuMusic) — плавно поднимаем громкость.
	var scene := get_tree().current_scene
	if scene:
		_music = scene.find_child("MenuMusic", true, false) as AudioStreamPlayer
	if _music:
		var target := _music.volume_db
		_music.volume_db = -40.0
		if not _music.playing:
			_music.play()
		create_tween().tween_property(_music, "volume_db", target, music_fade_in) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func _on_start_pressed() -> void:
	if _transitioning:
		return
	_transitioning = true
	_set_buttons_disabled(true)

	# Чёрная шторка поверх всего, в отдельном слое.
	var layer := CanvasLayer.new()
	layer.layer = 100
	var fade := ColorRect.new()
	fade.color = Color(0, 0, 0, 0)
	fade.mouse_filter = Control.MOUSE_FILTER_STOP
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(fade)
	get_tree().root.add_child(layer)

	var tween := create_tween().set_parallel(true)
	tween.tween_property($MarginContainer, "modulate:a", 0.0, transition_time * 0.4)
	tween.tween_property(fade, "color:a", 1.0, transition_time) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)

	if _music:
		# Музыка затихает вместе с уходом в чёрное.
		tween.tween_property(_music, "volume_db", -60.0, transition_time) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)

	var cam := _find_background_camera()
	if cam:
		# Покачивание камеры анимацией перебило бы наезд — останавливаем его.
		var sway := get_node_or_null("AnimationPlayer") as AnimationPlayer
		if sway:
			sway.pause()
		var forward := -cam.global_basis.z
		tween.tween_property(cam, "global_position", cam.global_position + forward * camera_push, transition_time) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)

	await tween.finished
	var tree := get_tree()
	var err := tree.change_scene_to_file(game_scene)
	if err != OK:
		push_error("Не удалось загрузить сцену игры: %s (код %d)" % [game_scene, err])
		layer.queue_free()
		_transitioning = false
		_set_buttons_disabled(false)
		$MarginContainer.modulate.a = 1.0
		return
	# Меню сейчас удалится вместе со старой сценой, поэтому шторку убирает таймер дерева:
	# к этому моменту в новой сцене уже стоит своя чёрная шторка.
	tree.create_timer(0.2).timeout.connect(layer.queue_free)


func _on_quit_pressed() -> void:
	get_tree().quit()


func _set_buttons_disabled(value: bool) -> void:
	for b in $MarginContainer/VBoxContainer.get_children():
		if b is Button:
			b.disabled = value


func _find_background_camera() -> Camera3D:
	var scene := get_tree().current_scene
	if scene == null:
		return null
	return scene.find_child("Camera3D", true, false) as Camera3D
