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
## Правый клик по карте — пожертвовать её ради маны (решает GameSession).
signal card_sacrificed(index: int)

const Sfx = preload("res://scripts/game/sfx.gd")

## Камера, к которой прикреплены карты (назначает GameSession).
var camera: Camera3D

## Ширина карты, м (высота — в 1.5 раза больше, как у арта 256×384).
@export var card_width := 0.09
## Расстояние от камеры до карт, м.
@export var distance := 0.36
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

## Цвет и толщина обводки по редкости: обычная, редкая, эпическая, легендарная.
const RARITY_COLORS := [
	Color(0.55, 0.52, 0.48),   # обычная — серая
	Color(0.2, 0.55, 1.0),     # редкая — синяя
	Color(0.68, 0.28, 1.0),    # эпическая — фиолетовая
	Color(1.0, 0.62, 0.08),    # легендарная — золотая, пульсирует
]
const RARITY_WIDTH := [1.0, 1.3, 1.6, 2.0]

var _cards: Array[Dictionary] = []   ## { root, border, art, data, lift, appear, delay }
var _enabled := true
var _hover := -1
var _dealt := false   ## До раздачи карты ждут за нижним краем экрана.
var _time := 0.0
var _selected: Resource = null   ## Поднятая карта (меч перед ударом) — стоит приподнятой.
## Подсказка у курсора при наведении на карту: func(index) -> String ("" — не показывать).
## Задаёт GameSession (в бою: «ЛКМ — использовать, ПКМ — пожертвовать»).
var hint_provider: Callable
var _tip_layer: CanvasLayer
var _tip: Label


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


## Выбранная карта остаётся приподнятой с яркой обводкой; null — снять выбор.
func set_selected(card: Resource) -> void:
	_selected = card
	_apply_colors()


## Раздать руку: все карты выезжают снизу по очереди.
func deal() -> void:
	_dealt = true
	for i in _cards.size():
		_cards[i].appear = 0.0
		_cards[i].delay = i * deal_stagger


func _process(delta: float) -> void:
	_time += delta
	_apply_colors()   # легендарная обводка пульсирует
	if _dealt:
		for c in _cards:
			if c.delay > 0.0:
				c.delay -= delta
			else:
				if c.appear == 0.0:
					Sfx.play("deal")   # карта начала выезжать — шелест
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
		var up: bool = (i == _hover and _enabled) or (_selected != null and c.data == _selected)
		c.lift = lerpf(c.lift, 1.0 if up else 0.0, k)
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
			if i >= 0 and _enabled:
				Sfx.play("ui_hover")
		_update_tip(event.position)
		if i >= 0:
			get_viewport().set_input_as_handled()  # под картой гексы не подсвечиваются
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var i := _pick(event.position)
		if i < 0:
			return
		get_viewport().set_input_as_handled()  # клик по карте не уходит на поле
		if _enabled:
			card_clicked.emit(i)
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		var i := _pick(event.position)
		if i < 0:
			return
		get_viewport().set_input_as_handled()
		if _enabled:
			card_sacrificed.emit(i)
		_update_tip(event.position)


## Подсказка у курсора: текст от hint_provider для карты под мышью.
func _update_tip(mouse: Vector2) -> void:
	var text := ""
	if _hover >= 0 and _enabled and hint_provider.is_valid():
		text = hint_provider.call(_hover)
	if text == "":
		if _tip:
			_tip.visible = false
		return
	if _tip == null:
		_tip_layer = CanvasLayer.new()
		_tip_layer.layer = 30
		add_child(_tip_layer)
		_tip = Label.new()
		_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["Palatino Linotype", "Constantia", "Georgia", "serif"])
		sf.font_weight = 700
		_tip.add_theme_font_override("font", sf)
		_tip.add_theme_font_size_override("font_size", 18)
		_tip.add_theme_color_override("font_color", Color(1.0, 0.85, 0.5))
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.05, 0.035, 0.03, 0.9)
		sb.border_color = Color(1.0, 0.78, 0.3, 0.8)
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(6)
		sb.set_content_margin_all(8)
		_tip.add_theme_stylebox_override("normal", sb)
		_tip_layer.add_child(_tip)
	_tip.text = text
	_tip.visible = true
	_tip.reset_size()
	# Над курсором (карты внизу экрана), не вылезая за края.
	var vp := get_viewport().get_visible_rect().size
	var p := mouse + Vector2(-_tip.size.x * 0.5, -_tip.size.y - 24.0)
	_tip.position = Vector2(clampf(p.x, 6.0, vp.x - _tip.size.x - 6.0), maxf(6.0, p.y))


## Карта сгорает: вспыхивает голубым, крутится, взлетает и исчезает.
## Убирает её из руки сразу, чтобы set_cards не трогал улетающую карту.
func burn(card: Resource) -> void:
	var idx := -1
	for i in _cards.size():
		if _cards[i].data == card:
			idx = i
			break
	if idx < 0:
		return
	var c: Dictionary = _cards[idx]
	_cards.remove_at(idx)
	_hover = -1
	if _tip:
		_tip.visible = false
	var root: Node3D = c.root
	var flash := OmniLight3D.new()
	flash.light_color = Color(0.35, 0.6, 1.0)
	flash.light_energy = 2.5
	flash.omni_range = card_width * 2.5
	root.add_child(flash)
	flash.position.z = 0.03
	var tw := root.create_tween().set_parallel(true)
	tw.tween_property(root, "position", root.position + Vector3(0, card_width * 0.9, 0.02), 0.4) 		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(root, "rotation:z", root.rotation.z + TAU * 0.5, 0.4)
	tw.tween_property(root, "scale", Vector3.ONE * 0.01, 0.4).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tw.tween_property(flash, "light_energy", 0.0, 0.4)
	tw.chain().tween_callback(root.queue_free)
	_apply_colors()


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
		var tier: int = clampi(c.data.rarity, 0, RARITY_COLORS.size() - 1)
		var col: Color = RARITY_COLORS[tier]
		if tier == RARITY_COLORS.size() - 1:
			col = col.lerp(Color(1.0, 0.95, 0.6), 0.5 + 0.5 * sin(_time * 4.0))
		# Наведение — та же обводка, только ярче.
		c.border.albedo_color = col.lerp(Color.WHITE, 0.45) if hovered else col
		if _selected != null and c.data == _selected:
			c.border.albedo_color = Color(1.0, 0.95, 0.75).lerp(Color.WHITE, 0.5 + 0.5 * sin(_time * 6.0))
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
	var border_mat := _flat_mat(RARITY_COLORS[0])
	var border := QuadMesh.new()
	var tier: int = clampi(card.rarity, 0, RARITY_WIDTH.size() - 1)
	border.size = Vector2(w, h) + Vector2.ONE * outline_width * 2.0 * RARITY_WIDTH[tier]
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
	var cost: int = card.get("mana_cost") if card.get("mana_cost") != null else 0
	if cost > 0:
		_add_mana_badge(root, cost, Vector2(-w / 2.0 + w * 0.13, h / 2.0 - w * 0.13), w * 0.11)
	return {"root": root, "border": border_mat, "art": art_mat, "data": card,
		"lift": 0.0, "appear": 0.0, "delay": 0.0}


## Синяя «капля» маны в углу спелл-карты с ценой.
func _add_mana_badge(root: Node3D, cost: int, pos: Vector2, r: float) -> void:
	var rim := MeshInstance3D.new()
	var rm := CylinderMesh.new()
	rm.top_radius = r * 1.15
	rm.bottom_radius = r * 1.15
	rm.height = 0.0002
	rm.radial_segments = 24
	rim.mesh = rm
	rim.rotation.x = PI / 2.0
	rim.material_override = _flat_mat(Color(0.75, 0.88, 1.0))
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rim.position = Vector3(pos.x, pos.y, 0.0009)
	root.add_child(rim)
	var disc := MeshInstance3D.new()
	var dm := CylinderMesh.new()
	dm.top_radius = r
	dm.bottom_radius = r
	dm.height = 0.0002
	dm.radial_segments = 24
	disc.mesh = dm
	disc.rotation.x = PI / 2.0
	disc.material_override = _flat_mat(Color(0.15, 0.4, 0.95))
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	disc.position = Vector3(pos.x, pos.y, 0.0012)
	root.add_child(disc)
	var l := Label3D.new()
	l.text = str(cost)
	l.font_size = 40
	l.pixel_size = 0.0003
	l.outline_size = 8
	l.outline_modulate = Color(0.02, 0.05, 0.2)
	l.shaded = false
	l.alpha_cut = Label3D.ALPHA_CUT_DISCARD
	l.position = Vector3(pos.x, pos.y, 0.0016)
	root.add_child(l)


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
		4: return "HIDE"
		5: return "SEE ALL"
		6: return "HITS ALL"
		7: return _d4(card.value) + " FIRE"
		8: return _d4(card.value) + " DMG"
		9: return "DODGE"
		10: return _d4(card.value) + " STUN"
		11: return _d4(card.value) + " DMG"
		12: return "%d x3 POISON" % card.value
		_: return ""


## Урон атак — бросок d4 плюс бонус карты.
func _d4(bonus: int) -> String:
	return "D4" if bonus <= 0 else "D4+%d" % bonus
