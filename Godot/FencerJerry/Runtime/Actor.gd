extends Node2D

signal pose_changed
signal animation_finished(name: String)

const PolishRigScript = preload("res://Shared/ActorPolishRig.gd")
const ASSETS := "res://FencerJerry/Assets/"
const TIME_EPSILON := 1e-12
const POSE_FPS := 30.0
const POSE_CACHE_MAX := 420

static var catalog: Dictionary = {}
static var geometry: Dictionary = {}
static var clips: Dictionary = {}
static var textures: Dictionary = {}
static var pose_cache: Dictionary = {}
static var pose_cache_order: Array[String] = []
static var _warm_cursors: Dictionary = {}

# Precomputed flat skeleton & attachment data (populated once in load_catalog)
static var _bone_count := 0
static var _bone_parents: PackedInt32Array = PackedInt32Array()
static var _bone_modes: PackedInt32Array = PackedInt32Array()
static var _bone_base_tf: Array = []
static var _tx_guadian_idx := -1
static var _origin_x := 0.0
static var _origin_y := 0.0
static var _slot_count := 0
static var _slot_default_att: Array = []
static var _slot_default_col: Array[Color] = []
static var _default_order: Array = []
static var _att_colors: Dictionary = {}

# Reusable scratch buffers for single-frame evaluation (main thread only)
static var _scratch_tf: Array = []
static var _scratch_matrices: Array[Transform2D] = []
static var _scratch_slot_att: Array = []
static var _scratch_slot_col: Array[Color] = []

var bindings: Dictionary = {}
var animation: Dictionary = {}
var current_clip := ""
var clock := 0.0
var duration := 0.0
var clip_start := 0.0
var clip_end := -1.0
var speed := 1.0
var paused := false
var looping := true
var return_to_idle := false
var show_bones := false
var frame_draws: Array = []
var matrices: Array[Transform2D] = []
var bounds := Rect2()
var update_usec := 0
var missing: Array[String] = []
var polish_rig: CanvasGroup
var polish_enabled := true

var _last_pose_clip := ""
var _last_pose_frame := -1
var _cached_tx_tf := Transform2D.IDENTITY
var _has_cached_tx_tf := false


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	polish_rig = PolishRigScript.new()
	polish_rig.name = "ActorPolishRig"
	add_child(polish_rig)
	move_child(polish_rig, 0)
	polish_rig.setup(self, false, 160.0)
	polish_rig.set_polish_enabled(polish_enabled)
	load_catalog()
	bindings = JSON.parse_string(FileAccess.get_file_as_string(ASSETS + "bindings.json"))
	play(str(catalog.get("idle_clip", "jerry_idle")), true)


func set_polish_enabled(enabled: bool) -> void:
	polish_enabled = enabled
	if polish_rig != null:
		polish_rig.set_polish_enabled(enabled)


func trigger_hit_flash(peak := 0.76, flash_dur := 0.11) -> void:
	if polish_rig != null:
		polish_rig.trigger_hit_flash(peak, flash_dur)


func trigger_parry_glint(peak := 0.85, glint_dur := 0.18) -> void:
	if polish_rig != null:
		polish_rig.trigger_parry_glint(peak, glint_dur)


func clear_polish_transients() -> void:
	if polish_rig != null:
		polish_rig.clear_transients()


func step_polish(delta: float) -> void:
	if polish_rig != null:
		polish_rig.step_visuals(delta)


func set_polish_time(abs_time: float, freeze_updates := true) -> void:
	if polish_rig != null:
		polish_rig.set_frozen(freeze_updates)
		polish_rig.set_cycle_time(abs_time)


static func load_catalog(pre_parsed: Variant = null) -> void:
	if not catalog.is_empty():
		return
	catalog = pre_parsed if (pre_parsed is Dictionary and not pre_parsed.is_empty()) else JSON.parse_string(FileAccess.get_file_as_string(ASSETS + "actor.json"))
	for key: String in catalog.attachments:
		var item: Dictionary = catalog.attachments[key]
		var uv := PackedVector2Array()
		var uvs: Array = item.uvs
		uv.resize(uvs.size() >> 1)
		for i in uv.size():
			uv[i] = Vector2(float(uvs[i * 2]), float(uvs[i * 2 + 1]))
		geometry[key] = {"uv": uv, "indices": PackedInt32Array(item.triangles)}
		_att_colors[key] = Color(item.color)

	var origin: Array = catalog.get("origin", [0.0, 0.0])
	_origin_x = float(origin[0])
	_origin_y = float(origin[1])

	var skel: Dictionary = catalog.skeleton
	var bones: Array = skel.bones
	_bone_count = bones.size()
	_bone_parents.resize(_bone_count)
	_bone_modes.resize(_bone_count)
	_bone_base_tf.clear()
	_scratch_tf.clear()
	_tx_guadian_idx = -1
	for i in _bone_count:
		var b: Dictionary = bones[i]
		if str(b.name) == "tx_guadian_1":
			_tx_guadian_idx = i
		_bone_parents[i] = -1 if b.parent == null else int(b.parent)
		_bone_modes[i] = int(b.mode)
		var bt: Array = b.transform
		var ftf := [float(bt[0]), float(bt[1]), float(bt[2]), float(bt[3]), float(bt[4]), float(bt[5]), float(bt[6])]
		_bone_base_tf.append(ftf)
		_scratch_tf.append(ftf.duplicate())
	_scratch_matrices.resize(_bone_count)

	var slots: Array = skel.slots
	_slot_count = slots.size()
	_slot_default_att.resize(_slot_count)
	_slot_default_col.resize(_slot_count)
	_scratch_slot_att.resize(_slot_count)
	_scratch_slot_col.resize(_slot_count)
	_default_order = range(_slot_count)
	for i in _slot_count:
		var sl: Dictionary = slots[i]
		_slot_default_att[i] = sl.attachment
		_slot_default_col[i] = Color(str(sl.color))


static func preload_clip(clip_name: String, data: Dictionary) -> void:
	if not clips.has(clip_name) and not data.is_empty():
		clips[clip_name] = data


static func preload_texture_from_image(res_path: String, img: Image) -> void:
	if not textures.has(res_path) and img != null:
		textures[res_path] = ImageTexture.create_from_image(img)


static func _get_clip(name: String) -> Dictionary:
	if clips.has(name):
		return clips[name]
	var path := ASSETS + "Animations/" + name + ".json"
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		clips[name] = parsed
		return parsed
	return {}


static func warm_clip_poses(clip_name: String, time_budget_usec := 1500) -> bool:
	load_catalog()
	var anim := _get_clip(clip_name)
	if anim.is_empty():
		return true
	var dur := float(anim.get("duration", 0.0))
	var total_frames := maxi(1, int(ceil(dur * POSE_FPS)))
	var next_idx := int(_warm_cursors.get(clip_name, 0))
	var start_usec := Time.get_ticks_usec()
	while next_idx < total_frames:
		var key := clip_name + "#" + str(next_idx)
		if not pose_cache.has(key):
			var sample_t := minf(float(next_idx) / POSE_FPS, dur)
			_evaluate_and_cache(anim, clip_name, next_idx, sample_t, true)
		next_idx += 1
		if Time.get_ticks_usec() - start_usec >= time_budget_usec:
			break
	_warm_cursors[clip_name] = next_idx
	return next_idx >= total_frames


func play(name: String, repeat := false) -> void:
	play_range(name, 0.0, -1.0, repeat)


func play_range(name: String, start_time := 0.0, end_time := -1.0, repeat := false) -> void:
	var loaded := _get_clip(name)
	if loaded.is_empty():
		push_error("Animation missing: " + name)
		return
	current_clip = name
	animation = loaded
	duration = float(animation.duration)
	clip_start = clampf(start_time, 0.0, duration)
	clip_end = -1.0 if end_time < 0.0 else clampf(end_time, clip_start, duration)
	clock = clip_start
	looping = repeat
	_last_pose_frame = -1
	var end_t := duration if clip_end < 0.0 else minf(clip_end, duration)
	paused = (end_t - clip_start) <= 0.0
	refresh_pose(clip_start > 0.0)


func request_action(action: String) -> void:
	if bindings.has(action):
		var binding: Dictionary = bindings[action]
		play(binding.clip, binding.get("loop", false))


func set_paused(value: bool) -> void:
	paused = value
	pose_changed.emit()


func seek(time: float) -> void:
	clock = clampf(time, 0, duration)
	_last_pose_frame = -1
	refresh_pose(true)


func step_frame(direction: int) -> void:
	paused = true
	seek(clock + direction / 30.0)


func _process(delta: float) -> void:
	var end_t := duration if clip_end < 0.0 else minf(clip_end, duration)
	var span := end_t - clip_start
	if paused or animation.is_empty() or span <= 0.0:
		return
	clock += delta * speed
	if clock >= end_t:
		if looping:
			clock = clip_start + fmod(clock - clip_start, span)
			if clip_start > 0.0 or clip_end >= 0.0:
				_last_pose_frame = -1
		else:
			clock = end_t
			paused = true
			_last_pose_frame = -1
			animation_finished.emit(current_clip)
			if return_to_idle and current_clip != str(catalog.get("idle_clip", "jerry_idle")):
				request_action("idle")
				return
			refresh_pose(true)
			return
	if not show_bones:
		var frame_idx := maxi(0, int(floor(clock * POSE_FPS + 0.0001)))
		if current_clip == _last_pose_clip and frame_idx == _last_pose_frame:
			return
	refresh_pose()


static func _curve_at(curve: Variant, percent: float) -> float:
	if curve is float or curve is int:
		return 0.0 if int(curve) == 1 else percent
	var c0 := float(curve[0])
	var c1 := float(curve[1])
	var c2 := float(curve[2])
	var c3 := float(curve[3])
	var low := 0.0
	var high := 1.0
	for _i in 12:
		var t := (low + high) * 0.5
		var inv := 1.0 - t
		var x: float = 3.0 * inv * inv * t * c0 + 3.0 * inv * t * t * c2 + t * t * t
		if x < percent:
			low = t
		else:
			high = t
	var t := (low + high) * 0.5
	var inv := 1.0 - t
	return 3.0 * inv * inv * t * c1 + 3.0 * inv * t * t * c3 + t * t * t


static func _sample_at(frames: Array, t_sample: float, rotation := false) -> Variant:
	var n := frames.size()
	var before := -1
	if n > 8:
		var lo := 0
		var hi := n - 1
		var limit := t_sample + TIME_EPSILON
		while lo <= hi:
			var mid := (lo + hi) >> 1
			if float(frames[mid].time) <= limit:
				before = mid
				lo = mid + 1
			else:
				hi = mid - 1
	else:
		var limit := t_sample + TIME_EPSILON
		for i in n:
			if float(frames[i].time) > limit:
				break
			before = i
	if before < 0:
		return null
	var previous: Dictionary = frames[before]
	if previous.has("attachment"):
		return previous.attachment
	if before == n - 1:
		return previous.value
	var following: Dictionary = frames[before + 1]
	var prev_v: Array = previous.value
	var next_v: Array = following.value
	var dt := float(following.time) - float(previous.time)
	var percent := clampf((t_sample - float(previous.time)) / dt, 0.0, 1.0) if dt > 0.0 else 0.0
	percent = _curve_at(previous.get("curve", 0), percent)
	var value: Array = prev_v.duplicate()
	for i in value.size():
		var difference := float(next_v[i]) - float(prev_v[i])
		if rotation:
			difference = fposmod(difference + 180.0, 360.0) - 180.0
		value[i] = float(prev_v[i]) + difference * percent
	return value


static func _order_for(offsets: Array) -> Array:
	var count := _slot_count
	var order: Array = []
	order.resize(count)
	order.fill(-1)
	var unchanged: Array = []
	var original := 0
	for pair: Array in offsets:
		var target := int(pair[0])
		while original < target:
			unchanged.append(original)
			original += 1
		order[original + int(pair[1])] = original
		original += 1
	while original < count:
		unchanged.append(original)
		original += 1
	for i in range(count - 1, -1, -1):
		if order[i] == -1:
			order[i] = unchanged.pop_back()
	return order


static func _evaluate_and_cache(anim: Dictionary, clip_name: String, frame_idx: int, sample_t: float, record_cache := true) -> Dictionary:
	for i in _bone_count:
		var src: Array = _bone_base_tf[i]
		var dst: Array = _scratch_tf[i]
		dst[0] = src[0]; dst[1] = src[1]; dst[2] = src[2]
		dst[3] = src[3]; dst[4] = src[4]; dst[5] = src[5]; dst[6] = src[6]

	for timeline: Dictionary in anim.bones:
		var kind := int(timeline.type)
		var value: Variant = _sample_at(timeline.frames, sample_t, kind == 0)
		if value == null:
			continue
		var tf: Array = _scratch_tf[int(timeline.bone)]
		match kind:
			0: tf[0] += float(value[0])
			1:
				tf[1] += float(value[0])
				tf[2] += float(value[1])
			2:
				tf[3] *= float(value[0])
				tf[4] *= float(value[1])
			3:
				tf[5] += float(value[0])
				tf[6] += float(value[1])

	for i in _bone_count:
		var t: Array = _scratch_tf[i]
		var rot := float(t[0])
		var x_angle := deg_to_rad(rot + float(t[5]))
		var y_angle := deg_to_rad(rot + 90.0 + float(t[6]))
		var matrix := Transform2D(
			Vector2(cos(x_angle), sin(x_angle)) * float(t[3]),
			Vector2(cos(y_angle), sin(y_angle)) * float(t[4]),
			Vector2(float(t[1]), float(t[2]))
		)
		var parent_idx := _bone_parents[i]
		if parent_idx >= 0:
			var parent: Transform2D = _scratch_matrices[parent_idx]
			var mode := _bone_modes[i]
			if mode == 0:
				matrix = parent * matrix
			elif mode == 1:
				matrix.origin = parent * matrix.origin
			elif mode == 2:
				var pa := parent.x.x
				var pc := parent.x.y
				var pb := parent.y.x
				var pd := parent.y.y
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
				var rx := deg_to_rad(rot + float(t[5]) - ry)
				var ry_rad := deg_to_rad(rot + 90.0 + float(t[6]) - ry)
				var la := cos(rx) * float(t[3])
				var lb := cos(ry_rad) * float(t[4])
				var lc := sin(rx) * float(t[3])
				var ld := sin(ry_rad) * float(t[4])
				matrix = Transform2D(
					Vector2(pa * la - pb * lc, pc * la + pd * lc),
					Vector2(pa * lb - pb * ld, pc * lb + pd * ld),
					parent * Vector2(float(t[1]), float(t[2]))
				)
		_scratch_matrices[i] = matrix

	for i in _slot_count:
		_scratch_slot_att[i] = _slot_default_att[i]
		_scratch_slot_col[i] = _slot_default_col[i]

	var limit := sample_t + TIME_EPSILON
	for timeline: Dictionary in anim.slots:
		var frames: Array = timeline.frames
		if frames.is_empty() or float(frames[0].time) > limit:
			continue
		var value: Variant = _sample_at(frames, sample_t)
		var sidx := int(timeline.slot)
		if int(timeline.type) == 0:
			_scratch_slot_att[sidx] = value
		else:
			_scratch_slot_col[sidx] = Color(float(value[0]) / 255.0, float(value[1]) / 255.0, float(value[2]) / 255.0, float(value[3]) / 255.0)

	var order: Array = _default_order
	for frame: Dictionary in anim.draw_order:
		if float(frame.time) > limit:
			break
		order = _order_for(frame.offsets)

	var deforms: Dictionary = {}
	for timeline: Dictionary in anim.deforms:
		var value: Variant = _sample_at(timeline.frames, sample_t)
		if value != null:
			deforms[timeline.key] = value

	var new_draws: Array = []
	var new_missing: Array[String] = []
	var new_bounds := Rect2()
	var initialized := false
	var atts: Dictionary = catalog.attachments

	for index: int in order:
		var att_val: Variant = _scratch_slot_att[index]
		if att_val == null:
			continue
		var att_str := str(att_val)
		if att_str.is_empty():
			continue
		var key := str(index) + ":" + att_str
		if not atts.has(key):
			new_missing.append(key)
			continue
		var item: Dictionary = atts[key]
		var tint: Color = _scratch_slot_col[index] * _att_colors[key]
		if tint.a <= 0.0:
			continue
		var tex_path: String = item.texture
		if not textures.has(tex_path):
			var image := Image.new()
			var error := image.load_png_from_buffer(FileAccess.get_file_as_bytes(tex_path))
			if error != OK:
				push_error("Texture could not load: " + str(tex_path))
				continue
			textures[tex_path] = ImageTexture.create_from_image(image)
		var tex: Texture2D = textures[tex_path]
		var influences_list: Array = item.influences
		var points := PackedVector2Array()
		points.resize(influences_list.size())
		var deform: Array = deforms.get(key, [])
		var has_deform := not deform.is_empty()
		for gi in influences_list.size():
			var group: Array = influences_list[gi]
			var px := 0.0
			var py := 0.0
			for influence: Array in group:
				var lx := float(influence[1])
				var ly := float(influence[2])
				if has_deform:
					var offset := int(influence[4])
					if offset >= 0:
						lx += float(deform[offset])
						ly += float(deform[offset + 1])
				var m: Transform2D = _scratch_matrices[int(influence[0])]
				var w := float(influence[3])
				px += (m.x.x * lx + m.y.x * ly + m.origin.x) * w
				py += (m.x.y * lx + m.y.y * ly + m.origin.y) * w
			var pt := Vector2(px - _origin_x, _origin_y - py)
			points[gi] = pt
			if not initialized:
				new_bounds = Rect2(pt, Vector2.ZERO)
				initialized = true
			else:
				new_bounds = new_bounds.expand(pt)
		new_draws.append({"key": key, "points": points, "color": tint, "texture": tex})

	var tx_tf := Transform2D(0.0, Vector2(-_origin_x, _origin_y))
	if _tx_guadian_idx >= 0:
		var gm: Transform2D = _scratch_matrices[_tx_guadian_idx]
		tx_tf = Transform2D(
			Vector2(gm.x.x, -gm.x.y),
			Vector2(-gm.y.x, gm.y.y),
			Vector2(gm.origin.x - _origin_x, _origin_y - gm.origin.y)
		)

	var entry := {"draws": new_draws, "missing": new_missing, "bounds": new_bounds, "tx_tf": tx_tf}
	if record_cache:
		var cache_key := clip_name + "#" + str(frame_idx)
		if not pose_cache.has(cache_key):
			pose_cache_order.append(cache_key)
			while pose_cache_order.size() > POSE_CACHE_MAX:
				var evict: String = pose_cache_order.pop_front()
				pose_cache.erase(evict)
		pose_cache[cache_key] = entry
	return entry


func refresh_pose(exact := false) -> void:
	if animation.is_empty():
		return
	var started := Time.get_ticks_usec()
	var end_t := duration if clip_end < 0.0 else minf(clip_end, duration)
	var frame_idx := maxi(0, int(floor(clock * POSE_FPS + 0.0001)))
	var quantized_t := minf(float(frame_idx) / POSE_FPS, duration)
	var out_of_range := quantized_t < clip_start - TIME_EPSILON or quantized_t > end_t + TIME_EPSILON
	var at_end := clock >= end_t - TIME_EPSILON and absf(clock - quantized_t) > 0.0005
	var use_exact := exact or show_bones or out_of_range or at_end
	var cache_key := current_clip + "#" + str(frame_idx)
	var cached: Dictionary = {}
	if not use_exact and pose_cache.has(cache_key):
		cached = pose_cache[cache_key]
	else:
		var sample_t := clock if use_exact else quantized_t
		cached = _evaluate_and_cache(animation, current_clip, frame_idx, sample_t, not use_exact)
		if show_bones:
			matrices = _scratch_matrices.duplicate()

	frame_draws = cached.draws
	missing = cached.missing
	bounds = cached.bounds
	_cached_tx_tf = cached.tx_tf
	_has_cached_tx_tf = true
	_last_pose_clip = current_clip
	_last_pose_frame = frame_idx

	update_usec = Time.get_ticks_usec() - started
	if polish_rig != null:
		polish_rig.request_redraw()
	if show_bones:
		queue_redraw()
	pose_changed.emit()


func get_bone_local_transform(bone_name: String) -> Transform2D:
	if _has_cached_tx_tf and bone_name == "tx_guadian_1":
		return _cached_tx_tf
	if not catalog.is_empty() and not matrices.is_empty():
		var bones: Array = catalog.skeleton.bones
		for i in bones.size():
			if str(bones[i].name) == bone_name and i < matrices.size():
				var m: Transform2D = matrices[i]
				return Transform2D(
					Vector2(m.x.x, -m.x.y),
					Vector2(-m.y.x, m.y.y),
					Vector2(m.origin.x - _origin_x, _origin_y - m.origin.y)
				)
	return Transform2D(0.0, get_actor_origin_local())


func get_actor_origin_local() -> Vector2:
	if catalog.is_empty():
		return Vector2.ZERO
	return Vector2(-_origin_x, _origin_y)


func _draw() -> void:
	if show_bones:
		for matrix: Transform2D in matrices:
			draw_circle(Vector2(matrix.origin.x - _origin_x, _origin_y - matrix.origin.y), 1.4, Color("55dac3"))
