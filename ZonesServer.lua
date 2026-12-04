-- ZonesServer (Script, ServerScriptService)
-- Per-player zone unlocking in a linear mine.
-- Every gate is CLOSED on the server; each client opens only the gates its player bought
-- (see ZonesClient). Because character physics run on the client, an exploiter could still
-- walk through a gate or teleport, so the server checks real positions twice a second
-- and pulls players back out of zones they don't own.
--
-- Setup: each gate is a Part in workspace.ZoneGates with attributes
--   ZoneNumber (number) and Price (number). The mine extends along -Z.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local PlayerData = require(ServerScriptService.PlayerData)

local CHECK_INTERVAL = 0.5
local GATE_MARGIN = 1.5 -- studs; don't punish someone just leaning on a gate

local buyGateEvent = Instance.new("RemoteEvent")
buyGateEvent.Name = "BuyZoneGate"
buyGateEvent.Parent = ReplicatedStorage

local zonesSync = Instance.new("RemoteEvent")
zonesSync.Name = "ZonesSync"
zonesSync.Parent = ReplicatedStorage

-- [zoneNumber] = gate Part
local gates: { [number]: BasePart } = {}
for _, gate in ipairs(workspace.ZoneGates:GetChildren()) do
	local zone = gate:GetAttribute("ZoneNumber")
	if gate:IsA("BasePart") and type(zone) == "number" then
		gate.CanCollide = true -- closed for everyone on the server
		gates[zone] = gate
	end
end

local function syncZones(player: Player)
	local profile = PlayerData.get(player)
	if profile then
		zonesSync:FireClient(player, profile.unlockedZones)
	end
end

local function tryBuyZone(player: Player, zone: number)
	local profile = PlayerData.get(player)
	local gate = gates[zone]
	if not profile or not gate then
		return
	end
	if profile.unlockedZones[zone] then
		return
	end
	-- Zones are bought in order: no skipping ahead.
	if zone > 1 and not profile.unlockedZones[zone - 1] then
		return
	end
	-- Price is read from the server-side gate, never from the client.
	local price = gate:GetAttribute("Price")
	if type(price) ~= "number" then
		return -- gate set up without a price: never sell it
	end
	if profile.cash < price then
		warn(("[ZONES] %s needs %d more cash for zone %d"):format(player.Name, price - profile.cash, zone))
		return
	end
	profile.cash -= price
	profile.unlockedZones[zone] = true
	syncZones(player)
end

-- The client sends the gate Part it clicked; we only trust its server-side attributes.
buyGateEvent.OnServerEvent:Connect(function(player, gate)
	if typeof(gate) ~= "Instance" or not gate:IsA("BasePart") or gate.Parent ~= workspace.ZoneGates then
		return
	end
	local zone = gate:GetAttribute("ZoneNumber")
	if type(zone) == "number" then
		tryBuyZone(player, zone)
	end
end)

-- The zone a Z position belongs to = the last gate the position is past.
local function zoneAt(z: number): number
	local result = 1
	for zone, gate in pairs(gates) do
		if z < gate.Position.Z - GATE_MARGIN and zone > result then
			result = zone
		end
	end
	return result
end

local function highestOwnedBelow(profile: PlayerData.Profile, zone: number): number
	for k = zone - 1, 1, -1 do
		if profile.unlockedZones[k] then
			return k
		end
	end
	return 1
end

local function teleportToZone(player: Player, zone: number)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local gate = gates[zone]
	if root and gate then
		-- just in front of that zone's entrance gate
		root.CFrame = CFrame.new(0, 4, gate.Position.Z - 6)
	elseif root then
		root.CFrame = CFrame.new(0, 4, 0) -- lobby
	end
end

task.spawn(function()
	while true do
		task.wait(CHECK_INTERVAL)
		for _, player in ipairs(Players:GetPlayers()) do
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			local profile = PlayerData.get(player)
			if root and profile then
				local zone = zoneAt(root.Position.Z)
				if not profile.unlockedZones[zone] then
					local target = highestOwnedBelow(profile, zone)
					warn(("[ZONES] %s in zone %d without access - moving to %d"):format(player.Name, zone, target))
					teleportToZone(player, target)
				end
			end
		end
	end
end)

-- Once the save is loaded, tell the client which gates to open.
PlayerData.ProfileReady:Connect(syncZones)
