extension CondenseScene {
  static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float4 view, time, pointer, clear, push; };
    constant float3 AMBER = float3(1, .702, .278);
    constant float3 NIGHT[5] = { float3(11,22,70)/255, float3(32,71,220)/255, float3(91,134,255)/255, float3(169,200,255)/255, float3(243,247,255)/255 };
    constant float3 DAY[5] = { float3(201,215,246)/255, float3(143,176,248)/255, float3(79,123,242)/255, float3(36,80,240)/255, float3(20,48,156)/255 };
    static float3 ramp(float t, float dark) {
      t = clamp(t, 0., .999) * 4; int i = int(t);
      return dark > .5 ? mix(NIGHT[i], NIGHT[i + 1], fract(t)) : mix(DAY[i], DAY[i + 1], fract(t));
    }
    static float h1(float2 p) { float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
    static float h3(float3 p) { p = fract(p * .1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
    static float n3(float3 p) {
      float3 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
      return mix(mix(mix(h3(i), h3(i + float3(1,0,0)), f.x), mix(h3(i + float3(0,1,0)), h3(i + float3(1,1,0)), f.x), f.y),
                 mix(mix(h3(i + float3(0,0,1)), h3(i + float3(1,0,1)), f.x), mix(h3(i + float3(0,1,1)), h3(i + float3(1,1,1)), f.x), f.y), f.z);
    }
    static float box(float2 p, float4 b) { float2 q = max(b.xy - p, p - b.zw) + 70; return length(max(q, 0.)) + min(max(q.x, q.y), 0.) - 70; }

    vertex float4 full(uint v [[vertex_id]]) { return float4(float2((v << 1) & 2, v & 2) * 2 - 1, 0, 1); }

    // One fragment is one dot of the field: tone, a random number, heat. Colour comes last.
    fragment float4 field(float4 at [[position]], constant U& u [[buffer(0)]]) {
      float2 c = floor(at.xy), p = (c + .5) * u.view.w, z = p * u.time.w, V = u.view.xy;
      float t = u.time.y, side = pow(abs(p.x / V.x * 2 - 1), 2.6);
      float2 d = float2(.588, -.809), q = z + float2(24 * n3(float3(z / 260, t * .05)));
      float al = dot(q, d), ac = dot(q, float2(.809, .588));
      float s = .6 * n3(float3((al - t * 48) / 230, ac / 30, t * .05)) + .4 * n3(float3((al - t * 84) / 120, ac / 11, 3 + t * .06));
      float pk = n3(float3((al - t * 180) / 70, ac / 8, 9));
      float b = clamp((p.y - V.y * mix(.72, .2, side)) / (V.y * .5), -.6, 1.);
      float hot = smoothstep(.62, .9, n3(float3(z.x / 330 + 3, t * .07, 2)));
      float tone = .08 + b * .34 + (s - .5) * 1.05 + hot * .34 * smoothstep(-.05, .6, b) + smoothstep(.7, .92, pk) * smoothstep(-.1, .5, b) * (.07 + .15 * s);
      tone = min(tone, .6 + hot * .4);
      float r = length(p - u.pointer.xy);
      tone += u.pointer.z * .42 * exp(-r * r / 22000 * u.time.w * u.time.w) * (.35 + s);
      tone *= smoothstep(-14., 60., box(p, u.clear) + (s - .5) * 70);
      tone *= step(h1(c), smoothstep(.015, .2, tone) * 1.02 - .01);
      return float4(clamp(tone, 0., 1.), h1(c + 7.3), hot, 1);
    }
    // Tone changes the size of a dot as well as its colour.
    fragment float4 screen(float4 at [[position]], constant U& u [[buffer(0)]], texture2d<float> cells [[texture(0)]]) {
      float C = u.view.w * u.view.z; float2 c = floor(at.xy / C), i = at.xy - (c + .5) * C;
      float4 k = cells.read(uint2(c));
      if (k.r < .012) return float4(0);
      float r = C * mix(.17, .43, smoothstep(0., .62, k.r)), a = smoothstep(.55, -.55, length(i) - r);
      float3 col = ramp(k.r * 1.02 + (k.g - .5) * .12, u.time.z);
      if (k.r > .66 && k.g > .74 && k.b > .3) col = AMBER;
      a *= mix(.55, 1., smoothstep(0., .3, k.r)) * .9;
      return float4(col * a, a);
    }

    struct Dot { float4 from, to, was, more; };
    struct Out { float4 pos [[position]]; float2 q; float2 z [[flat]]; float3 col [[flat]]; };
    vertex Out dot(uint v [[vertex_id]], uint n [[instance_id]], constant Dot* dots [[buffer(0)]], constant U& u [[buffer(1)]]) {
      Dot d = dots[n];
      float s = u.time.x - d.was.z, size = d.was.x, tone = d.was.y;
      float2 p = d.from.xy, vel = 0;
      if (s > 0) {
        float w = d.was.w, e = exp(-w * s), k = 1 - exp(-11 * s);
        float2 off = d.from.xy - d.to.xy, c = d.from.zw + off * w;
        p = d.to.xy + (off + c * s) * e;
        vel = (d.from.zw - c * w * s) * e;
        size = mix(size, d.to.z, k); tone = mix(tone, d.to.w, k);
      }
      float2 away = p - u.pointer.xy; float far = max(length(away), .5), near = max(0., 1 - far / u.pointer.w);
      p += away / far * near * near * u.push.x * u.pointer.z * (.5 + d.more.z);
      float speed = length(vel);
      if (speed > 50 && (d.more.y > .5 || size > .3)) size = max(size, u.push.y);
      float h = size * .5, L = h + min(speed * .0065, size * 1.7);
      float2 g = float2(v & 1, v >> 1) * 2 - 1, dir = speed > 4 ? vel / speed : float2(1, 0);
      Out o;
      o.q = g * float2(L + 1, h + 1); o.z = float2(L - h, h);
      p += dir * o.q.x + float2(-dir.y, dir.x) * o.q.y;
      o.pos = size < .05 ? float4(2, 2, 2, 1) : float4(p.x / u.view.x * 2 - 1, 1 - p.y / u.view.y * 2, 0, 1);
      o.col = d.more.x > .5 || (speed > 140 && d.more.w > .955) ? AMBER : ramp(tone + min(.3, speed / 2600), u.time.z);
      return o;
    }
    fragment float4 dotInk(Out o [[stage_in]], constant U& u [[buffer(0)]]) {
      float d = length(float2(max(abs(o.q.x) - o.z.x, 0.), o.q.y)) - o.z.y, a = smoothstep(.5, -.5, d * u.view.z);
      return float4(o.col * a, a);
    }
    """
}
