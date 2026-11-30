-- Ground truth for every fixture shader. This file is normative: docs/spec.md refers to it
-- as the worked examples for params.parse(), and tests/tools/fixture_check.lua checks the
-- `loads` column against a real mpv on both renderers.
--
-- Shape of `parse` (what params.parse(text) must return, see docs/spec.md "params"):
--   params          array in declaration order; mpv's auto-filled names are left out
--     name, type ("float" | "int" | "uint" | "define"), qualifier (nil | "constant" | "dynamic"),
--     enum (nil | array of names), desc, min, max, default, line
--     ENUM params: default is the 0-based index of the first value, min 0, max #enum - 1.
--   auto            names declared as PARAM that mpv fills in itself (never sliders)
--   defines         tunable numeric #define lines, in order of first appearance
--     name, is_int, default, min, max, min_exclusive / max_exclusive (true or nil),
--     desc (trailing comment), lines. Only #defines inside a hook pass body count: mpv
--     discards text before the first header and after a PARAM default.
--   skipped_defines #define lines that are not offered, with a reason:
--     "constant" (PI and friends), "macro" (function-like), "expression" (not a plain number),
--     "conflict" (same name, different values in different passes)
--   errors          parse errors mpv would also reject; tests compare only `kind` and `line`.
--                   Kind "trailing_text" fails on gpu-next only (vo=gpu ignores that text).
--   requires_gpu_next  true when any param is CONSTANT, DYNAMIC or uint (vo=gpu rejects those)
--   gpu_next_reason    "params" when that is why; "builtin" (with gpu_next_builtin, the name)
--                      when the shader calls linearize() or delinearize() without defining
--                      it (vo=gpu loads it, but it does not compile); nil otherwise
--
-- `loads` was measured with tests/tools/fixture_check.lua on mpv v0.42.0-38 + libplacebo 7.391.

local none = {}

return {
    param_float = {
        loads = { gpu = true, ["gpu-next"] = true },
        parse = {
            params = {
                { name = "gain", type = "float", desc = "Output gain", min = 0.0, max = 2.0, default = 1.0, line = 1 },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = false,
        },
    },

    param_float_crlf = {
        loads = { gpu = true, ["gpu-next"] = true },
        parse = {
            params = {
                { name = "gain", type = "float", desc = "Output gain", min = 0.0, max = 2.0, default = 1.0, line = 1 },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = false,
        },
    },

    param_int = {
        loads = { gpu = true, ["gpu-next"] = true },
        parse = {
            params = {
                { name = "levels", type = "int", desc = "Posterize levels", min = 2, max = 64, default = 16, line = 1 },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = false,
        },
    },

    param_define = {
        loads = { gpu = true, ["gpu-next"] = true },
        parse = {
            params = {
                { name = "mode", type = "define", desc = "Processing branch", min = 0, max = 2, default = 1, line = 1 },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = false,
        },
    },

    param_enum_int = {
        loads = { gpu = true, ["gpu-next"] = true },
        parse = {
            params = {
                {
                    name = "curve",
                    type = "int",
                    enum = { "LINEAR", "SOFT", "HARD" },
                    desc = "Tone curve",
                    min = 0,
                    max = 2,
                    default = 0,
                    line = 1,
                },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = false,
        },
    },

    param_enum_define = {
        loads = { gpu = true, ["gpu-next"] = true },
        parse = {
            params = {
                {
                    name = "kernel",
                    type = "define",
                    enum = { "BOX", "TENT", "GAUSS" },
                    desc = "Blur kernel",
                    min = 0,
                    max = 2,
                    default = 0,
                    line = 1,
                },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = false,
        },
    },

    param_constant = {
        loads = { gpu = false, ["gpu-next"] = true },
        parse = {
            params = {
                {
                    name = "strength",
                    type = "float",
                    qualifier = "constant",
                    desc = "Compile-time strength (gpu-next only)",
                    min = 0.0,
                    max = 1.0,
                    default = 0.5,
                    line = 1,
                },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = true,
            gpu_next_reason = "params",
        },
    },

    param_dynamic = {
        loads = { gpu = false, ["gpu-next"] = true },
        parse = {
            params = {
                {
                    name = "phase",
                    type = "float",
                    qualifier = "dynamic",
                    desc = "Per-frame phase (gpu-next only)",
                    min = 0.0,
                    max = 6.2832,
                    default = 0.0,
                    line = 1,
                },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = true,
            gpu_next_reason = "params",
        },
    },

    param_uint = {
        loads = { gpu = false, ["gpu-next"] = true },
        parse = {
            params = {
                -- No MINIMUM in the file: uint's implicit minimum 0 is reported.
                {
                    name = "radius",
                    type = "uint",
                    desc = "Unsigned radius (gpu-next only)",
                    min = 0,
                    max = 8,
                    default = 2,
                    line = 1,
                },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = true,
            gpu_next_reason = "params",
        },
    },

    param_unbounded = {
        loads = { gpu = true, ["gpu-next"] = true },
        parse = {
            params = {
                { name = "bias", type = "float", desc = "No bounds at all", default = 0.0, line = 1 },
                { name = "lift", type = "float", desc = "Lower bound only", min = 0.0, default = 0.1, line = 6 },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = false,
        },
    },

    param_auto = {
        loads = { gpu = true, ["gpu-next"] = true },
        parse = {
            params = {
                {
                    name = "amount",
                    type = "float",
                    desc = "The only user-tunable param here",
                    min = 0.0,
                    max = 1.0,
                    default = 0.25,
                    line = 9,
                },
            },
            auto = { "chroma_offset_x", "PTS" },
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = false,
        },
    },

    params_mixed = {
        loads = { gpu = true, ["gpu-next"] = true },
        parse = {
            params = {
                { name = "gain", type = "float", desc = "Output gain", min = 0.0, max = 2.0, default = 1.0, line = 1 },
                {
                    name = "steps",
                    type = "int",
                    desc = "Declared between two hooks",
                    min = 1,
                    max = 8,
                    default = 4,
                    line = 17,
                },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = false,
        },
    },

    defines_only = {
        loads = { gpu = true, ["gpu-next"] = true },
        parse = {
            params = none,
            auto = none,
            defines = {
                {
                    name = "curve_height",
                    is_int = false,
                    default = 1.0,
                    min = 0,
                    min_exclusive = true,
                    desc = "Main control of sharpening strength [>0]",
                    lines = { 9 },
                },
                {
                    name = "taps",
                    is_int = true,
                    default = 2,
                    min = 1,
                    max = 4,
                    desc = "Tap count [1, 4]",
                    lines = { 10 },
                },
                { name = "bias", is_int = false, default = -0.25, lines = { 11 } },
                { name = "tiny", is_int = false, default = 0.001, lines = { 12 } },
                { name = "shared_amount", is_int = false, default = 0.5, lines = { 16, 31 } },
            },
            skipped_defines = {
                { name = "PI", reason = "constant", line = 13 },
                { name = "Kernel", reason = "macro", line = 14 },
                { name = "sigma", reason = "expression", line = 15 },
                { name = "pass_scale", reason = "conflict", line = 17 },
            },
            errors = none,
            requires_gpu_next = false,
        },
    },

    broken_glsl = {
        -- Parses cleanly; the GLSL itself fails to compile on both renderers. mpv reports the
        -- error against its generated source; errors.lua must map it back to user line 12.
        loads = { gpu = false, ["gpu-next"] = false },
        compile_error_line = 12,
        parse = {
            params = {
                { name = "gain", type = "float", min = 0.0, max = 2.0, default = 1.0, line = 1 },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = none,
            requires_gpu_next = false,
        },
    },

    broken_param = {
        loads = { gpu = false, ["gpu-next"] = false },
        parse = {
            params = none,
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = { { kind = "bad_type", line = 2 } },
            requires_gpu_next = false,
        },
    },

    broken_inline_directive = {
        -- Both parsers split the file at every "//!", not only at line starts, so the
        -- "//!PARAM" inside the line 1 comment opens a parameter block with no type.
        loads = { gpu = false, ["gpu-next"] = false },
        parse = {
            params = none,
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = { { kind = "missing_type", line = 1 } },
            requires_gpu_next = false,
        },
    },

    mixed = {
        -- PARAM and #define in one shader (the model shows the defines only with
        -- defines=always). "//!" inside a DESC is fine: a header line is one directive.
        -- before_first_header sits before the first header, where mpv ignores text, so it
        -- is neither offered nor reported.
        loads = { gpu = true, ["gpu-next"] = true },
        parse = {
            params = {
                {
                    name = "gain",
                    type = "float",
                    desc = "Gain (see //!HOOK docs)",
                    min = 0.0,
                    max = 2.0,
                    default = 1.0,
                    line = 5,
                },
            },
            auto = none,
            defines = {
                { name = "strength", is_int = false, default = 0.5, min = 0, max = 1, desc = "[0, 1]", lines = { 16 } },
                { name = "lo_only", is_int = false, default = 0.2, min = 0.1, desc = "[>=0.1]", lines = { 17 } },
                { name = "hi_only", is_int = true, default = 4, max = 8, desc = "[<=8]", lines = { 18 } },
                {
                    name = "hi_strict",
                    is_int = false,
                    default = 0.9,
                    max = 1,
                    max_exclusive = true,
                    desc = "[<1]",
                    lines = { 19 },
                },
            },
            skipped_defines = {
                { name = "Eps", reason = "constant", line = 20 },
                { name = "mixed_kind", reason = "conflict", line = 21 },
            },
            errors = none,
            requires_gpu_next = false,
        },
    },

    broken_param_many = {
        -- One of each PARAM error. mpv stops at the first; params.parse reports all of them
        -- and keeps the valid params, so the menu can list every problem at once.
        loads = { gpu = false, ["gpu-next"] = false },
        parse = {
            params = {
                { name = "f", type = "float", default = 0.5, line = 25 },
                { name = "ok", type = "float", default = 0.75, line = 33 },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = {
                { kind = "bad_value", line = 5 },
                { kind = "bad_value", line = 9 },
                { kind = "bad_bound", line = 13 },
                { kind = "enum_type", line = 17 },
                { kind = "unknown_directive", line = 22 },
                { kind = "duplicate", line = 29 },
                { kind = "missing_value", line = 44 },
            },
            requires_gpu_next = false,
        },
    },

    param_trailing_text = {
        -- Text between a PARAM default and the next "//!": vo=gpu ignores it, libplacebo
        -- parses it as part of the value and rejects the shader ("Failed parsing variable
        -- data"). The #define there is in no pass, so it is not offered either.
        loads = { gpu = true, ["gpu-next"] = false },
        parse = {
            params = {
                { name = "gain", type = "float", default = 1.0, line = 1 },
            },
            auto = none,
            defines = none,
            skipped_defines = none,
            errors = { { kind = "trailing_text", line = 4 } },
            requires_gpu_next = false,
        },
    },
}
