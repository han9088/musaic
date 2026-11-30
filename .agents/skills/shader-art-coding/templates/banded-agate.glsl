// Backlit agate cross-section: iron-oxide rind, chalcedony growth bands and a faceted quartz pocket.
// @render time=2.5
// @variant DEBUG_MODE=3
#define DEBUG_MODE 0   // 0 final | 3 quartz, chalcedony and rind masks

const float BAND_COUNT = 27.0;
const float BACKLIGHT = 1.25;
const float DRIFT = 0.035;

// Value and analytic p-gradient of the same six-octave fbmLod warp used below.
// Hold the pixel footprint fixed while differentiating; no GPU screen derivatives are needed.
vec3 agateWarpD(vec2 p, float footprint) {
    const mat2 rotation = mat2(0.8, 0.6, -0.6, 0.8);
    vec2 q = p * 2.1 + vec2(3.2, 0.8);
    mat2 jacobian = mat2(2.1);
    float width = footprint * 2.1;
    float value = 0.0, amplitude = 1.0;
    vec2 gradient = vec2(0.0);
    for (int i = 0; i < 6; i++) {
        if (width >= 0.5) break;
        float keep = 1.0 - smoothstep(0.25, 0.5, width);
        vec3 octave = gradientNoiseD(q);
        value += amplitude * keep * octave.x;
        gradient += amplitude * keep * vec2(dot(octave.yz, jacobian[0]),
                                            dot(octave.yz, jacobian[1]));
        q = 2.01 * (rotation * q) + vec2(17.13, -3.71);
        jacobian = 2.01 * rotation * jacobian;
        amplitude *= 0.5;
        width *= 2.01;
    }
    return vec3(value, gradient) * (1.4 / (2.0 * (1.0 - exp2(-6.0))));
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 uv = (2.0 * fragCoord - iResolution.xy) / iResolution.y;
    mat2 rotation = rot2(-0.32);
    vec2 stretch = vec2(0.82, 1.32);
    vec2 p = (rotation * (uv - vec2(-0.22, 0.02))) * stretch;
    float px = 2.64 / iResolution.y;
    vec3 warpD = agateWarpD(p, px);
    float warp = warpD.x;
    float field = length(p) + 0.23 * warp + 0.07 * sin(4.0 * p.x - p.y);
    vec2 fieldGradient = p / max(length(p), 0.000001) + 0.23 * warpD.yz
                       + 0.07 * cos(4.0 * p.x - p.y) * vec2(4.0, -1.0);
    float pixel = 2.0 / iResolution.y;
    vec2 dx = (rotation * vec2(pixel, 0.0)) * stretch;
    vec2 dy = (rotation * vec2(0.0, pixel)) * stretch;
    float fieldWidth = abs(dot(fieldGradient, dx)) + abs(dot(fieldGradient, dy));
    float phase = field * BAND_COUNT + 0.36 * sin(18.0 * field);
    float phaseWidth = abs(BAND_COUNT + 6.48 * cos(18.0 * field)) * fieldWidth;
    float veins = filteredStripes(phase, phaseWidth);
    float micro = filteredStripes(phase * 3.0, 3.0 * phaseWidth);
    float cloud = fbmLod(p * 10.0, 6, px * 10.0);
    vec3 teal = mix(vec3(0.012, 0.087, 0.11), vec3(0.10, 0.49, 0.43), veins);
    vec3 honey = mix(vec3(0.31, 0.069, 0.022), vec3(1.05, 0.50, 0.14), veins);
    float iron = smoothstep(-0.22, 0.65, sin(field * 19.0 + 1.0) + 0.45 * warp);
    vec3 bands = mix(teal, honey, iron) * (0.80 + 0.24 * micro + 0.36 * cloud);
    float milky = filteredStripes(phase * 0.27, phaseWidth * 0.27) * (0.17 + 0.12 * cloud);
    bands = mix(bands, vec3(0.83, 0.84, 0.66), milky);

    float w = max(fieldWidth, 0.0001);
    float core = 1.0 - smoothstep(0.35 - w, 0.35 + w, field);
    float rind = smoothstep(1.03 - w, 1.03 + w, field);
    vec3 stone = mix(bands, vec3(0.18, 0.087, 0.038) * (1.0 + cloud), rind);
    if (core > 0.0) {
        vec2 crystalUV = p * 18.0;
        vec3 cell = voronoiBorder(crystalUV, 0.95);
        vec2 id = floor(crystalUV + cell.yz);
        float face = hash12(id);
        float ridge = 1.0 - smoothstep(0.0, 0.085 + px * 18.0, cell.x);
        float flash = pow(max(0.0, cos(6.283 * face + DRIFT * iTime)), 18.0);
        vec3 quartz = mix(vec3(0.09, 0.19, 0.22), vec3(0.68, 0.81, 0.77), face);
        // Plane breaks meet at the seed inside each crystal.
        vec2 axis = vec2(cos(6.283 * face), sin(6.283 * face));
        float facet = dot(cell.yz, axis) + 0.35 * abs(dot(cell.yz, vec2(-axis.y, axis.x)));
        float plane = smoothstep(-px * 18.0, px * 18.0, facet);
        stone = mix(stone, quartz * (0.46 + 0.44 * plane + 0.5 * cell.x) + ridge * (0.18 + flash), core);
    }
    float outline = 1.0 - smoothstep(1.085 - w, 1.085 + w, field);
    float glow = exp(-1.9 * length(p - vec2(-0.42, 0.24)));
    vec3 backdrop = vec3(0.013, 0.020, 0.025) * (1.0 + 0.4 * uv.y);
    vec3 color = mix(backdrop, stone * (0.74 + BACKLIGHT * glow), outline);
#if DEBUG_MODE == 3
    color = outline * vec3(core, (1.0 - core) * (1.0 - rind), rind);
#endif
    fragColor = vec4(linearToSrgb(tonemapNeutral(color)) + ditherTPDF(fragCoord, iFrame), 1.0);
}
