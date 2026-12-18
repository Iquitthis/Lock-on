-- LockOn: turns your character toward the nearest player. A glowing button toggles it; a small panel sets the
-- button's size and locks it in place. Only the character's facing changes, so nothing ever teleports.

-- Check for table that is shared between executions.
if not shared then
	return warn("No shared, no script.")
end

-- Put a previous run away before anything else.
if shared.LockOn then
	pcall(shared.LockOn.detach)
end

-- Services.
local playersService = game:GetService("Players")
local runService = game:GetService("RunService")
local userInputService = game:GetService("UserInputService")
local tweenService = game:GetService("TweenService")
local httpService = game:GetService("HttpService")
local coreGui = game:GetService("CoreGui")

-- Constants.
local CONFIG_FILE = "lockon.json"
local ACCENT_A = Color3.fromRGB(0, 229, 255)
local ACCENT_B = Color3.fromRGB(255, 61, 172)
local BODY = Color3.fromRGB(14, 14, 22)
local TEXT = Color3.fromRGB(240, 240, 248)
local DIM = Color3.fromRGB(140, 140, 160)
local OFF = Color3.fromRGB(52, 52, 68)

local DEFAULTS = {
	size = 72,
	positionLocked = false,
	turnSpeed = 720,
	x = 0.86,
	y = 0.55,
}

-- State.
local localPlayer = playersService.LocalPlayer
local LockOn = {}
local Settings = {}
local connections = {}
local touches = {}
local gui = nil
local ui = {}
local state = {
	enabled = false,
	target = nil,
	humanoid = nil,
	autoRotate = true,
	drag = nil,
	pressing = nil,
	dirty = false,
	changedAt = 0,
	spin = 0,
}

for key, value in pairs(DEFAULTS) do
	Settings[key] = value
end

---Connect a signal and remember it so detach can drop it.
---@param signal RBXScriptSignal
---@param callback function
---@return RBXScriptConnection
local function connect(signal, callback)
	local connection = signal:Connect(callback)
	table.insert(connections, connection)
	return connection
end

-- Config.

---Read the saved settings; only keys of the same type are taken.
local function loadConfig()
	if not (isfile and readfile and isfile(CONFIG_FILE)) then
		return
	end

	local ok, data = pcall(function()
		return httpService:JSONDecode(readfile(CONFIG_FILE))
	end)
	if not ok or type(data) ~= "table" then
		return
	end

	for key, default in pairs(DEFAULTS) do
		if type(data[key]) == type(default) then
			Settings[key] = data[key]
		end
	end
end

---Write the settings to disk.
local function saveConfig()
	if writefile then
		pcall(writefile, CONFIG_FILE, httpService:JSONEncode(Settings))
	end
end

---Save soon; changes made in a burst are written once.
local function queueSave()
	state.dirty = true
	state.changedAt = os.clock()
end

-- Character and target.

---Character parts of a player while they are alive.
---@param player Player
---@return Humanoid?, BasePart?
local function getParts(player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if humanoid and root and humanoid.Health > 0 then
		return humanoid, root
	end

	return nil, nil
end

---Whether the humanoid is knocked down or ragdolled; it is left alone then.
---@param humanoid Humanoid
---@return boolean
local function isDown(humanoid)
	local current = humanoid:GetState()
	return humanoid.PlatformStand
		or current == Enum.HumanoidStateType.Ragdoll
		or current == Enum.HumanoidStateType.FallingDown
		or current == Enum.HumanoidStateType.GettingUp
		or current == Enum.HumanoidStateType.Physics
end

---The nearest other player that is alive.
---@param root BasePart
---@return Player?
local function findNearest(root)
	local best, bestDistance = nil, math.huge
	for _, player in ipairs(playersService:GetPlayers()) do
		if player ~= localPlayer then
			local _, theirRoot = getParts(player)
			if theirRoot then
				local distance = (theirRoot.Position - root.Position).Magnitude
				if distance < bestDistance then
					best, bestDistance = player, distance
				end
			end
		end
	end

	return best
end

---How many fingers are on the screen right now.
---@return number
local function touchCount()
	local count = 0
	for input in pairs(touches) do
		if input.UserInputState == Enum.UserInputState.End or input.UserInputState == Enum.UserInputState.Cancel then
			touches[input] = nil
		else
			count = count + 1
		end
	end

	return count
end

---Let the humanoid turn by itself again.
local function releaseRotation()
	local humanoid = state.humanoid
	if humanoid and humanoid.Parent then
		humanoid.AutoRotate = state.autoRotate
	end

	state.humanoid = nil
end

---Stop the humanoid from turning by itself, remembering what it was.
---@param humanoid Humanoid
local function holdRotation(humanoid)
	if state.humanoid ~= humanoid then
		releaseRotation()
		state.humanoid = humanoid
		state.autoRotate = humanoid.AutoRotate
	end

	humanoid.AutoRotate = false
end

---Turn the character toward the target a little each frame. Position is never written, only the facing, and
---the turn per frame is capped so it can never snap. With two fingers on the screen it leaves the character alone.
---@param dt number
local function lockStep(dt)
	if not state.enabled then
		return
	end

	local humanoid, root = getParts(localPlayer)
	if not humanoid or not root then
		state.target = nil
		releaseRotation()
		return
	end

	local target = state.target
	local targetRoot = nil
	if target then
		local _, theirRoot = getParts(target)
		targetRoot = theirRoot
	end

	if not targetRoot then
		target = findNearest(root)
		state.target = target
		if target then
			local _, theirRoot = getParts(target)
			targetRoot = theirRoot
		end
	end

	if not targetRoot or touchCount() >= 2 or isDown(humanoid) then
		releaseRotation()
		return
	end

	holdRotation(humanoid)

	local offset = (targetRoot.Position - root.Position) * Vector3.new(1, 0, 1)
	if offset.Magnitude < 0.5 then
		return
	end

	local look = root.CFrame.LookVector * Vector3.new(1, 0, 1)
	if look.Magnitude < 0.01 then
		return
	end

	look = look.Unit
	local goal = offset.Unit
	local angle = math.atan2(look:Cross(goal).Y, look:Dot(goal))
	if math.abs(angle) < 0.002 then
		return
	end

	local limit = math.rad(Settings.turnSpeed) * dt
	root.CFrame = root.CFrame * CFrame.Angles(0, math.clamp(angle, -limit, limit), 0)
end

-- Gui.

---Create an instance, set its properties and parent it.
---@param class string
---@param properties table
---@param parent Instance?
---@return Instance
local function create(class, properties, parent)
	local instance = Instance.new(class)
	for key, value in pairs(properties) do
		instance[key] = value
	end

	instance.Parent = parent
	return instance
end

---Round the corners of a gui object.
---@param parent GuiObject
---@param radius UDim
local function corner(parent, radius)
	return create("UICorner", { CornerRadius = radius }, parent)
end

---Whether an input is a click or a tap.
---@param input InputObject
---@return boolean
local function isPointer(input)
	return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end

---Whether an input is the one that was pressed: a touch must be the same finger, a click any mouse release.
---@param input InputObject
---@param pressed InputObject
---@return boolean
local function isSame(input, pressed)
	return input == pressed or (pressed.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseButton1)
end

---Whether an input is the pointer moving.
---@param input InputObject
---@return boolean
local function isPointerMove(input)
	return input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch
end

---Turn lock on on or off, and show it.
---@param enabled boolean
local function setEnabled(enabled)
	state.enabled = enabled
	if not enabled then
		state.target = nil
		releaseRotation()
	end

	local info = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	tweenService:Create(ui.body, info, { BackgroundColor3 = enabled and Color3.fromRGB(30, 14, 34) or BODY }):Play()
	tweenService:Create(ui.stroke, info, { Transparency = enabled and 0 or 0.5 }):Play()
	tweenService:Create(ui.ring, info, { Color = enabled and ACCENT_A or OFF }):Play()
	tweenService:Create(ui.glow, info, { BackgroundTransparency = enabled and 0.82 or 1 }):Play()
	ui.status.Text = enabled and "LOCKED" or "OFF"
	ui.status.TextColor3 = enabled and ACCENT_A or DIM
	for _, mark in ipairs(ui.marks) do
		tweenService:Create(mark, info, { BackgroundColor3 = enabled and ACCENT_B or OFF }):Play()
	end
end

---Put the settings panel beside the button, inside the screen.
local function placePanel()
	if not ui.panel.Visible then
		return
	end

	local area = gui.AbsoluteSize
	local button = ui.root.AbsolutePosition
	local size = ui.root.AbsoluteSize
	local panel = ui.panel.AbsoluteSize

	local x = button.X - panel.X - 10
	if x < 8 then
		x = button.X + size.X + 10
	end

	local y = math.clamp(button.Y + size.Y / 2 - panel.Y / 2, 8, math.max(area.Y - panel.Y - 8, 8))
	ui.panel.Position = UDim2.fromOffset(math.clamp(x, 8, math.max(area.X - panel.X - 8, 8)), y)
end

---Apply the button size to every part that depends on it.
local function applySize()
	local size = Settings.size
	ui.root.Size = UDim2.fromOffset(size, size)
	ui.status.TextSize = math.clamp(math.floor(size * 0.15), 9, 16)
	placePanel()
end

---Place the button from the saved position.
local function applyPosition()
	ui.root.Position = UDim2.fromScale(Settings.x, Settings.y)
	placePanel()
end

---A slider in the panel; the value beside it follows the drag at once.
---@param y number
---@param title string
---@param key string
---@param minimum number
---@param maximum number
---@param step number
---@param format function
---@param onChange function?
local function addSlider(y, title, key, minimum, maximum, step, format, onChange)
	create("TextLabel", {
		Position = UDim2.fromOffset(14, y),
		Size = UDim2.fromOffset(110, 16),
		BackgroundTransparency = 1,
		Text = title,
		TextColor3 = TEXT,
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
	}, ui.panel)
	local valueLabel = create("TextLabel", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, y),
		Size = UDim2.fromOffset(70, 16),
		BackgroundTransparency = 1,
		TextColor3 = ACCENT_A,
		TextXAlignment = Enum.TextXAlignment.Right,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
	}, ui.panel)
	local hit = create("TextButton", {
		Position = UDim2.fromOffset(10, y + 18),
		Size = UDim2.new(1, -20, 0, 22),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
	}, ui.panel)
	local track = create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.new(1, 0, 0, 4),
		BackgroundColor3 = OFF,
		BorderSizePixel = 0,
	}, hit)
	corner(track, UDim.new(0, 2))
	local fill = create("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = ACCENT_A, BorderSizePixel = 0 }, track)
	corner(fill, UDim.new(0, 2))
	create("UIGradient", { Color = ColorSequence.new(ACCENT_A, ACCENT_B) }, fill)
	local knob = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(14, 14),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		ZIndex = 2,
	}, track)
	corner(knob, UDim.new(0.5, 0))

	local function render()
		local alpha = math.clamp((Settings[key] - minimum) / (maximum - minimum), 0, 1)
		fill.Size = UDim2.fromScale(alpha, 1)
		knob.Position = UDim2.fromScale(alpha, 0.5)
		valueLabel.Text = format(Settings[key])
	end

	local function setFromPosition(position)
		local alpha = math.clamp((position.X - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
		local value = minimum + math.floor((maximum - minimum) * alpha / step + 0.5) * step
		Settings[key] = math.clamp(value, minimum, maximum)
		render()
		queueSave()
		if onChange then
			onChange()
		end
	end

	render()
	connect(hit.InputBegan, function(input)
		if isPointer(input) then
			state.drag = { input = input, callback = setFromPosition }
			setFromPosition(input.Position)
		end
	end)
end

---The on and off switch for locking the button in place.
---@param y number
local function addPositionLock(y)
	create("TextLabel", {
		Position = UDim2.fromOffset(14, y),
		Size = UDim2.fromOffset(130, 24),
		BackgroundTransparency = 1,
		Text = "Lock button in place",
		TextColor3 = TEXT,
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
	}, ui.panel)
	local pill = create("TextButton", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, y + 1),
		Size = UDim2.fromOffset(42, 22),
		BackgroundColor3 = OFF,
		Text = "",
		AutoButtonColor = false,
	}, ui.panel)
	corner(pill, UDim.new(0.5, 0))
	local knob = create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 3, 0.5, 0),
		Size = UDim2.fromOffset(16, 16),
		BackgroundColor3 = DIM,
		BorderSizePixel = 0,
	}, pill)
	corner(knob, UDim.new(0.5, 0))

	local function render()
		local on = Settings.positionLocked
		local info = TweenInfo.new(0.12)
		tweenService:Create(pill, info, { BackgroundColor3 = on and ACCENT_B or OFF }):Play()
		tweenService:Create(knob, info, {
			Position = on and UDim2.new(0, 23, 0.5, 0) or UDim2.new(0, 3, 0.5, 0),
			BackgroundColor3 = on and Color3.new(1, 1, 1) or DIM,
		}):Play()
		ui.padlock.Visible = on
	end

	render()
	connect(pill.MouseButton1Click, function()
		Settings.positionLocked = not Settings.positionLocked
		render()
		queueSave()
	end)
end

---Build the button, its settings panel and the input handling.
local function buildGui()
	gui = create("ScreenGui", {
		Name = "LockOn",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 100,
	})
	gui.Parent = (gethui and gethui()) or coreGui

	-- The button: a dark glass disc with a gradient rim, a crosshair and a glow behind it.
	ui.root = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
	}, gui)
	ui.glow = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1.3, 1.3),
		BackgroundColor3 = ACCENT_B,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, ui.root)
	corner(ui.glow, UDim.new(0.5, 0))

	ui.body = create("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = BODY,
		BackgroundTransparency = 0.08,
		Text = "",
		AutoButtonColor = false,
	}, ui.root)
	corner(ui.body, UDim.new(0.5, 0))
	create("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(190, 190, 205)),
		Rotation = 90,
	}, ui.body)
	ui.stroke = create("UIStroke", {
		Thickness = 3,
		Transparency = 0.5,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, ui.body)
	ui.rim = create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, ACCENT_A),
			ColorSequenceKeypoint.new(0.5, ACCENT_B),
			ColorSequenceKeypoint.new(1, ACCENT_A),
		}),
	}, ui.stroke)

	-- Crosshair: a ring, four ticks and a dot, turning slowly while locked.
	ui.cross = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.46),
		Size = UDim2.fromScale(0.58, 0.58),
		BackgroundTransparency = 1,
	}, ui.body)
	local ring = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.66, 0.66),
		BackgroundTransparency = 1,
	}, ui.cross)
	corner(ring, UDim.new(0.5, 0))
	ui.ring = create("UIStroke", { Color = OFF, Thickness = 2 }, ring)

	ui.marks = {}
	local ticks = {
		{ Vector2.new(0.5, 0), UDim2.fromScale(0.5, 0), UDim2.new(0, 2, 0.24, 0) },
		{ Vector2.new(0.5, 1), UDim2.fromScale(0.5, 1), UDim2.new(0, 2, 0.24, 0) },
		{ Vector2.new(0, 0.5), UDim2.fromScale(0, 0.5), UDim2.new(0.24, 0, 0, 2) },
		{ Vector2.new(1, 0.5), UDim2.fromScale(1, 0.5), UDim2.new(0.24, 0, 0, 2) },
	}
	for _, tick in ipairs(ticks) do
		table.insert(ui.marks, create("Frame", {
			AnchorPoint = tick[1],
			Position = tick[2],
			Size = tick[3],
			BackgroundColor3 = OFF,
			BorderSizePixel = 0,
		}, ui.cross))
	end
	local dot = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.12, 0.12),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
	}, ui.cross)
	corner(dot, UDim.new(0.5, 0))

	ui.status = create("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 0.93),
		Size = UDim2.fromScale(0.9, 0.2),
		BackgroundTransparency = 1,
		Text = "OFF",
		TextColor3 = DIM,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
	}, ui.body)

	-- A small padlock shows when the button is locked in place.
	ui.padlock = create("TextLabel", {
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromScale(0.02, 0.02),
		Size = UDim2.fromOffset(18, 18),
		BackgroundTransparency = 1,
		Text = "🔒",
		TextSize = 12,
		Visible = false,
		ZIndex = 3,
	}, ui.root)

	local gear = create("TextButton", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1.04, -0.04),
		Size = UDim2.fromOffset(24, 24),
		BackgroundColor3 = BODY,
		Text = "⚙",
		TextColor3 = TEXT,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		AutoButtonColor = false,
		ZIndex = 3,
	}, ui.root)
	corner(gear, UDim.new(0.5, 0))
	create("UIStroke", { Color = ACCENT_A, Thickness = 1.5, Transparency = 0.3 }, gear)

	-- The settings panel.
	ui.panel = create("Frame", {
		Size = UDim2.fromOffset(230, 176),
		BackgroundColor3 = Color3.fromRGB(12, 12, 20),
		BackgroundTransparency = 0.05,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 5,
	}, gui)
	corner(ui.panel, UDim.new(0, 12))
	create("UIStroke", { Color = ACCENT_A, Thickness = 1.5, Transparency = 0.3 }, ui.panel)
	create("TextLabel", {
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.fromOffset(180, 22),
		BackgroundTransparency = 1,
		Text = "Lock-On",
		TextColor3 = TEXT,
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.GothamBold,
		TextSize = 15,
	}, ui.panel)

	addSlider(34, "Button size", "size", 40, 140, 2, function(value)
		return string.format("%d px", value)
	end, applySize)
	addSlider(84, "Turn speed", "turnSpeed", 180, 1440, 20, function(value)
		return string.format("%d°/s", value)
	end)
	addPositionLock(136)

	applySize()
	applyPosition()
	setEnabled(false)

	connect(gear.MouseButton1Click, function()
		ui.panel.Visible = not ui.panel.Visible
		placePanel()
	end)

	-- A tap toggles lock; dragging moves the button unless it is locked in place.
	connect(ui.body.InputBegan, function(input)
		if isPointer(input) then
			state.pressing = { input = input, start = input.Position, x = Settings.x, y = Settings.y, moved = false }
		end
	end)
	connect(userInputService.InputChanged, function(input)
		local press = state.pressing
		if press and isPointerMove(input) and (input == press.input or (press.input.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement)) then
			local moved = input.Position - press.start
			if not press.moved and moved.Magnitude > 10 and not Settings.positionLocked then
				press.moved = true
			end

			if press.moved then
				local area = gui.AbsoluteSize
				Settings.x = math.clamp(press.x + moved.X / math.max(area.X, 1), 0.03, 0.97)
				Settings.y = math.clamp(press.y + moved.Y / math.max(area.Y, 1), 0.05, 0.95)
				applyPosition()
			end
		end

		local drag = state.drag
		if drag then
			if drag.input.UserInputType == Enum.UserInputType.Touch then
				if input == drag.input then
					drag.callback(input.Position)
				end
			elseif input.UserInputType == Enum.UserInputType.MouseMovement then
				drag.callback(input.Position)
			end
		end
	end)
	connect(userInputService.InputEnded, function(input)
		local press = state.pressing
		if press and isSame(input, press.input) then
			state.pressing = nil
			if press.moved then
				queueSave()
			else
				setEnabled(not state.enabled)
			end
		end

		local drag = state.drag
		if drag and isSame(input, drag.input) then
			state.drag = nil
		end
	end)
end

-- Main.

---Everything that runs each frame: the lock, the button's glow and the saving.
---@param dt number
local function onFrame(dt)
	lockStep(dt)

	-- The rim turns, faster while locked; the glow breathes.
	state.spin = (state.spin + dt * (state.enabled and 140 or 30)) % 360
	ui.rim.Rotation = state.spin
	if state.enabled then
		ui.cross.Rotation = (ui.cross.Rotation + dt * 36) % 360
		ui.glow.Size = UDim2.fromScale(1.22 + math.sin(os.clock() * 3) * 0.08, 1.22 + math.sin(os.clock() * 3) * 0.08)
	end

	if state.dirty and os.clock() - state.changedAt > 0.6 then
		state.dirty = false
		saveConfig()
	end
end

---Put everything away: connections, the turning lock and the gui.
function LockOn.detach()
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	table.clear(connections)

	state.enabled = false
	releaseRotation()
	if state.dirty then
		saveConfig()
	end

	if gui then
		gui:Destroy()
	end

	if shared.LockOn == LockOn then
		shared.LockOn = nil
	end
end

---Report a failure and put everything away.
---@param err string
local function onError(err)
	warn("[lockon] failed: " .. tostring(err))
	LockOn.detach()
end

---Load the settings, build the button and start the frame loop.
local function start()
	loadConfig()
	buildGui()

	-- Fingers on the screen are counted, so two of them can pause the lock.
	connect(userInputService.TouchStarted, function(input)
		touches[input] = true
	end)
	connect(userInputService.TouchEnded, function(input)
		touches[input] = nil
	end)

	-- A new character starts fresh: the old target and the old humanoid are let go.
	connect(localPlayer.CharacterAdded, function()
		state.target = nil
		state.humanoid = nil
	end)

	connect(runService.RenderStepped, function(dt)
		local ok, err = xpcall(onFrame, debug.traceback, dt)
		if not ok then
			onError(err)
		end
	end)

	shared.LockOn = LockOn
end

xpcall(start, onError)
