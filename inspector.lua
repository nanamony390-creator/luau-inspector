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

local APP_TAG = "LogicLifecycleAuditor_v1_0"
local GUARD_KEY = "__StandaloneGuard_" .. APP_TAG
local STATE_FILE = "LogicAuditor_v1_0_State.json"
local LOG_FILE = "LogicAuditor_v1_0_Logs.txt"
local RUNNER_FILE = "LogicAuditor_v1_0_Runner.lua"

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

local CUT_MODES = { "AUTO_KICK", "AUTO_TP", "DOUBLE_TP_RACE", "MANUAL_CONFIRM" }

local state = {
	rollbackActive = false,
	autoLoadOnTp = true,
	loadDelaySec = 3,
	cutMode = "AUTO_KICK",
	targetTraitsRaw = "Unique, Golden, Divine, Celestial",
	cutTriggered = false,
	unitName = "Unknown",
	liveTrait = "N/A",
	tok1x = "Unknown",
	tok5x = "Unknown",
	guiOpen = false,
	openCount = 0,
	lastOpenAt = 0,
	preOpenSnapshot = nil,
	armedEntity = nil,
	rollCountSinceArm = 0,
	lastRollClock = nil,
	lastCutLatencySec = nil,
	lastTraitEventClock = nil,
	lastTokenEventClock = nil,
	pendingConfirm = false,
	alerts = 0,
	pathStatus = "Checking...",
	verdict = "v1.0 Ready: Conditional logic & lifecycle auditor.",
	hypotheses = {
		H1_PreOpen_Open = "CONDITIONAL: Waiting pre-open/open stability check.",
		H2_InstantCut_Commit = "CONDITIONAL: Needs 0ms auto-cut + return cycle.",
		H3_S2C_Order_Sync = "CONDITIONAL: Waiting S2C_TRAIT & S2C_TOKEN pair.",
		H4_PostReturn_Clean = "CONDITIONAL: Waiting post-return audit.",
	},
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

local function persistStateNow()
	writeJsonSafe(STATE_FILE, {
		rollbackActive = state.rollbackActive,
		autoLoadOnTp = state.autoLoadOnTp,
		loadDelaySec = state.loadDelaySec,
		cutMode = state.cutMode,
		targetTraitsRaw = state.targetTraitsRaw,
		unitName = state.unitName,
		openCount = state.openCount,
		preOpenSnapshot = state.preOpenSnapshot,
		armedEntity = state.armedEntity,
		rollCountSinceArm = state.rollCountSinceArm,
		lastCutLatencySec = state.lastCutLatencySec,
		pendingConfirm = state.pendingConfirm,
		alerts = state.alerts,
		verdict = state.verdict,
		hypotheses = state.hypotheses,
	})
end

local function ensureRunnerFileSaved()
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

local function armAutoLoadQueue()
	if not state.autoLoadOnTp then
		return false, "AutoLoad OFF"
	end
	ensureRunnerFileSaved()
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

local function isDesiredTrait(traitName)
	local current = string.lower(tostring(traitName or ""))
	if current == "" or current == "n/a" or current == "no trait" then
		return false
	end
	for item in string.gmatch(tostring(state.targetTraitsRaw or ""), "[^,]+") do
		local cleaned = string.lower(string.match(item, "^%s*(.-)%s*$") or "")
		if cleaned ~= "" and string.find(current, cleaned, 1, true) then
			return true
		end
	end
	return false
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

local function scanPathsAndEntity()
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

	state.pathStatus = string.format(
		"TR:%s | Name:%s | Trait:%s | 1x:%s | 5x:%s",
		tr and "OK" or "NO",
		unitNameLbl and "OK" or "NO",
		traitLbl and "OK" or "NO",
		tok1xSlot and "OK" or "NO",
		tok5xSlot and "OK" or "NO"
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

local function evaluateH1(stageTag)
	local settled = state.guiOpen
		and state.unitName ~= "Unknown"
		and state.liveTrait ~= "N/A"
		and state.liveTrait ~= "No Trait"
		and state.tok1x ~= "Unknown"
		and state.tok5x ~= "Unknown"
	local rapidReopen = (state.openCount > 1) and ((os.clock() - state.lastOpenAt) < 1.5)

	if settled and not rapidReopen then
		state.hypotheses.H1_PreOpen_Open = string.format(
			"PASS [%s]: Open=%s (#%d), settled [%s | 1x:%s | 5x:%s].",
			stageTag, tostring(state.guiOpen), state.openCount, state.liveTrait, state.tok1x, state.tok5x
		)
		return true
	end

	local reason = {}
	if not state.guiOpen then reason[#reason + 1] = "closed" end
	if rapidReopen then reason[#reason + 1] = "rapid_reopen(<1.5s)" end
	if not settled then reason[#reason + 1] = "unsettled_fields" end

	state.hypotheses.H1_PreOpen_Open = string.format(
		"CONDITIONAL [%s]: %s.",
		stageTag, table.concat(reason, ",")
	)
	return false
end

local function evaluateH3Pair()
	if state.lastTraitEventClock and state.lastTokenEventClock then
		local deltaMs = math.abs(state.lastTokenEventClock - state.lastTraitEventClock) * 1000
		local orderStr = (state.lastTokenEventClock <= state.lastTraitEventClock) and "TOKEN_BEFORE_OR_WITH_TRAIT" or "TRAIT_BEFORE_TOKEN"
		state.hypotheses.H3_S2C_Order_Sync = string.format(
			"EVIDENCE: %s (dt=%.1fms).",
			orderStr, deltaMs
		)
	end
end

local function inspectEntityTransparency(stageTag)
	pcall(scanPathsAndEntity)
	local warnings = {}
	local h1Ok = evaluateH1(stageTag)

	if not state.guiOpen then
		warnings[#warnings + 1] = "TraitReroll closed/hidden"
	end
	if state.openCount > 1 and (os.clock() - state.lastOpenAt) < 1.5 then
		warnings[#warnings + 1] = "Rapid re-open (<1.5s)"
	end
	if state.unitName == "Unknown" or state.liveTrait == "N/A" or state.liveTrait == "No Trait" then
		warnings[#warnings + 1] = "Unit/Trait not settled"
	end
	if state.tok1x == "Unknown" then
		warnings[#warnings + 1] = "1x counter not read"
	end
	if state.tok5x == "Unknown" then
		warnings[#warnings + 1] = "5x counter not read"
	end
	if not state.rollbackActive and state.rollCountSinceArm > 0 then
		warnings[#warnings + 1] = "Rolls while Rollback OFF"
	end

	if #warnings > 0 then
		state.alerts += #warnings
		addLog("INSPECT_WARN", string.format("[%s] %s", stageTag, table.concat(warnings, " | ")))
		return false
	end

	addLog(
		"INSPECT_OK",
		string.format(
			"[%s] H1=%s | Open=%s (#%d) | Unit=%s | Trait=%s | 1x=%s | 5x=%s | Rolls=%d",
			stageTag,
			h1Ok and "PASS" or "COND",
			tostring(state.guiOpen),
			state.openCount,
			tostring(state.unitName),
			tostring(state.liveTrait),
			tostring(state.tok1x),
			tostring(state.tok5x),
			state.rollCountSinceArm
		)
	)
	return true
end

local function refreshUI()
	if destroyed or not ui.main then
		return
	end
	pcall(scanPathsAndEntity)
	pcall(function()
		ui.statusLabel.Text = string.format(
			"Auditor v1.0 | Active:%s | Mode:%s | Rolls:%d | Alerts:%d",
			state.rollbackActive and "ON" or "OFF",
			state.cutMode,
			state.rollCountSinceArm,
			state.alerts
		)

		local baseStr = "None"
		if state.armedEntity then
			baseStr = string.format(
				"%s | 1x:%s | 5x:%s | Open#%d",
				tostring(state.armedEntity.trait),
				tostring(state.armedEntity.tok1x),
				tostring(state.armedEntity.tok5x),
				tonumber(state.armedEntity.openCycle) or 0
			)
		end

		ui.boardBox.Text = table.concat({
			string.format("Unit: %s | Paths: %s", tostring(state.unitName), state.pathStatus),
			string.format("Now: [%s | 1x:%s | 5x:%s]  ||  Armed: [%s]", tostring(state.liveTrait), tostring(state.tok1x), tostring(state.tok5x), baseStr),
			string.format("%s | %s", state.verdict, state.hypotheses.H2_InstantCut_Commit),
		}, "\n")

		ui.activateBtn.Text = state.rollbackActive and "1. Rollback: ACTIVE" or "1. Activate Rollback"
		ui.activateBtn.BackgroundColor3 = state.rollbackActive and C.warn or C.accent
		ui.modeBtn.Text = "Mode: " .. state.cutMode
		ui.autoLoadBtn.Text = state.autoLoadOnTp and "Auto-Load: ON" or "Auto-Load: OFF"
		ui.autoLoadBtn.BackgroundColor3 = state.autoLoadOnTp and C.good or C.btn
		ui.delayBtn.Text = string.format("LoadWait:%ds", state.loadDelaySec)

		local hLines = {
			"--- CONDITIONAL LOGIC & LIFECYCLE MATRIX ---",
			"[H1 PreOpen/Open] " .. state.hypotheses.H1_PreOpen_Open,
			"[H2 InstantCut]   " .. state.hypotheses.H2_InstantCut_Commit,
			"[H3 S2C Sync]     " .. state.hypotheses.H3_S2C_Order_Sync,
			"[H4 PostReturn]   " .. state.hypotheses.H4_PostReturn_Clean,
			"--- RECENT LOGS ---",
		}
		for i = math.max(1, #state.logs - 10), #state.logs do
			hLines[#hLines + 1] = state.logs[i]
		end
		ui.logBox.Text = table.concat(hLines, "\n")
	end)
end

local function executeCutByStrategy(reasonTag)
	if state.cutTriggered then
		return
	end
	state.cutTriggered = true
	state.pendingConfirm = true

	if ui.targetBox then
		state.targetTraitsRaw = tostring(ui.targetBox.Text or state.targetTraitsRaw)
	end

	local sinceRoll = state.lastRollClock and (os.clock() - state.lastRollClock) or 0
	state.lastCutLatencySec = sinceRoll
	local _, infoQ = armAutoLoadQueue()
	addLog(
		"CUT_EXEC",
		string.format(
			"%s | Mode=%s | SinceRoll=%.3fs | Rolls=%d | Armed=[%s | 1x:%s | 5x:%s] -> Now=[%s | 1x:%s | 5x:%s] | %s",
			reasonTag,
			state.cutMode,
			sinceRoll,
			state.rollCountSinceArm,
			state.armedEntity and tostring(state.armedEntity.trait) or "N/A",
			state.armedEntity and tostring(state.armedEntity.tok1x) or "N/A",
			state.armedEntity and tostring(state.armedEntity.tok5x) or "N/A",
			tostring(state.liveTrait),
			tostring(state.tok1x),
			tostring(state.tok5x),
			infoQ
		)
	)
	persistStateNow()
	refreshUI()

	local lp = Players and Players.LocalPlayer
	if state.cutMode == "AUTO_KICK" then
		if lp then
			pcall(function()
				lp:Kick("LogicAuditor v1.0 AUTO_KICK")
			end)
		end
	elseif state.cutMode == "AUTO_TP" then
		if TeleportService and lp then
			pcall(function()
				TeleportService:Teleport(game.PlaceId, lp)
			end)
		end
	elseif state.cutMode == "DOUBLE_TP_RACE" then
		if TeleportService and lp then
			pcall(function()
				TeleportService:Teleport(game.PlaceId, lp)
			end)
			task.delay(0.05, function()
				pcall(function()
					TeleportService:Teleport(game.PlaceId, lp)
				end)
			end)
		end
	else
		if TeleportService and lp then
			pcall(function()
				TeleportService:Teleport(game.PlaceId, lp)
			end)
		end
	end
end

local function toggleActivateRollback()
	pcall(scanPathsAndEntity)
	if ui.targetBox then
		state.targetTraitsRaw = tostring(ui.targetBox.Text or state.targetTraitsRaw)
	end
	if not state.rollbackActive then
		state.rollbackActive = true
		state.cutTriggered = false
		state.pendingConfirm = false
		state.rollCountSinceArm = 0
		state.lastRollClock = nil
		state.lastCutLatencySec = nil
		state.armedEntity = {
			unitName = tostring(state.unitName),
			trait = tostring(state.liveTrait),
			tok1x = tostring(state.tok1x),
			tok5x = tostring(state.tok5x),
			openCycle = state.openCount,
			armedAt = os.time(),
		}
		local okQ, infoQ = armAutoLoadQueue()
		state.verdict = string.format(
			"ACTIVE [%s] (%s): Armed=[%s | 1x:%s | 5x:%s].",
			state.cutMode,
			infoQ,
			state.armedEntity.trait,
			state.armedEntity.tok1x,
			state.armedEntity.tok5x
		)
		addLog("ACTIVATE", state.verdict .. " | queued=" .. tostring(okQ))
		inspectEntityTransparency("ON_ACTIVATE")
		persistStateNow()
	else
		state.rollbackActive = false
		state.cutTriggered = false
		state.pendingConfirm = false
		state.verdict = "Rollback deactivated."
		addLog("DEACTIVATE", state.verdict)
		persistStateNow()
	end
	refreshUI()
end

local function confirmRollbackNow()
	inspectEntityTransparency("PRE_CONFIRM")
	if not state.armedEntity then
		state.armedEntity = {
			unitName = tostring(state.unitName),
			trait = tostring(state.liveTrait),
			tok1x = tostring(state.tok1x),
			tok5x = tostring(state.tok5x),
			openCycle = state.openCount,
			armedAt = os.time(),
		}
	end
	executeCutByStrategy("MANUAL_CONFIRM")
end

local function handlePostRollEvent(sourceTag)
	pcall(scanPathsAndEntity)
	evaluateH3Pair()
	addLog(
		"ROLL_DELTA",
		string.format(
			"[%s] #%d | Active=%s | Trait=%q | 1x=%s | 5x=%s",
			sourceTag,
			state.rollCountSinceArm,
			tostring(state.rollbackActive),
			state.liveTrait,
			state.tok1x,
			state.tok5x
		)
	)
	refreshUI()

	if not state.rollbackActive or state.cutMode == "MANUAL_CONFIRM" or state.cutTriggered then
		return
	end

	if isDesiredTrait(state.liveTrait) then
		state.rollbackActive = false
		state.verdict = string.format("KEPT DESIRED TRAIT [%s].", tostring(state.liveTrait))
		addLog("TARGET_KEPT", state.verdict)
		persistStateNow()
		refreshUI()
		return
	end

	executeCutByStrategy("AUTO_ON_" .. sourceTag)
end

local function evaluateReturnVerdict()
	pcall(scanPathsAndEntity)
	if not state.armedEntity then
		return
	end
	local preTrait = tostring(state.armedEntity.trait)
	local nowTrait = tostring(state.liveTrait)
	local pre1x = tostring(state.armedEntity.tok1x)
	local now1x = tostring(state.tok1x)
	local pre5x = tostring(state.armedEntity.tok5x)
	local now5x = tostring(state.tok5x)

	local traitSame = (preTrait == nowTrait)
	local t1Same = (pre1x == "Unknown") or (pre1x == now1x)
	local t5Same = (pre5x == "Unknown") or (pre5x == now5x)

	if traitSame and t1Same and t5Same then
		state.verdict = string.format("RETURN VERDICT: RESTORED_ON_RETURN [%s | 1x:%s | 5x:%s]", preTrait, pre1x, pre5x)
		state.hypotheses.H2_InstantCut_Commit = string.format("PASS_ROLLBACK (%s, lat=%.3fs)", state.cutMode, tonumber(state.lastCutLatencySec) or 0)
	else
		state.verdict = string.format(
			"RETURN VERDICT: SERVER_COMMITTED_ON_RETURN [Now:%s | 1x:%s | 5x:%s] (Armed:%s | 1x:%s | 5x:%s)",
			nowTrait, now1x, now5x, preTrait, pre1x, pre5x
		)
		state.hypotheses.H2_InstantCut_Commit = string.format("FAIL_ROLLBACK / HARD_COMMIT (%s, lat=%.3fs)", state.cutMode, tonumber(state.lastCutLatencySec) or 0)
	end

	state.pendingConfirm = false
	state.rollbackActive = false
	state.cutTriggered = false
	state.rollCountSinceArm = 0
	state.lastRollClock = nil

	addLog("RETURN_VERDICT", state.verdict)
	local cleanOk = inspectEntityTransparency("POST_RETURN")
	state.hypotheses.H4_PostReturn_Clean = (cleanOk and state.alerts == 0)
		and "PASS: Rolls reset to 0, Alerts=0 after return."
		or string.format("CONDITIONAL: Alerts=%d after return.", state.alerts)
	persistStateNow()
end

local function bindWatchers()
	if ReplicatedStorage then
		local ep = ReplicatedStorage:FindFirstChild("endpoints")
		local s2c = ep and ep:FindFirstChild("server_to_client")
		if s2c then
			local tokEv = s2c:FindFirstChild("token_trait_reroll_amount_changed")
			if tokEv and tokEv:IsA("RemoteEvent") then
				trackConn(tokEv.OnClientEvent:Connect(function(amount)
					if destroyed then
						return
					end
					state.lastTokenEventClock = os.clock()
					evaluateH3Pair()
					task.defer(function()
						task.wait(0.02)
						pcall(scanPathsAndEntity)
						addLog("S2C_TOKEN", string.format("Ev=%s | 1x=%s | 5x=%s", tostring(amount), tostring(state.tok1x), tostring(state.tok5x)))
						refreshUI()
					end)
				end))
			end

			local traitEv = s2c:FindFirstChild("unit_traits_changed")
			if traitEv and traitEv:IsA("RemoteEvent") then
				trackConn(traitEv.OnClientEvent:Connect(function()
					if destroyed then
						return
					end
					state.lastTraitEventClock = os.clock()
					state.rollCountSinceArm += 1
					state.lastRollClock = state.lastTraitEventClock
					handlePostRollEvent("S2C_TRAIT")
				end))
			end
		end
	end

	local lp = Players and Players.LocalPlayer
	local pg = lp and lp:FindFirstChildOfClass("PlayerGui")
	local tr = pg and pg:FindFirstChild("TraitReroll")
	if tr then
		if tr:IsA("ScreenGui") then
			trackConn(tr:GetPropertyChangedSignal("Enabled"):Connect(function()
				if destroyed then
					return
				end
				state.guiOpen = tr.Enabled
				if not tr.Enabled then
					pcall(scanPathsAndEntity)
					state.preOpenSnapshot = {
						unitName = state.unitName,
						trait = state.liveTrait,
						tok1x = state.tok1x,
						tok5x = state.tok5x,
						closedAt = os.clock(),
					}
					addLog("PRE_OPEN_SNAP", string.format("Closed | Unit=%s | Trait=%s | 1x=%s | 5x=%s", state.unitName, state.liveTrait, state.tok1x, state.tok5x))
				else
					state.openCount += 1
					state.lastOpenAt = os.clock()
					task.defer(function()
						task.wait(0.1)
						pcall(scanPathsAndEntity)
						evaluateH1("ON_OPEN")
						addLog("OPEN_ENTITY", string.format("Open#%d | Unit=%s | Trait=%s | 1x=%s | 5x=%s", state.openCount, state.unitName, state.liveTrait, state.tok1x, state.tok5x))
						refreshUI()
					end)
				end
				refreshUI()
			end))
		end

		local function watchObj(obj)
			if obj:IsA("TextLabel") and (obj.Name == "CurrentTraitText" or obj.Name == "name" or string.find(string.lower(obj.Name), "amount")) then
				trackConn(obj:GetPropertyChangedSignal("Text"):Connect(function()
					if destroyed then
						return
					end
					pcall(scanPathsAndEntity)
					refreshUI()
				end))
			end
		end
		for _, d in ipairs(tr:GetDescendants()) do
			watchObj(d)
		end
		trackConn(tr.DescendantAdded:Connect(function(d)
			watchObj(d)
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
	ui.main.Size = UDim2.new(0, 650, 0, 505)
	ui.main.Position = UDim2.new(0.5, -325, 0.5, -252)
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
	title.Text = "LOGIC & LIFECYCLE AUDITOR v1.0 (CONDITIONAL MATRIX)"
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

	ui.activateBtn = makeBtn("1. Activate Rollback", 12, 146, 158, C.accent)
	ui.confirmBtn = makeBtn("2. Confirm Cut", 176, 146, 132, C.danger)
	ui.modeBtn = makeBtn("Mode: AUTO_KICK", 314, 146, 168, C.btn)
	ui.autoLoadBtn = makeBtn("Auto-Load: ON", 488, 146, 150, C.good)

	ui.targetBox = Instance.new("TextBox")
	ui.targetBox.Size = UDim2.new(0, 300, 0, 28)
	ui.targetBox.Position = UDim2.new(0, 12, 0, 180)
	ui.targetBox.BackgroundColor3 = C.panel
	ui.targetBox.BorderSizePixel = 0
	ui.targetBox.TextColor3 = C.text
	ui.targetBox.Font = Enum.Font.Code
	ui.targetBox.TextSize = 11
	ui.targetBox.TextXAlignment = Enum.TextXAlignment.Left
	ui.targetBox.ClearTextOnFocus = false
	ui.targetBox.Text = state.targetTraitsRaw
	ui.targetBox.Parent = ui.main
	Instance.new("UICorner", ui.targetBox).CornerRadius = UDim.new(0, 5)
	local pTarget = Instance.new("UIPadding", ui.targetBox)
	pTarget.PaddingLeft = UDim.new(0, 6)

	ui.delayBtn = makeBtn("LoadWait:3s", 318, 180, 108, C.btn)
	ui.inspectBtn = makeBtn("Inspect", 432, 180, 84, C.btn)
	ui.copyBtn = makeBtn("Copy Audit Report", 522, 180, 116, C.btn)

	ui.logBox = Instance.new("TextBox")
	ui.logBox.Size = UDim2.new(1, -24, 0, 278)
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
	bindSafeClick(ui.activateBtn, toggleActivateRollback)
	bindSafeClick(ui.confirmBtn, confirmRollbackNow)
	bindSafeClick(ui.inspectBtn, function()
		inspectEntityTransparency("MANUAL_INSPECT")
		refreshUI()
	end)

	trackConn(ui.targetBox.FocusLost:Connect(function()
		state.targetTraitsRaw = tostring(ui.targetBox.Text or "")
		addLog("CONFIG", "Target traits -> " .. state.targetTraitsRaw)
		persistStateNow()
		refreshUI()
	end))

	bindSafeClick(ui.modeBtn, function()
		local idx = 1
		for i, m in ipairs(CUT_MODES) do
			if m == state.cutMode then
				idx = (i % #CUT_MODES) + 1
				break
			end
		end
		state.cutMode = CUT_MODES[idx]
		addLog("CONFIG", "Cut mode -> " .. state.cutMode)
		persistStateNow()
		refreshUI()
	end)

	bindSafeClick(ui.autoLoadBtn, function()
		state.autoLoadOnTp = not state.autoLoadOnTp
		local okQ, infoQ = armAutoLoadQueue()
		addLog("AUTOLOAD", string.format("Auto-Load=%s (%s, ok=%s)", tostring(state.autoLoadOnTp), infoQ, tostring(okQ)))
		persistStateNow()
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
		local _, infoQ = armAutoLoadQueue()
		addLog("CONFIG", string.format("Post-TP wait -> %ds (%s)", state.loadDelaySec, infoQ))
		persistStateNow()
		refreshUI()
	end)

	bindSafeClick(ui.copyBtn, function()
		pcall(scanPathsAndEntity)
		local diskLog = readTextSafe(LOG_FILE) or table.concat(state.logs, "\n")
		local header = {
			"=== LOGIC & LIFECYCLE AUDITOR v1.0 REPORT ===",
			ui.statusLabel.Text,
			ui.boardBox.Text,
			"[H1 PreOpen/Open] " .. state.hypotheses.H1_PreOpen_Open,
			"[H2 InstantCut]   " .. state.hypotheses.H2_InstantCut_Commit,
			"[H3 S2C Sync]     " .. state.hypotheses.H3_S2C_Order_Sync,
			"[H4 PostReturn]   " .. state.hypotheses.H4_PostReturn_Clean,
			"--- LOGS ---",
		}
		local full = table.concat(header, "\n") .. "\n" .. diskLog
		local ok = setClipboardSafe(full)
		addLog("EXPORT", ok and "Copied audit report to clipboard." or "Clipboard unavailable.")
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
	local savedRunner = ensureRunnerFileSaved()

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
	pcall(scanPathsAndEntity)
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
		if type(saved.cutMode) == "string" then
			state.cutMode = saved.cutMode
		end
		if type(saved.targetTraitsRaw) == "string" then
			state.targetTraitsRaw = saved.targetTraitsRaw
			if ui.targetBox then
				ui.targetBox.Text = state.targetTraitsRaw
			end
		end
		if tonumber(saved.alerts) then
			state.alerts = tonumber(saved.alerts)
		end
		if tonumber(saved.rollCountSinceArm) then
			state.rollCountSinceArm = tonumber(saved.rollCountSinceArm)
		end
		if tonumber(saved.lastCutLatencySec) then
			state.lastCutLatencySec = tonumber(saved.lastCutLatencySec)
		end
		if type(saved.preOpenSnapshot) == "table" then
			state.preOpenSnapshot = saved.preOpenSnapshot
		end
		if type(saved.armedEntity) == "table" then
			state.armedEntity = saved.armedEntity
		end
		if type(saved.hypotheses) == "table" then
			for k, v in pairs(saved.hypotheses) do
				if type(v) == "string" then
					state.hypotheses[k] = v
				end
			end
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

	local okQ, infoQ = armAutoLoadQueue()
	addLog("BOOT", string.format("Auditor v1.0 started | runner=%s | %s (ok=%s)", tostring(savedRunner), infoQ, tostring(okQ)))

	if type(saved) == "table" and saved.pendingConfirm then
		evaluateReturnVerdict()
	else
		inspectEntityTransparency("ON_BOOT")
		persistStateNow()
	end

	refreshUI()
end)
