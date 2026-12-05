local FrameAPI = getmetatable(CreateFrame("Frame")).__index
local rawSet, rawGet = FrameAPI.SetAlpha, FrameAPI.GetAlpha

local DOT_FADE_SPEED = 8  -- higher = faster fade (100 = instant)

-- Name display (like HoverName), shown with the dot
local SHOW_NAMES = true
local SHOW_OBJECTS = true     -- show names of items and objects (loot, chests, nodes)
local SHOW_QUESTS = true      -- show incomplete quest objectives
local SHOW_TYPE = false       -- true: show race / creature type (Humanoid, Beast ...)
local SHOW_LEVEL = false      -- true: show "Level 60" in the info line
local SHOW_GUILD = false      -- true: show the <guild> line
local UNITS = { "mouseover" }  -- only the unit under the dot
local NAME_SIZE = 14
local INFO_SIZE = 11
local NAME_OFFSET_Y = 10  -- space between the dot and the text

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
    rawSet(self, retGame * retLevel)
  end)
  rawSet(RET, retGame * retLevel)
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
local HIDDEN = {
  { path = "GamepadMainActionBarFramePageUnit.LeftShoulderIcon",        show = Shoulders },
  { path = "GamepadMainActionBarFramePageUnit.LeftShoulderBackground",  show = Shoulders },
  { path = "GamepadMainActionBarFramePageUnit.RightShoulderIcon",       show = Shoulders },
  { path = "GamepadMainActionBarFramePageUnit.RightShoulderBackground", show = Shoulders },
  { match = "^Gamepad.*BackgroundFocus$",                               show = Never },  -- the shadow
}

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

local function AddTarget(obj, show, name)
  if known[obj] then return end
  local mt = getmetatable(obj)
  local api = mt and mt.__index
  if type(api) ~= "table" or not (api.SetAlpha and api.GetAlpha) then return end
  local t = { obj = obj, set = api.SetAlpha, show = show, name = name }
  known[obj] = t
  targets[#targets + 1] = t
  hooksecurefunc(obj, "SetAlpha", function(self)
    t.set(self, t.visible and 1 or 0)
  end)
end

-- Looks for elements that were not found yet. Matching names means going
-- through all global names, so that only happens every few seconds.
local scanT = 0
local function FindTargets(elapsed)
  scanT = scanT - elapsed
  if scanT > 0 then return end
  scanT = 5
  for _, h in ipairs(HIDDEN) do
    if h.path and not h.found then
      local obj = Resolve(h.path)
      if obj then
        h.found = true
        AddTarget(obj, h.show, h.path)
      end
    elseif h.match then
      for name, obj in pairs(_G) do
        if type(name) == "string" and type(obj) == "table" and name:find(h.match) then
          AddTarget(obj, h.show, name)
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
    t.visible = t.show() and true or false
    if t.visible and t.obj.IsShown and not t.obj:IsShown() then
      local locked = t.obj.IsProtected and t.obj:IsProtected() and InCombatLockdown()
      if not locked then pcall(t.obj.Show, t.obj) end
    end
    t.set(t.obj, t.visible and 1 or 0)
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
local questText = nf:CreateFontString(nil, "OVERLAY")
questText:SetFont(STANDARD_TEXT_FONT, INFO_SIZE, "OUTLINE")
questText:SetJustifyH("CENTER")
questText:SetWordWrap(false)
questText:SetPoint("BOTTOM", nf, "BOTTOM", 0, 0)

local nameText = nf:CreateFontString(nil, "OVERLAY")
nameText:SetFont(STANDARD_TEXT_FONT, NAME_SIZE, "OUTLINE")
nameText:SetPoint("BOTTOM", questText, "TOP", 0, 2)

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
  local lvl = SHOW_LEVEL and Safe(UnitLevel(u))
  if lvl then
    parts[#parts + 1] = (lvl < 0) and "Level ??" or ("Level " .. lvl)
  end
  local cls = Safe(UnitClassification(u))
  if cls and CLASSIFICATION[cls] then parts[#parts + 1] = CLASSIFICATION[cls] end
  if SHOW_TYPE then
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

local function QuestFromData(data)
  if type(data) ~= "table" or type(data.lines) ~= "table" then return "" end
  local objType = (Enum and Enum.TooltipDataLineType
    and Enum.TooltipDataLineType.QuestObjective) or 8
  local out = {}
  for _, line in ipairs(data.lines) do
    local t = Safe(line.type)
    if t == objType then
      local text = Safe(line.leftText)
      if type(text) == "string" and IsIncomplete(text) then
        out[#out + 1] = text
      end
    end
  end
  return table.concat(out, "\n")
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
-- object under the cursor, and then for the game tooltip text.
local function WorldCursorData()
  if not (C_TooltipInfo and C_TooltipInfo.GetWorldCursor) then return nil end
  local ok, data = pcall(C_TooltipInfo.GetWorldCursor)
  if ok and type(data) == "table" and type(data.lines) == "table" then
    return data
  end
end

-- Returns name, tooltip data (data can be nil)
local function ObjectInfo()
  local data = WorldCursorData()
  if data and data.lines[1] then
    local name = Safe(data.lines[1].leftText)
    if type(name) == "string" and name ~= "" then return name, data end
  end
  if GameTooltip and GameTooltip:IsShown() and GameTooltip:GetOwner() == UIParent
     and GameTooltipTextLeft1 then
    local name = Safe(GameTooltipTextLeft1:GetText())
    if type(name) == "string" and name ~= "" then return name, nil end
  end
end

local questCache, lastKey, questTick = "", nil, 0

local function SetQuest(key, getter)
  questTick = questTick + 1
  if key ~= lastKey or questTick >= 5 then
    lastKey, questTick = key, 0
    questCache = getter()
  end
  questText:SetText(questCache)
  questText:SetTextColor(1, 1, 1)
end

local function UpdateName(level)
  if not SHOW_NAMES or level <= 0 then
    nf:Hide()
    return
  end

  local u = FindUnit()
  local objName, objData
  if not u and SHOW_OBJECTS then
    objName, objData = ObjectInfo()
  end
  if not u and not objName then
    nf:Hide()
    return
  end

  -- Put the text above the dot
  local anchor = RET and ((RET.Icons and RET.Icons.StandardIcon) or RET)
  nf:ClearAllPoints()
  if anchor then
    nf:SetPoint("BOTTOM", anchor, "TOP", 0, NAME_OFFSET_Y)
  else
    nf:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
  end

  if u then
    pcall(nameText.SetText, nameText, UnitName(u))
    nameText:SetTextColor(UnitColor(u))
    infoText:SetText(InfoLine(u))
    infoText:SetTextColor(0.8, 0.8, 0.8)

    if SHOW_QUESTS then
      local guid = Safe(UnitGUID(u))
      SetQuest(u .. tostring(guid), function() return QuestLines(u) end)
    else
      questText:SetText("")
    end

    local guild = SHOW_GUILD and Safe(GetGuildInfo(u))
    guildText:SetText(guild and ("<" .. guild .. ">") or "")
    guildText:SetTextColor(0.4, 0.9, 0.4)
  else
    nameText:SetText(objName)
    nameText:SetTextColor(1, 0.82, 0)
    infoText:SetText("")
    guildText:SetText("")
    if SHOW_QUESTS and objData then
      SetQuest("obj:" .. objName, function() return QuestFromData(WorldCursorData()) end)
    else
      questText:SetText("")
    end
  end

  nf:Show()
end

---------------------------------------------------------------------------
-- Main
---------------------------------------------------------------------------

local f = CreateFrame("Frame", "TriggerBarListener", UIParent)
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function()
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
    rawSet(RET, retGame * retLevel)
  else
    retLevel = both and 1 or 0
  end

  -- Name display: follows the dot
  nameT = nameT + elapsed
  if nameT >= 0.1 then
    nameT = 0
    UpdateName(retLevel)
  end
  if nf:IsShown() then nf:SetAlpha(retLevel) end

  -- Cross bar
  if not BAR then return end
  local now = WantShown() and true or false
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

-- Test command: /trigbar, then hold both triggers over a unit or item for 4 seconds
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
  print("TriggerBar: hold both triggers over a unit or item for 4 seconds.")
  C_Timer.After(4, function()
    for _, u in ipairs(UNITS) do
      print(u, Exists(u), pcall(UnitName, u))
    end
    local u = FindUnit()
    if u then
      local q = QuestLines(u)
      print("quest lines:", q ~= "" and q or "(none)")
    end

    print("GetWorldCursor exists:", C_TooltipInfo and C_TooltipInfo.GetWorldCursor ~= nil)
    local data = WorldCursorData()
    if data then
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
