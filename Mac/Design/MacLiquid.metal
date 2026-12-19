// The liquid of a folder dragged onto the Mac app (MacFolderDrop): the drop under the pointer, the
// dock it is poured into and the project card it runs round, as one distance field whose pieces
// melt into each other (ADR 0083).
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Smooth union: two shapes melt into each other within k points of touching.
static float smin(float a, float b, float k) {
    if (k <= 0.0) return min(a, b);
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

static float roundRect(float2 p, float2 c, float2 h, float r) {
    float2 q = abs(p - c) - h + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

static float capsule(float2 p, float2 a, float2 b, float r) {
    float2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-4), 0.0, 1.0);
    return length(pa - ba * h) - r;
}

// How far along a rectangle's edge, clockwise from its top left corner, the point of the edge
// nearest to p lies.
static float along(float2 p, float2 c, float2 h) {
    float2 q = clamp(p - c, -h, h);
    float l = q.x + h.x, r = h.x - q.x, t = q.y + h.y, b = h.y - q.y;
    float m = min(min(l, r), min(t, b));
    if (m == t) return q.x + h.x;
    if (m == r) return 2.0 * h.x + q.y + h.y;
    if (m == b) return 2.0 * h.x + 2.0 * h.y + h.x - q.x;
    return 4.0 * h.x + 2.0 * h.y + h.y - q.y;
}

// The dock: a pill, with a tongue of liquid reaching up toward the pointer.
// The card: its outline as liquid, spreading from where the pointer is nearest.
[[ stitchable ]] half4 liquid(float2 p, half4 color,
                              float4 dock, float dockRadius, float dockGlow,
                              float4 tongue, float tongueRadius, float tongueK,
                              float4 card, float cardRadius, float contact, float reach, float thickness,
                              float2 cursor, float cursorRadius, float cursorK, float reject) {
    float d = 1e5;
    float glow = 0.0;
    // The dock's own body (not its tongue): dark and nearly opaque, so its words read over any page.
    float body = 0.0;
    if (dock.z > 0.0) {
        float bar = roundRect(p, dock.xy, dock.zw, dockRadius);
        float pill = bar;
        if (tongueRadius > 0.2) pill = smin(pill, capsule(p, tongue.xy, tongue.zw, tongueRadius), tongueK);
        d = pill;
        glow = dockGlow * smoothstep(2.0, -6.0, pill);
        body = clamp(0.5 - bar, 0.0, 1.0);
    }
    if (card.z > 0.0) {
        float edge = roundRect(p, card.xy, card.zw, cardRadius);
        // Thickest where it touched, thinning to nothing at its two running ends.
        float total = 4.0 * (card.z + card.w);
        float gap = abs(along(p, card.xy, card.zw) - contact);
        gap = min(gap, total - gap);
        float spread = clamp(1.0 - gap / max(reach, 0.001), 0.0, 1.0);
        float t = thickness * sqrt(spread);
        float ring = abs(edge) - t;
        if (t > 0.05) d = smin(d, ring, cursorK * 0.4);
    }
    if (cursorRadius > 0.2) d = smin(d, length(p - cursor) - cursorRadius, cursorK);

    float coverage = clamp(0.5 - d, 0.0, 1.0);
    if (coverage <= 0.0) return half4(0.0);
    // Glass: a faint body, a bright rim; the dock fills with light when it is the target.
    float depth = clamp(-d / 12.0, 0.0, 1.0);
    float rim = pow(1.0 - depth, 3.0);
    float alpha = (0.11 + 0.10 * glow + 0.6 * rim) * coverage;
    float3 tint = mix(float3(0.9, 0.93, 1.0), float3(1.0), rim);
    // Something that cannot be deployed: the liquid turns the danger red and does not reach out.
    tint = mix(tint, float3(1.0, 0.36, 0.34), clamp(reject, 0.0, 1.0));
    // The glass over the dock's dark body (premultiplied: glass, then what shows through it).
    float3 dark = mix(float3(0.07, 0.07, 0.078), float3(0.16, 0.06, 0.06), clamp(reject, 0.0, 1.0));
    float darkAlpha = (0.92 + 0.06 * dockGlow) * body;
    float outAlpha = alpha + darkAlpha * (1.0 - alpha);
    float3 outColor = tint * alpha + dark * darkAlpha * (1.0 - alpha);
    return half4(half3(outColor), half(outAlpha));
}
