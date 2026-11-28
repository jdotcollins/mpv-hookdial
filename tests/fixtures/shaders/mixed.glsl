// hookdial fixture: PARAM and #define lines in one shader, plus a #define before
// the first header, where mpv ignores text.
#define before_first_header 1.0

//!PARAM gain
//!DESC Gain (see //!HOOK docs)
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 2.0
1.0

//!HOOK MAIN
//!BIND HOOKED
//!SAVE HDMIX
//!DESC hookdial fixture: mixed pass 1
#define strength 0.5   // [0, 1]
#define lo_only 0.2    // [>=0.1]
#define hi_only 4      // [<=8]
#define hi_strict 0.9  // [<1]
#define Eps 1e-6
#define mixed_kind 1.0

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    float k = gain * strength * mixed_kind + lo_only * Eps + 0.0 * (float(hi_only) + hi_strict);
    return vec4(c.rgb * k, c.a);
}

//!HOOK MAIN
//!BIND HOOKED
//!BIND HDMIX
//!DESC hookdial fixture: mixed pass 2
#define mixed_kind (1.0)

vec4 hook() {
    return mix(HOOKED_tex(HOOKED_pos), HDMIX_tex(HDMIX_pos), 0.5 * mixed_kind);
}
