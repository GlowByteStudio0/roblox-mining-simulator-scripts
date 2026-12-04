-- ZonesClient (LocalScript, StarterPlayerScripts)
-- Opens bought gates ONLY on this client. Other players still see (and collide with)
-- the gate until they buy it themselves. The server never opens a gate.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local zonesSync = ReplicatedStorage:WaitForChild("ZonesSync")
local buyGateEvent = ReplicatedStorage:WaitForChild("BuyZoneGate")
local gatesFolder = workspace:WaitForChild("ZoneGates")

local unlocked: { [number]: boolean } = {}

local function applyGate(gate: Instance)
	if not gate:IsA("BasePart") then
		return
	end
	local zone = gate:GetAttribute("ZoneNumber")
	if zone and unlocked[zone] then
		gate.CanCollide = false
		gate.Transparency = 1
		local label = gate:FindFirstChildOfClass("BillboardGui")
		if label then
			label.Enabled = false
		end
	end
end

local function applyAllGates()
	for _, gate in ipairs(gatesFolder:GetChildren()) do
		applyGate(gate)
	end
end

-- With StreamingEnabled, far gates load in later, so open them as they appear.
gatesFolder.ChildAdded:Connect(function(gate)
	task.defer(applyGate, gate) -- wait one frame for attributes and children to replicate
end)

zonesSync.OnClientEvent:Connect(function(zones)
	if type(zones) ~= "table" then
		return
	end
	for zone, isOpen in ipairs(zones) do
		unlocked[zone] = isOpen == true
	end
	applyAllGates()
end)

-- Click a closed gate to ask the server to buy it.
UserInputService.InputBegan:Connect(function(input, processed)
	if processed or input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end
	local camera = workspace.CurrentCamera
	local ray = camera:ViewportPointToRay(input.Position.X, input.Position.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { gatesFolder }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 200, params)
	if hit then
		buyGateEvent:FireServer(hit.Instance)
	end
end)
