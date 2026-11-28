// hookdial fixture: #define tuning, no PARAM blocks.
// Modelled on igv's adaptive-sharpen and the noise_static shaders.

//!HOOK MAIN
//!BIND HOOKED
//!SAVE HDSHARP
//!DESC hookdial fixture: defines pass 1

#define curve_height    1.0     // Main control of sharpening strength [>0]
#define taps 2                  // Tap count [1, 4]
#define bias -0.25
#define tiny 1e-3
#define PI 3.14159265
#define Kernel(x) exp(-(x) * (x))
#define sigma (1.0 / 3.0)
#define shared_amount 0.5
#define pass_scale 1.0

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    float k = Kernel(sigma) * float(taps) / 4.0;
    float s = curve_height * shared_amount * pass_scale + bias + tiny + 0.0 * PI;
    return vec4(c.rgb * clamp(k + s, 0.0, 2.0), c.a);
}

//!HOOK MAIN
//!BIND HOOKED
//!BIND HDSHARP
//!DESC hookdial fixture: defines pass 2

#define shared_amount 0.5
#define pass_scale 2.0

vec4 hook() {
    vec4 a = HOOKED_tex(HOOKED_pos);
    vec4 b = HDSHARP_tex(HDSHARP_pos);
    return mix(a, b, clamp(shared_amount * pass_scale * 0.5, 0.0, 1.0));
}
