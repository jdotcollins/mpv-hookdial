// Integration shader: multiplies the picture by a #define (no PARAM block).
//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial integration define
#define amount 1.0 // Output gain [0, 2]
vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    return vec4(c.rgb * amount, c.a);
}
