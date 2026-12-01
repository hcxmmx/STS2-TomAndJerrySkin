extends Node

signal completed

const JerryActorScript = preload("res://FencerJerry/Runtime/Actor.gd")
const TomActorScript = preload("res://FencerTom/Runtime/Actor.gd")
const VfxPlayerScript = preload("res://Shared/VfxPlayer.gd")
const RunnerScript = preload("res://Shared/PresentationRunner.gd")
const PRES_PATH := "res://Shared/sts2_presentation.json"

const FRAME_BUDGET_USEC := 1500

var prepared := false
var _worker := Thread.new()
var _abort_mutex := Mutex.new()
var _abort := false
var _phase := 0
var _payload: Dictionary = {}

# Commit queues on main thread (time-sliced <= 1.5 ms/frame)
var _clip_queue: Array = []
var _vfx_clip_queue: Array = []
var _tex_queue: Array = []
var _sfx_queue: Array = []
var _clip_cursor := 0
var _vfx_clip_cursor := 0
var _tex_cursor := 0
var _sfx_cursor := 0
var _jerry_idle_clip := "jerry_idle"
var _tom_idle_clip := "fencer_tom_idle"


func _set_abort() -> void:
	_abort_mutex.lock()
	_abort = true
	_abort_mutex.unlock()


func _is_aborted() -> bool:
	_abort_mutex.lock()
	var aborted := _abort
	_abort_mutex.unlock()
	return aborted


func _ready() -> void:
	set_process(true)
	if _worker.start(_worker_load) != OK:
		_payload = _worker_load()
		_phase = 1


func _exit_tree() -> void:
	_set_abort()
	if _worker.is_started():
		_worker.wait_to_finish()


func _process(_delta: float) -> void:
	if prepared:
		set_process(false)
		return

	if _phase == 0:
		if _worker.is_alive():
			return
		var res: Variant = _worker.wait_to_finish()
		if res is Dictionary:
			_payload = res
		_phase = 1
		return

	if _phase == 1:
		var t0 := Time.get_ticks_usec()
		if _payload.has("jerry_actor"):
			JerryActorScript.load_catalog(_payload.jerry_actor)
			_payload.erase("jerry_actor")
			if Time.get_ticks_usec() - t0 >= FRAME_BUDGET_USEC:
				return
		if _payload.has("tom_actor"):
			TomActorScript.load_catalog(_payload.tom_actor)
			_payload.erase("tom_actor")
			if Time.get_ticks_usec() - t0 >= FRAME_BUDGET_USEC:
				return
		var vfx_cats: Dictionary = _payload.get("vfx_catalogs", {})
		for bundle_dir: String in vfx_cats.keys():
			VfxPlayerScript.load_bundle(bundle_dir, vfx_cats[bundle_dir])
			vfx_cats.erase(bundle_dir)
			if Time.get_ticks_usec() - t0 >= FRAME_BUDGET_USEC:
				return
		_clip_queue = _payload.get("clips", [])
		_vfx_clip_queue = _payload.get("vfx_clips", [])
		_tex_queue = _payload.get("images", [])
		_sfx_queue = _payload.get("sfx", [])
		_jerry_idle_clip = str(_payload.get("jerry_idle", "jerry_idle"))
		_tom_idle_clip = str(_payload.get("tom_idle", "fencer_tom_idle"))
		_payload.clear()
		_phase = 2
		return

	if _phase == 2:
		var t0 := Time.get_ticks_usec()
		while _tex_cursor < _tex_queue.size():
			var idx := _tex_cursor
			_tex_cursor += 1
			var item: Dictionary = _tex_queue[idx]
			_tex_queue[idx] = {}
			if item.is_empty():
				continue
			var kind := int(item.kind)
			if kind == 0:
				JerryActorScript.preload_texture_from_image(item.path, item.img)
			elif kind == 1:
				TomActorScript.preload_texture_from_image(item.path, item.img)
			else:
				VfxPlayerScript.preload_texture_from_image(item.path, item.img)
			if Time.get_ticks_usec() - t0 >= FRAME_BUDGET_USEC:
				return
		while _clip_cursor < _clip_queue.size():
			var idx := _clip_cursor
			_clip_cursor += 1
			var item: Dictionary = _clip_queue[idx]
			_clip_queue[idx] = {}
			if item.is_empty():
				continue
			if item.role == "jerry":
				JerryActorScript.preload_clip(item.name, item.data)
			else:
				TomActorScript.preload_clip(item.name, item.data)
			if Time.get_ticks_usec() - t0 >= FRAME_BUDGET_USEC:
				return
		while _vfx_clip_cursor < _vfx_clip_queue.size():
			var idx := _vfx_clip_cursor
			_vfx_clip_cursor += 1
			var item: Dictionary = _vfx_clip_queue[idx]
			_vfx_clip_queue[idx] = {}
			if item.is_empty():
				continue
			VfxPlayerScript.preload_clip(item.bundle, item.anim, item.data)
			if Time.get_ticks_usec() - t0 >= FRAME_BUDGET_USEC:
				return
		while _sfx_cursor < _sfx_queue.size():
			var idx := _sfx_cursor
			_sfx_cursor += 1
			var item: Dictionary = _sfx_queue[idx]
			_sfx_queue[idx] = {}
			if item.is_empty():
				continue
			if not RunnerScript.audio_cache.has(item.path):
				var stream := AudioStreamOggVorbis.load_from_buffer(item.bytes)
				if stream != null:
					RunnerScript.audio_cache[item.path] = stream
			if Time.get_ticks_usec() - t0 >= FRAME_BUDGET_USEC:
				return
		_tex_queue.clear()
		_clip_queue.clear()
		_vfx_clip_queue.clear()
		_sfx_queue.clear()
		_phase = 3
		return

	if _phase == 3:
		if not JerryActorScript.warm_clip_poses(_jerry_idle_clip, FRAME_BUDGET_USEC):
			return
		_phase = 4
		return

	if _phase == 4:
		if not TomActorScript.warm_clip_poses(_tom_idle_clip, FRAME_BUDGET_USEC):
			return
		prepared = true
		set_process(false)
		completed.emit()


static func _collect_role_reqs(rpres: Dictionary, clip_set: Dictionary, vfx_set: Dictionary, sfx_set: Dictionary) -> void:
	for k: String in ["idle", "low_health_idle", "cast", "summon", "block", "hit", "hurt", "dead", "revive", "victory", "attack_poke"]:
		var d: Variant = rpres.get(k, null)
		if d is Dictionary:
			_collect_action_reqs(d, clip_set, vfx_set, sfx_set)
	for grp: Dictionary in rpres.get("attack_groups", []):
		for st: Dictionary in grp.get("stages", []):
			_collect_action_reqs(st, clip_set, vfx_set, sfx_set)
	for pu: Dictionary in rpres.get("power_up_pool", []):
		_collect_action_reqs(pu, clip_set, vfx_set, sfx_set)


static func _collect_action_reqs(act: Dictionary, clip_set: Dictionary, vfx_set: Dictionary, sfx_set: Dictionary) -> void:
	var c := str(act.get("clip", ""))
	if not c.is_empty():
		clip_set[c] = true
	for sfx_path: String in act.get("sfx", []):
		if not sfx_path.is_empty():
			sfx_set[sfx_path] = true
	for seg: Dictionary in act.get("segments", []):
		var sc := str(seg.get("clip", ""))
		if not sc.is_empty():
			clip_set[sc] = true
		for seg_sfx: String in seg.get("sfx", []):
			if not seg_sfx.is_empty():
				sfx_set[seg_sfx] = true
		for vx: Dictionary in seg.get("vfx", []):
			var b := str(vx.get("bundle", ""))
			var a := str(vx.get("anim", ""))
			if not b.is_empty() and not a.is_empty():
				vfx_set[b + "|" + a] = [b, a]


func _collect_textures_for_catalog(cat: Dictionary, kind: int, seen_tex: Dictionary, out_images: Array) -> void:
	if cat.is_empty():
		return
	var atts: Dictionary = cat.get("attachments", {})
	for key: String in atts:
		if _is_aborted():
			return
		var item: Dictionary = atts[key]
		var tp := str(item.get("texture", ""))
		if tp.is_empty() or seen_tex.has(tp):
			continue
		seen_tex[tp] = true
		if FileAccess.file_exists(tp):
			var img := Image.new()
			if img.load_png_from_buffer(FileAccess.get_file_as_bytes(tp)) == OK:
				out_images.append({"kind": kind, "path": tp, "img": img})


func _worker_load() -> Dictionary:
	var out := {
		"clips": [],
		"vfx_catalogs": {},
		"vfx_clips": [],
		"images": [],
		"sfx": [],
		"jerry_idle": "jerry_idle",
		"tom_idle": "fencer_tom_idle",
	}
	if _is_aborted() or not FileAccess.file_exists(PRES_PATH):
		return out
	var pres_parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PRES_PATH))
	if not (pres_parsed is Dictionary):
		return out
	var pres: Dictionary = pres_parsed

	var j_clips := {"jerry_idle_bf": true}
	var t_clips := {}
	var vfx_reqs := {}
	var sfx_reqs := {}

	if pres.has("jerry") and pres.jerry is Dictionary:
		out.jerry_idle = str(pres.jerry.get("idle", {}).get("clip", "jerry_idle"))
		_collect_role_reqs(pres.jerry, j_clips, vfx_reqs, sfx_reqs)
	if pres.has("tom") and pres.tom is Dictionary:
		out.tom_idle = str(pres.tom.get("idle", {}).get("clip", "fencer_tom_idle"))
		_collect_role_reqs(pres.tom, t_clips, vfx_reqs, sfx_reqs)
	for intro: Dictionary in pres.get("intros", []):
		if intro.has("jerry"):
			_collect_action_reqs(intro.jerry, j_clips, vfx_reqs, sfx_reqs)
		if intro.has("tom"):
			_collect_action_reqs(intro.tom, t_clips, vfx_reqs, sfx_reqs)

	var seen_tex := {}
	if not _is_aborted() and FileAccess.file_exists("res://FencerJerry/Assets/actor.json"):
		var j_cat: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://FencerJerry/Assets/actor.json"))
		if j_cat is Dictionary:
			out.jerry_actor = j_cat
			_collect_textures_for_catalog(j_cat, 0, seen_tex, out.images)

	if not _is_aborted() and FileAccess.file_exists("res://FencerTom/Assets/actor.json"):
		var t_cat: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://FencerTom/Assets/actor.json"))
		if t_cat is Dictionary:
			out.tom_actor = t_cat
			_collect_textures_for_catalog(t_cat, 1, seen_tex, out.images)

	for cname: String in j_clips:
		if _is_aborted():
			return out
		var cp := "res://FencerJerry/Assets/Animations/" + cname + ".json"
		if FileAccess.file_exists(cp):
			var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(cp))
			if d is Dictionary:
				out.clips.append({"role": "jerry", "name": cname, "data": d})

	for cname: String in t_clips:
		if _is_aborted():
			return out
		var cp := "res://FencerTom/Assets/Animations/" + cname + ".json"
		if FileAccess.file_exists(cp):
			var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(cp))
			if d is Dictionary:
				out.clips.append({"role": "tom", "name": cname, "data": d})

	var bundles_seen := {}
	for pair: Array in vfx_reqs.values():
		if _is_aborted():
			return out
		var b: String = pair[0]
		var a: String = pair[1]
		if not bundles_seen.has(b):
			bundles_seen[b] = true
			var vp := b + "vfx.json"
			if FileAccess.file_exists(vp):
				var vc: Variant = JSON.parse_string(FileAccess.get_file_as_string(vp))
				if vc is Dictionary:
					out.vfx_catalogs[b] = vc
					_collect_textures_for_catalog(vc, 2, seen_tex, out.images)
		var ap := b + "Animations/" + a + ".json"
		if FileAccess.file_exists(ap):
			var vd: Variant = JSON.parse_string(FileAccess.get_file_as_string(ap))
			if vd is Dictionary:
				out.vfx_clips.append({"bundle": b, "anim": a, "data": vd})

	for spath: String in sfx_reqs:
		if _is_aborted():
			return out
		if FileAccess.file_exists(spath):
			var bytes := FileAccess.get_file_as_bytes(spath)
			if not bytes.is_empty():
				out.sfx.append({"path": spath, "bytes": bytes})

	return out
