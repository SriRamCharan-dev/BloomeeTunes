#include <flutter/runtime_effect.glsl>

// Impeller supplies the clipped backdrop and its dimensions in physical pixels.
uniform vec2 sizePx;
uniform vec4 bounds;
uniform sampler2D scene;
out vec4 fragColor;

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 extent = bounds.zw;
  vec2 local = p - mix((sizePx - extent) * 0.5, bounds.xy, step(extent + vec2(6.0), sizePx));
  float radius = min(extent.x, extent.y) * 0.5;
  vec2 centered = local - extent * 0.5;
  vec2 axis = extent * 0.5 - radius;
  vec2 delta = centered - clamp(centered, -axis, axis);
  float r = length(delta);
  vec2 normal = delta / max(r, 0.001);
  float edge = smoothstep(0.55, 1.0, r / radius);

  // Sample towards the optical centre along the curved perimeter (liquid lens refraction).
  vec2 uv = (p - normal * (radius * 0.24 * edge)) / sizePx;

  // Golden-angle disk diffusion matching CSS backdrop-filter: blur(25px) saturate(165%).
  vec2 direction = vec2(1.0, 0.0);
  mat2 rotation = mat2(-0.737369, 0.675490, -0.675490, -0.737369);
  vec3 rgb = texture(scene, clamp(uv, vec2(0.0), vec2(1.0))).rgb;
  vec2 spread = min(radius * 0.38, 28.0) / sizePx;
  for (int i = 0; i < 24; ++i) {
    direction = rotation * direction;
    float distanceFromCenter = sqrt((float(i) + 0.5) / 24.0);
    rgb += texture(
      scene,
      clamp(uv + direction * spread * distanceFromCenter, vec2(0.0), vec2(1.0))
    ).rgb;
  }
  rgb *= 0.04;

  // Saturate backdrop color (Afterglow saturate(165%)) while compressing highlights.
  float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
  rgb = mix(vec3(luma), rgb, 1.62);
  rgb = max(rgb, vec3(0.0));

  // Subtle obsidian-violet base tint rgb(15, 12, 20) + chromatic bevel sheen.
  float bevel = pow(abs(dot(normal, vec2(-0.48, -0.877))), 4.5);
  float angle = atan(centered.y, centered.x);
  vec3 chromaticRim = mix(
    vec3(0.855, 0.820, 1.000), // #DAD1FF lavender
    vec3(1.000, 0.784, 0.859), // #FFC8DB rose
    0.5 + 0.5 * sin(angle * 2.0 + 0.32)
  );

  vec3 color = rgb * (0.95 / (1.0 + 1.35 * luma))
      + vec3(0.032, 0.025, 0.045)
      + edge * (0.02 + 0.14 * bevel)
      + smoothstep(0.82, 1.0, r / radius) * chromaticRim * 0.10;

  fragColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}
