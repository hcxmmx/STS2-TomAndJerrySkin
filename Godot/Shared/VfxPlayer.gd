extends Node2D

const TIME_EPSILON := 1e-12
const POSE_FPS := 30.0
const POSE_CACHE_MAX := 360

static var bundles: Dictionary = {}
static var textures: Dictionary = {}
static var pose_cache: Dictionary = {}
static var pose_cache_order: Array[String] = []
static var normal_material: ShaderMaterial
static var additive_material: ShaderMaterial

var current_bundle := ""
var catalog: Dictionary = {}
var geometry: Dictionary = {}
var clips: Dictionary = {}
var _bundle_entry: Dictionary = {}
var animation: Dictionary = {}
var current_anim := ""
var clock := 0.0
var duration := 0.0
var clip_start := 0.0
var clip_end := -1.0
var time_scale := 1.0
var speed := 1.0
var paused := false
var looping := false
var active := false
var color_boost := Color(1.0, 1.0, 1.0, 1.0)
var frame_draws: Array = []
var bounds := Rect2()

var mount_actor: Node2D = null
var mount_mode := "actor_origin"
var mount_offset := Vector2.ZERO
var mount_scale := 1.0

var _last_pose_anim := ""
var _last_pose_frame := -1
var _last_mount_tf := Transform2D.IDENTITY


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


static func preload_texture_from_image(res_path: String, img: Image) -> void:
	if not textures.has(res_path) and img != null:
		textures[res_path] = ImageTexture.create_from_image(img)


static func preload_clip(bundle_dir: String, anim_name: String, data: Dictionary) -> void:
	if bundles.has(bundle_dir) and not data.is_empty():
		var clips_map: Dictionary = bundles[bundle_dir].clips
		if not clips_map.has(anim_name):
			clips_map[anim_name] = data


static func load_bundle(bundle_dir: String, pre_parsed: Variant = null) -> Dictionary:
	if bundles.has(bundle_dir):
		return bundles[bundle_dir]
	var data: Dictionary = pre_parsed if (pre_parsed is Dictionary and not pre_parsed.is_empty()) else JSON.parse_string(FileAccess.get_file_as_string(bundle_dir + "vfx.json"))
	var geom: Dictionary = {}
	var att_colors: Dictionary = {}
	for key: String in data.attachments:
		var item: Dictionary = data.attachments[key]
		var uvs: Array = item.uvs
		var uv := PackedVector2Array()
		uv.resize(uvs.size() >> 1)
		for i in uv.size():
			uv[i] = Vector2(float(uvs[i * 2]), float(uvs[i * 2 + 1]))
		geom[key] = {"uv": uv, "indices": PackedInt32Array(item.triangles)}
		att_colors[key] = Color(item.color)

	var skel: Dictionary = data.skeleton
	var bones: Array = skel.bones
	var bone_count := bones.size()
	var bone_names: Dictionary = {}
	var bone_parents := PackedInt32Array()
	var bone_modes := PackedInt32Array()
	bone_parents.resize(bone_count)
	bone_modes.resize(bone_count)
	var bone_base_tf: Array = []
	for i in bone_count:
		var b: Dictionary = bones[i]
		bone_names[str(b.name)] = i
		bone_parents[i] = -1 if b.parent == null else int(b.parent)
		bone_modes[i] = int(b.mode)
		var bt: Array = b.transform
		bone_base_tf.append([float(bt[0]), float(bt[1]), float(bt[2]), float(bt[3]), float(bt[4]), float(bt[5]), float(bt[6])])

	var slots: Array = skel.slots
	var slot_count := slots.size()
	var slot_def_att: Array = []
	var slot_def_col: Array[Color] = []
	var slot_blend := PackedInt32Array()
	slot_def_att.resize(slot_count)
	slot_def_col.resize(slot_count)
	slot_blend.resize(slot_count)
	for i in slot_count:
		var sl: Dictionary = slots[i]
		slot_def_att[i] = sl.attachment
		slot_def_col[i] = Color(str(sl.color))
		slot_blend[i] = int(sl.get("blend", 0))

	var entry := {
		"catalog": data,
		"geometry": geom,
		"att_colors": att_colors,
		"clips": {},
		"bone_names": bone_names,
		"bone_count": bone_count,
		"bone_parents": bone_parents,
		"bone_modes": bone_modes,
		"bone_base_tf": bone_base_tf,
		"slot_count": slot_count,
		"slot_def_att": slot_def_att,
		"slot_def_col": slot_def_col,
		"slot_blend": slot_blend,
		"default_order": range(slot_count),
	}
	bundles[bundle_dir] = entry
	return entry


func _ready() -> void:
	_ensure_materials()
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	visible = false


func follow_actor(actor: Node2D, mode: String, offset: Vector2 = Vector2.ZERO, vfx_scale: float = 1.0) -> void:
	mount_actor = actor
	mount_mode = mode
	mount_offset = offset
	mount_scale = vfx_scale
	_sync_mount_transform()


func _sync_mount_transform() -> void:
	if mount_actor == null:
		return
	var target_tf: Transform2D
	if mount_mode == "tx_guadian_1":
		var tf: Transform2D = mount_actor.call("get_bone_local_transform", "tx_guadian_1")
		tf.origin += mount_offset
		target_tf = tf * Transform2D(0.0, Vector2(mount_scale, mount_scale), 0.0, Vector2.ZERO)
	else:
		var origin_pt: Vector2 = mount_actor.call("get_actor_origin_local")
		target_tf = Transform2D(0.0, Vector2(mount_scale, mount_scale), 0.0, origin_pt + mount_offset)
	if not target_tf.is_equal_approx(_last_mount_tf):
		transform = target_tf
		_last_mount_tf = target_tf


func play_vfx(bundle_dir: String, anim_name: String, repeat := false, vfx_time_scale := 1.0, start_time := 0.0, end_time := -1.0) -> void:
	var path := bundle_dir + "Animations/" + anim_name + ".json"
	if not FileAccess.file_exists(path):
		push_error("VFX animation missing: " + path)
		clear()
		return
	var entry := load_bundle(bundle_dir)
	_bundle_entry = entry
	current_bundle = bundle_dir
	catalog = entry.catalog
	geometry = entry.geometry
	clips = entry.clips
	if not clips.has(anim_name):
		clips[anim_name] = JSON.parse_string(FileAccess.get_file_as_string(path))
	current_anim = anim_name
	animation = clips[anim_name]
	duration = float(animation.duration)
	clip_start = clampf(start_time, 0.0, duration)
	clip_end = -1.0 if end_time < 0.0 else clampf(end_time, clip_start, duration)
	time_scale = maxf(vfx_time_scale, 0.01)
	clock = clip_start
	looping = repeat
	active = true
	paused = false
	visible = true
	_last_pose_frame = -1
	_sync_mount_transform()
	refresh_pose(clip_start > 0.0)


func clear() -> void:
	active = false
	visible = false
	current_anim = ""
	animation = {}
	color_boost = Color(1.0, 1.0, 1.0, 1.0)
	_last_pose_frame = -1
	frame_draws = []
	bounds = Rect2()
	_clear_draw_batches()


func set_paused(value: bool) -> void:
	paused = value


func seek(time: float) -> void:
	if not active or animation.is_empty():
		return
	if duration <= 0:
		clock = 0.0
	elif looping:
		clock = fmod(maxf(time, 0.0), duration)
	else:
		clock = clampf(time, 0.0, duration)
	_last_pose_frame = -1
	_sync_mount_transform()
	refresh_pose(true)


func _process(delta: float) -> void:
	if not active:
		return
	_sync_mount_transform()
	var end_t := duration if clip_end < 0.0 else minf(clip_end, duration)
	var span := end_t - clip_start
	if paused or animation.is_empty() or span <= 0.0:
		return
	clock += delta * speed * time_scale
	if clock >= end_t:
		if looping:
			clock = clip_start + fmod(clock - clip_start, span)
			if clip_start > 0.0 or clip_end >= 0.0:
				_last_pose_frame = -1
		else:
			clock = end_t
			paused = true
			refresh_pose(true)
			visible = false
			active = false
			return
	var frame_idx := maxi(0, int(floor(clock * POSE_FPS + 0.0001)))
	if current_anim == _last_pose_anim and frame_idx == _last_pose_frame:
		return
	refresh_pose()


func _curve(curve: Variant, percent: float) -> float:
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
		var inverse := 1.0 - t
		var x: float = 3.0 * inverse * inverse * t * c0 + 3.0 * inverse * t * t * c2 + t * t * t
		if x < percent:
			low = t
		else:
			high = t
	var t := (low + high) * 0.5
	var inverse := 1.0 - t
	return 3.0 * inverse * inverse * t * c1 + 3.0 * inverse * t * t * c3 + t * t * t


func _sample(frames: Array, t_sample: float, rotation := false) -> Variant:
	var n := frames.size()
	var before := -1
	var limit := t_sample + TIME_EPSILON
	if n > 8:
		var lo := 0
		var hi := n - 1
		while lo <= hi:
			var mid := (lo + hi) >> 1
			if float(frames[mid].time) <= limit:
				before = mid
				lo = mid + 1
			else:
				hi = mid - 1
	else:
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
	percent = _curve(previous.get("curve", 0), percent)
	var value: Array = prev_v.duplicate()
	for i in value.size():
		var difference := float(next_v[i]) - float(prev_v[i])
		if rotation:
			difference = fposmod(difference + 180.0, 360.0) - 180.0
		value[i] = float(prev_v[i]) + difference * percent
	return value


func _order(offsets: Array) -> Array:
	var count: int = _bundle_entry.slot_count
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


func _evaluate_base_draws(t_sample: float) -> Array:
	var bone_count: int = _bundle_entry.bone_count
	var bone_base: Array = _bundle_entry.bone_base_tf
	var bone_parents: PackedInt32Array = _bundle_entry.bone_parents
	var bone_modes: PackedInt32Array = _bundle_entry.bone_modes
	var transforms: Array = []
	transforms.resize(bone_count)
	for i in bone_count:
		transforms[i] = (bone_base[i] as Array).duplicate()

	for timeline: Dictionary in animation.bones:
		var kind := int(timeline.type)
		var value: Variant = _sample(timeline.frames, t_sample, kind == 0)
		if value == null:
			continue
		var tf: Array = transforms[int(timeline.bone)]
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

	var matrices: Array[Transform2D] = []
	matrices.resize(bone_count)
	for i in bone_count:
		var t: Array = transforms[i]
		var rot := float(t[0])
		var x_angle := deg_to_rad(rot + float(t[5]))
		var y_angle := deg_to_rad(rot + 90.0 + float(t[6]))
		var matrix := Transform2D(
			Vector2(cos(x_angle), sin(x_angle)) * float(t[3]),
			Vector2(cos(y_angle), sin(y_angle)) * float(t[4]),
			Vector2(float(t[1]), float(t[2]))
		)
		var parent_idx := bone_parents[i]
		if parent_idx >= 0:
			var parent: Transform2D = matrices[parent_idx]
			var mode := bone_modes[i]
			if mode == 0:
				matrix = parent * matrix
			elif mode == 1:
				matrix.origin = parent * matrix.origin
		matrices[i] = matrix

	var slot_att: Array = (_bundle_entry.slot_def_att as Array).duplicate()
	var slot_col: Array[Color] = (_bundle_entry.slot_def_col as Array[Color]).duplicate()
	var slot_blend: PackedInt32Array = _bundle_entry.slot_blend
	var limit := t_sample + TIME_EPSILON
	for timeline: Dictionary in animation.slots:
		var frames: Array = timeline.frames
		if frames.is_empty() or float(frames[0].time) > limit:
			continue
		var value: Variant = _sample(frames, t_sample)
		var sidx := int(timeline.slot)
		if int(timeline.type) == 0:
			slot_att[sidx] = value
		else:
			slot_col[sidx] = Color(float(value[0]) / 255.0, float(value[1]) / 255.0, float(value[2]) / 255.0, float(value[3]) / 255.0)

	var order: Array = _bundle_entry.default_order
	for frame: Dictionary in animation.draw_order:
		if float(frame.time) > limit:
			break
		order = _order(frame.offsets)

	var base_draws: Array = []
	var atts: Dictionary = catalog.attachments
	var att_colors: Dictionary = _bundle_entry.att_colors
	for index: int in order:
		var att_val: Variant = slot_att[index]
		if att_val == null:
			continue
		var att_str := str(att_val)
		if att_str.is_empty():
			continue
		var key := str(index) + ":" + att_str
		if not atts.has(key):
			continue
		var item: Dictionary = atts[key]
		var tint: Color = slot_col[index] * (att_colors[key] as Color)
		if tint.a <= 0.0:
			continue
		var tex_path: String = item.texture
		if not textures.has(tex_path):
			var image := Image.new()
			var error := image.load_png_from_buffer(FileAccess.get_file_as_bytes(tex_path))
			if error != OK:
				continue
			textures[tex_path] = ImageTexture.create_from_image(image)
		var inf_list: Array = item.influences
		var points := PackedVector2Array()
		points.resize(inf_list.size())
		for gi in inf_list.size():
			var group: Array = inf_list[gi]
			var px := 0.0
			var py := 0.0
			for influence: Array in group:
				var m: Transform2D = matrices[int(influence[0])]
				var lx := float(influence[1])
				var ly := float(influence[2])
				var w := float(influence[3])
				px += (m.x.x * lx + m.y.x * ly + m.origin.x) * w
				py += (m.x.y * lx + m.y.y * ly + m.origin.y) * w
			points[gi] = Vector2(px, -py)
		base_draws.append({
			"key": key,
			"points": points,
			"color": tint,
			"texture": textures[tex_path],
			"blend": slot_blend[index],
		})
	return base_draws


func refresh_pose(exact := false) -> void:
	if animation.is_empty() or catalog.is_empty():
		return
	var end_t := duration if clip_end < 0.0 else minf(clip_end, duration)
	var frame_idx := maxi(0, int(floor(clock * POSE_FPS + 0.0001)))
	var quantized_t := minf(float(frame_idx) / POSE_FPS, duration)
	var out_of_range := quantized_t < clip_start - TIME_EPSILON or quantized_t > end_t + TIME_EPSILON
	var at_end := clock >= end_t - TIME_EPSILON and absf(clock - quantized_t) > 0.0005
	var use_exact := exact or out_of_range or at_end
	var cache_key := current_bundle + "|" + current_anim + "#" + str(frame_idx)
	var base_draws: Array
	if not use_exact and pose_cache.has(cache_key):
		base_draws = pose_cache[cache_key]
	else:
		var sample_t := clock if use_exact else quantized_t
		base_draws = _evaluate_base_draws(sample_t)
		if not use_exact:
			pose_cache_order.append(cache_key)
			while pose_cache_order.size() > POSE_CACHE_MAX:
				var evict: String = pose_cache_order.pop_front()
				pose_cache.erase(evict)
			pose_cache[cache_key] = base_draws

	if color_boost.is_equal_approx(Color.WHITE):
		frame_draws = base_draws
	else:
		frame_draws = []
		frame_draws.resize(base_draws.size())
		for i in base_draws.size():
			var bd: Dictionary = base_draws[i]
			var tc: Color = bd.color
			frame_draws[i] = {
				"key": bd.key,
				"points": bd.points,
				"color": Color(tc.r * color_boost.r, tc.g * color_boost.g, tc.b * color_boost.b, clampf(tc.a * color_boost.a, 0.0, 1.0)),
				"texture": bd.texture,
				"blend": bd.blend,
			}

	_last_pose_anim = current_anim
	_last_pose_frame = frame_idx
	_render_batches()


func _clear_draw_batches() -> void:
	for child in get_children():
		if child is _VfxBatchLayer:
			child.visible = false
			child.draws.clear()
			child.queue_redraw()


func _render_batches() -> void:
	var runs: Array = []
	for part: Dictionary in frame_draws:
		var b: int = int(part.blend)
		if runs.is_empty() or runs[-1].blend != b:
			runs.append({"blend": b, "draws": [part]})
		else:
			runs[-1].draws.append(part)
	var existing: Array = get_children()
	for i in runs.size():
		var layer: _VfxBatchLayer
		if i < existing.size() and existing[i] is _VfxBatchLayer:
			layer = existing[i]
		else:
			layer = _VfxBatchLayer.new()
			layer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
			add_child(layer)
		layer.visible = true
		layer.material = additive_material if int(runs[i].blend) == 1 else normal_material
		layer.geometry = geometry
		layer.draws = runs[i].draws
		layer.queue_redraw()
	for i in range(runs.size(), existing.size()):
		if existing[i] is _VfxBatchLayer:
			existing[i].visible = false


class _VfxBatchLayer extends Node2D:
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
