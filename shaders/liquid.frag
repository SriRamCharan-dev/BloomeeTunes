#include <flutter/runtime_effect.glsl>

// Impeller supplies the clipped backdrop and its dimensions in physical pixels.
uniform vec2 sizePx;
uniform vec4 bounds;
uniform sampler2D scene;
out vec4 fragColor;

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 extent = bounds.zw;
  vec2 local = p - mix((sizePx-extent)*0.5,bounds.xy,step(extent+vec2(6.0),sizePx));
  float radius = min(extent.x, extent.y) * 0.5;
  vec2 centered = local - extent * 0.5;
  vec2 axis = extent * 0.5 - radius;
  vec2 delta = centered - clamp(centered, -axis, axis);
  float r = length(delta);
  vec2 normal = delta / max(r, 0.001);
  float edge = smoothstep(0.57, 1.0, r / radius);
  // Sample towards the optical centre along the capsule's curved perimeter.
  vec2 uv = (p - normal * (radius * 0.22 * edge)) / sizePx;
  // Backdrop input is already oriented like the framebuffer on the
  // Android GLES and Vulkan paths. Avoid reflecting the far screen edge.
  // Soft diffusion over a golden-angle disk, keeping the control's glyphs
  // completely out of this pass.
  vec2 direction = vec2(1.0,0.0);
  mat2 rotation = mat2(-0.737369, 0.675490, -0.675490, -0.737369);
  vec3 rgb = texture(scene, uv).rgb;
  vec2 spread = min(radius * 0.34, 26.0) / sizePx;
  for (int i = 0; i < 24; ++i) {
    direction = rotation * direction;
    float distanceFromCenter = sqrt((float(i)+0.5)/24.0);
    rgb += texture(scene,clamp(uv + direction * spread * distanceFromCenter,vec2(0.0),vec2(1.0))).rgb;
  }
  rgb *= 0.04;
  float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
  // Compress bright artwork under white glyphs without losing its hue.
  float bevel = pow(abs(dot(normal,vec2(-0.48,-0.877))), 5.0);
  vec3 color = rgb * (1.22 / (1.0 + 1.55*luma)) + vec3(0.043,0.047,0.066)
      + edge * (0.025 + 0.17 * bevel);
  fragColor = vec4(clamp(color,0.0,1.0),1.0);
}
