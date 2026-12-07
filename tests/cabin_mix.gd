# godot --headless --path . --script res://tests/cabin_mix.gd
# Live bus/property regression, not a listening test or audio-render capture.
extends SceneTree

const Audio = preload("res://scripts/audio/rally_audio.gd")

class Driver extends Node3D:
	var camera_mode := 0
	var external_control := false

var failures := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	Audio.ensure_buses()
	var count := AudioServer.bus_count
	Audio.ensure_buses()
	check(AudioServer.bus_count == count, "settings reapply never duplicates cabin buses")
	for channel: String in Audio.CABIN_EQ:
		var index := AudioServer.get_bus_index("Cabin" + channel.capitalize())
		check(index >= 0, "cabin channel exists")
		check(AudioServer.get_bus_send(index) == Audio.bus_for(channel), "user channel remains parent")
		check(AudioServer.get_bus_effect_count(index) == 1, "one EQ, no stacked processing on reapply")
		var eq := AudioServer.get_bus_effect(index, 0) as AudioEffectEQ6
		check(eq != null, "EQ6 installed")
		if eq != null:
			for band in range(eq.get_band_count()):
				check(is_equal_approx(eq.get_band_gain_db(band), float(Audio.CABIN_EQ[channel][band])), "EQ band applied")
	var vehicle := AudioServer.get_bus_index("Vehicle")
	var legacy := AudioEffectLimiter.new()
	legacy.resource_name = "Vehicle Limiter"
	legacy.threshold_db = -10.0
	AudioServer.add_bus_effect(vehicle, legacy)
	var custom := AudioEffectLimiter.new()
	custom.resource_name = "Custom Limiter"
	custom.threshold_db = -15.0
	AudioServer.add_bus_effect(vehicle, custom)
	Audio.ensure_buses()
	check(is_equal_approx(legacy.threshold_db, legacy.ceiling_db), "legacy safety limiter migrated to unity gain")
	check(is_zero_approx(legacy.soft_clip_db), "no sub-full-scale soft-clip discontinuity")
	check(is_equal_approx(custom.threshold_db, -15.0), "unrelated custom chain untouched")
	var driver := Driver.new()
	var player := AudioStreamPlayer3D.new()
	player.bus = Audio.bus_for("engine")
	player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE
	player.panning_strength = 0.8
	player.attenuation_filter_db = -18.0
	for mode in [1, 2]:
		driver.camera_mode = mode
		Audio.apply_vehicle_view(player, driver, "engine", true)
		check(player.bus == &"CabinEngine", "own engine uses tonal cabin mix")
		check(player.attenuation_model == AudioStreamPlayer3D.ATTENUATION_DISABLED, "no first-person distance pumping")
		check(is_equal_approx(player.panning_strength, 0.15), "stable near-centre engine image")
		check(is_zero_approx(player.attenuation_filter_db), "no distance lowpass on top of cabin EQ")
	driver.camera_mode = 0
	Audio.apply_vehicle_view(player, driver, "engine", true)
	check(player.bus == Audio.bus_for("engine"), "chase routing restored")
	check(player.attenuation_model == AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE, "chase attenuation restored")
	check(is_equal_approx(player.panning_strength, 0.8), "authored pan restored")
	check(is_equal_approx(player.attenuation_filter_db, -18.0), "authored distance filter restored")
	driver.camera_mode = 2
	driver.external_control = true
	Audio.apply_vehicle_view(player, driver, "engine", true)
	check(player.bus == Audio.bus_for("engine"), "remote camera cannot enable cabin routing")
	driver.external_control = false
	var contact := AudioStreamPlayer3D.new()
	contact.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE
	Audio.apply_vehicle_view(contact, driver, "impacts")
	check(contact.bus == &"CabinImpacts", "contact uses cabin tone")
	check(contact.attenuation_model == AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE, "contact retains positional direction and falloff")
	contact.free()
	player.free()
	driver.free()
	print("Cabin mix: %d failures" % failures)
	quit(0 if failures == 0 else 1)
