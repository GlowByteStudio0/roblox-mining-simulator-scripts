# Mining Ages – Roblox code samples

**Mining Ages** (Polish title: *Epoki Kopalni*) is a mining simulator I designed, built and published on Roblox.
Players break ore blocks with pickaxes to earn cash, unlock 50 zones of a linear mine one gate at a time,
fight cave creatures and bosses, hatch pets and buy stronger pickaxes and swords.
The game is monetized with game passes and developer products.

▶ **Play:** https://www.roblox.com/games/89168954793598/PREMIERA-Symulator-Kopalni-Epoki

## Systems in the game

- **Saving / loading** – DataStore with load retries, autosave, save on leave and shutdown, guard against overwriting a save after a failed load
- **Robux shop** – game passes (VIP, Super Bundle, Auto-Aim) and developer products (cash packs, timed x2 boost) with duplicate-safe `ProcessReceipt`
- **Zones** – 50 zones bought in order; gates opened per player on the client, server-side anti-teleport check
- **Mining & combat** – block HP and zone prices scale exponentially; server-side hit-rate limits
- **Gear** – 33 pickaxes + 33 swords generated from formulas instead of hand-written tables
- **Pets** – 11 eggs, 4 rarities (60/28/10/2 %), stat bonuses, up to 3 equipped
- **Caves & bosses** – per-player cooldowns stored in the save
- **UI** – shop, inventory, pets, zone teleports, settings; supports `StreamingEnabled`

## Files in this folder

Cleaned-up excerpts from the live game (names translated to English, unrelated features removed).

| File | Type | What it shows |
|---|---|---|
| [`PlayerData.lua`](PlayerData.lua) | ModuleScript | Safe DataStore loading/saving, data validation, `ProfileReady` signal |
| [`Purchases.lua`](Purchases.lua) | Script | `ProcessReceipt` that rewards each purchase exactly once, `UserOwnsGamePassAsync` with retries, server-authoritative shop |
| [`ZonesServer.lua`](ZonesServer.lua) | Script | Buying zones in order, position check that pulls players out of zones they don't own |
| [`ZonesClient.lua`](ZonesClient.lua) | LocalScript | Opening bought gates only for the local player, `StreamingEnabled` support |

## Design principles

- **Never trust the client.** The client sends only *what* it wants ("VIP", a clicked gate); prices, IDs and rewards are read on the server.
- **Never lose paid progress.** A developer product is confirmed to Roblox only after the reward is saved; `PurchaseId`s are stored in the same save to block double rewards across servers.
- **Never overwrite a good save with an empty one.** A player whose data failed to load is not saved.
- **Game passes come from Roblox, not from the save**, so refunds and old saves can't desync ownership.
