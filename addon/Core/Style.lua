local _, ns = ...
local L = ns.L

-- ---------------------------------------------------------------------------
-- How a note looks: the colour and size of its text, and an outline around it
-- ---------------------------------------------------------------------------
--
-- A style is three fields: color and size, each a key from the lists below, and outline, which is true. A
-- field that is not there is the default, so a plain note stores nothing. The fields are the note's own: a
-- note is passed wherever a style is asked for.
--
-- The first entry of each list is the default and has no key. An entry's place in its list is how a shared note
-- carries it (see Core\Share.lua): add new ones at the end.

ns.NOTE_COLORS = {
    { label = L["White"], rgb = { 1, 1, 1 } },
    { key = "red", label = L["Red"], rgb = { 1, 0.35, 0.35 } },
    { key = "orange", label = L["Orange"], rgb = { 1, 0.6, 0.2 } },
    { key = "green", label = L["Green"], rgb = { 0.35, 0.9, 0.4 } },
    { key = "blue", label = L["Blue"], rgb = { 0.4, 0.75, 1 } },
    { key = "purple", label = L["Purple"], rgb = { 0.8, 0.55, 1 } },
}

-- font is the name of one of the game's own font objects, which cover every alphabet the client does.
ns.NOTE_SIZES = {
    { label = L["Normal text"], font = "GameFontHighlight" },
    { key = "large", label = L["Large text"], font = "GameFontHighlightLarge" },
    { key = "huge", label = L["Extra large text"], font = "GameFontHighlightHuge" },
}

-- Returns the places of a list's entries by their key.
local function Places(list)
    local places = {}
    for index = 2, #list do places[list[index].key] = index end
    return places
end

local COLOR_PLACE, SIZE_PLACE = Places(ns.NOTE_COLORS), Places(ns.NOTE_SIZES)

-- Gives target the style of source, leaving out what is not valid. Returns target.
function ns.SetStyle(target, source)
    local color, size, outline = source.color, source.size, source.outline
    target.color = COLOR_PLACE[color] and color or nil
    target.size = SIZE_PLACE[size] and size or nil
    target.outline = outline == true or nil
    return target
end

function ns.SameStyle(a, b)
    return a.color == b.color and a.size == b.size and a.outline == b.outline
end

-- A style as three whole numbers, all 0 for the default one: what a shared note carries.
function ns.StyleNumbers(style)
    return (COLOR_PLACE[style.color] or 1) - 1, (SIZE_PLACE[style.size] or 1) - 1, style.outline and 1 or 0
end

-- The style those numbers stand for. A number this version has no entry for gives the default.
function ns.StyleFromNumbers(color, size, outline)
    color, size = ns.NOTE_COLORS[color + 1], ns.NOTE_SIZES[size + 1]
    return { color = color and color.key, size = size and size.key, outline = outline == 1 or nil }
end

-- Returns the red, green and blue of the note's text.
function ns.NoteColor(style)
    return unpack(ns.NOTE_COLORS[COLOR_PLACE[style.color] or 1].rgb)
end

-- Sets a font string to the note's size and colour.
function ns.StyleText(fontString, style)
    local font = _G[ns.NOTE_SIZES[SIZE_PLACE[style.size] or 1].font]
    if font then fontString:SetFontObject(font) end
    -- After the font, which brings a colour of its own.
    fontString:SetTextColor(ns.NoteColor(style))
end

-- ---------------------------------------------------------------------------
-- Outline
-- ---------------------------------------------------------------------------

local EDGE = 2

-- Creates the outline of a note: a border around a tinted background, both in the note's colour. It is drawn on
-- parent itself, below its text. box.fill is the background: anchor that, and the border follows.
function ns.CreateNoteBox(parent)
    local box = { fill = parent:CreateTexture(nil, "BACKGROUND", nil, 7) }
    local parts = { box.fill }

    local function Edge(from, to, setThickness)
        local edge = parent:CreateTexture(nil, "BORDER", nil, 7)
        edge:SetPoint(from, box.fill, from)
        edge:SetPoint(to, box.fill, to)
        edge[setThickness](edge, EDGE)
        parts[#parts + 1] = edge
    end
    Edge("TOPLEFT", "TOPRIGHT", "SetHeight")
    Edge("BOTTOMLEFT", "BOTTOMRIGHT", "SetHeight")
    Edge("TOPLEFT", "BOTTOMLEFT", "SetWidth")
    Edge("TOPRIGHT", "BOTTOMRIGHT", "SetWidth")

    -- Shows the outline if the note has one.
    function box:Update(style)
        local r, g, b = ns.NoteColor(style)
        for index, part in ipairs(parts) do
            part:SetColorTexture(r, g, b, index == 1 and 0.18 or 0.9)
            part:SetShown(style.outline == true)
        end
    end

    function box:Hide()
        for _, part in ipairs(parts) do part:Hide() end
    end

    return box
end

-- ---------------------------------------------------------------------------
-- Tooltips
-- ---------------------------------------------------------------------------

-- How far the outline reaches past the text. The tooltip's own margin is twice that.
local TOOLTIP_MARGIN = 5

-- A tooltip uses the same font strings for whatever it shows next, so what was done to one for a note is undone
-- when the game clears it. Per tooltip: the fonts its lines had, and its outlines, of which the first used ones
-- are showing (a recipe's tooltip can hold two items, each with a note).
local changes = setmetatable({}, { __mode = "k" })

local function Undo(tooltip)
    local change = changes[tooltip]
    for index = 1, change.used do change.boxes[index]:Hide() end
    change.used = 0
    for line, font in pairs(change.fonts) do line:SetFontObject(font) end
    wipe(change.fonts)
end

-- Returns the font string of a tooltip's line.
local function TooltipLine(tooltip, index)
    if tooltip.GetLeftLine then return tooltip:GetLeftLine(index) end
    return _G[(tooltip:GetName() or "") .. "TextLeft" .. index]
end

-- Gives a note its size and outline in a tooltip. Call it right after the note's text was added as a line, with
-- its heading as the line before. The game fits the tooltip to its lines afterwards.
function ns.StyleTooltip(tooltip, style)
    if not style.size and not style.outline then return end
    local count = tooltip:NumLines()
    local heading, text = TooltipLine(tooltip, count - 1), TooltipLine(tooltip, count)
    if not heading or not text then return end

    local change = changes[tooltip]
    if not change then
        change = { fonts = {}, boxes = {}, used = 0 }
        changes[tooltip] = change
        tooltip:HookScript("OnTooltipCleared", Undo)
    end

    if style.size then
        change.fonts[text] = change.fonts[text] or text:GetFontObject() or GameTooltipText
        ns.StyleText(text, style)
    end
    if style.outline then
        change.used = change.used + 1
        local box = change.boxes[change.used]
        if not box then
            box = ns.CreateNoteBox(tooltip)
            change.boxes[change.used] = box
        end
        box.fill:ClearAllPoints()
        box.fill:SetPoint("TOPLEFT", heading, "TOPLEFT", -TOOLTIP_MARGIN, TOOLTIP_MARGIN)
        box.fill:SetPoint("BOTTOMLEFT", text, "BOTTOMLEFT", -TOOLTIP_MARGIN, -TOOLTIP_MARGIN)
        box.fill:SetPoint("RIGHT", tooltip, "RIGHT", -TOOLTIP_MARGIN, 0)
        box:Update(style)
        -- Keeps lines added after the note, by the game or another addon, clear of the outline.
        tooltip:AddLine(" ")
    end
end
