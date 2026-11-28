//!PARAM phase
//!DESC Per-frame phase (gpu-next only)
//!TYPE DYNAMIC float
//!MINIMUM 0.0
//!MAXIMUM 6.2832
0.0

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: DYNAMIC param
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    return vec4(c.rgb * (0.75 + 0.25 * cos(phase)), c.a);
}
