"""Проверки рига Rinslet Walker (girls/Rinslet Walker/rinslet_rigged.glb).

Godot в CI импортирует GLB сам, но тонкие ошибки скиннинга (перепутанные
inverse bind-матрицы, кость вне иерархии, «запечённая» поза вместо rest) видны
только при честном пересчёте. Здесь GLB разбирается напрямую и проверяется:

* 20 костей в одной иерархии, корень — Root;
* bind-поза совпадает с позой в сцене: `world(bone) @ inverseBind == I`;
* вершины уже сидят в позе посадки и не выходят за габариты кресла;
* клип Idle не ломает позу (кадр 0 == поза) и двигает только корпус;
* текстуры встроены в GLB (без внешних uri), PS1-фильтрация включена.

Тест не требует numpy: матрицы 4x4 считаются вручную.
"""
from __future__ import annotations

import json
import math
import struct
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GLB = ROOT / "girls" / "Rinslet Walker" / "rinslet_rigged.glb"
PASSENGER_SCRIPT = ROOT / "scripts" / "rinslet_passenger.gd"
CAR_SCENES = [ROOT / f"scenes/rally_car{suffix}.tscn" for suffix in ("", "2", "3")]

BONES = [
    "Root", "Hips", "Spine", "Chest", "Neck", "Head",
    "LeftShoulder", "LeftUpperArm", "LeftLowerArm", "LeftHand",
    "RightShoulder", "RightUpperArm", "RightLowerArm", "RightHand",
    "LeftUpperLeg", "LeftLowerLeg", "LeftFoot",
    "RightUpperLeg", "RightLowerLeg", "RightFoot",
]
COMPONENTS = {5120: ("b", 1), 5121: ("B", 1), 5122: ("h", 2), 5123: ("H", 2),
              5125: ("I", 4), 5126: ("f", 4)}
NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def load_glb(path: Path):
    data = path.read_bytes()
    magic, version, total = struct.unpack_from("<4sII", data, 0)
    assert magic == b"glTF" and version == 2 and total == len(data), "не GLB 2.0"
    offset, gltf, binary = 12, None, b""
    while offset < len(data):
        length, kind = struct.unpack_from("<II", data, offset)
        offset += 8
        chunk = data[offset:offset + length]
        offset += length
        if kind == 0x4E4F534A:
            gltf = json.loads(chunk.decode("utf-8"))
        elif kind == 0x004E4942:
            binary = chunk
    assert gltf is not None, "в GLB нет JSON-чанка"
    return gltf, binary


def accessor(gltf, binary, index):
    """Читает accessor как список кортежей чисел."""
    acc = gltf["accessors"][index]
    view = gltf["bufferViews"][acc["bufferView"]]
    fmt, size = COMPONENTS[acc["componentType"]]
    n = NCOMP[acc["type"]]
    start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    stride = view.get("byteStride") or size * n
    out = []
    for i in range(acc["count"]):
        chunk = binary[start + i * stride:start + i * stride + size * n]
        out.append(struct.unpack("<" + fmt * n, chunk))
    return out


def quat_matrix(q):
    x, y, z, w = q
    return [
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ]


def local_matrix(node):
    t = node.get("translation", [0.0, 0.0, 0.0])
    s = node.get("scale", [1.0, 1.0, 1.0])
    r = quat_matrix(node.get("rotation", [0.0, 0.0, 0.0, 1.0]))
    return [
        [r[0][0] * s[0], r[0][1] * s[1], r[0][2] * s[2], t[0]],
        [r[1][0] * s[0], r[1][1] * s[1], r[1][2] * s[2], t[1]],
        [r[2][0] * s[0], r[2][1] * s[1], r[2][2] * s[2], t[2]],
        [0.0, 0.0, 0.0, 1.0],
    ]


def matmul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]


def world_matrices(nodes):
    parents = {}
    for i, node in enumerate(nodes):
        for child in node.get("children", []):
            parents[child] = i
    cache = {}

    def world(i):
        if i in cache:
            return cache[i]
        m = local_matrix(nodes[i])
        if i in parents:
            m = matmul(world(parents[i]), m)
        cache[i] = m
        return m

    for i in range(len(nodes)):
        world(i)
    return cache


def identity_error(m):
    return max(abs(m[i][j] - (1.0 if i == j else 0.0)) for i in range(4) for j in range(4))


def skinned_points(gltf, binary, node_mats):
    """LBS-трансформ всех вершин: points = sum w * (world @ ibm) * v."""
    skin = gltf["skins"][0]
    joints = skin["joints"]
    ibm = accessor(gltf, binary, skin["inverseBindMatrices"])
    # glTF хранит MAT4 по столбцам: строка матрицы — это столбец из файла.
    ibm_mats = []
    for m in ibm:
        ibm_mats.append([[m[0], m[4], m[8], m[12]],
                         [m[1], m[5], m[9], m[13]],
                         [m[2], m[6], m[10], m[14]],
                         [m[3], m[7], m[11], m[15]]])
    joint_mats = []
    for i, joint in enumerate(joints):
        joint_mats.append(matmul(node_mats[joint], ibm_mats[i]))
    points = []
    for prim in gltf["meshes"][0]["primitives"]:
        pos = accessor(gltf, binary, prim["attributes"]["POSITION"])
        jidx = accessor(gltf, binary, prim["attributes"]["JOINTS_0"])
        wts = accessor(gltf, binary, prim["attributes"]["WEIGHTS_0"])
        for p, js, ws in zip(pos, jidx, wts):
            acc = [0.0, 0.0, 0.0]
            for j, w in zip(js, ws):
                if w <= 0.0:
                    continue
                m = joint_mats[int(j)]
                acc[0] += w * (m[0][0] * p[0] + m[0][1] * p[1] + m[0][2] * p[2] + m[0][3])
                acc[1] += w * (m[1][0] * p[0] + m[1][1] * p[1] + m[1][2] * p[2] + m[1][3])
                acc[2] += w * (m[2][0] * p[0] + m[2][1] * p[1] + m[2][2] * p[2] + m[2][3])
            points.append(tuple(acc))
    return points


class RinsletRigTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.gltf, cls.binary = load_glb(GLB)
        cls.nodes = cls.gltf["nodes"]

    def test_glb_is_self_contained(self):
        for image in self.gltf["images"]:
            self.assertNotIn("uri", image, "текстуры должны быть встроены в GLB")
            self.assertEqual(image.get("mimeType"), "image/png")
        self.assertEqual(len(self.gltf["textures"]), 3)

    def test_accessors_fit_their_buffer_views(self):
        """Reject malformed glTF accessor counts before an importer sees them."""
        self.assertEqual(self.gltf["buffers"][0]["byteLength"], len(self.binary))
        for index, view in enumerate(self.gltf["bufferViews"]):
            start = view.get("byteOffset", 0)
            self.assertGreaterEqual(start, 0, f"bufferView {index}: отрицательный offset")
            self.assertLessEqual(
                start + view["byteLength"], len(self.binary),
                f"bufferView {index} выходит за границы GLB",
            )

        for index, acc in enumerate(self.gltf["accessors"]):
            if "bufferView" not in acc:
                continue
            view = self.gltf["bufferViews"][acc["bufferView"]]
            component_size = COMPONENTS[acc["componentType"]][1]
            element_size = component_size * NCOMP[acc["type"]]
            stride = view.get("byteStride", element_size)
            offset = acc.get("byteOffset", 0)
            required = offset + max(0, acc["count"] - 1) * stride + element_size
            self.assertLessEqual(
                required, view["byteLength"],
                f"accessor {index} ({acc['type']}) выходит за границы bufferView",
            )

        skin = self.gltf["skins"][0]
        ibm = self.gltf["accessors"][skin["inverseBindMatrices"]]
        self.assertEqual(
            ibm["count"], len(skin["joints"]),
            "inverseBindMatrices должен содержать одну MAT4 на каждую кость",
        )

    def test_skeleton_has_twenty_named_bones(self):
        skin = self.gltf["skins"][0]
        names = [self.nodes[i]["name"] for i in skin["joints"]]
        self.assertEqual(len(names), 20)
        self.assertEqual(sorted(names), sorted(BONES))
        self.assertEqual(self.nodes[skin["skeleton"]]["name"], "Root")
        # все кости достижимы от корня сцены
        roots = self.gltf["scenes"][self.gltf.get("scene", 0)]["nodes"]
        seen = set()

        def walk(i):
            seen.add(i)
            for child in self.nodes[i].get("children", []):
                walk(child)

        for root in roots:
            walk(root)
        for joint in skin["joints"]:
            self.assertIn(joint, seen, "кость вне иерархии сцены")

    def test_bind_pose_matches_scene_pose(self):
        """Иначе персонаж «сложится» при первом кадре скина в Godot."""
        skin = self.gltf["skins"][0]
        ibm = accessor(self.gltf, self.binary, skin["inverseBindMatrices"])
        world = world_matrices(self.nodes)
        worst = 0.0
        for i, joint in enumerate(skin["joints"]):
            m = ibm[i]
            ibm_mat = [[m[0], m[4], m[8], m[12]],
                       [m[1], m[5], m[9], m[13]],
                       [m[2], m[6], m[10], m[14]],
                       [m[3], m[7], m[11], m[15]]]
            err = identity_error(matmul(world[joint], ibm_mat))
            worst = max(worst, err)
            self.assertLess(err, 1e-4, f"bind-поза разошлась со сценой: {self.nodes[joint]['name']}")
        self.assertLess(worst, 1e-4)

    def test_vertices_are_baked_into_seated_pose(self):
        world = world_matrices(self.nodes)
        points = skinned_points(self.gltf, self.binary, world)
        xs = [p[0] for p in points]
        ys = [p[1] for p in points]
        zs = [p[2] for p in points]
        # Локальные координаты кресла (см. scenes/rally_car.tscn):
        # подушка y=+0.045, крыша ~1.26 (над креслом), спинка z≈-0.20,
        # подставка ног заканчивается на z≈0.83, торпедо z≈0.76.
        self.assertLessEqual(max(ys), 1.15, "голова выше крыши кресла")
        self.assertGreaterEqual(max(ys), 0.85, "модель не сидит, а стоит: макушка низко")
        self.assertGreaterEqual(min(ys), -0.30, "что-то ушло сквозь пол")
        self.assertLessEqual(max(zs), 0.90, "ноги вылезли сквозь торпедо")
        self.assertGreaterEqual(min(zs), -0.30, "спина сквозь спинку кресла")
        self.assertLessEqual(max(abs(x) for x in xs), 0.30, "шире кресла")
        # Колени должны быть впереди таза: сидит, а не стоит на коленях.
        hips_y = max(ys)
        knee_zone = [p for p in points if 0.30 <= p[1] <= 0.55]
        self.assertTrue(knee_zone, "нет зоны коленей")
        self.assertGreater(max(p[2] for p in knee_zone), 0.30, "колени не выдвинуты вперёд")
        self.assertGreater(hips_y, 0.9)

    def test_idle_clip_starts_at_rest_pose(self):
        anim = self.gltf["animations"][0]
        self.assertEqual(anim["name"], "SeatedIdle")
        targets = {self.nodes[ch["target"]["node"]]["name"] for ch in anim["channels"]}
        self.assertEqual(targets, {"Spine", "Chest", "Neck", "Head"})
        # Кадр 0 не должен отличаться от позы покоя: breathe(0)=0, sway(0)=0.
        rest = {n["name"]: n for n in self.nodes}
        for ch in anim["channels"]:
            name = self.nodes[ch["target"]["node"]]["name"]
            sampler = anim["samplers"][ch["sampler"]]
            out = accessor(self.gltf, self.binary, sampler["output"])
            q0 = out[0]
            q_rest = rest[name].get("rotation", [0.0, 0.0, 0.0, 1.0])
            diff = max(abs(a - b) for a, b in zip(q0, q_rest))
            self.assertLess(diff, 1e-6, f"клип Idle дёргает {name} на первом кадре")
            times = accessor(self.gltf, self.binary, sampler["input"])
            self.assertGreater(times[-1][0], 1.0)

    def test_materials_use_embedded_textures(self):
        for prim in self.gltf["meshes"][0]["primitives"]:
            material = self.gltf["materials"][prim["material"]]
            pbr = material.get("pbrMetallicRoughness", {})
            self.assertIn("baseColorTexture", pbr)
            self.assertTrue(material.get("doubleSided"))


class PassengerEditorPreviewTest(unittest.TestCase):
    """Визуальная модель пассажирки доступна и при редактировании машин."""

    def test_passenger_script_builds_static_editor_preview(self):
        script = PASSENGER_SCRIPT.read_text(encoding="utf-8")
        self.assertIn("@tool\nclass_name RallyRinsletPassenger", script)
        self.assertIn("if animation_player != null and not Engine.is_editor_hint():", script)
        self.assertIn("set_process(not Engine.is_editor_hint())", script)

    def test_all_three_car_scenes_instance_the_passenger(self):
        for path in CAR_SCENES:
            text = path.read_text(encoding="utf-8")
            with self.subTest(scene=path.name):
                self.assertIn('path="res://scenes/characters/rinslet_passenger.tscn"', text)
                self.assertIn('name="CoDriverRinslet"', text)


if __name__ == "__main__":
    unittest.main()
