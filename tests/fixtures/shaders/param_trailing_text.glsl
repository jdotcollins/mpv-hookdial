//!PARAM gain
//!TYPE float
1.0
#define not_in_any_pass 2.0

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: text after a PARAM default (vo=gpu ignores it, gpu-next fails)
vec4 hook() {
    return HOOKED_tex(HOOKED_pos) * gain;
}
