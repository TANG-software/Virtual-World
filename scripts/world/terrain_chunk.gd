class_name TerrainChunk
extends Node3D
## One 128 m tile of terrain: the ground mesh plus every plant and rock that
## grows on it. Built on the main thread from data prepared by a worker.
##
## Trees are split into three species for close-up detail and one shared cheap
## mesh for distance, using visibility ranges so only one set is drawn.

var mesh_instance: MeshInstance3D


func build(data: Dictionary, props: PropLibrary, terrain_material: Material,
		near_distance := 150.0) -> void:
	_build_surface(data, terrain_material)
	var min_h: float = data["min_height"]
	var max_h: float = data["max_height"]
	_build_trees(data["trees"], props, min_h, max_h, near_distance)
	_build_category("Shrubs", props.shrub_mesh, data["shrubs"], min_h, max_h, 0.0, 400.0)
	_build_category("Rocks", props.rock_mesh, data["rocks"], min_h, max_h, 0.0, 1200.0)


func _build_surface(data: Dictionary, terrain_material: Material) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data["verts"]
	arrays[Mesh.ARRAY_NORMAL] = data["normals"]
	arrays[Mesh.ARRAY_TEX_UV] = data["uvs"]
	arrays[Mesh.ARRAY_INDEX] = data["indices"]

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if terrain_material:
		mesh.surface_set_material(0, terrain_material)

	mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "Surface"
	mesh_instance.mesh = mesh
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mesh_instance)

	# Ground collision is analytic (see PlayerController), so chunks carry no
	# physics bodies — that keeps mobile frame times low.


func _build_trees(trees: Array, props: PropLibrary, min_h: float, max_h: float,
		near_distance: float) -> void:
	if trees.is_empty():
		return

	var per_species: Array = [[], [], []]
	var all: Array = []
	for t in trees:
		var tr: Transform3D = t["transform"]
		all.append(tr)
		var sp: int = clampi(int(t["species"]), 0, props.tree_near.size() - 1)
		per_species[sp].append(tr)

	# Close up: full detail, one MultiMesh per species.
	for i in range(props.tree_near.size()):
		var list: Array = per_species[i]
		if list.is_empty():
			continue
		var near := _make_multimesh(props.tree_near[i], list, min_h, max_h)
		near.name = "TreesNear%d" % i
		near.visibility_range_end = near_distance
		add_child(near)

	# Far away: one cheap mesh for the whole forest.
	var far := _make_multimesh(props.tree_far, all, min_h, max_h)
	far.name = "TreesFar"
	far.visibility_range_begin = near_distance * 0.92
	far.visibility_range_end = 1500.0
	add_child(far)


func _build_category(node_name: String, source: Mesh, items: Array, min_h: float,
		max_h: float, range_begin: float, range_end: float) -> void:
	if source == null or items.is_empty():
		return
	var list: Array = []
	for item in items:
		list.append(item["transform"])
	var mmi := _make_multimesh(source, list, min_h, max_h)
	mmi.name = node_name
	mmi.visibility_range_begin = range_begin
	mmi.visibility_range_end = range_end
	add_child(mmi)


func _make_multimesh(source: Mesh, transforms: Array, min_h: float, max_h: float) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = false
	mm.mesh = source
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	# Explicit AABB: avoids per-frame instance bounds recalculation.
	var size := TerrainParams.CHUNK_SIZE
	mmi.custom_aabb = AABB(
		Vector3(-4.0, min_h - 24.0, -4.0),
		Vector3(size + 8.0, (max_h - min_h) + 48.0, size + 8.0)
	)
	return mmi
