-- Services.
local playersService = game:GetService("Players")
local runService = game:GetService("RunService")
local userInputService = game:GetService("UserInputService")

-- State.
local localPlayer = playersService.LocalPlayer
local currentCamera = workspace.CurrentCamera
local target = nil
local locked = false
local activeTouches = {}
local touchCount = 0
local dragInput = nil
local dragStart = nil
local buttonStart = nil
local dragged = false

local DRAG_THRESHOLD = 8

---Return the closest living player to the local character.
local function getNearestPlayer()
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then return nil end

	local nearest, nearestDist = nil, math.huge

	for _, player in ipairs(playersService:GetPlayers()) do
		if player == localPlayer then continue end

		local otherCharacter = player.Character
		local otherRoot = otherCharacter and otherCharacter:FindFirstChild("HumanoidRootPart")
		local otherHumanoid = otherCharacter and otherCharacter:FindFirstChildOfClass("Humanoid")
		if not (otherRoot and otherHumanoid and otherHumanoid.Health > 0) then continue end

		local dist = (otherRoot.Position - root.Position).Magnitude
		if dist < nearestDist then
			nearest, nearestDist = player, dist
		end
	end

	return nearest
end

-- GUI.
local gui = Instance.new("ScreenGui")
gui.Name = "LockOnGui"
gui.ResetOnSpawn = false
gui.Parent = (gethui and gethui()) or localPlayer:WaitForChild("PlayerGui")

local button = Instance.new("TextButton")
button.Size = UDim2.fromOffset(90, 90)
button.Position = UDim2.new(1, -120, 0.5, 0)
button.BackgroundColor3 = Color3.fromRGB(180, 40, 40)
button.TextColor3 = Color3.new(1, 1, 1)
button.TextScaled = true
button.Font = Enum.Font.GothamBold
button.Text = "LOCK\nOFF"
button.AutoButtonColor = false
button.Parent = gui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(1, 0)
corner.Parent = button

---Stop locking and reset the button.
local function disableLock()
	runService:UnbindFromRenderStep("LockOn")
	locked = false
	target = nil

	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then humanoid.AutoRotate = true end

	button.Text = "LOCK\nOFF"
	button.BackgroundColor3 = Color3.fromRGB(180, 40, 40)
end

---Lock onto the nearest player and follow them every frame.
local function enableLock()
	target = getNearestPlayer()
	if not target then
		button.Text = "NO\nTARGET"
		task.delay(1, function()
			if not locked then button.Text = "LOCK\nOFF" end
		end)
		return
	end

	locked = true
	button.Text = "LOCK\nON"
	button.BackgroundColor3 = Color3.fromRGB(40, 180, 70)

	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then humanoid.AutoRotate = false end

	-- Bind after the default camera so it can't overwrite our CFrame.
	runService:BindToRenderStep("LockOn", Enum.RenderPriority.Camera.Value + 1, function()
		currentCamera = workspace.CurrentCamera

		local character = localPlayer.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local targetCharacter = target and target.Character
		local targetRoot = targetCharacter and targetCharacter:FindFirstChild("HumanoidRootPart")
		local targetHumanoid = targetCharacter and targetCharacter:FindFirstChildOfClass("Humanoid")

		-- Target left or died, release the lock.
		if not (root and targetRoot and targetHumanoid and targetHumanoid.Health > 0) then
			return disableLock()
		end

		-- Orbit behind the character on the line to the target so the default camera can't drift us.
		local focus = root.Position + Vector3.new(0, 2, 0)
		local zoom = math.clamp((currentCamera.CFrame.Position - focus).Magnitude, 0.5, 40)
		local direction = (targetRoot.Position - focus).Unit
		currentCamera.CFrame = CFrame.lookAt(focus - direction * zoom, targetRoot.Position)

		-- Turn the character toward the target on the horizontal plane only.
		local flat = Vector3.new(targetRoot.Position.X, root.Position.Y, targetRoot.Position.Z)
		root.CFrame = CFrame.lookAt(root.Position, flat)
	end)
end

---Flip lock state.
local function toggleLock()
	if locked then
		disableLock()
	else
		enableLock()
	end
end

---Drop finger entries that already ended and recount.
local function refreshTouches()
	local count = 0
	for touch in pairs(activeTouches) do
		if touch.UserInputState == Enum.UserInputState.End or touch.UserInputState == Enum.UserInputState.Cancel then
			activeTouches[touch] = nil
		else
			count += 1
		end
	end

	touchCount = count
end

-- Track every finger on the screen, even ones the game already consumed.
userInputService.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.Touch then
		activeTouches[input] = true
		refreshTouches()
	end
end)

userInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.Touch then
		activeTouches[input] = nil
		refreshTouches()
	end
end)

userInputService.TouchEnded:Connect(function(input)
	activeTouches[input] = nil
	refreshTouches()
end)

-- Taps always toggle the lock-on, two fingers only stop the button from moving.
button.InputBegan:Connect(function(input)
	if input.UserInputType ~= Enum.UserInputType.Touch and input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end

	dragInput = input
	dragStart = input.Position
	buttonStart = button.Position
	dragged = false
end)

userInputService.InputChanged:Connect(function(input)
	if not dragInput or not dragStart then return end

	-- Mouse drags report through MouseMovement, touches report through the touch input itself.
	local isMouseDrag = dragInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement
	if input ~= dragInput and not isMouseDrag then return end

	refreshTouches()
	if touchCount >= 2 then return end

	local delta = input.Position - dragStart
	if delta.Magnitude < DRAG_THRESHOLD and not dragged then return end

	dragged = true
	button.Position = UDim2.new(
		buttonStart.X.Scale, buttonStart.X.Offset + delta.X,
		buttonStart.Y.Scale, buttonStart.Y.Offset + delta.Y
	)
end)

userInputService.InputEnded:Connect(function(input)
	if input ~= dragInput then return end

	if not dragged then
		toggleLock()
	end

	dragInput = nil
	dragStart = nil
	buttonStart = nil
end)
