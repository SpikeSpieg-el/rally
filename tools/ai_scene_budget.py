"""Reproducible authored-scene node budget, NOT an FPS/draw-call benchmark.

Counts .tscn nodes before/after the cosmetic-only stripping performed before
RallyCar._ready. Instanced subscenes and generated VFX/audio nodes are excluded.
Run: python3 tools/ai_scene_budget.py
"""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
COSMETIC_ROOTS = {"RallyCockpit", "WindshieldWipers", "Wipers"}
PHYSICS_TYPES = {"RigidBody3D", "CollisionShape3D", "RayCast3D"}


def scene_budget(path):
    before, after = [], []
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        if not line.startswith("[node "):
            continue
        node = dict(re.findall(r'(\w+)="([^"]*)"', line))
        before.append(node)
        segments = (node.get("parent", ".") + "/" + node["name"]).split("/")
        if not COSMETIC_ROOTS.intersection(segments):
            after.append(node)
    return {
        "nodes_before": len(before), "nodes_after": len(after),
        "meshes_before": sum(n.get("type") == "MeshInstance3D" for n in before),
        "meshes_after": sum(n.get("type") == "MeshInstance3D" for n in after),
        "physics_before": [n["name"] for n in before if n.get("type") in PHYSICS_TYPES],
        "physics_after": [n["name"] for n in after if n.get("type") in PHYSICS_TYPES],
    }


if __name__ == "__main__":
    for scene in sorted((ROOT / "scenes").glob("rally_car*.tscn")):
        b = scene_budget(scene)
        assert b["physics_before"] == b["physics_after"], scene
        print(f'{scene.name}: nodes {b["nodes_before"]} -> {b["nodes_after"]}; '
              f'mesh instances {b["meshes_before"]} -> {b["meshes_after"]}; '
              f'physics nodes unchanged ({len(b["physics_after"])})')
