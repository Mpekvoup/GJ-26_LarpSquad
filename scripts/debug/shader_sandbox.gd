extends Node3D
## Песочница для шейдера: горячие клавиши и HUD.
## F1 — вкл/выкл пост-процесс, F2 — глубина, F3 — нормали, F5 — перезапуск сцены.

@export var post_process: MeshInstance3D
@export var hud_label: Label

var _show_depth := false
var _show_normals := false


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.physical_keycode:
		KEY_F1:
			post_process.visible = not post_process.visible
		KEY_F2:
			_show_depth = not _show_depth
			_set_param(&"debug_show_depth", _show_depth)
		KEY_F3:
			_show_normals = not _show_normals
			_set_param(&"debug_show_normals", _show_normals)
		KEY_F5:
			get_tree().reload_current_scene()


func _process(_delta: float) -> void:
	if hud_label == null:
		return

func _set_param(param: StringName, value: Variant) -> void:
	var mat := post_process.mesh.surface_get_material(0) as ShaderMaterial
	if mat:
		mat.set_shader_parameter(param, value)
