-- PlayerData (ModuleScript, ServerScriptService)
-- Loads and saves player progress with DataStoreService.
-- Safety rules:
--   * a player whose data failed to load is NEVER saved (no overwriting real progress with zeros)
--   * loading retries with backoff; outside Studio the player is kicked instead of playing on empty data
--   * autosave every 2 minutes + save on leave + save on server shutdown

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local STORE_NAME = "PlayerProgress_v1"
local LOAD_ATTEMPTS = 3
local AUTOSAVE_INTERVAL = 120
local MAX_PURCHASE_HISTORY = 50
local ZONE_COUNT = 50

export type Profile = {
	cash: number,
	unlockedZones: { [number]: boolean },
	purchaseIds: { string }, -- recent receipt PurchaseIds, used to prevent double rewards
	boostMultiplier: number,
	boostEndsAt: number, -- os.clock() timestamp, converted to "seconds left" when saving
}

local PlayerData = {}

local profiles: { [number]: Profile } = {}
local loaded: { [number]: boolean } = {}

local store: DataStore? = nil
local ok, result = pcall(function()
	return DataStoreService:GetDataStore(STORE_NAME)
end)
if ok then
	store = result
else
	warn("DataStore unavailable (publish the place to enable saving): " .. tostring(result))
end

local function keyFor(player: Player): string
	return "Player_" .. player.UserId
end

local function newProfile(): Profile
	local zones = {}
	for i = 1, ZONE_COUNT do
		zones[i] = (i == 1)
	end
	return {
		cash = 0,
		unlockedZones = zones,
		purchaseIds = {},
		boostMultiplier = 1,
		boostEndsAt = 0,
	}
end

-- Saved data comes from an old version of the game or could be corrupted,
-- so every field is type-checked and clamped before use.
local function applySavedData(profile: Profile, saved: any)
	if type(saved) ~= "table" then
		return
	end
	profile.cash = math.max(0, tonumber(saved.cash) or 0)

	if type(saved.zones) == "table" then
		for i = 1, ZONE_COUNT do
			profile.unlockedZones[i] = (i == 1) or saved.zones[tostring(i)] == true
		end
	end

	if type(saved.purchaseIds) == "table" then
		for _, id in ipairs(saved.purchaseIds) do
			if type(id) == "string" then
				table.insert(profile.purchaseIds, id)
			end
		end
	end

	-- Boost is stored as "seconds left", so it only ticks while the player is online.
	local secondsLeft = tonumber(saved.boostSecondsLeft) or 0
	local multiplier = tonumber(saved.boostMultiplier) or 1
	if secondsLeft > 0 and multiplier > 1 then
		profile.boostMultiplier = math.clamp(multiplier, 1, 5)
		profile.boostEndsAt = os.clock() + math.min(secondsLeft, 24 * 60 * 60)
	end
end

local function serialize(profile: Profile)
	-- DataStore keys must be strings in a dictionary, so zone numbers become "1", "2", ...
	local zones = {}
	for i = 1, ZONE_COUNT do
		zones[tostring(i)] = profile.unlockedZones[i] == true
	end
	return {
		cash = profile.cash,
		zones = zones,
		purchaseIds = profile.purchaseIds,
		boostMultiplier = profile.boostMultiplier,
		boostSecondsLeft = math.floor(math.max(0, profile.boostEndsAt - os.clock())),
	}
end

-- Fired as (player, profile) once a profile is ready. Other systems listen to this
-- instead of PlayerAdded, so they never touch a half-loaded profile.
local profileReadyEvent = Instance.new("BindableEvent")
PlayerData.ProfileReady = profileReadyEvent.Event

local function load(player: Player): Profile?
	local profile = newProfile()

	if not store then
		loaded[player.UserId] = true -- no DataStore (e.g. unpublished place): play without saving
		return profile
	end

	local success, saved = false, nil
	for attempt = 1, LOAD_ATTEMPTS do
		success, saved = pcall(function()
			return store:GetAsync(keyFor(player))
		end)
		if success or not player.Parent then
			break
		end
		warn(("[DATA] Load attempt %d for %s failed: %s"):format(attempt, player.Name, tostring(saved)))
		task.wait(2 * attempt)
	end

	if not player.Parent then
		return nil
	end

	if not success then
		if RunService:IsStudio() then
			warn("[DATA] Studio has no DataStore access - playing WITHOUT saving.")
			return profile -- loaded stays false, so nothing will be saved
		end
		player:Kick("Could not load your progress. Your data is safe - please rejoin in a moment.")
		return nil
	end

	applySavedData(profile, saved) -- saved is nil for a brand new player
	loaded[player.UserId] = true
	return profile
end

function PlayerData.save(player: Player): boolean
	local profile = profiles[player.UserId]
	if not store or not profile or not loaded[player.UserId] then
		return false
	end
	local success, err = pcall(function()
		store:SetAsync(keyFor(player), serialize(profile))
	end)
	if not success then
		warn(("[DATA] Save for %s failed: %s"):format(player.Name, tostring(err)))
	end
	return success
end

function PlayerData.get(player: Player): Profile?
	return profiles[player.UserId]
end

function PlayerData.isLoaded(player: Player): boolean
	return loaded[player.UserId] == true
end

function PlayerData.recordPurchase(player: Player, purchaseId: string)
	local profile = profiles[player.UserId]
	if not profile then
		return
	end
	table.insert(profile.purchaseIds, purchaseId)
	while #profile.purchaseIds > MAX_PURCHASE_HISTORY do
		table.remove(profile.purchaseIds, 1)
	end
end

function PlayerData.hasPurchase(player: Player, purchaseId: string): boolean
	local profile = profiles[player.UserId]
	return profile ~= nil and table.find(profile.purchaseIds, purchaseId) ~= nil
end

local function onPlayerAdded(player: Player)
	local profile = load(player)
	if not player.Parent then
		loaded[player.UserId] = nil -- left while loading: forget everything
		return
	end
	if profile then
		profiles[player.UserId] = profile -- published only when fully loaded
		profileReadyEvent:Fire(player, profile)
	end
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in ipairs(Players:GetPlayers()) do -- players who joined before this script ran
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player)
	PlayerData.save(player)
	profiles[player.UserId] = nil
	loaded[player.UserId] = nil
end)

-- Autosave: if a server crashes, a player loses at most a couple of minutes.
task.spawn(function()
	while true do
		task.wait(AUTOSAVE_INTERVAL)
		for _, player in ipairs(Players:GetPlayers()) do
			PlayerData.save(player)
			task.wait(1) -- spread requests to stay under DataStore limits
		end
	end
end)

game:BindToClose(function()
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(PlayerData.save, player)
	end
	task.wait(3) -- give the parallel saves time to finish before shutdown
end)

return PlayerData
