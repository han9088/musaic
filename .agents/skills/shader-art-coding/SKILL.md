---
name: shader-art-coding
description: >-
  Write, debug, optimize, explain, and art-direct procedural GLSL fragment shaders and integrate them into
  Flutter using dart:ui FragmentProgram, FragmentShader, CustomPainter, and runtime_effect.glsl. Cover 2D
  distance fields, SDF raymarching, noise, domain warping, terrain, buildings, water, volumes, optical effects,
  materials, lighting, color, and animation. Use for shader/GLSL/.frag/.glsl requests, procedural textures,
  generative visuals, shader ports, and Flutter shader integration. Preserve general mathematical techniques
  and an explicitly requested host. Include a reusable GLSL library, dependency bundler, and static checker.
  Do not use for plain CSS, HLSL/Unity ShaderLab, non-graphics compute, or ordinary Flutter UI without shaders.
---

# Shader Art Coding

Start from the intended image, choose the smallest mathematical model that can produce it, and build it in
inspectable stages. Keep geometry, fields, lighting, and composition reusable. Use Flutter for the application
integration in this fork; preserve another host when the user explicitly requests it.

## Workflow

1. **Establish the target.** Record subject, framing, material, light, motion, transparent versus opaque output,
   target size, and the relevant performance budget. Inspect the existing Flutter SDK, renderer, asset layout,
   and feature boundaries before changing application code. Do not redesign the app around a shader example.
2. **Choose the representation.** Use [example selection](references/example-selection.md) and
   [subject routing](references/subject-routing.md). Keep 2D masks, SDFs, heightfields, and volume integration
   independent of the host. Reuse the nearest local example. External [GLSL Studies](https://github.com/gokayfem/glsl-studies)
   can supply additional ideas; inspect its source and license before adapting it. WebGL examples need a host
   port, not just a different filename.
3. **Establish the Flutter boundary.** Read [Flutter runtime integration](references/flutter-runtime.md).
   Define the asset path, ordered float/sampler bindings, coordinate system, alpha contract, and resource owner.
   For image effects, identify how the source `ui.Image` is obtained. For feedback, identify a supported state
   producer before promising the effect.
4. **Assemble from the library.** Run `python3 scripts/glsl_tools.py search <words>` or read
   `references/library-index.md`. Call existing helpers by name instead of duplicating them.
   `python3 scripts/glsl_tools.py examples <exactName>` locates implementations and diagnostic views.
5. **Get the first image.** Draw coordinates, a background, one primitive, and one light. Check orientation,
   resizing, and transparency before adding detail. Refine proportions, composition, materials, lighting,
   atmosphere, color, antialiasing, and performance in that order.
6. **Bundle for the target.** From this skill's directory:

   ```sh
   python3 scripts/glsl_tools.py bundle shader.glsl --target flutter -o shader.frag
   python3 scripts/glsl_tools.py check shader.frag --target flutter
   ```

   The source may use `mainImage` as an internal scene function. The Flutter deliverable must have a complete
   `void main()`, `FlutterFragCoord()`, declared uniforms, and one premultiplied output. Static checking does not
   establish that Flutter compiled or rendered it. Use the application's Flutter build/profile workflow when
   requested or required by its project instructions, and report unavailable checks honestly.

   Scene `--define NAME=INTEGER` overrides select existing integer presets with simple conditions; this adapter
   is not a full GLSL preprocessor. Use native `.frag` source for custom uniforms or backend-specific directives.

Use Python 3 for the tools. Preserve `--target shadertoy` for an explicitly requested Shadertoy export and for the
retained upstream WebGL research harness; do not use that export as a Flutter asset.

## Mathematical conventions

- **Scene coordinates:** source templates use `vec2 uv = (2.0 * fragCoord - iResolution.xy) / iResolution.y`.
  The Flutter wrapper maps local top-left coordinates into that bottom-left convention once. Keep pointer input,
  resolution, and source coordinates in the same units. New native UI effects may stay top-left throughout.
- **Scene contract:** `vec2 map(vec3 p)` returns `vec2(distance, materialId)`. `raymarch`, `calcNormal`,
  `softShadow`, `calcAO`, and `sdfThickness` use it.
- **Debug:** `#define DEBUG_MODE 0`: 0 final, 1 distance, 2 normals, 3 IDs, 4 steps, 5 masks, 6 lighting terms.
  Read each template's legend for subject-specific views. Keep compile-time presets or expose a documented float
  uniform when interactive controls are useful.
- **Color:** light procedural scenes in linear space. Decode picked sRGB colors, expose, tonemap each AA sample,
  average, and encode once. Apply dither before final clamping and premultiplication. A sampled image is not
  automatically linear scene radiance; preserve its alpha and avoid multiplying already premultiplied RGB twice.
- **Distance:** respect `@exact`, `@bound`, and `@approx`. Bound deformation derivatives or reduce march step
  scale when a warp raises the field's Lipschitz constant above 1.

## Flutter portability rules

- Declare `.frag` assets under `flutter: shaders:`. Use `#include <flutter/runtime_effect.glsl>` and
  `FlutterFragCoord().xy`; avoid `gl_FragCoord`, `gl_FragColor`, legacy `texture2D`, and custom varying inputs.
  An explicit supported `#version` and custom uniforms are expected for Flutter.
- Use float/vector uniforms and `sampler2D`. Float components consume sequential `setFloat` slots in declaration
  order; samplers use their own indices from zero. Bind every declared sampler before drawing. Represent flags,
  modes, and frame counters as float uniforms rather than bool/int uniforms.
- Prefer native `main()` for image effects: sampled `ui.Image` RGBA is already premultiplied. The generated
  `mainImage` wrapper expects straight RGBA, so safely unpremultiply sampled color before returning through it.
  Never return a premultiplied sample directly to that wrapper. Map bottom-left scene UV to top-left image UV
  once; a native effect can keep drawing and image UV top-left throughout.
- Keep the portable path free of unsigned integers, unsigned vectors, bitwise hashes, buffer objects, vertex or
  compute stages, and `textureGrad`/`textureLod`/`texelFetch`. Use two-argument `texture` and explicit size inputs.
  Let the Flutter bundle select compatible library implementations; do not paste the web PCG implementation.
- Prefer explicit pixel footprints and analytic derivatives. Derivative intrinsics are not a portable baseline
  across Flutter backends; never evaluate them in divergent branches or loops.
- Use bounded loops and constant caps, float literals, and guarded denominators. Guard `atan(0, 0)`, negative
  `pow`/`sqrt` arguments, and normalization of zero. Do not use reversed or equal `smoothstep` edges.
- Avoid struct ternaries and sine hashes. Keep random cell IDs stable; floating-point hash ports do not promise
  bit-identical patterns across GPUs or the upstream integer implementation.
- Cache `FragmentProgram` loading; retain a `FragmentShader` per independent uniform state; update uniforms and
  repaint without rebuilding the entire widget tree. Dispose owned shaders/images/tickers. Suspend hidden or
  inactive animation, and keep expensive image processing out of `build()` and `paint()`.
- A `FragmentProgram` is a fragment stage, not a WebGPU renderer or an automatic feedback engine. Keep retained
  web viewers, floating-point simulations, meshes, streaming systems, and their benchmark claims separate from
  the Flutter integration. Explain the missing host capability when a technique needs one.

## Reference routing

Read only what the task needs:

| File | Read when |
|---|---|
| `references/flutter-runtime.md` | assets, uniform slots, coordinates, image sampling, alpha, lifecycle, platform limitations |
| `references/subject-routing.md` | choosing models from subjects such as jellyfish, mountains, logos, or water |
| `references/example-selection.md` | selecting a local implementation and diagnostic comparison |
| `references/library-index.md` | choosing helper signatures, exactness tags, and dependencies |
| `references/sdf-library-guide.md` | modeling, blends, repetition, deformation, and portable GLSL pitfalls |
| `references/rendering-pipeline.md` | lighting, shadows, atmosphere, volumes, color, antialiasing, and cost |
| `references/noise-use-cases.md` | choosing noise families, fBm, warping, derivatives, and stable fields |
| `references/procedural-buildings.md` | massing, parcels, facade filtering, and city repetition |
| `references/terrain-production.md` | designed terrain, materials, tracing, and engine-side LOD |
| `references/research-studies.md` | optics, lensing, engraving, and stateful research examples |
| `references/frame-budgets.md` | Flutter repaint cost, frame timing, quality tiers, and upstream engine studies |
| `references/vegetation-habitats.md` | stable plant placement and shared moisture/canopy fields |
| `references/world-rendering.md` | underwater/forest/light studies and full-engine capability boundaries |
| `references/water-quality.md` | waves, Fresnel, refraction, absorption, foam, and quality presets |
| `references/material-sampling.md` | repeating stock material, local masks, and texture-port limitations |
| `references/shader-workflow.md` | planning, implementation order, and review |
| `references/composition-and-debugging.md` | diagnosing images, fields, and Flutter integration failures |
| `references/formula-cookbook.md` | multistep mathematical constructions |
| `references/formula-code-couples-sdf.md` | equation-to-code for implicit geometry |
| `references/formula-code-couples-terrain.md` | heightfields, density, accumulation, and atmosphere |
| `references/formula-code-couples-materials.md` | masks, color, light, polish, and motion |

For combinations, trace one pixel through coordinates, nearest surface, material, and intervening media. For
persistent state, trace initialization, update, display, and resize/reset. The optional `scripts/build_viewer.py`
viewer is a WebGL research comparison, not evidence of Flutter execution.

## Output expectations

- Deliver the requested shader or patch. For Flutter integration include the `.frag` asset, exact `pubspec.yaml`
  entry, matching Dart bindings, loading/error behavior, and the resource owner. Preserve feature boundaries.
- Expose named art controls and useful debug views. Explain the controls for scale, softness, color, light,
  motion, and quality without presenting every parameter as a separate widget.
- Preserve the visual intent when porting. Call out changes to random patterns, coordinate scale, alpha,
  material IDs, and loop budgets that can alter the image.
- Separate implemented shader behavior from renderer extensions. A heightfield is not a cave generator, a
  material window is not a modeled recess, and an artistic foam field is not a fluid simulation.
- Distinguish source/static checks, Flutter compilation, actual rendering, and target-device timing. Report
  only checks performed; avoid claiming native support from WebGL previews or old upstream measurements.
