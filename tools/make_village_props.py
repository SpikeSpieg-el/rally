#!/usr/bin/env python3
"""Сцены посёлков открытого мира: коттеджи, амбары, избы, сараи.

Это обычные сцены scenes/props/*.tscn — их можно править в редакторе.
Файлы перезаписываются целиком, поэтому правки вносятся сюда либо прямо
в .tscn (тогда скрипт больше не запускать).

Соглашение о координатах (важно для расстановки):
  * +X — ВДОЛЬ дороги (вид ставится с align_to_road),
  * +Z — фронт дома (дверь и окна смотрят на улицу),
  * начало координат — точка касания грунта под центром дома.

Стили:
  * uk_cottage — котсуолдский коттедж: золотой камень, сланцевая двускатная
    крыша, труба, тёплые окна (Стау-на-Уолде и хутора);
  * uk_barn    — каменный амбар под оцинкованной крышей;
  * ru_house   — русская изба: дощатые стены, наличники, труба, крыльцо;
  * ru_barn    — дощатый сарай с широкими воротами.

Все сцены дают коллизию через фигуры внутри сцены (RallyProp
collider_shape = SCENE), поэтому дома непроходимы, но не «стены-невидимки»:
коробки повторяют габариты стен.

Запуск:  python3 tools/make_village_props.py
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from make_prop_scenes import PROPS_DIR, TEX, num, transform  # noqa: E402

TEXTURES = {
    "stone": TEX % "mossy_masonry",
    "slate": TEX % "wet_slate",
    "plank": TEX % "plank",
    "steel": TEX % "galvanized_steel",
    "straw": TEX % "straw",
    "wood": TEX % "wood_cut",
}


class Scene(object):
    """Сборщик текста .tscn: текстуры, материалы, меши, формы и узлы."""

    def __init__(self, root_name):
        self.root_name = root_name
        self.ext = []
        self.subs = []
        self.nodes = []
        self._extra_nodes = []

    def texture(self, key):
        if all(entry[0] != key for entry in self.ext):
            self.ext.append((key, TEXTURES[key]))

    def material(self, key, color, texture, roughness=0.92, metallic=0.0,
                 specular=0.3, emission=None, emission_energy=0.0):
        self.texture(texture)
        text = (
            '[sub_resource type="StandardMaterial3D" id="%s"]\n'
            "albedo_color = Color(%s, 1)\n"
            'albedo_texture = ExtResource("%s")\n'
            "roughness = %s\n"
            "metallic = %s\n"
            "metallic_specular = %s\n"
            % (key, ", ".join(num(c) for c in color), texture,
               num(roughness), num(metallic), num(specular))
        )
        if emission is not None:
            text += ("emission_enabled = true\nemission = Color(%s, 1)\n"
                     "emission_energy_multiplier = %s\n"
                     % (", ".join(num(c) for c in emission), num(emission_energy)))
        self.subs.append(text)

    def box(self, key, size, material, origin=(0.0, 0.0, 0.0), rot=(0.0, 0.0, 0.0)):
        self._mesh(key, "BoxMesh", "size = Vector3(%s)" % ", ".join(num(v) for v in size),
                   material, origin, rot)

    def _mesh(self, key, kind, params, material, origin, rot):
        self.subs.append(
            '[sub_resource type="%s" id="%s"]\nmaterial = SubResource("%s")\n%s\n'
            % (kind, key, material, params)
        )
        self.nodes.append(
            '[node name="M_%s" type="MeshInstance3D" parent="."]\n'
            "transform = %s\nmesh = SubResource(\"%s\")\n"
            % (key, transform(origin, rot), key)
        )

    def body(self, name, shapes, offset=(0.0, 0.0, 0.0), layer=2):
        """StaticBody3D с набором BoxShape3D. shapes: (ключ, размер, центр)."""
        self._extra_nodes.append('\n[node name="%s" type="StaticBody3D" parent="."]\n'
                                 "collision_layer = %d\n" % (name, layer))
        for key, size, centre in shapes:
            shape_key = "%s_%s" % (name, key)
            self.subs.append(
                '[sub_resource type="BoxShape3D" id="%s"]\nsize = Vector3(%s)\n'
                % (shape_key, ", ".join(num(v) for v in size))
            )
            self._extra_nodes.append(
                '\n[node name="%s" type="CollisionShape3D" parent="%s"]\n'
                "transform = %s\nshape = SubResource(\"%s\")\n"
                % (key, name,
                   transform((offset[0] + centre[0], offset[1] + centre[1],
                              offset[2] + centre[2])),
                   shape_key)
            )

    def text(self):
        blocks = ['[ext_resource type="Texture2D" path="%s" id="%s"]\n' % (path, key)
                  for key, path in self.ext]
        return (
            "[gd_scene format=3]\n\n"
            + "\n".join(blocks)
            + "\n"
            + "\n".join(self.subs)
            + "\n"
            + '[node name="%s" type="Node3D"]\n' % self.root_name
            + "\n".join(self.nodes)
            + "".join(self._extra_nodes)
        )


def write(name, scene):
    path = os.path.join(PROPS_DIR, name + ".tscn")
    text = scene.text()
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)
    print("  %-16s %d байт" % (name + ".tscn", len(text)))


def gable_roof(scene, prefix, length, half_span, rise, base_y, overhang=0.25,
               slab=0.14, material="roof"):
    """Двускатная крыша: конёк вдоль X, два наклонных щита.

    length — длина по X (вместе со свесами), half_span — полуширина по Z
    (стена до конька), rise — подъём конька над base_y.
    """
    run = half_span + overhang
    slope = math.degrees(math.atan2(rise, run))
    slab_len = math.sqrt(run * run + rise * rise) + 0.15
    for sign in (-1.0, 1.0):
        mid_z = sign * run * 0.5
        mid_y = base_y + rise * 0.5
        scene.box("%s_%d" % (prefix, 1 if sign > 0 else 0),
                  (length, slab, slab_len), material,
                  origin=(0.0, mid_y, mid_z),
                  rot=(-slope * sign, 0.0, 0.0))
    return slope


def uk_cottage():
    """Котсуолдский коттедж: золотой камень, сланец, тёплые окна."""
    scene = Scene("UKCottage")
    scene.material("wall", (0.78, 0.68, 0.5), "stone")
    scene.material("roof", (0.62, 0.63, 0.66), "slate")
    scene.material("trim", (0.42, 0.36, 0.28), "wood")
    scene.material("window", (1.0, 0.82, 0.55), "plank",
                   emission=(1.0, 0.72, 0.35), emission_energy=1.35)
    scene.material("door", (0.32, 0.26, 0.2), "wood")
    # Корпус: 5.6 м вдоль дороги, 4.0 м вглубь, стены 2.6 м.
    scene.box("body", (5.6, 2.6, 4.0), "wall", origin=(0.0, 1.3, 0.0))
    gable_roof(scene, "roof", 6.2, 2.0, 1.25, 2.6, material="roof")
    # Труба и цокольная полоса.
    scene.box("chimney", (0.55, 1.7, 0.55), "wall", origin=(1.7, 3.7, 0.8))
    scene.box("plinth", (5.72, 0.3, 4.12), "trim", origin=(0.0, 0.15, 0.0))
    # Фронтон-накладки и дверь со стороны улицы (+Z).
    scene.box("door", (0.95, 1.85, 0.08), "door", origin=(-1.7, 0.95, 2.03))
    for index, x in enumerate((-0.6, 1.4)):
        scene.box("window_f%d" % index, (0.72, 0.85, 0.07), "window",
                  origin=(x, 1.6, 2.04))
        scene.box("shut_f%d" % index, (0.84, 0.97, 0.05), "trim",
                  origin=(x, 1.6, 2.02))
    scene.box("window_b", (0.72, 0.85, 0.07), "window", origin=(0.4, 1.6, -2.04))
    scene.body("Body", [
        ("walls", (5.6, 2.8, 4.0), (0.0, 1.4, 0.0)),
        ("chimney", (0.6, 1.0, 0.6), (1.7, 3.9, 0.8)),
    ])
    return scene


def uk_barn():
    """Каменный амбар: большие ворота, оцинкованная крыша."""
    scene = Scene("UKBarn")
    scene.material("wall", (0.6, 0.55, 0.45), "stone")
    scene.material("roof", (0.66, 0.68, 0.7), "steel")
    scene.material("gate", (0.35, 0.3, 0.24), "wood")
    scene.material("trim", (0.44, 0.38, 0.3), "wood")
    scene.box("body", (7.0, 3.0, 5.0), "wall", origin=(0.0, 1.5, 0.0))
    gable_roof(scene, "roof", 7.6, 2.5, 1.5, 3.0, material="roof")
    scene.box("gate", (2.6, 2.3, 0.1), "gate", origin=(0.0, 1.15, 2.53))
    scene.box("gate_trim", (2.8, 2.5, 0.06), "trim", origin=(0.0, 1.25, 2.5))
    scene.body("Body", [("walls", (7.0, 3.2, 5.0), (0.0, 1.6, 0.0))])
    return scene


def ru_house():
    """Русская изба: дощатые стены, наличники, труба, крыльцо."""
    scene = Scene("RUHouse")
    scene.material("wall", (0.58, 0.47, 0.34), "plank")
    scene.material("roof", (0.5, 0.44, 0.36), "plank")
    scene.material("trim", (0.28, 0.4, 0.62), "plank")
    scene.material("window", (0.85, 0.75, 0.55), "plank",
                   emission=(1.0, 0.7, 0.32), emission_energy=1.25)
    scene.material("door", (0.3, 0.24, 0.18), "plank")
    scene.material("brick", (0.62, 0.42, 0.36), "wood")
    # Сруб: 6.0 м вдоль улицы, 4.2 м вглубь, стены 2.7 м.
    scene.box("body", (6.0, 2.7, 4.2), "wall", origin=(0.0, 1.35, 0.0))
    gable_roof(scene, "roof", 6.8, 2.1, 1.35, 2.7, material="roof")
    # Конёк и охват углов (угловые накладки «в лапу»).
    scene.box("ridge", (6.85, 0.16, 0.3), "trim", origin=(0.0, 4.05, 0.0))
    for sx in (-1.0, 1.0):
        for sz in (-1.0, 1.0):
            scene.box("corner_%d%d" % (sx > 0, sz > 0), (0.22, 2.7, 0.22), "trim",
                      origin=(sx * 2.95, 1.35, sz * 2.15))
    # Наличики и окно со стороны улицы (+Z), окно на торце.
    scene.box("window_f", (0.8, 0.95, 0.07), "window", origin=(1.3, 1.6, 2.14))
    scene.box("nalic_f", (1.02, 1.18, 0.05), "trim", origin=(1.3, 1.6, 2.12))
    scene.box("window_s", (0.07, 0.95, 0.8), "window", origin=(3.04, 1.6, 0.3))
    scene.box("nalic_s", (0.05, 1.18, 1.02), "trim", origin=(3.02, 1.6, 0.3))
    # Дверь, крыльцо и труба.
    scene.box("door", (0.9, 1.8, 0.08), "door", origin=(-1.5, 0.9, 2.14))
    scene.box("porch", (1.5, 0.18, 1.0), "plank", origin=(-1.5, 0.09, 2.6))
    scene.box("canopy", (1.7, 0.08, 1.2), "roof", origin=(-1.5, 2.25, 2.7))
    scene.box("brick", (0.5, 1.5, 0.5), "brick", origin=(1.9, 3.6, 0.7))
    scene.body("Body", [
        ("walls", (6.0, 2.9, 4.2), (0.0, 1.45, 0.0)),
        ("porch", (1.5, 0.4, 1.1), (-1.5, 0.2, 2.6)),
    ])
    return scene


def ru_barn():
    """Дощатый сарай с широкими воротами и пологой крышей."""
    scene = Scene("RUBarn")
    scene.material("wall", (0.5, 0.42, 0.3), "plank")
    scene.material("roof", (0.56, 0.5, 0.4), "plank")
    scene.material("gate", (0.34, 0.28, 0.2), "plank")
    scene.material("straw_m", (0.72, 0.6, 0.38), "straw")
    scene.box("body", (4.6, 2.4, 3.4), "wall", origin=(0.0, 1.2, 0.0))
    gable_roof(scene, "roof", 5.2, 1.7, 1.0, 2.4, material="straw_m")
    scene.box("gate", (2.0, 1.9, 0.1), "gate", origin=(0.0, 0.98, 1.73))
    scene.body("Body", [("walls", (4.6, 2.5, 3.4), (0.0, 1.25, 0.0))])
    return scene


def main():
    print("сцены посёлков:")
    write("uk_cottage", uk_cottage())
    write("uk_barn", uk_barn())
    write("ru_house", ru_house())
    write("ru_barn", ru_barn())
    print("готово: %s" % PROPS_DIR)
    return 0


if __name__ == "__main__":
    sys.exit(main())
