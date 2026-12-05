extends RefCounted
## Модели врагов из assets/models/freaks/freaks.glb (художник: «The FREAKS»).
## В файле четыре фигурки столбиком; текстуры лежат отдельно (в glb их нет).
##   сила 1 — Slimes:  две слизи (синяя Sphere_004 и зелёная Cube_008), чередуются
##   сила 2 — Wolves:  пёс (Plane_007)
##   сила 3 — Goblins: гоблин (Sphere_005)
## make() возвращает узел с фигуркой: основание в (0, 0, 0), высота — height,
## «лицо» смотрит по -Z (как фигурка героя). В meta "mat" — материал фигурки:
## его emission подсвечивает врага (наведение, «заметил героя»).

const SCENE := preload("res://assets/models/freaks/freaks.glb")
const TEX_SLIME := preload("res://assets/models/freaks/slime_tex.webp")
const TEX_DOGGO := preload("res://assets/models/freaks/doggo_tex.webp")
const TEX_GOBLIN := preload("res://assets/models/freaks/goblin_tex.webp")

## Поворот, чтобы морда смотрела по -Z. Подобран по рендеру.
const FACING := PI


static func make(strength: int, variant: int, height: float) -> Node3D:
	var src: Node = SCENE.instantiate()
	var node_name := "Plane_007"
	var tex: Texture2D = TEX_DOGGO
	match clampi(strength, 1, 3):
		1:
			node_name = "Sphere_004" if variant % 2 == 0 else "Cube_008"
			tex = TEX_SLIME
		3:
			node_name = "Sphere_005"
			tex = TEX_GOBLIN
	var mesh_src: MeshInstance3D = src.get_node(node_name)

	var root := Node3D.new()
	root.name = "Freak"
	var pivot := Node3D.new()   # повернуть мордой по -Z
	pivot.rotation.y = FACING
	root.add_child(pivot)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh_src.mesh
	pivot.add_child(mi)

	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.roughness = 0.75
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED   # в glb материалы двусторонние
	mat.emission_enabled = true
	mat.emission = Color.BLACK
	mi.material_override = mat
	root.set_meta("mat", mat)

	# Ориентация как в glb (пёс там повёрнут), масштаб по высоте,
	# основание — в начало координат.
	var rot := mesh_src.transform.basis.orthonormalized()
	var box: AABB = Transform3D(rot, Vector3.ZERO) * mi.get_aabb()
	var k := height / maxf(0.0001, box.size.y)
	mi.basis = rot.scaled(Vector3.ONE * k)
	var c := box.get_center()
	mi.position = Vector3(-c.x * k, -box.position.y * k, -c.z * k)
	src.free()
	return root
