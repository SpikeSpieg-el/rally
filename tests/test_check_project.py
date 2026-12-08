"""The static checks in tools/check_project.py must catch real GDScript errors
the engine reports, without flagging legal code.

History: a duplicated ``var spin`` inside one function made surface_effects.gd
impossible to preload, which cascaded into rally_car.gd and rally_stage.gd.
Neither gdparse nor gdlint notices that, so the project check owns it now.
"""
import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def _load_checker():
    spec = importlib.util.spec_from_file_location(
        "check_project", ROOT / "tools/check_project.py"
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


CHECK = _load_checker()


class ShaderArrayTest(unittest.TestCase):
    """Godot 4 не принимает значения по умолчанию у uniform-массивов.

    Такой шейдер не компилируется целиком, и слой грязи на кузове молча
    исчезает: в консоли только «Shader compilation failed».
    """

    def test_wheels_array_without_default_is_accepted(self):
        self.assertEqual(CHECK.check_shader_arrays(), [])

    def test_default_on_uniform_array_is_reported(self):
        import tempfile

        original = CHECK.SHADERS_DIR
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "shaders"
            path.mkdir()
            (path / "bad.gdshader").write_text(
                "shader_type spatial;\nuniform vec3 w[4] = vec3[4](vec3(0.0));\n",
                encoding="utf-8",
            )
            CHECK.SHADERS_DIR = str(path)
            try:
                errors = CHECK.check_shader_arrays()
            finally:
                CHECK.SHADERS_DIR = original
        self.assertEqual(len(errors), 1)
        self.assertIn("uniform-массива", errors[0])


class ShaderBuiltinTest(unittest.TestCase):
    """GDScript-функции в шейдере валят компиляцию целиком.

    `deg_to_rad()` есть только в GDScript. Небо однажды именно так и пропало:
    «Не найдена соответствующая функция для: deg_to_rad» + «Shader compilation
    failed», и на месте неба остался пустой цвет. В шейдере — только GLSL и
    встроенные PI/TAU/E.
    """

    def test_repository_shaders_use_glsl_only(self):
        self.assertEqual(CHECK.check_shader_builtins(), [])

    def test_gdscript_helper_is_reported(self):
        import tempfile

        original = CHECK.SHADERS_DIR
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "shaders"
            path.mkdir()
            (path / "bad.gdshader").write_text(
                "shader_type sky;\nvoid sky() {\n\tfloat a = deg_to_rad(90.0);\n}\n",
                encoding="utf-8",
            )
            (path / "fine.gdshaderinc").write_text(
                "// deg_to_rad() в комментарии — не ошибка\n"
                "float f(float v) { return clamp(v, 0.0, 1.0); }\n",
                encoding="utf-8",
            )
            CHECK.SHADERS_DIR = str(path)
            try:
                errors = CHECK.check_shader_builtins()
            finally:
                CHECK.SHADERS_DIR = original
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("deg_to_rad", errors[0])


class MaterialPropertyTest(unittest.TestCase):
    """`specular` — имя из Godot 3.x; в 4.x это metallic_specular."""

    def test_repository_uses_godot4_names(self):
        self.assertEqual(CHECK.check_material_props(), [])


class ShowcaseUniformTest(unittest.TestCase):
    """Витрина задаёт uniform'ы шейдеров по имени.

    Godot молча игнорирует несуществующий uniform: эффект остаётся на
    дефолтах, и сцену «ломает» без единой строки в консоли. Опечатка в
    словаре _shader_material или set_shader_parameter должна всплыть.
    """

    def test_showcase_params_match_shaders(self):
        self.assertEqual(CHECK.check_showcase_uniforms(), [])

    def test_typo_parameter_is_reported(self):
        import tempfile

        original_code = CHECK.SHOWCASE_CODE
        original_dir = CHECK.SHADERS_DIR
        with tempfile.TemporaryDirectory() as folder:
            shaders = Path(folder) / "shaders"
            shaders.mkdir()
            (shaders / "demo.gdshader").write_text(
                "shader_type canvas_item;\nuniform float speed = 0.0;\n",
                encoding="utf-8",
            )
            code = Path(folder) / "showcase.gd"
            code.write_text(
                'const SHADERS := "res://shaders/"\n'
                'var _mat = _shader_material(SHADERS + "demo.gdshader", {"sped": 1.0})\n'
                'func _process():\n\t_mat.set_shader_parameter("flash", 1.0)\n',
                encoding="utf-8",
            )
            CHECK.SHOWCASE_CODE = str(code)
            CHECK.SHADERS_DIR = str(shaders)
            try:
                errors = CHECK.check_showcase_uniforms()
            finally:
                CHECK.SHOWCASE_CODE = original_code
                CHECK.SHADERS_DIR = original_dir
        self.assertEqual(len(errors), 2)
        self.assertIn("sped", errors[0])
        self.assertIn("flash", errors[1])


class TypedFromNilTest(unittest.TestCase):
    """Dictionary/Array/int/Vector* в Godot 4 не принимают null.

    `var bucket: Dictionary = buckets.get(key)` падал уже в игре:
    «Trying to assign value of type 'Nil' to a variable of type 'Dictionary'»,
    и поле травы не собиралось вовсе. gdparse такое пропускает.
    """

    def test_repository_has_no_typed_nil_assignments(self):
        # В check_gdscript_strict живут и другие правила — берём только это.
        nil_errors = [e for e in CHECK.check_gdscript_strict() if "даёт Nil" in e]
        self.assertEqual(nil_errors, [])

    def test_get_without_default_is_reported(self):
        errors = CHECK._typed_from_nil(
            "demo.gd", "func f(buckets):\n\tvar bucket: Dictionary = buckets.get(key)\n"
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("bucket", errors[0])

    def test_get_with_default_is_accepted(self):
        self.assertEqual(
            CHECK._typed_from_nil(
                "demo.gd", 'func f(d):\n\tvar b: Dictionary = d.get(key, {})\n'
                '\tvar a: Array = d.get("list", [])\n'
            ),
            [],
        )

    def test_wrapped_and_chained_values_are_accepted(self):
        self.assertEqual(
            CHECK._typed_from_nil("demo.gd", "\n".join([
                "func f(d, game, car):",
                '\tvar n: int = game.get("times").size()',
                '\tvar ok: bool = car != null and bool(car.get("external"))',
                '\tvar t: Color = d.get("c") if d.get("c") is Color else Color.WHITE',
                '\tvar total: int = int(d.get("n")) + 1',
                '\tvar node: Node3D = d.get("node")',
            ])),
            [],
        )

    def test_multiline_get_with_default_is_accepted(self):
        self.assertEqual(
            CHECK._typed_from_nil(
                "demo.gd",
                'func f(d):\n\tvar rec: Dictionary = d.get(\n\t\tkey,\n\t\t{}\n\t)\n',
            ),
            [],
        )


class ObjectGetArityTest(unittest.TestCase):
    """Dictionary.get(key, default) ≠ Object.get(property).

    У Object/Resource/RefCounted `.get()` принимает РОВНО один аргумент. Когда
    «на всякий случай» дописали дефолт, Godot выдал «Parse Error: Too many
    arguments for get() call. Expected at most 1 but received 2» и не загрузил
    скрипт целиком — каскадом упали все, кто его прелоадит (title_screen,
    input_settings, rally_visual_effects).
    """

    def test_repository_has_no_two_argument_object_get(self):
        arity_errors = [e for e in CHECK.check_gdscript_strict() if "Object.get()" in e]
        self.assertEqual(arity_errors, [])

    def test_object_receiver_with_default_is_reported(self):
        errors = CHECK._object_get_arity("demo.gd", "\n".join([
            "extends Node",
            "var controller: Object",
            "func f(setup: PropType):",
            '\tvar a: Color = setup.get("tint", Color.WHITE)',
            '\tvar b: Color = controller.get("lightbar_color", Color.WHITE)',
            "",
        ]))
        self.assertEqual(len(errors), 2)
        self.assertIn("setup", errors[0])
        self.assertIn("controller", errors[1])

    def test_multiline_signature_parameter_is_reported(self):
        errors = CHECK._object_get_arity("demo.gd", "\n".join([
            "extends Node",
            "func f(",
            "\tcfg: RallyStageSettings,",
            "\tother: int",
            ") -> void:",
            '\tvar overrides: Array = cfg.get("screen_shader_overrides", [])',
            "",
        ]))
        self.assertEqual(len(errors), 1)
        self.assertIn("cfg", errors[0])

    def test_dictionary_and_variant_receivers_are_accepted(self):
        self.assertEqual(
            CHECK._object_get_arity("demo.gd", "\n".join([
                "extends Node",
                "func f(map: Dictionary, raw: Variant, untyped):",
                '\tvar a: int = map.get("x", 0)',
                '\tvar b: Variant = raw.get("x", 1)',
                '\tvar c: Variant = untyped.get("x", 2)',
                "",
            ])),
            [],
        )

    def test_same_name_in_another_function_does_not_leak(self):
        """`a`/`b` из соседней функции не должны делать лямбду «Vector3».

        На этом правило один раз уже соврало на route_analysis.gd.
        """
        self.assertEqual(
            CHECK._object_get_arity("demo.gd", "\n".join([
                "extends Node",
                "func one():",
                "\tvar a: Vector3 = Vector3.ZERO",
                "func two():",
                "\tvar rows: Array = []",
                "\trows.sort_custom(func(a, b): return float(a.get(\"d\", 0.0)) < float(b.get(\"d\", 0.0)))",
                "",
            ])),
            [],
        )


class ShadowedNameTest(unittest.TestCase):
    """Имена параметров не должны затенять члены базовых классов."""

    def test_repository_has_no_shadowed_names(self):
        self.assertEqual(CHECK.check_shadowed_names(), [])


class PuffSizeTest(unittest.TestCase):
    """Клуб пыли не должен вырастать крупнее машины.

    При foam_size 0.26 / scale_max 1.85 / growth 3.4 клуб на пике был 5.6 м —
    длиннее кузова, и пыль рисовалась «сквозь» железо.
    """

    def test_repository_puffs_fit_the_car(self):
        self.assertEqual(CHECK.check_puff_size(), [])

    def test_oversized_puff_is_reported(self):
        original = CHECK.ROOT
        import shutil
        import tempfile

        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "data/stage").mkdir(parents=True)
            (root / "scripts/data").mkdir(parents=True)
            shutil.copy(
                Path(original) / "scripts/data/rally_fx_profile.gd",
                root / "scripts/data/rally_fx_profile.gd",
            )
            (root / "data/stage/default_fx_profile.tres").write_text(
                "particle_scale = 1.7\nfoam_size = 0.26\nfoam_growth = 3.4\nfoam_scale_max = 1.85\n",
                encoding="utf-8",
            )
            CHECK.ROOT = str(root)
            try:
                errors = CHECK.check_puff_size()
            finally:
                CHECK.ROOT = original
        self.assertEqual(len(errors), 1)
        self.assertIn("крупнее машины", errors[0])


class EnumAssignmentTest(unittest.TestCase):
    """Значение enum'а нельзя брать прямо из Array: нужен типизированный local."""

    def test_repository_is_clean(self):
        self.assertEqual(CHECK.check_enum_assignments(), [])


def _dups(source: str):
    return CHECK._duplicate_locals("sample.gd", source.strip("\n").split("\n"))


class DuplicateLocalTest(unittest.TestCase):
    def test_duplicate_in_same_block_is_reported(self):
        hits = _dups(
            """
func f():
	var spin := 1.0
	spin = 2.0
	var spin := 3.0
"""
        )
        self.assertEqual(len(hits), 1)
        self.assertIn("spin", hits[0])

    def test_sibling_if_branches_may_reuse_a_name(self):
        hits = _dups(
            """
func f():
	if a:
		var spin := 1.0
		print(spin)
	else:
		var spin := 2.0
		print(spin)
"""
        )
        self.assertEqual(hits, [])

    def test_sibling_loops_may_reuse_a_name(self):
        hits = _dups(
            """
func f():
	for i in range(3):
		var p := i
		print(p)
	for j in range(3):
		var p := j
		print(p)
"""
        )
        self.assertEqual(hits, [])

    def test_duplicate_in_nested_scope_is_reported(self):
        hits = _dups(
            """
func f():
	if a:
		var p := 1
		if b:
			var p := 2
"""
        )
        self.assertEqual(len(hits), 1)

    def test_name_reused_after_block_closes_is_fine(self):
        hits = _dups(
            """
func f():
	if a:
		var p := 1
		print(p)
	var p := 2
"""
        )
        self.assertEqual(hits, [])

    def test_separate_functions_may_reuse_a_name(self):
        hits = _dups(
            """
func f():
	var p := 1

func g():
	var p := 2
"""
        )
        self.assertEqual(hits, [])

    def test_real_repository_is_clean(self):
        bad = []
        for path in sorted((ROOT / "scripts").rglob("*.gd")):
            lines = path.read_text(encoding="utf-8").split("\n")
            bad.extend(CHECK._duplicate_locals(str(path.relative_to(ROOT)), lines))
        for path in sorted((ROOT / "tests").glob("*.gd")):
            lines = path.read_text(encoding="utf-8").split("\n")
            bad.extend(CHECK._duplicate_locals(str(path.relative_to(ROOT)), lines))
        self.assertEqual(bad, [])


class InferFromVariantTest(unittest.TestCase):
    def test_null_else_branch_with_untyped_call_is_reported(self):
        hits = CHECK._infer_from_variant(
            "sample.gd",
            ["\tvar profile := profile_for_kind(kind) if not kind.is_empty() else null"],
        )
        self.assertEqual(len(hits), 1)

    def test_null_inside_comparison_is_not_a_ternary(self):
        hits = CHECK._infer_from_variant(
            "sample.gd",
            [
                "\tvar visible := profile != null",
                "\tvar label := host.get_label() if host != null else \"\"",
            ],
        )
        self.assertEqual(hits, [])


class VRMenuCheckTest(unittest.TestCase):
    """Игровое меню в шлеме: панель, экраны, риг и RallyGame сходятся.

    Ломаем один вход за раз через подмену чтения файлов: проверка должна
    находить каждую поломку и не ругаться на исправный репозиторий.
    """

    def _with_patched(self, path_fragment, transform):
        original = CHECK._read_optional

        def patched(rel):
            text = original(rel)
            if text is not None and path_fragment in rel:
                text = transform(text)
            return text

        CHECK._read_optional = patched
        self.addCleanup(setattr, CHECK, "_read_optional", original)
        return CHECK.check_vr_menu()

    def test_repository_vr_menu_is_consistent(self):
        self.assertEqual(CHECK.check_vr_menu(), [])

    def test_missing_onready_node_is_reported(self):
        errors = self._with_patched(
            "vr_screen_track.gd",
            lambda text: text.replace("$Column/TimeRow/TimeLabel", "$Column/TimeRow/Missing"),
        )
        self.assertTrue(any("нет узла Column/TimeRow/Missing" in e for e in errors), errors)

    def test_menu_panel_without_rig_mount_is_reported(self):
        errors = self._with_patched(
            "vr_driver_rig.tscn",
            lambda text: text.replace('name="MenuPanel" parent="HeadMount/Headset"', 'name="MenuPanel" parent="HeadMount"'),
        )
        self.assertTrue(any("MenuPanel должен стоять под HeadMount/Headset" in e for e in errors), errors)

    def test_menu_button_driving_pause_is_reported(self):
        errors = self._with_patched(
            "vr_mode.gd",
            lambda text: text + '\n_set_action(&"pause", true, true)\n',
        )
        self.assertTrue(any("не должна ставить паузу напрямую" in e for e in errors), errors)

    def test_unknown_game_method_is_reported(self):
        errors = self._with_patched(
            "vr_screen_track.gd",
            lambda text: text.replace('"select_track"', '"select_trak"', 1),
        )
        self.assertTrue(any("RallyGame.select_trak()" in e for e in errors), errors)


if __name__ == "__main__":
    unittest.main()
