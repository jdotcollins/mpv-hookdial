//!PARAM radius
//!DESC Unsigned radius (gpu-next only)
//!TYPE uint
//!MINIMUM 0
//!MAXIMUM 8
2

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: uint param
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    return vec4(c.rgb * (1.0 - float(radius) / 16.0), c.a);
}
