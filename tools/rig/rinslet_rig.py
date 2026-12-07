"""Rinslet Walker: полный риг тела + посадка на пассажирское сиденье.

Скрипт не требует Godot: он читает статичный меш ``girls/Rinslet Walker/ri_t.gltf``
(PS2-модель из трёх групп материалов, без скелета), строит человеческий скелет
(20 костей), считает веса кожи прямо по геометрии, ставит модель в позу
«штурман в ковше» и пишет skinned-GLB — ``girls/Rinslet Walker/rinslet_rigged.glb``.

Почему веса считаются здесь: у модели нет ни скелета, ни разбиения на части,
поэтому кости и веса восстанавливаются из формы меша по ориентирам A-позы
(локти и кисти на оси рук x≈±0.445/±0.65, таз на y≈0.95, колени на y≈0.46,
голова выше y≈1.45). Поза сажается на геометрию кресла
``RallyCockpit/Seats/CoDriverBucketSeat`` из ``scenes/rally_car.tscn``.

Запуск:
    python3 tools/rig/rinslet_rig.py            # собрать GLB
    python3 tools/rig/rinslet_rig.py --preview  # + PNG-превью посадки
"""

from __future__ import annotations

import json
import math
import struct
import sys
from pathlib import Path

import numpy as np

TAU = math.tau

ROOT = Path(__file__).resolve().parents[2]
SRC_DIR = ROOT / "girls" / "Rinslet Walker"
SRC_NAME = "ri_t"
OUT_GLB = SRC_DIR / "rinslet_rigged.glb"

# ---------------------------------------------------------------------------
# Скелет: (имя, родитель, голова кости в A-позе, длина до хвоста)
# Имена — стандартный humanoid, чтобы риг читался в Blender/Godot.
# ---------------------------------------------------------------------------
BONES = [
    ("Root", None, (0.0, 0.000, 0.0)),
    ("Hips", "Root", (0.0, 0.950, 0.030)),
    ("Spine", "Hips", (0.0, 1.035, 0.030)),
    ("Chest", "Spine", (0.0, 1.215, 0.032)),
    ("Neck", "Chest", (0.0, 1.445, 0.020)),
    ("Head", "Neck", (0.0, 1.545, 0.022)),
    ("LeftShoulder", "Chest", (0.072, 1.455, 0.022)),
    ("LeftUpperArm", "LeftShoulder", (0.200, 1.462, 0.024)),
    ("LeftLowerArm", "LeftUpperArm", (0.445, 1.462, 0.024)),
    ("LeftHand", "LeftLowerArm", (0.665, 1.450, 0.024)),
    ("RightShoulder", "Chest", (-0.072, 1.455, 0.022)),
    ("RightUpperArm", "RightShoulder", (-0.200, 1.462, 0.024)),
    ("RightLowerArm", "RightUpperArm", (-0.445, 1.462, 0.024)),
    ("RightHand", "RightLowerArm", (-0.665, 1.450, 0.024)),
    ("LeftUpperLeg", "Hips", (0.090, 0.952, 0.030)),
    ("LeftLowerLeg", "LeftUpperLeg", (0.085, 0.462, 0.004)),
    ("LeftFoot", "LeftLowerLeg", (0.085, 0.078, -0.030)),
    ("RightUpperLeg", "Hips", (-0.090, 0.952, 0.030)),
    ("RightLowerLeg", "RightUpperLeg", (-0.085, 0.462, 0.004)),
    ("RightFoot", "RightLowerLeg", (-0.085, 0.078, -0.030)),
]
BONE_NAMES = [name for name, _p, _h in BONES]
BONE_INDEX = {name: i for i, name in enumerate(BONE_NAMES)}
HEAD = {name: np.array(h, dtype=float) for name, _p, h in BONES}


def seg(name: str, child: str) -> float:
    """Длина сегмента: от головы кости до головы её ребёнка."""
    return float(np.linalg.norm(HEAD[child] - HEAD[name]))


L = {
    "spine": seg("Hips", "Spine"),
    "spine_chest": seg("Spine", "Chest"),
    "chest_neck": seg("Chest", "Neck"),
    "neck_head": seg("Neck", "Head"),
    "shoulder": 0.128,
    "upper_arm": seg("LeftUpperArm", "LeftLowerArm"),
    "lower_arm": seg("LeftLowerArm", "LeftHand"),
    "upper_leg": seg("LeftUpperLeg", "LeftLowerLeg"),
    "lower_leg": seg("LeftLowerLeg", "LeftFoot"),
}


# ---------------------------------------------------------------------------
# Чтение исходного glTF
# ---------------------------------------------------------------------------
COMPONENT = {5126: ("f4", 4), 5125: ("u4", 4), 5123: ("u2", 2), 5121: ("u1", 1)}
NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def _accessor(gltf: dict, blob: bytes, index: int) -> np.ndarray:
    acc = gltf["accessors"][index]
    view = gltf["bufferViews"][acc["bufferView"]]
    dtype, _ = COMPONENT[acc["componentType"]]
    n = NCOMP[acc["type"]]
    offset = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    data = np.frombuffer(blob, dtype=np.dtype("<" + dtype), count=acc["count"] * n, offset=offset)
    data = data.astype(np.float64 if dtype == "f4" else np.int64)
    return data.reshape(acc["count"], n) if n > 1 else data


def load_mesh():
    """Вершины всех групп в одном массиве: веса идут по вершинам."""
    gltf = json.loads((SRC_DIR / f"{SRC_NAME}.gltf").read_text(encoding="utf-8"))
    blob = (SRC_DIR / f"{SRC_NAME}.bin").read_bytes()
    positions, normals, uvs, indices, materials = [], [], [], [], []
    base = 0
    for prim in gltf["meshes"][0]["primitives"]:
        attrs = prim["attributes"]
        tri = _accessor(gltf, blob, prim["indices"]).astype(np.int64).reshape(-1, 3)
        positions.append(_accessor(gltf, blob, attrs["POSITION"]))
        normals.append(_accessor(gltf, blob, attrs["NORMAL"]))
        uvs.append(_accessor(gltf, blob, attrs["TEXCOORD_0"]))
        indices.append(tri + base)  # индексы глобальные — и для GLB, и для превью
        materials.append(prim["material"])
        base += len(positions[-1])
    return (np.vstack(positions), np.vstack(normals), np.vstack(uvs), indices, materials)


# ---------------------------------------------------------------------------
# Веса кожи
# ---------------------------------------------------------------------------


def smoothstep(e0: float, e1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def skin_weights(points: np.ndarray, return_arm: bool = False):
    """Веса (N, 20). Жёстко — голова/кисти/стопы, плавно — сгибы.

    return_arm=True дополнительно отдаёт маску рук — по ней поза решает,
    где заканчивается собственно рука и начинается деформация кисти.
    """
    x, y = points[:, 0], points[:, 1]
    ax = np.abs(x)
    side = np.where(x >= 0.0, 1.0, -1.0)  # +1 — левая сторона модели
    w = np.zeros((len(points), len(BONES)))
    idx = BONE_INDEX.__getitem__

    arm = smoothstep(0.150, 0.215, ax)                 # всё далеко от оси — рука
    shoulder = arm * (1.0 - smoothstep(0.170, 0.235, ax))  # ключица/плечо
    forearm = smoothstep(0.385, 0.505, ax)             # локоть
    hand = smoothstep(0.600, 0.665, ax)                # запястье
    upper_arm = arm * (1.0 - forearm)
    lower_arm = arm * forearm * (1.0 - hand)
    hand_w = arm * hand

    torso = 1.0 - arm
    # Ниже таза всё — ноги. Около таза (y 0.80…1.00) юбка и бёдра делятся
    # между Hips и ногой; принадлежность ноге определяет расстояние до оси
    # бедра (|x|≈0.09, z≈0.03), чтобы ткань паха не тянулась к коленям.
    below = 1.0 - smoothstep(0.800, 0.960, y)          # 1 — чистая нога
    radial = np.sqrt((ax - 0.090) ** 2 + (points[:, 2] - 0.030) ** 2)
    # Узкий цилиндр вдоль бедра ловит саму ногу и ткань вплотную к ней.
    # Широкий (0.13) захватывал и боковые полотна юбки: при посадке они
    # крутились вместе с бедром и выворачивались жёсткими «лоскутами».
    near_leg = 1.0 - smoothstep(0.030, 0.070, radial)
    # «Фартук» между ног (центр, зона паха) при посадке должен ехать с
    # бёдрами, иначе остаётся плоской простынкой между коленями.
    apron_band = smoothstep(0.860, 0.910, y) * (1.0 - smoothstep(0.940, 1.000, y))
    apron = smoothstep(0.150, 0.050, ax) * apron_band
    near_leg = np.maximum(near_leg, apron * 0.85)
    leg_share = below + (1.0 - below) * near_leg
    thigh = torso * smoothstep(1.000, 0.880, y) * leg_share
    # Юбка над бёдрами: 45 % таза и по 22.5 % каждому бедру, иначе при
    # посадке ткань остаётся плоским «фартуком» между коленями.
    hip_zone = torso * smoothstep(1.000, 0.880, y) * (1.0 - leg_share)
    hip_w = hip_zone * 0.55
    skirt_l = hip_zone * 0.225 * smoothstep(0.120, 0.030, x)   # ближе к левому
    skirt_r = hip_zone * 0.225 * smoothstep(-0.120, -0.030, x)
    knee = smoothstep(0.520, 0.410, y)                 # 1 ниже колена
    shin = thigh * knee
    foot = torso * smoothstep(0.160, 0.085, y)         # ступни целиком
    shin = shin * (1.0 - smoothstep(0.150, 0.095, y))
    thigh = thigh * (1.0 - knee) * (1.0 - smoothstep(0.150, 0.095, y))
    body = torso * smoothstep(0.930, 1.045, y)
    neck = torso * smoothstep(1.330, 1.452, y)
    head = torso * smoothstep(1.448, 1.536, y)
    chest = body * (1.0 - smoothstep(1.150, 1.300, y))
    spine_w = body * (1.0 - chest) * (1.0 - smoothstep(1.330, 1.445, y))
    w[:, idx("Hips")] += hip_w
    w[:, idx("Spine")] += spine_w
    w[:, idx("Chest")] += chest * (1.0 - neck)
    w[:, idx("Neck")] += neck * (1.0 - head)
    for prefix, s in (("Left", 1.0), ("Right", -1.0)):
        m = side == s
        w[m, idx(prefix + "Shoulder")] += shoulder[m]
        w[m, idx(prefix + "UpperArm")] += upper_arm[m]
        w[m, idx(prefix + "LowerArm")] += lower_arm[m]
        w[m, idx(prefix + "Hand")] += hand_w[m]
        w[m, idx(prefix + "UpperLeg")] += thigh[m]
        w[m, idx(prefix + "UpperLeg")] += (skirt_l if s > 0 else skirt_r)[m]
        w[m, idx(prefix + "LowerLeg")] += shin[m]
        w[m, idx(prefix + "Foot")] += foot[m]

    w[:, idx("Head")] += head

    total = w.sum(axis=1, keepdims=True)
    total[total <= 1e-9] = 1.0
    w /= total
    w[w.max(axis=1) < 1e-6, idx("Hips")] = 1.0
    if return_arm:
        return w, arm
    return w


def prune_weights(w: np.ndarray, max_influences: int = 4):
    order = np.argsort(-w, axis=1)
    joints = np.zeros((len(w), max_influences), dtype=np.uint16)
    weights = np.zeros((len(w), max_influences))
    for i in range(len(w)):
        picks = order[i, :max_influences]
        vals = w[i, picks]
        keep = vals > 1e-4
        n = int(keep.sum())
        joints[i, :n] = picks[keep]
        weights[i, :n] = vals[keep]
    weights /= weights.sum(axis=1, keepdims=True)
    return joints, weights


# ---------------------------------------------------------------------------
# Матрицы и IK
# ---------------------------------------------------------------------------


def norm(v) -> np.ndarray:
    a = np.asarray(v, dtype=float)
    n = float(np.linalg.norm(a))
    return a / n if n > 1e-12 else a


def basis(direction, hint=(0.0, 0.0, 1.0)) -> np.ndarray:
    """Правый базис: столбец 1 (+Y) вдоль direction, столбец 2 (+Z) — к hint."""
    y = norm(direction)
    ref = np.asarray(hint, dtype=float)
    if abs(float(np.dot(y, norm(ref)))) > 0.95:
        ref = np.array([1.0, 0.0, 0.0])
    x = norm(np.cross(y, ref))
    z = np.cross(x, y)
    return np.stack([x, y, z], axis=1)


def two_bone_ik(root, target, l1, l2, pole):
    """Аналитическая IK: (средний сустав, конечная точка)."""
    d = np.asarray(target, dtype=float) - root
    dist = float(np.linalg.norm(d))
    dist = min(max(dist, abs(l1 - l2) + 1e-4), l1 + l2 - 1e-4)
    n = d / max(float(np.linalg.norm(d)), 1e-9)
    a = (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
    h = math.sqrt(max(l1 * l1 - a * a, 0.0))
    u = np.asarray(pole, dtype=float) - n * float(np.dot(pole, n))
    if np.linalg.norm(u) < 1e-6:
        u = np.cross(n, [1.0, 0.0, 0.0])
        if np.linalg.norm(u) < 1e-6:
            u = np.cross(n, [0.0, 0.0, 1.0])
    u = norm(u)
    return root + n * a + u * h, root + n * dist


# ---------------------------------------------------------------------------
# Посадка.
#
# Локальные координаты кресла CoDriverBucketSeat из scenes/rally_car.tscn:
#   подушка — верх y=+0.045, z ∈ [-0.26, +0.26];
#   спинка  — центр (0, 0.440, -0.260), 15° назад, передняя плоскость при
#             высоте таза примерно z=-0.13;
#   подставка для ног — y≈-0.07, z≈0.76, пол — y≈-0.14;
#   педали/щит — z≈0.7…1.1.
# Модель в A-позе смотрит в +Z (лицо, носки), её левая сторона — +X.
# ---------------------------------------------------------------------------
HIP_CENTER = (0.0, 0.165, -0.025)      # таз: низ бёдер чуть выше подушки (+0.045)
PELVIS_UP = (0.0, 1.0, -0.26)          # таз откинут назад (~15°, как спинка)
SPINE_DIR = (0.0, 1.0, -0.07)          # поясница ближе к спинке
CHEST_DIR = (0.0, 1.0, 0.02)           # грудь почти вертикально
NECK_DIR = (0.0, 1.0, 0.10)
HEAD_DIR = (0.0, 1.0, 0.02)

ANKLE = (0.104, -0.030, 0.605)         # стопы на наклонной подставке ног
KNEE_POLE = (0.34, 1.0, 0.50)          # колени вперёд и врозь, как в ковше
WRIST = (0.150, 0.235, 0.300)          # ладони на бёдрах
ELBOW_POLE = (0.95, -0.25, -0.05)      # локти прижаты к рёбрам, кисти внутрь
FOOT_DIR = (0.0, -0.30, 1.0)          # носок вперёд-вниз, вдоль подставки
HAND_DIR = (-0.20, -0.45, 1.0)         # ладонь вперёд-вниз, на бедро


def build_pose():
    """Возвращает (heads, rots): головы и ориентации 20 костей в посадке."""
    heads: dict[str, np.ndarray] = {}
    rots: dict[str, np.ndarray] = {}

    hip = np.array(HIP_CENTER, dtype=float)
    heads["Hips"] = hip
    r_pelvis = basis(PELVIS_UP)
    rots["Hips"] = r_pelvis

    # Позвоночник: головы по направлениям, длины — из A-позы.
    spine = hip + r_pelvis @ np.array([0.0, L["spine"], 0.0])
    chest = spine + basis(SPINE_DIR) @ np.array([0.0, L["spine_chest"], 0.0])
    neck = chest + basis(CHEST_DIR) @ np.array([0.0, L["chest_neck"], 0.0])
    head = neck + basis(NECK_DIR) @ np.array([0.0, L["neck_head"], 0.0])
    heads.update(Spine=spine, Chest=chest, Neck=neck, Head=head)
    rots.update(Spine=basis(SPINE_DIR), Chest=basis(CHEST_DIR), Neck=basis(NECK_DIR))

    r_chest = rots["Chest"]
    for side, s in (("Left", 1.0), ("Right", -1.0)):
        shoulder = chest + r_chest @ np.array([s * 0.072, 0.240, -0.010])
        upper = shoulder + r_chest @ np.array([s * L["shoulder"], 0.007, 0.002])
        wrist_t = np.array(WRIST, dtype=float) * np.array([s, 1.0, 1.0])
        pole = norm(np.array(ELBOW_POLE, dtype=float) * np.array([s, 1.0, 1.0]))
        elbow, wrist = two_bone_ik(upper, wrist_t, L["upper_arm"], L["lower_arm"], pole)
        heads.update(**{side + "Shoulder": shoulder, side + "UpperArm": upper,
                        side + "LowerArm": elbow, side + "Hand": wrist})

        hip_joint = hip + r_pelvis @ np.array([s * 0.090, 0.002, 0.0])
        ankle_t = np.array(ANKLE, dtype=float) * np.array([s, 1.0, 1.0])
        pole = norm(np.array(KNEE_POLE, dtype=float) * np.array([s, 1.0, 1.0]))
        knee, ankle = two_bone_ik(hip_joint, ankle_t, L["upper_leg"], L["lower_leg"], pole)
        heads.update(**{side + "UpperLeg": hip_joint, side + "LowerLeg": knee,
                        side + "Foot": ankle})

    # Ориентации: +Y кости — на голову ребёнка (скелет «одной нитью»).
    child_of = {
        "Hips": "Spine", "Spine": "Chest", "Chest": "Neck", "Neck": "Head",
        "LeftShoulder": "LeftUpperArm", "LeftUpperArm": "LeftLowerArm",
        "LeftLowerArm": "LeftHand", "LeftHand": None,
        "RightShoulder": "RightUpperArm", "RightUpperArm": "RightLowerArm",
        "RightLowerArm": "RightHand", "RightHand": None,
        "LeftUpperLeg": "LeftLowerLeg", "LeftLowerLeg": "LeftFoot",
        "RightUpperLeg": "RightLowerLeg", "RightLowerLeg": "RightFoot",
        "LeftFoot": None, "RightFoot": None, "Head": None, "Root": "Hips",
    }
    for name in BONE_NAMES:
        if name == "Root":
            # Корень — в начале координат кресла, таз едет к нему трансформом.
            heads["Root"] = np.zeros(3)
            rots["Root"] = np.eye(3)
            continue
        child = child_of[name]
        if child is not None and name not in rots:
            rots[name] = basis(heads[child] - heads[name])
    # Терминальные кости смотрят вдоль своих сегментов (пальцы/носок/макушка).
    rots["LeftHand"] = basis(HAND_DIR)
    rots["RightHand"] = basis(HAND_DIR * np.array([-1.0, 1.0, 1.0]))
    rots["LeftFoot"] = basis(FOOT_DIR)
    rots["RightFoot"] = basis(FOOT_DIR)
    rots["Head"] = basis(HEAD_DIR)
    return heads, rots


def rest_matrices() -> dict[str, np.ndarray]:
    """Rest-скелет = A-поза: кость смотрит на голову ребёнка, без позы."""
    heads = {name: HEAD[name].copy() for name in BONE_NAMES}
    child_of = {
        "Root": "Hips", "Hips": "Spine", "Spine": "Chest", "Chest": "Neck",
        "Neck": "Head", "Head": None,
        "LeftShoulder": "LeftUpperArm", "LeftUpperArm": "LeftLowerArm",
        "LeftLowerArm": "LeftHand", "LeftHand": None,
        "RightShoulder": "RightUpperArm", "RightUpperArm": "RightLowerArm",
        "RightLowerArm": "RightHand", "RightHand": None,
        "LeftUpperLeg": "LeftLowerLeg", "LeftLowerLeg": "LeftFoot", "LeftFoot": None,
        "RightUpperLeg": "RightLowerLeg", "RightLowerLeg": "RightFoot", "RightFoot": None,
    }
    out = {}
    for name in BONE_NAMES:
        child = child_of[name]
        if child is not None:
            d = heads[child] - heads[name]
            if float(np.linalg.norm(d)) < 1e-6:
                d = np.array([0.0, 1.0, 0.0])
        elif name == "Head":
            d = np.array([0.0, 1.0, 0.0])
        elif name in ("LeftHand", "RightHand"):
            d = np.array([1.0 if name == "LeftHand" else -1.0, 0.0, 0.0])
        elif name in ("LeftFoot", "RightFoot"):
            d = np.array([0.0, -0.6, 1.0])
        else:
            d = np.array([0.0, 1.0, 0.0])
        out[name] = bone_matrix(heads[name], basis(d))
    return out


def bone_matrix(head, rot) -> np.ndarray:
    m = np.eye(4)
    m[:3, :3] = rot
    m[:3, 3] = head
    return m


def posed_matrices() -> dict[str, np.ndarray]:
    heads, rots = build_pose()
    return {name: bone_matrix(heads[name], rots[name]) for name in BONE_NAMES}


# ---------------------------------------------------------------------------
# Skinning и экспорт
# ---------------------------------------------------------------------------


def bake(positions, normals, joints, weights, mats, bind=None):
    """LBS: S_j = M_pose_j * inv(M_bind_j).

    bind — матрицы привязки (по умолчанию rest/A-поза). Каждая кость в
    bind-позе — жёсткий перенос её головы, поэтому
    S_j(v) = R_pose * R_bind^T (v - head_bind) + head_pose.
    """
    out = np.zeros_like(positions)
    out_nrm = np.zeros_like(normals)
    bind = mats if bind is None else bind
    for j, name in enumerate(BONE_NAMES):
        rot_p = mats[name][:3, :3]
        pos_p = mats[name][:3, 3]
        rot_b = bind[name][:3, :3]
        pos_b = bind[name][:3, 3]
        # Жёсткое преобразование из bind в pose для этой кости.
        m = rot_p @ rot_b.T
        b = pos_p - m @ pos_b
        for k in range(weights.shape[1]):
            sel = joints[:, k] == j
            if not sel.any():
                continue
            wt = weights[sel, k][:, None]
            out[sel] += wt * (positions[sel] @ m.T + b)
            out_nrm[sel] += wt * (normals[sel] @ m.T)
    out_nrm /= np.maximum(np.linalg.norm(out_nrm, axis=1, keepdims=True), 1e-9)
    return out, out_nrm


def matrix_to_trs(m):
    t = m[:3, 3]
    r = m[:3, :3]
    s = np.array([np.linalg.norm(r[:, 0]), np.linalg.norm(r[:, 1]), np.linalg.norm(r[:, 2])])
    if np.linalg.det(r) < 0:
        s[0] = -s[0]
    q = rotation_to_quat(r / s)
    return t, q, s


def rotation_to_quat(r: np.ndarray) -> np.ndarray:
    trace = r[0, 0] + r[1, 1] + r[2, 2]
    if trace > 0:
        s = math.sqrt(trace + 1.0) * 2
        q = [(r[2, 1] - r[1, 2]) / s, (r[0, 2] - r[2, 0]) / s, (r[1, 0] - r[0, 1]) / s, 0.25 * s]
    elif r[0, 0] > r[1, 1] and r[0, 0] > r[2, 2]:
        s = math.sqrt(1.0 + r[0, 0] - r[1, 1] - r[2, 2]) * 2
        q = [0.25 * s, (r[0, 1] + r[1, 0]) / s, (r[0, 2] + r[2, 0]) / s, (r[2, 1] - r[1, 2]) / s]
    elif r[1, 1] > r[2, 2]:
        s = math.sqrt(1.0 + r[1, 1] - r[0, 0] - r[2, 2]) * 2
        q = [(r[0, 1] + r[1, 0]) / s, 0.25 * s, (r[1, 2] + r[2, 1]) / s, (r[0, 2] - r[2, 0]) / s]
    else:
        s = math.sqrt(1.0 + r[2, 2] - r[0, 0] - r[1, 1]) * 2
        q = [(r[0, 2] + r[2, 0]) / s, (r[1, 2] + r[2, 1]) / s, 0.25 * s, (r[1, 0] - r[0, 1]) / s]
    q = np.array(q, dtype=float)
    return q / np.linalg.norm(q)


class Writer:
    def __init__(self):
        self.bin = bytearray()
        self.views: list[dict] = []
        self.accessors: list[dict] = []

    def _view(self, data: bytes, target=None) -> int:
        while len(self.bin) % 4:
            self.bin.append(0)
        start = len(self.bin)
        self.bin.extend(data)
        view = {"buffer": 0, "byteOffset": start, "byteLength": len(data)}
        if target is not None:
            view["target"] = target
        self.views.append(view)
        return len(self.views) - 1

    def accessor(self, data, kind, ctype, target=None, minmax=False) -> int:
        dtype = {5126: "<f4", 5125: "<u4", 5123: "<u2", 5121: "<u1"}[ctype]
        arr = np.ascontiguousarray(np.asarray(data).astype(dtype))
        acc = {
            "bufferView": self._view(arr.tobytes(), target),
            "componentType": ctype,
            "count": int(arr.shape[0]),
            "type": kind,
        }
        if minmax:
            # Для SCALAR (одномерный массив) min/max — по всему массиву;
            # для VECn — по компонентам. min/max обязательны только для
            # input-аксессоров анимации, но пишем везде, где просят.
            lo = arr.min(axis=0) if arr.ndim > 1 else arr.min()
            hi = arr.max(axis=0) if arr.ndim > 1 else arr.max()
            acc["min"] = [float(v) for v in np.atleast_1d(lo)]
            acc["max"] = [float(v) for v in np.atleast_1d(hi)]
        self.accessors.append(acc)
        return len(self.accessors) - 1


IDLE_SECONDS = 3.0
IDLE_FPS = 30


def build_idle_animation(writer: "Writer", mats, rest_mats, node_index) -> dict:
    """Idle «в кресле»: дыхание и микро-покачивание, 3 с, зациклено.

    Кадры считаются от позы посадки: маленький наклон корпуса, подъём груди
    и кивок головы. В Godot клип проиграется в AnimationPlayer импортированной
    glTF-сцены, а RallyRinsletPassenger добавляет поверх живую реакцию на
    руль/тормоз.
    """
    frames = int(IDLE_SECONDS * IDLE_FPS) + 1
    times = np.linspace(0.0, IDLE_SECONDS, frames)
    breathe = np.sin(times / IDLE_SECONDS * TAU)
    sway = np.sin(times / IDLE_SECONDS * TAU)

    pose_local = {}
    for name, parent, _h in BONES:
        local_rest = np.eye(4) if parent is None else np.linalg.inv(rest_mats[parent]) @ rest_mats[name]
        local_pose = np.eye(4) if parent is None else np.linalg.inv(mats[parent]) @ mats[name]
        pose_local[name] = (local_rest, local_pose)

    idle_amp = {"Spine": 0.012, "Chest": 0.02, "Neck": 0.014, "Head": 0.03}
    channels = []
    samplers = []
    for name, amp in idle_amp.items():
        _r_rest, r_pose = pose_local[name]
        _t_pose, q_pose, _ = matrix_to_trs(r_pose)
        rots = []
        for i in range(frames):
            # Кадр 0 — ровно поза посадки: breathe(0) = 0, sway(0) = 0.
            extra = QuaternionLike.from_axis_angle((1.0, 0.0, 0.0), amp * breathe[i])
            extra = extra * QuaternionLike.from_axis_angle((0.0, 0.0, 1.0), amp * 0.7 * sway[i])
            rots.append(extra.apply(q_pose))
        rot_data = np.array(rots, dtype=np.float64)
        rot_data /= np.linalg.norm(rot_data, axis=1, keepdims=True)
        samplers.append({
            # interpolation явно: спецификация подразумевает LINEAR, но
            # строгие импортёры (Godot в их числе) предпочитают явный ключ.
            # min/max для input обязателен спецификацией glTF 2.0.
            "input": writer.accessor(times, "SCALAR", 5126, minmax=True),
            "output": writer.accessor(rot_data, "VEC4", 5126, minmax=True),
            "interpolation": "LINEAR",
        })
        channels.append({"sampler": len(samplers) - 1,
                         "target": {"node": node_index[name], "path": "rotation"}})

    return {"animations": [{
        "name": "SeatedIdle",
        "samplers": samplers,
        "channels": channels,
    }]}


class QuaternionLike:
    """Мини-кватернион: (x, y, z, w) в порядке glTF."""

    def __init__(self, xyzw):
        self.q = np.asarray(xyzw, dtype=np.float64)

    @staticmethod
    def from_axis_angle(axis, angle: float) -> "QuaternionLike":
        a = norm(axis)
        half = angle * 0.5
        return QuaternionLike([a[0] * math.sin(half), a[1] * math.sin(half),
                               a[2] * math.sin(half), math.cos(half)])

    def __mul__(self, other: "QuaternionLike") -> "QuaternionLike":
        x1, y1, z1, w1 = self.q
        x2, y2, z2, w2 = other.q
        return QuaternionLike([
            w1 * x2 + x1 * w2 + y1 * z2 - z1 * y2,
            w1 * y2 - x1 * z2 + y1 * w2 + z1 * x2,
            w1 * z2 + x1 * y2 - y1 * x2 + z1 * w2,
            w1 * w2 - x1 * x2 - y1 * y2 - z1 * z2,
        ])

    def apply(self, q) -> np.ndarray:
        return (self * QuaternionLike(q)).q


def export_glb(path: Path) -> Path:
    positions, normals, uvs, indices, material_ids = load_mesh()
    joints, weights = prune_weights(skin_weights(positions))
    mats = posed_matrices()
    rest_mats = rest_matrices()
    # Скиннинг по спецификации glTF: вершины и inverse bind берутся из
    # bind-позы (A-поза), а локальные TRS узлов костей — уже поза посадки.
    # Так модель в сцене сразу сидит в кресле, а AnimationPlayer (Idle) может
    # накладывать дыхание поверх: bone_pose = node TRS × клип.
    # Вершины запекаются из A-позы в позу посадки (bind = rest), а inverse
    # bind ниже берётся от позы посадки. Тогда «по умолчанию» (без единого
    # кадра анимации) персонаж уже сидит, а Idle только дышит поверх.
    out, out_nrm = bake(positions, normals, joints, weights, mats, rest_mats)

    writer = Writer()
    primitives = []
    base = 0
    for tri, material in zip(indices, material_ids):
        count = int(tri.max()) + 1 - base
        sl = slice(base, base + count)
        primitives.append({
            "attributes": {
                "POSITION": writer.accessor(out[sl], "VEC3", 5126, 34962, minmax=True),
                "NORMAL": writer.accessor(out_nrm[sl], "VEC3", 5126, 34962),
                "TEXCOORD_0": writer.accessor(uvs[sl], "VEC2", 5126, 34962),
                "JOINTS_0": writer.accessor(joints[sl], "VEC4", 5123, 34962),
                "WEIGHTS_0": writer.accessor(weights[sl], "VEC4", 5126, 34962),
            },
            "indices": writer.accessor((tri - base).reshape(-1), "SCALAR", 5125, 34963),
            "material": material,
            "mode": 4,
        })
        base += count

    # inverse bind = обратная матрица позы посадки; glTF читает MAT4 по столбцам.
    ibm = np.zeros((len(BONES), 4, 4))
    for i, name in enumerate(BONE_NAMES):
        ibm[i] = np.linalg.inv(mats[name]).T
    # A MAT4 accessor counts matrices, not scalar components. Keeping the
    # (joint_count, 4, 4) shape is important: flattening here writes the right
    # bytes but declares 16× too many matrices, which makes glTF importers reject
    # the skin's inverse-bind accessor.
    a_ibm = writer.accessor(ibm, "MAT4", 5126)

    nodes = []
    node_index = {name: i for i, name in enumerate(BONE_NAMES)}
    for name, parent, _h in BONES:
        # Узлы — поза посадки: bind-поза совпадает с тем, что видно в сцене,
        # поэтому персонаж сидит в кресле без единого кадра анимации.
        local = np.eye(4) if parent is None else np.linalg.inv(mats[parent]) @ mats[name]
        t, q, s = matrix_to_trs(local)
        node = {"name": name,
                "translation": [float(v) for v in t],
                "rotation": [float(v) for v in q],
                "scale": [float(v) for v in s]}
        kids = [node_index[n] for n, p, _ in BONES if p == name]
        if kids:
            node["children"] = kids
        nodes.append(node)

    mesh_node = len(nodes)
    nodes.append({"name": "RinsletWalkerBody", "mesh": 0, "skin": 0})
    root_node = len(nodes)
    nodes.append({"name": "RinsletWalkerRig",
                  "children": [node_index["Root"], mesh_node]})

    images, textures = [], []
    for i, name in enumerate(["rins_02", "rins_001", "rins_01"]):
        data = (SRC_DIR / "textures" / f"{name}.png").read_bytes()
        view = writer._view(data)
        images.append({"bufferView": view, "mimeType": "image/png", "name": name})
        textures.append({"sampler": 0, "source": i, "name": name})

    gltf = build_idle_animation(writer, mats, rest_mats, node_index)
    gltf.update({
        "asset": {"version": "2.0", "generator": "rally tools/rig/rinslet_rig.py"},
        "scene": 0,
        "scenes": [{"name": "RinsletWalkerSeated", "nodes": [root_node]}],
        "nodes": nodes,
        "meshes": [{"name": "RinsletWalkerBody", "primitives": primitives}],
        "materials": materials_json(),
        "textures": textures,
        "images": images,
        # PS1-фильтрация: без сглаживания, пиксели остаются пикселями.
        "samplers": [{"magFilter": 9728, "minFilter": 9984, "wrapS": 10497, "wrapT": 10497}],
        "skins": [{
            # Имя скина: Godot при use_named_skins=true называет Skeleton3D
            # именно так, поэтому оно не должно совпадать с корневым узлом.
            "name": "RinsletWalkerSkeleton",
            "joints": [node_index[n] for n in BONE_NAMES],
            "inverseBindMatrices": a_ibm,
            # skeleton — корень иерархии (Root), иначе Godot может прийти
            # к выводу, что Root не часть скелета, и потерять кость.
            "skeleton": node_index["Root"],
        }],
        "buffers": [{"byteLength": 0}],
        "bufferViews": writer.views,
        "accessors": writer.accessors,
    })

    data = bytes(writer.bin)
    while len(data) % 4:
        data += b"\0"
    gltf["buffers"][0]["byteLength"] = len(data)
    js = json.dumps(gltf, separators=(",", ":")).encode()
    while len(js) % 4:
        js += b" "
    with path.open("wb") as fh:
        fh.write(struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(data)))
        fh.write(struct.pack("<II", len(js), 0x4E4F534A))
        fh.write(js)
        fh.write(struct.pack("<II", len(data), 0x004E4942))
        fh.write(data)
    return path


def materials_json() -> list[dict]:
    mats = []
    for i in range(4):
        pbr = {
            "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
            "metallicFactor": 0.0,
            "roughnessFactor": 1.0,
        }
        if i < 3:
            pbr["baseColorTexture"] = {"index": i}
        mats.append({"name": f"rinslet_body_{i}", "pbrMetallicRoughness": pbr,
                     "doubleSided": True})
    return mats


def export_seated_data() -> tuple[Path, Path]:
    """Статичная копия посаженной модели для фолбэка в игре.

    Пишет `rinslet_seated_mesh.json` (размеры, поверхности, текстуры) и
    `rinslet_seated_mesh.bin` (позиции/нормали/uv float32 + индексы uint32).
    Данные совпадают с POSITION/NORMAL/TEXCOORD_0/индексами glb: вершины уже
    запечены в позу посадки, поэтому статичный меш выглядит так же, как
    импортированная модель в покое. В игре `scripts/rinslet_passenger.gd`
    строит из них ArrayMesh, если импорт glb недоступен.
    """
    positions, normals, uvs, indices, material_ids = load_mesh()
    joints, weights = prune_weights(skin_weights(positions))
    out, out_nrm = bake(positions, normals, joints, weights,
                        posed_matrices(), rest_matrices())
    n = int(out.shape[0])

    blob = bytearray()
    blob += np.ascontiguousarray(out, dtype="<f4").tobytes()
    blob += np.ascontiguousarray(out_nrm, dtype="<f4").tobytes()
    blob += np.ascontiguousarray(uvs, dtype="<f4").tobytes()
    surfaces = []
    for tri, material in zip(indices, material_ids):
        tri32 = np.ascontiguousarray(np.asarray(tri).reshape(-1).astype("<u4"))
        start = len(blob)
        blob += tri32.tobytes()
        tex = TEXTURES[int(material)] if int(material) < len(TEXTURES) else ""
        surfaces.append({
            "index_count": int(tri32.size),
            "byte_offset": start,
            "texture": tex.split("/")[-1],
        })
    meta = {
        "comment": "Сгенерировано tools/rig/rinslet_rig.py. Не править вручную.",
        "vertex_count": n,
        "bin": "rinslet_seated_mesh.bin",
        "positions": {"offset": 0, "size": n * 12},
        "normals": {"offset": n * 12, "size": n * 12},
        "uvs": {"offset": n * 24, "size": n * 8},
        "surfaces": surfaces,
    }
    json_path = SRC_DIR / "rinslet_seated_mesh.json"
    bin_path = SRC_DIR / "rinslet_seated_mesh.bin"
    json_path.write_text(json.dumps(meta, ensure_ascii=False, indent=1) + "\n",
                         encoding="utf-8")
    bin_path.write_bytes(bytes(blob))
    return json_path, bin_path


# ---------------------------------------------------------------------------
# Превью без Godot: мини-растеризатор, чтобы глазами проверить посадку.
# ---------------------------------------------------------------------------

# Кресло CoDriverBucketSeat и его окружение в тех же координатах, что и поза.
# Окружение кресла для превью. Координаты — локальные для CoDriverBucketSeat
# (совпадают с позой): +Y вверх, +Z вперёд. Выведены из RallyCockpit в
# scenes/rally_car.tscn: подушка/спинка/уши кресла — как в сцене, плюс
# подставка ног, торпедо, руль и тоннель КПП рядом.
SEAT_BOXES = [
    ((0.0, 0.0, 0.0), (0.48, 0.09, 0.52), (0.10, 0.10, 0.12)),        # подушка
    ((0.22, 0.08, 0.0), (0.07, 0.24, 0.52), (0.09, 0.09, 0.11)),      # валик L
    ((-0.22, 0.08, 0.0), (0.07, 0.24, 0.52), (0.09, 0.09, 0.11)),     # валик R
    ((0.0, 0.44, -0.245), (0.46, 0.86, 0.09), (0.11, 0.11, 0.13)),    # спинка (15°)
    ((0.21, 0.74, -0.205), (0.06, 0.22, 0.24), (0.11, 0.11, 0.13)),   # ухо L
    ((-0.21, 0.74, -0.205), (0.06, 0.22, 0.24), (0.11, 0.11, 0.13)),  # ухо R
    ((-0.036, -0.070, 0.760), (0.52, 0.03, 0.58), (0.06, 0.06, 0.07)),  # подставка ног
    ((0.384, -0.158, 0.110), (1.92, 0.03, 2.45), (0.05, 0.05, 0.06)),   # пол
    ((0.384, 0.700, 0.993), (1.68, 0.28, 0.46), (0.08, 0.08, 0.10)),    # торпедо
    ((0.543, 0.880, 0.657), (0.24, 0.13, 0.03), (0.04, 0.04, 0.05)),    # приборка штурмана
    ((0.768, 0.713, 0.537), (0.35, 0.35, 0.03), (0.04, 0.04, 0.05)),    # руль (у водителя)
    ((0.384, -0.040, 0.140), (0.28, 0.22, 2.35), (0.07, 0.07, 0.09)),   # тоннель КПП
    ((0.398, 1.269, -0.310), (1.35, 0.025, 1.55), (0.07, 0.07, 0.08)),  # крыша
]

TEXTURES = ["textures/rins_02.png", "textures/rins_001.png", "textures/rins_01.png"]


def _rasterize(canvas, zbuf, verts, faces, uvs, tex_for_face, eye, fwd, right, upv, f, W, H):
    """Z-buffer + билинейная выборка текстуры: видно реальную модель."""
    from PIL import Image

    tex_cache = {}

    def tex(i):
        if i not in tex_cache:
            tex_cache[i] = np.asarray(Image.open(SRC_DIR / TEXTURES[i]).convert("RGB"), dtype=float) / 255.0
        return tex_cache[i]

    order = np.argsort(-((verts[faces].mean(axis=1) - eye) @ fwd))
    for ti in order:
        tri = faces[ti]
        p = verts[tri]
        d = p - eye
        zs = d @ fwd
        if (zs <= 0.05).any():
            continue
        xs = W / 2 + f * (d @ right) / zs
        ys = H / 2 - f * (d @ upv) / zs
        x0 = max(int(np.floor(xs.min())), 0)
        x1 = min(int(np.ceil(xs.max())), W - 1)
        y0 = max(int(np.floor(ys.min())), 0)
        y1 = min(int(np.ceil(ys.max())), H - 1)
        if x1 <= x0 or y1 <= y0:
            continue
        area = (xs[1] - xs[0]) * (ys[2] - ys[0]) - (xs[2] - xs[0]) * (ys[1] - ys[0])
        if abs(area) < 1e-9:
            continue
        yy, xx = np.mgrid[y0:y1 + 1, x0:x1 + 1]
        px = (xx + 0.5).ravel()
        py = (yy + 0.5).ravel()
        w0 = ((xs[1] - px) * (ys[2] - py) - (xs[2] - px) * (ys[1] - py)) / area
        w1 = ((xs[2] - px) * (ys[0] - py) - (xs[0] - px) * (ys[2] - py)) / area
        w2 = 1.0 - w0 - w1
        shape = (y1 - y0 + 1, x1 - x0 + 1)
        w0 = w0.reshape(shape)
        w1 = w1.reshape(shape)
        w2 = w2.reshape(shape)
        inside = (w0 >= -0.002) & (w1 >= -0.002) & (w2 >= -0.002)
        if not inside.any():
            continue
        invz = w0 / zs[0] + w1 / zs[1] + w2 / zs[2]
        depth = 1.0 / np.maximum(invz, 1e-6)
        sub = zbuf[y0:y1 + 1, x0:x1 + 1]
        better = inside & (depth < sub)
        if not better.any():
            continue
        w0f, w1f, w2f = w0.ravel(), w1.ravel(), w2.ravel()
        depthf = depth.ravel()
        uv = (w0f[:, None] * (uvs[tri[0]] / zs[0]) +
              w1f[:, None] * (uvs[tri[1]] / zs[1]) +
              w2f[:, None] * (uvs[tri[2]] / zs[2])) * depthf[:, None]
        better_f = better.ravel()
        image = tex(tex_for_face[ti])
        th, tw = image.shape[:2]
        tx = np.clip((uv[:, 0] * tw).astype(int) % tw, 0, tw - 1)
        ty = np.clip(((1.0 - uv[:, 1]) * th).astype(int), 0, th - 1)
        # PS1-шность: nearest-фильтрация, без градиентов.
        normal = np.cross(p[1] - p[0], p[2] - p[0])
        nlen = np.linalg.norm(normal)
        if nlen > 1e-12:
            normal /= nlen
            shade = 0.70 + 0.30 * max(0.0, float(normal @ norm(eye - p[0])))
        else:
            shade = 1.0
        colors = (image[ty, tx] * shade * 255).astype(np.uint8).reshape(shape + (3,))
        region = canvas[y0:y1 + 1, x0:x1 + 1]
        region[better] = colors[better]
        sub[better] = depth[better]


def _camera(view, W, H):
    if view == "side":
        eye, target = np.array([3.4, 0.55, 0.15]), np.array([0.0, 0.42, 0.18])
    elif view == "side_l":
        eye, target = np.array([-3.4, 0.55, 0.15]), np.array([0.0, 0.42, 0.18])
    elif view == "front":
        eye, target = np.array([0.0, 0.75, 2.5]), np.array([0.0, 0.45, 0.0])
    elif view == "pose":  # общий план A-позы (масштаб модели)
        eye, target = np.array([2.6, 1.0, 0.6]), np.array([0.0, 0.90, 0.02])
    else:
        eye, target = np.array([-1.9, 1.30, 1.75]), np.array([0.0, 0.42, 0.10])
    up = np.array([0.0, 1.0, 0.0])
    fwd = norm(target - eye)
    right = norm(np.cross(fwd, up))
    upv = np.cross(right, fwd)
    return eye, target, fwd, right, upv


def _box(verts_out, faces_out, colors_out, center, size, color):
    c = np.array(center, dtype=float)
    h = np.array(size, dtype=float) / 2
    base = len(verts_out)
    corners = np.array([[c[0] + i * h[0], c[1] + j * h[1], c[2] + k * h[2]]
                        for i, j, k in [(-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1),
                                        (-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)]])
    verts_out.extend(corners)
    faces = [(0, 1, 2, 3), (4, 5, 6, 7), (0, 1, 5, 4), (2, 3, 7, 6),
             (1, 2, 6, 5), (0, 3, 7, 4)]
    for f in faces:
        faces_out.append([base + f[0], base + f[1], base + f[2]])
        faces_out.append([base + f[0], base + f[2], base + f[3]])
        colors_out.extend([color, color])


def render(view="3q", pose="seated", path=None):
    from PIL import Image, ImageDraw

    positions, _normals, uvs, indices, material_ids = load_mesh()
    if pose == "seated":
        joints, weights = prune_weights(skin_weights(positions))
        verts, _ = bake(positions, _normals, joints, weights, posed_matrices(), rest_matrices())
    else:
        verts = positions
    # Индексы в мешах локальные — после склейки массивов их надо сдвинуть.
    faces = np.vstack(indices)
    uv_all = uvs
    tex_for_face = np.repeat(material_ids, [len(t) for t in indices])

    W, H = 800, 760
    eye, target, fwd, right, upv = _camera(view, W, H)
    f = 900.0

    canvas = np.zeros((H, W, 3), dtype=np.uint8)
    canvas[:] = (34, 36, 42)
    img = Image.fromarray(canvas)

    # Мебель рисуем простыми боксами с грубым z-тестом через отдельный проход:
    # сначала дальний фон, потом боксы, потом персонаж (он всегда ближе в этих видах).
    if pose == "seated":
        bverts, bfaces, bcolors = [], [], []
        for center, size, color in SEAT_BOXES:
            _box(bverts, bfaces, bcolors, center, size, color)
        bverts = np.array(bverts)
        img = Image.fromarray(canvas)
        draw = ImageDraw.Draw(img)
        # Дальние боксы — первыми; пол/подставка не перекрывают персонажа.
        for fi, fce in enumerate(bfaces):
            p = bverts[fce]
            d = p - eye
            z = d @ fwd
            if (z <= 0.05).any():
                continue
            pts = [(W / 2 + f * (dt @ right) / dz, H / 2 - f * (dt @ upv) / dz)
                   for dt, dz in zip(d, z)]
            col = tuple(int(255 * min(1.0, v * 3.2)) for v in bcolors[fi])
            draw.polygon(pts, fill=col)
        canvas = np.array(img)

    zbuf = np.full((H, W), np.inf)
    _rasterize(canvas, zbuf, verts, faces, uv_all, tex_for_face, eye, fwd, right, upv, f, W, H)

    img = Image.fromarray(canvas)
    ImageDraw.Draw(img).text((12, 12), f"Rinslet Walker - {pose} - {view}", fill=(235, 235, 235))
    img.save(path)


def _ranges(indices):
    out, start = [], 0
    for t in indices:
        out.append((start, start + len(t)))
        start += len(t)
    return out


def main() -> None:
    args = set(sys.argv[1:])
    path = export_glb(OUT_GLB)
    print(f"{path.relative_to(ROOT)}: {path.stat().st_size / 1024:.1f} KiB, "
          f"{len(BONE_NAMES)} костей")
    json_path, bin_path = export_seated_data()
    print(f"{json_path.relative_to(ROOT)} + {bin_path.name}: "
          f"{(json_path.stat().st_size + bin_path.stat().st_size) / 1024:.1f} KiB, "
          f"статичный фолбэк")
    if "--preview" in args:
        for view, pose in (("side", "seated"), ("3q", "seated"), ("front", "seated"),
                           ("side", "apose"), ("front", "apose")):
            name = f"rinslet_rig_preview_{pose}_{view}.png"
            render(view, pose, SRC_DIR / name)
            print("превью:", (SRC_DIR / name).relative_to(ROOT))


if __name__ == "__main__":
    main()
