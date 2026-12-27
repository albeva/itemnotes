-- How a note looks: keeping its style, and drawing it in a tooltip (Core\Style.lua).

local wow = require("wow")

-- A font string or a texture: it keeps what is set on it, and any other call is accepted and ignored.
local function Region(font)
    local region = { font = font, shown = true }
    function region:GetFontObject() return self.font end
    function region:SetFontObject(object) self.font = object end
    function region:SetTextColor(...) self.color = { ... } end
    function region:SetShown(shown) self.shown = shown end
    function region:Hide() self.shown = false end
    return setmetatable(region, { __index = function() return function() end end })
end

describe("a note's style", function()
    it("is saved with the note, and stays when saved without one", function()
        local game = wow.new()
        game:login(nil)
        local ns = game.ns

        local note = ns.SaveNote(100, "pelt", nil, { color = "red", size = "huge", outline = true })
        ns.SaveNote(100, "skin")
        assert.same({ "red", "huge", true }, { note.color, note.size, note.outline })
        assert.same({ 1, 0.35, 0.35 }, { ns.NoteColor(note) })
        assert.truthy(ns.SameStyle(note, { color = "red", size = "huge", outline = true }))

        -- The default look is stored as nothing, and so is what is not a style.
        ns.SaveNote(100, "skin", nil, { color = "mauve", size = 12, outline = "yes" })
        assert.truthy(ns.SameStyle(note, {}))
        assert.same({ 1, 1, 1 }, { ns.NoteColor(note) })
    end)

    it("is drawn in the tooltip, and undone when the game clears it", function()
        local hook, cleared
        local game = wow.new(function(early)
            early.env.Enum = { TooltipDataType = { Item = 0 } }
            early.env.TooltipDataProcessor = { AddTooltipPostCall = function(_, callback) hook = callback end }
            early.env.GameFontHighlightHuge = "huge font"
        end)
        game:login(nil)
        game.ns.SaveNote(100, "plain", nil, { color = "blue" })
        game.ns.SaveNote(200, "styled", nil, { color = "red", size = "huge", outline = true })

        local lines, textures, hooks, count = {}, {}, 0, 0
        local tooltip = {}
        function tooltip:AddLine(_, r, g, b)
            count = count + 1
            lines[count] = lines[count] or Region("tooltip font")
            lines[count].color = { r, g, b }
        end
        function tooltip:NumLines() return count end
        function tooltip:GetLeftLine(index) return lines[index] end
        function tooltip:HookScript(script, handler)
            assert.equal("OnTooltipCleared", script)
            hooks, cleared = hooks + 1, handler
        end
        function tooltip:CreateTexture()
            textures[#textures + 1] = Region()
            return textures[#textures]
        end
        local function Clear()
            count = 0
            if cleared then cleared(tooltip) end
        end

        -- A colour alone changes nothing that has to be undone.
        hook(tooltip, { id = 100 })
        assert.same({ 0.4, 0.75, 1 }, lines[3].color)
        assert.same({ 3, 0, 0 }, { count, hooks, #textures })

        Clear()
        hook(tooltip, { id = 200 })
        assert.same({ "tooltip font", "huge font" }, { lines[2].font, lines[3].font })
        assert.same({ 1, 0.35, 0.35 }, lines[3].color)
        assert.equal(4, count, "a line below keeps what follows clear of the outline")
        local drawn = #textures
        assert.truthy(drawn > 0 and textures[1].shown)

        -- The lines and the outline are used again for whatever comes next.
        Clear()
        assert.equal("tooltip font", lines[3].font)
        for _, texture in ipairs(textures) do assert.equal(false, texture.shown) end
        hook(tooltip, { id = 200 })
        assert.same({ 1, drawn, true }, { hooks, #textures, textures[1].shown })
    end)
end)
