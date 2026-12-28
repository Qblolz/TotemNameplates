local ADDON_NAME, ns = ...

-- Totem nameplates for the client's "new" nameplate renderer.
--
-- Requires nameplateEnableNew = 1 (Blizzard's NamePlate options checkbox).
-- With the old renderer the client draws plates in C++ and exposes no Lua
-- nameplate frames at all, so this addon stays idle.
--
-- Spell data is Wrath 3.3.5: the server runs WotLK content on this client, so the
-- totem list below uses 3.3.5 spell IDs (never 5.x).
--
-- A totem plate is identified by name. Both sides of the comparison come from
-- the client itself: the table below holds spell IDs, GetSpellInfo() turns them
-- into the localised spell name and UnitName() returns exactly that name for a
-- totem plate. That keeps it locale-proof.
--
-- Clicking: nothing in a nameplate is a Lua mouse target on this client, the
-- hit test happens in C++ (custom_nameplateunitframe.lua: "Nothing in the
-- nameplate is clickable"). A texture never blocks a click, so clicking the icon
-- targets the totem like any other plate. The C++ hit rect is derived from the
-- bar/name layout though, so a large icon sticks out of it;
-- C_NamePlateManager.SetNamePlateHitTestInsetsOverride is per-unit and lets us
-- widen the rect for totem plates only. That call is restricted to out of combat
-- (the client itself defers it to PLAYER_REGEN_ENABLED), so a totem that appears
-- mid-fight keeps the native rect until combat ends.

local FORCE_NEW_CVAR = "nameplateEnableNew"
local ENEMY_TOTEMS_CVAR = "nameplateShowEnemyTotems"

-- Shaman totems of 5.4.8.
local TOTEM_SPELL_IDS = {
    -- Earth
    8075,   -- Strength of Earth Totem
    8071,   -- Stoneskin Totem
    5730,   -- Stoneclaw Totem
    2484,   -- Earthbind Totem
    8143,   -- Tremor Totem
    2062,   -- Earth Elemental Totem
    -- Fire
    3599,   -- Searing Totem
    8190,   -- Magma Totem
    2894,   -- Fire Elemental Totem
    1535,   -- Fire Nova Totem
    8227,   -- Flametongue Totem
    8184,   -- Fire Resistance Totem
    8181,   -- Frost Resistance Totem
    -- Water
    5394,   -- Healing Stream Totem
    5675,   -- Mana Spring Totem
    16190,  -- Mana Tide Totem
    8170,   -- Poison Cleansing Totem
    8171,   -- Disease Cleansing Totem
    30706,  -- Totem of Wrath
    -- Air
    8177,   -- Grounding Totem
    8512,   -- Windfury Totem
    3738,   -- Wrath of Air Totem
    6495,   -- Sentry Totem
    10595,  -- Nature Resistance Totem
    25908,  -- Tranquil Air Totem
}

-- Totems that pulse on a timer (Wrath 3.3.5). Value is the interval in seconds;
-- the addon draws a radial swipe on the icon that restarts every interval.
-- Everything not listed defaults to 0 (no tick) and can be set by hand.
local TICK_DEFAULTS = {
    [8143] = 3,   -- Tremor Totem          - fear / charm / sleep pulse
    [8170] = 3,   -- Poison Cleansing Totem
    [8171] = 3,   -- Disease Cleansing Totem
    [5394] = 2,   -- Healing Stream Totem
    [5675] = 2,   -- Mana Spring Totem
    [16190] = 3,  -- Mana Tide Totem
}


-- English names of the same totems. The server may hand out English NPC names
-- even on a ruRU client while GetSpellInfo() returns localised ones, so both are
-- registered in the lookup table.
local TOTEM_ENGLISH = {
    [8075] = "Strength of Earth Totem",
    [8071] = "Stoneskin Totem",
    [5730] = "Stoneclaw Totem",
    [2484] = "Earthbind Totem",
    [8143] = "Tremor Totem",
    [2062] = "Earth Elemental Totem",
    [3599] = "Searing Totem",
    [8190] = "Magma Totem",
    [2894] = "Fire Elemental Totem",
    [1535] = "Fire Nova Totem",
    [8227] = "Flametongue Totem",
    [8184] = "Fire Resistance Totem",
    [8181] = "Frost Resistance Totem",
    [5394] = "Healing Stream Totem",
    [5675] = "Mana Spring Totem",
    [16190] = "Mana Tide Totem",
    [8170] = "Poison Cleansing Totem",
    [8171] = "Disease Cleansing Totem",
    [30706] = "Totem of Wrath",
    [8177] = "Grounding Totem",
    [8512] = "Windfury Totem",
    [3738] = "Wrath of Air Totem",
    [6495] = "Sentry Totem",
    [10595] = "Nature Resistance Totem",
    [25908] = "Tranquil Air Totem",
}

local DEFAULTS = {
    enabled = true,
    size = 16,
    alpha = 1,
    showName = false,
    expandClickArea = true,
    testMode = false,
    -- 1 = the client's own order, 10 = above the whole UI (see "Display level").
    level = 1,
}

local db

local function Print(message)
    print("|cff00ffffTotemNameplates|r " .. tostring(message))
end

-- [localised totem name] = { spellID = n, icon = texture, label = "Grounding Totem" }
local totemByName = {}
local totemBySpellID = {}

local function AddTotemAlias(alias, entry)
    if type(alias) ~= "string" or alias == "" then return end
    totemByName[alias] = entry
    local lower = alias:lower()
    if lower ~= alias then
        totemByName[lower] = entry
    end
end

local function BuildTotemTable()
    totemByName = {}
    totemBySpellID = {}
    for _, spellID in ipairs(TOTEM_SPELL_IDS) do
        local name, _, icon = GetSpellInfo(spellID)
        local english = TOTEM_ENGLISH[spellID]
        if name or english then
            local entry = {
                spellID = spellID,
                icon = GetSpellTexture(spellID) or icon,
                label = english or name or ("Totem " .. spellID),
            }
            totemBySpellID[spellID] = entry
            AddTotemAlias(name, entry)
            AddTotemAlias(english, entry)
        end
    end
end

-- The server names totems with their spell rank, e.g. "Searing Totem II" or
-- "Searing Totem IX" (and sometimes "(III)" or "2"). Rather than trying to
-- match roman numerals with a pattern, an explicit table of 1..30 is built
-- once - that covers every rank that exists plus a wide margin, and it cannot
-- swallow a letter that happens to look like a numeral.
local ROMAN_RANKS = {}
do
    local pieces = {
        { 1000, "M" }, { 900, "CM" }, { 500, "D" }, { 400, "CD" },
        { 100, "C" }, { 90, "XC" }, { 50, "L" }, { 40, "XL" },
        { 10, "X" }, { 9, "IX" }, { 5, "V" }, { 4, "IV" }, { 1, "I" },
    }
    for value = 1, 30 do
        local remaining, out = value, {}
        for _, piece in ipairs(pieces) do
            while remaining >= piece[1] do
                out[#out + 1] = piece[2]
                remaining = remaining - piece[1]
            end
        end
        ROMAN_RANKS[table.concat(out)] = true
    end
end

-- Only a rank suffix is tolerated after a known totem name: roman numerals,
-- plain numbers, brackets and separators. Anything else means it is a
-- different unit whose name merely starts the same way.
local function IsRankSuffix(rest)
    rest = rest:gsub("^[%s%-:%%.]+", "")
    rest = rest:gsub("[%(%)%[%]]", "")
    rest = rest:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if rest == "" then return true end
    for token in rest:gmatch("%S+") do
        if not (ROMAN_RANKS[token:upper()] or token:match("^%d+$")) then
            return false
        end
    end
    return true
end

local TEST_TARGET_SPELL_ID = 8143 -- Tremor Totem
local TEST_DUMMY_NAMES = {
    "Тренировочный манекен", -- Training Dummy (ruRU)
    "Training Dummy",
    "Training dummy",
    "Всепожирающая эктоплазма",
}

local function IsTestDummyName(name)
    if type(name) ~= "string" then return false end
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    for _, dummy in ipairs(TEST_DUMMY_NAMES) do
        if name == dummy or name:sub(1, #dummy) == dummy then
            return true
        end
        local lower = name:lower()
        local dummyLower = dummy:lower()
        if dummyLower ~= "" and (lower == dummyLower or lower:sub(1, #dummyLower) == dummyLower) then
            return true
        end
    end
    return false
end

local function LookupTotemName(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    local lower = name:lower()
    local info = totemByName[name] or totemByName[lower]
    if info then return info end

    for known, knownInfo in pairs(totemByName) do
        if #name > #known then
            local prefixMatch = (name:sub(1, #known) == known)
                or (lower:sub(1, #known) == known)
            if prefixMatch then
                local restName = name:sub(#known + 1)
                local restLower = lower:sub(#known + 1)
                if IsRankSuffix(restName) or IsRankSuffix(restLower) then
                    return knownInfo
                end
            end
        end
    end
    return nil
end

local function TotemForUnit(unit)
    if not unit or not UnitExists(unit) then return nil end
    if UnitIsPlayer(unit) then return nil end
    local name = UnitName(unit)
    if not name then return nil end
    if not next(totemByName) then
        -- Spell data may not be ready at ADDON_LOADED.
        BuildTotemTable()
    end

    if db and db.testMode and IsTestDummyName(name) then
        return totemBySpellID[TEST_TARGET_SPELL_ID] or totemByName["Tremor Totem"]
    end

    return LookupTotemName(name)
end
local function ConfigFor(spellID)
    db.totems = db.totems or {}
    local cfg = db.totems[spellID]
    if type(cfg) ~= "table" then
        cfg = {}
        db.totems[spellID] = cfg
    end
    if cfg.tick == nil then
        cfg.tick = TICK_DEFAULTS[spellID] or 0
    end
    return cfg
end

local function SizeFor(info, cfg)
    return (cfg and cfg.size) or db.size or 48
end

local function AlphaFor(info, cfg)
    return (cfg and cfg.alpha) or db.alpha or 1
end

local function IsTotemEnabled(info, cfg)
    if not info then return false end
    if cfg and cfg.enabled == false then return false end
    return true
end

local function SetCvarIfExists(name, value)
    if GetCVar(name) == nil then return end
    if GetCVar(name) ~= value then
        SetCVar(name, value)
    end
end

local function PlateUnit(frame)
    if not frame then return nil end
    if frame.GetUnit then return frame:GetUnit() end
    return frame.unitToken or (frame.UnitFrame and frame.UnitFrame.unit)
end

-- Everything the icon replaces. Alpha instead of Hide: the client re-Shows
-- these on target changes and CUF updates, alpha survives that.
local NATIVE_PARTS = { "healthBar", "name", "LevelFrame", "castBar", "RaidTargetFrame",
                       "ClassificationFrame", "selectionHighlight" }

local function SetNativePartsAlpha(frame, alpha)
    local unitFrame = frame and frame.UnitFrame
    if not unitFrame then return end

    if alpha == 0 then
        -- Capture the plate's own alpha values only when we actually convert
        -- it into a totem icon. Normal plates must never be touched here,
        -- otherwise their target/aggro highlight becomes fully opaque.
        if not frame.TotemNameplatesNativeState then
            local saved = {}
            for i = 1, #NATIVE_PARTS do
                local key = NATIVE_PARTS[i]
                local region = unitFrame[key]
                if region and region.GetAlpha then
                    saved[key] = region:GetAlpha()
                end
            end
            local highlight = unitFrame.selectionHighlight
            if highlight and highlight.GetIgnoreParentAlpha then
                local ok, value = pcall(highlight.GetIgnoreParentAlpha, highlight)
                if ok then saved.selectionIgnoreParentAlpha = value end
            end
            if unitFrame.aggroHighlight and unitFrame.aggroHighlight.GetAlpha then
                saved.aggroHighlight = unitFrame.aggroHighlight:GetAlpha()
            end
            if unitFrame.aggroFlash and unitFrame.aggroFlash.GetAlpha then
                saved.aggroFlash = unitFrame.aggroFlash:GetAlpha()
            end
            frame.TotemNameplatesNativeState = saved
        end

        for i = 1, #NATIVE_PARTS do
            local region = unitFrame[NATIVE_PARTS[i]]
            if region then region:SetAlpha(0) end
        end
        -- The target highlight ignores its parent's alpha (CompactUnitFrame
        -- sets SetIgnoreParentAlpha(true)) and UpdateAnchors re-applies
        -- SetAlpha(0.25) for the classic bar, so alpha alone never hides it.
        -- Let it inherit the hidden health bar instead.
        local highlight = unitFrame.selectionHighlight
        if highlight and highlight.SetIgnoreParentAlpha then
            highlight:SetIgnoreParentAlpha(false)
        end
        if unitFrame.aggroHighlight then unitFrame.aggroHighlight:SetAlpha(0) end
        if unitFrame.aggroFlash then unitFrame.aggroFlash:SetAlpha(0) end
    else
        local saved = frame.TotemNameplatesNativeState
        if not saved then
            -- Never restore/modify native alpha on plates that were not
            -- converted to totem icons.
            return
        end
        for i = 1, #NATIVE_PARTS do
            local key = NATIVE_PARTS[i]
            local region = unitFrame[key]
            if region then
                local value = saved[key]
                if value == nil then
                    value = (key == "selectionHighlight") and 0.25 or 1
                end
                region:SetAlpha(value)
            end
        end
        local highlight = unitFrame.selectionHighlight
        if highlight and highlight.SetIgnoreParentAlpha then
            highlight:SetIgnoreParentAlpha(saved.selectionIgnoreParentAlpha ~= false)
        end
        if unitFrame.aggroHighlight then
            unitFrame.aggroHighlight:SetAlpha(saved.aggroHighlight or 0)
        end
        if unitFrame.aggroFlash then
            unitFrame.aggroFlash:SetAlpha(saved.aggroFlash or 0)
        end
        frame.TotemNameplatesNativeState = nil
    end
end

-- Display level ------------------------------------------------------------
--
-- The engine decides which plate is drawn on top by assigning each one a frame
-- level; the Lua driver never touches it (NATIVE-APIS.md). Raising the plate's
-- own level is the only lever there is, so "display level" raises the whole
-- plate - but every native part of a totem plate is transparent, so in practice
-- it is the icon (and the tick digits) that moves up.
--
-- 1 keeps the client's order, 2..9 lift the plate above the other plates and
-- 10 also moves it to the top UI layer, so bars and unit frames cannot cover
-- it. Whether the engine re-applies its own level while the camera moves is
-- not documented; a light watchdog re-raises a plate that drops back.
local LEVEL_COUNT = 10
local LEVEL_STEP = 40
local LEVEL_TOP_STRATA = "TOOLTIP"

local function LevelFor(cfg)
    local level = cfg and cfg.level
    if not level or level < 1 then level = db.level or 1 end
    if level < 1 then level = 1 elseif level > LEVEL_COUNT then level = LEVEL_COUNT end
    return level
end

local function RaiseTickHolder(frame, plateLevel)
    local visual = frame.TotemNameplatesTick
    local holder = visual and visual.holder
    if holder and holder:GetFrameLevel() ~= plateLevel + 2 then
        pcall(holder.SetFrameLevel, holder, plateLevel + 2)
    end
end

local function RestorePlateLevel(frame)
    -- Always drop the watch values, even if the plate was never raised.
    local baseLevel = frame.TotemNameplatesBaseLevel
    local baseStrata = frame.TotemNameplatesBaseStrata
    frame.TotemNameplatesBaseLevel = nil
    frame.TotemNameplatesBaseStrata = nil
    frame.TotemNameplatesWantLevel = nil
    frame.TotemNameplatesWantStrata = nil

    if not baseLevel then return end
    if baseStrata then pcall(frame.SetFrameStrata, frame, baseStrata) end
    pcall(frame.SetFrameLevel, frame, baseLevel)
    RaiseTickHolder(frame, baseLevel)
end

local function ApplyPlateLevel(frame, level)
    if not frame then return end
    level = level or 1

    if level <= 1 then
        RestorePlateLevel(frame)
        return
    end

    -- The engine's own value, captured before the first raise.
    if not frame.TotemNameplatesBaseLevel then
        frame.TotemNameplatesBaseLevel = frame:GetFrameLevel()
        frame.TotemNameplatesBaseStrata = frame:GetFrameStrata()
    end

    local wantStrata = (level >= LEVEL_COUNT) and LEVEL_TOP_STRATA
        or frame.TotemNameplatesBaseStrata
    local wantLevel = frame.TotemNameplatesBaseLevel + (level - 1) * LEVEL_STEP

    frame.TotemNameplatesWantLevel = wantLevel
    frame.TotemNameplatesWantStrata = wantStrata

    if frame:GetFrameStrata() ~= wantStrata then
        pcall(frame.SetFrameStrata, frame, wantStrata)
    end
    if frame:GetFrameLevel() ~= wantLevel then
        pcall(frame.SetFrameLevel, frame, wantLevel)
    end
    RaiseTickHolder(frame, wantLevel)
end

local function ReassertPlateLevels()
    if not db or not db.enabled then return end
    if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
    local ok, plates = pcall(C_NamePlate.GetNamePlates)
    if not ok or type(plates) ~= "table" then return end

    for i = 1, #plates do
        local frame = plates[i]
        local wantLevel = frame.TotemNameplatesWantLevel
        if wantLevel then
            -- Only ever raise: if the engine gave this plate a higher level of
            -- its own (it is closer to the camera), leave that alone.
            if frame:GetFrameLevel() < wantLevel then
                pcall(frame.SetFrameLevel, frame, wantLevel)
            end
            local wantStrata = frame.TotemNameplatesWantStrata
            if wantStrata and frame:GetFrameStrata() ~= wantStrata then
                pcall(frame.SetFrameStrata, frame, wantStrata)
            end
            RaiseTickHolder(frame, wantLevel)
        end
    end
end

-- Icon framing follows ATT (ATT.lua:599): no border texture. The full art is
-- drawn, so the icon keeps its own thin dark rim.


-- Radial swipe that restarts every tick interval.
-- Tick indicator -----------------------------------------------------------
--
-- Square wipe + digits, the K_Totems / PlateBuffsFix way: a pre-rendered sprite
-- sheet drawn as a PLAIN TEXTURE on the plate (not a Cooldown widget, not a
-- child frame) and the texture coords written only when the sprite index
-- changes. That is what keeps it from being redrawn or torn off the plate's
-- level while the camera moves.
--
-- The sheet is 1024x1024 split into a 16x16 grid (256 frames), black with
-- alpha 191 already baked in, frames ordered from "fully covered" to "clear".
--
-- OmniCC cannot draw numbers here: it only hooks Cooldown widgets and this is a
-- texture. The digits are therefore our own FontString on a child frame raised
-- above the plate, updated only when the tenth changes.
--
-- The phase is kept per unit GUID: a plate that leaves the screen releases its
-- frame, and the next time the same unit appears the wipe continues where it
-- was. Entries are dropped on UNIT_DIED / UNIT_DESPAWNED and by a TTL prune.

local TICK_STATE_TTL = 60
local tickState = {}

local SWIPE_TEXTURE = "Interface\\AddOns\\TotemNameplates\\Textures\\Swipe"
local SWIPE_GRID = 16
local SWIPE_FRAMES = SWIPE_GRID * SWIPE_GRID

local function PruneTickStates()
    local now = GetTime()
    for guid, state in pairs(tickState) do
        if now - (state.lastSeen or 0) > TICK_STATE_TTL then
            tickState[guid] = nil
        end
    end
end

local function GetTickState(guid, interval)
    if not guid then return nil end
    local state = tickState[guid]
    if not state or state.interval ~= interval then
        state = { interval = interval, start = GetTime() }
        tickState[guid] = state
    end
    state.lastSeen = GetTime()
    return state
end

local function GetTickVisual(frame)
    local visual = frame.TotemNameplatesTick
    if not visual then
        local sweep = frame:CreateTexture(nil, "OVERLAY", nil, 5)
        sweep:SetTexture(SWIPE_TEXTURE)
        sweep:SetAlpha(1)

        -- A frame always draws above its parent's own layers, so the digits
        -- need their own holder to sit on top of the plate-level texture.
        local holder = CreateFrame("Frame", nil, frame)
        holder:SetAllPoints(frame)
        holder:SetFrameLevel(frame:GetFrameLevel() + 2)

        local digits = holder:CreateFontString(nil, "OVERLAY")
        local font = SystemFont_NamePlate:GetFont()
        digits:SetFont(font, 14, "OUTLINE")
        digits:SetPoint("CENTER", holder, "CENTER", 0, 0)
        digits:SetTextColor(1, 1, 1)

        local driver = CreateFrame("Frame", nil, frame)
        driver:SetSize(1, 1)
        driver:SetAlpha(0)
        driver.sweep = sweep
        driver.digits = digits
        driver:SetScript("OnUpdate", function(self)
            local state, icon, texture = self.state, self.icon, self.sweep
            if not state or not icon then return end

            local elapsed = (GetTime() - state.start) % state.interval
            local remaining = 1 - (elapsed / state.interval)

            -- Sprite index 0 = fully covered, 255 = clear.
            local index = math.floor(remaining * (SWIPE_FRAMES - 1) + 0.5)
            if index < 0 then index = 0 elseif index > SWIPE_FRAMES - 1 then index = SWIPE_FRAMES - 1 end
            if index ~= self.lastIndex then
                self.lastIndex = index
                local row = math.floor(index / SWIPE_GRID)
                local column = index - row * SWIPE_GRID
                texture:SetTexCoord((column + 1) / SWIPE_GRID, column / SWIPE_GRID,
                                    row / SWIPE_GRID, (row + 1) / SWIPE_GRID)
            end

            -- Round up to the next tenth so the digits never sit on 0.0 while
            -- there is still time left. Tenths only, so at most 10 writes/s.
            local text = string.format("%.1f", math.ceil(state.interval * remaining * 10) / 10)
            if text ~= self.lastText then
                self.lastText = text
                self.digits:SetText(text)
            end
        end)

        visual = { sweep = sweep, digits = digits, holder = holder, driver = driver }
        frame.TotemNameplatesTick = visual
    end
    return visual
end

local function HideTick(frame)
    local visual = frame.TotemNameplatesTick
    if not visual then return end
    visual.driver.state = nil
    visual.driver.lastIndex = nil
    visual.driver.lastText = nil
    visual.driver:Hide()
    visual.sweep:Hide()
    visual.digits:Hide()
end

local function ShowTick(frame, unit, icon, size, interval)
    local visual = GetTickVisual(frame)
    if not interval or interval <= 0 then
        HideTick(frame)
        return
    end

    local state = GetTickState(UnitGUID(unit), interval)
    if not state then
        HideTick(frame)
        return
    end

    local font = SystemFont_NamePlate:GetFont()
    visual.digits:SetFont(font, math.max(10, math.floor(size * 0.34)), "OUTLINE")
    visual.digits:Show()

    visual.sweep:ClearAllPoints()
    visual.sweep:SetAllPoints(icon)
    visual.sweep:Show()

    visual.driver.icon = icon
    visual.driver.state = state
    visual.driver:Show()
end

local function GetIcon(frame)
    local icon = frame.TotemNameplatesIcon
    if not icon then
        icon = frame:CreateTexture(nil, "OVERLAY")
        frame.TotemNameplatesIcon = icon
    end
    return icon
end

local function GetCaption(frame)
    local caption = frame.TotemNameplatesName
    if not caption then
        caption = frame:CreateFontString(nil, "OVERLAY", "SystemFont_NamePlate")
        caption:SetJustifyH("CENTER")
        caption:SetWordWrap(false)
        frame.TotemNameplatesName = caption
    end
    return caption
end

local function ClearTotem(frame)
    if frame.TotemNameplatesIcon then frame.TotemNameplatesIcon:Hide() end
    HideTick(frame)
    if frame.TotemNameplatesName then frame.TotemNameplatesName:Hide() end
    SetNativePartsAlpha(frame, 1)
    RestorePlateLevel(frame)
end

local function ShowTotem(frame, unit, info, cfg)
    local size = SizeFor(info, cfg)
    local alpha = AlphaFor(info, cfg)
    local unitName = UnitName(unit)

    local icon = GetIcon(frame)
    icon:ClearAllPoints()
    icon:SetSize(size, size)
    icon:SetPoint("CENTER", frame, "CENTER", 0, 0)
    icon:SetTexture(info.icon)
    icon:SetAlpha(alpha)
    icon:Show()

    icon:SetTexCoord(0, 1, 0, 1)

    frame.TotemNameplatesGuid = UnitGUID(unit)
    ShowTick(frame, unit, icon, size, (cfg and cfg.tick) or 0)

    SetNativePartsAlpha(frame, 0)

    local caption = GetCaption(frame)
    caption:ClearAllPoints()
    if db.showName and unitName and unitName ~= "" then
        caption:SetPoint("BOTTOM", icon, "TOP", 0, 2)
        caption:SetText(unitName)
        caption:SetAlpha(alpha)
        caption:Show()
    else
        caption:Hide()
    end

    -- After the tick, so its digits holder already exists and can follow the
    -- plate level.
    ApplyPlateLevel(frame, LevelFor(cfg))
end

-- Click area -------------------------------------------------------------

local hitOverrideUnits = {}
local pendingUnits = {}

local function ApplyHitOverride(unit, frame, cfg)
    local manager = C_NamePlateManager
    if not unit or not db.expandClickArea then return end
    if not (manager and manager.SetNamePlateHitTestInsetsOverride) then return end
    if InCombatLockdown() then
        pendingUnits[unit] = "set"
        return
    end
    local width, height = frame:GetWidth() or 0, frame:GetHeight() or 0
    if width <= 0 or height <= 0 then
        pendingUnits[unit] = "set"
        return
    end
    local info = TotemForUnit(unit)
    local size = SizeFor(info, cfg)
    -- Positive insets shrink the hit rect, negative ones grow it. Aim at the
    -- icon square plus 2px of slack, so the click area is the icon and not the
    -- whole nameplate width.
    local slack = 2
    local insetX = (width - size) / 2 - slack
    local insetY = (height - size) / 2 - slack
    local ok = pcall(manager.SetNamePlateHitTestInsetsOverride, unit, insetX, insetX, insetY, insetY)
    if ok then
        hitOverrideUnits[unit] = true
        pendingUnits[unit] = nil
    else
        pendingUnits[unit] = "set"
    end
end

local function ClearHitOverride(unit)
    if not unit or (not hitOverrideUnits[unit] and not pendingUnits[unit]) then return end
    local manager = C_NamePlateManager
    if not (manager and manager.ClearNamePlateHitTestInsetsOverride) then
        hitOverrideUnits[unit] = nil
        pendingUnits[unit] = nil
        return
    end
    if InCombatLockdown() then
        pendingUnits[unit] = "clear"
        return
    end
    pcall(manager.ClearNamePlateHitTestInsetsOverride, unit)
    hitOverrideUnits[unit] = nil
    pendingUnits[unit] = nil
end

local function FlushPendingHitOverrides()
    local units = {}
    for unit in pairs(pendingUnits) do
        units[#units + 1] = unit
    end
    for i = 1, #units do
        local unit = units[i]
        if pendingUnits[unit] == "clear" then
            ClearHitOverride(unit)
        else
            local frame = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
            if frame and TotemForUnit(unit) then
                ApplyHitOverride(unit, frame, nil)
            else
                ClearHitOverride(unit)
            end
        end
    end
end

-- The client's own driver calls UpdateNamePlateHitTestArea() when a plate is
-- added and after combat, and for normal plates that path ends in
-- ClearNamePlateHitTestInsetsOverride() - i.e. it wipes our inset. Re-apply it
-- right after the driver is done. NamePlateDriverMixin lives in Blizzard's
-- nameplate code, which may be loaded after us, so the hook is installed lazily.
local driverHooked = false

local function HookDriver()
    if driverHooked then return end
    if not (NamePlateDriverMixin and NamePlateDriverMixin.UpdateNamePlateHitTestArea) then return end
    driverHooked = true
    hooksecurefunc(NamePlateDriverMixin, "UpdateNamePlateHitTestArea", function(_, unit)
        if not db or not db.enabled or not db.expandClickArea then return end
        if InCombatLockdown() then return end
        local frame = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
        if frame and frame.UnitFrame and TotemForUnit(unit) then
            ApplyHitOverride(unit, frame, nil)
        end
    end)
end

-- Main -------------------------------------------------------------------

local function UpdatePlate(frame, attempt)
    if not frame then return end

    -- NAME_PLATE_UNIT_ADDED can fire a moment before the driver hands the
    -- plate its unit frame. Without a retry such a plate stayed native:
    -- a bare health bar with no icon.
    if not frame.UnitFrame or not PlateUnit(frame) then
        attempt = (attempt or 0) + 1
        if attempt <= 10 then
            C_Timer.After(0.1, function() UpdatePlate(frame, attempt) end)
        end
        return
    end

    local unit = PlateUnit(frame)

    local info = db.enabled and TotemForUnit(unit)
    local cfg = info and ConfigFor(info.spellID)

    if info and IsTotemEnabled(info, cfg) then
        ShowTotem(frame, unit, info, cfg)
        ApplyHitOverride(unit, frame, cfg)
    else
        ClearTotem(frame)
        ClearHitOverride(unit)
    end
end

local function UpdateAllPlates()
    if not db then return end
    if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
    local ok, plates = pcall(C_NamePlate.GetNamePlates)
    if not ok or type(plates) ~= "table" then return end
    for i = 1, #plates do
        UpdatePlate(plates[i])
    end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, ...)
    if not db then return end
    if event == "NAME_PLATE_UNIT_ADDED" then
        local unit = ...
        local frame = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
        if frame then
            C_Timer.After(0, function() UpdatePlate(frame) end)
        end
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        local unit = ...
        local frame = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
        if frame then
            ClearTotem(frame)
        end
        -- Off-screen plates release their frame, so the phase must survive this
        -- event. It is dropped on UNIT_DIED / UNIT_DESPAWNED and by the TTL prune.
        PruneTickStates()
        ClearHitOverride(unit)
    elseif event == "PLAYER_ENTERING_WORLD" then
        HookDriver()
        C_Timer.After(0, UpdateAllPlates)
    elseif event == "PLAYER_LOGIN" then
        HookDriver()
        BuildTotemTable()
        C_Timer.After(0, UpdateAllPlates)
    elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
        local _, subevent, _, _, _, _, _, destGUID = ...
        if (subevent == "UNIT_DIED" or subevent == "UNIT_DESPAWNED") and destGUID then
            tickState[destGUID] = nil
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        -- One frame later, so the driver's own flush (which clears insets) runs first.
        C_Timer.After(0, FlushPendingHitOverrides)
    end
end)

for _, event in ipairs({ "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "PLAYER_ENTERING_WORLD",
                        "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED", "COMBAT_LOG_EVENT_UNFILTERED" }) do
    pcall(events.RegisterEvent, events, event)
end

-- Options window ---------------------------------------------------------
--
-- Registered as a Blizzard Settings canvas category when the DF Settings
-- backend is available. A standalone movable window is kept as a fallback
-- for clients where SettingsInbound is not loaded.

local PANEL_WIDTH = 760
local PANEL_HEIGHT = 660
local ROW_HEIGHT = 32

local function SortedTotems()
    local list = {}
    for _, spellID in ipairs(TOTEM_SPELL_IDS) do
        local name = GetSpellInfo(spellID)
        if name and totemByName[name] then
            list[#list + 1] = totemByName[name]
        end
    end
    table.sort(list, function(a, b) return a.label < b.label end)
    return list
end

local function FormatInt(value)
    return tostring(math.floor(value + 0.5))
end

local function FormatTick(value)
    if value <= 0 then return "off" end
    return string.format("%.1f", value)
end

local function FormatAlpha(value)
    if value <= 0 then return "def" end
    return string.format("%.2f", value)
end

local function AddBackground(frame, alpha)
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Buttons\\WHITE8X8")
    bg:SetVertexColor(0, 0, 0, alpha or 0.22)
    bg:SetAllPoints(frame)
    return bg
end

local function CreateCheck(parent, name, text, onClick)
    local check = CreateFrame("CheckButton", name, parent, "InterfaceOptionsCheckButtonTemplate")
    local label = _G[name .. "Text"]
    if label then
        label:SetText(text)
        label:SetFontObject("GameFontHighlightSmall")
        label:SetWordWrap(false)
    end
    check:SetScript("OnClick", function(self)
        onClick(self:GetChecked() and true or false)
    end)
    return check
end

local function CreateRawSlider(parent, name, minValue, maxValue, step, onChanged, format)
    local slider = CreateFrame("Slider", name, parent, "OptionsSliderTemplate")
    slider:SetHeight(16)
    slider:SetMinMaxValues(minValue, maxValue)
    slider:SetValueStep(step)
    if slider.SetObeyStepOnDrag then
        slider:SetObeyStepOnDrag(true)
    end

    local textRegion = slider.Text or _G[name .. "Text"]
    local low = slider.Low or _G[name .. "Low"]
    local high = slider.High or _G[name .. "High"]
    if textRegion then textRegion:SetText("") end
    if low then low:Hide() end
    if high then high:Hide() end

    local valueText = slider:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    slider.valueText = valueText
    slider.format = format or FormatInt
    slider.onValueChanged = onChanged
    slider:SetScript("OnValueChanged", function(self, value)
        if self.updating then return end
        if self.valueText then
            self.valueText:SetText(self.format(value))
        end
        if self.onValueChanged then
            self.onValueChanged(value)
        end
    end)
    return slider
end

local function SetSlider(slider, value, display)
    slider.updating = true
    slider:SetValue(value or 0)
    slider.updating = nil
    if slider.valueText then
        if display ~= nil then
            slider.valueText:SetText(display)
        elseif slider.format then
            slider.valueText:SetText(slider.format(value or 0))
        end
    end
end

local function LayoutSettingsPanel(panel)
    local width = panel:GetWidth()
    if not width or width < 300 then width = PANEL_WIDTH end

    local card = panel.headerCard
    local cardWidth = card:GetWidth()
    if not cardWidth or cardWidth < 300 then cardWidth = width end

    local x1 = 12
    local x2 = math.max(210, cardWidth * 0.34)
    local x3 = math.max(430, cardWidth * 0.68)
    panel.cbEnabled:ClearAllPoints()
    panel.cbEnabled:SetPoint("TOPLEFT", card, "TOPLEFT", x1, -74)
    panel.cbName:ClearAllPoints()
    panel.cbName:SetPoint("TOPLEFT", card, "TOPLEFT", x2, -74)
    panel.cbClick:ClearAllPoints()
    panel.cbClick:SetPoint("TOPLEFT", card, "TOPLEFT", x3, -74)
    panel.cbTest:ClearAllPoints()
    panel.cbTest:SetPoint("TOPLEFT", card, "TOPLEFT", x1, -102)

    local margin = 16
    local gap = 20
    local colWidth = math.max(120, (cardWidth - margin * 2 - gap * 2) / 3)
    local sliders = {
        { panel.sliderSize, panel.labelSize },
        { panel.sliderAlpha, panel.labelAlpha },
        { panel.sliderLevel, panel.labelLevel },
    }
    for index = 1, #sliders do
        local slider, label = sliders[index][1], sliders[index][2]
        local x = margin + (index - 1) * (colWidth + gap)
        slider:ClearAllPoints()
        slider:SetPoint("TOPLEFT", card, "TOPLEFT", x, -146)
        slider:SetWidth(colWidth - 4)
        label:ClearAllPoints()
        label:SetPoint("BOTTOMLEFT", slider, "TOPLEFT", 0, 3)
        slider.valueText:ClearAllPoints()
        slider.valueText:SetPoint("BOTTOMRIGHT", slider, "TOPRIGHT", 0, 3)
        slider.valueText:SetJustifyH("RIGHT")
    end

    local scroll = panel.scroll
    local content = panel.content
    local contentWidth = scroll:GetWidth()
    if not contentWidth or contentWidth < 300 then contentWidth = width - 42 end
    contentWidth = contentWidth - 4
    content:SetWidth(contentWidth)

    local labelWidth = math.min(190, math.max(120, contentWidth * 0.27))
    local iconX = 30 + labelWidth + 6
    local startX = iconX + 20 + 10
    local available = math.max(200, contentWidth - startX - 6)
    local colWidth = available / 4
    local sliderWidth = math.max(42, colWidth - 30)

    panel.colTotem:ClearAllPoints()
    panel.colTotem:SetPoint("TOPLEFT", panel, "TOPLEFT", 8 + 30, -218)
    local columns = { panel.colSize, panel.colTick, panel.colAlpha, panel.colLevel }
    for index = 1, 4 do
        local x = 4 + startX + (index - 1) * colWidth
        local header = columns[index]
        header:ClearAllPoints()
        header:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -218)
        header:SetWidth(colWidth)
    end

    for _, row in ipairs(panel.rows) do
        row:SetWidth(contentWidth)
        row.cb:ClearAllPoints()
        row.cb:SetPoint("LEFT", row, "LEFT", 4, 0)
        if row.cb.Text then
            row.cb.Text:SetWidth(labelWidth)
            row.cb.Text:SetJustifyH("LEFT")
        end
        row.iconBg:ClearAllPoints()
        row.iconBg:SetPoint("LEFT", row, "LEFT", iconX - 1, 0)
        row.iconBg:SetSize(20, 20)
        row.icon:ClearAllPoints()
        row.icon:SetPoint("LEFT", row, "LEFT", iconX, 0)
        row.icon:SetSize(18, 18)
        local rowSliders = { row.size, row.tick, row.alpha, row.level }
        for index = 1, 4 do
            local slider = rowSliders[index]
            slider:ClearAllPoints()
            slider:SetPoint("LEFT", row, "LEFT", startX + (index - 1) * colWidth, 0)
            slider:SetWidth(sliderWidth)
            slider.valueText:ClearAllPoints()
            slider.valueText:SetPoint("LEFT", slider, "RIGHT", 3, 0)
            slider.valueText:SetJustifyH("LEFT")
        end
    end
end

local function EnsureSettingsPanel()
    if TotemNameplatesPanel then
        return TotemNameplatesPanel
    end

    local panel = CreateFrame("Frame", "TotemNameplatesPanel", UIParent)
    panel:SetSize(PANEL_WIDTH, PANEL_HEIGHT)
    panel:Hide()
    panel.rows = {}
    panel.colHeaders = {}
    panel.refreshing = false

    local card = CreateFrame("Frame", nil, panel)
    card:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0)
    card:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, 0)
    card:SetHeight(188)
    AddBackground(card, 0.20)
    panel.headerCard = card

    local note = card:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    note:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -8)
    note:SetPoint("TOPRIGHT", card, "TOPRIGHT", -12, -8)
    note:SetJustifyH("LEFT")
    note:SetText("Replaces WotLK totem nameplates with the totem's spell icon. "
        .. "Requires the new nameplate renderer (nameplateEnableNew = 1). "
        .. "Click area expansion only works out of combat (applied after combat ends).")

    local statusText = card:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    statusText:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, -4)
    statusText:SetPoint("TOPRIGHT", note, "BOTTOMRIGHT", 0, -4)
    statusText:SetJustifyH("LEFT")
    panel.statusText = statusText

    panel.cbEnabled = CreateCheck(card, "TotemNameplatesEnable", "Enable TotemNameplates", function(value)
        db.enabled = value
        UpdateAllPlates()
        panel:Refresh()
    end)
    panel.cbName = CreateCheck(card, "TotemNameplatesShowName", "Show totem name above icon", function(value)
        db.showName = value
        UpdateAllPlates()
    end)
    panel.cbClick = CreateCheck(card, "TotemNameplatesClick", "Expand clickable area to icon", function(value)
        db.expandClickArea = value
        UpdateAllPlates()
    end)
    panel.cbTest = CreateCheck(card, "TotemNameplatesTestMode", "Test mode: treat training dummies as Tremor Totem", function(value)
        db.testMode = value
        UpdateAllPlates()
        panel:Refresh()
    end)

    local function AddLabel(text)
        local label = card:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        label:SetText(text)
        return label
    end

    panel.labelSize = AddLabel("Default icon size")
    panel.labelAlpha = AddLabel("Default icon opacity")
    panel.labelLevel = AddLabel("Default display level")

    panel.sliderSize = CreateRawSlider(card, "TotemNameplatesSize", 16, 150, 2, function(value)
        db.size = math.floor(value + 0.5)
        UpdateAllPlates()
    end, FormatInt)

    panel.sliderAlpha = CreateRawSlider(card, "TotemNameplatesAlpha", 0.1, 1, 0.05, function(value)
        db.alpha = value
        UpdateAllPlates()
    end, function(value) return string.format("%.2f", value) end)

    panel.sliderLevel = CreateRawSlider(card, "TotemNameplatesLevel", 1, 10, 1, function(value)
        db.level = math.floor(value + 0.5)
        UpdateAllPlates()
    end, FormatInt)

    local listTitle = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    listTitle:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -198)
    listTitle:SetText("Totem icons")
    panel.listTitle = listTitle

    local function AddColumnHeader(text)
        local fs = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        fs:SetText(text)
        fs:SetJustifyH("CENTER")
        fs:SetWordWrap(false)
        return fs
    end

    panel.colTotem = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    panel.colTotem:SetText("Totem")
    panel.colTotem:SetJustifyH("LEFT")
    panel.colSize = AddColumnHeader("Size")
    panel.colTick = AddColumnHeader("Tick")
    panel.colAlpha = AddColumnHeader("Opacity")
    panel.colLevel = AddColumnHeader("Level")

    local scrollBg = panel:CreateTexture(nil, "BACKGROUND")
    scrollBg:SetTexture("Interface\\Buttons\\WHITE8X8")
    scrollBg:SetVertexColor(0, 0, 0, 0.22)
    panel.scrollBg = scrollBg

    local scroll = CreateFrame("ScrollFrame", "TotemNameplatesScrollFrame", panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -240)
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -34, 8)
    panel.scroll = scroll
    scrollBg:SetPoint("TOPLEFT", scroll, "TOPLEFT", -4, 4)
    scrollBg:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT", 4, -4)

    local content = CreateFrame("Frame", nil, scroll)
    scroll:SetScrollChild(content)
    panel.content = content

    local list = SortedTotems()
    for index, info in ipairs(list) do
        local cfg = ConfigFor(info.spellID)
        local row = CreateFrame("Frame", nil, content)
        row:SetHeight(ROW_HEIGHT)
        row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
        row.info = info
        row.cfg = cfg

        row.bg = row:CreateTexture(nil, "BACKGROUND")
        row.bg:SetTexture("Interface\\Buttons\\WHITE8X8")
        row.bg:SetAllPoints()
        if index % 2 == 0 then
            row.bg:SetVertexColor(0.6, 0.6, 0.6, 0.06)
        else
            row.bg:SetVertexColor(0, 0, 0, 0)
        end

        row.cb = CreateCheck(row, "TotemNameplatesRow" .. info.spellID, info.label, function(value)
            cfg.enabled = value and true or false
            UpdateAllPlates()
        end)

        row.iconBg = row:CreateTexture(nil, "BORDER")
        row.iconBg:SetTexture("Interface\\Buttons\\WHITE8X8")
        row.iconBg:SetVertexColor(0, 0, 0, 0.55)

        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetTexture(info.icon)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

        row.size = CreateRawSlider(row, "TotemNameplatesRow" .. info.spellID .. "Size", 0, 150, 2, function(value)
            local number = math.floor(value + 0.5)
            cfg.size = number > 0 and number or nil
            UpdateAllPlates()
        end, FormatInt)

        row.tick = CreateRawSlider(row, "TotemNameplatesRow" .. info.spellID .. "Tick", 0, 10, 0.5, function(value)
            local number = math.floor(value * 2 + 0.5) / 2
            cfg.tick = number
            UpdateAllPlates()
        end, FormatTick)

        row.alpha = CreateRawSlider(row, "TotemNameplatesRow" .. info.spellID .. "Alpha", 0, 1, 0.05, function(value)
            cfg.alpha = value > 0 and value or nil
            UpdateAllPlates()
        end, FormatAlpha)

        row.level = CreateRawSlider(row, "TotemNameplatesRow" .. info.spellID .. "Level", 0, 10, 1, function(value)
            local number = math.floor(value + 0.5)
            cfg.level = number > 0 and number or nil
            UpdateAllPlates()
        end, FormatInt)

        panel.rows[#panel.rows + 1] = row
    end

    content:SetHeight(math.max(1, #list * ROW_HEIGHT))

    function panel:Refresh()
        if self.refreshing then return end
        self.refreshing = true

        self.cbEnabled:SetChecked(db.enabled and true or false)
        self.cbName:SetChecked(db.showName and true or false)
        self.cbClick:SetChecked(db.expandClickArea and true or false)
        self.cbTest:SetChecked(db.testMode and true or false)
        SetSlider(self.sliderSize, db.size or 48, FormatInt(db.size or 48))
        SetSlider(self.sliderAlpha, db.alpha or 1, string.format("%.2f", db.alpha or 1))
        SetSlider(self.sliderLevel, db.level or 1, FormatInt(db.level or 1))

        for _, row in ipairs(self.rows) do
            local cfg = ConfigFor(row.info.spellID)
            row.cb:SetChecked(cfg.enabled ~= false)
            SetSlider(row.size, cfg.size or 0, FormatInt(cfg.size or 0))
            SetSlider(row.tick, cfg.tick or 0, FormatTick(cfg.tick or 0))
            SetSlider(row.alpha, cfg.alpha or 0, FormatAlpha(cfg.alpha or 0))
            SetSlider(row.level, cfg.level or 0, FormatInt(cfg.level or 0))
        end

        if GetCVar(FORCE_NEW_CVAR) == "1" then
            self.statusText:SetText("|cff20ff20New nameplates: on.|r")
        else
            self.statusText:SetText("|cffff5555New nameplates are off (nameplateEnableNew = 0) - enable them in Interface -> Names, then /reload.|r")
        end

        self.refreshing = false
    end

    panel:SetScript("OnSizeChanged", function(self)
        LayoutSettingsPanel(self)
    end)
    panel:SetScript("OnShow", function(self)
        LayoutSettingsPanel(self)
        self:Refresh()
    end)

    LayoutSettingsPanel(panel)

    TotemNameplatesPanel = panel
    return panel
end

local function EnsureOptionsWindow()
    if TotemNameplatesOptionsFrame then
        return TotemNameplatesOptionsFrame
    end

    local frame = CreateFrame("Frame", "TotemNameplatesOptionsFrame", UIParent, "BasicFrameTemplateWithInset")
    frame:SetSize(PANEL_WIDTH + 24, PANEL_HEIGHT + 24)
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:Hide()
    if frame.TitleText then
        frame.TitleText:SetText("TotemNameplates")
    end
    if frame.CloseButton then
        frame.CloseButton:SetScript("OnClick", function() frame:Hide() end)
    end

    local panel = EnsureSettingsPanel()
    panel:SetParent(frame)
    panel:ClearAllPoints()
    panel:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -30)
    panel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 12)
    panel:Show()

    TotemNameplatesOptionsFrame = frame
    return frame
end

local function RegisterBlizzardSettings()
    if TotemNameplatesCategory then
        return true
    end
    if type(Settings) ~= "table" or type(SettingsInbound) ~= "table" then
        return false
    end
    if not (Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then
        return false
    end

    local panel = EnsureSettingsPanel()
    local ok, category = pcall(Settings.RegisterCanvasLayoutCategory, panel, "TotemNameplates")
    if not ok or not category then
        return false
    end
    local ok2 = pcall(Settings.RegisterAddOnCategory, category)
    if not ok2 then
        return false
    end
    TotemNameplatesCategory = category
    return true
end

local function TryRegisterBlizzardSettings()
    return RegisterBlizzardSettings()
end

-- Slash command ----------------------------------------------------------

local function OpenOptions()
    if TryRegisterBlizzardSettings() and TotemNameplatesCategory and Settings and Settings.OpenToCategory then
        local id = TotemNameplatesCategory.ID
        if id == nil and TotemNameplatesCategory.GetID then
            id = TotemNameplatesCategory:GetID()
        end
        if id ~= nil then
            local ok = pcall(Settings.OpenToCategory, id)
            if ok then
                return
            end
        end
    end

    local panel = EnsureOptionsWindow()
    panel:Show()
    if TotemNameplatesPanel then
        TotemNameplatesPanel:Refresh()
    end
end

local function Status()
    Print(("enabled=%s size=%d alpha=%.2f name=%s clickArea=%s level=%d testMode=%s")
        :format(tostring(db.enabled), db.size or 0, db.alpha or 1,
                tostring(db.showName), tostring(db.expandClickArea), db.level or 1,
                tostring(db.testMode)))

    if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
    local plates = C_NamePlate.GetNamePlates()
    for i = 1, #plates do
        local frame = plates[i]
        local icon = frame and frame.TotemNameplatesIcon
        if icon and icon:IsShown() then
            local unit = PlateUnit(frame)
            local info = TotemForUnit(unit)
            local cfg = info and ConfigFor(info.spellID)
            local guid = frame.TotemNameplatesGuid
            Print(("%s: icon %.0fx%.0f tick=%s state=%s level=%d frameLevel=%.0f")
                :format(tostring(unit), icon:GetWidth(), icon:GetHeight(),
                        tostring(cfg and cfg.tick or 0),
                        tostring(guid and tickState[guid] ~= nil),
                        LevelFor(cfg), frame:GetFrameLevel()))
        end
    end
end
local commands = {
    on = function() db.enabled = true; UpdateAllPlates() end,
    off = function() db.enabled = false; UpdateAllPlates() end,
    name = function() db.showName = not db.showName; UpdateAllPlates() end,
    click = function() db.expandClickArea = not db.expandClickArea; UpdateAllPlates() end,
    test = function() db.testMode = not db.testMode; UpdateAllPlates() end,
    status = Status,
    config = OpenOptions,
    size = function(value)
        local size = tonumber(value)
        if not size then
            Print("usage: /tnp size <16-150>")
            return
        end
        db.size = math.max(16, math.min(150, size))
        UpdateAllPlates()
    end,
    level = function(value)
        local level = tonumber(value)
        if not level then
            Print("usage: /tnp level <1-10>  (1 = normal, 10 = on top of the UI)")
            return
        end
        db.level = math.max(1, math.min(LEVEL_COUNT, math.floor(level + 0.5)))
        UpdateAllPlates()
    end,
}

SLASH_TOTEMNAMEPLATES1 = "/tnp"
SLASH_TOTEMNAMEPLATES2 = "/totemnp"
SlashCmdList.TOTEMNAMEPLATES = function(input)
    local command, value = (input or ""):match("^(%S*)%s*(.-)$")
    command = (command or ""):lower()

    if command == "" then
        OpenOptions()
    elseif commands[command] then
        commands[command](value)
        Status()
    else
        Print("commands: /tnp (options) | /tnp status | /tnp on | /tnp off | /tnp size <n> | /tnp level <1-10> | /tnp name | /tnp click | /tnp test")
    end
end

-- Init -------------------------------------------------------------------

local init = CreateFrame("Frame")
init:RegisterEvent("ADDON_LOADED")
init:SetScript("OnEvent", function(_, _, loaded)
    if loaded ~= ADDON_NAME then return end

    TotemNameplatesDB = TotemNameplatesDB or {}
    db = TotemNameplatesDB
    for key, value in pairs(DEFAULTS) do
        if db[key] == nil then db[key] = value end
    end
    db.totems = db.totems or {}
    -- Searing / Magma used to ship with a 2s tick; they are attack totems, not
    -- pulse totems, so clear that value once for existing profiles.
    if not db.tickCleanupV2 then
        db.tickCleanupV2 = true
        for _, spellID in ipairs({ 3599, 8190 }) do
            local cfg = db.totems[spellID]
            if type(cfg) == "table" then cfg.tick = 0 end
        end
    end
    -- Border settings were removed; framing is fixed to the ATT behaviour.
    db.border = nil
    db.borderStyle = nil
    db.borderStyleMigrated = nil

    HookDriver()
    BuildTotemTable()
    if C_Timer and C_Timer.NewTicker then
        pcall(C_Timer.NewTicker, 60, PruneTickStates)
        -- The engine owns plate frame levels; this only re-raises a totem plate
        -- that dropped back to the level the client handed it.
        pcall(C_Timer.NewTicker, 0.25, ReassertPlateLevels)
    end
    for _, info in ipairs(SortedTotems()) do
        ConfigFor(info.spellID)
    end

    -- Totem plates only exist while this CVar is on.
    if db.enabled then
        SetCvarIfExists(ENEMY_TOTEMS_CVAR, "1")
    end


    TryRegisterBlizzardSettings()
    local registerFrame = CreateFrame("Frame")
    registerFrame:RegisterEvent("PLAYER_LOGIN")
    registerFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
    registerFrame:RegisterEvent("ADDON_LOADED")
    registerFrame:SetScript("OnEvent", function(self)
        if TryRegisterBlizzardSettings() then
            self:UnregisterAllEvents()
        end
    end)
    if C_Timer and C_Timer.After then
        C_Timer.After(1, function()
            if TryRegisterBlizzardSettings() and registerFrame then
                registerFrame:UnregisterAllEvents()
            end
        end)
        C_Timer.After(3, function()
            if TryRegisterBlizzardSettings() and registerFrame then
                registerFrame:UnregisterAllEvents()
            end
        end)
    end

    C_Timer.After(0, UpdateAllPlates)
end)
