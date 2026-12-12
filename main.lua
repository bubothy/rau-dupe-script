--[[
	Roll A Username - dupe probe
	Place 92988546226876

	What this does
	  1. Finds every RemoteEvent / UnreliableRemoteEvent / RemoteFunction on the client.
	  2. Hooks them and logs the calls you make, with arguments.
	  3. Ranks the remotes that could duplicate or grant items, and says why.
	  4. Runs one dupe method at a time, only when you press a Run button.
	  5. Writes a Dump you can copy and send back.

	Safety
	  Nothing runs at start. All toggles are off. Every test needs a recorded
	  call made by your own hand. A test never fires more than 25 times.

	Delta: paste the loader line, open the Hook tab, press "Scan and hook",
	then roll once by hand.
]]

-- ============================================================ services

local function svc(name)
	local ok, value = pcall(function() return game:GetService(name) end)
	if ok then return value end
	return nil
end

local Players = svc("Players")
local UIS = svc("UserInputService")
local TweenService = svc("TweenService")
local HttpService = svc("HttpService")
local TextService = svc("TextService")
local RunService = svc("RunService")
local ReplicatedStorage = svc("ReplicatedStorage")
local ReplicatedFirst = svc("ReplicatedFirst")

local LocalPlayer = nil
if Players then
	pcall(function() LocalPlayer = Players.LocalPlayer end)
end

local Task = {
	spawn = function(fn)
		if task and task.spawn then return task.spawn(fn) end
		local ok, err = pcall(fn)
		if not ok then print("[RAU] spawn error: " .. tostring(err)) end
	end,
	wait = function(seconds)
		if task and task.wait then return task.wait(seconds) end
	end,
	now = function()
		if os and os.clock then return os.clock() end
		return 0
	end,
}

local MAX_LOG = 300
local MAX_ATTEMPTS = 25

-- ============================================================ state

local State = {
	capture = false,
	hooked = false,
	remotes = {},
	remoteIndex = {},
	calls = {},
	callIndex = {},
	callsMade = 0,
	lastManualKey = nil,
	inventory = nil,
	results = {},
	notes = {},
	errors = 0,
	cfg = {
		replayCount = 3,
		replayDelay = 0.35,
		burstCount = 8,
	},
	methods = {
		{ id = "replay", title = "Replay the call N times", on = false },
		{ id = "burst", title = "Race: same call, many threads", on = false },
		{ id = "confirm", title = "Fire call, then confirmation twice", on = false },
		{ id = "invoke", title = "Invoke twice, compare replies", on = false },
		{ id = "ghost", title = "Local ghost item, then sync", on = false },
	},
}

local Core = {}
Core.state = State
Core.methods = State.methods
Core.VERSION = "1.0"

local LOG_ADD = nil

local function log(text, colour)
	pcall(function() print("[RAU] " .. tostring(text)) end)
	if LOG_ADD then pcall(LOG_ADD, tostring(text), colour) end
end

local function note(text)
	table.insert(State.notes, tostring(text))
	if #State.notes > 120 then table.remove(State.notes, 1) end
end

-- ============================================================ safe helpers

function Core.SafeCall(label, fn, ...)
	local args = table.pack(...)
	local packed = table.pack(pcall(fn, table.unpack(args, 1, args.n)))
	if not packed[1] then
		State.errors += 1
		local message = "error in " .. tostring(label) .. ": " .. tostring(packed[2])
		note(message)
		log(message, Color3 and Color3.fromRGB(255, 100, 110) or nil)
		return false, packed[2]
	end
	return true, packed[2], packed[3]
end

-- ============================================================ serialise

local function safeToString(value)
	local ok, text = pcall(tostring, value)
	if ok then return text end
	return "<unprintable>"
end
Core.safeToString = safeToString

-- Serialise any value. Pairs-safe, cycle-safe, depth limited, no userdata crash.
local function describe(value, depth, seen)
	depth = depth or 0
	seen = seen or {}

	if value == nil then return "nil" end
	local tv = type(value)

	if tv == "string" then
		if #value > 200 then
			return string.format("%q", string.sub(value, 1, 200)) .. ".."
		end
		return string.format("%q", value)
	end
	if tv == "number" or tv == "boolean" then return tostring(value) end
	if tv == "function" then return "<function>" end
	if tv == "thread" then return "<thread>" end

	local kind = tv
	if typeof then
		local ok, t = pcall(typeof, value)
		if ok and type(t) == "string" then kind = t end
	end

	if kind == "Instance" then
		local ok, path = pcall(function() return value:GetFullName() end)
		return "Instance(" .. tostring(ok and path or "?") .. ")"
	end
	if kind == "userdata" or kind == "buffer" then
		return "<" .. tostring(kind) .. ">"
	end
	if kind ~= "table" then
		return tostring(kind) .. "(" .. safeToString(value) .. ")"
	end

	if seen[value] then return "<cycle>" end
	if depth > 6 then return "<deep>" end
	seen[value] = true

	local keys = {}
	for k in pairs(value) do table.insert(keys, k) end
	table.sort(keys, function(a, b)
		return safeToString(a) < safeToString(b)
	end)

	local parts = {}
	for index, k in ipairs(keys) do
		if index > 50 then
			table.insert(parts, "...")
			break
		end
		local keyText
		if type(k) == "string" and string.match(k, "^[%a_][%w_]*$") then
			keyText = k
		else
			keyText = "[" .. describe(k, depth + 1, seen) .. "]"
		end
		table.insert(parts, keyText .. "=" .. describe(value[k], depth + 1, seen))
	end

	seen[value] = nil
	return "{" .. table.concat(parts, ", ") .. "}"
end
Core.describe = describe

-- ============================================================ discovery

local REMOTE_CLASSES = {
	RemoteEvent = "event",
	UnreliableRemoteEvent = "event",
	RemoteFunction = "function",
}

local function remoteKind(instance)
	if not typeof or typeof(instance) ~= "Instance" then return nil end
	local ok, kind = pcall(function() return REMOTE_CLASSES[instance.ClassName] end)
	if ok and kind then return kind end
	for class, mapped in pairs(REMOTE_CLASSES) do
		local okIsA, isA = pcall(function() return instance:IsA(class) end)
		if okIsA and isA then return mapped end
	end
	return nil
end

local function fullName(instance)
	local ok, path = pcall(function() return instance:GetFullName() end)
	if ok and type(path) == "string" then return path end
	return "?"
end

local function addContainer(list, seen, instance)
	if not instance then return end
	if typeof and typeof(instance) ~= "Instance" then return end
	if seen[instance] then return end
	seen[instance] = true
	table.insert(list, instance)
end

-- Builds the list of places we look for remotes. Nothing is hardcoded by name.
local function containers()
	local list, seen = {}, {}

	addContainer(list, seen, ReplicatedStorage)
	addContainer(list, seen, ReplicatedFirst)
	addContainer(list, seen, workspace)
	if LocalPlayer then
		addContainer(list, seen, LocalPlayer)
		pcall(function() addContainer(list, seen, LocalPlayer:FindFirstChild("PlayerGui")) end)
		pcall(function() addContainer(list, seen, LocalPlayer:FindFirstChild("PlayerScripts")) end)
	end

	-- Parents of scripts inside PlayerGui (GUI code often owns the remotes).
	if LocalPlayer then
		local ok, gui = pcall(function() return LocalPlayer:FindFirstChild("PlayerGui") end)
		if ok and gui then
			local okDesc, descendants = pcall(function() return gui:GetDescendants() end)
			if okDesc and type(descendants) == "table" then
				for _, item in ipairs(descendants) do
					local okClass, class = pcall(function() return item.ClassName end)
					if okClass and (class == "LocalScript" or class == "Script" or class == "ModuleScript") then
						local okParent, parent = pcall(function() return item.Parent end)
						if okParent and parent then
							addContainer(list, seen, parent)
							pcall(function() addContainer(list, seen, parent.Parent) end)
						end
					end
				end
			end
		end
	end

	-- Other replicated service containers that may hold remotes.
	for _, name in ipairs({ "StarterGui", "StarterPack", "StarterPlayer", "SoundService" }) do
		local ok, service = pcall(function() return game:GetService(name) end)
		if ok and service then addContainer(list, seen, service) end
	end
	return list
end
Core.containers = containers

function Core.scanRemotes()
	local found = {}
	local byPath = {}

	local function consider(instance)
		local kind = remoteKind(instance)
		if not kind then return end
		local path = fullName(instance)
		if byPath[path] then return end
		local entry = {
			obj = instance,
			path = path,
			name = safeToString(instance.Name),
			kind = kind,
		}
		byPath[path] = entry
		table.insert(found, entry)
	end

	for _, root in ipairs(containers()) do
		pcall(function() consider(root) end)
		local ok, descendants = pcall(function() return root:GetDescendants() end)
		if ok and type(descendants) == "table" then
			for _, item in ipairs(descendants) do
				pcall(consider, item)
			end
		end
	end

	table.sort(found, function(a, b) return a.path < b.path end)
	State.remotes = found
	State.remoteIndex = byPath
	log("Scan found " .. tostring(#found) .. " remotes.")
	return found
end

function Core.findRemote(path)
	local entry = State.remoteIndex[path]
	if entry and entry.obj then
		local ok, parent = pcall(function() return entry.obj.Parent end)
		if ok and parent then return entry.obj end
	end
	Core.scanRemotes()
	entry = State.remoteIndex[path]
	if entry then return entry.obj end
	return nil
end

-- ============================================================ recording

local function rateOf(entry)
	local times = entry.times
	if not times or #times < 2 then return 0 end
	local first, last = times[1], times[#times]
	if not first or not last or last <= first then return 0 end
	return (#times - 1) / (last - first)
end

-- recordCall(path, method, args, origin) - origin is "manual" or "script"
function Core.recordCall(path, method, args, origin)
	local argsTable = args or { n = 0 }
	local argsText = describe(argsTable)
	local key = tostring(path) .. "|" .. tostring(method) .. "|" .. argsText
	if #key > 3000 then key = string.sub(key, 1, 3000) end

	local now = Task.now()
	local entry = State.callIndex[key]

	if entry then
		entry.count += 1
		entry.lastT = now
		table.insert(entry.times, now)
		while #entry.times > 12 do table.remove(entry.times, 1) end
		entry.rate = rateOf(entry)
		if origin == "manual" then entry.manual = true end
		-- move to the end of the rolling log
		for index = #State.calls, 1, -1 do
			if State.calls[index] == entry then
				table.remove(State.calls, index)
				break
			end
		end
		table.insert(State.calls, entry)
	else
		entry = {
			key = key,
			path = tostring(path),
			method = tostring(method),
			argsText = argsText,
			raw = argsTable,
			count = 1,
			firstT = now,
			lastT = now,
			times = { now },
			rate = 0,
			manual = (origin == "manual"),
		}
		State.callIndex[key] = entry
		table.insert(State.calls, entry)
		while #State.calls > MAX_LOG do
			local dropped = table.remove(State.calls, 1)
			if dropped then State.callIndex[dropped.key] = nil end
		end
	end

	State.callsMade += 1
	if origin == "manual" then State.lastManualKey = key end
	return entry
end

local function recordFromHook(self, method, ...)
	if not State.capture then return end
	local okType, kind = pcall(function() return typeof(self) end)
	if not okType or kind ~= "Instance" then return end
	local mappedKind = remoteKind(self)
	if not mappedKind then return end
	if mappedKind == "event" and method ~= "FireServer" then return end
	if mappedKind == "function" and method ~= "InvokeServer" then return end
	local origin = ((State.scriptFire or 0) > 0) and "script" or "manual"
	Core.recordCall(fullName(self), method, table.pack(...), origin)
end

-- ============================================================ hooks

local Hook = {
	namecall = false,
	wrappers = 0,
	message = "not started",
	cloak = 0,
}

local function installNamecall()
	if Hook.namecall then return true end
	if type(hookmetamethod) ~= "function" then
		Hook.message = "hookmetamethod is missing in this executor"
		return false
	end
	local ok, err = pcall(function()
		local old
		old = hookmetamethod(game, "__namecall", function(self, ...)
			if State.capture and Hook.cloak == 0 then
				local okMethod, method = pcall(getnamecallmethod)
				if okMethod and (method == "FireServer" or method == "InvokeServer") then
					pcall(recordFromHook, self, method, ...)
				end
			end
			Hook.cloak = (Hook.cloak or 0) + 1
			local packed = table.pack(pcall(old, self, ...))
			Hook.cloak = Hook.cloak - 1
			if packed[1] then
				return table.unpack(packed, 2, packed.n)
			end
			error(packed[2], 0)
		end)
		Core.originalNamecall = old
	end)
	if ok then
		Hook.namecall = true
		Hook.message = "namecall hook on"
	else
		Hook.message = "namecall hook failed: " .. tostring(err)
	end
	return ok
end

local function installWrappers()
	if type(hookfunction) ~= "function" or type(clonefunction) ~= "function" then
		return 0, "hookfunction or clonefunction is missing"
	end
	local count = 0
	for _, entry in ipairs(State.remotes) do
		if entry.kind == "event" and not entry.wrapped then
			local ok = pcall(function()
				local remote = entry.obj
				local real = remote.FireServer
				if type(real) ~= "function" then return end
				local cloned = clonefunction(real)
				local wrapped = function(self, ...)
					if State.capture and (Hook.cloak or 0) == 0 then
						pcall(recordFromHook, self, "FireServer", ...)
					end
					return cloned(self, ...)
				end
				if type(newcclosure) == "function" then
					wrapped = newcclosure(wrapped)
				end
				hookfunction(real, wrapped)
				entry.wrapped = true
				count += 1
			end)
		end
	end
	Hook.wrappers += count
	return count, nil
end

function Core.installHooks()
	if State.hooked then
		return true, Hook.message
	end
	local ok = installNamecall()
	local wrapped, wrapError = installWrappers()
	State.hooked = ok
	if ok then
		Hook.message = "hooked (namecall" .. (wrapped > 0 and (" + " .. tostring(wrapped) .. " wrappers") or "") .. ")"
		log("Hooks on. " .. Hook.message)
	else
		log("Hook failed: " .. tostring(Hook.message))
		if wrapError then log("Wrapper note: " .. tostring(wrapError)) end
	end
	return ok, Hook.message
end

function Core.hookStatus()
	return State.hooked, Hook.message, Hook.wrappers
end

-- ============================================================ inventory sniff

local INV_WORDS = { "inv", "inventory", "item", "collect", "owned", "usernames", "names" }

local function hasWord(text, words)
	local lower = string.lower(tostring(text))
	for _, word in ipairs(words) do
		if string.find(lower, word, 1, true) then return true end
	end
	return false
end
Core.hasWord = hasWord

local function looksLikeItemList(value)
	if type(value) ~= "table" then return false end
	for _ in pairs(value) do return true end
	return false
end

function Core.sniffInventory(force)
	if State.inventory and not force then return State.inventory end

	-- 1) Player attributes.
	if LocalPlayer then
		local ok, attrs = pcall(function() return LocalPlayer:GetAttributes() end)
		if ok and type(attrs) == "table" then
			for name, value in pairs(attrs) do
				if hasWord(name, INV_WORDS) and looksLikeItemList(value) then
					State.inventory = {
						source = "player attribute " .. tostring(name),
						kind = "attribute",
						table = attrs,
						key = name,
						value = value,
					}
					return State.inventory
				end
			end
		end
	end

	-- 2) Module scripts with an inventory-like name.
	local roots = {}
	if ReplicatedStorage then table.insert(roots, ReplicatedStorage) end
	if LocalPlayer then
		pcall(function()
			local gui = LocalPlayer:FindFirstChild("PlayerGui")
			if gui then table.insert(roots, gui) end
		end)
	end
	for _, root in ipairs(roots) do
		local ok, descendants = pcall(function() return root:GetDescendants() end)
		if ok and type(descendants) == "table" then
			for _, item in ipairs(descendants) do
				local okClass, class = pcall(function() return item.ClassName end)
				if okClass and class == "ModuleScript" and hasWord(item.Name, INV_WORDS) then
					local okRequire, module = pcall(require, item)
					if okRequire and looksLikeItemList(module) then
						State.inventory = {
							source = "module " .. fullName(item),
							kind = "table",
							table = module,
						}
						return State.inventory
					end
				end
			end
		end
	end

	-- 3) Player children tables are not possible, so stop here.
	State.inventory = { source = "not found", kind = "none" }
	return State.inventory
end

function Core.inventoryCount()
	local inventory = Core.sniffInventory()
	if not inventory or not inventory.table then return nil end
	if inventory.kind == "attribute" then
		local value = inventory.value
		if type(value) == "table" then
			local count = 0
			for _ in pairs(value) do count += 1 end
			return count
		end
		if type(value) == "number" then return value end
		return nil
	end
	local count = 0
	for _ in pairs(inventory.table) do count += 1 end
	return count
end

function Core.inventoryText()
	local inventory = Core.sniffInventory()
	if not inventory or inventory.kind == "none" then return "inventory: not found on this client" end
	return "inventory: " .. tostring(inventory.source) .. " | " ..
		describe(inventory.table, 0) .. ""
end

-- ============================================================ candidate ranking

local NAME_RULES = {
	{ words = { "dupe", "duplicate", "dup" }, score = 7, why = "name talks about duplicates" },
	{ words = { "claim" }, score = 6, why = "claim usually grants an item" },
	{ words = { "roll", "spin" }, score = 6, why = "roll or spin creates a result" },
	{ words = { "reward", "redeem", "bonus" }, score = 5, why = "reward grants an item" },
	{ words = { "buy", "sell", "trade", "gift", "deposit", "withdraw", "bank", "stash" }, score = 4, why = "moves value between places" },
	{ words = { "open", "drop", "collect", "equip", "use", "place" }, score = 3, why = "item action remote" },
	{ words = { "stack", "combine", "merge", "split", "move" }, score = 3, why = "stacks or splits items" },
	{ words = { "inv", "inventory", "items", "storage" }, score = 3, why = "inventory remote" },
	{ words = { "confirm", "accept", "select", "save", "sync", "update", "refresh" }, score = 1, why = "confirmation or sync helper" },
}
Core.NAME_RULES = NAME_RULES

local function nameScore(entry)
	local score, reasons = 0, {}
	for _, rule in ipairs(NAME_RULES) do
		if hasWord(entry.name, rule.words) then
			score += rule.score
			table.insert(reasons, rule.why)
		end
	end
	return score, reasons
end

function Core.rankCandidates()
	local ranked = {}
	for _, remote in ipairs(State.remotes) do
		local score, reasons = nameScore(remote)
		local calls = 0
		local bestCall = nil
		for _, call in ipairs(State.calls) do
			if call.path == remote.path then
				calls += call.count
				if not bestCall or call.count > bestCall.count then bestCall = call end
			end
		end

		if calls > 0 then
			score += math.min(calls, 5)
			table.insert(reasons, tostring(calls) .. " recorded call(s)")
		end
		if remote.kind == "function" then
			score += 2
			table.insert(reasons, "RemoteFunction returns server data")
		end
		if bestCall then
			local argCount = bestCall.raw and bestCall.raw.n or 0
			if argCount > 0 and argCount <= 3 then
				score += 1
				table.insert(reasons, tostring(argCount) .. " argument(s)")
			end
			if bestCall.rate and bestCall.rate > 1 then
				score += 1
				table.insert(reasons, "fast repeats")
			end
		end
		if score > 0 then
			table.insert(ranked, {
				path = remote.path,
				name = remote.name,
				kind = remote.kind,
				score = score,
				reasons = reasons,
				calls = calls,
			})
		end
	end

	table.sort(ranked, function(a, b)
		if a.score == b.score then return a.path < b.path end
		return a.score > b.score
	end)
	return ranked
end

function Core.rankText()
	local ranked = Core.rankCandidates()
	if #ranked == 0 then return "no candidate yet. Scan the remotes and roll once by hand." end
	local lines = {}
	for index = 1, math.min(#ranked, 8) do
		local item = ranked[index]
		table.insert(lines, tostring(index) .. ". " .. item.path .. " (" .. item.kind ..
			", score " .. tostring(item.score) .. ")\n   because " .. table.concat(item.reasons, ", "))
	end
	return table.concat(lines, "\n")
end

-- ============================================================ firing

local function invokeOnce(remote, method, args)
	local n = (args and args.n) or (args and #args) or 0
	State.scriptFire = (State.scriptFire or 0) + 1
	local ok, err = pcall(function()
		if method == "InvokeServer" then
			return remote:InvokeServer(table.unpack(args, 1, n))
		end
		return remote:FireServer(table.unpack(args, 1, n))
	end)
	State.scriptFire = State.scriptFire - 1
	if ok then return true, err end
	return false, err
end
Core.invokeOnce = invokeOnce

function Core.fireEntry(entry, method, extraArgs)
	local remote = Core.findRemote(entry.path)
	if not remote then return false, "remote is gone" end
	local ok = false
	local err = nil
	pcall(function()
		ok, err = invokeOnce(remote, method or entry.method, extraArgs or entry.raw)
	end)
	return ok, err
end
Core.fireRecorded = Core.fireEntry

local function findManualCall()
	if State.lastManualKey and State.callIndex[State.lastManualKey] then
		return State.callIndex[State.lastManualKey]
	end
	for index = #State.calls, 1, -1 do
		if State.calls[index].manual then return State.calls[index] end
	end
	return nil
end
Core.findManualCall = findManualCall

-- Picks the best remote for a test: highest ranked one that has a manual call.
function Core.pickTarget()
	local ranked = Core.rankCandidates()
	for _, item in ipairs(ranked) do
		for index = #State.calls, 1, -1 do
			local call = State.calls[index]
			if call.path == item.path and call.manual then
				return call, item
			end
		end
	end
	-- No ranked remote has a manual call; fall back to the newest manual call.
	local manual = findManualCall()
	if manual then return manual, nil end
	return nil, nil
end

local function confirmTarget(primary)
	local best, bestScore, bestCalls = nil, 0, -1
	for _, remote in ipairs(State.remotes) do
		if remote.path ~= primary.path and remote.kind == "event" then
			local score = 0
			if hasWord(remote.name, { "confirm", "accept", "apply", "select" }) then
				score += 5
			end
			if hasWord(remote.name, { "equip", "place", "drop" }) then
				score += 3
			end
			if hasWord(remote.name, { "claim" }) then
				score += 2
			end
			if hasWord(remote.name, { "save", "sync", "update", "refresh" }) then
				score += 2
			end
			local calls = 0
			for _, call in ipairs(State.calls) do
				if call.path == remote.path then calls += call.count end
			end
			score += math.min(calls, 2)
			if score > bestScore or (score == bestScore and calls > bestCalls) then
				bestScore = score
				bestCalls = calls
				best = remote
			end
		end
	end
	if bestScore >= 2 then return best end
	return nil
end
Core.confirmTarget = confirmTarget

-- ============================================================ results

local function makeResult(id, title, verdict, detail, attempts)
	return {
		id = id,
		title = title,
		verdict = verdict or "cannot tell",
		detail = tostring(detail or ""),
		attempts = attempts or 0,
		at = os.date and os.date("%H:%M:%S") or "?",
	}
end

local function storeResult(result)
	for index = #State.results, 1, -1 do
		if State.results[index].id == result.id then
			table.remove(State.results, index)
		end
	end
	table.insert(State.results, result)
	log(result.title .. ": " .. result.verdict .. " (" .. result.detail .. ")")
	return result
end

local function verdictFromCounts(before, after)
	if before == nil or after == nil then return "cannot tell", "no client inventory to compare" end
	if after > before then
		return "count went up", "inventory count " .. tostring(before) .. " -> " .. tostring(after)
	end
	if after < before then
		return "server rejected", "inventory count " .. tostring(before) .. " -> " .. tostring(after) .. " (server corrected it)"
	end
	return "cannot tell", "inventory count stayed at " .. tostring(before)
end

-- ============================================================ tests

local function testReplay(manual)
	local attempts = math.clamp(State.cfg.replayCount or 3, 1, MAX_ATTEMPTS)
	local before = Core.inventoryCount()
	local okCount, failure = 0, nil
	for _ = 1, attempts do
		local ok, err = Core.fireEntry(manual)
		if ok then okCount += 1 else failure = err end
		Task.wait(State.cfg.replayDelay or 0.35)
	end
	Task.wait(1)
	local after = Core.inventoryCount()
	local verdict, detail = verdictFromCounts(before, after)
	detail = tostring(okCount) .. " of " .. tostring(attempts) .. " replays sent; " .. detail
	if okCount == 0 then
		verdict = "cannot tell"
		detail = "every replay failed: " .. tostring(failure)
	end
	return makeResult("replay", "Replay the call " .. tostring(attempts) .. " times", verdict, detail, okCount)
end

local function testBurst(manual)
	local attempts = math.clamp(State.cfg.burstCount or 8, 2, MAX_ATTEMPTS)
	local threads = math.min(4, attempts)
	local before = Core.inventoryCount()
	local sent = 0

	local function blast(count)
		return function()
			for _ = 1, count do
				local ok = Core.fireEntry(manual)
				if ok then sent += 1 end
			end
		end
	end

	-- Split the sends between the threads, so the total never passes MAX_ATTEMPTS.
	local base = math.floor(attempts / threads)
	local extra = attempts % threads
	for index = 1, threads do
		local count = base + (index <= extra and 1 or 0)
		Task.spawn(blast(count))
	end
	Task.wait(1)
	local after = Core.inventoryCount()
	local verdict, detail = verdictFromCounts(before, after)
	detail = tostring(sent) .. " sends in " .. tostring(threads) .. " thread(s) with no delay; " .. detail
	if sent == 0 then verdict, detail = "cannot tell", "no send went out" end
	return makeResult("burst", "Race test in " .. tostring(threads) .. " thread(s)", verdict, detail, sent)
end

local function testConfirm(manual)
	local secondary = confirmTarget(manual)
	if not secondary then
		return makeResult("confirm", "Call, then confirmation twice", "cannot tell",
			"no confirmation or placement remote found next to " .. tostring(manual.path), 0)
	end
	local secondaryObj = Core.findRemote(secondary.path)
	if not secondaryObj then
		return makeResult("confirm", "Call, then confirmation twice", "cannot tell",
			"confirmation remote is gone: " .. tostring(secondary.path), 0)
	end

	-- Use the arguments the game sent for that remote if we saw them, else the primary ones.
	local secondaryArgs = { n = 0 }
	for index = #State.calls, 1, -1 do
		local call = State.calls[index]
		if call.path == secondary.path and call.method == "FireServer" then
			secondaryArgs = call.raw
			break
		end
	end
	if (secondaryArgs.n or 0) == 0 then secondaryArgs = manual.raw end

	local before = Core.inventoryCount()
	local sent = 0
	if Core.fireEntry(manual) then sent += 1 end
	Task.wait(0.15)
	for _ = 1, 2 do
		if invokeOnce(secondaryObj, "FireServer", secondaryArgs) then sent += 1 end
	end
	Task.wait(1)
	local after = Core.inventoryCount()
	local verdict, detail = verdictFromCounts(before, after)
	detail = "fired " .. tostring(manual.path) .. " once, then " .. tostring(secondary.path) ..
		" twice; " .. tostring(sent) .. " send(s); " .. detail
	return makeResult("confirm", "Call, then confirmation twice", verdict, detail, sent)
end

local function tableSignature(value, depth)
	depth = depth or 0
	if depth > 4 then return "..." end
	if type(value) ~= "table" then return describe(value, depth) end
	local keys = {}
	for key in pairs(value) do table.insert(keys, key) end
	table.sort(keys, function(a, b) return safeToString(a) < safeToString(b) end)
	local parts = {}
	for index, key in ipairs(keys) do
		if index > 30 then table.insert(parts, "...") break end
		table.insert(parts, safeToString(key) .. "=" .. tableSignature(value[key], depth + 1))
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

local function testInvoke(manual)
	local remote = Core.findRemote(manual.path)
	if not remote then
		return makeResult("invoke", "Invoke twice, compare replies", "cannot tell", "remote is gone", 0)
	end
	local okType, class = pcall(function() return remote.ClassName end)
	if not okType or class ~= "RemoteFunction" then
		return makeResult("invoke", "Invoke twice, compare replies", "cannot tell",
			tostring(manual.path) .. " is a " .. tostring(class) .. ", not a RemoteFunction", 0)
	end

	local before = Core.inventoryCount()
	local okFirst, a = invokeOnce(remote, "InvokeServer", manual.raw)
	Task.wait(0.3)
	local okSecond, b = invokeOnce(remote, "InvokeServer", manual.raw)
	Task.wait(0.5)
	if not okFirst or not okSecond then
		return makeResult("invoke", "Invoke twice, compare replies", "cannot tell",
			"invoke failed: " .. tostring(a or b), 2)
	end

	local after = Core.inventoryCount()
	local verdict, detail = verdictFromCounts(before, after)
	local same = tableSignature(a) == tableSignature(b)
	local bothTables = type(a) == "table" and type(b) == "table"
	detail = "reply 1 = " .. string.sub(describe(a, 0), 1, 200) .. " | reply 2 = " ..
		string.sub(describe(b, 0), 1, 200) .. " | " .. detail
	if same and bothTables then
		detail = detail .. " | the two replies are identical, so the server gave the same result twice"
	end
	return makeResult("invoke", "Invoke twice, compare replies", verdict, detail, 2)
end

local function testGhost(manual)
	local inventory = Core.sniffInventory(true)
	if not inventory or inventory.kind == "none" or not inventory.table then
		return makeResult("ghost", "Local ghost item, then sync", "cannot tell",
			"no client inventory table found, so a ghost clone is impossible", 0)
	end

	local target = inventory.table
	local key = (inventory.kind == "attribute") and inventory.key or nil
	if key then
		local value = target[key]
		if type(value) ~= "table" then
			return makeResult("ghost", "Local ghost item, then sync", "cannot tell",
				"inventory attribute " .. tostring(key) .. " is not a table", 0)
		end
		target = value
	end

	local firstKey, firstValue = nil, nil
	for k, v in pairs(target) do
		firstKey, firstValue = k, v
		break
	end
	if firstValue == nil then
		return makeResult("ghost", "Local ghost item, then sync", "cannot tell", "the inventory table is empty", 0)
	end

	local newKey
	if type(firstKey) == "number" then
		newKey = (#target) + 1
	else
		newKey = tostring(firstKey) .. "_ghost"
	end
	while target[newKey] ~= nil do
		newKey = safeToString(newKey) .. "_"
	end

	local before = Core.inventoryCount()
	local wrote = pcall(function() target[newKey] = firstValue end)
	if not wrote then
		return makeResult("ghost", "Local ghost item, then sync", "cannot tell",
			"the inventory table is read only", 0)
	end

	local syncRemote = nil
	for _, remote in ipairs(State.remotes) do
		if remote.path ~= manual.path and hasWord(remote.name, { "save", "sync", "update", "refresh", "request" }) then
			syncRemote = remote
			break
		end
	end
	if not syncRemote then
		pcall(function() target[newKey] = nil end)
		return makeResult("ghost", "Local ghost item, then sync", "cannot tell",
			"ghost written to the local table, but no save or sync remote exists to send it", 0)
	end

	local syncObj = Core.findRemote(syncRemote.path)
	local sent = 0
	if syncObj and invokeOnce(syncObj, "FireServer", { n = 0 }) then sent = 1 end
	Task.wait(1.2)

	local after = Core.inventoryCount()
	local stillThere = false
	pcall(function() stillThere = target[newKey] ~= nil end)
	pcall(function() target[newKey] = nil end)

	if sent == 0 then
		return makeResult("ghost", "Local ghost item, then sync", "cannot tell",
			"the sync remote did not accept the send", 0)
	end
	if not stillThere then
		return makeResult("ghost", "Local ghost item, then sync", "server rejected",
			"the server overwrote the client table and the clone was removed", sent)
	end
	return makeResult("ghost", "Local ghost item, then sync", "cannot tell",
		"the clone stayed in this phone's table only; the server did not confirm it (count " ..
		tostring(before) .. " -> " .. tostring(after) .. ")", sent)
end

local TESTERS = {
	replay = testReplay,
	burst = testBurst,
	confirm = testConfirm,
	invoke = testInvoke,
	ghost = testGhost,
}

function Core.isMethodOn(id)
	for _, method in ipairs(State.methods) do
		if method.id == id then return method.on end
	end
	return false
end

function Core.setMethod(id, on)
	for _, method in ipairs(State.methods) do
		if method.id == id then method.on = on end
	end
end

function Core.runTest(id)
	local tester = TESTERS[id]
	if not tester then
		return makeResult(tostring(id), tostring(id), "cannot tell", "unknown test", 0)
	end
	if not Core.isMethodOn(id) then
		State.errors += 1
		log("Test " .. tostring(id) .. " is off. Turn the toggle on first.")
		return nil
	end
	local manual = Core.findManualCall()
	if not manual then
		return storeResult(makeResult(id, id, "cannot tell",
			"no call recorded. Do the action by hand once with capture on.", 0))
	end
	local ok, result = pcall(tester, manual)
	if not ok then
		return storeResult(makeResult(id, tostring(id), "cannot tell", "test error: " .. tostring(result), 0))
	end
	return storeResult(result)
end

-- ============================================================ dump

function Core.buildDump()
	local lines = {}
	local function add(text) table.insert(lines, tostring(text)) end

	add("RAU dupe dump | place " .. tostring(game and game.PlaceId or "?") ..
		" | script " .. Core.VERSION ..
		" | " .. (os.date and os.date("%Y-%m-%d %H:%M:%S") or "?"))
	add("hook: " .. tostring(Hook.message) .. " | capture: " .. tostring(State.capture))
	add("")

	add("== remotes (" .. tostring(#State.remotes) .. ") ==")
	for _, remote in ipairs(State.remotes) do
		add((remote.kind == "function" and "RemoteFunction " or "RemoteEvent ") .. remote.path)
	end
	add("")

	add("== ranked dupe candidates ==")
	local ranked = Core.rankCandidates()
	if #ranked == 0 then
		add("none. Scan the remotes and do one action by hand.")
	else
		for index, item in ipairs(ranked) do
			add(tostring(index) .. ". " .. item.path .. " (" .. item.kind .. ", score " .. tostring(item.score) .. ")")
			add("   " .. table.concat(item.reasons, ", "))
		end
	end
	add("")

	add("== captured calls (" .. tostring(#State.calls) .. " of last " .. tostring(MAX_LOG) .. ") ==")
	for _, call in ipairs(State.calls) do
		add((call.manual and "[manual] " or "[script] ") .. call.path .. " " .. call.method ..
			" count=" .. tostring(call.count) ..
			" rate=" .. string.format("%.2f", call.rate or 0) .. "/s")
		add("   args=" .. call.argsText)
	end
	add("")

	add("== inventory ==")
	add(Core.inventoryText())
	add("")

	add("== test results ==")
	if #State.results == 0 then
		add("no test has run yet.")
	else
		for _, result in ipairs(State.results) do
			add(tostring(result.id) .. ": " .. result.verdict .. " | sent " .. tostring(result.attempts) .. " | " .. result.detail)
		end
	end
	add("")

	add("== notes ==")
	for _, item in ipairs(State.notes) do add(item) end

	return table.concat(lines, "\n")
end

-- ============================================================ UI

local COL = {
	bg = Color3.fromRGB(13, 13, 17),
	panel = Color3.fromRGB(22, 22, 29),
	panel2 = Color3.fromRGB(31, 31, 40),
	line = Color3.fromRGB(42, 42, 55),
	text = Color3.fromRGB(236, 236, 244),
	dim = Color3.fromRGB(144, 144, 160),
	accent = Color3.fromRGB(123, 97, 255),
	ok = Color3.fromRGB(90, 220, 150),
	warn = Color3.fromRGB(255, 196, 90),
	bad = Color3.fromRGB(255, 100, 110),
}

local ui = {}
local W, H = 418, 318

local function mk(class, props, parent)
	local inst = Instance.new(class)
	if props then
		for key, value in pairs(props) do
			pcall(function() inst[key] = value end)
		end
	end
	if parent then inst.Parent = parent end
	return inst
end

local function corner(parent, radius)
	return mk("UICorner", { CornerRadius = UDim.new(0, radius or 8) }, parent)
end

local function stroke(parent, colour)
	return mk("UIStroke", { Color = colour or COL.line, Thickness = 1 }, parent)
end

local function label(parent, text, props)
	local base = {
		Text = tostring(text),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = COL.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		BackgroundTransparency = 1,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}
	for key, value in pairs(props or {}) do base[key] = value end
	return mk("TextLabel", base, parent)
end

local function button(parent, text, props, onClick)
	local base = {
		Text = tostring(text),
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = COL.text,
		BackgroundColor3 = COL.panel2,
		BorderSizePixel = 0,
		AutoButtonColor = false,
	}
	for key, value in pairs(props or {}) do base[key] = value end
	local btn = mk("TextButton", base, parent)
	corner(btn, 7)
	pcall(function() btn.MouseButton1Click:Connect(onClick) end)
	return btn
end

local function pill(parent, getter, setter)
	local track = mk("Frame", {
		Size = UDim2.fromOffset(36, 18),
		Position = UDim2.new(1, -44, 0, 8),
		BackgroundColor3 = COL.line,
		BorderSizePixel = 0,
	}, parent)
	corner(track, 9)
	local knob = mk("Frame", {
		Size = UDim2.fromOffset(14, 14),
		Position = UDim2.fromOffset(2, 2),
		BackgroundColor3 = COL.text,
		BorderSizePixel = 0,
	}, track)
	corner(knob, 7)

	local function paint()
		local on = getter()
		track.BackgroundColor3 = on and COL.accent or COL.line
		pcall(function()
			if TweenService then
				TweenService:Create(knob, TweenInfo.new(0.12), {
					Position = on and UDim2.fromOffset(18, 2) or UDim2.fromOffset(2, 2),
				}):Play()
			else
				knob.Position = on and UDim2.fromOffset(18, 2) or UDim2.fromOffset(2, 2)
			end
		end)
	end

	local click = mk("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
	}, track)
	pcall(function() click.MouseButton1Click:Connect(function()
		setter(not getter())
		paint()
	end) end)
	paint()
	return track, paint
end

local function methodRow(parent, y, method, onRun)
	local row = mk("Frame", {
		Size = UDim2.new(1, 0, 0, 36),
		Position = UDim2.fromOffset(0, y),
		BackgroundColor3 = COL.panel,
		BorderSizePixel = 0,
	}, parent)
	corner(row, 8)
	label(row, method.title, {
		Position = UDim2.fromOffset(10, 9),
		Size = UDim2.new(1, -150, 0, 18),
		Font = Enum.Font.GothamMedium,
	})
	button(row, "Run", {
		Size = UDim2.fromOffset(56, 22),
		Position = UDim2.new(1, -106, 0, 7),
		BackgroundColor3 = COL.accent,
	}, onRun)
	pill(row, function() return method.on end, function(value) method.on = value end)
	return row
end

local function scrollPage(parent)
	local page = mk("ScrollingFrame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = COL.panel,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ClipsDescendants = true,
		Visible = false,
	}, parent)
	corner(page, 8)
	local pad = mk("UIPadding", {
		PaddingLeft = UDim.new(0, 8),
		PaddingRight = UDim.new(0, 8),
		PaddingTop = UDim.new(0, 8),
		PaddingBottom = UDim.new(0, 8),
	}, page)
	local layout = mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, page)
	local order = 0
	return page, layout, function() order += 1 return order end
end

local function buildWindow()
	local existing = nil
	pcall(function()
		local core = game:GetService("CoreGui")
		existing = core and core:FindFirstChild("RAU_DupeProbe")
	end)
	if existing then pcall(function() existing:Destroy() end) end

	local gui = mk("ScreenGui", {
		Name = "RAU_DupeProbe",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 9999,
	})
	local parentOk = pcall(function() gui.Parent = game:GetService("CoreGui") end)
	if not parentOk and LocalPlayer then
		pcall(function() gui.Parent = LocalPlayer:WaitForChild("PlayerGui") end)
	end
	ui.gui = gui

	local main = mk("Frame", {
		Name = "Panel",
		Size = UDim2.fromOffset(W, H),
		Position = UDim2.fromOffset(24, 90),
		BackgroundColor3 = COL.bg,
		BorderSizePixel = 0,
		Active = true,
		Visible = true,
		ClipsDescendants = true,
	}, gui)
	corner(main, 12)
	stroke(main, COL.line)
	ui.main = main

	local scale = mk("UIScale", { Scale = 1 }, main)
	ui.scale = scale

	local function fit()
		local viewport = Vector2.new(1280, 720)
		pcall(function()
			local camera = workspace.CurrentCamera
			if camera and camera.ViewportSize then viewport = camera.ViewportSize end
		end)
		local factor = math.min(viewport.X / (W + 30), viewport.Y / (H + 60))
		scale.Scale = math.clamp(factor, 0.45, 1.05)
		pcall(function()
			local camera = workspace.CurrentCamera
			if camera then camera:GetPropertyChangedSignal("ViewportSize"):Connect(fit) end
		end)
	end
	fit()
	ui.fit = fit

	local bar = mk("Frame", {
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
	}, main)
	local dot = mk("Frame", {
		Size = UDim2.fromOffset(7, 7),
		Position = UDim2.fromOffset(12, 14),
		BackgroundColor3 = COL.accent,
		BorderSizePixel = 0,
	}, bar)
	corner(dot, 4)
	label(bar, "Roll A Username  ·  dupe probe", {
		Position = UDim2.fromOffset(26, 8),
		Size = UDim2.new(1, -80, 0, 20),
		Font = Enum.Font.GothamBold,
		TextSize = 13,
	})

	local hide = mk("TextButton", {
		Text = "–",
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = COL.dim,
		BackgroundTransparency = 1,
		Position = UDim2.new(1, -30, 0, 6),
		Size = UDim2.fromOffset(22, 22),
	}, bar)
	ui.shrunk = false
	pcall(function() hide.MouseButton1Click:Connect(function()
		ui.shrunk = not ui.shrunk
		main.Size = ui.shrunk and UDim2.fromOffset(W, 34) or UDim2.fromOffset(W, H)
	end) end)

	-- drag
	local dragging, dragStart, startPos = false, nil, nil
	pcall(function()
		bar.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				dragStart = input.Position
				startPos = main.Position
			end
		end)
		if UIS then
			UIS.InputChanged:Connect(function(input)
				if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
					or input.UserInputType == Enum.UserInputType.Touch) then
					local delta = input.Position - dragStart
					main.Position = UDim2.fromOffset(startPos.X.Offset + delta.X, startPos.Y.Offset + delta.Y)
				end
			end)
			UIS.InputEnded:Connect(function(input)
				if input.UserInputType == Enum.UserInputType.MouseButton1
					or input.UserInputType == Enum.UserInputType.Touch then
					dragging = false
				end
			end)
			UIS.InputBegan:Connect(function(input, typing)
				if typing then return end
				if input.KeyCode == Enum.KeyCode.RightShift then
					main.Visible = not main.Visible
				end
			end)
		end
	end)

	-- left tab list
	local nav = mk("Frame", {
		Position = UDim2.fromOffset(10, 40),
		Size = UDim2.fromOffset(88, H - 50),
		BackgroundColor3 = COL.panel,
		BorderSizePixel = 0,
	}, main)
	corner(nav, 8)

	local content = mk("Frame", {
		Position = UDim2.fromOffset(104, 40),
		Size = UDim2.new(1, -114, 1, -50),
		BackgroundTransparency = 1,
	}, main)

	local tabs = {}
	local order = 0
	local pages = {}

	local function page(name)
		local holder = mk("Frame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Visible = false,
		}, content)
		pages[name] = holder
		return holder
	end

	local function showTab(name)
		for key, holder in pairs(pages) do holder.Visible = (key == name) end
		for key, tabButton in pairs(tabs) do
			tabButton.BackgroundColor3 = (key == name) and COL.panel2 or COL.panel
			tabButton.TextColor3 = (key == name) and COL.text or COL.dim
		end
	end

	for _, name in ipairs({ "Hook", "Dupe", "Log", "Dump" }) do
		order += 1
		local tabButton = button(nav, name, {
			Size = UDim2.new(1, -12, 0, 28),
			Position = UDim2.fromOffset(6, 6 + (order - 1) * 32),
			BackgroundColor3 = COL.panel,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextSize = 12,
		}, function() showTab(name) end)
		tabs[name] = tabButton
	end
	local foot = label(nav, "Right Shift\nhides this", {
		Size = UDim2.new(1, -12, 0, 30),
		Position = UDim2.new(0, 7, 1, -38),
		TextSize = 10,
		TextColor3 = COL.dim,
		TextWrapped = true,
	})
	foot.ZIndex = 2

	-- ------------------------------------------------ Hook page
	local hookPage = page("Hook")
	local hookScroll, _, nextOrder = scrollPage(hookPage)
	hookScroll.Visible = true

	ui.status = label(hookScroll, "Not started.", {
		Size = UDim2.new(1, -10, 0, 30),
		TextSize = 11,
		TextColor3 = COL.dim,
		TextWrapped = true,
		LayoutOrder = nextOrder(),
	})
	ui.remoteCount = label(hookScroll, "Remotes: 0", {
		Size = UDim2.new(1, -10, 0, 18),
		TextSize = 11,
		LayoutOrder = nextOrder(),
	})

	local row1 = mk("Frame", { Size = UDim2.new(1, -10, 0, 30), BackgroundTransparency = 1, LayoutOrder = nextOrder() }, hookScroll)
	button(row1, "Scan and hook", {
		Size = UDim2.fromOffset(112, 26),
		BackgroundColor3 = COL.accent,
	}, function()
		Core.scanRemotes()
		State.capture = true
		Core.installHooks()
		ui.refreshHook()
		log("Capture on. Do one roll by hand now.")
	end)
	button(row1, "Rescan", {
		Position = UDim2.fromOffset(118, 0),
		Size = UDim2.fromOffset(72, 26),
	}, function()
		Core.scanRemotes()
		ui.refreshHook()
		log("Rescan: " .. tostring(#State.remotes) .. " remotes.")
	end)
	button(row1, "Stop", {
		Position = UDim2.fromOffset(196, 0),
		Size = UDim2.fromOffset(56, 26),
		BackgroundColor3 = COL.panel2,
	}, function()
		State.capture = false
		ui.refreshHook()
		log("Capture off.")
	end)

	ui.candidates = label(hookScroll, "No candidate yet.", {
		Size = UDim2.new(1, -10, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextSize = 10,
		TextWrapped = true,
		Font = Enum.Font.Code,
		TextColor3 = COL.text,
		LayoutOrder = nextOrder(),
	})

	-- ------------------------------------------------ Dupe page
	local dupePage = page("Dupe")
	local dupeScroll, _, nextDupe = scrollPage(dupePage)
	dupeScroll.Visible = true

	label(dupeScroll, "Every test needs one call you made by hand. Nothing runs by itself.", {
		Size = UDim2.new(1, -10, 0, 26),
		TextSize = 10,
		TextColor3 = COL.dim,
		TextWrapped = true,
		LayoutOrder = nextDupe(),
	})

	ui.results = label(dupeScroll, "No test has run.", {
		Size = UDim2.new(1, -10, 0, 34),
		TextSize = 10,
		TextColor3 = COL.warn,
		TextWrapped = true,
		LayoutOrder = nextDupe(),
	})

	for _, method in ipairs(State.methods) do
		methodRow(dupeScroll, 0, method, function()
			local result = Core.runTest(method.id)
			ui.refreshDupe()
			if result then
				log(method.id .. " -> " .. result.verdict)
			end
		end).LayoutOrder = nextDupe()
	end

	-- count steppers
	local stepperRow = mk("Frame", {
		Size = UDim2.new(1, -10, 0, 30),
		BackgroundTransparency = 1,
		LayoutOrder = nextDupe(),
	}, dupeScroll)
	local stepperText = label(stepperRow, "", {
		Size = UDim2.new(1, -120, 0, 26),
		TextSize = 10,
		TextYAlignment = Enum.TextYAlignment.Center,
		TextColor3 = COL.dim,
	})
	local function paintStepper()
		stepperText.Text = "Replays " .. tostring(State.cfg.replayCount) ..
			" · threads " .. tostring(State.cfg.burstCount) .. "  (max 25)"
	end
	paintStepper()
	button(stepperRow, "-", {
		Position = UDim2.new(1, -66, 0, 0), Size = UDim2.fromOffset(26, 26),
	}, function()
		State.cfg.replayCount = math.max(1, State.cfg.replayCount - 1)
		State.cfg.burstCount = math.max(2, State.cfg.burstCount - 1)
		paintStepper()
	end)
	button(stepperRow, "+", {
		Position = UDim2.new(1, -36, 0, 0), Size = UDim2.fromOffset(26, 26),
	}, function()
		State.cfg.replayCount = math.min(MAX_ATTEMPTS, State.cfg.replayCount + 1)
		State.cfg.burstCount = math.min(MAX_ATTEMPTS, State.cfg.burstCount + 1)
		paintStepper()
	end)

	-- ------------------------------------------------ Log page
	local logPage = page("Log")
	local logScroll, logLayout, nextLog = scrollPage(logPage)
	logScroll.Visible = true
	ui.logScroll = logScroll
	ui.logLayout = logLayout
	ui.nextLog = nextLog
	ui.logOrder = 0

	-- ------------------------------------------------ Dump page
	local dumpPage = page("Dump")
	ui.dumpBox = mk("TextBox", {
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(1, 0, 1, -34),
		BackgroundColor3 = COL.panel,
		BorderSizePixel = 0,
		Text = "",
		PlaceholderText = "Press Build dump, then Copy.",
		Font = Enum.Font.Code,
		TextSize = 10,
		TextColor3 = COL.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
		ClearTextOnFocus = false,
		MultiLine = true,
	}, dumpPage)
	corner(ui.dumpBox, 8)

	button(dumpPage, "Build dump", {
		Position = UDim2.new(0, 0, 1, -30),
		Size = UDim2.fromOffset(92, 26),
	}, function()
		local ok, text = pcall(Core.buildDump)
		ui.dumpBox.Text = ok and text or ("dump failed: " .. tostring(text))
		log("Dump built: " .. tostring(#ui.dumpBox.Text) .. " characters.")
	end)
	button(dumpPage, "Copy", {
		Position = UDim2.new(0, 98, 1, -30),
		Size = UDim2.fromOffset(64, 26),
		BackgroundColor3 = COL.accent,
	}, function()
		local text = ui.dumpBox.Text
		if text == "" then
			local ok, built = pcall(Core.buildDump)
			text = ok and built or tostring(built)
			ui.dumpBox.Text = text
		end
		local copied = false
		pcall(function()
			if setclipboard then
				setclipboard(text)
				copied = true
			end
		end)
		log(copied and "Dump copied." or "setclipboard is missing. Select the text and copy it by hand.")
		if copied then
			pcall(function() ui.dumpBox:CaptureFocus() end)
		end
	end)
	button(dumpPage, "Refresh", {
		Position = UDim2.new(0, 168, 1, -30),
		Size = UDim2.fromOffset(70, 26),
	}, function()
		ui.refreshHook()
		ui.refreshDupe()
		log("View refreshed. Remotes: " .. tostring(#State.remotes) ..
			", calls: " .. tostring(#State.calls) .. ".")
	end)

	-- ------------------------------------------------ live log
	LOG_ADD = function(text, colour)
		ui.logOrder += 1
		local line = mk("TextLabel", {
			Text = text,
			Font = Enum.Font.Code,
			TextSize = 10,
			TextColor3 = colour or COL.text,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, -10, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			TextWrapped = true,
			LayoutOrder = ui.logOrder,
		}, ui.logScroll)
		line.Name = "Line"
		local children = ui.logScroll:GetChildren()
		local count = 0
		for _, child in ipairs(children) do
			if child:IsA("TextLabel") then count += 1 end
		end
		while count > 120 do
			local oldest = nil
			for _, child in ipairs(ui.logScroll:GetChildren()) do
				if child:IsA("TextLabel") and (not oldest or child.LayoutOrder < oldest.LayoutOrder) then
					oldest = child
				end
			end
			if not oldest then break end
			oldest:Destroy()
			count -= 1
		end
	end

	ui.refreshHook = function()
		local hooked, message = Core.hookStatus()
		ui.status.Text = (hooked and "Hooked: " or "Not hooked: ") .. message ..
			"  ·  capture " .. (State.capture and "on" or "off")
		ui.status.TextColor3 = hooked and COL.ok or COL.warn
		ui.remoteCount.Text = "Remotes found: " .. tostring(#State.remotes) ..
			"  ·  calls logged: " .. tostring(#State.calls)
		ui.candidates.Text = Core.rankText()
	end

	ui.refreshDupe = function()
		if #State.results == 0 then
			ui.results.Text = "No test has run. Press Run on a toggle you turned on."
			ui.results.TextColor3 = COL.warn
			return
		end
		local lines = {}
		for _, result in ipairs(State.results) do
			table.insert(lines, result.id .. ": " .. result.verdict)
		end
		ui.results.Text = table.concat(lines, "  ·  ")
		ui.results.TextColor3 = COL.text
	end

	showTab("Hook")
	LOG_ADD("Ready. Place " .. tostring(game and game.PlaceId or "?") .. ". Press Scan and hook.", COL.ok)
	return gui
end

function Core.buildUI()
	return buildWindow()
end

-- ============================================================ boot

local headless = (RAU_HEADLESS == true) or (_G ~= nil and _G.RAU_HEADLESS == true)
if headless then
	pcall(function() _G.RAU_CORE = Core end)
	return Core
end

local started = pcall(Core.buildUI)
if not started then
	log("UI failed to build. This executor blocks CoreGui or Instance.")
end
