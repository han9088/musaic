# Flutter runtime integration

Keep the mathematical scene independent of the widget tree. This reference describes the Flutter boundary for
procedural scenes, image effects, and ports of the bundled templates.

## Contents

- [Asset and program lifecycle](#asset-and-program-lifecycle)
- [Bundled scene interface](#bundled-scene-interface)
- [Coordinates, input, and device pixels](#coordinates-input-and-device-pixels)
- [Native image effects and alpha](#native-image-effects-and-alpha)
- [Portable language subset](#portable-language-subset)
- [Animation and frame cost](#animation-and-frame-cost)
- [Multiple passes and retained state](#multiple-passes-and-retained-state)
- [Validation and platform claims](#validation-and-platform-claims)

## Asset and program lifecycle

Generate a Flutter `.frag` asset from a scene source that calls library helpers:

```sh
python3 scripts/glsl_tools.py bundle templates/sdf-2d-poster.glsl --target flutter -o shaders/poster.frag
python3 scripts/glsl_tools.py check shaders/poster.frag --target flutter
```

These commands run from the skill directory. Copy the output into the application's shader directory and declare
it under `shaders`, not merely `assets`:

```yaml
flutter:
  shaders:
    - shaders/poster.frag
```

For scene presets, `bundle ... --define DEBUG_MODE=2` overrides an existing active integer define. This is a
limited selector for integer constants and simple conditions, not a full GLSL preprocessor. Keep preset
conditions simple; unsupported expressions must be simplified or moved to a native `.frag` for Flutter's
compiler. Native `main()` files do not accept the scene adapter's `--define` overrides. Backend macros such as
`IMPELLER_TARGET_OPENGLES` belong to that native path; the scene bundler cannot choose the application's renderer.

Load with `ui.FragmentProgram.fromAsset('shaders/poster.frag')` outside `build()` and `paint()`. Cache the loading
future/program by asset path, create a `FragmentShader` for each independently configured effect, and reuse it
across frames. Handle loading and errors with the application's existing placeholder or static image. After an
asynchronous load, check whether its owner is still mounted/current before publishing the result. Dispose an
unused shader created after its owner disappears.

Use `Paint()..shader = shader` with a suitable Canvas draw such as `drawRect`. `Canvas.drawImage` does not apply
`Paint.shader` to an image; an image effect samples a bound image while drawing geometry. Dispose owned
`FragmentShader`, `ui.Image`, and `Picture` objects at the appropriate lifecycle boundary. Borrowed images retain
their original owner's lifetime. Share the immutable program, not a mutable shader whose uniforms must differ
between simultaneous draws. [Flutter guide](https://docs.flutter.dev/ui/design/graphics/fragment-shaders) ·
[FragmentShader lifecycle](https://api.flutter.dev/flutter/dart-ui/FragmentShader-class.html)

## Bundled scene interface

The Flutter bundler keeps `mainImage` as an internal mathematical scene function and supplies `void main()`.
It declares the following fixed base uniforms, in this order:

| Declaration | Float slots | Meaning |
|---|---:|---|
| `uniform vec2 uSize;` | 0, 1 | positive local drawing width and height |
| `uniform float uTime;` | 2 | elapsed animation time in seconds |
| `uniform float uFrame;` | 3 | nonnegative frame counter transported as a float |
| `uniform vec4 uMouse;` | 4, 5, 6, 7 | current pointer XY and press-origin XY in scene coordinates |

The scene sees `iResolution`, `iTime`, `iFrame`, and `iMouse` aliases. Read the generated header for their exact
mapping. Do not insert another float uniform before the base uniforms without updating every Dart binding.
A float uniform's components consume sequential slots; samplers do not consume float slots. Sampler indices
start independently at zero. A scene that references `iChannel0` gets its sampler declaration from the bundler;
bind that image with `shader.setImageSampler(0, image)` before painting. Do not put custom `uniform` declarations
in a `mainImage` scene source: use the native `main()` path when you need a custom ABI. Request the bundler's
`--manifest bindings.json` output to inspect the actual float slots and sampler indices, especially when optional
scene inputs are present. The shipped procedural scenes do not need dummy samplers.
[setFloat](https://api.flutter.dev/flutter/dart-ui/FragmentShader/setFloat.html) ·
[setImageSampler](https://api.flutter.dev/flutter/dart-ui/FragmentShader/setImageSampler.html)

A minimal binding function for the fixed procedural interface:

```dart
import 'dart:ui' as ui;

void bindScene(
  ui.FragmentShader shader,
  ui.Size size,
  double seconds,
  int frame, {
  ui.Offset pointer = ui.Offset.zero,
  ui.Offset pressOrigin = ui.Offset.zero,
}) {
  // pointer 与 pressOrigin 已转换为场景的左下角坐标。
  shader
    ..setFloat(0, size.width)
    ..setFloat(1, size.height)
    ..setFloat(2, seconds)
    ..setFloat(3, frame.toDouble())
    ..setFloat(4, pointer.dx)
    ..setFloat(5, pointer.dy)
    ..setFloat(6, pressOrigin.dx)
    ..setFloat(7, pressOrigin.dy);
}
```

Skip painting at zero/nonfinite size. Keep the frame counter within the exact range of a single-precision float
if exact per-frame IDs matter; reset it together with any dependent state. The bundled scene wrapper expects
straight-alpha procedural color from `mainImage`, clamps it, then premultiplies once. Native `.frag` files with
an existing `main()` own their complete input and alpha contract; do not add this wrapper a second time. In
particular, returning a premultiplied image sample directly from `mainImage` would multiply its RGB by alpha
again. Use the native image path below, or explicitly unpremultiply before returning from the scene helper.

## Coordinates, input, and device pixels

`FlutterFragCoord().xy` gives local drawing coordinates. For a `CustomPainter` drawing at local origin, match
`uSize` to its `Size`. Use a common origin for all draws; translate the canvas or subtract a documented origin if
the shader draws a subrectangle. Avoid `gl_FragCoord`: its backend behavior is not the same as local coordinates.
[Position contract](https://docs.flutter.dev/ui/design/graphics/fragment-shaders#current-position)

Bundled scene templates use bottom-left coordinates. Their wrapper flips Y once with
`vec2(local.x, uSize.y - local.y)`. Transform pointer positions from the same local widget coordinates using
`Offset(local.dx, size.height - local.dy)`. Preserve the sign convention for the press-origin components when
tracking a released pointer. With no interaction, set all four components to zero.

Native UI/image effects can use top-left drawing and image coordinates directly. A manually bound `ui.Image`
sampled as an ordinary image uses top-left UVs. When a bottom-left scene samples it, map the scene UV to
`vec2(sceneUV.x, 1.0 - sceneUV.y)` once. Avoid copying a global flip into every sampler: numeric fields and
engine-owned filter inputs can have different contracts. The examples below make each image mapping explicit.

For direct Canvas painting, keep coordinates and `uSize` in logical units. Flutter handles the device transform.
Do not multiply only the resolution by device pixel ratio; that changes the scene's scale. If a physical-pixel
footprint matters for antialiasing or texture filtering, pass a separate pixel-scale/footprint uniform or scale
both coordinates and resolution consistently. A lower-resolution offscreen pass can use either of two
consistent contracts. This repository's host scales the Canvas into a smaller actual image target while
`FlutterFragCoord` and `uSize` remain in logical drawing units. A custom pass can instead choose image-pixel
coordinates, in which case both `FlutterFragCoord` and `uSize` must use the actual target's pixel dimensions.
Scale the completed image at presentation. Changing only `uSize` changes the shader's coordinate mapping;
it does not create a smaller render target. Resizing a widget alone is not an offscreen downsampling pipeline.

## Native image effects and alpha

Prefer a native `main()` for image filters. The two entry paths have different output contracts:

| Entry path | Sampled `ui.Image` color | What the shader function must return |
|---|---|---|
| Native `main()` | premultiplied RGBA | premultiplied RGBA; pass-through and linear operations can preserve it directly |
| Scene `mainImage` followed by the generated wrapper | premultiplied RGBA | straight RGBA; safely unpremultiply the result before the wrapper premultiplies once |

For example, a native grayscale effect has its own small interface. Local drawing UV and image UV are both
top-left here; the image fills the draw bounds:

```glsl
#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform sampler2D uImage;
uniform float uStrength;
out vec4 fragColor;

void main() {
    vec2 imageUV = FlutterFragCoord().xy / uSize;
    vec4 sampleColor = texture(uImage, clamp(imageUV, vec2(0.0), vec2(1.0)));
    // 采样值已预乘 alpha；这是线性灰度混合，可直接保留预乘形式。
    float alpha = sampleColor.a;
    float gray = dot(sampleColor.rgb, vec3(0.299, 0.587, 0.114));
    vec3 rgb = mix(sampleColor.rgb, vec3(gray), clamp(uStrength, 0.0, 1.0));
    fragColor = vec4(rgb, alpha);
}
```

Here `uSize` uses float slots 0/1, `uStrength` slot 2, and `uImage` sampler slot 0. This is distinct from the
fixed eight-float procedural ABI. A native pass-through can set its output to `texture(uImage, imageUV)`
directly. For a tint mixed into premultiplied RGB, multiply the tint by the sample's alpha before mixing.
Nonlinear color operations generally require safe conversion to straight RGB, applying the operation, then
premultiplying the result once. Preserve the original alpha; do not raise it to an epsilon to avoid division.

When an image is one input to an existing bottom-left `mainImage` scene, the following source is the alternative
contract. The bundler supplies the sampler declaration and final wrapper:

```glsl
void mainImage(out vec4 color, in vec2 fragCoord) {
    vec2 sceneUV = fragCoord / iResolution.xy;
    // 场景原点在左下；ui.Image 的图像 UV 原点在左上，只转换一次。
    vec2 imageUV = vec2(sceneUV.x, 1.0 - sceneUV.y);
    vec4 sampleColor = texture(iChannel0, clamp(imageUV, vec2(0.0), vec2(1.0)));
    float alpha = sampleColor.a;
    // 零或接近零 alpha 时用零颜色，保持原 alpha，不制造除零或透明边缘噪声。
    vec3 straight = alpha > 0.00001 ? sampleColor.rgb / alpha : vec3(0.0);
    color = vec4(straight, alpha); // wrapper 负责唯一一次输出预乘。
}
```

Do not replace that final assignment with `color = sampleColor`: the wrapper would darken translucent pixels
by multiplying already premultiplied RGB again. The guard deliberately discards unstable color below the tiny
alpha threshold; use the native pass-through when exact preservation of all sampled RGBA values matters.
Compare transparent and semitransparent edges on both light and dark backgrounds, and use an asymmetric image
to check its orientation. These rules also apply to premultiplied results from image blurs or chained effects.

Use the input image's aspect ratio and a documented contain/cover/crop mapping when it differs from the draw
size. Clamp or implement a chosen repeat function explicitly; the default image tile behavior is clamp.
[Color and sampler contracts](https://docs.flutter.dev/ui/design/graphics/fragment-shaders#colors)

`ImageFilter.shader` is a separate, Impeller-only path. Gate it with `ImageFilter.isShaderFilterSupported` where
that API exists in the target SDK, and provide a fallback for unsupported backends. Its first `vec2` and first
sampler are supplied by the engine, so Dart must not overwrite them. Engine-provided filter input needs the
GLES-specific Y handling described by the API; it is not a rule for every manually bound `ui.Image`.
[ImageFilter.shader](https://api.flutter.dev/flutter/dart-ui/ImageFilter/ImageFilter.shader.html)

## Portable language subset

- Use GLSL float/vector values, bounded loops, explicit outputs, and `sampler2D` with two-argument `texture`.
- Use float uniforms for time, modes, flags, and counters. Do not expose bool, signed-int, or unsigned uniforms.
  Comparisons and ordinary control flow remain useful; do not replace every predicate with obscure arithmetic.
- Avoid unsigned types/bitwise PCG, additional varying inputs, UBO/SSBO storage, vertex stages, compute kernels,
  unsupported sampler types, `textureGrad`, `textureLod`, and `texelFetch` in the portable runtime-effect path.
- Use the Flutter hash implementation selected by the bundler. Keep seed coordinates bounded and stable; the
  float implementation has a finite lattice period (4093 in the shipped hash), and preserves the procedural
  role rather than the exact upstream PCG image or GPU bit patterns. Avoid claiming unbounded unique seeds.
- Use `fillAA(distance, pixelWidth)` / `strokeAA(distance, halfWidth, pixelWidth)`, analytic field derivatives,
  or finite differences. Derivative intrinsics are not a portable assumption across Flutter backends, especially
  web. A WebGL compile does not establish Flutter compatibility.
- Keep scene-dependent work inside functions. Give loop caps explicit upper bounds; do not rely on the upstream
  WebGL `ZERO` anti-unrolling trick as a universal optimization.

The general formulas in the other references remain useful. Host-specific replacements are selected at the
bundle boundary. [Authoring limitations](https://docs.flutter.dev/ui/design/graphics/fragment-shaders#authoring-shaders)

## Animation and frame cost

Drive time with a ticker/controller owned by the feature. Give `CustomPainter` a `repaint` listenable instead
of calling `setState` on an entire page every frame. Define whether pausing freezes animation time or catches
up on resume. Respect `TickerMode`, application lifecycle, reduced motion, and actual visibility; an offscreen
scrolling item can still be mounted. Stop updates for hidden effects.

Place `RepaintBoundary` where it isolates useful work; it does not make a changing fullscreen shader free.
Preload programs before a transition, reuse shaders and paints, avoid per-frame decoding and readback, and limit
expensive effects to visible regions. Scale octaves, ray steps, AA, secondary rays, and affected pixel area to the
budget. Profile the actual application and renderer before claiming a rate. See [frame budgets](frame-budgets.md).

## Multiple passes and retained state

`FragmentProgram` does not allocate Shadertoy Buffer A/B or WebGL framebuffers. A sampler reads a `ui.Image`
that the host provides. For a static or occasionally invalidated field, an explicitly owned `Picture`/image
cache can be appropriate. Invalidate on size or input changes and release replaced native resources.

The upstream reaction-diffusion, alpine-cache, and room-radiosity examples require retained numeric state and
particular storage/sampling contracts. Ordinary Canvas images are color images with premultiplied alpha, not
guaranteed RGBA32F simulation buffers. Treat raw height/radiance channels, integer fetches, and feedback precision
as capability requirements. Use a deliberate encoding/precomputation or a renderer/native plugin that provides
the required surfaces; document the approximation. Do not claim that replacing `texelFetch` with `texture` or
capturing a widget every frame preserves the simulation.

For chained visual effects, define pass order, input ownership, target dimensions, alpha, filtering, and reset.
The full WebGPU worlds also depend on mesh/compute/depth/streaming stages outside this API. Reuse their ideas and
math without promising the entire engine through `CustomPainter`.

## Validation and platform claims

Report four distinct outcomes: static source checks, Flutter compiler/build result, actual rendered images,
and device/profile timing. This fork's Python Flutter checker is static; it does not invoke the Flutter shader
compiler. A retained browser harness result is evidence for that browser path only.

Use the project's installed SDK and target renderer. Flutter supports custom fragment shaders with Skia and
Impeller, but optional APIs and shader features differ by version/backend. Check the concrete target rather
than assuming that all platforms share the same capabilities. Keep a fallback when an effect is optional.
