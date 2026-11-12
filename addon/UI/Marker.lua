local _, ns = ...

-- Marks the icon of every item that has a note: in the bags, in the bank, at a vendor, wherever the game
-- draws an item button. The game sets each of those buttons up through SetItemButtonQuality, which is told
-- the item: the mark follows that call. A bag addon that draws buttons of its own does not go through it,
-- and its items stay unmarked.

-- The small note icon of the guild roster.
local MARK_TEXTURE = "Interface\\Buttons\\UI-GuildButton-PublicNote-Up"
local MARK_SIZE = 14

-- The item each button seen so far shows, and the mark of each button that ever needed one. Both forget a
-- button the game has dropped.
local shown = setmetatable({}, { __mode = "k" })
local marks = setmetatable({}, { __mode = "k" })

-- The game passes an item ID or an item link, or nothing for an empty slot.
local function ItemID(item)
    if ns.IsID(item) then return item end
    if ns.PublicString(item) then return tonumber(item:match("item:(%d+)")) end
    return nil
end

local function UpdateMark(button, itemID)
    local mark = marks[button]
    if itemID and ns.GetNote(itemID) then
        if not mark then
            mark = button:CreateTexture(nil, "OVERLAY", nil, 7)
            mark:SetTexture(MARK_TEXTURE)
            mark:SetSize(MARK_SIZE, MARK_SIZE)
            -- The corner the game leaves free: the count is bottom right, its own markers are along the top.
            mark:SetPoint("BOTTOMLEFT", 1, 1)
            marks[button] = mark
        end
        mark:Show()
    elseif mark then
        mark:Hide()
    end
end

if hooksecurefunc and SetItemButtonQuality then
    hooksecurefunc("SetItemButtonQuality", function(button, _, item)
        if type(button) ~= "table" or not button.CreateTexture then return end
        if button.IsForbidden and button:IsForbidden() then return end
        local itemID = ItemID(item)
        shown[button] = itemID
        UpdateMark(button, itemID)
    end)

    -- A note was added or deleted: the game does not set the buttons up again for that.
    ns.OnChanged(function(what)
        if what ~= "notes" then return end
        for button, itemID in pairs(shown) do UpdateMark(button, itemID) end
    end)
end
