-- luacheck config. Run from the repo root: luacheck .
std = "lua52"
max_line_length = 120

-- Engine globals LuaCs provides; a mod reads them but must not assign them. Add the ones your mod uses.
local luacs_globals = {
    "CLIENT",
    "SERVER",
    "Game",
    "Hook",
    "Timer",
    "LuaUserData",
    "Submarine",
    "Character",
    "CharacterTeamType",
    "Item",
    "ItemPrefab",
    "Identifier",
    "Networking",
    "File",
    "json",
    -- Client GUI and input.
    "GUI",
    "Vector2",
    "PlayerInput",
    "Keys",
}

-- The test runner assigns stubs for the same globals and swaps print to capture log lines.
local test_globals = { "print" }
for _, name in ipairs(luacs_globals) do
    test_globals[#test_globals + 1] = name
end

files["GeneHarvesterCI/Lua"] = {
    read_globals = luacs_globals,
}

files["tests/run_tests.lua"] = { globals = test_globals }
