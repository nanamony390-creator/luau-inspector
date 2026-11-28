local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreGui = game:GetService("CoreGui")
local UserInputService = game:GetService("UserInputService")

local GUARD = "__ExactPathMapper_v2"
if type(_G) == "table" and type(_G[GUARD]) == "table" and type(_G[GUARD].destroy) == "function" then
	pcall(_G[GUARD].destroy)
end

local conns = {}
local destroyed = false

local gui = Instance.new("ScreenGui")
gui.Name = GUARD
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 320

local parent = CoreGui
if typeof(gethui) == "function" then
	local ok, h = pcall(gethui)
	if ok and typeof(h) == "Instance" then
		parent = h
	end
end
gui.Parent = parent

local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 720, 0, 460)
frame.Position = UDim2.new(0.5, -360, 0.5, -230)
frame.BackgroundColor3 = Color3.fromRGB(16, 18, 24)
frame.BorderSizePixel = 0
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)

local topBar = Instance.new("TextButton")
topBar.Size = UDim2.new(1, -24, 0, 32)
topBar.Position = UDim2.new(0, 12, 0, 8)
topBar.BackgroundTransparency = 1
topBar.Text = ""
topBar.AutoButtonColor = false
topBar.Parent = frame

local titleLbl = Instance.new("TextLabel")
titleLbl.Size = UDim2.new(1, -340, 1, 0)
titleLbl.BackgroundTransparency = 1
titleLbl.TextColor3 = Color3.fromRGB(235, 240, 250)
titleLbl.Font = Enum.Font.GothamBold
titleLbl.TextSize = 13
titleLbl.TextXAlignment = Enum.TextXAlignment.Left
titleLbl.Text = "EXACT PATH MAPPER v2.0 (FULL VERIFICATION)"
titleLbl.Parent = topBar

local function makeBtn(txt, x, w, bg)
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(0, w, 0, 28)
	b.Position = UDim2.new(0, x, 0, 10)
	b.BackgroundColor3 = bg
	b.BorderSizePixel = 0
	b.TextColor3 = Color3.fromRGB(240, 244, 255)
	b.Font = Enum.Font.SourceSansSemibold
	b.TextSize = 12
	b.Text = txt
	b.Parent = frame
	Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
	return b
end

local scanBtn = makeBtn("Deep Scan & Verify", 370, 145, Color3.fromRGB(48, 96, 158))
local copyBtn = makeBtn("Copy Full Report", 522, 120, Color3.fromRGB(36, 116, 84))
local closeBtn = makeBtn("Close", 648, 60, Color3.fromRGB(162, 46, 52))

local summaryLbl = Instance.new("TextLabel")
summaryLbl.Size = UDim2.new(1, -24, 0, 20)
summaryLbl.Position = UDim2.new(0, 12, 0, 42)
summaryLbl.BackgroundTransparency = 1
summaryLbl.TextColor3 = Color3.fromRGB(160, 175, 195)
summaryLbl.Font = Enum.Font.Code
summaryLbl.TextSize = 11
summaryLbl.TextXAlignment = Enum.TextXAlignment.Left
summaryLbl.Text = "Ready."
summaryLbl.Parent = frame

local outBox = Instance.new("TextBox")
outBox.Size = UDim2.new(1, -24, 1, -74)
outBox.Position = UDim2.new(0, 12, 0, 64)
outBox.BackgroundColor3 = Color3.fromRGB(12, 14, 19)
outBox.BorderSizePixel = 0
outBox.TextColor3 = Color3.fromRGB(235, 240, 250)
outBox.Font = Enum.Font.Code
outBox.TextSize = 11
outBox.TextXAlignment = Enum.TextXAlignment.Left
outBox.TextYAlignment = Enum.TextYAlignment.Top
outBox.TextWrapped = true
outBox.TextEditable = false
outBox.ClearTextOnFocus = false
outBox.Parent = frame
Instance.new("UICorner", outBox).CornerRadius = UDim.new(0, 6)

local function cleanStr(s)
	local t = tostring(s or "")
	t = string.gsub(t, "[\r\n]+", " ")
	return string.match(t, "^%s*(.-)%s*$") or ""
end

local function isActuallyVisible(guiObj)
	local cur = guiObj
	while cur do
		if cur:IsA("ScreenGui") then
			if not cur.Enabled then
				return false
			end
		elseif cur:IsA("GuiObject") then
			if not cur.Visible then
				return false
			end
		end
		cur = cur.Parent
	end
	return true
end

local function runDeepScan()
	local lines = {}
	local trCount, ratioCount, attrCount, remoteCount = 0, 0, 0, 0

	local lp = Players.LocalPlayer
	local pg = lp and lp:FindFirstChildOfClass("PlayerGui")
	local tr = pg and pg:FindFirstChild("TraitReroll")

	lines[#lines + 1] = "=== EXACT PATH MAPPER v2.0 (VERIFIED DUMP) ==="
	lines[#lines + 1] = "Timestamp: " .. tostring(os.date("%Y-%m-%d %H:%M:%S"))
	lines[#lines + 1] = "TraitRerollRoot: " .. (tr and (tr:GetFullName() .. " | Enabled=" .. tostring(tr:IsA("ScreenGui") and tr.Enabled)) or "NOT_FOUND")
	lines[#lines + 1] = ""

	-- PASS 1: Every text element inside TraitReroll (no filtering blind spots)
	lines[#lines + 1] = "--- [PASS 1] ALL TEXT ELEMENTS INSIDE TraitReroll ---"
	if tr then
		for _, d in ipairs(tr:GetDescendants()) do
			if d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox") then
				local txt = cleanStr(d.Text)
				if txt ~= "" then
					trCount += 1
					lines[#lines + 1] = string.format(
						"[%s] SelfVis=%s | TreeVis=%s | Pos=(%.0f,%.0f) | Text=%q | Path=%s",
						d.ClassName,
						tostring(d.Visible),
						tostring(isActuallyVisible(d)),
						d.AbsolutePosition.X,
						d.AbsolutePosition.Y,
						txt,
						d:GetFullName()
					)
				end
			end
		end
	else
		lines[#lines + 1] = "TraitReroll not found in PlayerGui."
	end
	lines[#lines + 1] = ""

	-- PASS 2: All X/Y ratio counters across ENTIRE PlayerGui (catches 0/1, 57/5 anywhere)
	lines[#lines + 1] = "--- [PASS 2] ALL X/Y COUNTERS IN ENTIRE PlayerGui ---"
	if pg then
		for _, d in ipairs(pg:GetDescendants()) do
			if d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox") then
				local txt = cleanStr(d.Text)
				if string.find(txt, "^%d+%s*/%s*%d+$") then
					ratioCount += 1
					lines[#lines + 1] = string.format(
						"[RATIO:%s] SelfVis=%s | TreeVis=%s | Pos=(%.0f,%.0f) | Text=%q | Path=%s",
						d.ClassName,
						tostring(d.Visible),
						tostring(isActuallyVisible(d)),
						d.AbsolutePosition.X,
						d.AbsolutePosition.Y,
						txt,
						d:GetFullName()
					)
				end
			end
		end
	end
	lines[#lines + 1] = ""

	-- PASS 3: Attributes & ValueBase objects inside TraitReroll
	lines[#lines + 1] = "--- [PASS 3] ATTRIBUTES & VALUES INSIDE TraitReroll ---"
	if tr then
		for _, d in ipairs(tr:GetDescendants()) do
			local attrs = d:GetAttributes()
			if next(attrs) ~= nil then
				local parts = {}
				for k, v in pairs(attrs) do
					parts[#parts + 1] = tostring(k) .. "=" .. tostring(v)
				end
				attrCount += 1
				lines[#lines + 1] = string.format("[ATTR] %s -> %s", d:GetFullName(), table.concat(parts, ", "))
			end
			if d:IsA("ValueBase") then
				attrCount += 1
				lines[#lines + 1] = string.format("[VAL:%s] %s = %s", d.ClassName, d:GetFullName(), tostring(d.Value))
			end
		end
	end
	lines[#lines + 1] = ""

	-- PASS 4: All endpoints in ReplicatedStorage
	lines[#lines + 1] = "--- [PASS 4] ALL REPLICATEDSTORAGE ENDPOINTS ---"
	local ep = ReplicatedStorage and ReplicatedStorage:FindFirstChild("endpoints")
	if ep then
		for _, d in ipairs(ep:GetDescendants()) do
			if d:IsA("RemoteEvent") or d:IsA("RemoteFunction") or d:IsA("BindableEvent") or d:IsA("BindableFunction") then
				remoteCount += 1
				lines[#lines + 1] = string.format("[%s] %s", d.ClassName, d:GetFullName())
			end
		end
	else
		lines[#lines + 1] = "ReplicatedStorage.endpoints not found."
	end

	summaryLbl.Text = string.format(
		"Verified -> TraitRerollTexts:%d | PlayerGuiRatios(X/Y):%d | Attrs/Vals:%d | Endpoints:%d",
		trCount,
		ratioCount,
		attrCount,
		remoteCount
	)
	outBox.Text = table.concat(lines, "\n")
end

local function cleanup()
	if destroyed then
		return
	end
	destroyed = true
	for _, c in ipairs(conns) do
		pcall(function()
			c:Disconnect()
		end)
	end
	conns = {}
	pcall(function()
		gui:Destroy()
	end)
end

table.insert(conns, scanBtn.MouseButton1Click:Connect(function()
	local ok, err = pcall(runDeepScan)
	if not ok then
		outBox.Text = "Scan Error: " .. tostring(err)
	end
end))

table.insert(conns, copyBtn.MouseButton1Click:Connect(function()
	local fn = (type(getgenv) == "function" and getgenv().setclipboard) or setclipboard or toclipboard
	if type(fn) == "function" then
		local ok = pcall(fn, outBox.Text)
		if ok then
			summaryLbl.Text = summaryLbl.Text .. "  |  COPIED TO CLIPBOARD!"
		end
	end
end))

table.insert(conns, closeBtn.MouseButton1Click:Connect(cleanup))

if UserInputService then
	local dragging = false
	local dragStart, startPos
	table.insert(conns, topBar.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = frame.Position
		end
	end))
	table.insert(conns, UserInputService.InputChanged:Connect(function(input)
		if dragging and dragStart and startPos and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local d = input.Position - dragStart
			frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end))
	table.insert(conns, UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))
end

if type(_G) == "table" then
	_G[GUARD] = { destroy = cleanup }
end

pcall(runDeepScan)
