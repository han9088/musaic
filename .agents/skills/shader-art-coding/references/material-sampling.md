# Stochastic material sampling and local masks

Keep stock-material coordinates separate from authored masks. The [Flutter runtime guide](flutter-runtime.md)
explains how those generic fields cross the image/sampler boundary.

Use the [patinated brass template](../templates/patinated-brass.glsl) for surfaces that combine repeating stock material with placed details. Timber, plaster and glazed ceramic can use the same separation. The example uses an analytic tile so the standalone shader needs no textures.

## Inspect the panel

Switch **Stochastic grain** between 0 and 1 in the offline viewer. At 0 the same brush marks recur across the panel. At 1 each lattice vertex supplies a rotation and offset, and the containing triangle blends its three samples. Adjacent triangles share the two seeds along their common edge. Squared and renormalized weights keep more local contrast. The engraving stays in panel coordinates as the grain changes.

Select **Grain / recess / patina**. Red is the grain-derived deposit mask, green is the engraved recess, and blue is their product. Blue must vanish on the flat brass wherever green is zero. To diagnose a lost mask during a material port, temporarily substitute the red channel for the product and compare the same flat patch. Play the animation to move the light. All three masks stay attached to the panel.

Select **Relief normals** to see how the same grain shapes the lit surface. The template differentiates the final blended height, including changes in blend weights. For Flutter, use analytic gradients or finite differences in the material coordinate space with an explicit
footprint; derivative intrinsics are not a portable baseline. In a derivative-capable renderer, keep derivative
evaluation outside divergent control flow.

## Using image textures

For a Flutter texture-backed version, bind each `ui.Image` with `setImageSampler` and reuse the UV transform for
color, normal, and roughness samples. Use two-argument `texture`; `textureGrad` is not available in the portable
runtime-effect path. Explicitly reduce subpixel detail, choose an appropriate source-image resolution, or bake
the filtered material when needed. Preserve sampled alpha and keep scalar data encoding explicit.

Ordinary `ui.Image` samples have premultiplied color and top-left image UVs. Keep image-filter output
premultiplied in a native `main()`; a generated `mainImage` wrapper instead needs a safely unpremultiplied
result because it performs final premultiplication itself. Map bottom-left scene UV to top-left image UV
once before sampling. See the two complete examples in [Flutter runtime integration](flutter-runtime.md#native-image-effects-and-alpha).
Do not treat premultiplied color images as arbitrary signed/float normal or roughness buffers without a
documented encoding and decode step.

For a separate renderer that supports `textureGrad`, transform pixel gradients with the UVs to select a mip
from the continuous footprint. Hash offsets and chart changes can corrupt implicit footprints. Rotate sampled
tangent-space normal offsets back into a common surface frame before blending. This is an engine extension,
not an API exposed by Flutter's `FragmentProgram`.

Keep lettering, joints and trim in their own authored coordinates. If baking a repeating primary-UV mask into a secondary atlas, use the mesh triangles to map corresponding points. Two faces can share the same secondary UV while requiring different primary-mask values. Give those faces distinct output charts before baking and pad their borders for filtering.

The example trades three evaluations of a small periodic pattern for less repetition. Compare the aligned surface at a fixed output size and under a grazing light before applying the same cost to several texture layers. [SmartImposter ground sampler](https://github.com/SamG-Coder/SmartImposter/blob/34d4cb1/shaders/tri.rchit) · [KingdomComeGlueMapper two-UV audit](https://github.com/SamG-Coder/KingdomComeGlueMapper/blob/47f031a/docs/building-material-audit.md)
