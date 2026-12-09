#!/usr/bin/env python3
"""Автор открытого мира «КОТСУОЛДС» — карта по реальной географии Англии.

Прошлая карта была почти плоской (рельеф −8…+9 м) и после пересохранения
ресурса из редактора теряла авторские поля — земля строилась по размытым
высотам дорог и на соединениях вырастали бугры. Этот инструмент строит
карту заново, целиком по мотивам реальных географических карт Англии
(Котсуолдс, Глостершир — окрестности Стау-на-Уолде):

  * рельеф — плато городка (~+30 м), гряда вдоль Fosse Way, крутой
    западный эскарпмент (как настоящий край Котсуолда), низина реки
    Уиндраш с широкой долиной, долина реки Ай на северо-западе,
    холмы Моджерсбери и Риссингтонского плато, вересковая возвышенность
    на юго-востоке; относительный перепад высот ~70 м;
  * река Уиндраш меандрирует через всю долину с запада на восток;
  * озёра — пять котловин: три в долине Уиндраша (как у Бортон-на-Уотер),
    одна в долине Ай, одна на верещатнике;
  * городок — Стау-на-Уолде: рыночная площадь на гребне, радиальные
    улицы (High Street, Sheep Street, Digbeth Street, Church Street,
    Park Street, Well Lane, Union Street, Oxford Street), задние
    проулки, петля-новостройка Park Close;
  * деревни — Бортон-на-Уотер (улица вдоль реки, два моста через
    Уиндраш — «Венеция Котсуолдса»), Уик-Риссингтон, ОДДИНГТОН,
    Доннингтон, Бродвелл;
  * грэмджи-хутора — Моджерсбери, Лоуэр-Суэлл, Айкомб, Адлестроп;
  * дороги Англии — римская Fosse Way насквозь с севера на юг,
    B-roads (Moreton Road, Chipping Norton Road, London Road),
    изгородные просёлки со смещёнными перекрёстками, фермерские
    дороги-тупички к полям;
  * восемь густых лесных массивов (Eyford Wood, Maugersbury Wood,
    Wyck Wood, Icomb Wood, Oddington Copse, Barton Wood, Spring Copse,
    Great Rissington Wood), луга вдоль рек, пашни, верещатник.

Все дороги следуют единому рельефу h(x,z), поэтому на перекрёстках высоты
совпадают. Кривые пишутся с монотонными касательными Фрича—Карлсона и
плотными контрольными точками — интерполяция не создаёт бугров; движок
дополнительно смешивает высоты всех дорог рядом с перекрёстком, поэтому
даже соединения, нарисованные вручную в студии, остаются гладкими.
После записи каждая кривая проверяется: отклонение от замысла, уклон,
острые пересечения (< 22°), параллельные «чуланы».

Запуск:  python3 tools/author_openworld_countryside.py
"""
import math
import os
import random
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import route_kit as kit  # noqa: E402
import stage_model as model  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TRACKS = os.path.join(ROOT, "data", "tracks")
TRACK_PATH = os.path.join(TRACKS, "stage_openworld.tres")
SCENERY_PATH = os.path.join(ROOT, "data", "stage", "openworld_scenery.tres")

SEED = 31226


# ================================================================= рельеф
def smoothstep(e0, e1, x):
    """Как smoothstep в Godot: t*t*(3 - 2*t) с клэмпом. Совпадает один в один."""
    t = min(1.0, max(0.0, (x - e0) / max(1e-9, e1 - e0)))
    return t * t * (3.0 - 2.0 * t)


def windrush_center(x):
    """Ось долины Уиндраша: меандр с запада на восток через всю карту."""
    return 1000.0 + 140.0 * math.sin(x / 700.0) + 60.0 * math.sin(x / 310.0)


def terrain(x, z):
    """Единый рельеф карты «КОТСУОЛДС»: плато, эскарпмент, долины, холмы.

    Повторяет реальные черты Котсуолдса вокруг Стау-на-Уолде: городок на
    гребне, римская Fosse Way по гряде, крутой склон на запад (эскарпмент),
    широкая низина Уиндраша на юге, долина Ай на северо-западе, холмы на
    востоке. Движок обязан повторять эту функцию один в один — см.
    scripts/track/countryside_terrain.gd (углы там тоже в градусах).
    """

    def bump(cx, cz, rx, rz, rot_deg, amp):
        rot = math.radians(rot_deg)
        u = (math.cos(rot) * (x - cx) + math.sin(rot) * (z - cz)) / rx
        v = (-math.sin(rot) * (x - cx) + math.cos(rot) * (z - cz)) / rz
        return amp * math.exp(-(u * u + v * v))

    h = 0.0
    # Плато городка: Стау стоит на гребне холма.
    h += bump(0.0, 0.0, 950.0, 620.0, -35.0, 14.0)
    # Холм Моджерсбери к юго-востоку.
    h += bump(1030.0, 670.0, 380.0, 300.0, 0.0, 12.0)
    # Риссингтонское плато на востоке.
    h += bump(1900.0, -150.0, 800.0, 700.0, 15.0, 10.0)
    # Возвышение Доннингтона на севере.
    h += bump(350.0, -1750.0, 750.0, 550.0, 0.0, 8.0)
    # Вересковая возвышенность юго-востока.
    h += bump(1800.0, 1650.0, 800.0, 650.0, -12.0, 13.0)
    # Долина реки Ай на северо-западе (Лоуэр-Суэлл, луга).
    h += bump(-800.0, -1450.0, 1050.0, 620.0, 20.0, -14.0)
    # Пашенное понижение запада за эскарпментом.
    h += bump(-1900.0, 400.0, 750.0, 650.0, 0.0, -5.0)
    # Гряда вдоль Fosse Way на севере.
    h += bump(-500.0, -1200.0, 520.0, 900.0, 0.0, 9.0)
    # Долина Уиндраша: широкая плавная низина с меандром.
    dz = (z - windrush_center(x)) / 300.0
    h += -18.0 * math.exp(-dz * dz)
    # Полевая волна: гребни и лощины полей.
    h += 2.0 * math.sin(x / 240.0 + z / 380.0)
    h += 1.3 * math.cos(x / 150.0 - z / 200.0)
    h += 0.7 * math.sin((x + z) / 95.0)
    # Западный эскарпмент Котсуолда: местность обрывается к низине.
    h -= 30.0 * (1.0 - smoothstep(-1550.0, -750.0, x))
    # Поля за краями карты подрастают, мир не «обрывается в плоскость».
    d = math.hypot(x, z)
    if d > 2100.0:
        h += 0.0016 * (d - 2100.0) ** 1.12
    return h


# ================================================================= классы
# имя: (покрытие, полуширина, цвет полотна, grip, rolling)
CLASSES = {
    "square": ("Асфальт", 6.5, (0.335, 0.335, 0.35), 1.0, 0.85),
    "street": ("Асфальт", 4.6, (0.335, 0.335, 0.35), 1.0, 0.85),
    "lane": ("Асфальт", 3.2, (0.36, 0.355, 0.36), 1.0, 0.85),
    "country": ("Асфальт", 5.2, (0.36, 0.355, 0.36), 1.0, 0.85),
    "hedgerow": ("Гравий", 3.5, (0.43, 0.365, 0.26), 0.92, 1.1),
    "village": ("Асфальт", 4.0, (0.35, 0.345, 0.355), 1.0, 0.85),
    "village_lane": ("Гравий", 3.0, (0.44, 0.38, 0.28), 0.92, 1.15),
    "track": ("Гравий", 2.6, (0.46, 0.4, 0.3), 0.9, 1.2),
}


# ================================================================= геометрия
def organic(pts, amp, seed, closed=False):
    """Плавный боковой «дрожащий» изгиб ломаной: дорога живая, не линейка.

    Смещение кумулятивно по пройденной хорде, поэтому кривая остаётся
    гладкой. Концы (узлы перекрёстков) не двигаются; у замкнутых петель
    без узлов волна периодична по всей длине.
    """
    rng = random.Random(seed)
    phases = [(rng.uniform(0.0, math.tau), rng.uniform(60.0, 190.0))
              for _ in range(3)]
    amps = (amp, amp * 0.5, amp * 0.25)
    out = []
    acc = 0.0
    for i, (x, z) in enumerate(pts):
        if i > 0:
            acc += math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1])
        wobble = sum(a * math.sin(acc / w + ph)
                     for a, (ph, w) in zip(amps, phases))
        if closed:
            fade = 1.0
        elif i == 0 or i == len(pts) - 1:
            fade = 0.0
        else:
            fade = min(1.0, min(i, len(pts) - 1 - i) / 2.0)
        nx, nz = _normal(pts, i)
        out.append((x + nx * wobble * fade, z + nz * wobble * fade))
    return out


def _normal(pts, i):
    a = pts[max(0, i - 1)]
    b = pts[min(len(pts) - 1, i + 1)]
    dx, dz = b[0] - a[0], b[1] - a[1]
    l = math.hypot(dx, dz) or 1.0
    return -dz / l, dx / l


def fillet(pts, radius=12.0, max_angle=38.0):
    """Скруглить острые углы ломаной дугой (Безье по вершине угла)."""
    if len(pts) < 3:
        return list(pts)
    out = [pts[0]]
    for i in range(1, len(pts) - 1):
        ax, az = pts[i - 1]
        bx, bz = pts[i]
        cx, cz = pts[i + 1]
        v1 = (bx - ax, bz - az)
        v2 = (cx - bx, cz - bz)
        l1 = math.hypot(*v1)
        l2 = math.hypot(*v2)
        if l1 < 1e-6 or l2 < 1e-6:
            continue
        cosang = max(-1.0, min(1.0, (v1[0] * v2[0] + v1[1] * v2[1]) / (l1 * l2)))
        ang = math.degrees(math.acos(cosang))
        if ang > max_angle:
            r = min(radius, l1 * 0.4, l2 * 0.4)
            turn = math.radians(180.0 - ang)
            steps = max(3, int(r * turn / 2.5))
            p0 = (bx - v1[0] / l1 * r, bz - v1[1] / l1 * r)
            p2 = (bx + v2[0] / l2 * r, bz + v2[1] / l2 * r)
            for k in range(steps + 1):
                t = k / steps
                u = 1.0 - t
                out.append((u * u * p0[0] + 2 * u * t * bx + t * t * p2[0],
                            u * u * p0[1] + 2 * u * t * bz + t * t * p2[1]))
            continue
        out.append(pts[i])
    out.append(pts[-1])
    return out


def densify(pts, step=1.5):
    """Ломаная -> плотные точки с высотой terrain()."""
    out = []
    for (x0, z0), (x1, z1) in zip(pts, pts[1:]):
        seg = math.hypot(x1 - x0, z1 - z0)
        n = max(1, int(seg / step))
        for k in range(n):
            t = k / n
            x = x0 + (x1 - x0) * t
            z = z0 + (z1 - z0) * t
            out.append((x, z, terrain(x, z)))
    x, z = pts[-1]
    out.append((x, z, terrain(x, z)))
    return out


# ============================================================ генераторы
def market_square():
    """Рыночная площадь Стау: вытянутая трапеция со скруглёнными углами."""
    raw = [(-92.0, -48.0), (30.0, -62.0), (58.0, -18.0), (46.0, 38.0),
           (-60.0, 58.0), (-92.0, 8.0)]
    loop = fillet(raw + [raw[0]], radius=17.0, max_angle=30.0)[:-1]
    return organic(loop, 2.5, SEED + 1, closed=True), raw


def on_square(raw, corner, toward, shift=0.0):
    """Точка посадки улицы на площадь: смещение вдоль ребра от вершины."""
    ax, az = raw[corner]
    bx, bz = raw[toward]
    l = math.hypot(bx - ax, bz - az)
    t = shift / l
    return (ax + (bx - ax) * t, az + (bz - az) * t)


def radial(points, seed, amp=14.0):
    """Улица от площади: органичная кривая через заданные точки."""
    pts = fillet(points, radius=13.0, max_angle=46.0)
    return organic(pts, amp, seed)


def street_village(points, seed, amp=12.0):
    """Уличная деревня: одна длинная кривая улица через всю деревню."""
    return radial(points, seed, amp)


def winding(a, b, seed, bulge=90.0, amp=16.0):
    """Просёлок A→B: дуга с боковым прогибом + дрожь (hedgerow lane)."""
    ax, az = a
    bx, bz = b
    mx, mz = (ax + bx) / 2.0, (az + bz) / 2.0
    dx, dz = bx - ax, bz - az
    l = math.hypot(dx, dz) or 1.0
    nx, nz = -dz / l, dx / l
    rng = random.Random(seed)
    bow = bulge if rng.random() < 0.5 else -bulge
    mid = (mx + nx * bow, mz + nz * bow)
    third = (ax + dx * 0.3 + nx * bow * 0.6, az + dz * 0.3 + nz * bow * 0.6)
    two = (ax + dx * 0.72 + nx * bow * 0.35, az + dz * 0.72 + nz * bow * 0.35)
    pts = fillet([a, third, mid, two, b], radius=20.0, max_angle=50.0)
    return organic(pts, amp, seed)


def lollipop(loop, attach, seed):
    """Петля-«леденец»: контур с выездом в точке attach (начало = конец)."""
    clean = [p for p in loop if math.dist(p, attach) > 0.5]
    pts = [attach] + clean + [attach]
    pts = fillet(pts, radius=9.0, max_angle=42.0)
    return organic(pts, 3.0, seed)


# ================================================================ геодезия
GEO = {}


def attach_at(name, x, z):
    """Точная точка стыковки: ближайший узел уже построенной ломаной.

    Концы перекрёстка сажаются на реальный узел полилинии другой дороги,
    поэтому обе дороги гарантированно проходят через одну точку мира
    (а высота в ней — один terrain()), и соединение получается гладким.
    """
    pts = GEO[name]
    best = min(pts, key=lambda p: math.hypot(p[0] - x, p[1] - z))
    return (best[0], best[1])


# ================================================================= Roads
def build_roads():
    """Все дороги карты. Каждая: имя -> (класс, ломаная, closed).

    Стыковки — настоящие Т- и Y-перекрёстки: концы улиц совпадают с
    точками других улиц (литеральные координаты или узлы уже построенных
    ломаных через vertex_of). Дороги вычисляются в два прохода: сначала
    независимые (площадь, улицы городка, Fosse Way, деревенские улицы),
    затем дороги, стыкующиеся с их узлами. Римская Fosse Way режется
    насквозь с перекрёстками по пути.
    """
    roads = {}

    def add(name, cls, pts, closed=False):
        roads[name] = {"name": name, "cls": cls, "pts": pts, "closed": closed}
        GEO[name] = pts

    # ---- Проход 1: Стау-на-Уолде — площадь и радиальные улицы ----
    sq_loop, sq_raw = market_square()
    add("town_square", "square", sq_loop, closed=True)

    n_sq = on_square(sq_raw, 0, 1, shift=28.0)      # север площади
    ne_sq = on_square(sq_raw, 1, 2, shift=10.0)     # северо-восток
    se_sq = on_square(sq_raw, 2, 3, shift=34.0)     # юго-восток
    s_sq = on_square(sq_raw, 3, 4, shift=16.0)      # юг
    sw_sq = on_square(sq_raw, 4, 5, shift=12.0)     # юго-запад (Дигбет)
    w_sq = on_square(sq_raw, 5, 0, shift=14.0)      # запад (Юнион)

    add("high_street", "street", radial(
        [n_sq, (-38.0, -120.0), (-52.0, -230.0), (-30.0, -360.0), (-8.0, -470.0), (10.0, -570.0)],
        SEED + 11))
    add("sheep_street", "street", radial(
        [se_sq, (90.0, 110.0), (160.0, 200.0), (260.0, 280.0), (380.0, 350.0),
         (500.0, 420.0), (620.0, 470.0)], SEED + 12))
    add("digbeth_street", "street", radial(
        [sw_sq, (-158.0, 92.0), (-242.0, 162.0), (-338.0, 238.0), (-424.0, 318.0)],
        SEED + 13))
    add("church_street", "lane", radial(
        [ne_sq, (104.0, -26.0), (172.0, 4.0)], SEED + 14, amp=7.0))
    add("park_street", "street", radial(
        [ne_sq, (86.0, -118.0), (168.0, -196.0), (238.0, -258.0)], SEED + 15))
    add("well_lane", "lane", radial(
        [s_sq, (-4.0, 132.0), (-42.0, 224.0), (14.0, 318.0)], SEED + 16, amp=10.0))
    add("union_street", "street", radial(
        [w_sq, (-168.0, -24.0), (-262.0, -20.0)], SEED + 17, amp=5.0))
    add("oxford_street", "street", radial(
        [se_sq, (150.0, 55.0), (300.0, 90.0)], SEED + 18, amp=8.0))

    # ---- Проход 1: деревенские улицы с литеральными координатами ----
    # Бортон-на-Уотер: улица вдоль Уиндраша, дважды переходит реку мостами.
    add("bourton_street", "village", radial([
        (-620.0, 760.0), (-240.0, 830.0), (-60.0, 1100.0), (140.0, 1180.0),
        (520.0, 1230.0), (660.0, 1120.0), (900.0, 1080.0), (1280.0, 1030.0)],
        SEED + 51, amp=6.0))
    # ОДДИНГТОН: деревня в низменности к юго-западу, от Fosse Way.
    add("oddington_street", "village", street_village([
        (-260.0, 900.0), (-500.0, 980.0), (-760.0, 1100.0), (-1020.0, 1260.0),
        (-1240.0, 1420.0)], SEED + 55, amp=9.0))
    add("maugersbury_lane", "hedgerow", winding(
        (620.0, 470.0), (1032.0, 668.0), SEED + 41, bulge=60.0))

    # ---- Проход 1: римская дорога и B-roads ----
    add("fosse_way", "country", [
        (-256.0, -2350.0), (-258.0, -1750.0), (-260.0, -1150.0), (-262.0, -560.0),
        (-262.0, -20.0), (-258.0, 320.0), (-260.0, 900.0), (-264.0, 1600.0),
        (-262.0, 2350.0)])
    add("north_road", "country", [
        (10.0, -570.0), (60.0, -900.0), (110.0, -1250.0), (150.0, -1500.0),
        (170.0, -1800.0), (178.0, -2350.0)])
    add("chipping_road", "country", [
        (238.0, -258.0), (356.0, -452.0), (540.0, -688.0), (768.0, -980.0),
        (1002.0, -1290.0), (1152.0, -1746.0)])
    add("london_road", "country", [
        (300.0, 90.0), (650.0, 170.0), (900.0, 230.0), (1150.0, 300.0),
        (1400.0, 390.0), (1750.0, 420.0)])

    # ---- Проход 2: дороги, стыкующиеся с узлами прохода 1 ----
    add("bourton_road", "country", [
        (-424.0, 318.0), (-390.0, 520.0), (-330.0, 700.0), attach_at("bourton_street", -240.0, 830.0)])
    add("bourton_green", "lane", lollipop(
        [(-160.0, 1170.0), (-420.0, 1210.0), (-470.0, 1150.0), (-250.0, 1080.0)],
        attach_at("bourton_street", -60.0, 1100.0), SEED + 52), closed=True)
    # Уик-Риссингтон: деревня на плато к северо-востоку от Бортон-стрит.
    add("wyck_road", "village", radial([
        attach_at("bourton_street", 1280.0, 1030.0), (1330.0, 830.0), (1360.0, 560.0),
        (1400.0, 320.0), (1450.0, 120.0)], SEED + 53, amp=7.0))
    add("wyck_loop", "village_lane", lollipop(
        [(1560.0, 80.0), (1630.0, 170.0), (1560.0, 280.0)],
        (1450.0, 120.0), SEED + 54), closed=True)
    add("oddington_lane", "village_lane", lollipop(
        [(-1370.0, 1480.0), (-1400.0, 1620.0), (-1290.0, 1690.0), (-1180.0, 1600.0)],
        (-1240.0, 1420.0), SEED + 56), closed=True)
    add("quarry_lane", "lane", radial(
        [(w_sq[0] - 52.0, w_sq[1] - 2.0), (-300.0, -120.0), (-352.0, -282.0), (-430.0, -360.0)],
        SEED + 21, amp=9.0))
    add("mill_lane", "lane", radial(
        [(14.0, 318.0), (118.0, 362.0), (268.0, 338.0), attach_at("sheep_street", 380.0, 350.0)],
        SEED + 22, amp=9.0))
    add("nurse_lane", "lane", radial(
        [(172.0, 4.0), (214.0, 74.0), attach_at("sheep_street", 160.0, 200.0)],
        SEED + 23, amp=6.0))
    add("park_close", "lane", lollipop(
        [(332.0, -318.0), (438.0, -296.0), (486.0, -206.0), (432.0, -132.0),
         (326.0, -138.0), (262.0, -196.0)],
        (238.0, -258.0), SEED + 24), closed=True)

    # ---- Грэмджи (хутора) ----
    add("maugersbury_loop", "lane", lollipop(
        [(1130.0, 730.0), (1150.0, 845.0), (1080.0, 925.0), (975.0, 890.0), (950.0, 765.0)],
        (1032.0, 668.0), SEED + 42), closed=True)
    add("swell_lane", "hedgerow", winding(
        attach_at("north_road", 110.0, -1250.0), (-200.0, -1080.0), SEED + 43, bulge=-60.0))
    add("swell_loop", "lane", lollipop(
        [(-320.0, -1130.0), (-360.0, -1250.0), (-270.0, -1320.0), (-160.0, -1260.0)],
        (-200.0, -1080.0), SEED + 44), closed=True)
    add("icomb_lane", "hedgerow", winding(
        (-262.0, -560.0), (-950.0, -260.0), SEED + 45, bulge=55.0))
    add("icomb_loop", "lane", lollipop(
        [(-1070.0, -190.0), (-1140.0, -300.0), (-1080.0, -420.0), (-940.0, -380.0)],
        (-950.0, -260.0), SEED + 46), closed=True)
    add("adlestrop_lane", "hedgerow", winding(
        (1750.0, 420.0), (1850.0, 200.0), SEED + 47, bulge=25.0, amp=6.0))
    add("adlestrop_loop", "lane", lollipop(
        [(1880.0, 470.0), (2000.0, 560.0), (2060.0, 450.0), (1960.0, 330.0)],
        (1750.0, 420.0), SEED + 48), closed=True)
    # Бродвелл: хутор к северо-востоку от дороги Чиппинг-Нортон.
    add("broadwell_road", "hedgerow", winding(
        (1152.0, -1746.0), (1850.0, -1960.0), SEED + 57, bulge=45.0, amp=8.0))
    add("broadwell_loop", "village_lane", lollipop(
        [(1970.0, -1900.0), (2020.0, -2020.0), (1930.0, -2120.0), (1810.0, -2080.0)],
        (1850.0, -1960.0), SEED + 58), closed=True)
    # Доннингтон: петля у северной дороги.
    add("donnington_loop", "lane", lollipop(
        [(360.0, -1560.0), (470.0, -1660.0), (480.0, -1780.0), (380.0, -1740.0)],
        attach_at("north_road", 150.0, -1500.0), SEED + 59), closed=True)

    # ---- Полевые фермерские дороги ----
    add("farm_track_w", "track", winding(
        attach_at("oddington_street", -760.0, 1100.0), (-1180.0, 660.0), SEED + 81,
        bulge=-30.0, amp=10.0))
    add("farm_track_e", "track", winding(
        attach_at("maugersbury_lane", 960.0, 590.0), (1220.0, 420.0), SEED + 82,
        bulge=-40.0, amp=10.0))
    add("farm_track_n", "track", winding(
        (-260.0, -1150.0), (-600.0, -1350.0), SEED + 83, bulge=45.0, amp=10.0))
    add("farm_track_s", "track", winding(
        attach_at("bourton_street", 900.0, 1080.0), (1180.0, 1300.0), SEED + 84,
        bulge=40.0, amp=10.0))
    return roads


ORDER = [
    "high_street",
    "town_square", "sheep_street", "digbeth_street", "church_street",
    "park_street", "well_lane", "union_street", "oxford_street",
    "quarry_lane", "mill_lane", "nurse_lane", "park_close",
    "fosse_way", "north_road", "chipping_road", "bourton_road",
    "london_road", "maugersbury_lane", "maugersbury_loop", "swell_lane",
    "swell_loop", "icomb_lane", "icomb_loop", "adlestrop_lane",
    "adlestrop_loop", "bourton_street", "bourton_green", "wyck_road",
    "wyck_loop", "oddington_street", "oddington_lane", "broadwell_road",
    "broadwell_loop", "donnington_loop",
    "farm_track_w", "farm_track_e", "farm_track_n", "farm_track_s",
]

# Пятна биомов (x, z, радиус, зона): 0 лес, 1 верещатник, 2 луг,
# 4 пашня, 5 английская деревня, 6 городок/грэмджи.
BIOME_SPOTS = [
    (-30.0, -12.0, 300.0, 6),      # Стау-на-Уолде: площадь и радиусы
    (330.0, -236.0, 150.0, 6),     # Park Close
    (1064.0, 774.0, 130.0, 6),     # Моджерсбери
    (-260.0, -1160.0, 110.0, 6),   # Лоуэр-Суэлл
    (-950.0, -260.0, 110.0, 6),    # Айкомб
    (1850.0, 200.0, 110.0, 6),     # Адлестроп
    (1850.0, -1960.0, 120.0, 6),   # Бродвелл
    (150.0, -1500.0, 140.0, 5),    # Доннингтон
    (-240.0, 930.0, 230.0, 5),     # Бортон-на-Уотер
    (1420.0, 80.0, 140.0, 5),      # Уик-Риссингтон
    (-1100.0, 1350.0, 200.0, 5),   # ОДДИНГТОН
    # Густые лесные массивы (как настоящие котсуолдские копсы):
    (-1500.0, -900.0, 480.0, 0),   # Eyford Wood
    (1250.0, 900.0, 520.0, 0),     # Maugersbury Wood
    (1750.0, 900.0, 460.0, 0),     # Wyck Wood
    (-1500.0, -300.0, 500.0, 0),   # Icomb Wood
    (-1500.0, 1400.0, 460.0, 0),   # Oddington Copse
    (600.0, -1500.0, 480.0, 0),    # Barton Wood
    (2050.0, 500.0, 380.0, 0),     # Spring Copse
    (1950.0, -1300.0, 420.0, 0),   # Great Rissington Wood
    # Открытые ландшафты:
    (1500.0, 1650.0, 450.0, 1),    # верещатник ЮВ
    (2200.0, 1800.0, 380.0, 1),    # дальний верещатник
    (-100.0, 1300.0, 380.0, 2),    # луга долины Уиндраша
    (200.0, 1420.0, 340.0, 2),     # заливные луга у Бортон
    (-700.0, -1600.0, 360.0, 2),   # луга долины Ай
    (-1900.0, 300.0, 500.0, 4),    # пашенное плато запада
    (700.0, -700.0, 380.0, 4),     # пашни СВ
    (-1900.0, 1900.0, 420.0, 4),   # пашни ЮЗ
]


# ================================================================= запись
def read_uid(path):
    """Сохранить uid кривой: сцена ссылается на неё по uid."""
    try:
        with open(path, "r", encoding="utf-8") as handle:
            head = handle.read(400)
        match = re.search(r'uid="(uid://[^"]+)"', head)
        if match:
            return match.group(1)
    except FileNotFoundError:
        pass
    return None


def write_street(name, pts, closed, path):
    intent = densify(pts)
    # Плотные контрольные точки: кривая почти не отклоняется от замысла,
    # поэтому высоты соседних улиц у перекрёстков совпадают с точностью
    # в считаные сантиметры — соединения без бугров.
    ctrl = kit.select_controls(intent, max_gap=30.0, min_gap=9.0)
    kit.write_curve(ctrl, path, closed=closed, uid=read_uid(path))
    return intent


def sample_written(path):
    ctrl = model.load_curve(path)
    return [(p[0], p[2], p[1]) for p in model.sample_curve(ctrl, 1.0)]


def check_street(path, intent):
    samples = sample_written(path)
    sacc = kit.xz_distances(samples)
    iacc = kit.xz_distances(intent)
    total = min(sacc[-1], iacc[-1])

    def h_at(arr, acc, xz):
        j = 0
        while j < len(acc) - 2 and acc[j + 1] < xz:
            j += 1
        t = (xz - acc[j]) / max(1e-6, acc[j + 1] - acc[j])
        return arr[j][2] + (arr[j + 1][2] - arr[j][2]) * t

    worst_h = 0.0
    for xz in range(5, max(6, int(total) - 5), 5):
        worst_h = max(worst_h, abs(h_at(samples, sacc, float(xz))
                                   - h_at(intent, iacc, float(xz))))
    worst_grade = 0.0
    for i in range(1, len(samples)):
        dxz = math.dist(samples[i - 1][:2], samples[i][:2])
        if dxz > 0.01:
            worst_grade = max(worst_grade,
                              abs(samples[i][2] - samples[i - 1][2]) / dxz)
    return worst_h <= 0.6 and worst_grade <= 0.14, worst_h, worst_grade


def junction_points(roads_by_name):
    """Точки перекрёстков: концы дорог (стыковки Т- и Y-узлов)."""
    points = []
    for road in roads_by_name.values():
        points.append(tuple(round(v, 1) for v in road["pts"][0]))
        points.append(tuple(round(v, 1) for v in road["pts"][-1]))
    return points


def _near_junction(x, z, junctions, reach=16.0):
    for jx, jz in junctions:
        if math.hypot(x - jx, z - jz) < reach:
            return True
    return False


def crossing_angle(sa, sb, junctions=()):
    """Минимальный угол пересечения двух улиц (град) вне зон перекрёстков.

    Рамки рядом с узлами стыковки пропускаются: улицы, выходящие из одной
    точки площади или заканчивающиеся друг в друге, законно «почти
    параллельны» у самого перекрёстка.
    """
    best = 90.0
    for i in range(0, len(sa) - 1, 8):
        ax, az = sa[i][0], sa[i][1]
        bx, bz = sa[i + 1][0], sa[i + 1][1]
        dax, daz = bx - ax, bz - az
        la = math.hypot(dax, daz)
        if la < 1e-6:
            continue
        if _near_junction(ax, az, junctions) or _near_junction(bx, bz, junctions):
            continue
        for j in range(0, len(sb) - 1, 8):
            cx, cz = sb[j][0], sb[j][1]
            dx, dz = sb[j + 1][0], sb[j + 1][1]
            dbx, dbz = dx - cx, dz - cz
            lb = math.hypot(dbx, dbz)
            if lb < 1e-6:
                continue
            if _near_junction(cx, cz, junctions) or _near_junction(dx, dz, junctions):
                continue
            t = max(0.0, min(1.0, ((ax - cx) * dbx + (az - cz) * dbz) / (lb * lb)))
            px, pz = cx + dbx * t, cz + dbz * t
            if math.hypot(ax - px, az - pz) < 7.0:
                cosang = abs((dax * dbx + daz * dbz) / (la * lb))
                ang = math.degrees(math.acos(max(-1.0, min(1.0, cosang))))
                best = min(best, ang)
    return best


def parallel_run(sa, sb, junctions=(), gap=13.0, run=60.0):
    """Две дороги идут рядом (не пересекаясь) дольше `run` метров?"""
    near = 0
    subset_a = sa[::4]
    for pa in subset_a:
        if _near_junction(pa[0], pa[1], junctions):
            continue
        bxz = min(math.hypot(pa[0] - pb[0], pa[1] - pb[1]) for pb in sb[::4])
        if bxz < gap:
            near += 1
    step_a = kit.xz_distances(subset_a)[-1] / max(1, len(subset_a) - 1)
    return near * max(step_a, 1.0) > run


def xyz_distances(pts):
    """Сквозная длина по 3D-точкам — как Curve3D у движка (с высотой)."""
    out = [0.0]
    for i in range(1, len(pts)):
        out.append(out[-1] + math.dist(pts[i - 1], pts[i]))
    return out


def main():
    roads = {r["name"]: r for r in build_roads().values()}
    assert set(ORDER) == set(roads), set(ORDER) ^ set(roads)
    print("дорог: %d" % len(roads))

    # Улицы, исчезнувшие из сети, не должны оставаться сиротами на диске:
    # конфиг их больше не подключает, а Godot продолжит их импортировать.
    import glob
    for old in glob.glob(os.path.join(TRACKS, "stage_openworld_*.tres")):
        stem = os.path.basename(old)[len("stage_openworld_"):-len(".tres")]
        if stem in ORDER or stem == "river":
            continue
        os.remove(old)
        print("  удалён осиротевший %s" % os.path.basename(old))

    total = 0.0
    all_ok = True
    samples = {}
    lengths = {}
    for name in ORDER:
        road = roads[name]
        path = os.path.join(TRACKS, "stage_openworld_%s.tres" % name)
        intent = write_street(name, road["pts"], road["closed"], path)
        ok, dh, grade = check_street(path, intent)
        samples[name] = sample_written(path)
        lengths[name] = xyz_distances(samples[name])[-1]
        total += lengths[name]
        flag = "OK" if ok else "ПРОВАЛ"
        print("  %-18s %-12s %5.0f м  Δ%.2f м  уклон %.1f%%  %s"
              % (name, road["cls"], lengths[name], dh, grade * 100.0, flag))
        all_ok = all_ok and ok
    print("\nсуммарно: %.1f км" % (total / 1000.0))

    print("\nострые пересечения (< 22°):")
    junctions = junction_points(roads)
    sharp = 0
    for i, a in enumerate(ORDER):
        for b in ORDER[i + 1:]:
            ang = crossing_angle(samples[a], samples[b], junctions)
            if ang < 22.0:
                sharp += 1
                print("  %s x %s: %.0f°" % (a, b, ang))
    if sharp == 0:
        print("  нет")
    print("\nпараллельные «чуланы» (рядом > 60 м):")
    runs = 0
    for i, a in enumerate(ORDER):
        for b in ORDER[i + 1:]:
            if parallel_run(samples[a], samples[b], junctions):
                runs += 1
                print("  %s ~ %s" % (a, b))
    if runs == 0:
        print("  нет")

    emit_track_config(order=ORDER, lengths=lengths, roads=roads)
    emit_scenery_config()
    bake_scene_biome_map()

    print("\nитог: %s" % ("OK" if all_ok and sharp == 0 else "ЕСТЬ ПРОБЛЕМЫ"))

    import plot_stage_plan
    plan = plot_stage_plan.build_stage_plan(
        TRACK_PATH,
        os.path.join(ROOT, "docs", "previews", "openworld_stage_plan.png"),
    )
    print("план: %s" % plan)
    return 0 if all_ok and sharp == 0 else 1


# ================================================== конфиг трассы
def emit_track_config(order, lengths, roads):
    """Переписывает stage_openworld.tres: новые кривые + route_sections."""
    ext = []
    for idx, name in enumerate(order):
        rid = "%d_%s" % (idx + 1, name)
        ext.append('[ext_resource type="Curve3D" path="res://data/tracks/stage_openworld_%s.tres" id="%s"]'
                   % (name, rid))
    ext.append('[ext_resource type="Script" path="res://scripts/data/rally_track_config.gd" id="1_script"]')
    ext.append('[ext_resource type="Script" path="res://scripts/data/rally_route_section.gd" id="sec_script"]')

    cum = 0.0
    subs = []
    arr = []
    for idx, name in enumerate(order):
        surface, half, color, grip, rolling = CLASSES[roads[name]["cls"]]
        arr.append('SubResource("RallyRouteSection_%s")' % name)
        subs.append(
            '[sub_resource type="Resource" id="RallyRouteSection_%s"]\n'
            'script = ExtResource("sec_script")\n'
            'start_distance = %.1f\n'
            'title = "%s"\n'
            'surface_name = "%s"\n'
            'half_width = %.1f\n'
            'road_color = Color(%.3f, %.3f, %.3f, 1)\n'
            'grip = %.2f\n'
            'rolling = %.2f\n'
            'transition_length = %.1f\n'
            % (name, cum if idx == 0 else cum + 2.0, name, surface, half,
               color[0], color[1], color[2], grip, rolling,
               60.0 if idx > 0 else 0.0))
        cum += lengths[name]

    curves = ", ".join('ExtResource("%d_%s")' % (idx + 2, name)
                       for idx, name in enumerate(order[1:]))
    # Сцена ссылается на ресурс по uid: пересборка не должна его терять.
    # uid ставится ВНУТРИ скобок тега — как пишет сам Godot; атрибут после
    # `]` ломает парсер и весь ресурс не грузится.
    header = '[gd_resource type="Resource" script_class="RallyTrackConfig" format=3'
    existing_uid = read_uid(TRACK_PATH)
    if existing_uid:
        header += ' uid="%s"' % existing_uid
    header += ']'
    text = (
        header + '\n\n'
        + "\n".join(ext)
        + "\n\n" + "\n".join(subs)
        + "\n\n[resource]\n"
        'script = ExtResource("1_script")\n'
        'id = "openworld"\n'
        'display_name = "КОТСУОЛДС"\n'
        'description = "Открытый мир по реальной географии Англии: Котсуолдс '
        'вокруг Стау-на-Уолде. Плато городка с рыночной площадью, римская '
        'Fosse Way, крутой западный эскарпмент, долина реки Уиндраш с озёрами '
        'и мостами, Бортон-на-Уотер на её берегах, деревни Уик-Риссингтон, '
        'ОДДИНГТОН, Доннингтон и Бродвелл, хутора Моджерсбери, Лоуэр-Суэлл, '
        'Айкомб и Адлестроп. Восемь густых лесов, луга, пашни и верещатники. '
        'Асфальт в городке и деревнях, гравий на просёлках. Свободная езда '
        'без таймера и финиша; R возвращает на дорогу."\n'
        'surface_name = "Смешанное"\n'
        'difficulty = 2\n'
        'target_time = 600.0\n'
        'road_curve = ExtResource("1_high_street")\n'
        'extra_road_curves = Array[Curve3D]([' + curves + '])\n'
        'route_sections = Array[ExtResource("sec_script")]([' + ", ".join(arr) + '])\n'
        'road_half_width = 4.6\n'
        'road_shoulder = 1.6\n'
        'road_step = 2.0\n'
        'road_camber = 0.04\n'
        'offroad_grip = 0.8\n'
        'stream_world = true\n'
        'free_roam = true\n'
        'terrain_margin = 450.0\n'
        'terrain_cell = 7.0\n'
        'terrain_seed = 31415\n'
        'hills_height = 4.0\n'
        'hills_frequency = 0.0021\n'
        'ridge_height = 0.0\n'
        'ridge_frequency = 0.0012\n'
        'hills_fade_start = 14.0\n'
        'hills_fade_length = 110.0\n'
        'max_terrain_slope_deg = 32.0\n'
        'road_ditch_depth = 0.12\n'
        'detail_height = 0.12\n'
        'embankment_slope_deg = 18.0\n'
        'embankment_min_width = 18.0\n'
        'embankment_max_width = 42.0\n'
        'road_feature_height = 0.0\n'
        'road_feature_spacing = 520.0\n'
        'bumps_amplitude = 0.0\n'
        'bumps_wavelength = 13.0\n'
        'bumps_roughness = 0.0\n'
        'bumps_cross = 0.0\n'
        'stage_scene = "res://scenes/rally_stage_openworld.tscn"\n'
        'use_baked_props = false\n'
        'procedural_scenery = true\n'
        'scenery_density = 1.25\n'
        'spawn_route_markers = false\n'
        'spawn_edge_posts = false\n'
        'checkpoint_interval = 0.0\n'
        'spawn_checkpoints = false\n'
        'ground_color = Color(0.4, 0.48, 0.24, 1)\n'
        'ground_color_2 = Color(0.5, 0.54, 0.3, 1)\n'
        'rock_color = Color(0.38, 0.38, 0.36, 1)\n'
        'road_color = Color(0.43, 0.36, 0.26, 1)\n'
        'road_color_2 = Color(0.52, 0.45, 0.33, 1)\n'
        'shoulder_color = Color(0.4, 0.35, 0.25, 1)\n'
        'sky_top_color = Color(0.3, 0.55, 0.85, 1)\n'
        'sky_horizon_color = Color(0.78, 0.85, 0.9, 1)\n'
        'fog_color = Color(0.78, 0.85, 0.9, 1)\n'
        'fog_near = 150.0\n'
        'fog_far = 950.0\n'
        'night_mode = false\n'
        'sun_color = Color(1, 0.97, 0.9, 1)\n'
        'ambient_color = Color(0.6, 0.66, 0.75, 1)\n'
        'ambient_energy = 0.55\n'
        'exposure = 1.05\n'
        'fog_density = 0.0006\n'
        'volumetric_fog = false\n'
        'sun_energy = 1.3\n'
        'sun_pitch = -42.0\n'
        'sun_yaw = 35.0\n'
        'grip_scale = 1.0\n'
    )
    from author_openworld_landscape import apply_landscape
    text = apply_landscape(text)
    with open(TRACK_PATH, "w", encoding="utf-8") as handle:
        handle.write(text)
    print("\nконфиг трассы: %s (секций покрытия: %d)" % (TRACK_PATH, len(subs)))


def emit_scenery_config():
    """openworld_scenery.tres: пространственные биомы + пятна поселений."""
    biomes = ["forest", "heath", "meadow", "roadside", "arable", "village", "town"]
    ext = [
        '[ext_resource type="Script" path="res://scripts/data/rally_scenery_config.gd" id="1_scenery"]',
        '[ext_resource type="Script" path="res://scripts/data/rally_scenery_biome.gd" id="biome_type"]',
    ]
    for b in biomes:
        ext.append('[ext_resource type="Resource" path="res://data/biomes/%s.tres" id="%s"]' % (b, b))
    spots = "PackedVector3Array(%s)" % ", ".join(
        "%.1f, %.1f, %.1f" % (x, z, r) for x, z, r, _ in BIOME_SPOTS)
    zones = "PackedInt32Array(%s)" % ", ".join(str(z) for _, _, _, z in BIOME_SPOTS)
    biome_arr = ", ".join('ExtResource("%s")' % b for b in biomes)
    header = '[gd_resource type="Resource" script_class="RallySceneryConfig" format=3'
    existing_uid = read_uid(SCENERY_PATH)
    if existing_uid:
        header += ' uid="%s"' % existing_uid
    header += ']'
    text = (
        header + '\n\n'
        + "\n".join(ext)
        + "\n\n[resource]\n"
        'script = ExtResource("1_scenery")\n'
        'sample_step = 9.0\n'
        'attempts_per_step = 6\n'
        'success_chance = 0.72\n'
        'density_multiplier = 6.0\n'
        'min_offset_plain = 5.0\n'
        'max_offset = 360.0\n'
        'roadside_prop_chance = 0.12\n'
        'forest_in_all_zones = false\n'
        'cluster_floor = 0.65\n'
        'tree_spacing_scale = 0.72\n'
        'biome_length = 500.0\n'
        'biomes = Array[ExtResource("biome_type")]([' + biome_arr + '])\n'
        'spatial_biomes = true\n'
        'world_forest = true\n'
        'biome_spots = ' + spots + '\n'
        'biome_spot_zones = ' + zones + '\n'
        'ground_cover_density = 2.4\n'
        'grass_density = 1.0\n'
        'extra_grass_density = 0.0\n'
        'extra_grass_prop_ids = Array[String]([])\n'
        'extra_grass_biome_ids = Array[String](["forest"])\n'
        'ground_cover_attempts_per_step = 10\n'
        'max_instances = 500000\n'
        'ps1_filter = true\n'
    )
    with open(SCENERY_PATH, "w", encoding="utf-8") as handle:
        handle.write(text)
    print("конфиг обстановки: %s (пятен: %d)" % (SCENERY_PATH, len(BIOME_SPOTS)))


# Подкраска земли по зонам — как в data/biomes/*.tres (ground_tint/strength).
BIOME_TINTS = {
    1: (0.95, 0.80, 0.58, 0.50),   # heath
    4: (1.00, 0.88, 0.60, 0.60),   # arable
    5: (0.90, 0.88, 0.78, 0.45),   # village
    6: (0.85, 0.84, 0.80, 0.40),   # town
}

SCENE_PATH = os.path.join(ROOT, "scenes", "rally_stage_openworld.tscn")
BIOME_MAP_SIZE = 128
BIOME_MAP_EXTENT = 6400.0


def biome_zone_at(x, z):
    """Тот же выбор зоны, что RallySceneryConfig.biome_zone_at: ближайшее
    пятно по весу (1 − d/radius); вне пятен — fallback (-1)."""
    best_zone, best_weight = -1, 0.0
    for sx, sz, r, zone in BIOME_SPOTS:
        d = math.hypot(x - sx, z - sz)
        if d >= r:
            continue
        weight = 1.0 - d / max(1.0, r)
        if weight > best_weight:
            best_weight = weight
            best_zone = zone
    return best_zone


def bake_scene_biome_map(scene_path=SCENE_PATH):
    """Перезапекает карту биомов 128×128 в сцене открытого мира.

    Материал земли сцены хранит снимок карты биомов; рантайм обновляет
    параметр из пятен обстановки (см. RallyStage._make_ground_material),
    а этот снимок нужен, чтобы запечённый вид сцены не расходился с игрой.
    """
    step = BIOME_MAP_EXTENT / float(BIOME_MAP_SIZE - 1)
    half = BIOME_MAP_EXTENT * 0.5
    bytes_out = []
    for py in range(BIOME_MAP_SIZE):
        z = -half + float(py) * step
        for px in range(BIOME_MAP_SIZE):
            x = -half + float(px) * step
            zone = biome_zone_at(x, z)
            if zone in BIOME_TINTS:
                r, g, b, a = BIOME_TINTS[zone]
            else:
                r, g, b, a = 1.0, 1.0, 1.0, 0.0
            bytes_out += [max(0, min(255, int(round(v * 255.0)))) for v in (r, g, b, a)]
    blob = ", ".join(str(v) for v in bytes_out)
    with open(scene_path, "r", encoding="utf-8") as handle:
        scene = handle.read()
    pattern = re.compile(
        r'(\[sub_resource type="Image" id="Image_6pkee"\]\n'
        r'data = \{\n"data": PackedByteArray\()[^)]*(\),\n"format": "RGBA8",)')
    match = pattern.search(scene)
    if not match:
        print("сцена: карта биомов не найдена, пропуск перезапекания")
        return
    scene = scene[:match.start()] + match.group(1) + blob + match.group(2) + scene[match.end():]
    with open(scene_path, "w", encoding="utf-8") as handle:
        handle.write(scene)
    print("сцена: карта биомов перезапечена (%s)" % os.path.basename(scene_path))


if __name__ == "__main__":
    sys.exit(main())
