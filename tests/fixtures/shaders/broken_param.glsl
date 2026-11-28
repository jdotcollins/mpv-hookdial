//!PARAM gain
//!TYPE double
1.0

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: PARAM parse error (unknown type)
vec4 hook() {
    return HOOKED_tex(HOOKED_pos);
}
