-- Purchases (Script, ServerScriptService)
-- Robux monetization: developer products (ProcessReceipt) and game passes.
-- Security rules:
--   * the client only sends an item KEY ("VIP"); IDs, prices and rewards live on the server
--   * game passes are always checked with Roblox, never read from saved data
--     (refunded pass = gone; an old save can't grant it)
--   * a product is confirmed to Roblox only AFTER the reward is saved,
--     and each PurchaseId is rewarded exactly once, even across servers

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local PlayerData = require(ServerScriptService.PlayerData)

local GAME_PASSES = {
	VIP = 2103934751,
	SUPER_BUNDLE = 2104288738,
	AUTO_AIM = 2104600750,
}

-- Cash packs give the larger of a flat amount or a % of current cash,
-- so they stay worth buying in late-game zones.
local PRODUCTS = {
	CASH_SMALL = { id = 3738181798, cash = 500, percent = 0.10 },
	CASH_MEDIUM = { id = 3738181900, cash = 3000, percent = 0.35 },
	CASH_LARGE = { id = 3738182000, cash = 15000, percent = 1.00 },
	BOOST_X2 = { id = 3738182154, multiplier = 2, duration = 15 * 60 },
}

local SHOP_CLICK_COOLDOWN = 1

local buyRequest = Instance.new("RemoteEvent")
buyRequest.Name = "BuyInShop"
buyRequest.Parent = ReplicatedStorage

local ownedPasses: { [number]: { [string]: boolean } } = {}
local grantedThisServer: { [string]: boolean } = {} -- fast path for Roblox retries
local lastShopClick: { [number]: number } = {}

---------------------------------------------------------------------
-- Game passes
---------------------------------------------------------------------

-- Retries so a paying player doesn't lose VIP because of a short Roblox outage.
local function ownsGamePass(player: Player, passId: number): boolean
	for attempt = 1, 3 do
		local ok, owns = pcall(function()
			return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId)
		end)
		if ok then
			return owns == true
		end
		if not player.Parent then
			return false
		end
		warn(("[PASS] Check %d of pass %d for %s failed: %s"):format(attempt, passId, player.Name, tostring(owns)))
		task.wait(attempt)
	end
	return false
end

local function refreshGamePasses(player: Player)
	local owned = ownedPasses[player.UserId] or {}
	ownedPasses[player.UserId] = owned
	for key, passId in pairs(GAME_PASSES) do
		-- "or": a pass bought while we were checking is not taken away
		owned[key] = ownsGamePass(player, passId) or owned[key] == true
	end
end

local function hasPass(player: Player, key: string): boolean
	local owned = ownedPasses[player.UserId]
	return owned ~= nil and owned[key] == true
end

MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, wasPurchased)
	if not wasPurchased or not player.Parent then
		return
	end
	for key, id in pairs(GAME_PASSES) do
		if id == passId then
			ownedPasses[player.UserId] = ownedPasses[player.UserId] or {}
			ownedPasses[player.UserId][key] = true
		end
	end
end)

---------------------------------------------------------------------
-- Shop button -> purchase prompt
---------------------------------------------------------------------

buyRequest.OnServerEvent:Connect(function(player, key)
	if type(key) ~= "string" then
		return
	end
	local now = os.clock()
	if lastShopClick[player.UserId] and now - lastShopClick[player.UserId] < SHOP_CLICK_COOLDOWN then
		return
	end
	lastShopClick[player.UserId] = now

	local passId = GAME_PASSES[key]
	if passId then
		if not hasPass(player, key) then
			MarketplaceService:PromptGamePassPurchase(player, passId)
		end
		return
	end

	local product = PRODUCTS[key]
	if product then
		MarketplaceService:PromptProductPurchase(player, product.id)
	end
end)

---------------------------------------------------------------------
-- Developer products
---------------------------------------------------------------------

local function findProduct(productId: number)
	for _, product in pairs(PRODUCTS) do
		if product.id == productId then
			return product
		end
	end
	return nil
end

local function grantReward(profile: PlayerData.Profile, product)
	if product.cash then
		profile.cash += math.max(product.cash, math.floor(profile.cash * product.percent))
	elseif product.multiplier then
		local now = os.clock()
		if profile.boostEndsAt > now and profile.boostMultiplier >= product.multiplier then
			profile.boostEndsAt += product.duration -- same or stronger boost active: extend it
		else
			profile.boostMultiplier = product.multiplier
			profile.boostEndsAt = now + product.duration
		end
	end
end

-- Roblox calls this for every product purchase and keeps retrying
-- (also on other servers) until it gets PurchaseGranted.
MarketplaceService.ProcessReceipt = function(receipt)
	local purchaseId = receipt.PurchaseId
	if grantedThisServer[purchaseId] then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	if not player or not PlayerData.isLoaded(player) then
		return Enum.ProductPurchaseDecision.NotProcessedYet -- try again later
	end

	-- Already in the player's save (e.g. granted by a server that crashed before confirming).
	if PlayerData.hasPurchase(player, purchaseId) then
		grantedThisServer[purchaseId] = true
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	local product = findProduct(receipt.ProductId)
	local profile = PlayerData.get(player)
	if not product or not profile then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	grantReward(profile, product)
	grantedThisServer[purchaseId] = true
	-- The PurchaseId is stored in the SAME save as the reward, so they can never get out of sync.
	PlayerData.recordPurchase(player, purchaseId)

	if not PlayerData.save(player) then
		-- Not confirmed: Roblox will retry. The reward is already in memory,
		-- and grantedThisServer stops it from being given twice.
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

---------------------------------------------------------------------
-- Player lifecycle
---------------------------------------------------------------------

PlayerData.ProfileReady:Connect(refreshGamePasses)

Players.PlayerRemoving:Connect(function(player)
	ownedPasses[player.UserId] = nil
	lastShopClick[player.UserId] = nil
end)
