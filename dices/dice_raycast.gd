extends RayCast3D

@export var side_value: int

func _ready() -> void:
	add_exception(owner)
