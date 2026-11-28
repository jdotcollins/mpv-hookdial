-- hookdial/presets.lua — the preset store (docs/spec.md section 5.4).
-- Pure module: no mp, mp.utils, io or os; no global state.

local M = {}

local MAX_NAME_BYTES = 64

-- name helpers -------------------------------------------------------------------------------

-- Returns the trimmed name, or nil when it is not a valid preset name.
local function clean_name(name)
    if type(name) ~= "string" then
        return nil
    end
    local trimmed = name:match("^%s*(.-)%s*$")
    local bytes = #trimmed
    if bytes < 1 or bytes > MAX_NAME_BYTES then
        return nil
    end
    return trimmed
end

local function deep_copy(v)
    if type(v) ~= "table" then
        return v
    end
    local copy = {}
    for k, item in pairs(v) do
        copy[k] = deep_copy(item)
    end
    return copy
end

local function empty_values()
    return { params = {}, defines = {} }
end

-- Store --------------------------------------------------------------------------------------

function M.new()
    return { presets = {} }
end

function M.names(store, shader_name)
    local out = {}
    local by_shader = store.presets[shader_name]
    if not by_shader then
        return out
    end
    for name in pairs(by_shader) do
        out[#out + 1] = name
    end
    table.sort(out, function(a, b)
        local la, lb = a:lower(), b:lower()
        if la ~= lb then
            return la < lb
        end
        return a < b
    end)
    return out
end

function M.get(store, shader_name, name)
    local by_shader = store.presets[shader_name]
    if not by_shader then
        return nil
    end
    local values = by_shader[name]
    if not values then
        return nil
    end
    return deep_copy(values)
end

function M.put(store, shader_name, name, values)
    local trimmed = clean_name(name)
    if not trimmed then
        error("invalid preset name")
    end
    local by_shader = store.presets[shader_name]
    if not by_shader then
        by_shader = {}
        store.presets[shader_name] = by_shader
    end
    by_shader[trimmed] = deep_copy(values)
end

function M.remove(store, shader_name, name)
    local by_shader = store.presets[shader_name]
    if not by_shader or by_shader[name] == nil then
        return false
    end
    by_shader[name] = nil
    if next(by_shader) == nil then
        store.presets[shader_name] = nil
    end
    return true
end

-- JSON table form ----------------------------------------------------------------------------

-- Numbers go out as %.9g strings: mpv's utils.format_json prints floats with %f and would
-- turn 1e-7 into "0.000000". ENUM values are already strings and pass through.
local function encode_map(map)
    local out = {}
    for k, v in pairs(map or {}) do
        if type(v) == "number" then
            out[k] = string.format("%.9g", v)
        else
            out[k] = v
        end
    end
    return out
end

function M.to_table(store)
    local out = { version = 1, presets = {} }
    for shader_name, by_shader in pairs(store.presets) do
        local encoded = {}
        for name, values in pairs(by_shader) do
            encoded[name] = {
                params = encode_map(values.params),
                defines = encode_map(values.defines),
            }
        end
        out.presets[shader_name] = encoded
    end
    return out
end

-- A numeric string becomes a number; any other string stays (fit checks it later).
local function decode_value(v)
    if type(v) == "number" then
        return v
    end
    if type(v) == "string" then
        return tonumber(v) or v
    end
    return nil
end

local function decode_values(tbl)
    local values = empty_values()
    if type(tbl.params) == "table" then
        for k, v in pairs(tbl.params) do
            local decoded = decode_value(v)
            if decoded ~= nil then
                values.params[k] = decoded
            else
                return nil
            end
        end
    end
    if type(tbl.defines) == "table" then
        for k, v in pairs(tbl.defines) do
            local decoded = decode_value(v)
            if decoded ~= nil then
                values.defines[k] = decoded
            else
                return nil
            end
        end
    end
    return values
end

function M.from_table(tbl)
    if type(tbl) ~= "table" then
        return M.new(), {}
    end
    if tbl.version ~= 1 then
        return M.new(), { "unsupported presets version " .. tostring(tbl.version) }
    end

    local store = M.new()
    local warnings = {}
    if type(tbl.presets) ~= "table" then
        return store, warnings
    end

    for shader_name, by_shader in pairs(tbl.presets) do
        if type(by_shader) ~= "table" then
            warnings[#warnings + 1] = "dropping malformed shader entry " .. tostring(shader_name)
        else
            for name, values_tbl in pairs(by_shader) do
                local trimmed = clean_name(name)
                local values = type(values_tbl) == "table" and decode_values(values_tbl) or nil
                if trimmed and values then
                    M.put(store, shader_name, trimmed, values)
                else
                    warnings[#warnings + 1] = "dropping malformed preset " ..
                        tostring(shader_name) .. "/" .. tostring(name)
                end
            end
        end
    end
    return store, warnings
end

-- Fitting presets to a schema -----------------------------------------------------------------

local function round_int(v)
    return math.floor(v + 0.5)
end

-- Clamp to the bounds; a value that lands on an exclusive bound is invalid.
-- Returns the fitted number, or nil when bad_value.
local function fit_number(v, min, max, min_exclusive, max_exclusive)
    if min ~= nil and v < min then
        v = min
    end
    if max ~= nil and v > max then
        v = max
    end
    if min_exclusive and min ~= nil and v <= min then
        return nil
    end
    if max_exclusive and max ~= nil and v >= max then
        return nil
    end
    return v
end

local function fit_param(p, value)
    if p.enum then
        if type(value) == "string" then
            for _, enum_name in ipairs(p.enum) do
                if enum_name == value then
                    return value
                end
            end
            return nil
        end
        if type(value) == "number" and value == math.floor(value)
            and p.min ~= nil and p.max ~= nil
            and value >= p.min and value <= p.max then
            return p.enum[value + 1]
        end
        return nil
    end
    if type(value) ~= "number" then
        return nil
    end
    local v = value
    if p.type == "int" or p.type == "uint" or p.type == "define" then
        v = round_int(v)
    end
    return fit_number(v, p.min, p.max, p.min_exclusive, p.max_exclusive)
end

local function fit_define(d, value)
    if type(value) ~= "number" then
        return nil
    end
    local v = value
    if d.is_int then
        v = round_int(v)
    end
    return fit_number(v, d.min, d.max, d.min_exclusive, d.max_exclusive)
end

function M.fit(values, schema)
    schema = schema or {}
    local schema_params = schema.params or {}
    local schema_defines = schema.defines or {}
    local fitted = empty_values()
    local skipped = {}
    local src = values or {}

    for name, value in pairs(src.params or {}) do
        local p = schema_params[name]
        if not p then
            skipped[#skipped + 1] = { kind = "param", name = name, reason = "unknown" }
        else
            local fitted_value = fit_param(p, value)
            if fitted_value == nil then
                skipped[#skipped + 1] = { kind = "param", name = name, reason = "bad_value" }
            else
                fitted.params[name] = fitted_value
            end
        end
    end

    for name, value in pairs(src.defines or {}) do
        local d = schema_defines[name]
        if not d then
            skipped[#skipped + 1] = { kind = "define", name = name, reason = "unknown" }
        else
            local fitted_value = fit_define(d, value)
            if fitted_value == nil then
                skipped[#skipped + 1] = { kind = "define", name = name, reason = "bad_value" }
            else
                fitted.defines[name] = fitted_value
            end
        end
    end

    return fitted, skipped
end

return M
