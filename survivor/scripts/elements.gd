class_name Elements
extends RefCounted

## Единый реестр пяти школ магии. Имена и цвета берутся отсюда,
## чтобы HUD, меню прокачки и комбо всегда показывали одно и то же.

enum Kind { FIRE, WATER, LIGHTNING, EARTH, SHADOW }

const NAMES := {
	Kind.FIRE: "Огонь",
	Kind.WATER: "Вода",
	Kind.LIGHTNING: "Молния",
	Kind.EARTH: "Земля",
	Kind.SHADOW: "Тень",
}

const COLORS := {
	Kind.FIRE: Color(1.0, 0.45, 0.15),
	Kind.WATER: Color(0.25, 0.65, 1.0),
	Kind.LIGHTNING: Color(1.0, 0.9, 0.3),
	Kind.EARTH: Color(0.65, 0.45, 0.25),
	Kind.SHADOW: Color(0.65, 0.35, 1.0),
}

static func element_name(element: int) -> String:
	return String(NAMES.get(element, "?"))

static func element_color(element: int) -> Color:
	return COLORS.get(element, Color.WHITE) as Color
