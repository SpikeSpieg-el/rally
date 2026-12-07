#!/usr/bin/env python3
"""Вода и мосты открытого мира «КОТСУОЛДС». Вызывается после авторинга дорог.

Не перегенерирует дороги: сохраняет всю сеть улиц и перекрёстков.
Река Уиндраш идёт по оси долины из terrain() (country.windrush_center),
поэтому русло всегда лежит в самой низине, а мосты вычисляются по
реальным пересечениям записанных кривых — можно запускать отдельно.
"""
import math
import re
from pathlib import Path

import route_kit as kit
import author_openworld_countryside as country

ROOT = Path(__file__).resolve().parents[1]


def river_points():
    """Русло вдоль всей долины Уиндраша: 5.2 км с запада на восток."""
    points = []
    for x in range(-2600, 2601, 40):
        z = country.windrush_center(x)
        # Вода остаётся ниже катящегося рельефа и полотна каждой дороги.
        points.append((float(x), z, country.terrain(float(x), z) - 3.6))
    return points


def crossing(a, b, c, d):
    ax, az = b[0] - a[0], b[1] - a[1]
    bx, bz = d[0] - c[0], d[1] - c[1]
    det = ax * bz - az * bx
    if abs(det) < 1e-8:
        return None
    dx, dz = c[0] - a[0], c[1] - a[1]
    t = (dx * bz - dz * bx) / det
    u = (dx * az - dz * ax) / det
    return t if 0.0 <= t <= 1.0 and 0.0 <= u <= 1.0 else None


def bridge_crossings(samples, river):
    result = []
    river_bins = {}
    for c, d in zip(river, river[1:]):
        for key in range(math.floor(min(c[0], d[0]) / 32), math.floor(max(c[0], d[0]) / 32) + 1):
            river_bins.setdefault(key, []).append((c, d))
    offset = 0.0
    for name in country.ORDER:
        pts = samples[name]
        distances = country.xyz_distances(pts)
        last = -1000.0
        for i, (a, b) in enumerate(zip(pts, pts[1:])):
            candidates = []
            for key in range(math.floor(min(a[0], b[0]) / 32), math.floor(max(a[0], b[0]) / 32) + 1):
                candidates.extend(river_bins.get(key, []))
            for c, d in candidates:
                t = crossing(a, b, c, d)
                if t is None:
                    continue
                along = distances[i] + t * (distances[i + 1] - distances[i])
                if along - last < 45.0:
                    continue
                point = tuple(a[k] + t * (b[k] - a[k]) for k in range(3))
                result.append((name, offset + along, point))
                last = along
        offset += distances[-1]
    return result


def river_road_conflicts(samples, river, gap=11.0, run=45.0):
    """Дорога идёт ВДОЛЬ реки (не пересекая) в воде дольше `run` метров?

    Пересечения под углом — это мосты, а длинная почти параллельная езда
    по руслу означает, что вода и полотно сливаются. Метраж считается по
    настоящему километражу дороги. Возвращает список конфликтов
    (дорога, метраж), которые автор обязан устранить.
    """
    conflicts = []
    for name in country.ORDER:
        pts = samples[name]
        acc = country.xyz_distances(pts)
        streak = 0.0
        worst = 0.0
        for i, p in enumerate(pts):
            rx = min(math.hypot(p[0] - r[0], p[1] - r[1]) for r in river[::2])
            if rx < gap:
                streak += (acc[i + 1] - acc[i]) if i + 1 < len(acc) else 1.0
                worst = max(worst, streak)
            else:
                streak = 0.0
        if worst > run:
            conflicts.append((name, worst))
    return conflicts


# Котловины озёр между дорогами; все поля остаются редактируемыми ресурсами.
# Три — в долине Уиндраша (как у Бортон-на-Уотер), одна в долине Ай,
# одна на верещатнике юго-востока.
LAKES = [(-92.0, 1300.0, 100.0, 75.0),
         (450.0, 1360.0, 140.0, 85.0),
         (-1600.0, 1150.0, 120.0, 85.0),
         (-1000.0, -1560.0, 150.0, 100.0),
         (1700.0, 1450.0, 120.0, 90.0)]


def apply_landscape(track_text, samples=None):
    if samples is None:
        samples = {name: country.sample_written(str(ROOT / 'data/tracks' /
                   ('stage_openworld_%s.tres' % name))) for name in country.ORDER}
    river = river_points()
    river_path = ROOT / 'data/tracks/stage_openworld_river.tres'
    kit.write_curve(river, str(river_path), uid=country.read_uid(str(river_path)))
    # Use the written curve for bridge chainages, exactly as for the roads.
    river_samples = country.sample_written(str(river_path))
    bridges = bridge_crossings(samples, river_samples)
    (ROOT / 'data/stage/openworld_river.tres').write_text('''[gd_resource type="Resource" script_class="RallyRiverConfig" format=3]

[ext_resource type="Script" path="res://scripts/data/rally_river_config.gd" id="script"]
[ext_resource type="Curve3D" path="res://data/tracks/stage_openworld_river.tres" id="curve"]

[resource]
script = ExtResource("script")
enabled = true
water_curve = ExtResource("curve")
half_width = 6.0
bank_width = 24.0
bed_depth = 2.4
road_keep_zone = 7.0
bank_rock_chance = 0.35
bank_wall_chance = 0.0
''', encoding='utf-8')
    # Idempotent: replace only our own generated blocks and fields.
    track_text = re.sub(r'^\[ext_resource[^\n]*id="land_[^\n]*\n', '', track_text, flags=re.M)
    track_text = re.sub(r'\n\[sub_resource[^\n]*id="Land_[^\n]*\n.*?(?=\n\[)', '', track_text, flags=re.S)
    for key in ('river', 'bridges', 'terrain_patches', 'countryside_terrain'):
        track_text = re.sub(r'^' + key + r' = .*\n', '', track_text, flags=re.M)
    bridge_uid = (ROOT / 'scripts/data/rally_bridge_placement.gd.uid').read_text(
        encoding='utf-8').strip()
    patch_uid = (ROOT / 'scripts/data/rally_terrain_patch.gd.uid').read_text(
        encoding='utf-8').strip()
    ext = f'''[ext_resource type="Resource" path="res://data/stage/openworld_river.tres" id="land_river"]
[ext_resource type="Script" uid="{bridge_uid}" path="res://scripts/data/rally_bridge_placement.gd" id="land_bridge"]
[ext_resource type="Script" uid="{patch_uid}" path="res://scripts/data/rally_terrain_patch.gd" id="land_patch"]
'''
    subs = []
    for i, (name, distance, point) in enumerate(bridges):
        subs.append('''[sub_resource type="Resource" id="Land_Bridge_%d"]
script = ExtResource("land_bridge")
display_name = "Мост · %s"
distance = %.3f
use_world_anchor = true
world_anchor = Vector3(%.3f, %.3f, %.3f)
open_radius = 22.0
water_clearance = 2.5
''' % (i, name, distance, point[0], point[2], point[1]))
    for i, (x, z, rx, rz) in enumerate(LAKES):
        level = country.terrain(x, z) - 1.8
        subs.append('''[sub_resource type="Resource" id="Land_Lake_%d"]
script = ExtResource("land_patch")
center = Vector3(%.3f, %.3f, %.3f)
radius = Vector2(%.1f, %.1f)
height_offset = -3.0
water = true
bank_width = 28.0
''' % (i, x, level, z, rx, rz))
    first_sub = track_text.index('[sub_resource')
    track_text = track_text[:first_sub] + ext + '\n' + '\n'.join(subs) + '\n' + track_text[first_sub:]
    fields = ('countryside_terrain = true\nriver = ExtResource("land_river")\n'
              'bridges = Array[ExtResource("land_bridge")]([%s])\n'
              'terrain_patches = Array[ExtResource("land_patch")]([%s])\n') % (
        ', '.join('SubResource("Land_Bridge_%d")' % i for i in range(len(bridges))),
        ', '.join('SubResource("Land_Lake_%d")' % i for i in range(len(LAKES))))
    track_text = track_text.replace('[resource]\n', '[resource]\n' + fields, 1)
    # A world must retain terrain beyond the narrow roadside strip.
    # The authored CountrysideTerrain already supplies the real broad hills,
    # escarpment and river valley. Keep the procedural noise subtle: a 24 m
    # ridged-noise layer adds unrelated high peaks across the streamed world.
    for key, value in {'terrain_margin': '450.0', 'hills_height': '4.0',
                       'ridge_height': '0.0', 'ridge_frequency': '0.0012',
                       'detail_height': '0.12', 'road_ditch_depth': '0.12',
                       'embankment_min_width': '18.0', 'scenery_density': '1.25',
                       'road_feature_height': '0.0', 'bumps_amplitude': '0.0',
                       'bumps_roughness': '0.0'}.items():
        if re.search(r'^' + key + r' = ', track_text, re.M):
            track_text = re.sub(r'^' + key + r' = .*$', key + ' = ' + value, track_text, flags=re.M)
        else:
            track_text += key + ' = ' + value + '\n'
    print('Ландшафт: река %.1f км, мостов %d, озёр %d; дорог %d' %
          (country.xyz_distances(river_samples)[-1] / 1000, len(bridges), len(LAKES), len(samples)))
    conflicts = river_road_conflicts(samples, river_samples)
    for name, meters in conflicts:
        print('  КОНФЛИКТ: %s идёт в русле %.0f м подряд' % (name, meters))
    return re.sub(r'\n{3,}', '\n\n', track_text)


if __name__ == '__main__':
    path = ROOT / 'data/tracks/stage_openworld.tres'
    path.write_text(apply_landscape(path.read_text(encoding='utf-8')), encoding='utf-8')
