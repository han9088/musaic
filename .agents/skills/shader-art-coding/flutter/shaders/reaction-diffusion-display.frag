#version 460 core
#include <flutter/runtime_effect.glsl>

// Display-only port of multipass/reaction-diffusion/image.glsl; no feedback state is allocated.
// Own ABI, not the gallery's eight-float prefix. See README.md in this directory.
// uState is opaque, top-left-oriented encoded data; decode = uStateMin + uStateRange * RG.
uniform vec2 uSize;          // Float indices 0..1: local logical paint size.
uniform vec2 uStateSize;     // Float indices 2..3: actual input image width/height in pixels.
uniform float uStateMin;    // Float index 4: shared lower endpoint for concentrations A and B.
uniform float uStateRange;  // Float index 5: positive shared encoding range.
uniform sampler2D uState;   // Sampler index 0, independent from float indices.
out vec4 fragColor;

#define DEBUG_MODE 0        // 0 original palette/light; 3 concentrations through the original display transform.

// Identical to the shared library functions; inlined so this file is a standalone shader asset.
vec3 linearToSrgb(vec3 c) {
    c = max(c, 0.0);
    return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

vec3 tonemapNeutral(vec3 c) {
    const float startCompression = 0.76;
    const float desaturation = 0.15;
    c = max(c, 0.0);
    float x = min(c.r, min(c.g, c.b));
    float offset = x < 0.08 ? x - 6.25 * x * x : 0.04;
    c -= offset;
    float peak = max(c.r, max(c.g, c.b));
    if (peak < startCompression) return c;
    const float d = 1.0 - startCompression;
    float newPeak = 1.0 - d * d / (peak + d - startCompression);
    c *= newPeak / peak;
    float g = 1.0 - 1.0 / (desaturation * (peak - newPeak) + 1.0);
    return mix(c, vec3(newPeak), g);
}

vec2 sampleState(vec2 uv) {
    vec2 halfTexel = 0.5 / uStateSize;
    vec2 encoded = texture(uState, clamp(uv, halfTexel, vec2(1.0) - halfTexel)).rg;
    return vec2(uStateMin) + uStateRange * encoded;
}

void main() {
    vec2 uv = FlutterFragCoord().xy / uSize;
    vec2 texel = 1.0 / uStateSize;
    vec2 state = sampleState(uv);
    float gx = sampleState(uv + vec2(texel.x, 0.0)).y - sampleState(uv - vec2(texel.x, 0.0)).y;
    // Image v points down; preserve the original bottom-left scene's upward y slope and lighting.
    float gy = sampleState(uv - vec2(0.0, texel.y)).y - sampleState(uv + vec2(0.0, texel.y)).y;
    vec3 n = normalize(vec3(-5.0 * gx, -5.0 * gy, 1.0));
    float b = state.y;
    vec3 ink = mix(vec3(0.008, 0.033, 0.045), vec3(0.013, 0.36, 0.34), smoothstep(0.03, 0.17, b));
    ink = mix(ink, vec3(0.98, 0.49, 0.16), smoothstep(0.17, 0.30, b));
    ink = mix(ink, vec3(0.93, 0.79, 0.48), smoothstep(0.31, 0.40, b));
    vec3 lamp = normalize(vec3(-0.65, 0.55, 0.48));
    vec3 color = ink * (0.38 + 1.15 * max(dot(n, lamp), 0.0))
               + 0.45 * pow(max(dot(n, normalize(lamp + vec3(0.0, 0.0, 1.0))), 0.0), 24.0);
#if DEBUG_MODE == 3
    color = vec3(state, 0.0);
#endif
    // Opaque display output is already premultiplied. Do not apply the mainImage wrapper.
    fragColor = vec4(linearToSrgb(tonemapNeutral(color)), 1.0);
}
