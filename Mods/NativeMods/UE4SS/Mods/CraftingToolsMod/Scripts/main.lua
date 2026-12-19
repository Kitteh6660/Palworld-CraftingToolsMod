print("[CraftingToolsMod] Mod Loaded!\n")

-- CONSTANTS --
local HANDIWORK_TOOLS = 1
local COOKING_TOOLS   = 2
local MEDICINE_TOOLS  = 3
local ANCIENT_TOOLS   = 4

local SUITABILITY_HANDCRAFT = 5
local TICK_INTERVAL_MS      = 40

-- KEY ITEM HELPERS --
local function GetLiveInventoryData()
    local states = FindAllOf("PalPlayerState")
    if not states then 
        return nil 
    end

    for i = #states, 1, -1 do
        local ps = states[i]
        if type(ps) == "userdata" and ps:IsValid() then
            local invData = ps.InventoryData
            if type(invData) == "userdata" and invData:IsValid() then
                return invData
            end
        end
    end
    return nil
end

local function PlayerHasKeyItem(itemId, ps)
    local invData = nil
    if type(ps) == "userdata" and ps:IsValid() then
        invData = ps.InventoryData
    else
        invData = GetLiveInventoryData()
    end

    if type(invData) ~= "userdata" or not invData:IsValid() then
        return false
    end
    return invData:IsExistItem(FName(itemId)) == true
end

local function PlayerHasCulinaryTools(ps)
    return PlayerHasKeyItem("CulinaryTools", ps) or PlayerHasKeyItem("DeluxeCulinaryTools", ps)
end

local function PlayerHasApothecaryTools(ps)
    return PlayerHasKeyItem("ApothecaryTools", ps) or PlayerHasKeyItem("DeluxeApothecaryTools", ps)
end

local function PlayerHasAncientTools(ps)
    return PlayerHasKeyItem("AncientTools", ps)
end

local function GetHighestToolTier(toolType, ps)
    if PlayerHasAncientTools(ps) then
        return 3
    end

    local tier = 0
    if toolType == HANDIWORK_TOOLS then
        if PlayerHasKeyItem("DeluxeArtisanTools", ps) then
            tier = 2
        elseif PlayerHasKeyItem("ArtisanTools", ps) then
            tier = 1
        end
    elseif toolType == COOKING_TOOLS then
        if PlayerHasKeyItem("DeluxeCulinaryTools", ps) then
            tier = 2
        elseif PlayerHasKeyItem("CulinaryTools", ps) then
            tier = 1
        end
    elseif toolType == MEDICINE_TOOLS then
        if PlayerHasKeyItem("DeluxeApothecaryTools", ps) then
            tier = 2
        elseif PlayerHasKeyItem("ApothecaryTools", ps) then
            tier = 1
        end
    end
    return tier
end

local function GetCraftingSpeedMultiplier(toolType, ps)
    return (GetHighestToolTier(toolType, ps) * 0.5) + 1.0
end

-- CRAFTING STATION HELPERS --
local LOCKED_CULINARY_KEYWORDS = {
    "ElectricKitchen",
    "HugeKitchen",
    "CookingRange",
    "StoneOven",
    "Cauldron",
    "Cook_Electric",
    "Cook_Huge",
    "Cook_Stone"
}
local OPEN_CULINARY_KEYWORDS = {
    "CampFire",
    "Stove",
    "Cook"
}

local LOCKED_MEDICINE_KEYWORDS = {
    "MedicineFacility_02",
    "MedicineFacility_03"
}
local OPEN_MEDICINE_KEYWORDS = {
    "MedicineFacility_01",
    "Pharmacy"
}

local LOCKED_ANCIENT_KEYWORDS = {
    "AncientCookingStove",
    "AncientWorkBench"
}

local function ClassifyStationByName(nameStr)
    for _, kw in ipairs(LOCKED_ANCIENT_KEYWORDS) do
        if string.find(nameStr, kw, 1, true) then
            return ANCIENT_TOOLS, true
        end
    end
    for _, kw in ipairs(LOCKED_CULINARY_KEYWORDS) do
        if string.find(nameStr, kw, 1, true) then
            return COOKING_TOOLS, true
        end
    end
    for _, kw in ipairs(OPEN_CULINARY_KEYWORDS) do
        if string.find(nameStr, kw, 1, true) then
            return COOKING_TOOLS, false
        end
    end
    for _, kw in ipairs(LOCKED_MEDICINE_KEYWORDS) do
        if string.find(nameStr, kw, 1, true) then
            return MEDICINE_TOOLS, true
        end
    end
    for _, kw in ipairs(OPEN_MEDICINE_KEYWORDS) do
        if string.find(nameStr, kw, 1, true) then
            return MEDICINE_TOOLS, false
        end
    end
    return HANDIWORK_TOOLS, false
end

-- Checks across all active players on the server/session whether any player holds the required tools
local function AnyActivePlayerHasTools()
    local canCook, canAlchemy, canAncient = false, false, false
    local states = FindAllOf("PalPlayerState")
    if type(states) == "table" then
        for i = 1, #states do
            local ps = states[i]
            if type(ps) == "userdata" and ps:IsValid() then
                if PlayerHasAncientTools(ps) then
                    canCook, canAlchemy, canAncient = true, true, true
                    break
                end
                if PlayerHasCulinaryTools(ps) then
                    canCook = true
                end
                if PlayerHasApothecaryTools(ps) then
                    canAlchemy = true
                end
            end
        end
    end
    return canCook, canAlchemy, canAncient
end

local function SyncWorkAssignRules()
    local mgr = FindFirstOf("PalWorkProgressManager")
    if type(mgr) ~= "userdata" or not mgr:IsValid() or not mgr.WorkAssignDefineMap then
        return
    end

    local canCook, canAlchemy, canAncient = AnyActivePlayerHasTools()

    mgr.WorkAssignDefineMap:ForEach(function(KeyElem, ValueElem)
        local keyFName   = KeyElem:get()
        local defineData = ValueElem:get()
        if not keyFName or not defineData then 
            return
        end

        local stationType, isLocked = ClassifyStationByName(keyFName:ToString())
        if isLocked then
            if stationType == COOKING_TOOLS then
                defineData.bPlayerWorkable = canCook
                ValueElem:set(defineData)
            elseif stationType == MEDICINE_TOOLS then
                defineData.bPlayerWorkable = canAlchemy
                ValueElem:set(defineData)
            elseif stationType == ANCIENT_TOOLS then
                defineData.bPlayerWorkable = canAncient
                ValueElem:set(defineData)
            end
        end
    end)
end

local SavedCraftSpeedByChar = {}

local function GetEffectiveCraftSpeed(char)
    if not char or not char:IsValid() then
        return 100
    end
    local paramComp = char.CharacterParameterComponent
    if type(paramComp) == "userdata" and paramComp:IsValid() then
        if paramComp.GetCraftSpeed then
            local ok, val = pcall(function() return paramComp:GetCraftSpeed() end)
            if ok and type(val) == "number" and val > 0 then
                return val
            end
        end

        local param = paramComp.IndividualParameter
        if type(param) == "userdata" and param:IsValid() then
            local ok, val = pcall(function() return param:GetCraftSpeed() end)
            if ok and type(val) == "number" and val > 0 then
                return val
            end
        end
    end

    local saveParam = GetCharacterIndividualSaveParam(char)
    return (saveParam and type(saveParam.CraftSpeed) == "number") and saveParam.CraftSpeed or 100
end

local function GetCharacterIndividualSaveParam(char)
    if type(char) ~= "userdata" or not char:IsValid() then 
        return nil
    end

    local comp = char.CharacterParameterComponent
    if type(comp) ~= "userdata" or not comp:IsValid() then
        return nil
    end

    local indiv = comp.IndividualParameter
    if type(indiv) ~= "userdata" or not indiv:IsValid() then 
        return nil
    end

    return indiv.SaveParameter
end

local function ApplyCraftSpeedForCharacter(char, mult)
    if mult <= 1.0 then
        return
    end
    local saveParam = GetCharacterIndividualSaveParam(char)
    if not saveParam or type(saveParam.CraftSpeed) ~= "number" then
        return
    end

    local addr = tostring(char:GetAddress())
    if SavedCraftSpeedByChar[addr] == nil then
        SavedCraftSpeedByChar[addr] = saveParam.CraftSpeed
    end

    saveParam.CraftSpeed = math.floor(SavedCraftSpeedByChar[addr] * mult)
end

local function RestoreCraftSpeedForCharacter(char)
    if type(char) ~= "userdata" or not char:IsValid() then
        return 
    end

    local addr = tostring(char:GetAddress())
    local baseSpeed = SavedCraftSpeedByChar[addr]
    if baseSpeed == nil then
        return
    end

    local saveParam = GetCharacterIndividualSaveParam(char)
    if saveParam and type(saveParam.CraftSpeed) == "number" then
        saveParam.CraftSpeed = baseSpeed
    end

    SavedCraftSpeedByChar[addr] = nil
end

local function GetWorkingPlayerCharacter(workObj)
    if type(workObj) ~= "userdata" or not workObj:IsValid() or not workObj.WorkingPlayerUIDs then
        return nil
    end

    local hasPlayer = false
    workObj.WorkingPlayerUIDs:ForEach(function()
        hasPlayer = true
    end)
    if not hasPlayer then
        return nil
    end

    local states = FindAllOf("PalPlayerState")
    if type(states) ~= "table" then
        return nil
    end

    for i = #states, 1, -1 do
        local ps = states[i]
        if type(ps) == "userdata" and ps:IsValid() then
            local pawn = ps.PawnPrivate
            if type(pawn) == "userdata" and pawn:IsValid() then
                return pawn
            end
        end
    end
    return nil
end

local ActiveMultiWorkByAddr = {}

local function TickAncientHandcraft(workObj, workAddr, char, lastTime)
    if not ActiveMultiWorkByAddr[workAddr] then
        return
    end

    ExecuteInGameThread(function()
        if not ActiveMultiWorkByAddr[workAddr] then
            return
        end

        local now = os.clock()
        local dt = math.min(0.25, math.max(0.001, now - (lastTime or now)))

        local ok, keepRunning = pcall(function()
            if type(workObj) ~= "userdata" or not workObj:IsValid() then
                return false
            end

            local activeChar = GetWorkingPlayerCharacter(workObj)
            if not activeChar then
                RestoreCraftSpeedForCharacter(char)
                return false
            end

            local speed = GetEffectiveCraftSpeed(activeChar)
            local tickAmount = speed * dt

            local entries = workObj.ProgressEntries
            if not entries then
                return false
            end

			local updated = false
			entries:ForEach(function(Index, EntryElem)
				local entry = EntryElem:get()
				if entry and entry.WorkSuitability == SUITABILITY_HANDCRAFT then
					local speed = GetEffectiveCraftSpeed(activeChar)
					local tickAmount = speed * dt
					local cap = (entry.MaxStorableProgress and entry.MaxStorableProgress > 0)
						and entry.MaxStorableProgress or entry.MaxProgress

					if entry.CurrentProgress < cap then
						entry.CurrentProgress = math.min(cap, entry.CurrentProgress + tickAmount)
						EntryElem:set(entry)
						updated = true
					end
				end
			end)

            if updated then
                workObj:OnRep_ProgressEntries()
            end

            return true
        end)

        if ok and keepRunning and ActiveMultiWorkByAddr[workAddr] then
            ExecuteWithDelay(TICK_INTERVAL_MS, function()
                TickAncientHandcraft(workObj, workAddr, char, now)
            end)
        else
            ActiveMultiWorkByAddr[workAddr] = nil
            RestoreCraftSpeedForCharacter(char)
        end
    end)
end

local function StartAncientHandcraftTicker(work, char)
    if type(work) ~= "userdata" or not work:IsValid() then 
        return 
    end
    local workAddr = tostring(work:GetAddress())
    if ActiveMultiWorkByAddr[workAddr] then 
        return 
    end

    ActiveMultiWorkByAddr[workAddr] = true
    local startTime = os.clock()

    ExecuteWithDelay(TICK_INTERVAL_MS, function()
        TickAncientHandcraft(work, workAddr, char, startTime)
    end)
end

-- HOOK EVENTS --
NotifyOnNewObject("/Script/Pal.PalWorkProgress", function(Work)
    ExecuteInGameThread(function()
        if type(Work) ~= "userdata" or not Work:IsValid() then
            return
        end
        SyncWorkAssignRules()
    end)
end)

RegisterHook("/Script/Pal.PalMapObjectConvertItemModel:OnStartWorkAnyone_ServerInternal", function(ModelParam, WorkParam, WorkerIdParam)
    pcall(function()
        local work = WorkParam:get()
        if type(work) ~= "userdata" or not work:IsValid() then
            return
        end

        local char = GetWorkingPlayerCharacter(work)
        if not char then 
            return 
        end

        local ps = char.PlayerState
        local stationType = ClassifyStationByName(work.AssignDefineDataId:ToString())
        local mult = GetCraftingSpeedMultiplier(stationType, ps)

        ApplyCraftSpeedForCharacter(char, mult)

        if stationType == ANCIENT_TOOLS and PlayerHasAncientTools(ps) then
            StartAncientHandcraftTicker(work, char)
        end
    end)
end)

RegisterHook("/Script/Pal.PalMapObjectConvertItemModel:OnEndWorkAnyone_ServerInternal", function(ModelParam, WorkParam, WorkerIdParam)
    pcall(function()
        local work = WorkParam:get()
        if type(work) ~= "userdata" or not work:IsValid() then
            return
        end

        local activeChar = GetWorkingPlayerCharacter(work)
        if not activeChar then
            ActiveMultiWorkByAddr[tostring(work:GetAddress())] = nil
            for addr, _ in pairs(SavedCraftSpeedByChar) do
                -- Restore any remaining tracked player characters when work ends
                local states = FindAllOf("PalPlayerState")
                if type(states) == "table" then
                    for i = 1, #states do
                        local ps = states[i]
                        if type(ps) == "userdata" and ps:IsValid() and type(ps.PawnPrivate) == "userdata" and ps.PawnPrivate:IsValid() then
                            if tostring(ps.PawnPrivate:GetAddress()) == addr then
                                RestoreCraftSpeedForCharacter(ps.PawnPrivate)
                            end
                        end
                    end
                end
            end
        end
    end)
end)

RegisterHook("/Script/Pal.PalMapObjectConvertItemModel:OnReadyStatusHUDWork", function(ModelParam, ModuleParam, WorkParam)
    ExecuteInGameThread(function()
        local work = WorkParam:get()
        if type(work) ~= "userdata" or not work:IsValid() then 
            return 
        end

        local _, isLocked = ClassifyStationByName(work.AssignDefineDataId:ToString())
        if isLocked then
            SyncWorkAssignRules()
        end
    end)
end)

RegisterHook("/Script/Pal.PalPlayerInventoryData:OnUpdateEssentialContainer", function(PalItemContainer)
    ExecuteInGameThread(function()
        if PalItemContainer ~= nil then
            SyncWorkAssignRules()
        end
    end)
end)

RegisterHook("/Script/Engine.PlayerController:ClientRestart", function(Context)
    local attempts = 0
    LoopAsync(1000, function()
        attempts = attempts + 1
        local invData = GetLiveInventoryData()
        if invData then
            ExecuteInGameThread(function()
                SyncWorkAssignRules()
            end)
            return true
        end
        return attempts >= 30
    end)
end)
