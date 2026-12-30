// Called for every pixel. p is in points from the top left. Return the colour, 0 to 1.
// s.size, s.pointer (far away when absent), s.time, s.hour (0-24), s.progress (0-1), s.speed, s.event (seconds since
// something was found or finished, large when long ago), s.place (FIRST_RUN, UPDATE, PREVIEW), s.dark (0 or 1).
float3 scene(float2 p, constant Scene &s, texture2d<float> text) {
  float w = s.size.x, h = s.size.y;
  float3 deep = s.dark ? float3(.012, .045, .06) : float3(.90, .96, .955);
  float3 lit = s.dark ? float3(.30, .86, .80) : float3(.05, .42, .44);
  float3 warm = s.dark ? float3(1., .80, .46) : float3(.80, .44, .06);

  // Progress carries the light from left to right along the water.
  float2 drop = float2(mix(.16, .84, s.progress) * w, h * .58);
  float2 d = (p - drop) * float2(1, 2.6);          // rings lie flat, seen from the side
  float r = length(d);

  // Rings leave with the time, and one brighter ring leaves with each event.
  float ring = pow(.5 + .5 * cos(r * .115 - s.time * 2.2), 7.) * exp(-r / (w * .30));
  float burst = exp(-pow((r - s.event * 420.) / 26., 2.)) * exp(-s.event * 1.7);

  // The pointer leaves a small wake.
  float2 q = (p - s.pointer) * float2(1, 2.6);
  float wake = pow(.5 + .5 * cos(length(q) * .22 - s.time * 5.), 5.) * exp(-length(q) / 90.);

  float water = smoothstep(.10, .62, p.y / h);     // calm sky above, where nothing is drawn
  float3 c = mix(deep, lit, (ring * .62 + burst * .7 + wake * .5) * water);
  c = mix(c, warm, exp(-r / 20.) + burst * .22);

  // What the person typed stands on the water.
  float2 uv = (p - float2(w * .5, h * .30)) / float2(w * .62, w * .155) + .5;
  c = mix(c, s.dark ? float3(.95, 1, .98) : float3(.03, .16, .17), word(text, uv));

  c += grain(p, s) * .022;                         // fixed to the page, so gradients don't band

  // Text stands right below the first run and an update, on the solid tint: end in that colour, without an edge.
  float3 ground = s.dark ? float3(.027, .075, .094) : float3(.953, .980, .976);
  return s.place == PREVIEW ? c : mix(c, ground, smoothstep(.62, .98, p.y / h));
}
