#version 460 core
#include <flutter/runtime_effect.glsl>

// A breath of the light of aurora.frag, clear around it. A program of its own:
// with both in one, a slow graphics chip needs minutes to prepare it.
// hash, noise and curtain are the same as there.

precision highp float;

uniform vec2 uSize;
uniform float uTime;
uniform vec3 uFirst;
uniform vec3 uSecond;
uniform vec3 uThird;
uniform vec2 uSeed;
// Never denser than this.
uniform float uBreath;

out vec4 fragColor;

// Without sin(), whose last digits differ between graphics chips.
float hash(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
             mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

vec3 curtain(vec2 u, vec3 colour, float z, float y0, float bend) {
  float w = u.x * (1.1 + 0.3 * z) + z * 3.7 + uSeed.x * bend;
  float y = y0 + 0.10 * sin(w * 2.3 + uTime * 0.22 + uSeed.y * bend) +
            0.16 * (noise(vec2(w * 1.6 - uTime * 0.07, z * 5.0 + uSeed.x)) - 0.5);
  float d = u.y - y;
  float ray = 0.35 + 0.65 * noise(vec2(w * 15.0 + noise(vec2(w * 4.0, uTime * 0.12)) * 2.5,
                                       uTime * 0.16 + z * 9.0));
  ray *= 0.65 + 0.5 * noise(vec2(w * 2.1 + uTime * 0.09, z * 3.0));
  float len = 2.6 + 1.8 * noise(vec2(w * 3.1, z + uTime * 0.05));
  float above = max(d, 0.0);
  float glow = smoothstep(-0.05, 0.035, d) * exp(-above * len * 2.1);
  float foot = exp(-abs(d - 0.01) * 34.0) * 0.5;
  return mix(colour, uFirst, exp(-above * 7.0) * 0.45) * glow * ray + colour * foot * ray;
}

void main() {
  vec2 pixel = FlutterFragCoord().xy;
  vec2 u = vec2(pixel.x / uSize.x, 1.0 - pixel.y / uSize.y);
  vec3 sum = curtain(u, uSecond, 0.0, 0.70, 1.0) +
             curtain(u, uFirst, 1.0, 0.55, 1.7) +
             curtain(u, uThird, 2.0, 0.85, 2.3);
  float lit = max(sum.r, max(sum.g, sum.b));
  vec3 colour = clamp((sum + uFirst * 0.3) / (lit + 0.3), 0.0, 1.0);
  // Every factor is at most 1: text above it stays readable.
  float a = uBreath * smoothstep(0.02, 0.85, u.y) *
            (0.55 + 0.45 * clamp(lit, 0.0, 1.0)) *
            (0.7 + 0.3 * noise(vec2(u.x * 2.5 - uTime * 0.09 + uSeed.x,
                                    uTime * 0.05 + uSeed.y)));
  // Premultiplied, as Flutter expects it.
  fragColor = vec4(colour * a, a);
}
