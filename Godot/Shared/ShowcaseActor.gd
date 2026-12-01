extends Node2D

signal sequence_finished(stage: String)

const TIME_EPSILON := 1e-12
const POSE_FPS := 30.0

static var textures: Dictionary = {}
static var normal_material: ShaderMaterial
static var additive_material: ShaderMaterial

var char_dir := ""
var char_catalog: Dictionary = {}
var char_geometry: Dictionary = {}
var char_clips: Dictionary = {}
var char_children_map: Array = []

var tx_dir := ""
var tx_catalog: Dictionary = {}
var tx_geometry: Dictionary = {}
var tx_clips: Dictionary = {}
var tx_scale := 1.0
var juese_slot_index := -1

var current_clip := ""
var char_anim: Dictionary = {}
var char_clock := 0.0
var char_duration := 0.0
var char_loop := true
var char_paused := false
var return_to_idle := true

var tx_anim: Dictionary = {}
var tx_clock := 0.0
var tx_duration := 0.0
var tx_active := false
var frame_draws: Array = []

var _tx_back_root: Node2D
var _char_root: Node2D
var _tx_front_root: Node2D
var _last_char_clip := ""
var _last_char_frame := -1
var _last_tx_frame := -1
var _last_tx_active := false


static func _ensure_materials() -> void:
	if normal_material != null:
		return
	var normal_shader := Shader.new()
	normal_shader.code = "shader_type canvas_item; render_mode unshaded, blend_premul_alpha; varying vec4 tint; void vertex(){tint=COLOR;} void fragment(){vec4 p=texture(TEXTURE,UV); COLOR=vec4(p.rgb*tint.rgb*tint.a,p.a*tint.a);}"
	normal_material = ShaderMaterial.new()
	normal_material.shader = normal_shader

	var add_shader := Shader.new()
	add_shader.code = "shader_type canvas_item; render_mode unshaded, blend_premul_alpha; varying vec4 tint; void vertex(){tint=COLOR;} void fragment(){vec4 p=texture(TEXTURE,UV); COLOR=vec4(p.rgb*tint.rgb*tint.a,0.0);}"
	additive_material = ShaderMaterial.new()
	additive_material.shader = add_shader


func _ready() -> void:
	_ensure_materials()
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	if _tx_back_root == null:
		_tx_back_root = Node2D.new()
		_tx_back_root.name = "TxBackRoot"
		_tx_back_root.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		add_child(_tx_back_root)
	if _char_root == null:
		_char_root = Node2D.new()
		_char_root.name = "CharRoot"
		_char_root.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		add_child(_char_root)
	if _tx_front_root == null:
		_tx_front_root = Node2D.new()
		_tx_front_root.name = "TxFrontRoot"
		_tx_front_root.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		add_child(_tx_front_root)


static func _build_geometry(attachments: Dictionary) -> Dictionary:
	var geom: Dictionary = {}
	for key: String in attachments:
		var item: Dictionary = attachments[key]
		var uv := PackedVector2Array()
		for i in range(0, item.uvs.size(), 2):
			uv.append(Vector2(item.uvs[i], item.uvs[i + 1]))
		geom[key] = {"uv": uv, "indices": PackedInt32Array(item.triangles)}
	return geom


func setup(p_char_dir: String, p_tx_dir := "", p_tx_scale := 1.0) -> void:
	_ensure_materials()
	char_dir = p_char_dir
	tx_dir = p_tx_dir
	tx_scale = p_tx_scale

	char_catalog = JSON.parse_string(FileAccess.get_file_as_string(char_dir + "actor.json"))
	char_geometry = _build_geometry(char_catalog.attachments)
	char_clips.clear()

	var bones: Array = char_catalog.skeleton.bones
	char_children_map.clear()
	for _i in bones.size():
		char_children_map.append([])
	for i in bones.size():
		if bones[i].parent != null:
			var p := int(bones[i].parent)
			char_children_map[p].append(i)

	if not tx_dir.is_empty() and FileAccess.file_exists(tx_dir + "vfx.json"):
		tx_catalog = JSON.parse_string(FileAccess.get_file_as_string(tx_dir + "vfx.json"))
		tx_geometry = _build_geometry(tx_catalog.attachments)
		tx_clips.clear()
		juese_slot_index = int(tx_catalog.get("juese_slot_index", -1))
	else:
		tx_catalog = {}
		tx_geometry = {}
		juese_slot_index = -1

	if _tx_back_root != null:
		_tx_back_root.scale = Vector2(tx_scale, tx_scale)
	if _tx_front_root != null:
		_tx_front_root.scale = Vector2(tx_scale, tx_scale)


func get_wait_bounds() -> Array:
	if char_catalog.is_empty():
		return [-200.0, 0.0, 200.0, 400.0]
	return char_catalog.get("wait_bounds", [-200.0, 0.0, 200.0, 400.0])


func is_idle_ready() -> bool:
	return current_clip == "wait_loading1"


func play_official_join() -> void:
	return_to_idle = true
	play_clip("join", false, false)


func play_official_born() -> void:
	return_to_idle = true
	play_clip("born", false, true)


func play_clip(clip_name: String, loop := true, show_tx := true) -> void:
	var path := char_dir + "Animations/" + clip_name + ".json"
	if not FileAccess.file_exists(path):
		push_error("[ShowcaseActor] Missing animation: " + path)
		return
	if not char_clips.has(clip_name):
		char_clips[clip_name] = JSON.parse_string(FileAccess.get_file_as_string(path))
	current_clip = clip_name
	char_anim = char_clips[clip_name]
	char_duration = float(char_anim.duration)
	char_clock = 0.0
	char_loop = loop
	char_paused = char_duration <= 0.0

	if show_tx and not tx_catalog.is_empty():
		_start_tx_idle()
	else:
		_stop_tx()
	_last_char_frame = -1
	_last_tx_frame = -1
	refresh_pose()


func _start_tx_idle() -> void:
	if tx_catalog.is_empty():
		return
	var path := tx_dir + "Animations/wait_loading1.json"
	if not FileAccess.file_exists(path):
		_stop_tx()
		return
	if not tx_clips.has("wait_loading1"):
		tx_clips["wait_loading1"] = JSON.parse_string(FileAccess.get_file_as_string(path))
	tx_anim = tx_clips["wait_loading1"]
	tx_duration = float(tx_anim.duration)
	tx_clock = 0.0
	tx_active = true
	if _tx_back_root != null:
		_tx_back_root.visible = true
	if _tx_front_root != null:
		_tx_front_root.visible = true


func _stop_tx() -> void:
	tx_active = false
	if _tx_back_root != null:
		_tx_back_root.visible = false
	if _tx_front_root != null:
		_tx_front_root.visible = false


func step_preview(seconds: float) -> void:
	_advance(seconds)


func _process(delta: float) -> void:
	if not visible or char_catalog.is_empty():
		return
	_advance(delta)


func _advance(delta: float) -> void:
	if not char_paused and not char_anim.is_empty() and char_duration > 0.0:
		char_clock += delta
		if char_clock >= char_duration:
			if char_loop:
				char_clock = fmod(char_clock, char_duration)
			else:
				var finished_clip := current_clip
				char_clock = char_duration
				char_paused = true
				sequence_finished.emit(finished_clip)
				if return_to_idle and finished_clip != "wait_loading1":
					play_clip("wait_loading1", true, true)
					return

	if tx_active and not tx_anim.is_empty() and tx_duration > 0.0:
		tx_clock = fmod(tx_clock + delta, tx_duration)

	var char_frame := maxi(0, int(floor(char_clock * POSE_FPS + 0.0001)))
	var tx_frame := maxi(0, int(floor(tx_clock * POSE_FPS + 0.0001))) if tx_active else -1
	if current_clip == _last_char_clip and char_frame == _last_char_frame and tx_active == _last_tx_active and tx_frame == _last_tx_frame:
		return
	refresh_pose()


func refresh_pose() -> void:
	if char_catalog.is_empty() or char_anim.is_empty():
		return
	var char_frame := maxi(0, int(floor(char_clock * POSE_FPS + 0.0001)))
	var tx_frame := maxi(0, int(floor(tx_clock * POSE_FPS + 0.0001))) if tx_active else -1
	if current_clip != _last_char_clip or char_frame != _last_char_frame:
		var char_draws := _evaluate_skeleton(char_catalog, char_anim, char_clock, char_children_map)
		frame_draws = char_draws
		_render_runs_to(_char_root, char_draws, char_geometry)
		_last_char_clip = current_clip
		_last_char_frame = char_frame

	if tx_active and not tx_catalog.is_empty() and not tx_anim.is_empty():
		if not _last_tx_active or tx_frame != _last_tx_frame:
			var empty_map: Array = []
			var tx_draws := _evaluate_skeleton(tx_catalog, tx_anim, tx_clock, empty_map)
			var back_draws: Array = []
			var front_draws: Array = []
			for d: Dictionary in tx_draws:
				var s_idx := int(d.slot_index)
				if juese_slot_index >= 0 and s_idx > juese_slot_index:
					front_draws.append(d)
				elif juese_slot_index >= 0 and s_idx < juese_slot_index:
					back_draws.append(d)
				elif juese_slot_index < 0:
					front_draws.append(d)
			_render_runs_to(_tx_back_root, back_draws, tx_geometry)
			_render_runs_to(_tx_front_root, front_draws, tx_geometry)
			_last_tx_frame = tx_frame
	_last_tx_active = tx_active


func _curve(curve: Variant, percent: float) -> float:
	if curve is float or curve is int:
		return 0.0 if int(curve) == 1 else percent
	var low := 0.0
	var high := 1.0
	for _i in 16:
		var t := (low + high) * 0.5
		var inverse := 1.0 - t
		var x: float = 3.0 * inverse * inverse * t * float(curve[0]) + 3.0 * inverse * t * t * float(curve[2]) + t * t * t
		if x < percent:
			low = t
		else:
			high = t
	var t := (low + high) * 0.5
	var inverse := 1.0 - t
	return 3.0 * inverse * inverse * t * float(curve[1]) + 3.0 * inverse * t * t * float(curve[3]) + t * t * t


func _sample(frames: Array, t: float, rotation := false) -> Variant:
	var before := -1
	for i in frames.size():
		if float(frames[i].time) > t + TIME_EPSILON:
			break
		before = i
	if before < 0:
		return null
	var previous: Dictionary = frames[before]
	if previous.has("attachment"):
		return previous.attachment
	if before == frames.size() - 1:
		return previous.value
	var following: Dictionary = frames[before + 1]
	var percent: float = clampf((t - float(previous.time)) / (float(following.time) - float(previous.time)), 0.0, 1.0)
	percent = _curve(previous.get("curve", 0), percent)
	var value: Array = previous.value.duplicate()
	for i in value.size():
		var difference: float = float(following.value[i]) - float(previous.value[i])
		if rotation:
			difference = fposmod(difference + 180.0, 360.0) - 180.0
		value[i] = float(previous.value[i]) + difference * percent
	return value


func _sample_ik(frames: Array, t: float) -> Dictionary:
	var before := -1
	for i in frames.size():
		if float(frames[i].time) > t + TIME_EPSILON:
			break
		before = i
	if before < 0:
		return {}
	var prev: Dictionary = frames[before]
	if before == frames.size() - 1:
		return {"mix": float(prev.mix), "bend": int(prev.bend)}
	var next: Dictionary = frames[before + 1]
	var percent: float = clampf((t - float(prev.time)) / (float(next.time) - float(prev.time)), 0.0, 1.0)
	percent = _curve(prev.get("curve", 0), percent)
	var mix_val: float = float(prev.mix) + (float(next.mix) - float(prev.mix)) * percent
	return {"mix": mix_val, "bend": int(prev.bend)}


func _order(slot_count: int, offsets: Array) -> Array:
	var order: Array = []
	order.resize(slot_count)
	order.fill(-1)
	var unchanged: Array = []
	var original := 0
	for pair: Array in offsets:
		while original < int(pair[0]):
			unchanged.append(original)
			original += 1
		order[original + int(pair[1])] = original
		original += 1
	while original < slot_count:
		unchanged.append(original)
		original += 1
	for i in range(slot_count - 1, -1, -1):
		if order[i] == -1:
			order[i] = unchanged.pop_back()
	return order


func _compute_world_bone(tf: Array, bone: Dictionary, matrices: Array[Transform2D]) -> Transform2D:
	var rot := float(tf[0])
	var x := float(tf[1])
	var y := float(tf[2])
	var sx := float(tf[3])
	var sy := float(tf[4])
	var shx := float(tf[5])
	var shy := float(tf[6])
	var x_angle := deg_to_rad(rot + shx)
	var y_angle := deg_to_rad(rot + 90.0 + shy)
	var la := cos(x_angle) * sx
	var lc := sin(x_angle) * sx
	var lb := cos(y_angle) * sy
	var ld := sin(y_angle) * sy
	var matrix := Transform2D(Vector2(la, lc), Vector2(lb, ld), Vector2(x, y))
	if bone.parent == null:
		return matrix

	var parent: Transform2D = matrices[int(bone.parent)]
	var mode := int(bone.mode)
	var wx := parent.x.x * x + parent.y.x * y + parent.origin.x
	var wy := parent.x.y * x + parent.y.y * y + parent.origin.y
	if mode == 0:
		return parent * matrix
	if mode == 1:
		matrix.origin = Vector2(wx, wy)
		return matrix

	var pa := parent.x.x
	var pb := parent.y.x
	var pc := parent.x.y
	var pd := parent.y.y
	if mode == 2:
		var s := pa * pa + pc * pc
		var ry := 0.0
		if s > 0.0001:
			var prx := absf(pa * pd - pb * pc) / s
			pb = pc * prx
			pd = pa * prx
			ry = rad_to_deg(atan2(pc, pa))
		else:
			pa = 0.0
			pc = 0.0
			ry = 90.0 - rad_to_deg(atan2(pd, pb))
		var rx := deg_to_rad(rot + shx - ry)
		var ry_rad := deg_to_rad(rot + 90.0 + shy - ry)
		la = cos(rx) * sx
		lc = sin(rx) * sx
		lb = cos(ry_rad) * sy
		ld = sin(ry_rad) * sy
		return Transform2D(
			Vector2(pa * la - pb * lc, pc * la + pd * lc),
			Vector2(pa * lb - pb * ld, pc * lb + pd * ld),
			Vector2(wx, wy)
		)

	# Spine 3.5 mode 3 = NoScale, mode 4 = NoScaleOrReflection
	var det := pa * pd - pb * pc
	var r_rad := deg_to_rad(rot)
	var cos_r := cos(r_rad)
	var sin_r := sin(r_rad)
	var za := pa * cos_r + pb * sin_r
	var zc := pc * cos_r + pd * sin_r
	var len_z := sqrt(za * za + zc * zc)
	if len_z > 0.00001:
		len_z = 1.0 / len_z
	else:
		za = 0.0
		zc = 0.0
		len_z = 1.0
	za *= len_z
	zc *= len_z
	var pi := atan2(zc, za) + PI * 0.5
	var zb := cos(pi)
	var zd := sin(pi)
	if det < 0.0:
		zb = -zb
		zd = -zd
	var shx_r := deg_to_rad(shx)
	var shy_r := deg_to_rad(90.0 + shy)
	var s_a := cos(shx_r) * sx
	var s_c := sin(shx_r) * sx
	var s_b := cos(shy_r) * sy
	var s_d := sin(shy_r) * sy
	if mode == 4 and det < 0.0:
		zb = -zb
		zd = -zd
	return Transform2D(
		Vector2(za * s_a + zb * s_c, zc * s_a + zd * s_c),
		Vector2(za * s_b + zb * s_d, zc * s_b + zd * s_d),
		Vector2(wx, wy)
	)


func _recompute_subtree(bone_idx: int, transforms: Array, bones: Array, matrices: Array[Transform2D], children_map: Array) -> void:
	matrices[bone_idx] = _compute_world_bone(transforms[bone_idx], bones[bone_idx], matrices)
	if bone_idx < children_map.size():
		for child_idx: int in children_map[bone_idx]:
			_recompute_subtree(child_idx, transforms, bones, matrices, children_map)


func _update_bone_applied(bone_idx: int, tf: Array, mat: Transform2D, dx: float, dy: float, rot_rad: float, sx: float, sy: float, shx: float) -> void:
	tf[0] = rad_to_deg(rot_rad)
	tf[1] = dx
	tf[2] = dy
	tf[3] = sx
	tf[4] = sy
	tf[5] = rad_to_deg(shx)


func _apply_ik_2bone(parent_idx: int, child_idx: int, target_pos: Vector2, bend_dir: int, mix: float, transforms: Array, bones: Array, matrices: Array[Transform2D], children_map: Array) -> void:
	if mix <= 0.0:
		return
	var pm: Transform2D = matrices[parent_idx]
	var cm: Transform2D = matrices[child_idx]
	var p_tf: Array = transforms[parent_idx]
	var c_tf: Array = transforms[child_idx]

	var px := pm.origin.x
	var py := pm.origin.y
	var cx := cm.origin.x
	var cy := cm.origin.y

	var csx := sqrt(cm.x.x * cm.x.x + cm.x.y * cm.x.y)
	var id := 1 if (pm.x.x * pm.y.y - pm.y.x * pm.x.y) >= 0.0 else -1
	var b := float(bend_dir) * float(id)

	var p_parent: Variant = bones[parent_idx].parent
	var tx_local := target_pos.x
	var ty_local := target_pos.y
	if p_parent != null:
		var ppm: Transform2D = matrices[int(p_parent)]
		var inv := ppm.affine_inverse()
		var local_p := inv * Vector2(px, py)
		var local_c := inv * Vector2(cx, cy)
		var local_t := inv * target_pos
		px = local_p.x; py = local_p.y
		cx = local_c.x; cy = local_c.y
		tx_local = local_t.x; ty_local = local_t.y

	var l1 := sqrt((cx - px) * (cx - px) + (cy - py) * (cy - py))
	var child_len := float(bones[child_idx].transform[7])
	var l2 := child_len * csx
	var dx := tx_local - px
	var dy := ty_local - py
	var dd := dx * dx + dy * dy
	if l1 < 0.0001 or l2 < 0.0001:
		return

	var u := (l1 * l1 + dd - l2 * l2) / (2.0 * l1 * sqrt(maxf(dd, 0.000001)))
	var v := (l1 * l1 + l2 * l2 - dd) / (2.0 * l1 * l2)
	var target_a := atan2(dy, dx)
	var r1: float
	var r2: float
	if u < -1.0 or u > 1.0 or v < -1.0 or v > 1.0:
		if sqrt(dd) >= l1 + l2:
			r1 = target_a
			r2 = 0.0
		else:
			r1 = target_a
			r2 = PI * b
	else:
		var cos_a := clampf((l1 * l1 + l2 * l2 - dd) / (2.0 * l1 * l2), -1.0, 1.0)
		var cos_b := clampf((l1 * l1 + dd - l2 * l2) / (2.0 * l1 * sqrt(maxf(dd, 0.000001))), -1.0, 1.0)
		r1 = target_a - acos(cos_b) * b
		r2 = (PI - acos(cos_a)) * b

	var c_offset_angle := atan2(float(c_tf[2]), float(c_tf[1]))
	r1 -= c_offset_angle

	var cur_r1 := atan2(pm.x.y, pm.x.x)
	if p_parent != null:
		var ppm2: Transform2D = matrices[int(p_parent)]
		var pm_in_p := ppm2.affine_inverse() * pm
		cur_r1 = atan2(pm_in_p.x.y, pm_in_p.x.x)
	var cur_r2 := deg_to_rad(float(c_tf[0]))

	var diff1 := fposmod(r1 - cur_r1 + PI, TAU) - PI
	var diff2 := fposmod(r2 - cur_r2 + PI, TAU) - PI

	p_tf[0] = float(p_tf[0]) + rad_to_deg(diff1) * mix
	c_tf[0] = float(c_tf[0]) + rad_to_deg(diff2) * mix

	_recompute_subtree(parent_idx, transforms, bones, matrices, children_map)


func _evaluate_skeleton(cat: Dictionary, anim: Dictionary, t: float, children_map: Array) -> Array:
	var skeleton: Dictionary = cat.skeleton
	var bones: Array = skeleton.bones
	var transforms: Array = []
	for bone: Dictionary in bones:
		transforms.append(bone.transform.duplicate())

	for timeline: Dictionary in anim.bones:
		var kind := int(timeline.type)
		var value: Variant = _sample(timeline.frames, t, kind == 0)
		if value == null:
			continue
		var tf: Array = transforms[int(timeline.bone)]
		match kind:
			0: tf[0] = float(tf[0]) + float(value[0])
			1:
				tf[1] = float(tf[1]) + float(value[0])
				tf[2] = float(tf[2]) + float(value[1])
			2:
				tf[3] = float(tf[3]) * float(value[0])
				tf[4] = float(tf[4]) * float(value[1])
			3:
				tf[5] = float(tf[5]) + float(value[0])
				tf[6] = float(tf[6]) + float(value[1])

	var matrices: Array[Transform2D] = []
	for i in transforms.size():
		matrices.append(_compute_world_bone(transforms[i], bones[i], matrices))

	# Apply Spine 2-bone IK constraints if present
	var ik_defs: Array = skeleton.constraints.get("ik", [])
	if not ik_defs.is_empty():
		var ik_states: Dictionary = {}
		for ik_idx in ik_defs.size():
			var d: Dictionary = ik_defs[ik_idx]
			ik_states[ik_idx] = {"mix": float(d.mix), "bend": int(d.bend)}
		for tl: Dictionary in anim.get("ik", []):
			var st := _sample_ik(tl.frames, t)
			if not st.is_empty():
				ik_states[int(tl.ik)] = st
		var ordered_ik := []
		for ik_idx in ik_defs.size():
			ordered_ik.append({"idx": ik_idx, "order": int(ik_defs[ik_idx].order), "def": ik_defs[ik_idx]})
		ordered_ik.sort_custom(func(a, b): return a.order < b.order)
		for entry in ordered_ik:
			var idx: int = int(entry.idx)
			var ik_def: Dictionary = entry.def
			var ik_bones: Array = ik_def.bones
			var st: Dictionary = ik_states[idx]
			if ik_bones.size() == 2:
				var target_pos: Vector2 = matrices[int(ik_def.target)].origin
				_apply_ik_2bone(
					int(ik_bones[0]),
					int(ik_bones[1]),
					target_pos,
					int(st.bend),
					float(st.mix),
					transforms,
					bones,
					matrices,
					children_map
				)

	var skel_slots: Array = skeleton.slots
	var slot_cnt := skel_slots.size()
	var slot_att: Array = []
	var slot_col: Array[Color] = []
	var slot_blend := PackedInt32Array()
	slot_att.resize(slot_cnt)
	slot_col.resize(slot_cnt)
	slot_blend.resize(slot_cnt)
	for i in slot_cnt:
		var s: Dictionary = skel_slots[i]
		slot_att[i] = s.attachment
		slot_col[i] = Color(str(s.color))
		slot_blend[i] = int(s.get("blend", 0))
	for timeline: Dictionary in anim.slots:
		if timeline.frames.is_empty() or float(timeline.frames[0].time) > t + TIME_EPSILON:
			continue
		var value: Variant = _sample(timeline.frames, t)
		var sidx := int(timeline.slot)
		if int(timeline.type) == 0:
			slot_att[sidx] = value
		else:
			slot_col[sidx] = Color(float(value[0]) / 255.0, float(value[1]) / 255.0, float(value[2]) / 255.0, float(value[3]) / 255.0)

	var order: Array = range(slot_cnt)
	for frame: Dictionary in anim.draw_order:
		if float(frame.time) > t + TIME_EPSILON:
			break
		order = _order(slot_cnt, frame.offsets)

	var deforms: Dictionary = {}
	for timeline: Dictionary in anim.get("deforms", []):
		var value: Variant = _sample(timeline.frames, t)
		if value != null:
			deforms[timeline.key] = value

	var draws: Array = []
	for index: int in order:
		var att_val: Variant = slot_att[index]
		if att_val == null or str(att_val).is_empty():
			continue
		var key := str(index) + ":" + str(att_val)
		if not cat.attachments.has(key):
			continue
		var item: Dictionary = cat.attachments[key]
		var tint := slot_col[index] * Color(item.color)
		if tint.a <= 0.0:
			continue
		if not textures.has(item.texture):
			var image := Image.new()
			var err := image.load_png_from_buffer(FileAccess.get_file_as_bytes(item.texture))
			if err != OK:
				continue
			textures[item.texture] = ImageTexture.create_from_image(image)
		var points := PackedVector2Array()
		var deform: Array = deforms.get(key, [])
		for group: Array in item.influences:
			var point := Vector2.ZERO
			for influence: Array in group:
				var local := Vector2(float(influence[1]), float(influence[2]))
				var offset := int(influence[4])
				if not deform.is_empty() and offset >= 0 and offset + 1 < deform.size():
					local += Vector2(float(deform[offset]), float(deform[offset + 1]))
				point += (matrices[int(influence[0])] * local) * float(influence[3])
			point = Vector2(point.x, -point.y)
			points.append(point)
		draws.append({
			"key": key,
			"slot_index": index,
			"points": points,
			"color": tint,
			"texture": textures[item.texture],
			"blend": slot_blend[index],
		})
	return draws


func _render_runs_to(parent: Node2D, draws: Array, geom: Dictionary) -> void:
	if parent == null:
		return
	var runs: Array = []
	for part: Dictionary in draws:
		var b: int = int(part.blend)
		if runs.is_empty() or runs[-1].blend != b:
			runs.append({"blend": b, "draws": [part]})
		else:
			runs[-1].draws.append(part)
	var existing: Array = parent.get_children()
	for i in runs.size():
		var layer: _ShowcaseBatchLayer
		if i < existing.size() and existing[i] is _ShowcaseBatchLayer:
			layer = existing[i]
		else:
			layer = _ShowcaseBatchLayer.new()
			layer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
			parent.add_child(layer)
		layer.visible = true
		layer.material = additive_material if int(runs[i].blend) == 1 else normal_material
		layer.geometry = geom
		layer.draws = runs[i].draws
		layer.queue_redraw()
	for i in range(runs.size(), existing.size()):
		if existing[i] is _ShowcaseBatchLayer:
			existing[i].visible = false


class _ShowcaseBatchLayer extends Node2D:
	var geometry: Dictionary = {}
	var draws: Array = []

	func _draw() -> void:
		for part: Dictionary in draws:
			var shape: Dictionary = geometry[part.key]
			RenderingServer.canvas_item_add_triangle_array(
				get_canvas_item(),
				shape.indices,
				part.points,
				PackedColorArray([part.color]),
				shape.uv,
				PackedInt32Array(),
				PackedFloat32Array(),
				part.texture.get_rid()
			)
