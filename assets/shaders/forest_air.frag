// Lays the shade between things and the lit mist over the finished picture.
uniform sampler2D input_color;
uniform sampler2D input_depth;
uniform sampler2D air;

uniform AirInfo {
  highp vec4 size;    // of the small picture: pixels, and one over them
  vec4 shade;         // colour of what light is left in a corner, strength
  vec4 mist;          // light of the sky in the mist, haze per metre already in the picture
  vec4 sun;           // light of the sun in the mist, how much of it goes to all sides
  highp vec4 right;   // to the sun, seen from the camera; w extent of the view
  highp vec4 up;
}
info;

in vec2 v_uv;
out vec4 frag_color;

void main() {
  vec4 color = texture(input_color, v_uv);
  highp float z = texture(input_depth, v_uv).r;
  highp vec2 at = v_uv * info.size.xy - 0.5, cell = floor(at);
  vec2 f = at - cell;
  vec3 sum = vec3(0.0);
  float all = 0.0;
  for (int i = 0; i < 4; i++) {
    vec2 o = vec2(mod(float(i), 2.0), floor(float(i) * 0.5));
    highp vec4 s = texture(air, (cell + o + 0.5) * info.size.zw);
    vec2 b = mix(1.0 - f, f, o);
    float w = (b.x * b.y + 0.01) / (0.02 + abs(s.w - z) / z);
    sum += s.xyz * w;
    all += w;
  }
  sum /= all;
  vec3 view = normalize(vec3((2.0 * v_uv.x - 1.0) * info.right.w, (1.0 - 2.0 * v_uv.y) * info.up.w, 1.0));
  float along = dot(view, info.right.xyz);
  float g = 0.5, glow = (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * along, 1.5);
  float seen = exp(-info.mist.w * z) * info.shade.w;
  vec3 dark = mix(vec3(sum.x), vec3(1.0), info.shade.rgb * (1.0 - sum.x));
  color.rgb *= mix(vec3(1.0), dark, seen);
  color.rgb = color.rgb * (1.0 - sum.z) + info.mist.rgb * sum.z
            + info.sun.rgb * (info.sun.w + (1.0 - info.sun.w) * glow) * sum.y;
  frag_color = color;
}
