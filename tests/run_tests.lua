-- Offline tests with stubs that stand in for the game. Run from the repo root, on both interpreters:
--   lua tests/run_tests.lua
--   pwsh -NoProfile -File tools/run_moonsharp.ps1 -Script tests/run_tests.lua
-- Passing here does not prove the mod works: an in-game run is still needed.

local script_dir = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
-- The file under test, relative to this script. MoonSharp has no package.path, so load files with loadfile.
local MOD_FILE = script_dir .. "/../GeneHarvesterCI/Lua/Autorun/geneharvester_ci.lua"

-- Assertions -------------------------------------------------------------------------------------

local passed, failed = 0, 0
local real_print = print

local function check(name, condition, detail)
    if condition then
        passed = passed + 1
    else
        failed = failed + 1
        real_print("FAIL " .. name .. (detail and (": " .. detail) or ""))
    end
end

local function eq(name, got, want)
    check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

-- Runs one test body; an error inside it counts as a failure instead of stopping the run.
local function test(name, body)
    local ok, err = pcall(body)
    check(name .. " (ran without error)", ok, tostring(err))
end

-- Engine stubs -----------------------------------------------------------------------------------

-- A C# List or array as Lua sees it: a new table copy on every read, so changing it changes nothing in game.
local function clr_list(values)
    local copy = {}
    for i, value in ipairs(values) do
        copy[i] = value
    end
    return copy
end

local NIL = {}
-- A game object as Lua sees it: reading or writing a member it does not have is an error, not nil.
local function clr_object(members)
    return setmetatable({}, {
        __index = function(_, key)
            if members[key] == nil then
                error("cannot access field " .. tostring(key) .. " of userdata")
            end
            if members[key] == NIL then return nil end
            return members[key]
        end,
        __newindex = function(_, key, value)
            if members[key] == nil then
                error("cannot access field " .. tostring(key) .. " of userdata")
            end
            members[key] = value
        end,
    })
end

-- Enums arrive as numbers (Character.cs).
local CHARACTER_TEAM_TYPE = { None = 0, Team1 = 1, Team2 = 2, FriendlyNPC = 3 }

local world = {}

-- Clears every global the mod can see and builds fresh stubs. Call it at the start of each test.
local function reset_stubs(opts)
    opts = opts or {}
    world = {
        clock = 0,
        hooks = {},
        timers = {},
        characters = opts.characters or {},
        printed = {},
    }
    CLIENT = opts.client ~= false
    SERVER = opts.server == true
    CharacterTeamType = CHARACTER_TEAM_TYPE
    Game = {
        IsMultiplayer = opts.multiplayer == true,
        IsSingleplayer = opts.multiplayer ~= true,
        RoundStarted = opts.round_started ~= false,
        Paused = opts.paused == true,
    }
    Hook = {
        Add = function(event_name, id, fn)
            world.hooks[event_name] = world.hooks[event_name] or {}
            world.hooks[event_name][id] = fn
        end,
        Remove = function(event_name, id)
            if world.hooks[event_name] then
                world.hooks[event_name][id] = nil
            end
        end,
    }
    Timer = {
        GetTime = function() return world.clock end,
        -- Timer.Wait(fn, milliseconds): run fn once the clock passes the delay.
        Wait = function(fn, ms)
            world.timers[#world.timers + 1] = { at = world.clock + ms / 1000, fn = fn }
        end,
    }
    -- CharacterList is a List<Character>: every read returns a new table copy. Any other member is an error,
    -- as on the game's own static class; add the members your mod uses.
    Character = setmetatable({}, {
        __index = function(_, key)
            if key == "CharacterList" then
                return clr_list(world.characters)
            end
            error("cannot access field " .. tostring(key) .. " of static userdata Character", 2)
        end,
        __newindex = function(_, key)
            error("cannot set field " .. tostring(key) .. " of static userdata Character", 2)
        end,
    })
end

-- Fires every callback added for `event_name`, as the game does each frame for "think".
local function fire(event_name, ...)
    for _, fn in pairs(world.hooks[event_name] or {}) do
        fn(...)
    end
end

-- Moves the stub clock forward and runs the Timer.Wait callbacks that came due.
local function advance(seconds)
    world.clock = world.clock + seconds
    local due, later = {}, {}
    for _, t in ipairs(world.timers) do
        if t.at <= world.clock then
            due[#due + 1] = t
        else
            later[#later + 1] = t
        end
    end
    world.timers = later
    for _, t in ipairs(due) do
        t.fn()
    end
end

-- Loads the mod with print captured; returns the module table the file returns.
local function load_mod()
    world.printed = {}
    print = function(line) world.printed[#world.printed + 1] = tostring(line) end
    local chunk = assert(loadfile(MOD_FILE))
    local ok, mod = pcall(chunk)
    print = real_print
    if not ok then
        error(mod, 0)
    end
    return mod
end

local function capture(fn)
    print = function(line) world.printed[#world.printed + 1] = tostring(line) end
    local ok, err = pcall(fn)
    print = real_print
    if not ok then
        error(err, 0)
    end
end

local function char(o)
    o = o or {}
    local self
    local m = {
        Name = o.name or "x", TeamID = o.team or 0, IsDead = o.dead == true, Removed = o.removed == true,
        IsHuman = o.human == true, IsBot = o.bot == true, IsIncapacitated = o.down == true,
        Submarine = o.sub or NIL, WorldPosition = { X = o.x or 0, Y = 0 }, Inventory = o.noinv and NIL or {},
        SelectedCharacter = o.holding or NIL, SelectedBy = o.held or NIL, picks = {}, releases = { 0 },
        HasTalent = function(id) return o.talent == true and id == "geneharvester" or o.talent == id end,
        CurrentOrders = NIL, IsMachine = o.machine == true, IsPet = o.pet == true, IsHusk = o.husk == true,
        MaxHealth = o.health or 100,
    }
    if o.order then m.CurrentOrders = { clr_object({ Identifier = { Value = o.order } }) } end
    m.SelectCharacter = function(c) m.picks[#m.picks + 1] = c; m.SelectedCharacter = c end
    m.DeselectCharacter = function() m.releases[1] = m.releases[1] + 1; m.SelectedCharacter = NIL end
    self = clr_object(m)
    return self
end

local function medic(o)
    o = o or {}
    local d = { name = "Doc", team = 1, human = true, bot = true, talent = true, order = "lootcorpses" }
    for k, v in pairs(o) do d[k] = v end
    return char(d)
end

local function run(list, opts)
    opts = opts or {}
    opts.characters = list
    reset_stubs(opts)
    local mod = load_mod()
    capture(function() fire("think") end)
    return mod
end

test("a medic rolls each near corpse once and lets go", function()
    local doc, near, far = medic(), char({ dead = true, x = 300 }), char({ dead = true, x = 900 })
    run({ doc, near, far })
    eq("one pick", #doc.picks, 1)
    check("the near one", doc.picks[1] == near)
    eq("released", doc.releases[1], 1)
    check("holds nobody", doc.SelectedCharacter == nil)
    advance(1)
    capture(function() fire("think") end)
    eq("not twice", #doc.picks, 1)
    capture(function() fire("roundEnd") end)
    eq("no failure", world.printed[1], "[Loot Perks CI] Doc opened x")
end)

local function never(name, o, corpse, opts)
    test(name, function()
        local doc = medic(o)
        local mod = run({ doc, char(corpse or { dead = true }) }, opts)
        eq(name, #doc.picks, 0)
        eq(name .. ": did not fail", mod.failed, false)
    end)
end
never("no talent", { talent = false })
never("no order", { order = false })
never("other order", { order = "fixleaks" })
never("player controlled", { bot = false })
never("other team", { team = 2 })
never("dead medic", { dead = true })
never("downed medic", { down = true })
never("busy dragging", { holding = {} })
never("living monster", {}, { dead = false })
never("dead human", {}, { dead = true, human = true })
never("removed corpse", {}, { dead = true, removed = true })
never("no inventory", {}, { dead = true, noinv = true })
never("machine", {}, { dead = true, machine = true })
never("pet", {}, { dead = true, pet = true })
never("25 health", {}, { dead = true, health = 25 })
never("held by someone", {}, { dead = true, held = {} })
never("other side of the hull", {}, { dead = true, sub = {} })
never("paused", {}, nil, { paused = true })
never("no round", {}, nil, { round_started = false })

test("every supported order works", function()
    for _, id in ipairs({ "lootcorpses", "clearcave", "hunt", "escort", "fieldmedic", "LootCorpses",
        "lootwreck", "lootoutpost" }) do
        local doc = medic({ order = id })
        run({ doc, char({ dead = true }) })
        eq(id, #doc.picks, 1)
    end
end)

test("an error is logged once, waits, then the scan recovers", function()
    local doc, corpse = medic(), char({ dead = true })
    reset_stubs({ characters = { clr_object({ Removed = false }), doc, corpse } })
    local mod = load_mod()
    capture(function() fire("think") end)
    advance(11)
    capture(function() fire("think") end)
    eq("logged once", #world.printed, 1)
    eq("marked failed", mod.failed, true)
    world.characters = { doc, corpse }
    advance(1)
    capture(function() fire("think") end)
    eq("still waiting", #doc.picks, 0)
    advance(10)
    capture(function() fire("think") end)
    eq("recovered", #doc.picks, 1)
    fire("roundStart")
    eq("reset", mod.failed, false)
end)

never("blood: 300 health", { talent = "bloodybusiness" }, { dead = true, health = 300 })
never("blood: husk", { talent = "bloodybusiness" }, { dead = true, health = 500, husk = true })
test("blood: a big monster is opened, also after a harvester did", function()
    local a, b = medic(), medic({ talent = "bloodybusiness" })
    local big = char({ dead = true, health = 301, pet = true })
    local both = char({ dead = true, health = 301 })
    run({ a, b, big, both })
    eq("harvester skips the pet", #a.picks, 1)
    eq("blood takes both", #b.picks, 2)
end)

-- Containers

local function sub_of(kind, o)
    o = o or {}
    local s = { reads = { 0 }, TeamID = o.team or 0, Info = clr_object({
        IsPlayer = kind == "player", IsWreck = kind == "wreck", IsOutpost = kind == "outpost" }) }
    s.contents = {}
    s.GetItems = function(connected)
        assert(connected == false)
        s.reads[1] = s.reads[1] + 1
        return clr_list(s.contents)
    end
    return clr_object(s)
end

local function box(sub, o)
    o = o or {}
    local opened = {}
    local container = clr_object({
        AutoInteractWithContained = o.auto == true,
        IsAccessible = function() return o.shut ~= true end,
        HasRequiredItems = function(_, message) assert(message == false); return o.locked ~= true end,
        Select = function(c) opened[#opened + 1] = c; return true end,
    })
    local item = clr_object({
        Name = "Cabinet", Removed = o.removed == true, ParentInventory = o.inside and {} or NIL,
        WorldPosition = { X = o.x or 0, Y = 0 }, opened = opened,
        HasTag = function(tag) return tag == "container" and o.untagged ~= true end,
        GetComponentString = function(name) if name == "ItemContainer" and not o.bare then return container end end,
        IsInteractable = function() return o.fixed ~= true end,
    })
    sub.contents[#sub.contents + 1] = item
    return item
end

local function looter(sub, talent, o)
    local d = { sub = sub, talent = talent, order = "lootwreck" }
    for k, v in pairs(o or {}) do d[k] = v end
    return medic(d)
end

local function opens(name, want, kind, talent, o, box_o, sub_o)
    test(name, function()
        local sub = sub_of(kind, sub_o)
        local item, bot = box(sub, box_o), looter(sub, talent, o)
        local mod = run({ bot })
        eq(name, #item.opened, want)
        eq(name .. ": did not fail", mod.failed, false)
        advance(1)
        capture(function() fire("think") end)
        eq(name .. ": still", #item.opened, want)
    end)
end
opens("scrap in a wreck", 1, "wreck", "scrapsavant")
opens("scrap not in a beacon", 0, "beacon", "scrapsavant")
opens("scavenger in a wreck", 1, "wreck", "scavenger")
opens("scavenger in a beacon", 1, "beacon", "scavenger")
opens("scavenger in an abandoned outpost", 1, "outpost", "scavenger", { order = "lootoutpost" })
opens("scavenger not in a friendly outpost", 0, "outpost", "scavenger", { order = "lootoutpost" }, nil, { team = 3 })
opens("scavenger not at home", 0, "player", "scavenger")
opens("no container talent", 0, "wreck", "geneharvester")
opens("no loot order", 0, "wreck", "scavenger", { order = "lootcorpses" })
opens("a player", 0, "wreck", "scavenger", { bot = false })
opens("far container", 0, "wreck", "scavenger", nil, { x = 900 })
opens("locked container", 0, "wreck", "scavenger", nil, { locked = true })
opens("shut container", 0, "wreck", "scavenger", nil, { shut = true })
opens("not interactable", 0, "wreck", "scavenger", nil, { fixed = true })
opens("carried container", 0, "wreck", "scavenger", nil, { inside = true })
opens("removed container", 0, "wreck", "scavenger", nil, { removed = true })
opens("auto-interact container", 0, "wreck", "scavenger", nil, { auto = true })
opens("not tagged", 0, "wreck", "scavenger", nil, { untagged = true })
opens("no component", 0, "wreck", "scavenger", nil, { bare = true })

test("each talented bot opens a container once, outside a sub nothing happens", function()
    local sub = sub_of("wreck")
    local item = box(sub)
    run({ looter(sub, "scavenger"), looter(sub, "scrapsavant"), looter(nil, "scavenger") })
    eq("two bots", #item.opened, 2)
    eq("items read once", sub.reads[1], 1)
end)

test("a big wreck is sorted over several checks", function()
    local sub = sub_of("wreck")
    for _ = 1, 900 do box(sub, { untagged = true }) end
    local last = box(sub)
    local mod = run({ looter(sub, "scavenger") })
    eq("not yet", #last.opened, 0)
    for _ = 1, 2 do advance(1); capture(function() fire("think") end) end
    eq("found", #last.opened, 1)
    eq("read once", sub.reads[1], 1)
    fire("roundEnd")
    eq("forgotten", next(mod.stores), nil)
end)

test("a multiplayer client registers nothing, a server does", function()
    reset_stubs({ client = true, multiplayer = true })
    load_mod()
    eq("client", next(world.hooks), nil)
    reset_stubs({ client = false, server = true, multiplayer = true })
    load_mod()
    check("server", world.hooks.think ~= nil)
end)

real_print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
