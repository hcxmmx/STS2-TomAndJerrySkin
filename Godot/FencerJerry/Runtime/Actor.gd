extends Node2D

signal pose_changed
signal animation_finished(name: String)

const PolishRigScript = preload("res://Shared/ActorPolishRig.gd")
const ASSETS := "res://FencerJerry/Assets/"
const TIME_EPSILON := 1e-12
static var catalog: Dictionary = {}
static var geometry: Dictionary = {}
static var clips: Dictionary = {}
static var textures: Dictionary = {}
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


static func load_catalog() -> void:
	if not catalog.is_empty():
		return
	catalog = JSON.parse_string(FileAccess.get_file_as_string(ASSETS + "actor.json"))
	for key: String in catalog.attachments:
		var item: Dictionary = catalog.attachments[key]
		var uv := PackedVector2Array()
		for i in range(0, item.uvs.size(), 2):
			uv.append(Vector2(item.uvs[i], item.uvs[i + 1]))
		geometry[key] = {"uv": uv, "indices": PackedInt32Array(item.triangles)}


func play(name: String, repeat := false) -> void:
	play_range(name, 0.0, -1.0, repeat)


func play_range(name: String, start_time := 0.0, end_time := -1.0, repeat := false) -> void:
	var path := ASSETS + "Animations/" + name + ".json"
	if not FileAccess.file_exists(path):
		push_error("Animation missing: " + name)
		return
	if not clips.has(name):
		clips[name] = JSON.parse_string(FileAccess.get_file_as_string(path))
	current_clip = name
	animation = clips[name]
	duration = float(animation.duration)
	clip_start = clampf(start_time, 0.0, duration)
	clip_end = -1.0 if end_time < 0.0 else clampf(end_time, clip_start, duration)
	clock = clip_start
	looping = repeat
	var end_t := duration if clip_end < 0.0 else minf(clip_end, duration)
	paused = (end_t - clip_start) <= 0.0
	refresh_pose()


func request_action(action: String) -> void:
	if bindings.has(action):
		var binding: Dictionary = bindings[action]
		play(binding.clip, binding.get("loop", false))


func set_paused(value: bool) -> void:
	paused = value
	pose_changed.emit()


func seek(time: float) -> void:
	clock = clampf(time, 0, duration)
	refresh_pose()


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
		else:
			clock = end_t
			paused = true
			animation_finished.emit(current_clip)
			if return_to_idle and current_clip != str(catalog.get("idle_clip", "jerry_idle")):
				request_action("idle")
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
	if animation.is_empty():
		return
	var started := Time.get_ticks_usec()
	var skeleton: Dictionary = catalog.skeleton
	var transforms: Array = []
	for bone: Dictionary in skeleton.bones:
		transforms.append(bone.transform.duplicate())
	for timeline: Dictionary in animation.bones:
		var kind := int(timeline.type)
		var value: Variant = _sample(timeline.frames, kind == 0)
		if value == null:
			continue
		var transform: Array = transforms[int(timeline.bone)]
		match kind:
			0: transform[0] += value[0]
			1:
				transform[1] += value[0]
				transform[2] += value[1]
			2:
				transform[3] *= value[0]
				transform[4] *= value[1]
			3:
				transform[5] += value[0]
				transform[6] += value[1]
	matrices.clear()
	for i in transforms.size():
		var t: Array = transforms[i]
		var bone: Dictionary = skeleton.bones[i]
		var x_angle := deg_to_rad(float(t[0] + t[5]))
		var y_angle := deg_to_rad(float(t[0] + 90 + t[6]))
		var matrix := Transform2D(Vector2(cos(x_angle), sin(x_angle)) * t[3], Vector2(cos(y_angle), sin(y_angle)) * t[4], Vector2(t[1], t[2]))
		if bone.parent != null:
			var parent: Transform2D = matrices[int(bone.parent)]
			var mode := int(bone.mode)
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
				var rx := deg_to_rad(float(t[0] + t[5]) - ry)
				var ry_rad := deg_to_rad(float(t[0] + 90.0 + t[6]) - ry)
				var la := cos(rx) * float(t[3])
				var lb := cos(ry_rad) * float(t[4])
				var lc := sin(rx) * float(t[3])
				var ld := sin(ry_rad) * float(t[4])
				matrix = Transform2D(Vector2(pa * la - pb * lc, pc * la + pd * lc), Vector2(pa * lb - pb * ld, pc * lb + pd * ld), parent * Vector2(t[1], t[2]))
			else:
				push_error("Unsupported bone transform mode: " + str(mode))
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
	var deforms: Dictionary = {}
	for timeline: Dictionary in animation.deforms:
		var value: Variant = _sample(timeline.frames)
		if value != null:
			deforms[timeline.key] = value
	frame_draws.clear()
	missing.clear()
	var initialized := false
	for index: int in order:
		var slot: Dictionary = slots[index]
		if slot.attachment == null or str(slot.attachment).is_empty():
			continue
		var key := str(index) + ":" + str(slot.attachment)
		if not catalog.attachments.has(key):
			missing.append(key)
			continue
		var item: Dictionary = catalog.attachments[key]
		var tint := Color(slot.color) * Color(item.color)
		if tint.a <= 0:
			continue
		if not textures.has(item.texture):
			var image := Image.new()
			var error := image.load_png_from_buffer(FileAccess.get_file_as_bytes(item.texture))
			if error != OK:
				push_error("Texture could not load: " + str(item.texture))
				continue
			textures[item.texture] = ImageTexture.create_from_image(image)
		var points := PackedVector2Array()
		var deform: Array = deforms.get(key, [])
		for group: Array in item.influences:
			var point := Vector2.ZERO
			for influence: Array in group:
				var local := Vector2(influence[1], influence[2])
				var offset := int(influence[4])
				if not deform.is_empty() and offset >= 0:
					local += Vector2(deform[offset], deform[offset + 1])
				point += (matrices[int(influence[0])] * local) * float(influence[3])
			point = Vector2(point.x - catalog.origin[0], catalog.origin[1] - point.y)
			points.append(point)
			if not initialized:
				bounds = Rect2(point, Vector2.ZERO)
				initialized = true
			else:
				bounds = bounds.expand(point)
		frame_draws.append({"key": key, "points": points, "color": tint, "texture": textures[item.texture]})
	update_usec = Time.get_ticks_usec() - started
	if polish_rig != null:
		polish_rig.request_redraw()
	queue_redraw()
	pose_changed.emit()


func get_bone_local_transform(bone_name: String) -> Transform2D:
	if not catalog.is_empty() and not matrices.is_empty():
		var bones: Array = catalog.skeleton.bones
		for i in bones.size():
			if str(bones[i].name) == bone_name and i < matrices.size():
				var m: Transform2D = matrices[i]
				var origin: Array = catalog.origin
				return Transform2D(
					Vector2(m.x.x, -m.x.y),
					Vector2(-m.y.x, m.y.y),
					Vector2(m.origin.x - float(origin[0]), float(origin[1]) - m.origin.y)
				)
	return Transform2D(0.0, get_actor_origin_local())


func get_actor_origin_local() -> Vector2:
	if catalog.is_empty():
		return Vector2.ZERO
	var origin: Array = catalog.origin
	return Vector2(-float(origin[0]), float(origin[1]))


func _draw() -> void:
	if show_bones:
		for matrix: Transform2D in matrices:
			draw_circle(Vector2(matrix.origin.x - catalog.origin[0], catalog.origin[1] - matrix.origin.y), 1.4, Color("55dac3"))
