// Integration shader: a CONSTANT PARAM (gpu-next only; recompiles on change).
//!PARAM gain
//!DESC Output gain
//!TYPE CONSTANT float
//!MINIMUM 0.0
//!MAXIMUM 2.0
1.0

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial integration constant
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    return vec4(c.rgb * gain, c.a);
}
