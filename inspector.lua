local function getServiceSafe(name)
	local ok, svc = pcall(function()
		return game:GetService(name)
	end)
	return ok and svc or nil
end

local Players = getServiceSafe("Players")
local ReplicatedStorage = getServiceSafe("ReplicatedStorage")
local TeleportService = getServiceSafe("TeleportService")
local CoreGui = getServiceSafe("CoreGui")
local UserInputService = getServiceSafe("UserInputService")
local HttpService = getServiceSafe("HttpService")

local APP_TAG = "PreOpen_HardCut_Lab_v3_0"
local GUARD_KEY = "__StandaloneGuard_" .. APP_TAG
local STATE_FILE = "PreOpenLab_v3_0_State.json"
local LOG_FILE = "PreOpenLab_v3_0_Logs.txt"
local RUNNER_FILE = "PreOpenLab_v3_0_Runner.lua"

local connections = {}
local destroyed = false
local ui = {}

local C = {
	bg = Color3.fromRGB(16, 18, 24),
	panel = Color3.fromRGB(12, 14, 19),
	card = Color3.fromRGB(24, 28, 36),
	text = Color3.fromRGB(235, 240, 250),
	dim = Color3.fromRGB(145, 154, 168),
	accent = Color3.fromRGB(48, 96, 158),
	good = Color3.fromRGB(36, 116, 84),
	warn = Color3.fromRGB(176, 104, 32),
	danger = Color3.fromRGB(162, 46, 52),
	btn = Color3.fromRGB(42, 48, 62),
}

local PRE_OPEN_PROFILES = {
	"BASELINE_SNAPSHOT",
	"REOPEN_SYNC_CHECK",
	"PRE_ROLL_LOCK_CHECK",
	"MULTI_CYCLE_AUDIT",
}

local state = {
	armed = false,
	autoLoadOnTp = true,
	loadDelaySec = 3,
	preOpenProfile = "BASELINE_SNAPSHOT",
	fixedExitMode = "INSTANT_KICK",
	unitName = "Unknown",
	liveTrait = "N/A",
	tok1x = "Unknown",
	tok5x = "Unknown",
	guiOpen = false,
	openCount = 0,
	lastOpenAt = 0,
	preOpenSnap = nil,
	armedSnap = nil,
	rollCount = 0,
	pendingConfirm = false,
	cutFired = false,
	alerts = 0,
	pathMap = "Scanning...",
	verdict = "v3.0 Ready: Fixed instant-exit confirm + pre-open entity tracker.",
	logs = {},
}

local function trackConn(conn)
	if conn then
		connections[#connections + 1] = conn
	end
	return conn
end

local function findExecutorFn(name)
	local okEnv, env = pcall(function()
		return type(getgenv) == "function" and getgenv() or nil
	end)
	if okEnv and type(env) == "table" and type(env[name]) == "function" then
		return env[name]
	end
	if type(_G) == "table" and type(_G[name]) == "function" then
		return _G[name]
	end
	return nil
end

local function setClipboardSafe(text)
	local fn = findExecutorFn("setclipboard") or findExecutorFn("toclipboard")
	return type(fn) == "function" and pcall(fn, text) or false
end

local function writeTextSafe(filename, content)
	local writeFn = findExecutorFn("writefile")
	if type(writeFn) == "function" and type(content) == "string" then
		return pcall(writeFn, filename, content)
	end
	return false
end

local function appendTextSafe(filename, line)
	local appendFn = findExecutorFn("appendfile")
	if type(appendFn) == "function" then
		local ok = pcall(appendFn, filename, line .. "\n")
		if ok then
			return true
		end
	end
	local readFn = findExecutorFn("readfile")
	local isFileFn = findExecutorFn("isfile")
	local prev = ""
	if type(readFn) == "function" then
		local exists = true
		if type(isFileFn) == "function" then
			local okEx, ex = pcall(isFileFn, filename)
			exists = okEx and ex
		end
		if exists then
			local okR, raw = pcall(readFn, filename)
			if okR and type(raw) == "string" then
				prev = raw
			end
		end
	end
	return writeTextSafe(filename, prev .. line .. "\n")
end

local function readTextSafe(filename)
	local readFn = findExecutorFn("readfile")
	local isFileFn = findExecutorFn("isfile")
	if type(readFn) == "function" then
		if type(isFileFn) == "function" then
			local okEx, ex = pcall(isFileFn, filename)
			if not (okEx and ex) then
				return nil
			end
		end
		local okR, raw = pcall(readFn, filename)
		if okR and type(raw) == "string" and raw ~= "" then
			return raw
		end
	end
	return nil
end

local function writeJsonSafe(filename, tbl)
	if not HttpService then
		return false
	end
	local okEnc, json = pcall(function()
		return HttpService:JSONEncode(tbl)
	end)
	if okEnc and type(json) == "string" then
		return writeTextSafe(filename, json)
	end
	return false
end

local function readJsonSafe(filename)
	if not HttpService then
		return nil
	end
	local raw = readTextSafe(filename)
	if raw then
		local okDec, tbl = pcall(function()
			return HttpService:JSONDecode(raw)
		end)
		if okDec and type(tbl) == "table" then
			return tbl
		end
	end
	return nil
end

local function addLog(tag, msg)
	local line = string.format("[%s | %.2fs] %s", tag, os.clock() % 1000, tostring(msg))
	state.logs[#state.logs + 1] = line
	if #state.logs > 220 then
		table.remove(state.logs, 1)
	end
	pcall(appendTextSafe, LOG_FILE, line)
end

local function persistState()
	writeJsonSafe(STATE_FILE, {
		armed = state.armed,
		autoLoadOnTp = state.autoLoadOnTp,
		loadDelaySec = state.loadDelaySec,
		preOpenProfile = state.preOpenProfile,
		fixedExitMode = state.fixedExitMode,
		unitName = state.unitName,
		openCount = state.openCount,
		preOpenSnap = state.preOpenSnap,
		armedSnap = state.armedSnap,
		rollCount = state.rollCount,
		pendingConfirm = state.pendingConfirm,
		alerts = state.alerts,
		verdict = state.verdict,
	})
end

local function ensureRunnerFile()
	local existing = readTextSafe(RUNNER_FILE)
	if existing and #existing > 200 then
		return true
	end
	if type(debug) == "table" and type(debug.info) == "function" then
		local okInfo, infoSrc = pcall(debug.info, 1, "s")
		if okInfo and type(infoSrc) == "string" and string.sub(infoSrc, 1, 1) == "@" then
			local src = readTextSafe(string.sub(infoSrc, 2))
			if src and #src > 200 then
				return writeTextSafe(RUNNER_FILE, src)
			end
		end
	end
	return false
end

local function armAutoLoad()
	if not state.autoLoadOnTp then
		return false, "AutoLoad OFF"
	end
	ensureRunnerFile()
	local queueFn = findExecutorFn("queue_on_teleport") or findExecutorFn("queueonteleport")
	if type(queueFn) ~= "function" then
		return false, "queue_on_teleport unavailable"
	end
	local delayVal = tonumber(state.loadDelaySec) or 3
	local stub = string.format([[
if not game:IsLoaded() then game.Loaded:Wait() end
task.wait(%d)
local rf = (type(getgenv)=="function" and getgenv().readfile) or readfile
local ifn = (type(getgenv)=="function" and getgenv().isfile) or isfile
if type(rf)=="function" then
	local exists = true
	if type(ifn)=="function" then
		local okEx, ex = pcall(ifn, %q)
		exists = okEx and ex
	end
	if exists then
		local okC, code = pcall(rf, %q)
		if okC and type(code)=="string" and #code > 200 then
			local fn = loadstring(code)
			if type(fn)=="function" then pcall(fn) end
		end
	end
end
]], delayVal, RUNNER_FILE, RUNNER_FILE)

	local okQ, errQ = pcall(queueFn, stub)
	if okQ then
		return true, string.format("Queued (%ds)", delayVal)
	end
	return false, tostring(errQ)
end

local function readRatioFromSlot(slot)
	if not slot then
		return nil
	end
	for _, d in ipairs(slot:GetDescendants()) do
		if d:IsA("TextLabel") then
			local txt = string.gsub(tostring(d.Text or ""), "%s+", "")
			if string.find(txt, "^%d+/%d+$") then
				return txt
			end
		end
	end
	return nil
end

local function resolvePathsAndEntities()
	local lp = Players and Players.LocalPlayer
	local pg = lp and lp:FindFirstChildOfClass("PlayerGui")
	local tr = pg and pg:FindFirstChild("TraitReroll")
	local grid = tr and tr:FindFirstChild("grid")

	local unitNameLbl = grid and grid:FindFirstChild("ReceiveUnit")
		and grid.ReceiveUnit:FindFirstChild("CollectionUnitFrame")
		and grid.ReceiveUnit.CollectionUnitFrame:FindFirstChild("name")

	local traitLbl = grid and grid:FindFirstChild("CurrentTraitsList")
		and grid.CurrentTraitsList:FindFirstChild("CurrentTraitText")

	local tok1xSlot = grid and grid:FindFirstChild("UseTokenFrame")
		and grid.UseTokenFrame:FindFirstChild("trait_reroll_tokens__MOCK")

	local tok5xSlot = grid and grid:FindFirstChild("UseItemFrame")
		and grid.UseItemFrame:FindFirstChild("star_remnant_limited")

	local ep = ReplicatedStorage and ReplicatedStorage:FindFirstChild("endpoints")
	local s2c = ep and ep:FindFirstChild("server_to_client")
	local c2s = ep and ep:FindFirstChild("client_to_server")

	state.pathMap = string.format(
		"TR:%s|Name:%s|Trait:%s|1x:%s|5x:%s|S2C:%s|C2S:%s",
		tr and "OK" or "NO",
		unitNameLbl and "OK" or "NO",
		traitLbl and "OK" or "NO",
		tok1xSlot and "OK" or "NO",
		tok5xSlot and "OK" or "NO",
		s2c and "OK" or "NO",
		c2s and "OK" or "NO"
	)

	if not tr then
		state.guiOpen = false
		return
	end

	state.guiOpen = (tr:IsA("ScreenGui") and tr.Enabled) or false

	if unitNameLbl and unitNameLbl:IsA("TextLabel") and unitNameLbl.Text ~= "" and unitNameLbl.Text ~= "???" then
		state.unitName = unitNameLbl.Text
	end

	if traitLbl and traitLbl:IsA("TextLabel") and traitLbl.Text ~= "" then
		state.liveTrait = traitLbl.Text
	end

	local r1 = readRatioFromSlot(tok1xSlot)
	if r1 then
		state.tok1x = r1
	end

	local r5 = readRatioFromSlot(tok5xSlot)
	if r5 then
		state.tok5x = r5
	end
end

local function makeEntitySnapshot(stageTag)
	pcall(resolvePathsAndEntities)
	return {
		stage = stageTag,
		profile = state.preOpenProfile,
		open = state.guiOpen,
		openCycle = state.openCount,
		unitName = tostring(state.unitName),
		trait = tostring(state.liveTrait),
		tok1x = tostring(state.tok1x),
		tok5x = tostring(state.tok5x),
		ts = os.time(),
	}
end

local function refreshUI()
	if destroyed or not ui.main then
		return
	end
	pcall(resolvePathsAndEntities)
	pcall(function()
		ui.statusLabel.Text = string.format(
			"Lab v3.0 | Armed:%s | Profile:%s | Exit:%s | Rolls:%d | Alerts:%d",
			state.armed and "ON" or "OFF",
			state.preOpenProfile,
			state.fixedExitMode,
			state.rollCount,
			state.alerts
		)

		local preStr = state.preOpenSnap
			and string.format("%s | 1x:%s | 5x:%s | Open:%s", tostring(state.preOpenSnap.trait), tostring(state.preOpenSnap.tok1x), tostring(state.preOpenSnap.tok5x), tostring(state.preOpenSnap.open))
			or "None"

		local armStr = state.armedSnap
			and string.format("%s | 1x:%s | 5x:%s", tostring(state.armedSnap.trait), tostring(state.armedSnap.tok1x), tostring(state.armedSnap.tok5x))
			or "None"

		ui.boardBox.Text = table.concat({
			string.format("Unit: %s | %s", tostring(state.unitName), state.pathMap),
			string.format("Now: [%s | 1x:%s | 5x:%s] | PreOpen: [%s]", tostring(state.liveTrait), tostring(state.tok1x), tostring(state.tok5x), preStr),
			string.format("Armed: [%s] | %s", armStr, state.verdict),
		}, "\n")

		ui.armBtn.Text = state.armed and "1. Armed: ON" or "1. Capture Pre/Arm"
		ui.armBtn.BackgroundColor3 = state.armed and C.warn or C.accent
		ui.profileBtn.Text = "PreOpen: " .. state.preOpenProfile
		ui.autoLoadBtn.Text = state.autoLoadOnTp and "Auto-Load: ON" or "Auto-Load: OFF"
		ui.autoLoadBtn.BackgroundColor3 = state.autoLoadOnTp and C.good or C.btn
		ui.delayBtn.Text = string.format("LoadWait:%ds", state.loadDelaySec)

		local view = {}
		for i = math.max(1, #state.logs - 14), #state.logs do
			view[#view + 1] = state.logs[i]
		end
		ui.logBox.Text = (#view > 0) and table.concat(view, "\n") or "Ready."
	end)
end

local function executeFixedInstantExit(reasonTag)
	if state.cutFired then
		return
	end
	state.cutFired = true
	state.pendingConfirm = true

	if not state.armedSnap then
		state.armedSnap = makeEntitySnapshot("AT_CONFIRM")
	end

	local _, infoQ = armAutoLoad()
	addLog(
		"FIXED_EXIT",
		string.format(
			"%s | Mode=%s | Profile=%s | Rolls=%d | Armed=[%s | 1x:%s | 5x:%s] -> Now=[%s | 1x:%s | 5x:%s] | %s",
			reasonTag,
			state.fixedExitMode,
			state.preOpenProfile,
			state.rollCount,
			tostring(state.armedSnap.trait),
			tostring(state.armedSnap.tok1x),
			tostring(state.armedSnap.tok5x),
			tostring(state.liveTrait),
			tostring(state.tok1x),
			tostring(state.tok5x),
			infoQ
		)
	)
	persistState()
	refreshUI()

	local lp = Players and Players.LocalPlayer
	if state.fixedExitMode == "INSTANT_KICK" then
		if lp then
			pcall(function()
				lp:Kick("PreOpen Lab v3.0 Instant Exit")
			end)
		end
	elseif state.fixedExitMode == "INSTANT_SHUTDOWN" then
		pcall(function()
			game:Shutdown()
		end)
	elseif state.fixedExitMode == "INSTANT_TP" then
		if TeleportService and lp then
			pcall(function()
				TeleportService:Teleport(game.PlaceId, lp)
			end)
		end
	end
end

local function toggleArmAndPreOpen()
	pcall(resolvePathsAndEntities)
	if not state.armed then
		state.armed = true
		state.cutFired = false
		state.pendingConfirm = false
		state.rollCount = 0
		if not state.preOpenSnap then
			state.preOpenSnap = makeEntitySnapshot("PRE_OPEN_INIT")
		end
		state.armedSnap = makeEntitySnapshot("ARMED")
		local okQ, infoQ = armAutoLoad()
		state.verdict = string.format(
			"ARMED [%s] (%s): [%s | 1x:%s | 5x:%s].",
			state.preOpenProfile,
			infoQ,
			state.armedSnap.trait,
			state.armedSnap.tok1x,
			state.armedSnap.tok5x
		)
		addLog("ARM", state.verdict .. " | ok=" .. tostring(okQ))
		persistState()
	else
		state.armed = false
		state.cutFired = false
		state.pendingConfirm = false
		state.verdict = "Disarmed."
		addLog("DISARM", state.verdict)
		persistState()
	end
	refreshUI()
end

local function evaluateReturnState()
	pcall(resolvePathsAndEntities)
	local ref = state.armedSnap or state.preOpenSnap
	if not ref then
		return
	end

	local refTrait = tostring(ref.trait)
	local nowTrait = tostring(state.liveTrait)
	local ref1x = tostring(ref.tok1x)
	local now1x = tostring(state.tok1x)
	local ref5x = tostring(ref.tok5x)
	local now5x = tostring(state.tok5x)

	local sameTrait = (refTrait == nowTrait)
	local same1x = (ref1x == "Unknown") or (ref1x == now1x)
	local same5x = (ref5x == "Unknown") or (ref5x == now5x)

	if sameTrait and same1x and same5x then
		state.verdict = string.format("RETURN VERDICT: RESTORED_ON_RETURN [%s | 1x:%s | 5x:%s]", refTrait, ref1x, ref5x)
	else
		state.verdict = string.format(
			"RETURN VERDICT: SERVER_COMMITTED_ON_RETURN [Now:%s | 1x:%s | 5x:%s] (Ref:%s | 1x:%s | 5x:%s)",
			nowTrait, now1x, now5x, refTrait, ref1x, ref5x
		)
	end

	state.pendingConfirm = false
	state.armed = false
	state.cutFired = false
	state.rollCount = 0

	addLog("RETURN_VERDICT", state.verdict)
	persistState()
end

local function bindWatchers()
	if ReplicatedStorage then
		local ep = ReplicatedStorage:FindFirstChild("endpoints")
		local s2c = ep and ep:FindFirstChild("server_to_client")
		if s2c then
			local traitEv = s2c:FindFirstChild("unit_traits_changed")
			if traitEv and traitEv:IsA("RemoteEvent") then
				trackConn(traitEv.OnClientEvent:Connect(function()
					if destroyed then
						return
					end
					state.rollCount += 1
					pcall(resolvePathsAndEntities)
					addLog("S2C_TRAIT", string.format("Roll#%d | Armed=%s | Trait=%q | 1x=%s | 5x=%s", state.rollCount, tostring(state.armed), state.liveTrait, state.tok1x, state.tok5x))
					refreshUI()
				end))
			end

			local tokEv = s2c:FindFirstChild("token_trait_reroll_amount_changed")
			if tokEv and tokEv:IsA("RemoteEvent") then
				trackConn(tokEv.OnClientEvent:Connect(function(amount)
					if destroyed then
						return
					end
					pcall(resolvePathsAndEntities)
					addLog("S2C_TOKEN", string.format("Amt=%s | 1x=%s | 5x=%s", tostring(amount), state.tok1x, state.tok5x))
					refreshUI()
				end))
			end
		end
	end

	local lp = Players and Players.LocalPlayer
	local pg = lp and lp:FindFirstChildOfClass("PlayerGui")
	local tr = pg and pg:FindFirstChild("TraitReroll")
	if tr and tr:IsA("ScreenGui") then
		trackConn(tr:GetPropertyChangedSignal("Enabled"):Connect(function()
			if destroyed then
				return
			end
			state.guiOpen = tr.Enabled
			pcall(resolvePathsAndEntities)
			if not tr.Enabled then
				state.preOpenSnap = makeEntitySnapshot("PRE_OPEN_CLOSED")
				addLog("PRE_OPEN", string.format("Closed | Profile=%s | Unit=%s | Trait=%s | 1x=%s | 5x=%s", state.preOpenProfile, state.unitName, state.liveTrait, state.tok1x, state.tok5x))
				persistState()
			else
				state.openCount += 1
				state.lastOpenAt = os.clock()
				addLog("ON_OPEN", string.format("Open#%d | Profile=%s | Unit=%s | Trait=%s | 1x=%s | 5x=%s", state.openCount, state.preOpenProfile, state.unitName, state.liveTrait, state.tok1x, state.tok5x))
			end
			refreshUI()
		end))
	end
end

local function cleanupApp()
	if destroyed then
		return
	end
	destroyed = true
	for _, c in ipairs(connections) do
		pcall(function()
			c:Disconnect()
		end)
	end
	connections = {}
	if ui.screenGui then
		pcall(function()
			ui.screenGui:Destroy()
		end)
	end
	ui = {}
end

local function bindSafeClick(btn, fn)
	trackConn(btn.MouseButton1Click:Connect(function()
		local ok, err = pcall(fn)
		if not ok then
			state.alerts += 1
			addLog("ERR", tostring(err))
			refreshUI()
		end
	end))
end

local function buildUI()
	ui.screenGui = Instance.new("ScreenGui")
	ui.screenGui.Name = APP_TAG
	ui.screenGui.ResetOnSpawn = false
	ui.screenGui.IgnoreGuiInset = true
	ui.screenGui.DisplayOrder = 250

	ui.main = Instance.new("Frame")
	ui.main.Name = "Main"
	ui.main.Size = UDim2.new(0, 650, 0, 495)
	ui.main.Position = UDim2.new(0.5, -325, 0.5, -247)
	ui.main.BackgroundColor3 = C.bg
	ui.main.BorderSizePixel = 0
	ui.main.Parent = ui.screenGui
	Instance.new("UICorner", ui.main).CornerRadius = UDim.new(0, 8)

	ui.dragBar = Instance.new("TextButton")
	ui.dragBar.Size = UDim2.new(1, -80, 0, 32)
	ui.dragBar.Position = UDim2.new(0, 12, 0, 6)
	ui.dragBar.BackgroundTransparency = 1
	ui.dragBar.Text = ""
	ui.dragBar.AutoButtonColor = false
	ui.dragBar.Parent = ui.main

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, 0, 1, 0)
	title.BackgroundTransparency = 1
	title.TextColor3 = C.text
	title.Font = Enum.Font.GothamBold
	title.TextSize = 14
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = "PRE-OPEN & FIXED HARD-EXIT LAB v3.0"
	title.Parent = ui.dragBar

	ui.closeBtn = Instance.new("TextButton")
	ui.closeBtn.Size = UDim2.new(0, 58, 0, 24)
	ui.closeBtn.Position = UDim2.new(1, -68, 0, 10)
	ui.closeBtn.BackgroundColor3 = C.danger
	ui.closeBtn.BorderSizePixel = 0
	ui.closeBtn.TextColor3 = C.text
	ui.closeBtn.Font = Enum.Font.SourceSansSemibold
	ui.closeBtn.TextSize = 12
	ui.closeBtn.Text = "Close"
	ui.closeBtn.Parent = ui.main
	Instance.new("UICorner", ui.closeBtn).CornerRadius = UDim.new(0, 5)

	ui.statusLabel = Instance.new("TextLabel")
	ui.statusLabel.Size = UDim2.new(1, -24, 0, 20)
	ui.statusLabel.Position = UDim2.new(0, 12, 0, 38)
	ui.statusLabel.BackgroundTransparency = 1
	ui.statusLabel.TextColor3 = C.dim
	ui.statusLabel.Font = Enum.Font.SourceSansSemibold
	ui.statusLabel.TextSize = 12
	ui.statusLabel.TextXAlignment = Enum.TextXAlignment.Left
	ui.statusLabel.Parent = ui.main

	ui.boardBox = Instance.new("TextLabel")
	ui.boardBox.Size = UDim2.new(1, -24, 0, 78)
	ui.boardBox.Position = UDim2.new(0, 12, 0, 62)
	ui.boardBox.BackgroundColor3 = C.card
	ui.boardBox.BorderSizePixel = 0
	ui.boardBox.TextColor3 = C.text
	ui.boardBox.Font = Enum.Font.Code
	ui.boardBox.TextSize = 11
	ui.boardBox.TextXAlignment = Enum.TextXAlignment.Left
	ui.boardBox.TextYAlignment = Enum.TextYAlignment.Top
	ui.boardBox.TextWrapped = true
	ui.boardBox.Parent = ui.main
	Instance.new("UICorner", ui.boardBox).CornerRadius = UDim.new(0, 6)
	local p1 = Instance.new("UIPadding", ui.boardBox)
	p1.PaddingLeft = UDim.new(0, 8)
	p1.PaddingTop = UDim.new(0, 6)

	local function makeBtn(label, x, y, w, bg)
		local b = Instance.new("TextButton")
		b.Size = UDim2.new(0, w, 0, 28)
		b.Position = UDim2.new(0, x, 0, y)
		b.BackgroundColor3 = bg
		b.BorderSizePixel = 0
		b.TextColor3 = C.text
		b.Font = Enum.Font.SourceSansSemibold
		b.TextSize = 12
		b.Text = label
		b.Parent = ui.main
		Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
		return b
	end

	ui.armBtn = makeBtn("1. Capture Pre/Arm", 12, 146, 152, C.accent)
	ui.confirmBtn = makeBtn("2. Confirm Fixed Exit", 170, 146, 154, C.danger)
	ui.profileBtn = makeBtn("PreOpen: BASELINE_SNAPSHOT", 330, 146, 196, C.btn)
	ui.autoLoadBtn = makeBtn("Auto-Load: ON", 532, 146, 106, C.good)

	ui.snapPreBtn = makeBtn("Snap Pre-Open Now", 12, 180, 152, C.btn)
	ui.delayBtn = makeBtn("LoadWait:3s", 170, 180, 114, C.btn)
	ui.inspectBtn = makeBtn("Scan Entities", 290, 180, 118, C.btn)
	ui.copyBtn = makeBtn("Copy v3.0 Report", 414, 180, 224, C.btn)

	ui.logBox = Instance.new("TextBox")
	ui.logBox.Size = UDim2.new(1, -24, 0, 268)
	ui.logBox.Position = UDim2.new(0, 12, 0, 215)
	ui.logBox.BackgroundColor3 = C.panel
	ui.logBox.BorderSizePixel = 0
	ui.logBox.TextColor3 = C.text
	ui.logBox.Font = Enum.Font.Code
	ui.logBox.TextSize = 11
	ui.logBox.TextXAlignment = Enum.TextXAlignment.Left
	ui.logBox.TextYAlignment = Enum.TextYAlignment.Top
	ui.logBox.TextWrapped = true
	ui.logBox.TextEditable = false
	ui.logBox.ClearTextOnFocus = false
	ui.logBox.Parent = ui.main
	Instance.new("UICorner", ui.logBox).CornerRadius = UDim.new(0, 6)
	local p2 = Instance.new("UIPadding", ui.logBox)
	p2.PaddingLeft = UDim.new(0, 8)
	p2.PaddingTop = UDim.new(0, 6)
end

local function bindEvents()
	bindSafeClick(ui.closeBtn, cleanupApp)
	bindSafeClick(ui.armBtn, toggleArmAndPreOpen)
	bindSafeClick(ui.confirmBtn, function()
		executeFixedInstantExit("FIXED_CONFIRM")
	end)

	bindSafeClick(ui.snapPreBtn, function()
		state.preOpenSnap = makeEntitySnapshot("MANUAL_PRE_OPEN")
		addLog("PRE_OPEN", string.format("Snap [%s | 1x:%s | 5x:%s | Open:%s]", tostring(state.preOpenSnap.trait), tostring(state.preOpenSnap.tok1x), tostring(state.preOpenSnap.tok5x), tostring(state.preOpenSnap.open)))
		persistState()
		refreshUI()
	end)

	bindSafeClick(ui.profileBtn, function()
		local idx = 1
		for i, p in ipairs(PRE_OPEN_PROFILES) do
			if p == state.preOpenProfile then
				idx = (i % #PRE_OPEN_PROFILES) + 1
				break
			end
		end
		state.preOpenProfile = PRE_OPEN_PROFILES[idx]
		addLog("PROFILE", "PreOpen profile -> " .. state.preOpenProfile)
		persistState()
		refreshUI()
	end)

	bindSafeClick(ui.autoLoadBtn, function()
		state.autoLoadOnTp = not state.autoLoadOnTp
		local okQ, infoQ = armAutoLoad()
		addLog("AUTOLOAD", string.format("AutoLoad=%s (%s, ok=%s)", tostring(state.autoLoadOnTp), infoQ, tostring(okQ)))
		persistState()
		refreshUI()
	end)

	local delays = { 2, 4, 6, 8 }
	bindSafeClick(ui.delayBtn, function()
		local idx = 1
		for i, d in ipairs(delays) do
			if d == state.loadDelaySec then
				idx = (i % #delays) + 1
				break
			end
		end
		state.loadDelaySec = delays[idx]
		local _, infoQ = armAutoLoad()
		addLog("CONFIG", string.format("LoadWait -> %ds (%s)", state.loadDelaySec, infoQ))
		persistState()
		refreshUI()
	end)

	bindSafeClick(ui.inspectBtn, function()
		pcall(resolvePathsAndEntities)
		addLog("SCAN", string.format("Unit=%s | Trait=%s | 1x=%s | 5x=%s | %s", tostring(state.unitName), tostring(state.liveTrait), tostring(state.tok1x), tostring(state.tok5x), state.pathMap))
		refreshUI()
	end)

	bindSafeClick(ui.copyBtn, function()
		pcall(resolvePathsAndEntities)
		local diskLog = readTextSafe(LOG_FILE) or table.concat(state.logs, "\n")
		local header = {
			"=== PRE-OPEN & FIXED HARD-EXIT LAB v3.0 REPORT ===",
			ui.statusLabel.Text,
			ui.boardBox.Text,
			"--- LOGS ---",
		}
		local ok = setClipboardSafe(table.concat(header, "\n") .. "\n" .. diskLog)
		addLog("EXPORT", ok and "Copied v3.0 report." or "Clipboard unavailable.")
		refreshUI()
	end)

	if UserInputService then
		local dragging = false
		local dragStart, startPos
		trackConn(ui.dragBar.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				dragStart = input.Position
				startPos = ui.main.Position
			end
		end))
		trackConn(UserInputService.InputChanged:Connect(function(input)
			if dragging and dragStart and startPos and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
				local d = input.Position - dragStart
				ui.main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
			end
		end))
		trackConn(UserInputService.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = false
			end
		end))
	end
end

local prev = type(_G) == "table" and _G[GUARD_KEY] or nil
if type(prev) == "table" and type(prev.destroy) == "function" then
	pcall(prev.destroy)
end
pcall(function()
	if type(_G) == "table" then
		_G[GUARD_KEY] = { destroy = cleanupApp }
	end
end)

task.defer(function()
	local savedRunner = ensureRunnerFile()

	local parent = nil
	if typeof(gethui) == "function" then
		local ok, h = pcall(gethui)
		if ok and typeof(h) == "Instance" then
			parent = h
		end
	end
	if not parent then
		parent = CoreGui or (Players and Players.LocalPlayer and Players.LocalPlayer:FindFirstChildOfClass("PlayerGui"))
	end
	if not parent then
		return
	end

	buildUI()
	bindEvents()
	ui.screenGui.Parent = parent
	bindWatchers()
	pcall(resolvePathsAndEntities)
	if state.guiOpen then
		state.openCount = 1
		state.lastOpenAt = os.clock()
	end

	local saved = readJsonSafe(STATE_FILE)
	if type(saved) == "table" then
		state.autoLoadOnTp = (saved.autoLoadOnTp ~= false)
		if tonumber(saved.loadDelaySec) then
			state.loadDelaySec = tonumber(saved.loadDelaySec)
		end
		if type(saved.preOpenProfile) == "string" then
			state.preOpenProfile = saved.preOpenProfile
		end
		if type(saved.fixedExitMode) == "string" then
			state.fixedExitMode = saved.fixedExitMode
		end
		if tonumber(saved.alerts) then
			state.alerts = tonumber(saved.alerts)
		end
		if tonumber(saved.rollCount) then
			state.rollCount = tonumber(saved.rollCount)
		end
		if type(saved.preOpenSnap) == "table" then
			state.preOpenSnap = saved.preOpenSnap
		end
		if type(saved.armedSnap) == "table" then
			state.armedSnap = saved.armedSnap
		end
	end

	local prevLogRaw = readTextSafe(LOG_FILE)
	if prevLogRaw then
		for line in string.gmatch(prevLogRaw, "[^\r\n]+") do
			state.logs[#state.logs + 1] = line
			if #state.logs > 220 then
				table.remove(state.logs, 1)
			end
		end
	end

	local okQ, infoQ = armAutoLoad()
	addLog("BOOT", string.format("v3.0 started | runner=%s | %s (ok=%s)", tostring(savedRunner), infoQ, tostring(okQ)))

	if type(saved) == "table" and saved.pendingConfirm then
		evaluateReturnState()
	else
		state.preOpenSnap = makeEntitySnapshot("BOOT_PRE_OPEN")
		persistState()
	end

	refreshUI()
end)
