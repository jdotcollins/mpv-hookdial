//!PARAM gain
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 2.0
1.0

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: GLSL compile error (missing semicolon)
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos)
    return vec4(c.rgb * gain, c.a);
}
