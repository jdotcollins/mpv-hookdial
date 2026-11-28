//!PARAM chroma_offset_x
//!TYPE float
0.0

//!PARAM PTS
//!TYPE float
0.0

//!PARAM amount
//!DESC The only user-tunable param here
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 1.0
0.25

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: auto-filled params are not sliders
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    float wobble = 0.0 * sin(PTS) + 0.0 * chroma_offset_x;
    return vec4(c.rgb * (1.0 - amount) + wobble, c.a);
}
