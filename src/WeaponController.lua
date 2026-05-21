-- Connected Discord-GitHub | Discord: batuhansrl | Roblox: fryhfyhfh

--[[
	WeaponController.lua – LocalScript, goes inside the Gun Tool in StarterPack

	Hitscan weapon system built around a simple OOP class (metatables).
	Handles spread, recoil, damage falloff, bullet trails, hit effects,
	ammo/reload state, and a runtime-created HUD + crosshair.
	Damage is always applied server-side via RemoteEvent.
--]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

-- tweak these to change how the gun feels
local CONFIG = {
	Damage = 25,
	HeadshotMultiplier = 2.0,
	MaxAmmo = 30,
	ReserveAmmo = 90,
	ReloadTime = 2.0,
	FireRate = 0.1,
	BulletRange = 500,
	FalloffStart = 100,
	FalloffEnd = 300,
	MinDamageMul = 0.4,
	RecoilUp = 0.025,
	RecoilSide = 0.008,
	RecoilRecovery = 10,
	SpreadBase = 0.02,
	SpreadPerShot = 0.012,
	SpreadMax = 0.09,
	SpreadRecovery = 4,
	TrailLifetime = 0.07,
	CrosshairBase = 36,
	CrosshairExpanded = 72,
	FireSoundId = "rbxassetid://9125402735",
}

local Weapon = {}
Weapon.__index = Weapon

function Weapon.new(tool)
	local self = setmetatable({}, Weapon)

	self.Tool = tool
	self.Handle = tool:WaitForChild("Handle")

	self.Ammo = CONFIG.MaxAmmo
	self.ReserveAmmo = CONFIG.ReserveAmmo
	self.IsReloading = false
	self.CanFire = true
	self.IsEquipped = false
	self.IsFiring = false
	self.Spread = CONFIG.SpreadBase
	self.RecoilX = 0
	self.RecoilY = 0
	self.Connections = {}

	return self
end

-- builds the whole HUD at runtime so no manual Studio setup is needed.
-- crosshair arms use scale-based sizing so they space out when the frame grows.
function Weapon:CreateHUD()
	local existing = LocalPlayer.PlayerGui:FindFirstChild("WeaponHUD")
	if existing then
		existing:Destroy()
	end

	local hud = Instance.new("ScreenGui")
	hud.Name = "WeaponHUD"
	hud.ResetOnSpawn = false
	hud.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	hud.Parent = LocalPlayer.PlayerGui

	local b = CONFIG.CrosshairBase
	local crosshair = Instance.new("Frame")
	crosshair.Name = "Crosshair"
	crosshair.Size = UDim2.fromOffset(b, b)
	crosshair.AnchorPoint = Vector2.new(0.5, 0.5)
	crosshair.Position = UDim2.fromScale(0.5, 0.5)
	crosshair.BackgroundTransparency = 1
	crosshair.Parent = hud

	local function arm(name, size, pos)
		local f = Instance.new("Frame")
		f.Name = name
		f.Size = size
		f.Position = pos
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.BackgroundColor3 = Color3.fromRGB(240, 240, 240)
		f.BackgroundTransparency = 0.1
		f.BorderSizePixel = 0
		f.Parent = crosshair
	end

	arm("Top", UDim2.new(0, 2, 0.38, 0), UDim2.fromScale(0.5, 0.19))
	arm("Bottom", UDim2.new(0, 2, 0.38, 0), UDim2.fromScale(0.5, 0.81))
	arm("Left", UDim2.new(0.38, 0, 0, 2), UDim2.fromScale(0.19, 0.5))
	arm("Right", UDim2.new(0.38, 0, 0, 2), UDim2.fromScale(0.81, 0.5))

	local frame = Instance.new("Frame")
	frame.Name = "Frame"
	frame.Size = UDim2.fromOffset(180, 52)
	frame.Position = UDim2.new(1, -196, 1, -70)
	frame.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Parent = hud

	local function label(name, text, color, size, pos)
		local l = Instance.new("TextLabel")
		l.Name = name
		l.Text = text
		l.TextColor3 = color
		l.Font = Enum.Font.GothamBold
		l.TextScaled = true
		l.BackgroundTransparency = 1
		l.Size = size
		l.Position = pos
		l.Parent = frame
		return l
	end

	label(
		"AmmoLabel",
		tostring(self.Ammo),
		Color3.fromRGB(255, 255, 255),
		UDim2.fromScale(0.5, 1),
		UDim2.fromOffset(8, 0)
	)
	label(
		"ReserveLabel",
		"/ " .. tostring(self.ReserveAmmo),
		Color3.fromRGB(160, 160, 160),
		UDim2.fromScale(0.45, 0.7),
		UDim2.new(0.5, 4, 0.15, 0)
	)
	local rl = label(
		"ReloadLabel",
		"RELOADING...",
		Color3.fromRGB(255, 200, 50),
		UDim2.new(1, -8, 0, 18),
		UDim2.new(0, 4, 1, 4)
	)
	rl.Visible = false
end

-- reuses any Sound already dropped in the tool; creates one from CONFIG otherwise
function Weapon:CreateSound()
	local found = self.Tool:FindFirstChildOfClass("Sound", true)
	if found then
		self.FireSound = found
		return
	end

	local snd = Instance.new("Sound")
	snd.Name = "FireSound"
	snd.SoundId = CONFIG.FireSoundId
	snd.Volume = 0.75
	snd.RollOffMaxDistance = 120
	snd.Parent = self.Handle
	self.FireSound = snd
end

function Weapon:Equip()
	self.IsEquipped = true
	self:CreateHUD()
	self:CreateSound()
	UserInputService.MouseIconEnabled = false

	-- recoil runs after Roblox's own camera step so the engine doesn't overwrite it
	RunService:BindToRenderStep("WeaponRecoil", Enum.RenderPriority.Camera.Value + 1, function(dt)
		self:UpdateRecoil(dt)
	end)

	-- keep crosshair on top of the mouse cursor every frame
	local crosshairConn = RunService.RenderStepped:Connect(function()
		local hud = LocalPlayer.PlayerGui:FindFirstChild("WeaponHUD")
		if not hud then
			return
		end
		local crosshair = hud:FindFirstChild("Crosshair")
		if not crosshair then
			return
		end
		local pos = UserInputService:GetMouseLocation()
		crosshair.Position = UDim2.fromOffset(pos.X, pos.Y)
	end)
	table.insert(self.Connections, crosshairConn)

	local spreadConn = RunService.Heartbeat:Connect(function(dt)
		self.Spread = math.max(CONFIG.SpreadBase, self.Spread - CONFIG.SpreadRecovery * dt * 0.01)
	end)
	table.insert(self.Connections, spreadConn)

	self:UpdateHUD(true)
end

-- cleans up every active connection and the named render step so nothing leaks
-- when the player drops the weapon or switches to a different tool.
function Weapon:Unequip()
	self.IsEquipped = false
	self.IsReloading = false
	self.IsFiring = false
	self.RecoilX = 0
	self.RecoilY = 0
	self.Spread = CONFIG.SpreadBase

	UserInputService.MouseIconEnabled = true
	RunService:UnbindFromRenderStep("WeaponRecoil")

	for _, conn in ipairs(self.Connections) do
		conn:Disconnect()
	end
	self.Connections = {}

	local hud = LocalPlayer.PlayerGui:FindFirstChild("WeaponHUD")
	if hud then
		hud:Destroy()
	end
end

-- applies the stored recoil offset to the camera each frame then decays it back to zero.
-- multiplying the CFrame by CFrame.Angles adds a local-space rotation, so the kick always
-- goes "up" relative to wherever the player is looking rather than a fixed world direction.
-- the exponential decay (value * (1 - factor)) gives a smooth recovery curve instead of
-- a sudden snap back.
function Weapon:UpdateRecoil(dt)
	if self.RecoilX == 0 and self.RecoilY == 0 then
		return
	end

	Camera.CFrame = Camera.CFrame * CFrame.Angles(self.RecoilY, self.RecoilX, 0)

	local decay = math.min(1, CONFIG.RecoilRecovery * dt)
	self.RecoilX = self.RecoilX * (1 - decay)
	self.RecoilY = self.RecoilY * (1 - decay)

	if math.abs(self.RecoilX) < 0.0001 then
		self.RecoilX = 0
	end
	if math.abs(self.RecoilY) < 0.0001 then
		self.RecoilY = 0
	end
end

function Weapon:Fire()
	if not self.CanFire or self.IsReloading then
		return
	end
	if self.Ammo <= 0 then
		self:Reload()
		return
	end

	self.CanFire = false
	self.Ammo = self.Ammo - 1

	-- ScreenPointToRay gives us a ray through the exact screen pixel the cursor is on,
	-- so bullets always go where the crosshair is pointing, not where the camera faces.
	local mousePos = UserInputService:GetMouseLocation()
	local screenRay = Camera:ScreenPointToRay(mousePos.X, mousePos.Y)
	local baseDir = screenRay.Direction

	local angle = math.random() * math.pi * 2
	local radius = math.sqrt(math.random()) * self.Spread
	local rayDir = (baseDir + Camera.CFrame.RightVector * math.cos(angle) * radius + Camera.CFrame.UpVector * math.sin(
		angle
	) * radius).Unit

	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { LocalPlayer.Character }
	params.FilterType = Enum.RaycastFilterType.Exclude

	-- two-pass: camera ray finds the aim point, muzzle ray draws the trail from the gun
	local aimResult = workspace:Raycast(screenRay.Origin, rayDir * CONFIG.BulletRange, params)
	local aimPoint = aimResult and aimResult.Position or screenRay.Origin + rayDir * CONFIG.BulletRange

	local muzzleDir = (aimPoint - self.Handle.Position).Unit
	local result = workspace:Raycast(self.Handle.Position, muzzleDir * CONFIG.BulletRange, params)
	local endPoint = result and result.Position or aimPoint

	if result then
		self:ProcessHit(result, self.Handle.Position)
	end

	if self.FireSound then
		self.FireSound:Play()
	end

	self:SpawnTrail(self.Handle.Position, endPoint)
	self:ApplyRecoil()

	self.Spread = math.min(CONFIG.SpreadMax, self.Spread + CONFIG.SpreadPerShot)
	self:ExpandCrosshair()
	self:UpdateHUD(true)

	task.delay(CONFIG.FireRate, function()
		self.CanFire = true
	end)
end

function Weapon:ProcessHit(result, origin)
	local hit = result.Instance
	local hitPos = result.Position
	local normal = result.Normal

	local character = hit.Parent
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local isEnemy = humanoid ~= nil and character ~= LocalPlayer.Character
	local isHeadshot = isEnemy and hit.Name == "Head"

	-- visual runs for walls too, not just players
	self:SpawnHitEffect(hitPos, isHeadshot, normal)

	if not isEnemy then
		return
	end

	local distance = (hitPos - origin).Magnitude
	local damage = self:CalculateDamage(distance, isHeadshot)

	local remote = ReplicatedStorage:FindFirstChild("DamageRemote")
	if remote then
		remote:FireServer(humanoid, damage)
	end
end

-- linearly interpolates damage between full value and MinDamageMul fraction
-- over the range [FalloffStart, FalloffEnd]. shots closer than FalloffStart
-- always deal full damage, keeping close-quarters fights decisive.
function Weapon:CalculateDamage(distance, isHeadshot)
	local damage = CONFIG.Damage

	if distance > CONFIG.FalloffStart then
		local range = CONFIG.FalloffEnd - CONFIG.FalloffStart
		local t = math.min(1, (distance - CONFIG.FalloffStart) / range)
		damage = damage * (1 - t * (1 - CONFIG.MinDamageMul))
	end

	if isHeadshot then
		damage = damage * CONFIG.HeadshotMultiplier
	end

	return math.floor(damage)
end

-- accumulates recoil into RecoilX/Y; UpdateRecoil will consume it next frame.
-- vertical kick is always upward (negative Y angle = camera tilts up),
-- horizontal is randomised left/right to simulate real weapon instability.
function Weapon:ApplyRecoil()
	self.RecoilY = self.RecoilY - math.rad(CONFIG.RecoilUp)
	self.RecoilX = self.RecoilX + math.rad((math.random() - 0.5) * CONFIG.RecoilSide * 2)
end

-- creates a Beam between two temporary Attachments parented to Terrain.
-- Terrain is used as a neutral parent so the trail isn't affected by any
-- part being destroyed mid-flight. FaceCamera keeps the thin beam visible
-- from any angle instead of disappearing edge-on.
function Weapon:SpawnTrail(from, to)
	local a0 = Instance.new("Attachment")
	a0.WorldPosition = from
	a0.Parent = workspace.Terrain

	local a1 = Instance.new("Attachment")
	a1.WorldPosition = to
	a1.Parent = workspace.Terrain

	local beam = Instance.new("Beam")
	beam.Attachment0 = a0
	beam.Attachment1 = a1
	beam.Width0 = 0.06
	beam.Width1 = 0.02
	beam.LightEmission = 1
	beam.FaceCamera = true
	beam.Color = ColorSequence.new(Color3.fromRGB(255, 215, 90))
	beam.Parent = workspace.Terrain

	task.delay(CONFIG.TrailLifetime, function()
		beam:Destroy()
		a0:Destroy()
		a1:Destroy()
	end)
end

function Weapon:SpawnHitEffect(position, isHeadshot, normal)
	-- quick flash at impact point
	local flash = Instance.new("Part")
	flash.Size = Vector3.new(0.35, 0.35, 0.35)
	flash.Anchored = true
	flash.CanCollide = false
	flash.CastShadow = false
	flash.Material = Enum.Material.Neon
	flash.Color = isHeadshot and Color3.fromRGB(255, 50, 50) or Color3.fromRGB(255, 200, 80)
	flash.CFrame = CFrame.new(position)
	flash.Parent = workspace

	TweenService:Create(flash, TweenInfo.new(0.18), {
		Size = Vector3.new(0, 0, 0),
		Transparency = 1,
	}):Play()
	task.delay(0.2, function()
		flash:Destroy()
	end)

	if not normal then
		return
	end

	-- sphere mesh so it looks like a round dot regardless of viewing angle;
	-- offset along normal prevents z-fighting with the wall surface
	local hole = Instance.new("Part")
	hole.Size = Vector3.new(0.22, 0.22, 0.22)
	hole.Anchored = true
	hole.CanCollide = false
	hole.CastShadow = false
	hole.Material = Enum.Material.SmoothPlastic
	hole.Color = Color3.fromRGB(8, 6, 4)
	hole.CFrame = CFrame.new(position + normal * 0.06)
	hole.Parent = workspace

	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = hole

	task.delay(15, function()
		TweenService:Create(hole, TweenInfo.new(2), { Transparency = 1 }):Play()
		task.delay(2.1, function()
			hole:Destroy()
		end)
	end)
end

-- transfers rounds from reserve into the magazine after ReloadTime seconds.
-- checking IsEquipped inside the delay handles the edge case where the player
-- drops the weapon mid-reload; we skip the transfer so state stays consistent.
function Weapon:Reload()
	if self.IsReloading or self.Ammo == CONFIG.MaxAmmo or self.ReserveAmmo <= 0 then
		return
	end

	self.IsReloading = true
	self.CanFire = false
	self:UpdateHUD(true)

	task.delay(CONFIG.ReloadTime, function()
		if not self.IsEquipped then
			return
		end
		local needed = CONFIG.MaxAmmo - self.Ammo
		local transfer = math.min(needed, self.ReserveAmmo)
		self.Ammo = self.Ammo + transfer
		self.ReserveAmmo = self.ReserveAmmo - transfer
		self.IsReloading = false
		self.CanFire = true
		self:UpdateHUD(true)
	end)
end

-- snaps the crosshair frame to its expanded size on fire then tweens it back,
-- giving visual feedback that spread has increased. the inner arms scale with
-- the parent frame automatically so no per-arm tweening is needed.
function Weapon:ExpandCrosshair()
	local hud = LocalPlayer.PlayerGui:FindFirstChild("WeaponHUD")
	if not hud then
		return
	end
	local crosshair = hud:FindFirstChild("Crosshair")
	if not crosshair then
		return
	end

	local e = CONFIG.CrosshairExpanded
	local b = CONFIG.CrosshairBase
	TweenService:Create(crosshair, TweenInfo.new(0.04), { Size = UDim2.fromOffset(e, e) }):Play()
	TweenService:Create(crosshair, TweenInfo.new(0.22, Enum.EasingStyle.Quad), { Size = UDim2.fromOffset(b, b) }):Play()
end

-- pushes current ammo and reload state to the HUD labels.
-- FindFirstChild guards against the GUI not yet existing or being destroyed,
-- so this can safely be called at any point without erroring.
function Weapon:UpdateHUD(visible)
	local hud = LocalPlayer.PlayerGui:FindFirstChild("WeaponHUD")
	if not hud then
		return
	end

	hud.Enabled = visible
	if not visible then
		return
	end

	local frame = hud:FindFirstChild("Frame")
	if not frame then
		return
	end

	local ammoLabel = frame:FindFirstChild("AmmoLabel")
	local reserveLabel = frame:FindFirstChild("ReserveLabel")
	local reloadLabel = frame:FindFirstChild("ReloadLabel")

	if ammoLabel then
		ammoLabel.Text = tostring(self.Ammo)
	end
	if reserveLabel then
		reserveLabel.Text = "/ " .. tostring(self.ReserveAmmo)
	end
	if reloadLabel then
		reloadLabel.Visible = self.IsReloading
		reloadLabel.Text = "RELOADING..."
	end
end

-- input is kept outside the class since it's a controller concern, not weapon state
local function SetupInput(weapon)
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			weapon.IsFiring = true
			while weapon.IsFiring and weapon.IsEquipped do
				weapon:Fire()
				task.wait(CONFIG.FireRate)
			end
		end

		if input.KeyCode == Enum.KeyCode.R then
			weapon:Reload()
		end
	end)

	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			weapon.IsFiring = false
		end
	end)
end

local function Init()
	local tool = script.Parent
	local weapon = Weapon.new(tool)

	tool.Equipped:Connect(function()
		weapon:Equip()
		SetupInput(weapon)
	end)

	tool.Unequipped:Connect(function()
		weapon:Unequip()
	end)
end

Init()
