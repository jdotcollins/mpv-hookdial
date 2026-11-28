-- luacheck config. mpv runs scripts on LuaJIT or Lua 5.1, so stay inside that subset.
std = "lua51"
max_line_length = 120
globals = {}
read_globals = { "mp", "jit" }
exclude_files = { "dist/**" }
