class_name TerrainChunk
extends Node3D
## One 64 m tile of terrain: the ground mesh plus everything growing on it.
##
## Every piece of geometry in the chunk carries a visibility range, which is
## how the ~100 m render budget is enforced: past `render_distance` the chunk
## simply stops being drawn. Trees switch to a cheap mesh at `near_distance`.

var mesh_instance: MeshInstance3D


## `origin` is the chunk's world position. The generator emits prop transforms
## in world space (so they are seam-exact), but a MultiMesh lives in the chunk's
## local space — without subtracting the origin every tree would be drawn at
## twice its chunk offset.
func build(data: Dictionary, props: PropLibrary, terrain_material: Material,
		near_distance := 70.0, render_distance := 100.0, origin := Vector3.ZERO) -> void:
	# A chunk is drawn while its origin is inside the budget plus half its
	# diagonal, so the far corner of the last visible chunk still renders.
	var cull: float = render_distance + TerrainParams.CHUNK_SIZE * 0.72

	_build_surface(data, terrain_material, cull)
	var min_h: float = data["min_height"]
	var max_h: float = data["max_height"]
	_build_trees(data["trees"], props, min_h, max_h, near_distance, cull, origin)

	# Understory only matters close up. Culling it early is where most of the
	# mobile frame budget comes from: ferns are 20 tris each and there are
	# thousands of them.
	_build_category("Ferns", props.fern_mesh, data["ferns"], min_h, max_h, minf(cull, 52.0), false, origin)
	_build_category("Bushes", props.bush_mesh, data["bushes"], min_h, max_h, minf(cull, 74.0), false, origin)
	_build_category("Saplings", props.sapling_mesh, data["saplings"], min_h, max_h, minf(cull, 62.0), false, origin)
	_build_category("Logs", props.log_mesh, data["logs"], min_h, max_h, minf(cull, 70.0), true, origin)
	_build_category("Rocks", props.rock_mesh, data["rocks"], min_h, max_h, minf(cull, 90.0), true, origin)


func _build_surface(data: Dictionary, terrain_material: Material, cull: float) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data["verts"]
	arrays[Mesh.ARRAY_NORMAL] = data["normals"]
	arrays[Mesh.ARRAY_TEX_UV] = data["uvs"]
	arrays[Mesh.ARRAY_TEX_UV2] = data["uv2s"]
	arrays[Mesh.ARRAY_INDEX] = data["indices"]

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if terrain_material:
		mesh.surface_set_material(0, terrain_material)

	mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "Surface"
	mesh_instance.mesh = mesh
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mesh_instance.visibility_range_end = cull
	mesh_instance.visibility_range_end_margin = 12.0
	add_child(mesh_instance)

	# Ground collision is analytic (see PlayerController), so chunks carry no
	# physics bodies — that keeps mobile frame times low.


func _build_trees(trees: Array, props: PropLibrary, min_h: float, max_h: float,
		near_distance: float, cull: float, origin: Vector3) -> void:
	if trees.is_empty():
		return

	var species_count: int = props.tree_near.size()
	var per_species: Array = []
	for i in range(species_count):
		per_species.append([])
	for t in trees:
		var sp: int = clampi(int(t["species"]), 0, species_count - 1)
		per_species[sp].append(t["transform"])

	var tree_shadows: bool = GameSettings.shadows and GameSettings.quality >= 1
	for i in range(species_count):
		var list: Array = per_species[i]
		if list.is_empty():
			continue
		var near := _make_multimesh(props.tree_near[i], list, min_h, max_h, origin)
		near.name = "TreesNear%d" % i
		near.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if tree_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		near.visibility_range_end = near_distance
		near.visibility_range_end_margin = 10.0
		add_child(near)

		var far := _make_multimesh(props.tree_far[i], list, min_h, max_h, origin)
		far.name = "TreesFar%d" % i
		far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		far.visibility_range_begin = near_distance * 0.9
		far.visibility_range_begin_margin = 8.0
		far.visibility_range_end = cull
		far.visibility_range_end_margin = 12.0
		add_child(far)


func _build_category(node_name: String, source: Mesh, items: Array, min_h: float,
		max_h: float, cull: float, shadows: bool, origin: Vector3) -> void:
	if source == null or items.is_empty():
		return
	var list: Array = []
	for item in items:
		list.append(item["transform"])
	var mmi := _make_multimesh(source, list, min_h, max_h, origin)
	mmi.name = node_name
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = cull
	mmi.visibility_range_end_margin = 10.0
	add_child(mmi)


func _make_multimesh(source: Mesh, transforms: Array, min_h: float, max_h: float,
		origin: Vector3) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = false
	mm.mesh = source
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		var t: Transform3D = transforms[i]
		# World transform -> chunk-local transform.
		mm.set_instance_transform(i, Transform3D(t.basis, t.origin - origin))

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	# Explicit AABB: avoids per-frame instance bounds recalculation.
	var size := TerrainParams.CHUNK_SIZE
	mmi.custom_aabb = AABB(
		Vector3(-4.0, min_h - 24.0, -4.0),
		Vector3(size + 8.0, (max_h - min_h) + 48.0, size + 8.0)
	)
	return mmi
