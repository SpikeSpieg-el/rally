## Each rival's local opponent model: observation -> hypothesis -> safe attempt
## -> measured result. No player inputs, future positions or speed bonuses.
## All changes are provisional until the manager saves a completed player race.
class_name AiPlayerTactics
extends RefCounted

const ACTIONS := ["inside", "outside"]
const MAX_CONTEXTS := 96
const PERCEPTION_M := 70.0

var records: Dictionary = {}
var observations: int = 0
var attempts: int = 0
var successes: int = 0
var failures: int = 0
var last_reason: String = "Изучает игрока"

var _profile: AiRivalProfile
var _rng := RandomNumberGenerator.new()
var _pending: Dictionary = {}
var _proposal: Dictionary = {}
var _sample_clock: float = 0.0
var _decision_clock: float = 0.0
var _cooldown: float = 0.0
var _previous_speed: float = -1.0
var _previous_s: float = 0.0
var _has_previous: bool = false


func reset(profile: AiRivalProfile, saved: Dictionary, race_seed: int) -> void:
	_profile = profile
	records = saved.duplicate(true)
	_rng.seed = race_seed ^ profile.id.hash() ^ 0x51a7
	observations = 0
	attempts = 0
	successes = 0
	failures = 0
	last_reason = "Изучает игрока"
	_pending.clear()
	_proposal.clear()
	_sample_clock = 0.0
	_decision_clock = 0.0
	_cooldown = 0.0
	_previous_speed = -1.0
	_has_previous = false


## Normalization makes inside/outside transferable between left/right turns.
## On straights these names mean route-side + / -, not a corner apex.
static func side_sign(turn: float) -> float:
	return signf(turn) if absf(turn) > 0.035 else 1.0


## Called only while the race is live. A rival observes only nearby valid player
## movement. Losing sight/resetting cannot count as a successful pass.
func tick(delta: float, own: Dictionary, player: Dictionary) -> void:
	_proposal.clear()
	if _profile == null or delta <= 0.0:
		return
	_cooldown = maxf(0.0, _cooldown - delta)
	_decision_clock -= delta
	var gap := float(player.get("s", 0.0)) - float(own["s"])
	if (
		not bool(player.get("valid", false))
		or bool(player.get("finished", false))
		or absf(gap) > PERCEPTION_M
	):
		lose_sight()
		return
	var player_s := float(player["s"])
	var player_speed := float(player["speed"])
	if _has_previous and absf(player_s - _previous_s) > 75.0 * delta + 1.0:
		lose_sight()
		return
	_previous_s = player_s
	_has_previous = true
	_resolve_attempt(delta, own, player)

	_sample_clock += delta
	if _sample_clock >= 0.2:
		var elapsed := _sample_clock
		_sample_clock = 0.0
		var slowing := 0.0
		if _previous_speed >= 0.0:
			slowing = clampf((_previous_speed - player_speed) / maxf(elapsed * 5.0, 0.1), 0.0, 1.0)
		_previous_speed = player_speed
		_observe(minf(elapsed, 0.4), player, slowing)

	if not _pending.is_empty():
		_proposal = _pending.duplicate()
		return
	_choose_plan(own, player, gap)


func _choose_plan(own: Dictionary, player: Dictionary, gap: float) -> void:
	if _cooldown > 0.0 or _decision_clock > 0.0:
		return
	_decision_clock = _rng.randf_range(0.35, 0.75)
	if (
		gap < 5.0
		or gap > 45.0
		or float(own["limit"]) < 2.2
		or absf(float(own["turn"])) > 0.25
		or float(own.get("recovery", 0.0)) > 0.0
	):
		return
	var key := str(player["context"])
	if not records.has(key):
		return
	var rec: Dictionary = records[key]
	var confidence := minf(float(rec["seconds"]) / 8.0, 1.0)
	var required := 1.5 + _profile.caution * 2.0
	if float(rec["seconds"]) < required:
		return
	# A habit suggests WHEN to prepare, but cannot grant extra acceleration.
	var closing := float(own["desired"]) - float(player["speed"])
	var expected_closing := float(own["desired"]) - float(rec["pace"]) * float(player["safe_speed"])
	if closing < 0.5 and expected_closing < 0.5 and float(rec["slowing"]) < 0.3:
		return
	var best_score := -INF
	var best_action := ""
	var direction := side_sign(float(player["turn"]))
	for action: String in ACTIONS:
		var side := 1.0 if action == "inside" else -1.0
		var predicted_line := clampf(float(rec["line"]) + float(rec["drift"]) * 0.5, -1.0, 1.0)
		var opening := clampf(0.5 - predicted_line * side * 0.5, 0.0, 1.0)
		var wins := float(rec[action + "_wins"])
		var losses := float(rec[action + "_losses"])
		var success_rate := (wins + 1.0) / (wins + losses + 2.0)
		var score := (
			(
				opening * (0.5 + _profile.caution * 0.3)
				+ success_rate * (0.5 + _profile.aggression * 0.3)
			)
			* confidence
		)
		score += _rng.randf_range(-0.06, 0.06) * _profile.exploration
		if score > best_score:
			best_score = score
			best_action = action
	var threshold := 0.17 + _profile.caution * 0.15
	if best_score < threshold:
		return
	var lane_sign := direction if best_action == "inside" else -direction
	var reason := "Ищет открытую сторону"
	if float(rec["slowing"]) > 0.3:
		reason = "Ловит замедление"
	elif key.ends_with("/exit") and float(rec["pace"]) < 0.8:
		reason = "Атакует на выходе"
	_proposal = {
		"action": best_action,
		"key": key,
		"lane_sign": lane_sign,
		"age": 0.0,
		"ahead_seconds": 0.0,
		"reason": reason
	}


## The driver accepts only AFTER the existing future-occupancy safety check.
func proposal() -> Dictionary:
	return _proposal.duplicate()


func accept(plan: Dictionary) -> void:
	if not _pending.is_empty() or plan.is_empty():
		return
	_pending = plan.duplicate()
	attempts += 1
	last_reason = str(plan["reason"])


## Traffic other than the player can invalidate the experiment. Do not blame
## the player's habit for a truck/rival blocking the supposedly open lane.
func cancel_attempt() -> void:
	_pending.clear()
	_proposal.clear()
	_cooldown = 1.0


func lose_sight() -> void:
	# Unknown outcomes are NOT failures or wins. Partial race evidence stays in
	# memory, but aborted races are never exported by the manager.
	_pending.clear()
	_proposal.clear()
	_sample_clock = 0.0
	_previous_speed = -1.0
	_has_previous = false


func _observe(elapsed: float, player: Dictionary, slowing: float) -> void:
	var key := str(player["context"])
	if not records.has(key):
		if records.size() >= MAX_CONTEXTS:
			return
		records[key] = empty_record()
	var rec: Dictionary = records[key]
	var direction := side_sign(float(player["turn"]))
	var road_limit := maxf(0.1, float(player["limit"]))
	var line := clampf(float(player["lateral"]) * direction / road_limit, -1.0, 1.0)
	var drift := clampf(float(player.get("lateral_speed", 0.0)) * direction / road_limit, -1.0, 1.0)
	var ratio := clampf(float(player["speed"]) / maxf(float(player["safe_speed"]), 1.0), 0.0, 1.2)
	# Time-based confidence and forgetting, not frame count. Old habits can be
	# unlearned when the player starts defending the previously open side.
	var age := float(rec["seconds"])
	var alpha := 1.0 - exp(-elapsed / (2.0 + 18.0 * (1.0 - _profile.learning_rate)))
	if age < 2.0:
		alpha = elapsed / maxf(age + elapsed, elapsed)
	rec["line"] = lerpf(float(rec["line"]), line, alpha)
	rec["drift"] = lerpf(float(rec["drift"]), drift, alpha)
	rec["pace"] = lerpf(float(rec["pace"]), ratio, alpha)
	rec["slowing"] = lerpf(float(rec["slowing"]), slowing, alpha)
	rec["seconds"] = minf(120.0, age + elapsed)
	records[key] = rec
	observations += 1


func _resolve_attempt(delta: float, own: Dictionary, player: Dictionary) -> void:
	if _pending.is_empty():
		return
	_pending["age"] += delta
	var ahead := float(own["s"]) - float(player["s"])
	# Sustained position gain with actual side separation, not overlapping ghosts.
	if (
		ahead > 6.0
		and absf(float(own["lateral"]) - float(player["lateral"])) >= 2.0
		and float(own["lateral"]) * float(_pending["lane_sign"]) >= 1.0
	):
		_pending["ahead_seconds"] += delta
	else:
		_pending["ahead_seconds"] = 0.0
	if float(own.get("recovery", 0.0)) > 0.0:
		_feedback(false)
	elif float(_pending["ahead_seconds"]) >= 1.0:
		_feedback(true)
	elif float(_pending["age"]) >= 8.0:
		_feedback(false)


func _feedback(won: bool) -> void:
	var key := str(_pending["key"])
	if records.has(key):
		var rec: Dictionary = records[key]
		var action := str(_pending["action"])
		# Bounded, decayed outcome evidence allows counter-adaptation.
		rec[action + "_wins"] = float(rec[action + "_wins"]) * 0.97
		rec[action + "_losses"] = float(rec[action + "_losses"]) * 0.97
		var field := action + ("_wins" if won else "_losses")
		rec[field] = minf(32.0, float(rec[field]) + 0.5 + _profile.learning_rate * 3.0)
		records[key] = rec
	if won:
		successes += 1
	else:
		failures += 1
	last_reason = "Лазейка сработала" if won else "Меняет подход"
	_pending.clear()
	_cooldown = 0.8 + _profile.caution * 1.2


static func empty_record() -> Dictionary:
	return {
		"seconds": 0.0,
		"line": 0.0,
		"drift": 0.0,
		"pace": 1.0,
		"slowing": 0.0,
		"inside_wins": 0.0,
		"inside_losses": 0.0,
		"outside_wins": 0.0,
		"outside_losses": 0.0
	}
