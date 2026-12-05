extends CanvasLayer
## Моргание на весь экран — веки смыкаются и снова открываются.
## Используется при переходе на арену и обратно: пока глаза закрыты,
## сцена подменяется, а игрок видит, будто «моргнул» и очутился в другом месте.
##   await blink.close_eyes()
##   ... подменить сцену ...
##   await blink.open_eyes()

## Время смыкания век и открытия, с.
@export var close_time := 0.22
@export var open_time := 0.5
## Сколько глаза остаются закрытыми.
@export var hold_time := 0.12

var _rect: ColorRect
var _mat: ShaderMaterial


func _ready() -> void:
	layer = 100   # поверх карт, реплик DM и интерфейса
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://shaders/blink.gdshader")
	_rect.material = _mat
	add_child(_rect)
	_set_close(0.0)


func _set_close(v: float) -> void:
	_mat.set_shader_parameter("close", v)
	_rect.visible = v > 0.001


func close_eyes() -> void:
	var tw := create_tween()
	tw.tween_method(_set_close, 0.0, 1.0, close_time).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_interval(hold_time)
	await tw.finished


## Открываются не сразу: приоткрылись, чуть прикрылись снова — и открылись.
func open_eyes() -> void:
	var tw := create_tween()
	tw.tween_method(_set_close, 1.0, 0.45, open_time * 0.4).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_method(_set_close, 0.45, 0.7, open_time * 0.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_method(_set_close, 0.7, 0.0, open_time * 0.4).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	await tw.finished
