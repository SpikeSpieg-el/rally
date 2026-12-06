# godot --headless --path . --script res://tests/runtime_graphics.gd
# Verify live state and reversible overrides; not a graphics/FPS benchmark.
extends SceneTree

const Settings = preload("res://scripts/ui/game_settings.gd")
const Graphics = preload("res://scripts/ui/race_graphics.gd")
const Screen = preload("res://scripts/effects/rally_screen_look.gd")
const Track = preload("res://scripts/data/rally_track_config.gd")

var failures := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var original := Settings._cfg()
	var had_file := FileAccess.file_exists(Settings.SETTINGS_PATH)
	var old_physics := Engine.physics_ticks_per_second
	var world := Node3D.new()
	root.add_child(world)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.glow_enabled = true
	environment.environment.ssao_enabled = true
	environment.environment.volumetric_fog_enabled = true
	world.add_child(environment)
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	world.add_child(sun)
	var no_shadow := OmniLight3D.new()
	no_shadow.shadow_enabled = false
	world.add_child(no_shadow)
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	world.add_child(mesh)
	var screen := Screen.new()
	world.add_child(screen)
	screen.configure_for_track(Track.new())
	var screen_base: float = screen.strength
	var panel := Settings.new()
	root.add_child(panel)
	check(panel._scaling_scale.editable, "bilinear 3D scaling slider is enabled")
	panel._on_quality_changed(0)
	Graphics.apply(world)
	check(Engine.physics_ticks_per_second == 60, "performance preset applies 60 Hz to simulation")
	check(is_equal_approx(root.scaling_3d_scale, 0.8), "performance preset changes actual viewport scale")
	check(not sun.shadow_enabled and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "performance preset disables light and mesh shadows")
	check(not environment.environment.ssao_enabled and not environment.environment.volumetric_fog_enabled and not environment.environment.glow_enabled, "expensive effects actually disabled")
	# New chunks get the current quality without waiting for another UI change.
	var chunk := MeshInstance3D.new()
	chunk.mesh = BoxMesh.new()
	world.add_child(chunk)
	Graphics.apply(chunk)
	check(chunk.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "new chunk inherits disabled shadows")
	panel._on_quality_changed(2)
	Graphics.apply(world)
	check(sun.shadow_enabled and not no_shadow.shadow_enabled, "authored light shadow flags restored")
	check(mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON and chunk.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "mesh shadow flags restored")
	check(environment.environment.ssao_enabled and environment.environment.volumetric_fog_enabled and environment.environment.glow_enabled, "high quality restores authored environment")
	Settings._write("scaling_mode", 0)
	Settings._write("scaling_scale", 0.65)
	Settings._write("anisotropic_index", 3)
	Settings._write("physics_hz", 60)
	Settings.apply_platform_defaults(root)
	check(is_equal_approx(root.scaling_3d_scale, 0.65), "saved desktop settings applied at startup, including bilinear scale")
	check(root.anisotropic_filtering_level == 3, "anisotropy reaches live viewport")
	Settings._write("retro_strength", 0.25)
	Settings._write("retro_resolution_height", 480)
	Settings._write("retro_vertex_snap", 0.03)
	Settings._write("retro_color_bits", 6)
	screen.apply_user_settings()
	check(is_equal_approx(float((screen.material as ShaderMaterial).get_shader_parameter("retro_strength")), 0.25), "retro strength slider reaches shader")
	check(screen.pixel_height == 480 and screen.palette_bits == 6 and is_equal_approx(screen.vertex_snap, 0.03), "retro controls reach the screen node")
	var clean := ConfigFile.new()
	clean.save(Settings.SETTINGS_PATH)
	screen.apply_user_settings()
	check(is_equal_approx(screen.strength, screen_base), "clearing overrides restores authored screen settings")
	panel.free()
	world.free()
	if had_file:
		original.save(Settings.SETTINGS_PATH)
	else:
		DirAccess.remove_absolute(Settings.SETTINGS_PATH)
	Settings.apply_display(root)
	Engine.physics_ticks_per_second = old_physics
	print("Runtime graphics: %d failures" % failures)
	quit(0 if failures == 0 else 1)
