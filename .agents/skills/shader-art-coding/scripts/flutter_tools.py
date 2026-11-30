"""Flutter runtime-effect adapter. No SDK, browser, third-party module or network required.

This is a deliberately small source adapter, not a GLSL compiler. The real Flutter
compiler and target-device rendering remain necessary before shipping an effect.
"""

from __future__ import annotations

import json
import re
from pathlib import Path


class FlutterPortError(ValueError):
    """An input needs an explicit port instead of a silently altered rendering contract."""


BASE_UNIFORMS = (("vec2", "uSize"), ("float", "uTime"), ("float", "uFrame"), ("vec4", "uMouse"))
WIDTHS = {"float": 1, "vec2": 2, "vec3": 3, "vec4": 4}
UNIFORM_RE = re.compile(r"\buniform\s+(?:(?:lowp|mediump|highp)\s+)?(\w+)\s+(\w+)\s*;")
IDENTIFIER_RE = re.compile(r"[A-Za-z_]\w*\Z")
INTEGER_RE = re.compile(r"[+-]?(?:0|[1-9][0-9]*)\Z")
FLOAT_LITERAL = r"[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?"
RAW_DATA_RE = re.compile(r"(?m)^\s*//\s*@shader-kind\s+raw-data\b")


def code_only(source: str) -> str:
    return re.sub(r"/\*.*?\*/|//[^\n]*", " ", source, flags=re.S)


def mask_comments(source: str) -> str:
    # Keep offsets so examples in comments cannot become insertion points.
    return re.sub(r"/\*.*?\*/|//[^\n]*",
                  lambda match: "".join("\n" if char == "\n" else " " for char in match[0]),
                  source, flags=re.S)


def backend_condition(expression: str) -> bool:
    return bool(re.search(r"\b(?:IMPELLER_|SK_|GL_|__)[A-Za-z0-9_]*\b", expression))


def _integer(value: str) -> int:
    if not INTEGER_RE.fullmatch(value) or len(value.lstrip("+-")) > 10:
        raise FlutterPortError(f"Scene conditions require decimal integer literals: {value!r}")
    result = int(value)
    if abs(result) > 2147483647:
        raise FlutterPortError("Scene condition literals must be between -2147483647 and 2147483647")
    return result


def _macro_value(name: str, defines: dict[str, str], seen: frozenset[str] = frozenset()) -> int:
    if name in seen:
        raise FlutterPortError(f"Recursive preprocessor macro: {name}")
    if len(seen) >= 32:
        raise FlutterPortError("Preprocessor macro alias chain is too long")
    if backend_condition(name):
        raise FlutterPortError(f"Backend macro {name} requires a native Flutter .frag entry point")
    if name not in defines:
        return 0
    replacement = defines[name].strip()
    while replacement.startswith("(") and replacement.endswith(")"):
        replacement = replacement[1:-1].strip()
    if INTEGER_RE.fullmatch(replacement):
        return _integer(replacement)
    if IDENTIFIER_RE.fullmatch(replacement):
        return _macro_value(replacement, defines, seen | {name})
    raise FlutterPortError(f"Condition macro {name} must be a decimal integer or integer alias; "
                           "use defined(NAME) for an empty flag, or a native .frag for expressions/function macros")


def _condition(expression: str, defines: dict[str, str]) -> int:
    """A small CPP-compatible subset: integer atoms, !, one comparison, &&, || and parentheses.

    Arithmetic, bitwise operators and chained comparisons are rejected. In particular,
    this never substitutes Python precedence, division or remainder semantics for GLSL.
    """
    if backend_condition(expression):
        raise FlutterPortError("Backend conditionals require a native Flutter .frag entry point")
    tokens = re.findall(r"[A-Za-z_]\w*|[0-9]+|&&|\|\||==|!=|<=|>=|\+\+|--|[()!<>+-]|\S", expression)
    if not tokens or len(tokens) > 200:
        raise FlutterPortError("Empty or overly complex scene preprocessor condition")
    position = 0
    comparisons = {"==", "!=", "<", "<=", ">", ">="}

    def take(token: str) -> bool:
        nonlocal position
        if position < len(tokens) and tokens[position] == token:
            position += 1
            return True
        return False

    def unary() -> int:
        nonlocal position
        if take("!"):
            return int(not unary())
        if take("+"):
            return unary()
        if take("-"):
            return -unary()
        if take("("):
            result = logical_or()
            if not take(")"):
                raise FlutterPortError("Unbalanced scene condition parentheses")
            return result
        if take("defined"):
            parenthesized = take("(")
            if position >= len(tokens) or not IDENTIFIER_RE.fullmatch(tokens[position]):
                raise FlutterPortError("defined requires one macro name")
            name = tokens[position]
            position += 1
            if parenthesized and not take(")"):
                raise FlutterPortError("defined requires one macro name")
            return int(name in defines)
        if position >= len(tokens):
            raise FlutterPortError("Missing operand in scene condition")
        token = tokens[position]
        position += 1
        if IDENTIFIER_RE.fullmatch(token):
            return _macro_value(token, defines)
        return _integer(token)

    def comparison() -> int:
        nonlocal position
        left = unary()
        if position < len(tokens) and tokens[position] in comparisons:
            operator = tokens[position]
            position += 1
            right = unary()
            if position < len(tokens) and tokens[position] in comparisons:
                raise FlutterPortError("Chained scene comparisons require explicit parentheses")
            return int({"==": left == right, "!=": left != right,
                        "<": left < right, "<=": left <= right,
                        ">": left > right, ">=": left >= right}[operator])
        return left

    def logical_and() -> int:
        result = comparison()
        while take("&&"):
            right = comparison()  # Parse all syntax; accepted operands have no side effects.
            result = int(bool(result) and bool(right))
        return result

    def logical_or() -> int:
        result = logical_and()
        while take("||"):
            right = logical_and()
            result = int(bool(result) or bool(right))
        return result

    result = logical_or()
    if position != len(tokens):
        raise FlutterPortError("Scene conditions support decimal integer macros, !, comparisons, &&, || and parentheses; "
                               "use a native .frag for arithmetic, bitwise or function-macro expressions")
    return result


def select_branches(source: str, overrides: dict[str, str] | None = None) -> str:
    """Resolve scene presets before dependency selection; never include an unused sampler by accident.

    Supports decimal integer presets and simple logical/comparison conditions only.
    Native .frag files leave backend conditionals to Flutter's compiler. Block comments
    are removed before selection so removing a directive cannot strand half a comment.
    """
    if re.search(r"\\\r?\n", source):
        raise FlutterPortError("Scene line continuations/multiline macros require a native .frag")
    source = re.sub(r"/\*.*?\*/", lambda match: mask_comments(match[0]), source, flags=re.S)
    defines = {"SHADER_SKILLS_FLUTTER": "1"}
    overrides = overrides or {}
    for name, value in overrides.items():
        if not IDENTIFIER_RE.fullmatch(name):
            raise FlutterPortError(f"Invalid preset name: {name}")
        _integer(value)
    applied: set[str] = set()
    stack: list[tuple[bool, bool, bool]] = []  # Parent active, matched branch, saw #else.
    active = True
    result: list[str] = ["#define SHADER_SKILLS_FLUTTER 1"]
    for line, masked_line in zip(source.splitlines(), mask_comments(source).splitlines()):
        match = re.match(r"\s*#\s*(\w+)\b(.*)", masked_line)
        if not match:
            if masked_line.lstrip().startswith("#"):
                raise FlutterPortError("Malformed preprocessor directive")
            if active:
                result.append(line)
            continue
        command, tail = match[1], match[2].strip()
        if command in ("if", "ifdef", "ifndef"):
            if command != "if" and not IDENTIFIER_RE.fullmatch(tail):
                raise FlutterPortError(f"#{command} requires exactly one macro name")
            if active and backend_condition(tail):
                raise FlutterPortError("Backend conditionals require a native Flutter .frag; the scene adapter cannot choose a renderer")
            if not active:
                branch = False
            elif command == "if":
                branch = bool(_condition(tail, defines))
            else:
                branch = (tail in defines) == (command == "ifdef")
            stack.append((active, branch, False))
            active = active and branch
        elif command == "elif":
            if not stack:
                raise FlutterPortError("#elif without #if")
            parent, matched, saw_else = stack[-1]
            if saw_else:
                raise FlutterPortError("#elif after #else")
            if parent and not matched and backend_condition(tail):
                raise FlutterPortError("Backend conditionals require a native Flutter .frag; the scene adapter cannot choose a renderer")
            active = parent and not matched and bool(_condition(tail, defines))
            stack[-1] = (parent, matched or active, False)
        elif command == "else":
            if not stack:
                raise FlutterPortError("#else without #if")
            if tail:
                raise FlutterPortError("Unexpected tokens after #else")
            parent, matched, saw_else = stack[-1]
            if saw_else:
                raise FlutterPortError("Duplicate #else")
            active = parent and not matched
            stack[-1] = (parent, True, True)
        elif command == "endif":
            if not stack:
                raise FlutterPortError("#endif without #if")
            if tail:
                raise FlutterPortError("Unexpected tokens after #endif")
            active = stack.pop()[0]
        elif command == "define" and active:
            definition = re.fullmatch(r"([A-Za-z_]\w*)(.*)", tail)
            if not definition:
                raise FlutterPortError("Malformed #define")
            name, rest = definition[1], definition[2]
            if name == "SHADER_SKILLS_FLUTTER":
                raise FlutterPortError("SHADER_SKILLS_FLUTTER is reserved by the scene adapter")
            if rest.startswith("("):
                if name in overrides:
                    raise FlutterPortError(f"--define cannot override function macro {name}")
                defines[name] = rest
                result.append(line)
            else:
                val = overrides.get(name, rest.strip())
                defines[name] = val
                if name in overrides:
                    applied.add(name)
                result.append(f"#define {name} {val}")
        elif command == "undef" and active:
            if not IDENTIFIER_RE.fullmatch(tail):
                raise FlutterPortError("#undef requires exactly one macro name")
            if tail == "SHADER_SKILLS_FLUTTER":
                raise FlutterPortError("SHADER_SKILLS_FLUTTER is reserved by the scene adapter")
            defines.pop(tail, None)
            result.append(line)
        elif active:
            if command == "error":
                raise FlutterPortError(f"Active #error: {tail}")
            if command in ("include", "version", "extension"):
                raise FlutterPortError(f"Scene source contains #{command}; author a native .frag or inline it explicitly")
            if command not in ("line", "pragma"):
                raise FlutterPortError(f"Unsupported scene directive #{command}")
            result.append(line)
    if stack:
        raise FlutterPortError("Unclosed preprocessor #if")
    unused = overrides.keys() - applied
    if unused:
        raise FlutterPortError(f"--define did not match an active #define: {', '.join(sorted(unused))}")
    if "DISK_PASS" in defines and _macro_value("DISK_PASS", defines) != 0:
        raise FlutterPortError("Lensed-disk cached passes store signed/HDR data; use DISK_PASS=0 in a Flutter paint shader")
    return "\n".join(result) + "\n"


def uniform_manifest(source: str) -> dict:
    floats, samplers = [], []
    offset = 0
    if re.search(r"\\\r?\n", source):
        raise FlutterPortError("Inline multiline macros/line continuations before deriving a uniform manifest")
    masked = mask_comments(source)
    conditions: list[bool] = []
    macro_names: set[str] = set()
    # A source-derived ABI is reliable only for literal, unconditional declarations.
    for line in masked.splitlines():
        directive = re.match(r"\s*#\s*(\w+)\b(.*)", line)
        if directive:
            command, tail = directive[1], directive[2].strip()
            if command in ("if", "ifdef", "ifndef"):
                conditions.append(False)
            elif command in ("elif", "else"):
                if not conditions or conditions[-1]:
                    raise FlutterPortError(f"Unmatched #{command}, duplicate #else or #elif after #else")
                if command == "else":
                    conditions[-1] = True
            elif command == "endif":
                if not conditions:
                    raise FlutterPortError("Unmatched native #endif")
                conditions.pop()
            elif command == "include" and tail not in ('<flutter/runtime_effect.glsl>', '"flutter/runtime_effect.glsl"'):
                raise FlutterPortError("Inline non-runtime includes before bundling; their hidden uniform bindings cannot be inferred")
            elif command == "define":
                definition = re.match(r"([A-Za-z_]\w*)\b(.*)", tail)
                if not definition:
                    raise FlutterPortError("Malformed native #define")
                macro_names.add(definition[1])
                if re.search(r"\buniform\b|##", tail):
                    raise FlutterPortError("Macros must not generate uniform declarations or paste tokens; declare the ABI literally")
            elif command == "error" and not conditions:
                raise FlutterPortError(f"Active #error: {tail}")
        if conditions and re.search(r"\buniform\b", line):
            raise FlutterPortError("Conditional uniform declarations have backend-dependent offsets; use an unconditional ABI or Flutter compiler reflection")
    if conditions:
        raise FlutterPortError("Unclosed native preprocessor #if")
    if re.search(r"layout\s*\([^)]*\)\s*uniform\b", masked):
        raise FlutterPortError("Use plain uniform declarations without layout qualifiers")
    for declaration in re.findall(r"\buniform\s+[^;{}]*[;{]", masked):
        if not UNIFORM_RE.fullmatch(declaration):
            raise FlutterPortError("Use one literal scalar/vector/sampler uniform per declaration; expand arrays, blocks and aliases explicitly")
        if macro_names.intersection(re.findall(r"\b[A-Za-z_]\w*\b", declaration)):
            raise FlutterPortError("Uniform types and names must not be macro aliases; declare the ABI literally")
    for kind, name in UNIFORM_RE.findall(masked):
        if kind == "sampler2D":
            samplers.append({"name": name, "index": len(samplers)})
        elif kind in WIDTHS:
            floats.append({"name": name, "type": kind, "index": offset, "count": WIDTHS[kind]})
            offset += WIDTHS[kind]
        else:
            raise FlutterPortError(f"Unsupported uniform type {kind}: {name}")
    return {"target": "flutter", "float_count": offset, "floats": floats, "samplers": samplers}


def wrap_scene(source: str) -> str:
    """Add an explicit paint-shader contract to a host-neutral mainImage scene."""
    if RAW_DATA_RE.search(source):
        raise FlutterPortError("@shader-kind raw-data is a simulation/cache buffer, not straight-alpha display color; "
                               "design its storage/encoding and host separately")
    code = code_only(source)
    if not re.search(r"\bvoid\s+mainImage\s*\(", code):
        raise FlutterPortError("Expected mainImage(out vec4, in vec2), or a native Flutter void main()")
    if re.search(r"\buniform\s+", code):
        # Native inputs are unambiguous; scene adapter inputs are declared here in a stable order.
        raise FlutterPortError("Scene source declares uniforms; use the native Flutter void main() path for custom bindings")
    if re.search(r"\biChannel(?:Time|Resolution)\b", code):
        raise FlutterPortError("Replace Shadertoy uniform arrays with explicit uChannelNSize/float uniforms")
    uniforms = list(BASE_UNIFORMS)
    aliases = [("iResolution", "vec3(uSize, 1.0)"), ("iTime", "uTime"), ("iFrame", "int(uFrame)"), ("iMouse", "uMouse")]
    for legacy, kind, name in (("iTimeDelta", "float", "uTimeDelta"), ("iFrameRate", "float", "uFrameRate"),
                               ("iDate", "vec4", "uDate")):
        if re.search(rf"\b{legacy}\b", code):
            uniforms.append((kind, name))
            aliases.append((legacy, name))
    for channel in range(4):
        if re.search(rf"\buChannel{channel}Size\b", code):
            uniforms.append(("vec2", f"uChannel{channel}Size"))
    samplers = sorted(set(re.findall(r"\biChannel[0-3]\b", code)))
    declarations = "\n".join(f"uniform {kind} {name};" for kind, name in uniforms)
    declarations += "".join(f"\nuniform sampler2D {name};" for name in samplers)
    macros = "\n".join(f"#define {name} ({value})" for name, value in aliases)
    return f"""#version 460 core
#include <flutter/runtime_effect.glsl>

// Generated Flutter paint shader. Base float slots: size 0..1, time 2, frame 3, mouse 4..7.
// Optional inputs follow the base slots; inspect --manifest before binding samplers or extra floats.
// Scene coordinates and mouse are bottom-left; Flutter local coordinates are top-left.
// mainImage returns straight-alpha display RGB; this wrapper premultiplies it exactly once.
// ui.Image samples are already premultiplied: use native main() for image filters,
// or explicitly unpremultiply sampled color and choose its UV orientation in the scene.
{declarations}
out vec4 fragColor;
{macros}

{source.rstrip()}

void main() {{
    vec2 local = FlutterFragCoord().xy;
    vec4 color = vec4(0.0);
    mainImage(color, vec2(local.x, uSize.y - local.y));
    float alpha = clamp(color.a, 0.0, 1.0);
    fragColor = vec4(clamp(color.rgb, 0.0, 1.0) * alpha, alpha);
}}
"""


def _native_insertion_offset(source: str) -> int:
    """Keep the preamble, then insert before globals that can refer to library types/constants."""
    masked = mask_comments(source)
    position, safe_offset = 0, 0
    open_conditions: list[int] = []
    declarations = re.compile(r"(?:uniform\s+(?:(?:lowp|mediump|highp)\s+)?\w+\s+\w+\s*;"
                              r"|out\s+vec4\s+\w+\s*;|precision\s+(?:lowp|mediump|highp)\s+\w+\s*;)")
    while position < len(masked):
        while position < len(masked) and masked[position].isspace():
            position += 1
        directive = re.match(r"#\s*(\w+)\b[^\n]*(?:\n|$)", masked[position:])
        if directive:
            command = directive[1]
            if command in ("if", "ifdef", "ifndef"):
                open_conditions.append(safe_offset)
            elif command == "endif":
                if not open_conditions:
                    raise FlutterPortError("Unmatched native #endif")
                open_conditions.pop()
            position += directive.end()
            safe_offset = position
            continue
        declaration = declarations.match(masked, position)
        if declaration:
            position = declaration.end()
            safe_offset = position
            continue
        return open_conditions[0] if open_conditions else safe_offset
    raise FlutterPortError("Cannot locate native fragment declarations after its preamble")


def _check_native_overrides(lib, source: str, dependencies, insertion: int) -> None:
    """Do not hide library helpers behind a backend-specific user replacement."""
    masked = mask_comments(source)
    definitions = re.compile(
        r"(?m)^\s*(?:#\s*define\s+(?P<macro>[A-Za-z_]\w*)"
        r"|struct\s+(?P<struct>[A-Za-z_]\w*)"
        r"|const\s+(?:(?:lowp|mediump|highp)\s+)?\w+\s+(?P<const>[A-Za-z_]\w*)\s*="
        r"|(?:(?:lowp|mediump|highp)\s+)?\w+\s+(?P<function>[A-Za-z_]\w*)\s*\([^;{}]*\)\s*\{)")
    required = set().union(*(item.deps for item in dependencies))
    prototypes = {item.name for item in dependencies if item.kind == "proto"}
    for definition in definitions.finditer(masked):
        name = next(value for value in definition.groupdict().values() if value is not None)
        if name not in lib.by_name:
            continue
        depth = 0
        for directive in re.finditer(r"(?m)^\s*#\s*(if|ifdef|ifndef|endif)\b", masked[:definition.start()]):
            depth += -1 if directive[1] == "endif" else 1
        if depth:
            raise FlutterPortError(f"Conditional library override {name} requires an explicitly inlined native shader")
        if name in required and name not in prototypes and definition.start() >= insertion:
            raise FlutterPortError(f"Native override {name} is needed before inserted helpers; "
                                   "inline the library and order its declarations explicitly")


def bundle(lib, source: str, bundle_core, keep_docs: bool = True,
           overrides: dict[str, str] | None = None) -> str:
    if RAW_DATA_RE.search(source):
        raise FlutterPortError("@shader-kind raw-data cannot be bundled as a Flutter paint shader; "
                               "choose explicit encoded storage or a separate float-buffer renderer")
    if re.search(r"\bvoid\s+main\s*\(", code_only(source)):
        if overrides:
            raise FlutterPortError("--define is for mainImage scene presets; edit native .frag defines directly")
        # Native fragments own coordinates, uniforms and premultiplied output. Do not wrap them twice.
        uniform_manifest(source)
        library_code, dependencies = lib.bundle(source, keep_docs)
        if dependencies:
            offset = _native_insertion_offset(source)
            _check_native_overrides(lib, source, dependencies, offset)
            output = (source[:offset].rstrip() + "\n\n// Helpers: shader-skills (MIT), deskbtm Flutter adaptation.\n"
                      + library_code + "\n\n" + source[offset:].lstrip())
        else:
            output = source
    else:
        selected = select_branches(source, overrides)
        output = wrap_scene(bundle_core(lib, selected, keep_docs))
    errors = lint(output)
    if errors:
        raise FlutterPortError("\n".join(errors))
    return output


def _call_argument_counts(code: str, name: str) -> list[int]:
    counts = []
    for match in re.finditer(rf"\b{re.escape(name)}\s*\(", code):
        depth, commas, content = 1, 0, False
        for char in code[match.end():]:
            if char == "(":
                depth += 1
            elif char == ")":
                depth -= 1
                if depth == 0:
                    counts.append(commas + int(content))
                    break
            elif char == "," and depth == 1:
                commas += 1
            if not char.isspace():
                content = True
    return counts


def lint(source: str, complete: bool = True) -> list[str]:
    """Conservative portable-subset lint; intentionally never claims SDK compilation."""
    code = code_only(source)
    errors = []
    patterns = (
        (r"\b(?:uint|uvec[234])\b", "Unsigned integer types are not portable runtime-effect inputs; use float lattice hashes"),
        (r"\b(?:pcgHash|pcg3d|pcg4d|uintToUnit)\s*\(", "Low-level PCG/uint helpers are reference-target only; use hashNM float wrappers"),
        (r"\b(?:gl_FragCoord|gl_FragColor|texture2D)\b", "Use FlutterFragCoord(), a declared output and texture()"),
        (r"\b(?:texelFetch|textureSize|textureLod|textureGrad|textureProj|textureGather)\s*\(",
         "Use two-argument texture() plus an explicit image-size uniform; raw data buffers need a separate design"),
        (r"\b(?:dFdx|dFdy|fwidth)\s*\(", "Screen derivatives are backend-dependent; use explicit footprints/finite differences for the portable target"),
        (r"\buniform\s+(?:int|ivec[234]|uint|uvec[234]|bool|bvec[234]|mat[234]|sampler(?!2D\b)\w*)\b",
         "Uniforms must be float/vec2/vec3/vec4 or sampler2D"),
        (r"\b(?:buffer|shared)\s+\w+|layout\s*\([^)]*(?:binding|local_size)", "Storage/compute resources need a separate renderer"),
        (r"(?m)^\s*(?:layout\s*\([^)]*\)\s*)?in\s+\w+\s+\w+\s*;", "Custom varying inputs are not supported"),
    )
    for pattern, message in patterns:
        if re.search(pattern, code):
            errors.append(message)
    if any(count != 2 for count in _call_argument_counts(code, "texture")):
        errors.append("Only texture(sampler2D, uv) with two arguments is portable")
    if any(count != 2 for count in _call_argument_counts(code, "fillAA")):
        errors.append("Use fillAA(distance, pixelWidth); a one-argument derivative overload is not portable")
    for loop in re.finditer(r"\bfor\s*\(\s*([^;]*);", code):
        if not re.match(r"(?:int|float)\s+\w+\s*=", loop[1]):
            errors.append("Declare and initialize the loop counter inside for(...) for SkSL portability")
    names = [name for _, name in UNIFORM_RE.findall(code)]
    if len(names) != len(set(names)):
        errors.append("Duplicate uniform name; keep one explicit declaration per binding")
    for declaration in re.findall(r"\buniform\s+[^;{}]*[;{]", code):
        if not UNIFORM_RE.fullmatch(declaration):
            errors.append("Use one scalar/vector/sampler uniform per declaration; arrays, blocks and comma declarations need explicit bindings")
    for edges in re.finditer(rf"\bsmoothstep\s*\(\s*({FLOAT_LITERAL})\s*,\s*({FLOAT_LITERAL})\s*,", code):
        if float(edges[1]) >= float(edges[2]):
            errors.append("smoothstep literal edges must be increasing")
    if complete:
        if len(re.findall(r"\bvoid\s+main\s*\(\s*(?:void)?\s*\)", code)) != 1:
            errors.append("Expected one void main() entry point")
        if not re.search(r"^\s*#version\s+\d+", code):
            errors.append("Put #version first in a Flutter .frag file")
        if not re.search(r'(?m)^\s*#\s*include\s+[<"]flutter/runtime_effect\.glsl[>"]\s*$', code):
            errors.append("Include <flutter/runtime_effect.glsl>")
        if len(re.findall(r"(?m)^\s*out\s+vec4\s+\w+\s*;", code)) != 1:
            errors.append("Declare exactly one vec4 fragment output")
    try:
        uniform_manifest(source)
    except FlutterPortError as exc:
        errors.append(str(exc))
    return list(dict.fromkeys(errors))


def write_manifest(source: str, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(uniform_manifest(source), indent=2) + "\n", encoding="utf-8")
