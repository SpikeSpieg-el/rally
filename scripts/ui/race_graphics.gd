## Runtime quality overrides. Preserve authored values so switching back to
## High restores the scene, including lights/meshes that never cast shadows.
## Called on settings changes and new chunks, never on every game frame.
extends RefCounted

const Settings = preload("res://scripts/ui/game_settings.gd")
const BASE := &"race_graphics_original"
const ENV_FEATURES: Array[StringName] = [
	&"glow_enabled", &"ssao_enabled", &"ssil_enabled", &"ssr_enabled",
	&"volumetric_fog_enabled", &"sdfgi_enabled",
]


static func apply(root: Node) -> void:
	if root == null or Engine.is_editor_hint():
		return
	var quality: int = Settings.render_quality()
	var shadows: bool = Settings.shadow_quality() != 3 and not Settings.is_low_power_runtime()
	_visit(root, quality, shadows)


static func _visit(node: Node, quality: int, shadows: bool) -> void:
	if node is WorldEnvironment:
		var environment: Environment = (node as WorldEnvironment).environment
		if environment != null:
			_apply_environment(environment, quality)
	if node is Light3D:
		var light := node as Light3D
		if not light.has_meta(BASE):
			light.set_meta(BASE, light.shadow_enabled)
		light.shadow_enabled = bool(light.get_meta(BASE)) and shadows
		if light is DirectionalLight3D:
			var sun := light as DirectionalLight3D
			if not sun.has_meta(&"race_graphics_shadow_distance"):
				sun.set_meta(&"race_graphics_shadow_distance", sun.directional_shadow_max_distance)
			var original: float = float(sun.get_meta(&"race_graphics_shadow_distance"))
			sun.directional_shadow_max_distance = minf(original, 100.0) if quality == 1 else original
	if node is GeometryInstance3D:
		var geometry := node as GeometryInstance3D
		if not geometry.has_meta(BASE):
			geometry.set_meta(BASE, int(geometry.cast_shadow))
		geometry.cast_shadow = int(geometry.get_meta(BASE)) as GeometryInstance3D.ShadowCastingSetting
		if not shadows:
			geometry.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child in node.get_children():
		_visit(child, quality, shadows)


static func _apply_environment(environment: Environment, quality: int) -> void:
	if not environment.has_meta(BASE):
		var snapshot: Dictionary = {}
		for feature in ENV_FEATURES:
			snapshot[feature] = bool(environment.get(feature))
		environment.set_meta(BASE, snapshot)
	var original: Dictionary = environment.get_meta(BASE)
	for feature in ENV_FEATURES:
		var allowed: bool = quality == 2 or (quality == 1 and feature == &"glow_enabled")
		if Settings.is_low_power_runtime():
			allowed = false
		environment.set(feature, bool(original[feature]) and allowed)
