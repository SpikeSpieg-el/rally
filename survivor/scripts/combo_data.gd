class_name ComboData
extends Resource

## Комбинация двух школ магии. Открывается, когда обе школы прокачаны
## до required_level. Само заклинание комбо — обычный SpellData,
## поэтому комбо тоже прокачивается и настраивается в инспекторе.

@export var combo_name: String = "Комбо"
@export var element_a: int = Elements.Kind.FIRE
@export var element_b: int = Elements.Kind.WATER
@export var required_level: int = 3
@export var spell: SpellData
@export_multiline var description: String = ""

func matches(a: int, b: int) -> bool:
	return (element_a == a and element_b == b) or (element_a == b and element_b == a)
