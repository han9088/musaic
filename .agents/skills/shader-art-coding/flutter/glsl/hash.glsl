//! hash: portable float-only lattice hashes for Flutter runtime effects.
//! Preserve the generic hashNM API and floor integer-valued inputs, including negative coordinates.
//! The bounded modular mixer repeats every 4093 cells per axis. It is not the integer PCG implementation,
//! does not reproduce PCG images, and makes no cross-GPU bit-exactness or statistical quality guarantee.
//! Keep large worlds in a local coordinate frame; pass persistent IDs/seeds from Dart when identity matters.

/// Bounded polynomial permutation used by the Flutter lattice hashes.
/// @use portable procedural seeds without unsigned arithmetic, texture tables or sine hashes
float flutterHashPermute(float value) {
    // 先限制输入范围，再分别取模，避免整数式哈希依赖无符号运算和溢出。
    float x = mod(floor(value), 4093.0);
    float x2 = mod(x * x, 4093.0);
    float x4 = mod(x2 * x2, 4093.0);
    return mod(mod(x4 * x, 4093.0) * 109.0 + 853.0, 4093.0);
}

/// Random float in [0,1) from an integer-valued scalar; period 4093.
/// @use stable per-cell variation, instance seeds
/// @range [0,1)
float hash11(float p) { return flutterHashPermute(p) / 4093.0; }

/// Random float in [0,1) from an integer-valued 2D cell ID.
/// @use procedural color, height, stars, tiles
/// @range [0,1)
float hash12(vec2 p) {
    vec2 q = mod(floor(p), 4093.0);
    return flutterHashPermute(q.x + flutterHashPermute(q.y + 157.0)) / 4093.0;
}

/// Random float in [0,1) from an integer-valued 3D cell ID.
/// @use voxel variation, per-pixel-per-frame grain
/// @range [0,1)
float hash13(vec3 p) {
    vec3 q = mod(floor(p), 4093.0);
    return flutterHashPermute(q.x + flutterHashPermute(q.y + flutterHashPermute(q.z + 271.0))) / 4093.0;
}

/// Two random values in [0,1) from an integer-valued 2D cell ID.
/// @use Voronoi feature points, 2D jitter, random gradients
/// @range [0,1)^2
vec2 hash22(vec2 p) {
    return vec2(hash12(p), hash12(p.yx + vec2(101.0, 947.0)));
}

/// Three random values in [0,1) from an integer-valued 3D cell ID.
/// @use 3D noise, Voronoi points, cell colors
/// @range [0,1)^3
vec3 hash33(vec3 p) {
    return vec3(hash13(p), hash13(p.yzx + vec3(101.0, 947.0, 37.0)),
                hash13(p.zxy + vec3(631.0, 223.0, 1451.0)));
}

/// Four random values in [0,1) from an integer-valued 4D cell ID.
/// @use per-frame/per-sample seeds, stochastic sampling
/// @range [0,1)^4
vec4 hash44(vec4 p) {
    vec4 q = mod(floor(p), 4093.0);
    return vec4(hash13(q.xyz + flutterHashPermute(q.w + 17.0)),
                hash13(q.yzw + flutterHashPermute(q.x + 103.0)),
                hash13(q.zwx + flutterHashPermute(q.y + 967.0)),
                hash13(q.wxy + flutterHashPermute(q.z + 211.0)));
}

/// Three random values in [0,1) from an integer-valued 2D cell ID.
/// @use per-tile color, offset, rotation and scale
/// @range [0,1)^3
vec3 hash32(vec2 p) {
    return vec3(hash12(p), hash12(p.yx + vec2(101.0, 947.0)),
                hash12(p + vec2(631.0, 223.0)));
}
