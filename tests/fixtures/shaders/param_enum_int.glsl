//!PARAM curve
//!DESC Tone curve
//!TYPE ENUM int
LINEAR
SOFT
HARD

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: ENUM int param
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    if (curve == SOFT)
        c.rgb = sqrt(c.rgb);
    else if (curve == HARD)
        c.rgb = c.rgb * c.rgb;
    return c;
}
