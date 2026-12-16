# Loot Perks for Crew Initiative

A Barotrauma mod that lets bots use their looting talents while they carry out
[Crew Initiative](https://steamcommunity.com/sharedfiles/filedetails/?id=3852883015) orders.

**This is an unofficial add-on.** It is not made or endorsed by Crew Initiative's author. It needs Crew Initiative from
the Workshop and contains none of its code or files.

## What it does

Some talents only pay out when a character opens a corpse or a container. Crew Initiative's bots take items without
opening anything, so those talents never trigger. With this add-on they do, at the game's normal odds.

| Talent | Class | What the bot gets | Crew Initiative orders |
| --- | --- | --- | --- |
| Gene Harvester | Medical doctor | 20% chance of unidentified genetic material per monster | Loot corpses, Clear cave, Hunt, Escort, Field medic, Loot wreck, Loot beacon station, Loot outpost |
| Bloody Business | Medical doctor | Alien blood from monsters with more than 300 health, except husks and machines | Same as above |
| Scrap Savant | Mechanic | 20% chance of extra scrap per container | Loot wreck |
| Scavenger | Security officer | 25% chance of extra loot per container | Loot wreck, Loot beacon station, Loot outpost (abandoned ones) |

Only bots in your own crew who have the talent are affected.

## Install

1. Subscribe to [Crew Initiative](https://steamcommunity.com/sharedfiles/filedetails/?id=3852883015) and
   [Lua For Barotrauma](https://steamcommunity.com/sharedfiles/filedetails/?id=2559634234).
2. Copy the `GeneHarvesterCI` folder into your Barotrauma `LocalMods` folder.
3. Enable all three in **Settings > Mods** and restart the game.

In multiplayer the server needs the add-on. On a client it does nothing.

To see it working, open the console (F3) and look for lines like `[Loot Perks CI] <bot> opened Steel Cabinet`. That
means the bot opened it, not that the talent paid out.

## Limits

- Crew Initiative does not send bots to monsters that carry nothing. Those are only opened when a bot passes close by,
  and what the talent adds may stay in the monster.
- A locked container only counts once the bot has the key in a slot of its own inventory, not in a bag. The extra loot
  may then come too late for that bot to take it.
- Distance is all that counts, so a bot can open something through a wall. The extra loot waits there.

## Tested

- Version 0.1.0, which only had Gene Harvester, ran in a game on Barotrauma 1.15.38.1 without errors.
- Version 0.2.0 has passed its offline tests but has not been played yet. Multiplayer is untested.

## Development

```
lua tests/run_tests.lua
pwsh -NoProfile -File tools/run_moonsharp.ps1 -Script tests/run_tests.lua
luacheck .
```

Coding standards: [STANDARDS.md](STANDARDS.md).

## License

MIT, see [LICENSE](LICENSE).
