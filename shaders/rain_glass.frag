#version 460 core

#include <flutter/runtime_effect.glsl>

// Required first vec2 uniform and sampler2D for Flutter ImageFilter.shader.
uniform vec2 u_size;
uniform float u_time;
uniform float u_rain_amount; // 0.15 .. 1.0
uniform float u_fog_amount;  // 0.0  .. 1.0
uniform float u_is_dark;     // 1.0 dark theme, 0.0 light theme
uniform sampler2D u_texture;

out vec4 frag_color;

// Fast deterministic hashes (no sin-precision drift on mobile GPUs).
float hash12(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

vec3 hash32(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
  p3 += dot(p3, p3.yxz + 33.33);
  return fract((p3.xxy + p3.yzz) * p3.zyx);
}

// Smooth pulse used for static condensation droplets accumulating and fading.
float saw(float b, float t) {
  return smoothstep(0.0, b, t) * smoothstep(1.0, b, t);
}

// Converts Flutter screen-space UV (y=0 top -> y=1 bottom) to sampler UV.
// On Flutter 3.47+, Impeller OpenGL ES stores ImageFilter.shader input
// textures top-down just like Vulkan and Metal, so flipping Y here inverts
// the backdrop vertically.
vec2 toTexUV(vec2 suv) {
  return suv;
}

// Layer of static micro-droplets condensing on the glass surface.
float staticDrops(vec2 uv, float t) {
  vec2 st = uv * 34.0;
  vec2 id = floor(st);
  vec2 gv = fract(st) - 0.5;
  vec3 n = hash32(id);

  // Jitter each micro-droplet inside its cell.
  vec2 p = (n.xy - 0.5) * 0.72;
  float d = length(gv - p);

  // Gradual condensation & disappearance cycle.
  float fade = saw(0.04, fract(t * 0.035 + n.z));
  float size = 0.08 + 0.14 * fract(n.z * 17.3);
  float c = smoothstep(size, 0.0, d) * fract(n.z * 9.7) * fade;
  return c;
}

// One layer of sliding hero raindrops + pinned trail beads + wiped fog ribbon.
// Coordinate convention: +y points DOWNWARD (matching Flutter screen space).
// Returns vec2(dropHeight, fogClearMask).
vec2 dropLayer(vec2 uv, float t) {
  vec2 baseUV = uv;

  // Tall vertical cells so each drop has a long downward sliding track.
  vec2 aspect = vec2(2.0, 1.0);
  vec2 st = uv * aspect;

  // Scroll cells downward (+y) as time advances.
  st.y -= t * 0.25;

  // Stagger every other column vertically.
  vec2 id = floor(st);
  float colOffset = hash12(vec2(id.x, 13.7));
  st.y += colOffset;

  id = floor(st);
  float n = hash12(id);
  vec2 gv = fract(st) - 0.5;

  // Stick-slip motion inside the cell: fast gravity plunge, then brief pause.
  float dropT = t + n * 6.2831853;
  float dropY = sin(dropT + sin(dropT + sin(dropT) * 0.5)) * 0.42;

  // Meandering horizontal wiggle pinned to glass Y so trails stay aligned.
  float w = baseUV.y * 10.0;
  float x = (n - 0.5) * 0.8;
  x += (0.4 - abs(x)) * sin(3.0 * w) * pow(sin(w), 6.0) * 0.45;

  // Main hero drop with plump rounded bottom and softly tapered upper tail.
  vec2 dropPos = (gv - vec2(x, dropY)) / aspect;
  float taper = 1.0 + 0.32 * clamp(-dropPos.y * 18.0, 0.0, 1.0);
  float dropDist = length(vec2(dropPos.x * taper, dropPos.y));
  float mainDrop = smoothstep(0.052, 0.018, dropDist);

  // Trail beads pinned to fixed glass coordinates above the hero drop.
  // Because st.y scrolls by -t * 0.25, adding +t * 0.25 keeps beads stationary.
  vec2 trailPos = (gv - vec2(x, -t * 0.25)) / aspect;
  trailPos.y = (fract(trailPos.y * 8.0) - 0.5) / 8.0;
  float trailBead = smoothstep(0.030, 0.008, length(trailPos));

  // Mask trail above the main drop (dropPos.y < 0) and fade near cell top (-0.5).
  float aboveDrop = smoothstep(-0.04, 0.04, -dropPos.y);
  float tailFade = smoothstep(-0.5, dropY, gv.y);
  float fogTrail = aboveDrop * tailFade;
  trailBead *= fogTrail * 0.65;

  // Narrow wet ribbon where the sliding drop wiped condensation off the glass.
  float fogTrack = fogTrail * smoothstep(0.056, 0.026, abs(dropPos.x));

  // Combine main dome and trail beads with smooth liquid union.
  float m = max(mainDrop, trailBead);
  float clearMask = max(fogTrack, mainDrop);
  return vec2(m, clearMask);
}

// Evaluates combined multi-layer raindrop height and fog-clear mask.
vec2 rainField(vec2 uv, float t, float rainAmount) {
  float s = staticDrops(uv, t) * smoothstep(0.05, 0.85, rainAmount);
  vec2 l1 = dropLayer(uv * 2.35, t * 0.85) * smoothstep(0.10, 0.75, rainAmount);
  vec2 l2 = dropLayer(uv * 3.85 + vec2(1.37, 2.91), t * 1.12) *
            smoothstep(0.35, 1.0, rainAmount);

  // Smoothly blend overlapping droplets so touching drops form liquid bridges.
  float combined = s * 0.72 + l1.x + l2.x * 0.82;
  float height = smoothstep(0.28, 0.96, combined);
  float clearMask = clamp(max(l1.y, l2.y * 0.85) + height * 0.95, 0.0, 1.0);
  return vec2(height, clearMask);
}

// Interleaved gradient noise for banding-free per-pixel blur kernel rotation.
float interleavedGradientNoise(vec2 pixelPos) {
  vec3 magic = vec3(0.06711056, 0.00583715, 52.9829189);
  return fract(magic.z * fract(dot(pixelPos, magic.xy)));
}

// Rotated 8-tap Poisson disk blur for realistic window condensation mist.
vec3 sampleBlurred(vec2 uv, float radius, vec2 pixelPos) {
  if (radius <= 0.0005) {
    return texture(u_texture, toTexUV(clamp(uv, 0.002, 0.998))).rgb;
  }

  float angle = interleavedGradientNoise(pixelPos) * 6.2831853;
  float ca = cos(angle);
  float sa = sin(angle);
  mat2 rot = mat2(ca, -sa, sa, ca);

  // Aspect-normalized blur step so bokeh remains circular on portrait screens.
  vec2 texelScale = vec2(min(u_size.x, u_size.y)) / u_size;
  vec2 r = radius * texelScale;

  vec3 acc = texture(u_texture, toTexUV(clamp(uv, 0.002, 0.998))).rgb * 0.20;
  acc += texture(u_texture, toTexUV(clamp(uv + (rot * vec2( 0.92,  0.38)) * r, 0.002, 0.998))).rgb * 0.10;
  acc += texture(u_texture, toTexUV(clamp(uv + (rot * vec2(-0.38,  0.92)) * r, 0.002, 0.998))).rgb * 0.10;
  acc += texture(u_texture, toTexUV(clamp(uv + (rot * vec2(-0.92, -0.38)) * r, 0.002, 0.998))).rgb * 0.10;
  acc += texture(u_texture, toTexUV(clamp(uv + (rot * vec2( 0.38, -0.92)) * r, 0.002, 0.998))).rgb * 0.10;
  acc += texture(u_texture, toTexUV(clamp(uv + (rot * vec2( 0.35, -0.35)) * r, 0.002, 0.998))).rgb * 0.10;
  acc += texture(u_texture, toTexUV(clamp(uv + (rot * vec2(-0.35,  0.35)) * r, 0.002, 0.998))).rgb * 0.10;
  acc += texture(u_texture, toTexUV(clamp(uv + (rot * vec2( 0.35,  0.35)) * r, 0.002, 0.998))).rgb * 0.10;
  acc += texture(u_texture, toTexUV(clamp(uv + (rot * vec2(-0.35, -0.35)) * r, 0.002, 0.998))).rgb * 0.10;
  return acc;
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 safeSize = max(u_size, vec2(1.0));
  vec2 screenUV = fragCoord / safeSize;
  float minDim = min(safeSize.x, safeSize.y);
  vec2 aspectUV = (fragCoord - 0.5 * safeSize) / minDim;

  float t = u_time;
  float rainAmount = clamp(u_rain_amount, 0.15, 1.0);
  float fogAmount = clamp(u_fog_amount, 0.0, 1.0);

  // Finite-difference height field for continuous liquid normals across drops.
  // grad points inward toward droplet peaks (ideal for convex-lens inversion).
  float eps = 0.0025;
  vec2 center = rainField(aspectUV, t, rainAmount);
  float hx = rainField(aspectUV + vec2(eps, 0.0), t, rainAmount).x;
  float hy = rainField(aspectUV + vec2(0.0, eps), t, rainAmount).x;

  float dropHeight = center.x;
  float fogClear = center.y;
  vec2 grad = vec2(hx - dropHeight, hy - dropHeight);

  // Curved lens UV refraction through water dome.
  vec2 refractOffset = grad * 0.38;
  vec2 refractedUV = clamp(screenUV + refractOffset, 0.002, 0.998);

  // Fog blur disappears inside raindrops and along freshly wiped wet tracks.
  float mistFactor = fogAmount * (1.0 - fogClear * 0.92);
  float blurRadius = mistFactor * 0.016;

  vec3 col;
  if (dropHeight > 0.03) {
    // Crisp refracted sample with subtle micro-dispersion along steep drop edges.
    vec2 disp = grad * 0.025;
    float rCh = texture(u_texture, toTexUV(clamp(refractedUV + disp, 0.002, 0.998))).r;
    float gCh = texture(u_texture, toTexUV(refractedUV)).g;
    float bCh = texture(u_texture, toTexUV(clamp(refractedUV - disp, 0.002, 0.998))).b;
    vec3 sharpDrop = vec3(rCh, gCh, bCh);

    // Smooth transition at droplet rim against foggy glass.
    vec3 glassBg = sampleBlurred(screenUV, blurRadius, fragCoord);
    col = mix(glassBg, sharpDrop, smoothstep(0.03, 0.22, dropHeight));
  } else {
    col = sampleBlurred(screenUV, blurRadius, fragCoord);
  }

  // Delicate condensation mist veil that lifts cleanly on wiped tracks.
  vec3 mistTint = mix(vec3(0.95, 0.97, 1.0), vec3(0.72, 0.80, 0.92), u_is_dark);
  float mistAlpha = mistFactor * mix(0.16, 0.10, u_is_dark);
  col = mix(col, mistTint, mistAlpha);

  // 3D optical shading on droplets: top-left specular, lower caustic, rim shade.
  float slope = length(grad);
  if (slope > 0.001 || dropHeight > 0.02) {
    // Outward dome normal (-grad points radially outward from peak).
    vec3 n3 = normalize(vec3(-grad * 16.0, 1.0));
    vec3 lightDir = normalize(vec3(-0.42, -0.72, 0.55));
    vec3 viewDir = vec3(0.0, 0.0, 1.0);
    vec3 halfVec = normalize(lightDir + viewDir);

    float spec = pow(max(dot(n3, halfVec), 0.0), 46.0);
    float fresnel = pow(1.0 - max(n3.z, 0.0), 2.2);
    float caustic = max(dot(n3.xy, vec2(0.18, 0.92)), 0.0) * dropHeight;
    float upperShade = max(dot(n3.xy, vec2(-0.15, -0.95)), 0.0) * dropHeight;

    // Gentle contact shadow on light backgrounds so droplets stay tactile.
    float shadowStrength = mix(0.15, 0.08, u_is_dark);
    col *= 1.0 - upperShade * shadowStrength;

    // Focused caustic inside droplet belly + crisp top-left specular highlight.
    float specBoost = mix(0.55, 0.72, u_is_dark);
    col += vec3(0.96, 0.98, 1.0) * (spec * specBoost + fresnel * 0.16 * dropHeight);
    col += vec3(1.0, 0.98, 0.93) * caustic * mix(0.08, 0.14, u_is_dark);
  }

  frag_color = vec4(clamp(col, 0.0, 1.0), 1.0);
}
