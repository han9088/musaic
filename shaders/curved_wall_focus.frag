#include <flutter/runtime_effect.glsl>

uniform vec2 u_textureSize;
uniform vec2 u_viewport;
uniform float u_progress;
uniform float u_layerTop;
uniform sampler2D u_scene;
out vec4 fragColor;

vec3 sampleScene(vec2 uv) {
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(u_scene, uv).rgb;
}

void main() {
  vec2 uv = FlutterFragCoord().xy / u_textureSize;
  float layerHeight = u_viewport.y - u_layerTop;
  vec2 pixel = vec2(uv.x * u_viewport.x, u_layerTop + uv.y * layerHeight);
  vec3 rgb = vec3(0.);
  if (pixel.y >= u_viewport.y * .5 * u_progress) {
    float wallHeight = u_viewport.y * .5;
    float focal = wallHeight * .92;
    float angle = (pixel.x - u_viewport.x * .5) / focal;
    float q = max(.0001, (pixel.y - wallHeight * 1.045) / focal - .065 * .85 * angle * angle);
    float B = q * 5. - 2.65 + .85;
    float z = min(65., 26.5 / (sqrt(B * B + 53. * q) + B));
    float far = .58 * (1. - smoothstep(1. / 22., 1. / 3.5, 1. / z));
    float side = .35 * smoothstep(.60, 1., abs(2. * uv.x - 1.));
    float scale = u_textureSize.y / layerHeight;
    float raw = 2.5 * scale * (1. - (1. - far) * (1. - side)) * u_progress;
    float radius = raw * inversesqrt(1. + raw * raw / (9. * scale * scale));
    if (radius < .001) {
      rgb = sampleScene(uv);
    } else {
      rgb = sampleScene(uv) * .16;
      vec2 stepSize = radius / u_textureSize;
      for (int i = 0; i < 6; i++) {
        float radians = float(i) * 1.0471975512;
        vec2 inner = vec2(cos(radians), sin(radians));
        vec2 outer = vec2(.8660254 * inner.x - .5 * inner.y, .5 * inner.x + .8660254 * inner.y);
        rgb += sampleScene(uv + inner * stepSize * .60) * .10;
        rgb += sampleScene(uv + outer * stepSize * 1.25) * .04;
      }
    }
  }
  fragColor = vec4(rgb, 1.);
}
