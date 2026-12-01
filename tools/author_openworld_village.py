#!/usr/bin/env python3
"""Автор посёлка открытого мира: сетка улиц по образцу типичного посёлка.

Сеть ~40 км:
  * главная улица (от центра на восток и запад — спавн в центре);
  * 8 продольных улиц (север-юг) и 5 поперечных (восток-запад) — сетка;
  * кольцевая улица вокруг посёлка;
  * 6 выездов в поля (север, юг, восток, запад, северо-восток, юго-запад).

Все улицы следуют единому рельефу h(x,z), поэтому на пересечениях высоты
совпадают и перекрёстки без ступенек. Улицы — отдельные Curve3D
(road_curve + extra_road_curves); пересечения — геометрические
(полотна пересекаются, машина свободно переезжает с улицы на улицу).

Запуск: python3 tools/author_openworld_village.py
"""

import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))

import route_kit as rk  # noqa: E402
import stage_model as model  # noqa: E402

TRACKS_DIR = ROOT / "data" / "tracks"


# ------------------------------------------------------------------ рельеф

def height_at(x, z):
    """Единый рельеф посёлка и полей: пологие волны + рост к краям."""
    h = 3.0 * math.sin(x / 600.0) + 2.0 * math.cos(z / 500.0) \
        + 1.5 * math.sin((x + z) / 800.0)
    dist = math.hypot(x, z)
    if dist > 800.0:
        h += 0.003 * (dist - 800.0)  # поля за посёлком — холмы
    return h


# ------------------------------------------------------------------ улицы

def densify(waypoints, step=1.0):
    """Ломаная (x,z) -> плотный intent (x, z, высота) с шагом step."""
    pts = []
    for (x0, z0), (x1, z1) in zip(waypoints, waypoints[1:]):
        seg_len = math.hypot(x1 - x0, z1 - z0)
        n = max(1, int(seg_len / step))
        for i in range(n):
            t = i / n
            x = x0 + (x1 - x0) * t
            z = z0 + (z1 - z0) * t
            pts.append((x, z, height_at(x, z)))
    x, z = waypoints[-1]
    pts.append((x, z, height_at(x, z)))
    return pts


def write_street(name, waypoints, out_path):
    intent = densify(waypoints)
    ctrl = rk.select_controls(intent)
    rk.write_curve(ctrl, str(out_path))
    length = rk.xz_distances(intent)[-1]
    print("  %-14s %3d контрольных, %.0f м" % (name, len(ctrl), length))
    return intent, length


def sample_written(path):
    ctrl = model.load_curve(str(path))
    return [(p[0], p[2], p[1]) for p in model.sample_curve(ctrl, 1.0)]


def check_street(path, intent):
    """Высота и план записанной кривой против замысла (без самосближения:
    улицы законно пересекаются)."""
    samples = sample_written(path)
    sacc = rk.xz_distances(samples)
    iacc = rk.xz_distances(intent)
    total = min(sacc[-1], iacc[-1])

    def h_at(arr, acc, xz):
        j = 0
        while j < len(acc) - 2 and acc[j + 1] < xz:
            j += 1
        t = (xz - acc[j]) / max(1e-6, acc[j + 1] - acc[j])
        return arr[j][2] + (arr[j + 1][2] - arr[j][2]) * t

    worst_h = 0.0
    for xz in range(5, int(total) - 5, 5):
        worst_h = max(worst_h, abs(h_at(samples, sacc, float(xz))
                                   - h_at(intent, iacc, float(xz))))
    worst_grade = 0.0
    for i in range(1, len(samples)):
        dxz = math.dist(samples[i - 1][:2], samples[i][:2])
        if dxz > 0.01:
            worst_grade = max(worst_grade,
                              abs(samples[i][2] - samples[i - 1][2]) / dxz)
    ok = worst_h <= 0.5 and worst_grade <= 0.14
    print("    Δвысота %.2f м, уклон макс %.1f%% — %s"
          % (worst_h, worst_grade * 100.0, "OK" if ok else "ПРОВАЛ"))
    return ok


def crossing_angle(sa, sb):
    """Мин. угол пересечения двух улиц (град). 90 — прямой перекрёсток."""
    best = 90.0
    for i in range(0, len(sa) - 1, 8):
        ax, az = sa[i][0], sa[i][1]
        bx, bz = sa[i + 1][0], sa[i + 1][1]
        dax, daz = bx - ax, bz - az
        la = math.hypot(dax, daz)
        if la < 1e-6:
            continue
        for j in range(0, len(sb) - 1, 8):
            cx, cz = sb[j][0], sb[j][1]
            dx, dz = sb[j + 1][0], sb[j + 1][1]
            dbx, dbz = dx - cx, dz - cz
            lb = math.hypot(dbx, dbz)
            if lb < 1e-6:
                continue
            # расстояние от точки a до отрезка b
            t = max(0.0, min(1.0, ((ax - cx) * dbx + (az - cz) * dbz) / (lb * lb)))
            px, pz = cx + dbx * t, cz + dbz * t
            if math.hypot(ax - px, az - pz) < 6.0:
                cosang = abs((dax * dbx + daz * dbz) / (la * lb))
                ang = math.degrees(math.acos(max(-1.0, min(1.0, cosang))))
                best = min(best, ang)
    return best


# ------------------------------------------------------------------ сеть

def main():
    streets = []  # (имя, ломаная, файл)

    # Главная улица: от центра на восток (спавн в центре посёлка).
    streets.append(("main_e", [(0, 0), (400, 30), (900, -20), (1400, 40), (1800, -30)],
                    TRACKS_DIR / "stage_openworld_route.tres"))
    streets.append(("main_w", [(0, 0), (-400, -20), (-900, 30), (-1400, -40), (-1800, 20)],
                    TRACKS_DIR / "stage_openworld_road_main_w.tres"))

    # Продольные улицы (север-юг), x = -1200..1200 без 0.
    for idx, x in enumerate((-1200, -900, -600, -300, 300, 600, 900, 1200), 1):
        wob = 25.0 if idx % 2 else -25.0
        streets.append(("long_%02d" % idx,
                        [(x, -650), (x + wob, -300), (x - wob, 50), (x + wob, 350), (x, 650)],
                        TRACKS_DIR / ("stage_openworld_road_long_%02d.tres" % idx)))

    # Поперечные улицы (восток-запад).
    for idx, z in enumerate((-380, -150, 80, 310, 540), 1):
        wob = 20.0 if idx % 2 else -20.0
        streets.append(("cross_%02d" % idx,
                        [(-1300, z), (-600, z + wob), (100, z - wob), (700, z + wob), (1300, z)],
                        TRACKS_DIR / ("stage_openworld_road_cross_%02d.tres" % idx)))

    # Кольцевая улица (прямоугольник со скруглёнными углами).
    ring = [(700, -420), (0, -470), (-700, -420), (-760, 0), (-700, 420),
            (0, 470), (700, 420), (760, 0), (700, -420)]
    streets.append(("ring", ring, TRACKS_DIR / "stage_openworld_road_ring.tres"))

    # Выезды в поля.
    streets.append(("out_n", [(300, -650), (600, -1200), (500, -2000), (700, -2800)],
                    TRACKS_DIR / "stage_openworld_road_out_n.tres"))
    streets.append(("out_s", [(-300, 650), (-500, 1500), (-300, 2300), (-600, 3000)],
                    TRACKS_DIR / "stage_openworld_road_out_s.tres"))
    streets.append(("out_e", [(1800, -30), (2400, 100), (3000, -100), (3600, 50)],
                    TRACKS_DIR / "stage_openworld_road_out_e.tres"))
    streets.append(("out_w", [(-1800, 20), (-2400, -100), (-3000, 100), (-3600, -50)],
                    TRACKS_DIR / "stage_openworld_road_out_w.tres"))
    streets.append(("out_ne", [(1200, -650), (1800, -1300), (2300, -1900)],
                    TRACKS_DIR / "stage_openworld_road_out_ne.tres"))
    streets.append(("out_sw", [(-1200, 650), (-1800, 1300), (-2300, 1900)],
                    TRACKS_DIR / "stage_openworld_road_out_sw.tres"))

    print("улиц: %d" % len(streets))
    total = 0.0
    all_ok = True
    samples = {}
    for name, waypoints, path in streets:
        intent, length = write_street(name, waypoints, path)
        total += length
        samples[name] = sample_written(path)
        if not check_street(path, intent):
            all_ok = False
    print("\nсуммарно: %.1f км" % (total / 1000.0))

    # Углы пересечений: острые (< 15°) — клинья полотен, их надо править.
    print("\nострые пересечения (< 15°):")
    names = [s[0] for s in streets]
    sharp = 0
    for i in range(len(names)):
        for j in range(i + 1, len(names)):
            if {names[i], names[j]} == {"main_e", "main_w"}:
                continue  # одна главная улица, угол 180° — не клин
            ang = crossing_angle(samples[names[i]], samples[names[j]])
            if ang < 15.0:
                sharp += 1
                print("  %s x %s: %.0f°" % (names[i], names[j], ang))
    if sharp == 0:
        print("  нет")

    print("\nитог: %s" % ("OK" if all_ok and sharp == 0 else "ЕСТЬ ПРОБЛЕМЫ"))

    # Пересобрать PNG-план сети.
    import plot_stage_plan
    plan = plot_stage_plan.build_stage_plan(
        TRACKS_DIR / "stage_openworld.tres",
        ROOT / "docs" / "previews" / "openworld_stage_plan.png",
    )
    print("план: %s" % plan)
    return 0 if all_ok and sharp == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
