# Flutter source adapter contract

`scripts/glsl_tools.py bundle` defaults to Flutter. It inlines the needed shared
functions and inspects a deliberately limited runtime-effect profile. This is
source transformation and static inspection; it does not replace Flutter's shader
compiler or a render on the target device.

## Generic scenes

Keep generic visual math in `mainImage(out vec4 color, in vec2 position)`. From the
skill directory:

```sh
python3 scripts/glsl_tools.py bundle templates/coastal-water.glsl \
  --define QUALITY=1 --manifest coastal.uniforms.json -o coastal.frag
```

The generated wrapper owns these fixed float indices:

| Index | Uniform | Meaning |
| --- | --- | --- |
| 0–1 | `uSize` | Local logical paint width and height |
| 2 | `uTime` | Elapsed seconds |
| 3 | `uFrame` | Frame number as a float; the legacy `iFrame` alias casts to int |
| 4–7 | `uMouse` | Bottom-left pointer x/y and press-origin z/w |

Used optional time/date inputs and `uChannelNSize` vectors follow these slots.
Samplers occupy a separate index space starting at zero. Read the generated
manifest before binding any extra input. Custom uniform declarations belong in a
native `main()` shader, whose ABI can differ from this prefix.

Scene coordinates are bottom-left; the wrapper flips the local
`FlutterFragCoord().y`. Scene output must be **straight-alpha display RGB**. The
wrapper bounds display channels and premultiplies RGB exactly once. Signed/HDR
simulation values, cache metadata, and arbitrary data attachments do not meet
this contract.

Flutter image samples are already premultiplied. For an image effect, prefer a
native `main()` that preserves that alpha convention. If a generic scene needs
straight color from a sample, explicitly divide RGB by alpha when alpha is
positive and return zero RGB at zero alpha. Also choose the input image's UV
orientation explicitly; the scene's bottom-left coordinate convention does not
reorient an uploaded top-left image automatically.

### Supported preset conditions

The scene selector supports decimal integer literals in the inclusive range
`-2147483647` to `2147483647`, integer object macros or aliases, `defined(NAME)`,
`#ifdef`, `#ifndef`, unary `!`, unary `+`/`-`, one comparison per parenthesized
expression, `&&`, `||`, and parentheses. For example:

```glsl
#define QUALITY 2
#define DETAIL QUALITY
#if (DETAIL >= 2) && !defined(FAST_ONLY)
// Detailed branch.
#else
// Reduced branch.
#endif
```

`--define NAME=INTEGER` overrides an existing active object macro. The adapter
defines `SHADER_SKILLS_FLUTTER` as `1`; do not redefine or undefine it. Empty flags
can be queried with `defined`, `#ifdef` or `#ifndef`.

Arithmetic or bitwise expressions, non-decimal literals, expression/function
macros in conditions, chained comparisons, and line continuations are rejected
instead of evaluated with different language semantics. Other object/function
macros can remain in ordinary shader code. Block comments are removed before
branch selection, so directives inside comments have no effect. Duplicate
`#else`, `#elif` after `#else`, unbalanced conditionals and an active `#error` are
reported as errors. Engine-defined conditions such as `IMPELLER_*`, `SK_*`,
`GL_*` and `__*` belong in native `.frag` files.

## Native `.frag` inputs

A native file owns its local coordinates, uniforms, sampler order and
premultiplied output. It is not wrapped again. The portable adapter profile
expects `#version` first, the Flutter runtime include, one `out vec4`, and one
`void main()`. Missing library helpers are inserted before global declarations
that might use library constants or types, after the header and explicit
uniform/output declarations. If the first declaration is conditional, helpers
are placed before the outermost conditional.

Uniform declarations must be literal, unconditional, and individually written:
`float`, `vec2`, `vec3`, `vec4`, or `sampler2D`. Non-runtime includes must be
inlined. Macro-generated uniforms, aliased uniform names/types, token pasting,
multiline macros, arrays, blocks, layout-qualified uniforms and conditional
bindings require an explicit ABI or compiler reflection outside this adapter.
The source manifest does not guess what an external include or backend branch
will declare.

When automatic helper insertion is needed, conditional library overrides are
rejected. A custom override that a helper needs before its declaration also
requires explicitly ordered, inlined source. Fully inlined native files keep
their own helper order and backend function branches; their ABI must still meet
the literal declaration rule.

## Data passes and useful native alternatives

The three original `multipass/*/buffer-a.glsl` files carry
`// @shader-kind raw-data`. Flutter paint bundling rejects this marker, including
when the source is copied to another location. The reference target still keeps
the original algorithms. `lensed-disk` likewise permits only `DISK_PASS=0` in the
scene adapter; its cached modes store raw transfer data.

| Original subsystem | Preserved meaning | Flutter route |
| --- | --- | --- |
| Alpine cache domain | World x/z bounds and texel-center mapping | Keep the constants unchanged. |
| Alpine cache buffer | Signed height in R, image dimensions in GB | Keep dimensions/invalidation in Dart; use direct terrain evaluation or an explicitly encoded/baked cache. |
| Alpine lookup | Interpolated cached height; exact fallback outside bounds | Use an explicit image-size uniform and center-adjusted `texture()` coordinates; decode the declared height range. |
| Gray–Scott buffer | Floating-point concentrations, four-neighbor stencil, clamped boundaries, initialization and mouse seeding | Keep solver state and step scheduling in a CPU/native solver or a renderer with explicit floating-point feedback. |
| Gray–Scott image | Concentration palette, normals, lighting and display transform | Use the standalone [native display shader](shaders/README.md). |
| Room transport | 80 diffuse patches, geometry, visibility and normalized weights | Reuse the mathematics; read a deliberately encoded patch table with explicit dimensions. |
| Room radiosity buffer | Jacobi iteration over previous HDR irradiance | Solve/bake the small patch system separately; use `pigment-chamber` for the existing single-pass visual approximation. |

Normalized image channels are not a lossless substitute for float buffers.
Declare encoding range, precision, orientation and invalidation. Affine encodings
can be interpolated before decoding; packed float/RGBE-style encodings generally
need decoding before interpolation. Do not silently clamp simulation values to
paint colors. A `ui.Image` sampler alone does not allocate, update or synchronize
feedback history.
