extends Camera3D
## Камера игрока за столом.
##   Tab — вид сверху и обратно (то же — кнопкой в правом нижнем углу экрана).
## Исходная позиция («место игрока») — та, что стоит в сцене. Её же использует
## вступительный пролёт (camera_intro.gd): пока он идёт, управление выключено.

## Центр поля — над ним встаёт камера в виде сверху.
@export var focus := Vector3(-0.06, 1.07, 0.0)
## Высота камеры над центром поля в виде сверху.
## Выше ~1.6 м камера влетает в абажур лампы над столом.
@export var top_height := 1.45
## Сдвиг камеры «к игроку» в виде сверху, м — чтобы поле стояло над рукой карт.
@export var top_shift := 0.22
## Угол обзора в виде сверху (шире, чтобы всё поле влезло).
@export var top_fov := 84.0
## Скорость плавного перехода (больше — быстрее).
@export var smoothing := 8.0

var _seat: Transform3D
var _top := 0.0            ## 0 — место игрока, 1 — вид сверху.
var _top_target := 0.0
var _top_button: Button
var _seat_fov := 70.0


func _ready() -> void:
	_seat = global_transform
	_seat_fov = fov
	_build_buttons()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if event.physical_keycode == KEY_TAB:
		toggle_top_view()
		get_viewport().set_input_as_handled()


func toggle_top_view() -> void:
	if not is_processing():
		return
	_top_target = 0.0 if _top_target > 0.5 else 1.0
	_top_button.text = "Seat view  [Tab]" if _top_target > 0.5 else "Top view  [Tab]"


func _process(delta: float) -> void:
	var k := 1.0 - exp(-smoothing * delta)
	_top = lerpf(_top, _top_target, k)
	global_transform = _view(_top)
	fov = lerpf(_seat_fov, top_fov, smoothstep(0.0, 1.0, _top))
	_top_button.get_parent().visible = true


## Поза камеры для доли вида сверху (0 — место игрока, 1 — сверху).
func _view(top: float) -> Transform3D:
	var seat := _seat
	if top <= 0.001:
		return seat
	# Вид сверху: верх экрана смотрит туда же, куда смотрел игрок со своего места.
	var forward := -seat.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var spot := focus - forward * top_shift
	var above := Transform3D(Basis(), spot + Vector3.UP * top_height) \
		.looking_at(spot, forward)
	# Позиция — по дуге (сначала вверх), поворот — плавно.
	var t := smoothstep(0.0, 1.0, top)
	var pos := seat.origin.lerp(above.origin, t) + Vector3.UP * sin(PI * t) * 0.15
	var rot_basis := Basis(seat.basis.get_rotation_quaternion() \
		.slerp(above.basis.get_rotation_quaternion(), t))
	return Transform3D(rot_basis, pos)


func _build_buttons() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 12
	add_child(layer)
	var box := HBoxContainer.new()
	box.anchor_left = 1.0
	box.anchor_right = 1.0
	box.anchor_top = 1.0
	box.anchor_bottom = 1.0
	box.offset_left = -200
	box.offset_right = -14
	box.offset_top = -46
	box.offset_bottom = -12
	box.alignment = BoxContainer.ALIGNMENT_END
	box.add_theme_constant_override("separation", 6)
	box.visible = false  # покажется, когда закончится пролёт камеры
	layer.add_child(box)
	_top_button = _button("Top view  [Tab]", toggle_top_view)
	box.add_child(_top_button)


func _button(text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE  # иначе пробел/Enter нажимают кнопку повторно
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_size_override("font_size", 14)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.02, 0.015, 0.75)
	sb.border_color = Color(1.0, 0.55, 0.2, 0.7)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	b.add_theme_stylebox_override("normal", sb)
	var hov := sb.duplicate()
	hov.bg_color = Color(0.25, 0.1, 0.04, 0.9)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	b.pressed.connect(action)
	return b
