extends Node3D
## Рука карт — 3D-карты веером внизу экрана. Висят дочерним узлом камеры, поэтому
## всегда в кадре, а постобработка игры (post_process.gdshader) действует и на них:
## карты непрозрачные и попадают в screen_texture вместе со сценой.
## У каждой карты обводка (рамка чуть больше карты, за ней); при наведении она
## ярче, а карта приподнимается. Клик — сигнал card_clicked(index).
## Карты выезжают в руку снизу экрана: все сразу по deal() (после пролёта камеры),
## а потом — только новые (награды), по одной.
## Логики игры здесь нет: что делать с картой, решает GameSession.

signal card_clicked(index: int)

## Камера, к которой прикреплены карты (назначает GameSession).
var camera: Camera3D

## Ширина карты, м (высота — в 1.5 раза больше, как у арта 256×384).
@export var card_width := 0.09
## Расстояние от камеры до карт, м.
@export var distance := 0.3
## Шаг между картами (меньше ширины — карты чуть перекрываются).
@export var spacing := 0.082
## Сколько высоты карты прячется за нижним краем экрана (0..1).
@export var sink := 0.2
## Наклон верха карт от камеры, градусы, и разворот веера на карту.
@export var tilt_degrees := 18.0
@export var fan_degrees := 4.0
@export var outline_width := 0.0035
## Время выезда одной карты, с, и пауза между картами при раздаче.
@export var deal_time := 0.35
@export var deal_stagger := 0.12

const COL_OUTLINE := Color(0.12, 0.06, 0.03)
const COL_OUTLINE_RARE := Color(0.95, 0.72, 0.25)
const COL_OUTLINE_HOVER := Color(1.0, 0.55, 0.15)

var _cards: Array[Dictionary] = []   ## { root, border, art, data, lift, appear, delay }
var _enabled := true
var _hover := -1
var _dealt := false   ## До раздачи карты ждут за нижним краем экрана.


## Перерисовать руку. cards — массив CardData.
func set_cards(cards: Array) -> void:
	# Рука вызывается после каждого шага — если карты те же, ничего не пересоздаём
	# (иначе карты мигают).
	if cards.size() == _cards.size():
		var same := true
		for i in cards.size():
			if cards[i] != _cards[i].data:
				same = false
				break
		if same:
			return
	# Карты, что уже в руке, остаются на месте; новые выезжают снизу по очереди.
	var old := _cards.duplicate()
	var fresh: Array[Dictionary] = []
	var delay := 0.0
	for card in cards:
		var found := -1
		for j in old.size():
			if old[j].data == card:
				found = j
				break
		if found >= 0:
			fresh.append(old[found])
			old.remove_at(found)
		else:
			var c := _make_card(card)
			c.delay = delay
			delay += deal_stagger
			fresh.append(c)
	for c in old:
		c.root.queue_free()
	_cards = fresh
	_hover = -1
	_apply_colors()
	# Новые карты сразу на свои места, а не в центре камеры до следующего кадра.
	_layout(1.0)


## Пока герой прыгает или враги бьют, карты нельзя разыгрывать: они не реагируют
## на наведение и клик (цвет не меняется).
func set_enabled(value: bool) -> void:
	if value == _enabled:
		return
	_enabled = value
	_apply_colors()


## Раздать руку: все карты выезжают снизу по очереди.
func deal() -> void:
	_dealt = true
	for i in _cards.size():
		_cards[i].appear = 0.0
		_cards[i].delay = i * deal_stagger


func _process(delta: float) -> void:
	if _dealt:
		for c in _cards:
			if c.delay > 0.0:
				c.delay -= delta
			else:
				c.appear = move_toward(c.appear, 1.0, delta / deal_time)
	_layout(1.0 - exp(-14.0 * delta))


## Раскладка веером; k — доля пути к целевому подъёму карты (1 — сразу).
func _layout(k: float) -> void:
	if camera == null:
		return
	var n := _cards.size()
	var h := card_width * 1.5
	# Нижний край кадра на расстоянии distance (fov камеры — по вертикали).
	var bottom := -distance * tan(deg_to_rad(camera.fov) / 2.0)
	for i in n:
		var c: Dictionary = _cards[i]
		var off := i - (n - 1) / 2.0
		c.lift = lerpf(c.lift, 1.0 if (i == _hover and _enabled) else 0.0, k)
		# Выезд снизу: пока appear < 1, карта ниже края экрана (с лёгким перелётом).
		var drop := (1.0 - ease(c.appear, -2.4)) * h * 1.3
		var root: Node3D = c.root
		root.position = Vector3(
			off * spacing,
			bottom + h * (0.5 - sink) - absf(off) * absf(off) * 0.004 + c.lift * h * 0.45 - drop,
			-distance + 0.002 * i + c.lift * 0.03)
		root.rotation = Vector3(
			-deg_to_rad(tilt_degrees) * (1.0 - c.lift * 0.6),
			0.0,
			-deg_to_rad(fan_degrees) * off * (1.0 - c.lift))


func _input(event: InputEvent) -> void:
	if camera == null or _cards.is_empty():
		return
	if event is InputEventMouseMotion:
		var i := _pick(event.position)
		if i != _hover:
			_hover = i
			_apply_colors()
			Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if i >= 0 and _enabled else Input.CURSOR_ARROW)
		if i >= 0:
			get_viewport().set_input_as_handled()  # под картой гексы не подсвечиваются
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var i := _pick(event.position)
		if i < 0:
			return
		get_viewport().set_input_as_handled()  # клик по карте не уходит на поле
		if _enabled:
			card_clicked.emit(i)


## Карта под курсором: луч из камеры пересекается с плоскостью каждой карты;
## если попали в несколько — берём ближнюю к камере.
func _pick(screen_pos: Vector2) -> int:
	var origin := camera.project_ray_origin(screen_pos)
	var dir := camera.project_ray_normal(screen_pos)
	var half := Vector2(card_width, card_width * 1.5) / 2.0 + Vector2.ONE * outline_width
	var best := -1
	var best_t := INF
	for i in _cards.size():
		if _cards[i].appear < 0.9:
			continue  # ещё не выехала
		var inv: Transform3D = _cards[i].root.global_transform.affine_inverse()
		var o := inv * origin
		var d := inv.basis * dir
		if absf(d.z) < 1e-6:
			continue
		var t := -o.z / d.z
		var p := o + d * t
		if t > 0.0 and t < best_t and absf(p.x) <= half.x and absf(p.y) <= half.y:
			best_t = t
			best = i
	return best


func _apply_colors() -> void:
	for i in _cards.size():
		var c: Dictionary = _cards[i]
		var hovered := i == _hover and _enabled
		var rare: bool = c.data.rarity == 1
		c.border.albedo_color = COL_OUTLINE_HOVER if hovered else (COL_OUTLINE_RARE if rare else COL_OUTLINE)
		var base: Color = Color.WHITE if c.data.art else c.data.color
		# Не затемняем: шаг короткий, а постобработка превращает тусклый арт в чёрный.
		c.art.albedo_color = base


# ---------------------------------------------------------------- карта

func _make_card(card: Resource) -> Dictionary:
	var w := card_width
	var h := card_width * 1.5
	var root := Node3D.new()
	add_child(root)

	# Обводка: та же форма чуть больше, сразу за картой.
	var border_mat := _flat_mat(COL_OUTLINE)
	var border := QuadMesh.new()
	border.size = Vector2(w, h) + Vector2.ONE * outline_width * 2.0
	_add_quad(root, border, border_mat, -0.0006)

	# Лицо карты: арт на всю карту, а если арта нет — цвет карты.
	var art_mat := _flat_mat(Color.WHITE if card.art else card.color)
	art_mat.albedo_texture = card.art
	var face := QuadMesh.new()
	face.size = Vector2(w, h)
	_add_quad(root, face, art_mat, 0.0)

	# Название и эффект сверху (низ карты прячется за краем экрана),
	# описание внизу — видно, когда карта приподнята наведением.
	_add_label(root, card.title, 34, Vector2(0, h / 2.0 - 0.011), w)
	_add_label(root, _value_text(card), 40, Vector2(0, h / 2.0 - 0.025), w)
	_add_label(root, card.get_text(), 20, Vector2(0, -h / 2.0 + 0.012), w)
	return {"root": root, "border": border_mat, "art": art_mat, "data": card,
		"lift": 0.0, "appear": 0.0, "delay": 0.0}


func _add_quad(root: Node3D, mesh: QuadMesh, mat: Material, z: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position.z = z
	root.add_child(mi)
	return mi


## Без освещения: у камеры темно, а арт должен читаться. Постобработка всё равно действует.
func _flat_mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return m


func _add_label(root: Node3D, text: String, size: int, pos: Vector2, w: float) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.pixel_size = 0.0003
	l.outline_size = 10
	l.modulate = Color.WHITE
	l.outline_modulate = Color.BLACK
	l.shaded = false
	# Обычная прозрачность пропадает в постобработке — режем по альфе.
	l.alpha_cut = Label3D.ALPHA_CUT_DISCARD
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.width = w * 0.85 / l.pixel_size
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.position = Vector3(pos.x, pos.y, 0.0008)
	root.add_child(l)


func _value_text(card: Resource) -> String:
	match card.effect:
		0: return "+%d ATK" % card.value
		1: return "+%d DEF" % card.value
		2: return "+%d HP" % card.value
		3: return "%d HEX" % card.value
		_: return "HIDE"
