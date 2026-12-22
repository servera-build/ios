#include <metal_stdlib>
using namespace metal;

// The field of the entrance (docs/design.md, "The entrance"). Every dot is a point that never leaves
// a square lattice by more than a part of its pitch: motion lives in the vertex functions, and the
// exact outlines (the disc, the S, the plate) are cut in the fragment functions from distances, so no
// edge is ever a staircase.

// EntrancePicture in EntrancePicture.swift, field by field.
struct Picture {
    float4 screen;  // width, height, pixels to a point, time
    float4 ink;     // red, green, blue, 1 on a dark ground
    float4 bad;     // red, green, blue, how much of the picture shows
    float4 hole;    // centre, radius, pitch of the field
    float4 rect;    // half width, half height, corner, how far the hollow is a plate
    float4 fold;    // centre, radius, reach of what is carried
    float4 waves[3];
    float4 calm[2];
    float4 calmBy;  // how much and how far, for each calm area
    float4 field;   // rest, rim, pull, where the light comes from
    float4 field2;  // swell, quiet under the bar, front, the first point
    float4 body;    // centre, radius, pitch of the body
    float4 body1;   // span, load, halt, awake
    float4 body2;   // solid, flat, coin, dim
    float4 light;   // direction, how red
    float4 seam;    // seam, open, lit from end to end, width
    float4 lamp;    // where, how strong, extent of the mark's texture
    float4 drift;   // core, far, flow, in
    float4 drift2;  // out, dim, base, twist
    float4 plate;   // centre, half width, half height
    float4 plate1;  // where it comes from, fill, develop
    float4 plate2;  // pitch, corner
    float4 folder;  // the colour a folder's dots start in
};

struct Seat { packed_float4 at; float random; };

struct Dot {
    float4 position [[position]];
    float pointSize [[point_size]];
    float4 colour;
    float size [[flat]];
    float square [[flat]];
    float3 where [[flat]];
};

static float sat(float x) { return clamp(x, 0.0, 1.0); }
static float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
static float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3 - 2 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
}

/// A premultiplied square, its position and size in points.
static Dot dot_at(constant Picture &u, float2 p, float size, float4 colour, float3 where = float3(0)) {
    Dot out;
    float s = size * u.screen.z;
    if (size <= 0.05 || colour.a <= 0.002) { p = float2(-99); }
    out.size = s;
    out.square = ceil(max(s, 1.0)) + 2;
    out.pointSize = out.square;
    out.colour = colour;
    out.where = where;
    float2 c = p / u.screen.xy * 2 - 1;
    out.position = float4(c.x, -c.y, 0, 1);
    return out;
}

/// How much of a pixel the square covers, faded with the whole picture.
static float cover(Dot in, float2 at, constant Picture &u) {
    float2 p = abs(at - 0.5) * in.square, c = clamp(in.size * 0.5 - p + 0.5, 0.0, 1.0) * min(1.0, in.size);
    return c.x * c.y * u.bad.w;
}

// MARK: The field

vertex Dot entrance_field(uint i [[vertex_id]], const device Seat *seats [[buffer(0)]], constant Picture &u [[buffer(1)]]) {
    float4 seat = float4(seats[i].at);
    float time = u.screen.w, dark = u.ink.w;
    float2 p = seat.xy, v = p - u.hole.xy;
    float r = length(v) + 0.001;
    float2 dir = v / r;
    // One shape: a rounded box whose corners are its whole size is a circle; as they shrink it becomes a plate.
    float2 ab = mix(float2(u.hole.z), u.rect.xy, u.rect.w), b = abs(v) - ab;
    float rc = min(mix(u.hole.z, u.rect.z, u.rect.w), min(ab.x, ab.y));
    b += rc;
    float2 bp = max(b, 0.0);
    float d = length(bp) + min(max(b.x, b.y), 0.0) - rc;
    float2 g = dot(bp, bp) > 0 ? normalize(bp) * sign(v + 1e-6) : dir;
    if (u.fold.w > 0) {
        float2 w = p - u.fold.xy;
        float l = length(w) + 0.001, e = l - u.fold.z, k = u.fold.w, h = sat(0.5 + 0.5 * (e - d) / k);
        d = mix(e, d, h) - k * h * (1 - h);
        g = mix(w / l, g, h);  // where the two spaces pull against each other the pull fades through nothing
    }
    float m = min(length(g), 1.0);
    // Dots make room by stepping back a little and by thinning; nothing piles up.
    float open = sat(u.hole.z / 70), a = 15 * open, x = d + a, q = x - a + a * exp(-max(x, 0.0) / 58);
    p += g * (q - d);
    float keep = mix(1.0, smoothstep(0.0, 9.0, mix(d, x, m)), step(0.5, u.hole.z));
    float sw = 0.5 + 0.5 * sin(p.x * 0.0052 + time * 0.31 + sin(p.y * 0.0041 - time * 0.17) * 1.7) * sin(p.y * 0.0063 - time * 0.23 + p.x * 0.0021);
    float tone = u.field.x * mix(0.6, 0.25 + 1.5 * sw * sw, u.field2.x) * mix(1.0, 0.5, smoothstep(120.0, 620.0, q));
    tone *= 1 + u.field.z * sin(q * 0.036 + time * 1.36) * exp(-max(q, 0.0) / 210);
    // Light on a raised lip: the outer slope faces out, the inner one falls into the hollow.
    float2 from = float2(cos(u.field.w), sin(u.field.w));
    float nl = dot(g, from), qq = max(q, 0.0);
    float outer = (1 - exp(-qq / 16)) * exp(-qq / 82), inner = exp(-qq / 15);
    float lit = nl * (outer * 1.25 - inner * 0.95);
    lit = mix(max(-lit, 0.0), max(lit, 0.0), dark);
    tone += u.field.y * open * (lit + 0.10 * exp(-qq / 46) + 0.10 * max(mix(-nl, nl, dark), 0.0) * exp(-qq / 240));
    float2 by[2] = { u.calmBy.xy, u.calmBy.zw };
    for (int n = 0; n < 2; n++) {
        if (by[n].x <= 0) continue;
        float2 o = max(max(u.calm[n].xy - p, p - u.calm[n].zw), 0.0);
        tone *= mix(1.0, smoothstep(0.0, by[n].y, length(o)), by[n].x);
    }
    tone *= smoothstep(u.field2.z, u.field2.z - 150, r);
    float2 push = 0;
    for (int n = 0; n < 3; n++) {
        float4 w = u.waves[n];
        if (w.w <= 0.001) continue;
        float2 o = p - w.xy;
        float l = length(o) + 0.001, z = (l - w.z) / (30 + w.z * 0.07), k = exp(-z * z) * w.w;
        tone += k * 0.36;
        push += o / l * k * 4;
    }
    tone *= mix(1.0, smoothstep(26.0, 120.0, p.y), u.field2.y);
    p += push;
    tone += (seat.z - 0.5) * 0.05 * sat(tone * 8);
    float size = u.hole.w * sqrt(min(sat(tone), 0.56));
    if (u.field2.w > 0 && max(abs(v.x), abs(v.y)) < u.hole.w * 0.5) { p = u.hole.xy; size = u.field2.w; keep = 1; tone = 1; }
    return dot_at(u, p, size * mix(0.5, 1.0, keep), float4(u.ink.rgb, 1) * mix(0.62, 1.0, sat(tone * 3)) * keep);
}

fragment float4 entrance_dot(Dot in [[stage_in]], float2 at [[point_coord]], constant Picture &u [[buffer(1)]]) {
    return in.colour * cover(in, at, u);
}

// MARK: The body

constexpr sampler smooth_sampler(filter::linear, address::clamp_to_edge);

/// The two distances to the mark's pieces and the way along the S between them.
static float3 mark_at(texture2d<float> mark, float2 u, float extent) {
    float4 t = mark.sample(smooth_sampler, u / extent * 0.5 + 0.5, level(0));
    return float3(t.xy * 2, t.z);
}

/// The light that runs along the S.
static float lamp_at(constant Picture &u, float s) {
    float d = s - u.lamp.x;
    return max(u.seam.z, u.lamp.y * (d > 0 ? exp(-d * d * 900) : exp(d * 5.2)));
}

// The lattice stands still at whole pixels; the body is a window that moves over it.
vertex Dot entrance_body(uint i [[vertex_id]], const device Seat *seats [[buffer(0)]], constant Picture &u [[buffer(1)]],
                         texture2d<float> mark [[texture(0)]]) {
    const float air = 0.035;
    float4 seat = float4(seats[i].at);
    float random = seats[i].random, dark = u.ink.w;
    float load = u.body1.y, halt = u.body1.z, wake = u.body1.w, solid = u.body2.x;
    float seam = u.seam.x, open = u.seam.y, radius = u.body.z;
    float f = sat((load * (1 + air) - seat.z) / air), e = (1 - f) * (1 - f);
    float2 w = seat.xy * u.body1.x;
    if (f <= 0) return dot_at(u, float2(-99), 0, float4(0));
    float3 where = float3(w, 0);
    float r = length(w);
    float2 q = w;
    if (f < 1) {
        float a = e * (0.5 + 0.5 * random);
        q = float2x2(float2(cos(a), sin(a)), float2(-sin(a), cos(a))) * q;
        q += q / max(r, 0.02) * e * (0.16 + 0.22 * random);
    } else {
        where.z = 1;
    }
    // At rest: one even tone with a little grain; what has just landed still shines.
    float grain = noise(float2x2(float2(0.80, 0.60), float2(-0.60, 0.80)) * seat.xy * 6 + 3) * 0.6
        + noise(float2x2(float2(0.88, -0.47), float2(0.47, 0.88)) * seat.xy * 15 + 9) * 0.4;
    float fresh = exp(-(load * (1 + air) - seat.z - air) * 30) * (1 - smoothstep(0.96, 1.0, load)) * (1 - halt);
    float tone = u.body2.y * (0.62 + 0.76 * grain) + 0.42 * max(fresh, 0.0) * f;
    // Awake: light on a body.
    float3 n = float3(w, sqrt(max(0.0, 1 - r * r)));
    float lam = sat(dot(n, u.light.xyz) * 1.06 + 0.03), edge = pow(1 - max(n.z, 0.2), 3.2);
    float lt = pow(lam, 1.15) * mix(1.0, 0.80 + 0.40 * grain, dark > 0.5 ? 1.0 : 0.35);
    float globe = dark > 0.5 ? 0.07 + 0.70 * lt + 0.07 * edge : max(0.075, 0.68 - 0.58 * lt) + 0.10 * edge;
    // For the cut it calms down to a coin: the same light, less ball.
    float2 side = normalize(u.light.xy);
    float coin = dark > 0.5 ? 0.30 + 0.18 * dot(w, side) : 0.34 - 0.16 * dot(w, side);
    globe = mix(globe, coin * (0.82 + 0.36 * grain), u.body2.z);
    tone = mix(tone, globe, wake) * u.body2.w;
    tone += (seat.w - 0.5) * 0.07 * sat(tone * (1 - tone) * 4);
    if (seam > 0) {
        float3 t = mark_at(mark, w, u.lamp.z);
        float c = abs(t.x - t.y) * 0.5 * radius;
        float k = exp(-c / (dark > 0.5 ? 15.0 : 24.0)) * lamp_at(u, t.z) * seam * (1 - open) * (1 - u.light.w);
        tone = dark > 0.5 ? tone + k * 0.62 : tone * (1 - 0.94 * k);
    }
    // The broken edge of a stopped download.
    float red = u.light.w * (1 - seam) * step(1.0, f) * smoothstep(0.115, 0.10, load * (1 + air) - seat.z);
    tone = mix(tone, 0.72, red);
    // The peak: every dot grows until they touch, first where the light falls.
    float s = smoothstep(0.0, 1.0, solid * 1.5 - 0.5 * (0.5 - 0.5 * dot(w, side)));
    float size = mix(u.body.w * sqrt(min(max(tone, 0.0), 0.80)), u.body.w + 1.4 / u.screen.z, s);
    float shown = f < 1 ? smoothstep(0.0, 0.35, f) * mix(1.0, 0.42, halt) * (1 - u.light.w) : 1;
    return dot_at(u, u.body.xy + q * radius, size, float4(mix(u.ink.rgb, u.bad.rgb, red), 1) * shown, where);
}

fragment float4 entrance_body_dot(Dot in [[stage_in]], float2 at [[point_coord]], constant Picture &u [[buffer(1)]],
                                  texture2d<float> mark [[texture(0)]]) {
    float cut = 1;
    if (in.where.z > 0.5) {
        float2 p = in.where.xy + (at - 0.5) * in.square / u.screen.z / u.body.z;
        float radius = u.body.z * u.screen.z;
        cut = sat((1 - length(p)) * radius + 0.5);
        if (u.seam.x > 0) {
            float3 t = mark_at(mark, p, u.lamp.z);
            float half_width = (t.x + t.y) * 0.5, c = abs(t.x - t.y) * 0.5;
            float groove = u.seam.w * (u.ink.w > 0.5 ? 1.0 : mix(0.42, 1.55, lamp_at(u, t.z)));
            float f = (c - mix(groove / u.body.z, half_width, u.seam.y)) * radius + 0.5;
            cut = min(cut, mix(1.0, sat(f), u.seam.x));
        }
    }
    return in.colour * cover(in, at, u) * cut;
}

// The line of light in the seam: one square over the body.
struct Line { float4 position [[position]]; float2 u; };

vertex Line entrance_line(uint i [[vertex_id]], constant Picture &u [[buffer(1)]]) {
    Line out;
    out.u = float2(i & 1, i >> 1) * 2.2 - 1.1;
    float2 p = (u.body.xy + out.u * u.body.z) / u.screen.xy * 2 - 1;
    out.position = float4(p.x, -p.y, 0, 1);
    return out;
}

fragment float4 entrance_line_dot(Line in [[stage_in]], constant Picture &u [[buffer(1)]], texture2d<float> mark [[texture(0)]]) {
    float3 t = mark_at(mark, in.u, u.lamp.z);
    float dpr = u.screen.z, red = u.light.w, dark = u.ink.w;
    float c = abs(t.x - t.y) * 0.5 * u.body.z, h = lamp_at(u, t.z);
    float w = mix(mix(0.55, 1.25, h), 2.6, red);
    float a = clamp((w - c) * dpr + 0.5, 0.0, 1.0) * clamp((0.985 - length(in.u)) * u.body.z * dpr, 0.0, 1.0)
        * u.seam.x * (1 - smoothstep(0.0, 0.25, u.seam.y));
    a *= mix(dark > 0.5 ? mix(0.30, 1.0, h) : 0.0, 1.0, red);
    return float4(mix(u.ink.rgb, u.bad.rgb, red), 1) * a * u.bad.w;
}

// MARK: The streams

// Two streams, one for each mouth of the S: they come in where it will open and turn the way it turns.
vertex Dot entrance_drift(uint i [[vertex_id]], const device Seat *seats [[buffer(0)]], constant Picture &u [[buffer(1)]]) {
    float4 seat = float4(seats[i].at);
    float random = seats[i].random, time = u.screen.w;
    float core = u.drift.x, far = u.drift.y, twist = u.drift2.w;
    float f = fract(seat.x + u.drift.z / 8.5), rr = core + (far - core) * pow(1 - f, 1.12), near = smoothstep(0.62, 1.0, f);
    float wide = 9 + 0.085 * (rr - core) + 16 * near;
    float a = u.drift2.z + seat.z * 3.14159 + (rr < twist ? 0.50 : -0.10) * log(rr / twist) + seat.y * wide / rr * 1.6
        + (0.05 * sin(time * 0.23 + seat.z * 2) + 0.02 * sin(time * 0.6 + random * 30)) * (1 - near) - near * near * (0.35 + 0.8 * random);
    rr += (random - 0.5) * 30 * (1 - near * 0.5);
    float on = smoothstep(0.0, 0.05, f) * (1 - smoothstep(0.93, 1.0, f)) * step(f, u.drift.w)
        * smoothstep(u.drift2.x - 0.04, u.drift2.x + 0.04, f) * u.drift2.y;
    return dot_at(u, u.body.xy + float2(cos(a), sin(a)) * rr, 1.3 + 2 * seat.w * seat.w, float4(u.ink.rgb, 1) * on * mix(0.55, 1.0, random));
}

// MARK: The plate

vertex Dot entrance_plate(uint i [[vertex_id]], const device Seat *seats [[buffer(0)]], constant Picture &u [[buffer(1)]],
                          texture2d<float> page [[texture(0)]]) {
    const float air = 0.42;
    float4 seat = float4(seats[i].at);
    float random = seats[i].random, time = u.screen.w, fill = u.plate1.z;
    float f = sat((fill * (1 + air) - seat.z) / air);
    if (f <= 0) return dot_at(u, float2(-99), 0, float4(0));
    float g = 1 - pow(1 - f, 3);
    float2 home = seat.xy * u.plate.zw, a = u.plate1.xy - u.plate.xy + (float2(random, fract(random * 57)) - 0.5) * float2(64, 48), p = mix(a, home, g);
    p += float2(-(home - a).y, (home - a).x) * 0.16 * sin(3.14159 * g) * (random - 0.3);
    // Building: light keeps passing over a blank plate; it never says how far.
    float x = seat.x * 0.8 + seat.y * 0.35, b = fract(time * 0.19) * 3.6 - 1.8, band = exp(-pow((x - b) * 2.1, 2));
    float tone = 0.085 + 0.045 * sin(seat.x * 5 + time * 0.8) * sin(seat.y * 4 - time * 0.6) + 0.50 * band + (seat.w - 0.5) * 0.07;
    tone = mix(0.40, tone, smoothstep(0.0, 0.45, fill * (1 + air) - seat.z - air));
    float3 c = page.sample(smooth_sampler, seat.xy * 0.5 + 0.5, level(3)).rgb;
    float k = smoothstep(0.0, 1.0, u.plate1.w * 1.9 - (seat.x * 0.5 + 0.5) * 0.65 - random * 0.25);
    float3 colour = mix(mix(u.folder.rgb, u.ink.rgb, smoothstep(0.55, 1.0, f)), c, smoothstep(0.0, 0.3, k));
    return dot_at(u, u.plate.xy + p, mix(u.plate2.x * sqrt(sat(tone)), u.plate2.x + 1.2 / u.screen.z, k),
                  float4(colour, 1) * smoothstep(0.0, 0.12, f), float3(seat.xy * u.plate.zw, step(1.0, f)));
}

fragment float4 entrance_plate_dot(Dot in [[stage_in]], float2 at [[point_coord]], constant Picture &u [[buffer(1)]]) {
    float cut = 1;
    if (in.where.z > 0.5) {
        float2 b = abs(in.where.xy + (at - 0.5) * in.square / u.screen.z) - u.plate.zw + u.plate2.y;
        cut = sat(0.5 - (length(max(b, 0.0)) + min(max(b.x, b.y), 0.0) - u.plate2.y) * u.screen.z);
    }
    return in.colour * cover(in, at, u) * cut;
}
