class_name TerrainChunk
extends Node3D
## One 128 m tile of terrain: a mesh surface plus instanced trees and rocks.
## Built on the main thread from data prepared by a worker thread.

var mesh_instance: MeshInstance3D
var tree_instance: MultiMeshInstance3D
var rock_instance: MultiMeshInstance3D


func build(data: Dictionary, terrain_material: Material, tree_mesh: Mesh,
		rock_mesh: Mesh) -> void:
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

	if tree_mesh and not data["trees"].is_empty():
		tree_instance = _make_multimesh(tree_mesh, data["trees"], data["min_height"], data["max_height"])
		tree_instance.name = "Trees"
		add_child(tree_instance)

	if rock_mesh and not data["rocks"].is_empty():
		rock_instance = _make_multimesh(rock_mesh, data["rocks"], data["min_height"], data["max_height"])
		rock_instance.name = "Rocks"
		add_child(rock_instance)


func _make_multimesh(source: Mesh, items: Array, min_h: float, max_h: float) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	# Colour variation comes from the foliage shader (world-space hash), so
	# per-instance colours would only cost memory without being used.
	mm.use_colors = false
	mm.mesh = source
	mm.instance_count = items.size()
	for i in range(items.size()):
		var item: Dictionary = items[i]
		mm.set_instance_transform(i, item["transform"])

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	# Explicit AABB: avoids per-frame instance bounds recalculation.
	var size := TerrainParams.CHUNK_SIZE
	mmi.custom_aabb = AABB(
		Vector3(0.0, min_h - 20.0, 0.0),
		Vector3(size, (max_h - min_h) + 40.0, size)
	)
	return mmi
