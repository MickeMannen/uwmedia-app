#version 460 core

// A photo's style on the live preview (spec §10.261): the picture looked
// up in the style's table with trilinear interpolation and mixed with the
// picture as it was, as applyColorStyle in
// lib/core/color/color_styles.dart does. The table comes as a picture of
// size² x size pixels, the point (r, g, b) at x = r + b × size, y = g.
// Kept in step with the Dart by test/color/color_shader_test.dart.

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform float uLutSize;
uniform float uStrength;
uniform sampler2D uImage;
uniform sampler2D uLut;

out vec4 fragColor;

// The table's point (r, g, b), read at its pixel's centre.
vec3 point(float r, float g, float b) {
  vec2 at = vec2(r + b * uLutSize + 0.5, g + 0.5) /
      vec2(uLutSize * uLutSize, uLutSize);
  return texture(uLut, at).rgb;
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec4 source = texture(uImage, uv);
  vec3 c = source.a > 0.0 ? clamp(source.rgb / source.a, 0.0, 1.0) : source.rgb;
  // The byte the Dart reads, then its place in the table.
  vec3 f = floor(c * 255.0 + 0.5) * ((uLutSize - 1.0) / 255.0);
  vec3 lo = min(floor(f), vec3(uLutSize - 2.0));
  vec3 d = f - lo;
  vec3 c00 = mix(point(lo.r, lo.g, lo.b), point(lo.r + 1.0, lo.g, lo.b), d.r);
  vec3 c10 = mix(point(lo.r, lo.g + 1.0, lo.b), point(lo.r + 1.0, lo.g + 1.0, lo.b), d.r);
  vec3 c01 = mix(point(lo.r, lo.g, lo.b + 1.0), point(lo.r + 1.0, lo.g, lo.b + 1.0), d.r);
  vec3 c11 = mix(point(lo.r, lo.g + 1.0, lo.b + 1.0), point(lo.r + 1.0, lo.g + 1.0, lo.b + 1.0), d.r);
  vec3 styled = mix(mix(c00, c10, d.g), mix(c01, c11, d.g), d.b);
  vec3 was = floor(c * 255.0 + 0.5) / 255.0;
  vec3 v = was + (styled - was) * uStrength;
  fragColor = vec4(floor(v * 255.0 + 0.5) / 255.0, 1.0);
}
