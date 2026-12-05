extends Node3D
## Колода — 3D-стопка карт рубашкой вверх слева снизу экрана. Висит на камере
## (как рука карт), парит и покачивается, как голова DM. В колоде до 16 карт:
## туда уходят награды, которым не хватило места в руке. Высота стопки — по
## числу карт, под ней счётчик «N / 16». Наведение — стопка приподнимается
## и подсвечивается, клик — сигнал clicked (GameSession открывает экран колоды).
## Новая карта в колоде — стопка подпрыгивает.

signal clicked

const Sfx = preload("res://scripts/game/sfx.gd")
const BACK_PATH := "res://data/cards/card_tex/card_back.png"

## Камера, к которой прикреплена колода (назначает GameSession).
var camera: Camera3D

@export var distance := 0.42
## Где на экране (доли половины кадра от центра; -1,-1 — левый нижний угол).
@export var screen_pos := Vector2(-0.82, -0.3)
@export var card_width := 0.075
@export var card_thickness := 0.0016
@export var max_cards := 16
## Покачивание (как у головы DM).
@export var bob := 0.004
@export var sway := 0.003
@export var tilt_degrees := 4.0

var _pivot: Node3D       ## покачивается
var _stack: Node3D       ## карты стопки
var _label: Label3D
var _light: OmniLight3D
var _back_mat: StandardMaterial3D
var _edge_mat: StandardMaterial3D
var _count := -1
var _pending := 0   ## число карт, пришедшее до _ready
var _hover := false
var _hover_k := 0.0
var _jump := 0.0
var _t := 0.0
var _enabled := true


func _ready() -> void:
	_pivot = Node3D.new()
	add_child(_pivot)
	_stack = Node3D.new()
	_pivot.add_child(_stack)
	# Стопка лежит, наклонена к камере — видна рубашка верхней карты.
	_stack.rotation_degrees = Vector3(62.0, 18.0, -8.0)
	_back_mat = StandardMaterial3D.new()
	_back_mat.albedo_texture = _load_back()
	# Без освещения: цвета рубашки как на картинке (блики и окружение её выбеливали).
	_back_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_edge_mat = StandardMaterial3D.new()
	_edge_mat.albedo_color = Color(0.86, 0.8, 0.66)
	_edge_mat.roughness = 0.9
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.alpha_cut = Label3D.ALPHA_CUT_DISCARD   # обычная прозрачность пропадает в постобработке
	_label.font_size = 40
	_label.pixel_size = 0.00028
	_label.outline_size = 10
	_label.modulate = Color(1.0, 0.8, 0.35)
	_pivot.add_child(_label)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.8, 0.45)
	_light.light_energy = 0.0
	_light.omni_range = card_width * 2.5
	_pivot.add_child(_light)
	_light.position = Vector3(0, card_width * 0.6, card_width * 0.8)
	var n := _pending
	_count = -1
	set_count(n)


## Перестроить стопку под число карт в колоде.
func set_count(n: int) -> void:
	n = clampi(n, 0, max_cards)
	if _stack == null:
		_pending = n
		return
	if n == _count:
		return
	if n > _count and _count >= 0:
		_jump = 1.0
	_count = n
	for c in _stack.get_children():
		c.queue_free()
	var h := card_width * 1.5
	var shown := maxi(1, n)
	for i in shown:
		var card := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(card_width, card_thickness, h)
		card.mesh = box
		card.material_override = _edge_mat
		# Чуть неровная стопка — карты лежат не идеально.
		card.position = Vector3(sin(i * 1.7) * 0.0009, i * card_thickness, cos(i * 2.3) * 0.0009)
		card.rotation.y = sin(i * 3.1) * 0.03
		_stack.add_child(card)
		if i == shown - 1:
			var top := MeshInstance3D.new()
			var q := QuadMesh.new()
			q.size = Vector2(card_width * 0.98, h * 0.98)
			top.mesh = q
			top.material_override = _back_mat
			top.rotation_degrees = Vector3(-90, 0, 0)
			top.position = Vector3(0, card_thickness * 0.51, 0)
			card.add_child(top)
	# Пустая колода — одна бледная карта-«место».
	_edge_mat.albedo_color = Color(0.86, 0.8, 0.66) if n > 0 else Color(0.35, 0.33, 0.3)
	_label.text = "DECK  %d / %d" % [n, max_cards]


func set_enabled(v: bool) -> void:
	_enabled = v


func _process(delta: float) -> void:
	if camera == null:
		return
	_t += delta
	# Место на экране: доля половины кадра на расстоянии distance.
	var half_h := distance * tan(deg_to_rad(camera.fov) / 2.0)
	var vp := get_viewport().get_visible_rect().size
	var half_w := half_h * vp.x / maxf(1.0, vp.y)
	position = Vector3(screen_pos.x * half_w, screen_pos.y * half_h, -distance)
	# Покачивание, как у головы DM, + подъём при наведении и прыжок при новой карте.
	_hover_k = move_toward(_hover_k, 1.0 if (_hover and _enabled) else 0.0, delta * 6.0)
	_jump = move_toward(_jump, 0.0, delta * 2.5)
	var s := _t * 0.35 * TAU
	_pivot.position = Vector3(
		sin(s) * sway + sin(s * 2.3) * sway * 0.25,
		sin(s * 1.7) * bob + _hover_k * 0.008 + sin(_jump * PI) * 0.012,
		0.0)
	_pivot.rotation.z = deg_to_rad(tilt_degrees) * sin(s * 0.9 + 0.7)
	_pivot.rotation.y = deg_to_rad(tilt_degrees) * 0.8 * sin(s * 0.55)
	_pivot.scale = Vector3.ONE * (1.0 + 0.08 * _hover_k + 0.1 * sin(_jump * PI))
	# Яркость рубашки: приглушённая, чуть ярче при наведении и при новой карте.
	var k := (0.78 if _count > 0 else 0.3) + 0.15 * _hover_k + 0.2 * _jump
	_back_mat.albedo_color = Color(k, k, k)
	_light.light_energy = 0.4 * _hover_k + 0.6 * _jump
	_label.position = Vector3(0, -card_width * 0.95, 0.0)


func _input(event: InputEvent) -> void:
	if camera == null or not visible:
		return
	if event is InputEventMouseMotion:
		var h := _under((event as InputEventMouseMotion).position)
		if h != _hover:
			_hover = h
			if h and _enabled:
				Sfx.play("ui_hover")
				Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND)
			elif not h:
				Input.set_default_cursor_shape(Input.CURSOR_ARROW)
		if h:
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if _under((event as InputEventMouseButton).position):
			get_viewport().set_input_as_handled()
			if _enabled:
				Sfx.play("card_select")
				clicked.emit()


## Курсор над стопкой: расстояние до её центра на экране.
func _under(p: Vector2) -> bool:
	var c := camera.unproject_position(_pivot.global_position)
	var edge := camera.unproject_position(_pivot.global_position + camera.global_basis.x * card_width * 0.9)
	return p.distance_to(c) < maxf(30.0, c.distance_to(edge))


func _load_back() -> Texture2D:
	if ResourceLoader.exists(BACK_PATH):
		var t := load(BACK_PATH) as Texture2D
		if t:
			return t
	# Картинка ещё не импортирована редактором — читаем PNG напрямую.
	var img := Image.load_from_file(ProjectSettings.globalize_path(BACK_PATH))
	return ImageTexture.create_from_image(img) if img else null
