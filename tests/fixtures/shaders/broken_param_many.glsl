//!PARAM a
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 1.0
1.5

//!PARAM b
//!TYPE int
1.5

//!PARAM c
//!TYPE float
//!MINIMUM low
0.0

//!PARAM d
//!TYPE ENUM float
X

//!PARAM e
//!TYPE float
//!WHATEVER 1
0.0

//!PARAM f
//!TYPE float
0.5

//!PARAM f
//!TYPE float
0.25

//!PARAM ok
//!TYPE float
0.75

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: one of every PARAM error, then a PARAM with no value
vec4 hook() {
    return HOOKED_tex(HOOKED_pos) * f * ok;
}

//!PARAM g
//!TYPE float
