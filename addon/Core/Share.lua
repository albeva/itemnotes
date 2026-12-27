local _, ns = ...
local L = ns.L
local IsID = ns.IsID

-- ---------------------------------------------------------------------------
-- Sharing notes as text
-- ---------------------------------------------------------------------------
--
-- A note is shared as a string of digits and letters, short enough to paste into chat: a chat message holds
-- 255 characters. It carries what the note says and references and how it looks, not where, when and by whom it
-- was written.
--
-- The string is one version character, then the packed notes in base 62. Packing is an arithmetic coder: it
-- spends on every bit only as much as that bit is a surprise.
--
--   Numbers and flags are bits with even odds.
--   Text (the note, an NPC's name, a macro's name) goes through a model that predicts each bit from the three
--   characters before it. The model has read PRIMER before it starts, so it already expects the words notes
--   are made of, and it keeps learning from the text it packs.
--
-- Both sides must predict alike, to the last bit. Everything is therefore done in whole numbers, which the
-- game's Lua computes exactly, and the same code packs and unpacks: a Code* function is given the value to
-- pack, or nil to unpack one, and returns the value either way.
--
-- The layout, for each note: a 1 bit, the item ID, the style, the text, then for each reference a 1 bit, its kind
-- (3 bits) and what that kind needs, then a 0 bit. A 0 bit ends the notes. Two checksum bytes follow the packed
-- bytes. The style is a 0 bit for a plain note, otherwise a 1 bit, the colour (3 bits), the size (2 bits) and the
-- outline (1 bit).
--
-- PRIMER, the model and the layout are the format: changing any of them changes VERSION.

local VERSION = "1"

local floor, ceil = math.floor, math.ceil

-- What the model has read before it packs anything. Each entry ends the way a text does.
local PRIMER = table.concat({
    "Need this for the quest", "Needed for the quest in ", "Drops from the ", "Dropped by ", "Sell on the auction house",
    "Sell to a vendor", "Do not sell", "Don't sell this", "Keep for later", "Keep this for my alt", "Save for the raid",
    "Send to my bank alt", "Put in the bank", "Used for crafting the ", "Used in the recipe for ", "Material for ",
    "Reagent for ", "Bought from the vendor in ", "Sold by the innkeeper", "Reward from the quest ", "Turn in at ",
    "Hand in to ", "Farm these in ", "Found in ", "Looted from a chest in ", "Good price is about 5 gold each",
    "Worth around 20 silver", "Check the price before selling", "Need 10 more of these", "Collect 20 for the reputation",
    "Best in slot until level 60", "Upgrade for my warrior", "Give to the guild bank", "Ask in guild chat",
    "Rare drop, about 1% chance", "Respawns every few minutes", "Only drops in the dungeon", "Requires level 40",
    "Quest item, do not delete", "Can be disenchanted", "Use this on the boss", "Starts a quest",
    "Trade to a friend", "Remember to use before the fight", "Cooldown is one hour", "Stacks to 20",
    "need for quest", "sell on ah", "dont sell", "keep", "bank", "for alt", "mats for ", "vendor trash",
    "farm in ", "drops from ", "use for ", "give to ", "buy from ", "turn in ", "need more", "check price",
    "the and for you with that this from have not are but was all can will one out get when what there which "
        .. "their would about them then some more only also into over after before until every each these those "
        .. "should could need want make take give find kill loot sell buy keep use trade craft farm drop",
    "Alchemy Blacksmithing Enchanting Engineering Herbalism Inscription Jewelcrafting Leatherworking Mining "
        .. "Skinning Tailoring Cooking Fishing First Aid",
    "Warrior Paladin Hunter Rogue Priest Shaman Mage Warlock Druid Monk",
    "Stormwind Ironforge Darnassus Orgrimmar Thunder Bluff Undercity Booty Bay Gadgetzan Ratchet",
    "weapon armor shield sword mace axe dagger staff bow gun wand ring trinket neck cloak chest head legs feet "
        .. "hands wrist waist shoulder potion elixir flask scroll bandage food water ore bar cloth leather herb "
        .. "gem dust essence shard recipe pattern plans schematic formula mount pet bag key",
    "gold silver copper level rare epic uncommon common quest dungeon raid boss vendor trainer guild party "
        .. "group reputation exalted honored revered friendly daily weekly reset respawn chance stack",
}, "\0") .. "\0"

-- ---------------------------------------------------------------------------
-- Base 62
-- ---------------------------------------------------------------------------

local ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
local DIGIT = {}
for index = 1, #ALPHABET do DIGIT[ALPHABET:sub(index, index)] = index - 1 end

-- Bytes are turned into characters a block at a time: 32 bytes are 43 characters, which wastes next to
-- nothing. A shorter last block takes as many characters as its bytes need, so the number of characters also
-- says how many bytes they hold.
local BLOCK_BYTES = 32
local CHARS_FOR, BYTES_FOR = {}, {}
for count = 1, BLOCK_BYTES do
    local chars, room, need = 0, 1, 256 ^ count
    while room < need do
        room = room * 62
        chars = chars + 1
    end
    CHARS_FOR[count], BYTES_FOR[chars] = chars, count
end
local BLOCK_CHARS = CHARS_FOR[BLOCK_BYTES]

local function ToBase62(bytes, count)
    local out, work, digits = {}, {}, {}
    for first = 1, count, BLOCK_BYTES do
        local size = math.min(BLOCK_BYTES, count - first + 1)
        for index = 1, size do work[index] = bytes[first + index - 1] end
        -- The block is one large number: dividing it by 62 over and over gives its digits, last one first.
        local chars = CHARS_FOR[size]
        for position = chars, 1, -1 do
            local rest = 0
            for index = 1, size do
                local value = rest * 256 + work[index]
                work[index] = floor(value / 62)
                rest = value % 62
            end
            digits[position] = ALPHABET:sub(rest + 1, rest + 1)
        end
        out[#out + 1] = table.concat(digits, "", 1, chars)
    end
    return table.concat(out)
end

-- Returns the bytes and how many there are, or nil for text that ToBase62 cannot have written.
local function FromBase62(text)
    local bytes, count, work = {}, 0, {}
    for first = 1, #text, BLOCK_CHARS do
        local chars = math.min(BLOCK_CHARS, #text - first + 1)
        local size = BYTES_FOR[chars]
        if not size then return nil end
        for index = 1, size do work[index] = 0 end
        for position = first, first + chars - 1 do
            local carry = DIGIT[text:sub(position, position)]
            for index = size, 1, -1 do
                local value = work[index] * 62 + carry
                work[index] = value % 256
                carry = floor(value / 256)
            end
            -- A number too large for the block's bytes.
            if carry ~= 0 then return nil end
        end
        for index = 1, size do bytes[count + index] = work[index] end
        count = count + size
    end
    return bytes, count
end

-- ---------------------------------------------------------------------------
-- Arithmetic coder
-- ---------------------------------------------------------------------------

-- The packed bytes are one long number, and low..high is the range it is known to lie in. Each bit narrows
-- the range in proportion to how likely the bit was, and a byte is written as soon as both ends agree on it.
-- odds is how likely the bit is to be 1, in 4096ths.

local BYTE3 = 2 ^ 24
local EVEN = 2048

-- Returns Bit(odds, bit), which packs a bit, and Finish(), which returns the bytes and how many there are.
local function Packer()
    local low, high, bytes, count = 0, 2 ^ 32 - 1, {}, 0

    local function Bit(odds, bit)
        local middle = low + floor((high - low) / 4096) * odds
        if bit == 1 then high = middle else low = middle + 1 end
        while floor(low / BYTE3) == floor(high / BYTE3) do
            count = count + 1
            bytes[count] = floor(high / BYTE3)
            low = (low % BYTE3) * 256
            high = (high % BYTE3) * 256 + 255
        end
        return bit
    end

    local function Finish()
        -- Any number in the range will do. The reader takes the bytes past the end for zeros, so the one
        -- with the fewest bytes before its zeros is written, and zeros at the very end are left out too.
        for size = 0, 4 do
            local unit = 256 ^ (4 - size)
            local value = ceil(low / unit) * unit
            if value <= high then
                for index = 1, size do
                    count = count + 1
                    bytes[count] = floor(value / 256 ^ (4 - index)) % 256
                end
                break
            end
        end
        while count > 0 and bytes[count] == 0 do count = count - 1 end
        return bytes, count
    end

    return Bit, Finish
end

-- Returns Bit(odds), which unpacks a bit.
local function Unpacker(bytes, count)
    local low, high, value, position = 0, 2 ^ 32 - 1, 0, 0

    local function Next()
        position = position + 1
        return position <= count and bytes[position] or 0
    end
    for _ = 1, 4 do value = value * 256 + Next() end

    return function(odds)
        local middle = low + floor((high - low) / 4096) * odds
        local bit
        if value <= middle then
            bit, high = 1, middle
        else
            bit, low = 0, middle + 1
        end
        while floor(low / BYTE3) == floor(high / BYTE3) do
            low = (low % BYTE3) * 256
            high = (high % BYTE3) * 256 + 255
            value = (value % BYTE3) * 256 + Next()
        end
        return bit
    end
end

-- ---------------------------------------------------------------------------
-- Text model
-- ---------------------------------------------------------------------------

-- Odds are mixed on a stretched scale, ln(p / (1 - p)), where sure predictions weigh more than doubtful
-- ones. Squash turns a stretched value (-2047..2047) back into odds in 4096ths, between the points of a
-- table; STRETCH is its inverse, built from it.
local SQUASH_POINTS = {
    1, 2, 3, 6, 10, 16, 27, 45, 73, 120, 194, 310, 488, 747, 1101, 1546, 2047, 2549, 2994, 3348, 3607, 3785,
    3901, 3975, 4022, 4050, 4068, 4079, 4085, 4089, 4092, 4093, 4094,
}

local function Squash(stretched)
    if stretched > 2047 then return 4095 end
    if stretched < -2047 then return 0 end
    local part = stretched % 128
    local index = (stretched - part) / 128 + 17
    return floor((SQUASH_POINTS[index] * (128 - part) + SQUASH_POINTS[index + 1] * part + 64) / 128)
end

local STRETCH = {}
do
    local filled = 0
    for stretched = -2047, 2047 do
        local odds = Squash(stretched)
        for index = filled, odds do STRETCH[index] = stretched end
        filled = odds + 1
    end
    for index = filled, 4095 do STRETCH[index] = 2047 end
end

-- The model keeps, for every context it has seen, how often the next bit was 1 there. A context is the bits
-- of the character so far together with the 0, 1, 2 or 3 characters before it: four predictions for every
-- bit. They are mixed by weights that are themselves learned, one set for each longest context that is known.
local ORDERS = 4
-- How fast the weights move, and where they start (65536 is a weight of 1).
local MIX_RATE, MIX_START = 6, 26000
-- A context stops counting what it has seen here, so that it keeps following what it sees.
local COUNT_LIMIT = 60

local function NewModel()
    local model = {
        seen = {},              -- per order: [context] = odds (in 65536ths) * 256 + times seen
        base = { 0, 0, 0, 0 },  -- per order: the characters before, ready to have the bits so far added
        last = { 0, 0, 0 },     -- the three characters before
        key = {}, input = {},   -- per order, for the bit being predicted: its context, its stretched odds
        weight = {},
    }
    for order = 1, ORDERS do model.seen[order] = {} end
    for index = 1, ORDERS * ORDERS do model.weight[index] = MIX_START end
    return model
end

-- Returns the odds of the next bit being 1, in 4096ths. node is the bits of the character so far, after a 1.
local function Predict(model, node)
    local seen, base, key, input, weight = model.seen, model.base, model.key, model.input, model.weight
    local set = 0
    for order = 1, ORDERS do
        local context = base[order] + node
        local state = seen[order][context]
        key[order] = context
        if state then
            input[order] = STRETCH[floor(state / 4096)]
            set = (order - 1) * ORDERS
        else
            input[order] = 0
        end
    end
    local sum = 0
    for order = 1, ORDERS do sum = sum + weight[set + order] * input[order] end
    local odds = Squash(floor(sum / 65536))
    model.set, model.odds = set, odds
    -- Never certain: a certain prediction that is wrong cannot be packed.
    return odds < 1 and 1 or odds > 4095 and 4095 or odds
end

-- Teaches the model the bit it has just predicted.
local function Learn(model, bit)
    local seen, key, input, weight, set = model.seen, model.key, model.input, model.weight, model.set
    local miss = (bit * 4096 - model.odds) * MIX_RATE
    for order = 1, ORDERS do
        weight[set + order] = weight[set + order] + floor((input[order] * miss + 32768) / 65536)
        local contexts, context = seen[order], key[order]
        local state = contexts[context]
        local odds, times = 32768, 0
        if state then
            times = state % 256
            odds = (state - times) / 256
        end
        odds = odds + floor((bit * 65535 - odds) * 2 / (2 * times + 3))
        if times < COUNT_LIMIT then times = times + 1 end
        contexts[context] = odds * 256 + times
    end
end

-- Moves on to the next character: byte is the one before it now.
local function Advance(model, byte)
    local last, base = model.last, model.base
    last[3], last[2], last[1] = last[2], last[1], byte
    base[2] = last[1] * 256
    base[3] = (last[2] * 256 + last[1]) * 256
    base[4] = ((last[3] * 256 + last[2]) * 256 + last[1]) * 256
end

local function PrimedModel()
    local model = NewModel()
    for index = 1, #PRIMER do
        local byte = PRIMER:byte(index)
        local node = 1
        for shift = 7, 0, -1 do
            local bit = floor(byte / 2 ^ shift) % 2
            Predict(model, node)
            Learn(model, bit)
            node = node * 2 + bit
        end
        Advance(model, byte)
    end
    return model
end

-- ---------------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------------

-- The kinds of reference, by the number they are packed as (3 bits).
local KINDS = { [0] = "item", "note", "quest", "recipe", "spell", "npc", "macro", "pin" }
local KIND_NUMBER = {}
for number = 0, 7 do KIND_NUMBER[KINDS[number]] = number end

-- More than any real note has. Unpacking stops at these, so that a damaged string cannot run on.
local MAX_NOTES, MAX_REFS, MAX_TEXT = 5000, 200, 20000
-- A map coordinate is packed as a whole number of 10000ths: 14 bits.
local COORD_SCALE, COORD_BITS = 10000, 14

-- A whole number below 2 ^ bits.
local function CodeBits(Bit, value, bits)
    local result = 0
    for shift = bits - 1, 0, -1 do
        result = result * 2 + Bit(EVEN, value and floor(value / 2 ^ shift) % 2)
    end
    return result
end

-- A whole number below 2 ^ 31: how many bits it has, then the bits below its first, which is always 1.
local function CodeNumber(Bit, value)
    local bits
    if value then
        bits = 0
        while 2 ^ bits <= value do bits = bits + 1 end
    end
    bits = CodeBits(Bit, bits, 5)
    if bits == 0 then return 0 end
    local top = 2 ^ (bits - 1)
    return top + CodeBits(Bit, value and value - top, bits - 1)
end

local function CodeByte(Bit, model, byte)
    local node = 1
    for shift = 7, 0, -1 do
        local bit = Bit(Predict(model, node), byte and floor(byte / 2 ^ shift) % 2)
        Learn(model, bit)
        node = node * 2 + bit
    end
    byte = node - 256
    Advance(model, byte)
    return byte
end

-- Text ends with a zero byte, which the game's text never holds.
local function CodeText(Bit, model, text)
    if text then
        for index = 1, #text do CodeByte(Bit, model, text:byte(index)) end
        CodeByte(Bit, model, 0)
        return text
    end
    local chars, count = {}, 0
    while true do
        local byte = CodeByte(Bit, model)
        if byte == 0 then break end
        count = count + 1
        if count > MAX_TEXT then error("text too long") end
        chars[count] = string.char(byte)
    end
    return table.concat(chars)
end

-- A style: the three numbers of ns.StyleNumbers in a list.
local function CodeStyle(Bit, style)
    local plain = style and style[1] + style[2] + style[3] == 0
    if Bit(EVEN, style and (plain and 0 or 1)) == 0 then return { 0, 0, 0 } end
    return {
        CodeBits(Bit, style and style[1], 3),
        CodeBits(Bit, style and style[2], 2),
        CodeBits(Bit, style and style[3], 1),
    }
end

-- A reference: { kind = "item", id = n }, and with it a name for an NPC, x and y for a map pin (id is its
-- map). A macro has a name and no ID.
local function CodeRef(Bit, model, ref)
    local kind = KINDS[CodeBits(Bit, ref and KIND_NUMBER[ref.kind], 3)]
    local out = { kind = kind }
    if kind ~= "macro" then out.id = CodeNumber(Bit, ref and ref.id) end
    if kind == "npc" or kind == "macro" then
        out.name = CodeText(Bit, model, ref and ref.name)
    elseif kind == "pin" then
        out.x = CodeBits(Bit, ref and ref.x, COORD_BITS)
        out.y = CodeBits(Bit, ref and ref.y, COORD_BITS)
    end
    return out
end

-- A list: a 1 bit before each entry, a 0 bit after the last. Code(entry) packs or unpacks one.
local function CodeList(Bit, list, limit, Code)
    local out, count = {}, 0
    while Bit(EVEN, list and (list[count + 1] and 1 or 0)) == 1 do
        count = count + 1
        if count > limit then error("list too long") end
        out[count] = Code(list and list[count])
    end
    return out
end

-- The notes: a list of { id = itemID, style = { n, n, n }, text = "...", refs = { reference, ... } }.
local function CodeNotes(Bit, notes)
    local model = PrimedModel()
    local function Ref(ref) return CodeRef(Bit, model, ref) end
    return CodeList(Bit, notes, MAX_NOTES, function(note)
        return {
            id = CodeNumber(Bit, note and note.id),
            style = CodeStyle(Bit, note and note.style),
            text = CodeText(Bit, model, note and note.text),
            refs = CodeList(Bit, note and note.refs, MAX_REFS, Ref),
        }
    end)
end

-- Two bytes that change when the bytes before them do: a string that was cut short or mistyped is told apart
-- from a whole one.
local function Checksum(bytes, count)
    local sum, sums = 0, 0
    for index = 1, count do
        sum = (sum + bytes[index] + index) % 251
        sums = (sums + sum) % 251
    end
    return sum, sums
end

local function Pack(notes)
    local Bit, Finish = Packer()
    CodeNotes(Bit, notes)
    local bytes, count = Finish()
    bytes[count + 1], bytes[count + 2] = Checksum(bytes, count)
    return VERSION .. ToBase62(bytes, count + 2)
end

-- Returns the notes, or nil and "version" (written by a newer version of the addon) or "damaged".
local function Unpack(text)
    local bytes, count = FromBase62(text:sub(2))
    if not bytes or count < 2 then return nil, "damaged" end
    count = count - 2
    local sum, sums = Checksum(bytes, count)
    if bytes[count + 1] ~= sum or bytes[count + 2] ~= sums then return nil, "damaged" end
    -- Every version ends in the same checksum, so a whole string of another version is known for what it is.
    if text:sub(1, 1) ~= VERSION then return nil, "version" end
    local ok, notes = pcall(CodeNotes, Unpacker(bytes, count))
    if not ok then return nil, "damaged" end
    return notes
end

-- ---------------------------------------------------------------------------
-- Notes in, notes out
-- ---------------------------------------------------------------------------

-- Returns the string that shares the notes of these items. Items without a note are left out.
--
-- A reference to another note only means something where that note is: it is kept when that note is shared
-- in the same string, and otherwise becomes a reference to the note's item. An NPC's name goes along, since
-- the game cannot name an NPC it has not met.
function ns.EncodeNotes(itemIDs)
    local shared = {}
    for _, itemID in ipairs(itemIDs) do
        if ns.GetNote(itemID) then shared[itemID] = true end
    end
    local notes, packed = {}, {}
    for _, itemID in ipairs(itemIDs) do
        local note = shared[itemID] and not packed[itemID] and ns.GetNote(itemID)
        if note then
            packed[itemID] = true
            -- held: the references taken so far. Turning a note into its item can give one twice.
            local refs, held = {}, {}
            for _, ref in ipairs(note.refs or {}) do
                local kind, id, x, y = ns.ParseRef(ref)
                if kind == "note" and not shared[id] then kind = "item" end
                local out = { kind = kind, id = id }
                if kind == "pin" then
                    out.x, out.y = floor(x * COORD_SCALE + 0.5), floor(y * COORD_SCALE + 0.5)
                elseif kind == "macro" then
                    out.id, out.name = nil, id
                elseif kind == "npc" then
                    out.name = ns.CachedName("npcs", id) or ""
                end
                local same = kind .. ":" .. tostring(id)
                if kind == "pin" then same = same .. ":" .. out.x .. ":" .. out.y end
                if not held[same] then
                    held[same] = true
                    refs[#refs + 1] = out
                end
            end
            notes[#notes + 1] = {
                id = itemID, style = { ns.StyleNumbers(note) }, text = (note.text:gsub("%z", "")), refs = refs,
            }
        end
    end
    return Pack(notes)
end

local PROBLEMS = {
    version = L["This was shared by a newer version of Item Notes. Update the addon to import it."],
    damaged = L["This is not a shared note, or part of it is missing."],
}

-- Reads a string made by ns.EncodeNotes; anything in it that is not a digit or a letter (spaces, line breaks)
-- is ignored. Returns a list of { id = itemID, text = "...", refs = { "item:123", ... }, npcs = { [npcID] =
-- "name" } }, each with the fields of its style, ready for ns.ImportNotes, or nil and what is wrong with the
-- string.
function ns.DecodeNotes(text)
    local packed, problem = Unpack((text:gsub("%W", "")))
    if not packed or #packed == 0 then return nil, PROBLEMS[problem or "damaged"] end
    local notes = {}
    for index, note in ipairs(packed) do
        local refs, npcs = {}, {}
        for position, ref in ipairs(note.refs) do
            local kind, id = ref.kind, ref.id
            if kind == "macro" then
                if ref.name == "" then return nil, PROBLEMS.damaged end
                refs[position] = ns.Ref(kind, ref.name)
            elseif not IsID(id) then
                return nil, PROBLEMS.damaged
            elseif kind == "pin" then
                if ref.x > COORD_SCALE or ref.y > COORD_SCALE then return nil, PROBLEMS.damaged end
                refs[position] = ns.PinRef({ mapID = id, x = ref.x / COORD_SCALE, y = ref.y / COORD_SCALE })
            else
                refs[position] = ns.Ref(kind, id)
                if kind == "npc" and ref.name ~= "" then npcs[id] = ref.name end
            end
        end
        if not IsID(note.id) then return nil, PROBLEMS.damaged end
        local entry = ns.StyleFromNumbers(unpack(note.style))
        entry.id, entry.text, entry.refs, entry.npcs = note.id, note.text, refs, npcs
        notes[index] = entry
    end
    return notes
end
