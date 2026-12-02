#version 460 core
#include <flutter/runtime_effect.glsl>

// RCAS (robust contrast adaptive sharpening) from AMD FidelityFX FSR 1.0, run on
// its own rather than after EASU. This is the native-AA path: the frame is
// sharpened without being resized, so a camera that already streams at the size
// it is shown at still gains detail. RCAS solves for the largest amount of
// sharpening the local contrast allows before it would clip, which is why it
// does not halo the way a fixed unsharp mask does.

uniform vec2 uOutputSize;  // size of the area being drawn, in pixels
uniform vec2 uInputSize;   // size of the camera frame, in pixels
uniform float uSharpness;  // sharpness in stops, 0 being the sharpest
uniform sampler2D uTexture;

out vec4 fragColor;

// FSR stops sharpening here, past which results look unnatural.
const float kRcasLimit = 0.25 - (1.0 / 16.0);

// Reads the texel at [texel], counted in source pixels.
vec3 tap(vec2 texel) {
  return texture(uTexture, (texel + vec2(0.5)) / uInputSize).rgb;
}

void main() {
  // Where this output pixel lands in the frame. At 1:1 this is the pixel
  // itself, so the neighbourhood below is the frame's own 3x3 block.
  vec2 p = floor(FlutterFragCoord().xy) * (uInputSize / uOutputSize);

  vec3 e = tap(p);
  vec3 b = tap(p + vec2(0.0, -1.0));
  vec3 d = tap(p + vec2(-1.0, 0.0));
  vec3 f = tap(p + vec2(1.0, 0.0));
  vec3 h = tap(p + vec2(0.0, 1.0));

  // How much headroom the pixel has before it clips, against local contrast.
  vec3 mn4 = min(min(min(b, d), f), h);
  vec3 mx4 = max(max(max(b, d), f), h);
  vec3 hitMin = min(mn4, e) / max(4.0 * mx4, 1e-5);
  vec3 hitMax = (1.0 - max(mx4, e)) / min(4.0 * mn4 - 4.0, -1e-5);

  vec3 lobe = max(-hitMin, hitMax);
  float sharpness = max(-kRcasLimit, min(max(lobe.r, max(lobe.g, lobe.b)), 0.0)) *
                    exp2(-uSharpness);

  fragColor = vec4(((b + d + h + f) * sharpness + e) / (4.0 * sharpness + 1.0), 1.0);
}
