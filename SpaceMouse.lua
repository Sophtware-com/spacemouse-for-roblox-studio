--!nonstrict
-- SpaceMouse for Roblox Studio.
-- Flies the editor camera from a 3Dconnexion SpaceMouse. Needs spacemouse_bridge.py
-- running on this PC, which reads the device and streams it to this plugin.

local CoreGui = game:GetService("CoreGui")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local Selection = game:GetService("Selection")

if RunService:IsRunning() then
	return -- the game itself is running; only the editor camera is ours
end

local URL = "ws://127.0.0.1:38460"
local AXIS_MAX = 350
local DEADZONE = 0.04
local CURVE = 1.7 -- above 1: gentle near the center, fast at the stops
local SMOOTHING = 0.045 -- seconds for the camera to catch up with the puck
local ORBIT_PAN = 1.3 -- pivot distances per second at full push
local FLY_SPEED = 70 -- studs per second at full push
local TURN_SPEED = math.rad(130) -- radians per second at full twist
local PITCH_LIMIT = math.rad(89)
local HOLD_TIME = 0.4
local VIEW_TIME = 0.2

-- Settings -------------------------------------------------------------------

local function load(name, default)
	local saved = plugin:GetSetting(name)
	return if type(saved) == type(default) then saved else default
end

-- Shared by both modes.
local options = {
	enabled = true,
	-- "orbit" moves the scene like Fusion, "fly" moves the camera, and "auto"
	-- orbits when something in the 3D view is selected and flies otherwise.
	mode = "auto",
	levelHorizon = true,
	lockRotation = false,
	dominantAxis = false,
}
for key, default in options do
	options[key] = load(key, default)
end
local MODE_NAMES = { orbit = "Orbit", fly = "Fly", auto = "Auto" }
local NEXT_MODE = { orbit = "fly", fly = "auto", auto = "orbit" }
if not MODE_NAMES[options.mode] then
	options.mode = "auto"
end

-- Kept separately for each mode. Unreversed, Orbit moves the scene and Fly moves
-- the camera, so the same push looks opposite. Fly starts reversed to match Orbit,
-- which keeps the puck feeling the same when Auto switches between them.
local MODE_DEFAULTS = {
	orbit = {
		speed = 1,
		turnSpeed = 1,
		invertX = false,
		invertY = false,
		invertZ = false,
		invertPitch = false,
		invertYaw = false,
		invertRoll = false,
	},
	fly = {
		speed = 1,
		turnSpeed = 1,
		invertX = true,
		invertY = true,
		invertZ = true,
		invertPitch = true,
		invertYaw = true,
		invertRoll = true,
	},
}
local modeOptions = { orbit = {}, fly = {} }
for mode, defaults in MODE_DEFAULTS do
	for key, default in defaults do
		-- Version 1 saved one value for both modes; use it if it is there.
		modeOptions[mode][key] = load(mode .. "_" .. key, load(key, default))
	end
end

local refreshPanel = function() end
local function set(key, value)
	options[key] = value
	plugin:SetSetting(key, value)
	refreshPanel()
end

local activeMode = if options.mode == "fly" then "fly" else "orbit" -- never "auto"

local function modeOption(key)
	return modeOptions[activeMode][key]
end

local function setModeOption(key, value)
	modeOptions[activeMode][key] = value
	plugin:SetSetting(activeMode .. "_" .. key, value)
	refreshPanel()
end

-- On-screen note -------------------------------------------------------------

local noteGui = Instance.new("ScreenGui")
noteGui.Name = "SpaceMouseNote"
noteGui.Archivable = false
noteGui.Enabled = false

local noteLabel = Instance.new("TextLabel")
noteLabel.AnchorPoint = Vector2.new(0.5, 0)
noteLabel.Position = UDim2.new(0.5, 0, 0, 24)
noteLabel.Size = UDim2.fromOffset(240, 36)
noteLabel.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
noteLabel.BackgroundTransparency = 0.2
noteLabel.BorderSizePixel = 0
noteLabel.TextColor3 = Color3.new(1, 1, 1)
noteLabel.Font = Enum.Font.SourceSansSemibold
noteLabel.TextSize = 20
noteLabel.Parent = noteGui
noteGui.Parent = CoreGui

local noteCount = 0
local function showNote(text)
	noteCount += 1
	local this = noteCount
	noteLabel.Text = text
	noteGui.Enabled = true
	task.delay(1.5, function()
		if noteCount == this then
			noteGui.Enabled = false
		end
	end)
end

-- Input ----------------------------------------------------------------------

local target = { 0, 0, 0, 0, 0, 0 } -- where the puck is, shaped to -1..1
local current = { 0, 0, 0, 0, 0, 0 } -- smoothed
local pressedAt = {} -- buttons waiting to become a tap or a hold

local function shape(raw)
	local amount = math.clamp(raw / AXIS_MAX, -1, 1)
	local size = math.abs(amount)
	if size <= DEADZONE then
		return 0
	end
	return math.sign(amount) * ((size - DEADZONE) / (1 - DEADZONE)) ^ CURVE
end

-- The device reports x right, y toward you, z down, and turns about those axes.
-- Studio's camera uses x right, y up, z toward you.
local function setPuck(x, y, z, rx, ry, rz)
	local s = modeOptions[activeMode]
	target[1] = shape(x) * (s.invertX and -1 or 1)
	target[2] = -shape(z) * (s.invertY and -1 or 1)
	target[3] = shape(y) * (s.invertZ and -1 or 1)
	target[4] = shape(rx) * (s.invertPitch and -1 or 1)
	target[5] = -shape(rz) * (s.invertYaw and -1 or 1)
	target[6] = shape(ry) * (s.invertRoll and -1 or 1)
	if options.lockRotation then
		target[4], target[5], target[6] = 0, 0, 0
	end
	if options.dominantAxis then
		local best = 1
		for i = 2, 6 do
			if math.abs(target[i]) > math.abs(target[best]) then
				best = i
			end
		end
		for i = 1, 6 do
			if i ~= best then
				target[i] = 0
			end
		end
	end
end

local function releasePuck()
	for i = 1, 6 do
		target[i] = 0
	end
	table.clear(pressedAt)
end

-- Also drops the smoothed motion, so none of it carries on in another mode.
local function stopPuck()
	releasePuck()
	for i = 1, 6 do
		current[i] = 0
	end
end

-- Selection and pivot --------------------------------------------------------

local function selectionBounds()
	local low, high
	local function add(cf, size)
		local half = size / 2
		for sx = -1, 1, 2 do
			for sy = -1, 1, 2 do
				for sz = -1, 1, 2 do
					local corner = cf * Vector3.new(half.X * sx, half.Y * sy, half.Z * sz)
					low = low and low:Min(corner) or corner
					high = high and high:Max(corner) or corner
				end
			end
		end
	end
	local function visit(instance)
		if instance:IsA("Terrain") or instance:IsA("Camera") then
			return
		elseif instance:IsA("BasePart") then
			add(instance.CFrame, instance.Size)
		elseif instance:IsA("Model") and instance ~= workspace then
			local cf, size = instance:GetBoundingBox()
			if size.Magnitude > 0 then
				add(cf, size)
			end
		elseif instance:IsA("Attachment") then
			add(CFrame.new(instance.WorldPosition), Vector3.new(1, 1, 1))
		elseif instance:IsA("Folder") then
			for _, child in instance:GetChildren() do
				visit(child)
			end
		end
	end
	for _, instance in Selection:Get() do
		visit(instance)
	end
	if low then
		return (low + high) / 2, (high - low).Magnitude / 2
	end
	return nil
end

local pivot = nil -- kept for a whole gesture so the view doesn't jump
local lastDistance = 40

local function findPivot(camera)
	local center = selectionBounds()
	if center then
		return center
	end
	local cf = camera.CFrame
	local hit = workspace:Raycast(cf.Position, cf.LookVector * 5000)
	return hit and hit.Position or cf.Position + cf.LookVector * lastDistance
end

-- Whether selectionBounds() would find anything. Runs on every selection change,
-- so it stops at the first match instead of measuring every part.
local function isSpatial(instance)
	if instance:IsA("Terrain") or instance:IsA("Camera") or instance == workspace then
		return false
	elseif instance:IsA("BasePart") or instance:IsA("Attachment") then
		return true
	elseif instance:IsA("Model") then
		return instance:FindFirstChildWhichIsA("BasePart", true) ~= nil
	elseif instance:IsA("Folder") then
		for _, child in instance:GetChildren() do
			if isSpatial(child) then
				return true
			end
		end
	end
	return false
end

local function hasSpatialSelection()
	for _, instance in Selection:Get() do
		if isSpatial(instance) then
			return true
		end
	end
	return false
end

local somethingSelected = hasSpatialSelection()
local moving = false -- the puck is moving the camera right now

local function updateActiveMode()
	local wanted = options.mode
	if wanted == "auto" then
		wanted = if somethingSelected then "orbit" else "fly"
	end
	if wanted ~= activeMode then
		activeMode = wanted
		refreshPanel()
	end
end

Selection.SelectionChanged:Connect(function()
	pivot = nil
	somethingSelected = hasSpatialSelection()
	-- Switching mid-push would reverse the motion, so step() waits for the puck to rest.
	if not moving then
		updateActiveMode()
	end
end)

-- Camera ---------------------------------------------------------------------

local viewMove = nil -- a running move to a preset view

local function isLevelable(cf)
	return math.abs(cf.LookVector.Y) < 0.9998
end

local function level(cf)
	if isLevelable(cf) then
		return CFrame.lookAt(cf.Position, cf.Position + cf.LookVector)
	end
	return cf
end

-- Rotation of the camera, as a CFrame to apply in world space.
local function turn(cf, pitch, yaw, roll)
	if not options.levelHorizon then
		local axis = cf:VectorToWorldSpace(Vector3.new(pitch, yaw, roll))
		if axis.Magnitude < 1e-7 then
			return CFrame.new()
		end
		return CFrame.fromAxisAngle(axis.Unit, axis.Magnitude)
	end
	if pitch ~= 0 then
		local now = math.asin(math.clamp(cf.LookVector.Y, -1, 1))
		pitch = math.clamp(now + pitch, -PITCH_LIMIT, PITCH_LIMIT) - now
	end
	return CFrame.fromAxisAngle(Vector3.yAxis, yaw) * CFrame.fromAxisAngle(cf.RightVector, pitch)
end

local function applyMotion(camera, dt)
	local cf = camera.CFrame
	local slide = cf:VectorToWorldSpace(Vector3.new(current[1], current[2], current[3]))
	local turnStep = TURN_SPEED * modeOption("turnSpeed") * dt
	local pitch, yaw, roll = current[4] * turnStep, current[5] * turnStep, current[6] * turnStep

	if activeMode == "fly" then
		local position = cf.Position + slide * FLY_SPEED * modeOption("speed") * dt
		cf = CFrame.new(position) * turn(cf, pitch, yaw, roll) * cf.Rotation
	else
		-- The scene follows the puck, so the camera does the opposite.
		pivot = pivot or findPivot(camera)
		local distance = math.max((cf.Position - pivot).Magnitude, 2)
		cf = cf - slide * ORBIT_PAN * distance * modeOption("speed") * dt
		local around = CFrame.new(pivot) * turn(cf, -pitch, -yaw, -roll) * CFrame.new(-pivot)
		cf = around * cf
	end

	cf = cf:Orthonormalize()
	if options.levelHorizon then
		cf = level(cf)
	end
	if pivot then
		lastDistance = math.max((cf.Position - pivot).Magnitude, 2)
	end
	camera.CFrame = cf
	camera.Focus = CFrame.new(cf.Position + cf.LookVector * lastDistance)
end

local function moveTo(goal, distance)
	local camera = workspace.CurrentCamera
	viewMove = { from = camera.CFrame, goal = goal, time = 0 }
	lastDistance = distance
	pivot = nil
end

local function framingDistance(radius)
	local camera = workspace.CurrentCamera
	return math.max(radius, 1) / math.sin(math.rad(camera.FieldOfView) / 2) * 1.1
end

local function focusSelection()
	local center, radius = selectionBounds()
	if center then
		local distance = framingDistance(radius)
		local rotation = workspace.CurrentCamera.CFrame.Rotation
		moveTo(CFrame.new(center) * rotation * CFrame.new(0, 0, distance), distance)
	end
end

local function viewFrom(direction, up)
	local center, radius = selectionBounds()
	local distance
	if center then
		distance = framingDistance(radius)
	else
		local camera = workspace.CurrentCamera
		center = findPivot(camera)
		distance = math.max((camera.CFrame.Position - center).Magnitude, 2)
	end
	moveTo(CFrame.lookAt(center + direction.Unit * distance, center, up or Vector3.yAxis), distance)
end

-- Buttons --------------------------------------------------------------------

local function toggle(key, name)
	return function()
		set(key, not options[key])
		showNote(name .. (if options[key] then ": on" else ": off"))
	end
end

local toggleHorizon = toggle("levelHorizon", "Keep horizon level")
local toggleLock = toggle("lockRotation", "Lock rotation")
local toggleDominant = toggle("dominantAxis", "One axis at a time")

local function toggleMode()
	pivot = nil
	stopPuck() -- the next report reads the new mode's Reverse switches
	options.mode = NEXT_MODE[options.mode]
	updateActiveMode()
	set("mode", options.mode)
	showNote(MODE_NAMES[options.mode] .. " mode")
end

local FORWARD = Vector3.new(0, 0, -1) -- the way a part's Front face points

-- Codes are 3Dconnexion's own button numbers. "hold" runs after HOLD_TIME.
local BUTTONS = {
	[2] = { name = "Fit", tap = focusSelection },
	[3] = {
		name = "Top",
		tap = function() viewFrom(Vector3.yAxis, FORWARD) end,
		hold = function() viewFrom(-Vector3.yAxis, FORWARD) end,
	},
	[5] = {
		name = "Right",
		tap = function() viewFrom(Vector3.xAxis) end,
		hold = function() viewFrom(-Vector3.xAxis) end,
	},
	[6] = {
		name = "Front",
		tap = function() viewFrom(FORWARD) end,
		hold = function() viewFrom(-FORWARD) end,
	},
	[11] = { name = "Iso", tap = function() viewFrom(Vector3.new(1, 1, -1)) end },
	[27] = { name = "Lock rotation", tap = toggleLock },
	[103] = { name = "V1", tap = toggleMode },
	[104] = { name = "V2", tap = toggleDominant },
	[105] = { name = "V3", tap = toggleHorizon },
}

local lastButton = nil

local function onButton(code, down)
	local button = BUTTONS[code]
	if down then
		lastButton = code
		refreshPanel()
	end
	if not button then
		return
	end
	if not button.hold then
		if down then
			button.tap()
		end
	elseif down then
		pressedAt[code] = os.clock()
	elseif pressedAt[code] then
		pressedAt[code] = nil
		button.tap()
	end
end

-- Every frame ----------------------------------------------------------------

local function step(dt)
	local camera = workspace.CurrentCamera
	if not options.enabled or not camera then
		return
	end
	dt = math.min(dt, 0.1)

	for code, since in pressedAt do
		if os.clock() - since >= HOLD_TIME then
			pressedAt[code] = nil
			BUTTONS[code].hold()
		end
	end

	local blend = 1 - math.exp(-dt / SMOOTHING)
	moving = false
	for i = 1, 6 do
		current[i] += (target[i] - current[i]) * blend
		if target[i] == 0 and math.abs(current[i]) < 0.0005 then
			current[i] = 0
		end
		moving = moving or current[i] ~= 0
	end

	if moving then
		viewMove = nil
		applyMotion(camera, dt)
	else
		pivot = nil
		updateActiveMode()
		if viewMove then
			viewMove.time += dt
			local t = math.min(viewMove.time / VIEW_TIME, 1)
			local eased = t * t * (3 - 2 * t)
			local cf = if t == 1 then viewMove.goal else viewMove.from:Lerp(viewMove.goal, eased)
			camera.CFrame = cf
			camera.Focus = CFrame.new(cf.Position + cf.LookVector * lastDistance)
			if t == 1 then
				viewMove = nil
			end
		end
	end
end

-- Connection -----------------------------------------------------------------

local status = "Off"
local client = nil
local unloading = false

local function setStatus(text)
	if status ~= text then
		status = text
		refreshPanel()
	end
end

local function onMessage(message)
	local parts = string.split(message, " ")
	local kind = parts[1]
	if kind == "m" and #parts == 7 then
		local v = {}
		for i = 2, 7 do
			v[i - 1] = tonumber(parts[i]) or 0
		end
		setPuck(table.unpack(v))
	elseif kind == "b" and #parts == 3 then
		onButton(tonumber(parts[2]), parts[3] == "1")
	elseif kind == "d" then
		releasePuck()
		setStatus(if parts[2] == "1" then "Connected" else "Bridge running, no SpaceMouse found")
	end
end

local function disconnect()
	local old = client
	client = nil
	releasePuck()
	if old then
		pcall(function()
			old:Close()
		end)
	end
end

local function connect()
	local ok, new = pcall(function()
		return HttpService:CreateWebStreamClient(Enum.WebStreamClientType.WebSocket, { Url = URL })
	end)
	if not ok then
		setStatus("Can't connect: " .. tostring(new))
		return
	end
	client = new
	local function lost()
		if client == new then
			disconnect()
			setStatus("Waiting for the SpaceMouse bridge")
		end
	end
	new.MessageReceived:Connect(function(message)
		if client == new then
			onMessage(message)
		end
	end)
	new.Error:Connect(lost)
	new.Closed:Connect(lost)
end

local function keepConnected()
	while not unloading do
		if options.enabled then
			if not client then
				connect()
			elseif
				client.ConnectionState == Enum.WebStreamClientState.Error
				or client.ConnectionState == Enum.WebStreamClientState.Closed
			then
				disconnect()
				setStatus("Waiting for the SpaceMouse bridge")
			end
		end
		task.wait(3)
	end
end

-- Panel ----------------------------------------------------------------------

local toolbar = plugin:CreateToolbar("SpaceMouse")
local powerButton = toolbar:CreateButton("SpaceMouseToggle", "Turn the SpaceMouse on or off", "", "On / Off")
local panelButton = toolbar:CreateButton("SpaceMouseSettings", "Show SpaceMouse settings", "", "Settings")
powerButton.ClickableWhenViewportHidden = true
panelButton.ClickableWhenViewportHidden = true

local panel = plugin:CreateDockWidgetPluginGui(
	"SpaceMouseSettings",
	DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float, false, false, 280, 580, 240, 200)
)
panel.Title = "SpaceMouse"

local function color(name)
	return settings().Studio.Theme:GetColor(Enum.StudioStyleGuideColor[name])
end

local scroll = Instance.new("ScrollingFrame")
scroll.Size = UDim2.fromScale(1, 1)
scroll.CanvasSize = UDim2.new()
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
scroll.ScrollBarThickness = 6
scroll.BorderSizePixel = 0
scroll.Parent = panel

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 4)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = scroll

local padding = Instance.new("UIPadding")
padding.PaddingTop = UDim.new(0, 8)
padding.PaddingBottom = UDim.new(0, 8)
padding.PaddingLeft = UDim.new(0, 8)
padding.PaddingRight = UDim.new(0, 10)
padding.Parent = scroll

local refreshers = {}
local order = 0

local function make(class, props, parent)
	local object = Instance.new(class)
	for key, value in props do
		object[key] = value
	end
	object.Parent = parent
	return object
end

local function row(height)
	order += 1
	return make("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, height or 26),
		LayoutOrder = order,
	}, scroll)
end

local function label(parent, text, size, position)
	local object = make("TextLabel", {
		BackgroundTransparency = 1,
		Font = Enum.Font.SourceSans,
		TextSize = 16,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = text,
		Size = size,
		Position = position or UDim2.new(),
	}, parent)
	table.insert(refreshers, function()
		object.TextColor3 = color("MainText")
	end)
	return object
end

local function button(parent, size, position, onClick)
	local object = make("TextButton", {
		Font = Enum.Font.SourceSans,
		TextSize = 16,
		BorderSizePixel = 0,
		Size = size,
		Position = position,
	}, parent)
	make("UICorner", { CornerRadius = UDim.new(0, 4) }, object)
	object.Activated:Connect(onClick)
	table.insert(refreshers, function()
		object.TextColor3 = color("MainText")
		object.BackgroundColor3 = color("Button")
	end)
	return object
end

local function valueRow(text, getText, onClick)
	local frame = row()
	label(frame, text, UDim2.new(0.55, 0, 1, 0))
	local control = button(frame, UDim2.new(0.45, 0, 1, 0), UDim2.fromScale(0.55, 0), onClick)
	table.insert(refreshers, function()
		control.Text = getText()
	end)
end

local function onOff(value)
	return if value then "On" else "Off"
end

local function toggleRow(text, key, onClick)
	valueRow(text, function()
		return onOff(options[key])
	end, onClick)
end

local function modeToggleRow(text, key)
	valueRow(text, function()
		return onOff(modeOption(key))
	end, function()
		setModeOption(key, not modeOption(key))
	end)
end

local function speedRow(text, key)
	local frame = row()
	label(frame, text, UDim2.new(0.55, 0, 1, 0))
	local value = label(frame, "", UDim2.new(0.21, 0, 1, 0), UDim2.fromScale(0.67, 0))
	value.TextXAlignment = Enum.TextXAlignment.Center
	local function change(factor)
		return function()
			setModeOption(key, math.clamp(math.round(modeOption(key) * factor * 100) / 100, 0.1, 10))
		end
	end
	button(frame, UDim2.new(0.12, 0, 1, 0), UDim2.fromScale(0.55, 0), change(1 / 1.25)).Text = "-"
	button(frame, UDim2.new(0.12, 0, 1, 0), UDim2.fromScale(0.88, 0), change(1.25)).Text = "+"
	table.insert(refreshers, function()
		value.Text = string.format("%d%%", math.round(modeOption(key) * 100))
	end)
end

local function heading(getText)
	local object = label(row(30), "", UDim2.fromScale(1, 1))
	object.Font = Enum.Font.SourceSansBold
	object.TextYAlignment = Enum.TextYAlignment.Bottom
	table.insert(refreshers, function()
		object.Text = getText()
	end)
end

local togglePower -- set below, once connecting is defined

local statusLabel = label(row(40), "", UDim2.fromScale(1, 1))
toggleRow("SpaceMouse", "enabled", function()
	togglePower()
end)
valueRow("Mode", function()
	return MODE_NAMES[options.mode]
end, toggleMode)

heading(function()
	local suffix = if options.mode == "auto" then " settings (Auto picked this)" else " settings"
	return MODE_NAMES[activeMode] .. suffix
end)
speedRow("Move speed", "speed")
speedRow("Turn speed", "turnSpeed")
modeToggleRow("Reverse left / right", "invertX")
modeToggleRow("Reverse up / down", "invertY")
modeToggleRow("Reverse forward / back", "invertZ")
modeToggleRow("Reverse tilt", "invertPitch")
modeToggleRow("Reverse twist", "invertYaw")
modeToggleRow("Reverse roll", "invertRoll")

heading(function()
	return "Settings for both modes"
end)
toggleRow("Keep horizon level", "levelHorizon", toggleHorizon)
toggleRow("Lock rotation", "lockRotation", toggleLock)
toggleRow("One axis at a time", "dominantAxis", toggleDominant)
local buttonLabel = label(row(), "", UDim2.fromScale(1, 1))

refreshPanel = function()
	scroll.BackgroundColor3 = color("MainBackground")
	for _, refresh in refreshers do
		refresh()
	end
	statusLabel.Text = "Status: " .. status
	if lastButton then
		local known = BUTTONS[lastButton]
		buttonLabel.Text = string.format("Last button: %d (%s)", lastButton, if known then known.name else "not used")
	else
		buttonLabel.Text = "Last button: none yet"
	end
	powerButton:SetActive(options.enabled)
	panelButton:SetActive(panel.Enabled)
end

-- Start ----------------------------------------------------------------------

togglePower = function()
	if options.enabled then
		disconnect()
		stopPuck()
		viewMove = nil
		moving = false
		setStatus("Off")
	else
		setStatus("Waiting for the SpaceMouse bridge")
	end
	set("enabled", not options.enabled)
	showNote(if options.enabled then "SpaceMouse on" else "SpaceMouse off")
end
powerButton.Click:Connect(togglePower)

panelButton.Click:Connect(function()
	panel.Enabled = not panel.Enabled
end)
panel:GetPropertyChangedSignal("Enabled"):Connect(function()
	refreshPanel()
end)
settings().Studio.ThemeChanged:Connect(function()
	refreshPanel()
end)

local stepConnection = RunService.RenderStepped:Connect(step)
plugin.Unloading:Connect(function()
	unloading = true
	stepConnection:Disconnect()
	noteGui:Destroy()
	disconnect()
end)

if options.enabled then
	status = "Waiting for the SpaceMouse bridge"
end
updateActiveMode()
refreshPanel()
task.spawn(keepConnected)
