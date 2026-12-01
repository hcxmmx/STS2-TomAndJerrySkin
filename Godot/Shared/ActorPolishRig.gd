extends CanvasGroup

const GLINT_PERIOD := 2.6
const GLINT_ACTIVE_RATIO := 0.32
const TOM_IDLE_CLIPS := ["fencer_tom_idle"]
const JERRY_IDLE_CLIPS := ["jerry_idle", "jerry_idle1", "jerry_idle_bf"]
const TOM_SWORD_KEY := "10:jianzhong_zs"
const JERRY_SWORD_KEY := "12:fencer_wuqi"

const _PREMUL_SHADER_CODE := "shader_type canvas_item;\nrender_mode unshaded, blend_premul_alpha;\nvarying vec4 tint;\nvoid vertex(){tint=COLOR;}\nvoid fragment(){vec4 p=texture(TEXTURE,UV); COLOR=vec4(p.rgb*tint.rgb*tint.a,p.a*tint.a);}"

const _GLOW_PREMUL_SHADER_CODE := "shader_type canvas_item;\nrender_mode unshaded, blend_premul_alpha;\nvarying vec4 tint;\nvoid vertex(){tint=COLOR;}\nvoid fragment(){vec4 p=texture(TEXTURE,UV); float a=p.a*tint.a; COLOR=vec4(p.rgb*tint.rgb*a,a);}"

const _SWORD_SHADER_CODE := """shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;

uniform float u_glint_enabled = 1.0;
uniform float u_is_tom = 0.0;
uniform float u_time = 0.0;

varying vec4 tint;

void vertex() {
	tint = COLOR;
}

void fragment() {
	vec4 p = texture(TEXTURE, UV);
	float out_a = p.a * tint.a;
	vec3 out_rgb = p.rgb * tint.rgb * tint.a;

	if (u_glint_enabled > 0.5 && out_a > 0.02) {
		vec3 s_rgb = clamp(p.rgb / max(p.a, 0.001), vec3(0.0), vec3(1.0));
		float lum = dot(s_rgb, vec3(0.299, 0.587, 0.114));
		float not_ink = smoothstep(0.26, 0.50, lum);
		float not_gold = 1.0 - smoothstep(0.12, 0.24, s_rgb.r - s_rgb.b);
		float blade_t = (u_is_tom > 0.5)
			? clamp((UV.x - 0.32) / 0.66, 0.0, 1.0)
			: clamp((UV.y - 0.43) / 0.55, 0.0, 1.0);
		float blade_mask = smoothstep(0.0, 0.06, blade_t) * not_ink * not_gold;

		// Cool tempered-steel contrast so specular cold gleams pop cleanly against the blade
		out_rgb *= mix(vec3(1.0), vec3(0.72, 0.79, 0.91), blade_mask * 0.78);

		float cyc = fract(u_time / 2.6);
		if (cyc < 0.32) {
			float prog = cyc / 0.32;
			float center = mix(-0.10, 1.10, prog);
			float d = blade_t - center;
			float core = exp(-d * d * 210.0);
			float bevel = exp(-d * d * 48.0);
			float env = sin(prog * 3.14159265);
			vec3 edge_tint = mix(vec3(0.55, 0.88, 1.0), vec3(1.0, 0.90, 0.52), smoothstep(-0.08, 0.08, d));
			vec3 glint_col = mix(edge_tint, vec3(1.12, 1.10, 1.06), clamp(core * 1.15, 0.0, 1.0));
			float glint_w = clamp((core * 1.0 + bevel * 0.55) * env * blade_mask, 0.0, 0.98);
			out_rgb = mix(out_rgb, glint_col * tint.rgb * out_a, glint_w);
		}
	}

	COLOR = vec4(out_rgb, out_a);
}
"""

const _POLISH_SHADER_CODE := """shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform float u_polish_enabled = 1.0;
uniform float u_is_tom = 0.0;
uniform float u_facing = 1.0;
uniform float u_char_height = 180.0;
uniform float u_flash = 0.0;
uniform float u_parry_glint = 0.0;

varying vec2 v_local;

void vertex() {
	v_local = VERTEX;
}

void fragment() {
	vec4 c = textureLod(screen_texture, SCREEN_UV, 0.0);
	if (c.a <= 0.0005) {
		COLOR = vec4(0.0);
	} else {
		vec3 rgb = clamp(c.rgb / c.a, vec3(0.0), vec3(1.5));
		float inv_h = 1.0 / max(u_char_height, 1.0);
		float h01 = clamp(-v_local.y * inv_h, 0.0, 1.0);
		float x_norm = clamp(v_local.x / max(u_char_height * 0.45, 1.0), -1.0, 1.0);

		if (u_polish_enabled > 0.5) {
			// 1. Subtle Spire atmosphere grounding (cool boot shadow + warm top light + velvet contrast)
			float ground_w = 1.0 - smoothstep(0.0, 0.44, h01);
			rgb *= mix(vec3(1.0), vec3(0.88, 0.90, 0.96), ground_w * 0.85);
			float crown_w = smoothstep(0.48, 0.95, h01) * (0.85 + 0.15 * x_norm * u_facing);
			rgb *= mix(vec3(1.0), vec3(1.045, 1.028, 0.992), crown_w);
			rgb = mix(rgb, smoothstep(vec3(0.0), vec3(1.0), clamp(rgb, 0.0, 1.0)), 0.055);

			// 2. True outer-silhouette rim light (no internal skeletal seam lines)
			float dy_v = dFdy(v_local.y);
			float ds_y = dFdy(SCREEN_UV.y);
			float up_sign = (dy_v * ds_y >= 0.0) ? -1.0 : 1.0;
			vec2 px = vec2(SCREEN_PIXEL_SIZE.x, up_sign * SCREEN_PIXEL_SIZE.y);

			float inner_mask = smoothstep(0.18, 0.68, c.a) * (0.28 + 0.72 * h01);

			float a_ft = textureLod(screen_texture, SCREEN_UV + vec2(u_facing * 2.4 * px.x, 2.2 * px.y), 0.0).a;
			float rim_ft = clamp((c.a - a_ft) / max(c.a, 0.001), 0.0, 1.0) * inner_mask;

			float a_bk = textureLod(screen_texture, SCREEN_UV + vec2(-u_facing * 2.0 * px.x, 1.5 * px.y), 0.0).a;
			float rim_bk = clamp((c.a - a_bk) / max(c.a, 0.001), 0.0, 1.0) * inner_mask;

			vec3 rim_ft_col = vec3(1.0, 0.90, 0.60) * (0.30 + u_parry_glint * 0.36);
			vec3 rim_bk_col = mix(vec3(0.80, 0.87, 1.0), vec3(0.50, 0.82, 1.0), u_is_tom) * (0.20 + u_parry_glint * 0.20);
			rgb = min(rgb + rim_ft_col * rim_ft + rim_bk_col * rim_bk, vec3(1.22));
		}

		if (u_flash > 0.001) {
			rgb = mix(rgb, vec3(1.0, 0.97, 0.91), clamp(u_flash, 0.0, 0.85));
		}

		COLOR *= vec4(rgb, c.a);
	}
}
"""

static var _premul_material: ShaderMaterial
static var _glow_premul_material: ShaderMaterial
static var _sword_shader: Shader
static var _polish_shader: Shader
static var _glow_tex: Texture2D

var actor_ref: Node2D
var _back_drawer: _PremulPartDrawer
var _sword_drawer: _PremulPartDrawer
var _sword_glint_fx: _SwordBladeGlintNode
var _front_drawer: _PremulPartDrawer

var _sword_material: ShaderMaterial
var _polish_material: ShaderMaterial

var _is_tom := false
var _char_height := 180.0
var _polish_enabled := true
var _is_idle := false
var _frozen := false
var _time := 0.0
var _flash_timer := 0.0
var _flash_dur := 0.11
var _flash_peak := 0.0
var _parry_timer := 0.0
var _parry_dur := 0.18
var _parry_peak := 0.0

var _last_slices_draws: Array = []
var _last_slices_idle := false
var _last_slices_polish := true
var _was_glint_active := false

var _u_polish := -1.0
var _u_is_tom := -1.0
var _u_facing := 0.0
var _u_height := -1.0
var _u_flash := -1.0
var _u_parry := -1.0
var _u_glint := -1.0
var _u_time := -1.0


static func _ensure_shaders() -> void:
	if _premul_material == null:
		var ps := Shader.new()
		ps.code = _PREMUL_SHADER_CODE
		_premul_material = ShaderMaterial.new()
		_premul_material.shader = ps
	if _glow_premul_material == null:
		var gs := Shader.new()
		gs.code = _GLOW_PREMUL_SHADER_CODE
		_glow_premul_material = ShaderMaterial.new()
		_glow_premul_material.shader = gs
	if _sword_shader == null:
		_sword_shader = Shader.new()
		_sword_shader.code = _SWORD_SHADER_CODE
	if _polish_shader == null:
		_polish_shader = Shader.new()
		_polish_shader.code = _POLISH_SHADER_CODE
	if _glow_tex == null:
		var grad := Gradient.new()
		grad.offsets = PackedFloat32Array([0.0, 0.24, 0.58, 1.0])
		grad.colors = PackedColorArray([
			Color(1.0, 1.0, 1.0, 1.0),
			Color(1.0, 0.99, 0.94, 0.72),
			Color(0.90, 0.96, 1.0, 0.18),
			Color(0.85, 0.94, 1.0, 0.0),
		])
		var gtex := GradientTexture2D.new()
		gtex.width = 64
		gtex.height = 64
		gtex.fill = GradientTexture2D.FILL_RADIAL
		gtex.fill_from = Vector2(0.5, 0.5)
		gtex.fill_to = Vector2(1.0, 0.5)
		gtex.gradient = grad
		_glow_tex = gtex


func setup(p_actor: Node2D, p_is_tom: bool, p_char_height: float) -> void:
	_ensure_shaders()
	actor_ref = p_actor
	_is_tom = p_is_tom
	_char_height = maxf(p_char_height, 1.0)
	_time = (GLINT_PERIOD * 0.5) if p_is_tom else 0.0

	fit_margin = 18.0
	clear_margin = 18.0
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR

	_polish_material = ShaderMaterial.new()
	_polish_material.shader = _polish_shader
	material = _polish_material

	_sword_material = ShaderMaterial.new()
	_sword_material.shader = _sword_shader

	if _back_drawer == null:
		_back_drawer = _PremulPartDrawer.new()
		_back_drawer.name = "BackPartDrawer"
		_back_drawer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_back_drawer.material = _premul_material
		add_child(_back_drawer)

		_sword_drawer = _PremulPartDrawer.new()
		_sword_drawer.name = "IdleSwordDrawer"
		_sword_drawer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_sword_drawer.material = _sword_material
		add_child(_sword_drawer)

		_sword_glint_fx = _SwordBladeGlintNode.new()
		_sword_glint_fx.name = "SwordBladeGlint"
		_sword_glint_fx.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_sword_glint_fx.material = _glow_premul_material
		_sword_glint_fx.glow_tex = _glow_tex
		_sword_glint_fx.is_tom = _is_tom
		add_child(_sword_glint_fx)

		_front_drawer = _PremulPartDrawer.new()
		_front_drawer.name = "FrontPartDrawer"
		_front_drawer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_front_drawer.material = _premul_material
		add_child(_front_drawer)

	_rebuild_draw_slices()
	_sync_uniforms()


func set_polish_enabled(enabled: bool) -> void:
	_polish_enabled = enabled
	_sync_uniforms()
	_queue_drawers()


func trigger_hit_flash(peak := 0.76, duration := 0.11) -> void:
	_flash_peak = clampf(peak, 0.0, 0.90)
	_flash_dur = maxf(duration, 0.02)
	_flash_timer = _flash_dur
	_sync_uniforms()


func trigger_parry_glint(peak := 0.85, duration := 0.18) -> void:
	_parry_peak = clampf(peak, 0.0, 1.0)
	_parry_dur = maxf(duration, 0.02)
	_parry_timer = _parry_dur
	_sync_uniforms()


func clear_transients() -> void:
	_flash_timer = 0.0
	_flash_peak = 0.0
	_parry_timer = 0.0
	_parry_peak = 0.0
	_sync_uniforms()


func request_redraw() -> void:
	_rebuild_draw_slices()
	_sync_uniforms()
	_queue_drawers()


func set_frozen(enabled: bool) -> void:
	_frozen = enabled


func set_cycle_time(abs_time: float) -> void:
	var offset := (GLINT_PERIOD * 0.5) if _is_tom else 0.0
	_time = fmod(offset + maxf(abs_time, 0.0), 420.0)
	_sync_uniforms()
	var glint_now := _is_idle and _polish_enabled and (fposmod(_time, GLINT_PERIOD) / GLINT_PERIOD) < GLINT_ACTIVE_RATIO
	if (glint_now or _was_glint_active) and _sword_glint_fx != null and not _sword_glint_fx.sword_part.is_empty():
		_sword_glint_fx.queue_redraw()
		if _sword_drawer != null:
			_sword_drawer.queue_redraw()
	_was_glint_active = glint_now


func step_visuals(delta: float) -> void:
	var had_flash := _flash_timer > 0.0
	var had_parry := _parry_timer > 0.0
	var glint_now := false
	if _is_idle and _polish_enabled:
		_time = fmod(_time + delta, 420.0)
		glint_now = (fposmod(_time, GLINT_PERIOD) / GLINT_PERIOD) < GLINT_ACTIVE_RATIO
	if had_flash:
		_flash_timer = maxf(_flash_timer - delta, 0.0)
	if had_parry:
		_parry_timer = maxf(_parry_timer - delta, 0.0)
	var glint_transition := glint_now != _was_glint_active
	if had_flash or had_parry or glint_now or glint_transition:
		_sync_uniforms()
	if (glint_now or glint_transition) and _sword_glint_fx != null and not _sword_glint_fx.sword_part.is_empty():
		_sword_glint_fx.queue_redraw()
		if _sword_drawer != null:
			_sword_drawer.queue_redraw()
	_was_glint_active = glint_now


func _process(delta: float) -> void:
	if _frozen or not is_visible_in_tree():
		return
	step_visuals(delta)


func _queue_drawers() -> void:
	if _back_drawer != null:
		_back_drawer.queue_redraw()
	if _sword_drawer != null:
		_sword_drawer.queue_redraw()
	if _sword_glint_fx != null:
		_sword_glint_fx.queue_redraw()
	if _front_drawer != null:
		_front_drawer.queue_redraw()


func _rebuild_draw_slices() -> void:
	if actor_ref == null or _back_drawer == null:
		return
	var frame_draws: Array = actor_ref.frame_draws
	var clip := str(actor_ref.current_clip)
	var is_idle := (clip in TOM_IDLE_CLIPS) if _is_tom else (clip in JERRY_IDLE_CLIPS)
	if is_idle == _last_slices_idle and _polish_enabled == _last_slices_polish and is_same(frame_draws, _last_slices_draws):
		return
	_last_slices_idle = is_idle
	_last_slices_polish = _polish_enabled
	_last_slices_draws = frame_draws
	_is_idle = is_idle

	var geom: Dictionary = actor_ref.geometry
	var sword_key := TOM_SWORD_KEY if _is_tom else JERRY_SWORD_KEY

	var sword_idx := -1
	if is_idle and _polish_enabled:
		for i in frame_draws.size():
			if str(frame_draws[i].key) == sword_key:
				sword_idx = i
				break

	_back_drawer.geometry = geom
	_sword_drawer.geometry = geom
	_front_drawer.geometry = geom

	if sword_idx >= 0:
		_back_drawer.draws = frame_draws.slice(0, sword_idx)
		var sword_part: Dictionary = frame_draws[sword_idx]
		_sword_drawer.draws = [sword_part]
		_front_drawer.draws = frame_draws.slice(sword_idx + 1, frame_draws.size())
		_sword_glint_fx.sword_part = sword_part
	else:
		_back_drawer.draws = frame_draws
		_sword_drawer.draws = []
		_front_drawer.draws = []
		_sword_glint_fx.sword_part = {}


func _sync_uniforms() -> void:
	if _polish_material == null:
		return
	var flash_val := 0.0
	if _flash_timer > 0.0 and _flash_dur > 0.0:
		var r := _flash_timer / _flash_dur
		flash_val = _flash_peak * r * r * r
	var parry_val := 0.0
	if _parry_timer > 0.0 and _parry_dur > 0.0:
		var r2 := _parry_timer / _parry_dur
		parry_val = _parry_peak * r2 * r2
	var facing_sign := 1.0
	if actor_ref != null and is_inside_tree():
		facing_sign = -1.0 if actor_ref.global_transform.x.x < 0.0 else 1.0
	elif actor_ref != null:
		facing_sign = -1.0 if actor_ref.scale.x < 0.0 else 1.0

	var p_on := 1.0 if _polish_enabled else 0.0
	var tom_val := 1.0 if _is_tom else 0.0
	if p_on != _u_polish:
		_polish_material.set_shader_parameter("u_polish_enabled", p_on)
		_u_polish = p_on
	if tom_val != _u_is_tom:
		_polish_material.set_shader_parameter("u_is_tom", tom_val)
		if _sword_material != null:
			_sword_material.set_shader_parameter("u_is_tom", tom_val)
		_u_is_tom = tom_val
	if facing_sign != _u_facing:
		_polish_material.set_shader_parameter("u_facing", facing_sign)
		_u_facing = facing_sign
	if _char_height != _u_height:
		_polish_material.set_shader_parameter("u_char_height", _char_height)
		_u_height = _char_height
	if flash_val != _u_flash:
		_polish_material.set_shader_parameter("u_flash", flash_val)
		_u_flash = flash_val
	if parry_val != _u_parry:
		_polish_material.set_shader_parameter("u_parry_glint", parry_val)
		_u_parry = parry_val

	if _sword_material != null:
		if p_on != _u_glint:
			_sword_material.set_shader_parameter("u_glint_enabled", p_on)
			_u_glint = p_on
		if _time != _u_time:
			_sword_material.set_shader_parameter("u_time", _time)
			_u_time = _time

	if _sword_glint_fx != null:
		_sword_glint_fx.enabled = _polish_enabled
		_sword_glint_fx.time = _time


class _PremulPartDrawer extends Node2D:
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


class _SwordBladeGlintNode extends Node2D:
	var glow_tex: Texture2D
	var is_tom := false
	var enabled := true
	var time := 0.0
	var sword_part: Dictionary = {}

	func _draw() -> void:
		if not enabled or glow_tex == null or sword_part.is_empty():
			return
		var cyc := fposmod(time, GLINT_PERIOD) / GLINT_PERIOD
		if cyc >= GLINT_ACTIVE_RATIO:
			return
		var pts: PackedVector2Array = sword_part.get("points", PackedVector2Array())
		var hilt := Vector2.ZERO
		var tip := Vector2.ZERO
		if is_tom and pts.size() >= 37:
			hilt = (pts[35] + pts[36]) * 0.5
			tip = (pts[2] + pts[3]) * 0.5
		elif (not is_tom) and pts.size() >= 25:
			hilt = (pts[3] + pts[24]) * 0.5
			tip = (pts[13] + pts[14]) * 0.5
		else:
			return

		var dir := tip - hilt
		if dir.length_squared() < 4.0:
			return
		var ang := dir.angle()
		var prog := cyc / GLINT_ACTIVE_RATIO
		var env := sin(prog * PI)
		var glint_pos := hilt.lerp(tip, clampf(prog * 1.12 - 0.06, 0.08, 1.0))

		# Elongated along-blade cold-white sheen + subtle cross sparkle
		var along_scale := Vector2(0.55, 0.13) if is_tom else Vector2(0.38, 0.11)
		var cross_scale := Vector2(0.09, 0.34) if is_tom else Vector2(0.08, 0.26)
		_draw_rot_glow(glint_pos, ang, along_scale, Color(1.0, 0.99, 0.94, 0.68 * env))
		_draw_rot_glow(glint_pos, ang, cross_scale, Color(0.86, 0.95, 1.0, 0.52 * env))

		# Crisp 4-point blade-tip cold star twinkle near end of sweep
		if prog > 0.54:
			var tip_env := sin(clampf((prog - 0.54) / 0.44, 0.0, 1.0) * PI)
			var star_pos := hilt.lerp(tip, 0.94)
			var s := 0.34 if is_tom else 0.25
			_draw_rot_glow(star_pos, 0.0, Vector2(s * 0.55, s * 0.55), Color(1.0, 1.0, 0.96, 0.88 * tip_env))
			_draw_rot_glow(star_pos, 0.0, Vector2(s * 1.35, s * 0.16), Color(0.95, 0.98, 1.0, 0.82 * tip_env))
			_draw_rot_glow(star_pos, 0.0, Vector2(s * 0.16, s * 1.35), Color(0.95, 0.98, 1.0, 0.82 * tip_env))

	func _draw_rot_glow(pos: Vector2, rot: float, scl: Vector2, col: Color) -> void:
		draw_set_transform(pos, rot, scl)
		draw_texture(glow_tex, Vector2(-32.0, -32.0), col)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
