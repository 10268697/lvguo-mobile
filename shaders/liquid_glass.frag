#include <flutter/runtime_effect.glsl>

uniform vec2 u_size;
uniform float u_radius;
uniform float u_dark;
uniform float u_refract;
uniform sampler2D u_texture_input;

out vec4 frag_color;

float sdRoundedBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec2 sampleUv(vec2 px) {
  return clamp(px / max(u_size, vec2(1.0)), vec2(0.001), vec2(0.999));
}

vec3 boostSaturation(vec3 c, float sat) {
  float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
  return clamp(mix(vec3(luma), c, sat), 0.0, 1.0);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 halfSize = u_size * 0.5;
  vec2 p = frag - halfSize;
  float minDim = min(u_size.x, u_size.y);
  float r = clamp(u_radius, 2.0, min(halfSize.x, halfSize.y));

  // Rounded-box SDF: negative inside glass, 0 on outer rim
  float d = sdRoundedBox(p, halfSize, r);
  float distIn = max(-d, 0.0);

  // Curved convex glass bezel width (~38% of glass thickness, DPI-independent)
  float bezel = clamp(minDim * 0.38, 16.0, minDim * 0.48);
  float edgeT = clamp(1.0 - distIn / bezel, 0.0, 1.0);

  // Outward unit normal via analytic finite difference
  float eps = max(minDim * 0.008, 1.0);
  float dx = sdRoundedBox(p + vec2(eps, 0.0), halfSize, r) - sdRoundedBox(p - vec2(eps, 0.0), halfSize, r);
  float dy = sdRoundedBox(p + vec2(0.0, eps), halfSize, r) - sdRoundedBox(p - vec2(0.0, eps), halfSize, r);
  vec2 n = vec2(dx, dy);
  float nLen = length(n);
  n = nLen > 0.0001 ? (n / nLen) : vec2(0.0, -1.0);

  // Real convex glass lens profile:
  // 1) Gentle interior magnification (thick crystal glass slab)
  vec2 magPx = halfSize + p * (1.0 - 0.035 * u_refract);
  // 2) Strong Snell-like curved rim refraction bending background inward
  float domeCurve = pow(edgeT, 1.65);
  float refractPx = domeCurve * (minDim * 0.24 * u_refract);
  vec2 refractedPx = magPx - n * refractPx;

  // Crisp optical chromatic dispersion along the curved bezel (prism R/G/B split)
  float dispPx = pow(edgeT, 1.9) * (minDim * 0.022 * u_refract);
  vec2 rUv = sampleUv(refractedPx - n * dispPx);
  vec2 gUv = sampleUv(refractedPx);
  vec2 bUv = sampleUv(refractedPx + n * dispPx);

  vec3 col = vec3(
    texture(u_texture_input, rUv).r,
    texture(u_texture_input, gUv).g,
    texture(u_texture_input, bUv).b
  );

  // Keep crystal clarity & vibrant color (never muddy/milky)
  col = boostSaturation(col, u_dark > 0.5 ? 1.18 : 1.22);

  // Ultra-subtle optical glass body tint (transparent glass, NOT frosted milk)
  if (u_dark > 0.5) {
    col = mix(col, vec3(0.04, 0.06, 0.09), 0.16);
  } else {
    col = mix(col, vec3(0.98, 1.0, 0.99), 0.07);
  }

  // Directional Fresnel specular reflection + sharp glass rim caustic
  vec2 lightDir = normalize(vec2(-0.55, -0.83));
  float fresnel = pow(edgeT, 3.2);
  float specTop = pow(max(dot(-n, lightDir), 0.0), 2.0) * pow(edgeT, 2.8);
  float specBot = pow(max(dot(n, lightDir), 0.0), 2.4) * pow(edgeT, 3.4);
  // Razor-thin specular rim right on the glass edge
  float sharpRim = smoothstep(0.84, 1.0, edgeT);
  // Subtle dark internal refraction line just inside the outer rim for physical glass depth
  float innerDepth = smoothstep(0.62, 0.80, edgeT) * (1.0 - smoothstep(0.80, 0.94, edgeT));

  if (u_dark > 0.5) {
    col -= vec3(0.06) * innerDepth;
    col += vec3(0.92, 0.97, 1.0) * (specTop * 0.36 + specBot * 0.16 + sharpRim * 0.30 + fresnel * 0.06);
  } else {
    col -= vec3(0.05, 0.06, 0.05) * innerDepth;
    col += vec3(1.0) * (specTop * 0.44 + specBot * 0.22 + sharpRim * 0.46 + fresnel * 0.08);
  }

  frag_color = vec4(clamp(col, 0.0, 1.0), 1.0);
}
