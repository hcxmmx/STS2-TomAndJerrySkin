extends Node2D

const JerryActorScript = preload("res://FencerJerry/Runtime/Actor.gd")
const TomActorScript = preload("res://FencerTom/Runtime/Actor.gd")
const RunnerScript = preload("res://Shared/PresentationRunner.gd")
const PRES_PATH := "res://Shared/sts2_presentation.json"

static var _pres_cache: Dictionary = {}

var role := "jerry"
var actor: Node2D
var runner: Node
var base_scale := 1.0
var ground_offset_y := 0.0
var damp_parent_scale := false
var facing := 1.0
var visual_only := false

var _rest_active := false
var _rest_idle_clip := ""
var _rest_groups: Array = []
var _rest_timer := 0.0
var _rest_eating := false
var _rest_last_group := -1
var _rest_hooked := false


static func _get_presentation() -> Dictionary:
	if _pres_cache.is_empty():
		var text := FileAccess.get_file_as_string(PRES_PATH)
		var parsed: Variant = JSON.parse_string(text)
		if parsed is Dictionary:
			_pres_cache = parsed
	return _pres_cache


func setup_role(p_role: String, p_base_scale: float, p_ground_offset_y: float, p_damp_parent_scale: bool, p_audio_enabled: bool) -> void:
	role = p_role
	base_scale = p_base_scale
	ground_offset_y = p_ground_offset_y
	damp_parent_scale = p_damp_parent_scale

	var pres := _get_presentation()
	actor = JerryActorScript.new() if role == "jerry" else TomActorScript.new()
	add_child(actor)

	runner = RunnerScript.new()
	runner.audio_enabled = p_audio_enabled
	add_child(runner)
	runner.setup(actor, pres.get(role, {}))
	_sync_transform()


func set_facing(sign_x: float) -> void:
	var next_facing := -1.0 if sign_x < 0.0 else 1.0
	if next_facing != facing:
		facing = next_facing
		_sync_transform()


func set_global_speed(spd: float) -> void:
	if runner == null:
		return
	var clamped := clampf(spd, 0.25, 3.0)
	runner.global_speed = clamped
	if actor != null and not runner.is_playing and not runner.is_dead:
		actor.speed = clamped


func set_low_health(is_low: bool) -> void:
	if runner != null:
		runner.set_low_health(is_low)


func play_intro(intro_id: String) -> void:
	if runner == null or visual_only:
		return
	var pres := _get_presentation()
	for intro: Dictionary in pres.get("intros", []):
		if str(intro.get("id", "")) == intro_id and intro.has(role):
			runner.play_action(intro[role], str(intro.get("name", intro_id)))
			_sync_transform()
			return


func handle_trigger(trigger: String) -> void:
	if runner == null or visual_only:
		return
	if role == "jerry":
		match trigger:
			"Attack", "AttackSingle", "AttackTriple":
				runner.trigger_attack("")
			"PowerUp":
				runner.trigger_power_up("")
			"Cast", "cast", "Skill":
				runner.trigger_simple("cast")
			"summonTrigger":
				runner.trigger_simple("summon")
			"Hit", "hurt":
				runner.trigger_simple("hit")
			"Dead", "Die", "Death", "die":
				runner.trigger_simple("dead")
			"Revive", "revive":
				runner.trigger_simple("revive")
			"Victory", "victory":
				runner.trigger_simple("victory")
			"Idle", "idle_loop":
				if not runner.is_dead and not runner.combat_ended:
					runner.return_to_idle()
	else:
		match trigger:
			"Attack", "AttackSingle", "AttackTriple":
				runner.trigger_attack("")
			"attack_poke":
				runner.trigger_simple("attack_poke")
			"Hit", "hurt", "Cast", "cast":
				runner.trigger_simple("hit")
			"Dead", "Die", "Death", "die":
				runner.trigger_simple("dead")
			"Revive", "revive":
				if runner.is_dead or not runner.is_intro_active():
					runner.trigger_simple("revive")
			"Idle", "idle_loop":
				if not runner.is_dead and not runner.combat_ended:
					runner.return_to_idle()


func trigger_block() -> void:
	if runner != null and not visual_only:
		runner.trigger_simple("block")


func mark_combat_ended(play_victory: bool) -> void:
	if runner != null and not visual_only:
		runner.mark_combat_ended(play_victory)


func play_clip_only(clip_name: String, loop_clip := true) -> void:
	visual_only = true
	_rest_active = false
	if runner != null:
		runner.stop_audio()
		runner.is_playing = false
		runner.set_ambient_halo(false)
	if actor != null:
		actor.return_to_idle = not loop_clip
		actor.play(clip_name, loop_clip)
		_sync_transform()


func start_rest_loop(idle_clip: String, groups: Array, initial_delay_min := 1.8, initial_delay_max := 4.2) -> void:
	visual_only = true
	if runner != null:
		runner.stop_audio()
		runner.is_playing = false
		runner.set_ambient_halo(false)
	_rest_active = true
	_rest_idle_clip = idle_clip
	_rest_groups = groups
	_rest_eating = false
	_rest_last_group = -1
	_rest_timer = randf_range(initial_delay_min, initial_delay_max)
	if actor != null:
		if not _rest_hooked:
			actor.animation_finished.connect(_on_rest_anim_finished)
			_rest_hooked = true
		actor.speed = 1.0
		actor.return_to_idle = false
		actor.play(idle_clip, true)
		_sync_transform()


func trigger_rest_snack_now() -> String:
	if _rest_groups.is_empty() or actor == null:
		return ""
	var idx := randi() % _rest_groups.size()
	if _rest_groups.size() > 1 and idx == _rest_last_group:
		idx = (idx + 1 + (randi() % (_rest_groups.size() - 1))) % _rest_groups.size()
	_rest_last_group = idx
	var grp: Array = _rest_groups[idx]
	if grp.is_empty():
		return ""
	var clip := str(grp[randi() % grp.size()])
	_rest_eating = true
	actor.speed = 1.0
	actor.return_to_idle = false
	actor.play(clip, false)
	return clip


func play_rest_clip_now(clip_name: String) -> void:
	if actor == null or clip_name.is_empty():
		return
	_rest_eating = true
	actor.speed = 1.0
	actor.return_to_idle = false
	actor.play(clip_name, false)


func _on_rest_anim_finished(_clip_name: String) -> void:
	if _rest_active and _rest_eating and actor != null:
		_rest_eating = false
		_rest_timer = randf_range(3.5, 7.5)
		actor.speed = 1.0
		actor.return_to_idle = false
		actor.play(_rest_idle_clip, true)


func stop_audio() -> void:
	if runner != null:
		runner.stop_audio()


func set_sfx_volume(vol: float) -> void:
	if runner != null:
		runner.set_sfx_volume(vol)


func _process(delta: float) -> void:
	if _rest_active and not _rest_eating and not _rest_groups.is_empty():
		_rest_timer -= delta
		if _rest_timer <= 0.0:
			trigger_rest_snack_now()
	_sync_transform()


func _sync_transform() -> void:
	if actor == null:
		return
	var offset: Vector2 = Vector2.ZERO if runner == null else runner.tween_offset
	var phys_scale: Vector2 = Vector2.ONE if runner == null else runner.physics_scale
	if damp_parent_scale:
		var parent_node := get_parent()
		var parent_scale := maxf(absf((parent_node as Node2D).scale.y), 0.1) if parent_node is Node2D else 1.0
		var target_scale := base_scale * lerpf(1.0, 1.32, clampf(parent_scale - 1.0, 0.0, 1.0))
		var local_scale := target_scale / parent_scale
		actor.scale = Vector2(local_scale * facing * phys_scale.x, local_scale * phys_scale.y)
		actor.position = Vector2((offset.x * facing) / parent_scale, (ground_offset_y + offset.y) / parent_scale)
	else:
		actor.scale = Vector2(base_scale * facing * phys_scale.x, base_scale * phys_scale.y)
		actor.position = Vector2(offset.x * facing, ground_offset_y + offset.y)
