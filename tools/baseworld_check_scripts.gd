## Loads every GDScript in the project so parse/type errors surface without a GPU.
##   godot --headless --path . --script tools/check_scripts.gd
extends SceneTree

func _initialize() -> void:
	var files: Array[String] = []
	_collect("res://", files)
	files.sort()
	var failed := 0
	for f in files:
		var res: Resource = load(f)
		if res == null:
			failed += 1
			print("FAILED: ", f)
	print("checked %d scripts, %d failed" % [files.size(), failed])
	quit()

func _collect(dir_path: String, out: Array[String]) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if name.begins_with("."):
			name = d.get_next()
			continue
		var full := dir_path.path_join(name)
		if d.current_is_dir():
			_collect(full, out)
		elif name.ends_with(".gd"):
			out.append(full)
		name = d.get_next()
	d.list_dir_end()
