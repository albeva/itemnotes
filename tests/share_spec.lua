-- Sharing notes as text, and taking shared notes in (Core\Share.lua, ns.ImportNotes in Core\Database.lua).

local wow = require("wow")

describe("shared notes", function()
    local game, ns

    before_each(function()
        game = wow.new()
        ns = game.ns
        game:login(nil)
    end)

    it("come back as they were, from a short string of digits and letters", function()
        local text = "Need 12 for the Hillsbrad quest, drops from yetis in Alterac"
        ns.Remember("npcs", 3444, "Dig Rat")
        ns.SaveNote(200, "other")
        ns.SaveNote(300, "another")
        ns.SaveNote(100, text, {
            "item:5", "quest:553", "recipe:2550", "spell:17", "npc:3444", "npc:9", "macro:Fish 2",
            "pin:1424:0.4512:1.0000", "note:200", "note:300", "item:300",
        })

        local shared = ns.EncodeNotes({ 100, 999 })
        assert.matches("^%w+$", shared)
        assert(#shared < 110, "the references and a text of " .. #text .. " characters took " .. #shared)
        assert(#ns.EncodeNotes({ 200 }) < #text, "a text of the usual words is packed, not just rewritten")

        -- A note that is not shared along is referenced as its item. Whatever is not a digit or a letter
        -- (a line break from chat, a space) is ignored.
        assert.same({ {
            id = 100, text = text, npcs = { [3444] = "Dig Rat" },
            refs = {
                "item:5", "quest:553", "recipe:2550", "spell:17", "npc:3444", "npc:9", "macro:Fish 2",
                "pin:1424:0.4512:1.0000", "item:200", "item:300",
            },
        } }, ns.DecodeNotes(" " .. shared:sub(1, 20) .. "\n" .. shared:sub(21) .. ". "))

        -- Notes shared together keep their references to each other, and any text survives.
        ns.SaveNote(400, "Нужно для квеста\n100% |cffff0000red|r", { "note:100" }, { color = "purple", outline = true })
        local both = ns.DecodeNotes(ns.EncodeNotes({ 400, 100, 400 }))
        assert.equal(2, #both)
        assert.same({
            id = 400, text = ns.GetNote(400).text, refs = { "note:100" }, npcs = {}, color = "purple", outline = true,
        }, both[1])
        assert.equal("note:400", both[2].refs[#both[2].refs])
    end)

    it("are refused when damaged or from a newer version", function()
        ns.SaveNote(100, "Keep for later", { "quest:6" })
        local shared = ns.EncodeNotes({ 100 })
        local damaged = "not a shared note"

        for _, text in ipairs({ "", "1", "hello there", shared:sub(1, -2), shared .. "0", shared:sub(1, 5) .. "Q" .. shared:sub(7) }) do
            local notes, problem = ns.DecodeNotes(text)
            assert.is_nil(notes, text)
            assert.matches(damaged, problem, text)
        end
        local notes, problem = ns.DecodeNotes("2" .. shared:sub(2))
        assert.is_nil(notes)
        assert.matches("newer version", problem)
        assert.is_nil((ns.DecodeNotes(ns.EncodeNotes({ 999 }))), "no notes, nothing to read")
    end)

    it("are imported as new notes, or replace the ones there", function()
        -- The sender's notes.
        ns.Remember("npcs", 7, "Sender's Name")
        ns.Remember("npcs", 8, "Hogger")
        ns.SaveNote(200, "linked")
        ns.SaveNote(100, "theirs", { "note:200", "npc:7", "npc:8" }, { size = "huge" })
        local shared = ns.EncodeNotes({ 100, 200 })

        -- The receiver's.
        game = wow.new()
        ns = game.ns
        game:login(nil)
        game.now = 1000
        ns.Remember("npcs", 7, "Own Name")
        ns.SaveNote(100, "mine", { "item:5", "note:300", "npc:7" }, { color = "red" })
        ns.SaveNote(300, "unrelated", { "note:100" })
        local changes = {}
        ns.OnChanged(function(what) changes[#changes + 1] = what end)

        game.now, game.zone = 2000, "Durotar"
        assert.same({ 1, 1 }, { ns.ImportNotes(ns.DecodeNotes(shared)) })
        assert.same({ "notes" }, changes)
        assert.same({
            text = "theirs", size = "huge", created = 1000, updated = 2000, char = "Thrall - Stormrage",
            loc = { zone = "Elwynn Forest", subzone = "Goldshire" }, refs = { "note:200", "npc:7", "npc:8" },
        }, ns.GetNote(100), "replaced: recorded as before")
        assert.same({
            text = "linked", created = 2000, updated = 2000, char = "Thrall - Stormrage",
            loc = { zone = "Durotar", subzone = "Goldshire" }, refs = { "note:100" },
        }, ns.GetNote(200), "new: recorded here and now")
        assert.is_nil(ns.GetNote(300).refs, "a reference the replaced note held is gone from both sides")
        assert.same({ [7] = "Own Name", [8] = "Hogger" }, ns.db.cache.npcs)
    end)
end)
