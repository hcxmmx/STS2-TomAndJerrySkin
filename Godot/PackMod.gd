extends SceneTree

const MOD_PREFIX := "res://Hcxmmx_TomAndJerry_Skin/"
const OUTPUT_PCK := "res://../dist/Hcxmmx_TomAndJerry_Skin/Hcxmmx_TomAndJerry_Skin.pck"
const STAGING_DIR := "res://../dist/ModStaging"
const REWRITE_JSONS := ["actor.json", "vfx.json", "sts2_presentation.json", "bindings.json", "skill_vfx.json"]


func _initialize() -> void:
	var out_abs := ProjectSettings.globalize_path(OUTPUT_PCK)
	var stage_abs := ProjectSettings.globalize_path(STAGING_DIR)
	DirAccess.make_dir_recursive_absolute(out_abs.get_base_dir())
	DirAccess.make_dir_recursive_absolute(stage_abs)

	var packer := PCKPacker.new()
	if packer.pck_start(out_abs) != OK:
		push_error("Cannot start mod PCK at " + out_abs)
		quit(1)
		return

	var count := 0
	var manifest_path := stage_abs.path_join("pack_manifest.json")
	var failed := false
	if FileAccess.file_exists(manifest_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
		if typeof(parsed) != TYPE_ARRAY:
			push_error("Invalid pack_manifest.json: " + manifest_path)
			quit(1)
			return
		var entries: Array = parsed
		for item in entries:
			var vpath := str(item["vpath"])
			var disk_src := str(item["src"])
			if packer.add_file(vpath, disk_src) != OK:
				push_error("Cannot pack " + vpath + " from " + disk_src)
				failed = true
				break
			count += 1
	else:
		var files: Array[String] = []
		_collect("res://FencerJerry", files)
		_collect("res://FencerTom", files)
		_collect("res://Shared", files)

		for src: String in files:
			var rel := src.trim_prefix("res://")
			var vpath := MOD_PREFIX + rel
			var disk_src := ProjectSettings.globalize_path(src)
			if _needs_rewrite(src):
				var txt := FileAccess.get_file_as_string(src)
				txt = _rewrite_res_paths(txt)
				disk_src = stage_abs.path_join(rel)
				DirAccess.make_dir_recursive_absolute(disk_src.get_base_dir())
				var f := FileAccess.open(disk_src, FileAccess.WRITE)
				if f == null:
					push_error("Cannot write staged file: " + disk_src)
					failed = true
					break
				f.store_string(txt)
				f.close()
			if packer.add_file(vpath, disk_src) != OK:
				push_error("Cannot pack " + vpath + " from " + disk_src)
				failed = true
				break
			count += 1

	var override_count := 0
	if not failed:
		override_count = _pack_override_images(packer)
		if override_count < 0:
			failed = true

	var flush_err := packer.flush()
	if flush_err != OK:
		failed = true
	print("PACK_MOD ", count, " runtime + ", override_count, " override files -> ", out_abs)
	quit(1 if failed else 0)


func _pack_override_images(packer: PCKPacker) -> int:
	var override_root := ProjectSettings.globalize_path("res://../build-local/OverrideImport").simplify_path()
	var images_root := override_root.path_join("images")
	var rel_pngs: Array[String] = []
	_collect_disk_pngs(images_root, "", rel_pngs)
	if rel_pngs.is_empty():
		push_error("No override PNGs found under " + images_root)
		return -1

	var count := 0
	for rel_png: String in rel_pngs:
		var vpath := "res://images/" + rel_png
		var disk_png := images_root.path_join(rel_png)
		var disk_imp := disk_png + ".import"
		if not FileAccess.file_exists(disk_imp):
			push_error("Missing .import for override PNG: " + disk_imp)
			return -1

		var cfg := ConfigFile.new()
		if cfg.load(disk_imp) != OK:
			push_error("Failed to parse .import: " + disk_imp)
			return -1
		var ctex_res := str(cfg.get_value("remap", "path", ""))
		if ctex_res.is_empty() or not ctex_res.begins_with("res://"):
			push_error("Invalid remap path in .import: " + disk_imp)
			return -1
		var ctex_disk := override_root.path_join(ctex_res.trim_prefix("res://"))
		if not FileAccess.file_exists(ctex_disk):
			push_error("Missing imported .ctex: " + ctex_disk)
			return -1

		if packer.add_file(vpath, disk_png) != OK:
			push_error("Cannot pack override PNG: " + vpath)
			return -1
		if packer.add_file(vpath + ".import", disk_imp) != OK:
			push_error("Cannot pack override .import: " + vpath + ".import")
			return -1
		if packer.add_file(ctex_res, ctex_disk) != OK:
			push_error("Cannot pack override .ctex: " + ctex_res)
			return -1
		count += 3
	return count


func _collect_disk_pngs(base_dir: String, rel_prefix: String, out_list: Array[String]) -> void:
	var dir := DirAccess.open(base_dir)
	if dir == null:
		return
	for filename in dir.get_files():
		if filename.begins_with("."):
			continue
		if filename.get_extension().to_lower() == "png":
			var rel := filename if rel_prefix.is_empty() else (rel_prefix + "/" + filename)
			out_list.append(rel)
	for child in dir.get_directories():
		if child.begins_with("."):
			continue
		var next_rel := child if rel_prefix.is_empty() else (rel_prefix + "/" + child)
		_collect_disk_pngs(base_dir.path_join(child), next_rel, out_list)


func _needs_rewrite(src: String) -> bool:
	var ext := src.get_extension().to_lower()
	if ext == "gd":
		return true
	if ext == "json" and src.get_file() in REWRITE_JSONS:
		return true
	return false


func _rewrite_res_paths(text: String) -> String:
	text = text.replace("res://FencerJerry/", MOD_PREFIX + "FencerJerry/")
	text = text.replace("res://FencerTom/", MOD_PREFIX + "FencerTom/")
	text = text.replace("res://Shared/", MOD_PREFIX + "Shared/")
	return text


func _collect(path: String, files: Array[String]) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for filename in dir.get_files():
		if filename.begins_with("."):
			continue
		if filename.get_extension().to_lower() in ["gd", "json", "png", "ogg"]:
			files.append(path + "/" + filename)
	for child in dir.get_directories():
		if child.begins_with(".") or child == "Preview":
			continue
		_collect(path + "/" + child, files)
