-- Four talents pay out when a character opens a corpse or a container. Crew Initiative's bots take items without
-- opening anything, so this opens things for a moment as they come near. The talents keep their own odds and rules.
--   Corpses (Character.SelectedCharacter): geneharvester, bloodybusiness
--   Containers (ItemContainer.Select):     scrapsavant, scavenger

local Mod = {}

Mod.CHECK_SECONDS = 0.25
Mod.RETRY_SECONDS = 10 -- wait after an error, which is logged once per round
-- Bots take items from close by. Opening a little earlier lets the extra items spawn first.
Mod.RANGE = 400
Mod.ITEMS_PER_CHECK = 400 -- how many items of a wreck are sorted per check, so entering one causes no hitch
Mod.PLAYER_TEAM = 1 -- CharacterTeamType.Team1; enums reach Lua as numbers.
Mod.FRIENDLY_TEAM = 3 -- CharacterTeamType.FriendlyNPC
Mod.CORPSE_ORDERS = {
    lootcorpses = true, clearcave = true, hunt = true, escort = true, fieldmedic = true,
    lootwreck = true, lootoutpost = true,
}
Mod.CONTAINER_ORDERS = { lootwreck = true, lootoutpost = true } -- lootwreck also covers beacon stations

function Mod.reset()
    Mod.opened = {} -- [corpse or container][bot] = true
    Mod.stores = {} -- [submarine] = its containers, found a few items at a time
    Mod.next_check = 0
    Mod.failed = false
end
Mod.reset()

function Mod.has_order(bot, wanted)
    local orders = bot.CurrentOrders
    if orders == nil then
        return false
    end
    for _, order in ipairs(orders) do
        if order ~= nil and wanted[string.lower(tostring(order.Identifier.Value))] then
            return true
        end
    end
    return false
end

function Mod.is_crew_bot(c)
    return not c.Removed and not c.IsDead and c.TeamID == Mod.PLAYER_TEAM and c.IsBot and not c.IsIncapacitated
end

function Mod.was_opened(target, bot)
    return Mod.opened[target] ~= nil and Mod.opened[target][bot] == true
end

function Mod.mark_opened(target, bot)
    Mod.opened[target] = Mod.opened[target] or {}
    Mod.opened[target][bot] = true
end

function Mod.in_range(bot, target)
    local a, b = bot.WorldPosition, target.WorldPosition
    local dx, dy = a.X - b.X, a.Y - b.Y
    return dx * dx + dy * dy < Mod.RANGE * Mod.RANGE
end

function Mod.log(bot, target)
    print("[Loot Perks CI] " .. tostring(bot.Name) .. " opened " .. tostring(target.Name))
end

-- Corpses -----------------------------------------------------------------------------------------

function Mod.is_corpse(c)
    return c.IsDead and not c.Removed and not c.IsHuman and c.Inventory ~= nil and not c.IsMachine
end

-- The same limits as the talents, so nothing is opened that can't pay out.
function Mod.corpse_pays(corpse, gene, blood)
    local health = corpse.MaxHealth
    return (gene and health > 25 and not corpse.IsPet) or (blood and health > 300 and not corpse.IsHusk)
end

function Mod.open_corpses(bot, characters)
    local gene, blood = bot.HasTalent("geneharvester"), bot.HasTalent("bloodybusiness")
    -- A bot who is dragging or treating somebody must not lose his grip.
    if not (gene or blood) or bot.SelectedCharacter ~= nil or not Mod.has_order(bot, Mod.CORPSE_ORDERS) then
        return
    end
    for _, c in ipairs(characters) do
        if Mod.is_corpse(c) and not Mod.was_opened(c, bot) and c.SelectedBy == nil and c.Submarine == bot.Submarine
            and Mod.corpse_pays(c, gene, blood) and Mod.in_range(bot, c) then
            Mod.mark_opened(c, bot)
            bot.SelectCharacter(c)
            bot.DeselectCharacter()
            Mod.log(bot, c)
        end
    end
end

-- Containers --------------------------------------------------------------------------------------

-- Returns the containers found so far in `sub` and sorts the next few items.
function Mod.containers_of(sub)
    local store = Mod.stores[sub]
    if store == nil then
        store = { items = sub.GetItems(false), at = 0, list = {}, count = 0 }
        Mod.stores[sub] = store
    end
    if store.items ~= nil then
        for _ = 1, Mod.ITEMS_PER_CHECK do
            store.at = store.at + 1
            local item = store.items[store.at]
            if item == nil then
                store.items = nil
                break
            end
            if not item.Removed and item.HasTag("container") then
                local container = item.GetComponentString("ItemContainer")
                -- Opening one of these picks up what is inside instead.
                if container ~= nil and not container.AutoInteractWithContained then
                    store.count = store.count + 1
                    store.list[store.count] = { item = item, container = container }
                end
            end
        end
    end
    return store.list
end

function Mod.open_containers(bot)
    local sub = bot.Submarine
    if sub == nil or sub.Info.IsPlayer then
        return
    end
    local scrap, scavenger = bot.HasTalent("scrapsavant"), bot.HasTalent("scavenger")
    if not (scavenger or (scrap and sub.Info.IsWreck)) or not Mod.has_order(bot, Mod.CONTAINER_ORDERS) then
        return
    end
    -- Crew Initiative takes nothing from the cabinets of a friendly station.
    if sub.Info.IsOutpost and sub.TeamID == Mod.FRIENDLY_TEAM then
        return
    end
    for _, entry in ipairs(Mod.containers_of(sub)) do
        local item = entry.item
        if not Mod.was_opened(item, bot) and not item.Removed and item.ParentInventory == nil
            and Mod.in_range(bot, item) and item.IsInteractable(bot) and entry.container.IsAccessible()
            and entry.container.HasRequiredItems(bot, false) then
            Mod.mark_opened(item, bot)
            -- Only runs the talents. The bot's selected item changes in Item.TryInteract, which isn't called.
            entry.container.Select(bot)
            Mod.log(bot, item)
        end
    end
end

-- Hooks -------------------------------------------------------------------------------------------

function Mod.scan()
    local characters = Character.CharacterList
    for _, bot in ipairs(characters) do
        if Mod.is_crew_bot(bot) then
            Mod.open_corpses(bot, characters)
            Mod.open_containers(bot)
        end
    end
end

function Mod.on_think()
    if Game.Paused or not Game.RoundStarted then
        return
    end
    local now = Timer.GetTime()
    if now < Mod.next_check then
        return
    end
    Mod.next_check = now + Mod.CHECK_SECONDS
    local ok, err = pcall(Mod.scan)
    if not ok then
        Mod.next_check = now + Mod.RETRY_SECONDS
        if not Mod.failed then
            Mod.failed = true
            print("[Loot Perks CI] error, trying again every 10 s: " .. tostring(err))
        end
    end
end

-- The server (or singleplayer) decides; a multiplayer client does nothing.
if CLIENT and Game.IsMultiplayer then
    return Mod
end

Hook.Add("think", "geneharvesterci.think", Mod.on_think)
Hook.Add("roundStart", "geneharvesterci.roundStart", Mod.reset)
Hook.Add("roundEnd", "geneharvesterci.roundEnd", Mod.reset)

return Mod
