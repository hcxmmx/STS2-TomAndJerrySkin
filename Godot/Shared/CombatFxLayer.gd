extends Node2D

const JERRY_PETAL_PATHS := [
	"res://Shared/UI/Stage/petal_1.png",
	"res://Shared/UI/Stage/petal_2.png",
	"res://Shared/UI/Stage/leaf_gold.png",
]
const GOLD_LEAF_PATH := "res://Shared/UI/Stage/leaf_gold.png"

static var _jerry_textures: Array[Texture2D] = []
static var _gold_leaf_tex: Texture2D
static var _glow_tex: Texture2D
static var _premul_material: ShaderMaterial
static var _add_material: ShaderMaterial

var actor: Node2D
var role := "jerry"
var ambient_halo_enabled := true

var _clock := 0.0
var _flare_energy := 0.0
var _back_fx: Node2D
var _ground_node: _GroundAuraNode
var _ghost_root: Node2D
var _front_fx: Node2D
var _ghosts: Array[Dictionary] = []
var _petals: Array[Dictionary] = []


static func _ensure_resources() -> void:
	if _premul_material == null:
		var s := Shader.new()
		s.code = "shader_type canvas_item; render_mode unshaded, blend_premul_alpha; varying vec4 tint; void vertex(){tint=COLOR;} void fragment(){vec4 p=texture(TEXTURE,UV); COLOR=vec4(p.rgb*tint.rgb*tint.a,p.a*tint.a);}"
		_premul_material = ShaderMaterial.new()
		_premul_material.shader = s

	if _add_material == null:
		var sa := Shader.new()
		sa.code = "shader_type canvas_item; render_mode unshaded, blend_premul_alpha; varying vec4 tint; void vertex(){tint=COLOR;} void fragment(){vec4 p=texture(TEXTURE,UV); COLOR=vec4(p.rgb*tint.rgb*tint.a,0.0);}"
		_add_material = ShaderMaterial.new()
		_add_material.shader = sa

	if _glow_tex == null:
		var grad := Gradient.new()
		grad.offsets = PackedFloat32Array([0.0, 0.28, 0.65, 1.0])
		grad.colors = PackedColorArray([
			Color(1.0, 1.0, 1.0, 1.0),
			Color(1.0, 0.96, 0.85, 0.65),
			Color(1.0, 0.90, 0.65, 0.14),
			Color(1.0, 0.88, 0.55, 0.0),
		])
		var gtex := GradientTexture2D.new()
		gtex.width = 64
		gtex.height = 64
		gtex.fill = GradientTexture2D.FILL_RADIAL
		gtex.fill_from = Vector2(0.5, 0.5)
		gtex.fill_to = Vector2(1.0, 0.5)
		gtex.gradient = grad
		_glow_tex = gtex

	if _jerry_textures.is_empty():
		for path: String in JERRY_PETAL_PATHS:
			if not FileAccess.file_exists(path):
				continue
			var bytes := FileAccess.get_file_as_bytes(path)
			if bytes.is_empty():
				continue
			var img := Image.new()
			if img.load_png_from_buffer(bytes) == OK:
				var tex := ImageTexture.create_from_image(img)
				_jerry_textures.append(tex)
				if path == GOLD_LEAF_PATH:
					_gold_leaf_tex = tex


func setup(p_actor: Node2D, p_role: String) -> void:
	_ensure_resources()
	actor = p_actor
	role = p_role
	show_behind_parent = true

	_back_fx = Node2D.new()
	_back_fx.name = "BackFx"
	_back_fx.show_behind_parent = true
	add_child(_back_fx)

	_ground_node = _GroundAuraNode.new()
	_ground_node.name = "GroundAura"
	_ground_node.is_tom = (role == "tom")
	_ground_node.halo_enabled = ambient_halo_enabled
	_back_fx.add_child(_ground_node)

	_ghost_root = Node2D.new()
	_ghost_root.name = "GhostRoot"
	_ghost_root.show_behind_parent = true
	_back_fx.add_child(_ghost_root)

	_front_fx = Node2D.new()
	_front_fx.name = "FrontFx"
	_front_fx.z_index = 1
	add_child(_front_fx)


func set_ambient_halo(enabled: bool) -> void:
	ambient_halo_enabled = enabled
	if _ground_node != null:
		_ground_node.halo_enabled = enabled
		_ground_node.queue_redraw()


func flare(strength := 1.0) -> void:
	_flare_energy = maxf(_flare_energy, clampf(strength, 0.0, 1.5))


func spawn_crest_pulse(custom_color = null) -> void:
	if _ground_node == null:
		return
	var col: Color = custom_color if custom_color is Color else (Color(1.0, 0.84, 0.38, 1.0) if role == "tom" else Color(1.0, 0.72, 0.34, 1.0))
	_ground_node.pulses.append({
		"age": 0.0,
		"dur": 0.58,
		"max_rx": 185.0 if role == "tom" else 135.0,
		"color": col,
	})
	flare(1.0)


func snapshot_afterimage(trail_dx := -18.0, lifetime := 0.20, custom_tint = null) -> void:
	if actor == null or _ghost_root == null:
		return
	var src_draws: Array = actor.get("frame_draws")
	var src_geom: Dictionary = actor.get("geometry")
	if src_draws.is_empty() or src_geom.is_empty():
		return

	var base_tint: Color = custom_tint if custom_tint is Color else (Color(1.0, 0.82, 0.40, 0.45) if role == "tom" else Color(1.0, 0.68, 0.36, 0.52))
	var copied_draws: Array = []
	var offset_vec := Vector2(trail_dx, 0.0)
	for part: Dictionary in src_draws:
		var pts: PackedVector2Array = part.points.duplicate()
		for i in pts.size():
			pts[i] += offset_vec
		copied_draws.append({
			"key": part.key,
			"points": pts,
			"color": part.color,
			"texture": part.texture,
		})

	var layer := _GhostLayer.new()
	layer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	layer.material = _premul_material
	layer.geometry = src_geom
	layer.draws = copied_draws
	layer.modulate = base_tint
	_ghost_root.add_child(layer)
	_ghosts.append({
		"node": layer,
		"age": 0.0,
		"dur": maxf(lifetime, 0.05),
		"start_a": base_tint.a,
		"drift_x": trail_dx * 0.45,
	})

	while _ghosts.size() > 5:
		var oldest: Dictionary = _ghosts.pop_front()
		var old_node: Node = oldest.node
		if is_instance_valid(old_node):
			old_node.queue_free()


func _make_tom_particle(spawn_pos: Vector2) -> Node2D:
	var roll := randf()
	if roll < 0.42 and _gold_leaf_tex != null:
		var sp := Sprite2D.new()
		sp.texture = _gold_leaf_tex
		var s := randf_range(0.065, 0.115)
		sp.scale = Vector2(s, s)
		sp.modulate = Color(1.05, 0.96, 0.72, 1.0)
		sp.position = spawn_pos
		sp.rotation = randf_range(0.0, TAU)
		return sp

	var holder := Node2D.new()
	holder.position = spawn_pos
	holder.material = _add_material
	if roll < 0.78:
		# Royal gold 4-point star glint
		var s := randf_range(0.28, 0.52)
		var core := Sprite2D.new()
		core.texture = _glow_tex
		core.scale = Vector2(s * 0.65, s * 0.65)
		core.modulate = Color(1.0, 0.94, 0.68, 0.95)
		var ray_h := Sprite2D.new()
		ray_h.texture = _glow_tex
		ray_h.scale = Vector2(s * 1.4, s * 0.22)
		ray_h.modulate = Color(1.0, 0.86, 0.42, 0.90)
		var ray_v := Sprite2D.new()
		ray_v.texture = _glow_tex
		ray_v.scale = Vector2(s * 0.22, s * 1.4)
		ray_v.modulate = Color(1.0, 0.86, 0.42, 0.90)
		holder.add_child(core)
		holder.add_child(ray_h)
		holder.add_child(ray_v)
	else:
		# Sapphire-gold knight light orb accent
		var s := randf_range(0.24, 0.46)
		var orb := Sprite2D.new()
		orb.texture = _glow_tex
		orb.scale = Vector2(s, s)
		orb.modulate = Color(0.42, 0.80, 1.0, 0.85)
		holder.add_child(orb)
	return holder


func spawn_petals(count := 10, origin_y := -95.0) -> void:
	if _front_fx == null:
		return
	var clamped := mini(count, 24)
	var base_y := origin_y if role == "tom" else origin_y * 0.55
	for _i in clamped:
		var spawn_pos := Vector2(randf_range(-44.0, 44.0), base_y + randf_range(-32.0, 24.0))
		var pnode: Node2D
		var is_feather := false
		if role == "tom":
			pnode = _make_tom_particle(spawn_pos)
			is_feather = (pnode is Sprite2D)
		else:
			if _jerry_textures.is_empty():
				return
			var sp := Sprite2D.new()
			sp.texture = _jerry_textures[randi() % _jerry_textures.size()]
			var s := randf_range(0.050, 0.095)
			sp.scale = Vector2(s, s)
			sp.position = spawn_pos
			sp.rotation = randf_range(0.0, TAU)
			pnode = sp
			is_feather = true
		_front_fx.add_child(pnode)
		_petals.append({
			"node": pnode,
			"vx": randf_range(-115.0, 115.0),
			"vy": randf_range(-145.0, -40.0),
			"gravity": 195.0 if is_feather else 95.0,
			"rot_spd": randf_range(-3.0, 3.0) if is_feather else randf_range(-0.8, 0.8),
			"sway_phase": randf_range(0.0, TAU),
			"age": 0.0,
			"dur": randf_range(0.80, 1.30),
		})
	while _petals.size() > 36:
		var oldest: Dictionary = _petals.pop_front()
		var old_sp: Node = oldest.node
		if is_instance_valid(old_sp):
			old_sp.queue_free()


func step_fx(delta: float) -> void:
	_process(delta)


func _process(delta: float) -> void:
	_clock += delta
	_flare_energy = maxf(_flare_energy - delta * 1.45, 0.0)

	if _ground_node != null:
		_ground_node.clock = _clock
		_ground_node.flare_energy = _flare_energy
		var alive_pulses: Array = []
		for p: Dictionary in _ground_node.pulses:
			p.age = float(p.age) + delta
			if float(p.age) < float(p.dur):
				alive_pulses.append(p)
		_ground_node.pulses = alive_pulses
		_ground_node.queue_redraw()

	var alive_ghosts: Array[Dictionary] = []
	for g: Dictionary in _ghosts:
		var node: Node2D = g.node
		if not is_instance_valid(node):
			continue
		g.age = float(g.age) + delta
		var ratio := float(g.age) / float(g.dur)
		if ratio >= 1.0:
			node.queue_free()
			continue
		node.position.x = float(g.drift_x) * ratio
		var c := node.modulate
		c.a = float(g.start_a) * pow(1.0 - ratio, 1.35)
		node.modulate = c
		alive_ghosts.append(g)
	_ghosts = alive_ghosts

	var alive_petals: Array[Dictionary] = []
	for pt: Dictionary in _petals:
		var pnode: Node2D = pt.node
		if not is_instance_valid(pnode):
			continue
		pt.age = float(pt.age) + delta
		var r := float(pt.age) / float(pt.dur)
		if r >= 1.0:
			pnode.queue_free()
			continue
		pt.vy = float(pt.vy) + float(pt.gravity) * delta
		var sway := sin(float(pt.age) * 6.5 + float(pt.sway_phase)) * 26.0 * delta
		pnode.position += Vector2(float(pt.vx) * delta + sway, float(pt.vy) * delta)
		pnode.position.y = minf(pnode.position.y, 10.0)
		pnode.rotation += float(pt.rot_spd) * delta
		pnode.modulate.a = clampf(1.0 - maxf(r - 0.55, 0.0) / 0.45, 0.0, 1.0)
		alive_petals.append(pt)
	_petals = alive_petals


class _GroundAuraNode extends Node2D:
	var is_tom := false
	var halo_enabled := true
	var clock := 0.0
	var flare_energy := 0.0
	var pulses: Array = []

	func _draw() -> void:
		var base_rx := 102.0 if is_tom else 72.0
		var base_ry := 22.0 if is_tom else 16.0
		var center := Vector2(0.0, 4.0)

		# Feathered 3-step ground contact shadow
		_draw_filled_ellipse(center, base_rx * 1.18, base_ry * 1.18, Color(0.02, 0.02, 0.04, 0.14))
		_draw_filled_ellipse(center, base_rx * 0.92, base_ry * 0.92, Color(0.02, 0.02, 0.04, 0.24))
		_draw_filled_ellipse(center, base_rx * 0.62, base_ry * 0.62, Color(0.02, 0.02, 0.04, 0.30))

		if halo_enabled:
			var breathe := 0.5 + 0.5 * sin(clock * 2.4)
			var outer_col := Color(1.0, 0.85, 0.40) if is_tom else Color(1.0, 0.72, 0.34)
			var inner_col := Color(0.42, 0.78, 1.0) if is_tom else Color(1.0, 0.88, 0.48)
			var boost := 1.0 + flare_energy * 1.25
			_draw_ellipse_ring(center, base_rx * 1.06, base_ry * 1.06, Color(outer_col.r, outer_col.g, outer_col.b, clampf((0.18 + 0.09 * breathe) * boost, 0.0, 0.72)), 2.2 + flare_energy * 1.5)
			_draw_ellipse_ring(center, base_rx * 0.84, base_ry * 0.84, Color(inner_col.r, inner_col.g, inner_col.b, clampf((0.13 + 0.07 * breathe) * boost, 0.0, 0.55)), 1.5)

		for p: Dictionary in pulses:
			var r := clampf(float(p.age) / float(p.dur), 0.0, 1.0)
			var eased := 1.0 - pow(1.0 - r, 2.5)
			var rx := lerpf(base_rx * 0.55, float(p.max_rx), eased)
			var ry := rx * 0.24
			var col: Color = p.color
			var inner_pulse := Color(0.42, 0.80, 1.0) if is_tom else Color(1.0, 0.90, 0.55)
			var alpha := (1.0 - r) * 0.68
			_draw_ellipse_ring(center, rx, ry, Color(col.r, col.g, col.b, alpha), 3.4 * (1.0 - r * 0.6))
			_draw_ellipse_ring(center, rx * 0.78, ry * 0.78, Color(inner_pulse.r, inner_pulse.g, inner_pulse.b, alpha * 0.78), 1.8)

	func _draw_filled_ellipse(center: Vector2, rx: float, ry: float, color: Color) -> void:
		var pts := PackedVector2Array()
		for i in 24:
			var ang := float(i) * TAU / 24.0
			pts.append(center + Vector2(cos(ang) * rx, sin(ang) * ry))
		draw_colored_polygon(pts, color)

	func _draw_ellipse_ring(center: Vector2, rx: float, ry: float, color: Color, width: float) -> void:
		var pts := PackedVector2Array()
		for i in 33:
			var ang := float(i) * TAU / 32.0
			pts.append(center + Vector2(cos(ang) * rx, sin(ang) * ry))
		draw_polyline(pts, color, width, true)


class _GhostLayer extends Node2D:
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
