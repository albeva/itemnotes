local _, ns = ...
local L = ns.L

local editor

-- Unsaved edits from an editor that was closed without Save or Cancel (Escape, the close button).
-- They come back the next time the same item is opened, so a stray Escape never loses typing.
local draft
-- Set by Save, Cancel and Delete: the editor is closing on purpose, so nothing is kept as a draft.
local closing = false

-- Returns a copy of a list; an empty one for no list. A note without references has no list of them.
local function CopyList(list)
    local copy = {}
    if list then
        for index, entry in ipairs(list) do copy[index] = entry end
    end
    return copy
end

-- Returns where value is in list, or nil.
local function IndexOf(list, value)
    for index, entry in ipairs(list) do
        if entry == value then return index end
    end
    return nil
end

-- Line breaks (from notes written with the earlier multi-line editor) become spaces in the single-line box.
local function SingleLine(text)
    return ns.Trim((text or ""):gsub("%s*\n%s*", " "))
end

local function IsDirty()
    return editor.refsChanged or ns.Trim(editor.edit:GetText()) ~= editor.originalText
        or not ns.SameStyle(editor.style, editor.originalStyle)
end

-- ---------------------------------------------------------------------------
-- Style (colour, size and outline) being edited
-- ---------------------------------------------------------------------------

-- editor.style is the style being edited (see Core\Style.lua). Like the references it is the editor's own copy.

-- Marks what is chosen. The text in the input box takes the colour; the box has no room for the rest.
local function RefreshStyle()
    local style = editor.style
    for _, choice in ipairs(editor.colorChoices) do choice:SetChosen(choice.key == style.color) end
    for _, choice in ipairs(editor.sizeChoices) do choice:SetChosen(choice.key == style.size) end
    editor.outline:SetChecked(style.outline == true)
    editor.edit:SetTextColor(ns.NoteColor(style))
end

local CHOICE_SIZE, CHOICE_GAP = 20, 4

-- Creates a row of buttons, one per entry of list (ns.NOTE_COLORS or ns.NOTE_SIZES), starting at x, y. field is
-- the field of the style they set. Returns the buttons and where the row ends.
local function CreateChoices(list, field, x, y)
    local choices = {}
    for index, entry in ipairs(list) do
        local choice = ns.CreateChoice(editor, CHOICE_SIZE, function(self)
            editor.style[field] = self.key
            RefreshStyle()
        end)
        choice:SetPoint("TOPLEFT", x, y)
        choice.key = entry.key
        choice.tooltipTitle = entry.label
        choices[index] = choice
        x = x + CHOICE_SIZE + CHOICE_GAP
    end
    return choices, x
end

-- ---------------------------------------------------------------------------
-- References (items, other notes, quests, recipes, spells, NPCs, macros and map pins) being edited
-- ---------------------------------------------------------------------------

-- editor.attached is the list of references being edited, in the form a note stores them (see
-- Core\Database.lua) and in the order shown. It is the editor's own copy; saving hands it to ns.SaveNote.

local function RefreshRefs()
    -- A referenced note can be deleted while the editor is open, or while a draft waits: drop it here too.
    local attached = editor.attached
    for index = #attached, 1, -1 do
        local kind, id = ns.ParseRef(attached[index])
        if kind == "note" and not ns.GetNote(id) then table.remove(attached, index) end
    end
    editor.refs:SetItems(ns.RefItems(attached))
end

-- A reference was replaced in every note, or removed (new is nil): a macro was renamed or deleted. The same
-- is done to the list being edited and to a waiting draft, or saving them would bring the old reference back.
local function ReplaceIn(attached, old, new)
    local index = attached and IndexOf(attached, old)
    if not index then return end
    if new and not IndexOf(attached, new) then
        attached[index] = new
    else
        table.remove(attached, index)
    end
end

ns.OnRefReplaced(function(old, new)
    if draft then ReplaceIn(draft.attached, old, new) end
    if editor then
        ReplaceIn(editor.attached, old, new)
        if editor:IsShown() then RefreshRefs() end
    end
end)

-- The count on the item's icon follows what is in the bags.
local function RefreshBagInfo()
    ns.SetIconCount(editor.icon, editor.itemID)
end

local function RefsChanged()
    editor.refsChanged = true
    RefreshRefs()
end

local function RemoveRef(item)
    table.remove(editor.attached, item.index)
    RefsChanged()
end

-- Attaches a reference at the end of the list, unless it is attached already.
local function AddRef(ref)
    local attached = editor.attached
    if IndexOf(attached, ref) then return end
    attached[#attached + 1] = ref
    RefsChanged()
end

-- Attaches another item's note. Only an existing note can be referenced, and never the one being edited.
-- Saving makes the reference two-way: the other note then lists this one too.
local function AddNote(itemID)
    if itemID ~= editor.itemID and ns.GetNote(itemID) then AddRef(ns.Ref("note", itemID)) end
end

local function AddItem(itemID)
    if itemID ~= editor.itemID then AddRef(ns.Ref("item", itemID)) end
end

-- The name is remembered now so that a search finds the spell by it.
local function AddSpell(spellID)
    ns.Remember("spells", spellID, ns.SpellName(spellID))
    AddRef(ns.Ref("spell", spellID))
end

-- The client only knows an NPC's name while the NPC is in sight, so it is remembered now.
local function AddNPC(npcID, name)
    ns.Remember("npcs", npcID, name)
    AddRef(ns.Ref("npc", npcID))
end

-- Attaches the item, the spell or the macro currently held on the cursor (dragged from a bag, the spellbook
-- or the macro window).
local function TakeCursor()
    local kind, id, _, spellID = GetCursorInfo()
    if kind == "item" and type(id) == "number" then
        ClearCursor()
        AddItem(id)
    elseif kind == "spell" and ns.IsID(spellID) then
        ClearCursor()
        AddSpell(spellID)
    elseif kind == "macro" then
        -- The cursor holds the macro's place in the macro window; the reference is to its name.
        local name = ns.MacroName(id)
        if name then
            ClearCursor()
            AddRef(ns.Ref("macro", name))
        end
    end
end

-- The quest's title is at hand now (it was just clicked) and may not be later, so it is remembered now.
local function AddQuest(questID)
    ns.Remember("quests", questID, ns.QuestTitle(questID))
    AddRef(ns.Ref("quest", questID))
end

-- name is the recipe's name when the clicked frame carried it; otherwise the game is asked.
local function AddRecipe(recipeID, name)
    if type(name) ~= "string" or name == "" then name = ns.RecipeName(recipeID) end
    ns.Remember("recipes", recipeID, name)
    AddRef(ns.Ref("recipe", recipeID))
end

-- Attaches a map location, unless one within a few yards of it is attached already.
local function AddPin(pin, problem)
    if not pin then
        ns.Print(problem)
        return
    end
    for _, ref in ipairs(editor.attached) do
        local kind, mapID, x, y = ns.ParseRef(ref)
        if kind == "pin" and mapID == pin.mapID and math.abs(x - pin.x) < 0.002 and math.abs(y - pin.y) < 0.002 then
            return
        end
    end
    AddRef(ns.PinRef(pin))
end

-- ---------------------------------------------------------------------------
-- Shift-click, or the keybind, to attach
-- ---------------------------------------------------------------------------

-- Whatever the mouse is over is attached by a shift-click, or by the key bound to adding a note. The key is for
-- what a click would set off: a spell or a macro on an action bar.
--
-- A quest (tracker, quest log, Questie tracker), a recipe (crafting window, trackers) and a macro (action bar)
-- are found by the frame under the mouse. An item and a spell are whatever the tooltip shows, an NPC is the unit
-- under the mouse.

local function ValidQuestID(value, mustBeInLog)
    if not ns.IsID(value) then return false end
    local _, logIndex = ns.QuestStatus(value)
    if logIndex then return true end
    return not mustBeInLog and ns.QuestTitle(value) ~= nil
end

-- Returns the frame under the mouse followed by its parents, and whether they belong to the objective tracker.
local function FramesUnderMouse()
    local focus
    if GetMouseFoci then
        local foci = GetMouseFoci()
        focus = foci and foci[1]
    elseif GetMouseFocus then
        focus = GetMouseFocus()
    end
    local chain, inTracker = {}, false
    while focus and #chain < 8 do
        if focus == editor or focus == WorldFrame or focus == UIParent then break end
        if focus.IsForbidden and focus:IsForbidden() then break end
        chain[#chain + 1] = focus
        if focus == ObjectiveTrackerFrame or focus == QuestObjectiveTracker or focus == WatchFrame
            or focus.parentModule ~= nil then
            inTracker = true
        end
        focus = focus.GetParent and focus:GetParent() or nil
    end
    return chain, inTracker
end

-- Looks through the frames for one that carries a crafting recipe. Returns the recipe's ID and, when the frame
-- has it, the recipe's name.
local function RecipeIn(chain)
    for _, frame in ipairs(chain) do
        -- Rows of the crafting window's recipe list: their data is a tree node around the recipe's info.
        local data = frame.GetElementData and frame:GetElementData()
        if type(data) == "table" and type(data.GetData) == "function" then data = data:GetData() end
        local info = type(data) == "table" and data.recipeInfo
        if type(info) == "table" and ns.IsID(info.recipeID) then return info.recipeID, info.name end
        -- Questie tracker lines.
        local questie = frame.Recipe
        if type(questie) == "table" and ns.IsID(questie.Id) then return questie.Id, questie.Name end
        -- Tracked recipes in the objective tracker keep the recipe ID in .id, negative for a recraft.
        if ProfessionsRecipeTracker and frame.parentModule == ProfessionsRecipeTracker and ns.PublicNumber(frame.id) then
            local recipeID = math.abs(frame.id)
            if ns.IsID(recipeID) then return recipeID end
        end
    end
    return nil
end

-- Looks through the frames for one that carries a quest ID.
local function QuestIn(chain, inTracker)
    for _, frame in ipairs(chain) do
        -- Quest log entries and map quest pins.
        if ValidQuestID(frame.questID) then return frame.questID end
        -- Questie tracker lines.
        local questie = frame.Quest
        if type(questie) == "table" and ValidQuestID(questie.Id) then return questie.Id end
        -- Classic-style quest log buttons.
        if ns.PublicNumber(frame.questLogIndex) and C_QuestLog and C_QuestLog.GetQuestIDForLogIndex then
            local questID = C_QuestLog.GetQuestIDForLogIndex(frame.questLogIndex)
            if ValidQuestID(questID) then return questID end
        end
        -- Objective tracker blocks keep the quest ID in .id; only trust it for quests in the log.
        if inTracker and ValidQuestID(frame.id, true) then return frame.id end
    end
    return nil
end

-- Looks through the frames for an action bar button that holds a macro. Returns the macro's name.
local function MacroIn(chain)
    for _, frame in ipairs(chain) do
        -- The game's own buttons keep their action slot in .action; LibActionButton's (Bartender, ElvUI) keep it
        -- in ._state_action.
        local slot = frame.action
        if not ns.IsID(slot) and frame._state_type == "action" then slot = frame._state_action end
        local name = ns.IsID(slot) and ns.ActionMacro(slot)
        if name then return name end
    end
    return nil
end

-- Returns what the frames under the mouse stand for: "recipe" or "quest" and its ID (and, for a recipe whose
-- frame has it, its name), or "macro" and its name.
local function RefUnderMouse()
    local chain, inTracker = FramesUnderMouse()
    -- Recipes first: a tracked recipe's block keeps its ID in .id, which is where a tracked quest keeps its own.
    local recipeID, name = RecipeIn(chain)
    if recipeID then return "recipe", recipeID, name end
    local questID = QuestIn(chain, inTracker)
    if questID then return "quest", questID end
    local macro = MacroIn(chain)
    if macro then return "macro", macro end
    return nil
end

local function IsWatched(questID)
    if C_QuestLog and C_QuestLog.GetQuestWatchType then
        return C_QuestLog.GetQuestWatchType(questID) ~= nil
    end
    return nil
end

-- Blizzard's own shift-click toggles quest tracking when no chat box is open. Put the tracking state back.
local function RestoreWatch(questID, wasWatched)
    if wasWatched == nil or IsWatched(questID) == wasWatched then return end
    ns.Try(function()
        if wasWatched then
            C_QuestLog.AddQuestWatch(questID)
        else
            C_QuestLog.RemoveQuestWatch(questID)
        end
    end)
end

local function IsRecipeTracked(recipeID)
    if C_TradeSkillUI and C_TradeSkillUI.IsRecipeTracked then
        return C_TradeSkillUI.IsRecipeTracked(recipeID, false)
    end
    return nil
end

-- The same for recipes: shift-click toggles recipe tracking when no chat box is open.
local function RestoreRecipeTracked(recipeID, wasTracked)
    if wasTracked == nil or IsRecipeTracked(recipeID) == wasTracked then return end
    ns.Try(function() C_TradeSkillUI.SetRecipeTracked(recipeID, wasTracked, false) end)
end

-- Blizzard's own shift-click on a stack opens the split-stack prompt. The click was meant for us: close it.
local function HideStackSplit()
    if StackSplitFrame and StackSplitFrame:IsShown() then StackSplitFrame:Hide() end
end

-- Blizzard's own shift-click on a spell in the spellbook can pick the spell up. The click was meant for us: put
-- it back, unless the cursor was holding something before the click.
local function DropPickedSpell(wasHolding)
    if not wasHolding and GetCursorInfo() == "spell" then ClearCursor() end
end

-- Attaches whatever the mouse is over. Returns whether there was anything to attach and, where a shift-click
-- makes the frame under the mouse do something of its own, a function that undoes it.
local function AttachHovered()
    local ok, kind, id, name = pcall(RefUnderMouse)
    if ok and kind == "recipe" then
        local wasTracked = IsRecipeTracked(id)
        AddRecipe(id, name)
        return true, function() RestoreRecipeTracked(id, wasTracked) end
    elseif ok and kind == "quest" then
        local wasWatched = IsWatched(id)
        AddQuest(id)
        return true, function() RestoreWatch(id, wasWatched) end
    elseif ok and kind == "macro" then
        -- Before the tooltip is asked: on an action bar it shows the spell or the item the macro uses.
        AddRef(ns.Ref("macro", id))
        return true
    elseif editor:IsMouseOver() then
        return false
    end
    -- A note in the Item Notes window is attached as a note, not as its bare item.
    local noteID = ns.HoveredNote()
    if noteID then
        AddNote(noteID)
        return true
    end
    -- Whatever item the mouse is hovering (bag slot, quest reward, list row...).
    local itemID = ns.HoveredItem()
    if itemID then
        AddItem(itemID)
        return true, HideStackSplit
    end
    -- Or whatever spell (spellbook, action bar, buff...).
    local spellID = ns.HoveredSpell()
    if spellID then
        local wasHolding = GetCursorInfo() ~= nil
        AddSpell(spellID)
        return true, function() DropPickedSpell(wasHolding) end
    end
    -- Or the NPC: in the world, or the one a unit frame stands for.
    local npcID, npcName = ns.HoveredNPC()
    if npcID then
        AddNPC(npcID, npcName)
        return true
    end
    return false
end

-- The key bound to adding a note was pressed while the editor is open. Nothing was clicked, so there is nothing
-- to undo.
function ns.AttachHovered()
    if not AttachHovered() then
        ns.Print(L["Hover over an item, quest, recipe, spell, macro, NPC or note first, then press the keybind."])
    end
end

-- Whether the key going down, with the modifiers that are held, is one bound to adding a note.
local function IsEditKey(key)
    local chord = (IsAltKeyDown() and "ALT-" or "") .. (IsControlKeyDown() and "CTRL-" or "")
        .. (IsShiftKeyDown() and "SHIFT-" or "") .. (IsMetaKeyDown and IsMetaKeyDown() and "META-" or "") .. key
    local first, second = GetBindingKey("ITEMNOTES_EDIT")
    return chord == first or chord == second
end

-- The input box takes every key press while it has focus, so the game never runs the keybind: the box acts on
-- it instead.
local function OnEditKeyDown(self, key)
    if not IsEditKey(key) then return end
    local text, cursor = self:GetText(), self:GetCursorPosition()
    ns.AttachHovered()
    -- The key may type a character as well (with Option held, a Mac does). Take it back out.
    C_Timer.After(0, function()
        if self:GetText() ~= text then
            self:SetText(text)
            self:SetCursorPosition(cursor)
        end
    end)
end

-- What the hint above the references says: how to attach one.
local function AttachHint()
    local key = GetBindingKey("ITEMNOTES_EDIT")
    if not key then return L["Shift-click an item, quest, recipe, spell, macro, NPC or note"] end
    return L["Shift-click, or hover and press %s, to attach"]:format(GetBindingText and GetBindingText(key) or key)
end

-- Undoes what the clicked frame's own handler does with the shift-click that attached a reference.
local pendingUndo

local function OnGlobalMouse(_, event, button)
    if event == "GLOBAL_MOUSE_DOWN" then
        pendingUndo = nil
        if button == "LeftButton" and IsShiftKeyDown() then
            local _, undo = AttachHovered()
            pendingUndo = undo
        end
    elseif event == "GLOBAL_MOUSE_UP" then
        -- Mouse released: the clicked frame's own handler has run by the next frame. Undo its side effects.
        if pendingUndo then
            C_Timer.After(0.05, pendingUndo)
            pendingUndo = nil
        end
    end
end

-- ---------------------------------------------------------------------------
-- Editor window
-- ---------------------------------------------------------------------------

-- Hides the editor on purpose (Save, Cancel, Delete), discarding whatever was being edited.
local function Close()
    closing = true
    editor:Hide()
end

local function Save()
    local itemID = editor.itemID
    local attached = editor.attached
    local text = ns.Trim(editor.edit:GetText())
    if text == "" and not attached[1] then
        -- Nothing left to keep: an emptied note is removed.
        ns.DeleteNote(itemID)
    else
        ns.SaveNote(itemID, text, attached, editor.style)
        if draft then
            -- Unsaved edits wait for another item. References go both ways, so a link to that item made or
            -- removed here must show in them too, or saving them later would undo it.
            local back = ns.Ref("note", itemID)
            local index = IndexOf(draft.attached, back)
            if IndexOf(attached, ns.Ref("note", draft.itemID)) then
                if not index then draft.attached[#draft.attached + 1] = back end
            elseif index then
                table.remove(draft.attached, index)
            end
        end
    end
    Close()
end

StaticPopupDialogs["ITEMNOTES_DISCARD"] = {
    text = L["Discard your unsaved changes to the note for %s?"],
    button1 = YES,
    button2 = NO,
    OnAccept = function(_, itemID) ns.OpenEditor(itemID, true) end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

local function CreateEditor()
    editor = ns.CreateWindow("ItemNotesEditor", UIParent, 440, 378, L["Item Note"])
    editor:SetPoint("CENTER", 0, 40)
    editor:SetFrameStrata("DIALOG")
    table.insert(UISpecialFrames, "ItemNotesEditor")

    -- Item header
    editor.icon = ns.CreateIcon(editor, 40)
    editor.icon:SetPoint("TOPLEFT", 14, -30)
    editor.icon:EnableMouse(true)
    editor.icon:SetScript("OnEnter", function(self) ns.ShowItemTooltip(self, editor.itemID) end)
    editor.icon:SetScript("OnLeave", GameTooltip_Hide)

    editor.name = ns.Text(editor, "large")
    editor.name:SetPoint("TOPLEFT", editor.icon, "TOPRIGHT", 10, -3)
    editor.name:SetPoint("RIGHT", -14, 0)
    editor.name:SetWordWrap(false)

    editor.meta = ns.Text(editor, "small", "muted")
    editor.meta:SetPoint("TOPLEFT", editor.name, "BOTTOMLEFT", 0, -4)

    -- Dropping an item, a spell or a macro anywhere on the window attaches it as a reference.
    editor:SetScript("OnReceiveDrag", TakeCursor)
    editor:SetScript("OnMouseUp", TakeCursor)

    -- Note text: the standard single-line input box. Enter saves.
    local noteLabel = ns.Caption(editor, L["Note"])
    noteLabel:SetPoint("TOPLEFT", 14, -78)
    local hint = ns.Text(editor, "small", "muted")
    hint:SetPoint("TOPRIGHT", -14, -79)
    hint:SetText(L["Enter saves"])

    local edit = ns.CreateInput(editor, 404, "")
    edit:SetPoint("TOPLEFT", 20, -93)
    edit:SetMaxLetters(500)
    edit:SetScript("OnEnterPressed", Save)
    edit:SetScript("OnKeyDown", OnEditKeyDown)
    editor.edit = edit

    -- Style: colours, then sizes, then the outline
    local x
    editor.colorChoices, x = CreateChoices(ns.NOTE_COLORS, "color", 14, -119)
    for index, choice in ipairs(editor.colorChoices) do
        choice.fill:SetColorTexture(unpack(ns.NOTE_COLORS[index].rgb))
    end
    editor.sizeChoices, x = CreateChoices(ns.NOTE_SIZES, "size", x + 14, -119)
    for index, choice in ipairs(editor.sizeChoices) do
        -- Each shows a letter at its own size.
        local letter = ns.Text(choice, "normal")
        ns.StyleText(letter, { size = ns.NOTE_SIZES[index].key })
        letter:SetPoint("CENTER")
        letter:SetText("A")
    end
    editor.outline = ns.CreateCheck(editor, L["Outline"], function(checked)
        editor.style.outline = checked or nil
        RefreshStyle()
    end)
    editor.outline:SetPoint("TOPLEFT", x + 12, -117)
    editor.outline.tooltipTitle = L["Outline"]
    editor.outline.tooltipText = L["Puts a border and a background around the note, to make it stand out."]

    -- References
    local refLabel = ns.Caption(editor, L["References"])
    refLabel:SetPoint("TOPLEFT", 14, -149)

    -- Filled in whenever the editor is shown: it names the keybind, which can change.
    local refHint = ns.Text(editor, "small", "muted")
    refHint:SetPoint("TOPRIGHT", -14, -150)

    local refPanel
    refPanel, editor.refs = ns.CreateRefList(editor, RemoveRef, TakeCursor)
    refPanel:SetPoint("TOPLEFT", 14, -164)
    refPanel:SetSize(412, 96)
    refPanel:EnableMouse(true)
    refPanel:SetScript("OnReceiveDrag", TakeCursor)
    refPanel:SetScript("OnMouseUp", TakeCursor)

    -- Everything else is attached by shift-click. Only map locations need buttons.
    local addHere = ns.CreateButton(editor, L["Add My Location"], 140, function()
        AddPin(ns.GetPlayerPin(), L["Your position is not available here (instances have no map coordinates)."])
    end)
    addHere:SetPoint("TOPLEFT", 14, -266)
    addHere.tooltipTitle = L["Attach where you are standing right now."]

    local addWaypoint = ns.CreateButton(editor, L["Add Map Pin"], 120, function()
        AddPin(ns.GetUserWaypointPin(), L["No map pin set. Ctrl-click the world map to place one, then try again."])
    end)
    addWaypoint:SetPoint("LEFT", addHere, "RIGHT", 6, 0)
    addWaypoint:SetShown(C_Map ~= nil and C_Map.GetUserWaypoint ~= nil)
    addWaypoint.tooltipTitle = L["Attach your current world map pin."]
    addWaypoint.tooltipText = L["Ctrl-click the world map to place a pin first."]

    editor.recorded = ns.Text(editor, "small", "muted")
    editor.recorded:SetPoint("TOPLEFT", 14, -294)
    editor.recorded:SetPoint("RIGHT", -14, 0)
    editor.recorded:SetJustifyV("TOP")
    editor.recorded:SetSpacing(2)

    -- Bottom buttons
    local save = ns.CreateButton(editor, L["Save"], 100, Save)
    save:SetPoint("BOTTOMRIGHT", -14, 10)

    local cancel = ns.CreateButton(editor, L["Cancel"], 90, Close)
    cancel:SetPoint("RIGHT", save, "LEFT", -6, 0)

    editor.delete = ns.CreateButton(editor, L["Delete note"], 100, function()
        local itemID = editor.itemID
        Close()
        ns.ConfirmDelete(itemID)
    end)
    editor.delete:SetPoint("BOTTOMLEFT", 14, 10)

    -- Watch mouse clicks only while the editor is open.
    editor:SetScript("OnEvent", OnGlobalMouse)
    editor:SetScript("OnShow", function(self)
        refHint:SetText(AttachHint())
        -- Not every client has these events; without them shift-click attaching is simply unavailable.
        pcall(self.RegisterEvent, self, "GLOBAL_MOUSE_DOWN")
        pcall(self.RegisterEvent, self, "GLOBAL_MOUSE_UP")
    end)
    editor:SetScript("OnHide", function(self)
        self:UnregisterAllEvents()
        pendingUndo = nil
        if not closing and IsDirty() then
            draft = {
                itemID = editor.itemID, text = edit:GetText(), attached = editor.attached, style = editor.style,
            }
            ns.Print(L["Unsaved changes kept. Open the note again to continue editing."])
        end
        closing = false
        edit:ClearFocus()
    end)

    -- Notes change behind the open editor (a delete from the Item Notes window), and so do the bags: keep its
    -- references and bag counts current.
    ns.OnChanged(function()
        if editor:IsShown() then
            RefreshRefs()
            RefreshBagInfo()
        end
    end)
end

function ns.IsEditorOpen()
    return editor ~= nil and editor:IsShown()
end

-- Opens the editor for an item. If it is already editing another item with unsaved changes, asks before
-- replacing them; force skips that question.
function ns.OpenEditor(itemID, force)
    if not ns.db then return end
    if not editor then
        CreateEditor()
        -- Frames are created shown. Nothing is being edited yet, so there is no draft to keep.
        Close()
    end
    if editor:IsShown() and not force then
        if editor.itemID == itemID then
            editor:Raise()
            editor.edit:SetFocus()
            return
        end
        if IsDirty() then
            StaticPopup_Show("ITEMNOTES_DISCARD", editor.name:GetText(), nil, itemID)
            return
        end
    end

    local note = ns.GetNote(itemID)
    local name, quality = ns.ItemName(itemID)

    editor.itemID = itemID
    if note then
        editor.attached = CopyList(note.refs)
    else
        -- A new note starts with the item's quests already attached. They are its starting point, not an
        -- edit: closing the editor untouched keeps nothing, and removing one is an edit like any other.
        editor.attached = {}
        for index, questID in ipairs(ns.QuestsForItem(itemID)) do
            editor.attached[index] = ns.Ref("quest", questID)
        end
    end
    editor.refsChanged = false
    editor.originalText = SingleLine(note and note.text)
    editor.originalStyle = ns.SetStyle({}, note or {})
    editor.style = ns.SetStyle({}, note or {})
    editor.title:SetText(note and L["Edit Item Note"] or L["New Item Note"])
    editor.icon.texture:SetTexture(ns.ItemIcon(itemID))
    editor.name:SetText(name)
    editor.name:SetTextColor(ns.QualityColor(quality))
    editor.meta:SetText(L["Item ID %d"]:format(itemID))
    editor.edit:SetText(editor.originalText)
    editor.delete:SetShown(note ~= nil)
    editor.recorded:SetText(note and ns.RecordedText(note) or "")

    if draft and draft.itemID == itemID then
        editor.attached = draft.attached
        editor.refsChanged = true
        editor.edit:SetText(draft.text)
        editor.style = draft.style
        draft = nil
    end

    RefreshRefs()
    RefreshStyle()
    RefreshBagInfo()
    editor:Show()
    editor:Raise()
    editor.edit:SetFocus()
    editor.edit:SetCursorPosition(editor.edit:GetNumLetters())
end
