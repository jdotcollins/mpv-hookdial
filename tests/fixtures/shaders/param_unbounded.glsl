//!PARAM bias
//!DESC No bounds at all
//!TYPE float
0.0

//!PARAM lift
//!DESC Lower bound only
//!TYPE float
//!MINIMUM 0.0
0.1

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: unbounded params
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    return vec4(c.rgb + bias + lift * (1.0 - c.rgb), c.a);
}
