extends Control

const STAGE_DIR := "res://Shared/UI/Stage/"
const FULL_SHOW_JERRY_SFX := "res://Shared/UI/Audio/select_jerry_sss.ogg"
const FULL_SHOW_TOM_SFX := "res://Shared/UI/Audio/select_tom_sss.ogg"
const SHOWCASE_ACTOR_SCRIPT = preload("res://Shared/ShowcaseActor.gd")
const TOM_LOADING_DIR := "res://Shared/LoadingShowcase/tom_loading/"
const TOM_TX_DIR := "res://Shared/LoadingShowcase/tom_tx_loading/"
const JERRY_LOADING_DIR := "res://Shared/LoadingShowcase/jerry_loading/"
const JERRY_TX_DIR := "res://Shared/LoadingShowcase/jerry_tx_loading/"
const JERRY_STAGE_POS := Vector2(-105.0, -28.0)
const TOM_STAGE_POS := Vector2(132.0, -8.0)

static var _tex_cache: Dictionary = {}
static var _sfx_cache: Dictionary = {}

var _bg_parallax_layer: Control
var _hall_bg_rect: TextureRect
var _atmosphere_rect: TextureRect
var _window_glow_layer: Node2D
var _sunbeams_layer: _SunbeamsNode
var _glow_rect: TextureRect
var _floor_glow_rect: TextureRect
var _dust_layer: Node2D
var _stage_root: Node2D
var _petals_layer: Node2D
var _scrim_node: TextureRect
var _shadow_node: _FloorShadows

var _banner_left: Sprite2D
var _banner_right: Sprite2D
var _dove_wing: Sprite2D

var jerry_actor: Node2D
var tom_actor: Node2D

var _petals: Array[Dictionary] = []
var _dust_motes: Array[Dictionary] = []
var _window_glows: Array[Dictionary] = []
var _chandelier_glints: Array[Dictionary] = []
var _clock := 0.0
var _active := false

var _parallax := Vector2.ZERO
var _bg_base_pos := Vector2.ZERO
var _stage_base_pos := Vector2.ZERO
var _sfx_player_tom: AudioStreamPlayer
var _sfx_player_jerry: AudioStreamPlayer
var _jerry_born_timer := 8.5
var _tom_born_timer := 12.0

var select_base_db := -15.0
var game_volume_linear := 1.0


static func _load_ogg_path(res_path: String) -> AudioStreamOggVorbis:
	if _sfx_cache.has(res_path):
		return _sfx_cache[res_path]
	if not FileAccess.file_exists(res_path):
		push_warning("[SelectStage] Missing audio: " + res_path)
		return null
	var bytes := FileAccess.get_file_as_bytes(res_path)
	if bytes.is_empty():
		return null
	var stream := AudioStreamOggVorbis.load_from_buffer(bytes)
	if stream != null:
		_sfx_cache[res_path] = stream
	return stream


static func _load_png(file_name: String) -> Texture2D:
	if _tex_cache.has(file_name):
		return _tex_cache[file_name]
	var path := STAGE_DIR + file_name
	if not FileAccess.file_exists(path):
		push_warning("[SelectStage] Missing texture: " + path)
		return null
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return null
	var img := Image.new()
	if img.load_png_from_buffer(bytes) != OK:
		push_warning("[SelectStage] Failed to decode PNG: " + path)
		return null
	var tex := ImageTexture.create_from_image(img)
	_tex_cache[file_name] = tex
	return tex


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_build_background_layers()
	_build_dust_motes()

	_stage_root = Node2D.new()
	_stage_root.name = "StageRoot"
	add_child(_stage_root)

	_build_architecture()
	_build_characters()

	_petals_layer = Node2D.new()
	_petals_layer.name = "PetalLayer"
	add_child(_petals_layer)
	_build_petals()

	_build_left_scrim()

	var bus_name := "SFX" if AudioServer.get_bus_index("SFX") >= 0 else "Master"
	_sfx_player_tom = AudioStreamPlayer.new()
	_sfx_player_tom.name = "SelectSfxPlayerTom"
	_sfx_player_tom.bus = bus_name
	_sfx_player_tom.volume_db = _effective_select_db()
	add_child(_sfx_player_tom)

	_sfx_player_jerry = AudioStreamPlayer.new()
	_sfx_player_jerry.name = "SelectSfxPlayerJerry"
	_sfx_player_jerry.bus = bus_name
	_sfx_player_jerry.volume_db = _effective_select_db()
	add_child(_sfx_player_jerry)

	resized.connect(_layout)
	_layout()
	hide()
	set_process(false)
	set_process_input(false)


func _build_background_layers() -> void:
	_bg_parallax_layer = Control.new()
	_bg_parallax_layer.name = "BgParallaxLayer"
	_bg_parallax_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bg_parallax_layer)

	# Brightened sunlit Palace Hall backdrop
	_hall_bg_rect = TextureRect.new()
	_hall_bg_rect.name = "HallBgRect"
	_hall_bg_rect.texture = _load_png("hall_bg.png")
	_hall_bg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_hall_bg_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_hall_bg_rect.modulate = Color(1.06, 1.03, 1.00, 1.0)
	_hall_bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_parallax_layer.add_child(_hall_bg_rect)
	_hall_bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# Light bottom-only grounding gradient so upper stained-glass windows stay bright & vivid
	var vgrad := Gradient.new()
	vgrad.offsets = PackedFloat32Array([0.0, 0.66, 0.86, 1.0])
	vgrad.colors = PackedColorArray([
		Color(0.05, 0.06, 0.12, 0.00),
		Color(0.05, 0.06, 0.12, 0.00),
		Color(0.04, 0.05, 0.10, 0.16),
		Color(0.03, 0.04, 0.08, 0.34),
	])
	var vtex := GradientTexture2D.new()
	vtex.width = 1
	vtex.height = 256
	vtex.fill = GradientTexture2D.FILL_LINEAR
	vtex.fill_from = Vector2(0.5, 0.0)
	vtex.fill_to = Vector2(0.5, 1.0)
	vtex.gradient = vgrad

	_atmosphere_rect = TextureRect.new()
	_atmosphere_rect.name = "HallAtmosphere"
	_atmosphere_rect.texture = vtex
	_atmosphere_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_atmosphere_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_atmosphere_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_parallax_layer.add_child(_atmosphere_rect)
	_atmosphere_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var add_mat := CanvasItemMaterial.new()
	add_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD

	# Smooth feathered radial stained-glass glow + delicate chandelier crystal glints (zero hard edges)
	_window_glow_layer = Node2D.new()
	_window_glow_layer.name = "WindowAndChandelierFx"
	_window_glow_layer.material = add_mat
	_bg_parallax_layer.add_child(_window_glow_layer)

	var wg_grad := Gradient.new()
	wg_grad.offsets = PackedFloat32Array([0.0, 0.35, 0.72, 1.0])
	wg_grad.colors = PackedColorArray([
		Color(1.0, 0.90, 0.76, 1.0),
		Color(1.0, 0.86, 0.72, 0.42),
		Color(1.0, 0.82, 0.68, 0.08),
		Color(1.0, 0.80, 0.66, 0.0),
	])
	var wg_tex := GradientTexture2D.new()
	wg_tex.width = 128
	wg_tex.height = 128
	wg_tex.fill = GradientTexture2D.FILL_RADIAL
	wg_tex.fill_from = Vector2(0.5, 0.5)
	wg_tex.fill_to = Vector2(1.0, 0.5)
	wg_tex.gradient = wg_grad

	_window_glows.clear()
	for spec in [
		{"fx": 0.255, "fy": 0.24, "r": 0.24, "col": Color(1.0, 0.88, 0.74, 0.14), "phase": 0.0},
		{"fx": 0.375, "fy": 0.24, "r": 0.22, "col": Color(0.96, 0.84, 0.96, 0.12), "phase": 1.1},
		{"fx": 0.735, "fy": 0.10, "r": 0.20, "col": Color(1.0, 0.90, 0.72, 0.11), "phase": 2.2},
	]:
		var wg_sp := Sprite2D.new()
		wg_sp.texture = wg_tex
		wg_sp.modulate = spec.col
		_window_glow_layer.add_child(wg_sp)
		_window_glows.append({
			"node": wg_sp,
			"fx": spec.fx,
			"fy": spec.fy,
			"radius_frac": spec.r,
			"base_a": spec.col.a,
			"phase": spec.phase,
		})

	var spk_grad := Gradient.new()
	spk_grad.offsets = PackedFloat32Array([0.0, 0.25, 0.60, 1.0])
	spk_grad.colors = PackedColorArray([
		Color(1.0, 0.98, 0.90, 1.0),
		Color(1.0, 0.92, 0.74, 0.45),
		Color(1.0, 0.86, 0.58, 0.08),
		Color(1.0, 0.82, 0.52, 0.0),
	])
	var spk_tex := GradientTexture2D.new()
	spk_tex.width = 64
	spk_tex.height = 64
	spk_tex.fill = GradientTexture2D.FILL_RADIAL
	spk_tex.fill_from = Vector2(0.5, 0.5)
	spk_tex.fill_to = Vector2(1.0, 0.5)
	spk_tex.gradient = spk_grad

	_chandelier_glints.clear()
	var drops := [
		Vector2(0.458, 0.036),
		Vector2(0.480, 0.056),
		Vector2(0.502, 0.028),
		Vector2(0.525, 0.058),
		Vector2(0.548, 0.038),
		Vector2(0.568, 0.052),
	]
	for i in drops.size():
		var holder := Node2D.new()
		var core := Sprite2D.new()
		core.texture = spk_tex
		core.scale = Vector2(0.24, 0.24)
		var ray_h := Sprite2D.new()
		ray_h.texture = spk_tex
		ray_h.scale = Vector2(0.56, 0.055)
		var ray_v := Sprite2D.new()
		ray_v.texture = spk_tex
		ray_v.scale = Vector2(0.055, 0.48)
		holder.add_child(core)
		holder.add_child(ray_h)
		holder.add_child(ray_v)
		_window_glow_layer.add_child(holder)
		_chandelier_glints.append({
			"node": holder,
			"fx": drops[i].x,
			"fy": drops[i].y,
			"phase": float(i) * 1.15,
		})

	# Volumetric diagonal Tyndall sunbeams from the stained-glass windows
	_sunbeams_layer = _SunbeamsNode.new()
	_sunbeams_layer.name = "SunbeamsLayer"
	_sunbeams_layer.material = add_mat
	_bg_parallax_layer.add_child(_sunbeams_layer)
	_sunbeams_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# Warm golden halo behind the central royal arch
	var arch_grad := Gradient.new()
	arch_grad.offsets = PackedFloat32Array([0.0, 0.35, 0.70, 1.0])
	arch_grad.colors = PackedColorArray([
		Color(1.00, 0.92, 0.72, 0.24),
		Color(0.96, 0.80, 0.50, 0.12),
		Color(0.72, 0.58, 0.40, 0.04),
		Color(0.08, 0.11, 0.20, 0.00),
	])
	var arch_tex := GradientTexture2D.new()
	arch_tex.width = 256
	arch_tex.height = 256
	arch_tex.fill = GradientTexture2D.FILL_RADIAL
	arch_tex.fill_from = Vector2(0.5, 0.5)
	arch_tex.fill_to = Vector2(1.0, 0.5)
	arch_tex.gradient = arch_grad

	_glow_rect = TextureRect.new()
	_glow_rect.name = "ArchWarmGlow"
	_glow_rect.texture = arch_tex
	_glow_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_glow_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_glow_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_parallax_layer.add_child(_glow_rect)

	var floor_grad := Gradient.new()
	floor_grad.offsets = PackedFloat32Array([0.0, 0.50, 1.0])
	floor_grad.colors = PackedColorArray([
		Color(0.92, 0.76, 0.50, 0.16),
		Color(0.52, 0.42, 0.32, 0.07),
		Color(0.10, 0.12, 0.20, 0.00),
	])
	var floor_tex := GradientTexture2D.new()
	floor_tex.width = 256
	floor_tex.height = 256
	floor_tex.fill = GradientTexture2D.FILL_RADIAL
	floor_tex.fill_from = Vector2(0.5, 0.5)
	floor_tex.fill_to = Vector2(1.0, 0.5)
	floor_tex.gradient = floor_grad

	_floor_glow_rect = TextureRect.new()
	_floor_glow_rect.name = "FloorWarmBounce"
	_floor_glow_rect.texture = floor_tex
	_floor_glow_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_floor_glow_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_floor_glow_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_parallax_layer.add_child(_floor_glow_rect)


func _build_dust_motes() -> void:
	_dust_layer = Node2D.new()
	_dust_layer.name = "SunlitDustLayer"
	var add_mat := CanvasItemMaterial.new()
	add_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_dust_layer.material = add_mat
	add_child(_dust_layer)

	var dgrad := Gradient.new()
	dgrad.offsets = PackedFloat32Array([0.0, 0.42, 1.0])
	dgrad.colors = PackedColorArray([
		Color(1.0, 0.96, 0.80, 1.0),
		Color(1.0, 0.86, 0.52, 0.45),
		Color(1.0, 0.82, 0.42, 0.0),
	])
	var mote_tex := GradientTexture2D.new()
	mote_tex.width = 32
	mote_tex.height = 32
	mote_tex.fill = GradientTexture2D.FILL_RADIAL
	mote_tex.fill_from = Vector2(0.5, 0.5)
	mote_tex.fill_to = Vector2(1.0, 0.5)
	mote_tex.gradient = dgrad

	var rng := RandomNumberGenerator.new()
	rng.seed = 20261124
	for _i in 36:
		var sp := Sprite2D.new()
		sp.texture = mote_tex
		var sc := rng.randf_range(0.26, 0.64)
		sp.scale = Vector2(sc, sc)
		_dust_layer.add_child(sp)
		_dust_motes.append({
			"node": sp,
			"fx": rng.randf_range(0.16, 0.90),
			"fy": rng.randf_range(0.06, 0.84),
			"rise": rng.randf_range(0.012, 0.032),
			"drift": rng.randf_range(0.008, 0.022),
			"sway": rng.randf_range(0.006, 0.018),
			"freq": rng.randf_range(0.5, 1.4),
			"phase": rng.randf_range(0.0, TAU),
			"base_a": rng.randf_range(0.42, 0.88),
		})
	_update_dust(0.0)


func _make_sprite(file_name: String, pos: Vector2, sc := Vector2.ONE, rot_deg := 0.0) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.texture = _load_png(file_name)
	sp.position = pos
	sp.scale = sc
	sp.rotation_degrees = rot_deg
	_stage_root.add_child(sp)
	return sp


func _build_architecture() -> void:
	# Strictly ordered back-to-front with zero z_index so SelectStage never paints over STS2 InfoPanel or transitions.
	# 1. Back ceremonial spears & drapes
	_make_sprite("spear.png", Vector2(-382, -395), Vector2(0.74, 0.74), -3.5)
	_make_sprite("spear.png", Vector2(386, -395), Vector2(-0.74, 0.74), 3.5)
	_make_sprite("drape_side.png", Vector2(-282, -460), Vector2(0.58, 0.58), 4.0)
	_make_sprite("drape_side.png", Vector2(282, -460), Vector2(-0.58, 0.58), -4.0)
	_make_sprite("drape_top.png", Vector2(-175, -608), Vector2(0.60, 0.60), 6.0)
	_make_sprite("drape_top.png", Vector2(175, -608), Vector2(-0.60, 0.60), -6.0)

	# 2. Central arch door
	_make_sprite("arch_door.png", Vector2(0, -402), Vector2(0.92, 0.92), 0.0)

	# 3. Stepped marble dais, carpeted stairs, red carpet & actor shadows
	_make_sprite("steps_marble.png", Vector2(-8, -48), Vector2(1.36, 1.06), 0.0)
	_make_sprite("steps_carpet.png", Vector2(0, -40), Vector2(1.10, 1.00), 0.0)
	_make_sprite("red_carpet.png", Vector2(0, 18), Vector2(0.96, 1.08), 0.0)

	_shadow_node = _FloorShadows.new()
	_stage_root.add_child(_shadow_node)

	# 4. Flanking marble pillars & balusters
	_make_sprite("pillar_left.png", Vector2(-246, -365), Vector2(0.94, 0.94), 0.0)
	_make_sprite("pillar_right.png", Vector2(246, -372), Vector2(0.90, 0.90), 0.0)
	_make_sprite("baluster_left.png", Vector2(-362, -196), Vector2(0.68, 0.68), 0.0)
	_make_sprite("baluster_right.png", Vector2(362, -196), Vector2(0.68, 0.68), 0.0)

	# 5. Decorative shield on right dais pedestal
	_make_sprite("pedestal.png", Vector2(436, -92), Vector2(0.64, 0.64), 0.0)
	_make_sprite("crest_shield.png", Vector2(438, -172), Vector2(0.43, 0.43), 6.0)

	# 6. Upper scroll beam, pediment crown, banners & dove
	_make_sprite("marble_beam.png", Vector2(0, -682), Vector2(0.95, 0.95), 0.0)
	_make_sprite("gold_pediment.png", Vector2(0, -776), Vector2(0.87, 0.87), 0.0)
	_banner_left = _make_sprite("crest_banner.png", Vector2(-246, -555), Vector2(0.65, 0.65), 0.0)
	_banner_right = _make_sprite("crest_banner.png", Vector2(246, -555), Vector2(0.65, 0.65), 0.0)
	_make_sprite("dove_body.png", Vector2(284, -736), Vector2(-0.60, 0.60), 0.0)
	_dove_wing = _make_sprite("dove_wing.png", Vector2(294, -748), Vector2(-0.60, 0.60), -6.0)


func _build_characters() -> void:
	tom_actor = SHOWCASE_ACTOR_SCRIPT.new()
	tom_actor.name = "SelectTomActor"
	tom_actor.setup(TOM_LOADING_DIR, TOM_TX_DIR, 1.0)
	var tb: Array = tom_actor.get_wait_bounds()
	var th := maxf(float(tb[3]) - float(tb[1]), 1.0)
	var ts := 445.0 / th
	tom_actor.position = TOM_STAGE_POS
	tom_actor.scale = Vector2(-ts, ts)
	_stage_root.add_child(tom_actor)

	jerry_actor = SHOWCASE_ACTOR_SCRIPT.new()
	jerry_actor.name = "SelectJerryActor"
	jerry_actor.setup(JERRY_LOADING_DIR, JERRY_TX_DIR, 1.0)
	var jb: Array = jerry_actor.get_wait_bounds()
	var jh := maxf(float(jb[3]) - float(jb[1]), 1.0)
	var js := 240.0 / jh
	jerry_actor.position = JERRY_STAGE_POS
	jerry_actor.scale = Vector2(js, js)
	_stage_root.add_child(jerry_actor)


func _build_petals() -> void:
	var textures := [_load_png("petal_1.png"), _load_png("petal_2.png"), _load_png("leaf_gold.png")]
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261123
	for i in 22:
		var tex: Texture2D = textures[i % textures.size()]
		var sp := Sprite2D.new()
		sp.texture = tex
		var s := rng.randf_range(0.065, 0.125)
		sp.scale = Vector2(s, s)
		sp.modulate = Color(1.0, 0.96, 0.94, rng.randf_range(0.55, 0.88))
		_petals_layer.add_child(sp)
		_petals.append({
			"node": sp,
			"x0": rng.randf_range(-580.0, 580.0),
			"y0": rng.randf_range(-780.0, 60.0),
			"vx": rng.randf_range(-28.0, 14.0),
			"vy": rng.randf_range(26.0, 56.0),
			"sway": rng.randf_range(16.0, 42.0),
			"freq": rng.randf_range(0.7, 1.5),
			"spin": rng.randf_range(-1.4, 1.4),
			"phase": rng.randf_range(0.0, TAU),
		})
	_update_petals(0.0)


func _build_left_scrim() -> void:
	# Gentle left-side scrim leaving stained glass vivid while keeping white/gold InfoPanel legible
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.26, 0.44, 1.0])
	grad.colors = PackedColorArray([
		Color(0.03, 0.04, 0.08, 0.34),
		Color(0.03, 0.04, 0.08, 0.20),
		Color(0.03, 0.04, 0.08, 0.00),
		Color(0.03, 0.04, 0.08, 0.00),
	])
	var gtex := GradientTexture2D.new()
	gtex.width = 256
	gtex.height = 1
	gtex.fill = GradientTexture2D.FILL_LINEAR
	gtex.fill_from = Vector2(0.0, 0.5)
	gtex.fill_to = Vector2(1.0, 0.5)
	gtex.gradient = grad

	_scrim_node = TextureRect.new()
	_scrim_node.name = "LeftTextScrim"
	_scrim_node.texture = gtex
	_scrim_node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_scrim_node.stretch_mode = TextureRect.STRETCH_SCALE
	_scrim_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_scrim_node)
	_scrim_node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _layout() -> void:
	var w := size.x if size.x > 1.0 else 1920.0
	var h := size.y if size.y > 1.0 else 1080.0
	var fit := minf(w / 1920.0, h / 1080.0)
	var center_x := w * 0.720
	var floor_y := h * 0.695
	_stage_base_pos = Vector2(center_x, floor_y)

	if _bg_parallax_layer != null:
		var bw := w * 1.03
		var bh := h * 1.03
		_bg_base_pos = Vector2((w - bw) * 0.5, (h - bh) * 0.5)
		_bg_parallax_layer.size = Vector2(bw, bh)
		_bg_parallax_layer.position = _bg_base_pos - _parallax * Vector2(9.0, 4.5)

		if _glow_rect != null:
			var gsize := 1360.0 * fit
			_glow_rect.size = Vector2(gsize, gsize)
			_glow_rect.position = Vector2(bw * 0.720 - gsize * 0.5, bh * 0.38 - gsize * 0.5)

		if _floor_glow_rect != null:
			var fw := 1020.0 * fit
			var fh := 240.0 * fit
			_floor_glow_rect.size = Vector2(fw, fh)
			_floor_glow_rect.position = Vector2(bw * 0.720 - fw * 0.5, bh * 0.695 - fh * 0.32)

		for wg in _window_glows:
			var wg_sp: Sprite2D = wg.node
			wg_sp.position = Vector2(float(wg.fx) * bw, float(wg.fy) * bh)
			var s := (float(wg.radius_frac) * bw) / 64.0
			wg_sp.scale = Vector2(s, s * 1.15)

		for g in _chandelier_glints:
			var holder: Node2D = g.node
			holder.position = Vector2(float(g.fx) * bw, float(g.fy) * bh)

	if _stage_root != null:
		_stage_root.scale = Vector2.ONE * (fit * 0.82)
		_stage_root.position = _stage_base_pos + _parallax * Vector2(3.0, 1.5)

	if _petals_layer != null:
		_petals_layer.scale = Vector2.ONE * (fit * 0.82)
		_petals_layer.position = _stage_base_pos + _parallax * Vector2(11.0, 5.5)


func _effective_select_db() -> float:
	if game_volume_linear <= 0.001:
		return -80.0
	return select_base_db + linear_to_db(game_volume_linear)


func _sync_audio_volume() -> void:
	var db := _effective_select_db()
	if _sfx_player_tom != null:
		_sfx_player_tom.volume_db = db
	if _sfx_player_jerry != null:
		_sfx_player_jerry.volume_db = db


func set_volume_linear(vol: float) -> void:
	game_volume_linear = clampf(vol, 0.0, 2.0)
	_sync_audio_volume()


func set_base_db(db: float) -> void:
	select_base_db = db
	_sync_audio_volume()


func _reset_born_timers() -> void:
	_jerry_born_timer = randf_range(7.0, 10.0)
	_tom_born_timer = randf_range(10.5, 14.5)


func activate(enabled: bool) -> void:
	_active = enabled
	visible = enabled
	set_process(enabled)
	set_process_input(enabled)
	if not enabled:
		stop_select_sfx()
		return
	_parallax = Vector2.ZERO
	_layout()
	_reset_born_timers()
	if tom_actor != null:
		tom_actor.visible = true
		tom_actor.position = TOM_STAGE_POS
		tom_actor.play_official_join()
	if jerry_actor != null:
		jerry_actor.visible = true
		jerry_actor.position = JERRY_STAGE_POS
		jerry_actor.play_official_join()


func play_preview_mode(who := "both", audio_choice := "both") -> void:
	_active = true
	visible = true
	set_process(true)
	set_process_input(true)
	_parallax = Vector2.ZERO
	_layout()
	_reset_born_timers()
	stop_select_sfx()

	var show_tom := who == "both" or who == "tom"
	var show_jerry := who == "both" or who == "jerry"
	if tom_actor != null:
		tom_actor.visible = show_tom
		if show_tom:
			tom_actor.position = TOM_STAGE_POS if who == "both" else Vector2(40.0, -8.0)
			tom_actor.play_official_join()
	if jerry_actor != null:
		jerry_actor.visible = show_jerry
		if show_jerry:
			jerry_actor.position = JERRY_STAGE_POS if who == "both" else Vector2(0.0, -28.0)
			jerry_actor.play_official_join()
	play_select_sfx(audio_choice)


func trigger_born(who := "both", force := false) -> bool:
	var triggered := false
	if (who == "jerry" or who == "both") and jerry_actor != null and jerry_actor.visible:
		if force or jerry_actor.is_idle_ready():
			jerry_actor.play_official_born()
			_jerry_born_timer = randf_range(9.5, 15.0)
			triggered = true
	if (who == "tom" or who == "both") and tom_actor != null and tom_actor.visible:
		if force or tom_actor.is_idle_ready():
			tom_actor.play_official_born()
			_tom_born_timer = randf_range(10.5, 16.0)
			triggered = true
	return triggered


func _is_interactive_ui_control(ctrl: Control) -> bool:
	var cur: Node = ctrl
	for _i in 3:
		if cur == null or not (cur is Control):
			break
		if cur is BaseButton or cur is Slider or cur is LineEdit or cur is TextEdit or cur is OptionButton:
			return true
		var n := str(cur.name).to_lower()
		for kw in ["button", "arrow", "confirm", "embark", "back", "ascension", "info", "seed", "relic", "ready", "toggle", "checkbox", "slider"]:
			if n.contains(kw):
				return true
		cur = cur.get_parent()
	return false


func handle_stage_click_local(local_pt: Vector2) -> bool:
	var jp: Vector2 = jerry_actor.position if jerry_actor != null else JERRY_STAGE_POS
	var tp: Vector2 = tom_actor.position if tom_actor != null else TOM_STAGE_POS
	var jerry_rect := Rect2(jp.x - 135.0, jp.y - 255.0, 270.0, 285.0)
	var tom_rect := Rect2(tp.x - 165.0, tp.y - 455.0, 340.0, 485.0)
	var stage_rect := Rect2(-360.0, -580.0, 720.0, 620.0)
	if jerry_actor != null and jerry_actor.visible and jerry_rect.has_point(local_pt):
		return trigger_born("jerry", false)
	if tom_actor != null and tom_actor.visible and tom_rect.has_point(local_pt):
		return trigger_born("tom", false)
	if stage_rect.has_point(local_pt):
		return trigger_born("both", false)
	return false


func _input(event: InputEvent) -> void:
	if not _active or not is_visible_in_tree() or _stage_root == null:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			var vp := get_viewport()
			if vp == null:
				return
			var hovered := vp.gui_get_hovered_control()
			if hovered != null and _is_interactive_ui_control(hovered):
				return
			var click_pos := vp.get_mouse_position()
			var local_pt: Vector2 = _stage_root.get_global_transform_with_canvas().affine_inverse() * click_pos
			handle_stage_click_local(local_pt)


func play_select_sfx(audio_choice := "both") -> void:
	stop_select_sfx()
	_sync_audio_volume()
	if (audio_choice == "both" or audio_choice == "tom") and _sfx_player_tom != null:
		var tom_stream := _load_ogg_path(FULL_SHOW_TOM_SFX)
		if tom_stream != null:
			_sfx_player_tom.stream = tom_stream
			_sfx_player_tom.play()
	if (audio_choice == "both" or audio_choice == "jerry") and _sfx_player_jerry != null:
		var jerry_stream := _load_ogg_path(FULL_SHOW_JERRY_SFX)
		if jerry_stream != null:
			_sfx_player_jerry.stream = jerry_stream
			_sfx_player_jerry.play()


func stop_select_sfx() -> void:
	if _sfx_player_tom != null:
		_sfx_player_tom.stop()
	if _sfx_player_jerry != null:
		_sfx_player_jerry.stop()


func _exit_tree() -> void:
	stop_select_sfx()


func step_preview(seconds: float) -> void:
	_clock += seconds
	_update_stage_motion(_clock)
	_update_dust(_clock)
	_update_petals(_clock)
	if jerry_actor != null and jerry_actor.visible:
		jerry_actor.step_preview(seconds)
	if tom_actor != null and tom_actor.visible:
		tom_actor.step_preview(seconds)


func _process(delta: float) -> void:
	if not _active or not is_visible_in_tree():
		return
	_clock += delta
	_update_parallax(delta)
	_update_stage_motion(_clock)
	_update_dust(_clock)
	_update_petals(_clock)
	if jerry_actor != null and jerry_actor.visible and jerry_actor.is_idle_ready():
		_jerry_born_timer -= delta
		if _jerry_born_timer <= 0.0:
			trigger_born("jerry", false)
	if tom_actor != null and tom_actor.visible and tom_actor.is_idle_ready():
		_tom_born_timer -= delta
		if _tom_born_timer <= 0.0:
			trigger_born("tom", false)


func _update_parallax(delta: float) -> void:
	var vp := get_viewport()
	if vp == null or size.x <= 1.0 or size.y <= 1.0:
		return
	var norm := (vp.get_mouse_position() / size - Vector2(0.5, 0.5)) * 2.0
	var target := Vector2(clampf(norm.x, -1.0, 1.0), clampf(norm.y, -1.0, 1.0))
	_parallax = _parallax.lerp(target, clampf(delta * 4.5, 0.0, 1.0))
	if _bg_parallax_layer != null:
		_bg_parallax_layer.position = _bg_base_pos - _parallax * Vector2(9.0, 4.5)
	if _stage_root != null:
		_stage_root.position = _stage_base_pos + _parallax * Vector2(3.0, 1.5)
	if _petals_layer != null:
		_petals_layer.position = _stage_base_pos + _parallax * Vector2(11.0, 5.5)


func _update_stage_motion(t: float) -> void:
	if _banner_left != null:
		_banner_left.rotation_degrees = sin(t * 1.4) * 2.4
	if _banner_right != null:
		_banner_right.rotation_degrees = sin(t * 1.4 + 0.8) * 2.4
	if _dove_wing != null:
		_dove_wing.rotation_degrees = -6.0 + sin(t * 4.5) * 6.0
	for wg in _window_glows:
		var wg_sp: Sprite2D = wg.node
		var w_pulse := 0.84 + 0.16 * sin(t * 0.85 + float(wg.phase))
		wg_sp.modulate.a = float(wg.base_a) * w_pulse
	for g in _chandelier_glints:
		var holder: Node2D = g.node
		var tw := pow(0.5 + 0.5 * sin(t * 2.1 + float(g.phase)), 2.2)
		holder.modulate.a = 0.14 + 0.48 * tw
		var sc := 0.55 + 0.45 * tw
		holder.scale = Vector2(sc, sc)
	if _sunbeams_layer != null:
		_sunbeams_layer.t = t
		_sunbeams_layer.queue_redraw()


func _update_dust(t: float) -> void:
	var w := size.x if size.x > 1.0 else 1920.0
	var h := size.y if size.y > 1.0 else 1080.0
	for m in _dust_motes:
		var sp: Sprite2D = m.node
		var fy := fposmod(float(m.fy) - t * float(m.rise) + 1.0, 0.84) + 0.05
		var fx := float(m.fx) + t * float(m.drift) * 0.25 + sin(t * float(m.freq) + float(m.phase)) * float(m.sway)
		fx = fposmod(fx - 0.14, 0.78) + 0.14
		sp.position = Vector2(fx * w + _parallax.x * 6.0, fy * h + _parallax.y * 3.0)
		var pulse := 0.55 + 0.45 * sin(t * (1.2 + float(m.freq)) + float(m.phase))
		sp.modulate.a = float(m.base_a) * pulse


func _update_petals(t: float) -> void:
	for p in _petals:
		var span_y := 860.0
		var raw_y: float = p.y0 + p.vy * t
		var wrapped_y := fposmod(raw_y + 800.0, span_y) - 800.0
		var x: float = p.x0 + sin(t * p.freq + p.phase) * p.sway + p.vx * fposmod(t, 12.0) * 0.35
		x = fposmod(x + 620.0, 1240.0) - 620.0
		var sp: Sprite2D = p.node
		sp.position = Vector2(x, wrapped_y)
		sp.rotation = p.phase + t * p.spin
		var fade := clampf(1.0 - maxf(wrapped_y + 120.0, 0.0) / 220.0, 0.0, 1.0)
		sp.modulate.a = 0.72 * fade


class _SunbeamsNode extends Control:
	var t := 0.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var w := size.x if size.x > 1.0 else 1920.0
		var h := size.y if size.y > 1.0 else 1080.0

		_draw_beam(w, h, 0.205, 0.320, 0.455, 0.920, 0.630, 0.875, sin(t * 0.55) * 0.012 + 0.11, Color(1.00, 0.88, 0.68))
		_draw_beam(w, h, 0.335, 0.430, 0.575, 0.885, 0.735, 0.840, sin(t * 0.62 + 1.4) * 0.012 + 0.10, Color(0.98, 0.84, 0.88))
		_draw_beam(w, h, 0.655, 0.815, 0.840, 0.785, 1.000, 0.720, sin(t * 0.48 + 2.6) * 0.010 + 0.08, Color(1.00, 0.90, 0.70))

	func _draw_beam(w: float, h: float, tx0: float, tx1: float, bx0: float, by0: float, bx1: float, by1: float, base_a: float, col: Color) -> void:
		var shift := sin(t * 0.4) * 6.0
		var t_mid := (tx0 + tx1) * 0.5 * w + shift
		var b_mid_x := (bx0 + bx1) * 0.5 * w + shift
		var b_mid_y := (by0 + by1) * 0.5 * h

		# Left half fades smoothly from 0 at outer left edge to base_a at beam spine
		var l_pts := PackedVector2Array([
			Vector2(tx0 * w - 26.0 + shift, 0.0),
			Vector2(t_mid, 0.0),
			Vector2(b_mid_x, b_mid_y),
			Vector2(bx0 * w - 38.0 + shift, by0 * h),
		])
		var l_cols := PackedColorArray([
			Color(col.r, col.g, col.b, 0.0),
			Color(col.r, col.g, col.b, base_a),
			Color(col.r, col.g, col.b, base_a * 0.12),
			Color(col.r, col.g, col.b, 0.0),
		])
		draw_polygon(l_pts, l_cols)

		# Right half mirrors smoothly from base_a at beam spine back to 0 at outer right edge
		var r_pts := PackedVector2Array([
			Vector2(t_mid, 0.0),
			Vector2(tx1 * w + 26.0 + shift, 0.0),
			Vector2(bx1 * w + 38.0 + shift, by1 * h),
			Vector2(b_mid_x, b_mid_y),
		])
		var r_cols := PackedColorArray([
			Color(col.r, col.g, col.b, base_a),
			Color(col.r, col.g, col.b, 0.0),
			Color(col.r, col.g, col.b, 0.0),
			Color(col.r, col.g, col.b, base_a * 0.12),
		])
		draw_polygon(r_pts, r_cols)


class _FloorShadows extends Node2D:
	func _draw() -> void:
		_draw_ellipse(Vector2(-105, -24), 86.0, 20.0, Color(0.05, 0.03, 0.05, 0.42))
		_draw_ellipse(Vector2(148, -2), 110.0, 24.0, Color(0.05, 0.03, 0.05, 0.44))

	func _draw_ellipse(center: Vector2, rx: float, ry: float, color: Color) -> void:
		var pts := PackedVector2Array()
		for i in 24:
			var ang := float(i) * TAU / 24.0
			pts.append(center + Vector2(cos(ang) * rx, sin(ang) * ry))
		draw_colored_polygon(pts, color)
