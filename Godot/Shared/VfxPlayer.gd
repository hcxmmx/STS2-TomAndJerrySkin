extends Node2D

const TIME_EPSILON := 1e-12

static var bundles: Dictionary = {}
static var textures: Dictionary = {}
static var normal_material: ShaderMaterial
static var additive_material: ShaderMaterial

var current_bundle := ""
var catalog: Dictionary = {}
var geometry: Dictionary = {}
var clips: Dictionary = {}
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


static func load_bundle(bundle_dir: String) -> Dictionary:
	if bundles.has(bundle_dir):
		return bundles[bundle_dir]
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(bundle_dir + "vfx.json"))
	var geom: Dictionary = {}
	for key: String in data.attachments:
		var item: Dictionary = data.attachments[key]
		var uv := PackedVector2Array()
		for i in range(0, item.uvs.size(), 2):
			uv.append(Vector2(item.uvs[i], item.uvs[i + 1]))
		geom[key] = {"uv": uv, "indices": PackedInt32Array(item.triangles)}
	var bone_names: Dictionary = {}
	for i in data.skeleton.bones.size():
		bone_names[str(data.skeleton.bones[i].name)] = i
	var entry := {"catalog": data, "geometry": geom, "clips": {}, "bone_names": bone_names}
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
	if mount_mode == "tx_guadian_1":
		var tf: Transform2D = mount_actor.call("get_bone_local_transform", "tx_guadian_1")
		tf.origin += mount_offset
		transform = tf * Transform2D(0.0, Vector2(mount_scale, mount_scale), 0.0, Vector2.ZERO)
	else:
		var origin_pt: Vector2 = mount_actor.call("get_actor_origin_local")
		transform = Transform2D(0.0, Vector2(mount_scale, mount_scale), 0.0, origin_pt + mount_offset)


func play_vfx(bundle_dir: String, anim_name: String, repeat := false, vfx_time_scale := 1.0, start_time := 0.0, end_time := -1.0) -> void:
	var path := bundle_dir + "Animations/" + anim_name + ".json"
	if not FileAccess.file_exists(path):
		push_error("VFX animation missing: " + path)
		clear()
		return
	var entry := load_bundle(bundle_dir)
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
	_sync_mount_transform()
	refresh_pose()


func clear() -> void:
	active = false
	visible = false
	current_anim = ""
	animation = {}
	color_boost = Color(1.0, 1.0, 1.0, 1.0)
	frame_draws.clear()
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
	_sync_mount_transform()
	refresh_pose()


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
		else:
			clock = end_t
			paused = true
			refresh_pose()
			visible = false
			active = false
			return
	refresh_pose()


func _curve(curve: Variant, percent: float) -> float:
	if curve is float or curve is int:
		return 0.0 if int(curve) == 1 else percent
	var low := 0.0
	var high := 1.0
	for i in 16:
		var t := (low + high) * 0.5
		var inverse := 1.0 - t
		var x: float = 3 * inverse * inverse * t * curve[0] + 3 * inverse * t * t * curve[2] + t * t * t
		if x < percent:
			low = t
		else:
			high = t
	var t := (low + high) * 0.5
	var inverse := 1.0 - t
	return 3 * inverse * inverse * t * curve[1] + 3 * inverse * t * t * curve[3] + t * t * t


func _sample(frames: Array, rotation := false) -> Variant:
	var before := -1
	for i in frames.size():
		if float(frames[i].time) > clock + TIME_EPSILON:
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
	var percent: float = clampf((clock - previous.time) / (following.time - previous.time), 0.0, 1.0)
	percent = _curve(previous.get("curve", 0), percent)
	var value: Array = previous.value.duplicate()
	for i in value.size():
		var difference: float = following.value[i] - previous.value[i]
		if rotation:
			difference = fposmod(difference + 180, 360) - 180
		value[i] = previous.value[i] + difference * percent
	return value


func _order(offsets: Array) -> Array:
	var count: int = catalog.skeleton.slots.size()
	var order: Array = []
	order.resize(count)
	order.fill(-1)
	var unchanged: Array = []
	var original := 0
	for pair: Array in offsets:
		while original < int(pair[0]):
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


func refresh_pose() -> void:
	if animation.is_empty() or catalog.is_empty():
		return
	var skeleton: Dictionary = catalog.skeleton
	var transforms: Array = []
	for bone: Dictionary in skeleton.bones:
		transforms.append(bone.transform.duplicate())
	for timeline: Dictionary in animation.bones:
		var kind := int(timeline.type)
		var value: Variant = _sample(timeline.frames, kind == 0)
		if value == null:
			continue
		var tf: Array = transforms[int(timeline.bone)]
		match kind:
			0: tf[0] += value[0]
			1:
				tf[1] += value[0]
				tf[2] += value[1]
			2:
				tf[3] *= value[0]
				tf[4] *= value[1]
			3:
				tf[5] += value[0]
				tf[6] += value[1]
	var matrices: Array[Transform2D] = []
	for i in transforms.size():
		var t: Array = transforms[i]
		var bone: Dictionary = skeleton.bones[i]
		var x_angle := deg_to_rad(float(t[0] + t[5]))
		var y_angle := deg_to_rad(float(t[0] + 90 + t[6]))
		var matrix := Transform2D(Vector2(cos(x_angle), sin(x_angle)) * t[3], Vector2(cos(y_angle), sin(y_angle)) * t[4], Vector2(t[1], t[2]))
		if bone.parent != null:
			var parent: Transform2D = matrices[int(bone.parent)]
			if int(bone.mode) == 0:
				matrix = parent * matrix
			elif int(bone.mode) == 1:
				matrix.origin = parent * matrix.origin
		matrices.append(matrix)
	var slots: Array = skeleton.slots.duplicate(true)
	for timeline: Dictionary in animation.slots:
		if timeline.frames.is_empty() or float(timeline.frames[0].time) > clock + TIME_EPSILON:
			continue
		var value: Variant = _sample(timeline.frames)
		var slot: Dictionary = slots[int(timeline.slot)]
		if int(timeline.type) == 0:
			slot.attachment = value
		else:
			slot.color = Color(value[0] / 255.0, value[1] / 255.0, value[2] / 255.0, value[3] / 255.0).to_html()
	var order: Array = range(slots.size())
	for frame: Dictionary in animation.draw_order:
		if float(frame.time) > clock + TIME_EPSILON:
			break
		order = _order(frame.offsets)
	frame_draws.clear()
	bounds = Rect2()
	var initialized := false
	for index: int in order:
		var slot: Dictionary = slots[index]
		if slot.attachment == null or str(slot.attachment).is_empty():
			continue
		var key := str(index) + ":" + str(slot.attachment)
		if not catalog.attachments.has(key):
			continue
		var item: Dictionary = catalog.attachments[key]
		var tint := Color(slot.color) * Color(item.color)
		if tint.a <= 0:
			continue
		tint = Color(
			tint.r * color_boost.r,
			tint.g * color_boost.g,
			tint.b * color_boost.b,
			clampf(tint.a * color_boost.a, 0.0, 1.0)
		)
		if not textures.has(item.texture):
			var image := Image.new()
			var error := image.load_png_from_buffer(FileAccess.get_file_as_bytes(item.texture))
			if error != OK:
				continue
			textures[item.texture] = ImageTexture.create_from_image(image)
		var points := PackedVector2Array()
		for group: Array in item.influences:
			var point := Vector2.ZERO
			for influence: Array in group:
				var local := Vector2(influence[1], influence[2])
				point += (matrices[int(influence[0])] * local) * float(influence[3])
			point = Vector2(point.x, -point.y)
			points.append(point)
			if not initialized:
				bounds = Rect2(point, Vector2.ZERO)
				initialized = true
			else:
				bounds = bounds.expand(point)
		frame_draws.append({
			"key": key,
			"points": points,
			"color": tint,
			"texture": textures[item.texture],
			"blend": int(slot.get("blend", 0)),
		})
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
