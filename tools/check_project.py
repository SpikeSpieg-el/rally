"""Проверка проекта без запуска движка.

Движка в окружении разработчика может не быть, а опечатки в именах полей и
битые ссылки в .tscn/.tres всплывают только в заезде. Этот скрипт закрывает
обе дыры:

  1) «пульты» — каждое обращение вида `cfg.имя` внутри rally_stage.gd
     сверяется с полями и методами соответствующего класса-ресурса
     (RallyStageSettings, RallySpawnLayout, RallySceneryConfig, …);
  2) ресурсы — во всех .tscn/.tres проверяется, что каждый ExtResource/
     SubResource объявлен, а каждый `path="res://…"` существует на диске;
  3) конструкторы — у `Color()`, `Vector3()`, `Transform3D()` и прочих
     проверяется число аргументов. Текстовый формат строгий: `Color(r, g, b)`
     не читается, нужен четвёртый аргумент — альфа. Именно так однажды
     посыпались все сцены пропсов ("Expected 4 arguments for constructor");
  3б) uniform-массивы шейдеров — у `uniform vec3 wheels[4] = …` в Godot 4 нет
     значений по умолчанию: такой шейдер не компилируется целиком, поэтому
     car_dirt.gdshader однажды молча перестал красить кузов (в консоли —
     «Shader compilation failed»). Массивы обязан выставлять код;
  4) профили эффектов — у RallyFxProfile / RallySurfaceFxProfile не бывает
     двух полей с одним именем (дубль — ошибка компиляции, а не «переопределение»),
     каждый uniform car_dirt.gdshader выставляется кодом и наоборот;
  5) строгий GDScript — `static func` не вызывает нестатические функции (движок
     падает с «Cannot call non-static function»), а `:=` не выводит тип из
     тернарника с null или из `.get()` без приведения («Cannot infer the type»);
  5б) имена параметров и локальных переменных не затеняют члены базовых
     классов (SHADOWED_VARIABLE / SHADOWED_VARIABLE_BASE_CLASS): `name`,
     `position`, `size`, `basis`, `material`, `top`/`bottom` и прочие. Раньше
     такой шум забивал консоль так, что настоящие ошибки в ней не читались;
  5в) значения enum'ов не берутся прямо из Array — элемент Array это Variant,
     и движок предупреждает INT_AS_ENUM_WITHOUT_CAST;
  5 г) клуб пыли на пике жизни не крупнее машины: при 5.6 м он рождается под
     аркой и виден «сквозь кузов» (жалоба про пыль, проходящую сквозь кузов);
  5 д) члены глобального перечисления EulerOrder не доступны через Basis:
     Basis.EULER_ORDER_* не компилируется («Cannot find member in base Basis»);
  5 е) идентификаторов, которых нет в Godot 4.7 (MOUSE_BUTTON_MASK_NONE — у
     MouseButtonMask нет члена «none», пустая маска — это 0), быть не должно;
  5 ж) `var x := имя.поле` при имени, объявленном без типа (через `= null`,
     `get()`/`call()` или пустым `var имя`), не выведет тип — «Cannot infer
     the type …» при загрузке скрипта. Именно так однажды не загрузился
     title_screen.gd после перевода старта заезда в гараж;
  6) повторное объявление локальной переменной в одной области видимости — это
     parse-ошибка, из-за которой скрипт нельзя даже preload'ить (так один раз
     «упал» surface_effects.gd, и каскадом посыпались машина и этап).

Запуск:  python3 tools/check_project.py
Код выхода: 0 — чисто, 1 — есть проблемы.
"""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Через какие геттеры в rally_stage.gd приходят «пульты».
PULPITS = {
    "s_settings()": "scripts/data/rally_stage_settings.gd",
    "s_spawn()": "scripts/data/rally_spawn_layout.gd",
    "s_fx()": "scripts/data/rally_fx_profile.gd",
    "s_scenery()": "scripts/data/rally_scenery_config.gd",
    "s_props()": "scripts/data/rally_prop_library.gd",
}

# Переменные, чей тип известен из имени (поля классов, а не «пультов»).
KNOWN_OWNERS = {
    "track": "scripts/data/rally_track_config.gd",
    "network": "scripts/road_network.gd",
    "prop": "scripts/data/rally_prop.gd",
    "companion": "scripts/data/rally_prop.gd",
    "library": "scripts/data/rally_prop_library.gd",
    "weather": "scripts/data/rally_weather_config.gd",
}

# Публичные поля структур данных и встроенные методы Resource: их в классах нет.
ALLOWED = {
    "resource_path",
    "resource_name",
    "changed",
    "duplicate",
    "cell",
    "cols",
    "rows",
    "origin",
    "samples",
    "sample_dists",
    "sample_dirs",
    "total_length",
    "bounds",
    "field_dist",
    "field_along",
    "field_site",
    "regional",
    "regional_cell",
    "regional_cols",
    "regional_rows",
    "regional_origin",
}

EXPORT_RE = re.compile(
    r"^@export(?:_range\([^)]*\)|_group\([^)]*\)|_tool_button\([^)]*\)"
    r"|_enum\([^)]*\)|_storage|_var|_dir|_file|_multiline|_flags)?\s+var\s+(\w+)",
    re.M,
)


def members_of(rel_path):
    """Имена полей, констант, методов и вложенных классов ресурса."""
    with open(os.path.join(ROOT, rel_path), encoding="utf-8") as handle:
        text = handle.read()
    names = set(EXPORT_RE.findall(text))
    names |= set(re.findall(r"^\t?var\s+(\w+)\s*[:=]", text, re.M))
    names |= set(re.findall(r"^\t?(?:static\s+)?func\s+(\w+)", text, re.M))
    names |= set(re.findall(r"^const\s+(\w+)", text, re.M))
    names |= set(re.findall(r"^class\s+(\w+)", text, re.M))
    return names


def check_pulpits():
    """Сверить обращения к полям «пультов» с реальными полями классов."""
    with open(os.path.join(ROOT, "scripts/rally_stage.gd"), encoding="utf-8") as handle:
        lines = handle.read().split("\n")
    tables = {key: members_of(path) for key, path in PULPITS.items()}
    for key, path in KNOWN_OWNERS.items():
        tables[key] = members_of(path) | ALLOWED
    errors = []
    owners = {}
    inside_inner_class = False
    for lineno, line in enumerate(lines, 1):
        stripped = line.strip()
        if re.match(r"^class\s+\w+\s*:\s*$", stripped):
            inside_inner_class = True
        elif stripped.startswith(("func ", "const ", "var ", "@")):
            inside_inner_class = False
        if inside_inner_class:
            continue
        matched = re.search(r"var\s+(\w+)\s*:?=\s*(s_\w+\(\))", stripped)
        if matched:
            owners[matched.group(1)] = matched.group(2)
        for owner, field in re.findall(r"\b(\w+)\.(\w+)\b", stripped):
            table_key = owners.get(owner, owner if owner in KNOWN_OWNERS else None)
            if table_key is None or field in ALLOWED:
                continue
            if field not in tables[table_key]:
                errors.append("scripts/rally_stage.gd:%d: %s.%s — нет такого поля (%s)"
                              % (lineno, owner, field, table_key))
    return errors


EXT_HEADER = re.compile(r'^\[ext_resource\s+.*?\bid="([^"]+)"')
SUB_HEADER = re.compile(r'^\[sub_resource\s+.*?\bid="([^"]+)"')
EXT_USE = re.compile(r'ExtResource\(\s*"([^"]+)"\s*\)')
SUB_USE = re.compile(r'SubResource\(\s*"([^"]+)"\s*\)')
PATH_USE = re.compile(r'\bpath="(res://[^"]+)"')


def check_resources():
    """Сверить ссылки внутри .tscn/.tres с объявлениями и файлами на диске."""
    errors = []
    total = 0
    for base, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in (".git", ".godot", "__pycache__")]
        for name in files:
            if not name.endswith((".tscn", ".tres")):
                continue
            path = os.path.join(base, name)
            total += 1
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
            declared = set(EXT_HEADER.findall(text, re.M)) if False else set()
            declared = set()
            for line in text.split("\n"):
                hit = EXT_HEADER.match(line)
                if hit:
                    declared.add(hit.group(1))
                hit = SUB_HEADER.match(line)
                if hit:
                    declared.add(hit.group(1))
            for used in set(EXT_USE.findall(text) + SUB_USE.findall(text)):
                if used not in declared:
                    errors.append("%s: нет ресурса с id=%r"
                                  % (os.path.relpath(path, ROOT), used))
            for res in set(PATH_USE.findall(text)):
                disk = os.path.join(ROOT, res[len("res://"):])
                if not os.path.exists(disk):
                    errors.append("%s: нет файла %s" % (os.path.relpath(path, ROOT), res))
    print("Проверено ресурсов: %d" % total)
    return errors


# Сколько аргументов ждёт конструктор в текстовом формате Godot. Множества —
# на случай перегруженных конструкторов (Basis из 9 чисел или из оси и угла).
ARITY = {
    "Vector2": {2}, "Vector2i": {2}, "Vector3": {3}, "Vector3i": {3},
    "Vector4": {4}, "Vector4i": {4},
    "Color": {4},               # Color(r, g, b) движок НЕ примет
    "Quaternion": {4}, "Rect2": {4}, "Rect2i": {4}, "Plane": {4},
    "Transform2D": {6}, "Transform3D": {12, 6, 2}, "Basis": {9, 4},
    "AABB": {6, 2}, "Projection": {16},
}


def count_top_args(text, open_idx):
    """Число аргументов верхнего уровня: запятые внутри вложенных скобок не в счёт."""
    depth, args, seen = 0, 0, False
    i = open_idx
    while i < len(text):
        char = text[i]
        if char in "([{":
            depth += 1
        elif char in ")]}":
            depth -= 1
            if depth == 0:
                return args + (1 if seen else 0)
        elif char == '"':
            i += 1
            while i < len(text) and text[i] != '"':
                i += 1
        elif char == "," and depth == 1:
            args += 1
            seen = False
        elif not char.isspace() and depth == 1:
            seen = True
        i += 1
    return None


def check_constructors():
    """Число аргументов у конструкторов вариантов в .tscn/.tres."""
    errors = []
    for base, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in (".git", ".godot", "__pycache__")]
        for name in files:
            if not name.endswith((".tscn", ".tres")):
                continue
            path = os.path.join(base, name)
            rel = os.path.relpath(path, ROOT)
            with open(path, encoding="utf-8") as handle:
                for lineno, line in enumerate(handle, 1):
                    for hit in re.finditer(r"\b(\w+)\s*\(", line):
                        ctor = hit.group(1)
                        if ctor not in ARITY:
                            continue
                        found = count_top_args(line, hit.end() - 1)
                        if found is not None and found not in ARITY[ctor]:
                            expected = "/".join(str(a) for a in sorted(ARITY[ctor]))
                            errors.append(
                                "%s:%d: %s(%d арг.) — текстовый формат ждёт %s\n    %s"
                                % (rel, lineno, ctor, found, expected, line.strip()))
    return errors


FX_CONSUMERS = [
    "scripts/surface_effects.gd",
    "scripts/rally_car.gd",
]
FX_PROFILES = [
    "scripts/data/rally_fx_profile.gd",
    "scripts/data/rally_surface_fx_profile.gd",
]
DIRT_SHADER = "shaders/car_dirt.gdshader"
SURFACE_EFFECTS = "scripts/surface_effects.gd"
SHOWCASE_CODE = "scripts/effects/shader_showcase.gd"
SHADERS_DIR = "shaders"

# Функции GDScript, которых в шейдере НЕТ. Движок валит компиляцию целиком
# («Не найдена соответствующая функция для: deg_to_rad»), и небо/эффект молча
# пропадает из кадра: так уже случилось с sky_day_sunset.gdshader, где угол
# ветра переводили в радианы через deg_to_rad(). В шейдере — только GLSL и
# встроенные константы (PI, TAU, E).
GDSCRIPT_ONLY_IN_SHADERS = (
    "deg_to_rad", "rad_to_deg", "clampf", "clampi", "maxf", "maxi",
    "minf", "mini", "lerpf", "absf", "signf", "wrapf", "wrapi",
    "snappedf", "snappedi", "is_zero_approx", "is_equal_approx",
    "randf", "randf_range", "randi_range", "move_toward", "fposmod",
)
# Типы GDScript: в шейдере они называются vec2/vec3/vec4/mat3/mat4.
GDSCRIPT_TYPES_IN_SHADERS = ("Vector2", "Vector3", "Vector4", "Color", "Basis", "Transform3D", "Quaternion")


def check_shader_arrays():
    """Uniform-массивы без значений по умолчанию.

    Godot 4 отвергает `uniform vec3 wheels[4] = vec3[4](...)` с ошибкой
    «Setting default values to uniform arrays is not supported». Шейдер при
    этом не компилируется целиком: вместо слоя грязи на кузове остаётся голая
    краска, а в консоли — «Shader compilation failed». Такое не всплывает до
    запуска заезда, поэтому проверяем здесь.
    """
    errors = []
    root = os.path.join(ROOT, SHADERS_DIR)
    for name in sorted(os.listdir(root)):
        if not name.endswith(".gdshader"):
            continue
        rel = "%s/%s" % (SHADERS_DIR, name)
        with open(os.path.join(root, name), encoding="utf-8") as handle:
            lines = handle.read().split("\n")
        for index, line in enumerate(lines):
            stripped = line.strip()
            if not stripped.startswith("uniform ") or "[" not in stripped or "=" not in stripped:
                continue
            errors.append(
                "%s:%d: у uniform-массива есть значение по умолчанию — Godot не "
                "скомпилирует шейдер: %s"
                % (rel, index + 1, stripped.rstrip(";"))
            )
    return errors



def check_shader_builtins():
    """GDScript-функции и типы в шейдерах.

    Godot shading language умеет `clamp`, `max`, `min`, `mix`, но не
    `clampf`/`maxf`/`mixf`, а `deg_to_rad()` и `Vector3()` живут только в
    GDScript. Одна такая строка — и шейдер не компилируется целиком: в консоли
    «Shader compilation failed», в кадре — голый цвет или пустое небо.
    Проверяем весь пак шейдеров, включая инклюды.
    """
    errors = []
    root = os.path.join(ROOT, SHADERS_DIR)
    for name in sorted(os.listdir(root)):
        if not name.endswith((".gdshader", ".gdshaderinc")):
            continue
        rel = "%s/%s" % (SHADERS_DIR, name)
        with open(os.path.join(root, name), encoding="utf-8") as handle:
            lines = handle.read().split("\n")
        for index, line in enumerate(lines):
            # Комментарии не считаем: в них эти имена как раз и объясняются.
            code = line.split("//")[0]
            for function in GDSCRIPT_ONLY_IN_SHADERS:
                if re.search(r"\b%s\s*\(" % function, code):
                    errors.append(
                        "%s:%d: %s() есть только в GDScript — шейдер не "
                        "скомпилируется (нужен GLSL: clamp/max/min/radians)"
                        % (rel, index + 1, function)
                    )
            for type_name in GDSCRIPT_TYPES_IN_SHADERS:
                if re.search(r"\b%s\s*\(" % type_name, code):
                    errors.append(
                        "%s:%d: %s() — тип GDScript, в шейдере нужен "
                        "vec2/vec3/vec4/mat3/mat4/Color-эквивалент"
                        % (rel, index + 1, type_name)
                    )
    return errors


def check_showcase_uniforms():
    """Uniform'ы витрины shader_showcase: параметры из кода должны найтись.

    Витрина задаёт uniform'ы шейдеров по имени (словари в _shader_material и
    set_shader_parameter в _process). Godot молча игнорирует несуществующее
    имя — эффект просто остаётся на дефолтах, и сцену «ломает» тихо (так
    vertex_snap однажды не нашёлся у impact_ring). Опечатка в имени или
    uniform из прошлой версии шейдера должны всплыть здесь.
    """
    errors = []
    code_path = os.path.join(ROOT, SHOWCASE_CODE)
    if not os.path.exists(code_path):
        return errors
    with open(code_path, encoding="utf-8") as handle:
        code = handle.read()

    # Uniform'ы каждого шейдера, который витрина подключает.
    shader_names = sorted(set(re.findall(r'SHADERS\s*\+\s*"([\w.]+\.gdshader)"', code)))
    uniforms_by_shader = {}
    for name in shader_names:
        path = os.path.join(ROOT, SHADERS_DIR, name)
        if not os.path.exists(path):
            errors.append("%s: шейдер %s не найден" % (SHOWCASE_CODE, name))
            continue
        with open(path, encoding="utf-8") as handle:
            src = handle.read()
        uniforms_by_shader[name] = set(
            re.findall(r"^(?:instance\s+)?uniform\s+\w+\s+(\w+)", src, re.M)
        )
    everything = set()
    for names in uniforms_by_shader.values():
        everything |= names

    # 1) Каждый ключ словаря _shader_material(SHADERS + "X", {...}) —
    #    uniform именно шейдера X.
    pattern = re.compile(
        r'_shader_material\(\s*SHADERS\s*\+\s*"([\w.]+\.gdshader)"\s*,\s*\{([^}]*)\}',
        re.S,
    )
    for match in pattern.finditer(code):
        shader_name, body = match.group(1), match.group(2)
        if shader_name not in uniforms_by_shader:
            continue  # шейдер не найден — уже пожаловались выше
        for key in re.findall(r'"(\w+)"\s*:', body):
            if key not in uniforms_by_shader[shader_name]:
                errors.append(
                    "%s: параметр %r задаётся для %s, но такого uniform нет в шейдере"
                    % (SHOWCASE_CODE, key, shader_name)
                )

    # 2) set_shader_parameter / set_instance_shader_parameter: для переменной,
    #    присвоенной из _shader_material, имя сверяется с её шейдером; для
    #    прочих вызовов (кольца, instance fade) — хотя бы с одним шейдером
    #    витрины.
    var_shader = {}
    for match in re.finditer(
        r'(\w+)\s*=\s*_shader_material\(\s*SHADERS\s*\+\s*"([\w.]+\.gdshader)"', code
    ):
        var_shader[match.group(1)] = match.group(2)
    for match in re.finditer(
        r'(\w+)\.(?:set_shader_parameter|set_instance_shader_parameter)\("(\w+)"', code
    ):
        var, key = match.group(1), match.group(2)
        target = var_shader.get(var)
        if target is not None:
            if key not in uniforms_by_shader.get(target, set()):
                errors.append(
                    "%s: %s.set_shader_parameter(%r) — uniform'а нет в %s"
                    % (SHOWCASE_CODE, var, key, target)
                )
        elif key not in everything:
            errors.append(
                "%s: set_shader_parameter(%r) — такого uniform нет ни в одном "
                "шейдере витрины" % (SHOWCASE_CODE, key)
            )
    return errors


def check_fx_profiles():
    """Дубли полей в профилях эффектов и рассинхрон uniform'ов шейдера грязи."""
    errors = []
    for rel in FX_PROFILES:
        path = os.path.join(ROOT, rel)
        with open(path, encoding="utf-8") as handle:
            names = re.findall(r"^@export[^\n]*?\bvar\s+(\w+)", handle.read(), re.M)
        seen = set()
        for name in names:
            if name in seen:
                errors.append("%s: поле %s объявлено дважды" % (rel, name))
            seen.add(name)
    # Код читает поля профиля по строкам (_p("имя"), _pv("имя"), cfg.имя):
    # опечатка не всплывёт до заезда, поэтому сверяем имена здесь.
    known = set()
    for rel in FX_PROFILES:
        with open(os.path.join(ROOT, rel), encoding="utf-8") as handle:
            known.update(re.findall(r"^@export[^\n]*?\bvar\s+(\w+)", handle.read(), re.M))
    for rel in FX_CONSUMERS:
        path = os.path.join(ROOT, rel)
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8") as handle:
            code = handle.read()
        used = set(re.findall(r'_p[bcv]?\("(\w+)"', code))
        used.update(re.findall(r'\bcfg\.(\w+)', code))
        for name in sorted(used - known):
            errors.append("%s: поле %r нет в профиле эффектов" % (rel, name))
    shader_path = os.path.join(ROOT, DIRT_SHADER)
    code_path = os.path.join(ROOT, SURFACE_EFFECTS)
    if os.path.exists(shader_path) and os.path.exists(code_path):
        with open(shader_path, encoding="utf-8") as handle:
            shader = handle.read()
        with open(code_path, encoding="utf-8") as handle:
            code = handle.read()
        uniforms = set(re.findall(r"^uniform\s+\w+\s+(\w+)", shader, re.M))
        set_params = set(re.findall(r'set_shader_parameter\("(\w+)"', code))
        # uniform без значения по умолчанию обязан быть выставлен из кода,
        # иначе на кузове будет мусор вместо слоя грязи.
        for name in sorted(uniforms - set_params):
            line = re.search(r"^uniform\s+\w+\s+%s\b[^;]*;" % re.escape(name), shader, re.M)
            if line and "=" not in line.group(0):
                errors.append("%s: uniform %s не выставляется из %s"
                              % (DIRT_SHADER, name, SURFACE_EFFECTS))
        for name in sorted(set_params - uniforms):
            errors.append("%s: код выставляет %r, но такого uniform нет в %s"
                          % (SURFACE_EFFECTS, name, DIRT_SHADER))
    return errors


## Шейдеры, которые выставляет из кода ровно один скрипт: (шейдер, скрипт).
## Godot молча игнорирует set_shader_parameter несуществующего uniform'а, а
## uniform без значения по умолчанию остаётся мусором — оба случая видны
## только в игре. Поэтому сверяем имена в обе стороны.
SHADER_CODE_PAIRS = [
    ("shaders/grass_field.gdshader", "scripts/track/grass_field.gd"),
]
## Размер uniform-массива в шейдере и константа в коде обязаны совпадать:
## рассинхрон — либо чтение за границей массива, либо «лишние» точки, которые
## шейдер не увидит. Размер в шейдере пишется литералом (макрос в размере
## массива компилятор не обязан понимать), поэтому сверяем его здесь.
SHADER_ARRAY_PAIRS = [
    ("shaders/grass_field.gdshader", "scripts/track/grass_field.gd", "car_trail", "TRAIL_MAX"),
]


def check_shader_code_pairs():
    """Uniform'ы шейдера и set_shader_parameter() скрипта сходятся."""
    errors = []
    for shader_rel, code_rel in SHADER_CODE_PAIRS:
        shader_path = os.path.join(ROOT, shader_rel)
        code_path = os.path.join(ROOT, code_rel)
        if not (os.path.exists(shader_path) and os.path.exists(code_path)):
            errors.append("%s: нет пары %s ↔ %s" % (shader_rel, shader_rel, code_rel))
            continue
        with open(shader_path, encoding="utf-8") as handle:
            shader = handle.read()
        with open(code_path, encoding="utf-8") as handle:
            code = handle.read()
        uniforms = set(re.findall(r"^uniform\s+\w+\s+(\w+)", shader, re.M))
        set_params = set(re.findall(r'set_shader_parameter\(\s*"(\w+)"', code))
        for name in sorted(uniforms - set_params):
            line = re.search(r"^uniform\s+\w+\s+%s\b[^;]*;" % re.escape(name), shader, re.M)
            if line and "=" not in line.group(0):
                errors.append("%s: uniform %s без значения по умолчанию не выставляется "
                              "из %s" % (shader_rel, name, code_rel))
        for name in sorted(set_params - uniforms):
            errors.append("%s: set_shader_parameter(%r) — такого uniform нет в %s"
                          % (code_rel, name, shader_rel))
    for shader_rel, code_rel, uniform, constant in SHADER_ARRAY_PAIRS:
        shader_path = os.path.join(ROOT, shader_rel)
        code_path = os.path.join(ROOT, code_rel)
        if not (os.path.exists(shader_path) and os.path.exists(code_path)):
            continue
        with open(shader_path, encoding="utf-8") as handle:
            shader = handle.read()
        with open(code_path, encoding="utf-8") as handle:
            code = handle.read()
        size = re.search(r"^uniform\s+\w+\s+%s\s*\[\s*(\d+)\s*\]" % re.escape(uniform), shader, re.M)
        constant_value = re.search(r"\bconst\s+%s\s*:?=\s*(\d+)" % re.escape(constant), code)
        if size is None or constant_value is None:
            errors.append("%s / %s: не найдено %s[размер] или const %s"
                          % (shader_rel, code_rel, uniform, constant))
            continue
        if size.group(1) != constant_value.group(1):
            errors.append("%s: %s[%s], а %s = %s в %s"
                          % (shader_rel, uniform, size.group(1), constant,
                             constant_value.group(1), code_rel))
    return errors


## Скрипты, которые читают настройки сцены по имени поля: (скрипт, настройки).
## `cfg.density` с опечаткой — это не ошибка GDScript (у Resource
## есть динамические свойства), а молчаливое «ничего не произошло».
SETTINGS_CONSUMERS = [
    ("scripts/track/grass_field.gd", "scripts/data/rally_grass_field_config.gd"),
]


def check_settings_consumers():
    """Поля `cfg.*`, которые читает код, есть в ресурсе настроек."""
    errors = []
    for code_rel, settings_rel in SETTINGS_CONSUMERS:
        code_path = os.path.join(ROOT, code_rel)
        settings_path = os.path.join(ROOT, settings_rel)
        if not (os.path.exists(code_path) and os.path.exists(settings_path)):
            errors.append("%s: нет пары %s ↔ %s" % (code_rel, code_rel, settings_rel))
            continue
        with open(settings_path, encoding="utf-8") as handle:
            settings_text = handle.read()
        # Поля — @export-переменные, методы — обычные func: обе формы
        # легальны у cfg.<имя>. Опечатка в динамическом свойстве (у Resource
        # оно «нашлось» и молча вернуло null) ловится сравнением с exports.
        known = set(re.findall(r"^@export[^\n]*?\bvar\s+(\w+)", settings_text, re.M))
        known |= set(re.findall(r"^func\s+(\w+)\s*\(", settings_text, re.M))
        with open(code_path, encoding="utf-8") as handle:
            used = set(re.findall(r"\bcfg\.(\w+)", handle.read()))
        for name in sorted(used - known):
            errors.append("%s: поля %r нет в %s" % (code_rel, name, settings_rel))
    return errors


def _opens_scope(code: str) -> bool:
    """Строка открывает блок: if/else/for/match/arm-метка/лямбда — всё это `:`."""
    stripped = code.strip()
    return stripped.endswith(":")


def _duplicate_locals(rel, lines):
    """Повтор `var имя` в одной области видимости.

    В соседних ветках if/for одно и то же имя объявлять можно — движок это
    разрешает. Ошибка только внутри одного блока (так один раз «упал»
    surface_effects.gd: дубль `var spin`, и каскадом посыпались машина и этап).
    """
    problems = []
    head_re = re.compile(r"^(\t*)(?:static )?func (\w+)\(")
    index = 0
    while index < len(lines):
        head = head_re.match(lines[index])
        if not head:
            index += 1
            continue
        func_indent = len(head.group(1))
        fname = head.group(2)
        # Тело кончается на первой непустой строке без отступа тела:
        # следующая функция, класс, поле или директива.
        body_end = index + 1
        while body_end < len(lines):
            probe = lines[body_end]
            stripped = probe.strip()
            if stripped and not stripped.startswith("#"):
                indent = len(probe) - len(probe.lstrip("\t"))
                if indent <= func_indent:
                    break
            body_end += 1
        stack = [(0, {})]  # (отступ блока, {имя: строка объявления})
        for lineno in range(index + 1, body_end):
            code = lines[lineno].split("#", 1)[0].rstrip()
            if not code.strip() or code.lstrip().startswith("@"):
                continue
            indent = len(code) - len(code.lstrip("\t"))
            while len(stack) > 1 and indent <= stack[-1][0]:
                stack.pop()
            if _opens_scope(code):
                stack.append((indent, {}))
            scope = stack[-1][1]
            for hit in re.finditer(r"\bvar (\w+)", code):
                name = hit.group(1)
                earlier = None
                for _, block in reversed(stack):
                    if name in block:
                        earlier = block[name]
                        break
                if earlier is not None:
                    problems.append(
                        "%s:%d: в %s() переменная '%s' уже объявлена в строке %d"
                        % (rel, lineno + 1, fname, name, earlier)
                    )
                else:
                    scope[name] = lineno + 1
        index = body_end
    return problems


# Свойства StandardMaterial3D, которых в Godot 4 не существует.
# `specular` (из Godot 3.x) стал `metallic_specular`; обращение к старому имени
# движок перехватывает как 3.x-совместимость и сыплет
# «Godot 3.x SpatialMaterial remapped parameter not found: specular».
BAD_MATERIAL_PROPS = {
    "specular": "metallic_specular",
    "flags_transparent": "transparency",
    "params_cull_mode": "cull_mode",
    "params_billboard_mode": "billboard_mode",
    "params_depth_draw_mode": "depth_draw_mode",
    "flags_no_depth_test": "no_depth_test",
}

MATERIAL_HOLDERS = ("material", "mat", "paint", "base", "visual", "instance")


def check_material_props():
    """Свойства материала по именам Godot 4, а не по старому 3.x-API."""
    errors = []
    pattern = re.compile(r"\b(\w+)\.(%s)\s*=(?!=)"
                         % "|".join(sorted(BAD_MATERIAL_PROPS)), re.M)
    for base, _dirs, names in os.walk(ROOT):
        if os.sep + ".git" in base or os.sep + "tools" in base:
            continue
        for name in names:
            if not name.endswith(".gd"):
                continue
            path = os.path.join(base, name)
            with open(path, encoding="utf-8") as handle:
                code = handle.read()
            for match in pattern.finditer(code):
                holder = match.group(1)
                if holder not in MATERIAL_HOLDERS:
                    continue
                line = code[: match.start()].count("\n") + 1
                errors.append(
                    "%s:%d: %s.%s — в Godot 4 это %s"
                    % (os.path.relpath(path, ROOT), line, holder,
                       match.group(2), BAD_MATERIAL_PROPS[match.group(2)])
                )
    return errors


# Члены базовых классов, на которые GDScript ругается предупреждением
# SHADOWED_VARIABLE_BASE_CLASS, если назвать ими параметр или локальную
# переменную. Предупреждение не мешает игре, но забивает консоль так, что
# настоящие ошибки в ней не видны — поэтому имена держим свободными.
BASE_MEMBERS = {
    "Node": {"name", "owner"},
    "Node2D": {"position", "rotation", "scale", "name"},
    "Node3D": {
        "position", "rotation", "rotation_degrees", "scale", "quaternion",
        "basis", "transform", "global_transform", "global_basis",
        "global_position", "global_rotation", "global_rotation_degrees",
        "visible", "top_level", "name",
    },
    "Control": {
        "position", "size", "rotation", "scale", "pivot_offset", "focus_mode",
        "visible", "modulate", "self_modulate", "theme", "material", "name",
    },
    "CanvasItem": {"material", "modulate", "self_modulate", "visible", "z_index"},
    "Resource": {"resource_name", "resource_path", "resource_local_to_scene"},
    "RigidBody3D": {"mass", "linear_velocity", "angular_velocity", "gravity_scale"},
    "Camera3D": {"fov", "current", "near", "far"},
    "RayCast3D": {"target_position"},
    "MeshInstance3D": {"mesh", "material_override", "material_overlay", "skeleton"},
}

FUNC_RE = re.compile(r"^(?:\s*static\s+)?func\s+(\w+)\s*\(", re.M)
EXTENDS_RE = re.compile(r"^extends\s+([\w\"/.]+)", re.M)


def _signature(code, start):
    """Строка сигнатуры с продолжениями — до закрывающей скобки."""
    depth = 0
    index = start
    while index < len(code):
        char = code[index]
        if char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                return code[start:index + 1]
        index += 1
    return code[start:]


def _argument_names(signature):
    inner = signature[1:-1] if signature.startswith("(") else signature
    names = []
    depth = 0
    current = ""
    for char in inner + ",":
        if char in "([":
            depth += 1
        elif char in ")]":
            depth -= 1
        if char == "," and depth == 0:
            match = re.match(r"\s*(?:var\s+)?(\w+)", current)
            if match:
                names.append(match.group(1))
            current = ""
        else:
            current += char
    return names


def check_shadowed_names():
    """Параметры и локальные переменные не занимают имена членов базовых классов."""
    errors = []
    for base, _dirs, names in os.walk(ROOT):
        if os.sep + ".git" in base or os.sep + "tools" in base:
            continue
        for name in names:
            if not name.endswith(".gd"):
                continue
            path = os.path.join(base, name)
            with open(path, encoding="utf-8") as handle:
                code = handle.read()
            extends = EXTENDS_RE.search(code)
            if not extends:
                continue
            native = extends.group(1).split("/")[-1].strip('"')
            reserved = BASE_MEMBERS.get(native)
            if not reserved:
                continue
            rel = os.path.relpath(path, ROOT)
            members = set(re.findall(
                r"^(?:@export[^\n]*\s)?(?:static\s+)?var\s+(\w+)", code, re.M))
            for match in FUNC_RE.finditer(code):
                signature = _signature(code, match.end() - 1)
                for argument in _argument_names(signature):
                    if argument in reserved:
                        line = code[: match.start()].count("\n") + 1
                        errors.append(
                            "%s:%d: параметр %r затеняет %s.%s (SHADOWED_VARIABLE_BASE_CLASS)"
                            % (rel, line, argument, native, argument))
                # локальные переменные внутри тела функции
                body_start = code.find("\n", code.find(":", match.end()))
                if body_start < 0:
                    continue
                body_end = code.find("\nfunc ", body_start)
                if body_end < 0:
                    body_end = len(code)
                body = code[body_start:body_end]
                # Только строки с отступом: `var` в нулевой колонке — поле класса,
                # и повторять его имя локальной переменной законно.
                for local in re.finditer(r"^[ \t]+var\s+(\w+)", body, re.M):
                    local_name = local.group(1)
                    if local_name in reserved:
                        line = code[: body_start + local.start()].count("\n") + 1
                        errors.append(
                            "%s:%d: переменная %r затеняет %s.%s (SHADOWED_VARIABLE_BASE_CLASS)"
                            % (rel, line, local_name, native, local_name))
                    elif local_name in members:
                        line = code[: body_start + local.start()].count("\n") + 1
                        errors.append(
                            "%s:%d: переменная %r затеняет поле класса (SHADOWED_VARIABLE)"
                            % (rel, line, local_name))
    return errors


def check_enum_assignments():
    """Значение enum'а нельзя брать из нетипизированного массива или int-поля.

    Godot 4 предупреждает «Integer used when an enum value is expected»
    (INT_AS_ENUM_WITHOUT_CAST): элемент `Array` — это Variant, и присваивание
    такого элемента в поле-enum теряет тип. Помогает явная локальная
    переменная с типом enum.
    """
    errors = []
    # имена полей-enum проекта: <ресурс>.<поле> встречается как .field = ...;
    enum_fields = set()
    for base, _dirs, names in os.walk(ROOT):
        if os.sep + ".git" in base or os.sep + "tools" in base:
            continue
        for name in names:
            if not name.endswith(".gd"):
                continue
            with open(os.path.join(base, name), encoding="utf-8") as handle:
                code = handle.read()
            for match in re.finditer(r"^enum\s+\w+\s*\{([^}]*)\}", code, re.M | re.S):
                members = re.findall(r"(\w+)\s*(?:=|,|$)", match.group(1))
                if members:
                    enum_fields.add(match.group(1))
    pattern = re.compile(
        r"^\s*[\w.\[\]()]+\.(\w+)\s*=\s*\[[^\]]*\]\s*\[", re.M)
    for base, _dirs, names in os.walk(ROOT):
        if os.sep + ".git" in base or os.sep + "tools" in base:
            continue
        for name in names:
            if not name.endswith(".gd"):
                continue
            path = os.path.join(base, name)
            with open(path, encoding="utf-8") as handle:
                code = handle.read()
            for match in pattern.finditer(code):
                line = code[: match.start()].count("\n") + 1
                errors.append(
                    "%s:%d: значение enum'а берётся прямо из Array — нужна "
                    "локальная переменная с типом enum (INT_AS_ENUM_WITHOUT_CAST)"
                    % (os.path.relpath(path, ROOT), line)
                )
    return errors


# Кузов машины в координатах модели: половина ширины и высота. Клуб пыли,
# который на пике жизни выходит за эти пределы, рождается под аркой и читается
# как «пыль сквозь кузов» (камера видит центр билборда ближе к себе, чем
# боковину). Значения — из scenes/rally_car.tscn (меши Mitsubishi_Body*).
BODY_HALF_WIDTH = 1.22
BODY_HEIGHT = 1.70
# Насколько клуб может быть крупнее кузова, прежде чем это станет артефактом.
PUFF_BUDGET = 1.9


def _tres_value(path, key, default):
    pattern = re.compile(r"^%s\s*=\s*([^\n#]+)" % re.escape(key), re.M)
    with open(os.path.join(ROOT, path), encoding="utf-8") as handle:
        match = pattern.search(handle.read())
    if not match:
        return default
    raw = match.group(1).strip()
    try:
        return float(raw)
    except ValueError:
        return default


def _gd_value(path, key, default):
    pattern = re.compile(
        r"^@export[^\n]*\bvar\s+%s\s*:\s*float\s*=\s*([-\d.]+)" % re.escape(key), re.M)
    with open(os.path.join(ROOT, path), encoding="utf-8") as handle:
        match = pattern.search(handle.read())
    if not match:
        return default
    try:
        return float(match.group(1))
    except ValueError:
        return default


def check_puff_size():
    """Клуб пыли не должен быть крупнее машины.

    Размер на пике жизни: сторона квада (foam_size × 2) × scale_max ×
    foam_growth × particle_scale конкретного покрытия. При 0.26/1.85/3.4/1.7
    это было 5.6 м — длиннее всей машины, и пыль «проходила сквозь кузов».
    """
    defaults = "scripts/data/rally_fx_profile.gd"
    foam_size = _tres_value("data/stage/default_fx_profile.tres", "foam_size",
                            _gd_value(defaults, "foam_size", 0.165))
    growth = _tres_value("data/stage/default_fx_profile.tres", "foam_growth",
                         _gd_value(defaults, "foam_growth", 2.4))
    scale_max = _tres_value("data/stage/default_fx_profile.tres", "foam_scale_max",
                            _gd_value(defaults, "foam_scale_max", 1.35))
    errors = []
    budget = BODY_HEIGHT * PUFF_BUDGET
    with open(os.path.join(ROOT, "data/stage/default_fx_profile.tres"), encoding="utf-8") as handle:
        lines = handle.read().split("\n")
    scales = []
    for index, line in enumerate(lines):
        stripped = line.strip()
        if stripped.startswith("particle_scale"):
            try:
                scales.append((index + 1, float(stripped.split("=")[1])))
            except (IndexError, ValueError):
                continue
    if not scales:
        scales = [(0, 1.0)]
    for line_number, particle_scale in scales:
        peak = foam_size * 2.0 * scale_max * growth * particle_scale
        if peak > budget:
            errors.append(
                "data/stage/default_fx_profile.tres:%d: клуб пыли %.2f м на пике "
                "(бюджет %.2f м) — крупнее машины, будет виден сквозь кузов"
                % (line_number, peak, budget)
            )
    dust_radius = _tres_value("data/stage/default_fx_profile.tres", "dust_radius",
                              _gd_value(defaults, "dust_radius", 0.21))
    dust_growth = _tres_value("data/stage/default_fx_profile.tres", "dust_growth",
                              _gd_value(defaults, "dust_growth", 2.55))
    dust_scale_max = _tres_value("data/stage/default_fx_profile.tres", "dust_scale_max",
                                 _gd_value(defaults, "dust_scale_max", 1.45))
    dust_peak = dust_radius * 2.0 * dust_scale_max * dust_growth
    if dust_peak > budget:
        errors.append(
            "data/stage/default_fx_profile.tres: шлейф за кормой %.2f м на пике "
            "(бюджет %.2f м) — крупнее машины, будет протыкать кузов"
            % (dust_peak, budget)
        )
    return errors


def check_gdscript_strict():
    """Две ошибки, которые gdparse пропускает, а движок — нет."""
    errors = []
    for base, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in (".git", ".godot", "__pycache__")]
        for name in files:
            if not name.endswith(".gd"):
                continue
            path = os.path.join(base, name)
            rel = os.path.relpath(path, ROOT)
            with open(path, encoding="utf-8") as handle:
                lines = handle.read().splitlines()
            errors.extend(_static_calls_nonstatic(rel, lines))
            errors.extend(_infer_from_variant(rel, lines))
            errors.extend(_infer_from_untyped(rel, lines))
            errors.extend(_infer_dynamic_arithmetic(rel, lines))
            errors.extend(_wrong_base_globals(rel, lines))
            errors.extend(_duplicate_locals(rel, lines))
            with open(path, encoding="utf-8") as handle:
                source = handle.read()
            errors.extend(_typed_from_nil(rel, source))
            errors.extend(_object_get_arity(rel, source))
    return errors


## Типы, которые в Godot 4 НЕ принимают null. Присваивание Nil такому
## объявлению — ошибка рантайма: «Trying to assign value of type 'Nil' to a
## variable of type 'Dictionary'». Источник Nil почти всегда один и тот же:
## Dictionary.get(ключ) без значения по умолчанию (и Array.pop_*()).
NON_NULL_TYPES = (
    "Dictionary", "Array", "String", "StringName", "NodePath", "Callable",
    "Signal", "int", "float", "bool",
    "Vector2", "Vector2i", "Vector3", "Vector3i", "Vector4", "Rect2", "Rect2i",
    "AABB", "Basis", "Transform2D", "Transform3D", "Quaternion", "Color",
    "PackedByteArray", "PackedInt32Array", "PackedInt64Array",
    "PackedFloat32Array", "PackedFloat64Array", "PackedStringArray",
    "PackedVector2Array", "PackedVector3Array", "PackedVector4Array",
    "PackedColorArray",
)


def _statement_rhs(text, start):
    """Выражение от `start` до конца инструкции: скобки и строки учитываются."""
    depth = 0
    index = start
    quote = ""
    while index < len(text):
        char = text[index]
        if quote:
            if char == "\\":
                index += 2
                continue
            if char == quote:
                quote = ""
        elif char in "\"'":
            quote = char
        elif char in "([{":
            depth += 1
        elif char in ")]}":
            depth -= 1
        elif char == "\n" and depth <= 0:
            break
        index += 1
    return text[start:index]


def _call_commas(text, start):
    """Сколько запятых верхнего уровня в вызове и где он закрывается.

    `start` — индекс сразу после открывающей скобки. Строки и вложенные
    скобки учитываются: `f("a,b", g(1, 2))` — ноль запятых верхнего уровня.
    """
    depth = 1
    index = start
    commas = 0
    quote = ""
    while index < len(text) and depth > 0:
        char = text[index]
        if quote:
            if char == "\\":
                index += 2
                continue
            if char == quote:
                quote = ""
        elif char in "\"'":
            quote = char
        elif char in "([{":
            depth += 1
        elif char in ")]}":
            depth -= 1
        elif char == "," and depth == 1:
            commas += 1
        index += 1
    return commas, index


## Типы, у которых .get() принимает ДВА аргумента. У всех остальных (Object,
## Resource, RefCounted, узлы, скрипты) Object.get() берёт только имя свойства.
DICTIONARY_LIKE_TYPES = ("Dictionary", "Variant")


def _object_get_arity(rel, text):
    """`.get(ключ, дефолт)` на объекте — ошибка парсинга, а не Nil.

    Object.get(property) в Godot 4 принимает РОВНО один аргумент, а
    Dictionary.get(key, default) — два. Перепутать легко: «добавил дефолт,
    чтобы не было Nil» превращается в «Parse Error: Too many arguments for
    get() call. Expected at most 1 but received 2», и скрипт не грузится
    целиком — каскадом падают все, кто его прелоадит.

    Типы собираются ПО ФУНКЦИЯМ: одно и то же имя (`entry`, `a`, `b`) в
    соседних функциях бывает разного типа, и общая таблица на файл даёт
    ложные срабатывания.
    """
    errors = []
    lines = text.split("\n")

    def base_type(name):
        return name.split("[")[0]

    def remember(table, name, type_name):
        type_name = base_type(type_name)
        if name in table and table[name] != type_name:
            table[name] = None  # одно имя с разными типами — не гадаем
        else:
            table[name] = type_name

    def collect(table, chunk):
        for match in re.finditer(
            r"(?:@export[^\n]*?\s)?var\s+(\w+)\s*:\s*([A-Za-z_]\w*(?:\[[^\]]*\])?)",
            chunk,
        ):
            remember(table, match.group(1), match.group(2))
        for match in re.finditer(r"for\s+(\w+)\s*:\s*([A-Za-z_]\w*)\s+in\s", chunk):
            remember(table, match.group(1), match.group(2))

    def collect_params(table, signature):
        """Параметры функции: `func f(setup: PropType, cfg: Resource)`."""
        inner = re.search(r"\bfunc\s+\w+\s*\((.*)\)", signature, re.S)
        if inner is None:
            return
        for part in inner.group(1).split(","):
            param = re.match(r"\s*(\w+)\s*:\s*([A-Za-z_]\w*)", part)
            if param:
                remember(table, param.group(1), param.group(2))

    file_scope = {}
    spans = []  # (первая строка тела, последняя строка тела, таблица имён)
    head = re.compile(r"^(\t*)(?:static )?func (\w+)\(")
    index = 0
    # Члены класса — только строки нулевого отступа: собирать «всё, что вне
    # найденных функций» нельзя, многострочные подписи дают ложные типы.
    outside = [i for i, line in enumerate(lines) if re.match(r"^(?:@export\b.*?\s)?var\s+\w+\s*:", line)]
    while index < len(lines):
        match = head.match(lines[index])
        if not match:
            index += 1
            continue
        indent = len(match.group(1))
        params = {}
        # Подпись бывает многострочной: сначала находим закрывающую скобку,
        # и только потом считаем тело — иначе тело начинается с «) -> void:».
        sig_end = index
        while sig_end + 1 < len(lines) and ")" not in lines[sig_end]:
            sig_end += 1
        collect_params(params, "\n".join(lines[index:sig_end + 1]))
        body_end = sig_end + 1
        while body_end < len(lines):
            line = lines[body_end]
            if line.strip() and not line.startswith("\t" * (indent + 1)):
                break
            body_end += 1
        chunk = "\n".join(lines[index + 1:body_end])
        collect(params, chunk)
        spans.append((index, body_end, params))
        index = body_end
    collect(file_scope, "\n".join(lines[i] for i in outside))

    for match in re.finditer(r"(?<![\w.\"])(\w+)\s*\.\s*get\(", text):
        receiver = match.group(1)
        line = text.count("\n", 0, match.start())
        table = file_scope
        for first, last, params in spans:
            if first <= line <= last:
                table = params
                break
        type_name = table.get(receiver)
        if type_name is None:
            type_name = file_scope.get(receiver)
        if type_name is None or type_name in DICTIONARY_LIKE_TYPES:
            continue
        commas, _end = _call_commas(text, match.end())
        if commas < 1:
            continue
        errors.append(
            "%s:%d: %s — это %s, у Object.get() один аргумент; дефолт есть "
            "только у Dictionary.get()" % (rel, line + 1, receiver, type_name)
        )
    return errors


def _get_without_default(rhs):
    """Присваивается ли РЕЗУЛЬТАТ .get(...) без второго аргумента (то есть Nil).

    Опасна только прямая передача: `var x: T = d.get(k)`. Если результат
    заворачивают в вызов (`bool(d.get(k))`, `int(...)`), продолжают цепочкой
    (`.size()`) или прикрывают тернарником, Nil до переменной не доходит —
    такие строки не трогаем, иначе чек ругается на рабочий код.
    """
    for match in re.finditer(r"\.get\(", rhs):
        depth = 1
        index = match.end()
        commas = 0
        quote = ""
        while index < len(rhs) and depth > 0:
            char = rhs[index]
            if quote:
                if char == quote:
                    quote = ""
            elif char in "\"'":
                quote = char
            elif char in "([{":
                depth += 1
            elif char in ")]}":
                depth -= 1
            elif char == "," and depth == 1:
                commas += 1
            index += 1
        if commas > 0:
            continue
        tail = rhs[index:].strip()
        if tail and not tail.startswith("as "):
            continue
        return True
    return False


def _typed_from_nil(rel, text):
    """`var x: Dictionary = d.get(k)` — Nil в не-nullable тип.

    Dictionary/Array/int/Vector* в Godot 4 null не принимают, и падение
    случается в рантайме, уже после загрузки: поле, таблица или очередь
    остаются пустыми, а игра останавливается с «assign Nil to Dictionary».
    gdparse такое пропускает.
    """
    errors = []
    pattern = re.compile(
        r"^[ \t]*var\s+(\w+)\s*:\s*([A-Za-z_]\w*(?:\[[^\]]*\])?)\s*=\s*",
        re.M,
    )
    for match in pattern.finditer(text):
        type_name = match.group(2).split("[")[0]
        if type_name not in NON_NULL_TYPES:
            continue
        rhs = _statement_rhs(text, match.end())
        # `A.get(k) if c else B` — ветку прикрывает само условие; `int(x.get(k))`
        # — значение заворачивают в преобразование, Nil до переменной не дойдёт.
        if re.search(r"\bif\b.+\belse\b", rhs):
            continue
        if re.match(r"^[A-Za-z_]\w*\(", rhs.strip()):
            continue
        if not _get_without_default(rhs):
            continue
        line = text.count("\n", 0, match.start()) + 1
        errors.append(
            "%s:%d: %s = .get() даёт Nil в не-nullable тип — у Dictionary это "
            ".get(ключ, значение), у Object/Resource дефолта нет: берите "
            "Variant и проверяйте через is" % (rel, line, match.group(1))
        )
    return errors


def _static_calls_nonstatic(rel, lines):
    """static func не имеет self: вызов обычного метода — ошибка компиляции."""
    text = "\n".join(lines)
    instance_methods = set(re.findall(r"^func (\w+)\(", text, re.M))
    if not instance_methods:
        return []
    errors = []
    index = 0
    while index < len(lines):
        head = re.match(r"static func (\w+)\(", lines[index])
        if not head:
            index += 1
            continue
        fname = head.group(1)
        body_end = index + 1
        while body_end < len(lines) and not re.match(
            r"^(static )?func ", lines[body_end]
        ):
            body_end += 1
        for lineno in range(index + 1, body_end):
            code = lines[lineno].split("#", 1)[0]
            for call in re.findall(r"(?<![\w.\"])([A-Za-z_]\w*)\(", code):
                if call in instance_methods:
                    errors.append(
                        "%s:%d: static %s() зовёт нестатический %s()"
                        % (rel, lineno + 1, fname, call)
                    )
        index = body_end
    return errors


def _infer_from_variant(rel, lines):
    """`var x := ... if c else null` и `var x := obj.get(k)` не выводят тип."""
    errors = []
    for lineno, line in enumerate(lines, 1):
        code = line.split("#", 1)[0]
        match = re.match(r"\s*var \w+ := (.+)$", code)
        if not match:
            continue
        rhs = match.group(1).strip()
        if re.search(r"\belse\s+null\b", rhs):
            errors.append(
                "%s:%d: := из тернарника с null — укажите тип явно" % (rel, lineno)
            )
        elif re.search(r"\.get\([^()]*\)\s*$", rhs) and " as " not in rhs:
            errors.append(
                "%s:%d: := из .get() без приведения — тип не выводится" % (rel, lineno)
            )
    return errors


def _infer_from_untyped(rel, lines):
    """`var x := имя.поле` не выводит тип, если имя точно Variant.

    Обычное `var name = …` выводит тип из выражения молча, а при выражении без
    известного типа остаётся Variant. Проверяем только заведомо Variant-случаи,
    чтобы не ловить ложные срабатывания: `= null`, пустое `var имя` и
    `= значение.get()/call()/callv()` (эти методы всегда возвращают Variant).
    Имена, объявленные где-то в файле с типом, не считаем — консервативно.
    """
    untyped = set()
    typed = set()
    decls = []
    for lineno, line in enumerate(lines, 1):
        code = line.split("#", 1)[0]
        hit = re.match(r"^\s*var (\w+)\s*:\s*[\w.]", code)
        if hit:
            typed.add(hit.group(1))
            continue
        hit = re.match(r"^\s*var (\w+)\s*=(?!=)\s*(.*)$", code)
        if hit:
            decls.append((lineno, hit.group(1), hit.group(2).strip()))
            continue
        hit = re.match(r"^\s*var (\w+)\s*$", code)
        if hit:
            decls.append((lineno, hit.group(1), None))
    for param in re.findall(r"[(,]\s*(\w+)\s*:\s*[\w.]+", "\n".join(lines)):
        typed.add(param)

    variant_methods = ("get", "call", "callv")
    seeded = set()
    for _lineno, name, rhs in decls:
        if rhs is None or rhs == "null":
            seeded.add(name)
        elif rhs in ("true", "false") or re.match(r"^-?\d", rhs):
            # Литерал: тип известен, но читать поле у Variant всё равно нельзя —
            # оставляем такие имена вне seeds (ложных срабатываний не даём).
            pass
        elif not re.match(r"^\w+\s*\(", rhs):
            for method in variant_methods:
                if re.match(r"^\w+\s*\.\s*%s\s*\(" % method, rhs):
                    seeded.add(name)
    # Размножение: `var a = b` при b из seeds — a тоже Variant.
    for _ in range(len(decls)):
        for _lineno, name, rhs in decls:
            if name in seeded:
                continue
            hit = re.match(r"^(\w+)\b", rhs) if rhs else None
            if hit and (hit.group(1) in seeded or hit.group(1) == "null"):
                seeded.add(name)
    seeded -= typed
    if not seeded:
        return []

    errors = []
    for lineno, line in enumerate(lines, 1):
        code = line.split("#", 1)[0]
        hit = re.match(r"^\s*var (\w+) := (.+)$", code)
        if not hit:
            continue
        rhs = hit.group(2).strip()
        if re.search(r"\.get\s*\([^()]*\)\s*$", rhs):
            continue  # этот случай уже ловит _infer_from_variant
        start = re.match(r"^(\w+)\s*(\.|$)", rhs)
        if start and start.group(1) in seeded:
            errors.append(
                "%s:%d: := из %s — он объявлен без типа (Variant), укажите тип явно"
                % (rel, lineno, start.group(1))
            )
    return errors


def _infer_dynamic_arithmetic(rel, lines):
    """Mixed arithmetic still becomes Variant when ONE operand is dynamic.

    A typed left operand does not rescue `float(section.get(...)) - studio.foo()`
    when `studio` is an untyped function parameter. gdparse cannot catch this.
    Explicit variable annotations and explicit casts around dynamic accesses
    are safe. Limit this check to untyped parameters to avoid guessing classes.
    """
    errors = []
    params = set()
    header = ""
    for lineno, line in enumerate(lines, 1):
        code = line.split("#", 1)[0]
        if re.match(r"^(?:static )?func ", code):
            header = code
            params = set()
        elif header and ")" not in header:
            header += code
        if header and ")" in header:
            args = header.split("(", 1)[1].split(")", 1)[0]
            for arg in args.split(","):
                name = re.match(r"^\s*(\w+)\s*(?:=|$)", arg)
                if name:
                    params.add(name.group(1))
            header = ""
        hit = re.match(r"\s*var \w+ := (.+)$", code)
        if not hit or not params:
            continue
        rhs = hit.group(1)
        if rhs.startswith(('"', "'")):
            continue  # String formatting has a known String result.
        # Mask complete cast calls, including nested .get()/method arguments.
        for cast in reversed(list(re.finditer(r"\b(?:float|int|bool|String|Vector2|Vector3|Color|Rect2|AABB|Basis|Transform3D|Quaternion)\(", rhs))):
            depth = 1
            end = cast.end()
            while end < len(rhs) and depth:
                depth += (rhs[end] == "(") - (rhs[end] == ")")
                end += 1
            if depth == 0:
                rhs = rhs[:cast.start()] + "0" + rhs[end:]
        if not re.search(r"[+*/%]|\s-\s", rhs):
            continue
        for param in sorted(params):
            if re.search(r"\b" + re.escape(param) + r"\s*\.", rhs):
                errors.append("%s:%d: := arithmetic with untyped parameter %s; annotate the result or cast the operand" % (rel, lineno, param))
                break
    return errors


# Члены @GlobalScope-перечислений не живут на классах: Basis.EULER_ORDER_* —
# ошибка компиляции («Cannot find member … in base Basis»). EulerOrder
# доступен как глобальная константа EULER_ORDER_YXZ без префикса.
WRONG_BASE_GLOBALS = {
    "Basis": {"EULER_ORDER_": "EulerOrder"},
}
# Идентификаторов, которых нет в Godot 4.7 (сверено с doc/classes/@GlobalScope.xml),
# в коде быть не должно.
MISSING_GLOBALS = {
    "MOUSE_BUTTON_MASK_NONE": "0 (у MouseButtonMask нет члена «none», пустая маска — это 0)",
}


def _wrong_base_globals(rel, lines):
    errors = []
    for lineno, line in enumerate(lines, 1):
        code = line.split("#", 1)[0]
        for base, enums in WRONG_BASE_GLOBALS.items():
            for prefix, enum_name in enums.items():
                for hit in re.finditer(r"\b%s\s*\.\s*(%s\w+)" % (base, prefix), code):
                    errors.append(
                        "%s:%d: %s.%s — %s живёт в @GlobalScope, пишите «%s»"
                        % (rel, lineno, base, hit.group(1), enum_name, hit.group(1))
                    )
        for name, hint in MISSING_GLOBALS.items():
            if re.search(r"\b%s\b" % name, code):
                errors.append(
                    "%s:%d: %s не существует в Godot 4.7 — используйте %s"
                    % (rel, lineno, name, hint)
                )
    return errors


# ---------------------------------------------------------------- VR-меню
# Игровое меню в шлеме: панель, четыре экрана (main → garage → track → start),
# ресурс настроек и связка с ригом. Всё сверяется по тексту сцен и скриптов.

VR_MENU_DIR = "scripts/vr/vr_menu"
VR_MENU_SCENES = "scenes/vr/menu"
VR_MENU_SETTINGS_SCRIPT = "scripts/data/vr_menu_settings.gd"
VR_MENU_SETTINGS_RES = "data/vr/default_vr_menu.tres"
VR_MENU_BASE = "scripts/vr/vr_menu/vr_menu_screen.gd"
VR_MENU_PANEL_SCRIPT = "scripts/vr/vr_menu/vr_menu_panel.gd"
VR_MENU_PANEL_SCENE = "scenes/vr/menu/vr_menu_panel.tscn"
VR_RIG_SCENE = "scenes/vr/vr_driver_rig.tscn"
VR_MODE_SCRIPT = "scripts/vr_mode.gd"
GAME_STATE_SCRIPT = "scripts/game_state.gd"
VR_MENU_SCREENS = ("main", "garage", "track", "start")

NODE_HEADER = re.compile(r'^\[node\s+name="([^"]+)"(.*)\]\s*$')
PARENT_ATTR = re.compile(r'\bparent="([^"]*)"')
ONREADY_PATH = re.compile(r'@onready\s+var\s+\w+\s*:\s*[\w.]+\s*=\s*\$([\w/]+)')
GAME_CALL = re.compile(r'\b(?:_game_call|game_call)\(\s*"(\w+)"')
# Экраны передают имена методов строками (_step.bind("select_track", …)).
GAME_METHOD_LITERAL = re.compile(r'"((?:select|get)_\w+|\w+_count|start_race|restart_race|goto_menu|clear_marathon)"')
SETTINGS_DECL = re.compile(r'^(?:@export\w*(?:\([^)]*\))?\s+)?(?:var|const|func)\s+(\w+)', re.M)
SETTINGS_USE = re.compile(r'\b(?:settings|_cfg|menu_settings)\.(\w+)')
GAME_FUNC = re.compile(r'^func\s+(\w+)\s*\(', re.M)


def _read_optional(rel):
    path = os.path.join(ROOT, rel)
    if not os.path.isfile(path):
        return None
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def _scene_node_paths(text):
    """Пути узлов сцены относительно корня: «.», «Column», «Column/LobbyBox», …"""
    paths = {}
    for line in text.split("\n"):
        hit = NODE_HEADER.match(line.strip())
        if not hit:
            continue
        name, attrs = hit.group(1), hit.group(2)
        parent = PARENT_ATTR.search(attrs)
        if parent is None:
            full = "."
        elif parent.group(1) == ".":
            full = name
        else:
            full = parent.group(1) + "/" + name
        paths[full] = attrs
    return paths


def _tscn_root_type(text):
    for line in text.split("\n"):
        hit = NODE_HEADER.match(line.strip())
        if hit:
            kind = re.search(r'\btype="([^"]+)"', hit.group(2))
            return kind.group(1) if kind else ""
    return ""


def check_vr_menu():
    """Игровое меню в шлеме: файлы, узлы экранов, связка с ригом и RallyGame."""
    errors = []
    required = [
        VR_MENU_SETTINGS_SCRIPT, VR_MENU_SETTINGS_RES, VR_MENU_BASE,
        VR_MENU_PANEL_SCRIPT, VR_MENU_PANEL_SCENE, VR_RIG_SCENE,
    ]
    for screen in VR_MENU_SCREENS:
        required.append("%s/vr_screen_%s.gd" % (VR_MENU_DIR, screen))
        required.append("%s/vr_screen_%s.tscn" % (VR_MENU_SCENES, screen))
    for rel in required:
        if _read_optional(rel) is None:
            errors.append("%s: нет файла VR-меню" % rel)
    if errors:
        return errors

    # Ресурс настроек: скрипт и путь по умолчанию должны совпадать с кодом.
    res_text = _read_optional(VR_MENU_SETTINGS_RES)
    if VR_MENU_SETTINGS_SCRIPT.split("/")[-1] not in res_text:
        errors.append("%s: скрипт ресурса не %s" % (VR_MENU_SETTINGS_RES, VR_MENU_SETTINGS_SCRIPT))
    settings_src = _read_optional(VR_MENU_SETTINGS_SCRIPT)
    declared = set(SETTINGS_DECL.findall(settings_src))
    if not re.search(r'^const DEFAULT_PATH\s*:?=\s*"res://%s"' % re.escape(VR_MENU_SETTINGS_RES), settings_src, re.M):
        errors.append("%s: DEFAULT_PATH не указывает на %s" % (VR_MENU_SETTINGS_SCRIPT, VR_MENU_SETTINGS_RES))

    # Экраны: скрипт наследует базу, узлы из @onready есть в своей сцене.
    for screen in VR_MENU_SCREENS:
        script_rel = "%s/vr_screen_%s.gd" % (VR_MENU_DIR, screen)
        scene_rel = "%s/vr_screen_%s.tscn" % (VR_MENU_SCENES, screen)
        script = _read_optional(script_rel)
        scene = _read_optional(scene_rel)
        if 'extends "res://%s"' % VR_MENU_BASE not in script:
            errors.append("%s: экран должен наследовать %s" % (script_rel, VR_MENU_BASE))
        if _tscn_root_type(scene) != "Control":
            errors.append("%s: корень экрана — Control" % scene_rel)
        nodes = _scene_node_paths(scene)
        for node_path in ONREADY_PATH.findall(script):
            if node_path not in nodes:
                errors.append("%s: нет узла %s в %s" % (script_rel, node_path, scene_rel))
        for used in set(SETTINGS_USE.findall(script)):
            if used not in declared:
                errors.append("%s: поля %s нет в %s" % (script_rel, used, VR_MENU_SETTINGS_SCRIPT))

    # Все экраны VR-меню и панель используют только существующие методы RallyGame.
    game_src = _read_optional(GAME_STATE_SCRIPT)
    game_funcs = set(GAME_FUNC.findall(game_src))
    for screen in VR_MENU_SCREENS:
        script_rel = "%s/vr_screen_%s.gd" % (VR_MENU_DIR, screen)
        screen_src = _read_optional(script_rel)
        for method in set(GAME_CALL.findall(screen_src)) | set(GAME_METHOD_LITERAL.findall(screen_src)):
            if method not in game_funcs:
                errors.append("%s: RallyGame.%s() не объявлена в %s" % (script_rel, method, GAME_STATE_SCRIPT))
    panel_src = _read_optional(VR_MENU_PANEL_SCRIPT)
    for method in set(GAME_CALL.findall(panel_src)) | set(GAME_METHOD_LITERAL.findall(panel_src)):
        if method not in game_funcs:
            errors.append("%s: RallyGame.%s() не объявлена в %s" % (VR_MENU_PANEL_SCRIPT, method, GAME_STATE_SCRIPT))
    for used in set(SETTINGS_USE.findall(panel_src)):
        if used not in declared:
            errors.append("%s: поля %s нет в %s" % (VR_MENU_PANEL_SCRIPT, used, VR_MENU_SETTINGS_SCRIPT))

    # Панель: квад и SubViewport, четыре экрана в инспекторе ведут на свои сцены.
    panel_scene = _read_optional(VR_MENU_PANEL_SCENE)
    panel_nodes = _scene_node_paths(panel_scene)
    if 'type="MeshInstance3D"' not in panel_nodes.get("Quad", ""):
        errors.append("%s: нет узла Quad (MeshInstance3D)" % VR_MENU_PANEL_SCENE)
    if 'type="SubViewport"' not in panel_scene or "Screen" not in panel_nodes:
        errors.append("%s: нет узла Screen (SubViewport)" % VR_MENU_PANEL_SCENE)
    if VR_MENU_PANEL_SCRIPT.split("/")[-1] not in panel_scene:
        errors.append("%s: корень не несёт %s" % (VR_MENU_PANEL_SCENE, VR_MENU_PANEL_SCRIPT))
    for screen in VR_MENU_SCREENS:
        export = "%s_screen" % screen
        screen_scene = "res://%s/vr_screen_%s.tscn" % (VR_MENU_SCENES, screen)
        if not re.search(r'^%s = ExtResource\("[^"]+"\)' % export, panel_scene, re.M):
            errors.append("%s: поле %s не назначено" % (VR_MENU_PANEL_SCENE, export))
        elif screen_scene not in panel_scene:
            errors.append("%s: поле %s ведёт не на %s" % (VR_MENU_PANEL_SCENE, export, screen_scene))
    # Каждая сцена экрана тянет свой скрипт — иначе экран не найдёт базу и узлы.
    for screen in VR_MENU_SCREENS:
        if "vr_screen_%s.gd" % screen not in (_read_optional("%s/vr_screen_%s.tscn" % (VR_MENU_SCENES, screen)) or ""):
            errors.append("%s/vr_screen_%s.tscn: нет скрипта vr_screen_%s.gd" % (VR_MENU_SCENES, screen, screen))

    # Риг: панель едет под головой, луч есть у обоих контроллеров.
    rig = _read_optional(VR_RIG_SCENE)
    if 'name="MenuPanel" parent="HeadMount/Headset"' not in rig or "vr_menu_panel.tscn" not in rig:
        errors.append("%s: MenuPanel должен стоять под HeadMount/Headset и быть инстансом %s"
                      % (VR_RIG_SCENE, VR_MENU_PANEL_SCENE))
    for hand in ("Left", "Right"):
        if 'name="Pointer" type="MeshInstance3D" parent="%s"' % hand not in rig:
            errors.append("%s: у контроллера %s нет луча Pointer" % (VR_RIG_SCENE, hand))

    # VR-режим: кнопка меню больше не ставит паузу напрямую — ею владеет панель.
    vr_src = _read_optional(VR_MODE_SCRIPT)
    if '_set_action(&"pause"' in vr_src:
        errors.append("%s: кнопка меню не должна ставить паузу напрямую — её ведёт меню в шлеме" % VR_MODE_SCRIPT)
    if "menu.bind_controllers(" not in vr_src:
        errors.append("%s: меню не получает контроллеры (bind_controllers)" % VR_MODE_SCRIPT)
    return errors


def main():
    errors = (
        check_pulpits()
        + check_resources()
        + check_constructors()
        + check_fx_profiles()
        + check_shader_arrays()
        + check_shader_builtins()
        + check_shader_code_pairs()
        + check_settings_consumers()
        + check_showcase_uniforms()
        + check_material_props()
        + check_shadowed_names()
        + check_enum_assignments()
        + check_puff_size()
        + check_gdscript_strict()
        + check_vr_menu()
    )
    if errors:
        for item in errors:
            print(item)
        print("ИТОГО проблем: %d" % len(errors))
        return 1
    print("Всё чисто: поля и ссылки сходятся.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
