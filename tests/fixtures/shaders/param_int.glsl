//!PARAM levels
//!DESC Posterize levels
//!TYPE int
//!MINIMUM 2
//!MAXIMUM 64
16

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: int param
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    float n = float(levels - 1);
    return vec4(floor(c.rgb * n + 0.5) / n, c.a);
}
