//!PARAM strength
//!DESC Compile-time strength (gpu-next only)
//!TYPE CONSTANT float
//!MINIMUM 0.0
//!MAXIMUM 1.0
0.5

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: CONSTANT param
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    return vec4(mix(c.rgb, vec3(1.0) - c.rgb, strength), c.a);
}
