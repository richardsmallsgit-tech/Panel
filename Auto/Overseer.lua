local httpservice = cloneref and cloneref(game:GetService("HttpService")) or game:GetService("HttpService")
local function _base64_encode(data)
	if type(base64_encode) == "function" then
		return base64_encode(data)
	end
	local b = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	return (
		(data:gsub(".", function(x)
			local r, byte = "", x:byte()
			for i = 8, 1, -1 do
				r = r .. (byte % 2 ^ i - byte % 2 ^ (i - 1) > 0 and "1" or "0")
			end
			return r
		end) .. "0000"):gsub("%d%d%d?%d?%d?%d?", function(x)
			if #x < 6 then
				return ""
			end
			local c = 0
			for i = 1, 6 do
				c = c + (x:sub(i, i) == "1" and 2 ^ (6 - i) or 0)
			end
			return b:sub(c + 1, c + 1)
		end) .. ({ "", "==", "=" })[#data % 3 + 1]
	)
end
local _lastDecompileRequest = 0
local function _apiDecompile(scr)
	assert(type(getscriptbytecode) == "function", "exploit does not support getscriptbytecode.")
	assert(type(scr) == "userdata" or typeof(scr) == "Instance", "invalid script instance")
	local ok, bytecode = pcall(getscriptbytecode, scr)
	if not ok then
		return "-- failed to read script bytecode\n--[[\n" .. tostring(bytecode) .. "\n--]]"
	end
	if type(bytecode) ~= "string" or bytecode == "" then
		return "-- failed to read script bytecode\n--[[\nempty bytecode\n--]]"
	end
	local elapsed = os.clock() - _lastDecompileRequest
	if elapsed < 0.04 then
		task.wait(0.04 - elapsed)
	end
	local env = getgenv and getgenv() or _G
	local req = env.request or env.http_request
	if not req and syn and type(syn.request) == "function" then
		req = syn.request
	end
	if type(req) ~= "function" then
		return "-- api request error\n--[[\nrequest/http_request is not available in this executor\n--]]"
	end
	local okReq, res = pcall(req, {
		Url = "https://api.lua.expert/decompile",
		Method = "POST",
		Headers = {
			["content-type"] = "application/json",
		},
		Body = httpservice:JSONEncode({
			script = _base64_encode(bytecode),
		}),
	})
	_lastDecompileRequest = os.clock()
	if not okReq or not res then
		return "-- api request error\n--[[\n" .. tostring(res or "request failed") .. "\n--]]"
	end
	if res.StatusCode ~= 200 then
		return "-- api request error\n--[[\n" .. tostring(res.Body or "no response") .. "\n--]]"
	end
	return tostring(res.Body or "")
end
getgenv().decompile = _apiDecompile
local CoreGui = game:GetService("CoreGui")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
if not _G.Modules then
	_G.Modules = {}
end
local Modules = _G.Modules
Modules.TI = {
	State = {
		CurrentTable = nil,
		PathStack = {},
		VisitedTables = {},
		ModuleList = {},
		ActivePatches = {},
		FreezeList = {},
		SelectedPatches = {},
		PatchGroups = { Default = { Name = "Default", Patches = {} } },
		CurrentPatchProject = nil,
		RootScriptPath = nil,
		RootScriptClass = nil,
		RootScriptName = nil,
		LSMode = false,
		SelectedLocalScript = nil,
		LSClosures = {},
		LSConnections = {},
		UI = nil,
		MetatableChain = {},
		SelectedModule = nil,
		ModuleSeen = {},
		GCModuleCount = 0,
		ViewerWrap = false,
		ScriptDrafts = setmetatable({}, { __mode = "k" }),
		ScriptOriginals = setmetatable({}, { __mode = "k" }),
		PendingScriptRun = nil,
		ScriptEditorMode = false,
		ScriptEditorTarget = nil,
		ActiveLocalScriptRun = nil,
		ExperimentUndo = {},
		ExperimentRedo = {},
	},
	Config = {
		BG_LIGHT = Color3.fromRGB(42, 28, 32),
		BG_PANEL = Color3.fromRGB(17, 15, 18),
		BG_DARK = Color3.fromRGB(10, 9, 12),
		BG_WHITE = Color3.fromRGB(23, 20, 24),
		BORDER_DARK = Color3.fromRGB(55, 31, 38),
		BORDER_LIGHT = Color3.fromRGB(92, 42, 52),
		TEXT_BLACK = Color3.fromRGB(238, 232, 235),
		TEXT_GRAY = Color3.fromRGB(145, 125, 132),
		ACCENT = Color3.fromRGB(178, 24, 55),
		HIGHLIGHT = Color3.fromRGB(235, 72, 102),
		FROZEN_RED = Color3.fromRGB(239, 68, 68),
		SUCCESS_GREEN = Color3.fromRGB(34, 197, 94),
		WARNING_ORANGE = Color3.fromRGB(251, 191, 36),
		ROW_HEIGHT = 24,
	},
}
local TI = Modules.TI
local QUICK_NAV_SERVICES = {
	"Workspace",
	"Players",
	"Lighting",
	"ReplicatedFirst",
	"ReplicatedStorage",
	"StarterGui",
	"StarterPack",
	"StarterPlayer",
	"Teams",
	"SoundService",
                  "CoreGui",
}
local SCRIPT_CLASSES = { Script = true, LocalScript = true, ModuleScript = true }
local REMOTE_CLASSES = { RemoteEvent = true, RemoteFunction = true, BindableEvent = true, BindableFunction = true }
local ClassFire =
	{ RemoteEvent = "FireServer", RemoteFunction = "InvokeServer", BindableEvent = "Fire", BindableFunction = "Invoke" }
local remote_blocklist = {}
local treeRoot = game
local expanded = { [game] = true }
local selected = nil
local rows = {}
local rowFrames = {}
local scrollOffset = 0
local filterText = ""
local ctxMenu = nil
local refreshProps
local function hasChildren(inst)
	local ok, ch = pcall(inst.GetChildren, inst)
	return ok and #ch > 0
end
local function closeCtx()
	if ctxMenu then
		ctxMenu:Destroy()
		ctxMenu = nil
	end
end
local function buildPath(inst)
	if typeof(inst) ~= "Instance" then
		return "nil"
	end
	if inst == game then
		return "game"
	end
	local chain, cur = {}, inst
	while cur and cur ~= game do
		table.insert(chain, 1, cur)
		cur = cur.Parent
	end
	if cur ~= game then
		return string.format("Instance.new(%q) -- unparented", inst.ClassName)
	end
	local first = chain[1]
	local path = string.format("game:GetService(%q)", first.Name)
	for i = 2, #chain do
		local name = chain[i].Name
		if name:match("^[%a_][%w_]*$") then
			path = path .. "." .. name
		else
			path = path .. "[" .. string.format("%q", name) .. "]"
		end
	end
	return path
end
local FunctionEditor = {}
FunctionEditor.__index = FunctionEditor
local _FE_CONFIG = {
	EDITOR_WIDTH = 500,
	EDITOR_HEIGHT = 300,
	SYNTAX_CHECK_DELAY = 0.5,
	MAX_EDIT_HISTORY = 20,
	COLORS = {
		EDITOR_BG = Color3.fromRGB(40, 40, 40),
		EDITOR_BORDER = Color3.fromRGB(60, 60, 60),
		EDITOR_TEXT = Color3.fromRGB(220, 220, 220),
		VALID = Color3.fromRGB(76, 175, 80),
		INVALID = Color3.fromRGB(244, 67, 54),
		WARNING = Color3.fromRGB(255, 193, 7),
		MODIFIED = Color3.fromRGB(33, 150, 243),
	},
}
function FunctionEditor.new()
	local self = setmetatable({}, FunctionEditor)
	self.History = {}
	self.EditSessions = {}
	return self
end
local function _fe_serializeUserdata(v)
	local ok, tn = pcall(typeof, v)
	if not ok then
		return string.format("error(%q)", "Couldn't read this userdata's type")
	end
	if tn == "Vector3" then
		return string.format("Vector3.new(%.9g, %.9g, %.9g)", v.X, v.Y, v.Z)
	elseif tn == "Vector2" then
		return string.format("Vector2.new(%.9g, %.9g)", v.X, v.Y)
	elseif tn == "Color3" then
		return string.format("Color3.new(%.9g, %.9g, %.9g)", v.R, v.G, v.B)
	elseif tn == "UDim2" then
		return string.format("UDim2.new(%.9g, %d, %.9g, %d)", v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset)
	elseif tn == "UDim" then
		return string.format("UDim.new(%.9g, %d)", v.Scale, v.Offset)
	elseif tn == "BrickColor" then
		return string.format("BrickColor.new(%s)", string.format("%q", v.Name))
	elseif tn == "EnumItem" then
		local okE, enumTypeStr = pcall(tostring, v.EnumType)
		if okE then
			return enumTypeStr .. "." .. v.Name
		end
		return string.format("error(%q)", "Couldn't read this EnumItem's type")
	elseif tn == "CFrame" then
		local okC, c = pcall(function()
			return { v:GetComponents() }
		end)
		if okC and #c == 12 then
			local parts = {}
			for i = 1, 12 do
				parts[i] = string.format("%.9g", c[i])
			end
			return "CFrame.new(" .. table.concat(parts, ", ") .. ")"
		end
		return string.format("error(%q)", "Couldn't read this CFrame's components")
	elseif tn == "Instance" then
		local okC, className = pcall(function()
			return v.ClassName
		end)
		return string.format(
			"error(%s)",
			string.format(
				"%q",
				"Instances can't be reconstructed from text"
					.. (okC and (" (" .. className .. ")") or "")
					.. " - use Dive to browse it instead"
			)
		)
	else
		return nil
	end
end
local function _fe_serialize(v, seen)
	local t = type(v)
	if t == "string" then
		return string.format("%q", v)
	elseif t == "number" then
		return tostring(v)
	elseif t == "boolean" then
		return tostring(v)
	elseif t == "table" then
		seen = seen or {}
		if seen[v] then
			return "--[[ <cycle> ]] {}"
		end
		seen[v] = true
		local parts = {}
		local ok = pcall(function()
			for k, val in pairs(v) do
				table.insert(
					parts,
					string.format(
						"[%s] = %s",
						(type(k) == "string") and string.format("%q", k) or tostring(k),
						_fe_serialize(val, seen)
					)
				)
			end
		end)
		seen[v] = nil
		if not ok then
			return "--[[ <protected table> ]] {}"
		end
		return "{ " .. table.concat(parts, ", ") .. " }"
	elseif t == "function" then
		return "function(...)\n\treturn true\nend"
	elseif t == "userdata" then
		return _fe_serializeUserdata(v)
	else
		return "-- [non-editable type]"
	end
end
local _load = (typeof(load) == "function" and load)
	or (typeof(loadstring) == "function" and loadstring)
	or error("Neither load() nor loadstring() is available in this environment")
local function _fe_deserialize(code)
	local chunk, err = _load("return " .. code)
	if not chunk then
		return nil, "Syntax error: " .. tostring(err)
	end
	local ok, result = pcall(chunk)
	if not ok then
		return nil, "Runtime error: " .. tostring(result)
	end
	return result, nil
end
local function _fe_validateExpr(code)
	local chunk, err = _load("return " .. code)
	if not chunk then
		return false, "Invalid expression: " .. tostring(err)
	end
	return true, "Valid expression"
end
function FunctionEditor:CreateEditSession(tableRef, keyName, originalValue)
	local sessionId = "edit_" .. tostring(os.clock()):gsub("%.", "_")
	local serialized = _fe_serialize(originalValue)
	local rawType = type(originalValue)
	local displayType = rawType
	local userdataType = nil
	local needsUserdataExpression = false
	if rawType == "userdata" then
		local okT, tn = pcall(typeof, originalValue)
		if okT then
			userdataType = tn
			displayType = tn
		end
		if serialized == nil then
			needsUserdataExpression = true
			serialized = ""
		end
	end
	local session = {
		Id = sessionId,
		TableRef = tableRef,
		KeyName = keyName,
		OriginalValue = originalValue,
		OriginalType = rawType,
		DisplayType = displayType,
		OriginalSerialized = serialized,
		CurrentCode = serialized,
		IsModified = false,
		ValidationStatus = needsUserdataExpression and "needs_expression" or "valid",
		ValidationMessage = needsUserdataExpression and ("Enter an expression returning " .. tostring(
			userdataType or "userdata"
		)) or "Valid expression",
		UserdataType = userdataType,
		NeedsUserdataExpression = needsUserdataExpression,
	}
	self.EditSessions[sessionId] = session
	return sessionId, session
end
function FunctionEditor:UpdateEditSession(sessionId, newCode)
	local session = self.EditSessions[sessionId]
	if not session then
		return false
	end
	session.CurrentCode = newCode
	session.IsModified = (newCode ~= session.OriginalSerialized)
	if session.OriginalType == "userdata" and newCode:match("^%s*$") then
		session.ValidationStatus = "needs_expression"
		session.ValidationMessage = "Enter an expression returning " .. tostring(session.UserdataType or "userdata")
		return true, session
	end
	local isValid, msg = _fe_validateExpr(newCode)
	session.ValidationStatus = isValid and "valid" or "invalid"
	session.ValidationMessage = msg
	return true, session
end
function FunctionEditor:CommitEditSession(sessionId, TI_ref, freeze)
	local session = self.EditSessions[sessionId]
	if not session then
		return false, "Session not found"
	end
	if session.OriginalType == "userdata" and session.CurrentCode:match("^%s*$") then
		return false, "Enter an expression for the userdata value first"
	end
	local newValue, err = _fe_deserialize(session.CurrentCode)
	if err then
		return false, err
	end
	if session.OriginalType == "userdata" then
		if type(newValue) ~= "userdata" then
			return false, "Expression returned " .. type(newValue) .. ", expected userdata"
		end
		if session.UserdataType and type(typeof) == "function" then
			local okT, newType = pcall(typeof, newValue)
			if okT and newType ~= session.UserdataType then
				return false,
					"Wrong userdata type: expected " .. tostring(session.UserdataType) .. ", got " .. tostring(newType)
			end
		end
	end
	if TI_ref and TI_ref.CreatePatch then
		local patchId = TI_ref:CreatePatch(session.TableRef, session.KeyName, newValue, freeze or false)
		if not patchId then
			return false, "Patch failed (table may be protected)"
		end
	else
		session.TableRef[session.KeyName] = newValue
	end
	table.insert(self.History, {
		SessionId = sessionId,
		TableRef = session.TableRef,
		KeyName = session.KeyName,
		OldValue = session.OriginalValue,
		NewValue = newValue,
	})
	if #self.History > _FE_CONFIG.MAX_EDIT_HISTORY then
		table.remove(self.History, 1)
	end
	session.IsModified = false
	return true, "Changes applied"
end
function FunctionEditor:UndoLastEdit()
	if #self.History == 0 then
		return false, "No edits to undo"
	end
	local edit = table.remove(self.History)
	edit.TableRef[edit.KeyName] = edit.OldValue
	return true, "Edit undone: " .. tostring(edit.KeyName)
end
function FunctionEditor:CreateEditPanel(parent, sessionId, session, showNotificationFn, TI_ref)
	local C = _FE_CONFIG.COLORS
	local editorFrame = Instance.new("Frame", parent)
	editorFrame.Name = "FunctionEditor_" .. sessionId
	editorFrame.Size = UDim2.fromOffset(_FE_CONFIG.EDITOR_WIDTH, _FE_CONFIG.EDITOR_HEIGHT)
	editorFrame.Position = UDim2.new(0.5, -_FE_CONFIG.EDITOR_WIDTH / 2, 0.5, -_FE_CONFIG.EDITOR_HEIGHT / 2)
	editorFrame.BackgroundColor3 = C.EDITOR_BG
	editorFrame.BorderSizePixel = 2
	editorFrame.ZIndex = 200
	editorFrame.ClipsDescendants = false
	local header = Instance.new("Frame", editorFrame)
	header.Size = UDim2.new(1, 0, 0, 24)
	header.BackgroundColor3 = C.EDITOR_BORDER
	header.BorderSizePixel = 0
	header.ZIndex = 201
	local titleLbl = Instance.new("TextLabel", header)
	titleLbl.Size = UDim2.new(1, -26, 1, 0)
	titleLbl.Position = UDim2.fromOffset(4, 0)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Text = "✎ Edit  [" .. session.KeyName .. " : " .. (session.DisplayType or session.OriginalType) .. "]"
	titleLbl.TextColor3 = C.EDITOR_TEXT
	titleLbl.Font = Enum.Font.GothamBold
	titleLbl.TextSize = 11
	titleLbl.TextXAlignment = Enum.TextXAlignment.Left
	titleLbl.ZIndex = 202
	local closeBtn = Instance.new("TextButton", header)
	closeBtn.Size = UDim2.fromOffset(20, 20)
	closeBtn.Position = UDim2.new(1, -22, 0, 2)
	closeBtn.BackgroundColor3 = C.INVALID
	closeBtn.TextColor3 = Color3.new(1, 1, 1)
	closeBtn.Font = Enum.Font.GothamBold
	closeBtn.TextSize = 12
	closeBtn.Text = "×"
	closeBtn.BorderSizePixel = 0
	closeBtn.ZIndex = 202
	local dragging, dragStart, panelStart = false, nil, nil
	header.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			dragStart = i.Position
			panelStart = editorFrame.Position
		end
	end)
	game:GetService("UserInputService").InputChanged:Connect(function(i)
		if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then
			local d = i.Position - dragStart
			editorFrame.Position =
				UDim2.new(panelStart.X.Scale, panelStart.X.Offset + d.X, panelStart.Y.Scale, panelStart.Y.Offset + d.Y)
		end
	end)
	game:GetService("UserInputService").InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = false
		end
	end)
	local textBox = Instance.new("TextBox", editorFrame)
	textBox.Name = "CodeInput"
	textBox.Size = UDim2.new(1, -8, 0, 180)
	textBox.Position = UDim2.fromOffset(4, 28)
	textBox.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
	textBox.TextColor3 = C.EDITOR_TEXT
	textBox.Font = Enum.Font.Code
	textBox.TextSize = 10
	textBox.ClearTextOnFocus = false
	textBox.TextWrapped = true
	textBox.MultiLine = true
	textBox.Text = session.CurrentCode
	if session.OriginalType == "userdata" and session.NeedsUserdataExpression then
		textBox.PlaceholderText = "Enter an expression returning " .. tostring(session.UserdataType or "userdata")
		textBox.PlaceholderColor3 = Color3.fromRGB(130, 130, 145)
	end
	textBox.TextXAlignment = Enum.TextXAlignment.Left
	textBox.TextYAlignment = Enum.TextYAlignment.Top
	textBox.ZIndex = 201
	local statusLbl = Instance.new("TextLabel", editorFrame)
	statusLbl.Size = UDim2.new(1, -8, 0, 18)
	statusLbl.Position = UDim2.fromOffset(4, 212)
	statusLbl.BackgroundTransparency = 1
	statusLbl.TextColor3 = C.VALID
	statusLbl.Font = Enum.Font.Code
	statusLbl.TextSize = 9
	statusLbl.TextXAlignment = Enum.TextXAlignment.Left
	statusLbl.Text = session.ValidationMessage
	statusLbl.ZIndex = 201
	local validTimer = nil
	textBox.Changed:Connect(function(prop)
		if prop == "Text" then
			if validTimer then
				task.cancel(validTimer)
			end
			validTimer = task.delay(_FE_CONFIG.SYNTAX_CHECK_DELAY, function()
				self:UpdateEditSession(sessionId, textBox.Text)
				local s = self.EditSessions[sessionId]
				if s then
					statusLbl.Text = s.ValidationMessage
					statusLbl.TextColor3 = (s.ValidationStatus == "valid") and C.VALID or C.INVALID
				end
			end)
		end
	end)
	local btnRow = Instance.new("Frame", editorFrame)
	btnRow.Size = UDim2.new(1, 0, 0, 32)
	btnRow.Position = UDim2.new(0, 0, 1, -32)
	btnRow.BackgroundColor3 = C.EDITOR_BORDER
	btnRow.BorderSizePixel = 0
	btnRow.ZIndex = 201
	local function makeBtn(text, xOff, w, bgCol, cb)
		local b = Instance.new("TextButton", btnRow)
		b.Size = UDim2.fromOffset(w, 24)
		b.Position = UDim2.fromOffset(xOff, 4)
		b.BackgroundColor3 = bgCol
		b.TextColor3 = Color3.new(1, 1, 1)
		b.Font = Enum.Font.GothamBold
		b.TextSize = 10
		b.Text = text
		b.BorderSizePixel = 0
		b.ZIndex = 202
		b.MouseButton1Click:Connect(cb)
		return b
	end
	local function doCommit(freeze)
		local ok, msg = self:CommitEditSession(sessionId, TI_ref, freeze)
		if ok then
			statusLbl.Text = freeze and "✓ Applied & Frozen!" or "✓ Applied!"
			statusLbl.TextColor3 = C.VALID
			if showNotificationFn then
				showNotificationFn((freeze and "Frozen: " or "Edited: ") .. tostring(session.KeyName), "success")
			end
			task.wait(1)
			editorFrame:Destroy()
			if TI_ref then
				TI_ref:RefreshInspector()
			end
		else
			statusLbl.Text = "✗ " .. msg
			statusLbl.TextColor3 = C.INVALID
		end
	end
	makeBtn("✓ Apply", 4, 100, C.VALID, function()
		doCommit(false)
	end)
	makeBtn("✗ Cancel", 108, 100, C.INVALID, function()
		editorFrame:Destroy()
	end)
	makeBtn("↶ Undo", 212, 80, C.WARNING, function()
		local ok, msg = self:UndoLastEdit()
		statusLbl.Text = ok and ("✓ " .. msg) or ("✗ " .. msg)
		statusLbl.TextColor3 = ok and C.WARNING or C.INVALID
		if ok and showNotificationFn then
			showNotificationFn(msg, "success")
		end
		if ok and TI_ref then
			TI_ref:RefreshInspector()
		end
	end)
	makeBtn("Freeze", 296, 88, Color3.fromRGB(33, 150, 243), function()
		doCommit(true)
	end)
	local histLbl = Instance.new("TextLabel", btnRow)
	histLbl.Size = UDim2.fromOffset(90, 24)
	histLbl.Position = UDim2.new(1, -94, 0, 4)
	histLbl.BackgroundTransparency = 1
	histLbl.TextColor3 = C.EDITOR_TEXT
	histLbl.Font = Enum.Font.Code
	histLbl.TextSize = 9
	histLbl.Text = "History: " .. #self.History
	histLbl.ZIndex = 202
	if session.OriginalType == "function" then
		local forceRow = Instance.new("Frame", editorFrame)
		forceRow.Size = UDim2.new(1, 0, 0, 26)
		forceRow.Position = UDim2.new(0, 0, 1, -58)
		forceRow.BackgroundColor3 = C.EDITOR_BORDER
		forceRow.BorderSizePixel = 0
		forceRow.ZIndex = 201
		local forceLbl = Instance.new("TextLabel", forceRow)
		forceLbl.Size = UDim2.fromOffset(60, 20)
		forceLbl.Position = UDim2.fromOffset(4, 3)
		forceLbl.BackgroundTransparency = 1
		forceLbl.TextColor3 = C.EDITOR_TEXT
		forceLbl.Font = Enum.Font.Code
		forceLbl.TextSize = 9
		forceLbl.Text = "Force:"
		forceLbl.TextXAlignment = Enum.TextXAlignment.Left
		forceLbl.ZIndex = 202
		local function applyForce(code, label)
			textBox.Text = code
			self:UpdateEditSession(sessionId, code)
			local ok, msg = self:CommitEditSession(sessionId, TI_ref)
			if ok then
				statusLbl.Text = "✓ Forced " .. label
				statusLbl.TextColor3 = C.VALID
				if showNotificationFn then
					showNotificationFn("Forced " .. tostring(session.KeyName) .. " → " .. label, "success")
				end
				task.wait(0.6)
				editorFrame:Destroy()
				if TI_ref then
					TI_ref:RefreshInspector()
				end
			else
				statusLbl.Text = "✗ " .. msg
				statusLbl.TextColor3 = C.INVALID
			end
		end
		local fbBtnRow = Instance.new("Frame", forceRow)
		fbBtnRow.Size = UDim2.new(1, -68, 1, 0)
		fbBtnRow.Position = UDim2.fromOffset(64, 0)
		fbBtnRow.BackgroundTransparency = 1
		fbBtnRow.ZIndex = 202
		local function makeForceBtn(text, xOff, w, bgCol, code, label)
			local b = Instance.new("TextButton", fbBtnRow)
			b.Size = UDim2.fromOffset(w, 20)
			b.Position = UDim2.fromOffset(xOff, 3)
			b.BackgroundColor3 = bgCol
			b.TextColor3 = Color3.new(1, 1, 1)
			b.Font = Enum.Font.GothamBold
			b.TextSize = 9
			b.Text = text
			b.BorderSizePixel = 0
			b.ZIndex = 203
			b.MouseButton1Click:Connect(function()
				applyForce(code, label)
			end)
			return b
		end
		makeForceBtn("True", 0, 56, Color3.fromRGB(76, 175, 80), "function(...)\n\treturn true\nend", "true")
		makeForceBtn("False", 60, 56, Color3.fromRGB(244, 67, 54), "function(...)\n\treturn false\nend", "false")
		makeForceBtn("Nil", 120, 56, Color3.fromRGB(120, 120, 120), "function(...)\n\treturn nil\nend", "nil")
	end
	closeBtn.MouseButton1Click:Connect(function()
		editorFrame:Destroy()
	end)
	return editorFrame
end
function FunctionEditor:OpenFor(tableRef, keyName, parentFrame, showNotificationFn, TI_ref)
	local sessionId, session = self:CreateEditSession(tableRef, keyName, tableRef[keyName])
	local sgParent = parentFrame
	while sgParent and not sgParent:IsA("ScreenGui") do
		sgParent = sgParent.Parent
	end
	local panel = self:CreateEditPanel(sgParent or parentFrame, sessionId, session, showNotificationFn, TI_ref)
	return sessionId, session, panel
end
TI.FunctionEditor = FunctionEditor.new()
function TI:_generateUID()
	local cs = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
	local r = ""
	for _ = 1, 12 do
		r = r .. cs:sub(math.random(1, #cs), math.random(1, #cs))
	end
	return r
end
function TI:_createBorder(parent, inset)
	local stroke = Instance.new("UIStroke", parent)
	stroke.Color = inset and self.Config.BORDER_DARK or self.Config.BORDER_LIGHT
	stroke.Thickness = 1
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
end
function TI:_createButton(parent, text, size, position, callback)
	local btn = Instance.new("TextButton", parent)
	btn.Size = size
	btn.Position = position
	btn.BackgroundColor3 = self.Config.BG_LIGHT
	btn.Text = text
	btn.TextColor3 = self.Config.TEXT_BLACK
	btn.Font = Enum.Font.GothamMedium
	btn.TextSize = 11
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.ClipsDescendants = true
	Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 4)
	local stroke = Instance.new("UIStroke", btn)
	stroke.Color = self.Config.BORDER_LIGHT
	stroke.Thickness = 1
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	if callback then
		btn.MouseButton1Click:Connect(callback)
	end
	btn.MouseButton1Down:Connect(function()
		TweenService:Create(btn, TweenInfo.new(0.08), { BackgroundColor3 = self.Config.ACCENT }):Play()
	end)
	btn.MouseButton1Up:Connect(function()
		TweenService:Create(btn, TweenInfo.new(0.1), { BackgroundColor3 = self.Config.BG_LIGHT }):Play()
	end)
	btn.MouseEnter:Connect(function()
		if btn.BackgroundColor3 ~= self.Config.ACCENT then
			TweenService:Create(btn, TweenInfo.new(0.1), { BackgroundColor3 = Color3.fromRGB(65, 24, 34) }):Play()
		end
	end)
	btn.MouseLeave:Connect(function()
		if btn.BackgroundColor3 ~= self.Config.ACCENT then
			TweenService:Create(btn, TweenInfo.new(0.1), { BackgroundColor3 = self.Config.BG_LIGHT }):Play()
		end
	end)
	return btn
end
function TI:_showNotification(message, msgType)
	if not self.State.UI then
		return
	end
	local notif = Instance.new("Frame", self.State.UI.Main)
	notif.Size = UDim2.fromOffset(280, 50)
	notif.Position = UDim2.new(1, -290, 1, 10)
	notif.BackgroundColor3 = msgType == "success" and Color3.fromRGB(20, 50, 30)
		or msgType == "error" and Color3.fromRGB(50, 20, 20)
		or msgType == "warning" and Color3.fromRGB(50, 40, 10)
		or self.Config.BG_LIGHT
	notif.BorderSizePixel = 0
	notif.ZIndex = 1000
	Instance.new("UICorner", notif).CornerRadius = UDim.new(0, 8)
	local ns = Instance.new("UIStroke", notif)
	ns.Color = msgType == "success" and self.Config.SUCCESS_GREEN
		or msgType == "error" and self.Config.FROZEN_RED
		or msgType == "warning" and self.Config.WARNING_ORANGE
		or self.Config.ACCENT
	ns.Thickness = 1
	local icon = Instance.new("TextLabel", notif)
	icon.Size = UDim2.fromOffset(34, 34)
	icon.Position = UDim2.fromOffset(8, 8)
	icon.BackgroundTransparency = 1
	icon.ZIndex = 1001
	icon.Text = msgType == "success" and "✓"
		or msgType == "error" and "✗"
		or msgType == "warning" and "⚠"
		or "ℹ"
	icon.TextColor3 = msgType == "success" and self.Config.SUCCESS_GREEN
		or msgType == "error" and self.Config.FROZEN_RED
		or msgType == "warning" and self.Config.WARNING_ORANGE
		or self.Config.ACCENT
	icon.Font = Enum.Font.GothamBold
	icon.TextSize = 22
	local msg = Instance.new("TextLabel", notif)
	msg.Size = UDim2.new(1, -48, 1, -4)
	msg.Position = UDim2.fromOffset(44, 2)
	msg.BackgroundTransparency = 1
	msg.ZIndex = 1001
	msg.Text = message
	msg.TextColor3 = self.Config.TEXT_BLACK
	msg.Font = Enum.Font.SourceSans
	msg.TextSize = 10
	msg.TextXAlignment = Enum.TextXAlignment.Left
	msg.TextYAlignment = Enum.TextYAlignment.Center
	msg.TextWrapped = true
	TweenService:Create(notif, TweenInfo.new(0.3, Enum.EasingStyle.Back), { Position = UDim2.new(1, -290, 1, -60) })
		:Play()
	task.delay(3, function()
		local out = TweenService:Create(notif, TweenInfo.new(0.3), { Position = UDim2.new(1, -290, 1, 10) })
		out:Play()
		out.Completed:Connect(function()
			notif:Destroy()
		end)
	end)
end
function TI:GetRawMetatable(tbl)
	local ok, res = pcall(getmetatable, tbl)
	if ok and type(res) == "table" then
		return res, "getmetatable"
	end
	if getrawmetatable then
		ok, res = pcall(getrawmetatable, tbl)
		if ok and type(res) == "table" then
			return res, "getrawmetatable"
		end
	end
	if debug and debug.getmetatable then
		ok, res = pcall(debug.getmetatable, tbl)
		if ok and type(res) == "table" then
			return res, "debug.getmetatable"
		end
	end
	return nil, nil
end
function TI:UnlockMetatable(tbl)
	if type(tbl) ~= "table" then
		return false, "Not a table"
	end
	local mt = self:GetRawMetatable(tbl)
	if not mt then
		return false, "No metatable"
	end
	local locked = pcall(getmetatable, tbl) == false
	if setrawmetatable and locked then
		local ok = pcall(setrawmetatable, tbl, mt)
		return ok, ok and "Unlocked via setrawmetatable" or "setrawmetatable failed"
	end
	return not locked, locked and "Locked (no bypass available)" or "Already accessible"
end
function TI:AnalyzeMetatableChain(tbl)
	local chain, current, depth, visited = {}, tbl, 0, {}
	while current and depth < 20 do
		if visited[current] then
			break
		end
		visited[current] = true
		local mt, method = self:GetRawMetatable(current)
		if not mt then
			break
		end
		local unlocked, unlockMsg = self:UnlockMetatable(current)
		local entry = {
			Depth = depth,
			Metatable = mt,
			Fields = {},
			HasIndex = false,
			IndexType = nil,
			IndexValue = nil,
			Locked = not unlocked,
			AccessMethod = method,
			UnlockMessage = unlockMsg,
		}
		pcall(function()
			for k, v in pairs(mt) do
				table.insert(entry.Fields, { Key = k, Value = v, Type = type(v) })
				if k == "__index" then
					entry.HasIndex = true
					entry.IndexType = type(v)
					entry.IndexValue = v
				end
			end
		end)
		table.insert(chain, entry)
		if entry.HasIndex and entry.IndexType == "table" then
			current = entry.IndexValue
		else
			break
		end
		depth += 1
	end
	return chain
end
function TI:GetDisplayValue(value)
	local t = type(value)
	if t == "string" then
		return string.format("%q", value)
	elseif t == "number" then
		if value == math.floor(value) and value >= 0 and value < 2 ^ 32 then
			return string.format("%d (0x%X)", value, value)
		end
		return tostring(value)
	elseif t == "boolean" then
		return tostring(value)
	elseif t == "table" then
		local n = 0
		for _ in pairs(value) do
			n += 1
			if n > 100 then
				break
			end
		end
		return "{table: " .. n .. (n > 100 and "+" or "") .. " entries}"
	elseif t == "function" then
		if debug and debug.getinfo then
			local info = debug.getinfo(value)
			if info then
				return string.format("function (%s:%s)", (info.source or "?"):sub(1, 20), info.linedefined or "?")
			end
		end
		return "function"
	elseif t == "userdata" then
		local okT, tn = pcall(typeof, value)
		if okT then
			local okV, s = pcall(function()
				if tn == "Vector3" then
					return string.format("Vector3(%.4g, %.4g, %.4g)", value.X, value.Y, value.Z)
				elseif tn == "Vector2" then
					return string.format("Vector2(%.4g, %.4g)", value.X, value.Y)
				elseif tn == "Color3" then
					return string.format("Color3(%.3g, %.3g, %.3g)", value.R, value.G, value.B)
				elseif tn == "UDim2" then
					return string.format(
						"UDim2(%.3g,%d, %.3g,%d)",
						value.X.Scale,
						value.X.Offset,
						value.Y.Scale,
						value.Y.Offset
					)
				elseif tn == "UDim" then
					return string.format("UDim(%.3g,%d)", value.Scale, value.Offset)
				elseif tn == "BrickColor" then
					return "BrickColor(" .. value.Name .. ")"
				elseif tn == "EnumItem" then
					return tostring(value.EnumType) .. "." .. value.Name
				elseif tn == "CFrame" then
					return string.format("CFrame(%.4g, %.4g, %.4g, ...)", value.X, value.Y, value.Z)
				elseif tn == "Instance" then
					return "Instance<" .. value.ClassName .. ">"
				end
				return nil
			end)
			if okV and s then
				return s
			end
			local ok, s2 = pcall(tostring, value)
			return (ok and s2 or "?") .. " [" .. tn .. "]"
		end
		local ok, s = pcall(tostring, value)
		return ok and (s .. " [userdata]") or "[userdata]"
	else
		return tostring(value)
	end
end
function TI:ParseValue(text, expectedType)
	if expectedType == "string" or text:match('^".*"$') or text:match("^'.*'$") then
		return text:gsub("^[\"']", ""):gsub("[\"']$", "")
	elseif text == "true" then
		return true
	elseif text == "false" then
		return false
	elseif text == "nil" then
		return nil
	elseif text == "{}" then
		return {}
	elseif tonumber(text) then
		return tonumber(text)
	else
		return expectedType == "any" and text or nil
	end
end
local function _getHookAPI()
	if type(hookfunction) == "function" then
		return hookfunction
	end
	if type(replaceclosure) == "function" then
		return replaceclosure
	end
	return nil
end
function TI:_patchRead(patch)
	if not patch then
		return false, nil, "Missing patch"
	end
	local ok, value = pcall(function()
		if patch.IsInstancePatch and patch.Instance then
			if patch.Kind == "instance_attribute" then
				return patch.Instance:GetAttribute(patch.Attribute or patch.Key)
			end
			return patch.Instance[patch.Property or patch.Key]
		elseif patch.IsLSPatch and patch.HookMethod == "setupvalue" then
			local getv = getupvalue or (debug and debug.getupvalue)
			assert(type(getv) == "function", "getupvalue is unavailable")
			assert(patch.LSClosure and patch.LSUVIndex, "upvalue target is unavailable")
			local a, b = getv(patch.LSClosure, patch.LSUVIndex)
			return type(a) == "string" and b or a
		elseif patch.HookMethod == "fenv" then
			assert(type(patch.Table) == "table", "environment table is unavailable")
			return rawget(patch.Table, patch.Key)
		end
		assert(type(patch.Table) == "table", "table target is unavailable")
		return rawget(patch.Table, patch.Key)
	end)
	if not ok then
		return false, nil, tostring(value)
	end
	return true, value
end
function TI:_patchWrite(patch, value)
	if not patch then
		return false, "Missing patch"
	end
	local ok, err = pcall(function()
		if patch.IsInstancePatch and patch.Instance then
			if patch.Kind == "instance_attribute" then
				patch.Instance:SetAttribute(patch.Attribute or patch.Key, value)
			else
				patch.Instance[patch.Property or patch.Key] = value
			end
		elseif patch.IsLSPatch and patch.HookMethod == "setupvalue" then
			local setupv = setupvalue or (debug and debug.setupvalue)
			assert(type(setupv) == "function", "setupvalue is unavailable")
			assert(patch.LSClosure and patch.LSUVIndex, "upvalue target is unavailable")
			setupv(patch.LSClosure, patch.LSUVIndex, value)
		elseif patch.HookMethod == "fenv" then
			assert(type(patch.Table) == "table", "environment table is unavailable")
			rawset(patch.Table, patch.Key, value)
		else
			assert(type(patch.Table) == "table", "table target is unavailable")
			local wasReadonly = nil
			if type(isreadonly) == "function" then
				local okRO, ro = pcall(isreadonly, patch.Table)
				if okRO then
					wasReadonly = ro
				end
			end
			local changedReadonly = false
			if type(setreadonly) == "function" and wasReadonly ~= false then
				setreadonly(patch.Table, false)
				changedReadonly = true
			elseif type(make_writeable) == "function" and wasReadonly ~= false then
				make_writeable(patch.Table)
				changedReadonly = true
			end
			local writeOk, writeErr = pcall(rawset, patch.Table, patch.Key, value)
			if changedReadonly then
				if type(setreadonly) == "function" then
					pcall(setreadonly, patch.Table, wasReadonly ~= false)
				elseif type(make_readonly) == "function" then
					pcall(make_readonly, patch.Table)
				end
			end
			if not writeOk then
				error(writeErr)
			end
		end
	end)
	if not ok then
		return false, tostring(err)
	end
	patch.LastWrite = tick()
	patch.LastError = nil
	patch.AppliedValue = value
	return true
end
function TI:GetPatchStatus(patchId)
	local p = self.State.ActivePatches[patchId]
	if not p then
		return nil, "Patch not found"
	end
	local readable, current, readError = self:_patchRead(p)
	local expectedValue = p.AppliedValue
	if expectedValue == nil then
		expectedValue = p.NewValue
	end
	local matches = readable and current == expectedValue
	local status = {
		ID = p.ID,
		Key = p.Key,
		TargetType = p.TargetKind or (p.IsInstancePatch and "Instance" or (p.IsLSPatch and "Closure" or "Table")),
		Strategy = p.WriteStrategy or "table_slot",
		Frozen = p.Frozen == true,
		Active = p.Active ~= false,
		Readable = readable,
		CurrentValue = current,
		OriginalValue = p.Original,
		NewValue = p.NewValue,
		MatchesPatch = matches,
		Conflict = readable and not matches,
		LastError = p.LastError or readError,
		Timestamp = p.Timestamp,
		LastWrite = p.LastWrite,
	}
	return status
end
function TI:CreatePatch(tbl, key, newValue, freeze)
	if type(tbl) ~= "table" or key == nil then
		return false, "Target must be a table and key cannot be nil"
	end
	local okRead, original = pcall(rawget, tbl, key)
	if not okRead then
		return false, "Could not read original value"
	end
	local patchId = self:_generateUID()
	local hookMethod, hookOriginalRef = nil, nil
	local hookFn = nil
	if type(newValue) == "function" and type(original) == "function" then
		hookFn = _getHookAPI()
		if hookFn then
			local okHook, captured = pcall(hookFn, original, newValue)
			if okHook then
				hookMethod, hookOriginalRef = "hookfunction", captured
			end
		end
	end
	local pathSnapshot = {}
	for _, v in ipairs(self.State.PathStack or {}) do
		table.insert(pathSnapshot, v)
	end
	local patch = {
		ID = patchId,
		Table = tbl,
		Key = key,
		Original = original,
		NewValue = newValue,
		AppliedValue = original,
		TargetKind = "Table",
		WriteStrategy = "table_slot",
		HookedFunction = hookMethod and original or nil,
		HookReplacement = hookMethod and newValue or nil,
		Frozen = false,
		Type = type(newValue),
		Timestamp = tick(),
		Active = true,
		Connection = nil,
		HookMethod = hookMethod,
		HookOriginalRef = hookOriginalRef,
		PathStack = pathSnapshot,
		RootScriptPath = self.State.RootScriptPath,
		RootScriptName = self.State.RootScriptName,
		RootScriptClass = self.State.RootScriptClass,
		LastWrite = tick(),
	}
	local wrote, writeErr = self:_patchWrite(patch, newValue)
	if not wrote then
		if hookMethod == "hookfunction" and hookOriginalRef and hookFn then
			pcall(hookFn, original, hookOriginalRef)
		end
		return false, writeErr
	end
	self.State.ActivePatches[patchId] = patch
	if freeze then
		local frozen, freezeErr = self:ToggleFreeze(patchId)
		if not frozen then
			self:RemovePatch(patchId)
			return false, freezeErr
		end
	end
	self:RefreshPatchList()
	self:_showNotification((hookMethod and "Hooked + patched: " or "Patched: ") .. tostring(key), "success")
	return patchId
end
function TI:EditPatch(patchId, newValue)
	local p = self.State.ActivePatches[patchId]
	if not p then
		return false, "Patch not found"
	end
	local oldNew, oldType = p.NewValue, p.Type
	local oldHookMethod, oldHookRef = p.HookMethod, p.HookOriginalRef
	local oldHookReplacement = p.HookReplacement
	local hookFn = oldHookMethod == "hookfunction" and _getHookAPI() or nil
	if oldHookMethod == "hookfunction" then
		if not hookFn then
			return false, "Hook API is unavailable"
		end
		local hookTarget = p.HookedFunction or p.Original
		if type(newValue) == "function" then
			local hookOk, hookErr = pcall(hookFn, hookTarget, newValue)
			if not hookOk then
				return false, tostring(hookErr)
			end
		else
			local restoreOk, restoreErr = pcall(hookFn, hookTarget, oldHookRef)
			if not restoreOk then
				return false, "Could not remove existing function hook: " .. tostring(restoreErr)
			end
			p.HookMethod, p.HookOriginalRef, p.HookReplacement = nil, nil, nil
		end
	end
	p.NewValue, p.Type = newValue, type(newValue)
	if p.HookMethod == "hookfunction" then
		p.HookReplacement = newValue
	end
	local ok, err = self:_patchWrite(p, newValue)
	if not ok then
		if oldHookMethod == "hookfunction" and hookFn then
			pcall(hookFn, p.HookedFunction or p.Original, oldHookReplacement or oldHookRef)
		end
		p.NewValue, p.Type = oldNew, oldType
		p.HookMethod, p.HookOriginalRef, p.HookReplacement = oldHookMethod, oldHookRef, oldHookReplacement
		p.LastError = err
		return false, err
	end
	self:RefreshPatchList()
	self:_showNotification("Patch updated: " .. tostring(p.Key), "success")
	return true
end
function TI:ReapplyPatch(patchId)
	local p = self.State.ActivePatches[patchId]
	if not p then
		return false, "Patch not found"
	end
	local ok, err = self:_patchWrite(p, p.NewValue)
	if not ok then
		p.LastError = err
		self:RefreshPatchList()
		return false, err
	end
	self:RefreshPatchList()
	return true
end
function TI:RemovePatch(patchId)
	local patch = self.State.ActivePatches[patchId]
	if not patch then
		return false, "Patch not found"
	end
	local readable, current, readErr = self:_patchRead(patch)
	if not readable then
		patch.LastError = "Rollback could not inspect target: " .. tostring(readErr)
		self:RefreshPatchList()
		return false, patch.LastError
	end
	local expectedValue = patch.AppliedValue
	if expectedValue == nil then
		expectedValue = patch.NewValue
	end
	if current ~= expectedValue then
		patch.LastError = "Rollback conflict: target changed outside Overseer; current value was left untouched"
		self:RefreshPatchList()
		self:_showNotification(patch.LastError, "warning")
		return false, patch.LastError
	end
	if patch.Connection then
		pcall(function()
			patch.Connection:Disconnect()
		end)
		patch.Connection = nil
	end
	if patch.HookMethod == "hookfunction" and patch.HookOriginalRef then
		local hookFn = _getHookAPI()
		if not hookFn then
			patch.LastError = "Rollback failed: hook API is unavailable"
			self:RefreshPatchList()
			return false, patch.LastError
		end
		local hookOk, hookErr = pcall(hookFn, patch.HookedFunction or patch.Original, patch.HookOriginalRef)
		if not hookOk then
			patch.LastError = "Rollback failed to restore function hook: " .. tostring(hookErr)
			self:RefreshPatchList()
			return false, patch.LastError
		end
	end
	local restored, restoreErr = self:_patchWrite(patch, patch.Original)
	if not restored then
		patch.LastError = "Rollback failed: " .. tostring(restoreErr)
		self:RefreshPatchList()
		self:_showNotification(patch.LastError, "error")
		return false, patch.LastError
	end
	patch.Active = false
	patch.Frozen = false
	self.State.ActivePatches[patchId] = nil
	self.State.FreezeList[patchId] = nil
	self.State.SelectedPatches[patchId] = nil
	self:RefreshPatchList()
	self:_showNotification("Patch rolled back: " .. tostring(patch.Key), "success")
	return true
end
function TI:RemoveAllPatches()
	local ids = {}
	for id in pairs(self.State.ActivePatches) do
		table.insert(ids, id)
	end
	local removed, failed = 0, 0
	for _, id in ipairs(ids) do
		if self:RemovePatch(id) then
			removed += 1
		else
			failed += 1
		end
	end
	self:_showNotification(
		("Rollback complete: %d removed, %d failed"):format(removed, failed),
		failed > 0 and "warning" or "success"
	)
	return removed, failed
end
function TI:ToggleFreeze(patchId)
	local patch = self.State.ActivePatches[patchId]
	if not patch then
		return false, "Patch not found"
	end
	if patch.Frozen then
		if patch.Connection then
			pcall(function()
				patch.Connection:Disconnect()
			end)
		end
		patch.Connection = nil
		patch.Frozen = false
		self.State.FreezeList[patchId] = nil
	else
		local ok, connection = pcall(function()
			return RunService.Heartbeat:Connect(function()
				local wrote, writeErr = self:_patchWrite(patch, patch.NewValue)
				if not wrote then
					patch.LastError = writeErr
				end
			end)
		end)
		if not ok or not connection then
			return false, "Could not start freeze monitor: " .. tostring(connection)
		end
		patch.Connection = connection
		patch.Frozen = true
		self.State.FreezeList[patchId] = patch
	end
	self:RefreshPatchList()
	return true
end
function TI:DrillDown(name, tbl)
	if type(tbl) ~= "table" then
		self:_showNotification("Cannot dive: " .. tostring(name) .. " is " .. type(tbl), "warning")
		return
	end
	local ok, err = pcall(function()
		return next(tbl)
	end)
	if not ok then
		self:_showNotification("Table is protected: " .. tostring(name), "error")
		return
	end
	table.insert(self.State.PathStack, tostring(name))
	self.State.CurrentTable = tbl
	self.State.VisitedTables = {}
	self:RefreshInspector()
	self:_showNotification("Diving into: " .. tostring(name), "info")
end
function TI:GoBack()
	if #self.State.PathStack == 0 then
		return
	end
	table.remove(self.State.PathStack)
	local root = self.State._RootTable
	if not root then
		return
	end
	local tbl = root
	for _, part in ipairs(self.State.PathStack) do
		tbl = type(tbl) == "table" and tbl[part] or nil
		if not tbl then
			return
		end
	end
	self.State.CurrentTable = tbl
	self.State.VisitedTables = {}
	self:RefreshInspector()
end
function TI:RefreshInspector()
	if not self.State.UI or not self.State.CurrentTable then
		return
	end
	for _, c in ipairs(self.State.UI.InspectorScroll:GetChildren()) do
		if not c:IsA("UIListLayout") then
			c:Destroy()
		end
	end
	local pathText = #self.State.PathStack > 0 and table.concat(self.State.PathStack, " > ") or "Root"
	self.State.UI.PathLabel.Text = pathText
	self:PopulateTable(self.State.CurrentTable)
	local chain = self:AnalyzeMetatableChain(self.State.CurrentTable)
	self.State.MetatableChain = chain
	if #chain > 0 then
		self:DisplayMetatableChain(chain)
	end
end
function TI:PopulateTable(tbl, isMetatable)
	if not tbl or type(tbl) ~= "table" then
		return
	end
	if self.State.VisitedTables[tbl] then
		return
	end
	local entries = {}
	local ok, err = pcall(function()
		for k, v in pairs(tbl) do
			table.insert(entries, { Key = k, Value = v })
		end
	end)
	if not ok then
		self:CreateInspectorRow("[ERROR]", "Cannot read table: " .. tostring(err), tbl, isMetatable)
		return
	end
	if #entries == 0 then
		self:CreateInspectorRow("[EMPTY]", "No entries", tbl, isMetatable)
		self.State.VisitedTables[tbl] = true
		return
	end
	self.State.VisitedTables[tbl] = true
	table.sort(entries, function(a, b)
		local as, bs = tostring(a.Key), tostring(b.Key)
		local aS = as:match("^%[")
		local bS = bs:match("^%[")
		if aS and not bS then
			return false
		end
		if bS and not aS then
			return true
		end
		local an, bn = tonumber(a.Key), tonumber(b.Key)
		if an and bn then
			return an < bn
		end
		if an then
			return true
		end
		if bn then
			return false
		end
		return as < bs
	end)
	for _, e in ipairs(entries) do
		self:CreateInspectorRow(e.Key, e.Value, tbl, isMetatable)
	end
end
function TI:CreateInspectorRow(key, value, parentTable, isMetatable)
	if not self.State.UI then
		return
	end
	local valueType = type(value)
	local displayValue = self:GetDisplayValue(value)
	if valueType == "table" then
		local n, ok = 0, true
		ok = pcall(function()
			for _ in pairs(value) do
				n += 1
				if n > 100 then
					break
				end
			end
		end)
		displayValue = ok and ("{table: " .. n .. (n > 100 and "+" or "") .. " entries}") or "{table: protected}"
	end
	local row = Instance.new("Frame", self.State.UI.InspectorScroll)
	row.Size = UDim2.new(1, -2, 0, self.Config.ROW_HEIGHT)
	row.BorderSizePixel = 0
	local isPatched, isFrozen = false, false
	for _, p in pairs(self.State.ActivePatches) do
		if p.Table == parentTable and p.Key == key then
			isPatched = true
			isFrozen = p.Frozen
			break
		end
	end
	row.BackgroundColor3 = isFrozen and Color3.fromRGB(255, 220, 220)
		or isMetatable and Color3.fromRGB(30, 28, 48)
		or self.Config.BG_WHITE
	local activeBox = Instance.new("TextButton", row)
	activeBox.Size = UDim2.fromOffset(12, 12)
	activeBox.Position = UDim2.new(0.03, -6, 0.5, -6)
	activeBox.BackgroundColor3 = self.Config.BG_WHITE
	activeBox.Text = isPatched and "X" or ""
	activeBox.TextColor3 = self.Config.TEXT_BLACK
	activeBox.Font = Enum.Font.SourceSansBold
	activeBox.TextSize = 10
	activeBox.BorderSizePixel = 0
	activeBox.AutoButtonColor = false
	self:_createBorder(activeBox, true)
	local keyLabel = Instance.new("TextLabel", row)
	keyLabel.Size = UDim2.new(0.26, -4, 1, 0)
	keyLabel.Position = UDim2.new(0.07, 2, 0, 0)
	keyLabel.BackgroundTransparency = 1
	keyLabel.Text = tostring(key)
	keyLabel.TextColor3 = isMetatable and Color3.fromRGB(99, 102, 241) or self.Config.TEXT_BLACK
	keyLabel.Font = isMetatable and Enum.Font.Code or Enum.Font.SourceSans
	keyLabel.TextSize = 10
	keyLabel.TextXAlignment = Enum.TextXAlignment.Left
	keyLabel.TextTruncate = Enum.TextTruncate.AtEnd
	local typeLabel = Instance.new("TextLabel", row)
	typeLabel.Size = UDim2.new(0.12, -4, 1, 0)
	typeLabel.Position = UDim2.new(0.33, 2, 0, 0)
	typeLabel.BackgroundTransparency = 1
	typeLabel.Text = valueType
	typeLabel.TextColor3 = self.Config.TEXT_GRAY
	typeLabel.Font = Enum.Font.SourceSans
	typeLabel.TextSize = 9
	typeLabel.TextXAlignment = Enum.TextXAlignment.Left
	local valueBox = Instance.new("TextBox", row)
	valueBox.Size = UDim2.new(0.35, -4, 1, 0)
	valueBox.Position = UDim2.new(0.45, 2, 0, 0)
	valueBox.BackgroundTransparency = 1
	valueBox.Text = displayValue
	valueBox.TextColor3 = self.Config.TEXT_BLACK
	valueBox.Font = Enum.Font.Code
	valueBox.TextSize = 9
	valueBox.TextXAlignment = Enum.TextXAlignment.Left
	valueBox.TextTruncate = Enum.TextTruncate.AtEnd
	local usesRichEditor = (valueType == "function" or valueType == "userdata")
	valueBox.TextEditable = (valueType ~= "table" and not usesRichEditor)
	valueBox.ClearTextOnFocus = false
	valueBox.FocusLost:Connect(function(enterPressed)
		if enterPressed and valueBox.TextEditable then
			local nv = self:ParseValue(valueBox.Text, valueType)
			if nv ~= nil then
				self:CreatePatch(parentTable, key, nv, false)
			else
				self:_showNotification("Invalid value for type: " .. valueType, "error")
			end
		end
	end)
	local actionBtn = self:_createButton(row, "Patch", UDim2.fromOffset(36, 16), UDim2.new(0.80, 2, 0.5, -8), function()
		if valueType == "table" then
			self:DrillDown(key, value)
		elseif usesRichEditor then
			if self.State.UI and self.State.UI.InspectorScroll then
				self.FunctionEditor:OpenFor(parentTable, key, self.State.UI.InspectorScroll, function(msg, t)
					self:_showNotification(msg, t)
				end, self)
			end
		else
			local nv = self:ParseValue(valueBox.Text, valueType)
			if nv ~= nil then
				self:CreatePatch(parentTable, key, nv, false)
			else
				self:_showNotification("Invalid value for type: " .. valueType, "error")
			end
		end
	end)
	actionBtn.TextSize = 9
	if valueType == "table" then
		actionBtn.Text = "Dive"
		actionBtn.BackgroundColor3 = Color3.fromRGB(100, 150, 255)
	elseif usesRichEditor then
		actionBtn.Text = "✎ Edit"
		actionBtn.BackgroundColor3 = Color3.fromRGB(255, 200, 100)
	end
	if valueType ~= "table" and not usesRichEditor then
		local editBtn = self:_createButton(
			row,
			"Edit",
			UDim2.fromOffset(36, 16),
			UDim2.new(0.855, 2, 0.5, -8),
			function()
				if self.State.UI and self.State.UI.InspectorScroll then
					self.FunctionEditor:OpenFor(parentTable, key, self.State.UI.InspectorScroll, function(msg, t)
						self:_showNotification(msg, t)
					end, self)
				end
			end
		)
		editBtn.TextSize = 8
		editBtn.BackgroundColor3 = Color3.fromRGB(80, 160, 120)
	end
	local freezeBtn = self:_createButton(
		row,
		"Freeze",
		UDim2.fromOffset(36, 16),
		UDim2.new(0.910, 2, 0.5, -8),
		function()
			if valueBox.TextEditable then
				local nv = self:ParseValue(valueBox.Text, valueType)
				if nv ~= nil then
					self:CreatePatch(parentTable, key, nv, true)
				else
					self:_showNotification("Invalid value for type: " .. valueType, "error")
				end
			elseif usesRichEditor then
				self:_showNotification('Use "Apply Hooks" in the editor panel', "info")
				if self.State.UI and self.State.UI.InspectorScroll then
					self.FunctionEditor:OpenFor(parentTable, key, self.State.UI.InspectorScroll, function(msg, t)
						self:_showNotification(msg, t)
					end, self)
				end
			else
				self:_showNotification("Cannot freeze " .. valueType, "warning")
			end
		end
	)
	freezeBtn.TextSize = 8
	if valueType == "table" then
		local lastClick = 0
		row.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				local now = tick()
				if now - lastClick < 0.5 then
					pcall(function()
						self:DrillDown(key, value)
					end)
				end
				lastClick = now
			end
		end)
	end
	row.MouseEnter:Connect(function()
		if not isFrozen then
			row.BackgroundColor3 = Color3.fromRGB(230, 240, 255)
		end
	end)
	row.MouseLeave:Connect(function()
		local pFrozen = false
		for _, p in pairs(self.State.ActivePatches) do
			if p.Table == parentTable and p.Key == key then
				pFrozen = p.Frozen
				break
			end
		end
		row.BackgroundColor3 = pFrozen and Color3.fromRGB(255, 220, 220)
			or isMetatable and self.Config.BG_LIGHT
			or self.Config.BG_WHITE
	end)
end
function TI:DisplayMetatableChain(chain)
	if not self.State.UI or not chain or #chain == 0 then
		return
	end
	for i, entry in ipairs(chain) do
		local sep = Instance.new("Frame", self.State.UI.InspectorScroll)
		sep.Size = UDim2.new(1, -2, 0, self.Config.ROW_HEIGHT)
		sep.BorderSizePixel = 0
		sep.BackgroundColor3 = entry.Locked and Color3.fromRGB(200, 100, 100) or self.Config.ACCENT
		local lbl = Instance.new("TextLabel", sep)
		lbl.Size = UDim2.new(1, -8, 1, 0)
		lbl.Position = UDim2.fromOffset(4, 0)
		lbl.BackgroundTransparency = 1
		lbl.Text = (entry.Locked and "L " or "UL ")
			.. "METATABLE #"
			.. i
			.. " (depth "
			.. entry.Depth
			.. ")"
			.. (entry.Locked and " [LOCKED]" or " [Unlocked]")
		lbl.TextColor3 = self.Config.BG_WHITE
		lbl.Font = Enum.Font.SourceSansBold
		lbl.TextSize = 10
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		if entry.AccessMethod or entry.UnlockMessage then
			local info = Instance.new("Frame", self.State.UI.InspectorScroll)
			info.Size = UDim2.new(1, -2, 0, self.Config.ROW_HEIGHT)
			info.BackgroundColor3 = Color3.fromRGB(240, 240, 200)
			info.BorderSizePixel = 0
			local il = Instance.new("TextLabel", info)
			il.Size = UDim2.new(1, -8, 1, 0)
			il.Position = UDim2.fromOffset(4, 0)
			il.BackgroundTransparency = 1
			il.Text = "  ℹ️ " .. (entry.UnlockMessage or ("Access: " .. entry.AccessMethod))
			il.TextColor3 = Color3.fromRGB(100, 100, 0)
			il.Font = Enum.Font.SourceSansItalic
			il.TextSize = 9
			il.TextXAlignment = Enum.TextXAlignment.Left
		end
		for _, field in ipairs(entry.Fields) do
			self:CreateInspectorRow(field.Key, field.Value, entry.Metatable, true)
		end
	end
end
function TI:_serializeValue(v)
	local vt = type(v)
	if vt == "string" then
		return string.format("%q", v)
	end
	if vt == "boolean" then
		return tostring(v)
	end
	if vt == "number" then
		return tostring(v)
	end
	if vt == "nil" then
		return "nil"
	end
	if vt == "function" then
		local ok, dumped = pcall(string.dump, v)
		if ok then
			local b64 = {}
			for byte in dumped:gmatch(".") do
				table.insert(b64, string.format("\\%d", string.byte(byte)))
			end
			return "loadstring(" .. string.format("%q", dumped) .. ")"
		end
		local dc = rawget(getfenv and getfenv(0) or {}, "decompile") or rawget(getfenv and getfenv(0) or {}, "decomp")
		if dc then
			local ok2, src = pcall(dc, v)
			if ok2 and type(src) == "string" then
				return "load(" .. string.format("%q", src) .. ")"
			end
		end
		return "nil --[[ function: " .. tostring(v) .. " — could not serialize ]]"
	end
	if vt == "table" then
		local n = 0
		for _ in pairs(v) do
			n += 1
		end
		if n <= 6 then
			local parts = {}
			for k, val in pairs(v) do
				local ks = type(k) == "string" and k or ("[" .. tostring(k) .. "]")
				table.insert(parts, ks .. " = " .. self:_serializeValue(val))
			end
			return "{ " .. table.concat(parts, ", ") .. " }"
		end
		return "nil --[[ table: too complex to inline ]]"
	end
	return "nil --[[ " .. vt .. ": " .. tostring(v) .. " ]]"
end
function TI:_buildKeyPath(patch)
	local stack = patch.PathStack or {}
	local chain = {}
	for _, part in ipairs(stack) do
		if part:match("^[%a_][%w_]*$") then
			table.insert(chain, "." .. part)
		else
			table.insert(chain, "[" .. string.format("%q", tostring(part)) .. "]")
		end
	end
	return "M" .. table.concat(chain)
end
function TI:_buildPatchSnippet(patch)
	local keyStr = type(patch.Key) == "string" and string.format("%q", patch.Key) or "[" .. tostring(patch.Key) .. "]"
	local valStr = self:_serializeValue(patch.NewValue)
	local tblPath = self:_buildKeyPath(patch)
	local vt = type(patch.NewValue)
	local lines = {}
	table.insert(
		lines,
		("-- ┌ Patch: %s  |  type: %s%s"):format(tostring(patch.Key), vt, patch.HookMethod and "  |  hooked" or "")
	)
	table.insert(lines, ("-- └ Table: %s"):format(tblPath))
	if vt == "function" and patch.HookMethod == "hookfunction" then
		table.insert(lines, "do")
		table.insert(lines, "\tlocal _tbl = " .. tblPath)
		table.insert(lines, "\tlocal _orig = rawget(_tbl, " .. keyStr .. ")")
		table.insert(lines, "\tif _orig and hookfunction then")
		table.insert(lines, "\t\thookfunction(_orig, " .. valStr .. ")")
		table.insert(lines, "\telse")
		table.insert(lines, "\t\trawset(_tbl, " .. keyStr .. ", " .. valStr .. ")")
		table.insert(lines, "\tend")
		table.insert(lines, "end")
	elseif patch.Frozen then
		table.insert(lines, "do")
		table.insert(lines, "\tlocal _tbl = " .. tblPath)
		table.insert(lines, "\tlocal _val = " .. valStr)
		table.insert(lines, '\tgame:GetService("RunService").Heartbeat:Connect(function()')
		table.insert(lines, "\t\tpcall(function()")
		table.insert(lines, "\t\t\tif setreadonly then setreadonly(_tbl, false) end")
		table.insert(lines, "\t\t\trawset(_tbl, " .. keyStr .. ", _val)")
		table.insert(lines, "\t\t\tif setreadonly then setreadonly(_tbl, true) end")
		table.insert(lines, "\t\tend)")
		table.insert(lines, "\tend)")
		table.insert(lines, "end")
	else
		table.insert(lines, "do")
		table.insert(lines, "\tlocal _tbl = " .. tblPath)
		table.insert(lines, "\tpcall(function()")
		table.insert(lines, "\t\tif setreadonly then setreadonly(_tbl, false) end")
		table.insert(lines, "\t\trawset(_tbl, " .. keyStr .. ", " .. valStr .. ")")
		table.insert(lines, "\t\tif setreadonly then setreadonly(_tbl, true) end")
		table.insert(lines, "\tend)")
		table.insert(lines, "end")
	end
	return table.concat(lines, "\n")
end
function TI:_serializeRawValue(v, depth, seen)
	depth = depth or 0
	seen = seen or {}
	local tv = type(v)
	if tv == "string" then
		return string.format("%q", v)
	end
	if tv == "boolean" or tv == "number" then
		return tostring(v)
	end
	if tv == "nil" then
		return "nil"
	end
	local okType, rvType = pcall(typeof, v)
	rvType = okType and rvType or tv
	if rvType == "Instance" then
		local expr = self:_instanceExpr(v)
		return expr or ("nil --[[ Instance: " .. tostring(v) .. " ]]")
	elseif rvType == "Vector2" then
		return ("Vector2.new(%s, %s)"):format(tostring(v.X), tostring(v.Y))
	elseif rvType == "Vector3" then
		return ("Vector3.new(%s, %s, %s)"):format(tostring(v.X), tostring(v.Y), tostring(v.Z))
	elseif rvType == "Vector2int16" then
		return ("Vector2int16.new(%d, %d)"):format(v.X, v.Y)
	elseif rvType == "Vector3int16" then
		return ("Vector3int16.new(%d, %d, %d)"):format(v.X, v.Y, v.Z)
	elseif rvType == "Color3" then
		return ("Color3.new(%s, %s, %s)"):format(tostring(v.R), tostring(v.G), tostring(v.B))
	elseif rvType == "BrickColor" then
		return ("BrickColor.new(%q)"):format(v.Name)
	elseif rvType == "UDim" then
		return ("UDim.new(%s, %d)"):format(tostring(v.Scale), v.Offset)
	elseif rvType == "UDim2" then
		return ("UDim2.new(%s, %d, %s, %d)"):format(tostring(v.X.Scale), v.X.Offset, tostring(v.Y.Scale), v.Y.Offset)
	elseif rvType == "CFrame" then
		local ok, comps = pcall(function()
			return { v:GetComponents() }
		end)
		if ok and #comps == 12 then
			local out = {}
			for i = 1, #comps do
				out[i] = tostring(comps[i])
			end
			return "CFrame.new(" .. table.concat(out, ", ") .. ")"
		end
	elseif rvType == "NumberRange" then
		return ("NumberRange.new(%s, %s)"):format(tostring(v.Min), tostring(v.Max))
	elseif rvType == "Rect" then
		return ("Rect.new(%s, %s, %s, %s)"):format(
			tostring(v.Min.X),
			tostring(v.Min.Y),
			tostring(v.Max.X),
			tostring(v.Max.Y)
		)
	elseif rvType == "EnumItem" then
		return tostring(v)
	elseif rvType == "Font" then
		return ("Font.new(%q, %s, %s)"):format(tostring(v.Family), tostring(v.Weight), tostring(v.Style))
	elseif rvType == "FontFace" then
		return ("Font.new(%q, %s, %s)"):format(tostring(v.Family), tostring(v.Weight), tostring(v.Style))
	elseif rvType == "PhysicalProperties" then
		return ("PhysicalProperties.new(%s, %s, %s, %s, %s)"):format(
			tostring(v.Density),
			tostring(v.Friction),
			tostring(v.Elasticity),
			tostring(v.FrictionWeight),
			tostring(v.ElasticityWeight)
		)
	elseif rvType == "ColorSequence" then
		local keys = {}
		for _, k in ipairs(v.Keypoints) do
			table.insert(
				keys,
				("ColorSequenceKeypoint.new(%s, %s)"):format(
					tostring(k.Time),
					self:_serializeRawValue(k.Value, depth + 1, seen)
				)
			)
		end
		return "ColorSequence.new({" .. table.concat(keys, ", ") .. "})"
	elseif rvType == "NumberSequence" then
		local keys = {}
		for _, k in ipairs(v.Keypoints) do
			table.insert(
				keys,
				("NumberSequenceKeypoint.new(%s, %s, %s)"):format(
					tostring(k.Time),
					tostring(k.Value),
					tostring(k.Envelope)
				)
			)
		end
		return "NumberSequence.new({" .. table.concat(keys, ", ") .. "})"
	end
	if tv == "table" then
		if depth >= 2 then
			return "{} --[[ nested table omitted ]]"
		end
		if seen[v] then
			return "{} --[[ recursive table ]]"
		end
		seen[v] = true
		local keys = {}
		local count = 0
		for k, val in pairs(v) do
			count += 1
			if count > 32 then
				break
			end
			local key
			if type(k) == "string" and k:match("^[%a_][%w_]*$") then
				key = k
			else
				key = "[" .. self:_serializeRawValue(k, depth + 1, seen) .. "]"
			end
			table.insert(keys, key .. " = " .. self:_serializeRawValue(val, depth + 1, seen))
		end
		seen[v] = nil
		if count > 32 then
			table.insert(keys, '["__overseer_truncated"] = true')
		end
		return "{" .. table.concat(keys, ", ") .. "}"
	end
	if tv == "function" then
		return "nil --[[ function value cannot be serialized safely; replace manually ]]"
	end
	return "nil --[[ " .. tostring(rvType) .. " value not serializable ]]"
end
function TI:_rawModuleRequire(path, fallbackName)
	local service, rest = tostring(path or ""):match("^([^%.]+)%.(.+)$")
	if service and rest then
		local e = "game:GetService(" .. string.format("%q", service) .. ")"
		for part in rest:gmatch("[^%.]+") do
			e = e .. ":WaitForChild(" .. string.format("%q", part) .. ")"
		end
		return "require(" .. e .. ")"
	end
	if fallbackName and fallbackName ~= "" then
		return 'require(game:GetService("ReplicatedStorage"):FindFirstChild('
			.. string.format("%q", fallbackName)
			.. ", true))"
	end
	return "nil"
end
function TI:_rawScriptTarget(path)
	local service, rest = tostring(path or ""):match("^([^%.]+)%.(.+)$")
	if not service or not rest then
		return "nil"
	end
	local expr = "game:GetService(" .. string.format("%q", service) .. ")"
	for part in rest:gmatch("[^%.]+") do
		expr = expr .. ":FindFirstChild(" .. string.format("%q", part) .. ")"
	end
	return expr
end
function TI:_rawTableExpr(patch)
	local base = "M"
	for _, part in ipairs(patch.PathStack or {}) do
		if type(part) == "string" and part:match("^[%a_][%w_]*$") then
			base = base .. "." .. part
		else
			base = base .. "[" .. self:_serializeRawValue(part) .. "]"
		end
	end
	return base
end
function TI:BuildRawPatchScript(idsToExport)
	local patches = {}
	if idsToExport then
		for _, id in ipairs(idsToExport) do
			local p = self.State.ActivePatches[id]
			if p then
				table.insert(patches, p)
			end
		end
	else
		for _, p in pairs(self.State.ActivePatches) do
			table.insert(patches, p)
		end
	end
	if #patches == 0 then
		return nil, "No patches to export"
	end
	table.sort(patches, function(a, b)
		return (a.Timestamp or 0) < (b.Timestamp or 0)
	end)
	local lines = {}
	local function L(x)
		lines[#lines + 1] = x or ""
	end
	local function indent(block, n)
		n = n or 1
		local pad = string.rep("\t", n)
		for line in block:gmatch("[^\n]*") do
			if line ~= "" then
				L(pad .. line)
			else
				L("")
			end
		end
	end
	L("-- Overseer Raw Patch Script")
	L("-- Generated: " .. (os.date and os.date("!%Y-%m-%d %H:%M:%S UTC") or tostring(tick())))
	L("-- Patch count: " .. tostring(#patches))
	L("-- This file replays the currently active patches against the live client.")
	L("")
	L('local Players = game:GetService("Players")')
	L('local RunService = game:GetService("RunService")')
	L("local LocalPlayer = Players.LocalPlayer")
	L("")
	L("local function _write(t, k, v)")
	L("\tif not t then return false end")
	L("\treturn pcall(function()")
	L("\t\tif setreadonly then pcall(setreadonly, t, false) end")
	L("\t\trawset(t, k, v)")
	L("\t\tif setreadonly then pcall(setreadonly, t, true) end")
	L("\tend)")
	L("end")
	L("")
	L("local function _setProperty(obj, prop, value)")
	L("\tif not obj then return false end")
	L("\treturn pcall(function() obj[prop] = value end)")
	L("end")
	L("")
	L("local function _setAttribute(obj, key, value)")
	L("\tif not obj then return false end")
	L("\treturn pcall(function() obj:SetAttribute(key, value) end)")
	L("end")
	L("")
	L("local function _freezeProperty(obj, prop, value)")
	L("\t_setProperty(obj, prop, value)")
	L("\treturn RunService.Heartbeat:Connect(function() _setProperty(obj, prop, value) end)")
	L("end")
	L("")
	L("local function _freezeAttribute(obj, key, value)")
	L("\t_setAttribute(obj, key, value)")
	L("\treturn RunService.Heartbeat:Connect(function() _setAttribute(obj, key, value) end)")
	L("end")
	L("")
	L("local function _hook(old, new)")
	L('\tif type(old) ~= "function" or type(new) ~= "function" then return false end')
	L("\tif hookfunction then return pcall(hookfunction, old, new) end")
	L("\tif replaceclosure then return pcall(replaceclosure, old, new) end")
	L("\treturn false")
	L("end")
	L("")
	local modules = {}
	local moduleOrder = {}
	for _, p in ipairs(patches) do
		if not p.IsInstancePatch then
			local key = p.RootScriptPath or p.RootScriptName or "__unknown__"
			if not modules[key] then
				modules[key] =
					{ path = p.RootScriptPath, name = p.RootScriptName, class = p.RootScriptClass, patches = {} }
				moduleOrder[#moduleOrder + 1] = key
			end
			modules[key].patches[#modules[key].patches + 1] = p
		end
	end
	for _, p in ipairs(patches) do
		if p.IsInstancePatch and p.TargetExpr then
			L("-- Instance patch: " .. tostring(p.Instance and p.Instance.Name or p.Key))
			L("do")
			L("\tlocal _target = " .. p.TargetExpr)
			L("\tif _target then")
			if p.Kind == "instance_attribute" then
				L("\t\tlocal _value = " .. self:_serializeRawValue(p.NewValue))
				if p.Frozen then
					L("\t\t_freezeAttribute(_target, " .. string.format("%q", p.Attribute) .. ", _value)")
				else
					L("\t\t_setAttribute(_target, " .. string.format("%q", p.Attribute) .. ", _value)")
				end
			else
				L("\t\tlocal _value = " .. self:_serializeRawValue(p.NewValue))
				if p.Frozen then
					L("\t\t_freezeProperty(_target, " .. string.format("%q", p.Property) .. ", _value)")
				else
					L("\t\t_setProperty(_target, " .. string.format("%q", p.Property) .. ", _value)")
				end
			end
			L("\tend")
			L("end")
			L("")
		end
	end
	for _, key in ipairs(moduleOrder) do
		local g = modules[key]
		L(
			"-- Script runtime patches: "
				.. tostring(g.name or key)
				.. " ["
				.. tostring(g.class or "unknown class")
				.. "]"
		)
		L("do")
		L(
			"\tlocal _scriptTarget = (function() local ok, value = pcall(function() return "
				.. self:_rawScriptTarget(g.path)
				.. " end); if ok then return value end end)()"
		)
		if g.class == "ModuleScript" then
			L("\tlocal M = nil")
			L(
				"\tif _scriptTarget then local _ok, _result = pcall(require, _scriptTarget); if _ok then M = _result end end"
			)
		else
			L("\tlocal M = {} -- LocalScript/Script environments are patched through matching closures")
		end
		L("\tif M then")
		for _, p in ipairs(g.patches) do
			local keyStr = self:_serializeRawValue(p.Key)
			local valStr = self:_serializeRawValue(p.NewValue)
			local tbl = self:_rawTableExpr(p)
			L("")
			L("\t\t-- " .. tostring(p.Key) .. (p.Frozen and " [FROZEN]" or ""))
			if p.IsLSPatch and p.HookMethod == "setupvalue" then
				L("\t\tif getgc and setupvalue then")
				L("\t\t\tfor _, fn in ipairs(getgc(false) or {}) do")
				L('\t\t\t\tif type(fn) == "function" and getfenv then')
				L("\t\t\t\t\tpcall(function()")
				L("\t\t\t\t\t\tlocal env = getfenv(fn)")
				L('\t\t\t\t\t\tif type(env) == "table" and env.script == _scriptTarget then')
				L("\t\t\t\t\t\t\tsetupvalue(fn, " .. tostring(p.LSUVIndex or 1) .. ", " .. valStr .. ")")
				L("\t\t\t\t\t\tend")
				L("\t\t\t\t\tend)")
				L("\t\t\t\tend")
				L("\t\t\tend")
				L("\t\tend")
			elseif p.IsLSPatch and p.HookMethod == "fenv" then
				L("\t\tif getgc and getfenv then")
				L("\t\t\tfor _, fn in ipairs(getgc(false) or {}) do")
				L('\t\t\t\tif type(fn) == "function" then')
				L("\t\t\t\t\tpcall(function()")
				L("\t\t\t\t\t\tlocal env = getfenv(fn)")
				L('\t\t\t\t\t\tif type(env) == "table" and env.script == _scriptTarget then')
				L("\t\t\t\t\t\t\t_write(env, " .. keyStr .. ", " .. valStr .. ")")
				L("\t\t\t\t\t\tend")
				L("\t\t\t\t\tend)")
				L("\t\t\t\tend")
				L("\t\t\tend")
				L("\t\tend")
			elseif p.HookMethod == "hookfunction" then
				L("\t\tlocal _old = rawget(" .. tbl .. ", " .. keyStr .. ")")
				L("\t\tlocal _new = " .. valStr)
				L("\t\tif _new then")
				L("\t\t\tif not _hook(_old, _new) then _write(" .. tbl .. ", " .. keyStr .. ", _new) end")
				L("\t\tend")
			elseif p.Frozen then
				L("\t\tlocal _value = " .. valStr)
				L("\t\t_freezeProperty(" .. tbl .. ", " .. keyStr .. ", _value)")
			else
				L("\t\t_write(" .. tbl .. ", " .. keyStr .. ", " .. valStr .. ")")
			end
		end
		L("\tend")
		L("end")
		L("")
	end
	L("return true")
	return table.concat(lines, "\n"), patches
end
function TI:_patchIds(idsToExport)
	local ids = {}
	if idsToExport then
		for _, id in ipairs(idsToExport) do
			if self.State.ActivePatches[id] then
				ids[#ids + 1] = id
			end
		end
	else
		for id in pairs(self.State.ActivePatches) do
			ids[#ids + 1] = id
		end
	end
	table.sort(ids, function(a, b)
		local pa, pb = self.State.ActivePatches[a], self.State.ActivePatches[b]
		return (pa and pa.Timestamp or 0) < (pb and pb.Timestamp or 0)
	end)
	return ids
end
function TI:_patchProjectName(name)
	name = tostring(name or "OverseerPatchProject")
	name = name:gsub("[^%w%._%- ]", ""):gsub("%s+", "_")
	if name == "" then
		name = "OverseerPatchProject"
	end
	return name
end
function TI:_projectFileHeader(name, purpose)
	return table.concat({
		"-- " .. tostring(name),
		"-- Zukas Patch",
		"-- " .. tostring(purpose or "Runtime patch project"),
		"-- Created: " .. (os.date and os.date("!%Y-%m-%d %H:%M:%S UTC") or tostring(tick())),
		"",
	}, "\n")
end
function TI:BuildPatchScriptProject(idsToExport, projectName)
	local ids = self:_patchIds(idsToExport)
	if #ids == 0 then
		return nil, "No patches to put into a project"
	end
	projectName = self:_patchProjectName(projectName)
	local patches = {}
	for _, id in ipairs(ids) do
		patches[#patches + 1] = self.State.ActivePatches[id]
	end
	local raw = self:BuildRawPatchScript(ids)
	if type(raw) ~= "string" then
		return nil, "Unable to build patch runtime"
	end
	local targetLines = {
		self:_projectFileHeader("targets.lua", "Target manifest for this patch project."),
		"return {",
		"\tProject = " .. string.format("%q", projectName) .. ",",
		"\tPatchCount = " .. tostring(#patches) .. ",",
		"\tTargets = {",
	}
	local seenTargets = {}
	for _, p in ipairs(patches) do
		local key = p.TargetExpr
			or p.RootScriptPath
			or p.RootScriptName
			or p.Instance and p.Instance:GetFullName()
			or p.Key
		if key and not seenTargets[tostring(key)] then
			seenTargets[tostring(key)] = true
			targetLines[#targetLines + 1] = "\t\t" .. string.format("%q", tostring(key)) .. ","
		end
	end
	targetLines[#targetLines + 1] = "\t},"
	targetLines[#targetLines + 1] = "}"
	local patchLines = {
		self:_projectFileHeader("patches.lua", "Generated patch payload."),
		raw,
	}
	local initLines = {
		self:_projectFileHeader("init.lua", "Project entry point."),
		"local PROJECT = { Name = " .. string.format("%q", projectName) .. ", Root = " .. string.format(
			"%q",
			projectName
		) .. " }",
		"local function _load(rel)",
		"\tlocal ok, chunk = pcall(function()",
		"\t\tif loadfile then return loadfile(rel) end",
		'\t\tif readfile and loadstring then return loadstring(readfile(rel), "@" .. rel) end',
		'\t\terror("No local file loader is available; run patches.lua directly or paste its source.")',
		"\tend)",
		'\tif not ok or type(chunk) ~= "function" then return nil, chunk end',
		"\treturn chunk",
		"end",
		"",
		'local chunk, err = _load(PROJECT.Root .. "/patches.lua")',
		"if not chunk then",

		'\twarn("[Overseer] Project loader: " .. tostring(err))',
		"\treturn false",
		"end",
		"local ok, result = pcall(chunk)",
		"if not ok then",
		'\twarn("[Overseer] Patch project failed: " .. tostring(result))',
		"\treturn false",
		"end",
		"return result ~= false",
	}
	local groups = {}
	for _, id in ipairs(ids) do
		local p = self.State.ActivePatches[id]
		local group = p and (p.ProjectGroup or p.Group or "Default") or "Default"
		groups[group] = (groups[group] or 0) + 1
	end
	local manifest = {
		self:_projectFileHeader("project.lua", "Human-readable project manifest."),
		"return {",
		"\tName = " .. string.format("%q", projectName) .. ",",
		"\tVersion = 1,",
		"\tPatchCount = " .. tostring(#patches) .. ",",
		"\tGroups = {",
	}
	for name, count in pairs(groups) do
		manifest[#manifest + 1] = "\t\t[" .. string.format("%q", tostring(name)) .. "] = " .. tostring(count) .. ","
	end
	manifest[#manifest + 1] = "\t},"
	manifest[#manifest + 1] = '\tFiles = { "init.lua", "patches.lua", "targets.lua", "project.lua" },'
	manifest[#manifest + 1] = "}"
	return {
		Name = projectName,
		PatchCount = #patches,
		Ids = ids,
		Files = {
			["init.lua"] = table.concat(initLines, "\n"),
			["patches.lua"] = table.concat(patchLines, "\n"),
			["targets.lua"] = table.concat(targetLines, "\n"),
			["project.lua"] = table.concat(manifest, "\n"),
		},
	}
end
function TI:_savePatchScriptProject(project)
	if not project or not project.Files then
		return false, "No project"
	end
	if not writefile then
		return false, "writefile unavailable"
	end
	local root = self:_patchProjectName(project.Name)
	if makefolder then
		pcall(makefolder, root)
	end
	local count = 0
	for name, body in pairs(project.Files) do
		local path = root .. "/" .. name
		if pcall(writefile, path, body) then
			count += 1
		end
	end
	return count == #{ "init.lua", "patches.lua", "targets.lua", "project.lua" }, root
end
function TI:OpenPatchProjectBuilder(idsToExport)
	local gui = self.State.UI
	if not gui or not gui.Main then
		return
	end
	local ids = self:_patchIds(idsToExport)
	if #ids == 0 then
		self:_showNotification("No patches selected for project", "warning")
		return
	end
	local project = self:BuildPatchScriptProject(ids, "OverseerPatchProject")
	if not project then
		self:_showNotification("Unable to build patch project", "warning")
		return
	end
	self.State.CurrentPatchProject = project
	if gui.PatchProjectEditor then
		gui.PatchProjectEditor:Destroy()
	end
	local overlay = Instance.new("Frame")
	overlay.Name = "PatchProjectEditor"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.BackgroundColor3 = Color3.fromRGB(5, 4, 7)
	overlay.BackgroundTransparency = 0.05
	overlay.ZIndex = 120
	overlay.Parent = gui.Main
	local panel = Instance.new("Frame", overlay)
	panel.Size = UDim2.new(0.92, 0, 0.9, 0)
	panel.Position = UDim2.new(0.04, 0, 0.05, 0)
	panel.BackgroundColor3 = self.Config.BG_PANEL
	panel.BorderSizePixel = 0
	panel.ZIndex = 121
	self:_createBorder(panel, true)
	local header = Instance.new("Frame", panel)
	header.Size = UDim2.new(1, 0, 0, 42)
	header.BackgroundColor3 = self.Config.BG_DARK
	header.BorderSizePixel = 0
	header.ZIndex = 122
	local title = Instance.new("TextLabel", header)
	title.Size = UDim2.new(1, -310, 0, 22)
	title.Position = UDim2.fromOffset(10, 3)
	title.BackgroundTransparency = 1
	title.Text = "PATCH PROJECT  //  " .. project.Name
	title.TextColor3 = self.Config.TEXT_BLACK
	title.Font = Enum.Font.GothamBold
	title.TextSize = 12
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 123
	local sub = Instance.new("TextLabel", header)
	sub.Size = UDim2.new(1, -310, 0, 15)
	sub.Position = UDim2.fromOffset(10, 24)
	sub.BackgroundTransparency = 1
	sub.Text = tostring(project.PatchCount) .. " patches  •  4-file project  •  editable"
	sub.TextColor3 = self.Config.TEXT_GRAY
	sub.Font = Enum.Font.Code
	sub.TextSize = 8
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.ZIndex = 123
	local nameBox = Instance.new("TextBox", header)
	nameBox.Size = UDim2.fromOffset(150, 22)
	nameBox.Position = UDim2.new(1, -300, 0, 10)
	nameBox.BackgroundColor3 = self.Config.BG_WHITE
	nameBox.TextColor3 = self.Config.TEXT_BLACK
	nameBox.Text = project.Name
	nameBox.ClearTextOnFocus = false
	nameBox.Font = Enum.Font.Code
	nameBox.TextSize = 9
	nameBox.ZIndex = 123
	self:_createBorder(nameBox, true)
	nameBox.FocusLost:Connect(function()
		local newName = self:_patchProjectName(nameBox.Text)
		nameBox.Text = newName
		project.Name = newName
		title.Text = "PATCH PROJECT  //  " .. newName
		if project.Files["project.lua"] then
			project.Files["project.lua"] =
				project.Files["project.lua"]:gsub('Name = "[^"]*"', "Name = " .. string.format("%q", newName), 1)
		end
	end)
	local fileBar = Instance.new("Frame", panel)
	fileBar.Size = UDim2.new(1, 0, 0, 28)
	fileBar.Position = UDim2.fromOffset(0, 42)
	fileBar.BackgroundColor3 = self.Config.BG_DARK
	fileBar.BorderSizePixel = 0
	fileBar.ZIndex = 122
	local editor
	local selectedFile = "init.lua"
	local fileButtons = {}
	local function selectFile(file)
		selectedFile = file
		if editor then
			editor.Text = project.Files[file] or ""
		end
		for n, b in pairs(fileButtons) do
			b.BackgroundColor3 = n == file and self.Config.BG_LIGHT or self.Config.BG_PANEL
		end
	end
	local x = 6
	for _, file in ipairs({ "init.lua", "patches.lua", "targets.lua", "project.lua" }) do
		local b = self:_createButton(fileBar, file, UDim2.fromOffset(92, 22), UDim2.fromOffset(x, 3), function()
			selectFile(file)
		end)
		b.ZIndex = 123
		b.TextSize = 8
		fileButtons[file] = b
		x += 95
	end
	local copy = self:_createButton(header, "Copy File", UDim2.fromOffset(64, 22), UDim2.new(1, -142, 0, 10), function()
		local text = editor and editor.Text or ""
		pcall(function()
			if setclipboard then
				setclipboard(text)
			elseif toclipboard then
				toclipboard(text)
			else
				error("clipboard unavailable")
			end
		end)
		self:_showNotification("Copied " .. selectedFile, "success")
	end)
	copy.ZIndex = 123
	copy.TextSize = 8
	local save = self:_createButton(
		header,
		"Save Project",
		UDim2.fromOffset(76, 22),
		UDim2.new(1, -220, 0, 10),
		function()
			if editor then
				project.Files[selectedFile] = editor.Text
			end
			local ok, result = self:_savePatchScriptProject(project)
			self:_showNotification(
				ok and ("Saved project → " .. tostring(result)) or tostring(result),
				ok and "success" or "warning"
			)
		end
	)
	save.ZIndex = 123
	save.TextSize = 8
	local close = self:_createButton(header, "Close", UDim2.fromOffset(54, 22), UDim2.new(1, -60, 0, 10), function()
		if editor then
			project.Files[selectedFile] = editor.Text
		end
		overlay:Destroy()
		self.State.UI.PatchProjectEditor = nil
	end)
	close.ZIndex = 123
	close.TextSize = 8
	editor = Instance.new("TextBox", panel)
	editor.Size = UDim2.new(1, -16, 1, -112)
	editor.Position = UDim2.fromOffset(8, 78)
	editor.BackgroundColor3 = Color3.fromRGB(8, 8, 11)
	editor.TextColor3 = Color3.fromRGB(225, 220, 224)
	editor.Text = project.Files[selectedFile]
	editor.ClearTextOnFocus = false
	editor.MultiLine = true
	editor.TextWrapped = false
	editor.TextXAlignment = Enum.TextXAlignment.Left
	editor.TextYAlignment = Enum.TextYAlignment.Top
	editor.Font = Enum.Font.Code
	editor.TextSize = 11
	editor.TextEditable = true
	editor.ZIndex = 122
	editor.ScrollBarThickness = 6
	self:_createBorder(editor, true)
	local footer = Instance.new("TextLabel", panel)
	footer.Size = UDim2.new(1, -16, 0, 24)
	footer.Position = UDim2.new(0, 8, 1, -30)
	footer.BackgroundTransparency = 1
	footer.Text = "Project files are editable. Save Project creates a folder when makefolder/writefile are available."
	footer.TextColor3 = self.Config.TEXT_GRAY
	footer.Font = Enum.Font.Code
	footer.TextSize = 8
	footer.TextXAlignment = Enum.TextXAlignment.Left
	footer.ZIndex = 122
	self.State.UI.PatchProjectEditor = overlay
	self.State.UI.PatchProjectEditorBox = editor
	selectFile("init.lua")
end
function TI:OpenPatchScriptBuilder(idsToExport, sourceOverride, titleOverride, footerOverride)
	local source, patchesOrErr = sourceOverride, nil
	if not source then
		source, patchesOrErr = self:BuildRawPatchScript(idsToExport)
	end
	if not source then
		self:_showNotification(patchesOrErr or "Unable to build script", "warning")
		return
	end
	local gui = self.State.UI
	if not gui or not gui.Main then
		return
	end
	if gui.RawPatchEditor then
		gui.RawPatchEditor:Destroy()
	end
	local overlay = Instance.new("Frame")
	overlay.Name = "RawPatchEditor"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.BackgroundColor3 = Color3.fromRGB(5, 4, 7)
	overlay.BackgroundTransparency = 0.08
	overlay.ZIndex = 100
	overlay.Parent = gui.Main
	self:_createBorder(overlay, true)
	local panel = Instance.new("Frame", overlay)
	panel.Size = UDim2.new(0.88, 0, 0.88, 0)
	panel.Position = UDim2.new(0.06, 0, 0.06, 0)
	panel.BackgroundColor3 = self.Config.BG_PANEL
	panel.BorderSizePixel = 0
	panel.ZIndex = 101
	self:_createBorder(panel, true)
	local header = Instance.new("Frame", panel)
	header.Size = UDim2.new(1, 0, 0, 34)
	header.BackgroundColor3 = self.Config.BG_DARK
	header.BorderSizePixel = 0
	header.ZIndex = 102
	local h = Instance.new("TextLabel", header)
	h.Size = UDim2.new(1, -180, 1, 0)
	h.Position = UDim2.fromOffset(10, 0)
	h.BackgroundTransparency = 1
	h.Text = titleOverride or "PATCH SCRIPT BUILDER  //  RAW LUA"
	h.TextColor3 = self.Config.TEXT_BLACK
	h.Font = Enum.Font.GothamBold
	h.TextSize = 12
	h.TextXAlignment = Enum.TextXAlignment.Left
	h.ZIndex = 103
	local close = self:_createButton(header, "Close", UDim2.fromOffset(50, 22), UDim2.new(1, -56, 0, 6), function()
		overlay:Destroy()
		self.State.UI.RawPatchEditor = nil
	end)
	close.ZIndex = 103
	local copy = self:_createButton(header, "Copy", UDim2.fromOffset(50, 22), UDim2.new(1, -112, 0, 6), function()
		local current = editor and editor.Text or source
		local ok = pcall(function()
			if setclipboard then
				setclipboard(current)
			elseif toclipboard then
				toclipboard(current)
			else
				error("clipboard unavailable")
			end
		end)
		self:_showNotification(
			ok and "Raw Lua copied to clipboard" or "Clipboard unavailable",
			ok and "success" or "warning"
		)
	end)
	copy.ZIndex = 103
	local save = self:_createButton(header, "Save", UDim2.fromOffset(50, 22), UDim2.new(1, -168, 0, 6), function()
		local current = editor and editor.Text or source
		local fname = "overseer_patch_script_"
			.. (os.date and os.date("%Y%m%d_%H%M%S") or tostring(math.floor(tick())))
			.. ".lua"
		local ok = false
		if writefile then
			ok = pcall(writefile, fname, current)
		end
		self:_showNotification(ok and ("Saved " .. fname) or "writefile unavailable", ok and "success" or "warning")
	end)
	save.ZIndex = 103
	local editor = Instance.new("TextBox", panel)
	editor.Size = UDim2.new(1, -16, 1, -72)
	editor.Position = UDim2.fromOffset(8, 42)
	editor.BackgroundColor3 = Color3.fromRGB(8, 8, 11)
	editor.TextColor3 = Color3.fromRGB(225, 220, 224)
	editor.PlaceholderColor3 = self.Config.TEXT_GRAY
	editor.Text = source
	editor.ClearTextOnFocus = false
	editor.MultiLine = true
	editor.TextWrapped = false
	editor.TextXAlignment = Enum.TextXAlignment.Left
	editor.TextYAlignment = Enum.TextYAlignment.Top
	editor.Font = Enum.Font.Code
	editor.TextSize = 12
	editor.TextEditable = true
	editor.ZIndex = 102
	editor.ScrollBarThickness = 6
	self:_createBorder(editor, true)
	local footer = Instance.new("TextLabel", panel)
	footer.Size = UDim2.new(1, -16, 0, 22)
	footer.Position = UDim2.new(0, 8, 1, -28)
	footer.BackgroundTransparency = 1
	footer.Text = footerOverride
		or (
			tostring(#(patchesOrErr or {}))
			.. " patches  •  editable source  •  Save writes the edited .lua  •  Copy copies the edited source"
		)
	footer.TextColor3 = self.Config.TEXT_GRAY
	footer.Font = Enum.Font.Code
	footer.TextSize = 9
	footer.TextXAlignment = Enum.TextXAlignment.Left
	footer.ZIndex = 102
	self.State.UI.RawPatchEditor = overlay
	self.State.UI.RawPatchEditorBox = editor
end
function TI:ExportPatches(idsToExport)
	local source, patchesOrErr = self:BuildRawPatchScript(idsToExport)
	if not source then
		self:_showNotification(patchesOrErr or "No patches to export", "warning")
		return
	end
	local patches = patchesOrErr
	local fname = "overseer_patches_"
		.. (os.date and os.date("%Y%m%d_%H%M%S") or tostring(math.floor(tick())))
		.. ".lua"
	local saved, clipped = false, false
	if writefile then
		saved = pcall(writefile, fname, source)
	end
	clipped = pcall(function()
		if setclipboard then
			setclipboard(source)
		elseif toclipboard then
			toclipboard(source)
		else
			error("clipboard unavailable")
		end
	end)
	local msg = "Built raw Lua: " .. tostring(#patches) .. " patch(es)"
	if saved then
		msg = msg .. " → " .. fname
	end
	if clipped then
		msg = msg .. " + clipboard"
	end
	self:_showNotification(msg, "success")
end
function TI:SelectAllPatches()
	for id in pairs(self.State.ActivePatches) do
		self.State.SelectedPatches[id] = true
	end
	self:RefreshPatchList()
	local sel = 0
	for _ in pairs(self.State.SelectedPatches) do
		sel += 1
	end
	if self.State.UI and self.State.UI.PatchSelCount then
		self.State.UI.PatchSelCount.Text = sel > 0 and (sel .. " sel") or ""
	end
	self:_showNotification("Selected " .. sel .. " patch(es)", "info")
end
function TI:RemoveSelectedPatches()
	local toRemove = {}
	for id in pairs(self.State.SelectedPatches) do
		table.insert(toRemove, id)
	end
	if #toRemove == 0 then
		self:_showNotification("No patches selected", "warning")
		return
	end
	for _, id in ipairs(toRemove) do
		self:RemovePatch(id)
	end
	self.State.SelectedPatches = {}
	if self.State.UI and self.State.UI.PatchSelCount then
		self.State.UI.PatchSelCount.Text = ""
	end
	self:_showNotification("Removed " .. #toRemove .. " patch(es)", "success")
end
function TI:OpenPatchWorkbench()
	local ui = self.State.UI
	if not ui or not ui.ScreenGui then
		return false
	end
	if ui.PatchWorkbench then
		pcall(function()
			ui.PatchWorkbench:Destroy()
		end)
	end
	local modal = Instance.new("Frame")
	modal.Name = "PatchWorkbench"
	modal.Size = UDim2.new(0.82, 0, 0.78, 0)
	modal.Position = UDim2.new(0.09, 0, 0.11, 0)
	modal.BackgroundColor3 = self.Config.BG_PANEL
	modal.BorderSizePixel = 0
	modal.ZIndex = 700
	modal.Parent = ui.ScreenGui
	ui.PatchWorkbench = modal
	self:_createBorder(modal, false)
	local title = Instance.new("TextLabel", modal)
	title.Size = UDim2.new(1, -48, 0, 30)
	title.Position = UDim2.fromOffset(12, 4)
	title.BackgroundTransparency = 1
	title.Text = "PATCH WORKBENCH  /  inspect · edit · reapply · rollback"
	title.TextColor3 = self.Config.TEXT_BLACK
	title.Font = Enum.Font.GothamBold
	title.TextSize = 13
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 701
	local close = self:_createButton(modal, "X", UDim2.fromOffset(28, 24), UDim2.new(1, -34, 0, 6), function()
		if modal.Parent then
			modal:Destroy()
		end
		if ui.PatchWorkbench == modal then
			ui.PatchWorkbench = nil
		end
		ui.PatchWorkbenchRefresh = nil
	end)
	close.ZIndex = 702
	local search = Instance.new("TextBox", modal)
	search.Name = "PatchSearch"
	search.Size = UDim2.new(0.40, -18, 0, 26)
	search.Position = UDim2.fromOffset(10, 38)
	search.BackgroundColor3 = self.Config.BG_WHITE
	search.BorderSizePixel = 0
	search.TextColor3 = self.Config.TEXT_BLACK
	search.PlaceholderColor3 = self.Config.TEXT_GRAY
	search.PlaceholderText = "Search by key, ID, target, type, or status…"
	search.Text = ""
	search.ClearTextOnFocus = false
	search.Font = Enum.Font.Code
	search.TextSize = 10
	search.TextXAlignment = Enum.TextXAlignment.Left
	search.ZIndex = 701
	self:_createBorder(search, true)
	local summary = Instance.new("TextLabel", modal)
	summary.Size = UDim2.new(0.40, -18, 0, 18)
	summary.Position = UDim2.fromOffset(10, 66)
	summary.BackgroundTransparency = 1
	summary.TextColor3 = self.Config.TEXT_GRAY
	summary.Font = Enum.Font.Code
	summary.TextSize = 9
	summary.TextXAlignment = Enum.TextXAlignment.Left
	summary.ZIndex = 701
	local list = Instance.new("ScrollingFrame", modal)
	list.Name = "PatchWorkbenchList"
	list.Size = UDim2.new(0.40, -18, 1, -104)
	list.Position = UDim2.fromOffset(10, 86)
	list.BackgroundColor3 = self.Config.BG_DARK
	list.BorderSizePixel = 0
	list.ScrollBarThickness = 5
	list.ScrollBarImageColor3 = self.Config.ACCENT
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.CanvasSize = UDim2.new(0, 0, 0, 0)
	list.ZIndex = 701
	self:_createBorder(list, true)
	local layout = Instance.new("UIListLayout", list)
	layout.Padding = UDim.new(0, 3)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	local pad = Instance.new("UIPadding", list)
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingLeft = UDim.new(0, 4)
	pad.PaddingRight = UDim.new(0, 4)
	pad.PaddingBottom = UDim.new(0, 4)
	local detail = Instance.new("Frame", modal)
	detail.Name = "PatchWorkbenchDetails"
	detail.Size = UDim2.new(0.60, -2, 1, -48)
	detail.Position = UDim2.new(0.40, 2, 0, 38)
	detail.BackgroundColor3 = self.Config.BG_DARK
	detail.BorderSizePixel = 0
	detail.ZIndex = 701
	self:_createBorder(detail, true)
	local detailTitle = Instance.new("TextLabel", detail)
	detailTitle.Size = UDim2.new(1, -16, 0, 26)
	detailTitle.Position = UDim2.fromOffset(8, 6)
	detailTitle.BackgroundTransparency = 1
	detailTitle.Text = "Select a patch"
	detailTitle.TextColor3 = self.Config.TEXT_BLACK
	detailTitle.Font = Enum.Font.GothamBold
	detailTitle.TextSize = 12
	detailTitle.TextXAlignment = Enum.TextXAlignment.Left
	detailTitle.TextTruncate = Enum.TextTruncate.AtEnd
	detailTitle.ZIndex = 702
	local detailsText = Instance.new("TextLabel", detail)
	detailsText.Name = "PatchDetailsText"
	detailsText.Size = UDim2.new(1, -16, 1, -112)
	detailsText.Position = UDim2.fromOffset(8, 36)
	detailsText.BackgroundColor3 = self.Config.BG_PANEL
	detailsText.BackgroundTransparency = 0
	detailsText.BorderSizePixel = 0
	detailsText.Text =
		"Choose a patch from the list to inspect its target, original value, current value, replacement, and status."
	detailsText.TextColor3 = self.Config.TEXT_BLACK
	detailsText.Font = Enum.Font.Code
	detailsText.TextSize = 10
	detailsText.TextXAlignment = Enum.TextXAlignment.Left
	detailsText.TextYAlignment = Enum.TextYAlignment.Top
	detailsText.TextWrapped = true
	detailsText.ZIndex = 702
	local dpad = Instance.new("UIPadding", detailsText)
	dpad.PaddingTop = UDim.new(0, 8)
	dpad.PaddingLeft = UDim.new(0, 8)
	dpad.PaddingRight = UDim.new(0, 8)
	dpad.PaddingBottom = UDim.new(0, 8)
	self:_createBorder(detailsText, true)
	local actionBar = Instance.new("Frame", detail)
	actionBar.Size = UDim2.new(1, -16, 0, 32)
	actionBar.Position = UDim2.new(0, 8, 1, -40)
	actionBar.BackgroundTransparency = 1
	actionBar.ZIndex = 702
	local selectedId = nil
	local refreshRows, refreshDetails
	local function button(label, x, width, callback, color)
		local b = self:_createButton(actionBar, label, UDim2.new(0, width, 0, 26), UDim2.new(0, x, 0, 2), callback)
		b.ZIndex = 703
		b.TextSize = 9
		if color then
			b.BackgroundColor3 = color
		end
		return b
	end
	button("EDIT", 0, 58, function()
		if selectedId and self.State.ActivePatches[selectedId] then
			self:OpenPatchEditor(selectedId)
		end
	end, Color3.fromRGB(255, 215, 150))
	button("REAPPLY", 62, 66, function()
		if selectedId then
			local ok, err = self:ReapplyPatch(selectedId)
			if not ok then
				self:_showNotification("Reapply failed: " .. tostring(err), "error")
			end
			refreshDetails()
			refreshRows()
		end
	end, Color3.fromRGB(170, 220, 255))
	button("FREEZE", 132, 58, function()
		if selectedId then
			local ok, err = self:ToggleFreeze(selectedId)
			if not ok then
				self:_showNotification("Freeze failed: " .. tostring(err), "error")
			end
			refreshDetails()
			refreshRows()
		end
	end, Color3.fromRGB(255, 225, 225))
	button("ROLLBACK", 194, 72, function()
		if selectedId then
			local oldId = selectedId
			local ok, err = self:RemovePatch(oldId)
			if ok then
				selectedId = nil
			else
				self:_showNotification("Rollback failed: " .. tostring(err), "error")
			end
			refreshRows()
			refreshDetails()
		end
	end, Color3.fromRGB(255, 190, 190))
	button("COPY ID", 270, 62, function()
		if selectedId then
			local ok = pcall(function()
				if setclipboard then
					setclipboard(tostring(selectedId))
				elseif toclipboard then
					toclipboard(tostring(selectedId))
				else
					error("clipboard unavailable")
				end
			end)
			self:_showNotification(ok and "Patch ID copied" or "Clipboard unavailable", ok and "success" or "warning")
		end
	end, Color3.fromRGB(210, 210, 230))
	local function valueString(value)
		local ok, result = pcall(function()
			return self:_objectValueString(value)
		end)
		if ok then
			return tostring(result)
		end
		local ok2, result2 = pcall(tostring, value)
		return ok2 and tostring(result2) or "<unreadable>"
	end
	refreshDetails = function()
		local patch = selectedId and self.State.ActivePatches[selectedId]
		if not patch then
			detailTitle.Text = "Select a patch"
			detailsText.Text = "No patch selected. Choose an entry from the left to inspect it."
			return
		end
		local status = self:GetPatchStatus(selectedId) or {}
		local targetType = status.TargetType
			or (patch.IsInstancePatch and "Instance" or (patch.IsLSPatch and "Closure" or "Table"))
		local targetName = patch.IsInstancePatch
				and (patch.Instance and patch.Instance:GetFullName() or "<destroyed instance>")
			or (
				patch.IsLSPatch and (tostring(patch.LSClosure) .. " upvalue " .. tostring(patch.LSUVIndex or patch.Key))
				or (tostring(patch.RootScriptPath or "table") .. " → " .. tostring(patch.Key))
			)
		detailTitle.Text = tostring(patch.Key) .. "  /  " .. targetType
		local lines = {
			"ID: " .. tostring(patch.ID),
			"TARGET: " .. tostring(targetName),
			"KIND: " .. tostring(patch.Kind or targetType) .. "    TYPE: " .. type(patch.NewValue),
			"STATE: "
				.. (patch.Frozen and "FROZEN" or "ACTIVE")
				.. "    MATCH: "
				.. (status.MatchesPatch and "YES" or (status.Readable and "NO / OVERWRITTEN" or "UNKNOWN")),
			"",
			"ORIGINAL VALUE:",
			valueString(patch.Original),
			"",
			"CURRENT VALUE:",
			valueString(status.CurrentValue),
			"",
			"REPLACEMENT VALUE:",
			valueString(patch.NewValue),
			"",
			"LAST WRITE: " .. tostring(patch.LastWrite or "never"),
			"LAST ERROR: " .. tostring(patch.LastError or "none"),
		}
		detailsText.Text = table.concat(lines, "\n")
	end
	refreshRows = function()
		for _, child in ipairs(list:GetChildren()) do
			if not child:IsA("UIListLayout") and not child:IsA("UIPadding") then
				child:Destroy()
			end
		end
		local query = string.lower(search.Text or "")
		local patches = {}
		for id, patch in pairs(self.State.ActivePatches) do
			local status = self:GetPatchStatus(id) or {}
			local target = patch.IsInstancePatch and (patch.Instance and patch.Instance.Name or "instance")
				or (patch.IsLSPatch and "closure" or "table")
			local haystack = string.lower(
				table.concat(
					{
						tostring(id),
						tostring(patch.Key),
						tostring(target),
						tostring(type(patch.NewValue)),
						tostring(status.MatchesPatch),
						tostring(patch.LastError or ""),
					},
					" "
				)
			)
			if query == "" or haystack:find(query, 1, true) then
				patches[#patches + 1] = { Id = id, Patch = patch, Status = status }
			end
		end
		table.sort(patches, function(a, b)
			return tostring(a.Id) < tostring(b.Id)
		end)
		local frozen, drifted = 0, 0
		for _, entry in ipairs(patches) do
			if entry.Patch.Frozen then
				frozen += 1
			end
			if entry.Status.Readable and not entry.Status.MatchesPatch then
				drifted += 1
			end
			local id, patch, status = entry.Id, entry.Patch, entry.Status
			local row = Instance.new("TextButton", list)
			row.Name = "PatchEntry_" .. tostring(id)
			row.Size = UDim2.new(1, -4, 0, 42)
			row.BackgroundColor3 = id == selectedId and self.Config.ACCENT or self.Config.BG_PANEL
			row.BorderSizePixel = 0
			row.AutoButtonColor = false
			row.Text = ""
			row.LayoutOrder = #patches
			row.ZIndex = 702
			local name = Instance.new("TextLabel", row)
			name.Size = UDim2.new(1, -10, 0, 19)
			name.Position = UDim2.fromOffset(6, 3)
			name.BackgroundTransparency = 1
			name.Text = tostring(patch.Key)
				.. "  ·  "
				.. (
					patch.IsInstancePatch and (patch.Instance and patch.Instance.Name or "instance")
					or (patch.IsLSPatch and "closure" or "table")
				)
			name.TextColor3 = self.Config.TEXT_BLACK
			name.Font = Enum.Font.GothamBold
			name.TextSize = 10
			name.TextXAlignment = Enum.TextXAlignment.Left
			name.TextTruncate = Enum.TextTruncate.AtEnd
			name.ZIndex = 703
			local sub = Instance.new("TextLabel", row)
			sub.Size = UDim2.new(1, -10, 0, 15)
			sub.Position = UDim2.fromOffset(6, 22)
			sub.BackgroundTransparency = 1
			sub.Text = tostring(id)
				.. "  ·  "
				.. (patch.Frozen and "FROZEN" or "ACTIVE")
				.. "  ·  "
				.. (status.MatchesPatch and "MATCH" or (status.Readable and "DRIFT" or "UNKNOWN"))
			sub.TextColor3 = status.LastError and Color3.fromRGB(255, 100, 100) or self.Config.TEXT_GRAY
			sub.Font = Enum.Font.Code
			sub.TextSize = 8
			sub.TextXAlignment = Enum.TextXAlignment.Left
			sub.TextTruncate = Enum.TextTruncate.AtEnd
			sub.ZIndex = 703
			row.MouseButton1Click:Connect(function()
				selectedId = id
				refreshRows()
				refreshDetails()
			end)
		end
		summary.Text = #patches
			.. " shown  /  "
			.. tostring((function()
				local n = 0
				for _ in pairs(self.State.ActivePatches) do
					n += 1
				end
				return n
			end)())
			.. " total  ·  "
			.. frozen
			.. " frozen  ·  "
			.. drifted
			.. " drifted"
	end
	ui.PatchWorkbenchRefresh = function()
		if modal.Parent then
			refreshRows()
			refreshDetails()
		end
	end
	search:GetPropertyChangedSignal("Text"):Connect(refreshRows)
	refreshRows()
	refreshDetails()
	return true
end
function TI:OpenPatchEditor(patchId)
	local patch = self.State.ActivePatches[patchId]
	local ui = self.State.UI
	if not patch or not ui or not ui.ScreenGui then
		return false
	end
	if ui.PatchEditor then
		pcall(function()
			ui.PatchEditor:Destroy()
		end)
	end
	local modal = Instance.new("Frame")
	modal.Name = "PatchEditor"
	modal.Size = UDim2.fromOffset(360, 164)
	modal.Position = UDim2.new(0.5, -180, 0.5, -82)
	modal.BackgroundColor3 = self.Config.BG_DARK
	modal.BorderSizePixel = 0
	modal.ZIndex = 900
	modal.Parent = ui.ScreenGui
	ui.PatchEditor = modal
	self:_createBorder(modal, false)
	local title = Instance.new("TextLabel", modal)
	title.Size = UDim2.new(1, -16, 0, 26)
	title.Position = UDim2.fromOffset(8, 6)
	title.BackgroundTransparency = 1
	title.Text = "EDIT PATCH  /  " .. tostring(patch.Key)
	title.TextColor3 = self.Config.TEXT_BLACK
	title.Font = Enum.Font.GothamBold
	title.TextSize = 11
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 901
	local hint = Instance.new("TextLabel", modal)
	hint.Size = UDim2.new(1, -16, 0, 18)
	hint.Position = UDim2.fromOffset(8, 31)
	hint.BackgroundTransparency = 1
	hint.Text = "Current: " .. tostring(patch.NewValue):sub(1, 80) .. "  [" .. type(patch.NewValue) .. "]"
	hint.TextColor3 = self.Config.TEXT_GRAY
	hint.Font = Enum.Font.Code
	hint.TextSize = 9
	hint.TextXAlignment = Enum.TextXAlignment.Left
	hint.TextTruncate = Enum.TextTruncate.AtEnd
	hint.ZIndex = 901
	local input = Instance.new("TextBox", modal)
	input.Size = UDim2.new(1, -16, 0, 34)
	input.Position = UDim2.fromOffset(8, 55)
	input.BackgroundColor3 = self.Config.BG_WHITE
	input.BorderSizePixel = 0
	input.TextColor3 = self.Config.TEXT_BLACK
	input.Font = Enum.Font.Code
	input.TextSize = 11
	input.TextXAlignment = Enum.TextXAlignment.Left
	input.ClearTextOnFocus = false
	input.Text = type(patch.NewValue) == "string" and patch.NewValue or self:_objectValueString(patch.NewValue)
	input.PlaceholderText = "value (number, true/false, nil, string, or supported Roblox type)"
	input.ZIndex = 901
	self:_createBorder(input, true)
	local function close()
		if modal and modal.Parent then
			modal:Destroy()
		end
		if ui.PatchEditor == modal then
			ui.PatchEditor = nil
		end
	end
	local apply = self:_createButton(modal, "APPLY", UDim2.fromOffset(72, 24), UDim2.new(1, -158, 1, -34), function()
		local raw = input.Text
		local value, parseErr
		if raw:match("^%s*nil%s*$") then
			value = nil
		elseif patch.IsInstancePatch then
			local current
			local okCurrent = pcall(function()
				if patch.Kind == "instance_attribute" then
					current = patch.Instance:GetAttribute(patch.Attribute or patch.Key)
				else
					current = patch.Instance[patch.Property or patch.Key]
				end
			end)
			local expected = okCurrent and typeof(current) or "any"
			if expected == "nil" or expected == "Instance" or expected == "table" or expected == "function" then
				expected = "any"
			end
			if expected == "any" then
				value = self:ParseValue(raw, "any")
			else
				value, parseErr = self:_parseObjectValue(raw, expected)
			end
		else
			local expected = type(patch.NewValue)
			if expected == "function" and type(loadstring) == "function" then
				local source = raw
				if not source:match("^%s*return%s+") then
					source = "return " .. source
				end
				local compiler = loadstring
				local chunk, compileErr = compiler(source)
				if not chunk then
					parseErr = compileErr
				else
					local okValue, compiled = pcall(chunk)
					if okValue and type(compiled) == "function" then
						value = compiled
					else
						parseErr = "source must evaluate to a function"
					end
				end
			else
				if expected == "table" or expected == "function" or expected == "userdata" or expected == "thread" then
					expected = "any"
				end
				value = self:ParseValue(raw, expected)
			end
		end
		if (value == nil and raw:match("^%s*nil%s*$") == nil) or parseErr then
			self:_showNotification(
				"Could not parse value" .. (parseErr and (": " .. tostring(parseErr)) or ""),
				"error"
			)
			return
		end
		local ok, err = self:EditPatch(patchId, value)
		if ok then
			close()
		else
			self:_showNotification("Patch edit failed: " .. tostring(err), "error")
		end
	end)
	apply.ZIndex = 901
	local cancel = self:_createButton(modal, "CANCEL", UDim2.fromOffset(72, 24), UDim2.new(1, -80, 1, -34), close)
	cancel.ZIndex = 901
	input:CaptureFocus()
	return true
end
function TI:RefreshPatchList()
	if not self.State.UI then
		return
	end
	for _, c in ipairs(self.State.UI.PatchScroll:GetChildren()) do
		if not c:IsA("UIListLayout") then
			c:Destroy()
		end
	end
	local count = 0
	for id, patch in pairs(self.State.ActivePatches) do
		count += 1
		self:CreatePatchRow(id, patch)
	end
	self.State.UI.PatchCount.Text = "Patches: " .. count
	if self.State.UI.PatchWorkbenchRefresh then
		pcall(self.State.UI.PatchWorkbenchRefresh)
	end
end
function TI:CreatePatchRow(patchId, patch)
	local row = Instance.new("Frame", self.State.UI.PatchScroll)
	row.Size = UDim2.new(1, -2, 0, self.Config.ROW_HEIGHT)
	row.BackgroundColor3 = patch.Frozen and Color3.fromRGB(255, 220, 220) or self.Config.BG_WHITE
	row.BorderSizePixel = 0
	local isSelected = self.State.SelectedPatches[patchId] == true
	local selBox = Instance.new("TextButton", row)
	selBox.Size = UDim2.fromOffset(12, 12)
	selBox.Position = UDim2.new(0.02, -6, 0.5, -6)
	selBox.BackgroundColor3 = isSelected and self.Config.ACCENT or self.Config.BG_WHITE
	selBox.Text = isSelected and "✓" or ""
	selBox.TextColor3 = Color3.new(1, 1, 1)
	selBox.Font = Enum.Font.SourceSansBold
	selBox.TextSize = 8
	selBox.BorderSizePixel = 0
	selBox.AutoButtonColor = false
	self:_createBorder(selBox, true)
	selBox.MouseButton1Click:Connect(function()
		if self.State.SelectedPatches[patchId] then
			self.State.SelectedPatches[patchId] = nil
			selBox.BackgroundColor3 = self.Config.BG_WHITE
			selBox.Text = ""
		else
			self.State.SelectedPatches[patchId] = true
			selBox.BackgroundColor3 = self.Config.ACCENT
			selBox.Text = "!"
		end
		local sel = 0
		for _ in pairs(self.State.SelectedPatches) do
			sel += 1
		end
		if self.State.UI and self.State.UI.PatchSelCount then
			self.State.UI.PatchSelCount.Text = sel > 0 and (sel .. " sel") or ""
		end
	end)
	local freezeBox = Instance.new("TextButton", row)
	freezeBox.Size = UDim2.fromOffset(12, 12)
	freezeBox.Position = UDim2.new(0.12, -6, 0.5, -6)
	freezeBox.BackgroundColor3 = self.Config.BG_WHITE
	freezeBox.Text = patch.Frozen and "X" or ""
	freezeBox.TextColor3 = self.Config.FROZEN_RED
	freezeBox.Font = Enum.Font.SourceSansBold
	freezeBox.TextSize = 10
	freezeBox.BorderSizePixel = 0
	freezeBox.AutoButtonColor = false
	self:_createBorder(freezeBox, true)
	freezeBox.MouseButton1Click:Connect(function()
		self:ToggleFreeze(patchId)
	end)
	local keyLbl = Instance.new("TextLabel", row)
	keyLbl.Size = UDim2.new(0.35, -4, 1, 0)
	keyLbl.Position = UDim2.new(0.20, 2, 0, 0)
	keyLbl.BackgroundTransparency = 1
	keyLbl.Text = patch.IsInstancePatch and ((patch.Instance and patch.Instance.Name or "?") .. "." .. tostring(
		patch.Key
	)) or tostring(patch.Key)
	keyLbl.TextColor3 = self.Config.TEXT_BLACK
	keyLbl.Font = Enum.Font.SourceSans
	keyLbl.TextSize = 9
	keyLbl.TextXAlignment = Enum.TextXAlignment.Left
	keyLbl.TextTruncate = Enum.TextTruncate.AtEnd
	local valLbl = Instance.new("TextLabel", row)
	valLbl.Size = UDim2.new(0.20, -4, 1, 0)
	valLbl.Position = UDim2.new(0.55, 2, 0, 0)
	valLbl.BackgroundTransparency = 1
	valLbl.Text = tostring(patch.NewValue):sub(1, 20)
	valLbl.TextColor3 = self.Config.TEXT_BLACK
	valLbl.Font = Enum.Font.Code
	valLbl.TextSize = 9
	valLbl.TextXAlignment = Enum.TextXAlignment.Left
	valLbl.TextTruncate = Enum.TextTruncate.AtEnd
	local function buildSnippet()
		if patch.IsInstancePatch and patch.TargetExpr then
			local target = patch.TargetExpr
			local val = self:_serializeValue(patch.NewValue)
			if patch.Kind == "instance_attribute" then
				return "local _target = "
					.. target
					.. "\n_target:SetAttribute("
					.. string.format("%q", patch.Attribute)
					.. ", "
					.. val
					.. ")"
			end
			return "local _target = " .. target .. "\n_target[" .. string.format("%q", patch.Property) .. "] = " .. val
		end
		local keyStr
		if type(patch.Key) == "string" then
			keyStr = string.format("%q", patch.Key)
		else
			keyStr = tostring(patch.Key)
		end
		local valStr
		local vt = type(patch.NewValue)
		if vt == "string" then
			valStr = string.format("%q", patch.NewValue)
		elseif vt == "boolean" or vt == "number" then
			valStr = tostring(patch.NewValue)
		elseif vt == "nil" then
			valStr = "nil"
		else
			valStr = "-- [" .. vt .. ": " .. tostring(patch.NewValue) .. "]"
		end
		local lines = {}
		table.insert(lines, "-- Patch: " .. tostring(patch.Key))
		table.insert(lines, "-- Type:  " .. vt)
		if patch.Frozen then
			table.insert(lines, "-- [Frozen — value is kept on Heartbeat]")
			table.insert(lines, "RunService.Heartbeat:Connect(function()")
			table.insert(lines, "\tpcall(function()")
			table.insert(lines, "\t\tif setreadonly then setreadonly(tbl, false) end")
			table.insert(lines, "\t\trawset(tbl, " .. keyStr .. ", " .. valStr .. ")")
			table.insert(lines, "\t\tif setreadonly then setreadonly(tbl, true) end")
			table.insert(lines, "\tend)")
			table.insert(lines, "end)")
		else
			table.insert(lines, "pcall(function()")
			table.insert(lines, "\tif setreadonly then setreadonly(tbl, false) end")
			table.insert(lines, "\trawset(tbl, " .. keyStr .. ", " .. valStr .. ")")
			table.insert(lines, "\tif setreadonly then setreadonly(tbl, true) end")
			table.insert(lines, "end)")
		end
		return table.concat(lines, "\n")
	end
	local editBtn = self:_createButton(row, "Edit", UDim2.fromOffset(26, 16), UDim2.new(0.76, 0, 0.5, -8), function()
		self:OpenPatchEditor(patchId)
	end)
	editBtn.TextSize = 8
	editBtn.BackgroundColor3 = Color3.fromRGB(255, 225, 170)
	local copyBtn = self:_createButton(row, "Copy", UDim2.fromOffset(28, 16), UDim2.new(0.85, 0, 0.5, -8), function()
		local snippet = buildSnippet()
		local ok = pcall(function()
			if setclipboard then
				setclipboard(snippet)
			elseif toclipboard then
				toclipboard(snippet)
			end
		end)
		self:_showNotification(
			ok and ("Copied snippet for: " .. tostring(patch.Key)) or "Clipboard unavailable",
			ok and "success" or "warning"
		)
	end)
	copyBtn.TextSize = 9
	copyBtn.BackgroundColor3 = Color3.fromRGB(200, 230, 255)
	local del = self:_createButton(row, "X", UDim2.fromOffset(14, 16), UDim2.new(0.96, 0, 0.5, -8), function()
		self:RemovePatch(patchId)
	end)
	del.TextSize = 10
	del.Font = Enum.Font.SourceSansBold
	del.BackgroundColor3 = Color3.fromRGB(255, 200, 200)
end
local ROBLOX_MODULE_BLACKLIST = {
	["BaseCamera"] = true,
	["MouseLockController"] = true,
	["OrbitalCamera"] = true,
	["ControlModule"] = true,
	["CameraModule"] = true,
	["PlayerModule"] = true,
	["ClassicCamera"] = true,
	["Poppercam"] = true,
	["TransparencyController"] = true,
}
function TI:_attrToString(v)
	local t = typeof(v)
	if t == "string" then
		return string.format("%q", v), "string"
	end
	if t == "number" then
		return tostring(v), "number"
	end
	if t == "boolean" then
		return tostring(v), "boolean"
	end
	if t == "Vector3" then
		return ("(%g, %g, %g)"):format(v.X, v.Y, v.Z), "Vector3"
	end
	if t == "Vector2" then
		return ("(%g, %g)"):format(v.X, v.Y), "Vector2"
	end
	if t == "Color3" then
		return ("RGB(%d,%d,%d)"):format(math.floor(v.R * 255), math.floor(v.G * 255), math.floor(v.B * 255)), "Color3"
	end
	if t == "BrickColor" then
		return v.Name, "BrickColor"
	end
	if t == "UDim2" then
		return ("{%g,%g,%g,%g}"):format(v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset), "UDim2"
	end
	if t == "UDim" then
		return ("%g,%g"):format(v.Scale, v.Offset), "UDim"
	end
	if t == "NumberRange" then
		return ("%g..%g"):format(v.Min, v.Max), "NumberRange"
	end
	if t == "Rect" then
		return ("{%g,%g,%g,%g}"):format(v.Min.X, v.Min.Y, v.Max.X, v.Max.Y), "Rect"
	end
	if t == "CFrame" then
		return ("CFrame(%g,%g,%g)"):format(v.X, v.Y, v.Z), "CFrame"
	end
	return tostring(v), t
end
function TI:_parseAttrValue(str, origType)
	if origType == "boolean" then
		if str == "true" then
			return true
		end
		if str == "false" then
			return false
		end
		return nil, "Expected true/false"
	end
	if origType == "number" then
		local n = tonumber(str)
		if not n then
			return nil, "Expected number"
		end
		return n
	end
	if origType == "string" then
		return str:match('^"(.*)"$') or str:match("^'(.*)'$") or str
	end
	if origType == "Vector3" then
		local x, y, z = str:match("([%-%.%d]+)[,%s]+([%-%.%d]+)[,%s]+([%-%.%d]+)")
		if x then
			return Vector3.new(tonumber(x), tonumber(y), tonumber(z))
		end
		return nil, "Expected x,y,z"
	end
	if origType == "Vector2" then
		local x, y = str:match("([%-%.%d]+)[,%s]+([%-%.%d]+)")
		if x then
			return Vector2.new(tonumber(x), tonumber(y))
		end
		return nil, "Expected x,y"
	end
	if origType == "Color3" then
		local r, g, b = str:match("([%d%.]+)[,%s]+([%d%.]+)[,%s]+([%d%.]+)")
		if r then
			local rv, gv, bv = tonumber(r), tonumber(g), tonumber(b)
			if rv > 1 or gv > 1 or bv > 1 then
				return Color3.fromRGB(rv, gv, bv)
			end
			return Color3.new(rv, gv, bv)
		end
		return nil, "Expected r,g,b"
	end
	if origType == "UDim2" then
		local a, b2, d2, e = str:match("([%-%.%d]+)[,%s]+([%-%.%d]+)[,%s]+([%-%.%d]+)[,%s]+([%-%.%d]+)")
		if a then
			return UDim2.new(tonumber(a), tonumber(b2), tonumber(d2), tonumber(e))
		end
		return nil, "Expected xs,xo,ys,yo"
	end
	if origType == "NumberRange" then
		local mn, mx = str:match("([%-%.%d]+)[%.%.,%s]+([%-%.%d]+)")
		if mn then
			return NumberRange.new(tonumber(mn), tonumber(mx))
		end
		return nil, "Expected min..max"
	end
	return tonumber(str) or str
end
function TI:_buildAttrRow(parent, obj, attrName, attrVal, rowColor)
	local ROW_H = 22
	local row = Instance.new("Frame", parent)
	row.Size = UDim2.new(1, -2, 0, ROW_H)
	row.BackgroundColor3 = rowColor or self.Config.BG_WHITE
	row.BorderSizePixel = 0
	Instance.new("UICorner", row).CornerRadius = UDim.new(0, 2)
	local displayStr, typeName = self:_attrToString(attrVal)
	local typeColors = {
		string = Color3.fromRGB(134, 239, 172),
		number = Color3.fromRGB(251, 191, 36),
		boolean = Color3.fromRGB(56, 189, 248),
		Vector3 = Color3.fromRGB(192, 132, 252),
		Vector2 = Color3.fromRGB(192, 132, 252),
		Color3 = Color3.fromRGB(248, 113, 113),
		UDim2 = Color3.fromRGB(167, 139, 250),
	}
	local typeColor = typeColors[typeName] or self.Config.TEXT_GRAY
	local badge = Instance.new("TextLabel", row)
	badge.Size = UDim2.fromOffset(48, ROW_H - 2)
	badge.Position = UDim2.fromOffset(1, 1)
	badge.BackgroundColor3 = Color3.fromRGB(28, 28, 36)
	badge.BorderSizePixel = 0
	badge.Text = typeName:sub(1, 6)
	badge.TextColor3 = typeColor
	badge.Font = Enum.Font.Code
	badge.TextSize = 8
	Instance.new("UICorner", badge).CornerRadius = UDim.new(0, 2)
	local nameLbl = Instance.new("TextLabel", row)
	nameLbl.Size = UDim2.new(0.35, -52, 1, 0)
	nameLbl.Position = UDim2.fromOffset(52, 0)
	nameLbl.BackgroundTransparency = 1
	nameLbl.Text = attrName
	nameLbl.TextColor3 = self.Config.TEXT_BLACK
	nameLbl.Font = Enum.Font.GothamMedium
	nameLbl.TextSize = 10
	nameLbl.TextXAlignment = Enum.TextXAlignment.Left
	nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
	local valLbl = Instance.new("TextLabel", row)
	valLbl.Size = UDim2.new(0.65, -95, 1, 0)
	valLbl.Position = UDim2.new(0.35, 0, 0, 0)
	valLbl.BackgroundTransparency = 1
	valLbl.Text = displayStr
	valLbl.TextColor3 = typeColor
	valLbl.Font = Enum.Font.Code
	valLbl.TextSize = 9
	valLbl.TextXAlignment = Enum.TextXAlignment.Left
	valLbl.TextTruncate = Enum.TextTruncate.AtEnd
	local editBtn = self:_createButton(row, "Edit", UDim2.fromOffset(36, 14), UDim2.new(1, -78, 0.5, -7), function()
		valLbl.Visible = false
		local box = Instance.new("TextBox", row)
		box.Size = UDim2.new(0.65, -95, 1, 0)
		box.Position = UDim2.new(0.35, 0, 0, 0)
		box.BackgroundColor3 = Color3.fromRGB(16, 20, 30)
		box.BorderSizePixel = 0
		box.Text = displayStr:gsub('^"', ""):gsub('"$', "")
		box.TextColor3 = Color3.new(1, 1, 1)
		box.Font = Enum.Font.Code
		box.TextSize = 9
		box.ClearTextOnFocus = false
		box:CaptureFocus()
		box.FocusLost:Connect(function(enter)
			local raw = box.Text
			box:Destroy()
			valLbl.Visible = true
			if not enter or raw == displayStr then
				return
			end
			local parsed, err = self:_parseAttrValue(raw, typeName)
			if err then
				self:_showNotification("Parse error: " .. err, "error")
				return
			end
			local ok2, e2 = pcall(function()
				obj:SetAttribute(attrName, parsed)
			end)
			if ok2 then
				local newStr = self:_attrToString(parsed)
				valLbl.Text = newStr
				self:_showNotification(obj.Name .. "." .. attrName .. " = " .. tostring(parsed), "success")
				self:PatchInstanceAttribute(obj, attrName, parsed, false)
			else
				self:_showNotification("SetAttribute failed: " .. tostring(e2), "error")
			end
		end)
	end)
	editBtn.BackgroundColor3 = Color3.fromRGB(40, 80, 160)
	editBtn.TextSize = 8
	local delBtn = self:_createButton(row, "✕", UDim2.fromOffset(18, 14), UDim2.new(1, -38, 0.5, -7), function()
		local patchId, err = self:PatchInstanceAttribute(obj, attrName, nil, false)
		if patchId then
			row:Destroy()
			self:_showNotification("Deleted attribute: " .. attrName, "success")
		else
			self:_showNotification("Cannot delete attribute: " .. tostring(err), "error")
		end
	end)
	delBtn.BackgroundColor3 = Color3.fromRGB(120, 30, 30)
	delBtn.TextSize = 8
	return row
end
function TI:_buildAddAttrRow(parent, obj)
	local row = Instance.new("Frame", parent)
	row.Size = UDim2.new(1, -2, 0, 24)
	row.BackgroundColor3 = Color3.fromRGB(20, 30, 20)
	row.BorderSizePixel = 0
	Instance.new("UICorner", row).CornerRadius = UDim.new(0, 2)
	local nameBox = Instance.new("TextBox", row)
	nameBox.Size = UDim2.new(0.38, -4, 0, 16)
	nameBox.Position = UDim2.fromOffset(4, 4)
	nameBox.BackgroundColor3 = Color3.fromRGB(16, 22, 16)
	nameBox.BorderSizePixel = 0
	nameBox.PlaceholderText = "AttrName"
	nameBox.PlaceholderColor3 = Color3.fromRGB(60, 80, 60)
	nameBox.Text = ""
	nameBox.TextColor3 = Color3.new(1, 1, 1)
	nameBox.Font = Enum.Font.Code
	nameBox.TextSize = 9
	nameBox.ClearTextOnFocus = false
	Instance.new("UICorner", nameBox).CornerRadius = UDim.new(0, 2)
	local valBox = Instance.new("TextBox", row)
	valBox.Size = UDim2.new(0.38, -4, 0, 16)
	valBox.Position = UDim2.new(0.38, 4, 0, 4)
	valBox.BackgroundColor3 = Color3.fromRGB(16, 22, 16)
	valBox.BorderSizePixel = 0
	valBox.PlaceholderText = "value"
	valBox.PlaceholderColor3 = Color3.fromRGB(60, 80, 60)
	valBox.Text = ""
	valBox.TextColor3 = Color3.new(1, 1, 1)
	valBox.Font = Enum.Font.Code
	valBox.TextSize = 9
	valBox.ClearTextOnFocus = false
	Instance.new("UICorner", valBox).CornerRadius = UDim.new(0, 2)
	local addBtn = self:_createButton(row, "+ Add", UDim2.new(0.24, -8, 0, 16), UDim2.new(0.76, 4, 0, 4), function()
		local attrName = nameBox.Text
		if attrName == "" then
			self:_showNotification("Enter an attribute name", "warning")
			return
		end
		local raw = valBox.Text
		local parsed
		if raw == "true" then
			parsed = true
		elseif raw == "false" then
			parsed = false
		else
			parsed = tonumber(raw) or raw
		end
		local ok2, e2 = pcall(function()
			obj:SetAttribute(attrName, parsed)
		end)
		if ok2 then
			self:_buildAttrRow(parent, obj, attrName, parsed)
			nameBox.Text = ""
			valBox.Text = ""
			self:_showNotification("Added: " .. attrName, "success")
			self:PatchInstanceAttribute(obj, attrName, parsed, false)
		else
			self:_showNotification("SetAttribute failed: " .. tostring(e2), "error")
		end
	end)
	addBtn.BackgroundColor3 = self.Config.SUCCESS_GREEN
	addBtn.TextColor3 = Color3.fromRGB(10, 10, 10)
	addBtn.TextSize = 8
	return row
end
function TI:_buildAttrSection(parent, label, obj, accentColor)
	local HDR_H = 24
	accentColor = accentColor or self.Config.ACCENT
	local hdr = Instance.new("Frame", parent)
	hdr.Size = UDim2.new(1, -2, 0, HDR_H)
	hdr.BackgroundColor3 = Color3.fromRGB(20, 20, 28)
	hdr.BorderSizePixel = 0
	Instance.new("UICorner", hdr).CornerRadius = UDim.new(0, 3)
	local accent = Instance.new("Frame", hdr)
	accent.Size = UDim2.new(0, 3, 1, 0)
	accent.BackgroundColor3 = accentColor
	accent.BorderSizePixel = 0
	local hdrLbl = Instance.new("TextLabel", hdr)
	hdrLbl.Size = UDim2.new(1, -60, 1, 0)
	hdrLbl.Position = UDim2.fromOffset(10, 0)
	hdrLbl.BackgroundTransparency = 1
	hdrLbl.Text = label
	hdrLbl.TextColor3 = accentColor
	hdrLbl.Font = Enum.Font.GothamBold
	hdrLbl.TextSize = 10
	hdrLbl.TextXAlignment = Enum.TextXAlignment.Left
	local attrs = {}
	pcall(function()
		attrs = obj:GetAttributes()
	end)
	local n = 0
	for _ in pairs(attrs) do
		n += 1
	end
	local countLbl = Instance.new("TextLabel", hdr)
	countLbl.Size = UDim2.fromOffset(50, HDR_H)
	countLbl.Position = UDim2.new(1, -54, 0, 0)
	countLbl.BackgroundTransparency = 1
	countLbl.Text = n .. " attr"
	countLbl.TextColor3 = self.Config.TEXT_GRAY
	countLbl.Font = Enum.Font.Gotham
	countLbl.TextSize = 9
	countLbl.TextXAlignment = Enum.TextXAlignment.Right
	return hdr
end
function TI:RefreshAttrPanel()
	local ui = self.State.UI
	if not ui or not ui.AttrScroll then
		return
	end
	for _, ch in ipairs(ui.AttrScroll:GetChildren()) do
		if not ch:IsA("UIListLayout") then
			ch:Destroy()
		end
	end
	local lp = Players.LocalPlayer
	if not lp then
		self:_showNotification("LocalPlayer not found", "error")
		return
	end
	local lpColor = Color3.fromRGB(56, 189, 248)
	self:_buildAttrSection(ui.AttrScroll, "LocalPlayer  ·  " .. lp.Name, lp, lpColor)
	local lpAttrs = {}
	pcall(function()
		lpAttrs = lp:GetAttributes()
	end)
	local lpKeys = {}
	for k in pairs(lpAttrs) do
		table.insert(lpKeys, k)
	end
	table.sort(lpKeys)
	local rowToggle = false
	if #lpKeys == 0 then
		local emptyLbl = Instance.new("TextLabel", ui.AttrScroll)
		emptyLbl.Size = UDim2.new(1, -2, 0, 18)
		emptyLbl.BackgroundTransparency = 1
		emptyLbl.Text = "  (no attributes)"
		emptyLbl.TextColor3 = self.Config.TEXT_GRAY
		emptyLbl.Font = Enum.Font.Gotham
		emptyLbl.TextSize = 9
		emptyLbl.TextXAlignment = Enum.TextXAlignment.Left
	else
		for _, k in ipairs(lpKeys) do
			rowToggle = not rowToggle
			local bg = rowToggle and Color3.fromRGB(22, 28, 36) or Color3.fromRGB(18, 22, 30)
			self:_buildAttrRow(ui.AttrScroll, lp, k, lpAttrs[k], bg)
		end
	end
	self:_buildAddAttrRow(ui.AttrScroll, lp)
	local toolColor = Color3.fromRGB(251, 146, 60)
	local char = lp.Character
	local tools = {}
	if char then
		for _, v in ipairs(char:GetChildren()) do
			if v:IsA("Tool") then
				table.insert(tools, v)
			end
		end
	end
	local bp = lp:FindFirstChildOfClass("Backpack")
	if bp then
		for _, v in ipairs(bp:GetChildren()) do
			if v:IsA("Tool") then
				table.insert(tools, v)
			end
		end
	end
	if #tools == 0 then
		local noTools = Instance.new("TextLabel", ui.AttrScroll)
		noTools.Size = UDim2.new(1, -2, 0, 20)
		noTools.BackgroundTransparency = 1
		noTools.Text = "  (no tools equipped or in Backpack)"
		noTools.TextColor3 = self.Config.TEXT_GRAY
		noTools.Font = Enum.Font.Gotham
		noTools.TextSize = 9
		noTools.TextXAlignment = Enum.TextXAlignment.Left
	else
		for _, tool in ipairs(tools) do
			local inChar = tool.Parent == char
			local label = "Tool: " .. tool.Name .. (inChar and "  [equipped]" or "  [backpack]")
			self:_buildAttrSection(ui.AttrScroll, label, tool, toolColor)
			local toolAttrs = {}
			pcall(function()
				toolAttrs = tool:GetAttributes()
			end)
			local toolKeys = {}
			for k in pairs(toolAttrs) do
				table.insert(toolKeys, k)
			end
			table.sort(toolKeys)
			if #toolKeys == 0 then
				local emptyLbl2 = Instance.new("TextLabel", ui.AttrScroll)
				emptyLbl2.Size = UDim2.new(1, -2, 0, 16)
				emptyLbl2.BackgroundTransparency = 1
				emptyLbl2.Text = "  (no attributes on this tool)"
				emptyLbl2.TextColor3 = self.Config.TEXT_GRAY
				emptyLbl2.Font = Enum.Font.Gotham
				emptyLbl2.TextSize = 9
				emptyLbl2.TextXAlignment = Enum.TextXAlignment.Left
			else
				rowToggle = false
				for _, k in ipairs(toolKeys) do
					rowToggle = not rowToggle
					local bg = rowToggle and Color3.fromRGB(28, 24, 18) or Color3.fromRGB(22, 18, 14)
					self:_buildAttrRow(ui.AttrScroll, tool, k, toolAttrs[k], bg)
				end
			end
			self:_buildAddAttrRow(ui.AttrScroll, tool)
		end
	end
	if not self.State._AttrWatchConn then
		self.State._AttrWatchConn = lp.CharacterAdded:Connect(function()
			task.wait(0.5)
			if ui.AttrPanel and ui.AttrPanel.Visible then
				self:RefreshAttrPanel()
			end
		end)
	end
end
function TI:_instanceExpr(obj)
	if not obj or not obj:IsA("Instance") then
		return nil
	end
	local lp = Players.LocalPlayer
	if lp and obj == lp then
		return 'game:GetService("Players").LocalPlayer'
	end
	if lp and lp.Character and obj == lp.Character then
		return 'game:GetService("Players").LocalPlayer.Character'
	end
	if lp then
		local bp = lp:FindFirstChildOfClass("Backpack")
		if bp and (obj == bp or obj:IsDescendantOf(bp)) then
			local rel = {}
			local cur = obj
			while cur and cur ~= bp do
				table.insert(rel, 1, cur.Name)
				cur = cur.Parent
			end
			local e = 'game:GetService("Players").LocalPlayer:FindFirstChildOfClass("Backpack")'
			for _, n in ipairs(rel) do
				e = e .. ":FindFirstChild(" .. string.format("%q", n) .. ")"
			end
			return e
		end
		if lp.Character and obj:IsDescendantOf(lp.Character) then
			local rel = {}
			local cur = obj
			while cur and cur ~= lp.Character do
				table.insert(rel, 1, cur.Name)
				cur = cur.Parent
			end
			local e = 'game:GetService("Players").LocalPlayer.Character'
			for _, n in ipairs(rel) do
				e = e .. ":FindFirstChild(" .. string.format("%q", n) .. ")"
			end
			return e
		end
	end
	local ok, full = pcall(function()
		return obj:GetFullName()
	end)
	if not ok then
		return nil
	end
	local service, rest = full:match("^([^%.]+)%.(.+)$")
	if service and game:FindFirstChild(service) then
		local e = "game:GetService(" .. string.format("%q", service) .. ")"
		for part in rest:gmatch("[^%.]+") do
			e = e .. ":FindFirstChild(" .. string.format("%q", part) .. ")"
		end
		return e
	end
	return nil
end
function TI:_objectPropertyList(obj)
	if not obj or not obj:IsA("Instance") then
		return {}
	end
	local class = obj.ClassName
	local common = {
		"Name",
	}
	local byClass = {
		BasePart = {
			"Anchored",
			"CanCollide",
			"CanTouch",
			"CanQuery",
			"Transparency",
			"Reflectance",
			"Massless",
			"CastShadow",
			"Color",
			"Material",
			"Size",
			"CFrame",
			"Position",
			"Orientation",
		},
		Humanoid = {
			"WalkSpeed",
			"JumpPower",
			"UseJumpPower",
			"HipHeight",
			"AutoRotate",
			"MaxHealth",
			"Health",
			"PlatformStand",
			"Sit",
			"Jump",
			"DisplayDistanceType",
			"NameDisplayDistance",
			"HealthDisplayDistance",
		},
		Tool = {
			"Enabled",
			"RequiresHandle",
			"CanBeDropped",
			"ManualActivationOnly",
			"Grip",
			"GripPos",
			"GripForward",
			"GripRight",
			"GripUp",
		},
		Player = { "CameraMaxZoomDistance", "CameraMinZoomDistance", "DevEnableMouseLock", "Neutral" },
		Animation = { "AnimationId" },
		Sound = {
			"SoundId",
			"Volume",
			"PlaybackSpeed",
			"Looped",
			"Playing",
			"TimePosition",
			"RollOffMaxDistance",
			"RollOffMinDistance",
		},
		ParticleEmitter = { "Enabled", "Rate", "Lifetime", "Speed", "Size", "Transparency", "Color" },
		Trail = { "Enabled", "Lifetime", "MinLength", "Color", "Transparency" },
		Beam = { "Enabled", "Width0", "Width1", "Color", "Transparency", "Brightness" },
		Highlight = { "Enabled", "FillColor", "FillTransparency", "OutlineColor", "OutlineTransparency", "DepthMode" },
		Decal = { "Texture", "Transparency", "Color3" },
		Texture = { "Texture", "Transparency", "Color3", "StudsPerTileU", "StudsPerTileV", "OffsetStudsU", "OffsetStudsV" },
		ProximityPrompt = {
			"Enabled",
			"HoldDuration",
			"MaxActivationDistance",
			"RequiresLineOfSight",
			"KeyboardKeyCode",
			"ActionText",
			"ObjectText",
		},
		ClickDetector = { "MaxActivationDistance" },
		Camera = { "FieldOfView", "CameraType", "CFrame", "Focus" },
	}
	local result = {}
	local seen = {}
	for _, p in ipairs(common) do
		seen[p] = true
		table.insert(result, p)
	end
	local exact = byClass[class]
	if exact then
		for _, p in ipairs(exact) do
			if not seen[p] then
				seen[p] = true
				table.insert(result, p)
			end
		end
	elseif obj:IsA("BasePart") then
		for _, p in ipairs(byClass.BasePart) do
			if not seen[p] then
				seen[p] = true
				table.insert(result, p)
			end
		end
	end
	return result
end
function TI:_objectValueString(v)
	local t = typeof(v)
	if t == "string" then
		return string.format("%q", v), t
	end
	if t == "number" or t == "boolean" then
		return tostring(v), t
	end
	if t == "Vector3" then
		return ("%.6g, %.6g, %.6g"):format(v.X, v.Y, v.Z), t
	end
	if t == "Vector2" then
		return ("%.6g, %.6g"):format(v.X, v.Y), t
	end
	if t == "Color3" then
		return ("%d, %d, %d"):format(
			math.floor(v.R * 255 + 0.5),
			math.floor(v.G * 255 + 0.5),
			math.floor(v.B * 255 + 0.5)
		),
			t
	end
	if t == "UDim2" then
		return ("%g, %d, %g, %d"):format(v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset), t
	end
	if t == "CFrame" then
		return ("%.6g, %.6g, %.6g"):format(v.X, v.Y, v.Z), t
	end
	if t == "EnumItem" then
		return tostring(v), t
	end
	if t == "BrickColor" then
		return v.Name, t
	end
	return tostring(v), t
end
function TI:_parseObjectValue(text, expected)
	text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if expected == "boolean" then
		if text == "true" then
			return true
		end
		if text == "false" then
			return false
		end
		return nil, "expected true or false"
	elseif expected == "number" then
		local n = tonumber(text)
		if not n then
			return nil, "expected number"
		end
		return n
	elseif expected == "string" then
		return text:match('^"(.*)"$') or text:match("^'(.*)'$") or text
	elseif expected == "Vector3" then
		local a, b, c = text:match("([%+%-%.%deE]+)[,%s]+([%+%-%.%deE]+)[,%s]+([%+%-%.%deE]+)")
		if a then
			return Vector3.new(tonumber(a), tonumber(b), tonumber(c))
		end
		return nil, "expected x,y,z"
	elseif expected == "Vector2" then
		local a, b = text:match("([%+%-%.%deE]+)[,%s]+([%+%-%.%deE]+)")
		if a then
			return Vector2.new(tonumber(a), tonumber(b))
		end
		return nil, "expected x,y"
	elseif expected == "Color3" then
		local a, b, c = text:match("([%d%.]+)[,%s]+([%d%.]+)[,%s]+([%d%.]+)")
		if a then
			a, b, c = tonumber(a), tonumber(b), tonumber(c)
			if a > 1 or b > 1 or c > 1 then
				return Color3.fromRGB(a, b, c)
			end
			return Color3.new(a, b, c)
		end
		return nil, "expected r,g,b"
	elseif expected == "UDim2" then
		local a, b, c, d = text:match("([%+%-%.%deE]+)[,%s]+([%+%-%.%deE]+)[,%s]+([%+%-%.%deE]+)[,%s]+([%+%-%.%deE]+)")
		if a then
			return UDim2.new(tonumber(a), tonumber(b), tonumber(c), tonumber(d))
		end
		return nil, "expected scaleX,offsetX,scaleY,offsetY"
	elseif expected == "CFrame" then
		local a, b, c = text:match("([%+%-%.%deE]+)[,%s]+([%+%-%.%deE]+)[,%s]+([%+%-%.%deE]+)")
		if a then
			return CFrame.new(tonumber(a), tonumber(b), tonumber(c))
		end
		return nil, "expected x,y,z"
	elseif expected == "EnumItem" then
		local et, item = text:match("^Enum%.([%w_]+)%.([%w_]+)$")
		if et and item and Enum[et] and Enum[et][item] then
			return Enum[et][item]
		end
		return nil, "expected Enum.Type.Item"
	end
	return nil, "unsupported property type: " .. tostring(expected)
end
function TI:_recordInstancePatch(kind, obj, key, original, newValue, freeze)
	local id = self:_generateUID()
	local expr = self:_instanceExpr(obj)
	local patch = {
		ID = id,
		Kind = kind,
		Instance = obj,
		Target = obj,
		Property = kind == "instance_property" and key or nil,
		Attribute = kind == "instance_attribute" and key or nil,
		Key = key,
		Original = original,
		NewValue = newValue,
		AppliedValue = newValue,
		TargetKind = "Instance",
		WriteStrategy = kind,
		Frozen = freeze == true,
		Active = true,
		Connection = nil,
		HookMethod = nil,
		HookOriginalRef = nil,
		TargetExpr = expr,
		Timestamp = tick(),
		RootScriptPath = self.State.RootScriptPath,
		RootScriptName = self.State.RootScriptName,
		RootScriptClass = self.State.RootScriptClass,
		IsInstancePatch = true,
	}
	self.State.ActivePatches[id] = patch
	return patch
end
function TI:_patchValuesEqual(a, b)
	local ta, tb = typeof(a), typeof(b)
	if ta ~= tb then
		return false
	end
	if ta == "number" then
		return a == b or (a ~= a and b ~= b)
	end
	if ta == "Vector2" or ta == "Vector3" or ta == "CFrame" or ta == "Color3" or ta == "UDim2" then
		return a == b
	end
	return a == b
end
function TI:PatchInstanceProperty(obj, property, newValue, freeze)
	if not obj or not obj:IsA("Instance") then
		return false, "Target is not an Instance"
	end
	local original
	local okRead, readErr = pcall(function()
		original = obj[property]
	end)
	if not okRead then
		return false, "Cannot read " .. tostring(property) .. ": " .. tostring(readErr)
	end
	local okWrite, writeErr = pcall(function()
		obj[property] = newValue
	end)
	if not okWrite then
		return false, "Cannot write " .. tostring(property) .. ": " .. tostring(writeErr)
	end
	local verified = false
	pcall(function()
		verified = self:_patchValuesEqual(obj[property], newValue)
	end)
	if not verified then
		pcall(function()
			obj[property] = original
		end)
		return false, "Write was not verified"
	end
	local patch = self:_recordInstancePatch("instance_property", obj, property, original, newValue, freeze)
	if freeze then
		patch.Connection = RunService.Heartbeat:Connect(function()
			pcall(function()
				obj[property] = patch.NewValue
			end)
		end)
		self.State.FreezeList[patch.ID] = patch
	end
	self:RefreshPatchList()
	self:_showNotification("Property patched: " .. obj.Name .. "." .. property, "success")
	return patch.ID
end
function TI:PatchInstanceAttribute(obj, attrName, newValue, freeze)
	if not obj or not obj:IsA("Instance") then
		return false, "Target is not an Instance"
	end
	local original = obj:GetAttribute(attrName)
	local okWrite, writeErr = pcall(function()
		obj:SetAttribute(attrName, newValue)
	end)
	if not okWrite then
		return false, "Cannot set attribute: " .. tostring(writeErr)
	end
	local verified = false
	pcall(function()
		verified = self:_patchValuesEqual(obj:GetAttribute(attrName), newValue)
	end)
	if not verified then
		pcall(function()
			obj:SetAttribute(attrName, original)
		end)
		return false, "Attribute write was not verified"
	end
	local patch = self:_recordInstancePatch("instance_attribute", obj, attrName, original, newValue, freeze)
	if freeze then
		patch.Connection = RunService.Heartbeat:Connect(function()
			pcall(function()
				obj:SetAttribute(attrName, patch.NewValue)
			end)
		end)
		self.State.FreezeList[patch.ID] = patch
	end
	self:RefreshPatchList()
	return patch.ID
end
function TI:PatchObjectPropertyFromText(obj, property, text, freeze)
	local ok, current = pcall(function()
		return obj[property]
	end)
	if not ok then
		return false, "Property unavailable"
	end
	local expected = typeof(current)
	local value, err = self:_parseObjectValue(text, expected)
	if value == nil and expected ~= "string" then
		return false, err or "invalid value"
	end
	return self:PatchInstanceProperty(obj, property, value, freeze)
end
function TI:_getLocalTargets()
	local lp = Players.LocalPlayer
	local out, seen = {}, {}
	local function add(obj, kind)
		if obj and obj:IsA("Instance") and not seen[obj] then
			seen[obj] = true
			table.insert(out, { Object = obj, Kind = kind or obj.ClassName })
		end
	end
	local function scan(root)
		if not root then
			return
		end
		for _, d in ipairs(root:GetDescendants()) do
			if d:IsA("Humanoid") then
				add(d, "Humanoid")
			elseif d:IsA("Tool") then
				add(d, "Tool")
			elseif d:IsA("Animation") then
				add(d, "Animation")
			elseif d:IsA("Animator") then
				add(d, "Animator")
			elseif d:IsA("AnimationController") then
				add(d, "AnimationController")
			elseif d:IsA("Sound") then
				add(d, "Sound")
			elseif d:IsA("RemoteEvent") or d:IsA("RemoteFunction") then
				add(d, d.ClassName)
			end
		end
	end
	add(lp, "Player")
	if lp and lp.Character then
		add(lp.Character, "Character")
		scan(lp.Character)
	end
	local bp = lp and lp:FindFirstChildOfClass("Backpack")
	if bp then
		add(bp, "Backpack")
		scan(bp)
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= lp then
			add(plr, "Player")
			if plr.Character then
				add(plr.Character, "Character")
				scan(plr.Character)
			end
		end
	end
	if Workspace.CurrentCamera then
		add(Workspace.CurrentCamera, "Camera")
	end
	return out
end
function TI:_deepSummary(obj)
	local d = { Identity = {}, Attributes = {}, Tags = {}, Children = {}, Runtime = {} }
	if typeof(obj) ~= "Instance" then
		return d
	end
	d.Identity.ClassName = obj.ClassName
	d.Identity.Name = obj.Name
	pcall(function()
		d.Identity.FullName = obj:GetFullName()
	end)
	pcall(function()
		d.Identity.Parent = obj.Parent and obj.Parent:GetFullName() or "nil"
	end)
	local kids = obj:GetChildren()
	d.Children.Count = #kids
	d.Children.List = kids
	d.Children.DescendantCount = #obj:GetDescendants()
	d.Attributes = obj:GetAttributes()
	pcall(function()
		d.Tags = CollectionService:GetTags(obj)
	end)
	if obj:IsA("Humanoid") then
		local ok, st = pcall(function()
			return obj:GetState().Name
		end)
		if ok then
			d.Runtime.State = st
		end
	end
	return d
end
function TI:_watchKey(obj, key, attr)
	return tostring(obj) .. "|" .. (attr and "A" or "P") .. "|" .. tostring(key)
end
function TI:AddWatch(obj, key, attr)
	if typeof(obj) ~= "Instance" then
		return false, "invalid target"
	end
	self.State.Watches = self.State.Watches or {}
	local id = self:_watchKey(obj, key, attr)
	if self.State.Watches[id] then
		return false, "already watched"
	end
	local ok, v
	if attr then
		ok = true
		v = obj:GetAttribute(key)
	else
		ok, v = pcall(function()
			return obj[key]
		end)
	end
	if not ok then
		return false, v
	end
	self.State.Watches[id] = { Id = id, Instance = obj, Key = key, Attribute = attr, Last = v, Changes = 0 }
	return true
end
function TI:RemoveWatch(id)
	if self.State.Watches then
		self.State.Watches[id] = nil
	end
end
function TI:_pollWatches()
	local ws = self.State.Watches or {}
	self.State.ChangeLog = self.State.ChangeLog or {}
	for id, w in pairs(ws) do
		if not w.Instance or not w.Instance.Parent then
			ws[id] = nil
		else
			local ok, v
			if w.Attribute then
				ok = true
				v = w.Instance:GetAttribute(w.Key)
			else
				ok, v = pcall(function()
					return w.Instance[w.Key]
				end)
			end
			if ok and not self:_patchValuesEqual(v, w.Last) then
				table.insert(
					self.State.ChangeLog,
					1,
					{
						Instance = w.Instance,
						Path = pcall(function()
							return w.Instance:GetFullName()
						end) and w.Instance:GetFullName() or w.Instance.Name,
						Key = w.Key,
						Old = w.Last,
						New = v,
					}
				)
				w.Last = v
				w.Changes += 1
				while #self.State.ChangeLog > 200 do
					table.remove(self.State.ChangeLog)
				end
			end
		end
	end
end
function TI:TakeObjectSnapshot(root)
	root = root or self.State.SelectedObject
	if typeof(root) ~= "Instance" then
		return nil, "no instance selected"
	end
	local snap = { Root = root, Items = {} }
	local function add(o)
		local props = {}
		for _, k in ipairs(self:_objectPropertyList(o)) do
			local ok, v = pcall(function()
				return o[k]
			end)
			if ok then
				props[k] = v
			end
		end
		snap.Items[o] = { Properties = props, Attributes = o:GetAttributes(), Name = o.Name, ClassName = o.ClassName }
	end
	add(root)
	for _, d in ipairs(root:GetDescendants()) do
		add(d)
	end
	self.State.LastSnapshot = snap
	return snap
end
function TI:DiffObjectSnapshot(old, root)
	if not old then
		return nil, "no snapshot"
	end
	root = root or old.Root
	local now = self:TakeObjectSnapshot(root)
	local d = { Added = {}, Removed = {}, Changed = {} }
	for o, n in pairs(now.Items) do
		local b = old.Items[o]
		if not b then
			table.insert(d.Added, n)
		else
			for k, v in pairs(n.Properties) do
				if not self:_patchValuesEqual(v, b.Properties[k]) then
					table.insert(d.Changed, { Object = o, Kind = "Property", Key = k, Old = b.Properties[k], New = v })
				end
			end
			for k, v in pairs(n.Attributes) do
				if not self:_patchValuesEqual(v, b.Attributes[k]) then
					table.insert(d.Changed, { Object = o, Kind = "Attribute", Key = k, Old = b.Attributes[k], New = v })
				end
			end
		end
	end
	for o, n in pairs(old.Items) do
		if not now.Items[o] then
			table.insert(d.Removed, n)
		end
	end
	self.State.LastDiff = d
	return d
end
function TI:_recordExperiment(label, undoFn, redoFn, exportData)
	local undo = self.State.ExperimentUndo or {}
	self.State.ExperimentUndo = undo
	self.State.ExperimentRedo = {}
	self.State.ExperimentResolveExpressions = self.State.ExperimentResolveExpressions or {}
	if exportData then
		for _, key in ipairs({ "Target", "Source", "Parent", "OldParent", "NewParent" }) do
			local obj = exportData[key]
			local capturedExpr = exportData[key .. "Expr"]
			if obj and (capturedExpr or not self.State.ExperimentResolveExpressions[obj]) then
				self.State.ExperimentResolveExpressions[obj] = capturedExpr or self:_instanceExpr(obj)
			end
		end
	end
	table.insert(undo, { Label = label, Undo = undoFn, Redo = redoFn, Timestamp = tick(), Export = exportData })
	while #undo > 100 do
		table.remove(undo, 1)
	end
	self:RefreshExperimentPanel()
end
function TI:UndoExperiment()
	local undo = self.State.ExperimentUndo or {}
	local entry = undo[#undo]
	if not entry then
		return false, "Nothing to undo"
	end
	local ok, err = pcall(entry.Undo)
	if not ok then
		return false, "Undo failed: " .. tostring(err)
	end
	table.remove(undo)
	table.insert(self.State.ExperimentRedo, entry)
	self:RefreshExperimentPanel()
	self:RefreshObjectPanel()
	return true, "Undid " .. entry.Label
end
function TI:RedoExperiment()
	local redo = self.State.ExperimentRedo or {}
	local entry = redo[#redo]
	if not entry then
		return false, "Nothing to redo"
	end
	local ok, err = pcall(entry.Redo)
	if not ok then
		return false, "Redo failed: " .. tostring(err)
	end
	table.remove(redo)
	table.insert(self.State.ExperimentUndo, entry)
	self:RefreshExperimentPanel()
	self:RefreshObjectPanel()
	return true, "Redid " .. entry.Label
end
function TI:RenameExperimentTarget(obj, newName)
	if typeof(obj) ~= "Instance" then
		return false, "Select an instance first"
	end
	newName = tostring(newName or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if newName == "" then
		return false, "Name cannot be empty"
	end
	local oldName = obj.Name
	if oldName == newName then
		return false, "Name is unchanged"
	end
	local targetExpr = self:_instanceExpr(obj)
	local ok, err = pcall(function()
		obj.Name = newName
	end)
	if not ok then
		return false, tostring(err)
	end
	self:_recordExperiment("Rename " .. oldName .. " → " .. newName, function()
		obj.Name = oldName
	end, function()
		obj.Name = newName
	end, { Kind = "Rename", Target = obj, TargetExpr = targetExpr, OldName = oldName, NewName = newName })
	self:ShowObjectEditor(obj)
	return true
end
function TI:CloneExperimentTarget(obj)
	if typeof(obj) ~= "Instance" then
		return false, "Select an instance first"
	end
	if not obj.Parent then
		return false, "Target has no parent"
	end
	local ok, clone = pcall(function()
		return obj:Clone()
	end)
	if not ok or not clone then
		return false, "Clone failed (check Archivable)"
	end
	local parent = obj.Parent
	local sourceExpr, parentExpr = self:_instanceExpr(obj), self:_instanceExpr(parent)
	local parentOk, parentErr = pcall(function()
		clone.Parent = parent
	end)
	if not parentOk then
		clone:Destroy()
		return false, tostring(parentErr)
	end
	self:_recordExperiment(
		"Clone " .. obj.Name,
		function()
			clone.Parent = nil
		end,
		function()
			if parent.Parent ~= nil or parent == game then
				clone.Parent = parent
			else
				error("Original parent no longer exists")
			end
		end,
		{ Kind = "Clone", Source = obj, SourceExpr = sourceExpr, Created = clone, Parent = parent, ParentExpr = parentExpr }
	)
	self.State.SelectedObject = clone
	selected = clone
	self:ShowObjectEditor(clone)
	self:RefreshObjectPanel()
	return true, clone
end
function TI:CreateExperimentChild(parent, className, childName)
	if typeof(parent) ~= "Instance" then
		return false, "Select a parent instance first"
	end
	className = tostring(className or "Folder"):gsub("%s", "")
	local parentExpr = self:_instanceExpr(parent)
	local blocked = { RemoteEvent = true, RemoteFunction = true, BindableEvent = true, BindableFunction = true }
	if className == "" or blocked[className] then
		return false, "That class is not available in Experiment Mode"
	end
	local ok, child = pcall(Instance.new, className)
	if not ok or not child then
		return false, "Invalid or unavailable class: " .. className
	end
	if childName and tostring(childName):match("%S") then
		child.Name = tostring(childName)
	end
	local parentOk, parentErr = pcall(function()
		child.Parent = parent
	end)
	if not parentOk then
		child:Destroy()
		return false, tostring(parentErr)
	end
	self:_recordExperiment(
		"Create " .. child.ClassName .. " under " .. parent.Name,
		function()
			child.Parent = nil
		end,
		function()
			child.Parent = parent
		end,
		{ Kind = "Create", Created = child, Parent = parent, ParentExpr = parentExpr, ClassName = child.ClassName, Name = child.Name }
	)
	self.State.SelectedObject = child
	selected = child
	self:ShowObjectEditor(child)
	self:RefreshObjectPanel()
	return true, child
end
function TI:ReparentExperimentTarget(obj, newParent)
	if typeof(obj) ~= "Instance" or typeof(newParent) ~= "Instance" then
		return false, "Select a move target, then select its new parent"
	end
	if obj == newParent or newParent:IsDescendantOf(obj) then
		return false, "Cannot parent an instance to itself or its descendant"
	end
	if not obj.Parent then
		return false, "Move target has no current parent"
	end
	local oldParent = obj.Parent
	if oldParent == newParent then
		return false, "Target is already under that parent"
	end
	local targetExpr, oldParentExpr, newParentExpr =
		self:_instanceExpr(obj), self:_instanceExpr(oldParent), self:_instanceExpr(newParent)
	local ok, err = pcall(function()
		obj.Parent = newParent
	end)
	if not ok then
		return false, tostring(err)
	end
	self:_recordExperiment(
		"Move " .. obj.Name .. " to " .. newParent.Name,
		function()
			obj.Parent = oldParent
		end,
		function()
			obj.Parent = newParent
		end,
		{
			Kind = "Move",
			Target = obj,
			TargetExpr = targetExpr,
			OldParent = oldParent,
			OldParentExpr = oldParentExpr,
			NewParent = newParent,
			NewParentExpr = newParentExpr,
		}
	)
	self.State.SelectedObject = obj
	selected = obj
	self:ShowObjectEditor(obj)
	self:RefreshObjectPanel()
	return true
end
function TI:DetachExperimentTarget(obj, confirmed)
	if not confirmed then
		return false, "Confirmation required"
	end
	if typeof(obj) ~= "Instance" or not obj.Parent then
		return false, "Select a parented instance first"
	end
	if obj == game or obj:IsA("ServiceProvider") or obj:IsA("Player") then
		return false, "Protected target"
	end
	local parent = obj.Parent
	local targetExpr, parentExpr = self:_instanceExpr(obj), self:_instanceExpr(parent)
	local ok, err = pcall(function()
		obj.Parent = nil
	end)
	if not ok then
		return false, tostring(err)
	end
	self:_recordExperiment("Detach " .. obj.Name, function()
		obj.Parent = parent
	end, function()
		obj.Parent = nil
	end, { Kind = "Detach", Target = obj, TargetExpr = targetExpr, OldParent = parent, OldParentExpr = parentExpr })
	self.State.SelectedObject = nil
	selected = nil
	self:RefreshObjectPanel()
	self:RefreshExperimentPanel()
	return true
end
function TI:RefreshExperimentPanel()
	local ui = self.State.UI
	if not ui or not ui.TargetExperimentHistory then
		return
	end
	self:_clearWorkspacePanel(ui.TargetExperimentHistory)
	local function row(text)
		local l = Instance.new("TextLabel", ui.TargetExperimentHistory)
		l.Size = UDim2.new(1, -8, 0, 20)
		l.BackgroundColor3 = self.Config.BG_WHITE
		l.Text = text
		l.TextColor3 = self.Config.TEXT_BLACK
		l.Font = Enum.Font.Code
		l.TextSize = 8
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.TextTruncate = Enum.TextTruncate.AtEnd
		Instance.new("UIPadding", l).PaddingLeft = UDim.new(0, 5)
	end
	local undo = self.State.ExperimentUndo or {}
	local redo = self.State.ExperimentRedo or {}
	row("Undo: " .. #undo .. "   Redo: " .. #redo .. "   History limit: 100")
	for i = #undo, math.max(1, #undo - 19), -1 do
		row("✓ " .. tostring(undo[i].Label))
	end
	if #undo == 0 then
		row("No experiments recorded yet")
	end
end
function TI:BuildExperimentScript()
	local history = self.State.ExperimentUndo or {}
	local actions, scriptSources, seenScripts = {}, {}, {}
	local function collectScript(obj)
		if not obj then
			return
		end
		local okClass, isScript = pcall(function()
			return obj:IsA("LocalScript") or obj:IsA("ModuleScript") or obj:IsA("Script")
		end)
		if okClass and isScript and not seenScripts[obj] then
			seenScripts[obj] = true
			table.insert(scriptSources, obj)
		end
		local okChildren, children = pcall(function()
			return obj:GetChildren()
		end)
		if okChildren then
			for _, child in ipairs(children) do
				collectScript(child)
			end
		end
	end
	for _, entry in ipairs(history) do
		if entry.Export then
			table.insert(actions, entry.Export)
			local action = entry.Export
			collectScript(action.Target)
			collectScript(action.Source)
			collectScript(action.Created)
		end
	end
	collectScript(self.State.ScriptEditorTarget)
	local patchSource, patchList = self:BuildRawPatchScript()
	if type(patchList) ~= "table" then
		patchList = nil
	end
	if patchList then
		local wanted = {}
		for _, patch in ipairs(patchList) do
			if not patch.IsInstancePatch and patch.RootScriptPath then
				wanted[patch.RootScriptPath] = true
			end
		end
		if next(wanted) then
			local okDescendants, descendants = pcall(function()
				return game:GetDescendants()
			end)
			if okDescendants then
				for _, candidate in ipairs(descendants) do
					local isScript = false
					pcall(function()
						isScript = candidate:IsA("LocalScript")
							or candidate:IsA("ModuleScript")
							or candidate:IsA("Script")
					end)
					if isScript then
						local okPath, candidatePath = pcall(function()
							return candidate:GetFullName()
						end)
						if okPath and wanted[candidatePath] then
							collectScript(candidate)
						end
					end
				end
			end
		end
	end
	local lines, generated, resolved, nextId = {}, {}, {}, 0
	local function emit(line)
		lines[#lines + 1] = line
	end
	local function refFor(obj)
		if not obj then
			return "nil"
		end
		if generated[obj] then
			return generated[obj]
		end
		if resolved[obj] then
			return resolved[obj]
		end
		nextId += 1
		local var = "_overseer_ref_" .. nextId
		resolved[obj] = var
		local expr = (self.State.ExperimentResolveExpressions or {})[obj]
		if expr then
			emit("local " .. var .. " = _resolve(function() return " .. expr .. " end)")
		else
			emit("local " .. var .. " = nil --[[ target could not be resolved from the live client tree ]] ")
		end
		return var
	end
	emit("-- Overseer Experiment Export")
	emit("-- Replays recorded instance-tree edits on the local client only.")
	emit("-- This does not change server state or permanently edit Script.Source.")
	emit("local function _resolve(callback)")
	emit("\tlocal ok, value = pcall(callback)")
	emit("\tif ok then return value end")
	emit("\treturn nil")
	emit("end")
	emit("")
	for index, action in ipairs(actions) do
		emit("-- " .. index .. ". " .. tostring(action.Kind))
		if action.Kind == "Create" then
			local parent = refFor(action.Parent)
			nextId += 1
			local created = "_overseer_created_" .. nextId
			generated[action.Created] = created
			emit("local " .. created .. " = Instance.new(" .. string.format("%q", action.ClassName) .. ")")
			if action.Name and action.Name ~= action.ClassName then
				emit(created .. ".Name = " .. string.format("%q", action.Name))
			end
			emit("if " .. parent .. " then " .. created .. ".Parent = " .. parent .. " end")
			if
				action.ClassName == "Script"
				or action.ClassName == "LocalScript"
				or action.ClassName == "ModuleScript"
			then
				emit("-- Empty script container: runtime code cannot assign its Source property.")
			end
		elseif action.Kind == "Clone" then
			local source, parent = refFor(action.Source), refFor(action.Parent)
			nextId += 1
			local created = "_overseer_clone_" .. nextId
			generated[action.Created] = created
			emit("local " .. created .. " = " .. source .. " and " .. source .. ":Clone() or nil")
			emit("if " .. created .. " and " .. parent .. " then " .. created .. ".Parent = " .. parent .. " end")
			if
				action.Source
				and (
					action.Source:IsA("LocalScript")
					or action.Source:IsA("ModuleScript")
					or action.Source:IsA("Script")
				)
			then
				emit("-- Cloned script keeps the source object's existing code; this export does not rewrite Source.")
			end
		elseif action.Kind == "Rename" then
			local target = refFor(action.Target)
			emit("if " .. target .. " then " .. target .. ".Name = " .. string.format("%q", action.NewName) .. " end")
		elseif action.Kind == "Move" then
			local target, parent = refFor(action.Target), refFor(action.NewParent)
			emit("if " .. target .. " and " .. parent .. " then " .. target .. ".Parent = " .. parent .. " end")
		elseif action.Kind == "Detach" then
			local target = refFor(action.Target)
			emit("if " .. target .. " then " .. target .. ".Parent = nil end")
		else
			emit("-- Unsupported action omitted: " .. tostring(action.Kind))
		end
		emit("")
	end
	local decompiled = {}
	for _, scriptObj in ipairs(scriptSources) do
		local path = scriptObj.Name
		pcall(function()
			path = scriptObj:GetFullName()
		end)
		local source, backend
		local draft = self.State.ScriptDrafts and self.State.ScriptDrafts[scriptObj]
		if type(draft) == "string" then
			source, backend = draft, "Overseer edited draft"
		elseif type(self._guiStudioScriptSource) == "function" then
			local ok, result, resultBackend = pcall(self._guiStudioScriptSource, self, scriptObj)
			if ok then
				source, backend = result, resultBackend
			else
				source, backend = "-- decompile failed\n--[[\n" .. tostring(result) .. "\n--]]", "lua.expert:error"
			end
		else
			source, backend = "-- lua.expert decompiler helper unavailable", "unavailable"
		end
		if type(source) ~= "string" then
			source = "-- decompiler returned no source"
		end
		table.insert(
			decompiled,
			{ Path = path, ClassName = scriptObj.ClassName, Source = source, Backend = backend or "unknown" }
		)
	end
	local patchCount = patchSource and #patchList or 0
	if #actions == 0 and not patchSource and #decompiled == 0 then
		return nil, "No exportable experiment actions, script sources, or active patches"
	end
	if #decompiled > 0 then
		emit("-- Decompiled LocalScript / ModuleScript source captured through lua.expert.")
		emit("-- These are source listings stored as strings; they are not automatically executed by this replay.")
		emit("local _overseer_decompiled_sources = {")
		for index, item in ipairs(decompiled) do
			emit("\t{")
			emit("\t\tPath = " .. string.format("%q", item.Path) .. ",")
			emit("\t\tClassName = " .. string.format("%q", item.ClassName) .. ",")
			emit("\t\tBackend = " .. string.format("%q", item.Backend) .. ",")
			emit("\t\tSource = " .. string.format("%q", item.Source) .. ",")
			emit("\t}, -- " .. index)
		end
		emit("}")
		emit("")
	end
	if patchSource then
		emit("-- Active property, attribute, table, and script-runtime patches")
		emit("do")
		for line in (patchSource .. "\n"):gmatch("([^\n]*)\n") do
			emit("\t" .. line)
		end
		emit("end")
		emit("")
	end
	return table.concat(lines, "\n"), #actions, patchCount, #decompiled
end
function TI:ExportExperimentScript()
	local source, actionCount, patchCount, scriptCount = self:BuildExperimentScript()
	if not source then
		self:_showNotification(actionCount, "warning")
		return false
	end
	self:OpenPatchScriptBuilder(
		nil,
		source,
		"EXPERIMENT SCRIPT BUILDER  //  RAW LUA",
		tostring(actionCount)
			.. " actions • "
			.. tostring(patchCount or 0)
			.. " patches • "
			.. tostring(scriptCount or 0)
			.. " decompiled scripts • local client replay"
	)
	return true
end
function TI:_animationTracksFor(obj)
	local out = {}
	local function add(a)
		if not a then
			return
		end
		local ok, ts = pcall(function()
			return a:GetPlayingAnimationTracks()
		end)
		if ok then
			for _, t in ipairs(ts) do
				table.insert(out, t)
			end
		end
	end
	if obj:IsA("Animator") then
		add(obj)
	elseif obj:IsA("Humanoid") then
		add(obj:FindFirstChildOfClass("Animator"))
	elseif obj:IsA("Animation") then
		local c = obj.Parent and obj.Parent.Parent
		if c then
			for _, x in ipairs(c:GetDescendants()) do
				if x:IsA("Animator") then
					add(x)
				end
			end
		end
	end
	return out
end
function TI:ControlAnimationTrack(track, action)
	if not track then
		return false, "no track"
	end
	return pcall(function()
		if action == "play" then
			track:Play()
		elseif action == "stop" then
			track:Stop()
		elseif action == "pause" then
			track:AdjustSpeed(0)
		elseif action == "resume" then
			track:AdjustSpeed(1)
		elseif action == "restart" then
			track:Stop()
			track.TimePosition = 0
			track:Play()
		end
	end)
end
function TI:RefreshObjectPanel()
	local ui = self.State.UI
	if not ui or not ui.TargetScroll then
		return
	end
	local scroll = ui.TargetScroll
	for _, ch in ipairs(scroll:GetChildren()) do
		if not ch:IsA("UIListLayout") then
			ch:Destroy()
		end
	end
	table.clear(rows)
	table.clear(rowFrames)
	closeCtx()
	local query = string.lower(filterText or "")
	local visibleCount = 0
	local scanCapped = false
	local MAX_ROWS = 1800
	local function addNode(obj, depth, forceVisible)
		if visibleCount >= MAX_ROWS then
			return
		end
		local okName, name = pcall(function()
			return obj.Name
		end)
		name = okName and tostring(name) or "<?>"
		local matches = query == "" or string.find(string.lower(name), query, 1, true) ~= nil
		local isExpanded = expanded[obj] == true
		local kids = {}
		if isExpanded or query ~= "" then
			local ok, children = pcall(obj.GetChildren, obj)
			if ok then
				kids = children
			end
		end
		local subtreeHasMatch = matches
		if query ~= "" and not matches and #kids > 0 then
			for _, child in ipairs(kids) do
				local childName = ""
				pcall(function()
					childName = string.lower(child.Name)
				end)
				if string.find(childName, query, 1, true) then
					subtreeHasMatch = true
					break
				end
			end
		end
		if matches or forceVisible or subtreeHasMatch then
			visibleCount += 1
			local row = Instance.new("Frame")
			row.Name = "TreeRow"
			row.Size = UDim2.new(1, -2, 0, 23)
			row.BackgroundColor3 = obj == selected and self.Config.BG_LIGHT
				or (visibleCount % 2 == 0 and self.Config.BG_WHITE or self.Config.BG_DARK)
			row.BorderSizePixel = 0
			row.LayoutOrder = visibleCount
			row.Parent = scroll
			rowFrames[obj] = row
			table.insert(rows, obj)
			local indent = math.min(depth, 12) * 10
			local toggle = Instance.new("TextButton")
			toggle.Size = UDim2.fromOffset(18, 21)
			toggle.Position = UDim2.fromOffset(indent, 1)
			toggle.BackgroundTransparency = 1
			toggle.BorderSizePixel = 0
			toggle.Font = Enum.Font.Code
			toggle.TextSize = 10
			toggle.TextColor3 = self.Config.HIGHLIGHT
			toggle.Text = not hasChildren(obj) and "·" or ((isExpanded or query ~= "") and "▾" or "▸")
			toggle.Parent = row
			toggle.MouseButton1Click:Connect(function()
				if hasChildren(obj) then
					expanded[obj] = not expanded[obj]
				end
				selected = obj
				self:ShowObjectEditor(obj)
				self:RefreshObjectPanel()
			end)
			local className = "Instance"
			pcall(function()
				className = obj.ClassName
			end)
			local TREE_ICONS = {
				Folder = { "▰", Color3.fromRGB(235, 190, 80) },
				ModuleScript = { "◆", Color3.fromRGB(100, 190, 255) },
				Script = { "ƒ", Color3.fromRGB(255, 190, 90) },
				LocalScript = { "ƒ", Color3.fromRGB(100, 220, 160) },
				RemoteEvent = { "↗", Color3.fromRGB(230, 130, 255) },
				RemoteFunction = { "⇄", Color3.fromRGB(230, 130, 255) },
				BindableEvent = { "⚡", Color3.fromRGB(255, 210, 90) },
				BindableFunction = { "↔", Color3.fromRGB(255, 210, 90) },
				Part = { "■", Color3.fromRGB(180, 190, 205) },
				MeshPart = { "◆", Color3.fromRGB(180, 190, 205) },
				Model = { "⬡", Color3.fromRGB(130, 190, 255) },
				ScreenGui = { "▣", Color3.fromRGB(255, 145, 180) },
				SurfaceGui = { "▣", Color3.fromRGB(255, 145, 180) },
				TextLabel = { "T", Color3.fromRGB(150, 210, 255) },
				TextButton = { "▤", Color3.fromRGB(150, 210, 255) },
				ImageLabel = { "▧", Color3.fromRGB(180, 150, 255) },
				ImageButton = { "▧", Color3.fromRGB(180, 150, 255) },
				Camera = { "◉", Color3.fromRGB(120, 220, 220) },
				Humanoid = { "♟", Color3.fromRGB(130, 220, 150) },
				Tool = { "⚒", Color3.fromRGB(230, 190, 120) },
			}
			local treeIconData = TREE_ICONS[className]
			if not treeIconData then
				local okChildren, children = pcall(obj.GetChildren, obj)
				treeIconData = (okChildren and #children > 0) and { "▰", Color3.fromRGB(140, 175, 220) }
					or { "•", self.Config.TEXT_GRAY }
			end
			local iconLabel = Instance.new("TextLabel")
			iconLabel.Name = "ClassIcon"
			iconLabel.Size = UDim2.fromOffset(14, 21)
			iconLabel.Position = UDim2.fromOffset(indent + 19, 1)
			iconLabel.BackgroundTransparency = 1
			iconLabel.Text = treeIconData[1]
			iconLabel.TextColor3 = treeIconData[2]
			iconLabel.Font = Enum.Font.GothamBold
			iconLabel.TextSize = 10
			iconLabel.TextXAlignment = Enum.TextXAlignment.Center
			iconLabel.Parent = row
			local isToggleableScript = className == "Script" or className == "LocalScript"
			local label = Instance.new("TextButton")
			label.Size = UDim2.new(1, -(indent + (isToggleableScript and 98 or 38)), 1, 0)
			label.Position = UDim2.fromOffset(indent + 35, 0)
			label.BackgroundTransparency = 1
			label.BorderSizePixel = 0
			label.TextXAlignment = Enum.TextXAlignment.Left
			label.TextTruncate = Enum.TextTruncate.AtEnd
			label.Font = Enum.Font.GothamMedium
			label.TextSize = 9
			label.TextColor3 = obj == selected and self.Config.HIGHLIGHT or self.Config.TEXT_BLACK
			label.Text = name .. "  ·  " .. className
			label.Parent = row
			if isToggleableScript then
				local enabled = true
				pcall(function()
					enabled = obj.Enabled
				end)
				local enabledButton = Instance.new("TextButton")
				enabledButton.Name = "ScriptEnabledToggle"
				enabledButton.Size = UDim2.fromOffset(54, 19)
				enabledButton.Position = UDim2.new(1, -58, 0, 2)
				enabledButton.BorderSizePixel = 0
				enabledButton.AutoButtonColor = true
				enabledButton.Font = Enum.Font.GothamBold
				enabledButton.TextSize = 8
				enabledButton.TextColor3 = Color3.fromRGB(245, 245, 245)
				enabledButton.Text = enabled and "Disable" or "Enable"
				enabledButton.BackgroundColor3 = enabled and Color3.fromRGB(55, 105, 75) or Color3.fromRGB(125, 55, 55)
				enabledButton.Parent = row
				local buttonCorner = Instance.new("UICorner")
				buttonCorner.CornerRadius = UDim.new(0, 3)
				buttonCorner.Parent = enabledButton
				enabledButton.MouseButton1Click:Connect(function()
					local ok, currentEnabled = pcall(function()
						return obj.Enabled
					end)
					if not ok then
						enabledButton.Text = "No access"
						enabledButton.BackgroundColor3 = Color3.fromRGB(90, 90, 90)
						return
					end
					local setOk = pcall(function()
						obj.Enabled = not currentEnabled
					end)
					if not setOk then
						enabledButton.Text = "Failed"
						enabledButton.BackgroundColor3 = Color3.fromRGB(90, 90, 90)
						return
					end
					self:RefreshObjectPanel()
				end)
			end
			if SCRIPT_CLASSES[className] then
				local fullPath = name
				pcall(function()
					fullPath = obj:GetFullName()
				end)
				local screenGui = row:FindFirstAncestorOfClass("ScreenGui")
				if screenGui then
					local tip = screenGui:FindFirstChild("OverseerScriptPathTooltip")
					if not tip then
						tip = Instance.new("Frame")
						tip.Name = "OverseerScriptPathTooltip"
						tip.Visible = false
						tip.AutomaticSize = Enum.AutomaticSize.XY
						tip.Size = UDim2.fromOffset(0, 0)
						tip.BackgroundColor3 = self.Config.BG_DARK
						tip.BackgroundTransparency = 0.04
						tip.BorderSizePixel = 0
						tip.ZIndex = 10000
						tip.Parent = screenGui
						local corner = Instance.new("UICorner")
						corner.CornerRadius = UDim.new(0, 4)
						corner.Parent = tip
						local stroke = Instance.new("UIStroke")
						stroke.Color = self.Config.ACCENT
						stroke.Thickness = 1
						stroke.Parent = tip
						local padding = Instance.new("UIPadding")
						padding.PaddingLeft = UDim.new(0, 8)
						padding.PaddingRight = UDim.new(0, 8)
						padding.PaddingTop = UDim.new(0, 5)
						padding.PaddingBottom = UDim.new(0, 5)
						padding.Parent = tip
						local tipText = Instance.new("TextLabel")
						tipText.Name = "PathText"
						tipText.BackgroundTransparency = 1
						tipText.AutomaticSize = Enum.AutomaticSize.XY
						tipText.Size = UDim2.fromOffset(0, 0)
						tipText.Font = Enum.Font.Code
						tipText.TextSize = 10
						tipText.TextColor3 = self.Config.TEXT_BLACK
						tipText.TextXAlignment = Enum.TextXAlignment.Left
						tipText.TextYAlignment = Enum.TextYAlignment.Center
						tipText.TextWrapped = false
						tipText.ZIndex = 10001
						tipText.Parent = tip
					end
					local tipText = tip:FindFirstChild("PathText")
					local function showWorkspacePathTooltip()
						local currentPath = fullPath
						pcall(function()
							currentPath = obj:GetFullName()
						end)
						if tipText then
							tipText.Text = currentPath
						end
						tip.Visible = true
						local p = label.AbsolutePosition
						local viewport = screenGui.AbsoluteSize
						local tipSize = tip.AbsoluteSize
						local x = math.clamp(p.X + 12, 4, math.max(4, viewport.X - tipSize.X - 4))
						local y = p.Y + label.AbsoluteSize.Y + 3
						if y + tipSize.Y > viewport.Y - 4 then
							y = math.max(4, p.Y - tipSize.Y - 3)
						end
						tip.Position = UDim2.fromOffset(x, y)
					end
					row.MouseEnter:Connect(showWorkspacePathTooltip)
					label.MouseEnter:Connect(showWorkspacePathTooltip)
					row.MouseLeave:Connect(function()
						tip.Visible = false
					end)
					label.MouseLeave:Connect(function()
						if not row:IsDescendantOf(screenGui) then
							tip.Visible = false
						end
					end)
				end
			end
			local lastLabelClick = 0
			label.MouseButton1Click:Connect(function()
				local now = os.clock()
				local isDoubleClick = (now - lastLabelClick) <= 0.35
				lastLabelClick = now
				selected = obj
				self:ShowObjectEditor(obj)
				if isDoubleClick then
					local class = ""
					pcall(function()
						class = obj.ClassName
					end)
					if SCRIPT_CLASSES[class] then
						self:_executorOpenModule(obj)
					elseif hasChildren(obj) then
						expanded[obj] = not expanded[obj]
						self:RefreshObjectPanel()
					end
				else
					row.BackgroundColor3 = self.Config.BG_LIGHT
				end
			end)
		end
		if #kids > 0 and (isExpanded or query ~= "") then
			for _, child in ipairs(kids) do
				if visibleCount >= MAX_ROWS then
					break
				end
				local childName = ""
				pcall(function()
					childName = string.lower(child.Name)
				end)
				if query == "" or string.find(childName, query, 1, true) or expanded[obj] then
					addNode(child, depth + 1, false)
				end
			end
		end
	end
	if query ~= "" then
		local found, visited = 0, 0
		local MAX_SCAN = 20000
		local function scan(obj, depth)
			if found >= MAX_ROWS or visited >= MAX_SCAN then
				return
			end
			visited += 1
			local name = ""
			pcall(function()
				name = obj.Name
			end)
			if string.find(string.lower(tostring(name)), query, 1, true) then
				local parent = obj.Parent
				while parent and parent ~= game do
					expanded[parent] = true
					parent = parent.Parent
				end
				found += 1
			end
			if depth >= 40 then
				return
			end
			local ok, children = pcall(obj.GetChildren, obj)
			if ok then
				for _, child in ipairs(children) do
					if found >= MAX_ROWS or visited >= MAX_SCAN then
						break
					end
					scan(child, depth + 1)
				end
			end
		end
		scan(treeRoot, 0)
		if visited >= MAX_SCAN then
			scanCapped = true
		end
	end
	addNode(treeRoot, 0, true)
	if visibleCount >= MAX_ROWS then
		local notice = Instance.new("TextLabel", scroll)
		notice.Size = UDim2.new(1, -4, 0, 22)
		notice.BackgroundTransparency = 1
		notice.Text = "Result limit reached; narrow the filter."
		notice.TextColor3 = self.Config.WARNING_ORANGE
		notice.Font = Enum.Font.Gotham
		notice.TextSize = 9
		notice.LayoutOrder = MAX_ROWS + 1
	end
	if ui.TargetTreeStatus then
		ui.TargetTreeStatus.Text = scanCapped
				and string.format("Search capped at 20,000 instances | %d visible", visibleCount)
			or string.format("%d visible  |  selected: %s", visibleCount, selected and selected.Name or "none")
	end
end
function TI:ShowObjectEditor(obj)
	local ui = self.State.UI
	if not ui or not ui.TargetPropertyScroll then
		return
	end
	self.State.SelectedObject = obj
	if self.State.UI then
		task.defer(function()
			self:RefreshDeepPanel()
			self:RefreshAnimationPanel()
			self:RefreshWatchPanel()
			self:RefreshDiffPanel()
		end)
	end
	for _, ch in ipairs(ui.TargetPropertyScroll:GetChildren()) do
		if not ch:IsA("UIListLayout") then
			ch:Destroy()
		end
	end
	local ok, full = pcall(function()
		return obj:GetFullName()
	end)
	local expression = buildPath(obj)
	ui.TargetName.Text = expression .. "  [" .. obj.ClassName .. "]"
	ui.TargetName.TextTruncate = Enum.TextTruncate.AtEnd
	for _, prop in ipairs(self:_objectPropertyList(obj)) do
		local okRead, current = pcall(function()
			return obj[prop]
		end)
		if not okRead then
			continue
		end
		local display, typeName = self:_objectValueString(current)
		local row = Instance.new("Frame", ui.TargetPropertyScroll)
		row.Size = UDim2.new(1, -2, 0, 23)
		row.BackgroundColor3 = self.Config.BG_WHITE
		row.BorderSizePixel = 0
		local lbl = Instance.new("TextLabel", row)
		lbl.Size = UDim2.new(0.28, 0, 1, 0)
		lbl.Position = UDim2.fromOffset(5, 0)
		lbl.BackgroundTransparency = 1
		lbl.Text = prop
		lbl.TextColor3 = self.Config.TEXT_BLACK
		lbl.Font = Enum.Font.GothamMedium
		lbl.TextSize = 9
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		local val = Instance.new("TextBox", row)
		val.Size = UDim2.new(0.52, -4, 1, 0)
		val.Position = UDim2.new(0.28, 0, 0, 0)
		val.BackgroundColor3 = Color3.fromRGB(18, 18, 24)
		val.BorderSizePixel = 0
		val.Text = display
		val.TextColor3 = self.Config.TEXT_BLACK
		val.Font = Enum.Font.Code
		val.TextSize = 8
		val.ClearTextOnFocus = false
		val.TextXAlignment = Enum.TextXAlignment.Left
		local apply = self:_createButton(row, "Set", UDim2.fromOffset(30, 16), UDim2.new(1, -70, 0.5, -8), function()
			local patchId, err = self:PatchObjectPropertyFromText(obj, prop, val.Text, false)
			if patchId then
				self:ShowObjectEditor(obj)
			else
				self:_showNotification(tostring(err), "error")
			end
		end)
		apply.TextSize = 8
		local frz = self:_createButton(row, "F", UDim2.fromOffset(24, 16), UDim2.new(1, -36, 0.5, -8), function()
			local patchId, err = self:PatchObjectPropertyFromText(obj, prop, val.Text, true)
			if patchId then
				self:ShowObjectEditor(obj)
			else
				self:_showNotification(tostring(err), "error")
			end
		end)
		frz.TextSize = 8
		frz.BackgroundColor3 = Color3.fromRGB(80, 120, 180)
	end
	local attrs = obj:GetAttributes()
	local keys = {}
	for k in pairs(attrs) do
		table.insert(keys, k)
	end
	table.sort(keys)
	if #keys > 0 then
		local sep = Instance.new("TextLabel", ui.TargetPropertyScroll)
		sep.Size = UDim2.new(1, -2, 0, 20)
		sep.BackgroundColor3 = Color3.fromRGB(28, 28, 38)
		sep.Text = "ATTRIBUTES"
		sep.TextColor3 = self.Config.HIGHLIGHT
		sep.Font = Enum.Font.GothamBold
		sep.TextSize = 9
		sep.TextXAlignment = Enum.TextXAlignment.Left
		Instance.new("UIPadding", sep).PaddingLeft = UDim.new(0, 5)
		for _, k in ipairs(keys) do
			local v = attrs[k]
			local disp, typ = self:_objectValueString(v)
			local ar = Instance.new("Frame", ui.TargetPropertyScroll)
			ar.Size = UDim2.new(1, -2, 0, 23)
			ar.BackgroundColor3 = self.Config.BG_WHITE
			ar.BorderSizePixel = 0
			local al = Instance.new("TextLabel", ar)
			al.Size = UDim2.new(0.35, 0, 1, 0)
			al.Position = UDim2.fromOffset(5, 0)
			al.BackgroundTransparency = 1
			al.Text = k
			al.TextColor3 = self.Config.TEXT_BLACK
			al.Font = Enum.Font.Code
			al.TextSize = 8
			local av = Instance.new("TextBox", ar)
			av.Size = UDim2.new(0.45, 0, 1, 0)
			av.Position = UDim2.new(0.35, 0, 0, 0)
			av.BackgroundColor3 = Color3.fromRGB(18, 18, 24)
			av.BorderSizePixel = 0
			av.Text = disp
			av.TextColor3 = self.Config.TEXT_BLACK
			av.Font = Enum.Font.Code
			av.TextSize = 8
			av.ClearTextOnFocus = false
			local ab = self:_createButton(ar, "Set", UDim2.fromOffset(30, 16), UDim2.new(1, -34, 0.5, -8), function()
				local nv, er = self:_parseObjectValue(av.Text, typ)
				if nv == nil and typ ~= "string" then
					self:_showNotification(er or "invalid", "error")
					return
				end
				local id, e = self:PatchInstanceAttribute(obj, k, nv, false)
				if id then
					self:ShowObjectEditor(obj)
				else
					self:_showNotification(e, "error")
				end
			end)
			ab.TextSize = 8
		end
	end
end
function TI:_clearWorkspacePanel(panel)
	if panel then
		for _, c in ipairs(panel:GetChildren()) do
			if not c:IsA("UIListLayout") then
				c:Destroy()
			end
		end
	end
end
function TI:RefreshDeepPanel()
	local ui = self.State.UI
	if not ui or not ui.TargetDeepScroll then
		return
	end
	self:_clearWorkspacePanel(ui.TargetDeepScroll)
	local o = self.State.SelectedObject
	if not o then
		return
	end
	local d = self:_deepSummary(o)
	local function row(t)
		local r = Instance.new("TextLabel", ui.TargetDeepScroll)
		r.Size = UDim2.new(1, -8, 0, 20)
		r.BackgroundColor3 = self.Config.BG_WHITE
		r.Text = t
		r.TextColor3 = self.Config.TEXT_BLACK
		r.Font = Enum.Font.Code
		r.TextSize = 8
		r.TextXAlignment = Enum.TextXAlignment.Left
		Instance.new("UIPadding", r).PaddingLeft = UDim.new(0, 5)
	end
	row("Class: " .. o.ClassName)
	row("Name: " .. o.Name)
	row("Path: " .. tostring(d.Identity.FullName))
	row("Parent: " .. tostring(d.Identity.Parent))
	row("Children: " .. d.Children.Count .. "   Descendants: " .. d.Children.DescendantCount)
	if d.Runtime.State then
		row("Humanoid State: " .. d.Runtime.State)
	end
	if #d.Tags > 0 then
		row("Tags: " .. table.concat(d.Tags, ", "))
	end
	for _, prop in ipairs(self:_objectPropertyList(o)) do
		local ok, v = pcall(function()
			return o[prop]
		end)
		if ok then
			row("PROPERTY  " .. prop .. " = " .. self:_objectValueString(v))
		end
	end
	for k, v in pairs(d.Attributes) do
		row("ATTRIBUTE " .. k .. " = " .. self:_objectValueString(v))
	end
end
function TI:RefreshAnimationPanel()
	local ui = self.State.UI
	if not ui or not ui.TargetAnimScroll then
		return
	end
	self:_clearWorkspacePanel(ui.TargetAnimScroll)
	local o = self.State.SelectedObject
	if not o then
		return
	end
	for _, t in ipairs(self:_animationTracksFor(o)) do
		local r = Instance.new("Frame", ui.TargetAnimScroll)
		r.Size = UDim2.new(1, -8, 0, 62)
		r.BackgroundColor3 = self.Config.BG_WHITE
		local l = Instance.new("TextLabel", r)
		l.Size = UDim2.new(1, -8, 0, 18)
		l.Position = UDim2.fromOffset(4, 2)
		l.BackgroundTransparency = 1
		l.Text = (t.Animation and t.Animation.Name or "AnimationTrack")
		l.TextColor3 = self.Config.TEXT_BLACK
		l.Font = Enum.Font.GothamBold
		l.TextSize = 9
		l.TextXAlignment = Enum.TextXAlignment.Left
		local i = Instance.new("TextLabel", r)
		i.Size = UDim2.new(1, -8, 0, 14)
		i.Position = UDim2.fromOffset(4, 19)
		i.BackgroundTransparency = 1
		i.Text = string.format(
			"Time %.2f / %.2f | Speed %.2f | Weight %.2f | %s",
			t.TimePosition,
			t.Length,
			t.Speed,
			t.WeightCurrent,
			tostring(t.Priority)
		)
		i.TextColor3 = self.Config.TEXT_GRAY
		i.Font = Enum.Font.Code
		i.TextSize = 7
		i.TextXAlignment = Enum.TextXAlignment.Left
		local x = 4
		for _, a in ipairs({
			{ "Play", "play" },
			{ "Stop", "stop" },
			{ "Pause", "pause" },
			{ "Resume", "resume" },
			{ "Restart", "restart" },
		}) do
			local b = self:_createButton(r, a[1], UDim2.fromOffset(48, 16), UDim2.fromOffset(x, 39), function()
				self:ControlAnimationTrack(t, a[2])
				task.defer(function()
					self:RefreshAnimationPanel()
				end)
			end)
			b.TextSize = 7
			x += 50
		end
	end
end
function TI:RefreshWatchPanel()
	local ui = self.State.UI
	if not ui or not ui.TargetWatchScroll then
		return
	end
	self:_clearWorkspacePanel(ui.TargetWatchScroll)
	local n = 0
	for id, w in pairs(self.State.Watches or {}) do
		n += 1
		local r = Instance.new("Frame", ui.TargetWatchScroll)
		r.Size = UDim2.new(1, -8, 0, 38)
		r.BackgroundColor3 = self.Config.BG_WHITE
		local l = Instance.new("TextLabel", r)
		l.Size = UDim2.new(1, -45, 0, 18)
		l.Position = UDim2.fromOffset(4, 2)
		l.BackgroundTransparency = 1
		l.Text = w.Instance.Name .. "." .. w.Key .. " = " .. tostring(w.Last)
		l.TextColor3 = self.Config.TEXT_BLACK
		l.Font = Enum.Font.Code
		l.TextSize = 8
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.TextTruncate = Enum.TextTruncate.AtEnd
		local b = self:_createButton(r, "×", UDim2.fromOffset(24, 18), UDim2.new(1, -29, 0.5, -9), function()
			self:RemoveWatch(id)
			self:RefreshWatchPanel()
		end)
		b.TextSize = 8
	end
	for _, e in ipairs(self.State.ChangeLog or {}) do
		local r = Instance.new("TextLabel", ui.TargetWatchScroll)
		r.Size = UDim2.new(1, -8, 0, 22)
		r.BackgroundColor3 = self.Config.BG_WHITE
		r.Text = "CHANGE  " .. e.Path .. "." .. e.Key .. "  " .. tostring(e.Old) .. " → " .. tostring(e.New)
		r.TextColor3 = self.Config.TEXT_BLACK
		r.Font = Enum.Font.Code
		r.TextSize = 7
		r.TextXAlignment = Enum.TextXAlignment.Left
		r.TextTruncate = Enum.TextTruncate.AtEnd
		Instance.new("UIPadding", r).PaddingLeft = UDim.new(0, 4)
	end
end
function TI:RefreshDiffPanel()
	local ui = self.State.UI
	if not ui or not ui.TargetDiffScroll then
		return
	end
	self:_clearWorkspacePanel(ui.TargetDiffScroll)
	local d = self.State.LastDiff
	if not d then
		return
	end
	local function row(t)
		local r = Instance.new("TextLabel", ui.TargetDiffScroll)
		r.Size = UDim2.new(1, -8, 0, 22)
		r.BackgroundColor3 = self.Config.BG_WHITE
		r.Text = t
		r.TextColor3 = self.Config.TEXT_BLACK
		r.Font = Enum.Font.Code
		r.TextSize = 7
		r.TextXAlignment = Enum.TextXAlignment.Left
		r.TextTruncate = Enum.TextTruncate.AtEnd
		Instance.new("UIPadding", r).PaddingLeft = UDim.new(0, 4)
	end
	row("Added " .. #d.Added .. " | Removed " .. #d.Removed .. " | Changed " .. #d.Changed)
	for _, x in ipairs(d.Added) do
		row("+ " .. x.ClassName .. " " .. x.Name)
	end
	for _, x in ipairs(d.Removed) do
		row("- " .. x.ClassName .. " " .. x.Name)
	end
	for _, x in ipairs(d.Changed) do
		row(
			"~ "
				.. x.Kind
				.. " "
				.. x.Object.Name
				.. "."
				.. x.Key
				.. "  "
				.. tostring(x.Old)
				.. " → "
				.. tostring(x.New)
		)
	end
end
function TI:ScanLocalScripts()
	local ui = self.State.UI
	if not ui then
		return
	end
	for _, ch in ipairs(ui.ModuleScroll:GetChildren()) do
		if not ch:IsA("UIListLayout") then
			ch:Destroy()
		end
	end
	self.State.ModuleList = {}
	if ui.ModuleCount then
		ui.ModuleCount.Text = "Scanning LS..."
		ui.ModuleCount.TextColor3 = self.Config.TEXT_GRAY
	end
	task.spawn(function()
		local seen = {}
		local function tryAdd(obj)
			if seen[obj] then
				return
			end
			if not (obj:IsA("LocalScript") or obj:IsA("Script")) then
				return
			end
			seen[obj] = true
			self:AddLocalScriptToList(obj)
		end
		local roots = {
			Players.LocalPlayer,
			Workspace,
			game:GetService("StarterGui"),
			game:GetService("StarterPack"),
			game:GetService("ReplicatedStorage"),
		}
		for _, root in ipairs(roots) do
			pcall(function()
				for _, d in ipairs(root:GetDescendants()) do
					tryAdd(d)
				end
			end)
			task.wait()
		end
		if getloadedmodules then
			local ok, mods = pcall(getloadedmodules)
			if ok and mods then
				for _, m in ipairs(mods) do
					pcall(function()
						if m:IsA("LocalScript") or m:IsA("Script") then
							tryAdd(m)
						end
					end)
				end
			end
		end
		local count = #self.State.ModuleList
		if ui.ModuleCount then
			ui.ModuleCount.Text = count .. " script" .. (count == 1 and "" or "s")
			ui.ModuleCount.TextColor3 = self.Config.SUCCESS_GREEN
		end
	end)
end
function TI:AddLocalScriptToList(ls)
	if not self.State.UI then
		return
	end
	local ROW_H = 40
	local row = Instance.new("TextButton", self.State.UI.ModuleScroll)
	row.Size = UDim2.new(1, -2, 0, ROW_H)
	row.BackgroundColor3 = self.Config.BG_WHITE
	row.Text = ""
	row.BorderSizePixel = 0
	row.AutoButtonColor = false
	Instance.new("UICorner", row).CornerRadius = UDim.new(0, 3)
	local badge = Instance.new("TextLabel", row)
	badge.Size = UDim2.fromOffset(22, 14)
	badge.Position = UDim2.new(0, 3, 0.5, -7)
	badge.BackgroundColor3 = ls:IsA("LocalScript") and Color3.fromRGB(251, 146, 60) or Color3.fromRGB(239, 68, 68)
	badge.Text = ls:IsA("LocalScript") and "LS" or "S"
	badge.TextColor3 = Color3.new(1, 1, 1)
	badge.Font = Enum.Font.GothamBold
	badge.TextSize = 8
	badge.BorderSizePixel = 0
	Instance.new("UICorner", badge).CornerRadius = UDim.new(0, 3)
	local lbl = Instance.new("TextLabel", row)
	lbl.Size = UDim2.new(1, -30, 0, 20)
	lbl.Position = UDim2.fromOffset(28, 2)
	lbl.BackgroundTransparency = 1
	lbl.Text = ls.Name
	lbl.TextColor3 = self.Config.TEXT_BLACK
	lbl.Font = Enum.Font.GothamMedium
	lbl.TextSize = 12
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextTruncate = Enum.TextTruncate.AtEnd
	local ok, fp = pcall(function()
		return ls:GetFullName()
	end)
	local fullPath = ok and fp or ls.Name
	local pathLbl = Instance.new("TextLabel", row)
	pathLbl.Size = UDim2.new(1, -30, 0, 14)
	pathLbl.Position = UDim2.fromOffset(28, 22)
	pathLbl.BackgroundTransparency = 1
	pathLbl.Text = fullPath
	pathLbl.TextColor3 = self.Config.TEXT_GRAY
	pathLbl.Font = Enum.Font.Code
	pathLbl.TextSize = 9
	pathLbl.TextXAlignment = Enum.TextXAlignment.Left
	pathLbl.TextTruncate = Enum.TextTruncate.AtEnd
	local function deselectAll()
		for _, ch in ipairs(self.State.UI.ModuleScroll:GetChildren()) do
			if ch:IsA("TextButton") then
				ch.BackgroundColor3 = self.Config.BG_WHITE
			end
		end
	end
	row.MouseButton1Click:Connect(function()
		deselectAll()
		row.BackgroundColor3 = Color3.fromRGB(180, 100, 30)
		self.State.SelectedLocalScript = ls
		self:LoadLocalScript(ls)
	end)
	row.MouseEnter:Connect(function()
		if row.BackgroundColor3 ~= Color3.fromRGB(180, 100, 30) then
			row.BackgroundColor3 = self.Config.BG_LIGHT
		end
	end)
	row.MouseLeave:Connect(function()
		if row.BackgroundColor3 ~= Color3.fromRGB(180, 100, 30) then
			row.BackgroundColor3 = self.Config.BG_WHITE
		end
	end)
	table.insert(self.State.ModuleList, {
		Script = ls,
		Row = row,
		Name = ls.Name,
		Path = fullPath,
	})
end
function TI:FindScriptClosures(ls)
	local results = {}
	if not getgc then
		return results
	end
	local ok, gc = pcall(getgc, false)
	if not ok or type(gc) ~= "table" then
		return results
	end
	local getinfo = debug and debug.getinfo
	local getupv = getupvalues or (debug and debug.getupvalues)
	local getfenv_ = getfenv
	local lsName = ls.Name
	local ok2, lsPath = pcall(function()
		return ls:GetFullName()
	end)
	lsPath = ok2 and lsPath or lsName
	for _, fn in ipairs(gc) do
		if type(fn) ~= "function" then
			continue
		end
		local match = false
		if getinfo then
			local ok3, info = pcall(getinfo, fn, "S")
			if ok3 and info and info.source then
				local src = info.source:gsub("^@", "")
				if src:find(lsName, 1, true) or src:find(lsPath, 1, true) then
					match = true
				end
			end
		end
		if not match and getfenv_ then
			local ok4, fenv = pcall(getfenv_, fn)
			if ok4 and fenv and type(fenv) == "table" then
				local ok5, fenvScript = pcall(function()
					return rawget(fenv, "script")
				end)
				if ok5 and fenvScript == ls then
					match = true
				end
			end
		end
		if match then
			local upvalues = {}
			if getupv then
				local ok6, uvs = pcall(getupv, fn)
				if ok6 and type(uvs) == "table" then
					upvalues = uvs
				end
			end
			local fenv = nil
			if getfenv_ then
				pcall(function()
					fenv = getfenv_(fn)
				end)
			end
			local info = {}
			if getinfo then
				pcall(function()
					info = getinfo(fn, "nSl") or {}
				end)
			end
			table.insert(results, {
				fn = fn,
				upvalues = upvalues,
				fenv = fenv,
				info = info,
				label = (info.name or "?") .. "  [" .. (info.source or "?") .. ":" .. (info.linedefined or "?") .. "]",
			})
		end
	end
	return results
end
function TI:GetScriptConnections(ls)
	local results = {}
	if not getconnections then
		return results
	end
	local function scanObj(obj)
		local ok, props = pcall(function()
			return {
				obj.AncestryChanged,
				obj.AttributeChanged,
				obj.ChildAdded,
				obj.ChildRemoved,
				obj.DescendantAdded,
				obj.DescendantRemoving,
			}
		end)
		for _, sigName in ipairs({
			"Changed",
			"Fired",
			"OnClientEvent",
			"OnServerEvent",
			"InputBegan",
			"InputEnded",
			"MouseButton1Click",
		}) do
			pcall(function()
				local sig = (obj :: any)[sigName]
				if sig then
					local conns = getconnections(sig)
					for _, conn in ipairs(conns or {}) do
						table.insert(results, {
							object = obj,
							signal = sigName,
							conn = conn,
							enabled = conn.Enabled,
							fn = conn.Function,
						})
					end
				end
			end)
		end
	end
	pcall(function()
		scanObj(ls)
	end)
	pcall(function()
		for _, ch in ipairs(ls:GetDescendants()) do
			scanObj(ch)
		end
	end)
	return results
end
function TI:LoadLocalScript(ls)
	local ui = self.State.UI
	if not ui then
		return
	end
	local ok, fp = pcall(function()
		return ls:GetFullName()
	end)
	self.State.RootScriptPath = ok and fp or ls.Name
	self.State.RootScriptName = ls.Name
	self.State.RootScriptClass = ls.ClassName
	self:_showNotification("Scanning: " .. ls.Name .. "...", "info")
	task.spawn(function()
		self.State.LSClosures = self:FindScriptClosures(ls)
		self.State.LSConnections = self:GetScriptConnections(ls)
		local ui2 = self.State.UI
		if ui2 and ui2.SVSwitchTab then
			ui2.SVSwitchTab("ls")
		end
		self:RefreshLSPanel()
		self:_showNotification(
			ls.Name
				.. "  →  "
				.. #self.State.LSClosures
				.. " closure(s)  /  "
				.. #self.State.LSConnections
				.. " connection(s)",
			"success"
		)
	end)
end
function TI:PatchUpvalue(closure, uvIndex, uvName, newValue)
	local setupv = setupvalue or (debug and debug.setupvalue)
	if not setupv then
		self:_showNotification("setupvalue not available", "error")
		return false
	end
	local ok, err = pcall(setupv, closure.fn, uvIndex, newValue)
	if not ok then
		self:_showNotification("Upvalue patch failed: " .. tostring(err), "error")
		return false
	end
	local patchId = self:_generateUID()
	local snap = {}
	for _, v in ipairs(self.State.PathStack) do
		table.insert(snap, v)
	end
	local patch = {
		ID = patchId,
		Table = nil,
		Key = uvName or ("upv[" .. uvIndex .. "]"),
		Original = closure.upvalues[uvIndex],
		NewValue = newValue,
		AppliedValue = newValue,
		TargetKind = "Closure",
		WriteStrategy = "upvalue",
		Frozen = false,
		Type = type(newValue),
		Timestamp = tick(),
		Active = true,
		Connection = nil,
		HookMethod = "setupvalue",
		HookOriginalRef = nil,
		PathStack = snap,
		RootScriptPath = self.State.RootScriptPath,
		RootScriptName = self.State.RootScriptName,
		RootScriptClass = self.State.RootScriptClass,
		IsLSPatch = true,
		LSClosure = closure.fn,
		LSUVIndex = uvIndex,
	}
	self.State.ActivePatches[patchId] = patch
	self:RefreshPatchList()
	self:_showNotification("Upvalue patched: " .. tostring(uvName or uvIndex), "success")
	return true
end
function TI:PatchFenvKey(closure, key, newValue)
	local fenv = closure.fenv
	if type(fenv) ~= "table" then
		self:_showNotification("No fenv accessible on this closure", "error")
		return false
	end
	local original = rawget(fenv, key)
	rawset(fenv, key, newValue)
	local patchId = self:_generateUID()
	local snap = {}
	for _, v in ipairs(self.State.PathStack) do
		table.insert(snap, v)
	end
	local patch = {
		ID = patchId,
		Table = fenv,
		Key = key,
		Original = original,
		NewValue = newValue,
		AppliedValue = newValue,
		TargetKind = "Closure",
		WriteStrategy = "environment_key",
		Frozen = false,
		Type = type(newValue),
		Timestamp = tick(),
		Active = true,
		Connection = nil,
		HookMethod = "fenv",
		HookOriginalRef = nil,
		PathStack = snap,
		RootScriptPath = self.State.RootScriptPath,
		RootScriptName = self.State.RootScriptName,
		RootScriptClass = self.State.RootScriptClass,
		IsLSPatch = true,
	}
	self.State.ActivePatches[patchId] = patch
	self:RefreshPatchList()
	self:_showNotification("fenv." .. tostring(key) .. " patched", "success")
	return true
end
function TI:DisconnectConnection(connEntry)
	pcall(function()
		connEntry.conn:Disconnect()
	end)
	self:_showNotification("Disconnected: " .. connEntry.signal, "success")
end
function TI:RefreshLSPanel()
	local ui = self.State.UI
	if not ui or not ui.LSPanel then
		return
	end
	for _, ch in ipairs(ui.LSClosureScroll:GetChildren()) do
		if not ch:IsA("UIListLayout") then
			ch:Destroy()
		end
	end
	for _, ch in ipairs(ui.LSConnScroll:GetChildren()) do
		if not ch:IsA("UIListLayout") then
			ch:Destroy()
		end
	end
	ui.LSClosureCount.Text = #self.State.LSClosures .. " closure(s)"
	ui.LSConnCount.Text = #self.State.LSConnections .. " connection(s)"
	local getupv = getupvalues or (debug and debug.getupvalues)
	local getupvn = getupvalnames or (debug and debug.getupvalnames)
	for ci, closure in ipairs(self.State.LSClosures) do
		local hdr = Instance.new("TextButton", ui.LSClosureScroll)
		hdr.Size = UDim2.new(1, -2, 0, 22)
		hdr.BackgroundColor3 = Color3.fromRGB(28, 28, 38)
		hdr.Text = ""
		hdr.BorderSizePixel = 0
		hdr.AutoButtonColor = false
		Instance.new("UICorner", hdr).CornerRadius = UDim.new(0, 3)
		local hdrLbl = Instance.new("TextLabel", hdr)
		hdrLbl.Size = UDim2.new(1, -70, 1, 0)
		hdrLbl.Position = UDim2.fromOffset(6, 0)
		hdrLbl.BackgroundTransparency = 1
		hdrLbl.Text = closure.label
		hdrLbl.TextColor3 = Color3.fromRGB(251, 146, 60)
		hdrLbl.Font = Enum.Font.GothamMedium
		hdrLbl.TextSize = 10
		hdrLbl.TextXAlignment = Enum.TextXAlignment.Left
		hdrLbl.TextTruncate = Enum.TextTruncate.AtEnd
		local hookBtn = self:_createButton(hdr, "Hook", UDim2.fromOffset(44, 14), UDim2.new(1, -48, 0.5, -7), function()
			self:_showNotification(
				"Select the closure then use the Script Viewer to write a replacement, then click Apply Hook",
				"info"
			)
			if ui.SVSwitchTab then
				ui.SVSwitchTab("script")
			end
			self.State._PendingHookClosure = closure.fn
			ui.ScriptViewerOutput.Text = "-- Write your replacement function body here.\n"
				.. "-- It will be wrapped as: function(...) <your code> end\n"
				.. "-- Then click 'Apply Hook' to hook this closure.\n\n"
				.. "-- Original closure: "
				.. closure.label
		end)
		hookBtn.BackgroundColor3 = Color3.fromRGB(99, 102, 241)
		hookBtn.TextSize = 9
		local uvs = closure.upvalues or {}
		local uvnames = {}
		if getupvn then
			pcall(function()
				local names = getupvn(closure.fn)
				if type(names) == "table" then
					uvnames = names
				end
			end)
		end
		for uvIdx, uvVal in ipairs(uvs) do
			local uvName = uvnames[uvIdx] or ("upv[" .. uvIdx .. "]")
			local uvRow = Instance.new("Frame", ui.LSClosureScroll)
			uvRow.Size = UDim2.new(1, -2, 0, 20)
			uvRow.BackgroundColor3 = self.Config.BG_WHITE
			uvRow.BorderSizePixel = 0
			Instance.new("UICorner", uvRow).CornerRadius = UDim.new(0, 2)
			local stripe = Instance.new("Frame", uvRow)
			stripe.Size = UDim2.new(0, 2, 1, 0)
			stripe.BackgroundColor3 = Color3.fromRGB(251, 146, 60)
			stripe.BorderSizePixel = 0
			local uvLbl = Instance.new("TextLabel", uvRow)
			uvLbl.Size = UDim2.new(0.45, -10, 1, 0)
			uvLbl.Position = UDim2.fromOffset(8, 0)
			uvLbl.BackgroundTransparency = 1
			uvLbl.Text = uvName
			uvLbl.TextColor3 = self.Config.TEXT_GRAY
			uvLbl.Font = Enum.Font.Code
			uvLbl.TextSize = 9
			uvLbl.TextXAlignment = Enum.TextXAlignment.Left
			uvLbl.TextTruncate = Enum.TextTruncate.AtEnd
			local uvVal2 = Instance.new("TextLabel", uvRow)
			uvVal2.Size = UDim2.new(0.35, 0, 1, 0)
			uvVal2.Position = UDim2.new(0.45, 0, 0, 0)
			uvVal2.BackgroundTransparency = 1
			local vt = type(uvVal)
			uvVal2.Text = vt == "string" and string.format("%q", uvVal):sub(1, 30)
				or vt == "number" and tostring(uvVal)
				or vt == "boolean" and tostring(uvVal)
				or "[" .. vt .. "]"
			uvVal2.TextColor3 = vt == "number" and Color3.fromRGB(251, 191, 36)
				or vt == "string" and Color3.fromRGB(134, 239, 172)
				or vt == "boolean" and Color3.fromRGB(56, 189, 248)
				or self.Config.TEXT_GRAY
			uvVal2.Font = Enum.Font.Code
			uvVal2.TextSize = 9
			uvVal2.TextXAlignment = Enum.TextXAlignment.Left
			uvVal2.TextTruncate = Enum.TextTruncate.AtEnd
			local patchBtn = self:_createButton(
				uvRow,
				"Patch",
				UDim2.fromOffset(38, 14),
				UDim2.new(1, -42, 0.5, -7),
				function()
					uvVal2.Visible = false
					local box = Instance.new("TextBox", uvRow)
					box.Size = UDim2.new(0.35, 0, 1, 0)
					box.Position = UDim2.new(0.45, 0, 0, 0)
					box.BackgroundColor3 = Color3.fromRGB(20, 20, 30)
					box.BorderSizePixel = 0
					box.Text = uvVal2.Text
					box.TextColor3 = Color3.new(1, 1, 1)
					box.Font = Enum.Font.Code
					box.TextSize = 9
					box.ClearTextOnFocus = false
					box:CaptureFocus()
					box.FocusLost:Connect(function(enter)
						local raw = box.Text
						box:Destroy()
						uvVal2.Visible = true
						if not enter then
							return
						end
						local parsed
						if raw == "true" then
							parsed = true
						elseif raw == "false" then
							parsed = false
						elseif raw == "nil" then
							parsed = nil
						else
							local n = tonumber(raw)
							if n then
								parsed = n
							else
								parsed = raw:match('^"(.*)"$') or raw:match("^'(.*)'$") or raw
							end
						end
						self:PatchUpvalue(closure, uvIdx, uvName, parsed)
						uvVal2.Text = tostring(parsed)
					end)
				end
			)
			patchBtn.BackgroundColor3 = Color3.fromRGB(60, 80, 160)
			patchBtn.TextSize = 8
		end
		if closure.fenv and type(closure.fenv) == "table" then
			local fenvRow = Instance.new("Frame", ui.LSClosureScroll)
			fenvRow.Size = UDim2.new(1, -2, 0, 20)
			fenvRow.BackgroundColor3 = Color3.fromRGB(24, 32, 24)
			fenvRow.BorderSizePixel = 0
			Instance.new("UICorner", fenvRow).CornerRadius = UDim.new(0, 2)
			local fenvLbl = Instance.new("TextLabel", fenvRow)
			fenvLbl.Size = UDim2.new(1, -80, 1, 0)
			fenvLbl.Position = UDim2.fromOffset(6, 0)
			fenvLbl.BackgroundTransparency = 1
			fenvLbl.TextColor3 = self.Config.SUCCESS_GREEN
			fenvLbl.Font = Enum.Font.GothamMedium
			fenvLbl.TextSize = 9
			fenvLbl.TextXAlignment = Enum.TextXAlignment.Left
			local fenvKeys = 0
			for _ in pairs(closure.fenv) do
				fenvKeys += 1
			end
			fenvLbl.Text = "fenv  (" .. fenvKeys .. " keys)"
			local diveBtn = self:_createButton(
				fenvRow,
				"Dive",
				UDim2.fromOffset(38, 14),
				UDim2.new(1, -84, 0.5, -7),
				function()
					self:DrillDown("fenv[" .. ci .. "]", closure.fenv)
					if ui.SVSwitchTab then
						ui.SVSwitchTab("inspector")
					end
				end
			)
			diveBtn.BackgroundColor3 = Color3.fromRGB(40, 100, 60)
			diveBtn.TextSize = 8
		end
		task.wait()
	end
	for _, conn in ipairs(self.State.LSConnections) do
		local row = Instance.new("Frame", ui.LSConnScroll)
		row.Size = UDim2.new(1, -2, 0, 22)
		row.BackgroundColor3 = self.Config.BG_WHITE
		row.BorderSizePixel = 0
		Instance.new("UICorner", row).CornerRadius = UDim.new(0, 3)
		local enabledDot = Instance.new("Frame", row)
		enabledDot.Size = UDim2.fromOffset(6, 6)
		enabledDot.Position = UDim2.new(0, 4, 0.5, -3)
		enabledDot.BackgroundColor3 = conn.enabled and self.Config.SUCCESS_GREEN or self.Config.FROZEN_RED
		enabledDot.BorderSizePixel = 0
		Instance.new("UICorner", enabledDot).CornerRadius = UDim.new(0.5, 0)
		local connLbl = Instance.new("TextLabel", row)
		connLbl.Size = UDim2.new(1, -130, 1, 0)
		connLbl.Position = UDim2.fromOffset(14, 0)
		connLbl.BackgroundTransparency = 1
		local objName = "?"
		pcall(function()
			objName = conn.object.Name
		end)
		connLbl.Text = objName .. "." .. conn.signal
		connLbl.TextColor3 = self.Config.TEXT_BLACK
		connLbl.Font = Enum.Font.Code
		connLbl.TextSize = 9
		connLbl.TextXAlignment = Enum.TextXAlignment.Left
		connLbl.TextTruncate = Enum.TextTruncate.AtEnd
		local dcBtn = self:_createButton(row, "Disc", UDim2.fromOffset(36, 14), UDim2.new(1, -80, 0.5, -7), function()
			self:DisconnectConnection(conn)
			enabledDot.BackgroundColor3 = self.Config.FROZEN_RED
		end)
		dcBtn.BackgroundColor3 = Color3.fromRGB(150, 40, 40)
		dcBtn.TextSize = 8
		local hookConnBtn = self:_createButton(
			row,
			"Hook",
			UDim2.fromOffset(36, 14),
			UDim2.new(1, -40, 0.5, -7),
			function()
				if conn.fn and hookfunction then
					self:_showNotification("Switch to Script tab and write a replacement, then Apply Hook", "info")
					self.State._PendingHookClosure = conn.fn
					if ui.SVSwitchTab then
						ui.SVSwitchTab("script")
					end
				else
					self:_showNotification("hookfunction not available", "error")
				end
			end
		)
		hookConnBtn.BackgroundColor3 = Color3.fromRGB(99, 102, 241)
		hookConnBtn.TextSize = 8
	end
end
function TI:_moduleKey(ms)
	if typeof(ms) == "Instance" then
		local ok, full = pcall(function()
			return ms:GetFullName()
		end)
		if ok and full and full ~= "" then
			return "instance:" .. full
		end
		return "instance:" .. tostring(ms)
	end
	return tostring(ms)
end
function TI:_isKnownModule(ms)
	local key = self:_moduleKey(ms)
	if self.State.ModuleSeen[key] then
		return true
	end
	self.State.ModuleSeen[key] = true
	return false
end
function TI:ScanGCModules()
	local env = type(getgenv) == "function" and getgenv() or _G
	local getgcFn = type(env) == "table" and env.getgc or nil
	if type(getgcFn) ~= "function" then
		getgcFn = rawget(_G, "getgc")
	end
	if type(getgcFn) ~= "function" then
		return 0, "getgc unavailable"
	end
	local ok, objects = pcall(function()
		return getgcFn(false)
	end)
	if not ok or type(objects) ~= "table" then
		return 0, "getgc(false) unavailable"
	end
	local found = 0
	local checked = {}
	local function consider(obj)
		if typeof(obj) ~= "Instance" then
			return
		end
		local okClass, isModule = pcall(function()
			return obj:IsA("ModuleScript")
		end)
		if not okClass or not isModule or ROBLOX_MODULE_BLACKLIST[obj.Name] then
			return
		end
		local key = self:_moduleKey(obj)
		if checked[key] then
			return
		end
		checked[key] = true
		if not self:_isKnownModule(obj) then
			found += 1
			self:AddModuleToList(obj, "GC direct")
		else
			for _, md in ipairs(self.State.ModuleList) do
				if md.Script == obj then
					md.GC = true
					md.Source = "Hierarchy + GC"
					if md.SourceLabel then
						md.SourceLabel.Text = "GC"
						md.SourceLabel.Visible = true
					end
					break
				end
			end
		end
	end
	for i, obj in ipairs(objects) do
		consider(obj)
		if i % 50 == 0 then
			task.wait()
		end
	end
	self.State.GCModuleCount = found
	return found, nil
end
function TI:ScanModules()
	local ui = self.State.UI
	if not ui then
		return
	end
	for _, c in ipairs(ui.ModuleScroll:GetChildren()) do
		if not c:IsA("UIListLayout") then
			c:Destroy()
		end
	end
	self.State.ModuleList = {}
	self.State.ModuleSeen = {}
	self.State.GCModuleCount = 0
	if ui.ModuleCount then
		ui.ModuleCount.Text = "Scanning..."
		ui.ModuleCount.TextColor3 = self.Config.TEXT_GRAY
	end
	task.spawn(function()
		local roots = { ReplicatedStorage, Players.LocalPlayer, Workspace }
		pcall(function()
			for _, plr in ipairs(Players:GetPlayers()) do
				table.insert(roots, plr)
			end
		end)
		for _, root in ipairs(roots) do
			if root then
				local ok, descendants = pcall(function()
					return root:GetDescendants()
				end)
				if ok then
					for i, obj in ipairs(descendants) do
						if obj:IsA("ModuleScript") and not ROBLOX_MODULE_BLACKLIST[obj.Name] then
							if not self:_isKnownModule(obj) then
								self:AddModuleToList(obj, "Hierarchy")
							end
						end
						if i % 100 == 0 then
							task.wait()
						end
					end
				end
				task.wait()
			end
		end
		local gcFound, gcErr = self:ScanGCModules()
		local count = #self.State.ModuleList
		if ui.ModuleCount then
			if gcErr then
				ui.ModuleCount.Text = count .. " module" .. (count == 1 and "" or "s") .. " • GC unavailable"
			else
				ui.ModuleCount.Text = count
					.. " module"
					.. (count == 1 and "" or "s")
					.. " • "
					.. gcFound
					.. " GC-only"
			end
			ui.ModuleCount.TextColor3 = self.Config.SUCCESS_GREEN
		end
		self:_showNotification(
			"Found " .. count .. " modules" .. (gcFound > 0 and (" (" .. gcFound .. " GC-only)") or ""),
			"success"
		)
	end)
end
function TI:AddModuleToList(ms, source)
	if not self.State.UI then
		return
	end
	local ROW_H = 40
	local BADGE_W = 40
	source = source or "Hierarchy"
	local row = Instance.new("TextButton", self.State.UI.ModuleScroll)
	row.Size = UDim2.new(1, -2, 0, ROW_H)
	row.BackgroundColor3 = self.Config.BG_WHITE
	row.Text = ""
	row.BorderSizePixel = 0
	row.AutoButtonColor = false
	local classIcon = Instance.new("TextLabel", row)
	classIcon.Name = "ClassIcon"
	classIcon.Size = UDim2.fromOffset(16, 18)
	classIcon.Position = UDim2.fromOffset(4, 2)
	classIcon.BackgroundTransparency = 1
	classIcon.Font = Enum.Font.GothamBold
	classIcon.TextSize = 12
	classIcon.TextXAlignment = Enum.TextXAlignment.Center
	local classIconData = {
		ModuleScript = { "◆", Color3.fromRGB(100, 190, 255) },
		LocalScript = { "ƒ", Color3.fromRGB(100, 220, 160) },
		Script = { "ƒ", Color3.fromRGB(255, 190, 90) },
	}
	local iconData = classIconData[ms.ClassName] or { "◆", self.Config.HIGHLIGHT }
	classIcon.Text = iconData[1]
	classIcon.TextColor3 = iconData[2]
	local lbl = Instance.new("TextLabel", row)
	lbl.Size = UDim2.new(1, -(BADGE_W + 26), 0, 18)
	lbl.Position = UDim2.fromOffset(23, 2)
	lbl.BackgroundTransparency = 1
	lbl.Text = ms.Name
	lbl.TextColor3 = self.Config.TEXT_BLACK
	lbl.Font = Enum.Font.GothamMedium
	lbl.TextSize = 11
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextTruncate = Enum.TextTruncate.AtEnd
	local sourceLabel = Instance.new("TextLabel", row)
	sourceLabel.Name = "SourceLabel"
	sourceLabel.Size = UDim2.fromOffset(34, 14)
	sourceLabel.Position = UDim2.new(1, -(BADGE_W + 38), 0, 3)
	sourceLabel.BackgroundColor3 = Color3.fromRGB(90, 55, 150)
	sourceLabel.Text = "GC"
	sourceLabel.TextColor3 = Color3.new(1, 1, 1)
	sourceLabel.Font = Enum.Font.GothamBold
	sourceLabel.TextSize = 7
	sourceLabel.BorderSizePixel = 0
	sourceLabel.Visible = source ~= "Hierarchy"
	Instance.new("UICorner", sourceLabel).CornerRadius = UDim.new(0, 3)
	local fullPath = ms:GetFullName()
	local screenGui = self.State.UI.ScreenGui
	local pathTip = screenGui and screenGui:FindFirstChild("OverseerScriptPathTooltip")
	if screenGui and not pathTip then
		pathTip = Instance.new("Frame")
		pathTip.Name = "OverseerScriptPathTooltip"
		pathTip.Visible = false
		pathTip.AutomaticSize = Enum.AutomaticSize.XY
		pathTip.Size = UDim2.fromOffset(0, 0)
		pathTip.BackgroundColor3 = self.Config.BG_DARK
		pathTip.BackgroundTransparency = 0.02
		pathTip.BorderSizePixel = 0
		pathTip.ZIndex = 10000
		pathTip.Parent = screenGui
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 4)
		corner.Parent = pathTip
		local stroke = Instance.new("UIStroke")
		stroke.Color = self.Config.ACCENT
		stroke.Thickness = 1
		stroke.Parent = pathTip
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 8)
		pad.PaddingRight = UDim.new(0, 8)
		pad.PaddingTop = UDim.new(0, 5)
		pad.PaddingBottom = UDim.new(0, 5)
		pad.Parent = pathTip
		local txt = Instance.new("TextLabel")
		txt.Name = "PathText"
		txt.BackgroundTransparency = 1
		txt.AutomaticSize = Enum.AutomaticSize.XY
		txt.Size = UDim2.fromOffset(0, 0)
		txt.Font = Enum.Font.Code
		txt.TextSize = 10
		txt.TextColor3 = self.Config.TEXT_BLACK
		txt.TextXAlignment = Enum.TextXAlignment.Left
		txt.TextYAlignment = Enum.TextYAlignment.Center
		txt.TextWrapped = false
		txt.ZIndex = 10001
		txt.Parent = pathTip
	end
	local serviceAbbrev = {
		ReplicatedStorage = "RS",
		Players = "Plr",
		Workspace = "WS",
		ServerScriptService = "SSS",
		StarterGui = "SG",
		StarterPack = "SP",
	}
	local shortPath = fullPath:gsub("^(%a+)", function(svc)
		return serviceAbbrev[svc] or svc
	end)
	local pathLbl = Instance.new("TextLabel", row)
	pathLbl.Size = UDim2.new(1, -(BADGE_W + 26), 0, 14)
	pathLbl.Position = UDim2.fromOffset(23, 22)
	pathLbl.BackgroundTransparency = 1
	pathLbl.Text = shortPath
	pathLbl.TextColor3 = self.Config.TEXT_GRAY
	pathLbl.Font = Enum.Font.Code
	pathLbl.TextSize = 9
	pathLbl.TextXAlignment = Enum.TextXAlignment.Left
	pathLbl.TextTruncate = Enum.TextTruncate.AtEnd
	if source ~= "Hierarchy" then
		pathLbl.Text = "[" .. source .. "] " .. shortPath
	end
	local BADGE_COLORS = {
		["table"] = Color3.fromRGB(56, 189, 248),
		["function"] = Color3.fromRGB(251, 191, 36),
		["nil"] = Color3.fromRGB(120, 120, 140),
		["other"] = Color3.fromRGB(239, 68, 68),
		["?"] = Color3.fromRGB(60, 60, 80),
	}
	local badge = Instance.new("TextLabel", row)
	badge.Name = "ReturnBadge"
	badge.Size = UDim2.fromOffset(BADGE_W - 4, 16)
	badge.Position = UDim2.new(1, -BADGE_W, 0.5, -8)
	badge.BackgroundColor3 = BADGE_COLORS["?"]
	badge.Text = "?"
	badge.TextColor3 = Color3.new(1, 1, 1)
	badge.Font = Enum.Font.GothamBold
	badge.TextSize = 8
	badge.BorderSizePixel = 0
	badge.TextXAlignment = Enum.TextXAlignment.Center
	Instance.new("UICorner", badge).CornerRadius = UDim.new(0, 3)
	local function deselectAll()
		for _, child in ipairs(self.State.UI.ModuleScroll:GetChildren()) do
			if child:IsA("TextButton") then
				child.BackgroundColor3 = self.Config.BG_WHITE
				for _, l in ipairs(child:GetChildren()) do
					if l:IsA("TextLabel") and l.Name ~= "ReturnBadge" then
						if l.Font == Enum.Font.GothamMedium or l.Font == Enum.Font.Code then
							l.TextColor3 = l.Font == Enum.Font.GothamMedium and self.Config.TEXT_BLACK
								or self.Config.TEXT_GRAY
						end
					end
				end
			end
		end
	end
	row.MouseButton1Click:Connect(function()
		deselectAll()
		row.BackgroundColor3 = self.Config.HIGHLIGHT
		lbl.TextColor3 = Color3.new(1, 1, 1)
		pathLbl.TextColor3 = Color3.fromRGB(180, 230, 255)
		self.State.SelectedModule = ms
		if self.State.UI.ScriptViewerName then
			self.State.UI.ScriptViewerScroll.CanvasPosition = Vector2.new(0, 0)
			self.State.UI.ScriptViewerName.Text = ms.Name .. "  (" .. fullPath .. ")"
			self.State.UI.ScriptViewerOutput.Text = "← Click Decompile to send '" .. ms.Name .. "' to lua.expert"
			self.State.UI.ScriptViewerStatus.Text = ""
		end
		self:LoadModule(ms, badge, BADGE_COLORS)
	end)
	row.MouseEnter:Connect(function()
		if row.BackgroundColor3 ~= self.Config.HIGHLIGHT then
			row.BackgroundColor3 = self.Config.BG_LIGHT
		end
		if pathTip and screenGui then
			local currentPath = fullPath
			pcall(function()
				currentPath = ms:GetFullName()
			end)
			local tipText = pathTip:FindFirstChild("PathText")
			if tipText then
				tipText.Text = currentPath
			end
			pathTip.Visible = true
			local p = row.AbsolutePosition
			local viewport = screenGui.AbsoluteSize
			local tipSize = pathTip.AbsoluteSize
			local x = math.clamp(p.X + 12, 4, math.max(4, viewport.X - tipSize.X - 4))
			local y = p.Y + row.AbsoluteSize.Y + 3
			if y + tipSize.Y > viewport.Y - 4 then
				y = math.max(4, p.Y - tipSize.Y - 3)
			end
			pathTip.Position = UDim2.fromOffset(x, y)
		end
	end)
	row.MouseLeave:Connect(function()
		if row.BackgroundColor3 ~= self.Config.HIGHLIGHT then
			row.BackgroundColor3 = self.Config.BG_WHITE
		end
		if pathTip then
			pathTip.Visible = false
		end
	end)
	table.insert(self.State.ModuleList, {
		Script = ms,
		Row = row,
		Name = ms.Name,
		Path = fullPath,
		Badge = badge,
		Source = source,
		GC = source ~= "Hierarchy",
		SourceLabel = sourceLabel,
	})
end
function TI:LoadModule(ms)
	local success, result, done = false, nil, false
	task.spawn(function()
		success, result = pcall(require, ms)
		done = true
	end)
	local t = 0
	while not done and t < 2 do
		task.wait(0.1)
		t += 0.1
	end
	if not done then
		self:_showNotification("Timeout loading: " .. ms.Name, "warning")
		return
	end
	if not success then
		self:_showNotification("Error: " .. tostring(result), "error")
		return
	end
	if result == nil then
		result = { ["[Module]"] = ms.Name, ["[Returns]"] = "nil" }
	end
	if type(result) ~= "table" then
		result = { ["[Value]"] = result, ["[Type]"] = type(result) }
	end
	self.State._RootTable = result
	self.State.CurrentTable = result
	self.State.PathStack = {}
	self.State.VisitedTables = {}
	local ok, fp = pcall(function()
		return ms:GetFullName()
	end)
	self.State.RootScriptPath = ok and fp or ms.Name
	self.State.RootScriptName = ms.Name
	self.State.RootScriptClass = ms.ClassName
	self:RefreshInspector()
	self:_showNotification("Loaded: " .. ms.Name, "success")
end
function TI:FilterModules(query)
	query = query:lower()
	for _, md in ipairs(self.State.ModuleList) do
		md.Row.Visible = query == "" or md.Name:lower():find(query, 1, true) ~= nil
	end
end
local ICON_B64 =
	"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"
local _ICON_ASSET = nil
local function _getIconAsset()
	if _ICON_ASSET then
		return _ICON_ASSET
	end
	if type(writefile) == "function" and type(getcustomasset) == "function" then
		local path = "zukamisc_icons/TI_logo.jpg"
		pcall(makefolder, "zukamisc_icons")
		pcall(function()
			local b = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
			local data = ICON_B64:gsub("[^" .. b .. "=]", "")
			local result = {}
			local i = 1
			while i <= #data do
				local c1 = (b:find(data:sub(i, i), 1, true) or 1) - 1
				local c2 = (b:find(data:sub(i + 1, i + 1), 1, true) or 1) - 1
				local c3 = data:sub(i + 2, i + 2) == "=" and 0 or ((b:find(data:sub(i + 2, i + 2), 1, true) or 1) - 1)
				local c4 = data:sub(i + 3, i + 3) == "=" and 0 or ((b:find(data:sub(i + 3, i + 3), 1, true) or 1) - 1)
				local n = c1 * 262144 + c2 * 4096 + c3 * 64 + c4
				result[#result + 1] = string.char(math.floor(n / 65536))
				if data:sub(i + 2, i + 2) ~= "=" then
					result[#result + 1] = string.char(math.floor((n % 65536) / 256))
				end
				if data:sub(i + 3, i + 3) ~= "=" then
					result[#result + 1] = string.char(n % 256)
				end
				i = i + 4
			end
			writefile(path, table.concat(result))
		end)
		local ok, asset = pcall(getcustomasset, path)
		if ok and asset and asset ~= "" then
			_ICON_ASSET = asset
			return asset
		end
	end
	_ICON_ASSET = ""
	return ""
end
local function _makeIconImage(parent, size, zIndex)
	local img = Instance.new("ImageLabel", parent)
	img.Size = UDim2.fromOffset(size, size)
	img.Position = UDim2.new(0.5, -size / 2, 0.5, -size / 2)
	img.BackgroundTransparency = 1
	img.Image = ""
	img.ZIndex = zIndex or 2
	img.ScaleType = Enum.ScaleType.Fit
	task.spawn(function()
		local asset = _getIconAsset()
		img.Image = asset
	end)
	return img
end
function TI:Minimize()
	local ui = self.State.UI
	if not ui or ui.Minimized then
		return
	end
	ui.Minimized = true
	ui._savedPosition = ui.Main.Position
	local offX = ui.Main.Position.X.Offset + ui.Main.AbsoluteSize.X + 40
	local slideOut = TweenService:Create(ui.Main, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Position = UDim2.new(ui.Main.Position.X.Scale, offX, ui.Main.Position.Y.Scale, ui.Main.Position.Y.Offset),
	})
	slideOut:Play()
	slideOut.Completed:Connect(function()
		ui.Main.Visible = false
		ui.RestoreTab.Position = UDim2.new(1, 8, 0, -34)
		ui.RestoreTab.Visible = true
		TweenService:Create(ui.RestoreTab, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Position = UDim2.new(1, -48, 0, -34),
		}):Play()
	end)
end
function TI:Restore()
	local ui = self.State.UI
	if not ui or not ui.Minimized then
		return
	end
	ui.Minimized = false
	local savedPos = ui._savedPosition or UDim2.new(0.5, -530, 0.5, -360)
	TweenService:Create(ui.RestoreTab, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Position = UDim2.new(1, 8, 0, -34),
	}):Play()
	task.delay(0.15, function()
		ui.RestoreTab.Visible = false
	end)
	ui.Main.Position = UDim2.new(
		savedPos.X.Scale,
		savedPos.X.Offset + ui.Main.AbsoluteSize.X + 40,
		savedPos.Y.Scale,
		savedPos.Y.Offset
	)
	ui.Main.Visible = true
	TweenService:Create(ui.Main, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Position = savedPos,
	}):Play()
end
function TI:ScanGC(filterType, searchText)
	local results = {}
	local seen = {}
	local function addResult(kind, label, ref)
		if seen[ref] then
			return
		end
		seen[ref] = true
		local t = type(ref)
		if filterType and filterType ~= "all" and t ~= filterType then
			return
		end
		if searchText and searchText ~= "" then
			if not label:lower():find(searchText:lower(), 1, true) then
				return
			end
		end
		table.insert(results, { kind = kind, label = label, ref = ref, valueType = t })
	end
	if type(getgc) == "function" then
		local ok, gc = pcall(getgc, true)
		if ok and gc then
			for i, v in ipairs(gc) do
				local t = type(v)
				if t == "table" or t == "function" then
					local label
					if t == "table" then
						local n = 0
						pcall(function()
							for _ in pairs(v) do
								n += 1
								if n > 100 then
									break
								end
							end
						end)
						label = string.format("gc[%d]  {%d+ keys}", i, n)
					else
						local info = ""
						if debug and debug.getinfo then
							local ok2, di = pcall(debug.getinfo, v)
							if ok2 and di then
								info = string.format(" (%s:%s)", (di.source or "?"):sub(1, 18), di.linedefined or "?")
							end
						end
						label = string.format("gc[%d]  fn%s", i, info)
					end
					addResult("gc", label, v)
				end
			end
		end
	end
	if type(getreg) == "function" then
		local ok, reg = pcall(getreg)
		if ok and type(reg) == "table" then
			for k, v in pairs(reg) do
				local t = type(v)
				if t == "table" or t == "function" then
					addResult("reg", "reg[" .. tostring(k) .. "]", v)
				end
			end
		end
	end
	if type(getgenv) == "function" then
		local ok, genv = pcall(getgenv)
		if ok and type(genv) == "table" then
			for k, v in pairs(genv) do
				local t = type(v)
				if t == "table" or t == "function" then
					addResult("genv", "genv." .. tostring(k), v)
				end
			end
		end
	end
	local getupvals = (type(getupvalues) == "function" and getupvalues)
		or (debug and type(debug.getupvalues) == "function" and debug.getupvalues)
	if getupvals and type(getgc) == "function" then
		local ok2, gc2 = pcall(getgc, true)
		if ok2 and gc2 then
			for _, fn in ipairs(gc2) do
				if type(fn) == "function" then
					local ok3, upvals = pcall(getupvals, fn)
					if ok3 and type(upvals) == "table" then
						for upName, upVal in pairs(upvals) do
							local t = type(upVal)
							if t == "table" or t == "function" then
								local fnLabel = "?"
								if debug and debug.getinfo then
									local ok4, di = pcall(debug.getinfo, fn)
									if ok4 and di then
										fnLabel = (di.source or "?"):sub(1, 16) .. ":" .. (di.linedefined or "?")
									end
								end
								addResult("upv", string.format("upv[%s]  via %s", tostring(upName), fnLabel), upVal)
							end
						end
					end
				end
			end
		end
	end
	return results
end
function TI:PopulateGCPanel(filterType, searchText)
	local ui = self.State.UI
	if not ui or not ui.GCScroll then
		return
	end
	for _, c in ipairs(ui.GCScroll:GetChildren()) do
		if not c:IsA("UIListLayout") then
			c:Destroy()
		end
	end
	ui.GCStatus.Text = "Scanning..."
	ui.GCStatus.TextColor3 = self.Config.TEXT_GRAY
	task.spawn(function()
		local results = self:ScanGC(filterType, searchText)
		local shown = 0
		for i, entry in ipairs(results) do
			if i > 400 then
				break
			end
			shown += 1
			local row = Instance.new("Frame", ui.GCScroll)
			row.Size = UDim2.new(1, -2, 0, self.Config.ROW_HEIGHT)
			row.BackgroundColor3 = self.Config.BG_WHITE
			row.BorderSizePixel = 0
			row.LayoutOrder = i
			local kindColors = {
				gc = Color3.fromRGB(99, 102, 241),
				reg = Color3.fromRGB(56, 189, 248),
				genv = Color3.fromRGB(34, 197, 94),
				upv = Color3.fromRGB(251, 191, 36),
			}
			local badge = Instance.new("TextLabel", row)
			badge.Size = UDim2.fromOffset(32, 14)
			badge.Position = UDim2.new(0, 2, 0.5, -7)
			badge.BackgroundColor3 = kindColors[entry.kind] or self.Config.ACCENT
			badge.Text = entry.kind
			badge.TextColor3 = Color3.new(0, 0, 0)
			badge.Font = Enum.Font.GothamBold
			badge.TextSize = 8
			badge.BorderSizePixel = 0
			Instance.new("UICorner", badge).CornerRadius = UDim.new(0, 3)
			local typeIcon = Instance.new("TextLabel", row)
			typeIcon.Size = UDim2.fromOffset(14, self.Config.ROW_HEIGHT)
			typeIcon.Position = UDim2.new(0, 36, 0, 0)
			typeIcon.BackgroundTransparency = 1
			typeIcon.Text = entry.valueType == "table" and "T" or "F"
			typeIcon.TextColor3 = entry.valueType == "table" and Color3.fromRGB(56, 189, 248)
				or Color3.fromRGB(251, 191, 36)
			typeIcon.Font = Enum.Font.GothamBold
			typeIcon.TextSize = 10
			local lbl = Instance.new("TextLabel", row)
			lbl.Size = UDim2.new(1, -130, 1, 0)
			lbl.Position = UDim2.new(0, 52, 0, 0)
			lbl.BackgroundTransparency = 1
			lbl.Text = entry.label
			lbl.TextColor3 = self.Config.TEXT_BLACK
			lbl.Font = Enum.Font.Code
			lbl.TextSize = 10
			lbl.TextXAlignment = Enum.TextXAlignment.Left
			lbl.TextTruncate = Enum.TextTruncate.AtEnd
			if entry.valueType == "table" then
				local diveBtn = self:_createButton(
					row,
					"Dive",
					UDim2.fromOffset(36, 16),
					UDim2.new(1, -80, 0.5, -8),
					function()
						self:DrillDown(entry.label, entry.ref)
						if ui.SVSwitchTab then
							ui.SVSwitchTab("inspector")
						end
					end
				)
				diveBtn.TextSize = 9
				diveBtn.BackgroundColor3 = Color3.fromRGB(100, 150, 255)
			end
			local copyBtn = self:_createButton(
				row,
				"Copy",
				UDim2.fromOffset(36, 16),
				UDim2.new(1, -40, 0.5, -8),
				function()
					pcall(function()
						if setclipboard then
							setclipboard(entry.label)
						elseif toclipboard then
							toclipboard(entry.label)
						end
					end)
					self:_showNotification("Copied: " .. entry.label, "success")
				end
			)
			copyBtn.TextSize = 9
			copyBtn.BackgroundColor3 = Color3.fromRGB(60, 100, 160)
			row.MouseEnter:Connect(function()
				row.BackgroundColor3 = self.Config.BG_LIGHT
			end)
			row.MouseLeave:Connect(function()
				row.BackgroundColor3 = self.Config.BG_WHITE
			end)
			task.wait()
		end
		ui.GCStatus.Text = string.format(
			"%d shown / %d total  (gc=%s  reg=%s  genv=%s  upv=%s)",
			shown,
			#results,
			type(getgc) == "function" and "✓" or "✗",
			type(getreg) == "function" and "✓" or "✗",
			type(getgenv) == "function" and "✓" or "✗",
			(type(getupvalues) == "function" or (debug and type(debug.getupvalues) == "function")) and "✓" or "✗"
		)
		ui.GCStatus.TextColor3 = self.Config.SUCCESS_GREEN
	end)
end
local DATA_KEY_HINTS = {
	coins = true,
	cash = true,
	money = true,
	currency = true,
	balance = true,
	level = true,
	xp = true,
	experience = true,
	inventory = true,
	items = true,
	weapons = true,
	tools = true,
	stats = true,
	statistics = true,
	profile = true,
	playerdata = true,
	player_data = true,
	data = true,
	datastore = true,
	datastores = true,
	settings = true,
	progress = true,
	abilities = true,
	skills = true,
	quests = true,
	quest = true,
	badges = true,
	rank = true,
	permissions = true,
	unlocked = true,
	owned = true,
	equipped = true,
	loadout = true,
	userid = true,
	user_id = true,
	displayname = true,
	display_name = true,
}
local DATA_MODULE_HINTS = {
	data = true,
	dataservice = true,
	datamanager = true,
	datastoreservice = true,
	profile = true,
	profileservice = true,
	playerdata = true,
	player_data = true,
	savedata = true,
	loaddata = true,
	save = true,
	persistence = true,
	storage = true,
}
function TI:_dataNameScore(name)
	local n = string.lower(tostring(name or "")):gsub("[^%w]", "")
	if DATA_MODULE_HINTS[n] then
		return 3
	end
	for hint in pairs(DATA_MODULE_HINTS) do
		if #hint >= 4 and n:find(hint, 1, true) then
			return 2
		end
	end
	return 0
end
function TI:_dataTableScore(tbl)
	if type(tbl) ~= "table" then
		return 0, {}
	end
	local score, hits = 0, {}
	local ok = pcall(function()
		local count = 0
		for k in pairs(tbl) do
			count += 1
			if count > 80 then
				break
			end
			local key = string.lower(tostring(k)):gsub("[^%w]", "")
			if DATA_KEY_HINTS[key] then
				score += 2
				hits[#hits + 1] = tostring(k)
			elseif #key >= 5 then
				for hint in pairs(DATA_KEY_HINTS) do
					if #hint >= 5 and key:find(hint, 1, true) then
						score += 1
						hits[#hits + 1] = tostring(k)
						break
					end
				end
			end
		end
	end)
	if not ok then
		return 0, {}
	end
	return score, hits
end
function TI:ScanDataWorkspace()
	local ui = self.State.UI
	if not ui or not ui.DataScroll then
		return
	end
	self:_clearWorkspacePanel(ui.DataScroll)
	if ui.DataStatus then
		ui.DataStatus.Text = "Scanning client-side data references..."
	end
	task.spawn(function()
		local results = {}
		local seen = {}
		local function add(kind, label, detail, payload)
			local key = kind .. "|" .. tostring(label) .. "|" .. tostring(detail)
			if seen[key] then
				return
			end
			seen[key] = true
			results[#results + 1] =
				{ Kind = kind, Label = tostring(label), Detail = tostring(detail), Payload = payload }
		end
		local DSS = game:GetService("DataStoreService")
		add(
			"SERVICE",
			"DataStoreService",
			"Available as a client service reference; persistent records are server-side.",
			DSS
		)
		local okMS, MSS = pcall(function()
			return game:GetService("MemoryStoreService")
		end)
		if okMS and MSS then
			add("SERVICE", "MemoryStoreService", "Service reference; MemoryStore operations are server-side.", MSS)
		end
		local roots = { ReplicatedStorage, Players.LocalPlayer, Workspace }
		local remoteCount = 0
		for _, root in ipairs(roots) do
			if root then
				local ok, descendants = pcall(function()
					return root:GetDescendants()
				end)
				if ok then
					for i, obj in ipairs(descendants) do
						if obj:IsA("ModuleScript") then
							local score = self:_dataNameScore(obj.Name)
							if score > 0 then
								add("MODULE", obj.Name, obj:GetFullName(), obj)
							end
						elseif obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction") then
							local nscore = self:_dataNameScore(obj.Name)
							if
								nscore > 0
								or obj.Name:lower():find("data", 1, true)
								or obj.Name:lower():find("save", 1, true)
								or obj.Name:lower():find("load", 1, true)
							then
								remoteCount += 1
								add("REMOTE", obj.Name, obj:GetFullName() .. " • " .. obj.ClassName, obj)
							end
						end
						if i % 150 == 0 then
							task.wait()
						end
					end
				end
			end
		end
		local env = type(getgenv) == "function" and getgenv() or _G
		local getgcFn = type(env) == "table" and env.getgc or nil
		if type(getgcFn) ~= "function" then
			getgcFn = rawget(_G, "getgc")
		end
		local gcTables = 0
		if type(getgcFn) == "function" then
			local ok, objects = pcall(function()
				return getgcFn(true)
			end)
			if ok and type(objects) == "table" then
				for i, obj in ipairs(objects) do
					if type(obj) == "table" then
						gcTables += 1
						local score, hits = self:_dataTableScore(obj)
						if score >= 3 then
							local preview = table.concat(hits, ", ", 1, math.min(#hits, 5))
							add("TABLE", "Live data table", preview ~= "" and (preview .. " • GC") or "GC table", obj)
						end
						if gcTables >= 750 then
							break
						end
					end
					if i % 50 == 0 then
						task.wait()
					end
				end
			end
		end
		for _, item in ipairs(results) do
			local row = Instance.new("TextButton", ui.DataScroll)
			row.Size = UDim2.new(1, -4, 0, 42)
			row.BackgroundColor3 = self.Config.BG_WHITE
			row.BorderSizePixel = 0
			row.Text = ""
			row.AutoButtonColor = false
			Instance.new("UICorner", row).CornerRadius = UDim.new(0, 3)
			local kind = Instance.new("TextLabel", row)
			kind.Size = UDim2.fromOffset(58, 18)
			kind.Position = UDim2.fromOffset(4, 3)
			kind.BackgroundTransparency = 1
			kind.Text = item.Kind
			kind.TextColor3 = item.Kind == "TABLE" and self.Config.WARNING_ORANGE or self.Config.ACCENT
			kind.Font = Enum.Font.GothamBold
			kind.TextSize = 8
			kind.TextXAlignment = Enum.TextXAlignment.Left
			local name = Instance.new("TextLabel", row)
			name.Size = UDim2.new(1, -70, 0, 18)
			name.Position = UDim2.fromOffset(62, 3)
			name.BackgroundTransparency = 1
			name.Text = item.Label
			name.TextColor3 = self.Config.TEXT_BLACK
			name.Font = Enum.Font.GothamMedium
			name.TextSize = 10
			name.TextXAlignment = Enum.TextXAlignment.Left
			name.TextTruncate = Enum.TextTruncate.AtEnd
			local detail = Instance.new("TextLabel", row)
			detail.Size = UDim2.new(1, -116, 0, 15)
			detail.Position = UDim2.fromOffset(62, 22)
			detail.BackgroundTransparency = 1
			detail.Text = item.Detail
			detail.TextColor3 = self.Config.TEXT_GRAY
			detail.Font = Enum.Font.Code
			detail.TextSize = 8
			detail.TextXAlignment = Enum.TextXAlignment.Left
			detail.TextTruncate = Enum.TextTruncate.AtEnd
			if item.Kind == "TABLE" and type(item.Payload) == "table" then
				row.MouseButton1Click:Connect(function()
					self:InspectTable(item.Payload, "Live Data Table")
				end)
			elseif typeof(item.Payload) == "Instance" and item.Payload:IsA("ModuleScript") then
				row.MouseButton1Click:Connect(function()
					self:LoadModule(item.Payload)
				end)
			elseif typeof(item.Payload) == "Instance" then
				row.MouseButton1Click:Connect(function()
					self:ShowObjectEditor(item.Payload)
				end)
			end
		end
		if ui.DataStatus then
			ui.DataStatus.Text = string.format("%d references • %d GC tables sampled", #results, gcTables)
		end
	end)
end
local GUI_STUDIO_COMMON = {
	"Name",
	"Visible",
	"Active",
	"Selectable",
	"Position",
	"Size",
	"AnchorPoint",
	"Rotation",
	"BackgroundTransparency",
	"BackgroundColor3",
	"BorderColor3",
	"BorderSizePixel",
	"ZIndex",
	"ClipsDescendants",
	"LayoutOrder",
	"AutomaticSize",
}
local GUI_STUDIO_TEXT = {
	"Text",
	"TextColor3",
	"TextSize",
	"Font",
	"TextTransparency",
	"TextStrokeTransparency",
	"TextStrokeColor3",
	"TextWrapped",
	"TextScaled",
	"RichText",
	"TextXAlignment",
	"TextYAlignment",
}
local GUI_STUDIO_IMAGE = {
	"Image",
	"ImageColor3",
	"ImageTransparency",
	"ScaleType",
	"SliceCenter",
	"SliceScale",
	"TileSize",
	"ResampleMode",
	"ImageRectOffset",
	"ImageRectSize",
}
local GUI_STUDIO_CLASS = {
	ScreenGui = {
		"Enabled",
		"DisplayOrder",
		"IgnoreGuiInset",
		"ResetOnSpawn",
		"ZIndexBehavior",
		"SafeAreaCompatibility",
		"ClipToDeviceSafeArea",
	},
	Frame = {},
	TextLabel = GUI_STUDIO_TEXT,
	TextButton = GUI_STUDIO_TEXT,
	TextBox = {
		"ClearTextOnFocus",
		"MultiLine",
		"PlaceholderColor3",
		"PlaceholderText",
		"TextEditable",
		"TextInputType",
		"CursorPosition",
		"SelectionStart",
	},
	ImageLabel = GUI_STUDIO_IMAGE,
	ImageButton = GUI_STUDIO_IMAGE,
	ScrollingFrame = {
		"CanvasPosition",
		"CanvasSize",
		"ScrollingDirection",
		"ScrollingEnabled",
		"ScrollBarThickness",
		"ScrollBarImageColor3",
		"ScrollBarImageTransparency",
		"ElasticBehavior",
		"VerticalScrollBarInset",
		"HorizontalScrollBarInset",
		"AutomaticCanvasSize",
	},
	VideoFrame = { "Video", "Looped", "Playing", "Volume", "TimePosition" },
	ViewportFrame = { "CurrentCamera", "ImageColor3", "ImageTransparency", "Ambient", "LightColor", "LightDirection" },
	BillboardGui = {
		"Adornee",
		"AlwaysOnTop",
		"ExtentsOffset",
		"ExtentsOffsetWorldSpace",
		"LightInfluence",
		"MaxDistance",
		"PlayerToHideFrom",
		"Size",
		"StudsOffset",
		"StudsOffsetWorldSpace",
	},
	SurfaceGui = {
		"Adornee",
		"AlwaysOnTop",
		"CanvasSize",
		"ClipsDescendants",
		"Face",
		"LightInfluence",
		"PixelsPerStud",
		"SizingMode",
		"ToolPunchThroughDistance",
		"ZOffset",
	},
	UIStroke = { "Color", "Thickness", "Transparency", "Enabled", "ApplyStrokeMode", "LineJoinMode" },
	UICorner = { "CornerRadius" },
	UIGradient = { "Color", "Enabled", "Offset", "Rotation", "Transparency" },
	UIPadding = { "PaddingBottom", "PaddingLeft", "PaddingRight", "PaddingTop" },
	UIListLayout = { "FillDirection", "HorizontalAlignment", "VerticalAlignment", "Padding", "SortOrder", "Wraps" },
	UIGridLayout = {
		"CellPadding",
		"CellSize",
		"FillDirection",
		"HorizontalAlignment",
		"SortOrder",
		"StartCorner",
		"VerticalAlignment",
	},
	UITableLayout = { "FillEmptySpaceColumns", "FillEmptySpaceRows", "MajorAxis", "Padding", "SortOrder" },
	UIAspectRatioConstraint = { "AspectRatio", "AspectType", "DominantAxis" },
	UISizeConstraint = { "MaxSize", "MinSize" },
	UITextSizeConstraint = { "MaxTextSize", "MinTextSize" },
	UIScale = { "Scale" },
	UIPageLayout = {
		"Animated",
		"Circular",
		"GamepadInputEnabled",
		"Padding",
		"ScrollWheelInputEnabled",
		"TweenTime",
		"EasingDirection",
		"EasingStyle",
		"TouchInputEnabled",
	},
	Sound = {
		"SoundId",
		"Volume",
		"PlaybackSpeed",
		"Looped",
		"Playing",
		"TimePosition",
		"RollOffMaxDistance",
		"RollOffMinDistance",
	},
}
local GUI_STUDIO_SKIP = {
	BackgroundTransparency = 0,
	BorderSizePixel = 0,
	ZIndex = 1,
	Rotation = 0,
	Visible = true,
	Active = false,
	Selectable = false,
	TextWrapped = false,
	TextScaled = false,
	RichText = false,
	TextTransparency = 0,
	TextStrokeTransparency = 1,
	ImageTransparency = 0,
	ImageColor3 = Color3.new(1, 1, 1),
	AutomaticSize = Enum.AutomaticSize.None,
}
local function _guiStudioEq(a, b)
	local ok, av = pcall(function()
		return tostring(a)
	end)
	local ok2, bv = pcall(function()
		return tostring(b)
	end)
	if ok and ok2 and av == bv then
		return true
	end
	return false
end
local function _guiStudioNum(n)
	if type(n) ~= "number" then
		return tostring(n)
	end
	if n == math.huge then
		return "math.huge"
	end
	if n == -math.huge then
		return "-math.huge"
	end
	if n ~= n then
		return "0/0"
	end
	return string.format("%.9g", n)
end
local function _guiStudioSerialize(v, seen)
	local tv = type(v)
	if tv == "string" then
		return string.format("%q", v)
	end
	if tv == "number" then
		return _guiStudioNum(v)
	end
	if tv == "boolean" then
		return tostring(v)
	end
	if tv == "nil" then
		return "nil"
	end
	if tv == "userdata" then
		local ok, tn = pcall(typeof, v)
		if not ok then
			return "nil"
		end
		if tn == "Vector3" then
			return string.format("Vector3.new(%s,%s,%s)", _guiStudioNum(v.X), _guiStudioNum(v.Y), _guiStudioNum(v.Z))
		end
		if tn == "Vector2" then
			return string.format("Vector2.new(%s,%s)", _guiStudioNum(v.X), _guiStudioNum(v.Y))
		end
		if tn == "Vector3int16" then
			return string.format("Vector3int16.new(%d,%d,%d)", v.X, v.Y, v.Z)
		end
		if tn == "Vector2int16" then
			return string.format("Vector2int16.new(%d,%d)", v.X, v.Y)
		end
		if tn == "UDim" then
			return string.format("UDim.new(%s,%d)", _guiStudioNum(v.Scale), v.Offset)
		end
		if tn == "UDim2" then
			return string.format(
				"UDim2.new(%s,%d,%s,%d)",
				_guiStudioNum(v.X.Scale),
				v.X.Offset,
				_guiStudioNum(v.Y.Scale),
				v.Y.Offset
			)
		end
		if tn == "Color3" then
			return string.format("Color3.new(%s,%s,%s)", _guiStudioNum(v.R), _guiStudioNum(v.G), _guiStudioNum(v.B))
		end
		if tn == "BrickColor" then
			return string.format("BrickColor.new(%q)", v.Name)
		end
		if tn == "EnumItem" then
			local okE, et = pcall(tostring, v.EnumType)
			if okE then
				return et .. "." .. v.Name
			end
		end
		if tn == "CFrame" then
			local okC, c = pcall(function()
				return { v:GetComponents() }
			end)
			if okC and #c == 12 then
				local x = {}
				for i = 1, 12 do
					x[i] = _guiStudioNum(c[i])
				end
				return "CFrame.new(" .. table.concat(x, ",") .. ")"
			end
		end
		if tn == "Rect" then
			return "Rect.new("
				.. tostring(_guiStudioSerialize(v.Min) or "Vector2.zero")
				.. ","
				.. tostring(_guiStudioSerialize(v.Max) or "Vector2.zero")
				.. ")"
		end
		if tn == "NumberRange" then
			return string.format("NumberRange.new(%s,%s)", _guiStudioNum(v.Min), _guiStudioNum(v.Max))
		end
		if tn == "NumberSequence" then
			local ks = {}
			for _, k in ipairs(v.Keypoints) do
				ks[#ks + 1] = string.format(
					"NumberSequenceKeypoint.new(%s,%s,%s)",
					_guiStudioNum(k.Time),
					_guiStudioNum(k.Value),
					_guiStudioNum(k.Envelope)
				)
			end
			return "NumberSequence.new({" .. table.concat(ks, ",") .. "})"
		end
		if tn == "ColorSequence" then
			local ks = {}
			for _, k in ipairs(v.Keypoints) do
				ks[#ks + 1] = string.format(
					"ColorSequenceKeypoint.new(%s,%s)",
					_guiStudioNum(k.Time),
					_guiStudioSerialize(k.Value)
				)
			end
			return "ColorSequence.new({" .. table.concat(ks, ",") .. "})"
		end
		if tn == "Font" then
			return string.format("Font.new(%q,%s,%s)", v.Family, v.Weight, v.Style)
		end
		return nil
	end
	if tv == "table" then
		seen = seen or {}
		if seen[v] then
			return "{}"
		end
		seen[v] = true
		local parts = {}
		for k, x in pairs(v) do
			local ks = type(k) == "string" and string.format("[%q]", k) or "[" .. tostring(k) .. "]"
			local xs = _guiStudioSerialize(x, seen)
			if xs then
				parts[#parts + 1] = ks .. "=" .. xs
			end
		end
		seen[v] = nil
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return nil
end
function TI:_guiStudioProps(obj)
	local out = {}
	local function add(list)
		for _, p in ipairs(list or {}) do
			out[#out + 1] = p
		end
	end
	add(GUI_STUDIO_COMMON)
	add(GUI_STUDIO_CLASS[obj.ClassName])
	if obj:IsA("GuiObject") then
		add({
			"LayoutOrder",
			"NextSelectionDown",
			"NextSelectionLeft",
			"NextSelectionRight",
			"NextSelectionUp",
			"SelectionImageObject",
		})
	end
	local seen = {}
	local dedup = {}
	for _, p in ipairs(out) do
		if not seen[p] then
			seen[p] = true
			dedup[#dedup + 1] = p
		end
	end
	return dedup
end
function TI:_guiStudioFindRoots()
	local roots = {}
	local lp = Players.LocalPlayer
	if lp then
		local pg = lp:FindFirstChildOfClass("PlayerGui") or lp:FindFirstChild("PlayerGui")
		if pg then
			for _, x in ipairs(pg:GetChildren()) do
				if x:IsA("ScreenGui") then
					roots[#roots + 1] = x
				end
			end
		end
	end
	return roots
end
function TI:_guiStudioClear(scroll)
	if not scroll then
		return
	end
	for _, x in ipairs(scroll:GetChildren()) do
		if not x:IsA("UIListLayout") then
			x:Destroy()
		end
	end
end
function TI:_guiStudioMakePath(obj)
	local ok, p = pcall(function()
		return obj:GetFullName()
	end)
	return ok and p or obj.Name
end
function TI:_guiStudioCollect(root, search)
	local list = {}
	local function add(obj, depth)
		if search ~= "" then
			local hay = (obj.Name .. " " .. obj.ClassName .. " " .. self:_guiStudioMakePath(obj)):lower()
			if not hay:find(search:lower(), 1, true) then
				return
			end
		end
		list[#list + 1] = { Object = obj, Depth = depth }
	end
	add(root, 0)
	local function walk(obj, depth)
		for _, c in ipairs(obj:GetChildren()) do
			add(c, depth)
			walk(c, depth + 1)
		end
	end
	walk(root, 1)
	return list
end
function TI:_guiStudioSelect(obj)
	self.State.GUISelected = obj
	self:RefreshGUIStudio()
end
function TI:_guiStudioSetProperty(obj, prop, text)
	local ok, err = self:PatchObjectPropertyFromText(obj, prop, text, false)
	if ok then
		self:_showNotification("GUI: " .. obj.Name .. "." .. prop .. " updated", "success")
	else
		self:_showNotification("GUI patch failed: " .. tostring(err), "error")
	end
	self:RefreshGUIStudio()
end
function TI:_guiStudioScriptSource(scriptObj)
	if type(getgenv) == "function" then
		local env = getgenv()
		if type(env.decompile) == "function" then
			local ok, res = pcall(env.decompile, scriptObj)
			if ok and type(res) == "string" and res ~= "" then
				return res, "lua.expert"
			end
			return "-- lua.expert API failed\n--[[\n" .. tostring(res) .. "\n--]]", "lua.expert:error"
		end
	end
	return "-- decompiler API unavailable", "unavailable"
end
function TI:ReconstructGUI(root)
	if not root then
		self:_showNotification("Select a ScreenGui first", "warning")
		return
	end
	local lines = {}
	local function emit(x)
		lines[#lines + 1] = x
	end
	local vars = {}
	local used = {}
	local scripts = {}
	local n = 0
	local function varFor(obj)
		if vars[obj] then
			return vars[obj]
		end
		n += 1
		local base = (obj.Name or obj.ClassName):gsub("[^%w_]", "_"):gsub("^%d", "_")
		if base == "" then
			base = obj.ClassName
		end
		local v = "g2s_" .. base
		local i = 2
		while used[v] do
			v = "g2s_" .. base .. "_" .. i
			i += 1
		end
		used[v] = true
		vars[obj] = v
		return v
	end
	local function collectScripts(obj)
		for _, c in ipairs(obj:GetChildren()) do
			if c:IsA("LocalScript") or c:IsA("ModuleScript") or c:IsA("Script") then
				scripts[#scripts + 1] = c
			end
			collectScripts(c)
		end
	end
	collectScripts(root)
	emit("-- Overseer GUI Reconstruction Studio")
	emit("-- GUI structure reconstructed from the live client.")
	emit("-- Script bodies are obtained through the lua.expert decompile API.")
	emit('local Players = game:GetService("Players")')
	emit("local player = Players.LocalPlayer")
	emit('local playerGui = player:WaitForChild("PlayerGui")')
	emit("")
	emit("local existing = playerGui:FindFirstChild(" .. string.format("%q", root.Name) .. ")")
	emit("if existing then existing:Destroy() end")
	emit("")
	local function build(obj, parentVar, depth)
		local cls = obj.ClassName
		if cls == "LocalScript" or cls == "ModuleScript" or cls == "Script" then
			return
		end
		local v = varFor(obj)
		emit(string.rep("\t", depth) .. "local " .. v .. " = Instance.new(" .. string.format("%q", cls) .. ")")
		emit(string.rep("\t", depth) .. v .. ".Parent = " .. parentVar)
		if obj.Name ~= cls then
			emit(string.rep("\t", depth) .. v .. ".Name = " .. string.format("%q", obj.Name))
		end
		for _, prop in ipairs(self:_guiStudioProps(obj)) do
			if prop ~= "Name" then
				local ok, val = pcall(function()
					return obj[prop]
				end)
				if ok and val ~= nil then
					local skip = GUI_STUDIO_SKIP[prop]
					if not (skip ~= nil and _guiStudioEq(val, skip)) then
						local ser = _guiStudioSerialize(val)
						if ser then
							emit(string.rep("\t", depth) .. v .. "." .. prop .. " = " .. ser)
						end
					end
				end
			end
		end
		for _, c in ipairs(obj:GetChildren()) do
			build(c, v, depth)
		end
	end
	local rootVar = varFor(root)
	emit("local " .. rootVar .. ' = Instance.new("ScreenGui")')
	if root.Name ~= "ScreenGui" then
		emit(rootVar .. ".Name = " .. string.format("%q", root.Name))
	end
	for _, prop in ipairs(self:_guiStudioProps(root)) do
		if prop ~= "Name" then
			local ok, val = pcall(function()
				return root[prop]
			end)
			if ok and val ~= nil then
				local skip = GUI_STUDIO_SKIP[prop]
				if not (skip ~= nil and _guiStudioEq(val, skip)) then
					local ser = _guiStudioSerialize(val)
					if ser then
						emit(rootVar .. "." .. prop .. " = " .. ser)
					end
				end
			end
		end
	end
	for _, c in ipairs(root:GetChildren()) do
		build(c, rootVar, 0)
	end
	emit(rootVar .. ".Parent = playerGui")
	emit("")
	emit("-- Decompiled scripts/modules (lua.expert API)")
	for i, sc in ipairs(scripts) do
		local src, backend = self:_guiStudioScriptSource(sc)
		emit("-- [" .. i .. "] " .. sc.ClassName .. " " .. self:_guiStudioMakePath(sc) .. "  backend=" .. backend)
		if sc:IsA("ModuleScript") then
			emit("local function OverseerModule_" .. i .. "(script)")
		else
			emit("local function OverseerScript_" .. i .. "(script)")
		end
		for line in (src .. "\n"):gmatch("([^\n]*)\n") do
			emit("\t" .. line)
		end
		emit("end")
		emit("")
	end
	emit("return " .. rootVar)
	self.State.GUIReconstruction = table.concat(lines, "\n")
	self.State.GUIReconstructionScripts = #scripts
	self:_showNotification(
		"Reconstructed " .. root.Name .. " • " .. #scripts .. " script(s) via lua.expert",
		"success"
	)
	return self.State.GUIReconstruction
end
function TI:RefreshGUIStudio()
	local ui = self.State.UI
	if not ui or not ui.GUIPanel then
		return
	end
	local root = self.State.GUIRoot
	local search = ui.GUISearch and ui.GUISearch.Text or ""
	self:_guiStudioClear(ui.GUITreeScroll)
	local roots = self:_guiStudioFindRoots()
	if not root or not root.Parent then
		root = roots[1]
		self.State.GUIRoot = root
	end
	for _, r in ipairs(roots) do
		local row = Instance.new("TextButton", ui.GUITreeScroll)
		row.Size = UDim2.new(1, -4, 0, 24)
		row.BackgroundColor3 = (r == root and self.Config.ACCENT or self.Config.BG_WHITE)
		row.Text = "▣  " .. r.Name .. "  <ScreenGui>"
		row.TextColor3 = self.Config.TEXT_BLACK
		row.Font = Enum.Font.GothamMedium
		row.TextSize = 9
		row.TextXAlignment = Enum.TextXAlignment.Left
		row.BorderSizePixel = 0
		Instance.new("UIPadding", row).PaddingLeft = UDim.new(0, 4)
		row.MouseButton1Click:Connect(function()
			self.State.GUIRoot = r
			self.State.GUISelected = r
			self:RefreshGUIStudio()
		end)
		if r == root then
			for _, item in ipairs(self:_guiStudioCollect(r, search)) do
				if item.Object ~= r then
					local o = item.Object
					local rr = Instance.new("TextButton", ui.GUITreeScroll)
					rr.Size = UDim2.new(1, -4, 0, 22)
					rr.BackgroundColor3 = (o == self.State.GUISelected and self.Config.ACCENT or self.Config.BG_PANEL)
					rr.Text = string.rep("  ", math.min(item.Depth, 8))
						.. "↳ "
						.. o.Name
						.. "  <"
						.. o.ClassName
						.. ">"
					rr.TextColor3 = self.Config.TEXT_BLACK
					rr.Font = Enum.Font.Code
					rr.TextSize = 8
					rr.TextXAlignment = Enum.TextXAlignment.Left
					rr.BorderSizePixel = 0
					rr.AutoButtonColor = false
					rr.MouseButton1Click:Connect(function()
						self.State.GUISelected = o
						self:RefreshGUIStudio()
					end)
				end
			end
		end
	end
	self:_guiStudioClear(ui.GUIPropScroll)
	local obj = self.State.GUISelected
	if obj and obj.Parent then
		ui.GUISelectedLabel.Text = obj.Name .. "  •  " .. obj.ClassName .. "\n" .. self:_guiStudioMakePath(obj)
		for _, prop in ipairs(self:_guiStudioProps(obj)) do
			local ok, val = pcall(function()
				return obj[prop]
			end)
			if ok then
				local row = Instance.new("Frame", ui.GUIPropScroll)
				row.Size = UDim2.new(1, -4, 0, 28)
				row.BackgroundColor3 = self.Config.BG_WHITE
				row.BorderSizePixel = 0
				local name = Instance.new("TextLabel", row)
				name.Size = UDim2.new(0.34, 0, 1, 0)
				name.Position = UDim2.fromOffset(4, 0)
				name.BackgroundTransparency = 1
				name.Text = prop
				name.TextColor3 = self.Config.TEXT_GRAY
				name.Font = Enum.Font.Gotham
				name.TextSize = 8
				name.TextXAlignment = Enum.TextXAlignment.Left
				local valBox = Instance.new("TextBox", row)
				valBox.Size = UDim2.new(0.54, -4, 0, 22)
				valBox.Position = UDim2.new(0.34, 0, 0, 3)
				valBox.BackgroundColor3 = self.Config.BG_DARK
				valBox.TextColor3 = self.Config.TEXT_BLACK
				valBox.Font = Enum.Font.Code
				valBox.TextSize = 8
				valBox.Text = self:_objectValueString(val)
				valBox.ClearTextOnFocus = false
				valBox.TextXAlignment = Enum.TextXAlignment.Left
				valBox.BorderSizePixel = 0
				local set = self:_createButton(row, "Set", UDim2.fromOffset(38, 20), UDim2.new(1, -44, 0, 4), function()
					self:_guiStudioSetProperty(obj, prop, valBox.Text)
				end)
				set.TextSize = 8
			end
		end
	end
	if ui.GUIStatus then
		ui.GUIStatus.Text = (root and ("Root: " .. root.Name) or "No ScreenGui") .. " • " .. #roots .. " ScreenGui(s)"
	end
end
function TI:CreateGUIStudioPanel(parent)
	local panel = Instance.new("Frame", parent)
	panel.Size = UDim2.new(1, -8, 1, -100)
	panel.Position = UDim2.fromOffset(4, 96)
	panel.BackgroundColor3 = self.Config.BG_WHITE
	panel.BorderSizePixel = 0
	panel.Visible = false
	self:_createBorder(panel, true)
	local bar = Instance.new("Frame", panel)
	bar.Size = UDim2.new(1, 0, 0, 30)
	bar.BackgroundColor3 = self.Config.BG_DARK
	bar.BorderSizePixel = 0
	local search = Instance.new("TextBox", bar)
	search.Size = UDim2.new(0, 180, 0, 20)
	search.Position = UDim2.fromOffset(4, 5)
	search.BackgroundColor3 = self.Config.BG_WHITE
	search.Text = ""
	search.PlaceholderText = "Search GUI..."
	search.TextColor3 = self.Config.TEXT_BLACK
	search.Font = Enum.Font.Gotham
	search.TextSize = 9
	search.ClearTextOnFocus = false
	search.BorderSizePixel = 0
	local refresh = self:_createButton(bar, "↺", UDim2.fromOffset(24, 20), UDim2.fromOffset(188, 5), function()
		self:RefreshGUIStudio()
	end)
	refresh.TextSize = 10
	local reconstruct = self:_createButton(
		bar,
		"Reconstruct",
		UDim2.fromOffset(82, 20),
		UDim2.fromOffset(216, 5),
		function()
			local r = self.State.GUIRoot or self:_guiStudioFindRoots()[1]
			if r then
				local src = self:ReconstructGUI(r)
				if src and self.State.UI and self.State.UI.ScriptViewerOutput then
					self.State.UI.ScriptViewerOutput.Text = src
					if self.State.UI.ScriptViewerName then
						self.State.UI.ScriptViewerName.Text = "GUI Reconstruction • " .. r.Name
					end
					self.State.UI.SVSwitchTab("scriptviewer")
				end
			end
		end
	)
	reconstruct.TextSize = 8
	reconstruct.BackgroundColor3 = self.Config.SUCCESS_GREEN
	local copy = self:_createButton(bar, "Copy", UDim2.fromOffset(52, 20), UDim2.fromOffset(302, 5), function()
		if self.State.GUIReconstruction and setclipboard then
			setclipboard(self.State.GUIReconstruction)
			self:_showNotification("Reconstruction copied", "success")
		else
			self:_showNotification("Reconstruct first", "warning")
		end
	end)
	copy.TextSize = 8
	local status = Instance.new("TextLabel", bar)
	status.Size = UDim2.new(1, -360, 1, 0)
	status.Position = UDim2.fromOffset(360, 0)
	status.BackgroundTransparency = 1
	status.TextColor3 = self.Config.TEXT_GRAY
	status.Font = Enum.Font.Code
	status.TextSize = 8
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextTruncate = Enum.TextTruncate.AtEnd
	local tree = Instance.new("ScrollingFrame", panel)
	tree.Size = UDim2.new(0.42, -3, 1, -34)
	tree.Position = UDim2.fromOffset(2, 32)
	tree.BackgroundColor3 = self.Config.BG_DARK
	tree.BorderSizePixel = 0
	tree.ScrollBarThickness = 5
	tree.ScrollBarImageColor3 = self.Config.ACCENT
	tree.AutomaticCanvasSize = Enum.AutomaticSize.Y
	tree.CanvasSize = UDim2.new()
	Instance.new("UIListLayout", tree).Padding = UDim.new(0, 1)
	local editor = Instance.new("Frame", panel)
	editor.Size = UDim2.new(0.58, -4, 1, -34)
	editor.Position = UDim2.new(0.42, 2, 0, 32)
	editor.BackgroundColor3 = self.Config.BG_DARK
	editor.BorderSizePixel = 0
	local selected = Instance.new("TextLabel", editor)
	selected.Size = UDim2.new(1, -8, 0, 34)
	selected.Position = UDim2.fromOffset(4, 2)
	selected.BackgroundTransparency = 1
	selected.Text = "Select a GUI object"
	selected.TextColor3 = self.Config.HIGHLIGHT
	selected.Font = Enum.Font.GothamBold
	selected.TextSize = 9
	selected.TextXAlignment = Enum.TextXAlignment.Left
	selected.TextWrapped = true
	local props = Instance.new("ScrollingFrame", editor)
	props.Size = UDim2.new(1, -4, 1, -38)
	props.Position = UDim2.fromOffset(2, 38)
	props.BackgroundColor3 = self.Config.BG_WHITE
	props.BorderSizePixel = 0
	props.ScrollBarThickness = 5
	props.ScrollBarImageColor3 = self.Config.ACCENT
	props.AutomaticCanvasSize = Enum.AutomaticSize.Y
	props.CanvasSize = UDim2.new()
	Instance.new("UIListLayout", props).Padding = UDim.new(0, 1)
	search.Changed:Connect(function(p)
		if p == "Text" then
			self:RefreshGUIStudio()
		end
	end)
	return panel,
		{ Panel = panel, Search = search, TreeScroll = tree, PropScroll = props, SelectedLabel = selected, Status = status }
end
function TI:_envDumpLen(t, limit)
	if type(t) ~= "table" then
		return 0
	end
	local n = 0
	limit = limit or 5000
	for _ in pairs(t) do
		n += 1
		if n >= limit then
			break
		end
	end
	return n
end
function TI:_envSensitiveKey(key)
	local k = tostring(key):lower()
	local needles = {
		"token",
		"secret",
		"password",
		"passwd",
		"authorization",
		"cookie",
		"credential",
		"apikey",
		"api_key",
		"privatekey",
		"private_key",
		"session",
	}
	for _, needle in ipairs(needles) do
		if k:find(needle, 1, true) then
			return true
		end
	end
	return false
end
function TI:_envValuePreview(v, redact)
	local vt = type(v)
	if redact and (vt == "string" or vt == "number" or vt == "boolean") then
		return "<redacted>"
	end
	if vt == "function" then
		return "function " .. tostring(v):sub(-12)
	elseif vt == "table" then
		return string.format("{table · %d keys}", self:_envDumpLen(v, 1000))
	elseif vt == "userdata" then
		local ok, tv = pcall(typeof, v)
		return "userdata<" .. tostring(ok and tv or "userdata") .. ">"
	elseif vt == "thread" then
		return "thread"
	elseif vt == "string" then
		local x = v:gsub("\n", "\\n"):gsub("\r", "\\r")
		return string.format("%q", x:sub(1, 100))
	end
	return tostring(v):sub(1, 120)
end
function TI:_envCopyExpression(key, value)
	local safeKey = tostring(key)
	if self:_envSensitiveKey(safeKey) then
		return "-- redacted sensitive key: " .. safeKey
	end
	local keyExpr = string.format("[%q]", safeKey)
	local ok, encoded = pcall(function()
		return self:_serializeRawValue(value, 0, {})
	end)
	if ok and type(encoded) == "string" then
		return keyExpr .. " = " .. encoded
	end
	return keyExpr .. " = " .. self:_envValuePreview(value, false)
end
function TI:_envBuildRegistry()
	if type(getreg) ~= "function" then
		return nil, "getreg is not available"
	end
	local ok, reg = pcall(getreg)
	if not ok or type(reg) ~= "table" then
		return nil, "getreg failed"
	end
	local flat = {}
	local count = 0
	for i, v in ipairs(reg) do
		count += 1
		if count > 1500 then
			break
		end
		if type(v) == "table" then
			local inner = 0
			for k, val in pairs(v) do
				inner += 1
				if inner > 250 then
					break
				end
				flat[string.format("reg[%d].%s", i, tostring(k))] = val
			end
		else
			flat[string.format("reg[%d]", i)] = v
		end
	end
	return flat
end
function TI:_envResolveSource()
	local module = self.State.SelectedModule or self.State.SelectedLocalScript
	if not module then
		return nil, "Select a script/module first"
	end
	local fenvFn = getsenv or getfenv
	if type(fenvFn) ~= "function" then
		return nil, "getsenv/getfenv is not available"
	end
	local ok, env = pcall(fenvFn, module)
	if not ok or type(env) ~= "table" then
		return nil, "Could not retrieve the script environment"
	end
	return env, "Script env: " .. tostring(module.Name)
end
function TI:_envCapabilityList()
	local specs = {
		{ "getgenv", "Environment", "Executor global environment" },
		{ "getreg", "Runtime", "Lua registry access" },
		{ "getgc", "Runtime", "Garbage-collector object enumeration" },
		{ "getsenv", "Environment", "Script environment access" },
		{ "getfenv", "Environment", "Function environment access" },
		{ "getscriptbytecode", "Scripts", "Client script bytecode access" },
		{ "decompile", "Scripts", "Runtime decompiler" },
		{ "request", "HTTP", "Executor HTTP request API" },
		{ "http_request", "HTTP", "Alternate HTTP request API" },
		{ "hookfunction", "Hooks", "Closure hook API" },
		{ "replaceclosure", "Hooks", "Closure replacement API" },
		{ "newcclosure", "Hooks", "C-closure wrapper API" },
		{ "clonefunction", "Functions", "Function cloning API" },
		{ "getupvalues", "Functions", "Closure upvalue inspection" },
		{ "getconstants", "Functions", "Closure constant inspection" },
		{ "getinfo", "Functions", "Function metadata inspection" },
		{ "setupvalue", "Functions", "Closure upvalue mutation" },
		{ "getconnections", "Events", "RBXScriptConnection inspection" },
		{ "getloadedmodules", "Scripts", "Loaded ModuleScript enumeration" },
		{ "setreadonly", "Tables", "Table readonly state control" },
		{ "make_writeable", "Tables", "Table writeability control" },
		{ "setclipboard", "Utility", "Clipboard output" },
		{ "toclipboard", "Utility", "Alternate clipboard output" },
		{ "identifyexecutor", "Runtime", "Executor identity query" },
		{ "queue_on_teleport", "Runtime", "Teleport queue API" },
		{ "cloneref", "Instances", "Reference cloning API" },
	}
	local out = {}
	for _, spec in ipairs(specs) do
		local name, category, description = spec[1], spec[2], spec[3]
		local value = rawget(_G, name)
		local present = type(value) ~= "nil"
		if not present and type(getgenv) == "function" then
			local ok, env = pcall(getgenv)
			if ok and type(env) == "table" then
				value = rawget(env, name)
				present = type(value) ~= "nil"
			end
		end
		out[#out + 1] = {
			Name = name,
			Category = category,
			Description = description,
			Present = present,
			Type = present and type(value) or "missing",
			Value = value,
		}
	end
	return out
end
function TI:_envExecutorIdentity()
	if type(identifyexecutor) == "function" then
		local ok, a, b = pcall(identifyexecutor)
		if ok then
			if b ~= nil then
				return tostring(a) .. " " .. tostring(b)
			end
			return tostring(a)
		end
	end
	return "Unknown executor"
end
function TI:_envPatchScalar(tbl, key, current)
	if type(tbl) ~= "table" then
		return false, "Source is not writable"
	end
	local oldType = type(current)
	if oldType ~= "string" and oldType ~= "number" and oldType ~= "boolean" and current ~= nil then
		return false, "Only scalar values can be edited from ENV"
	end
	local overlay = self.State.UI and self.State.UI.EnvWindow
	local sg = self.State.UI and self.State.UI.ScreenGui
	if not sg then
		return false, "UI unavailable"
	end
	local box = Instance.new("Frame", sg)
	box.Name = "EnvPatchDialog"
	box.Size = UDim2.fromOffset(430, 150)
	box.Position = UDim2.new(0.5, -215, 0.5, -75)
	box.BackgroundColor3 = self.Config.BG_PANEL
	box.BorderSizePixel = 0
	box.ZIndex = 1000
	Instance.new("UICorner", box).CornerRadius = UDim.new(0, 7)
	self:_createBorder(box, false)
	local lbl = Instance.new("TextLabel", box)
	lbl.Size = UDim2.new(1, -20, 0, 28)
	lbl.Position = UDim2.fromOffset(10, 6)
	lbl.BackgroundTransparency = 1
	lbl.Text = "PATCH ENV  ·  " .. tostring(key)
	lbl.TextColor3 = self.Config.HIGHLIGHT
	lbl.Font = Enum.Font.GothamBold
	lbl.TextSize = 10
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.ZIndex = 1001
	local input = Instance.new("TextBox", box)
	input.Size = UDim2.new(1, -20, 0, 34)
	input.Position = UDim2.fromOffset(10, 38)
	input.BackgroundColor3 = self.Config.BG_WHITE
	input.BorderSizePixel = 0
	input.Text = self:_envValuePreview(current, false)
	input.TextColor3 = self.Config.TEXT_BLACK
	input.Font = Enum.Font.Code
	input.TextSize = 10
	input.ClearTextOnFocus = false
	input.ZIndex = 1001
	self:_createBorder(input, true)
	local cancel = self:_createButton(box, "Cancel", UDim2.fromOffset(62, 22), UDim2.new(1, -138, 1, -30), function()
		box:Destroy()
	end)
	cancel.TextSize = 8
	cancel.ZIndex = 1002
	local apply = self:_createButton(box, "Apply", UDim2.fromOffset(62, 22), UDim2.new(1, -70, 1, -30), function()
		local text = input.Text
		local expected = (current == nil and "any") or oldType
		local nv = self:ParseValue(text, expected)
		if nv == nil and text ~= "nil" then
			self:_showNotification("Invalid " .. oldType .. " value", "error")
			return
		end
		local ok, err = pcall(function()
			self:CreatePatch(tbl, key, nv, false)
		end)
		if not ok then
			self:_showNotification("ENV patch failed: " .. tostring(err), "error")
		else
			self:_showNotification("ENV patched: " .. tostring(key), "success")
			box:Destroy()
		end
	end)
	apply.TextSize = 8
	apply.BackgroundColor3 = self.Config.ACCENT
	apply.ZIndex = 1002
	return true
end
function TI:OpenEnvironmentCapabilities()
	local sg = self.State.UI and self.State.UI.ScreenGui
	if not sg then
		return
	end
	local old = sg:FindFirstChild("EnvironmentCapabilities")
	if old then
		old:Destroy()
	end
	local win = Instance.new("Frame", sg)
	win.Name = "EnvironmentCapabilities"
	win.Size = UDim2.fromOffset(650, 520)
	win.Position = UDim2.new(0.5, -325, 0.5, -260)
	win.BackgroundColor3 = self.Config.BG_PANEL
	win.BorderSizePixel = 0
	win.ZIndex = 900
	Instance.new("UICorner", win).CornerRadius = UDim.new(0, 8)
	self:_createBorder(win, false)
	local head = Instance.new("Frame", win)
	head.Size = UDim2.new(1, 0, 0, 42)
	head.BackgroundColor3 = self.Config.BG_DARK
	head.BorderSizePixel = 0
	head.ZIndex = 901
	local title = Instance.new("TextLabel", head)
	title.Size = UDim2.new(1, -120, 1, 0)
	title.Position = UDim2.fromOffset(10, 0)
	title.BackgroundTransparency = 1
	title.Text = "EXECUTOR CAPABILITIES"
	title.TextColor3 = self.Config.TEXT_BLACK
	title.Font = Enum.Font.GothamBold
	title.TextSize = 12
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 902
	local id = Instance.new("TextLabel", head)
	id.Size = UDim2.fromOffset(220, 30)
	id.Position = UDim2.new(1, -270, 0, 6)
	id.BackgroundTransparency = 1
	id.Text = self:_envExecutorIdentity()
	id.TextColor3 = self.Config.SUCCESS_GREEN
	id.Font = Enum.Font.Code
	id.TextSize = 9
	id.TextXAlignment = Enum.TextXAlignment.Right
	id.ZIndex = 902
	local close = self:_createButton(head, "×", UDim2.fromOffset(28, 24), UDim2.new(1, -34, 0, 8), function()
		win:Destroy()
	end)
	close.TextSize = 16
	close.ZIndex = 903
	local scroll = Instance.new("ScrollingFrame", win)
	scroll.Size = UDim2.new(1, -12, 1, -54)
	scroll.Position = UDim2.fromOffset(6, 48)
	scroll.BackgroundColor3 = self.Config.BG_WHITE
	scroll.BorderSizePixel = 0
	scroll.ScrollBarThickness = 6
	scroll.ScrollBarImageColor3 = self.Config.ACCENT
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.CanvasSize = UDim2.new()
	scroll.ZIndex = 901
	self:_createBorder(scroll, true)
	local lay = Instance.new("UIListLayout", scroll)
	lay.Padding = UDim.new(0, 1)
	for i, cap in ipairs(self:_envCapabilityList()) do
		local row = Instance.new("Frame", scroll)
		row.Size = UDim2.new(1, -2, 0, 31)
		row.BackgroundColor3 = i % 2 == 0 and self.Config.BG_PANEL or self.Config.BG_WHITE
		row.BorderSizePixel = 0
		row.ZIndex = 902
		local badge = Instance.new("TextLabel", row)
		badge.Size = UDim2.fromOffset(42, 17)
		badge.Position = UDim2.fromOffset(5, 7)
		badge.BackgroundColor3 = cap.Present and Color3.fromRGB(35, 100, 65) or Color3.fromRGB(75, 35, 42)
		badge.Text = cap.Present and "READY" or "MISS"
		badge.TextColor3 = cap.Present and Color3.fromRGB(170, 255, 190) or Color3.fromRGB(255, 150, 165)
		badge.Font = Enum.Font.GothamBold
		badge.TextSize = 7
		badge.BorderSizePixel = 0
		badge.ZIndex = 903
		Instance.new("UICorner", badge).CornerRadius = UDim.new(0, 3)
		local name = Instance.new("TextLabel", row)
		name.Size = UDim2.fromOffset(125, 31)
		name.Position = UDim2.fromOffset(53, 0)
		name.BackgroundTransparency = 1
		name.Text = cap.Name
		name.TextColor3 = self.Config.TEXT_BLACK
		name.Font = Enum.Font.Code
		name.TextSize = 9
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.ZIndex = 903
		local cat = Instance.new("TextLabel", row)
		cat.Size = UDim2.fromOffset(80, 31)
		cat.Position = UDim2.fromOffset(178, 0)
		cat.BackgroundTransparency = 1
		cat.Text = cap.Category
		cat.TextColor3 = self.Config.HIGHLIGHT
		cat.Font = Enum.Font.GothamMedium
		cat.TextSize = 8
		cat.TextXAlignment = Enum.TextXAlignment.Left
		cat.ZIndex = 903
		local desc = Instance.new("TextLabel", row)
		desc.Size = UDim2.new(1, -270, 31, 0)
		desc.Position = UDim2.fromOffset(260, 0)
		desc.BackgroundTransparency = 1
		desc.Text = cap.Description
		desc.TextColor3 = self.Config.TEXT_GRAY
		desc.Font = Enum.Font.Code
		desc.TextSize = 8
		desc.TextXAlignment = Enum.TextXAlignment.Left
		desc.TextTruncate = Enum.TextTruncate.AtEnd
		desc.ZIndex = 903
	end
end
function TI:OpenFunctionLab(nativeFunction, expression, functionLabel)
	if type(nativeFunction) ~= "function" or type(expression) ~= "string" then
		self:_showNotification("Function Lab needs a live function path", "warning")
		return
	end
	local old = self.State.UI and self.State.UI.FunctionLabWindow
	if old then
		old:Destroy()
	end
	local sg = self.State.UI and self.State.UI.ScreenGui
	if not sg then
		return
	end
	local window = Instance.new("Frame", sg)
	window.Name = "FunctionLab"
	window.Size = UDim2.fromOffset(700, 460)
	window.Position = UDim2.new(0.5, -350, 0.5, -230)
	window.BackgroundColor3 = self.Config.BG_PANEL
	window.BorderSizePixel = 0
	window.ZIndex = 920
	Instance.new("UICorner", window).CornerRadius = UDim.new(0, 8)
	self:_createBorder(window, false)
	local header = Instance.new("Frame", window)
	header.Size = UDim2.new(1, 0, 0, 34)
	header.BackgroundColor3 = self.Config.BG_DARK
	header.BorderSizePixel = 0
	header.ZIndex = 921
	local heading = Instance.new("TextLabel", header)
	heading.Size = UDim2.new(1, -50, 1, 0)
	heading.Position = UDim2.fromOffset(10, 0)
	heading.BackgroundTransparency = 1
	heading.Text = "FUNCTION LAB · " .. tostring(functionLabel or "selected function")
	heading.TextColor3 = self.Config.TEXT_BLACK
	heading.Font = Enum.Font.GothamBold
	heading.TextSize = 10
	heading.TextXAlignment = Enum.TextXAlignment.Left
	heading.TextTruncate = Enum.TextTruncate.AtEnd
	heading.ZIndex = 922
	local close = self:_createButton(header, "×", UDim2.fromOffset(28, 24), UDim2.new(1, -34, 0, 5), function()
		window:Destroy()
		if self.State.UI then
			self.State.UI.FunctionLabWindow = nil
		end
	end)
	close.ZIndex = 923
	local pathLabel = Instance.new("TextLabel", window)
	pathLabel.Size = UDim2.new(1, -20, 0, 22)
	pathLabel.Position = UDim2.fromOffset(10, 40)
	pathLabel.BackgroundTransparency = 1
	pathLabel.Text = "LIVE PATH: " .. expression
	pathLabel.TextColor3 = self.Config.HIGHLIGHT
	pathLabel.Font = Enum.Font.Code
	pathLabel.TextSize = 9
	pathLabel.TextXAlignment = Enum.TextXAlignment.Left
	pathLabel.TextTruncate = Enum.TextTruncate.AtEnd
	pathLabel.ZIndex = 922
	local help = Instance.new("TextLabel", window)
	help.Size = UDim2.new(1, -20, 0, 34)
	help.Position = UDim2.fromOffset(10, 64)
	help.BackgroundTransparency = 1
	help.Text =
		'Enter a Lua expression returning an array of argument arrays. Probe runs only when you click it. Example: {{"hello"}, {""}, {"A"}}'
	help.TextColor3 = self.Config.TEXT_GRAY
	help.Font = Enum.Font.Gotham
	help.TextSize = 9
	help.TextWrapped = true
	help.TextXAlignment = Enum.TextXAlignment.Left
	help.ZIndex = 922
	local casesBox = Instance.new("TextBox", window)
	casesBox.Size = UDim2.new(1, -20, 0, 82)
	casesBox.Position = UDim2.fromOffset(10, 102)
	casesBox.BackgroundColor3 = self.Config.BG_WHITE
	casesBox.BorderSizePixel = 0
	casesBox.ClearTextOnFocus = false
	casesBox.MultiLine = true
	casesBox.TextXAlignment = Enum.TextXAlignment.Left
	casesBox.TextYAlignment = Enum.TextYAlignment.Top
	casesBox.Font = Enum.Font.Code
	casesBox.TextSize = 10
	casesBox.TextColor3 = self.Config.TEXT_BLACK
	casesBox.Text = '{{"hello"}, {""}, {"A"}}'
	casesBox.ZIndex = 922
	self:_createBorder(casesBox, true)
	local casesPad = Instance.new("UIPadding", casesBox)
	casesPad.PaddingTop = UDim.new(0, 5)
	casesPad.PaddingLeft = UDim.new(0, 6)
	local output = Instance.new("TextBox", window)
	output.Size = UDim2.new(1, -20, 1, -224)
	output.Position = UDim2.fromOffset(10, 192)
	output.BackgroundColor3 = self.Config.BG_DARK
	output.BorderSizePixel = 0
	output.ClearTextOnFocus = false
	output.MultiLine = true
	output.TextEditable = false
	output.TextXAlignment = Enum.TextXAlignment.Left
	output.TextYAlignment = Enum.TextYAlignment.Top
	output.Font = Enum.Font.Code
	output.TextSize = 9
	output.TextColor3 = self.Config.TEXT_BLACK
	output.Text =
		"No probes run yet.\n\nThe report will describe observed behavior. Candidate generation only replays serializable test vectors; it cannot infer an arbitrary hidden algorithm."
	output.ZIndex = 922
	self:_createBorder(output, true)
	local outPad = Instance.new("UIPadding", output)
	outPad.PaddingTop = UDim.new(0, 6)
	outPad.PaddingLeft = UDim.new(0, 6)
	local lastReport, lastCandidate
	local status = Instance.new("TextLabel", window)
	status.Size = UDim2.new(1, -300, 0, 24)
	status.Position = UDim2.new(0, 10, 1, -29)
	status.BackgroundTransparency = 1
	status.Text = "READY · probes are explicit and user-triggered"
	status.TextColor3 = self.Config.TEXT_GRAY
	status.Font = Enum.Font.Gotham
	status.TextSize = 8
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.ZIndex = 922
	local function pack(...)
		return { n = select("#", ...), ... }
	end
	local function canSerialize(value, depth, seen)
		local kind = type(value)
		if kind == "nil" or kind == "string" or kind == "number" or kind == "boolean" then
			return true
		end
		if kind ~= "table" then
			local okType, valueType = pcall(typeof, value)
			if not okType then
				return false
			end
			if valueType == "Instance" then
				return self:_instanceExpr(value) ~= nil
			end
			local supported = {
				Vector2 = true,
				Vector3 = true,
				Vector2int16 = true,
				Vector3int16 = true,
				Color3 = true,
				BrickColor = true,
				UDim = true,
				UDim2 = true,
				CFrame = true,
				NumberRange = true,
				Rect = true,
				EnumItem = true,
				Font = true,
				FontFace = true,
				PhysicalProperties = true,
			}
			return supported[valueType] == true
		end
		if depth >= 2 or seen[value] then
			return false
		end
		seen[value] = true
		local count = 0
		for key, item in pairs(value) do
			count += 1
			if count > 32 or not canSerialize(key, depth + 1, seen) or not canSerialize(item, depth + 1, seen) then
				seen[value] = nil
				return false
			end
		end
		seen[value] = nil
		return true
	end
	local function describe(value)
		local kind = type(value)
		if kind == "string" then
			return string.format("%q", value:sub(1, 180))
		end
		if kind == "table" then
			local ok, text = pcall(function()
				return self:_serializeRawValue(value, 0, {})
			end)
			return ok and text or "<table>"
		end
		return tostring(value)
	end
	local probeButton = self:_createButton(
		window,
		"Probe",
		UDim2.fromOffset(58, 24),
		UDim2.new(1, -278, 1, -29),
		function()
			local compiler = loadstring or load
			if type(compiler) ~= "function" then
				output.Text = "Cannot evaluate test cases: loadstring/load is unavailable in this runtime."
				status.Text = "COMPILER UNAVAILABLE"
				return
			end
			local compileOk, compiled, compileErr = pcall(compiler, "return " .. casesBox.Text)
			if not compileOk or type(compiled) ~= "function" then
				output.Text = "Test case syntax error: " .. tostring(compileErr or compiled)
				status.Text = "INVALID CASES"
				return
			end
			local okCases, cases = pcall(compiled)
			if not okCases or type(cases) ~= "table" then
				output.Text = "Test cases must evaluate to a table: " .. tostring(cases)
				status.Text = "INVALID CASES"
				return
			end
			local total = 0
			for _ in pairs(cases) do
				total += 1
			end
			if total == 0 or total > 12 then
				output.Text = "Provide between 1 and 12 test cases."
				status.Text = "CASE LIMIT"
				return
			end
			local report =
				{ "FUNCTION: " .. tostring(functionLabel or expression), "PATH: " .. expression, "TESTS: " .. tostring(
					total
				) }
			if debug and type(debug.getinfo) == "function" then
				local infoOk, info = pcall(debug.getinfo, nativeFunction)
				if infoOk and type(info) == "table" then
					table.insert(report, "SOURCE: " .. tostring(info.source or "?"))
					table.insert(report, "PARAMS: " .. tostring(info.nparams or "?"))
					table.insert(report, "VARARG: " .. tostring(info.isvararg == true))
				end
			end
			table.insert(report, "")
			table.insert(report, "OBSERVATIONS · calls may have side effects; use only inputs you intend to test")
			local replayCases = {}
			local replaySkipped = 0
			local unpackFn = table.unpack or unpack
			for index, args in ipairs(cases) do
				if type(args) ~= "table" then
					table.insert(report, string.format("[%d] SKIPPED: case must be an argument array", index))
				else
					local argCount = tonumber(args.n) or #args
					if argCount < 0 or argCount > 16 then
						table.insert(report, string.format("[%d] SKIPPED: argument count must be 0-16", index))
					else
						local callArgs = { n = argCount }
						for i = 1, argCount do
							callArgs[i] = args[i]
						end
						local results = pack(pcall(nativeFunction, unpackFn(callArgs, 1, argCount)))
						local callOk = results[1]
						if not callOk then
							table.insert(report, string.format("[%d] ERROR: %s", index, tostring(results[2])))
						else
							local returned = { n = results.n - 1 }
							local returnParts = {}
							local safe = canSerialize(callArgs, 0, {})
							for i = 1, returned.n do
								returned[i] = results[i + 1]
								table.insert(returnParts, describe(returned[i]))
								if not canSerialize(returned[i], 0, {}) then
									safe = false
								end
							end
							table.insert(
								report,
								string.format(
									"[%d] OK · %d args · %d returns: %s",
									index,
									argCount,
									returned.n,
									#returnParts > 0 and table.concat(returnParts, ", ") or "<no values>"
								)
							)
							if safe then
								table.insert(replayCases, { args = callArgs, returns = returned })
							else
								replaySkipped += 1
							end
						end
					end
				end
			end
			lastReport = table.concat(report, "\n")
			local candidate = {
				"-- Overseer behavioral reconstruction candidate.",
				"-- This is an exact-input replay model, NOT recovered native source or an inferred algorithm.",
				"-- It reproduces only recorded serializable test vectors; unknown inputs raise an error.",
				"local _cases = {",
			}
			for _, item in ipairs(replayCases) do
				table.insert(
					candidate,
					"    { args = "
						.. self:_serializeRawValue(item.args, 0, {})
						.. ", returns = "
						.. self:_serializeRawValue(item.returns, 0, {})
						.. " },"
				)
			end
			table.insert(candidate, "}")
			table.insert(candidate, "local function _equal(a, b, seen)")
			table.insert(candidate, "    if type(a) ~= type(b) then return false end")
			table.insert(candidate, '    if type(a) ~= "table" then return a == b end')
			table.insert(candidate, "    seen = seen or {}")
			table.insert(candidate, "    if seen[a] == b then return true end")
			table.insert(candidate, "    seen[a] = b")
			table.insert(
				candidate,
				"    for k, v in pairs(a) do if not _equal(v, b[k], seen) then return false end end"
			)
			table.insert(candidate, "    for k in pairs(b) do if a[k] == nil then return false end end")
			table.insert(candidate, "    return true")
			table.insert(candidate, "end")
			table.insert(candidate, 'local function _pack(...) return { n = select("#", ...), ... } end')
			table.insert(candidate, "local _unpack = table.unpack or unpack")
			table.insert(candidate, "local function reconstructed(...)")
			table.insert(candidate, "    local args = _pack(...)")
			table.insert(candidate, "    for _, case in ipairs(_cases) do")
			table.insert(
				candidate,
				"        if args.n == case.args.n and _equal(args, case.args) then return _unpack(case.returns, 1, case.returns.n) end"
			)
			table.insert(candidate, "    end")
			table.insert(candidate, '    error("No recorded behavior for these arguments", 2)')
			table.insert(candidate, "end")
			table.insert(candidate, "return reconstructed")
			lastCandidate = table.concat(candidate, "\n")
			output.Text = lastReport
				.. "\n\nREPLAYABLE CASES: "
				.. tostring(#replayCases)
				.. "\nSKIPPED NON-SERIALIZABLE CASES: "
				.. tostring(replaySkipped)
				.. "\n\nCandidate generation creates an exact-input replay model, not the original algorithm. Add more test vectors to improve its coverage."
			status.Text = string.format("PROBED · %d/%d REPLAYABLE", #replayCases, total)
		end
	)
	probeButton.ZIndex = 923
	local reportButton = self:_createButton(
		window,
		"Copy Report",
		UDim2.fromOffset(78, 24),
		UDim2.new(1, -214, 1, -29),
		function()
			if lastReport then
				self:_envCopyToClipboard(lastReport)
			else
				self:_showNotification("Run probes first", "warning")
			end
		end
	)
	reportButton.TextSize = 8
	reportButton.ZIndex = 923
	local candidateButton = self:_createButton(
		window,
		"Copy Candidate",
		UDim2.fromOffset(104, 24),
		UDim2.new(1, -128, 1, -29),
		function()
			if lastCandidate then
				self:_envCopyToClipboard(lastCandidate)
			else
				self:_showNotification("Run probes first", "warning")
			end
		end
	)
	candidateButton.TextSize = 8
	candidateButton.ZIndex = 923
	self.State.UI.FunctionLabWindow = window
end
function TI:OpenEnvironmentExplorer()
	if self.State.UI and self.State.UI.EnvWindow then
		self.State.UI.EnvWindow.Visible = true
		return
	end
	local sg = self.State.UI and self.State.UI.ScreenGui
	if not sg then
		return
	end
	local window = Instance.new("Frame", sg)
	window.Name = "EnvironmentExplorer"
	window.Size = UDim2.fromOffset(900, 540)
	window.Position = UDim2.new(0.5, -450, 0.5, -270)
	window.BackgroundColor3 = self.Config.BG_PANEL
	window.BorderSizePixel = 0
	window.ZIndex = 800
	Instance.new("UICorner", window).CornerRadius = UDim.new(0, 8)
	self:_createBorder(window, false)
	local bar = Instance.new("Frame", window)
	bar.Size = UDim2.new(1, 0, 0, 36)
	bar.BackgroundColor3 = self.Config.BG_DARK
	bar.BorderSizePixel = 0
	bar.ZIndex = 801
	local title = Instance.new("TextLabel", bar)
	title.Size = UDim2.new(1, -170, 1, 0)
	title.Position = UDim2.fromOffset(10, 0)
	title.BackgroundTransparency = 1
	title.Text = "ENVIRONMENT EXPLORER"
	title.TextColor3 = self.Config.TEXT_BLACK
	title.Font = Enum.Font.GothamBold
	title.TextSize = 12
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 802
	local status = Instance.new("TextLabel", bar)
	status.Size = UDim2.fromOffset(150, 36)
	status.Position = UDim2.new(1, -205, 0, 0)
	status.BackgroundTransparency = 1
	status.Text = "READY"
	status.TextColor3 = self.Config.SUCCESS_GREEN
	status.Font = Enum.Font.GothamBold
	status.TextSize = 9
	status.TextXAlignment = Enum.TextXAlignment.Right
	status.ZIndex = 802
	local close = self:_createButton(bar, "×", UDim2.fromOffset(28, 24), UDim2.new(1, -34, 0, 6), function()
		window.Visible = false
	end)
	close.TextSize = 16
	close.BackgroundColor3 = Color3.fromRGB(80, 25, 35)
	close.ZIndex = 803
	local toolbar = Instance.new("Frame", window)
	toolbar.Size = UDim2.new(1, -12, 0, 34)
	toolbar.Position = UDim2.fromOffset(6, 42)
	toolbar.BackgroundColor3 = self.Config.BG_DARK
	toolbar.BorderSizePixel = 0
	toolbar.ZIndex = 801
	self:_createBorder(toolbar, true)
	local search = Instance.new("TextBox", toolbar)
	search.Size = UDim2.fromOffset(210, 24)
	search.Position = UDim2.fromOffset(5, 5)
	search.BackgroundColor3 = self.Config.BG_WHITE
	search.BorderSizePixel = 0
	search.PlaceholderText = "Filter key / value..."
	search.PlaceholderColor3 = self.Config.TEXT_GRAY
	search.Text = ""
	search.TextColor3 = self.Config.TEXT_BLACK
	search.Font = Enum.Font.Code
	search.TextSize = 10
	search.ClearTextOnFocus = false
	search.ZIndex = 802
	self:_createBorder(search, true)
	local count = Instance.new("TextLabel", toolbar)
	count.Size = UDim2.fromOffset(80, 24)
	count.Position = UDim2.fromOffset(220, 5)
	count.BackgroundTransparency = 1
	count.Text = "0 entries"
	count.TextColor3 = self.Config.TEXT_GRAY
	count.Font = Enum.Font.Gotham
	count.TextSize = 9
	count.TextXAlignment = Enum.TextXAlignment.Left
	count.ZIndex = 802
	local function toolButton(text, x, width, callback, color)
		local b = self:_createButton(toolbar, text, UDim2.fromOffset(width, 24), UDim2.fromOffset(x, 5), callback)
		b.TextSize = 8
		b.BackgroundColor3 = color or self.Config.BG_PANEL
		b.ZIndex = 802
		return b
	end
	local sourceData = nil
	local sourceTitle = "No source selected"
	local history = {}
	local currentPath = "ROOT"
	local currentExpr = nil
	local redact = true
	local scroll = Instance.new("ScrollingFrame", window)
	scroll.Size = UDim2.new(1, -12, 1, -124)
	scroll.Position = UDim2.fromOffset(6, 82)
	scroll.BackgroundColor3 = self.Config.BG_WHITE
	scroll.BorderSizePixel = 0
	scroll.ScrollBarThickness = 6
	scroll.ScrollBarImageColor3 = self.Config.ACCENT
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	scroll.ZIndex = 801
	self:_createBorder(scroll, true)
	local list = Instance.new("UIListLayout", scroll)
	list.Padding = UDim.new(0, 1)
	local footer = Instance.new("TextLabel", window)
	footer.Size = UDim2.new(1, -12, 0, 28)
	footer.Position = UDim2.new(0, 6, 1, -34)
	footer.BackgroundColor3 = self.Config.BG_DARK
	footer.BorderSizePixel = 0
	footer.Text = ""
	footer.TextColor3 = self.Config.TEXT_GRAY
	footer.Font = Enum.Font.Code
	footer.TextSize = 8
	footer.TextXAlignment = Enum.TextXAlignment.Left
	footer.ZIndex = 801
	self:_createBorder(footer, true)
	Instance.new("UIPadding", footer).PaddingLeft = UDim.new(0, 8)
	local function clearRows()
		for _, child in ipairs(scroll:GetChildren()) do
			if child:IsA("GuiObject") and not child:IsA("UIListLayout") then
				child:Destroy()
			end
		end
	end
	local render
	local function showTable(tbl, label, pushHistory, expression)
		if type(tbl) ~= "table" then
			return
		end
		if pushHistory and sourceData then
			table.insert(history, { data = sourceData, title = sourceTitle, path = currentPath, expr = currentExpr })
			if #history > 30 then
				table.remove(history, 1)
			end
		end
		sourceData = tbl
		sourceTitle = label or "Table"
		currentPath = label or "ROOT"
		currentExpr = expression
		render()
	end
	render = function()
		clearRows()
		if type(sourceData) ~= "table" then
			count.Text = "0 entries"
			footer.Text = "No environment loaded."
			return
		end
		local filter = search.Text:lower()
		local entries = {}
		for k, v in pairs(sourceData) do
			local ks = tostring(k)
			local vs = self:_envValuePreview(v, false)
			if filter == "" or ks:lower():find(filter, 1, true) or vs:lower():find(filter, 1, true) then
				entries[#entries + 1] = { k = k, v = v, ks = ks, vs = vs }
			end
			if #entries >= 2000 then
				break
			end
		end
		table.sort(entries, function(a, b)
			return a.ks:lower() < b.ks:lower()
		end)
		count.Text = tostring(#entries) .. " entries"
		footer.Text = sourceTitle
			.. "  ·  "
			.. currentPath
			.. "  ·  "
			.. tostring(self:_envDumpLen(sourceData, 5000))
			.. " keys"
		for index, entry in ipairs(entries) do
			local row = Instance.new("Frame", scroll)
			row.Size = UDim2.new(1, -2, 0, 30)
			row.BackgroundColor3 = index % 2 == 0 and self.Config.BG_PANEL or self.Config.BG_WHITE
			row.BorderSizePixel = 0
			row.ZIndex = 802
			local keyLbl = Instance.new("TextLabel", row)
			keyLbl.Size = UDim2.new(0.30, -4, 1, 0)
			keyLbl.Position = UDim2.fromOffset(5, 0)
			keyLbl.BackgroundTransparency = 1
			keyLbl.Text = entry.ks:sub(1, 42)
			keyLbl.TextColor3 = self.Config.TEXT_BLACK
			keyLbl.Font = Enum.Font.Code
			keyLbl.TextSize = 9
			keyLbl.TextXAlignment = Enum.TextXAlignment.Left
			keyLbl.TextTruncate = Enum.TextTruncate.AtEnd
			keyLbl.ZIndex = 803
			local vt = type(entry.v)
			local typeLbl = Instance.new("TextLabel", row)
			typeLbl.Size = UDim2.new(0.12, 0, 1, 0)
			typeLbl.Position = UDim2.new(0.30, 0, 0, 0)
			typeLbl.BackgroundTransparency = 1
			typeLbl.Text = vt
			typeLbl.TextColor3 = vt == "function" and self.Config.HIGHLIGHT
				or vt == "table" and self.Config.WARNING_ORANGE
				or self.Config.TEXT_GRAY
			typeLbl.Font = Enum.Font.GothamBold
			typeLbl.TextSize = 8
			typeLbl.TextXAlignment = Enum.TextXAlignment.Left
			typeLbl.ZIndex = 803
			local valueLbl = Instance.new("TextLabel", row)
			valueLbl.Size = UDim2.new(0.48, -4, 1, 0)
			valueLbl.Position = UDim2.new(0.42, 0, 0, 0)
			valueLbl.BackgroundTransparency = 1
			valueLbl.Text = self:_envValuePreview(entry.v, redact and self:_envSensitiveKey(entry.ks))
			valueLbl.TextColor3 = self.Config.TEXT_GRAY
			valueLbl.Font = Enum.Font.Code
			valueLbl.TextSize = 8
			valueLbl.TextXAlignment = Enum.TextXAlignment.Left
			valueLbl.TextTruncate = Enum.TextTruncate.AtEnd
			valueLbl.ZIndex = 803
			local infoBtn = self:_createButton(
				row,
				"Info",
				UDim2.fromOffset(30, 20),
				UDim2.new(1, -208, 0, 5),
				function()
					local lines =
						{ "KEY: " .. entry.ks, "TYPE: " .. vt, "VALUE: " .. self:_envValuePreview(entry.v, false) }
					if vt == "function" and debug and debug.getinfo then
						local ok, di = pcall(debug.getinfo, entry.v)
						if ok and type(di) == "table" then
							lines[#lines + 1] = "SOURCE: " .. tostring(di.source or "?")
							lines[#lines + 1] = "LINE: " .. tostring(di.linedefined or "?")
							lines[#lines + 1] = "PARAMS: " .. tostring(di.nparams or "?")
						end
					end
					self:_showNotification(table.concat(lines, "  |  "), "info")
				end
			)
			infoBtn.TextSize = 7
			infoBtn.ZIndex = 804
			infoBtn.BackgroundColor3 = Color3.fromRGB(55, 70, 85)
			local entryExpr = currentExpr and (currentExpr .. "[" .. self:_serializeRawValue(entry.k, 0, {}) .. "]")
				or nil
			local copyBtn = self:_createButton(
				row,
				"Path",
				UDim2.fromOffset(34, 20),
				UDim2.new(1, -174, 0, 5),
				function()
					if self:_envSensitiveKey(entry.ks) and redact then
						self:_envCopyToClipboard("-- redacted sensitive key: " .. entry.ks)
					elseif entryExpr then
						self:_envCopyToClipboard(entryExpr)
					else
						self:_envCopyToClipboard(
							"-- No stable live path for this flattened/snapshot entry: " .. entry.ks
						)
					end
				end
			)
			copyBtn.TextSize = 7
			copyBtn.ZIndex = 804
			if vt == "function" then
				local labBtn = self:_createButton(
					row,
					"Lab",
					UDim2.fromOffset(32, 20),
					UDim2.new(1, -138, 0, 5),
					function()
						if not entryExpr then
							self:_showNotification("No live path for this snapshot entry", "warning")
							return
						end
						if redact and self:_envSensitiveKey(entry.ks) then
							self:_showNotification("Sensitive key is redacted", "warning")
							return
						end
						self:OpenFunctionLab(entry.v, entryExpr, entry.ks)
					end
				)
				labBtn.TextSize = 7
				labBtn.ZIndex = 804
				labBtn.BackgroundColor3 = Color3.fromRGB(75, 85, 45)
			end
			if vt == "function" then
				local inspectBtn = self:_createButton(
					row,
					"Inspect",
					UDim2.fromOffset(42, 20),
					UDim2.new(1, -102, 0, 5),
					function()
						if redact and self:_envSensitiveKey(entry.ks) then
							self:_showNotification("Sensitive key is redacted", "warning")
							return
						end

						local report = {
							"FUNCTION INSPECTION",
							"KEY: " .. entry.ks,
							"PATH: " .. (entryExpr or "<snapshot entry; no live path>"),
							"TYPE: function",
						}
						local function addInfo(label, value)
							table.insert(report, label .. ": " .. tostring(value))
						end

						if type(debug) == "table" and type(debug.getinfo) == "function" then
							local ok, info = pcall(debug.getinfo, entry.v)
							if ok and type(info) == "table" then
								addInfo("SOURCE", info.source or info.short_src or "?")
								addInfo("LINE DEFINED", info.linedefined or "?")
								addInfo("LAST LINE", info.lastlinedefined or "?")
								addInfo("PARAMETERS", info.nparams or "?")
								addInfo("VARARG", info.isvararg == true)
								addInfo("FUNCTION KIND", info.what or "?")
							else
								addInfo("DEBUG INFO", "unavailable")
							end
						else
							addInfo("DEBUG INFO", "debug.getinfo unavailable")
						end

						local upvalueReader = type(debug) == "table" and debug.getupvalue or nil
						local upvalueCount = 0
						if type(upvalueReader) == "function" then
							for index = 1, 128 do
								local ok, name = pcall(function()
									local upName = upvalueReader(entry.v, index)
									return upName
								end)
								if not ok or name == nil then
									break
								end
								upvalueCount += 1
								table.insert(report, string.format("UPVALUE %d: %s", index, tostring(name)))
							end
							addInfo("UPVALUES", upvalueCount .. " names (values not dumped)")
						else
							addInfo("UPVALUES", "debug.getupvalue unavailable")
						end

						local constantReader = rawget(_G, "getconstants")
						if type(constantReader) ~= "function" and type(getgenv) == "function" then
							local ok, env = pcall(getgenv)
							if ok and type(env) == "table" then
								constantReader = rawget(env, "getconstants")
							end
						end
						if type(constantReader) == "function" then
							local ok, constants = pcall(constantReader, entry.v)
							if ok and type(constants) == "table" then
								local constantCount = 0
								for _ in pairs(constants) do
									constantCount += 1
								end
								addInfo("CONSTANTS", constantCount .. " (values intentionally not dumped)")
							else
								addInfo("CONSTANTS", "reader failed")
							end
						else
							addInfo("CONSTANTS", "getconstants unavailable")
						end

						self:_envCopyToClipboard(table.concat(report, "\n"))
					end
				)
				inspectBtn.TextSize = 7
				inspectBtn.ZIndex = 804
				inspectBtn.BackgroundColor3 = Color3.fromRGB(65, 75, 95)
			elseif vt == "table" then
				local exportBtn = self:_createButton(
					row,
					"Preview",
					UDim2.fromOffset(42, 20),
					UDim2.new(1, -102, 0, 5),
					function()
						if redact and self:_envSensitiveKey(entry.ks) then
							self:_showNotification("Sensitive key is redacted", "warning")
							return
						end
						local ok, encoded = pcall(function()
							return self:_serializeRawValue(entry.v, 0, {})
						end)
						if not ok or type(encoded) ~= "string" then
							self:_showNotification("Table preview failed", "error")
							return
						end
						self:_envCopyToClipboard(
							"-- Partial table preview. Deep nesting, large tables, cycles, and unsupported values may be omitted.\n"
								.. "return "
								.. encoded
						)
					end
				)
				exportBtn.TextSize = 7
				exportBtn.ZIndex = 804
				exportBtn.BackgroundColor3 = Color3.fromRGB(65, 65, 95)
			end

			if vt == "string" or vt == "number" or vt == "boolean" or entry.v == nil then
				local patchBtn = self:_createButton(
					row,
					"Patch",
					UDim2.fromOffset(38, 20),
					UDim2.new(1, -48, 0, 5),
					function()
						if redact and self:_envSensitiveKey(entry.ks) then
							self:_showNotification("Sensitive key is redacted; disable Redact to patch it.", "error")
							return
						end
						self:_envPatchScalar(sourceData, entry.k, entry.v)
					end
				)
				patchBtn.TextSize = 7
				patchBtn.ZIndex = 804
				patchBtn.BackgroundColor3 = self.Config.ACCENT
			end
			if vt == "table" then
				local drill = self:_createButton(
					row,
					"→",
					UDim2.fromOffset(24, 20),
					UDim2.new(1, -34, 0, 5),
					function()
						showTable(entry.v, currentPath .. "." .. entry.ks, true, entryExpr)
					end
				)
				drill.TextSize = 10
				drill.BackgroundColor3 = self.Config.ACCENT
				drill.ZIndex = 804
			end
			local hit = Instance.new("TextButton", row)
			hit.Size = UDim2.new(1, -150, 1, 0)
			hit.BackgroundTransparency = 1
			hit.Text = ""
			hit.ZIndex = 803
			hit.MouseButton1Click:Connect(function()
				if vt == "table" then
					showTable(entry.v, currentPath .. "." .. entry.ks, true)
				end
			end)
		end
	end
	local function loadSource(tbl, label, expression)
		if type(tbl) ~= "table" then
			status.Text = "FAILED"
			status.TextColor3 = self.Config.FROZEN_RED
			return
		end
		history = {}
		showTable(tbl, label or "ROOT", false, expression)
		status.Text = "LOADED"
		status.TextColor3 = self.Config.SUCCESS_GREEN
	end
	toolButton("Exec Env", 306, 68, function()
		local env = type(getgenv) == "function" and getgenv() or nil
		if type(env) == "table" then
			loadSource(env, "Executor env: getgenv()", "getgenv()")
		else
			status.Text = "getgenv unavailable"
			status.TextColor3 = self.Config.WARNING_ORANGE
		end
	end, Color3.fromRGB(48, 76, 110))
	toolButton("Script Env", 379, 72, function()
		local env, label = self:_envResolveSource()
		if env then
			local targetExpr = self:_instanceExpr(self.State.SelectedModule or self.State.SelectedLocalScript)
			loadSource(env, label, targetExpr and ("getsenv(" .. targetExpr .. ")") or nil)
		else
			status.Text = label
			status.TextColor3 = self.Config.WARNING_ORANGE
		end
	end, Color3.fromRGB(48, 65, 90))
	toolButton("Registry", 456, 68, function()
		local reg, err = self:_envBuildRegistry()
		if reg then
			loadSource(reg, "Lua registry", nil)
		else
			status.Text = err
			status.TextColor3 = self.Config.WARNING_ORANGE
		end
	end, Color3.fromRGB(80, 55, 90))
	toolButton("Globals", 529, 66, function()
		local env = (getfenv and getfenv(0)) or _G
		loadSource(env, "Lua global environment", "getfenv(0)")
	end, Color3.fromRGB(75, 65, 38))
	toolButton("Caps", 600, 48, function()
		self:OpenEnvironmentCapabilities()
	end, Color3.fromRGB(80, 42, 52))
	toolButton("Back", 653, 48, function()
		local previous = table.remove(history)
		if previous then
			sourceData, sourceTitle, currentPath, currentExpr =
				previous.data, previous.title, previous.path, previous.expr
			render()
		end
	end, Color3.fromRGB(55, 55, 60))
	toolButton("Redact ON", 706, 68, function(btn)
		redact = not redact
		btn.Text = redact and "Redact ON" or "Redact OFF"
		btn.BackgroundColor3 = redact and Color3.fromRGB(75, 55, 38) or Color3.fromRGB(55, 55, 60)
		render()
	end, Color3.fromRGB(75, 55, 38))
	toolButton("Copy All", 779, 66, function()
		if type(sourceData) ~= "table" or not setclipboard then
			return
		end
		local lines = {}
		for k, v in pairs(sourceData) do
			local ks = tostring(k)
			if redact and self:_envSensitiveKey(ks) then
				lines[#lines + 1] = ks .. " = <redacted>"
			else
				lines[#lines + 1] = ks .. " = " .. self:_envValuePreview(v, false)
			end
			if #lines >= 2000 then
				break
			end
		end
		table.sort(lines)
		setclipboard(table.concat(lines, "\n"))
	end, Color3.fromRGB(50, 90, 70))
	search:GetPropertyChangedSignal("Text"):Connect(render)
	self.State.UI.EnvWindow = window
	self.State.UI.EnvSearch = search
	self.State.UI.EnvStatus = status
	self.State.UI.EnvScroll = scroll
end
function TI:_envCopyToClipboard(text)
	text = tostring(text or "")
	if type(setclipboard) == "function" then
		local ok = pcall(setclipboard, text)
		if ok then
			self:_showNotification("Copied to clipboard", "success")
			return true
		end
	end
	if type(toclipboard) == "function" then
		local ok = pcall(toclipboard, text)
		if ok then
			self:_showNotification("Copied to clipboard", "success")
			return true
		end
	end
	self:_showNotification("Clipboard API unavailable", "warning")
	return false
end
function TI:_executorClassify(obj)
	local name = tostring(obj.Name or ""):lower()
	local class = ""
	pcall(function()
		class = obj.ClassName
	end)
	local c = tostring(class):lower()
	local hints = {
		"executor",
		"exploit",
		"inject",
		"hub",
		"console",
		"debug",
		"scriptware",
		"synapse",
		"fluxus",
		"delta",
		"arceus",
		"solara",
		"krnl",
		"wave",
		"codex",
		"swift",
		"electron",
		"xeno",
		"velocity",
		"hydrogen",
		"vega",
		"zorara",
		"incognito",
		"workspace",
		"interface",
	}
	for _, h in ipairs(hints) do
		if name:find(h, 1, true) then
			return "Name match"
		end
	end
	if class == "ModuleScript" then
		return "ModuleScript"
	end
	if class == "LocalScript" or class == "Script" then
		return "Script"
	end
	if class == "ScreenGui" then
		return "ScreenGui"
	end
	if class == "Folder" then
		return "Folder"
	end
	if c:find("gui", 1, true) then
		return "GUI"
	end
	return class ~= "" and class or "Instance"
end
function TI:_executorPath(obj)
	local ok, path = pcall(function()
		return obj:GetFullName()
	end)
	return ok and path or tostring(obj)
end
function TI:_executorScanCoreGui(limit)
	limit = limit or 2500
	local out, seen = {}, {}
	local root = CoreGui
	if not root then
		return out
	end
	local ok, descendants = pcall(function()
		return root:GetDescendants()
	end)
	if not ok or type(descendants) ~= "table" then
		return out
	end
	for i, obj in ipairs(descendants) do
		if i > limit then
			break
		end
		local include = false
		local class = ""
		pcall(function()
			class = obj.ClassName
		end)
		if class == "ModuleScript" or class == "LocalScript" or class == "Script" then
			include = true
		elseif class == "ScreenGui" or class == "Folder" then
			local kind = self:_executorClassify(obj)
			include = kind == "Name match"
		else
			local kind = self:_executorClassify(obj)
			include = kind == "Name match"
		end
		if include and not seen[obj] then
			seen[obj] = true
			local kind = self:_executorClassify(obj)
			local okParent, parent = pcall(function()
				return obj.Parent
			end)
			out[#out + 1] = {
				Instance = obj,
				Name = tostring(obj.Name),
				ClassName = tostring(class),
				Path = self:_executorPath(obj),
				Kind = kind,
				Parent = okParent and parent or nil,
			}
		end
		if i % 150 == 0 then
			task.wait()
		end
	end
	table.sort(out, function(a, b)
		return a.Path:lower() < b.Path:lower()
	end)
	return out
end
function TI:_executorSelectObject(obj)
	if not obj then
		return
	end
	self.State.SelectedObject = obj
	local okModule = pcall(function()
		return obj:IsA("ModuleScript")
	end)
	if okModule and obj:IsA("ModuleScript") then
		self.State.SelectedModule = obj
	end
	local okScript = pcall(function()
		return obj:IsA("LocalScript")
	end)
	if okScript and obj:IsA("LocalScript") then
		self.State.SelectedLocalScript = obj
	end
	if self.State.UI and self.State.UI.TargetPanel then
		self:RefreshObjectPanel()
	end
end
function TI:_executorOpenModule(obj)
	if not obj then
		return
	end
	local isScript = false
	pcall(function()
		isScript = obj:IsA("ModuleScript") or obj:IsA("LocalScript") or obj:IsA("Script")
	end)
	if not isScript then
		return
	end
	self.State.SelectedObject = obj
	self.State.SelectedModule = obj
	if obj:IsA("LocalScript") or obj:IsA("Script") then
		self.State.SelectedLocalScript = obj
	end
	self:_showNotification("Opening script: " .. obj.Name, "success")
	if self.State.UI and self.State.UI.SVSwitchTab then
		self.State.UI.SVSwitchTab("script")
	end
	if type(self.SVDecompile) == "function" then
		task.spawn(function()
			self:SVDecompile(obj)
		end)
	end
end
function TI:_executorCorrelate(obj)
	local result = {
		Object = obj,
		Path = self:_executorPath(obj),
		Nearby = {},
		Scripts = {},
		Modules = {},
		Globals = {},
		DirectGlobals = {},
		Attributes = {},
		Capabilities = {},
	}
	if not obj then
		return result
	end
	local function addUnique(list, value, key)
		for _, existing in ipairs(list) do
			if key(existing) == key(value) then
				return
			end
		end
		list[#list + 1] = value
	end
	local okParent, parent = pcall(function()
		return obj.Parent
	end)
	if okParent and parent then
		addUnique(result.Nearby, { Instance = parent, Role = "Parent" }, function(x)
			return tostring(x.Instance)
		end)
		local okChildren, children = pcall(function()
			return parent:GetChildren()
		end)
		if okChildren and type(children) == "table" then
			local n = 0
			for _, child in ipairs(children) do
				if child ~= obj then
					n += 1
					if n > 80 then
						break
					end
					addUnique(result.Nearby, { Instance = child, Role = "Sibling" }, function(x)
						return tostring(x.Instance)
					end)
				end
			end
		end
	end
	local okChildren, children = pcall(function()
		return obj:GetChildren()
	end)
	if okChildren and type(children) == "table" then
		for i, child in ipairs(children) do
			if i > 80 then
				break
			end
			addUnique(result.Nearby, { Instance = child, Role = "Child" }, function(x)
				return tostring(x.Instance)
			end)
		end
	end
	local okDesc, descendants = pcall(function()
		return obj:GetDescendants()
	end)
	if okDesc and type(descendants) == "table" then
		for i, child in ipairs(descendants) do
			if i > 120 then
				break
			end
			local class = ""
			pcall(function()
				class = child.ClassName
			end)
			if class == "ModuleScript" or class == "LocalScript" or class == "Script" then
				local item = { Instance = child, Role = "Descendant script" }
				if class == "ModuleScript" then
					addUnique(result.Modules, item, function(x)
						return self:_executorPath(x.Instance)
					end)
				else
					addUnique(result.Scripts, item, function(x)
						return self:_executorPath(x.Instance)
					end)
				end
			end
			if i % 40 == 0 then
				task.wait()
			end
		end
	end
	local okAttrs, attrs = pcall(function()
		return obj:GetAttributes()
	end)
	if okAttrs and type(attrs) == "table" then
		for k, v in pairs(attrs) do
			result.Attributes[#result.Attributes + 1] = { Key = tostring(k), Type = typeof(v), Value = v }
		end
		table.sort(result.Attributes, function(a, b)
			return a.Key:lower() < b.Key:lower()
		end)
	end
	local env = nil
	if type(getgenv) == "function" then
		local ok, e = pcall(getgenv)
		if ok and type(e) == "table" then
			env = e
		end
	end
	local objectName = tostring(obj.Name or ""):lower()
	local objectPath = result.Path:lower()
	local tokens = {}
	for token in objectName:gmatch("[%w_]+") do
		if #token >= 3 then
			tokens[token] = true
		end
	end
	local function globalMatches(k, v)
		if v == obj then
			return 3
		end
		local ks = tostring(k):lower()
		if tokens[ks] then
			return 2
		end
		if objectName ~= "" and ks:find(objectName, 1, true) then
			return 1
		end
		if type(v) == "string" then
			local vs = v:lower()
			if vs == objectPath or vs:find(objectName, 1, true) then
				return 1
			end
		end
		return 0
	end
	if env then
		for k, v in pairs(env) do
			local score = globalMatches(k, v)
			if score > 0 then
				local item = { Key = tostring(k), Value = v, Type = type(v), Score = score, Direct = (v == obj) }
				result.Globals[#result.Globals + 1] = item
				if v == obj then
					result.DirectGlobals[#result.DirectGlobals + 1] = item
				end
			end
		end
		table.sort(result.Globals, function(a, b)
			if a.Score ~= b.Score then
				return a.Score > b.Score
			end
			return a.Key:lower() < b.Key:lower()
		end)
	end
	local capNames = {
		"getgenv",
		"getreg",
		"getgc",
		"getsenv",
		"getscriptbytecode",
		"decompile",
		"request",
		"hookfunction",
		"getupvalues",
		"getconstants",
		"getconnections",
		"setupvalue",
		"setclipboard",
		"identifyexecutor",
	}
	for _, name in ipairs(capNames) do
		if type(_G[name]) == "function" then
			result.Capabilities[#result.Capabilities + 1] = name
		end
	end
	return result
end
function TI:_executorOpenCorrelation(obj)
	if not obj then
		return
	end
	local data = self:_executorCorrelate(obj)
	local sg = self.State.UI and self.State.UI.ScreenGui
	if not sg then
		return
	end
	local old = sg:FindFirstChild("ExecutorCorrelation")
	if old then
		old:Destroy()
	end
	local win = Instance.new("Frame", sg)
	win.Name = "ExecutorCorrelation"
	win.Size = UDim2.fromOffset(960, 610)
	win.Position = UDim2.new(0.5, -480, 0.5, -305)
	win.BackgroundColor3 = self.Config.BG_PANEL
	win.BorderSizePixel = 0
	win.ZIndex = 950
	Instance.new("UICorner", win).CornerRadius = UDim.new(0, 8)
	self:_createBorder(win, false)
	local head = Instance.new("Frame", win)
	head.Size = UDim2.new(1, 0, 0, 46)
	head.BackgroundColor3 = self.Config.BG_DARK
	head.BorderSizePixel = 0
	head.ZIndex = 951
	local title = Instance.new("TextLabel", head)
	title.Size = UDim2.new(1, -80, 0, 20)
	title.Position = UDim2.fromOffset(12, 5)
	title.BackgroundTransparency = 1
	title.Text = "CORRELATION / " .. tostring(obj.Name)
	title.TextColor3 = self.Config.TEXT_BLACK
	title.Font = Enum.Font.GothamBold
	title.TextSize = 12
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 952
	local path = Instance.new("TextLabel", head)
	path.Size = UDim2.new(1, -80, 0, 14)
	path.Position = UDim2.fromOffset(12, 27)
	path.BackgroundTransparency = 1
	path.Text = data.Path
	path.TextColor3 = self.Config.TEXT_GRAY
	path.Font = Enum.Font.Code
	path.TextSize = 7
	path.TextXAlignment = Enum.TextXAlignment.Left
	path.TextTruncate = Enum.TextTruncate.AtEnd
	path.ZIndex = 952
	local close = self:_createButton(head, "×", UDim2.fromOffset(28, 24), UDim2.new(1, -34, 0, 10), function()
		win:Destroy()
	end)
	close.TextSize = 14
	close.ZIndex = 953
	local tabs = Instance.new("Frame", win)
	tabs.Size = UDim2.new(1, -16, 0, 32)
	tabs.Position = UDim2.fromOffset(8, 52)
	tabs.BackgroundColor3 = self.Config.BG_DARK
	tabs.BorderSizePixel = 0
	tabs.ZIndex = 951
	local body = Instance.new("ScrollingFrame", win)
	body.Size = UDim2.new(1, -16, 1, -94)
	body.Position = UDim2.fromOffset(8, 88)
	body.BackgroundColor3 = self.Config.BG_WHITE
	body.BorderSizePixel = 0
	body.ScrollBarThickness = 5
	body.ScrollBarImageColor3 = self.Config.ACCENT
	body.AutomaticCanvasSize = Enum.AutomaticSize.Y
	body.CanvasSize = UDim2.new()
	body.ZIndex = 951
	local layout = Instance.new("UIListLayout", body)
	layout.Padding = UDim.new(0, 4)
	local function clearBody()
		for _, c in ipairs(body:GetChildren()) do
			if not c:IsA("UIListLayout") then
				c:Destroy()
			end
		end
	end
	local function row(text, sub, accent)
		local f = Instance.new("Frame", body)
		f.Size = UDim2.new(1, -8, 0, 34)
		f.BackgroundColor3 = self.Config.BG_PANEL
		f.BorderSizePixel = 0
		local a = Instance.new("TextLabel", f)
		a.Size = UDim2.new(1, -12, 0, 16)
		a.Position = UDim2.fromOffset(6, 2)
		a.BackgroundTransparency = 1
		a.Text = text
		a.TextColor3 = accent or self.Config.TEXT_BLACK
		a.Font = Enum.Font.GothamMedium
		a.TextSize = 9
		a.TextXAlignment = Enum.TextXAlignment.Left
		a.TextTruncate = Enum.TextTruncate.AtEnd
		local b = Instance.new("TextLabel", f)
		b.Size = UDim2.new(1, -12, 0, 12)
		b.Position = UDim2.fromOffset(6, 19)
		b.BackgroundTransparency = 1
		b.Text = sub or ""
		b.TextColor3 = self.Config.TEXT_GRAY
		b.Font = Enum.Font.Code
		b.TextSize = 7
		b.TextXAlignment = Enum.TextXAlignment.Left
		b.TextTruncate = Enum.TextTruncate.AtEnd
	end
	local function headerText(text)
		local f = Instance.new("TextLabel", body)
		f.Size = UDim2.new(1, -8, 0, 22)
		f.BackgroundColor3 = self.Config.BG_DARK
		f.Text = "  " .. text
		f.TextColor3 = self.Config.HIGHLIGHT
		f.Font = Enum.Font.GothamBold
		f.TextSize = 9
		f.TextXAlignment = Enum.TextXAlignment.Left
		f.BorderSizePixel = 0
	end
	local function render(tab)
		clearBody()
		if tab == "overview" then
			headerText("OBJECT")
			row(obj.Name, obj.ClassName .. "  ·  " .. data.Path, self.Config.HIGHLIGHT)
			headerText("DIRECT GLOBAL REFERENCES")
			if #data.DirectGlobals == 0 then
				row("None found", "No getgenv() entry directly references this Instance.", self.Config.TEXT_GRAY)
			else
				for _, g in ipairs(data.DirectGlobals) do
					row(g.Key, g.Type .. "  ·  direct object reference", self.Config.SUCCESS_GREEN)
				end
			end
			headerText("MATCHING EXECUTOR GLOBALS")
			if #data.Globals == 0 then
				row("None found", "No conservative name/path correlation matched.", self.Config.TEXT_GRAY)
			else
				for _, g in ipairs(data.Globals) do
					row(
						g.Key,
						g.Type .. (g.Score >= 2 and "  ·  strong name match" or "  ·  weak name/path match"),
						g.Score >= 2 and self.Config.HIGHLIGHT or self.Config.TEXT_BLACK
					)
				end
			end
			headerText("LOCAL SCRIPTS / MODULES")
			local all = {}
			for _, x in ipairs(data.Modules) do
				all[#all + 1] = x
			end
			for _, x in ipairs(data.Scripts) do
				all[#all + 1] = x
			end
			if #all == 0 then
				row("None found", "No scripts in the bounded local neighborhood.", self.Config.TEXT_GRAY)
			else
				for _, x in ipairs(all) do
					row(
						x.Instance.Name,
						x.Instance.ClassName .. "  ·  " .. x.Role .. "  ·  " .. self:_executorPath(x.Instance),
						self.Config.TEXT_BLACK
					)
				end
			end
			headerText("RUNTIME CAPABILITIES")
			row(
				tostring(#data.Capabilities) .. " available",
				table.concat(data.Capabilities, ", "),
				self.Config.SUCCESS_GREEN
			)
		elseif tab == "scripts" then
			headerText("MODULES")
			if #data.Modules == 0 then
				row("None", "No ModuleScripts found in the bounded neighborhood.", self.Config.TEXT_GRAY)
			end
			for _, x in ipairs(data.Modules) do
				row(x.Instance.Name, self:_executorPath(x.Instance), self.Config.HIGHLIGHT)
			end
			headerText("SCRIPTS")
			if #data.Scripts == 0 then
				row("None", "No LocalScripts/Scripts found in the bounded neighborhood.", self.Config.TEXT_GRAY)
			end
			for _, x in ipairs(data.Scripts) do
				row(x.Instance.Name, self:_executorPath(x.Instance), self.Config.TEXT_BLACK)
			end
		elseif tab == "globals" then
			headerText("GETGENV() CORRELATION")
			if #data.Globals == 0 then
				row("None", "No conservative global matches found.", self.Config.TEXT_GRAY)
			end
			for _, g in ipairs(data.Globals) do
				local direct = g.Direct and "DIRECT REFERENCE" or (g.Score >= 2 and "NAME MATCH" or "PATH/VALUE MATCH")
				row(
					g.Key,
					g.Type .. "  ·  " .. direct,
					g.Direct and self.Config.SUCCESS_GREEN or self.Config.TEXT_BLACK
				)
			end
		elseif tab == "attributes" then
			headerText("INSTANCE ATTRIBUTES")
			if #data.Attributes == 0 then
				row("None", "Object has no readable attributes.", self.Config.TEXT_GRAY)
			end
			for _, a in ipairs(data.Attributes) do
				row(a.Key, a.Type .. "  ·  " .. self:_valueToString(a.Value), self.Config.TEXT_BLACK)
			end
		elseif tab == "nearby" then
			headerText("LOCAL OBJECT NEIGHBORHOOD")
			for _, x in ipairs(data.Nearby) do
				row(
					x.Instance.Name,
					x.Role .. "  ·  " .. x.Instance.ClassName .. "  ·  " .. self:_executorPath(x.Instance),
					self.Config.TEXT_BLACK
				)
			end
		end
	end
	local tabspec = {
		{ "Overview", "overview" },
		{ "Scripts", "scripts" },
		{ "Globals", "globals" },
		{ "Attributes", "attributes" },
		{ "Nearby", "nearby" },
	}
	local xpos = 4
	for _, t in ipairs(tabspec) do
		local b = self:_createButton(tabs, t[1], UDim2.fromOffset(82, 22), UDim2.fromOffset(xpos, 5), function()
			render(t[2])
		end)
		b.TextSize = 8
		xpos += 86
	end
	render("overview")
end
function TI:OpenExecutorWorkspace()
	local sg = self.State.UI and self.State.UI.ScreenGui
	if not sg then
		return
	end
	local old = sg:FindFirstChild("ExecutorWorkspace")
	if old then
		old:Destroy()
	end
	local win = Instance.new("Frame", sg)
	win.Name = "ExecutorWorkspace"
	win.Size = UDim2.fromOffset(900, 570)
	win.Position = UDim2.new(0.5, -450, 0.5, -285)
	win.BackgroundColor3 = self.Config.BG_PANEL
	win.BorderSizePixel = 0
	win.ZIndex = 800
	Instance.new("UICorner", win).CornerRadius = UDim.new(0, 8)
	self:_createBorder(win, false)
	local header = Instance.new("Frame", win)
	header.Size = UDim2.new(1, 0, 0, 40)
	header.BackgroundColor3 = self.Config.BG_DARK
	header.BorderSizePixel = 0
	header.ZIndex = 801
	local title = Instance.new("TextLabel", header)
	title.Size = UDim2.new(1, -220, 1, 0)
	title.Position = UDim2.fromOffset(12, 0)
	title.BackgroundTransparency = 1
	title.Text = "EXECUTOR / COREGUI WORKSPACE"
	title.TextColor3 = self.Config.TEXT_BLACK
	title.Font = Enum.Font.GothamBold
	title.TextSize = 13
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 802
	local sub = Instance.new("TextLabel", header)
	sub.Size = UDim2.new(1, -220, 0, 14)
	sub.Position = UDim2.fromOffset(12, 23)
	sub.BackgroundTransparency = 1
	sub.Text = "LOCAL RUNTIME DISCOVERY  ·  BOUNDED SCAN"
	sub.TextColor3 = self.Config.TEXT_GRAY
	sub.Font = Enum.Font.Code
	sub.TextSize = 7
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.ZIndex = 802
	local close = self:_createButton(header, "×", UDim2.fromOffset(28, 24), UDim2.new(1, -34, 0, 8), function()
		win:Destroy()
	end)
	close.TextSize = 14
	close.ZIndex = 803
	local toolbar = Instance.new("Frame", win)
	toolbar.Size = UDim2.new(1, -16, 0, 34)
	toolbar.Position = UDim2.fromOffset(8, 46)
	toolbar.BackgroundColor3 = self.Config.BG_DARK
	toolbar.BorderSizePixel = 0
	toolbar.ZIndex = 801
	local search = Instance.new("TextBox", toolbar)
	search.Size = UDim2.new(1, -410, 0, 24)
	search.Position = UDim2.fromOffset(5, 5)
	search.BackgroundColor3 = self.Config.BG_WHITE
	search.BorderSizePixel = 0
	search.PlaceholderText = "Filter CoreGui path / name / class..."
	search.Text = ""
	search.TextColor3 = self.Config.TEXT_BLACK
	search.PlaceholderColor3 = self.Config.TEXT_GRAY
	search.Font = Enum.Font.Code
	search.TextSize = 9
	search.ClearTextOnFocus = false
	search.ZIndex = 802
	self:_createBorder(search, true)
	local scan = self:_createButton(
		toolbar,
		"Scan CoreGui",
		UDim2.fromOffset(86, 22),
		UDim2.new(1, -398, 0, 6),
		function()
			refresh()
		end
	)
	scan.TextSize = 8
	scan.ZIndex = 802
	local cap = self:_createButton(
		toolbar,
		"Capabilities",
		UDim2.fromOffset(82, 22),
		UDim2.new(1, -307, 0, 6),
		function()
			self:OpenEnvironmentCapabilities()
		end
	)
	cap.TextSize = 8
	cap.ZIndex = 802
	local env = self:_createButton(
		toolbar,
		"Executor ENV",
		UDim2.fromOffset(88, 22),
		UDim2.new(1, -215, 0, 6),
		function()
			self:OpenEnvironmentExplorer()
		end
	)
	env.TextSize = 8
	env.ZIndex = 802
	local status = Instance.new("TextLabel", toolbar)
	status.Size = UDim2.fromOffset(195, 24)
	status.Position = UDim2.new(1, -205, 0, 5)
	status.BackgroundTransparency = 1
	status.Text = "Not scanned"
	status.TextColor3 = self.Config.TEXT_GRAY
	status.Font = Enum.Font.Code
	status.TextSize = 8
	status.TextXAlignment = Enum.TextXAlignment.Right
	status.ZIndex = 802
	local list = Instance.new("ScrollingFrame", win)
	list.Size = UDim2.new(0.48, -10, 1, -96)
	list.Position = UDim2.fromOffset(8, 86)
	list.BackgroundColor3 = self.Config.BG_DARK
	list.BorderSizePixel = 0
	list.ScrollBarThickness = 5
	list.ScrollBarImageColor3 = self.Config.ACCENT
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.CanvasSize = UDim2.new()
	list.ZIndex = 801
	local ll = Instance.new("UIListLayout", list)
	ll.Padding = UDim.new(0, 1)
	local detail = Instance.new("Frame", win)
	detail.Size = UDim2.new(0.52, -10, 1, -96)
	detail.Position = UDim2.new(0.48, 2, 0, 86)
	detail.BackgroundColor3 = self.Config.BG_DARK
	detail.BorderSizePixel = 0
	detail.ZIndex = 801
	self:_createBorder(detail, true)
	local detailTitle = Instance.new("TextLabel", detail)
	detailTitle.Size = UDim2.new(1, -12, 0, 34)
	detailTitle.Position = UDim2.fromOffset(6, 5)
	detailTitle.BackgroundTransparency = 1
	detailTitle.Text = "Select a CoreGui object"
	detailTitle.TextColor3 = self.Config.HIGHLIGHT
	detailTitle.Font = Enum.Font.GothamBold
	detailTitle.TextSize = 10
	detailTitle.TextXAlignment = Enum.TextXAlignment.Left
	detailTitle.TextWrapped = true
	detailTitle.ZIndex = 802
	local detailScroll = Instance.new("ScrollingFrame", detail)
	detailScroll.Size = UDim2.new(1, -10, 1, -48)
	detailScroll.Position = UDim2.fromOffset(5, 44)
	detailScroll.BackgroundColor3 = self.Config.BG_WHITE
	detailScroll.BorderSizePixel = 0
	detailScroll.ScrollBarThickness = 5
	detailScroll.ScrollBarImageColor3 = self.Config.ACCENT
	detailScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	detailScroll.CanvasSize = UDim2.new()
	detailScroll.ZIndex = 802
	Instance.new("UIListLayout", detailScroll).Padding = UDim.new(0, 2)
	local entries = {}
	local selected = nil
	local function clear(container)
		for _, c in ipairs(container:GetChildren()) do
			if not c:IsA("UIListLayout") then
				c:Destroy()
			end
		end
	end
	local function addInfo(label, value)
		local row = Instance.new("Frame", detailScroll)
		row.Size = UDim2.new(1, -6, 0, 28)
		row.BackgroundColor3 = self.Config.BG_PANEL
		row.BorderSizePixel = 0
		local a = Instance.new("TextLabel", row)
		a.Size = UDim2.new(0.28, -4, 1, 0)
		a.Position = UDim2.fromOffset(5, 0)
		a.BackgroundTransparency = 1
		a.Text = label
		a.TextColor3 = self.Config.TEXT_GRAY
		a.Font = Enum.Font.Code
		a.TextSize = 8
		a.TextXAlignment = Enum.TextXAlignment.Left
		local b = Instance.new("TextLabel", row)
		b.Size = UDim2.new(0.72, -8, 1, 0)
		b.Position = UDim2.new(0.28, 0, 0, 0)
		b.BackgroundTransparency = 1
		b.Text = tostring(value)
		b.TextColor3 = self.Config.TEXT_BLACK
		b.Font = Enum.Font.Code
		b.TextSize = 8
		b.TextXAlignment = Enum.TextXAlignment.Left
		b.TextTruncate = Enum.TextTruncate.AtEnd
	end
	local function renderDetail(e)
		selected = e
		clear(detailScroll)
		detailTitle.Text = e.Name .. "  ·  " .. e.ClassName
		addInfo("CLASS", e.ClassName)
		addInfo("KIND", e.Kind)
		addInfo("PATH", e.Path)
		addInfo("PARENT", e.Parent and self:_executorPath(e.Parent) or "nil")
		local obj = e.Instance
		local actionRow = Instance.new("Frame", detailScroll)
		actionRow.Size = UDim2.new(1, -6, 0, 32)
		actionRow.BackgroundColor3 = self.Config.BG_DARK
		actionRow.BorderSizePixel = 0
		local inspect = self:_createButton(
			actionRow,
			"Inspect",
			UDim2.fromOffset(62, 22),
			UDim2.fromOffset(5, 5),
			function()
				self:_executorSelectObject(obj)
				self:RefreshDeepPanel()
			end
		)
		inspect.TextSize = 8
		local open = self:_createButton(
			actionRow,
			"Script / Module",
			UDim2.fromOffset(92, 22),
			UDim2.fromOffset(72, 5),
			function()
				self:_executorOpenModule(obj)
			end
		)
		open.TextSize = 8
		open.BackgroundColor3 = self.Config.ACCENT
		local correlate = self:_createButton(
			actionRow,
			"Correlate",
			UDim2.fromOffset(72, 22),
			UDim2.fromOffset(170, 5),
			function()
				self:_executorOpenCorrelation(obj)
			end
		)
		correlate.TextSize = 8
		correlate.BackgroundColor3 = self.Config.HIGHLIGHT
		local copy = self:_createButton(
			actionRow,
			"Copy Path",
			UDim2.fromOffset(72, 22),
			UDim2.fromOffset(248, 5),
			function()
				self:_envCopyToClipboard(e.Path)
			end
		)
		copy.TextSize = 8
		local okAttr, attrCount = pcall(function()
			return #obj:GetAttributes()
		end)
		addInfo("ATTRIBUTES", okAttr and attrCount or 0)
		local okChild, children = pcall(function()
			return #obj:GetChildren()
		end)
		addInfo("CHILDREN", okChild and children or 0)
		if obj:IsA("ModuleScript") then
			local note = Instance.new("TextLabel", detailScroll)
			note.Size = UDim2.new(1, -10, 0, 44)
			note.BackgroundColor3 = self.Config.BG_PANEL
			note.Text =
				"ModuleScript detected. Use Script / Module to hand this object to Overseer's existing decompiler/script workflow."
			note.TextColor3 = self.Config.TEXT_GRAY
			note.Font = Enum.Font.Code
			note.TextSize = 8
			note.TextWrapped = true
			note.TextXAlignment = Enum.TextXAlignment.Left
			note.ZIndex = 803
		end
	end
	local function render()
		clear(list)
		local filter = search.Text:lower()
		local shown = 0
		for _, e in ipairs(entries) do
			local hay = (e.Name .. " " .. e.ClassName .. " " .. e.Path):lower()
			if filter == "" or hay:find(filter, 1, true) then
				shown += 1
				local row = Instance.new("TextButton", list)
				row.Size = UDim2.new(1, -4, 0, 40)
				row.BackgroundColor3 = selected == e and self.Config.BG_LIGHT or self.Config.BG_PANEL
				row.Text = ""
				row.BorderSizePixel = 0
				row.AutoButtonColor = false
				local n = Instance.new("TextLabel", row)
				n.Size = UDim2.new(1, -90, 0, 17)
				n.Position = UDim2.fromOffset(5, 2)
				n.BackgroundTransparency = 1
				n.Text = e.Name
				n.TextColor3 = self.Config.TEXT_BLACK
				n.Font = Enum.Font.GothamMedium
				n.TextSize = 9
				n.TextXAlignment = Enum.TextXAlignment.Left
				n.TextTruncate = Enum.TextTruncate.AtEnd
				local p = Instance.new("TextLabel", row)
				p.Size = UDim2.new(1, -90, 0, 15)
				p.Position = UDim2.fromOffset(5, 20)
				p.BackgroundTransparency = 1
				p.Text = e.ClassName .. "  ·  " .. e.Kind
				p.TextColor3 = self.Config.TEXT_GRAY
				p.Font = Enum.Font.Code
				p.TextSize = 7
				p.TextXAlignment = Enum.TextXAlignment.Left
				local badge = Instance.new("TextLabel", row)
				badge.Size = UDim2.fromOffset(72, 18)
				badge.Position = UDim2.new(1, -77, 0, 11)
				badge.BackgroundColor3 = self.Config.BG_LIGHT
				badge.Text = e.Kind
				badge.TextColor3 = self.Config.HIGHLIGHT
				badge.Font = Enum.Font.Code
				badge.TextSize = 7
				badge.BorderSizePixel = 0
				row.MouseButton1Click:Connect(function()
					renderDetail(e)
					render()
				end)
			end
		end
		status.Text = string.format("%d found  ·  %d scanned", shown, #entries)
	end
	function refresh()
		status.Text = "Scanning CoreGui..."
		task.spawn(function()
			entries = self:_executorScanCoreGui(2500)
			render()
			self:_showNotification("CoreGui scan found " .. #entries .. " candidate objects", "success")
		end)
	end
	search:GetPropertyChangedSignal("Text"):Connect(render)
	refresh()
end
function TI:_analysisCapabilityRows()
	local env = (type(getgenv) == "function" and getgenv()) or _G
	local rows = {}
	local names = {
		{ "getgenv", type(getgenv) == "function" },
		{ "getgc", type(getgc) == "function" },
		{ "getreg", type(getreg) == "function" },
		{ "getsenv", type(getsenv) == "function" },
		{ "getfenv", type(getfenv) == "function" },
		{ "getscriptbytecode", type(getscriptbytecode) == "function" },
		{ "decompile", type(decompile) == "function" },
		{ "getupvalues", type(getupvalues) == "function" },
		{ "getconstants", type(getconstants) == "function" },
		{ "getconnections", type(getconnections) == "function" },
		{ "identifyexecutor", type(identifyexecutor) == "function" },
	}
	for _, x in ipairs(names) do
		rows[#rows + 1] = { Name = x[1], Value = x[2] and "AVAILABLE" or "not exposed", Available = x[2] }
	end
	local provider = env and rawget(env, "OverseerProcessProvider")
	rows[#rows + 1] = {
		Name = "OverseerProcessProvider",
		Value = type(provider) == "function" and "AVAILABLE (read-only contract)" or "not attached",
		Available = type(provider) == "function",
	}
	local advertised = {}
	if type(env) == "table" then
		for k, v in pairs(env) do
			if type(k) == "string" then
				local lk = k:lower()
				if
					lk:find("process", 1, true)
					or lk:find("memory", 1, true)
					or lk:find("module", 1, true)
					or lk:find("window", 1, true)
					or lk:find("pe_", 1, true)
					or lk:find("loaded", 1, true)
				then
					advertised[#advertised + 1] = { Name = k, Value = type(v), Available = true }
				end
			end
		end
	end
	table.sort(advertised, function(a, b)
		return a.Name < b.Name
	end)
	for _, x in ipairs(advertised) do
		rows[#rows + 1] = x
	end
	return rows
end
function TI:_analysisRuntimeSnapshot()
	local env = (type(getgenv) == "function" and getgenv()) or _G
	local result = {
		Timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
		Executor = "unknown",
		Globals = 0,
		GCItems = 0,
		RegistryItems = 0,
		Modules = 0,
		Scripts = 0,
		RemoteEvents = 0,
		RemoteFunctions = 0,
	}
	pcall(function()
		if type(identifyexecutor) == "function" then
			local a, b = identifyexecutor()
			result.Executor = tostring(a or "unknown") .. (b and (" " .. tostring(b)) or "")
		end
	end)
	pcall(function()
		if type(env) == "table" then
			for _ in pairs(env) do
				result.Globals += 1
			end
		end
	end)
	pcall(function()
		if type(getgc) == "function" then
			local gc = getgc(false)
			if type(gc) == "table" then
				result.GCItems = math.min(#gc, 1500)
			end
		end
	end)
	pcall(function()
		if type(getreg) == "function" then
			local reg = getreg()
			if type(reg) == "table" then
				result.RegistryItems = math.min(#reg, 1500)
			end
		end
	end)
	pcall(function()
		for _, x in ipairs(game:GetDescendants()) do
			if x:IsA("ModuleScript") then
				result.Modules += 1
			elseif x:IsA("LocalScript") or x:IsA("Script") then
				result.Scripts += 1
			elseif x:IsA("RemoteEvent") then
				result.RemoteEvents += 1
			elseif x:IsA("RemoteFunction") then
				result.RemoteFunctions += 1
			end
		end
	end)
	return result
end
function TI:_analysisProcessProvider()
	local env = (type(getgenv) == "function" and getgenv()) or _G
	local provider = type(env) == "table" and rawget(env, "OverseerProcessProvider") or nil
	if type(provider) ~= "function" then
		return nil, "No read-only process provider is attached."
	end
	local ok, data = pcall(provider)
	if not ok then
		return nil, "Provider error: " .. tostring(data)
	end
	if type(data) ~= "table" then
		return nil, "Provider returned " .. type(data) .. ", expected table."
	end
	return data
end
function TI:OpenAnalysisWorkspace()
	local sg = self.State.UI and self.State.UI.ScreenGui
	if not sg then
		return
	end
	local old = sg:FindFirstChild("AnalysisWorkspace")
	if old then
		old:Destroy()
	end
	local win = Instance.new("Frame", sg)
	win.Name = "AnalysisWorkspace"
	win.Size = UDim2.fromOffset(980, 610)
	win.Position = UDim2.new(0.5, -490, 0.5, -305)
	win.BackgroundColor3 = self.Config.BG_PANEL
	win.BorderSizePixel = 0
	win.ZIndex = 900
	Instance.new("UICorner", win).CornerRadius = UDim.new(0, 8)
	self:_createBorder(win, false)
	local header = Instance.new("Frame", win)
	header.Size = UDim2.new(1, 0, 0, 42)
	header.BackgroundColor3 = self.Config.BG_DARK
	header.BorderSizePixel = 0
	header.ZIndex = 901
	local title = Instance.new("TextLabel", header)
	title.Size = UDim2.new(1, -180, 1, 0)
	title.Position = UDim2.fromOffset(14, 0)
	title.BackgroundTransparency = 1
	title.Text = "OVERSEER / ANALYSIS"
	title.TextColor3 = self.Config.TEXT_BLACK
	title.Font = Enum.Font.GothamBold
	title.TextSize = 13
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 902
	local sub = Instance.new("TextLabel", header)
	sub.Size = UDim2.new(1, -180, 0, 14)
	sub.Position = UDim2.fromOffset(14, 24)
	sub.BackgroundTransparency = 1
	sub.Text = "READ-ONLY RUNTIME FORENSICS  ·  NO NATIVE WRITES"
	sub.TextColor3 = self.Config.TEXT_GRAY
	sub.Font = Enum.Font.Code
	sub.TextSize = 7
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.ZIndex = 902
	local close = self:_createButton(header, "×", UDim2.fromOffset(28, 24), UDim2.new(1, -34, 0, 8), function()
		win:Destroy()
	end)
	close.TextSize = 14
	close.ZIndex = 903
	local toolbar = Instance.new("Frame", win)
	toolbar.Size = UDim2.new(1, -16, 0, 34)
	toolbar.Position = UDim2.fromOffset(8, 48)
	toolbar.BackgroundColor3 = self.Config.BG_DARK
	toolbar.BorderSizePixel = 0
	toolbar.ZIndex = 901
	local status = Instance.new("TextLabel", toolbar)
	status.Size = UDim2.new(1, -230, 1, 0)
	status.Position = UDim2.fromOffset(8, 0)
	status.BackgroundTransparency = 1
	status.Text = "Ready"
	status.TextColor3 = self.Config.TEXT_GRAY
	status.Font = Enum.Font.Code
	status.TextSize = 8
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.ZIndex = 902
	local refresh = self:_createButton(
		toolbar,
		"Analyze",
		UDim2.fromOffset(74, 22),
		UDim2.new(1, -154, 0, 6),
		function() end
	)
	refresh.TextSize = 8
	refresh.ZIndex = 902
	local caps = self:_createButton(
		toolbar,
		"Capabilities",
		UDim2.fromOffset(86, 22),
		UDim2.new(1, -70, 0, 6),
		function() end
	)
	caps.TextSize = 8
	caps.ZIndex = 902
	local tabs = Instance.new("Frame", win)
	tabs.Size = UDim2.new(1, -16, 0, 28)
	tabs.Position = UDim2.fromOffset(8, 88)
	tabs.BackgroundColor3 = self.Config.BG_DARK
	tabs.BorderSizePixel = 0
	tabs.ZIndex = 901
	local body = Instance.new("Frame", win)
	body.Size = UDim2.new(1, -16, 1, -126)
	body.Position = UDim2.fromOffset(8, 120)
	body.BackgroundColor3 = self.Config.BG_WHITE
	body.BorderSizePixel = 0
	body.ZIndex = 901
	self:_createBorder(body, true)
	local panels = {}
	local function mkPanel(name)
		local p = Instance.new("ScrollingFrame", body)
		p.Name = name
		p.Size = UDim2.new(1, -8, 1, -8)
		p.Position = UDim2.fromOffset(4, 4)
		p.BackgroundTransparency = 1
		p.BorderSizePixel = 0
		p.ScrollBarThickness = 5
		p.ScrollBarImageColor3 = self.Config.ACCENT
		p.AutomaticCanvasSize = Enum.AutomaticSize.Y
		p.CanvasSize = UDim2.new()
		p.Visible = false
		p.ZIndex = 902
		Instance.new("UIListLayout", p).Padding = UDim.new(0, 2)
		panels[name] = p
		return p
	end
	local runtime = mkPanel("Runtime")
	local process = mkPanel("Process")
	local capsPanel = mkPanel("Capabilities")
	local correlation = mkPanel("Correlation")
	local function tab(name, x, panel)
		local b = self:_createButton(tabs, name, UDim2.fromOffset(92, 22), UDim2.fromOffset(x, 3), function()
			for _, q in pairs(panels) do
				q.Visible = false
			end
			panel.Visible = true
		end)
		b.TextSize = 8
		b.ZIndex = 903
		return b
	end
	tab("RUNTIME", 3, runtime)
	tab("PROCESS", 99, process)
	tab("CAPABILITIES", 195, capsPanel)
	tab("CORRELATION", 291, correlation)
	local function clear(p)
		for _, c in ipairs(p:GetChildren()) do
			if not c:IsA("UIListLayout") then
				c:Destroy()
			end
		end
	end
	local function row(p, a, b, color)
		local r = Instance.new("Frame", p)
		r.Size = UDim2.new(1, -4, 0, 30)
		r.BackgroundColor3 = self.Config.BG_PANEL
		r.BorderSizePixel = 0
		r.ZIndex = 903
		local l = Instance.new("TextLabel", r)
		l.Size = UDim2.new(0.32, -8, 1, 0)
		l.Position = UDim2.fromOffset(6, 0)
		l.BackgroundTransparency = 1
		l.Text = tostring(a)
		l.TextColor3 = self.Config.TEXT_GRAY
		l.Font = Enum.Font.Code
		l.TextSize = 8
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.ZIndex = 904
		local v = Instance.new("TextLabel", r)
		v.Size = UDim2.new(0.68, -10, 1, 0)
		v.Position = UDim2.new(0.32, 0, 0, 0)
		v.BackgroundTransparency = 1
		v.Text = tostring(b)
		v.TextColor3 = color or self.Config.TEXT_BLACK
		v.Font = Enum.Font.Code
		v.TextSize = 8
		v.TextXAlignment = Enum.TextXAlignment.Left
		v.TextTruncate = Enum.TextTruncate.AtEnd
		v.ZIndex = 904
	end
	local function section(p, t)
		local h = Instance.new("TextLabel", p)
		h.Size = UDim2.new(1, -4, 0, 24)
		h.BackgroundColor3 = self.Config.BG_DARK
		h.BorderSizePixel = 0
		h.Text = "  " .. t
		h.TextColor3 = self.Config.HIGHLIGHT
		h.Font = Enum.Font.GothamBold
		h.TextSize = 9
		h.TextXAlignment = Enum.TextXAlignment.Left
		h.ZIndex = 904
	end
	local function renderRuntime()
		clear(runtime)
		local d = self:_analysisRuntimeSnapshot()
		section(runtime, "RUNTIME IDENTITY")
		row(runtime, "Executor", d.Executor, self.Config.SUCCESS_GREEN)
		row(runtime, "Timestamp", d.Timestamp)
		row(runtime, "Global entries", d.Globals)
		section(runtime, "BOUNDED COUNTS")
		row(runtime, "GC references sampled", d.GCItems)
		row(runtime, "Registry entries sampled", d.RegistryItems)
		row(runtime, "ModuleScripts", d.Modules)
		row(runtime, "Scripts", d.Scripts)
		row(runtime, "RemoteEvents", d.RemoteEvents)
		row(runtime, "RemoteFunctions", d.RemoteFunctions)
		section(runtime, "SAFETY MODEL")
		row(runtime, "Native memory writes", "DISABLED", self.Config.SUCCESS_GREEN)
		row(runtime, "Native injection", "DISABLED", self.Config.SUCCESS_GREEN)
		row(runtime, "Native hooks", "DISABLED", self.Config.SUCCESS_GREEN)
		row(runtime, "GC recursion", "DISABLED", self.Config.SUCCESS_GREEN)
	end
	local function renderProcess()
		clear(process)
		section(process, "READ-ONLY PROCESS PROVIDER")
		local d, err = self:_analysisProcessProvider()
		if not d then
			row(process, "Status", err, self.Config.TEXT_GRAY)
			row(process, "Provider contract", "getgenv().OverseerProcessProvider() -> table")
			return
		end
		for _, k in ipairs({
			"ProcessName",
			"PID",
			"Executable",
			"Architecture",
			"StartTime",
			"Memory",
			"ThreadCount",
			"HandleCount",
			"WindowCount",
		}) do
			if d[k] ~= nil then
				row(process, k, d[k])
			end
		end
		section(process, "MODULES")
		local mods = d.Modules or d.modules
		if type(mods) == "table" then
			for i, m in ipairs(mods) do
				if i > 250 then
					break
				end
				row(
					process,
					"Module " .. i,
					type(m) == "table" and (m.Name or m.Path or m.name or m.path or "<unnamed>") or m
				)
			end
		else
			row(process, "Modules", "Provider did not expose a module list", self.Config.TEXT_GRAY)
		end
		section(process, "MEMORY REGIONS")
		local regions = d.MemoryRegions or d.memoryRegions or d.Regions
		if type(regions) == "table" then
			for i, m in ipairs(regions) do
				if i > 500 then
					break
				end
				if type(m) == "table" then
					row(
						process,
						string.format("Region %d", i),
						string.format(
							"%s  %s  %s",
							tostring(m.Type or m.type or "?"),
							tostring(m.Protection or m.protection or "?"),
							tostring(m.Size or m.size or "?")
						)
					)
				else
					row(process, "Region " .. i, m)
				end
			end
		else
			row(process, "Regions", "Provider did not expose memory regions", self.Config.TEXT_GRAY)
		end
	end
	local function renderCaps()
		clear(capsPanel)
		section(capsPanel, "EXPOSED ANALYSIS SURFACE")
		for _, x in ipairs(self:_analysisCapabilityRows()) do
			row(capsPanel, x.Name, x.Value, x.Available and self.Config.SUCCESS_GREEN or self.Config.TEXT_GRAY)
		end
	end
	local function renderCorrelation()
		clear(correlation)
		section(correlation, "CORRELATION SOURCES")
		row(correlation, "Lua runtime", "getgenv / getgc / getreg / script APIs")
		row(correlation, "Roblox tree", "Instances / modules / scripts / remotes")
		row(correlation, "Process layer", "read-only provider, when attached")
		section(correlation, "METHOD")
		row(correlation, "Phase 1", "Identify runtime + bounded counts")
		row(correlation, "Phase 2", "Collect process/module metadata")
		row(correlation, "Phase 3", "Match names, paths, identities")
		row(correlation, "Phase 4", "Flag anomalies for human review")
		row(correlation, "Verdict", "Evidence only — no automatic malware claim", self.Config.HIGHLIGHT)
	end
	local function analyze()
		status.Text = "Analyzing runtime..."
		task.spawn(function()
			renderRuntime()
			renderProcess()
			renderCaps()
			renderCorrelation()
			status.Text = "Analysis complete  ·  read-only"
			self:_showNotification("Runtime analysis complete", "success")
		end)
	end
	refresh.MouseButton1Click:Connect(analyze)
	caps.MouseButton1Click:Connect(function()
		for _, q in pairs(panels) do
			q.Visible = false
		end
		capsPanel.Visible = true
		renderCaps()
	end)
	panels.Runtime.Visible = true
	analyze()
end
function TI:CreateUI()
	if self.State.UI and self.State.UI.Main then
		self.State.UI.Main.Visible = true
		return
	end
	pcall(function()
		local old = CoreGui:FindFirstChild("TableInspector")
		if old then
			old:Destroy()
		end
	end)
	local sg = Instance.new("ScreenGui", CoreGui)
	sg.Name = "TableInspector"
	sg.ResetOnSpawn = false
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local main = Instance.new("Frame", sg)
	main.Name = "Main"
	main.Size = UDim2.fromOffset(1180, 760)
	main.Position = UDim2.new(0.5, -590, 0.5, -380)
	main.BackgroundColor3 = self.Config.BG_PANEL
	main.BorderSizePixel = 0
	main.ClipsDescendants = false
	Instance.new("UICorner", main).CornerRadius = UDim.new(0, 8)
	local mainStroke = Instance.new("UIStroke", main)
	mainStroke.Thickness = 1.5
	mainStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	local edgeGradient = Instance.new("UIGradient")
	edgeGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(92, 18, 34)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(210, 38, 68)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(92, 18, 34)),
	})
	edgeGradient.Rotation = 0
	edgeGradient.Parent = mainStroke
	local titleBar = Instance.new("Frame", main)
	titleBar.Size = UDim2.new(1, 0, 0, 40)
	titleBar.BackgroundColor3 = Color3.fromRGB(11, 9, 12)
	titleBar.BorderSizePixel = 0
	Instance.new("UICorner", titleBar).CornerRadius = UDim.new(0, 8)
	local accentBar = Instance.new("Frame", titleBar)
	accentBar.Size = UDim2.new(0, 4, 1, 0)
	accentBar.BackgroundColor3 = self.Config.ACCENT
	accentBar.BorderSizePixel = 0
	local title = Instance.new("TextLabel", titleBar)
	title.Size = UDim2.new(1, -180, 1, 0)
	title.Position = UDim2.fromOffset(18, 0)
	title.BackgroundTransparency = 1
	title.Text = "OVERSEER"
	title.TextColor3 = self.Config.TEXT_BLACK
	title.Font = Enum.Font.GothamBold
	title.TextSize = 15
	title.TextXAlignment = Enum.TextXAlignment.Left
	local titleSub = Instance.new("TextLabel", titleBar)
	titleSub.Size = UDim2.fromOffset(260, 18)
	titleSub.Position = UDim2.fromOffset(118, 12)
	titleSub.BackgroundTransparency = 1
	titleSub.Text = "RUNTIME INSPECTION WORKSTATION"
	titleSub.TextColor3 = self.Config.TEXT_GRAY
	titleSub.Font = Enum.Font.Code
	titleSub.TextSize = 8
	titleSub.TextXAlignment = Enum.TextXAlignment.Left
	self:_createButton(titleBar, "✕", UDim2.fromOffset(24, 20), UDim2.new(1, -28, 0, 6), function()
		main.Visible = false
	end)
	local minimizeBtn = self:_createButton(
		titleBar,
		"─",
		UDim2.fromOffset(24, 20),
		UDim2.new(1, -56, 0, 6),
		function()
			self:Minimize()
		end
	)
	local dragging, dragStart, startPos
	titleBar.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			dragStart = i.Position
			startPos = main.Position
		end
	end)
	UserInputService.InputChanged:Connect(function(i)
		if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then
			local d = i.Position - dragStart
			main.Position =
				UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end)
	UserInputService.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = false
		end
	end)
	local liveDot = Instance.new("Frame", titleBar)
	liveDot.Size = UDim2.fromOffset(7, 7)
	liveDot.Position = UDim2.new(1, -105, 0, 16)
	liveDot.BackgroundColor3 = Color3.fromRGB(55, 210, 115)
	liveDot.BorderSizePixel = 0
	Instance.new("UICorner", liveDot).CornerRadius = UDim.new(1, 0)
	local liveText = Instance.new("TextLabel", titleBar)
	liveText.Size = UDim2.fromOffset(55, 18)
	liveText.Position = UDim2.new(1, -94, 0, 11)
	liveText.BackgroundTransparency = 1
	liveText.Text = "LIVE"
	liveText.TextColor3 = Color3.fromRGB(115, 220, 155)
	liveText.Font = Enum.Font.Code
	liveText.TextSize = 8
	liveText.TextXAlignment = Enum.TextXAlignment.Left
	local content = Instance.new("Frame", main)
	content.Size = UDim2.new(1, -16, 1, -50)
	content.Position = UDim2.fromOffset(8, 46)
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	local modPanel = Instance.new("Frame", content)
	modPanel.Size = UDim2.new(0.198, 0, 1, 0)
	modPanel.Position = UDim2.new(0, 0, 0, 0)
	modPanel.BackgroundColor3 = self.Config.BG_PANEL
	modPanel.BorderSizePixel = 0
	Instance.new("UICorner", modPanel).CornerRadius = UDim.new(0, 8)
	self:_createBorder(modPanel, false)
	local modTitle = Instance.new("TextLabel", modPanel)
	modTitle.Size = UDim2.new(1, -4, 0, 18)
	modTitle.Position = UDim2.fromOffset(2, 2)
	modTitle.BackgroundColor3 = self.Config.BG_DARK
	modTitle.BorderSizePixel = 0
	modTitle.Text = "EXPLORER  /  MODULES"
	modTitle.TextColor3 = self.Config.TEXT_BLACK
	modTitle.Font = Enum.Font.GothamBold
	modTitle.TextSize = 11
	modTitle.TextXAlignment = Enum.TextXAlignment.Left
	local mp = Instance.new("UIPadding", modTitle)
	mp.PaddingLeft = UDim.new(0, 4)
	self:_createBorder(modTitle, true)
	local modSearch = Instance.new("TextBox", modPanel)
	modSearch.Size = UDim2.new(1, -8, 0, 22)
	modSearch.Position = UDim2.fromOffset(4, 24)
	modSearch.BackgroundColor3 = self.Config.BG_WHITE
	modSearch.Text = ""
	modSearch.PlaceholderText = "Search modules..."
	modSearch.TextColor3 = self.Config.TEXT_BLACK
	modSearch.Font = Enum.Font.Gotham
	modSearch.TextSize = 11
	modSearch.TextXAlignment = Enum.TextXAlignment.Left
	modSearch.BorderSizePixel = 0
	modSearch.ClearTextOnFocus = false
	local msp = Instance.new("UIPadding", modSearch)
	msp.PaddingLeft = UDim.new(0, 4)
	self:_createBorder(modSearch, true)
	local rescanBtn = self:_createButton(
		modPanel,
		"Rescan",
		UDim2.new(0.5, -6, 0, 20),
		UDim2.fromOffset(4, 50),
		function()
			if self.State.LSMode then
				self:ScanLocalScripts()
			else
				self:ScanModules()
			end
		end
	)
	rescanBtn.TextSize = 10
	local lsModeBtn
	lsModeBtn = self:_createButton(
		modPanel,
		"LocalScripts",
		UDim2.new(0.5, -6, 0, 20),
		UDim2.new(0.5, 2, 0, 50),
		function()
			self.State.LSMode = not self.State.LSMode
			if self.State.LSMode then
				lsModeBtn.BackgroundColor3 = Color3.fromRGB(180, 80, 20)
				lsModeBtn.Text = "← Modules"
				modTitle.Text = "LocalScripts"
				self:ScanLocalScripts()
			else
				lsModeBtn.BackgroundColor3 = self.Config.BG_LIGHT
				lsModeBtn.Text = "LocalScripts"
				modTitle.Text = "Modules"
				self:ScanModules()
			end
		end
	)
	lsModeBtn.TextSize = 9
	local modScroll = Instance.new("ScrollingFrame", modPanel)
	modScroll.Size = UDim2.new(1, -8, 1, -78)
	modScroll.Position = UDim2.fromOffset(4, 74)
	modScroll.BackgroundColor3 = self.Config.BG_WHITE
	modScroll.BorderSizePixel = 0
	modScroll.ScrollBarThickness = 4
	modScroll.ScrollBarImageColor3 = self.Config.ACCENT
	modScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	modScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	self:_createBorder(modScroll, true)
	local modList = Instance.new("UIListLayout", modScroll)
	modList.Padding = UDim.new(0, 2)
	local debounce
	modSearch.Changed:Connect(function(prop)
		if prop == "Text" then
			if debounce then
				task.cancel(debounce)
			end
			debounce = task.delay(0.25, function()
				self:FilterModules(modSearch.Text)
			end)
		end
	end)
	local inspPanel = Instance.new("Frame", content)
	inspPanel.Size = UDim2.new(0.6155, 0, 1, 0)
	inspPanel.Position = UDim2.new(0.2026, 0, 0, 0)
	inspPanel.BackgroundColor3 = self.Config.BG_PANEL
	inspPanel.BorderSizePixel = 0
	Instance.new("UICorner", inspPanel).CornerRadius = UDim.new(0, 8)
	self:_createBorder(inspPanel, false)
	local inspTitle = Instance.new("TextLabel", inspPanel)
	inspTitle.Size = UDim2.new(1, -4, 0, 18)
	inspTitle.Position = UDim2.fromOffset(2, 2)
	inspTitle.BackgroundColor3 = self.Config.BG_DARK
	inspTitle.BorderSizePixel = 0
	inspTitle.Text = "INSPECTOR  /  WORKSPACE"
	inspTitle.TextColor3 = self.Config.TEXT_BLACK
	inspTitle.Font = Enum.Font.GothamBold
	inspTitle.TextSize = 11
	inspTitle.TextXAlignment = Enum.TextXAlignment.Left
	local itp = Instance.new("UIPadding", inspTitle)
	itp.PaddingLeft = UDim.new(0, 4)
	self:_createBorder(inspTitle, true)
	local svTabStrip = Instance.new("Frame", inspPanel)
	svTabStrip.Size = UDim2.new(1, -4, 0, 24)
	svTabStrip.Position = UDim2.fromOffset(2, 20)
	svTabStrip.BackgroundColor3 = Color3.fromRGB(14, 14, 18)
	svTabStrip.BorderSizePixel = 0
	self:_createBorder(svTabStrip, true)
	local svActiveTab = "inspector"
	local svInspTab = Instance.new("TextButton", svTabStrip)
	svInspTab.Size = UDim2.fromOffset(110, 24)
	svInspTab.Position = UDim2.fromOffset(0, 0)
	svInspTab.BackgroundColor3 = self.Config.BG_LIGHT
	svInspTab.Text = "Table Inspector"
	svInspTab.TextColor3 = self.Config.TEXT_BLACK
	svInspTab.Font = Enum.Font.GothamMedium
	svInspTab.TextSize = 10
	svInspTab.BorderSizePixel = 0
	svInspTab.AutoButtonColor = false
	self:_createBorder(svInspTab, false)
	local svScriptTab = Instance.new("TextButton", svTabStrip)
	svScriptTab.Size = UDim2.fromOffset(100, 24)
	svScriptTab.Position = UDim2.fromOffset(111, 0)
	svScriptTab.BackgroundColor3 = self.Config.BG_PANEL
	svScriptTab.Text = "Script Viewer"
	svScriptTab.TextColor3 = self.Config.TEXT_BLACK
	svScriptTab.Font = Enum.Font.GothamMedium
	svScriptTab.TextSize = 10
	svScriptTab.BorderSizePixel = 0
	svScriptTab.AutoButtonColor = false
	self:_createBorder(svScriptTab, true)
	local svGCTab = Instance.new("TextButton", svTabStrip)
	svGCTab.Size = UDim2.fromOffset(110, 24)
	svGCTab.Position = UDim2.fromOffset(213, 0)
	svGCTab.BackgroundColor3 = self.Config.BG_PANEL
	svGCTab.Text = "GC / Upvalues"
	svGCTab.TextColor3 = self.Config.TEXT_BLACK
	svGCTab.Font = Enum.Font.GothamMedium
	svGCTab.TextSize = 10
	svGCTab.BorderSizePixel = 0
	svGCTab.AutoButtonColor = false
	self:_createBorder(svGCTab, true)
	local toolbar = Instance.new("Frame", inspPanel)
	toolbar.Size = UDim2.new(1, -8, 0, 26)
	toolbar.Position = UDim2.fromOffset(4, 42)
	toolbar.BackgroundColor3 = self.Config.BG_DARK
	toolbar.BorderSizePixel = 0
	self:_createBorder(toolbar, true)
	self:_createButton(toolbar, "< Back", UDim2.fromOffset(58, 20), UDim2.fromOffset(2, 2), function()
		self:GoBack()
	end)
	self:_createButton(toolbar, "Refresh", UDim2.fromOffset(58, 20), UDim2.fromOffset(62, 2), function()
		self:RefreshInspector()
	end)
	local pathLabel = Instance.new("TextLabel", toolbar)
	pathLabel.Size = UDim2.new(1, -128, 1, -4)
	pathLabel.Position = UDim2.fromOffset(124, 2)
	pathLabel.BackgroundTransparency = 1
	pathLabel.Text = "Root"
	pathLabel.TextColor3 = self.Config.TEXT_BLACK
	pathLabel.Font = Enum.Font.Code
	pathLabel.TextSize = 11
	pathLabel.TextXAlignment = Enum.TextXAlignment.Left
	pathLabel.TextTruncate = Enum.TextTruncate.AtEnd
	local hdr = Instance.new("Frame", inspPanel)
	hdr.Size = UDim2.new(1, -8, 0, self.Config.ROW_HEIGHT)
	hdr.Position = UDim2.fromOffset(4, 72)
	hdr.BackgroundColor3 = self.Config.BG_DARK
	hdr.BorderSizePixel = 0
	self:_createBorder(hdr, true)
	local hdrs = { "Active", "Key", "Type", "Value", "Actions" }
	local hW = { 0.07, 0.26, 0.12, 0.35, 0.20 }
	local xp = 0
	for i, ht in ipairs(hdrs) do
		local h = Instance.new("TextLabel", hdr)
		h.Size = UDim2.new(hW[i], -2, 1, 0)
		h.Position = UDim2.new(xp, 1, 0, 0)
		h.BackgroundTransparency = 1
		h.Text = ht
		h.TextColor3 = self.Config.TEXT_BLACK
		h.Font = Enum.Font.GothamBold
		h.TextSize = 11
		h.TextXAlignment = Enum.TextXAlignment.Left
		local hp = Instance.new("UIPadding", h)
		hp.PaddingLeft = UDim.new(0, 4)
		xp = xp + hW[i]
	end
	local inspScroll = Instance.new("ScrollingFrame", inspPanel)
	inspScroll.Size = UDim2.new(1, -8, 1, -100)
	inspScroll.Position = UDim2.fromOffset(4, 96)
	inspScroll.BackgroundColor3 = self.Config.BG_WHITE
	inspScroll.BorderSizePixel = 0
	inspScroll.ScrollBarThickness = 12
	inspScroll.ScrollBarImageColor3 = self.Config.ACCENT
	inspScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	inspScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	self:_createBorder(inspScroll, true)
	local inspList = Instance.new("UIListLayout", inspScroll)
	inspList.Padding = UDim.new(0, 0)
	local scriptPanel = Instance.new("Frame", inspPanel)
	scriptPanel.Size = UDim2.new(1, -8, 1, -100)
	scriptPanel.Position = UDim2.fromOffset(4, 96)
	scriptPanel.BackgroundColor3 = self.Config.BG_WHITE
	scriptPanel.BorderSizePixel = 0
	scriptPanel.Visible = false
	self:_createBorder(scriptPanel, true)
	local svToolbar = Instance.new("Frame", scriptPanel)
	svToolbar.Size = UDim2.new(1, 0, 0, 52)
	svToolbar.Position = UDim2.fromOffset(0, 0)
	svToolbar.BackgroundColor3 = self.Config.BG_DARK
	svToolbar.BorderSizePixel = 0
	self:_createBorder(svToolbar, true)
	local svScriptNameLbl = Instance.new("TextLabel", svToolbar)
	svScriptNameLbl.Size = UDim2.new(1, -260, 1, -4)
	svScriptNameLbl.Position = UDim2.fromOffset(4, 2)
	svScriptNameLbl.BackgroundTransparency = 1
	svScriptNameLbl.Text = "No module selected"
	svScriptNameLbl.TextColor3 = self.Config.TEXT_BLACK
	svScriptNameLbl.Font = Enum.Font.GothamBold
	svScriptNameLbl.TextSize = 11
	svScriptNameLbl.TextXAlignment = Enum.TextXAlignment.Left
	svScriptNameLbl.TextTruncate = Enum.TextTruncate.AtEnd
	local svnPad = Instance.new("UIPadding", svScriptNameLbl)
	svnPad.PaddingLeft = UDim.new(0, 4)
	local svStatusLbl = Instance.new("TextLabel", svToolbar)
	svStatusLbl.Size = UDim2.fromOffset(100, 20)
	svStatusLbl.Position = UDim2.new(1, -256, 0, 4)
	svStatusLbl.BackgroundTransparency = 1
	svStatusLbl.Text = ""
	svStatusLbl.TextColor3 = self.Config.TEXT_GRAY
	svStatusLbl.Font = Enum.Font.Gotham
	svStatusLbl.TextSize = 10
	svStatusLbl.TextXAlignment = Enum.TextXAlignment.Right
	local svApiBtn =
		self:_createButton(svToolbar, "API: lua.expert", UDim2.fromOffset(94, 20), UDim2.new(1, -246, 0, 4), nil)
	svApiBtn.TextSize = 9
	svApiBtn.AutoButtonColor = false
	svApiBtn.BackgroundColor3 = Color3.fromRGB(46, 78, 60)
	local svWrapBtn = self:_createButton(
		svToolbar,
		"Wrap: Off",
		UDim2.fromOffset(62, 20),
		UDim2.new(1, -148, 0, 4),
		function()
			self.State.ViewerWrap = not self.State.ViewerWrap
			svWrapBtn.Text = self.State.ViewerWrap and "Wrap: On" or "Wrap: Off"
			if self.State.UI and self.State.UI.ScriptViewerRefresh then
				self.State.UI.ScriptViewerRefresh()
			end
		end
	)
	svWrapBtn.TextSize = 9
	local svCopyBtn = self:_createButton(
		svToolbar,
		"Copy",
		UDim2.fromOffset(44, 20),
		UDim2.new(1, -100, 0, 4),
		function()
			if self.State.UI and self.State.UI.ScriptViewerOutput then
				local txt = self.State.UI.ScriptViewerOutput.Text
				if txt ~= "" then
					pcall(setclipboard, txt)
					self:_showNotification("Copied to clipboard", "success")
				end
			end
		end
	)
	svCopyBtn.TextSize = 10
	local svDecompBtn = self:_createButton(
		svToolbar,
		"Decompile",
		UDim2.fromOffset(66, 20),
		UDim2.new(1, -52, 0, 4),
		function()
			self:SVDecompile()
		end
	)
	svDecompBtn.TextSize = 10
	local svEditBtn = self:_createButton(
		svToolbar,
		"Edit Draft",
		UDim2.fromOffset(66, 18),
		UDim2.fromOffset(4, 30),
		function()
			self:SVSetEditMode(not (self.State.ScriptEditorMode == true))
		end
	)
	svEditBtn.TextSize = 8
	local svRunDraftBtn = self:_createButton(
		svToolbar,
		"Run Draft",
		UDim2.fromOffset(66, 18),
		UDim2.fromOffset(74, 30),
		function()
			self:SVRunScriptDraft()
		end
	)
	svRunDraftBtn.TextSize = 8
	local svStopDraftBtn = self:_createButton(
		svToolbar,
		"Stop + Re-enable",
		UDim2.fromOffset(96, 18),
		UDim2.fromOffset(144, 30),
		function()
			self:SVStopLocalScriptDraft(true)
		end
	)
	svStopDraftBtn.TextSize = 8
	local svSaveDraftBtn = self:_createButton(
		svToolbar,
		"Save .lua",
		UDim2.fromOffset(66, 18),
		UDim2.fromOffset(246, 30),
		function()
			self:SVSaveScriptDraft()
		end
	)
	svSaveDraftBtn.TextSize = 8
	local SVSyntax = {
		Text = "#cccccc",
		Operator = "#cccccc",
		Number = "#ffc600",
		String = "#adf195",
		Comment = "#666666",
		Keyword = "#f86d7c",
		BuiltIn = "#84d6f7",
		LocalMethod = "#fdfbac",
		LocalProperty = "#61a1f1",
		Nil = "#ffc600",
		Bool = "#ffc600",
		Function = "#f86d7c",
		Local = "#f86d7c",
		Self = "#f86d7c",
		FunctionName = "#fdfbac",
		Bracket = "#cccccc",
	}
	local SVKeywords = {
		["and"] = true,
		["break"] = true,
		["do"] = true,
		["else"] = true,
		["elseif"] = true,
		["end"] = true,
		["false"] = true,
		["for"] = true,
		["function"] = true,
		["if"] = true,
		["in"] = true,
		["local"] = true,
		["nil"] = true,
		["not"] = true,
		["or"] = true,
		["repeat"] = true,
		["return"] = true,
		["then"] = true,
		["true"] = true,
		["until"] = true,
		["while"] = true,
	}
	local SVBuiltins = {
		game = true,
		Players = true,
		TweenService = true,
		ScreenGui = true,
		Instance = true,
		UDim2 = true,
		Vector2 = true,
		Vector3 = true,
		Color3 = true,
		Enum = true,
		loadstring = true,
		warn = true,
		pcall = true,
		print = true,
		UDim = true,
		delay = true,
		require = true,
		spawn = true,
		tick = true,
		getfenv = true,
		workspace = true,
		setfenv = true,
		getgenv = true,
		script = true,
		string = true,
		pairs = true,
		type = true,
		math = true,
		tonumber = true,
		tostring = true,
		CFrame = true,
		BrickColor = true,
		table = true,
		Random = true,
		Ray = true,
		xpcall = true,
		coroutine = true,
		_G = true,
		_VERSION = true,
		debug = true,
		Axes = true,
		assert = true,
		error = true,
		ipairs = true,
		rawequal = true,
		rawget = true,
		rawset = true,
		select = true,
		bit32 = true,
		buffer = true,
		task = true,
		os = true,
	}
	local SVMethods = {
		WaitForChild = true,
		FindFirstChild = true,
		GetService = true,
		Destroy = true,
		Clone = true,
		IsA = true,
		ClearAllChildren = true,
		GetChildren = true,
		GetDescendants = true,
		Connect = true,
		Disconnect = true,
		Fire = true,
		Invoke = true,
		rgb = true,
		FireServer = true,
		request = true,
		call = true,
	}
	local function svEscape(s)
		return (
			s:gsub("&", "&amp;")
				:gsub("<", "&lt;")
				:gsub(">", "&gt;")
				:gsub(" ", "&#32;")
				:gsub("\t", "&#32;&#32;&#32;&#32;")
		)
	end
	local function svTokenize(line)
		local tokens, i = {}, 1
		local function add(value, kind)
			tokens[#tokens + 1] = { value, kind }
		end
		while i <= #line do
			local c = line:sub(i, i)
			local two = line:sub(i, i + 1)
			if two == "--" then
				add(line:sub(i), "Comment")
				break
			elseif c == '"' or c == "'" then
				local q, j = c, i + 1
				while j <= #line do
					if line:sub(j, j) == q then
						local slashes, k = 0, j - 1
						while k >= i and line:sub(k, k) == "\\" do
							slashes = slashes + 1
							k = k - 1
						end
						if slashes % 2 == 0 then
							break
						end
					end
					j = j + 1
				end
				if j > #line then
					j = #line
				end
				add(line:sub(i, j), "String")
				i = j + 1
			elseif c == "[" then
				local opener = line:sub(i):match("^%[(=*)%[")
				if opener then
					local close = "]" .. opener .. "]"
					local endAt = line:find(close, i + #opener + 2, true)
					local j = endAt and (endAt + #close - 1) or #line
					add(line:sub(i, j), "String")
					i = j + 1
				else
					add(c, "Bracket")
					i = i + 1
				end
			elseif c:match("%d") then
				local j = i
				while j <= #line and line:sub(j, j):match("[%w%.]") do
					j = j + 1
				end
				add(line:sub(i, j - 1), "Number")
				i = j
			elseif c:match("[%a_]") then
				local j = i
				while j <= #line and line:sub(j, j):match("[%w_]") do
					j = j + 1
				end
				add(line:sub(i, j - 1), "Word")
				i = j
			elseif c:match("[%[%]%(%){}]") then
				add(c, "Bracket")
				i = i + 1
			elseif c:match("%s") then
				local j = i
				while j <= #line and line:sub(j, j):match("%s") do
					j = j + 1
				end
				add(line:sub(i, j - 1), "Text")
				i = j
			else
				add(c, "Operator")
				i = i + 1
			end
		end
		return tokens
	end
	local function svTokenKind(tokens, idx)
		local value, kind = tokens[idx][1], tokens[idx][2]
		if kind ~= "Word" then
			return kind
		end
		if SVKeywords[value] then
			if value == "nil" then
				return "Nil"
			end
			if value == "true" or value == "false" then
				return "Bool"
			end
			if value == "function" then
				return "Function"
			end
			if value == "local" then
				return "Local"
			end
			return "Keyword"
		end
		if value == "self" then
			return "Self"
		end
		if SVBuiltins[value] then
			return "BuiltIn"
		end
		if idx > 1 and tokens[idx - 1][1] == ":" then
			return "LocalMethod"
		end
		if idx > 1 and tokens[idx - 1][1] == "." then
			return "LocalProperty"
		end
		if SVMethods[value] then
			return "LocalMethod"
		end
		if idx > 1 and tokens[idx - 1][1] == "function" then
			return "FunctionName"
		end
		if idx > 1 and tokens[idx - 1][1] == "local" then
			return "Local"
		end
		return "Text"
	end
	local function svHighlightLine(line)
		local out, tokens = {}, svTokenize(line)
		for i, token in ipairs(tokens) do
			local kind = svTokenKind(tokens, i)
			local color = SVSyntax[kind] or SVSyntax.Text
			out[#out + 1] = '<font color="' .. color .. '">' .. svEscape(token[1]) .. "</font>"
		end
		return table.concat(out)
	end
	local function svHighlightSource(source)
		if #source > 180000 then
			return svEscape(source), false
		end
		local out = {}
		for line in (source .. "\n"):gmatch("(.-)\n") do
			out[#out + 1] = svHighlightLine(line)
		end
		return table.concat(out, "\n"), true
	end
	local svScroll = Instance.new("ScrollingFrame", scriptPanel)
	svScroll.Size = UDim2.new(1, 0, 1, -54)
	svScroll.Position = UDim2.fromOffset(0, 54)
	svScroll.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
	svScroll.BorderSizePixel = 0
	svScroll.ScrollBarThickness = 10
	svScroll.ScrollBarImageColor3 = self.Config.ACCENT
	svScroll.ScrollBarImageTransparency = 0.15
	svScroll.ScrollingDirection = Enum.ScrollingDirection.XY
	svScroll.AutomaticCanvasSize = Enum.AutomaticSize.None
	svScroll.CanvasSize = UDim2.fromOffset(0, 0)
	svScroll.ClipsDescendants = true
	svScroll.Active = true
	svScroll.Selectable = true
	local svGutter = Instance.new("TextLabel", svScroll)
	svGutter.Name = "SVLineNumbers"
	svGutter.Size = UDim2.fromOffset(44, 100)
	svGutter.Position = UDim2.fromOffset(0, 6)
	svGutter.BackgroundColor3 = Color3.fromRGB(14, 14, 18)
	svGutter.BackgroundTransparency = 0.15
	svGutter.Text = "1"
	svGutter.TextColor3 = Color3.fromRGB(90, 90, 105)
	svGutter.Font = Enum.Font.Code
	svGutter.TextSize = 11
	svGutter.TextXAlignment = Enum.TextXAlignment.Right
	svGutter.TextYAlignment = Enum.TextYAlignment.Top
	svGutter.TextWrapped = false
	svGutter.RichText = false
	local gpad = Instance.new("UIPadding", svGutter)
	gpad.PaddingRight = UDim.new(0, 8)
	local svOutput = Instance.new("TextBox", svScroll)
	svOutput.Name = "SVOutput"
	svOutput.Size = UDim2.fromOffset(900, 24)
	svOutput.Position = UDim2.fromOffset(52, 6)
	svOutput.BackgroundTransparency = 1
	svOutput.Text = "← Select a module then click Decompile"
	svOutput.TextColor3 = Color3.fromRGB(215, 215, 225)
	svOutput.Font = Enum.Font.Code
	svOutput.TextSize = 11
	svOutput.TextXAlignment = Enum.TextXAlignment.Left
	svOutput.TextYAlignment = Enum.TextYAlignment.Top
	svOutput.TextWrapped = false
	svOutput.RichText = false
	svOutput.ClearTextOnFocus = false
	svOutput.MultiLine = true
	svOutput.TextEditable = false
	svOutput.Active = false
	svOutput.TextTransparency = 1
	svOutput.TextStrokeTransparency = 1
	local svHighlight = Instance.new("TextLabel", svScroll)
	svHighlight.Name = "SVSyntaxHighlight"
	svHighlight.Size = svOutput.Size
	svHighlight.Position = svOutput.Position
	svHighlight.BackgroundTransparency = 1
	svHighlight.Text = svEscape(svOutput.Text)
	svHighlight.TextColor3 = Color3.fromRGB(204, 204, 204)
	svHighlight.Font = Enum.Font.Code
	svHighlight.TextSize = svOutput.TextSize
	svHighlight.TextXAlignment = Enum.TextXAlignment.Left
	svHighlight.TextYAlignment = Enum.TextYAlignment.Top
	svHighlight.TextWrapped = false
	svHighlight.RichText = true
	svHighlight.Active = false
	svHighlight.Selectable = false
	svHighlight.ZIndex = svOutput.ZIndex + 1
	svHighlight.Visible = true
	local function refreshSyntaxHighlight()
		local raw = svOutput.Text or ""
		local rendered = svHighlightSource(raw)
		svHighlight.Text = rendered
		svHighlight.TextWrapped = self.State.ViewerWrap == true
	end
	local function refreshScriptViewerLayout()
		local text = svOutput.Text or ""
		local lineCount = math.max(1, select(2, text:gsub("\n", "")) + 1)
		local lineHeight = 15
		local height = math.max(lineCount * lineHeight + 12, svScroll.AbsoluteWindowSize.Y)
		local wrap = self.State.ViewerWrap == true
		svOutput.TextWrapped = wrap
		svHighlight.TextWrapped = wrap
		if wrap then
			svOutput.Size = UDim2.new(1, -60, 0, height)
			svHighlight.Size = svOutput.Size
			svGutter.Size = UDim2.fromOffset(44, height)
			svScroll.CanvasSize = UDim2.new(0, 0, 0, height + 8)
		else
			local maxChars = 120
			for line in text:gmatch("[^\n]*") do
				if #line > maxChars then
					maxChars = #line
				end
			end
			local maxWidth = math.max(900, math.min(16000, maxChars * 7.2 + 12))
			svOutput.Size = UDim2.fromOffset(maxWidth, height)
			svHighlight.Size = svOutput.Size
			svGutter.Size = UDim2.fromOffset(44, height)
			svScroll.CanvasSize = UDim2.fromOffset(maxWidth + 60, height + 8)
		end
		local nums = {}
		for i = 1, lineCount do
			nums[i] = tostring(i)
		end
		svGutter.Text = table.concat(nums, "\n")
	end
	svScroll:GetPropertyChangedSignal("AbsoluteWindowSize"):Connect(refreshScriptViewerLayout)
	svOutput:GetPropertyChangedSignal("Text"):Connect(function()
		refreshSyntaxHighlight()
		task.defer(refreshScriptViewerLayout)
	end)
	refreshSyntaxHighlight()
	self.State._RefreshScriptViewerLayout = refreshScriptViewerLayout
	local gcPanel = Instance.new("Frame", inspPanel)
	gcPanel.Size = UDim2.new(1, -8, 1, -100)
	gcPanel.Position = UDim2.fromOffset(4, 96)
	gcPanel.BackgroundColor3 = self.Config.BG_WHITE
	gcPanel.BorderSizePixel = 0
	gcPanel.Visible = false
	self:_createBorder(gcPanel, true)
	local gcToolbar = Instance.new("Frame", gcPanel)
	gcToolbar.Size = UDim2.new(1, 0, 0, 30)
	gcToolbar.BackgroundColor3 = self.Config.BG_DARK
	gcToolbar.BorderSizePixel = 0
	self:_createBorder(gcToolbar, true)
	local gcSearch = Instance.new("TextBox", gcToolbar)
	gcSearch.Size = UDim2.new(0, 160, 0, 20)
	gcSearch.Position = UDim2.fromOffset(4, 5)
	gcSearch.BackgroundColor3 = self.Config.BG_WHITE
	gcSearch.Text = ""
	gcSearch.PlaceholderText = "Search labels..."
	gcSearch.TextColor3 = self.Config.TEXT_BLACK
	gcSearch.Font = Enum.Font.Gotham
	gcSearch.TextSize = 11
	gcSearch.BorderSizePixel = 0
	gcSearch.ClearTextOnFocus = false
	local gsp = Instance.new("UIPadding", gcSearch)
	gsp.PaddingLeft = UDim.new(0, 4)
	self:_createBorder(gcSearch, true)
	local gcFilterTypes = { "all", "table", "function" }
	local gcFilterIdx = 1
	local gcFilterBtn = self:_createButton(
		gcToolbar,
		"Type: all",
		UDim2.fromOffset(72, 20),
		UDim2.fromOffset(168, 5),
		function() end
	)
	gcFilterBtn.TextSize = 9
	gcFilterBtn.BackgroundColor3 = self.Config.ACCENT
	gcFilterBtn.MouseButton1Click:Connect(function()
		gcFilterIdx = (gcFilterIdx % #gcFilterTypes) + 1
		gcFilterBtn.Text = "Type: " .. gcFilterTypes[gcFilterIdx]
	end)
	local gcScanBtn = self:_createButton(
		gcToolbar,
		"▶ Scan",
		UDim2.fromOffset(58, 20),
		UDim2.fromOffset(244, 5),
		function()
			self:PopulateGCPanel(
				gcFilterTypes[gcFilterIdx] ~= "all" and gcFilterTypes[gcFilterIdx] or nil,
				gcSearch.Text ~= "" and gcSearch.Text or nil
			)
		end
	)
	gcScanBtn.TextSize = 9
	gcScanBtn.BackgroundColor3 = Color3.fromRGB(34, 197, 94)
	local gcSrcFilters = { "gc", "reg", "genv", "upv" }
	local gcSrcEnabled = { gc = true, reg = true, genv = true, upv = true }
	local chipX = 306
	for _, src in ipairs(gcSrcFilters) do
		local chip = self:_createButton(
			gcToolbar,
			src,
			UDim2.fromOffset(34, 20),
			UDim2.fromOffset(chipX, 5),
			function() end
		)
		chip.TextSize = 9
		local chipColors = {
			gc = Color3.fromRGB(99, 102, 241),
			reg = Color3.fromRGB(56, 189, 248),
			genv = Color3.fromRGB(34, 197, 94),
			upv = Color3.fromRGB(251, 191, 36),
		}
		chip.BackgroundColor3 = chipColors[src]
		chipX = chipX + 38
	end
	local gcStatus = Instance.new("TextLabel", gcPanel)
	gcStatus.Size = UDim2.new(1, -8, 0, 16)
	gcStatus.Position = UDim2.fromOffset(4, 32)
	gcStatus.BackgroundTransparency = 1
	gcStatus.Text = "Click ▶ Scan to inspect direct GC modules safely"
	gcStatus.TextColor3 = self.Config.TEXT_GRAY
	gcStatus.Font = Enum.Font.Gotham
	gcStatus.TextSize = 10
	gcStatus.TextXAlignment = Enum.TextXAlignment.Left
	local gcHdr = Instance.new("Frame", gcPanel)
	gcHdr.Size = UDim2.new(1, 0, 0, self.Config.ROW_HEIGHT)
	gcHdr.Position = UDim2.fromOffset(0, 50)
	gcHdr.BackgroundColor3 = self.Config.BG_DARK
	gcHdr.BorderSizePixel = 0
	self:_createBorder(gcHdr, true)
	for i, txt in ipairs({ "Src", "T", "Label", "Actions" }) do
		local hx = { UDim2.new(0, 2, 0, 0), UDim2.new(0, 36, 0, 0), UDim2.new(0, 52, 0, 0), UDim2.new(1, -80, 0, 0) }
		local hw = {
			UDim2.fromOffset(32, self.Config.ROW_HEIGHT),
			UDim2.fromOffset(14, self.Config.ROW_HEIGHT),
			UDim2.new(1, -134, 1, 0),
			UDim2.fromOffset(80, self.Config.ROW_HEIGHT),
		}
		local h = Instance.new("TextLabel", gcHdr)
		h.Size = hw[i]
		h.Position = hx[i]
		h.BackgroundTransparency = 1
		h.Text = txt
		h.TextColor3 = self.Config.TEXT_BLACK
		h.Font = Enum.Font.GothamBold
		h.TextSize = 10
		h.TextXAlignment = Enum.TextXAlignment.Left
		local hp = Instance.new("UIPadding", h)
		hp.PaddingLeft = UDim.new(0, 2)
	end
	local gcScroll = Instance.new("ScrollingFrame", gcPanel)
	gcScroll.Size = UDim2.new(1, 0, 1, -74)
	gcScroll.Position = UDim2.fromOffset(0, 74)
	gcScroll.BackgroundColor3 = self.Config.BG_WHITE
	gcScroll.BorderSizePixel = 0
	gcScroll.ScrollBarThickness = 8
	gcScroll.ScrollBarImageColor3 = self.Config.ACCENT
	gcScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	gcScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	local gcList = Instance.new("UIListLayout", gcScroll)
	gcList.Padding = UDim.new(0, 0)
	local gcDebounce
	gcSearch.Changed:Connect(function(p)
		if p == "Text" then
			if gcDebounce then
				task.cancel(gcDebounce)
			end
			gcDebounce = task.delay(0.4, function()
				if gcSearch.Text ~= "" then
					self:PopulateGCPanel(
						gcFilterTypes[gcFilterIdx] ~= "all" and gcFilterTypes[gcFilterIdx] or nil,
						gcSearch.Text
					)
				end
			end)
		end
	end)
	local lsPanel, lsTabBtn
	local targetPanel, targetTabBtn
	local dataPanel, dataTabBtn
	local guiPanel, guiTabBtn, guiUI
	local function svSwitchTab(toTab)
		svActiveTab = toTab
		inspScroll.Visible = false
		hdr.Visible = false
		toolbar.Visible = false
		scriptPanel.Visible = false
		gcPanel.Visible = false
		if lsPanel then
			lsPanel.Visible = false
		end
		if targetPanel then
			targetPanel.Visible = false
		end
		if dataPanel then
			dataPanel.Visible = false
		end
		if guiPanel then
			guiPanel.Visible = false
		end
		for _, btn in ipairs({ svInspTab, svScriptTab, svGCTab, lsTabBtn, targetTabBtn, dataTabBtn, guiTabBtn }) do
			if not btn then
				continue
			end
			btn.BackgroundColor3 = self.Config.BG_PANEL
			btn.Font = Enum.Font.GothamMedium
		end
		if toTab == "inspector" then
			inspScroll.Visible = true
			hdr.Visible = true
			toolbar.Visible = true
			svInspTab.BackgroundColor3 = self.Config.BG_LIGHT
			svInspTab.Font = Enum.Font.GothamBold
		elseif toTab == "scriptviewer" then
			scriptPanel.Visible = true
			svScriptTab.BackgroundColor3 = self.Config.BG_LIGHT
			svScriptTab.Font = Enum.Font.GothamBold
		elseif toTab == "gcviewer" then
			gcPanel.Visible = true
			svGCTab.BackgroundColor3 = self.Config.BG_LIGHT
			svGCTab.Font = Enum.Font.GothamBold
		elseif toTab == "ls" then
			if lsPanel then
				lsPanel.Visible = true
			end
			if lsTabBtn then
				lsTabBtn.BackgroundColor3 = self.Config.BG_LIGHT
				lsTabBtn.Font = Enum.Font.GothamBold
			end
		elseif toTab == "target" then
			if targetPanel then
				targetPanel.Visible = true
			end
			if targetTabBtn then
				targetTabBtn.BackgroundColor3 = self.Config.BG_LIGHT
				targetTabBtn.Font = Enum.Font.GothamBold
			end
		elseif toTab == "data" then
			if dataPanel then
				dataPanel.Visible = true
			end
			if dataTabBtn then
				dataTabBtn.BackgroundColor3 = self.Config.BG_LIGHT
				dataTabBtn.Font = Enum.Font.GothamBold
			end
		elseif toTab == "gui" then
			if guiPanel then
				guiPanel.Visible = true
			end
			if guiTabBtn then
				guiTabBtn.BackgroundColor3 = self.Config.BG_LIGHT
				guiTabBtn.Font = Enum.Font.GothamBold
			end
		end
	end
	svInspTab.MouseButton1Click:Connect(function()
		svSwitchTab("inspector")
	end)
	svScriptTab.MouseButton1Click:Connect(function()
		svSwitchTab("scriptviewer")
	end)
	svGCTab.MouseButton1Click:Connect(function()
		svSwitchTab("gcviewer")
	end)
	lsTabBtn = Instance.new("TextButton", svTabStrip)
	lsTabBtn.Size = UDim2.fromOffset(100, 20)
	lsTabBtn.Position = UDim2.fromOffset(325, 0)
	lsTabBtn.BackgroundColor3 = self.Config.BG_PANEL
	lsTabBtn.Text = "LocalScript"
	lsTabBtn.TextColor3 = self.Config.TEXT_BLACK
	lsTabBtn.Font = Enum.Font.GothamMedium
	lsTabBtn.TextSize = 10
	lsTabBtn.BorderSizePixel = 0
	lsTabBtn.AutoButtonColor = false
	self:_createBorder(lsTabBtn, true)
	lsTabBtn.MouseButton1Click:Connect(function()
		svSwitchTab("ls")
	end)
	lsPanel = Instance.new("Frame", inspPanel)
	lsPanel.Size = UDim2.new(1, -8, 1, -100)
	lsPanel.Position = UDim2.fromOffset(4, 96)
	lsPanel.BackgroundColor3 = self.Config.BG_WHITE
	lsPanel.BorderSizePixel = 0
	lsPanel.Visible = false
	Instance.new("UICorner", lsPanel).CornerRadius = UDim.new(0, 4)
	local lsClosureHdr = Instance.new("TextLabel", lsPanel)
	lsClosureHdr.Size = UDim2.new(1, 0, 0, 18)
	lsClosureHdr.BackgroundColor3 = Color3.fromRGB(28, 28, 40)
	lsClosureHdr.BorderSizePixel = 0
	lsClosureHdr.Font = Enum.Font.GothamBold
	lsClosureHdr.TextSize = 10
	lsClosureHdr.TextColor3 = Color3.fromRGB(251, 146, 60)
	lsClosureHdr.TextXAlignment = Enum.TextXAlignment.Left
	Instance.new("UIPadding", lsClosureHdr).PaddingLeft = UDim.new(0, 6)
	local lsClosureCount = Instance.new("TextLabel", lsPanel)
	lsClosureCount.Size = UDim2.new(1, -160, 0, 18)
	lsClosureCount.Position = UDim2.fromOffset(0, 0)
	lsClosureCount.BackgroundTransparency = 1
	lsClosureCount.Text = "0 closure(s)"
	lsClosureCount.TextColor3 = self.Config.TEXT_GRAY
	lsClosureCount.Font = Enum.Font.Gotham
	lsClosureCount.TextSize = 9
	lsClosureCount.TextXAlignment = Enum.TextXAlignment.Right
	local lsClosureHdrLabel = Instance.new("TextLabel", lsClosureHdr)
	lsClosureHdrLabel.Size = UDim2.new(1, -160, 1, 0)
	lsClosureHdrLabel.BackgroundTransparency = 1
	lsClosureHdrLabel.Text = "Closures / Upvalues"
	lsClosureHdrLabel.TextColor3 = Color3.fromRGB(251, 146, 60)
	lsClosureHdrLabel.Font = Enum.Font.GothamBold
	lsClosureHdrLabel.TextSize = 10
	lsClosureHdrLabel.TextXAlignment = Enum.TextXAlignment.Left
	Instance.new("UIPadding", lsClosureHdrLabel).PaddingLeft = UDim.new(0, 4)
	local lsRefreshBtn = self:_createButton(
		lsPanel,
		"↺ Refresh",
		UDim2.fromOffset(60, 14),
		UDim2.new(1, -64, 0, 2),
		function()
			local ls = self.State.SelectedLocalScript
			if ls then
				self:LoadLocalScript(ls)
			end
		end
	)
	lsRefreshBtn.BackgroundColor3 = Color3.fromRGB(40, 80, 140)
	lsRefreshBtn.TextSize = 8
	local lsClosureScroll = Instance.new("ScrollingFrame", lsPanel)
	lsClosureScroll.Size = UDim2.new(1, 0, 0.55, -18)
	lsClosureScroll.Position = UDim2.fromOffset(0, 18)
	lsClosureScroll.BackgroundColor3 = self.Config.BG_WHITE
	lsClosureScroll.BorderSizePixel = 0
	lsClosureScroll.ScrollBarThickness = 4
	lsClosureScroll.ScrollBarImageColor3 = Color3.fromRGB(251, 146, 60)
	lsClosureScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	lsClosureScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	Instance.new("UIListLayout", lsClosureScroll).Padding = UDim.new(0, 1)
	local lsConnHdr = Instance.new("Frame", lsPanel)
	lsConnHdr.Size = UDim2.new(1, 0, 0, 18)
	lsConnHdr.Position = UDim2.new(0, 0, 0.55, 0)
	lsConnHdr.BackgroundColor3 = Color3.fromRGB(28, 28, 40)
	lsConnHdr.BorderSizePixel = 0
	local lsConnHdrLabel = Instance.new("TextLabel", lsConnHdr)
	lsConnHdrLabel.Size = UDim2.new(1, -120, 1, 0)
	lsConnHdrLabel.BackgroundTransparency = 1
	lsConnHdrLabel.Text = "Connections"
	lsConnHdrLabel.TextColor3 = self.Config.HIGHLIGHT
	lsConnHdrLabel.Font = Enum.Font.GothamBold
	lsConnHdrLabel.TextSize = 10
	lsConnHdrLabel.TextXAlignment = Enum.TextXAlignment.Left
	Instance.new("UIPadding", lsConnHdrLabel).PaddingLeft = UDim.new(0, 6)
	local lsConnCount = Instance.new("TextLabel", lsConnHdr)
	lsConnCount.Size = UDim2.new(0, 100, 1, 0)
	lsConnCount.Position = UDim2.new(1, -104, 0, 0)
	lsConnCount.BackgroundTransparency = 1
	lsConnCount.Text = "0 connection(s)"
	lsConnCount.TextColor3 = self.Config.TEXT_GRAY
	lsConnCount.Font = Enum.Font.Gotham
	lsConnCount.TextSize = 9
	lsConnCount.TextXAlignment = Enum.TextXAlignment.Right
	local lsConnScroll = Instance.new("ScrollingFrame", lsPanel)
	lsConnScroll.Size = UDim2.new(1, 0, 0.45, -18)
	lsConnScroll.Position = UDim2.new(0, 0, 0.55, 18)
	lsConnScroll.BackgroundColor3 = self.Config.BG_WHITE
	lsConnScroll.BorderSizePixel = 0
	lsConnScroll.ScrollBarThickness = 4
	lsConnScroll.ScrollBarImageColor3 = self.Config.HIGHLIGHT
	lsConnScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	lsConnScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	Instance.new("UIListLayout", lsConnScroll).Padding = UDim.new(0, 1)
	targetTabBtn = Instance.new("TextButton", svTabStrip)
	targetTabBtn.Size = UDim2.fromOffset(96, 20)
	targetTabBtn.Position = UDim2.fromOffset(428, 0)
	targetTabBtn.BackgroundColor3 = self.Config.BG_PANEL
	targetTabBtn.Text = "Targets"
	targetTabBtn.TextColor3 = self.Config.TEXT_BLACK
	targetTabBtn.Font = Enum.Font.GothamMedium
	targetTabBtn.TextSize = 10
	targetTabBtn.BorderSizePixel = 0
	targetTabBtn.AutoButtonColor = false
	self:_createBorder(targetTabBtn, true)
	targetTabBtn.MouseButton1Click:Connect(function()
		svSwitchTab("target")
		self:RefreshObjectPanel()
	end)
	dataTabBtn = Instance.new("TextButton", svTabStrip)
	dataTabBtn.Size = UDim2.fromOffset(70, 20)
	dataTabBtn.Position = UDim2.fromOffset(527, 0)
	dataTabBtn.BackgroundColor3 = self.Config.BG_PANEL
	dataTabBtn.Text = "Data"
	dataTabBtn.TextColor3 = self.Config.TEXT_BLACK
	dataTabBtn.Font = Enum.Font.GothamMedium
	dataTabBtn.TextSize = 10
	dataTabBtn.BorderSizePixel = 0
	dataTabBtn.AutoButtonColor = false
	self:_createBorder(dataTabBtn, true)
	dataTabBtn.MouseButton1Click:Connect(function()
		svSwitchTab("data")
		self:ScanDataWorkspace()
	end)
	guiTabBtn = Instance.new("TextButton", svTabStrip)
	guiTabBtn.Size = UDim2.fromOffset(82, 20)
	guiTabBtn.Position = UDim2.fromOffset(600, 0)
	guiTabBtn.BackgroundColor3 = self.Config.BG_PANEL
	guiTabBtn.Text = "GUI Studio"
	guiTabBtn.TextColor3 = self.Config.TEXT_BLACK
	guiTabBtn.Font = Enum.Font.GothamMedium
	guiTabBtn.TextSize = 10
	guiTabBtn.BorderSizePixel = 0
	guiTabBtn.AutoButtonColor = false
	self:_createBorder(guiTabBtn, true)
	guiTabBtn.MouseButton1Click:Connect(function()
		svSwitchTab("gui")
		self:RefreshGUIStudio()
	end)
	local envTabBtn = Instance.new("TextButton", svTabStrip)
	envTabBtn.Size = UDim2.fromOffset(76, 20)
	envTabBtn.Position = UDim2.fromOffset(688, 0)
	envTabBtn.BackgroundColor3 = self.Config.BG_PANEL
	envTabBtn.Text = "ENV"
	envTabBtn.TextColor3 = self.Config.TEXT_BLACK
	envTabBtn.Font = Enum.Font.GothamMedium
	envTabBtn.TextSize = 10
	envTabBtn.BorderSizePixel = 0
	envTabBtn.AutoButtonColor = false
	self:_createBorder(envTabBtn, true)
	envTabBtn.MouseButton1Click:Connect(function()
		self:OpenEnvironmentExplorer()
	end)
	local execTabBtn = Instance.new("TextButton", svTabStrip)
	execTabBtn.Size = UDim2.fromOffset(88, 20)
	execTabBtn.Position = UDim2.fromOffset(768, 0)
	execTabBtn.BackgroundColor3 = self.Config.BG_PANEL
	execTabBtn.Text = "EXECUTOR"
	execTabBtn.TextColor3 = self.Config.TEXT_BLACK
	execTabBtn.Font = Enum.Font.GothamMedium
	execTabBtn.TextSize = 9
	execTabBtn.BorderSizePixel = 0
	execTabBtn.AutoButtonColor = false
	self:_createBorder(execTabBtn, true)
	execTabBtn.MouseButton1Click:Connect(function()
		self:OpenExecutorWorkspace()
	end)
	local analysisTabBtn = Instance.new("TextButton", svTabStrip)
	analysisTabBtn.Size = UDim2.fromOffset(82, 20)
	analysisTabBtn.Position = UDim2.fromOffset(860, 0)
	analysisTabBtn.BackgroundColor3 = self.Config.BG_PANEL
	analysisTabBtn.Text = "ANALYSIS"
	analysisTabBtn.TextColor3 = self.Config.TEXT_BLACK
	analysisTabBtn.Font = Enum.Font.GothamMedium
	analysisTabBtn.TextSize = 9
	analysisTabBtn.BorderSizePixel = 0
	analysisTabBtn.AutoButtonColor = false
	self:_createBorder(analysisTabBtn, true)
	analysisTabBtn.MouseButton1Click:Connect(function()
		self:OpenAnalysisWorkspace()
	end)
	guiPanel, guiUI = self:CreateGUIStudioPanel(inspPanel)
	targetPanel = Instance.new("Frame", inspPanel)
	targetPanel.Size = UDim2.new(1, -8, 1, -100)
	targetPanel.Position = UDim2.fromOffset(4, 96)
	targetPanel.BackgroundColor3 = self.Config.BG_WHITE
	targetPanel.BorderSizePixel = 0
	targetPanel.Visible = false
	self:_createBorder(targetPanel, true)
	local workspaceTabs = Instance.new("Frame", targetPanel)
	workspaceTabs.Size = UDim2.new(1, 0, 0, 24)
	workspaceTabs.BackgroundColor3 = self.Config.BG_DARK
	workspaceTabs.BorderSizePixel = 0
	local wsPanels = {}
	local wsButtons = {}
	local function wstab(n, x)
		local b = Instance.new("TextButton", workspaceTabs)
		b.Size = UDim2.fromOffset(76, 22)
		b.Position = UDim2.fromOffset(x, 1)
		b.BackgroundColor3 = self.Config.BG_PANEL
		b.Text = n
		b.TextColor3 = self.Config.TEXT_BLACK
		b.Font = Enum.Font.GothamMedium
		b.TextSize = 8
		b.BorderSizePixel = 0
		b.AutoButtonColor = false
		wsButtons[n] = b
		return b
	end
	local function wsswitch(n)
		for k, v in pairs(wsPanels) do
			v.Visible = k == n
			wsButtons[k].BackgroundColor3 = k == n and self.Config.BG_LIGHT or self.Config.BG_PANEL
			wsButtons[k].Font = k == n and Enum.Font.GothamBold or Enum.Font.GothamMedium
		end
	end
	local be = wstab("Explorer", 2)
	local bi = wstab("Inspector", 79)
	local ba = wstab("Animations", 156)
	local bw = wstab("Watch", 233)
	local bd = wstab("Diff", 310)
	local explorerPanel = Instance.new("Frame", targetPanel)
	explorerPanel.Size = UDim2.new(1, 0, 1, -24)
	explorerPanel.Position = UDim2.fromOffset(0, 24)
	explorerPanel.BackgroundTransparency = 1
	wsPanels.Explorer = explorerPanel
	local targetToolbar = Instance.new("Frame", explorerPanel)
	targetToolbar.Size = UDim2.new(1, 0, 0, 28)
	targetToolbar.BackgroundColor3 = self.Config.BG_DARK
	targetToolbar.BorderSizePixel = 0
	local targetTitle = Instance.new("TextLabel", targetToolbar)
	targetTitle.Size = UDim2.new(1, -80, 1, 0)
	targetTitle.Position = UDim2.fromOffset(5, 0)
	targetTitle.BackgroundTransparency = 1
	targetTitle.Text = "Live Instance Explorer"
	targetTitle.TextColor3 = self.Config.TEXT_BLACK
	targetTitle.Font = Enum.Font.GothamBold
	targetTitle.TextSize = 10
	targetTitle.TextXAlignment = Enum.TextXAlignment.Left
	local targetRefresh = self:_createButton(
		targetToolbar,
		"↺ Refresh",
		UDim2.fromOffset(60, 20),
		UDim2.new(1, -64, 0, 4),
		function()
			self:RefreshObjectPanel()
		end
	)
	targetRefresh.TextSize = 8
	local targetNav = Instance.new("Frame", explorerPanel)
	targetNav.Size = UDim2.new(1, -4, 0, 52)
	targetNav.Position = UDim2.fromOffset(2, 30)
	targetNav.BackgroundColor3 = self.Config.BG_DARK
	targetNav.BorderSizePixel = 0
	local serviceStrip = Instance.new("Frame", targetNav)
	serviceStrip.Size = UDim2.new(1, -4, 0, 24)
	serviceStrip.Position = UDim2.fromOffset(2, 1)
	serviceStrip.BackgroundTransparency = 1
	serviceStrip.BorderSizePixel = 0
	local serviceLayout = Instance.new("UIListLayout", serviceStrip)
	serviceLayout.FillDirection = Enum.FillDirection.Horizontal
	serviceLayout.SortOrder = Enum.SortOrder.LayoutOrder
	serviceLayout.Padding = UDim.new(0, 2)
	local serviceButtons = {}
	for i, serviceName in ipairs(QUICK_NAV_SERVICES) do
		local b = Instance.new("TextButton", serviceStrip)
		b.Name = "QuickNav_" .. serviceName
		b.Size = UDim2.new(0, 61, 0, 22)
		b.LayoutOrder = i
		b.BackgroundColor3 = self.Config.BG_PANEL
		b.BorderSizePixel = 0
		b.AutoButtonColor = true
		b.Text = serviceName
		b.TextColor3 = self.Config.TEXT_BLACK
		b.Font = Enum.Font.GothamMedium
		b.TextSize = 7
		b.TextTruncate = Enum.TextTruncate.AtEnd
		b.MouseButton1Click:Connect(function()
			local ok, service = pcall(function()
				return game:GetService(serviceName)
			end)
			if ok and service then
				treeRoot = service
				expanded[service] = true
				selected = service
				filterText = ""
				local liveUI = self.State.UI
				if liveUI and liveUI.TargetTreeFilter then
					liveUI.TargetTreeFilter.Text = ""
				end
				self:ShowObjectEditor(service)
				self:RefreshObjectPanel()
			end
		end)
		serviceButtons[serviceName] = b
	end
	local treeFilter = Instance.new("TextBox", targetNav)
	treeFilter.Name = "TreeFilter"
	treeFilter.Size = UDim2.new(1, -8, 0, 22)
	treeFilter.Position = UDim2.fromOffset(4, 27)
	treeFilter.BackgroundColor3 = self.Config.BG_PANEL
	treeFilter.BorderSizePixel = 0
	treeFilter.ClearTextOnFocus = false
	treeFilter.PlaceholderText = "Filter instances by name..."
	treeFilter.Text = ""
	treeFilter.TextColor3 = self.Config.TEXT_BLACK
	treeFilter.PlaceholderColor3 = self.Config.TEXT_GRAY
	treeFilter.Font = Enum.Font.Code
	treeFilter.TextSize = 9
	treeFilter.TextXAlignment = Enum.TextXAlignment.Left
	treeFilter.FocusLost:Connect(function()
		filterText = treeFilter.Text or ""
		treeRoot = game
		expanded[game] = true
		self:RefreshObjectPanel()
	end)
	local targetScroll = Instance.new("ScrollingFrame", explorerPanel)
	targetScroll.Size = UDim2.new(0.42, -2, 1, -86)
	targetScroll.Position = UDim2.fromOffset(2, 84)
	targetScroll.BackgroundColor3 = self.Config.BG_DARK
	targetScroll.BorderSizePixel = 0
	targetScroll.ScrollBarThickness = 5
	targetScroll.ScrollBarImageColor3 = self.Config.ACCENT
	targetScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	targetScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	Instance.new("UIListLayout", targetScroll).Padding = UDim.new(0, 1)
	local targetEditor = Instance.new("Frame", explorerPanel)
	targetEditor.Size = UDim2.new(0.58, -4, 1, -86)
	targetEditor.Position = UDim2.new(0.42, 2, 0, 84)
	targetEditor.BackgroundColor3 = self.Config.BG_DARK
	targetEditor.BorderSizePixel = 0
	local targetTreeStatus = Instance.new("TextLabel", explorerPanel)
	targetTreeStatus.Size = UDim2.new(1, -8, 0, 12)
	targetTreeStatus.Position = UDim2.new(0, 4, 1, -13)
	targetTreeStatus.BackgroundTransparency = 1
	targetTreeStatus.Text = "Instance tree ready"
	targetTreeStatus.TextColor3 = self.Config.TEXT_GRAY
	targetTreeStatus.Font = Enum.Font.Code
	targetTreeStatus.TextSize = 8
	targetTreeStatus.TextXAlignment = Enum.TextXAlignment.Left
	local targetName = Instance.new("TextLabel", targetEditor)
	targetName.Size = UDim2.new(1, -8, 0, 28)
	targetName.Position = UDim2.fromOffset(4, 2)
	targetName.BackgroundTransparency = 1
	targetName.Text = "Select a target"
	targetName.TextColor3 = self.Config.HIGHLIGHT
	targetName.Font = Enum.Font.GothamBold
	targetName.TextSize = 9
	targetName.TextXAlignment = Enum.TextXAlignment.Left
	targetName.TextWrapped = true
	local targetPropertyScroll = Instance.new("ScrollingFrame", targetEditor)
	targetPropertyScroll.Size = UDim2.new(1, -4, 1, -34)
	targetPropertyScroll.Position = UDim2.fromOffset(2, 32)
	targetPropertyScroll.BackgroundColor3 = self.Config.BG_WHITE
	targetPropertyScroll.BorderSizePixel = 0
	targetPropertyScroll.ScrollBarThickness = 5
	targetPropertyScroll.ScrollBarImageColor3 = self.Config.ACCENT
	targetPropertyScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	targetPropertyScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	Instance.new("UIListLayout", targetPropertyScroll).Padding = UDim.new(0, 1)
	local inspectorPanel = Instance.new("ScrollingFrame", targetPanel)
	inspectorPanel.Size = UDim2.new(1, 0, 1, -24)
	inspectorPanel.Position = UDim2.fromOffset(0, 24)
	inspectorPanel.BackgroundColor3 = self.Config.BG_WHITE
	inspectorPanel.BorderSizePixel = 0
	inspectorPanel.ScrollBarThickness = 5
	inspectorPanel.AutomaticCanvasSize = Enum.AutomaticSize.Y
	inspectorPanel.CanvasSize = UDim2.new(0, 0, 0, 0)
	wsPanels.Inspector = inspectorPanel
	Instance.new("UIListLayout", inspectorPanel).Padding = UDim.new(0, 2)
	local animPanel = Instance.new("ScrollingFrame", targetPanel)
	animPanel.Size = UDim2.new(1, 0, 1, -24)
	animPanel.Position = UDim2.fromOffset(0, 24)
	animPanel.BackgroundColor3 = self.Config.BG_WHITE
	animPanel.BorderSizePixel = 0
	animPanel.ScrollBarThickness = 5
	animPanel.AutomaticCanvasSize = Enum.AutomaticSize.Y
	animPanel.CanvasSize = UDim2.new(0, 0, 0, 0)
	wsPanels.Animations = animPanel
	Instance.new("UIListLayout", animPanel).Padding = UDim.new(0, 2)
	local watchPanel = Instance.new("ScrollingFrame", targetPanel)
	watchPanel.Size = UDim2.new(1, 0, 1, -24)
	watchPanel.Position = UDim2.fromOffset(0, 24)
	watchPanel.BackgroundColor3 = self.Config.BG_WHITE
	watchPanel.BorderSizePixel = 0
	watchPanel.ScrollBarThickness = 5
	watchPanel.AutomaticCanvasSize = Enum.AutomaticSize.Y
	watchPanel.CanvasSize = UDim2.new(0, 0, 0, 0)
	wsPanels.Watch = watchPanel
	Instance.new("UIListLayout", watchPanel).Padding = UDim.new(0, 2)
	local watchBar = Instance.new("Frame", watchPanel)
	watchBar.Size = UDim2.new(1, -8, 0, 28)
	watchBar.Position = UDim2.fromOffset(4, 4)
	watchBar.BackgroundColor3 = self.Config.BG_DARK
	watchBar.BorderSizePixel = 0
	local wa = self:_createButton(
		watchBar,
		"Watch Selection",
		UDim2.fromOffset(75, 20),
		UDim2.fromOffset(5, 4),
		function()
			local o = self.State.SelectedObject
			if o then
				local props = self:_objectPropertyList(o)
				if props[1] then
					self:AddWatch(o, props[1], false)
					self:RefreshWatchPanel()
				end
			end
		end
	)
	wa.TextSize = 7
	local wc = self:_createButton(watchBar, "Clear", UDim2.fromOffset(50, 20), UDim2.new(1, -55, 0, 4), function()
		self.State.Watches = {}
		self.State.ChangeLog = {}
		self:RefreshWatchPanel()
	end)
	wc.TextSize = 7
	local diffPanel = Instance.new("ScrollingFrame", targetPanel)
	diffPanel.Size = UDim2.new(1, 0, 1, -24)
	diffPanel.Position = UDim2.fromOffset(0, 24)
	diffPanel.BackgroundColor3 = self.Config.BG_WHITE
	diffPanel.BorderSizePixel = 0
	diffPanel.ScrollBarThickness = 5
	diffPanel.AutomaticCanvasSize = Enum.AutomaticSize.Y
	diffPanel.CanvasSize = UDim2.new(0, 0, 0, 0)
	wsPanels.Diff = diffPanel
	Instance.new("UIListLayout", diffPanel).Padding = UDim.new(0, 2)
	local diffBar = Instance.new("Frame", diffPanel)
	diffBar.Size = UDim2.new(1, -8, 0, 28)
	diffBar.Position = UDim2.fromOffset(4, 4)
	diffBar.BackgroundColor3 = self.Config.BG_DARK
	diffBar.BorderSizePixel = 0
	local ds = self:_createButton(diffBar, "Snapshot", UDim2.fromOffset(60, 20), UDim2.fromOffset(5, 4), function()
		if self.State.SelectedObject then
			self:TakeObjectSnapshot(self.State.SelectedObject)
			self.State.LastDiff = nil
			self:RefreshDiffPanel()
		end
	end)
	ds.TextSize = 7
	local dd = self:_createButton(diffBar, "Diff Now", UDim2.fromOffset(60, 20), UDim2.new(1, -65, 0, 4), function()
		if self.State.SelectedObject then
			self:DiffObjectSnapshot(self.State.LastSnapshot, self.State.SelectedObject)
			self:RefreshDiffPanel()
		end
	end)
	dd.TextSize = 7
	local bx = wstab("Experiment", 387)
	local experimentPanel = Instance.new("ScrollingFrame", targetPanel)
	experimentPanel.Size = UDim2.new(1, 0, 1, -24)
	experimentPanel.Position = UDim2.fromOffset(0, 24)
	experimentPanel.BackgroundColor3 = self.Config.BG_WHITE
	experimentPanel.BorderSizePixel = 0
	experimentPanel.ScrollBarThickness = 5
	experimentPanel.AutomaticCanvasSize = Enum.AutomaticSize.Y
	experimentPanel.CanvasSize = UDim2.new(0, 0, 0, 0)
	wsPanels.Experiment = experimentPanel
	Instance.new("UIListLayout", experimentPanel).Padding = UDim.new(0, 2)
	local experimentBar = Instance.new("Frame", experimentPanel)
	experimentBar.Size = UDim2.new(1, -8, 0, 54)
	experimentBar.Position = UDim2.fromOffset(4, 4)
	experimentBar.BackgroundColor3 = self.Config.BG_DARK
	experimentBar.BorderSizePixel = 0
	local undoBtn = self:_createButton(
		experimentBar,
		"Undo",
		UDim2.fromOffset(48, 20),
		UDim2.fromOffset(5, 4),
		function()
			local ok, msg = self:UndoExperiment()
			if not ok then
				self:_showNotification(msg, "warning")
			end
		end
	)
	undoBtn.TextSize = 8
	local redoBtn = self:_createButton(
		experimentBar,
		"Redo",
		UDim2.fromOffset(48, 20),
		UDim2.fromOffset(57, 4),
		function()
			local ok, msg = self:RedoExperiment()
			if not ok then
				self:_showNotification(msg, "warning")
			end
		end
	)
	redoBtn.TextSize = 8
	local cloneBtn = self:_createButton(
		experimentBar,
		"Clone",
		UDim2.fromOffset(48, 20),
		UDim2.fromOffset(109, 4),
		function()
			local ok, err = self:CloneExperimentTarget(self.State.SelectedObject)
			if not ok then
				self:_showNotification(err, "error")
			end
		end
	)
	cloneBtn.TextSize = 8
	local detachBtn = self:_createButton(
		experimentBar,
		"Detach",
		UDim2.fromOffset(48, 20),
		UDim2.fromOffset(161, 4),
		function()
			local target = self.State.SelectedObject
			if not target then
				self:_showNotification("Select an instance first", "warning")
				return
			end
			if self.State.PendingDetachTarget == target then
				self.State.PendingDetachTarget = nil
				local ok, err = self:DetachExperimentTarget(target, true)
				if not ok then
					self:_showNotification(err, "error")
				end
			else
				self.State.PendingDetachTarget = target
				self:_showNotification(
					"Click Detach again to confirm removing " .. target.Name .. " from its parent",
					"warning"
				)
			end
		end
	)
	detachBtn.TextSize = 8
	local markMoveBtn = self:_createButton(
		experimentBar,
		"Mark Move",
		UDim2.fromOffset(62, 20),
		UDim2.fromOffset(213, 4),
		function()
			local target = self.State.SelectedObject
			if not target then
				self:_showNotification("Select the instance to move first", "warning")
				return
			end
			self.State.PendingMoveTarget = target
			self:_showNotification(
				"Move target marked: " .. target.Name .. ". Select its new parent and click Move Here.",
				"success"
			)
		end
	)
	markMoveBtn.TextSize = 7
	local moveHereBtn = self:_createButton(
		experimentBar,
		"Move Here",
		UDim2.fromOffset(62, 20),
		UDim2.fromOffset(279, 4),
		function()
			local target = self.State.PendingMoveTarget
			local parent = self.State.SelectedObject
			if not target then
				self:_showNotification("Mark a move target first", "warning")
				return
			end
			local ok, err = self:ReparentExperimentTarget(target, parent)
			if ok then
				self.State.PendingMoveTarget = nil
			else
				self:_showNotification(err, "error")
			end
		end
	)
	moveHereBtn.TextSize = 7
	local exportExperimentBtn = self:_createButton(
		experimentBar,
		"Generate Script",
		UDim2.fromOffset(104, 20),
		UDim2.fromOffset(5, 29),
		function()
			self:ExportExperimentScript()
		end
	)
	exportExperimentBtn.TextSize = 7
	local experimentHelp = Instance.new("TextLabel", experimentPanel)
	experimentHelp.Size = UDim2.new(1, -10, 0, 34)
	experimentHelp.Position = UDim2.fromOffset(5, 60)
	experimentHelp.BackgroundTransparency = 1
	experimentHelp.Text =
		"Client-only experiments. Generate Script exports actions. LocalScript / ModuleScript source can be decompiled, edited as a draft, saved, and tested locally; original Source is not rewritten."
	experimentHelp.TextColor3 = self.Config.TEXT_GRAY
	experimentHelp.Font = Enum.Font.Gotham
	experimentHelp.TextSize = 8
	experimentHelp.TextWrapped = true
	experimentHelp.TextXAlignment = Enum.TextXAlignment.Left
	local nameBox = Instance.new("TextBox", experimentPanel)
	nameBox.Size = UDim2.new(1, -86, 0, 24)
	nameBox.Position = UDim2.fromOffset(5, 98)
	nameBox.BackgroundColor3 = self.Config.BG_DARK
	nameBox.BorderSizePixel = 0
	nameBox.TextColor3 = self.Config.TEXT_BLACK
	nameBox.PlaceholderColor3 = self.Config.TEXT_GRAY
	nameBox.PlaceholderText = "New instance name"
	nameBox.Text = ""
	nameBox.ClearTextOnFocus = false
	nameBox.Font = Enum.Font.Code
	nameBox.TextSize = 9
	local renameBtn = self:_createButton(
		experimentPanel,
		"Rename",
		UDim2.fromOffset(70, 22),
		UDim2.new(1, -75, 0, 99),
		function()
			local ok, err = self:RenameExperimentTarget(self.State.SelectedObject, nameBox.Text)
			if not ok then
				self:_showNotification(err, "error")
			end
		end
	)
	renameBtn.TextSize = 8
	local classBox = Instance.new("TextBox", experimentPanel)
	classBox.Size = UDim2.new(1, -86, 0, 24)
	classBox.Position = UDim2.fromOffset(5, 127)
	classBox.BackgroundColor3 = self.Config.BG_DARK
	classBox.BorderSizePixel = 0
	classBox.TextColor3 = self.Config.TEXT_BLACK
	classBox.PlaceholderColor3 = self.Config.TEXT_GRAY
	classBox.PlaceholderText = "Class (e.g. Folder, Part, Attachment)"
	classBox.Text = "Folder"
	classBox.ClearTextOnFocus = false
	classBox.Font = Enum.Font.Code
	classBox.TextSize = 9
	local createBtn = self:_createButton(
		experimentPanel,
		"Create Child",
		UDim2.fromOffset(70, 22),
		UDim2.new(1, -75, 0, 128),
		function()
			local ok, err = self:CreateExperimentChild(self.State.SelectedObject, classBox.Text, nameBox.Text)
			if not ok then
				self:_showNotification(err, "error")
			end
		end
	)
	createBtn.TextSize = 8
	local experimentHistory = Instance.new("ScrollingFrame", experimentPanel)
	experimentHistory.Size = UDim2.new(1, -8, 0, 220)
	experimentHistory.Position = UDim2.fromOffset(4, 157)
	experimentHistory.BackgroundColor3 = self.Config.BG_DARK
	experimentHistory.BorderSizePixel = 0
	experimentHistory.ScrollBarThickness = 4
	experimentHistory.AutomaticCanvasSize = Enum.AutomaticSize.Y
	experimentHistory.CanvasSize = UDim2.new(0, 0, 0, 0)
	Instance.new("UIListLayout", experimentHistory).Padding = UDim.new(0, 1)
	be.MouseButton1Click:Connect(function()
		wsswitch("Explorer")
	end)
	bi.MouseButton1Click:Connect(function()
		wsswitch("Inspector")
		self:RefreshDeepPanel()
	end)
	ba.MouseButton1Click:Connect(function()
		wsswitch("Animations")
		self:RefreshAnimationPanel()
	end)
	bw.MouseButton1Click:Connect(function()
		wsswitch("Watch")
		self:RefreshWatchPanel()
	end)
	bd.MouseButton1Click:Connect(function()
		wsswitch("Diff")
		self:RefreshDiffPanel()
	end)
	bx.MouseButton1Click:Connect(function()
		wsswitch("Experiment")
		self:RefreshExperimentPanel()
	end)
	wsswitch("Explorer")
	dataPanel = Instance.new("Frame", inspPanel)
	dataPanel.Size = UDim2.new(1, -8, 1, -100)
	dataPanel.Position = UDim2.fromOffset(4, 96)
	dataPanel.BackgroundColor3 = self.Config.BG_WHITE
	dataPanel.BorderSizePixel = 0
	dataPanel.Visible = false
	self:_createBorder(dataPanel, true)
	local dataToolbar = Instance.new("Frame", dataPanel)
	dataToolbar.Size = UDim2.new(1, 0, 0, 34)
	dataToolbar.BackgroundColor3 = self.Config.BG_DARK
	dataToolbar.BorderSizePixel = 0
	self:_createBorder(dataToolbar, true)
	local dataTitle = Instance.new("TextLabel", dataToolbar)
	dataTitle.Size = UDim2.new(1, -100, 0, 18)
	dataTitle.Position = UDim2.fromOffset(5, 1)
	dataTitle.BackgroundTransparency = 1
	dataTitle.Text = "Data Architecture / Client State"
	dataTitle.TextColor3 = self.Config.TEXT_BLACK
	dataTitle.Font = Enum.Font.GothamBold
	dataTitle.TextSize = 10
	dataTitle.TextXAlignment = Enum.TextXAlignment.Left
	local dataStatus = Instance.new("TextLabel", dataToolbar)
	dataStatus.Size = UDim2.new(1, -100, 0, 14)
	dataStatus.Position = UDim2.fromOffset(5, 18)
	dataStatus.BackgroundTransparency = 1
	dataStatus.Text = "Not scanned"
	dataStatus.TextColor3 = self.Config.TEXT_GRAY
	dataStatus.Font = Enum.Font.Gotham
	dataStatus.TextSize = 8
	dataStatus.TextXAlignment = Enum.TextXAlignment.Left
	local dataScanBtn = self:_createButton(
		dataToolbar,
		"↺ Scan",
		UDim2.fromOffset(58, 22),
		UDim2.new(1, -63, 0, 6),
		function()
			self:ScanDataWorkspace()
		end
	)
	dataScanBtn.TextSize = 8
	dataScanBtn.BackgroundColor3 = self.Config.ACCENT
	local dataInfo = Instance.new("TextLabel", dataPanel)
	dataInfo.Size = UDim2.new(1, -10, 0, 30)
	dataInfo.Position = UDim2.fromOffset(5, 38)
	dataInfo.BackgroundTransparency = 1
	dataInfo.Text =
		"Client-side only: services, visible data modules/remotes, and a bounded sample of live Lua tables. Server DataStore records are not exposed here."
	dataInfo.TextColor3 = self.Config.TEXT_GRAY
	dataInfo.Font = Enum.Font.Gotham
	dataInfo.TextSize = 8
	dataInfo.TextWrapped = true
	dataInfo.TextXAlignment = Enum.TextXAlignment.Left
	dataInfo.TextYAlignment = Enum.TextYAlignment.Top
	local dataScroll = Instance.new("ScrollingFrame", dataPanel)
	dataScroll.Size = UDim2.new(1, -8, 1, -74)
	dataScroll.Position = UDim2.fromOffset(4, 72)
	dataScroll.BackgroundColor3 = self.Config.BG_WHITE
	dataScroll.BorderSizePixel = 0
	dataScroll.ScrollBarThickness = 7
	dataScroll.ScrollBarImageColor3 = self.Config.ACCENT
	dataScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	dataScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	self:_createBorder(dataScroll, true)
	Instance.new("UIListLayout", dataScroll).Padding = UDim.new(0, 2)
	local patchPanel = Instance.new("Frame", content)
	patchPanel.Size = UDim2.new(0.1799, 0, 1, 0)
	patchPanel.Position = UDim2.new(0.8220, 0, 0, 0)
	patchPanel.BackgroundColor3 = self.Config.BG_PANEL
	patchPanel.BorderSizePixel = 0
	Instance.new("UICorner", patchPanel).CornerRadius = UDim.new(0, 6)
	self:_createBorder(patchPanel, false)
	local patchTitle = Instance.new("TextLabel", patchPanel)
	patchTitle.Size = UDim2.new(1, -4, 0, 18)
	patchTitle.Position = UDim2.fromOffset(2, 2)
	patchTitle.BackgroundColor3 = self.Config.BG_DARK
	patchTitle.BorderSizePixel = 0
	patchTitle.Text = "Active Patches"
	patchTitle.TextColor3 = self.Config.TEXT_BLACK
	patchTitle.Font = Enum.Font.GothamBold
	patchTitle.TextSize = 11
	patchTitle.TextXAlignment = Enum.TextXAlignment.Left
	local ptp = Instance.new("UIPadding", patchTitle)
	ptp.PaddingLeft = UDim.new(0, 4)
	self:_createBorder(patchTitle, true)
	local patchWorkbenchBtn = self:_createButton(
		patchTitle,
		"WORKBENCH",
		UDim2.fromOffset(66, 14),
		UDim2.new(1, -68, 0, 2),
		function()
			self:OpenPatchWorkbench()
		end
	)
	patchWorkbenchBtn.ZIndex = 20
	patchWorkbenchBtn.TextSize = 8
	patchWorkbenchBtn.BackgroundColor3 = self.Config.ACCENT
	local patchControls = Instance.new("Frame", patchPanel)
	patchControls.Size = UDim2.new(1, -8, 0, 26)
	patchControls.Position = UDim2.fromOffset(4, 22)
	patchControls.BackgroundColor3 = self.Config.BG_DARK
	patchControls.BorderSizePixel = 0
	self:_createBorder(patchControls, true)
	local selAllBtn = self:_createButton(
		patchControls,
		"Sel All",
		UDim2.fromOffset(48, 20),
		UDim2.fromOffset(2, 3),
		function()
			self:SelectAllPatches()
		end
	)
	selAllBtn.TextSize = 9
	selAllBtn.BackgroundColor3 = self.Config.ACCENT
	local remSelBtn = self:_createButton(
		patchControls,
		"Rem Sel",
		UDim2.fromOffset(48, 20),
		UDim2.fromOffset(53, 3),
		function()
			self:RemoveSelectedPatches()
		end
	)
	remSelBtn.TextSize = 9
	remSelBtn.BackgroundColor3 = Color3.fromRGB(200, 80, 80)
	local remAllBtn = self:_createButton(
		patchControls,
		"Rem All",
		UDim2.fromOffset(48, 20),
		UDim2.fromOffset(104, 3),
		function()
			self.State.SelectedPatches = {}
			for id in pairs(self.State.ActivePatches) do
				self:RemovePatch(id)
			end
		end
	)
	remAllBtn.TextSize = 9
	remAllBtn.BackgroundColor3 = Color3.fromRGB(160, 50, 50)
	local patchSelCount = Instance.new("TextLabel", patchControls)
	patchSelCount.Size = UDim2.new(1, -156, 1, 0)
	patchSelCount.Position = UDim2.fromOffset(156, 0)
	patchSelCount.BackgroundTransparency = 1
	patchSelCount.Text = ""
	patchSelCount.TextColor3 = self.Config.HIGHLIGHT
	patchSelCount.Font = Enum.Font.GothamBold
	patchSelCount.TextSize = 10
	patchSelCount.TextXAlignment = Enum.TextXAlignment.Left
	local patchControls2 = Instance.new("Frame", patchPanel)
	patchControls2.Size = UDim2.new(1, -8, 0, 22)
	patchControls2.Position = UDim2.fromOffset(4, 50)
	patchControls2.BackgroundColor3 = self.Config.BG_DARK
	patchControls2.BorderSizePixel = 0
	self:_createBorder(patchControls2, true)
	local expAllBtn = self:_createButton(
		patchControls2,
		"Export",
		UDim2.fromOffset(58, 16),
		UDim2.fromOffset(2, 3),
		function()
			self:ExportPatches(nil)
		end
	)
	expAllBtn.TextSize = 9
	expAllBtn.BackgroundColor3 = Color3.fromRGB(40, 140, 80)
	local expSelBtn = self:_createButton(
		patchControls2,
		"Sel",
		UDim2.fromOffset(48, 16),
		UDim2.fromOffset(62, 3),
		function()
			local ids = {}
			for id in pairs(self.State.SelectedPatches) do
				table.insert(ids, id)
			end
			self:ExportPatches(ids)
		end
	)
	expSelBtn.TextSize = 9
	expSelBtn.BackgroundColor3 = Color3.fromRGB(30, 100, 60)
	local rawLuaBtn = self:_createButton(
		patchControls2,
		"Raw Lua",
		UDim2.fromOffset(58, 16),
		UDim2.fromOffset(113, 3),
		function()
			local ids = nil
			if next(self.State.SelectedPatches) then
				ids = {}
				for id in pairs(self.State.SelectedPatches) do
					table.insert(ids, id)
				end
			end
			self:OpenPatchScriptBuilder(ids)
		end
	)
	rawLuaBtn.TextSize = 9
	rawLuaBtn.BackgroundColor3 = self.Config.ACCENT
	local projectBtn = self:_createButton(
		patchControls,
		"Project",
		UDim2.fromOffset(48, 20),
		UDim2.new(1, -50, 0, 3),
		function()
			local ids = nil
			if next(self.State.SelectedPatches) then
				ids = {}
				for id in pairs(self.State.SelectedPatches) do
					ids[#ids + 1] = id
				end
			end
			self:OpenPatchProjectBuilder(ids)
		end
	)
	projectBtn.TextSize = 8
	projectBtn.BackgroundColor3 = Color3.fromRGB(126, 35, 70)
	local patchCount = Instance.new("TextLabel", patchControls2)
	patchCount.Size = UDim2.new(1, -190, 1, 0)
	patchCount.Position = UDim2.fromOffset(186, 0)
	patchCount.BackgroundTransparency = 1
	patchCount.Text = "Patches: 0"
	patchCount.TextColor3 = self.Config.TEXT_BLACK
	patchCount.Font = Enum.Font.Gotham
	patchCount.TextSize = 10
	patchCount.TextXAlignment = Enum.TextXAlignment.Left
	local phdr = Instance.new("Frame", patchPanel)
	phdr.Size = UDim2.new(1, -8, 0, self.Config.ROW_HEIGHT)
	phdr.Position = UDim2.fromOffset(4, 74)
	phdr.BackgroundColor3 = self.Config.BG_DARK
	phdr.BorderSizePixel = 0
	self:_createBorder(phdr, true)
	local pHdrs = { "Sel", "Frz", "Key", "Value", "Del" }
	local pHW = { 0.09, 0.11, 0.35, 0.31, 0.14 }
	local pxp = 0
	for i, ph in ipairs(pHdrs) do
		local h = Instance.new("TextLabel", phdr)
		h.Size = UDim2.new(pHW[i], -2, 1, 0)
		h.Position = UDim2.new(pxp, 1, 0, 0)
		h.BackgroundTransparency = 1
		h.Text = ph
		h.TextColor3 = self.Config.TEXT_BLACK
		h.Font = Enum.Font.GothamBold
		h.TextSize = 11
		h.TextXAlignment = Enum.TextXAlignment.Left
		local hp = Instance.new("UIPadding", h)
		hp.PaddingLeft = UDim.new(0, 4)
		pxp = pxp + pHW[i]
	end
	local patchScroll = Instance.new("ScrollingFrame", patchPanel)
	patchScroll.Size = UDim2.new(1, -8, 1, -100)
	patchScroll.Position = UDim2.fromOffset(4, 98)
	patchScroll.BackgroundColor3 = self.Config.BG_WHITE
	patchScroll.BorderSizePixel = 0
	patchScroll.ScrollBarThickness = 4
	patchScroll.ScrollBarImageColor3 = self.Config.ACCENT
	patchScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	patchScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	self:_createBorder(patchScroll, true)
	local patchList = Instance.new("UIListLayout", patchScroll)
	patchList.Padding = UDim.new(0, 0)
	local tab = Instance.new("Frame", sg)
	tab.Name = "RestoreTab"
	tab.Size = UDim2.fromOffset(34, 34)
	tab.Position = UDim2.new(1, -48, 0, -34)
	tab.BackgroundColor3 = Color3.fromRGB(24, 24, 29)
	tab.BorderSizePixel = 0
	tab.Visible = false
	tab.ZIndex = 300
	Instance.new("UICorner", tab).CornerRadius = UDim.new(0, 7)
	self:_createBorder(tab, false)
	local accent = Instance.new("Frame", tab)
	accent.Size = UDim2.new(0, 3, 1, -12)
	accent.Position = UDim2.fromOffset(0, 6)
	accent.BackgroundColor3 = self.Config.ACCENT
	accent.BorderSizePixel = 0
	accent.ZIndex = 301
	Instance.new("UICorner", accent).CornerRadius = UDim.new(1, 0)
	local iconFrame = Instance.new("Frame", tab)
	iconFrame.Size = UDim2.fromOffset(18, 18)
	iconFrame.Position = UDim2.new(0.5, -9, 0.5, -9)
	iconFrame.BackgroundTransparency = 1
	iconFrame.ZIndex = 301
	for row = 0, 2 do
		for col = 0, 2 do
			local cell = Instance.new("Frame", iconFrame)
			cell.Size = UDim2.fromOffset(5, 5)
			cell.Position = UDim2.fromOffset(col * 6, row * 6)
			cell.BackgroundColor3 = row == 0 and self.Config.ACCENT or self.Config.BG_LIGHT
			cell.BorderSizePixel = 0
			cell.ZIndex = 302
		end
	end
	local tabBtn = Instance.new("TextButton", tab)
	tabBtn.Size = UDim2.new(1, 0, 1, 0)
	tabBtn.BackgroundTransparency = 1
	tabBtn.Text = ""
	tabBtn.AutoButtonColor = false
	tabBtn.ZIndex = 303
	tabBtn.MouseButton1Click:Connect(function()
		self:Restore()
	end)
	tabBtn.MouseEnter:Connect(function()
		TweenService:Create(tab, TweenInfo.new(0.1), { BackgroundColor3 = Color3.fromRGB(48, 48, 58) }):Play()
	end)
	tabBtn.MouseLeave:Connect(function()
		TweenService:Create(tab, TweenInfo.new(0.1), { BackgroundColor3 = Color3.fromRGB(24, 24, 29) }):Play()
	end)
	local tabDragging, tabDragStart, tabStartPos
	tabBtn.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then
			tabDragging = true
			tabDragStart = i.Position
			tabStartPos = tab.Position
		end
	end)
	UserInputService.InputChanged:Connect(function(i)
		if tabDragging and i.UserInputType == Enum.UserInputType.MouseMovement then
			local dy = i.Position.Y - tabDragStart.Y
			tab.Position =
				UDim2.new(tabStartPos.X.Scale, tabStartPos.X.Offset, tabStartPos.Y.Scale, tabStartPos.Y.Offset + dy)
		end
	end)
	UserInputService.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then
			tabDragging = false
		end
	end)
	local MIN_W, MIN_H = 600, 400
	local resizeGrip = Instance.new("Frame", main)
	resizeGrip.Name = "ResizeGrip"
	resizeGrip.Size = UDim2.fromOffset(14, 14)
	resizeGrip.Position = UDim2.new(1, -14, 1, -14)
	resizeGrip.BackgroundColor3 = self.Config.BORDER_DARK
	resizeGrip.BorderSizePixel = 0
	resizeGrip.ZIndex = 500
	for k = 1, 3 do
		local dot = Instance.new("Frame", resizeGrip)
		dot.Size = UDim2.fromOffset(2, 2)
		dot.Position = UDim2.fromOffset(3 + (k - 1) * 3, 14 - 3 - (k - 1) * 3)
		dot.BackgroundColor3 = self.Config.BORDER_DARK
		dot.BorderSizePixel = 0
		dot.ZIndex = 501
	end
	local resizing, resizeDragStart, resizeStartSize = false, nil, nil
	resizeGrip.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then
			resizing = true
			resizeDragStart = i.Position
			resizeStartSize = main.AbsoluteSize
		end
	end)
	UserInputService.InputChanged:Connect(function(i)
		if resizing and i.UserInputType == Enum.UserInputType.MouseMovement then
			local dx = i.Position.X - resizeDragStart.X
			local dy = i.Position.Y - resizeDragStart.Y
			local newW = math.max(MIN_W, resizeStartSize.X + dx)
			local newH = math.max(MIN_H, resizeStartSize.Y + dy)
			main.Size = UDim2.fromOffset(newW, newH)
		end
	end)
	UserInputService.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 then
			resizing = false
		end
	end)
	self.State.Watches = self.State.Watches or {}
	self.State.ChangeLog = self.State.ChangeLog or {}
	if not self.State._watchConnection then
		self.State._watchConnection = RunService.Heartbeat:Connect(function()
			self:_pollWatches()
		end)
	end
	self.State.UI = {
		ScreenGui = sg,
		Main = main,
		Content = content,
		TitleBar = titleBar,
		RestoreTab = tab,
		ModuleScroll = modScroll,
		InspectorScroll = inspScroll,
		PathLabel = pathLabel,
		PatchScroll = patchScroll,
		PatchCount = patchCount,
		PatchSelCount = patchSelCount,
		Minimized = false,
		ScriptViewerOutput = svOutput,
		ScriptViewerHighlight = svHighlight,
		ScriptViewerEditButton = svEditBtn,
		ScriptViewerRunDraftButton = svRunDraftBtn,
		ScriptViewerStopDraftButton = svStopDraftBtn,
		ScriptViewerSaveDraftButton = svSaveDraftBtn,
		ScriptViewerStatus = svStatusLbl,
		ScriptViewerName = svScriptNameLbl,
		ScriptViewerScroll = svScroll,
		GCScroll = gcScroll,
		GCStatus = gcStatus,
		LSPanel = lsPanel,
		LSClosureScroll = lsClosureScroll,
		LSConnScroll = lsConnScroll,
		LSClosureCount = lsClosureCount,
		LSConnCount = lsConnCount,
		LSTab = lsTabBtn,
		TargetPanel = targetPanel,
		TargetScroll = targetScroll,
		TargetPropertyScroll = targetPropertyScroll,
		TargetName = targetName,
		TargetTreeFilter = treeFilter,
		TargetTreeStatus = targetTreeStatus,
		TargetTab = targetTabBtn,
		DataPanel = dataPanel,
		DataTab = dataTabBtn,
		DataScroll = dataScroll,
		DataStatus = dataStatus,
		GUITab = guiTabBtn,
		EnvTab = envTabBtn,
		AnalysisTab = analysisTabBtn,
		GUIPanel = guiPanel,
		GUISearch = guiUI.Search,
		GUITreeScroll = guiUI.TreeScroll,
		GUIPropScroll = guiUI.PropScroll,
		GUISelectedLabel = guiUI.SelectedLabel,
		GUIStatus = guiUI.Status,
		TargetDeepScroll = inspectorPanel,
		TargetAnimScroll = animPanel,
		TargetWatchScroll = watchPanel,
		TargetDiffScroll = diffPanel,
		TargetExperimentScroll = experimentPanel,
		TargetExperimentHistory = experimentHistory,
		ScriptViewerGutter = svGutter,
		ScriptViewerWrapButton = svWrapBtn,
		ScriptViewerRefresh = refreshScriptViewerLayout,
		SVSwitchTab = svSwitchTab,
	}
	svSwitchTab("inspector")
	self:ScanModules()
	self:RefreshObjectPanel()
	self.State.GUIRoot = self.State.GUIRoot or self:_guiStudioFindRoots()[1]
	self.State.GUISelected = self.State.GUISelected or self.State.GUIRoot
	self:RefreshGUIStudio()
end
function TI:SVSetEditMode(enabled)
	local ui = self.State.UI
	if not ui or not ui.ScriptViewerOutput then
		return false
	end
	local target = self.State.ScriptEditorTarget or self.State.SelectedLocalScript or self.State.SelectedModule
	local valid = false
	pcall(function()
		valid = target and (target:IsA("LocalScript") or target:IsA("ModuleScript"))
	end)
	if not valid then
		self:_showNotification("Select and decompile a LocalScript or ModuleScript first", "warning")
		return false
	end
	if enabled then
		if self.State.ScriptDrafts[target] ~= nil then
			ui.ScriptViewerOutput.Text = self.State.ScriptDrafts[target]
		end
		ui.ScriptViewerOutput.TextEditable = true
		ui.ScriptViewerOutput.Active = true
		ui.ScriptViewerOutput.TextTransparency = 0
		ui.ScriptViewerOutput.TextColor3 = Color3.fromRGB(215, 215, 225)
		if ui.ScriptViewerHighlight then
			ui.ScriptViewerHighlight.Visible = false
		end
		self.State.ScriptEditorMode = true
		if ui.ScriptViewerEditButton then
			ui.ScriptViewerEditButton.Text = "View"
		end
		ui.ScriptViewerStatus.Text = "Editing draft · original source unchanged"
	else
		if self.State.ScriptEditorMode and self.State.ScriptEditorTarget then
			self.State.ScriptDrafts[self.State.ScriptEditorTarget] = ui.ScriptViewerOutput.Text
		end
		ui.ScriptViewerOutput.TextEditable = false
		ui.ScriptViewerOutput.Active = false
		ui.ScriptViewerOutput.TextTransparency = 1
		if ui.ScriptViewerHighlight then
			ui.ScriptViewerHighlight.Visible = true
		end
		self.State.ScriptEditorMode = false
		if ui.ScriptViewerEditButton then
			ui.ScriptViewerEditButton.Text = "Edit Draft"
		end
		if ui.ScriptViewerRefresh then
			ui.ScriptViewerRefresh()
		end
		ui.ScriptViewerStatus.Text = "Read-only view"
	end
	return true
end
function TI:SVSaveScriptDraft()
	local ui = self.State.UI
	local target = self.State.ScriptEditorTarget
	if not ui or not target then
		self:_showNotification("Decompile a LocalScript or ModuleScript first", "warning")
		return false
	end
	local valid = false
	pcall(function()
		valid = target:IsA("LocalScript") or target:IsA("ModuleScript")
	end)
	if not valid then
		self:_showNotification("Draft saving supports LocalScripts and ModuleScripts", "warning")
		return false
	end
	local source = ui.ScriptViewerOutput.Text or ""
	self.State.ScriptDrafts[target] = source
	if type(writefile) == "function" then
		local safeName = tostring(target.Name):gsub("[^%w_%-]", "_")
		local path = "overseer_" .. safeName .. "_" .. target.ClassName .. ".lua"
		local okWrite, err = pcall(writefile, path, source)
		if okWrite then
			ui.ScriptViewerStatus.Text = "Draft saved: " .. path
			self:_showNotification("Saved draft: " .. path, "success")
			return true
		end
		ui.ScriptViewerStatus.Text = "Draft kept in memory; file save failed"
		self:_showNotification("File save failed: " .. tostring(err), "warning")
		return false
	end
	if type(setclipboard) == "function" then
		local okCopy = pcall(setclipboard, source)
		if okCopy then
			ui.ScriptViewerStatus.Text = "Draft copied · writefile unavailable"
			self:_showNotification("Draft copied to clipboard", "success")
			return true
		end
	end
	self:_showNotification("Draft stored in this session; file and clipboard APIs unavailable", "warning")
	return true
end
function TI:SVStopLocalScriptDraft(restoreOriginal)
	local run = self.State.ActiveLocalScriptRun
	if not run then
		self:_showNotification("No edited LocalScript is running", "info")
		return false
	end
	if run.Thread then
		local threadAlive = true
		pcall(function()
			threadAlive = coroutine.status(run.Thread) ~= "dead"
		end)
		if threadAlive then
			if type(task.cancel) ~= "function" then
				self:_showNotification("task.cancel unavailable; edited thread was left running", "error")
				return false
			end
			local okCancel, cancelErr = pcall(task.cancel, run.Thread)
			if not okCancel then
				self:_showNotification("Could not stop edited thread: " .. tostring(cancelErr), "error")
				return false
			end
		end
	end
	self.State.ActiveLocalScriptRun = nil
	if restoreOriginal and run.Script then
		pcall(function()
			if run.Script.Parent then
				run.Script.Enabled = run.WasEnabled
			end
		end)
	end
	if self.State.UI and self.State.UI.ScriptViewerStatus then
		self.State.UI.ScriptViewerStatus.Text = restoreOriginal
				and "Edited thread stopped · original Enabled state restored; side effects may remain"
			or "Edited run stopped"
	end
	self:_showNotification(
		restoreOriginal
				and "Edited thread stopped; original Enabled state restored. Review Connections for leftover event handlers"
			or "Edited thread stopped",
		"success"
	)
	return true
end
function TI:SVRunScriptDraft()
	local ui = self.State.UI
	local target = self.State.ScriptEditorTarget
	if not ui or not target then
		self:_showNotification("Decompile a LocalScript or ModuleScript first", "warning")
		return false
	end
	local isLocal, isModule = false, false
	pcall(function()
		isLocal = target:IsA("LocalScript")
		isModule = target:IsA("ModuleScript")
	end)
	if not isLocal and not isModule then
		self:_showNotification("Run Draft supports LocalScripts and ModuleScripts only", "warning")
		return false
	end
	local source = ui.ScriptViewerOutput.Text or ""
	if source:match("^%s*$") then
		self:_showNotification("Draft is empty", "warning")
		return false
	end
	if type(loadstring) ~= "function" then
		self:_showNotification("loadstring is unavailable in this executor", "error")
		return false
	end
	if type(getsenv) ~= "function" then
		self:_showNotification("getsenv is unavailable; cannot safely use the script environment", "error")
		return false
	end
	local setEnv = setfenv or (debug and debug.setfenv)
	if type(setEnv) ~= "function" then
		self:_showNotification("setfenv is unavailable; cannot apply the script environment", "error")
		return false
	end
	local compileName = "@Overseer/" .. tostring(target.Name)
	local chunk, compileErr = loadstring(source, compileName)
	if not chunk then
		ui.ScriptViewerStatus.Text = "Compile error"
		self:_showNotification("Compile failed: " .. tostring(compileErr), "error")
		return false
	end
	local okEnv, scriptEnv = pcall(getsenv, target)
	if not okEnv or type(scriptEnv) ~= "table" then
		ui.ScriptViewerStatus.Text = "Script environment unavailable"
		self:_showNotification("Could not access the script environment: " .. tostring(scriptEnv), "error")
		return false
	end
	local okSet, setErr = pcall(setEnv, chunk, scriptEnv)
	if not okSet then
		self:_showNotification("Could not bind script environment: " .. tostring(setErr), "error")
		return false
	end
	self.State.ScriptDrafts[target] = source
	if isLocal then
		if self.State.PendingScriptRun ~= target then
			self.State.PendingScriptRun = target
			ui.ScriptViewerStatus.Text = "Confirm: click Run Draft again to disable the original locally"
			self:_showNotification(
				"Click Run Draft again to confirm replacing this LocalScript for this client session",
				"warning"
			)
			return false
		end
		self.State.PendingScriptRun = nil
		local prior = self.State.ActiveLocalScriptRun
		local wasEnabled
		if prior and prior.Script == target then
			wasEnabled = prior.WasEnabled
			self:SVStopLocalScriptDraft(false)
		else
			if prior then
				self:SVStopLocalScriptDraft(true)
			end
			local okEnabled, enabled = pcall(function()
				return target.Enabled
			end)
			if not okEnabled then
				self:_showNotification("Could not read LocalScript.Enabled", "error")
				return false
			end
			wasEnabled = enabled
		end
		local okDisable, disableErr = pcall(function()
			target.Enabled = false
		end)
		if not okDisable then
			self:_showNotification("Could not disable original LocalScript: " .. tostring(disableErr), "error")
			return false
		end
		local runRecord = { Script = target, WasEnabled = wasEnabled, Source = source, Thread = nil }
		self.State.ActiveLocalScriptRun = runRecord
		runRecord.Thread = task.spawn(function()
			local okRun, runErr = pcall(chunk)
			if self.State.ActiveLocalScriptRun == runRecord and self.State.UI and self.State.UI.ScriptViewerStatus then
				self.State.UI.ScriptViewerStatus.Text = okRun
						and "Edited LocalScript running · client only; spawned tasks/connections may outlive this thread"
					or ("Runtime error: " .. tostring(runErr))
				if not okRun then
					self:_showNotification("Edited LocalScript error: " .. tostring(runErr), "error")
				end
			end
		end)
		ui.ScriptViewerStatus.Text = "Starting edited LocalScript · original disabled locally"
		self:_showNotification(
			"Running edited LocalScript locally; review Connections for pre-existing handlers",
			"success"
		)
		return true
	end
	task.spawn(function()
		local okRun, result = pcall(chunk)
		if not okRun then
			if self.State.UI and self.State.UI.ScriptViewerStatus then
				self.State.UI.ScriptViewerStatus.Text = "Module draft error: " .. tostring(result)
			end
			self:_showNotification("Module draft error: " .. tostring(result), "error")
			return
		end
		if result == nil then
			result = { ["[Module]"] = target.Name, ["[Returns]"] = "nil" }
		elseif type(result) ~= "table" then
			result = { ["[Value]"] = result, ["[Type]"] = type(result) }
		end
		self.State._RootTable = result
		self.State.CurrentTable = result
		self.State.PathStack = {}
		self.State.VisitedTables = {}
		self.State.RootScriptPath = self:_executorPath(target)
		self.State.RootScriptName = target.Name
		self.State.RootScriptClass = target.ClassName
		self:RefreshInspector()
		if self.State.UI and self.State.UI.SVSwitchTab then
			self.State.UI.SVSwitchTab("inspector")
		end
		self:_showNotification("Module draft evaluated locally; require cache unchanged", "success")
	end)
	ui.ScriptViewerStatus.Text = "Evaluating ModuleScript draft..."
	return true
end
function TI:SVDecompile(scriptObj)
	local ui = self.State.UI
	if not ui then
		return
	end
	local ms = scriptObj or self.State.SelectedModule or self.State.SelectedLocalScript
	if not ms then
		local candidate = self.State.SelectedObject
		local ok, valid = pcall(function()
			return candidate
				and (candidate:IsA("ModuleScript") or candidate:IsA("LocalScript") or candidate:IsA("Script"))
		end)
		if ok and valid then
			ms = candidate
		end
	end
	if not ms then
		self:_showNotification("Select a Script, LocalScript, or ModuleScript", "warning")
		return
	end
	local validScript = false
	pcall(function()
		validScript = ms:IsA("ModuleScript") or ms:IsA("LocalScript") or ms:IsA("Script")
	end)
	if not validScript then
		ui.ScriptViewerOutput.Text = "-- Selected object is not a Script, LocalScript, or ModuleScript."
		ui.ScriptViewerStatus.Text = "Invalid target"
		return
	end
	if self.State.ScriptEditorMode then
		self:SVSetEditMode(false)
	end
	self.State.SelectedModule = ms
	self.State.ScriptEditorTarget = ms
	self.State.PendingScriptRun = nil
	if ms:IsA("LocalScript") then
		self.State.SelectedLocalScript = ms
	end
	if type(getscriptbytecode) ~= "function" then
		ui.ScriptViewerOutput.Text = "-- getscriptbytecode is not supported by this executor."
		ui.ScriptViewerStatus.Text = "Unsupported"
		return
	end
	ui.ScriptViewerOutput.Text = "-- Sending '" .. ms.Name .. "' to lua.expert ..."
	ui.ScriptViewerStatus.Text = "Requesting..."
	ui.ScriptViewerScroll.CanvasPosition = Vector2.new(0, 0)
	task.spawn(function()
		local t0 = os.clock()
		local ok, result = pcall(_apiDecompile, ms)
		local elapsed = math.floor((os.clock() - t0) * 1000)
		if not ok then
			ui.ScriptViewerOutput.Text = "-- API decompiler error:\n-- " .. tostring(result)
			ui.ScriptViewerStatus.Text = "Error"
			return
		end
		result = tostring(result or "")
		local MAX = 500000
		if #result > MAX then
			result = result:sub(1, MAX) .. "\n\n-- [Output truncated at " .. MAX .. " characters]"
		end
		self.State.ScriptOriginals[ms] = result
		if self.State.ScriptDrafts[ms] == nil then
			self.State.ScriptDrafts[ms] = result
		end
		if self.State.ScriptEditorTarget == ms then
			ui.ScriptViewerOutput.Text = self.State.ScriptDrafts[ms]
			ui.ScriptViewerStatus.Text = (select(2, self.State.ScriptDrafts[ms]:gsub("\n", "")) + 1)
				.. " lines · "
				.. elapsed
				.. "ms · draft editable"
			task.defer(function()
				if self.State.UI and self.State.UI.ScriptViewerRefresh then
					self.State.UI.ScriptViewerRefresh()
				end
			end)
			self:_showNotification("Decompiled: " .. ms.Name, "success")
		end
	end)
end
function TI:Open()
	self:CreateUI()
end
function TI:InspectTable(tbl, label)
	self:CreateUI()
	if type(tbl) ~= "table" then
		self:_showNotification("Not a table: " .. type(tbl), "error")
		return
	end
	self.State._RootTable = tbl
	self.State.CurrentTable = tbl
	self.State.PathStack = {}
	self.State.VisitedTables = {}
	self:RefreshInspector()
	if self.State.UI then
		self.State.UI.PathLabel.Text = label or "Custom Table"
	end
end
TI:Open()


--[[




 ________  ___      ___ _______   ________  ________  _______   _______   ________
|\   __  \|\  \    /  /|\  ___ \ |\   __  \|\   ____\|\  ___ \ |\  ___ \ |\   __  \
\ \  \|\  \ \  \  /  / | \   __/|\ \  \|\  \ \  \___|\ \   __/|\ \   __/|\ \  \|\  \
 \ \  \\\  \ \  \/  / / \ \  \_|/_\ \   _  _\ \_____  \ \  \_|/_\ \  \_|/_\ \   _  _\
  \ \  \\\  \ \    / /   \ \  \_|\ \ \  \\  \\|____|\  \ \  \_|\ \ \  \_|\ \ \  \\  \|
   \ \_______\ \__/ /     \ \_______\ \__\\ _\ ____\_\  \ \_______\ \_______\ \__\\ _\
    \|_______|\|__|/       \|_______|\|__|\|__|\_________\|_______|\|_______|\|__|\|__|
                                              \|_________|




]]
