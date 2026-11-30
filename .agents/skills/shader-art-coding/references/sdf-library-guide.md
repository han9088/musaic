# Modeling With the GLSL Library

How to build shapes and patterns with `glsl/`: the scene contract, which distances can be trusted for what,
blending, repetition, deformation, noise, and host-portability constraints.

## Contents

- [Workflow](#workflow)
- [Coordinates and local spaces](#coordinates-and-local-spaces)
- [Exact, bound, approx](#exact-bound-approx)
- [Booleans and smooth blends](#booleans-and-smooth-blends)
- [Repetition](#repetition)
- [Deformation, displacement and warps](#deformation-displacement-and-warps)
- [From 2D to 3D](#from-2d-to-3d)
- [Noise and hashing](#noise-and-hashing)
- [Shaping functions](#shaping-functions)
- [Portable GLSL and Flutter pitfalls](#portable-glsl-and-flutter-pitfalls)
- [Debugging fields](#debugging-fields)

## Workflow

1. Find building blocks: `python3 scripts/glsl_tools.py search petal leaf` or read `references/library-index.md`.
2. Write the shader against library names (`sdRoundCone`, `smin`, `fbm`, `softShadow`, ...) without pasting them.
3. Bundle: `python3 scripts/glsl_tools.py bundle shader.glsl --target flutter -o out.frag` resolves the used
   helpers and supplies the Flutter entry point and fixed scene uniforms.
4. Static check: `python3 scripts/glsl_tools.py check out.frag --target flutter`. Register the asset and its Dart
   bindings using [Flutter runtime integration](flutter-runtime.md). Report Flutter compilation/rendering separately.
   Use `--target shadertoy` only for a requested browser export or the upstream research harness.

Scene contract for raymarching: define `vec2 map(vec3 p)` returning `vec2(distance, materialId)`. `raymarch`,
`calcNormal`, `softShadow`, `calcAO` and `sdfThickness` all call it. Combine objects with plain comparisons:

```glsl
vec2 map(vec3 p) {
    vec2 res = vec2(p.y, 1.0);                                  // ground, material 1
    float body = sdRoundCone(p - vec3(0.0, 0.3, 0.0), 0.35, 0.18, 0.6);
    if (body < res.x) res = vec2(body, 2.0);                     // material 2
    return res;
}
```

## Coordinates and local spaces

- Screen: `vec2 uv = (2.0 * fragCoord - iResolution.xy) / iResolution.y;` (y in [-1, 1], aspect preserved).
  One pixel is `2.0 / iResolution.y` in these units.
- Move or rotate the point, never the shape: `sdBox(p - center, size)`, `q.xz = rot2(angle) * q.xz`.
  `rot2(a) * v` rotates v counter-clockwise by a. A hand-written `mat2(c, -s, s, c)` rotates the other way.
- Uniform scale keeps distances exact if you scale the result back: `sdShape(p / s) * s`.
  Non-uniform scale is only a bound: multiply by the smallest scale factor.
- Mirror for symmetry, then break it: `p.x = abs(p.x)` makes two eyes from one; add asymmetry after.

## Exact, bound, approx

Every SDF in the library is tagged; the retained GPU property harness is in `tests/properties.py`. Its WebGL
results do not certify a Flutter build:

| Tag | Meaning | Safe for |
|---|---|---|
| `@exact` | true Euclidean distance | marching, soft shadows, AO, offsets (`opRound`, `opOnion`), smooth blends with predictable width |
| `@bound` | never overestimates (Lipschitz <= 1) | marching (may take more steps), shadows; offsets come out uneven |
| `@approx` | exact surface, may overestimate | march with `stepScale` 0.7-0.8; avoid for offsets and onion shells |

Lipschitz constant L: how fast the field can change per unit of movement. Sphere tracing is safe only if L <= 1;
otherwise steps overshoot and punch holes or show striping. When L > 1 (displacement, warps, twist), either divide
the distance by L or pass `stepScale = 1/L` to `raymarch`.

## Booleans and smooth blends

- `opUnion` (min) is exact outside but too deep inside. `opIntersect` and `opSubtract` (max) are exact inside but
  underestimate outside. All are safe to march.
- When interior distances matter (inner-penumbra shadows, thickness, `opOnion` of a union), prefer an exact concave
  primitive: `sdDeathStar` (sphere minus sphere), `sdCutHollowSphere`, or 2D `sdMoon` / `sdArc` extruded or revolved.
- `smin(a, b, k)`: k is the blend width in distance units; shapes start blending when `|a - b| < k`, and the
  maximum bulge is `k/4`. Use `sminCubic` for close-up glossy surfaces (C2, no seam in highlights).
- `sminBlend` also returns a weight: use it to blend material colors across the join (skin into cloth, glaze into
  glaze). See `templates/raymarch-sdf.glsl`.
- Smooth unions are not associative. Blend in a fixed order (torso, then limbs, then details), and keep k smaller
  than the smallest feature being blended.
- `opChamferUnion`, `opStairsUnion`, `opEngrave` assume the surfaces meet at about 90 degrees. Keep r much smaller
  than the objects.

## Repetition

`domRepeat(p, s)` evaluates a single cell. That is exact only when every instance is identical and stays inside its
own cell. If instances vary (random height, radius, rotation, jitter), the nearest surface may belong to a neighbor
cell. Then you must check the neighbors on the side the point leans toward:

```glsl
float sdPillarField(vec3 p, float spacing) {
    vec2 id = domRepeatId(p.xz, vec2(spacing));
    vec2 side = sign(p.xz - spacing * id);
    float d = 1e10;
    for (int j = 0; j < 2; j++)
    for (int i = 0; i < 2; i++) {
        vec2 cell = id + vec2(float(i), float(j)) * side;
        float h = mix(0.5, 2.0, hash12(cell));
        vec3 q = vec3(p.x - spacing * cell.x, p.y - h, p.z - spacing * cell.y);
        d = min(d, sdRoundBox(q, vec3(0.2, h, 0.2), 0.03));
    }
    return d;
}
```

Polar repetition has the same rule. `domPolar` is exact for shapes symmetric about their sector's center line. For
asymmetric or varying petals, evaluate the sector and the neighbor p leans toward. `domPolarPair` returns both ids
and `domPolarSector` rotates into either one:

```glsl
float sdPetalRing(vec2 p, float n) {
    vec2 ids = domPolarPair(p, n);
    float d = 1e10;
    for (int i = 0; i < 2; i++) {
        float k = (i == 0) ? ids.x : ids.y;
        vec2 q = domPolarSector(p, k, n);                  // this sector's center line on +X
        float len = 0.5 + 0.2 * hash11(k);                 // per-petal length
        d = min(d, sdUnevenCapsule(vec2(q.y, q.x - 0.15), 0.08, 0.02, len));
    }
    return d;
}
```

Other repetition tools: `domRepeatLimited` (finite grids of windows, keys, posts), `domRepeatMirror` (neighbors
flipped so border-touching shapes join seamlessly), `domFold` (kaleidoscopes, KIFS fractals).

## Deformation, displacement and warps

| Operation | Lipschitz after the change | Fix |
|---|---|---|
| `domTwist(p, k)`, max radius R | `L = a/2 + sqrt(1 + a*a/4)`, a = kR | divide by L |
| `domBend(p, k)` | about `1 + kR` | divide by L |
| displacement `d + A * n(p)` | `1 + A * Lip(n)`; for `sin(f x)` terms Lip = f | stepScale = 1/L |
| domain warp `d(p + A * w(p))` | `1 + A * Lip(w)` | stepScale = 1/L; large warps fold space |

Get as close as possible with exact operations first, then add the smallest displacement that reads.

## From 2D to 3D

- `opExtrude(p, d2(p.xy), h)` turns any exact 2D shape into an exact slab: logos, coins, cookie cutters, petals with
  thickness.
- `opRevolve(p, o)` returns a 2D point for a profile: vases, bottles, chess pieces, mushrooms, wheels.
- `opElongate(p, h)` stretches a shape and keeps interior distances exact: `sdSphere(e.xyz, r) + e.w` is a capsule.

## Noise and hashing

- Hashes take integer-valued cell IDs, pixel coordinates, or frame numbers. Use the target-selected hash and
  keep seed magnitudes bounded. Flutter uses a float implementation; do not paste the unsigned PCG source or
  promise that its samples match the browser target bit for bit. Quantize continuous inputs deliberately.
- Never use `fract(sin(dot(p, k)) * 43758.5453)`: `sin` precision is undefined across GPUs, so the pattern changes
  between machines and degrades at large coordinates.
- Use noise in tiers: low frequency for silhouette and mass, mid for material breakup, high for grain. Do not use
  the same noise for shape, color and roughness. Offset or rotate the inputs so the controls stay independent.
- Picking a noise: `gradientNoise` / `fbm` for general use, `simplexNoiseD` for isotropic noise with a gradient (animate
  its rotation for flow noise that churns in place), `valueNoiseD` / `gradientNoiseD` (2D and 3D) when you need
  analytic normals, `erodedFbm` for mountains, `ridgedFbm` for crests and veins, `turbulence` for creased fire and
  marble veins, `billowFbm` for puffy lobes, `warpedFbm` for marble and smoke, `voronoi` for cells and stones,
  `voronoiBorder` for constant-width cracks and leading, `smoothVoronoi` for soft organic cells, `curlNoise` (2D or
  3D) for divergence-free swirling flow.
- Keep coordinates bounded: float precision is about 0.001 at 1e4 and 0.008 at 1e5. Wrap long animations with `mod`.

## Shaping functions

`common.glsl` has the classic art-control curves: `linearstep`, `cubicPulse` (bands and rings), `expImpulse`
(impacts, heartbeats), `gain` (contrast around 0.5), `parabola` (petal and leaf width along length),
`almostIdentity` (soft floors). Name masks by their visual role (`snowMask`, `rimMask`) and show each as grayscale
before it drives color.

## Portable GLSL and Flutter pitfalls

- No `?:` on structs (WebGL rejects it). Pack results into `vec2`/`vec4`, or use `if`.
- No implicit int to float: `2 * PI`, `clamp(x, 0, 1)` and `sqrt(2)` fail. Write `2.0`, `0.0`, `1.0`.
- `mod(x, y)` is floor-based (always >= 0 for y > 0); `int()` truncates toward zero, so floor before converting.
- `round()` at .5 is implementation-defined. Use `floor(x + 0.5)`.
- `atan(y, x)` is undefined at (0, 0); `pow(negative, y)`, `sqrt(negative)`, `acos(|x| > 1)`, `log2(0)` and
  `normalize(vec3(0))` produce NaN. Clamp or guard; one NaN poisons an AA average.
- `smoothstep(e0, e1, x)` with `e0 >= e1` is undefined in GLSL ES 3.00. Use `1.0 - smoothstep(e1, e0, x)`.
- Prefer an explicit pixel size (`fillAA(d, px)`) or analytic gradients in Flutter. `dFdx`/`dFdy`/`fwidth` are
  backend-dependent and also undefined inside divergent branches/loops.
- Keep loop caps bounded and constants when practical. The original `ZERO` start is a WebGL anti-unrolling
  workaround, not a portable optimization; the Flutter target handles its own loop compatibility.
- Flutter assets declare their supported `#version`, runtime include, output, and uniforms. Bind the uniforms
  in Dart and use `FlutterFragCoord`; no browser automatically supplies them.
- Use float/vector uniforms, two-argument `texture`, and separate sampler slots. Avoid unsigned/bitwise
  operations, extra varyings, `textureGrad`, `textureLod`, and `texelFetch` in the portable runtime effect.
- Output premultiplied color. Prefer native `main()` for image effects and preserve premultiplied samples.
  A generated scene wrapper multiplies straight RGB once, so a `mainImage` helper must safely unpremultiply
  an image result before returning it. Map bottom-left scene UV to top-left image UV once before sampling.

## Debugging fields

Use the pack's `DEBUG_MODE` convention (see `glsl/debug.glsl` and `composition-and-debugging.md`):
`0` final, `1` distance field, `2` normals, `3` material ids, `4` step count, `5` masks, `6` lighting terms.

- `debugDistance(d)` on a 2D slice through the scene reveals wrong signs, bad scale and kinked blends.
- `debugHeat(steps / maxSteps)` finds expensive regions and overshooting fields (bright speckle near edges).
- If a field is noisy in grayscale, it will be noisy after coloring. Fix the field, not the palette.
