## Persistent, local experience, shared between tracks by surface/corner class.
## Not a neural network or rubber band: clean corners encourage small experiments,
## overspeed/recovery reduces risk. Only observed driving updates a bucket.
class_name AiRivalMemory
extends RefCounted

const PlayerTactics = preload("res://scripts/ai/ai_player_tactics.gd")

const SAVE_PATH := "user://ai_rivals_save.cfg"
const VERSION := 2
var save_path: String = SAVE_PATH
var _cfg := ConfigFile.new()
var _loaded := false


func _ensure() -> void:
	if _loaded:
		return
	_loaded = true
	var err := _cfg.load(save_path)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		push_warning("AI: cannot read experience (%s)" % error_string(err))
		_cfg.clear()
	if int(_cfg.get_value("meta", "version", VERSION)) != VERSION:
		_cfg.clear()


static func surface_key(value: String) -> String:
	match value.to_lower():
		"асфальт", "asphalt", "tarmac":
			return "asphalt"
		"снег", "snow":
			return "snow"
		"лёд", "лед", "ice":
			return "ice"
		"грязь", "mud":
			return "mud"
		_:
			return "gravel"


static func bucket(surface: String, turn: float) -> String:
	var kind := "straight"
	if absf(turn) > 0.35:
		kind = "hairpin"
	elif absf(turn) > 0.12:
		kind = "corner"
	elif absf(turn) > 0.035:
		kind = "sweep"
	return surface_key(surface) + "/" + kind


func multiplier(profile_id: String, key: String) -> float:
	_ensure()
	return _number("driver/" + profile_id, key, 1.0, 0.85, 1.10)


## Policy dimensions are normalized. Zero = original archetype behaviour.
## Retains v2 speed experience; new keys are additive and default to zero.
func policy(profile_id: String, key: String) -> Dictionary:
	_ensure()
	var result: Dictionary = {}
	for channel: String in ["braking", "throttle", "line", "headway"]:
		result[channel] = _number("policy/" + profile_id, key + "/" + channel, 0.0, -1.0, 1.0)
	return result


## Selective imitation, with confidence and per-driver attention.
## demo: seconds, pace, braking, throttle, line, headway, traffic_seconds.
## seed is race-specific, making attention vary reproducibly within a race.
func learn_player(profile: AiRivalProfile, demos: Dictionary, race_seed: int) -> void:
	_ensure()
	var rng := RandomNumberGenerator.new()
	rng.seed = race_seed ^ profile.id.hash()
	var channels := PackedStringArray(["pace", "braking", "throttle", "line", "headway"])
	for key: String in demos:
		var demo: Dictionary = demos[key]
		var seconds := float(demo.get("seconds", 0.0))
		if not is_finite(seconds) or seconds < 2.0:
			continue
		var confidence := minf(seconds / 12.0, 1.0)
		for i in range(channels.size()):
			var channel := channels[i]
			if not demo.has(channel):
				continue
			if channel == "headway" and float(demo.get("traffic_seconds", 0.0)) < 2.0:
				continue
			var evidence := float(demo[channel])
			if not is_finite(evidence):
				continue
			var attention := (
				profile.imitation_weights[i] if i < profile.imitation_weights.size() else 0.0
			)
			var alpha := clampf(
				profile.learning_rate * attention * confidence * rng.randf_range(0.65, 1.35),
				0.0,
				0.3
			)
			if channel == "pace":
				var old := multiplier(profile.id, key)
				# A cautious driver treats fast demonstrations conservatively.
				var goal := clampf(
					evidence - profile.caution * maxf(0.0, evidence - 1.0) * 0.5, 0.85, 1.10
				)
				_cfg.set_value("driver/" + profile.id, key, lerpf(old, goal, alpha))
			else:
				var old_policy := policy(profile.id, key)
				var goal := clampf(evidence, -1.0, 1.0)
				if channel == "braking":
					goal = minf(goal, 1.0 - profile.caution)
				if channel == "headway":
					goal = maxf(goal, profile.caution - 0.5)
				_cfg.set_value(
					"policy/" + profile.id,
					key + "/" + channel,
					lerpf(float(old_policy[channel]), goal, alpha)
				)


## Per-rival opponent hypotheses/outcomes. Additive v2 extension: old saves work.
func tactical_record(profile_id: String) -> Dictionary:
	_ensure()
	var section := "tactics/" + profile_id
	var result: Dictionary = {}
	if not _cfg.has_section(section):
		return result
	for key in _cfg.get_section_keys(section):
		if result.size() >= PlayerTactics.MAX_CONTEXTS:
			break
		var raw: Variant = _cfg.get_value(section, key)
		if raw is Dictionary:
			result[key] = _clean_tactical_record(raw)
	return result


func save_tactics(profile_id: String, records: Dictionary) -> void:
	_ensure()
	var section := "tactics/" + profile_id
	var count := 0
	for key: String in records:
		if count >= PlayerTactics.MAX_CONTEXTS:
			break
		if records[key] is Dictionary:
			_cfg.set_value(section, key, _clean_tactical_record(records[key]))
			count += 1


func _clean_tactical_record(raw: Dictionary) -> Dictionary:
	var result := PlayerTactics.empty_record()
	for field: String in result:
		var value: Variant = raw.get(field, result[field])
		if not (value is float or value is int) or not is_finite(float(value)):
			continue
		var low := 0.0
		var high := 32.0
		match field:
			"line", "drift":
				low = -1.0
				high = 1.0
			"pace":
				high = 1.2
			"slowing":
				high = 1.0
			"seconds":
				high = 120.0
		result[field] = clampf(float(value), low, high)
	return result


func get_record(stage_id: String, profile_id: String) -> Dictionary:
	_ensure()
	var sec := "stage/" + stage_id.sha256_text() + "/" + profile_id
	return {
		"best_time": _number(sec, "best_time", 0.0, 0.0, 86400.0),
		"runs": int(_number(sec, "runs", 0.0, 0.0, 1000000.0)),
	}


## telemetry: bucket -> {seconds, risk_seconds, distance}; only this race.
## player_demo: bucket -> demonstrated multiplier, from clean on-road samples.
## A loss alone is NOT evidence: it never boosts a rival's speed.
func learn(
	stage_id: String,
	profile: AiRivalProfile,
	telemetry: Dictionary,
	finish_time: float,
	player_demo: Dictionary
) -> void:
	_ensure()
	if telemetry.is_empty():
		return
	var sec := "driver/" + profile.id
	for key: String in telemetry:
		var data: Dictionary = telemetry[key]
		var seconds := float(data.get("seconds", 0.0))
		if seconds < 1.0 or float(data.get("distance", 0.0)) < 5.0:
			continue
		var old := multiplier(profile.id, key)
		var risk := clampf(float(data.get("risk_seconds", 0.0)) / seconds, 0.0, 1.0)
		var change := profile.learning_rate * (0.025 - 1.5 * risk)
		if risk < 0.01 and player_demo.has(key):
			var demonstration := clampf(float(player_demo[key]), 0.85, 1.10)
			change += clampf(demonstration - old, -0.02, 0.02) * profile.learning_rate
		_cfg.set_value(sec, key, clampf(old + change, 0.85, 1.10))
		if risk > 0.01:
			var safer := policy(profile.id, key)
			var retreat := minf(0.15, risk * profile.learning_rate)
			_cfg.set_value(
				"policy/" + profile.id,
				key + "/braking",
				clampf(float(safer["braking"]) - retreat, -1.0, 1.0)
			)
			_cfg.set_value(
				"policy/" + profile.id,
				key + "/throttle",
				clampf(float(safer["throttle"]) - retreat, -1.0, 1.0)
			)
	var rec := get_record(stage_id, profile.id)
	var stage_sec := "stage/" + stage_id.sha256_text() + "/" + profile.id
	_cfg.set_value(stage_sec, "runs", int(rec["runs"]) + 1)
	record_finish(stage_id, profile.id, finish_time)


## Late rival finish: update the result without training twice for one race.
func record_finish(stage_id: String, profile_id: String, finish_time: float) -> void:
	var rec := get_record(stage_id, profile_id)
	var best := float(rec["best_time"])
	if is_finite(finish_time) and finish_time > 0.0 and (best <= 0.0 or finish_time < best):
		_cfg.set_value(
			"stage/" + stage_id.sha256_text() + "/" + profile_id, "best_time", finish_time
		)


func save() -> Error:
	_ensure()
	_cfg.set_value("meta", "version", VERSION)
	var err := _cfg.save(save_path)
	if err != OK:
		push_warning("AI: cannot save experience (%s)" % error_string(err))
	return err


func reset_all() -> void:
	_loaded = true
	_cfg.clear()
	save()


func _number(section: String, key: String, fallback: float, low: float, high: float) -> float:
	var value: Variant = _cfg.get_value(section, key, fallback)
	if not (value is float or value is int) or not is_finite(float(value)):
		return fallback
	return clampf(float(value), low, high)
