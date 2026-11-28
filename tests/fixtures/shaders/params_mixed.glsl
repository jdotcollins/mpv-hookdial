//!PARAM gain
//!DESC Output gain
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 2.0
1.0

//!HOOK MAIN
//!BIND HOOKED
//!SAVE HDPASS1
//!DESC hookdial fixture: mixed pass 1
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    return vec4(c.rgb * gain, c.a);
}

//!PARAM steps
//!DESC Declared between two hooks
//!TYPE int
//!MINIMUM 1
//!MAXIMUM 8
4

//!HOOK MAIN
//!BIND HDPASS1
//!DESC hookdial fixture: mixed pass 2
vec4 hook() {
    vec4 c = HDPASS1_tex(HDPASS1_pos);
    float n = float(steps);
    return vec4(floor(c.rgb * n) / n, c.a);
}
