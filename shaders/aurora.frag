#version 460 core
#include <flutter/runtime_effect.glsl>

// Northern lights above a dark ground. The same colours, seed and time give
// the same picture on every phone.

precision highp float;

uniform vec2 uSize;
uniform float uTime;
uniform float uPower;
uniform vec3 uFirst;
uniform vec3 uSecond;
uniform vec3 uThird;
uniform vec2 uSeed;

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
  vec3 col = mix(vec3(0.020, 0.022, 0.050), vec3(0.045, 0.050, 0.105), u.y);

  vec2 grid = vec2(pixel.x, uSize.y - pixel.y) / uSize.x * 46.0;
  float star = hash(floor(grid));
  col += step(0.982, star) * (1.0 - smoothstep(0.0, 0.16, length(fract(grid) - 0.5))) *
         (0.35 + 0.35 * sin(uTime * 1.3 + star * 900.0)) * u.y;

  vec3 light = curtain(u, uSecond, 0.0, 0.70, 1.0) +
               curtain(u, uFirst, 1.0, 0.60, 1.7) * 1.05 +
               curtain(u, uThird, 2.0, 0.80, 2.3) * 0.95;
  light += (uFirst * 0.10 + uThird * 0.07) * smoothstep(0.15, 0.75, u.y);
  light *= smoothstep(0.46, 0.60, u.y);
  light = max(mix(vec3(dot(light, vec3(0.33))), light, 1.35), 0.0);

  col = 1.0 - exp(-(col + light * uPower) * 1.55);
  // Hides the steps between dark shades.
  col += (hash(pixel) - 0.5) / 255.0;
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
