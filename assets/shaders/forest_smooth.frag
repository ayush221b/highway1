// Averages every four by four pixels that lie at the same distance.
uniform sampler2D picture;

uniform SmoothInfo {
  vec4 texel;
}
info;

in vec2 v_uv;
out vec4 frag_color;

void main() {
  highp vec4 here = texture(picture, v_uv);
  vec3 sum = vec3(0.0);
  float all = 0.0, slack = 1.0 / (0.12 + 0.03 * here.w);
  for (int j = -2; j < 2; j++) {
    for (int i = -2; i < 2; i++) {
      highp vec4 s = texture(picture, v_uv + (vec2(float(i), float(j)) + 0.5) * info.texel.xy + 0.5 * info.texel.xy);
      float w = max(0.001, 1.0 - abs(s.w - here.w) * slack);
      sum += s.xyz * w;
      all += w;
    }
  }
  frag_color = vec4(sum / all, here.w);
}
