# godot --headless --path . --script res://tests/combative_rivals_audio.gd
# Pure policy/mix checks. Does not claim an acoustic or physics playtest.
extends SceneTree

const Rival = preload("res://scripts/ai/ai_rival.gd")
const Profile = preload("res://scripts/ai/ai_rival_profile.gd")
const Audio = preload("res://scripts/audio/rally_audio.gd")

var failures := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)

func _initialize() -> void:
	for hz: float in [30.0, 60.0, 120.0]:
		var rival := Rival.new()
		rival.profile = Profile.new()
		rival.profile.id = "defender"
		rival.profile.aggression = 0.9
		rival.s = 100.0
		rival.speed = 20.0
		var traffic: Array = [{"id": "pursuer", "s": 76.0, "speed": 22.0, "lateral": 2.8}]
		var lane: float = rival._defensive_line(1.0 / hz, traffic, 3.0, 0.0)
		check(is_equal_approx(lane, 3.0), "defends the pursuer's side at %s Hz" % hz)
		traffic[0].lateral = -2.8
		lane = rival._defensive_line(1.0 / hz, traffic, 3.0, 0.0)
		check(is_equal_approx(lane, 3.0), "commits instead of mirroring every swerve")
		traffic[0].s = 95.0
		check(is_inf(rival._defensive_line(1.0 / hz, traffic, 3.0, 0.0)), "cancels when another nose overlaps")
		traffic[0].s = 76.0
		check(is_inf(rival._defensive_line(1.0 / hz, traffic, 3.0, 0.0)), "cooldown prevents repeated blocking")
		rival._defend_cooldown = 0.0
		check(is_inf(rival._defensive_line(1.0 / hz, traffic, 1.8, 0.0)), "no block on narrow road")
		check(is_inf(rival._defensive_line(1.0 / hz, traffic, 3.0, 0.2)), "no block in sharp corner")
		rival._recovery = 1.0
		check(is_inf(rival._defensive_line(1.0 / hz, traffic, 3.0, 0.0)), "recovery takes priority")
		rival._recovery = 0.0
		traffic.append({"id": "third_party", "s": 114.0, "speed": 16.0, "lateral": -3.0})
		check(is_inf(rival._defensive_line(1.0 / hz, traffic, 3.0, 0.0)), "future third-party occupancy vetoes defence")
		rival.free()
	for channel: String in ["engine", "surface", "wind", "effects", "impacts"]:
		check(Audio.view_trim_db(0, channel) == 0.0, "chase mix unchanged")
		check(Audio.view_trim_db(1, channel) < 0.0, "hood has headroom")
		check(Audio.view_trim_db(2, channel) < Audio.view_trim_db(1, channel), "cabin reduces layers more than hood")
	check(Audio.view_trim_db(2, "music") == 0.0, "radio not ducked by the cabin helper")
	var roster := Profile.default_roster()
	check(roster.size() == 10, "all factory rivals retained")
	for profile in roster:
		check(profile.aggression > 0.5 and profile.aggression <= 1.0, "combative but bounded roster")
	print("Combative rivals/audio: %d failures" % failures)
	quit(0 if failures == 0 else 1)
