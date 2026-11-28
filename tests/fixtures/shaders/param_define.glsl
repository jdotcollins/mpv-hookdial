//!PARAM mode
//!DESC Processing branch
//!TYPE DEFINE
//!MINIMUM 0
//!MAXIMUM 2
1

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: DEFINE param
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
#if mode == 0
    return c;
#elif mode == 1
    return vec4(c.rgb * 0.5, c.a);
#else
    return vec4(c.rgb * 0.25, c.a);
#endif
}
