extends Control
## Рука карт внизу экрана (временная 2D-заглушка вместо 3D-карт на столе).
## Наведение приподнимает карту, клик — сигнал card_clicked(index).
## Логики игры здесь нет: что делать с картой, решает GameSession.

signal card_clicked(index: int)

const CARD_SIZE := Vector2(118, 168)
const LIFT := 26.0

var _slots: Array[Control] = []
var _enabled := true


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	get_viewport().size_changed.connect(_layout)


## Перерисовать руку. cards — массив CardData.
func set_cards(cards: Array) -> void:
	for s in _slots:
		s.queue_free()
	_slots.clear()
	for i in cards.size():
		var slot := Control.new()
		slot.size = CARD_SIZE
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(slot)
		var face := _make_face(cards[i])
		slot.add_child(face)
		face.mouse_entered.connect(_lift.bind(face, true))
		face.mouse_exited.connect(_lift.bind(face, false))
		face.gui_input.connect(_on_face_input.bind(i))
		_slots.append(slot)
	_layout()
	_apply_enabled()


## Карты по центру внизу экрана.
func _layout() -> void:
	var view := get_viewport_rect().size
	var n := _slots.size()
	var gap := 12.0
	var total := n * CARD_SIZE.x + maxf(0, n - 1) * gap
	for i in n:
		_slots[i].position = Vector2(
			(view.x - total) / 2.0 + i * (CARD_SIZE.x + gap),
			view.y - CARD_SIZE.y + 8.0)


## Пока герой прыгает или идёт бой, карты нельзя разыгрывать — они темнеют.
func set_enabled(value: bool) -> void:
	_enabled = value
	_apply_enabled()


func _apply_enabled() -> void:
	for s in _slots:
		s.modulate = Color.WHITE if _enabled else Color(0.55, 0.55, 0.55)


func _on_face_input(event: InputEvent, index: int) -> void:
	if _enabled and event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		card_clicked.emit(index)


func _lift(face: Control, up: bool) -> void:
	var tw := face.create_tween()
	tw.tween_property(face, "position:y", -LIFT if (up and _enabled) else 0.0, 0.12) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func _make_face(card: Resource) -> Control:
	var panel := PanelContainer.new()
	panel.size = CARD_SIZE
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var sb := StyleBoxFlat.new()
	sb.bg_color = card.color.darkened(0.35)
	sb.border_color = Color(0.95, 0.78, 0.3) if card.rarity == 1 else Color(0.75, 0.7, 0.62)
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	sb.shadow_color = Color(0, 0, 0, 0.5)
	sb.shadow_size = 6
	panel.add_theme_stylebox_override("panel", sb)

	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)

	var title := _label(card.title, 17)
	box.add_child(title)

	if card.art:
		var art := TextureRect.new()
		art.texture = card.art
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art.custom_minimum_size = Vector2(0, 54)
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(art)
	else:
		var big := _label(_value_text(card), 30)
		big.custom_minimum_size = Vector2(0, 54)
		big.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var bg := StyleBoxFlat.new()
		bg.bg_color = card.color
		bg.set_corner_radius_all(4)
		big.add_theme_stylebox_override("normal", bg)
		box.add_child(big)

	var desc := _label(card.get_text(), 12)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(desc)
	return panel


func _value_text(card: Resource) -> String:
	match card.effect:
		0: return "+%d ATK" % card.value
		1: return "+%d DEF" % card.value
		2: return "+%d HP" % card.value
		3: return "%d HEX" % card.value
		_: return "SKIP"


func _label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 4)
	return l
