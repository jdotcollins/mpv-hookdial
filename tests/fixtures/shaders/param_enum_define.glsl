//!PARAM kernel
//!DESC Blur kernel
//!TYPE ENUM DEFINE
BOX
TENT
GAUSS

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: ENUM DEFINE param
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
#if kernel == BOX
    return c;
#elif kernel == TENT
    return vec4(c.rgb * 0.75, c.a);
#else
    return vec4(c.rgb * 0.5, c.a);
#endif
}
