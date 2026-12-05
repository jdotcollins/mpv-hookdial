// Clarity: local contrast for mpv (vo=gpu and vo=gpu-next).
//
// Brings out texture and detail by comparing each pixel's brightness with a wide blur of its
// neighbourhood and boosting the difference, as "clarity" in photo editors does. It works on brightness
// only, so colours do not shift; it spares deep shadows and bright highlights; and it backs off where the
// neighbourhood holds a strong edge, which is what keeps the white and dark halos of ordinary sharpening
// away. The neighbourhood is measured on a copy of the picture 128 pixels tall, so the effect covers the
// same share of the picture at any video resolution and any display size, upscaled or downscaled.
//
// SPDX-License-Identifier: MIT
// Copyright (c) 2026 jdotcollins. Part of hookdial: https://github.com/jdotcollins/mpv-hookdial

//!PARAM STRENGTH
//!DESC How much local contrast to add (0 = off)
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 2.0
0.5

//!PARAM RADIUS
//!DESC Size of the neighbourhood, in 1/128ths of the picture height
//!TYPE float
//!MINIMUM 0.5
//!MAXIMUM 4.0
2.0

//!PARAM EDGE
//!DESC Edge protection: lower values back off sooner at strong edges (fewer halos)
//!TYPE float
//!MINIMUM 0.02
//!MAXIMUM 0.5
0.12

//!PARAM MIDTONES
//!DESC How much to spare shadows and highlights (0 = treat all tones alike)
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 1.0
0.7

//!PARAM SPLIT
//!DESC 1 shows the original on the left half, for comparing
//!TYPE int
//!MINIMUM 0
//!MAXIMUM 1
0

//!HOOK MAIN
//!BIND HOOKED
//!SAVE CLARITY_SMALL
//!WIDTH MAIN.w 128 * MAIN.h /
//!HEIGHT 128
//!COMPONENTS 2
//!DESC clarity: brightness at 128 lines

// Brightness and brightness squared, averaged over this small pixel's area of the picture (4x4 filtered
// taps spread across it), so that the variance of the neighbourhood can be found later.
vec4 hook()
{
    const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
    vec2 tap = (1.0 / target_size) / 4.0;
    vec2 sum = vec2(0.0);
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            float Y = dot(HOOKED_tex(HOOKED_pos + (vec2(x, y) - 1.5) * tap).rgb, LUMA);
            sum += vec2(Y, Y * Y);
        }
    }
    return vec4(sum / 16.0, 0.0, 1.0);
}

//!HOOK MAIN
//!BIND CLARITY_SMALL
//!SAVE CLARITY_H
//!WIDTH CLARITY_SMALL.w
//!HEIGHT CLARITY_SMALL.h
//!COMPONENTS 2
//!DESC clarity: blur across

vec4 hook()
{
    vec2 sum = vec2(0.0);
    float wsum = 0.0;
    for (int i = -12; i <= 12; i++) {             // 3 x the largest RADIUS
        float w = exp(-float(i * i) / (2.0 * RADIUS * RADIUS));
        sum += w * CLARITY_SMALL_texOff(vec2(float(i), 0.0)).xy;
        wsum += w;
    }
    return vec4(sum / wsum, 0.0, 1.0);
}

//!HOOK MAIN
//!BIND CLARITY_H
//!SAVE CLARITY_BLUR
//!WIDTH CLARITY_H.w
//!HEIGHT CLARITY_H.h
//!COMPONENTS 2
//!DESC clarity: blur down

vec4 hook()
{
    vec2 sum = vec2(0.0);
    float wsum = 0.0;
    for (int i = -12; i <= 12; i++) {             // 3 x the largest RADIUS
        float w = exp(-float(i * i) / (2.0 * RADIUS * RADIUS));
        sum += w * CLARITY_H_texOff(vec2(0.0, float(i))).xy;
        wsum += w;
    }
    return vec4(sum / wsum, 0.0, 1.0);
}

//!HOOK MAIN
//!BIND HOOKED
//!BIND CLARITY_BLUR
//!DESC clarity: apply

vec4 hook()
{
    const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
    vec4 src = HOOKED_texOff(0);
    if (SPLIT == 1 && HOOKED_pos.x < 0.5)
        return src;
    vec2 local = CLARITY_BLUR_tex(HOOKED_pos).xy;     // neighbourhood mean and mean of squares
    float Y = dot(src.rgb, LUMA);
    float detail = Y - local.x;
    float spread = sqrt(max(local.y - local.x * local.x, 0.0));   // how much the neighbourhood varies

    // Full strength in fine texture, less and less as the neighbourhood holds a strong edge.
    float k = STRENGTH / (1.0 + (spread / EDGE) * (spread / EDGE));
    // Midtones most, deep shadows and bright highlights least.
    float mid = 1.0 - (2.0 * Y - 1.0) * (2.0 * Y - 1.0);
    float boost = detail * k * mix(1.0, mid, MIDTONES);

    float Y2 = clamp(Y + boost, 0.0, 1.0);
    return vec4(clamp(src.rgb + (Y2 - Y), 0.0, 1.0), src.a);
}
