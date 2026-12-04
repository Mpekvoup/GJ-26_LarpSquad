extends OmniLight3D
## Мерцание факела — чтобы в сцене было движение света для проверки шейдера.

@export var flicker_amount := 0.35
@export var flicker_speed := 6.0

var _base_energy := 1.0
var _noise := FastNoiseLite.new()
var _t := 0.0


func _ready() -> void:
	_base_energy = light_energy
	_noise.seed = randi()
	_t = randf() * 100.0


func _process(delta: float) -> void:
	_t += delta * flicker_speed
	light_energy = _base_energy * (1.0 + _noise.get_noise_1d(_t * 10.0) * flicker_amount)
