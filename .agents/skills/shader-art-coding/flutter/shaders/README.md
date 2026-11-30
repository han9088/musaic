# Native display shaders

## Reaction-diffusion display

[`reaction-diffusion-display.frag`](reaction-diffusion-display.frag) is a standalone
Flutter port of `multipass/reaction-diffusion/image.glsl`. It preserves the
five-sample concentration shading, palette, lighting, neutral tone map and sRGB
display transform. The y slope is reversed when reading a top-left image so the
original upward light direction stays consistent.

This file displays externally supplied state. It does not execute the Gray–Scott
solver, initialize chemicals, retain previous frames, or allocate ping-pong
buffers. Keep those tasks in a solver with an explicit precision and scheduling
contract. The original floating-point solver remains in `multipass/` as a
reference.

### Inputs and binding

The shader has its own **six-float ABI**, also recorded in
[`reaction-diffusion-display.uniforms.json`](reaction-diffusion-display.uniforms.json).
It does not use the gallery's eight-float scene prefix.

| Binding | Name | Value |
| --- | --- | --- |
| Float 0 | `uSize.x` | Positive local logical paint width |
| Float 1 | `uSize.y` | Positive local logical paint height |
| Float 2 | `uStateSize.x` | Actual `ui.Image.width`, in pixels |
| Float 3 | `uStateSize.y` | Actual `ui.Image.height`, in pixels |
| Float 4 | `uStateMin` | Shared lower endpoint of the A/B data encoding |
| Float 5 | `uStateRange` | Positive width of the A/B data encoding |
| Sampler 0 | `uState` | Opaque state image: R encodes A and G encodes B |

For a state image whose channels already represent concentrations in `[0,1]`,
bind minimum `0` and range `1`. For another declared interval, encode each
concentration `c` as `(c - minimum) / range`; the shader reverses that affine
mapping. Choose an interval containing every stored value. Do not clamp values
silently when a solver leaves it; widen the encoding or use another storage
format. Never feed the quantized display image back into the original float
solver unless that numerical change is intentional.

Use alpha `1` for every input pixel. Orient the image as it should appear: row
zero is the visual top. If a solver indexes y upward from the bottom, reverse
its row order when preparing this image. No sRGB encode/decode belongs in the
numeric RG concentration preparation. Check that upload, color management and
sampling preserve the declared numeric channel contract on the chosen backend;
an ordinary color image is not a guaranteed lossless data texture. Match the
original linear/clamp sampling when comparing the rendered display.

Copy the `.frag` into your app's `shaders/` directory and register it under
`flutter: shaders:` in `pubspec.yaml`. Load its program with
`ui.FragmentProgram.fromAsset`, then create and retain one shader instance in the
host's state:

```dart
final shader = program.fragmentShader();
```

In the painter, update that retained instance and draw with valid, nonempty
dimensions:

```dart
shader
  ..setFloat(0, size.width)
  ..setFloat(1, size.height)
  ..setFloat(2, stateImage.width.toDouble())
  ..setFloat(3, stateImage.height.toDouble())
  ..setFloat(4, stateMinimum)
  ..setFloat(5, stateRange)
  ..setImageSampler(0, stateImage);
canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
```

The host owns and disposes the retained shader and input image;
keep them alive while drawing. Output alpha is `1`, so the native display output
already satisfies premultiplication. No additional scene wrapper is needed.

`DEBUG_MODE=3` exposes the two concentrations through the same tone map/sRGB
display transform used by the original debug view. It is not a raw numerical
readback. Edit this native shader's define directly; CLI `--define` only selects
presets in generic `mainImage` scenes.

This port was inspected as source. It has not been compiled with Flutter or
rendered on a device in this environment. See [the adapter contract](../ADAPTER.md)
for supported source forms and the boundaries of data-pass adaptation.
