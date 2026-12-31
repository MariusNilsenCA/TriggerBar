local FrameAPI = getmetatable(CreateFrame("Frame")).__index
local rawSet, rawGet = FrameAPI.SetAlpha, FrameAPI.GetAlpha

local DOT_FADE_SPEED = 8  -- higher = faster fade (100 = instant)

-- Feature switches. Saved in TriggerBarDB; change them in game with /trigbar.
local DEFAULTS = {
  crossBar      = true,   -- action bar fully visible while a trigger/shoulder is held or you have a target
  reticle       = true,   -- reticle dot hidden until both triggers are held
  names         = true,   -- name display above the dot
  cursor        = true,   -- name display at the mouse cursor too, while the cursor is visible
  objects       = true,   -- names of items and objects (loot, chests, nodes)
  quests        = true,   -- incomplete quest objectives
  type          = false,  -- race / creature type (Humanoid, Beast ...)
  level         = false,  -- "Level 60" in the info line
  guild         = false,  -- the <guild> line
  hideShoulders = true,   -- shoulder icons only shown while LB/RB is held
  hideShadow    = true,   -- shadow behind the controller layout always hidden
  hideMacroNames = true,  -- macro names on the action buttons always hidden
}
local DB = CopyTable and CopyTable(DEFAULTS) or {}
if not CopyTable then for k, v in pairs(DEFAULTS) do DB[k] = v end end

-- Name display (like HoverName), shown with the dot or at the mouse cursor
local UNITS = { "mouseover" }  -- only the unit under the dot or cursor
local NAME_SIZE = 14
local INFO_SIZE = 11
local NAME_OFFSET_Y = 10  -- space between the dot (or cursor) and the text

-- Cross bar
local shown = false
local saved = 0
local BAR

-- Reticle (dot)
local RET
local retGame = 1   -- alpha that the game wants for the reticle
local retLevel = 0  -- our fade level, 0 to 1

local function WantShown()
  return IsKeyDown("PADLTRIGGER")
    or IsKeyDown("PADRTRIGGER")
    or IsKeyDown("PADLSHOULDER")
    or IsKeyDown("PADRSHOULDER")
    or UnitExists("target")
end

local function BothTriggers()
  return IsKeyDown("PADLTRIGGER") and IsKeyDown("PADRTRIGGER")
end

local function InitReticle()
  RET = GamepadReticle
  if not RET then return end
  retGame = rawGet(RET) or 1
  hooksecurefunc(RET, "SetAlpha", function(self, a)
    retGame = a or 0
    if DB.reticle then rawSet(self, retGame * retLevel) end
  end)
  if DB.reticle then rawSet(RET, retGame * retLevel) end
end

---------------------------------------------------------------------------
-- Hidden elements
---------------------------------------------------------------------------

local function Shoulders()
  return IsKeyDown("PADLSHOULDER") or IsKeyDown("PADRSHOULDER")
end

local function Never()
  return false
end

-- UI elements that are see-through unless "show" returns true.
-- "path" is the name from /fstack; a dot means "a part of" the frame before it.
-- "match" hides every named element whose name fits the pattern (Lua pattern:
-- ^ = name starts here, $ = name ends here, .* = anything in between).
-- "key" is the setting that turns the entry on or off.
local HIDDEN = {
  { path = "GamepadMainActionBarFramePageUnit.LeftShoulderIcon",        show = Shoulders, key = "hideShoulders" },
  { path = "GamepadMainActionBarFramePageUnit.LeftShoulderBackground",  show = Shoulders, key = "hideShoulders" },
  { path = "GamepadMainActionBarFramePageUnit.RightShoulderIcon",       show = Shoulders, key = "hideShoulders" },
  { path = "GamepadMainActionBarFramePageUnit.RightShoulderBackground", show = Shoulders, key = "hideShoulders" },
  { match = "^Gamepad.*BackgroundFocus$",                               show = Never,     key = "hideShadow" },  -- the shadow
  { match = "^ActionButton%d+Name$",                                    show = Never,     key = "hideMacroNames" },
  { match = "^MultiBar%a+Button%d+Name$",                               show = Never,     key = "hideMacroNames" },
}

-- The macro name text of every action button under these frames (the Gamepad UI's buttons have
-- no names of their own, so they are found by looking through the frames).
local MACRO_ROOTS = { "GamepadMainActionBarFrame" }

-- Finds the element for a path like "FrameName.Part.Part".
-- A part like "#3" means the 3rd texture/text of the frame (for parts without a name).
local function Resolve(path)
  local obj
  for part in path:gmatch("[^%.]+") do
    local n = part:match("^#(%d+)$")
    if obj == nil then obj = _G[part]
    elseif n and obj.GetRegions then obj = select(tonumber(n), obj:GetRegions())
    else obj = obj[part] end
    if type(obj) ~= "table" then return nil end
  end
  return obj
end

-- One entry per element that is found; "match" entries can find many.
local targets, known = {}, {}

local function AddTarget(obj, show, name, key)
  if known[obj] then return end
  local mt = getmetatable(obj)
  local api = mt and mt.__index
  if type(api) ~= "table" or not (api.SetAlpha and api.GetAlpha) then return end
  local t = { obj = obj, set = api.SetAlpha, show = show, name = name, key = key,
              orig = api.GetAlpha(obj) or 1 }
  known[obj] = t
  targets[#targets + 1] = t
  hooksecurefunc(obj, "SetAlpha", function(self, a)
    if t.active then
      t.set(self, t.visible and 1 or 0)
    else
      t.orig = a or t.orig  -- remember what the game wants, for when it is turned off
    end
  end)
end

-- Looks for elements that were not found yet. Matching names means going
-- through all global names, so that only happens every few seconds.
local function FindMacroNames()
  local function walk(obj, depth)
    local name = obj.Name
    if type(name) == "table" and name.IsObjectType and name:IsObjectType("FontString")
      and (obj.action ~= nil or obj.GetAttribute) then
      AddTarget(name, Never, "macro name", "hideMacroNames")
    end
    if depth < 6 and obj.GetChildren then
      for _, c in ipairs({ obj:GetChildren() }) do walk(c, depth + 1) end
    end
  end
  for _, root in ipairs(MACRO_ROOTS) do
    local obj = _G[root]
    if obj then walk(obj, 0) end
  end
end

local scanT = 0
local function FindTargets(elapsed)
  scanT = scanT - elapsed
  if scanT > 0 then return end
  scanT = 5
  if DB.hideMacroNames then FindMacroNames() end
  for _, h in ipairs(HIDDEN) do
    if h.path and not h.found then
      local obj = Resolve(h.path)
      if obj then
        h.found = true
        AddTarget(obj, h.show, h.path, h.key)
      end
    elseif h.match and DB[h.key] then
      for name, obj in pairs(_G) do
        if type(name) == "string" and type(obj) == "table" and name:find(h.match) then
          AddTarget(obj, h.show, name, h.key)
        end
      end
    end
  end
end

-- Shown: full alpha, and shown again if the game hid it (not possible for
-- protected frames in combat). Hidden: alpha 0.
local function UpdateHidden(elapsed)
  FindTargets(elapsed)
  for _, t in ipairs(targets) do
    if not DB[t.key] then
      -- Turned off: give the element back to the game (once).
      if t.active then
        t.active = false
        t.set(t.obj, t.orig)
      end
    else
      if not t.active then
        t.active = true
        t.orig = t.obj:GetAlpha() or t.orig
      end
      t.visible = t.show() and true or false
      if t.visible and t.obj.IsShown and not t.obj:IsShown() then
        local locked = t.obj.IsProtected and t.obj:IsProtected() and InCombatLockdown()
        if not locked then pcall(t.obj.Show, t.obj) end
      end
      t.set(t.obj, t.visible and 1 or 0)
    end
  end
end

---------------------------------------------------------------------------
-- Name display
---------------------------------------------------------------------------

-- In combat the game can return "secret" values. We cannot compare or join
-- them, so we skip them. Only SetText may receive a secret value.
local function Safe(v)
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

local function Exists(u)
  local e = UnitExists(u)
  if issecretvalue and issecretvalue(e) then return false end
  return e and true or false
end

local function FindUnit()
  for _, u in ipairs(UNITS) do
    if Exists(u) then return u end
  end
end

local nf = CreateFrame("Frame", "TriggerBarNameFrame", UIParent)
nf:SetSize(1, 1)
nf:SetFrameStrata("TOOLTIP")
nf:Hide()

-- From the bottom up: quest lines, name, info line, guild.
-- Each quest line has its own text, because a "secret" line (in dungeons) can
-- only be passed to SetText, never joined with other text.
local MAX_QUEST_LINES = 6
local questLines = {}  -- index 1 is the bottom line

local function QuestLineText(i)
  local fs = questLines[i]
  if fs then return fs end
  fs = nf:CreateFontString(nil, "OVERLAY")
  fs:SetFont(STANDARD_TEXT_FONT, INFO_SIZE, "OUTLINE")
  fs:SetJustifyH("CENTER")
  fs:SetWordWrap(false)
  fs:SetTextColor(1, 1, 1)
  if i == 1 then
    fs:SetPoint("BOTTOM", nf, "BOTTOM", 0, 0)
  else
    fs:SetPoint("BOTTOM", QuestLineText(i - 1), "TOP", 0, 1)
  end
  questLines[i] = fs
  return fs
end

local nameText = nf:CreateFontString(nil, "OVERLAY")
nameText:SetFont(STANDARD_TEXT_FONT, NAME_SIZE, "OUTLINE")
nameText:SetPoint("BOTTOM", nf, "BOTTOM", 0, 0)

-- Shows the quest lines (in tooltip order, top first) under the name.
local function ShowQuestLines(list)
  local n = math.min(#list, MAX_QUEST_LINES)
  for i = 1, n do
    local fs = QuestLineText(i)
    -- The last line of the list goes at the bottom
    pcall(fs.SetText, fs, list[n - i + 1])
    fs:Show()
  end
  for i = n + 1, #questLines do
    questLines[i]:SetText("")
    questLines[i]:Hide()
  end
  nameText:ClearAllPoints()
  if n > 0 then
    nameText:SetPoint("BOTTOM", questLines[n], "TOP", 0, 2)
  else
    nameText:SetPoint("BOTTOM", nf, "BOTTOM", 0, 0)
  end
end

local infoText = nf:CreateFontString(nil, "OVERLAY")
infoText:SetFont(STANDARD_TEXT_FONT, INFO_SIZE, "OUTLINE")
infoText:SetPoint("BOTTOM", nameText, "TOP", 0, 2)

local guildText = nf:CreateFontString(nil, "OVERLAY")
guildText:SetFont(STANDARD_TEXT_FONT, INFO_SIZE, "OUTLINE")
guildText:SetPoint("BOTTOM", infoText, "TOP", 0, 2)

local CLASSIFICATION = {
  elite = "Elite", rare = "Rare", rareelite = "Rare Elite", worldboss = "Boss",
}

local function UnitColor(u)
  if Safe(UnitIsPlayer(u)) then
    local _, class = UnitClass(u)
    class = Safe(class)
    local c = class and RAID_CLASS_COLORS[class]
    if c then return c.r, c.g, c.b end
  end
  local reaction = Safe(UnitReaction("player", u))
  local c = reaction and FACTION_BAR_COLORS[reaction]
  if c then return c.r, c.g, c.b end
  return 1, 1, 1
end

local function InfoLine(u)
  local parts = {}
  local lvl = DB.level and Safe(UnitLevel(u))
  if lvl then
    parts[#parts + 1] = (lvl < 0) and "Level ??" or ("Level " .. lvl)
  end
  local cls = Safe(UnitClassification(u))
  if cls and CLASSIFICATION[cls] then parts[#parts + 1] = CLASSIFICATION[cls] end
  if DB.type then
    if Safe(UnitIsPlayer(u)) then
      local race = Safe(UnitRace(u))
      if race then parts[#parts + 1] = race end
    else
      local ctype = Safe(UnitCreatureType(u))
      if ctype then parts[#parts + 1] = ctype end
    end
  end
  if Safe(UnitIsDead(u)) then parts[#parts + 1] = "Dead" end
  if Safe(UnitIsAFK(u)) then parts[#parts + 1] = "AFK" end
  return table.concat(parts, " - ")
end

-- Quest objectives: the game puts them in the tooltip data.
-- A line like "3/8 Boars slain" or "40%" is incomplete when the number is below the goal.
local function IsIncomplete(text)
  local a, b = text:match("(%d+)/(%d+)")
  if a then return tonumber(a) < tonumber(b) end
  local p = text:match("(%d+)%%")
  if p then return tonumber(p) < 100 end
  return true
end

-- Returns a list of quest lines to show. A line whose text is secret (in
-- dungeons) cannot be read, so it is shown as it is, even when complete.
local function QuestFromData(data)
  local out = {}
  if type(data) ~= "table" or type(data.lines) ~= "table" then return out end
  local objType = (Enum and Enum.TooltipDataLineType
    and Enum.TooltipDataLineType.QuestObjective) or 8
  for _, line in ipairs(data.lines) do
    local t = Safe(line.type)
    if t == objType then
      local raw = line.leftText
      if issecretvalue and issecretvalue(raw) then
        out[#out + 1] = raw
      elseif type(raw) == "string" and IsIncomplete(raw) then
        out[#out + 1] = raw
      end
    end
  end
  return out
end

local function UnitTooltipData(u)
  if not (C_TooltipInfo and C_TooltipInfo.GetUnit) then return nil end
  local ok, data = pcall(C_TooltipInfo.GetUnit, u)
  if ok then return data end
end

local function QuestLines(u)
  return QuestFromData(UnitTooltipData(u))
end

-- Items and objects: they are not units. We ask for the tooltip data of the
-- object under the cursor. The GameTooltip text is not used: it stays there while
-- the tooltip fades out, so the name would linger after the cursor moved away.
local function WorldCursorData()
  if not (C_TooltipInfo and C_TooltipInfo.GetWorldCursor) then return nil end
  local ok, data = pcall(C_TooltipInfo.GetWorldCursor)
  if ok and type(data) == "table" and type(data.lines) == "table" then
    return data
  end
end

-- With a controller, the world cursor data also describes the soft target: the thing
-- you are facing, even when the dot or cursor is not on it. Only called when there is
-- no mouseover unit, so data about a unit is always the soft target.
local function IsOnlySoftTarget(data)
  local unitType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit
  local dataType = Safe(data.type)
  if unitType and dataType == unitType then return true end
  local guid = Safe(data.guid)
  if not guid or guid ~= Safe(UnitGUID("softinteract")) then return false end
  -- An object that is the soft target: is the dot or cursor on it as well?
  if Safe(UnitGUID("mouseover")) == guid then return false end
  return not (UnitIsGameObject and Safe(UnitIsGameObject("mouseover")))
end

-- Returns name, tooltip data
local function ObjectInfo()
  local data = WorldCursorData()
  if data and data.lines[1] and not IsOnlySoftTarget(data) then
    local name = Safe(data.lines[1].leftText)
    if type(name) == "string" and name ~= "" then return name, data end
  end
end

local NO_QUESTS = {}
local questCache, lastKey, questTick = NO_QUESTS, nil, 0

local function SetQuest(key, getter)
  questTick = questTick + 1
  if key ~= lastKey or questTick >= 5 then
    lastKey, questTick = key, 0
    questCache = getter()
  end
  ShowQuestLines(questCache)
end

-- The mouse cursor is visible and over the game world, not over a window or button.
local function CursorOnWorld()
  if not (DB.names and DB.cursor) or not IsCursorVisible() then return false end
  local foci = GetMouseFoci and GetMouseFoci()
  local focus = foci and foci[1]
  return focus == nil or focus == WorldFrame
end

local function MoveToCursor()
  local x, y = GetCursorPosition()
  local scale = nf:GetEffectiveScale()
  nf:ClearAllPoints()
  nf:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", x / scale, y / scale + NAME_OFFSET_Y)
end

-- The unit in the name display (nil for an object).
local shownUnit, shownGUID

-- Checked every frame, so the name goes away as soon as nothing is under the dot or cursor.
local function TargetChanged()
  local u = FindUnit()
  if u ~= shownUnit then return true end
  if u then return Safe(UnitGUID(u)) ~= shownGUID end
  return ObjectInfo() == nil
end

local function UpdateName(level, atCursor)
  if not DB.names or level <= 0 then
    nf:Hide()
    return
  end

  local u = FindUnit()
  local objName, objData
  if not u and DB.objects then
    objName, objData = ObjectInfo()
  end
  if not u and not objName then
    nf:Hide()
    return
  end

  shownUnit, shownGUID = u, u and Safe(UnitGUID(u))

  -- Put the text above the cursor or the dot
  if atCursor then
    MoveToCursor()
  else
    local anchor = RET and ((RET.Icons and RET.Icons.StandardIcon) or RET)
    nf:ClearAllPoints()
    if anchor then
      nf:SetPoint("BOTTOM", anchor, "TOP", 0, NAME_OFFSET_Y)
    else
      nf:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    end
  end

  if u then
    pcall(nameText.SetText, nameText, UnitName(u))
    nameText:SetTextColor(UnitColor(u))
    infoText:SetText(InfoLine(u))
    infoText:SetTextColor(0.8, 0.8, 0.8)

    if DB.quests then
      local guid = Safe(UnitGUID(u))
      SetQuest(u .. tostring(guid), function() return QuestLines(u) end)
    else
      ShowQuestLines(NO_QUESTS)
    end

    local guild = DB.guild and Safe(GetGuildInfo(u))
    guildText:SetText(guild and ("<" .. guild .. ">") or "")
    guildText:SetTextColor(0.4, 0.9, 0.4)
  else
    nameText:SetText(objName)
    nameText:SetTextColor(1, 0.82, 0)
    infoText:SetText("")
    guildText:SetText("")
    if DB.quests and objData then
      SetQuest("obj:" .. objName, function() return QuestFromData(WorldCursorData()) end)
    else
      ShowQuestLines(NO_QUESTS)
    end
  end

  nf:Show()
end

---------------------------------------------------------------------------
-- Main
---------------------------------------------------------------------------

local RegisterOptionsPanel  -- defined in the Settings section below

local f = CreateFrame("Frame", "TriggerBarListener", UIParent)
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(_, event, addon)
  if event == "ADDON_LOADED" then
    if addon ~= "TriggerBar" then return end
    TriggerBarDB = TriggerBarDB or {}
    for k, v in pairs(DEFAULTS) do
      if TriggerBarDB[k] == nil then TriggerBarDB[k] = v end
    end
    DB = TriggerBarDB
    RegisterOptionsPanel()
    return
  end
  BAR = GamepadMainActionBarFrame
  if BAR then
    hooksecurefunc(BAR, "SetAlpha", function(_, a)
      saved = a
      if shown then rawSet(BAR, 1) end
    end)
  end
  InitReticle()
end)

local nameT = 0
local retWasOn = true
local wasAtCursor = false

f:SetScript("OnUpdate", function(_, elapsed)
  local both = BothTriggers() and true or false

  -- Hidden elements: see-through unless their button is held
  UpdateHidden(elapsed)

  -- Reticle: faded out, fades in while both triggers are held
  if not RET and GamepadReticle then InitReticle() end
  if RET then
    local target = both and 1 or 0
    if retLevel < target then
      retLevel = math.min(target, retLevel + elapsed * DOT_FADE_SPEED)
    elseif retLevel > target then
      retLevel = math.max(target, retLevel - elapsed * DOT_FADE_SPEED)
    end
    if DB.reticle then rawSet(RET, retGame * retLevel) end
  else
    retLevel = both and 1 or 0
  end
  -- Turned off: let the game control the dot again.
  if RET and not DB.reticle and retWasOn then rawSet(RET, retGame) end
  retWasOn = DB.reticle

  -- Name display: follows the mouse cursor while it is visible, otherwise the dot
  local atCursor = CursorOnWorld()
  local nameLevel = atCursor and 1 or retLevel
  nameT = nameT + elapsed
  if nameT >= 0.1 or atCursor ~= wasAtCursor or (nf:IsShown() and TargetChanged()) then
    nameT = 0
    wasAtCursor = atCursor
    UpdateName(nameLevel, atCursor)
  end
  if nf:IsShown() then
    nf:SetAlpha(nameLevel)
    if atCursor then MoveToCursor() end
  end

  -- Cross bar
  if not BAR then return end
  local now = DB.crossBar and WantShown() and true or false
  if now ~= shown then
    if now then
      saved = rawGet(BAR)
      shown = true
    else
      shown = false
      rawSet(BAR, saved)
    end
  end
  if shown then rawSet(BAR, 1) end
end)

---------------------------------------------------------------------------
-- Settings window
---------------------------------------------------------------------------

local OPTIONS = {
  { header = "Cross bar and reticle" },
  { key = "crossBar", label = "Show cross bar on trigger",
    tip = "The action bar is fully visible while you hold a trigger or shoulder button, or have a target." },
  { key = "reticle", label = "Hide reticle dot",
    tip = "The reticle stays hidden and fades in while you hold both triggers." },
  { header = "Name display" },
  { key = "names", label = "Show name above the dot",
    tip = "While both triggers are held, the name of the unit or object under the dot is shown." },
  { key = "cursor", parent = "names", label = "Also at the mouse cursor",
    tip = "While the mouse cursor is visible, the name of the unit or object under it is shown above it. No buttons needed." },
  { key = "objects", parent = "names", label = "Items and objects",
    tip = "Show names of loot, chests and gathering nodes." },
  { key = "quests", parent = "names", label = "Quest objectives",
    tip = "List incomplete quest objectives under the name." },
  { key = "type", parent = "names", label = "Race / creature type" },
  { key = "level", parent = "names", label = "Level" },
  { key = "guild", parent = "names", label = "Guild" },
  { header = "Hidden elements" },
  { key = "hideShoulders", label = "Hide shoulder icons",
    tip = "The LB / RB icons and their backgrounds only show while LB or RB is held." },
  { key = "hideMacroNames", label = "Hide macro names",
    tip = "Always hide the macro names on the action buttons." },
  { key = "hideShadow", label = "Hide controller shadow",
    tip = "Always hide the shadow behind the controller layout." },
}

-- Puts the checkboxes in "parent". Returns the height used.
local function BuildOptions(parent, x, y)
  local boxes = {}
  local startY = y

  local function Refresh()
    for _, b in ipairs(boxes) do
      b:SetChecked(DB[b.opt.key] and true or false)
      local on = not b.opt.parent or DB[b.opt.parent]
      b:SetEnabled(on and true or false)
      if on then b.label:SetTextColor(1, 1, 1) else b.label:SetTextColor(0.5, 0.5, 0.5) end
    end
  end

  for _, o in ipairs(OPTIONS) do
    if o.header then
      if y ~= startY then y = y - 8 end
      local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
      h:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
      h:SetText(o.header)
      y = y - 20
    else
      local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
      cb:SetSize(26, 26)
      cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x + (o.parent and 22 or 0), y)
      if cb.Text then cb.Text:SetText("") end
      cb.opt = o
      cb.label = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
      cb.label:SetPoint("LEFT", cb, "RIGHT", 2, 1)
      cb.label:SetText(o.label)
      cb:SetScript("OnClick", function(self)
        DB[o.key] = self:GetChecked() and true or false
        Refresh()
      end)
      cb:SetScript("OnEnter", function(self)
        if not o.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(o.label, 1, 1, 1)
        GameTooltip:AddLine(o.tip, nil, nil, nil, true)
        GameTooltip:Show()
      end)
      cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
      boxes[#boxes + 1] = cb
      y = y - 26
    end
  end

  local reset = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  reset:SetSize(140, 22)
  reset:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y - 10)
  reset:SetText("Reset to defaults")
  reset:SetScript("OnClick", function()
    for k, v in pairs(DEFAULTS) do DB[k] = v end
    Refresh()
  end)
  y = y - 42

  parent:HookScript("OnShow", Refresh)
  Refresh()
  return startY - y
end

-- A panel in the game's Options > AddOns list.
RegisterOptionsPanel = function()
  local panel = CreateFrame("Frame")
  panel.name = "TriggerBar"
  local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText("TriggerBar")
  BuildOptions(panel, 16, -48)
  local ok = pcall(function()
    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
      local cat = Settings.RegisterCanvasLayoutCategory(panel, "TriggerBar")
      Settings.RegisterAddOnCategory(cat)
    elseif InterfaceOptions_AddCategory then
      InterfaceOptions_AddCategory(panel)
    end
  end)
  if not ok then panel:Hide() end
end

-- A small window of its own, opened with /trigbar.
local win
local function ToggleWindow()
  if not win then
    win = CreateFrame("Frame", "TriggerBarOptions", UIParent,
      BackdropTemplateMixin and "BackdropTemplate" or nil)
    win:SetFrameStrata("DIALOG")
    win:SetPoint("CENTER")
    win:SetMovable(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", win.StopMovingOrSizing)
    win:SetClampedToScreen(true)
    if win.SetBackdrop then
      win:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
      })
    else
      local bg = win:CreateTexture(nil, "BACKGROUND")
      bg:SetAllPoints()
      bg:SetColorTexture(0, 0, 0, 0.85)
    end

    local title = win:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -18)
    title:SetText("TriggerBar")

    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -6, -6)

    local h = BuildOptions(win, 22, -46)
    win:SetSize(290, 46 + h + 12)
    tinsert(UISpecialFrames, "TriggerBarOptions")  -- closes with Escape
    win:Show()
    return
  end
  win:SetShown(not win:IsShown())
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------

-- /trigbar opens the settings. /trigbar debug: hold both triggers over a unit or item for 4 seconds.
SLASH_TRIGBAR1 = "/trigbar"
-- Lists the textures under the controller UI, to find names for HIDDEN.
local LIST_ROOTS = { "GamepadMainActionBarFrame" }
local LIST_MAX = 60

local function KeyOf(parent, obj)
  for k, v in pairs(parent) do
    if v == obj and type(k) == "string" then return k end
  end
end

local function ListTextures(word)
  local count = 0
  local function out(...)
    count = count + 1
    if count <= LIST_MAX then print(...) end
  end
  local function walk(obj, path, depth)
    if obj.GetRegions then
      for i, r in ipairs({ obj:GetRegions() }) do
        if r.GetObjectType and r:GetObjectType() == "Texture" then
          local rpath = path .. "." .. (KeyOf(obj, r) or ("#" .. i))
          local tex = (r.GetAtlas and r:GetAtlas()) or (r.GetTexture and r:GetTexture()) or ""
          local text = (rpath .. " " .. tostring(tex)):lower()
          if word == "" or text:find(word, 1, true) then
            out(rpath, tostring(tex), r:IsShown() and "shown" or "hidden")
          end
        end
      end
    end
    if depth < 4 and obj.GetChildren then
      for _, c in ipairs({ obj:GetChildren() }) do
        local name = c.GetName and c:GetName()
        walk(c, name or (path .. "." .. (KeyOf(obj, c) or "?")), depth + 1)
      end
    end
  end
  for _, root in ipairs(LIST_ROOTS) do
    local obj = _G[root]
    if obj then walk(obj, root, 0) else print(root, "NOT FOUND") end
  end
  if count > LIST_MAX then
    print("... " .. (count - LIST_MAX) .. " more. Add a word to narrow it: /trigbar list shadow")
  elseif count == 0 then
    print("TriggerBar: no textures found" .. (word ~= "" and (" with '" .. word .. "'") or "") .. ".")
  end
end

-- Hides or shows one element, to test which one is the right one.
local tried = {}
local function Try(path)
  local obj = Resolve(path)
  local mt = obj and getmetatable(obj)
  local api = mt and mt.__index
  if not (type(api) == "table" and api.SetAlpha) then
    print("TriggerBar: '" .. path .. "' not found.")
    return
  end
  if tried[path] then
    api.SetAlpha(obj, tried[path])
    tried[path] = nil
    print("TriggerBar: '" .. path .. "' is back.")
  else
    tried[path] = api.GetAlpha(obj) or 1
    api.SetAlpha(obj, 0)
    print("TriggerBar: '" .. path .. "' is hidden. Type the same command again to bring it back.")
  end
end

SlashCmdList["TRIGBAR"] = function(msg)
  local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
  if cmd:lower() == "list" then
    ListTextures(rest:lower())
    return
  elseif cmd:lower() == "try" then
    if rest == "" then print("Usage: /trigbar try Frame.Part") else Try(rest) end
    return
  end
  if cmd == "" or cmd:lower() == "config" or cmd:lower() == "options" then
    ToggleWindow()
    return
  end
  if (msg or ""):lower():match("hidden") then
    print("TriggerBar: hold LB or RB now, for 4 seconds.")
    C_Timer.After(4, function()
      print("LB held:", IsKeyDown("PADLSHOULDER"), "RB held:", IsKeyDown("PADRSHOULDER"))
      for _, h in ipairs(HIDDEN) do
        if h.path and not h.found then print(h.path, "NOT FOUND") end
      end
      for _, t in ipairs(targets) do
        local o = t.obj
        local p = o.GetParent and o:GetParent()
        print(t.name, "shown", o.IsShown and o:IsShown(), "visible", o.IsVisible and o:IsVisible(),
          "alpha", o.GetAlpha and o:GetAlpha(), "parent visible", p and p.IsVisible and p:IsVisible())
      end
      if #targets == 0 then print("No hidden elements found yet.") end
    end)
    return
  end
  if cmd:lower() ~= "debug" then
    print("TriggerBar: /trigbar (settings), debug, hidden, list [word], try Frame.Part")
    return
  end
  print("TriggerBar: hold both triggers over a unit or item for 4 seconds.")
  C_Timer.After(4, function()
    for _, u in ipairs(UNITS) do
      print(u, Exists(u), pcall(UnitName, u))
    end
    local u = FindUnit()
    if u then
      local q = QuestLines(u)
      if #q == 0 then print("quest lines: (none)") end
      for i, line in ipairs(q) do
        -- print can show a secret value; it is never joined with other text here
        local secret = issecretvalue and issecretvalue(line)
        if not pcall(print, "quest line " .. i .. (secret and " (secret):" or ":"), line) then
          print("quest line " .. i .. ": (secret, can't be printed)")
        end
      end
    end

    print("GetWorldCursor exists:", C_TooltipInfo and C_TooltipInfo.GetWorldCursor ~= nil)
    local data = WorldCursorData()
    if data then
      print("  type:", Safe(data.type), "guid:", Safe(data.guid), "only the soft target:", IsOnlySoftTarget(data))
      print("  soft target guid:", Safe(UnitGUID("softinteract")), "mouseover guid:", Safe(UnitGUID("mouseover")),
        "mouseover is object:", UnitIsGameObject and Safe(UnitIsGameObject("mouseover")))
      for i, line in ipairs(data.lines) do
        print("  world cursor line", i, Safe(line.leftText))
        if i >= 4 then break end
      end
    else
      print("  world cursor data: none")
    end

    local shownTip = GameTooltip and GameTooltip:IsShown()
    print("GameTooltip shown:", shownTip,
      "owner is UIParent:", shownTip and GameTooltip:GetOwner() == UIParent or false)
    if shownTip and GameTooltipTextLeft1 then
      print("  tooltip line 1:", Safe(GameTooltipTextLeft1:GetText()))
    end

    local n = ObjectInfo()
    print("object name used:", n or "(none)")
  end)
end
