extends Node

const VfxPlayerScript = preload("res://Shared/VfxPlayer.gd")
const CombatFxLayerScript = preload("res://Shared/CombatFxLayer.gd")

signal state_changed(summary: String)

static var audio_cache: Dictionary = {}

var actor: Node2D
var fx_layer: Node2D
var vfx_nodes: Array = []
var audio_player: AudioStreamPlayer
var config: Dictionary = {}

var allow_vfx := true
var allow_micro_physics := true
var audio_enabled := true
var sfx_volume_linear := 1.0
var global_speed := 1.0
var low_health := false
var last_sfx_name := ""
var _role_hint := "jerry"

var current_segments: Array = []
var segment_index := 0
var segment_elapsed := 0.0
var segment_hold := 0.0
var _afterimage_active := false
var _afterimage_timer := 0.0
var active_action_name := "待机"
var is_playing := false
var is_dead := false
var combat_ended := false
var capture_frozen := false

var combo_group_id := ""
var combo_stage_idx := 0

var start_offset := Vector2.ZERO
var tween_offset := Vector2.ZERO
var physics_scale := Vector2.ONE
var move_elapsed := 0.0
var move_duration := 0.0

var _intro_offset := Vector2.ZERO
var _phys_offset := Vector2.ZERO
var _shake_offset := Vector2.ZERO
var _phys_mode := ""
var _phys_elapsed := 0.0
var _phys_duration := 0.0
var _phys_peak_vec := Vector2.ZERO
var _phys_overshoot_vec := Vector2.ZERO
var _phys_shake_amp := 0.0
var _phys_shake_dur := 0.0
var _phys_scale_peak := Vector2.ONE
var _phys_scale_dur := 0.0
var _action_kind := ""


static func load_ogg(res_path: String) -> AudioStreamOggVorbis:
	if audio_cache.has(res_path):
		return audio_cache[res_path]
	if not FileAccess.file_exists(res_path):
		push_error("Missing audio: " + res_path)
		return null
	var bytes := FileAccess.get_file_as_bytes(res_path)
	var stream := AudioStreamOggVorbis.load_from_buffer(bytes)
	audio_cache[res_path] = stream
	return stream


func setup(p_actor: Node2D, p_config: Dictionary) -> void:
	actor = p_actor
	config = p_config
	var role_hint := "tom" if str(config.get("idle", {}).get("clip", "")).begins_with("fencer_tom") else "jerry"
	_role_hint = role_hint
	fx_layer = CombatFxLayerScript.new()
	fx_layer.name = "CombatFxLayer"
	actor.add_child(fx_layer)
	fx_layer.setup(actor, role_hint)
	for _i in 2:
		var vnode := VfxPlayerScript.new()
		actor.add_child(vnode)
		vfx_nodes.append(vnode)
	audio_player = AudioStreamPlayer.new()
	audio_player.bus = "SFX" if AudioServer.get_bus_index("SFX") >= 0 else "Master"
	add_child(audio_player)
	return_to_idle()


func set_ambient_halo(enabled: bool) -> void:
	if fx_layer != null:
		fx_layer.set_ambient_halo(enabled)


func stop_audio() -> void:
	if audio_player != null:
		audio_player.stop()


func set_sfx_volume(vol: float) -> void:
	sfx_volume_linear = clampf(vol, 0.0, 2.0)
	if audio_player != null:
		audio_player.volume_db = -80.0 if sfx_volume_linear <= 0.001 else linear_to_db(sfx_volume_linear)


func set_low_health(value: bool) -> void:
	low_health = value
	if not is_playing and not is_dead:
		return_to_idle()


func set_micro_physics_enabled(enabled: bool) -> void:
	allow_micro_physics = enabled
	if not enabled:
		_reset_micro_physics()
		if actor != null and actor.has_method("clear_polish_transients"):
			actor.clear_polish_transients()


func _reset_micro_physics() -> void:
	_phys_offset = Vector2.ZERO
	_shake_offset = Vector2.ZERO
	_phys_mode = ""
	_phys_elapsed = 0.0
	_phys_duration = 0.0
	_phys_peak_vec = Vector2.ZERO
	_phys_overshoot_vec = Vector2.ZERO
	_phys_shake_amp = 0.0
	_phys_shake_dur = 0.0
	_phys_scale_peak = Vector2.ONE
	_phys_scale_dur = 0.0
	physics_scale = Vector2.ONE
	tween_offset = _intro_offset


func reset_combo() -> void:
	combo_stage_idx = 0


func return_to_idle() -> void:
	capture_frozen = false
	is_playing = false
	is_dead = false
	_afterimage_active = false
	_afterimage_timer = 0.0
	current_segments = []
	segment_index = 0
	move_duration = 0.0
	_intro_offset = Vector2.ZERO
	_action_kind = ""
	_reset_micro_physics()
	if actor != null and actor.has_method("clear_polish_transients"):
		actor.clear_polish_transients()
	_clear_vfx()
	var idle_key := "low_health_idle" if (low_health and config.has("low_health_idle")) else "idle"
	var idle_cfg: Dictionary = config.get(idle_key, config.get("idle", {}))
	actor.return_to_idle = false
	actor.speed = global_speed
	actor.play(str(idle_cfg.get("clip", "")), true)
	active_action_name = "残血待机(idle1)" if idle_key == "low_health_idle" else "待机"
	last_sfx_name = ""
	state_changed.emit(active_action_name)


func _clear_vfx() -> void:
	for vnode in vfx_nodes:
		vnode.clear()
		vnode.show_behind_parent = false


func _play_sfx_list(sfx_list: Array, base_pitch := 1.0) -> void:
	if not audio_enabled or sfx_list.is_empty() or actor == null or not actor.is_visible_in_tree():
		return
	var chosen := str(sfx_list[randi() % sfx_list.size()])
	var stream := load_ogg(chosen)
	if stream != null and audio_player != null:
		audio_player.stream = stream
		audio_player.volume_db = -80.0 if sfx_volume_linear <= 0.001 else linear_to_db(sfx_volume_linear)
		audio_player.pitch_scale = clampf(base_pitch * clampf(global_speed, 0.5, 1.5), 0.5, 2.0)
		audio_player.play()
		last_sfx_name = chosen.get_file()


func _start_segment(idx: int) -> void:
	segment_index = idx
	var seg: Dictionary = current_segments[idx]
	var clip := str(seg.clip)
	var start_t := float(seg.get("start", 0.0))
	var end_t := float(seg.get("end", -1.0))
	var seg_speed := float(seg.get("speed", 1.0))
	var rep := bool(seg.get("loop", false)) or bool(seg.get("stay", false))

	actor.return_to_idle = false
	actor.speed = seg_speed * global_speed
	actor.play_range(clip, start_t, end_t, rep)
	segment_elapsed = 0.0
	segment_hold = float(seg.get("hold_duration", 0.0)) / maxf(global_speed, 0.05)

	_clear_vfx()
	_afterimage_active = allow_vfx and bool(seg.get("afterimage", false))
	_afterimage_timer = 0.03
	if allow_vfx:
		var specs: Array = seg.get("vfx", [])
		for i in specs.size():
			var spec: Dictionary = specs[i]
			if i >= vfx_nodes.size():
				var extra := VfxPlayerScript.new()
				actor.add_child(extra)
				vfx_nodes.append(extra)
			var vnode: Node2D = vfx_nodes[i]
			var off: Array = spec.get("offset", [0, 0])
			var tint_arr: Variant = spec.get("tint", null)
			if tint_arr is Array and tint_arr.size() >= 3:
				var a := float(tint_arr[3]) if tint_arr.size() >= 4 else 1.0
				vnode.color_boost = Color(float(tint_arr[0]), float(tint_arr[1]), float(tint_arr[2]), a)
			else:
				vnode.color_boost = Color.WHITE
			vnode.show_behind_parent = bool(spec.get("behind", false))
			vnode.speed = global_speed
			vnode.follow_actor(actor, str(spec.get("mount", "actor_origin")), Vector2(float(off[0]), float(off[1])), float(spec.get("scale", 1.0)))
			vnode.play_vfx(
				str(spec.bundle),
				str(spec.anim),
				bool(spec.get("loop", false)),
				float(spec.get("time_scale", 1.0)),
				float(spec.get("start", 0.0)),
				float(spec.get("end", -1.0))
			)
		if fx_layer != null:
			var petal_count := int(seg.get("petals", 0))
			if petal_count > 0:
				fx_layer.spawn_petals(petal_count)
			if bool(seg.get("crest_pulse", false)):
				fx_layer.spawn_crest_pulse()
			elif bool(seg.get("halo_flare", false)):
				fx_layer.flare(0.85)

	if seg.has("sfx"):
		_play_sfx_list(seg.get("sfx", []), float(seg.get("sfx_pitch", 1.0)))

	_apply_segment_micro_physics(idx, clip)

	if bool(seg.get("stay", false)):
		is_dead = true
		is_playing = false
	else:
		is_playing = true

	var sfx_note := (" · 🔊" + last_sfx_name) if not last_sfx_name.is_empty() else ""
	state_changed.emit(active_action_name + sfx_note)


func _apply_segment_micro_physics(idx: int, clip: String) -> void:
	_reset_micro_physics()
	if not allow_micro_physics:
		return
	var spd := maxf(global_speed, 0.25)
	if _action_kind == "block" or (_action_kind == "hit" and _role_hint == "tom"):
		_phys_mode = "rebound"
		_phys_peak_vec = Vector2(-24.0 if _role_hint == "tom" else -20.0, 0.0)
		_phys_overshoot_vec = Vector2(3.5, 0.0)
		_phys_duration = 0.34 / spd
		_phys_shake_amp = 3.2
		_phys_shake_dur = 0.11 / spd
		_phys_scale_peak = Vector2(0.945, 1.05)
		_phys_scale_dur = 0.22 / spd
		if actor != null and actor.has_method("trigger_parry_glint"):
			actor.trigger_parry_glint(0.85, 0.18)
	elif (_action_kind == "hit" and _role_hint == "jerry") or (_action_kind == "dead" and idx == 0):
		_phys_mode = "rebound"
		_phys_peak_vec = Vector2(-18.0, 0.0)
		_phys_overshoot_vec = Vector2(2.5, 0.0)
		_phys_duration = 0.30 / spd
		_phys_shake_amp = 6.8
		_phys_shake_dur = 0.15 / spd
		_phys_scale_peak = Vector2(0.93, 1.06)
		_phys_scale_dur = 0.18 / spd
		if actor != null and actor.has_method("trigger_hit_flash"):
			actor.trigger_hit_flash(0.76, 0.11)
	elif _action_kind == "attack" or _action_kind == "attack_poke":
		if clip in ["jerry_fanji_skill2", "fencer_tom_fangyu_skill", "fencer_tom_gongji_skill1"]:
			_phys_mode = "lunge"
			_phys_overshoot_vec = Vector2(-5.0, 0.0)
			_phys_peak_vec = Vector2(32.0, 0.0)
			_phys_duration = 0.42 / spd
			_phys_scale_peak = Vector2(1.05, 0.96)
			_phys_scale_dur = 0.26 / spd
		elif clip in ["jerry_waltz3_skill", "fencer_tom_kungfu_skill2_3", "fencer_tom_kungfu_skill2_5", "fencer_tom_gongji_skill6"]:
			_phys_mode = "slam"
			_phys_peak_vec = Vector2(22.0, 0.0)
			_phys_duration = 0.38 / spd
			_phys_scale_peak = Vector2(1.06, 0.945)
			_phys_scale_dur = 0.28 / spd
		elif clip == "fencer_tom_kungfu_skill2_4":
			_phys_mode = "lift"
			_phys_peak_vec = Vector2(8.0, -6.0)
			_phys_duration = 0.22 / spd
			_phys_scale_peak = Vector2(0.97, 1.04)
			_phys_scale_dur = 0.22 / spd
		elif clip != "fencer_tom_gongji_skill5_1":
			_phys_mode = "lunge"
			_phys_overshoot_vec = Vector2(-3.5, 0.0)
			_phys_peak_vec = Vector2(22.0, 0.0)
			_phys_duration = 0.34 / spd
			_phys_scale_peak = Vector2(1.038, 0.968)
			_phys_scale_dur = 0.24 / spd
	elif _action_kind == "cast":
		_phys_mode = "slam"
		_phys_peak_vec = Vector2(12.0, 0.0)
		_phys_duration = 0.24 / spd
		_phys_scale_peak = Vector2(1.03, 0.975)
		_phys_scale_dur = 0.20 / spd
	elif _action_kind in ["summon", "power_up", "revive"]:
		_phys_mode = "lift"
		_phys_peak_vec = Vector2(0.0, -3.5)
		_phys_duration = 0.26 / spd
		_phys_scale_peak = Vector2(0.975, 1.035)
		_phys_scale_dur = 0.26 / spd


func _step_micro_physics(delta: float) -> void:
	if _phys_mode.is_empty() and _phys_shake_dur <= 0.0 and _phys_scale_dur <= 0.0:
		return
	_phys_elapsed += delta
	if _phys_duration > 0.0:
		var p := clampf(_phys_elapsed / _phys_duration, 0.0, 1.0)
		match _phys_mode:
			"rebound":
				if p < 0.16:
					var k := sin((p / 0.16) * PI * 0.5)
					_phys_offset = _phys_peak_vec * k
				else:
					var q := (p - 0.16) / 0.84
					var settle := cos(q * PI * 1.15) * pow(1.0 - q, 1.65)
					_phys_offset = _phys_peak_vec * maxf(settle, 0.0) + _phys_overshoot_vec * maxf(-settle, 0.0)
			"lunge":
				if p < 0.10:
					_phys_offset = Vector2.ZERO.lerp(_phys_overshoot_vec, sin((p / 0.10) * PI * 0.5))
				elif p < 0.30:
					var t1 := (p - 0.10) / 0.20
					_phys_offset = _phys_overshoot_vec.lerp(_phys_peak_vec, 1.0 - pow(1.0 - t1, 2.2))
				else:
					var t2 := (p - 0.30) / 0.70
					_phys_offset = _phys_peak_vec.lerp(Vector2.ZERO, t2 * t2 * (3.0 - 2.0 * t2))
			"slam":
				if p < 0.24:
					var t3 := p / 0.24
					_phys_offset = Vector2.ZERO.lerp(_phys_peak_vec, 1.0 - pow(1.0 - t3, 2.0))
				else:
					var t4 := (p - 0.24) / 0.76
					_phys_offset = _phys_peak_vec.lerp(Vector2.ZERO, t4 * t4 * (3.0 - 2.0 * t4))
			"lift":
				_phys_offset = _phys_peak_vec * sin(p * PI)
		if p >= 1.0:
			_phys_offset = Vector2.ZERO
			_phys_mode = ""
			_phys_duration = 0.0
	if _phys_shake_dur > 0.0:
		if _phys_elapsed < _phys_shake_dur:
			var sr := 1.0 - (_phys_elapsed / _phys_shake_dur)
			_shake_offset = Vector2(sin(_phys_elapsed * 95.0) * _phys_shake_amp * sr * sr, cos(_phys_elapsed * 65.0) * _phys_shake_amp * 0.18 * sr * sr)
		else:
			_shake_offset = Vector2.ZERO
			_phys_shake_dur = 0.0
	if _phys_scale_dur > 0.0:
		if _phys_elapsed < _phys_scale_dur:
			var sp := _phys_elapsed / _phys_scale_dur
			var sw := sin(clampf(sp / 0.22, 0.0, 1.0) * PI * 0.5) if sp < 0.22 else pow(1.0 - (sp - 0.22) / 0.78, 1.6)
			physics_scale = Vector2.ONE.lerp(_phys_scale_peak, sw)
		else:
			physics_scale = Vector2.ONE
			_phys_scale_dur = 0.0
	tween_offset = _intro_offset + _phys_offset + _shake_offset


func play_action(action: Dictionary, label_override := "", count_combo_reset := true, action_kind := "") -> void:
	capture_frozen = false
	if count_combo_reset:
		reset_combo()
	is_dead = false
	last_sfx_name = ""
	_action_kind = action_kind
	current_segments = action.get("segments", [])
	if current_segments.is_empty():
		return
	active_action_name = label_override if not label_override.is_empty() else str(action.get("label", action.get("name", "")))
	move_duration = float(action.get("move_duration", 0.0)) / maxf(global_speed, 0.05)
	if action.has("offset") and move_duration > 0.0:
		var off: Array = action.offset
		start_offset = Vector2(float(off[0]), float(off[1]))
		_intro_offset = start_offset
		move_elapsed = 0.0
	else:
		start_offset = Vector2.ZERO
		_intro_offset = Vector2.ZERO
		move_duration = 0.0
	tween_offset = _intro_offset
	_play_sfx_list(action.get("sfx", []), float(action.get("sfx_pitch", 1.0)))
	_start_segment(0)


func is_intro_active() -> bool:
	return is_playing and active_action_name.begins_with("入场")


func mark_combat_ended(play_victory: bool) -> void:
	combat_ended = true
	if is_dead:
		return
	if play_victory and config.has("victory"):
		play_action(config["victory"], "胜利", true, "victory")
	else:
		return_to_idle()


func trigger_simple(key: String, override_vfx_enabled = null) -> void:
	if combat_ended or (is_dead and key != "revive"):
		return
	if key == "revive":
		is_dead = false
	if not config.has(key):
		return
	var action: Dictionary = config[key]
	if override_vfx_enabled == false:
		var clone := action.duplicate(true)
		for seg: Dictionary in clone.segments:
			seg["vfx"] = []
		play_action(clone, str(action.get("label", key)), true, key)
	else:
		play_action(action, str(action.get("label", key)), true, key)


func trigger_attack(requested_group_id := "") -> void:
	if combat_ended or is_dead:
		return
	var groups: Array = config.get("attack_groups", [])
	if groups.is_empty():
		return
	var group: Dictionary = {}
	if not requested_group_id.is_empty():
		for g: Dictionary in groups:
			if str(g.id) == requested_group_id:
				group = g
				break
		if combo_group_id != requested_group_id:
			combo_group_id = requested_group_id
			combo_stage_idx = 0
	else:
		if combo_group_id.is_empty():
			group = groups[randi() % groups.size()]
			combo_group_id = str(group.id)
			combo_stage_idx = 0
		else:
			for g: Dictionary in groups:
				if str(g.id) == combo_group_id:
					group = g
					break
			if group.is_empty() or combo_stage_idx >= group.stages.size():
				group = groups[randi() % groups.size()]
				combo_group_id = str(group.id)
				combo_stage_idx = 0

	var stages: Array = group.stages
	if combo_stage_idx >= stages.size():
		combo_stage_idx = 0
	var stg: Dictionary = stages[combo_stage_idx]
	combo_stage_idx += 1
	var lbl := "%s [%d/%d] %s" % [str(group.name), combo_stage_idx, stages.size(), str(stg.label)]
	play_action(stg, lbl, false, "attack")


func trigger_power_up(item_id := "") -> void:
	if combat_ended or is_dead:
		return
	var pool: Array = config.get("power_up_pool", [])
	if pool.is_empty():
		return
	var chosen: Dictionary = pool[randi() % pool.size()]
	if not item_id.is_empty():
		for item: Dictionary in pool:
			if str(item.id) == item_id:
				chosen = item
				break
	play_action(chosen, "能力 · " + str(chosen.name), true, "power_up")


func freeze_for_capture() -> void:
	capture_frozen = true
	actor.paused = true
	for vnode in vfx_nodes:
		vnode.set_paused(true)


func seek_for_capture(seconds: float) -> void:
	freeze_for_capture()
	if move_duration > 0.0:
		var t := clampf(seconds / move_duration, 0.0, 1.0)
		_intro_offset = start_offset.lerp(Vector2.ZERO, t)
	_step_micro_physics(seconds)
	tween_offset = _intro_offset + _phys_offset + _shake_offset
	if current_segments.is_empty():
		return
	var seg: Dictionary = current_segments[0]
	var start_t := float(seg.get("start", 0.0))
	var seg_spd := float(seg.get("speed", 1.0))
	actor.seek(start_t + seconds * seg_spd)
	var specs: Array = seg.get("vfx", [])
	for i in specs.size():
		if i < vfx_nodes.size() and vfx_nodes[i].active:
			var vs := float(specs[i].get("start", 0.0))
			var vspd := float(specs[i].get("time_scale", 1.0))
			vfx_nodes[i].seek(vs + seconds * vspd)


func _process(delta: float) -> void:
	if capture_frozen:
		return
	if move_duration > 0.0:
		move_elapsed += delta
		var p := clampf(move_elapsed / move_duration, 0.0, 1.0)
		var eased := 1.0 - pow(1.0 - p, 2.0)
		_intro_offset = start_offset.lerp(Vector2.ZERO, eased)
		if p >= 1.0:
			move_duration = 0.0
			_intro_offset = Vector2.ZERO
	_step_micro_physics(delta)
	tween_offset = _intro_offset + _phys_offset + _shake_offset
	if not is_playing or current_segments.is_empty():
		_afterimage_active = false
		return
	if _afterimage_active and allow_vfx and fx_layer != null:
		_afterimage_timer -= delta
		if _afterimage_timer <= 0.0:
			fx_layer.snapshot_afterimage(-18.0, 0.22)
			_afterimage_timer = 0.065 / clampf(global_speed, 0.5, 1.5)
	segment_elapsed += delta
	var seg: Dictionary = current_segments[segment_index]
	if bool(seg.get("stay", false)):
		return
	var finished := false
	if segment_hold > 0.0:
		finished = segment_elapsed >= segment_hold
	elif actor.paused:
		finished = true
	if finished:
		if segment_index + 1 < current_segments.size():
			_start_segment(segment_index + 1)
		else:
			return_to_idle()
