-- Modular in-game achievement reader and goal tracking (Hoard, Tank, extensible).
-- Uses SND 15.16+'s native Player.Achievements API first, with FFXIVClientStructs fallback.
local N = assert(Handler, "Load core.lua first")
local C = N.CFG

local HOARD_TIERS = {
    { tier = "I",   id = 1661, name = "For the Hoard I",   target = 1 },
    { tier = "II",  id = 1662, name = "For the Hoard II",  target = 100 },
    { tier = "III", id = 1663, name = "For the Hoard III", target = 1000 },
    { tier = "IV",  id = 1664, name = "For the Hoard IV",  target = 5000 },
    { tier = "V",   id = 2056, name = "For the Hoard V",   target = 10000 },
    { tier = "VI",  id = 3184, name = "For the Hoard VI",  target = 20000 },
    { tier = "VII", id = 3816, name = "For the Hoard VII", target = 30000 },
}

local BURIED_TIERS = {
    { tier = "I",  id = 1665, name = "The Trouble with Buried I",  target = 1 },
    { tier = "II", id = 1666, name = "The Trouble with Buried II", target = 100 },
}

local TANK_JOBS = {
    PLD = {
        abbr = "PLD", name = "Paladin", classJobId = 19,
        legacy = { tier = "Legacy", name = "But Somebody's Gotta Do It (Paladin)", target = 200 },
        tiers = {
            { tier = "I",   name = "Tank You, Paladin I",   target = 50 },
            { tier = "II",  name = "Tank You, Paladin II",  target = 100 },
            { tier = "III", name = "Tank You, Paladin III", target = 300 },
            { tier = "IV",  name = "Tank You, Paladin IV",  target = 500 },
            { tier = "V",   name = "Tank You, Paladin V",   target = 700 },
            { tier = "VI",  name = "Tank You, Paladin VI",  target = 900 },
        },
    },
    WAR = {
        abbr = "WAR", name = "Warrior", classJobId = 21,
        legacy = { tier = "Legacy", name = "But Somebody's Gotta Do It (Warrior)", target = 200 },
        tiers = {
            { tier = "I",   name = "Tank You, Warrior I",   target = 50 },
            { tier = "II",  name = "Tank You, Warrior II",  target = 100 },
            { tier = "III", name = "Tank You, Warrior III", target = 300 },
            { tier = "IV",  name = "Tank You, Warrior IV",  target = 500 },
            { tier = "V",   name = "Tank You, Warrior V",   target = 700 },
            { tier = "VI",  name = "Tank You, Warrior VI",  target = 900 },
        },
    },
    DRK = {
        abbr = "DRK", name = "Dark Knight", classJobId = 32,
        legacy = { tier = "Legacy", name = "But Somebody's Gotta Do It (Dark Knight)", target = 200 },
        tiers = {
            { tier = "I",   name = "Tank You, Dark Knight I",   target = 50 },
            { tier = "II",  name = "Tank You, Dark Knight II",  target = 100 },
            { tier = "III", name = "Tank You, Dark Knight III", target = 300 },
            { tier = "IV",  name = "Tank You, Dark Knight IV",  target = 500 },
            { tier = "V",   name = "Tank You, Dark Knight V",   target = 700 },
            { tier = "VI",  name = "Tank You, Dark Knight VI",  target = 900 },
        },
    },
    GNB = {
        abbr = "GNB", name = "Gunbreaker", classJobId = 37,
        legacy = nil, -- Gunbreaker has no "But Somebody's Gotta Do It" achievement.
        tiers = {
            { tier = "I",   name = "Tank You, Gunbreaker I",   target = 100 },
            { tier = "II",  name = "Tank You, Gunbreaker II",  target = 200 },
            { tier = "III", name = "Tank You, Gunbreaker III", target = 300 },
            { tier = "IV",  name = "Tank You, Gunbreaker IV",  target = 500 },
            { tier = "V",   name = "Tank You, Gunbreaker V",   target = 700 },
            { tier = "VI",  name = "Tank You, Gunbreaker VI",  target = 900 },
        },
    },
}

N.achievements = {
    ready = false,
    available = false,
    backend = nil,
    modules = {},
    moduleOrder = {},
    idByName = {},
    localNameById = {},
    watchNames = {},
    hoard = nil,
    tank = nil,
    pendingRefresh = {},
    prompted = {},
    lastQueryAt = -1,
}
local A = N.achievements
local bridge = nil

for _, entry in ipairs(HOARD_TIERS) do if entry.id then A.idByName[entry.name] = entry.id end end
for _, entry in ipairs(BURIED_TIERS) do if entry.id then A.idByName[entry.name] = entry.id end end

local function SliceTiers(tiers, maxTier)
    local out = {}
    for _, entry in ipairs(tiers) do
        out[#out + 1] = entry
        if maxTier and entry.tier == maxTier then break end
    end
    return out
end

local function MakeArray(elemType, ...)
    local Array = luanet.import_type("System.Array")
    local n = select("#", ...)
    local arr = Array.CreateInstance(elemType, n)
    for i = 1, n do
        local v = select(i, ...)
        if v ~= nil then arr:SetValue(v, i - 1) end
    end
    return arr
end

local function ToInt64(v)
    local Convert = luanet.import_type("System.Convert")
    return Convert.ToInt64(v)
end

local function GetBindingFlags(spec)
    local Enum = luanet.import_type("System.Enum")
    return Enum.Parse(N.FindType("System.Reflection.BindingFlags"), spec)
end

local function ParseEnumInt(enumType, memberName, fallback)
    local ok, val = pcall(function()
        local Enum = luanet.import_type("System.Enum")
        local Convert = luanet.import_type("System.Convert")
        return tonumber(Convert.ToInt64(Enum.Parse(enumType, memberName)))
    end)
    return ok and val ~= nil and val or fallback
end

local function RateLimitWait()
    local delay = C.AchievementQueryDelay or 0.5
    if A.lastQueryAt >= 0 then
        local since = os.clock() - A.lastQueryAt
        if since >= 0 and since < delay then N.Sleep(delay - since) end
    end
end

function N.DumpAchievementDiagnostics(reason)
    local out = { "Handler achievement diagnostics: " .. tostring(reason) }
    local function add(s) out[#out + 1] = tostring(s) end
    local ok, flags = pcall(GetBindingFlags, "Public, NonPublic, Static, Instance, DeclaredOnly")
    if ok then
        local function dumpType(typeName, filter)
            add("\n=== " .. typeName .. " ===")
            local t = N.FindType(typeName, true)
            if not t then add("NOT FOUND"); return end
            local function match(n) return not filter or n:lower():find(filter, 1, true) end
            for f in luanet.each(t:GetFields(flags)) do
                if match(f.Name) then add("  F " .. f.FieldType.Name .. " " .. f.Name) end
            end
            for p in luanet.each(t:GetProperties(flags)) do
                if match(p.Name) then add("  P " .. p.PropertyType.Name .. " " .. p.Name) end
            end
            for m in luanet.each(t:GetMethods(flags)) do
                if not m.IsSpecialName and match(m.Name) then
                    local ps = {}
                    for par in luanet.each(m:GetParameters()) do
                        ps[#ps + 1] = par.ParameterType.Name .. " " .. par.Name
                    end
                    add("  M " .. (m.IsStatic and "static " or "") .. m.ReturnType.Name .. " " .. m.Name .. "(" .. table.concat(ps, ", ") .. ")")
                end
            end
        end
        pcall(dumpType, "FFXIVClientStructs.FFXIV.Client.Game.UI.Achievement")
        pcall(dumpType, "FFXIVClientStructs.FFXIV.Client.Game.UI.UIState", "achiev")
        pcall(dumpType, "FFXIVClientStructs.FFXIV.Client.UI.Agent.AgentAchievement")
    end
    for _, line in ipairs(out) do pcall(N.LogOnly, line) end
    local saved, path = pcall(function()
        local p = Svc.PluginInterface.ConfigDirectory.FullName .. "\\Handler-ach-diag.txt"
        local f = assert(io.open(p, "w"))
        f:write(table.concat(out, "\n"), "\n")
        f:close()
        return p
    end)
    if saved then N.LogOnly("Achievement diagnostics written to " .. path) end
end

-- Preferred backend: SND 15.16+'s native Player.Achievements wrapper (completely headless).
local function BuildNativePlayerBridge()
    local ok, ach = pcall(function() return Player and Player.Achievements end)
    if not ok or ach == nil then return nil end
    local hasReq, reqVal = pcall(function() return ach.RequestProgress end)
    if not hasReq or reqVal == nil then return nil end

    return {
        kind = "Player.Achievements",
        canQueryProgress = true,
        ensureLoaded = function() return ach end,
        isComplete = function(_, id)
            if not ach.IsLoaded then
                ach:RequestCompleted()
                N.WaitUntil(function() return ach.IsLoaded end, C.AchievementTimeout, "completed achievements")
            end
            return ach:IsComplete(id)
        end,
        queryProgress = function(_, id)
            RateLimitWait()
            local gotCur, gotMax = nil, nil
            local timeout = C.AchievementTimeout or 10
            local qOk, qErr = pcall(function()
                local t = 0
                while not ach:RequestProgress(id) do
                    N.Sleep(0.5)
                    t = t + 0.5
                    if t >= math.max(6, timeout) then return end
                end
                A.lastQueryAt = os.clock()
                t = 0
                while t < timeout do
                    N.Sleep(0.2)
                    t = t + 0.2
                    local pr = ach.Progress
                    if pr ~= nil and pr.IsLoaded and tonumber(pr.Id) == id then
                        gotCur = tonumber(pr.Current)
                        local mOk, mVal = pcall(function() return tonumber(pr.Max) end)
                        if mOk and mVal and mVal > 0 then gotMax = mVal end
                        return
                    end
                end
            end)
            if not qOk then
                N.LogOnly("Player.Achievements query error for ID " .. tostring(id) .. ": " .. tostring(qErr))
            end
            return gotCur, gotMax
        end,
    }
end

-- Fallback backend for older SND builds (<15.16): DynamicMethod bridge to FFXIVClientStructs.
local function BuildClientStructsBridge()
    pcall(luanet.load_assembly, "System.Reflection.Emit.Lightweight")
    local TypeT = N.FindType("System.Type")
    local ObjT = N.FindType("System.Object")
    local StrT = N.FindType("System.String")
    local BoolT = N.FindType("System.Boolean")
    local Int32T = N.FindType("System.Int32")
    local UInt32T = N.FindType("System.UInt32")
    local Int64T = N.FindType("System.Int64")
    local UInt16T = N.FindType("System.UInt16")
    local ByteT = N.FindType("System.Byte")
    local VoidT = N.FindType("System.Void")
    local ModuleT = N.FindType("System.Reflection.Module")
    local MethodInfoT = N.FindType("System.Reflection.MethodInfo")
    local FieldInfoT = N.FindType("System.Reflection.FieldInfo")
    local DynamicMethodT = N.FindType("System.Reflection.Emit.DynamicMethod")
    local OpCodesT = N.FindType("System.Reflection.Emit.OpCodes")
    local OpCodeT = N.FindType("System.Reflection.Emit.OpCode")
    local ILGenT = N.FindType("System.Reflection.Emit.ILGenerator")
    local LabelT = N.FindType("System.Reflection.Emit.Label")

    local achType = N.FindType("FFXIVClientStructs.FFXIV.Client.Game.UI.Achievement")
    local uiStateType = N.FindType("FFXIVClientStructs.FFXIV.Client.Game.UI.UIState", true)
    local allFlags = GetBindingFlags("Public, NonPublic, Static, Instance")
    local instFlags = GetBindingFlags("Public, NonPublic, Instance")
    local staticFlags = GetBindingFlags("Public, NonPublic, Static")

    local dmCtor = assert(
        DynamicMethodT:GetConstructor(MakeArray(TypeT, StrT, TypeT, TypeT:MakeArrayType(), ModuleT, BoolT)),
        "DynamicMethod constructor unavailable"
    )
    local emit0 = assert(ILGenT:GetMethod("Emit", MakeArray(TypeT, OpCodeT)))
    local emitM = assert(ILGenT:GetMethod("Emit", MakeArray(TypeT, OpCodeT, MethodInfoT)))
    local emitF = assert(ILGenT:GetMethod("Emit", MakeArray(TypeT, OpCodeT, FieldInfoT)))
    local emitL = assert(ILGenT:GetMethod("Emit", MakeArray(TypeT, OpCodeT, LabelT)))

    local function Op(name)
        return assert(OpCodesT:GetField(name), "Missing OpCode: " .. name):GetValue(nil)
    end
    local OP_CALL = Op("Call")
    local OP_LDFLD = Op("Ldfld")
    local OP_LDFLDA = Op("Ldflda")
    local OP_LDARG0 = Op("Ldarg_0")
    local OP_LDARG1 = Op("Ldarg_1")
    local OP_CONVI = Op("Conv_I")
    local OP_CONVI4 = Op("Conv_I4")
    local OP_CONVI8 = Op("Conv_I8")
    local OP_CONVU8 = Op("Conv_U8")
    local OP_DUP = Op("Dup")
    local OP_POP = Op("Pop")
    local OP_BRFALSE_S = Op("Brfalse_S")
    local OP_LDCI4_0 = Op("Ldc_I4_0")
    local OP_RET = Op("Ret")

    local function NewDM(name, retType, paramTypes, mod)
        return dmCtor:Invoke(MakeArray(ObjT, name, retType, paramTypes, mod or achType.Module, true))
    end
    local function Emit0(il, op) emit0:Invoke(il, MakeArray(ObjT, op)) end
    local function EmitM(il, op, m) emitM:Invoke(il, MakeArray(ObjT, op, m)) end
    local function EmitF(il, op, f) emitF:Invoke(il, MakeArray(ObjT, op, f)) end
    local function EmitL(il, op, l) emitL:Invoke(il, MakeArray(ObjT, op, l)) end

    local function FindMember(t, names, flags)
        for _, n in ipairs(names) do
            local f = t:GetField(n, flags)
            if f ~= nil then return { kind = "field", info = f, valueType = f.FieldType } end
            local p = t:GetProperty(n, flags)
            if p ~= nil then
                local g = p:GetGetMethod(true)
                if g ~= nil then return { kind = "method", info = g, valueType = p.PropertyType } end
            end
        end
        return nil
    end

    local function FindMethod(t, names, flags, paramCount, intParam)
        local wanted = {}
        for _, n in ipairs(names) do wanted[n] = true end
        for m in luanet.each(t:GetMethods(flags)) do
            if wanted[m.Name] and not m.IsGenericMethodDefinition then
                local ps = m:GetParameters()
                if ps.Length == paramCount then
                    if not intParam then return m end
                    local pt = ps[0].ParameterType
                    if pt == Int32T or pt == UInt32T then return m end
                end
            end
        end
        return nil
    end

    local function WrapIntReader(label, member)
        if not member then return nil end
        local dm = NewDM(label, Int64T, MakeArray(TypeT, Int64T))
        local il = dm:GetILGenerator()
        local isStatic = (member.kind == "field" and member.info.IsStatic)
            or (member.kind == "method" and member.info.IsStatic)
        if not isStatic then
            Emit0(il, OP_LDARG0)
            Emit0(il, OP_CONVI)
        end
        if member.kind == "field" then EmitF(il, OP_LDFLD, member.info) else EmitM(il, OP_CALL, member.info) end
        local vt = member.valueType
        local unsigned = (vt == UInt32T or vt == UInt16T or vt == ByteT)
        Emit0(il, unsigned and OP_CONVU8 or OP_CONVI8)
        Emit0(il, OP_RET)
        return function(ptr)
            return tonumber(dm:Invoke(nil, MakeArray(ObjT, ToInt64(ptr))))
        end
    end

    local function WrapBoolCall(label, method, hasIntArg)
        if not method then return nil end
        local params = hasIntArg and MakeArray(TypeT, Int64T, Int64T) or MakeArray(TypeT, Int64T)
        local dm = NewDM(label, BoolT, params)
        local il = dm:GetILGenerator()
        if not method.IsStatic then
            Emit0(il, OP_LDARG0)
            Emit0(il, OP_CONVI)
        end
        if hasIntArg then
            Emit0(il, OP_LDARG1)
            Emit0(il, OP_CONVI4)
        end
        EmitM(il, OP_CALL, method)
        Emit0(il, OP_RET)
        if hasIntArg then
            return function(ptr, id)
                return dm:Invoke(nil, MakeArray(ObjT, ToInt64(ptr), ToInt64(id))) == true
            end
        end
        return function(ptr)
            return dm:Invoke(nil, MakeArray(ObjT, ToInt64(ptr))) == true
        end
    end

    local function WrapVoidCall(label, method, hasIntArg)
        if not method then return nil end
        local params = hasIntArg and MakeArray(TypeT, Int64T, Int64T) or MakeArray(TypeT, Int64T)
        local dm = NewDM(label, VoidT, params)
        local il = dm:GetILGenerator()
        if not method.IsStatic then
            Emit0(il, OP_LDARG0)
            Emit0(il, OP_CONVI)
        end
        if hasIntArg then
            Emit0(il, OP_LDARG1)
            Emit0(il, OP_CONVI4)
        end
        EmitM(il, OP_CALL, method)
        Emit0(il, OP_RET)
        if hasIntArg then
            return function(ptr, id)
                dm:Invoke(nil, MakeArray(ObjT, ToInt64(ptr), ToInt64(id)))
            end
        end
        return function(ptr)
            dm:Invoke(nil, MakeArray(ObjT, ToInt64(ptr)))
        end
    end

    local getPtr
    local achInst = FindMethod(achType, { "Instance" }, staticFlags, 0, false)
    if achInst then
        local dm = NewDM("Handler_AchPtr", Int64T, MakeArray(TypeT))
        local il = dm:GetILGenerator()
        EmitM(il, OP_CALL, achInst)
        Emit0(il, OP_CONVI8)
        Emit0(il, OP_RET)
        getPtr = function() return tonumber(dm:Invoke(nil, nil)) or 0 end
    elseif uiStateType then
        local uiInst = FindMethod(uiStateType, { "Instance" }, staticFlags, 0, false)
        local achField = uiStateType:GetField("Achievement", instFlags)
        assert(uiInst and achField, "Neither Achievement.Instance() nor UIState.Achievement found")
        local dm = NewDM("Handler_UIStateAchPtr", Int64T, MakeArray(TypeT), uiStateType.Module)
        local il = dm:GetILGenerator()
        local lblNull = il:DefineLabel()
        EmitM(il, OP_CALL, uiInst)
        Emit0(il, OP_DUP)
        EmitL(il, OP_BRFALSE_S, lblNull)
        EmitF(il, OP_LDFLDA, achField)
        Emit0(il, OP_CONVI8)
        Emit0(il, OP_RET)
        il:MarkLabel(lblNull)
        Emit0(il, OP_POP)
        Emit0(il, OP_LDCI4_0)
        Emit0(il, OP_CONVI8)
        Emit0(il, OP_RET)
        getPtr = function() return tonumber(dm:Invoke(nil, nil)) or 0 end
    else
        error("Achievement singleton accessor unavailable")
    end

    local isCompleteMethod = FindMethod(achType, { "IsComplete", "IsAchievementComplete" }, instFlags, 1, true)
    assert(isCompleteMethod, "Achievement.IsComplete method not found")

    local isLoadedMethod = FindMethod(achType, { "IsLoaded" }, instFlags, 0, false)
    local stateMember = FindMember(achType, { "State" }, instFlags)
    local loadedStateVal = stateMember and ParseEnumInt(stateMember.valueType, "Loaded", 2) or 2
    local requestListMethod = FindMethod(achType, { "RequestAchievementList", "RequestCompletedAchievements", "RequestAchievements" }, allFlags, 0, false)

    local requestProgressMethod = FindMethod(achType, { "RequestAchievementProgress", "RequestProgress" }, instFlags, 1, true)
    local progressStateMember = FindMember(achType, { "ProgressRequestState", "ProgressState" }, instFlags)
    local progressLoadedVal = progressStateMember and ParseEnumInt(progressStateMember.valueType, "Loaded", 2) or 2
    local progressCurrentMember = FindMember(achType, { "ProgressCurrent", "CurrentProgress" }, instFlags)
    local progressMaxMember = FindMember(achType, { "ProgressMax", "MaxProgress" }, instFlags)
    local progressIdMember = FindMember(achType, { "ProgressRequestId", "ProgressAchievementId", "ProgressId" }, instFlags)

    local readState = WrapIntReader("Handler_AchState", stateMember)
    local callIsLoaded = WrapBoolCall("Handler_AchLoaded", isLoadedMethod, false)
    local requestList = WrapVoidCall("Handler_AchReqList", requestListMethod, false)
    local isCompleteFn = WrapBoolCall("Handler_AchIsComplete", isCompleteMethod, true)
    local callReqProg = WrapVoidCall("Handler_AchReqProg", requestProgressMethod, true)
    local readProgState = WrapIntReader("Handler_AchProgState", progressStateMember)
    local readProgCur = WrapIntReader("Handler_AchProgCur", progressCurrentMember)
    local readProgMax = WrapIntReader("Handler_AchProgMax", progressMaxMember)
    local readProgId = WrapIntReader("Handler_AchProgId", progressIdMember)
    local hasLoadedCheck = (callIsLoaded ~= nil or readState ~= nil)
    local canQueryProgress = (callReqProg ~= nil and readProgState ~= nil and readProgCur ~= nil and readProgMax ~= nil)

    local function isLoaded(ptr)
        if callIsLoaded then return callIsLoaded(ptr) end
        if readState then return readState(ptr) == loadedStateVal end
        return false
    end

    return {
        kind = "FFXIVClientStructs",
        canQueryProgress = canQueryProgress,
        ensureLoaded = function()
            local ptr = getPtr()
            assert(ptr and ptr ~= 0, "Achievement instance pointer is null")
            if hasLoadedCheck and isLoaded(ptr) then return ptr end
            if requestList then
                pcall(requestList, ptr)
                if hasLoadedCheck and N.WaitFor(function() return isLoaded(ptr) end, 3) then
                    return ptr
                end
            end
            assert(N.Free(), "Cannot open /achievements while busy")
            local wasOpen = Addons.GetAddon("Achievement").Ready
            if not wasOpen then
                N.LogOnly("Loading achievement data via /achievements")
                yield("/achievements")
            end
            local loaded = N.WaitFor(function()
                if hasLoadedCheck then return isLoaded(ptr) end
                return Addons.GetAddon("Achievement").Ready
            end, C.AchievementTimeout)
            if not wasOpen then
                N.WaitFor(function() return Addons.GetAddon("Achievement").Ready end, 3)
                if Addons.GetAddon("Achievement").Ready then
                    yield("/callback Achievement true -1")
                    N.WaitFor(function() return not Addons.GetAddon("Achievement").Ready end, 5)
                end
            end
            assert(loaded, "Timed out waiting for achievement data to load")
            return ptr
        end,
        isComplete = function(ptr, id)
            return isCompleteFn(ptr, id)
        end,
        queryProgress = function(ptr, id)
            if not canQueryProgress then return nil, nil end
            RateLimitWait()
            callReqProg(ptr, id)
            A.lastQueryAt = os.clock()
            N.Sleep(0.2)
            local deadline = os.time() + (C.AchievementTimeout or 10)
            while os.time() < deadline do
                local st = readProgState(ptr)
                local idOk = (not readProgId) or (readProgId(ptr) == id)
                if st == progressLoadedVal and idOk then
                    return readProgCur(ptr), readProgMax(ptr)
                end
                N.Sleep(0.15)
            end
            N.LogOnly("Achievement progress query timed out for ID " .. tostring(id))
            return nil, nil
        end,
    }
end

-- Resolve English achievement names -> numeric Excel RowIds (works on all client languages).
local function ResolveAchievementIds(wantedNames)
    local idByName = {}
    local remaining = 0
    for name in pairs(wantedNames) do
        if A.idByName[name] then
            idByName[name] = A.idByName[name]
        else
            remaining = remaining + 1
        end
    end

    if remaining > 0 then
        local ok = pcall(function()
            local TypeT = N.FindType("System.Type")
            local ObjT = N.FindType("System.Object")
            local Enum = luanet.import_type("System.Enum")
            local achRowType = N.FindType("Lumina.Excel.Sheets.Achievement", true)
                or N.FindType("Lumina.Excel.GeneratedSheets.Achievement", true)
            assert(achRowType, "Lumina Achievement sheet type unavailable")
            local langType = N.FindType("Dalamud.Game.ClientLanguage", true)
            local english = langType and Enum.Parse(langType, "English") or nil

            local dataType = Svc.Data:GetType()
            local bestMethod
            for m in luanet.each(dataType:GetMethods()) do
                if m.Name == "GetExcelSheet" and m.IsGenericMethodDefinition and m:GetGenericArguments().Length == 1 then
                    local ps = m:GetParameters()
                    if not bestMethod or (ps.Length > 0 and english ~= nil) then
                        bestMethod = m
                        if ps.Length >= 1 then
                            local pt = ps[0].ParameterType
                            if pt == langType or (pt.IsGenericType and pt:GetGenericArguments()[0] == langType) then
                                break
                            end
                        end
                    end
                end
            end
            assert(bestMethod, "Svc.Data.GetExcelSheet<T> not found")
            local closed = bestMethod:MakeGenericMethod(MakeArray(TypeT, achRowType))
            local ps = closed:GetParameters()
            local args = MakeArray(ObjT)
            if ps.Length > 0 then
                local Array = luanet.import_type("System.Array")
                args = Array.CreateInstance(ObjT, ps.Length)
                for i = 0, ps.Length - 1 do
                    local pt = ps[i].ParameterType
                    if english ~= nil and (pt == langType or (pt.IsGenericType and pt:GetGenericArguments()[0] == langType)) then
                        args:SetValue(english, i)
                    end
                end
            end
            local sheet = assert(closed:Invoke(Svc.Data, args), "Achievement sheet returned nil")
            for row in luanet.each(sheet) do
                local name = tostring(row.Name)
                if wantedNames[name] and not idByName[name] then
                    local id = tonumber(row.RowId)
                    if id and id > 0 then
                        idByName[name] = id
                        A.idByName[name] = id
                        remaining = remaining - 1
                        if remaining == 0 then break end
                    end
                end
            end
        end)

        -- Fallback 1: SND Excel.GetSheet if available.
        if (not ok or remaining > 0) and Excel and type(Excel.GetSheet) == "function" then
            pcall(function()
                local sheet = Excel.GetSheet("Achievement")
                for row in luanet.each(sheet) do
                    local name = tostring(row:GetProperty("Name"))
                    if wantedNames[name] and not idByName[name] then
                        local id = tonumber(row.RowId)
                        if not id then
                            local idOk, propId = pcall(function() return row:GetProperty("RowId") end)
                            if idOk then id = tonumber(propId) end
                        end
                        if id and id > 0 then
                            idByName[name] = id
                            A.idByName[name] = id
                            remaining = remaining - 1
                            if remaining == 0 then break end
                        end
                    end
                end
            end)
        end

        -- Fallback 2: direct Excel.GetRow scan (works on English clients with zero reflection).
        if remaining > 0 and Excel and type(Excel.GetRow) == "function" then
            pcall(function()
                for id = 1, 5000 do
                    local row = Excel.GetRow("Achievement", id)
                    if row ~= nil then
                        local name = tostring(row:GetProperty("Name"))
                        if wantedNames[name] and not idByName[name] then
                            idByName[name] = id
                            A.idByName[name] = id
                            remaining = remaining - 1
                            if remaining == 0 then break end
                        end
                    end
                end
            end)
        end
    end

    -- Cache client-localized names for chat matching.
    for name, id in pairs(idByName) do
        if not A.localNameById[id] then
            local locOk, locName = pcall(function()
                local row = Excel.GetRow("Achievement", id)
                return row and tostring(row:GetProperty("Name")) or nil
            end)
            A.localNameById[id] = (locOk and locName and locName ~= "") and locName or name
        end
    end
    if remaining > 0 then
        N.LogOnly("Unresolved achievement IDs remaining: " .. tostring(remaining))
    end
    return idByName
end

local function RegisterWatchNames(active, idByName, moduleKey)
    for _, spec in ipairs(active) do
        local id = spec.id or idByName[spec.name]
        if id then
            local watchName = A.localNameById[id] or spec.name
            A.watchNames[watchName] = moduleKey
            A.watchNames[spec.name] = moduleKey
        end
    end
end

local function EvaluateChain(ctx, tiers, targetTier, idByName, moduleKey)
    local active = SliceTiers(tiers, targetTier)
    local lastTier = active[#active]
    RegisterWatchNames(active, idByName, moduleKey)

    local native = bridge.kind == "Player.Achievements"
    local current, progressCap, probeId
    if native then
        -- The highest tier can report progress beyond the configured target.
        local probe = tiers[#tiers]
        if not (probe.id or idByName[probe.name]) then probe = lastTier end
        probeId = probe.id or idByName[probe.name]
        if probeId then
            current, progressCap = bridge.queryProgress(ctx, probeId)
            progressCap = progressCap or probe.target
        end
    end

    local results = {}
    local nextTier = nil
    for _, spec in ipairs(active) do
        local id = spec.id or idByName[spec.name]
        local complete = false
        if current ~= nil then
            complete = current >= spec.target
        elseif id then
            complete = bridge.isComplete(ctx, id) == true
        else
            N.LogOnly("Achievement not found in Excel sheet: " .. spec.name)
        end
        local item = {
            tier = spec.tier,
            name = spec.name,
            id = id,
            target = spec.target,
            complete = complete,
        }
        results[#results + 1] = item
        if not complete and not nextTier then nextTier = item end
    end

    if not native and nextTier and nextTier.id then
        probeId = nextTier.id
        current, progressCap = bridge.queryProgress(ctx, probeId)
        if not progressCap or progressCap <= 0 then progressCap = nextTier.target end
    end
    local nextTarget = nextTier and nextTier.target or lastTier.target
    if nextTier and nextTier.id == probeId and progressCap then nextTarget = progressCap end
    return {
        complete = nextTier == nil,
        current = current, -- A completion flag alone only establishes a lower bound.
        progressCap = progressCap,
        nextTarget = nextTarget,
        target = lastTier.target,
        nextRemaining = not nextTier and 0 or (current and math.max(0, nextTarget - current)),
        remaining = not nextTier and 0 or (current and math.max(0, lastTier.target - current)),
        nextTier = nextTier,
        tiers = results,
    }
end

local function FormatChain(chain, label)
    if not chain then return label .. ": unavailable" end
    if chain.complete then
        if chain.current == nil then return string.format("%s: Complete (target %d)", label, chain.target) end
        return string.format("%s: Complete (%d/%d)", label, chain.current, chain.target)
    end
    local nextName = chain.nextTier and chain.nextTier.name or label
    if chain.current ~= nil then
        local extra = (chain.target and chain.target > chain.nextTarget)
            and (", final target " .. tostring(chain.target)) or ""
        return string.format("%s: %d / %d%s", nextName, chain.current, chain.nextTarget, extra)
    end
    return nextName .. ": incomplete (count unavailable)"
end

function N.PromptSeriesComplete(key, title, message)
    if A.prompted[key] then return end
    A.prompted[key] = true
    local banner = "[Handler] " .. title .. " - " .. message
    Dalamud.Log(banner)
    pcall(function() Svc.Chat:Print(banner) end)
    pcall(function()
        if Svc.Toasts and Svc.Toasts.ShowQuest then
            Svc.Toasts:ShowQuest(title .. ": " .. message)
        elseif Svc.Toasts and Svc.Toasts.ShowNormal then
            Svc.Toasts:ShowNormal(title .. ": " .. message)
        end
    end)
end

function N.CurrentClassJobId()
    local ok, id = pcall(function()
        if Player and Player.Job and Player.Job.Id then return tonumber(Player.Job.Id) end
        local lp = (Svc.Objects and Svc.Objects.LocalPlayer) or (Svc.ClientState and Svc.ClientState.LocalPlayer)
        if lp and lp.ClassJob then return tonumber(lp.ClassJob.RowId) end
    end)
    return ok and id or nil
end

function N.SwitchToTankJob(job)
    if not job then return false end
    if N.CurrentClassJobId() == job.classJobId then return true end
    local gs = C.TankGearsets and C.TankGearsets[job.abbr]
    if not gs or gs == "" then
        N.Log("Tank job switch needed: switch to " .. job.name .. " (" .. job.abbr .. ") or set TankGearsets." .. job.abbr .. " in config.lua")
        return false
    end
    N.WaitUntil(N.Free, 30, "Ready to switch job")
    N.Log("Switching job to " .. job.name .. " (" .. job.abbr .. ") via gearset " .. tostring(gs))
    yield("/gearset change " .. tostring(gs))
    N.Sleep(1)
    return N.WaitFor(function() return N.CurrentClassJobId() == job.classJobId end, 5)
end

function N.RegisterAchievementModule(key, def)
    if not A.modules[key] then A.moduleOrder[#A.moduleOrder + 1] = key end
    A.modules[key] = def
end

function N.EvaluateHoardAchievements(ctx)
    local tracking = C.EnableHoardAchievements
    local stopForMode = C.EnableHoH and C.StopOnAchievement
    local needHoard = tracking or not C.SixthSense
    local needBuried = (tracking and C.RequireSixthSense) or (stopForMode and C.SixthSense)
    local wanted = {}
    if needHoard then
        for _, tier in ipairs(HOARD_TIERS) do wanted[tier.name] = true end
    end
    if needBuried then
        for _, tier in ipairs(BURIED_TIERS) do wanted[tier.name] = true end
    end
    local ids = ResolveAchievementIds(wanted)
    local target = tracking and C.HoardTargetTier or "VII"
    local forTheHoard = needHoard and EvaluateChain(ctx, HOARD_TIERS, target, ids, "hoard") or nil
    local buried = needBuried and EvaluateChain(ctx, BURIED_TIERS, "II", ids, "hoard") or nil
    local complete = tracking and forTheHoard.complete and (not C.RequireSixthSense or buried.complete)
    local modeComplete = false
    if stopForMode then
        local tiers = C.SixthSense and BURIED_TIERS or HOARD_TIERS
        local final = tiers[#tiers]
        local chain = C.SixthSense and buried or forTheHoard
        chain.stopTarget = final.target
        RegisterWatchNames({final}, ids, "hoard")
        if chain.current ~= nil then
            modeComplete = chain.current >= final.target
        elseif chain.complete then
            -- A lower configured tier can already be earned while the mode's final tier is pending.
            modeComplete = chain.target == final.target or bridge.isComplete(ctx, final.id)
        end
    end
    local state = {
        complete = complete or (not tracking and modeComplete),
        forTheHoard = forTheHoard,
        troubleWithBuried = buried,
        needsSixthSense = buried and not buried.complete or false,
    }
    A.hoard = state
    local parts = {}
    if forTheHoard then parts[#parts + 1] = FormatChain(forTheHoard, "For the Hoard") end
    if buried then parts[#parts + 1] = FormatChain(buried, "The Trouble with Buried") end
    N.Log("Hoard achievements -> " .. table.concat(parts, " | "))

    if complete then
        C.EnableHoH = false
        N.PromptSeriesComplete(
            "hoard",
            "Hoard Achievements Complete",
            "All configured Hoard achievements are completed. HoH farming has been disabled for this session."
        )
    elseif modeComplete then
        C.EnableHoH = false
        N.Log("Final achievement for this HoH mode is complete. HoH disabled for this session.")
    end
    return state
end

function N.EvaluateTankAchievements(ctx)
    local order = C.TankJobPriority or { "PLD", "WAR", "DRK", "GNB" }
    local wanted = {}
    for _, abbr in ipairs(order) do
        local job = TANK_JOBS[abbr]
        if job then
            if C.IncludeLegacyTankMounts and job.legacy then wanted[job.legacy.name] = true end
            for _, t in ipairs(job.tiers) do wanted[t.name] = true end
        end
    end
    local ids = ResolveAchievementIds(wanted)

    local jobs = {}
    local selected = nil
    local checkedJobs = 0
    for _, abbr in ipairs(order) do
        local job = TANK_JOBS[abbr]
        if not job then
            N.Log("Unknown tank abbreviation in TankJobPriority: " .. tostring(abbr))
        else
            checkedJobs = checkedJobs + 1
            local legacy = (C.IncludeLegacyTankMounts and job.legacy)
                and EvaluateChain(ctx, { job.legacy }, nil, ids, "tank") or nil
            local tankYou = EvaluateChain(ctx, job.tiers, C.TankTargetTier, ids, "tank")
            local needsLegacy = legacy ~= nil and not legacy.complete
            local needsTankYou = not tankYou.complete
            local complete = (not needsLegacy) and (not needsTankYou)
            local dutyScope = needsTankYou and "Lv61+" or (needsLegacy and "Lv50+" or "Done")
            local entry = {
                abbr = abbr,
                name = job.name,
                classJobId = job.classJobId,
                complete = complete,
                needsLegacy = needsLegacy,
                needsTankYou = needsTankYou,
                dutyScope = dutyScope,
                legacy = legacy,
                tankYou = tankYou,
            }
            jobs[abbr] = entry
            if not complete and not selected then selected = entry end

            if complete then
                N.Log("Tank [" .. abbr .. "] -> Complete")
            else
                local segs = {}
                if legacy then segs[#segs + 1] = FormatChain(legacy, "Legacy") end
                segs[#segs + 1] = FormatChain(tankYou, "Tank You")
                N.Log("Tank [" .. abbr .. "] -> " .. table.concat(segs, " | ") .. " [" .. dutyScope .. "]")
            end
        end
    end

    local state = {
        complete = (checkedJobs > 0 and selected == nil),
        selectedJob = selected,
        jobs = jobs,
    }
    A.tank = state

    if checkedJobs == 0 then
        N.Log("No valid tank jobs configured in TankJobPriority")
    elseif selected then
        N.Log(string.format(
            "Tank target selected: %s (%s, ClassJob %d, scope %s)",
            selected.name, selected.abbr, selected.classJobId, selected.dutyScope
        ))
    else
        N.PromptSeriesComplete(
            "tank",
            "Tank Achievements Complete",
            "All configured Tank achievements across PLD/WAR/DRK/GNB are completed!"
        )
    end
    return state
end

N.RegisterAchievementModule("hoard", {
    enabled = function() return C.EnableHoardAchievements or (C.EnableHoH and C.StopOnAchievement) end,
    evaluate = N.EvaluateHoardAchievements,
})

N.RegisterAchievementModule("tank", {
    enabled = function() return C.EnableTankAchievements end,
    evaluate = N.EvaluateTankAchievements,
})

function N.AnyAchievementModuleEnabled()
    for _, mod in pairs(A.modules) do
        if mod.enabled() then return true end
    end
    return false
end

function N.InitializeAchievements()
    if not N.AnyAchievementModuleEnabled() then return end
    local native = BuildNativePlayerBridge()
    if native then
        bridge = native
        A.backend = native.kind
        A.available = true
        N.LogOnly("Achievement backend: " .. native.kind)
    else
        local ok, res = pcall(BuildClientStructsBridge)
        if not ok then
            A.available = false
            N.Log("Achievement tracking unavailable: " .. tostring(res))
            N.DumpAchievementDiagnostics(res)
            return
        end
        bridge = res
        A.backend = res.kind
        A.available = true
        N.LogOnly("Achievement backend: " .. res.kind)
        if not bridge.canQueryProgress then
            N.Log("Achievement progress fields unavailable; completion checks remain active")
            N.DumpAchievementDiagnostics("Progress fields/methods missing")
        end
    end
    N.RefreshAchievements()
end

function N.RefreshAchievements(onlyKey)
    if not A.available or not bridge then return false end
    local ok, err = pcall(function()
        local ctx = bridge.ensureLoaded()
        if onlyKey then
            local mod = A.modules[onlyKey]
            if mod and mod.enabled() then mod.evaluate(ctx) end
            return
        end
        for _, key in ipairs(A.moduleOrder) do
            local mod = A.modules[key]
            if mod and mod.enabled() then
                mod.evaluate(ctx)
                A.pendingRefresh[key] = nil
            end
        end
    end)
    if not ok then
        N.Log("Achievement check failed: " .. tostring(err))
        return false
    end
    A.ready = true
    return true
end

function N.GetHoardGoal() return A.hoard end
function N.GetTankGoal() return A.tank end

local function CountHoardFind(chain)
    if not chain then return end
    if chain.current == nil then
        -- With completion flags alone, a find can be the one that earns the mode's final tier.
        if chain.stopTarget then A.pendingRefresh.hoard = true end
        return
    end
    chain.current = chain.current + 1
    -- If verification times out, the next find can retry the outstanding threshold.
    if (not chain.complete and chain.current >= chain.nextTarget)
        or (chain.stopTarget and chain.current >= chain.stopTarget) then
        A.pendingRefresh.hoard = true
    end
end

function N.NoteHoardFound(usedSixthSense)
    local h = A.hoard
    if not h then
        if A.available and C.StopOnAchievement and C.EnableHoH then A.pendingRefresh.hoard = true end
        return
    end
    if h.complete then return end
    if usedSixthSense == nil then
        local ok, val = pcall(function()
            return Config and Config.GetBool and Config.GetBool("SixthSense", false) or false
        end)
        usedSixthSense = ok and val or false
    end
    CountHoardFind(h.forTheHoard)
    if usedSixthSense then CountHoardFind(h.troubleWithBuried) end
end

function N.OnAchievementChat(msg)
    if not A.available or not msg then return end
    local text = tostring(msg)
    if text:find("[Handler]", 1, true) or text:find("[HoH]", 1, true) then return end
    -- Ignore Echo chat (XivChatType.Echo = 56).
    local chatType = TriggerData and TriggerData.type
    if tonumber(chatType) == 56 then return end
    for name, moduleKey in pairs(A.watchNames) do
        if text:find(name, 1, true) then
            A.pendingRefresh[moduleKey] = true
            N.LogOnly("Achievement update noticed in chat (" .. name .. "); queued refresh for " .. moduleKey)
        end
    end
end

function N.ProcessPendingAchievementRefreshes()
    if not A.available or not next(A.pendingRefresh) then return end
    if not N.Free() then return end
    local keys = {}
    for k in pairs(A.pendingRefresh) do keys[#keys + 1] = k end
    for _, k in ipairs(keys) do
        A.pendingRefresh[k] = nil
        N.RefreshAchievements(k)
    end
end

function N.AchievementReportLines()
    local lines = {}
    if C.EnableHoardAchievements and A.hoard then
        local parts = { FormatChain(A.hoard.forTheHoard, "For the Hoard") }
        if A.hoard.troubleWithBuried then
            parts[#parts + 1] = FormatChain(A.hoard.troubleWithBuried, "The Trouble with Buried")
        end
        lines[#lines + 1] = "Hoard goal: " .. table.concat(parts, " | ")
    end
    if C.EnableTankAchievements and A.tank then
        if A.tank.complete then
            lines[#lines + 1] = "Tank goal: All completed"
        elseif A.tank.selectedJob then
            local j = A.tank.selectedJob
            local parts = {}
            if j.legacy then parts[#parts + 1] = FormatChain(j.legacy, "Legacy") end
            parts[#parts + 1] = FormatChain(j.tankYou, "Tank You")
            lines[#lines + 1] = string.format("Tank goal [%s/%s]: %s", j.abbr, j.dutyScope, table.concat(parts, " | "))
        end
    end
    return lines
end
