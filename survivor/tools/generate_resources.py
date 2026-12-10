#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Генератор .tres-ресурсов игры Arcane Survivor.

Все заклинания, комбо, улучшения и враги — обычные ресурсы Godot,
которые после генерации правятся прямо в инспекторе редактора.
Запуск: python3 survivor/tools/generate_resources.py
"""
import os

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
RES = os.path.join(ROOT, "resources")

FIRE, WATER, LIGHTNING, EARTH, SHADOW = 0, 1, 2, 3, 4
PROJECTILE, CHAIN, ZONE, NOVA = 0, 1, 2, 3

PROJECTILE_SCENE = 'res://scenes/projectile.tscn'
ZONE_SCENE = 'res://scenes/aoe_zone.tscn'
BEAM_SCENE = 'res://scenes/beam_effect.tscn'


def esc(text):
    return text.replace("\\", "\\\\").replace('"', '\\"')


def write_tres(path, script_class, script_path, props, ext_resources=None):
    """props: список (ключ, значение-строка). ext_resources: список (id, тип, путь)."""
    ext_resources = ext_resources or []
    load_steps = 1 + len(ext_resources)
    lines = [f'[gd_resource type="Resource" script_class="{script_class}" '
             f'load_steps={load_steps} format=3]', ""]
    for ext_id, ext_type, ext_path in ext_resources:
        lines.append(f'[ext_resource type="{ext_type}" path="{ext_path}" id="{ext_id}"]')
    if ext_resources:
        lines.append("")
    lines.append("[resource]")
    lines.append(f'script = ExtResource("1")')
    for key, value in props:
        lines.append(f"{key} = {value}")
    lines.append("")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    print("wrote", os.path.relpath(path, ROOT))


def color(c):
    return "Color(%s, %s, %s, 1)" % c


def spell_props(name, element, desc, mode, damage, cooldown, color_rgb, **kw):
    props = [
        ("spell_name", f'"{esc(name)}"'),
        ("element", str(element)),
        ("description", f'"{esc(desc)}"'),
        ("cast_mode", str(mode)),
        ("damage", str(damage)),
        ("cooldown", str(cooldown)),
        ("color", color(color_rgb)),
    ]
    defaults = {
        "target_range": 40.0, "projectile_speed": 22.0, "projectile_count": 1,
        "spread_degrees": 0.0, "pierce": 0, "homing_strength": 0.0,
        "projectile_lifetime": 3.0, "aoe_radius": 0.0, "slow_factor": 0.0,
        "slow_duration": 0.0, "knockback": 0.0, "burn_dps": 0.0,
        "burn_duration": 0.0, "freeze_duration": 0.0, "chain_count": 0,
        "zone_duration": 0.0, "zone_dps": 0.0, "max_level": 5,
        "level_damage_mult": 1.35, "level_count_bonus": 0,
        "level_cooldown_mult": 0.92, "level_aoe_bonus": 0.4,
        "level_chain_bonus": 0,
    }
    defaults.update(kw)
    for key, value in defaults.items():
        props.append((key, str(value)))
    return props


def make_spell(filename, ext_scenes, **kwargs):
    props = spell_props(**kwargs)
    ext = [("1", "Script", "res://scripts/spell_data.gd")]
    next_id = 2
    scene_keys = {"projectile_scene": PROJECTILE_SCENE,
                  "zone_scene": ZONE_SCENE, "beam_scene": BEAM_SCENE}
    for key in ext_scenes:
        ext.append((str(next_id), "PackedScene", scene_keys[key]))
        props.append((key, f'ExtResource("{next_id}")'))
        next_id += 1
    write_tres(os.path.join(RES, "spells", filename), "SpellData",
               "res://scripts/spell_data.gd", props, ext)


def make_combo(filename, spell_file, name, a, b, desc):
    props = [
        ("combo_name", f'"{esc(name)}"'),
        ("element_a", str(a)),
        ("element_b", str(b)),
        ("required_level", "3"),
        ("description", f'"{esc(desc)}"'),
        ("spell", 'ExtResource("2")'),
    ]
    ext = [("1", "Script", "res://scripts/combo_data.gd"),
           ("2", "Resource", f"res://resources/spells/{spell_file}")]
    write_tres(os.path.join(RES, "combos", filename), "ComboData",
               "res://scripts/combo_data.gd", props, ext)


def make_upgrade(filename, name, desc, stat, value, stacks, color_rgb):
    props = [
        ("upgrade_name", f'"{esc(name)}"'),
        ("description", f'"{esc(desc)}"'),
        ("kind", "0"),
        ("stat", f'"{stat}"'),
        ("value", str(value)),
        ("max_stacks", str(stacks)),
        ("color", color(color_rgb)),
    ]
    write_tres(os.path.join(RES, "upgrades", filename), "UpgradeData",
               "res://scripts/upgrade_data.gd", props,
               [("1", "Script", "res://scripts/upgrade_data.gd")])


def make_enemy(filename, name, hp, speed, dmg, xp, score, color_rgb,
               scale=1.0, eye=(1.0, 0.15, 0.15), elite=False, boss=False,
               resist=0.0, attack_cd=0.8):
    props = [
        ("enemy_name", f'"{esc(name)}"'),
        ("max_hp", str(hp)),
        ("speed", str(speed)),
        ("damage", str(dmg)),
        ("xp_value", str(xp)),
        ("score_value", str(score)),
        ("attack_cooldown", str(attack_cd)),
        ("knockback_resist", str(resist)),
        ("body_scale", str(scale)),
        ("color", color(color_rgb)),
        ("eye_color", color(eye)),
        ("is_elite", str(elite).lower()),
        ("is_boss", str(boss).lower()),
    ]
    write_tres(os.path.join(RES, "enemies", filename), "EnemyData",
               "res://scripts/enemy_data.gd", props,
               [("1", "Script", "res://scripts/enemy_data.gd")])


# ---------------------------------------------------------------- базовые школы
make_spell("fireball.tres", ["projectile_scene"],
           name="Огненный шар", element=FIRE,
           desc="Снаряд с взрывом и горением. Классика жанра.",
           mode=PROJECTILE, damage=14.0, cooldown=1.1, color_rgb=(1.0, 0.45, 0.15),
           projectile_speed=24.0, aoe_radius=2.5, burn_dps=6.0, burn_duration=2.0)

make_spell("frost_shard.tres", ["projectile_scene"],
           name="Ледяной осколок", element=WATER,
           desc="Два осколка, замедляющие врагов. Контроль толпы.",
           mode=PROJECTILE, damage=10.0, cooldown=0.9, color_rgb=(0.25, 0.65, 1.0),
           projectile_speed=28.0, projectile_count=2, level_count_bonus=1,
           slow_factor=0.4, slow_duration=1.5)

make_spell("lightning_bolt.tres", ["beam_scene"],
           name="Молния", element=LIGHTNING,
           desc="Мгновенный разряд, перескакивающий между врагами.",
           mode=CHAIN, damage=16.0, cooldown=1.6, color_rgb=(1.0, 0.9, 0.3),
           chain_count=2, level_chain_bonus=1)

make_spell("earth_spike.tres", ["zone_scene"],
           name="Шипы земли", element=EARTH,
           desc="Земляные шипы под ногами врагов: урон и отброс.",
           mode=ZONE, damage=0.0, cooldown=2.2, color_rgb=(0.65, 0.45, 0.25),
           aoe_radius=3.5, zone_duration=3.0, zone_dps=18.0, knockback=4.0)

make_spell("shadow_orb.tres", ["projectile_scene"],
           name="Теневой шар", element=SHADOW,
           desc="Самонаводящийся шар, пробивающий толпу насквозь.",
           mode=PROJECTILE, damage=12.0, cooldown=1.3, color_rgb=(0.65, 0.35, 1.0),
           projectile_speed=20.0, homing_strength=2.5, pierce=1)

# ---------------------------------------------------------------- комбо
make_spell("steam.tres", ["zone_scene"],
           name="Пар", element=FIRE,
           desc="Облако пара: урон и сильное замедление.",
           mode=ZONE, damage=0.0, cooldown=2.5, color_rgb=(0.85, 0.9, 0.95),
           aoe_radius=5.0, zone_duration=4.0, zone_dps=10.0,
           slow_factor=0.5, slow_duration=2.0, level_damage_mult=1.4,
           level_cooldown_mult=0.9, level_aoe_bonus=0.5)
make_combo("steam_combo.tres", "steam.tres", "Пар", FIRE, WATER,
           "Огонь + Вода: облако пара замедляет и жжёт толпу.")

make_spell("plasma.tres", ["zone_scene"],
           name="Плазма", element=FIRE,
           desc="Взрыв плазмы вокруг игрока с мощным отбросом.",
           mode=NOVA, damage=30.0, cooldown=3.0, color_rgb=(1.0, 0.6, 0.2),
           aoe_radius=6.0, knockback=10.0, level_damage_mult=1.4,
           level_cooldown_mult=0.9, level_aoe_bonus=0.5)
make_combo("plasma_combo.tres", "plasma.tres", "Плазма", FIRE, LIGHTNING,
           "Огонь + Молния: взрыв плазмы отбрасывает толпу.")

make_spell("lava.tres", ["zone_scene"],
           name="Лава", element=FIRE,
           desc="Озеро лавы: долгий урон и горение.",
           mode=ZONE, damage=0.0, cooldown=2.8, color_rgb=(1.0, 0.3, 0.05),
           aoe_radius=4.5, zone_duration=5.0, zone_dps=26.0,
           burn_dps=8.0, burn_duration=2.0, level_damage_mult=1.4,
           level_cooldown_mult=0.9, level_aoe_bonus=0.5)
make_combo("lava_combo.tres", "lava.tres", "Лава", FIRE, EARTH,
           "Огонь + Земля: озеро лавы под ногами врагов.")

make_spell("dark_flame.tres", ["projectile_scene", "zone_scene"],
           name="Тёмное пламя", element=FIRE,
           desc="Пробивающий снаряд, оставляющий горящий след.",
           mode=PROJECTILE, damage=18.0, cooldown=1.4, color_rgb=(0.55, 0.25, 0.9),
           projectile_speed=24.0, pierce=2, aoe_radius=2.0,
           burn_dps=10.0, burn_duration=3.0, zone_duration=2.5, zone_dps=8.0,
           level_damage_mult=1.4, level_cooldown_mult=0.9, level_aoe_bonus=0.5)
make_combo("dark_flame_combo.tres", "dark_flame.tres", "Тёмное пламя", FIRE, SHADOW,
           "Огонь + Тень: пламя, которое не гаснет.")

make_spell("storm.tres", ["beam_scene"],
           name="Шторм", element=WATER,
           desc="Цепная молния в дождливом шторме: много целей и замедление.",
           mode=CHAIN, damage=20.0, cooldown=1.8, color_rgb=(0.6, 0.85, 1.0),
           chain_count=5, level_chain_bonus=2, slow_factor=0.3, slow_duration=1.0,
           level_damage_mult=1.4, level_cooldown_mult=0.9)
make_combo("storm_combo.tres", "storm.tres", "Шторм", WATER, LIGHTNING,
           "Вода + Молния: шторм бьёт по всей толпе.")

make_spell("mud.tres", ["zone_scene"],
           name="Болото", element=WATER,
           desc="Грязевые топи: враги почти не двигаются.",
           mode=ZONE, damage=0.0, cooldown=2.6, color_rgb=(0.4, 0.35, 0.2),
           aoe_radius=5.5, zone_duration=5.0, zone_dps=6.0,
           slow_factor=0.7, slow_duration=2.5, level_damage_mult=1.4,
           level_cooldown_mult=0.9, level_aoe_bonus=0.5)
make_combo("mud_combo.tres", "mud.tres", "Болото", WATER, EARTH,
           "Вода + Земля: болото держит толпу на месте.")

make_spell("frost_mist.tres", ["zone_scene"],
           name="Морозный туман", element=WATER,
           desc="Туман замораживает врагов на месте.",
           mode=ZONE, damage=0.0, cooldown=3.2, color_rgb=(0.6, 0.9, 1.0),
           aoe_radius=5.0, zone_duration=4.0, zone_dps=4.0, freeze_duration=0.5,
           level_damage_mult=1.4, level_cooldown_mult=0.9, level_aoe_bonus=0.5)
make_combo("frost_mist_combo.tres", "frost_mist.tres", "Морозный туман", WATER, SHADOW,
           "Вода + Тень: туман сковывает врагов льдом.")

make_spell("quake.tres", ["zone_scene"],
           name="Землетрясение", element=LIGHTNING,
           desc="Ударная волна: огромный урон и отброс во все стороны.",
           mode=NOVA, damage=22.0, cooldown=3.5, color_rgb=(1.0, 0.8, 0.35),
           aoe_radius=8.0, knockback=14.0, slow_factor=0.4, slow_duration=1.5,
           level_damage_mult=1.4, level_cooldown_mult=0.9, level_aoe_bonus=0.5)
make_combo("quake_combo.tres", "quake.tres", "Землетрясение", LIGHTNING, EARTH,
           "Молния + Земля: землетрясение разбрасывает толпу.")

make_spell("void_strike.tres", ["beam_scene"],
           name="Тёмная молния", element=LIGHTNING,
           desc="Разряды тьмы: урон и короткая заморозка.",
           mode=CHAIN, damage=26.0, cooldown=2.0, color_rgb=(0.75, 0.5, 1.0),
           chain_count=3, level_chain_bonus=1, freeze_duration=0.6,
           level_damage_mult=1.4, level_cooldown_mult=0.9)
make_combo("void_strike_combo.tres", "void_strike.tres", "Тёмная молния", LIGHTNING, SHADOW,
           "Молния + Тень: молнии из самой тьмы.")

make_spell("thorn.tres", ["zone_scene"],
           name="Шипы тьмы", element=EARTH,
           desc="Шипы из живой тьмы: урон и замедление.",
           mode=ZONE, damage=0.0, cooldown=2.4, color_rgb=(0.45, 0.3, 0.7),
           aoe_radius=4.0, zone_duration=4.0, zone_dps=20.0,
           slow_factor=0.3, slow_duration=1.0, level_damage_mult=1.4,
           level_cooldown_mult=0.9, level_aoe_bonus=0.5)
make_combo("thorn_combo.tres", "thorn.tres", "Шипы тьмы", EARTH, SHADOW,
           "Земля + Тень: шипы, растущие из тьмы.")

# ---------------------------------------------------------------- статы
make_upgrade("vitality.tres", "Живучесть", "+25 к максимальному здоровью.",
             "max_hp", 25.0, 10, (1.0, 0.4, 0.4))
make_upgrade("swift_boots.tres", "Сапоги ветра", "+8% к скорости бега.",
             "move_speed", 0.08, 5, (0.5, 0.9, 1.0))
make_upgrade("power_rune.tres", "Руна силы", "+12% к урону всех заклинаний.",
             "damage_mult", 0.12, 8, (1.0, 0.6, 0.2))
make_upgrade("focus_rune.tres", "Руна фокуса", "-7% к перезарядке заклинаний.",
             "cooldown_mult", 0.07, 5, (0.6, 0.5, 1.0))
make_upgrade("magnet_charm.tres", "Амулет притяжения", "+40% к радиусу сбора опыта.",
             "magnet_radius", 0.4, 5, (0.3, 1.0, 0.8))
make_upgrade("armor_plate.tres", "Пластина брони", "+2 к броне (меньше урона).",
             "armor", 2.0, 5, (0.8, 0.8, 0.85))
make_upgrade("regen_sigil.tres", "Печать регенерации", "+0.6 здоровья в секунду.",
             "regen", 0.6, 5, (0.4, 1.0, 0.5))
make_upgrade("xp_tome.tres", "Фолиант мудрости", "+15% к получаемому опыту.",
             "xp_mult", 0.15, 5, (1.0, 0.9, 0.4))
make_upgrade("greed_idol.tres", "Идол жадности", "+15% к счёту.",
             "score_mult", 0.15, 5, (1.0, 0.85, 0.2))

# ---------------------------------------------------------------- враги
make_enemy("walker.tres", "Ходок", 30.0, 3.2, 8.0, 1, 10, (0.45, 0.75, 0.3))
make_enemy("runner.tres", "Бегун", 18.0, 5.5, 6.0, 1, 12, (0.85, 0.8, 0.25), scale=0.85)
make_enemy("brute.tres", "Громила", 90.0, 2.2, 16.0, 3, 30, (0.3, 0.55, 0.25),
           scale=1.5, resist=0.5)
make_enemy("elite.tres", "Элитный", 220.0, 3.0, 20.0, 8, 100, (0.55, 0.3, 0.8),
           scale=1.3, elite=True)
make_enemy("boss.tres", "Босс", 900.0, 2.6, 30.0, 25, 500, (0.8, 0.2, 0.2),
           scale=2.2, boss=True, resist=0.8)

print("Готово.")
