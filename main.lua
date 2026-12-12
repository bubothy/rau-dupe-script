local function svc(name)
local ok, value = pcall(function() return game:GetService(name) end)
if ok then return value end
return nil
end
local Players = svc("Players")
local UIS = svc("UserInputService")
local TweenService = svc("TweenService")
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
local MAX_REPLIES = 60
local ROOT_PATH = "ReplicatedStorage.Nameroll.Remotes"
local State = {
capture = false,
hooked = false,
remotes = {},
remoteIndex = {},
calls = {},
callIndex = {},
replies = {},
results = {},
args = {},
lastSnapshot = nil,
stop = false,
stopReason = "",
notes = {},
errors = 0,
tests = {
{ id = "rollflood", label = "ROLL flood", title = "Roll with slots 1 to 4", on = false },
{ id = "roundtrip", label = "ROUND TRIP", title = "Store the first item, then get it", on = false },
{ id = "invfuzz", label = "INVENTORYACTION", title = "One verb per InventoryAction send", on = false },
{ id = "selledge", label = "SELL", title = "Sell edge cases", on = false },
{ id = "doubleroll", label = "DOUBLE ROLL", title = "Two rolls at the same moment", on = false },
{ id = "ghost", label = "GHOST (display only)", title = "Client-side clone (display only)", on = false },
},
}
local Core = {}
Core.state = State
Core.tests = State.tests
Core.VERSION = "2.0"
Core.ROOT_PATH = ROOT_PATH
Core.MAX_ATTEMPTS = MAX_ATTEMPTS
local LOG_ADD = nil
local function log(text, colour)
pcall(function() print("[RAU] " .. tostring(text)) end)
if LOG_ADD then pcall(LOG_ADD, tostring(text), colour) end
end
local function note(text)
table.insert(State.notes, tostring(text))
if #State.notes > 120 then table.remove(State.notes, 1) end
end
local function safeToString(value)
local ok, text = pcall(tostring, value)
if ok then return text end
return "<unprintable>"
end
Core.safeToString = safeToString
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
local function render(value, maxLines)
maxLines = maxLines or 200
local lines, seen, stop = {}, {}, false
local function add(indent, text)
if stop then return end
if #lines >= maxLines then
table.insert(lines, "... (cut at " .. tostring(maxLines) .. " lines)")
stop = true
return
end
table.insert(lines, string.rep("  ", indent) .. tostring(text))
end
local function walk(node, indent)
if stop then return end
if type(node) ~= "table" then
add(indent, describe(node, 2))
return
end
if seen[node] then
add(indent, "<cycle>")
return
end
if indent > 8 then
add(indent, "<deep>")
return
end
seen[node] = true
local keys = {}
for k in pairs(node) do table.insert(keys, k) end
table.sort(keys, function(a, b) return safeToString(a) < safeToString(b) end)
if #keys == 0 then add(indent, "{}") end
for index, k in ipairs(keys) do
if stop then break end
if index > 100 then
add(indent, "... " .. tostring(#keys - index + 1) .. " more key(s)")
break
end
local name
if type(k) == "string" and string.match(k, "^[%a_][%w_]*$") then
name = k
else
name = "[" .. safeToString(k) .. "]"
end
local child = node[k]
if type(child) == "table" then
add(indent, name .. ":")
walk(child, indent + 1)
else
add(indent, name .. " = " .. describe(child, 2))
end
end
seen[node] = nil
end
walk(value, 0)
if #lines == 0 then return describe(value, 0) end
return table.concat(lines, "\n")
end
Core.render = render
local function shapeOf(argsTable, limit)
if not argsTable then return "(no args)" end
local n = argsTable.n or #argsTable
if n == 0 then return "(no args)" end
local parts = {}
for index = 1, math.min(n, limit or 6) do
table.insert(parts, describe(argsTable[index], 3))
end
if n > (limit or 6) then table.insert(parts, "...") end
return table.concat(parts, ", ")
end
Core.shapeOf = shapeOf
local NIL_TOKEN = { __nilToken = true }
function Core.parseArgs(text, itemId)
local source = tostring(text or "")
local tokens, current, depth, quote = {}, "", 0, nil
for index = 1, #source do
local ch = string.sub(source, index, index)
if quote then
current = current .. ch
if ch == quote then quote = nil end
elseif ch == '"' or ch == "'" then
quote = ch
current = current .. ch
elseif ch == "{" then
depth += 1
current = current .. ch
elseif ch == "}" then
depth -= 1
current = current .. ch
elseif ch == "," and depth == 0 then
table.insert(tokens, current)
current = ""
else
current = current .. ch
end
end
if string.match(current, "%S") then table.insert(tokens, current) end
local out = { n = 0, missingId = false }
local function parseToken(raw)
local token = string.match(raw, "^%s*(.-)%s*$")
local number = tonumber(token)
if number then return number end
local single = string.match(token, "^'(.*)'$")
if single then return single end
local double = string.match(token, '^"(.*)"$')
if double then return double end
if token == "true" then return true end
if token == "false" then return false end
if token == "nil" then return NIL_TOKEN end
if token == "ITEM" or token == "ID" then
if itemId == nil then
out.missingId = true
return NIL_TOKEN
end
local asNumber = tonumber(itemId)
if asNumber then return asNumber end
return tostring(itemId)
end
if string.sub(token, 1, 1) == "{" then
if token == "{}" then return {} end
if loadstring then
local okChunk, chunk = pcall(loadstring, "return " .. token)
if okChunk and chunk then
local okValue, value = pcall(chunk)
if okValue and type(value) == "table" then return value end
end
end
return {}
end
return token
end
for _, raw in ipairs(tokens) do
local value = parseToken(raw)
out.n += 1
if value ~= NIL_TOKEN then
out[out.n] = value
end
end
return out
end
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
for _, name in ipairs({ "StarterGui", "StarterPack", "StarterPlayer", "SoundService" }) do
local ok, service = pcall(function() return game:GetService(name) end)
if ok and service then addContainer(list, seen, service) end
end
return list
end
Core.containers = containers
function Core.rootFolder()
local folder = nil
pcall(function()
local node = ReplicatedStorage
for name in string.gmatch(ROOT_PATH, "[^%.]+") do
if not node then return end
node = node:FindFirstChild(name)
end
folder = node
end)
return folder
end
function Core.scanRemotes()
local found = {}
local byPath = {}
local byName = {}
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
byName[entry.name] = byName[entry.name] or entry
table.insert(found, entry)
end
local folder = Core.rootFolder()
if folder then
pcall(function() consider(folder) end)
local ok, descendants = pcall(function() return folder:GetDescendants() end)
if ok and type(descendants) == "table" then
for _, item in ipairs(descendants) do pcall(consider, item) end
end
end
for _, root in ipairs(containers()) do
pcall(function() consider(root) end)
local ok, descendants = pcall(function() return root:GetDescendants() end)
if ok and type(descendants) == "table" then
for _, item in ipairs(descendants) do pcall(consider, item) end
end
end
table.sort(found, function(a, b) return a.path < b.path end)
State.remotes = found
State.remoteIndex = byPath
State.remoteByName = byName
log("Scan found " .. tostring(#found) .. " remotes.")
return found
end
function Core.resolveRemote(name)
local entry = State.remoteByName and State.remoteByName[name]
if entry and entry.obj then
local ok, parent = pcall(function() return entry.obj.Parent end)
if ok and parent then return entry.obj end
end
local folder = Core.rootFolder()
if folder then
local ok, child = pcall(function() return folder:FindFirstChild(name, true) end)
if ok and child and remoteKind(child) then return child end
end
if not State.remoteByName then Core.scanRemotes() end
entry = State.remoteByName and State.remoteByName[name]
if entry then return entry.obj end
return nil
end
local function rateOf(entry)
local times = entry.times
if not times or #times < 2 then return 0 end
local first, last = times[1], times[#times]
if not first or not last or last <= first then return 0 end
return (#times - 1) / (last - first)
end
local function storeReply(name, argsTable, reply, ok, origin)
local entry = {
name = tostring(name),
argsText = shapeOf(argsTable),
replyText = render(reply, 200),
ok = ok,
origin = origin or "script",
t = Task.now(),
}
table.insert(State.replies, entry)
while #State.replies > MAX_REPLIES do table.remove(State.replies, 1) end
return entry
end
Core.storeReply = storeReply
function Core.recordCall(path, method, args, origin, reply)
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
name = tostring(string.match(tostring(path), "([^%.]+)$") or path),
method = tostring(method),
argsText = argsText,
shape = shapeOf(argsTable),
raw = argsTable,
count = 1,
firstT = now,
lastT = now,
times = { now },
rate = 0,
manual = (origin == "manual"),
replyText = nil,
}
State.callIndex[key] = entry
table.insert(State.calls, entry)
while #State.calls > MAX_LOG do
local dropped = table.remove(State.calls, 1)
if dropped then State.callIndex[dropped.key] = nil end
end
end
if reply ~= nil then entry.replyText = render(reply, 60) end
State.callsMade = (State.callsMade or 0) + 1
if origin == "manual" then State.lastManualKey = key end
return entry
end
local function recordFromHook(self, method, ...)
if not State.capture then return end
local okType, kind = pcall(function() return typeof(self) end)
if not okType or kind ~= "Instance" then return end
if not remoteKind(self) then return end
if method ~= "FireServer" and method ~= "InvokeServer" then return end
local origin = ((State.scriptFire or 0) > 0) and "script" or "manual"
Core.recordCall(fullName(self), method, table.pack(...), origin)
end
local function recordHookReply(self, method, reply, ok)
if method ~= "InvokeServer" then return end
if not State.capture then return end
if (State.scriptFire or 0) > 0 then return end
local okType, kind = pcall(function() return typeof(self) end)
if not okType or kind ~= "Instance" then return end
local mapped = remoteKind(self)
if mapped ~= "function" then return end
pcall(function()
State.lastManualReply = storeReply(self.Name, { n = 0 }, reply, ok, "manual")
local key = State.lastManualKey
local entry = key and State.callIndex[key]
if entry then entry.replyText = render(reply, 60) end
end)
end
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
local method = nil
if State.capture and Hook.cloak == 0 then
local okMethod, name = pcall(getnamecallmethod)
if okMethod then method = name end
if method == "FireServer" or method == "InvokeServer" then
pcall(recordFromHook, self, method, ...)
end
end
Hook.cloak = (Hook.cloak or 0) + 1
local packed = table.pack(pcall(old, self, ...))
Hook.cloak = Hook.cloak - 1
if packed[1] then
if method == "InvokeServer" then
pcall(recordHookReply, self, method, packed[2], true)
end
return table.unpack(packed, 2, packed.n)
end
if method == "InvokeServer" then
pcall(recordHookReply, self, method, packed[2], false)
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
local Truth = {}
Core.Truth = Truth
local ID_KEYS = { "id", "Id", "ID", "uid", "uuid", "uniqueId", "itemId" }
local MONEY_KEYS = { "money", "cash", "coins", "tokens", "gems", "currency", "luck" }
local function firstIdOf(value)
if type(value) ~= "table" then return nil end
for _, key in ipairs(ID_KEYS) do
local id = value[key]
if type(id) == "string" or type(id) == "number" then return id end
end
return nil
end
function Truth.analyse(reply)
local info = {
count = 0,
where = "reply",
ids = {},
idOrder = {},
items = {},
scalars = {},
summary = "",
ok = true,
}
if type(reply) ~= "table" then
info.ok = false
info.summary = "reply is a " .. type(reply) .. ": " .. string.sub(describe(reply, 0), 1, 180)
return info
end
local best, bestPath = 0, "reply"
local seen = {}
local function walk(node, path, depth)
if type(node) ~= "table" or seen[node] or depth > 5 then return end
seen[node] = true
local arrayLen = 0
for index = 1, #node do arrayLen = index end
local dictItems = 0
local countField = nil
for key, value in pairs(node) do
if type(key) == "string" and type(value) == "table" then
dictItems += 1
end
if type(key) == "string" and type(value) == "number" then
local lower = string.lower(key)
if string.find(lower, "count", 1, true) or string.find(lower, "total", 1, true)
or string.find(lower, "amount", 1, true) or string.find(lower, "owned", 1, true) then
if not countField or value > countField then countField = value end
end
end
end
local localCount = math.max(arrayLen, dictItems)
if countField and countField > localCount then localCount = countField end
if localCount > best then
best = localCount
bestPath = path
end
for key, value in pairs(node) do
if type(value) == "table" then
local id = firstIdOf(value)
if id ~= nil then
local keyText = safeToString(id)
if not info.ids[keyText] then
info.ids[keyText] = true
table.insert(info.idOrder, id)
table.insert(info.items, value)
end
end
walk(value, path .. "." .. safeToString(key), depth + 1)
end
end
seen[node] = nil
end
for key, value in pairs(reply) do
if type(value) == "number" then info.scalars[safeToString(key)] = value end
end
walk(reply, "reply", 0)
local rootId = firstIdOf(reply)
if rootId ~= nil and not info.ids[safeToString(rootId)] then
info.ids[safeToString(rootId)] = true
table.insert(info.idOrder, rootId)
table.insert(info.items, reply)
end
info.count = best
info.where = bestPath
info.summary = "count " .. tostring(info.count) .. " at " .. tostring(bestPath) ..
" | " .. tostring(#info.idOrder) .. " unique id(s)"
local money = {}
for _, key in ipairs(MONEY_KEYS) do
for name, value in pairs(info.scalars) do
if string.find(string.lower(name), key, 1, true) then
table.insert(money, name .. "=" .. tostring(value))
end
end
end
if #money > 0 then info.summary = info.summary .. " | " .. table.concat(money, ", ") end
return info
end
function Truth.checkAlive()
if not LocalPlayer then return end
local ok, parent = pcall(function() return LocalPlayer.Parent end)
if not ok or not parent then
State.stop = true
State.stopReason = "the player left the game (possible kick)"
end
end
function Truth.invoke(name, args)
if State.stop then return false, nil, State.stopReason end
local remote = Core.resolveRemote(name)
if not remote then return false, nil, "remote not found: " .. tostring(name) end
local callArgs = args or { n = 0 }
local n = callArgs.n or #callArgs
local packed = table.pack(pcall(function()
return remote:InvokeServer(table.unpack(callArgs, 1, n))
end))
Truth.checkAlive()
if packed[1] then
storeReply(name, callArgs, packed[2], true, "script")
return true, packed[2]
end
storeReply(name, callArgs, packed[2], false, "script")
return false, nil, tostring(packed[2])
end
function Truth.snapshot()
if State.stop then return nil, State.stopReason end
local ok, reply, err = Truth.invoke("GetInventory", { n = 0 })
if not ok then
State.stop = true
State.stopReason = "GetInventory failed: " .. tostring(err)
return nil, State.stopReason
end
local info = Truth.analyse(reply)
State.lastSnapshot = info
return info, nil
end
function Truth.firstItemId()
if State.lastSnapshot and State.lastSnapshot.idOrder[1] ~= nil then
return State.lastSnapshot.idOrder[1]
end
local info = Truth.snapshot()
if info then return info.idOrder[1] end
return nil
end
function Core.refreshItemId()
local info, err = Truth.snapshot()
if not info then return nil, err end
return info.idOrder[1], nil
end
local function addArgRow(remote, text)
table.insert(State.args, {
remote = remote,
text = text,
reply = "not sent yet",
ok = nil,
})
end
addArgRow("Roll", "1, {}")
addArgRow("Roll", "2, {}")
addArgRow("Roll", "3, {}")
addArgRow("Roll", "4, {}")
addArgRow("ItemAction", '"get"')
addArgRow("StorePending", "ITEM")
addArgRow("InventoryAction", '"get", ITEM')
addArgRow("InventoryAction", '"store", ITEM')
addArgRow("InventoryAction", '"claim", ITEM')
addArgRow("Sell", "ITEM, 1")
addArgRow("GetInventory", "")
Core.args = State.args
function Core.shapesFor(name)
local seen, parts = {}, {}
for _, call in ipairs(State.calls) do
if call.name == name then
local shape = call.shape or "(no args)"
if not seen[shape] then
seen[shape] = true
table.insert(parts, shape)
end
end
if #parts >= 3 then break end
end
if #parts == 0 then return "seen: none" end
return "seen: " .. table.concat(parts, " | ")
end
function Core.sendArgs(index, text)
local row = State.args[index]
if not row then return nil end
local itemId = nil
if string.find(string.upper(text or ""), "ITEM", 1, true) or string.find(string.upper(text or ""), "ID", 1, true) then
itemId = Truth.firstItemId()
end
local args = Core.parseArgs(text, itemId)
if args.missingId then
row.ok = false
row.reply = "no item id yet: press Refresh id, or send GetInventory first."
return row
end
row.text = tostring(text or "")
local ok, reply, err = Truth.invoke(row.remote, args)
row.ok = ok
if ok then
local info = Truth.analyse(reply)
row.reply = "ok | " .. info.summary .. "\n" .. string.sub(render(reply, 12), 1, 400)
else
row.reply = "failed: " .. tostring(err)
end
return row
end
local TEST_LABELS = {
rollflood = "ROLL flood",
roundtrip = "ROUND TRIP",
invfuzz = "INVENTORYACTION",
selledge = "SELL",
doubleroll = "DOUBLE ROLL",
ghost = "GHOST (display only)",
}
Core.TEST_LABELS = TEST_LABELS
local function finish(id, verdict, detail, steps, sends)
local result = {
id = id,
label = TEST_LABELS[id] or tostring(id),
verdict = verdict or "cannot tell",
detail = tostring(detail or ""),
steps = steps or {},
sends = sends or 0,
at = os.date and os.date("%H:%M:%S") or "?",
}
for index = #State.results, 1, -1 do
if State.results[index].id == id then table.remove(State.results, index) end
end
table.insert(State.results, result)
log(result.label .. ": " .. result.verdict .. " (" .. result.detail .. ")")
return result
end
function Core.verdictLine()
if #State.results == 0 then return "no test has run yet" end
local parts = {}
for _, result in ipairs(State.results) do
table.insert(parts, result.label .. ": " .. result.verdict)
end
return table.concat(parts, " | ")
end
local function stepsText(steps)
return table.concat(steps, "\n")
end
function Core.findDuplicateName(list)
local seen = {}
for _, item in ipairs(list) do
local key = tostring(item)
if seen[key] then return key end
seen[key] = true
end
return nil
end
local function testRollFlood()
local steps = {}
local before, err = Truth.snapshot()
if not before then return finish("rollflood", "cannot tell", tostring(err), steps, 0) end
local startCount = before.count
local ids, rejected, accepted = {}, {}, 0
local sends = 0
for slot = 1, math.min(4, MAX_ATTEMPTS) do
if State.stop then break end
local ok, reply, callErr = Truth.invoke("Roll", { n = 2, slot, {} })
sends += 1
if ok then
accepted += 1
local info = Truth.analyse(reply)
table.insert(steps, "slot " .. tostring(slot) .. ": accepted, " .. info.summary)
if info.idOrder[1] ~= nil then table.insert(ids, info.idOrder[1]) end
local text = render(reply, 8)
if #text > 0 then table.insert(steps, "  reply: " .. string.gsub(text, "\n", " ")) end
else
table.insert(rejected, slot)
table.insert(steps, "slot " .. tostring(slot) .. ": rejected (" .. tostring(callErr) .. ")")
end
Task.wait(0.4)
end
local after = Truth.snapshot()
local delta = after and (after.count - startCount) or nil
local verdict, detail
local same = Core.findDuplicateName(ids)
if same then
verdict = "dupe found"
detail = "two rolls returned the same item id " .. tostring(same)
elseif #rejected > 0 and accepted == 0 then
verdict = "server rejected"
detail = "every slot was rejected"
elseif #rejected > 0 then
verdict = "server rejected"
detail = "rejected slot " .. table.concat(rejected, ", ")
elseif delta == nil then
verdict = "cannot tell"
detail = "no count after the rolls" .. (State.stopReason ~= "" and (": " .. State.stopReason) or "")
elseif delta > accepted then
verdict = "dupe found"
detail = "count grew by " .. tostring(delta) .. " after " .. tostring(accepted) .. " accepted roll(s)"
elseif delta == accepted then
verdict = "cannot tell"
detail = "server accepted slot 1 to 4 and count grew by " .. tostring(delta) ..
", which is one item per roll"
else
verdict = "cannot tell"
detail = "count changed by " .. tostring(delta) .. " after " .. tostring(accepted) .. " accepted roll(s)"
end
table.insert(steps, "count: " .. tostring(startCount) .. " -> " .. tostring(after and after.count or "?"))
table.insert(steps, "accepted: " .. tostring(accepted) .. " | rejected: " .. (#rejected > 0 and table.concat(rejected, ", ") or "none"))
return finish("rollflood", verdict, detail, steps, sends)
end
local function testRoundTrip()
local steps = {}
local before, err = Truth.snapshot()
if not before then return finish("roundtrip", "cannot tell", tostring(err), steps, 0) end
local id = before.idOrder[1]
if id == nil then
return finish("roundtrip", "cannot tell", "GetInventory returned no item id: " .. before.summary, steps, 1)
end
table.insert(steps, "start: " .. before.summary .. " | first id = " .. safeToString(id))
local sends = 1
local okStore, storeReply = Truth.invoke("StorePending", { n = 1, id })
sends += 1
table.insert(steps, "StorePending(" .. safeToString(id) .. "): " .. (okStore and "ok" or "failed") ..
" | " .. string.sub(describe(storeReply or "", 0), 1, 160))
if State.stop then
return finish("roundtrip", "cannot tell", State.stopReason, steps, sends)
end
local mid = Truth.snapshot()
if not mid then return finish("roundtrip", "cannot tell", tostring(State.stopReason), steps, sends) end
sends += 1
table.insert(steps, "after store: " .. mid.summary)
local okGet, getReply = Truth.invoke("ItemAction", { n = 1, "get" })
sends += 1
table.insert(steps, "ItemAction(\"get\"): " .. (okGet and "ok" or "failed") ..
" | " .. string.sub(describe(getReply or "", 0), 1, 160))
local after = Truth.snapshot()
if after then sends += 1 end
table.insert(steps, "after get: " .. (after and after.summary or tostring(State.stopReason)))
local verdict, detail
if not okStore and not okGet then
verdict = "server rejected"
detail = "StorePending and ItemAction both failed"
elseif after and after.count > before.count then
verdict = "dupe found"
detail = "items grew after a store and a get: " .. tostring(before.count) .. " -> " ..
tostring(after.count) .. ". This is a real dupe. Check it now."
elseif mid.count < before.count or (after and after.count < before.count) then
verdict = "server rejected"
detail = "the server removed the item and did not give it back: " .. tostring(before.count) ..
" -> " .. tostring(mid.count) .. " -> " .. tostring(after and after.count or "?")
elseif after and after.count == before.count then
verdict = "cannot tell"
detail = "no change: " .. tostring(before.count) .. " -> " .. tostring(mid.count) ..
" -> " .. tostring(after.count) .. ". GetInventory never showed a second copy."
else
verdict = "cannot tell"
detail = "count unknown after the get"
end
return finish("roundtrip", verdict, detail, steps, sends)
end
local INV_VERBS = { "get", "remove", "add", "move", "store", "unstash", "withdraw", "deposit", "dupe", "copy", "split", "merge", "claim" }
local function testInvFuzz()
local steps = {}
local before, err = Truth.snapshot()
if not before then return finish("invfuzz", "cannot tell", tostring(err), steps, 0) end
local id = before.idOrder[1]
if id == nil then
return finish("invfuzz", "cannot tell", "GetInventory returned no item id", steps, 1)
end
local ok_count, replies, sends = 0, {}, 1
for _, verb in ipairs(INV_VERBS) do
if State.stop or sends >= MAX_ATTEMPTS then break end
local ok, reply, callErr = Truth.invoke("InventoryAction", { n = 2, verb, id })
sends += 1
if ok then ok_count += 1 end
local text = ok and string.sub(describe(reply, 0), 1, 160) or ("failed: " .. tostring(callErr))
table.insert(replies, verb .. " -> " .. text)
Task.wait(0.15)
end
local after = Truth.snapshot()
if after then sends += 1 end
local verdict, detail
if after and after.count > before.count then
verdict = "dupe found"
detail = "count grew after the verbs: " .. tostring(before.count) .. " -> " .. tostring(after.count)
elseif ok_count == 0 then
verdict = "server rejected"
detail = "all " .. tostring(#INV_VERBS) .. " verbs were rejected"
else
verdict = "cannot tell"
detail = tostring(ok_count) .. " of " .. tostring(#INV_VERBS) ..
" verbs returned a reply, count stayed at " .. tostring(after and after.count or "?")
end
for _, line in ipairs(replies) do table.insert(steps, line) end
table.insert(steps, "count: " .. tostring(before.count) .. " -> " .. tostring(after and after.count or "?"))
return finish("invfuzz", verdict, detail, steps, sends)
end
local function testSellEdge()
local steps = {}
local before, err = Truth.snapshot()
if not before then return finish("selledge", "cannot tell", tostring(err), steps, 0) end
local id = before.idOrder[1]
if id == nil then
return finish("selledge", "cannot tell", "GetInventory returned no item id", steps, 1)
end
local cases = {
{ label = "Sell(id, 0)", args = { n = 2, id, 0 } },
{ label = "Sell(id, -1)", args = { n = 2, id, -1 } },
{ label = "Sell(id)", args = { n = 1, id } },
{ label = "Sell(nil)", args = { n = 1 } },
}
local ok_count, sends = 0, 1
for _, case in ipairs(cases) do
if State.stop or sends >= MAX_ATTEMPTS then break end
local ok, reply, callErr = Truth.invoke("Sell", case.args)
sends += 1
if ok then ok_count += 1 end
table.insert(steps, case.label .. ": " .. (ok and ("ok | " .. string.sub(describe(reply, 0), 1, 160)) or ("failed: " .. tostring(callErr))))
Task.wait(0.15)
end
local after = Truth.snapshot()
if after then sends += 1 end
local moneyBefore, moneyAfter = nil, nil
for name, value in pairs(before.scalars) do
for _, key in ipairs(MONEY_KEYS) do
if string.find(string.lower(name), key, 1, true) then moneyBefore = value end
end
end
if after then
for name, value in pairs(after.scalars) do
for _, key in ipairs(MONEY_KEYS) do
if string.find(string.lower(name), key, 1, true) then moneyAfter = value end
end
end
end
local stillOwned = after and after.ids[safeToString(id)] ~= nil
local verdict, detail
if after and after.count > before.count then
verdict = "dupe found"
detail = "items grew after the sell cases: " .. tostring(before.count) .. " -> " .. tostring(after.count)
elseif moneyBefore and moneyAfter and moneyAfter > moneyBefore and stillOwned then
verdict = "dupe found"
detail = "money went up " .. tostring(moneyBefore) .. " -> " .. tostring(moneyAfter) ..
" and the item is still owned"
elseif ok_count == 0 then
verdict = "server rejected"
detail = "all four sell cases failed"
else
verdict = "cannot tell"
detail = tostring(ok_count) .. " of 4 cases returned a reply, items " ..
tostring(before.count) .. " -> " .. tostring(after and after.count or "?")
end
table.insert(steps, "count: " .. tostring(before.count) .. " -> " .. tostring(after and after.count or "?"))
return finish("selledge", verdict, detail, steps, sends)
end
local function testDoubleRoll()
local steps = {}
local before, err = Truth.snapshot()
if not before then return finish("doubleroll", "cannot tell", tostring(err), steps, 0) end
local sends, paired, roundCount = 1, 0, 5
local sameId = nil
local anyOk = false
for round = 1, roundCount do
if State.stop then break end
local replies = {}
for thread = 1, 2 do
Task.spawn(function()
local ok, reply = Truth.invoke("Roll", { n = 2, 1, {} })
local id = nil
if ok then
anyOk = true
id = Truth.analyse(reply).idOrder[1]
end
replies[thread] = { ok = ok, id = id }
end)
end
Task.wait(0.6)
sends += 2
local first = replies[1] and replies[1].id
local second = replies[2] and replies[2].id
table.insert(steps, "round " .. tostring(round) .. ": " .. safeToString(first) .. " vs " .. safeToString(second))
if first ~= nil and second ~= nil and safeToString(first) == safeToString(second) then
sameId = first
paired += 1
end
end
local after = Truth.snapshot()
if after then sends += 1 end
local verdict, detail
if sameId ~= nil then
verdict = "dupe found"
detail = "both rolls in a round returned the same item id " .. safeToString(sameId)
elseif not anyOk then
verdict = "server rejected"
detail = "no roll returned a reply"
else
verdict = "cannot tell"
detail = tostring(roundCount) .. " rounds, every round returned two different ids. Items " ..
tostring(before.count) .. " -> " .. tostring(after and after.count or "?")
end
if paired > 0 then
table.insert(steps, "identical id rounds: " .. tostring(paired))
end
return finish("doubleroll", verdict, detail, steps, sends)
end
local function testGhost()
local steps = {}
local inventory = nil
if LocalPlayer then
local ok, attrs = pcall(function() return LocalPlayer:GetAttributes() end)
if ok and type(attrs) == "table" then
for name, value in pairs(attrs) do
if type(value) == "table" and Core.hasWord(name, { "inv", "item", "collect", "owned" }) then
inventory = { source = "player attribute " .. name, table = value }
break
end
end
end
end
if not inventory then
table.insert(steps, "no client item table found. ReplicatedStorage.Nameroll.Inventory holds constants only.")
return finish("ghost", "cannot tell",
"display only: this game keeps items on the server, so a client clone changes nothing", steps, 0)
end
local firstKey, firstValue = nil, nil
for key, value in pairs(inventory.table) do
firstKey, firstValue = key, value
break
end
if firstValue == nil then
return finish("ghost", "cannot tell", "the client table is empty", steps, 0)
end
local newKey = tostring(firstKey) .. "_ghost"
pcall(function() inventory.table[newKey] = firstValue end)
table.insert(steps, "clone written to " .. inventory.source .. " at key " .. newKey)
local before = Truth.snapshot()
local after = Truth.snapshot()
pcall(function() inventory.table[newKey] = nil end)
table.insert(steps, "server count: " .. tostring(before and before.count) .. " -> " .. tostring(after and after.count))
table.insert(steps, "the clone is removed again before this result is shown")
return finish("ghost", "cannot tell",
"display only: the clone never leaves this phone. Server count did not move.", steps, 2)
end
local TEST_FUNCS = {
rollflood = testRollFlood,
roundtrip = testRoundTrip,
invfuzz = testInvFuzz,
selledge = testSellEdge,
doubleroll = testDoubleRoll,
ghost = testGhost,
}
function Core.toggle(id, on)
for _, test in ipairs(State.tests) do
if test.id == id then test.on = on end
end
end
function Core.isOn(id)
for _, test in ipairs(State.tests) do
if test.id == id then return test.on end
end
return false
end
function Core.runTest(id)
local func = TEST_FUNCS[id]
if not func then
return finish(tostring(id), "cannot tell", "unknown test", {}, 0)
end
if not Core.isOn(id) then
State.errors += 1
log("Test " .. tostring(id) .. " is off. Turn the toggle on first.")
return nil
end
if State.stop then
return finish(id, "cannot tell", "stopped earlier: " .. State.stopReason, {}, 0)
end
local ok, result = pcall(func)
if not ok then
return finish(id, "cannot tell", "test error: " .. tostring(result), {}, 0)
end
return result
end
function Core.clearStop()
State.stop = false
State.stopReason = ""
end
function Core.buildDump()
local lines = {}
local function add(text) table.insert(lines, tostring(text)) end
add("RAU dupe dump | place " .. tostring(game and game.PlaceId or "?") ..
" | script " .. Core.VERSION ..
" | " .. (os.date and os.date("%Y-%m-%d %H:%M:%S") or "?"))
add("hook: " .. tostring(Hook.message) .. " | capture: " .. tostring(State.capture) ..
" | stopped: " .. tostring(State.stop) .. (State.stopReason ~= "" and (" (" .. State.stopReason .. ")") or ""))
add("")
add("VERDICT: " .. Core.verdictLine())
add("")
add("== remotes (" .. tostring(#State.remotes) .. ") ==")
for _, remote in ipairs(State.remotes) do
add((remote.kind == "function" and "RemoteFunction " or "RemoteEvent ") .. remote.path)
end
add("")
add("== argument shapes seen ==")
local seenNames = {}
for _, call in ipairs(State.calls) do
if not seenNames[call.name] then
seenNames[call.name] = true
add(call.name .. ": " .. Core.shapesFor(call.name))
end
end
if next(seenNames) == nil then add("none yet. The Args tab has the default shapes.") end
add("")
add("== test results ==")
if #State.results == 0 then
add("no test has run yet.")
else
for _, result in ipairs(State.results) do
add(result.label .. ": " .. result.verdict .. " | sends " .. tostring(result.sends) .. " | " .. result.detail)
for _, step in ipairs(result.steps) do
add("   " .. tostring(step))
end
add("")
end
end
add("== replies (last " .. tostring(math.min(#State.replies, 20)) .. ") ==")
local startIndex = math.max(1, #State.replies - 19)
for index = startIndex, #State.replies do
local reply = State.replies[index]
add("[" .. (reply.ok and "ok" or "error") .. "] " .. reply.name .. "(" .. reply.argsText .. ")")
add(string.gsub(reply.replyText or "", "\n", "\n   "))
add("")
end
if #State.replies == 0 then add("no reply recorded yet.") end
add("== captured calls (" .. tostring(#State.calls) .. " of last " .. tostring(MAX_LOG) .. ") ==")
for _, call in ipairs(State.calls) do
add((call.manual and "[manual] " or "[script] ") .. call.path .. " " .. call.method ..
" count=" .. tostring(call.count) ..
" rate=" .. string.format("%.2f", call.rate or 0) .. "/s")
add("   args=" .. call.argsText)
end
if #State.calls == 0 then add("no call recorded. Press Scan and hook, then play.") end
add("")
add("== inventory ==")
if State.lastSnapshot then
add(State.lastSnapshot.summary)
if #State.lastSnapshot.idOrder > 0 then
local ids = {}
for index = 1, math.min(#State.lastSnapshot.idOrder, 40) do
table.insert(ids, safeToString(State.lastSnapshot.idOrder[index]))
end
add("ids: " .. table.concat(ids, ", "))
end
else
add("no GetInventory reply yet")
end
add("")
add("== notes ==")
for _, item in ipairs(State.notes) do add(item) end
return table.concat(lines, "\n")
end
local function hasWord(text, words)
local lower = string.lower(tostring(text))
for _, word in ipairs(words) do
if string.find(lower, word, 1, true) then return true end
end
return false
end
Core.hasWord = hasWord
local NAME_RULES = {
{ words = { "dupe", "duplicate", "dup" }, score = 7, why = "name talks about duplicates" },
{ words = { "roll", "spin" }, score = 6, why = "roll or spin creates an item" },
{ words = { "claim" }, score = 6, why = "claim usually grants an item" },
{ words = { "reward", "redeem", "bonus" }, score = 5, why = "reward grants an item" },
{ words = { "buy", "sell", "trade", "gift", "deposit", "withdraw", "bank", "stash" }, score = 4, why = "moves value between places" },
{ words = { "open", "drop", "collect", "equip", "use", "place" }, score = 3, why = "item action remote" },
{ words = { "stack", "combine", "merge", "split", "move", "store" }, score = 3, why = "stacks or splits items" },
{ words = { "inv", "inventory", "items", "storage", "pending" }, score = 3, why = "inventory remote" },
{ words = { "confirm", "accept", "select", "save", "sync", "update", "refresh" }, score = 1, why = "confirmation or sync helper" },
}
function Core.rankCandidates()
local ranked = {}
for _, remote in ipairs(State.remotes) do
local score, reasons = 0, {}
for _, rule in ipairs(NAME_RULES) do
if hasWord(remote.name, rule.words) then
score += rule.score
table.insert(reasons, rule.why)
end
end
local calls = 0
for _, call in ipairs(State.calls) do
if call.path == remote.path then calls += call.count end
end
if calls > 0 then
score += math.min(calls, 5)
table.insert(reasons, tostring(calls) .. " recorded call(s)")
end
if remote.kind == "function" then
score += 2
table.insert(reasons, "RemoteFunction returns server data")
end
if score > 0 then
table.insert(ranked, {
path = remote.path,
name = remote.name,
kind = remote.kind,
score = score,
reasons = reasons,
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
if #ranked == 0 then return "no candidate yet. Press Scan and hook, then play one action." end
local lines = {}
for index = 1, math.min(#ranked, 6) do
local item = ranked[index]
table.insert(lines, tostring(index) .. ". " .. item.name .. " (score " .. tostring(item.score) .. ")\n   " .. table.concat(item.reasons, ", "))
end
return table.concat(lines, "\n")
end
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
local W, H = 418, 330
function Core.viewport()
local viewport = Vector2.new(1280, 720)
pcall(function()
local camera = workspace.CurrentCamera
if camera and camera.ViewportSize then viewport = camera.ViewportSize end
end)
return viewport
end
local function screenSizeOf(inst, viewport, depth)
depth = depth or 0
if depth > 16 then return nil end
local okClass, class = pcall(function() return inst.ClassName end)
if not okClass then return nil end
if class == "ScreenGui" then return viewport.X, viewport.Y end
local okParent, parent = pcall(function() return inst.Parent end)
if not okParent or parent == nil then return nil end
local pw, ph = screenSizeOf(parent, viewport, depth + 1)
if pw == nil then return nil end
local okSize, size = pcall(function() return inst.Size end)
if not okSize or size == nil then return nil end
local okX, x = pcall(function() return size.X.Scale * pw + size.X.Offset end)
local okY, y = pcall(function() return size.Y.Scale * ph + size.Y.Offset end)
if not okX or not okY then return nil end
return x, y
end
function Core.auditInput()
local viewport = Core.viewport()
local found = {}
if not ui.gui then return found end
local ok, list = pcall(function() return ui.gui:GetDescendants() end)
if not ok or type(list) ~= "table" then return found end
for _, item in ipairs(list) do
local okClass, class = pcall(function() return item.ClassName end)
if okClass then
local isButton = (class == "TextButton" or class == "ImageButton" or class == "TextBox")
local isScroll = (class == "ScrollingFrame")
local isFrame = (class == "Frame" or class == "CanvasGroup")
if isButton or isScroll or isFrame then
local active, modal = false, false
pcall(function() active = item.Active == true end)
pcall(function() modal = item.Modal == true end)
local width, height = screenSizeOf(item, viewport)
local big = width ~= nil and height ~= nil
and width >= viewport.X * 0.95 and height >= viewport.Y * 0.95
if big and (active or modal or isButton or isScroll) then
table.insert(found, class .. " " .. tostring(item.Name) ..
" active=" .. tostring(active) .. " modal=" .. tostring(modal))
end
end
end
end
return found
end
local function flagOf(inst, name)
if not inst then return "n/a" end
local ok, value = pcall(function() return inst[name] end)
if not ok or value == nil then return "n/a" end
return tostring(value)
end
function Core.tapCheckText()
local viewport = Core.viewport()
local found = Core.auditInput()
local scaleText = "n/a"
if ui.scale then
pcall(function() scaleText = string.format("%.2f", ui.scale.Scale) end)
end
local line = "tap-through: screen " .. string.format("%.0fx%.0f", viewport.X, viewport.Y) ..
" | root ScreenGui active=" .. flagOf(ui.gui, "Active") ..
" modal=" .. flagOf(ui.gui, "Modal") ..
" interactable=" .. flagOf(ui.gui, "Interactable") ..
" | panel " .. tostring(W) .. "x" .. tostring(H) .. " scale " .. scaleText ..
" active=" .. flagOf(ui.main, "Active") ..
" modal=" .. flagOf(ui.main, "Modal") ..
" interactable=" .. flagOf(ui.main, "Interactable") ..
" | full-screen interactive=" .. tostring(#found)
if #found > 0 then
line = line .. " | offenders: " .. table.concat(found, "; ")
end
return line
end
function Core.runTapCheck()
local found = Core.auditInput()
local line = Core.tapCheckText()
if ui.tapResult then
ui.tapResult.Text = line
ui.tapResult.TextColor3 = (#found == 0) and COL.ok or COL.bad
end
log(line, (#found == 0) and COL.ok or COL.bad)
return line
end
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
Position = UDim2.new(1, -44, 0, 7),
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
mk("UIPadding", {
PaddingLeft = UDim.new(0, 8),
PaddingRight = UDim.new(0, 8),
PaddingTop = UDim.new(0, 8),
PaddingBottom = UDim.new(0, 8),
}, page)
mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, page)
local order = 0
return page, function() order += 1 return order end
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
pcall(function() gui.Active = false end)
pcall(function() gui.Modal = false end)
pcall(function() gui.Selectable = false end)
pcall(function() gui.Interactable = false end)
local main = mk("Frame", {
Name = "Panel",
Size = UDim2.fromOffset(W, H),
Position = UDim2.fromOffset(20, 80),
BackgroundColor3 = COL.bg,
BorderSizePixel = 0,
Active = true,
Modal = false,
Selectable = false,
Visible = true,
ClipsDescendants = true,
}, gui)
corner(main, 12)
stroke(main, COL.line)
ui.main = main
local scale = mk("UIScale", { Scale = 1 }, main)
ui.scale = scale
local function fit()
local viewport = Core.viewport()
local factor = math.min(viewport.X / (W + 30), viewport.Y / (H + 60))
scale.Scale = math.clamp(factor, 0.42, 1.05)
local shownW = W * scale.Scale
local maxX = math.max(4, viewport.X - shownW - 8)
local x = math.clamp(main.Position.X.Offset, 0, maxX)
local y = math.clamp(main.Position.Y.Offset, 0, math.max(4, viewport.Y - 48))
if x ~= main.Position.X.Offset or y ~= main.Position.Y.Offset then
main.Position = UDim2.fromOffset(x, y)
end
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
Active = true,
Modal = false,
Selectable = false,
}, main)
local dot = mk("Frame", {
Size = UDim2.fromOffset(7, 7),
Position = UDim2.fromOffset(12, 14),
BackgroundColor3 = COL.accent,
BorderSizePixel = 0,
}, bar)
corner(dot, 4)
label(bar, "Roll A Username  ·  dupe probe 2.0", {
Position = UDim2.fromOffset(26, 8),
Size = UDim2.new(1, -80, 0, 20),
Font = Enum.Font.GothamBold,
TextSize = 12,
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
local function togglePanel()
main.Visible = not main.Visible
end
local nowViewport = Core.viewport()
local orb = mk("TextButton", {
Name = "RAU_Orb",
Size = UDim2.fromOffset(44, 44),
Position = UDim2.fromOffset(math.max(4, nowViewport.X - 56), 14),
BackgroundColor3 = COL.accent,
BorderSizePixel = 0,
Text = "RAU",
Font = Enum.Font.GothamBold,
TextSize = 11,
TextColor3 = COL.text,
AutoButtonColor = false,
Active = true,
Selectable = false,
ZIndex = 20,
}, gui)
corner(orb, 22)
stroke(orb, COL.line)
ui.orb = orb
ui.togglePanel = togglePanel
local orbDragging, orbStart, orbStartPos, orbMoved = false, nil, nil, 0
pcall(function()
orb.InputBegan:Connect(function(input)
if input.UserInputType == Enum.UserInputType.Touch
or input.UserInputType == Enum.UserInputType.MouseButton1 then
orbDragging = true
orbStart = input.Position
orbStartPos = orb.Position
orbMoved = 0
end
end)
if UIS then
UIS.InputChanged:Connect(function(input)
if orbDragging and (input.UserInputType == Enum.UserInputType.MouseMovement
or input.UserInputType == Enum.UserInputType.Touch) then
local delta = input.Position - orbStart
orbMoved = math.max(orbMoved, math.abs(delta.X) + math.abs(delta.Y))
if orbStartPos then
orb.Position = UDim2.fromOffset(orbStartPos.X.Offset + delta.X, orbStartPos.Y.Offset + delta.Y)
end
end
end)
UIS.InputEnded:Connect(function(input)
if input.UserInputType == Enum.UserInputType.Touch
or input.UserInputType == Enum.UserInputType.MouseButton1 then
orbDragging = false
end
end)
end
orb.MouseButton1Click:Connect(function()
if orbMoved < 10 then togglePanel() end
orbMoved = 0
end)
end)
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
local nav = mk("Frame", {
Position = UDim2.fromOffset(10, 40),
Size = UDim2.fromOffset(82, H - 50),
BackgroundColor3 = COL.panel,
BorderSizePixel = 0,
}, main)
corner(nav, 8)
local content = mk("Frame", {
Position = UDim2.fromOffset(98, 40),
Size = UDim2.new(1, -108, 1, -50),
BackgroundTransparency = 1,
}, main)
local tabs, pages = {}, {}
local order = 0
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
for _, name in ipairs({ "Hook", "Args", "Dupe", "Log", "Dump" }) do
order += 1
local tabButton = button(nav, name, {
Size = UDim2.new(1, -12, 0, 26),
Position = UDim2.fromOffset(6, 6 + (order - 1) * 30),
BackgroundColor3 = COL.panel,
TextXAlignment = Enum.TextXAlignment.Left,
TextSize = 12,
}, function() showTab(name) end)
tabs[name] = tabButton
end
label(nav, "Right Shift\nhides this", {
Size = UDim2.new(1, -12, 0, 30),
Position = UDim2.new(0, 7, 1, -38),
TextSize = 10,
TextColor3 = COL.dim,
TextWrapped = true,
})
local hookPage = page("Hook")
local hookScroll, nextHook = scrollPage(hookPage)
hookScroll.Visible = true
ui.warning = label(hookScroll, "Run this on your own account, on a private server where you can.", {
Size = UDim2.new(1, -10, 0, 30),
TextSize = 10,
TextColor3 = COL.bad,
TextWrapped = true,
LayoutOrder = nextHook(),
})
ui.status = label(hookScroll, "Not started.", {
Size = UDim2.new(1, -10, 0, 30),
TextSize = 11,
TextColor3 = COL.dim,
TextWrapped = true,
LayoutOrder = nextHook(),
})
ui.remoteCount = label(hookScroll, "Remotes: 0", {
Size = UDim2.new(1, -10, 0, 18),
TextSize = 11,
LayoutOrder = nextHook(),
})
local hookRow = mk("Frame", { Size = UDim2.new(1, -10, 0, 30), BackgroundTransparency = 1, LayoutOrder = nextHook() }, hookScroll)
button(hookRow, "Scan and hook", {
Size = UDim2.fromOffset(112, 26),
BackgroundColor3 = COL.accent,
}, function()
Core.scanRemotes()
State.capture = true
Core.installHooks()
ui.refreshHook()
log("Capture on. Play one action by hand now.")
end)
button(hookRow, "Rescan", {
Position = UDim2.fromOffset(118, 0),
Size = UDim2.fromOffset(72, 26),
}, function()
Core.scanRemotes()
ui.refreshHook()
log("Rescan: " .. tostring(#State.remotes) .. " remotes.")
end)
button(hookRow, "Stop", {
Position = UDim2.fromOffset(196, 0),
Size = UDim2.fromOffset(56, 26),
}, function()
State.capture = false
ui.refreshHook()
log("Capture off.")
end)
local hookRow2 = mk("Frame", { Size = UDim2.new(1, -10, 0, 28), BackgroundTransparency = 1, LayoutOrder = nextHook() }, hookScroll)
button(hookRow2, "GetInventory", {
Size = UDim2.fromOffset(92, 26),
BackgroundColor3 = COL.panel2,
}, function()
Core.clearStop()
local info, err = Truth.snapshot()
ui.refreshHook()
if info then
log("Inventory: " .. info.summary)
else
log("Inventory failed: " .. tostring(err))
end
end)
ui.inventory = label(hookRow2, "inventory: unknown", {
Position = UDim2.fromOffset(98, 5),
Size = UDim2.new(1, -100, 0, 18),
TextSize = 10,
TextColor3 = COL.dim,
})
local checkRow = mk("Frame", { Size = UDim2.new(1, -10, 0, 28), BackgroundTransparency = 1, LayoutOrder = nextHook() }, hookScroll)
label(checkRow, "Tap-through check", {
Size = UDim2.new(1, -120, 0, 18),
Position = UDim2.fromOffset(0, 5),
TextSize = 10,
TextYAlignment = Enum.TextYAlignment.Center,
})
button(checkRow, "Check now", {
Position = UDim2.new(1, -106, 0, 1),
Size = UDim2.fromOffset(56, 24),
BackgroundColor3 = COL.panel2,
}, function()
Core.runTapCheck()
end)
pill(checkRow, function() return ui.tapCheckOn == true end, function(value)
ui.tapCheckOn = value
if value then Core.runTapCheck() end
end)
ui.tapResult = label(hookScroll, "tap-through: not checked yet", {
Size = UDim2.new(1, -10, 0, 0),
AutomaticSize = Enum.AutomaticSize.Y,
TextSize = 9,
TextColor3 = COL.dim,
TextWrapped = true,
Font = Enum.Font.Code,
LayoutOrder = nextHook(),
})
ui.candidates = label(hookScroll, "No candidate yet.", {
Size = UDim2.new(1, -10, 0, 0),
AutomaticSize = Enum.AutomaticSize.Y,
TextSize = 10,
TextWrapped = true,
Font = Enum.Font.Code,
TextColor3 = COL.text,
LayoutOrder = nextHook(),
})
local argsPage = page("Args")
local argsScroll, nextArgs = scrollPage(argsPage)
argsScroll.Visible = true
ui.idRow = mk("Frame", {
Size = UDim2.new(1, -10, 0, 28),
BackgroundTransparency = 1,
LayoutOrder = nextArgs(),
}, argsScroll)
ui.idLabel = label(ui.idRow, "first item id: unknown", {
Size = UDim2.new(1, -100, 0, 26),
TextSize = 10,
TextYAlignment = Enum.TextYAlignment.Center,
TextColor3 = COL.dim,
})
button(ui.idRow, "Refresh id", {
Position = UDim2.new(1, -92, 0, 0),
Size = UDim2.fromOffset(92, 26),
BackgroundColor3 = COL.accent,
}, function()
Core.clearStop()
local id, err = Core.refreshItemId()
ui.refreshArgs()
if id then
log("First item id: " .. safeToString(id))
else
log("No item id: " .. tostring(err))
end
end)
ui.argRows = {}
for index, row in ipairs(State.args) do
local holder = mk("Frame", {
Size = UDim2.new(1, -10, 0, 66),
BackgroundColor3 = COL.panel2,
BorderSizePixel = 0,
LayoutOrder = nextArgs(),
}, argsScroll)
corner(holder, 8)
local heading = label(holder, row.remote, {
Size = UDim2.new(1, -70, 0, 14),
Position = UDim2.fromOffset(8, 4),
TextSize = 10,
Font = Enum.Font.GothamBold,
})
local seen = label(holder, Core.shapesFor(row.remote), {
Size = UDim2.new(1, -70, 0, 12),
Position = UDim2.fromOffset(8, 17),
TextSize = 9,
TextColor3 = COL.dim,
})
local box = mk("TextBox", {
Position = UDim2.fromOffset(8, 32),
Size = UDim2.new(1, -74, 0, 22),
BackgroundColor3 = COL.panel,
BorderSizePixel = 0,
Text = row.text,
PlaceholderText = "1, {}",
Font = Enum.Font.Code,
TextSize = 10,
TextColor3 = COL.text,
TextXAlignment = Enum.TextXAlignment.Left,
ClearTextOnFocus = false,
}, holder)
corner(box, 6)
button(holder, "Send", {
Position = UDim2.new(1, -62, 0, 32),
Size = UDim2.fromOffset(54, 22),
BackgroundColor3 = COL.accent,
}, function()
Core.clearStop()
Core.sendArgs(index, box.Text)
ui.refreshArgs()
end)
local reply = label(holder, row.reply, {
Size = UDim2.new(1, -16, 0, 12),
Position = UDim2.fromOffset(8, 56),
TextSize = 9,
TextColor3 = COL.dim,
})
ui.argRows[index] = { heading = heading, seen = seen, box = box, reply = reply, holder = holder }
end
local dupePage = page("Dupe")
local dupeScroll, nextDupe = scrollPage(dupePage)
dupeScroll.Visible = true
label(dupeScroll, "Turn a test on, then press Run. One press is one test.", {
Size = UDim2.new(1, -10, 0, 24),
TextSize = 10,
TextColor3 = COL.dim,
TextWrapped = true,
LayoutOrder = nextDupe(),
})
ui.verdict = label(dupeScroll, "No test has run.", {
Size = UDim2.new(1, -10, 0, 40),
TextSize = 10,
TextColor3 = COL.warn,
TextWrapped = true,
LayoutOrder = nextDupe(),
})
ui.testRows = {}
for index, test in ipairs(State.tests) do
local row = mk("Frame", {
Size = UDim2.new(1, -10, 0, 36),
BackgroundColor3 = COL.panel2,
BorderSizePixel = 0,
LayoutOrder = nextDupe(),
}, dupeScroll)
corner(row, 8)
label(row, test.title, {
Position = UDim2.fromOffset(10, 9),
Size = UDim2.new(1, -150, 0, 18),
Font = Enum.Font.GothamMedium,
TextSize = 11,
})
button(row, "Run", {
Size = UDim2.fromOffset(56, 22),
Position = UDim2.new(1, -106, 0, 7),
BackgroundColor3 = COL.accent,
}, function()
Core.clearStop()
Core.runTest(test.id)
ui.refreshDupe()
end)
local _, paint = pill(row, function() return test.on end, function(value)
test.on = value
ui.refreshDupe()
end)
ui.testRows[index] = { row = row, paint = paint }
end
button(dupeScroll, "Clear stop", {
Size = UDim2.new(1, -10, 0, 26),
BackgroundColor3 = COL.panel,
LayoutOrder = nextDupe(),
}, function()
Core.clearStop()
ui.refreshDupe()
log("Stop cleared.")
end)
local logPage = page("Log")
local logScroll = scrollPage(logPage)
logScroll.Visible = true
ui.logScroll = logScroll
ui.logOrder = 0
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
local count = 0
for _, child in ipairs(ui.logScroll:GetChildren()) do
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
"  ·  capture " .. (State.capture and "on" or "off") ..
(State.stop and ("  ·  STOPPED: " .. State.stopReason) or "")
ui.status.TextColor3 = State.stop and COL.bad or (hooked and COL.ok or COL.warn)
ui.remoteCount.Text = "Remotes found: " .. tostring(#State.remotes) ..
"  ·  calls logged: " .. tostring(#State.calls)
ui.inventory.Text = State.lastSnapshot and ("inventory: " .. State.lastSnapshot.summary) or "inventory: unknown"
ui.candidates.Text = Core.rankText()
end
ui.refreshArgs = function()
local id = State.lastSnapshot and State.lastSnapshot.idOrder[1] or nil
ui.idLabel.Text = "first item id: " .. (id ~= nil and safeToString(id) or "unknown")
for index, parts in pairs(ui.argRows) do
local row = State.args[index]
if row then
parts.seen.Text = Core.shapesFor(row.remote)
parts.reply.Text = string.gsub(tostring(row.reply or ""), "\n", " ")
parts.reply.TextColor3 = row.ok == false and COL.bad or (row.ok and COL.ok or COL.dim)
end
end
end
ui.refreshDupe = function()
ui.verdict.Text = Core.verdictLine()
ui.verdict.TextColor3 = #State.results == 0 and COL.warn or COL.text
for index, parts in pairs(ui.testRows) do
if parts.paint then parts.paint() end
end
end
showTab("Hook")
ui.refreshHook()
ui.refreshArgs()
ui.refreshDupe()
pcall(function()
for _, item in ipairs(gui:GetDescendants()) do
local okClass, class = pcall(function() return item.ClassName end)
if okClass and (class == "Frame" or class == "CanvasGroup") then
if item ~= main and item ~= bar then
pcall(function() item.Active = false end)
pcall(function() item.Modal = false end)
pcall(function() item.Selectable = false end)
end
elseif okClass and (class == "ScrollingFrame" or class == "TextBox" or class == "TextLabel") then
pcall(function() item.Modal = false end)
end
end
end)
LOG_ADD("Ready. Place " .. tostring(game and game.PlaceId or "?") .. ". Press Scan and hook.", COL.ok)
return gui
end
function Core.buildUI()
return buildWindow()
end
local headless = (RAU_HEADLESS == true) or (_G ~= nil and _G.RAU_HEADLESS == true)
if headless then
pcall(function() _G.RAU_CORE = Core end)
return Core
end
local started = pcall(Core.buildUI)
if not started then
log("UI failed to build. This executor blocks CoreGui or Instance.")
end
