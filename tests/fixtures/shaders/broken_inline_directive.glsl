// mpv starts a new block at every //!PARAM in the file, even inside a comment.
// So the comment above declares a parameter named "in the file, even inside a comment."
// with no type, and both renderers refuse to load this shader.

//!HOOK MAIN
//!BIND HOOKED
//!DESC hookdial fixture: directive inside a comment
vec4 hook() {
    return HOOKED_tex(HOOKED_pos);
}
