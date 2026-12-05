// Auto Balance: automatic levels and white balance for mpv (vo=gpu-next).
//
// Measures each frame (a 32x32 grid of cell averages, so a few stray pixels do not count), eases the
// measurement over time so the correction does not flicker (snapping at once on a scene cut), and applies
// a careful white balance (near-grey parts only, obvious casts only) and a black/white point stretch.
// Both are capped so it never over-corrects, and the stretch never lowers contrast. Works at any output
// size, upscaled or downscaled.
//
// Needs vo=gpu-next (libplacebo): the smoothing keeps its state in a storage buffer, which vo=gpu lacks.
//
// SPDX-License-Identifier: MIT
// Copyright (c) 2026 jdotcollins. Part of hookdial: https://github.com/jdotcollins/mpv-hookdial

//!PARAM WB_STRENGTH
//!DESC White balance: 0 off, 1 full gray-world correction
//!TYPE DYNAMIC float
//!MINIMUM 0.0
//!MAXIMUM 1.0
0.6

//!PARAM WB_LIMIT
//!DESC Largest white balance change per colour channel, in linear light (1.6 = 60 %, about 24 % as seen)
//!TYPE DYNAMIC float
//!MINIMUM 1.0
//!MAXIMUM 3.0
1.6

//!PARAM WB_DEADZONE
//!DESC Colour differences up to this are taken as the scene's own (1.25 = 25 % in linear light, ~10 % as seen)
//!TYPE DYNAMIC float
//!MINIMUM 1.0
//!MAXIMUM 2.0
1.25

//!PARAM LEVELS_STRENGTH
//!DESC Levels: 0 off, 1 full black/white point stretch
//!TYPE DYNAMIC float
//!MINIMUM 0.0
//!MAXIMUM 1.0
0.6

//!PARAM MAX_GAIN
//!DESC Largest brightness gain the levels may apply
//!TYPE DYNAMIC float
//!MINIMUM 1.0
//!MAXIMUM 3.0
1.6

//!PARAM WHITE
//!DESC Where the brightest part of the picture is placed (linear light; below 1 keeps highlights)
//!TYPE DYNAMIC float
//!MINIMUM 0.5
//!MAXIMUM 1.0
0.9

//!PARAM SMOOTH
//!DESC How slowly the correction follows the picture (0 = every frame on its own)
//!TYPE DYNAMIC float
//!MINIMUM 0.0
//!MAXIMUM 0.99
0.95

//!PARAM SPLIT
//!DESC 1 shows the original on the left half, for comparing
//!TYPE DYNAMIC int
//!MINIMUM 0
//!MAXIMUM 1
0

//!BUFFER ab_state
//!VAR vec4 ab_mean
//!VAR vec4 ab_range
//!STORAGE
0000000000000000000000000000000000000000000000000000000000000000

//!HOOK MAIN
//!BIND HOOKED
//!SAVE AB_CELLS
//!WIDTH 32
//!HEIGHT 32
//!COMPONENTS 4
//!DESC auto-balance: cell averages

// The average colour of this pixel's cell of the frame, in linear light, from 4x4 filtered taps.
vec4 hook()
{
    vec2 tap = vec2(1.0 / 32.0) / 4.0;
    vec3 sum = vec3(0.0);
    for (int y = 0; y < 4; y++)
        for (int x = 0; x < 4; x++)
            sum += linearize(HOOKED_tex(HOOKED_pos + (vec2(x, y) - 1.5) * tap)).rgb;
    return vec4(sum / 16.0, 1.0);
}

//!HOOK MAIN
//!BIND AB_CELLS
//!BIND ab_state
//!SAVE AB_STATS
//!WIDTH 2
//!HEIGHT 1
//!COMPONENTS 4
//!COMPUTE 2 1 1 1
//!DESC auto-balance: frame statistics, smoothed over time

const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);

// One thread: from this frame's cells, the colour of its near-grey parts, the darkest and brightest cell
// brightness and the average brightness, eased into the state kept from earlier frames. Writes texel 0 =
// (grey colour, measured), texel 1 = (black, white, confidence, average brightness) for the last pass.
//
// Only near-grey cells vote on the white balance: a colour cast shows in what should be neutral, while
// grass, sky or a red wall are meant to be coloured (plain "gray world" would wrongly neutralise them).
// Confidence is how much of the frame is near-grey; with too little, the correction fades out.
void hook()
{
    vec3 grey = vec3(0.0);
    float lo = 1e9, hi = 0.0, n = 0.0, wsum = 0.0, ysum = 0.0;
    for (int y = 0; y < 32; y++) {
        for (int x = 0; x < 32; x++) {
            vec3 c = texelFetch(AB_CELLS_raw, ivec2(x, y), 0).rgb * AB_CELLS_mul;
            float Y = dot(c, LUMA);
            if (Y < 0.001)
                continue;                 // black bars and black frames say nothing about the picture
            // Saturation as it looks (square root: close to gamma), not in linear light, where even a
            // moderate cast reads as a strong colour.
            vec3 p = sqrt(c);
            float top = max(p.r, max(p.g, p.b));
            float sat = (top - min(p.r, min(p.g, p.b))) / max(top, 1e-4);
            float w = exp(-(sat / 0.3) * (sat / 0.3));      // 1 for grey, 0.5 at 0.25, ~0 above 0.6
            grey += w * c;
            wsum += w;
            ysum += Y;
            lo = min(lo, Y);
            hi = max(hi, Y);
            n += 1.0;
        }
    }
    if (n >= 16.0) {
        vec4 mean = vec4(grey / max(wsum, 1e-4), 1.0);
        float now = ysum / n;
        vec4 range = vec4(lo, hi, clamp(wsum / (0.25 * n), 0.0, 1.0), now);
        float a = SMOOTH;
        if (ab_mean.w < 0.5 || abs(log2((now + 0.01) / (ab_range.w + 0.01))) > 1.0)
            a = 0.0;                      // first frame, or a scene cut: take the new picture as it is
                                          // (a cut is seen by brightness; one between two equally bright
                                          // scenes is eased over, as SMOOTH says, not snapped)
        ab_mean = mix(mean, ab_mean, a);
        ab_range = mix(range, ab_range, a);
        ab_mean.w = 1.0;
    }
    imageStore(out_image, ivec2(0, 0), vec4(ab_mean.rgb, ab_mean.w));
    imageStore(out_image, ivec2(1, 0), ab_range);
}

//!HOOK MAIN
//!BIND HOOKED
//!BIND AB_STATS
//!DESC auto-balance: apply

const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);

vec4 hook()
{
    vec4 src = HOOKED_texOff(0);
    if (SPLIT == 1 && HOOKED_pos.x < 0.5)
        return src;
    vec4 m = texelFetch(AB_STATS_raw, ivec2(0, 0), 0) * AB_STATS_mul;
    vec4 r = texelFetch(AB_STATS_raw, ivec2(1, 0), 0) * AB_STATS_mul;
    if (m.w < 0.5)
        return src;                       // nothing measured yet
    vec3 c = linearize(src).rgb;

    // White balance: scale the channels so the near-grey parts become neutral, keeping their brightness.
    // A single frame cannot tell a warm scene from a warm cast, so corrections inside WB_DEADZONE are
    // treated as the scene's own colour and left alone; only the excess is corrected, up to WB_LIMIT, and
    // less when little of the frame is near-grey (confidence, r.z).
    float Ym = dot(m.rgb, LUMA);
    if (Ym > 0.0005) {
        vec3 want = Ym / max(m.rgb, vec3(1e-4));
        vec3 g = want / clamp(want, 1.0 / WB_DEADZONE, WB_DEADZONE);
        g = clamp(g, 1.0 / WB_LIMIT, WB_LIMIT);
        g = mix(vec3(1.0), g, WB_STRENGTH * r.z);
        g /= max(dot(g * m.rgb, LUMA) / Ym, 1e-4);
        c *= g;
    }

    // Levels: move the darkest cell towards black and the brightest to WHITE. Only ever adds contrast,
    // and lifts black by at most 0.03 (linear), so a dark scene is not turned grey or crushed.
    float black = min(r.x, 0.03);
    float gain = clamp(WHITE / max(r.y - black, 1e-4), 1.0, MAX_GAIN);
    c = mix(c, (c - black) * gain, LEVELS_STRENGTH);

    return delinearize(vec4(max(c, vec3(0.0)), src.a));
}
