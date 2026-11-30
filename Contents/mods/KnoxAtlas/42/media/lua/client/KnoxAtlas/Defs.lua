-- The other definitions the running game has that a player looks up by name, searchable though none of
-- them is in any place (PRD DAT-03): fluids, traits, professions and skills. Each is read from the list
-- the game's own screens read (found with javap and the vanilla Lua, in docs/developing.md):
--   fluid       Fluid.getAllFluids()                          the fluid's getFluidTypeString() and getDisplayName()
--                                                             (the debug fluid panels read these; the name is the engine's
--                                                             Translator.getFluidText of the fluid's script)
--   trait       CharacterTraitDefinition.getTraits()          getType():toString() (the registry's ID, "namespace:path") and
--                                                             getLabel(), the translated name the character creation shows
--   profession  CharacterProfessionDefinition.getProfessions()  getType():toString() and getUIName(), translated when the
--                                                             definition is made (Translator.getText in its constructor)
--   skill       PerkFactory.PerkList                          getId() and getName(), translated by PerkFactory.initTranslations
--                                                             (the list the character screen walks), the groups of skills too
-- Foraging categories are not read: they are a table of the game's Lua (forageSystem), not a registry the engine
-- lists, and the player does not look one up as a thing.
--
-- Built a few entries a step. What cannot be read is counted, not skipped silently: a registry that gave no list, an
-- entry that threw, one with no name, and what is past MOST of a kind (a mod adding thousands) are all "not all read",
-- which a search says (Defs.missing). A name is the game's own text: no translation made here, and none made up.
-- An entry is one flat table of five fields, so a few hundred cost tens of kilobytes.
local Log = require "KnoxAtlas/Log"
local Defs = { ready = false, failed = 0, unread = {}, list = {}, byKey = {} }

Defs.KINDS = { "fluid", "trait", "profession", "skill" }

-- How many entries a step reads (two or three Java calls each).
Defs.PER_STEP = 20
-- The most entries of one kind kept: the game has about a hundred of the largest kind, so this leaves room for mods
-- and bounds what a mod that defines thousands can cost.
Defs.MOST = 500

local function lower(s) return string.lower(tostring(s)) end

function Defs.reset()
    Defs.ready, Defs.failed, Defs.unread, Defs.list, Defs.byKey = false, 0, {}, {}, {}
    for _, kind in ipairs(Defs.KINDS) do Defs.list[kind] = {} end
end
Defs.reset()

-- The ID and the name of one object of the list of a kind, as the game gives them. An error is an object that cannot be
-- read (counted); nil is one the game lists that is not a definition to look up (the skill group "None": left out, no failure).
local READ = {
    fluid = function(f)
        local name = f:getDisplayName()
        -- What the engine says for a fluid whose script it does not have (javap: Fluid.getDisplayName): not a name, so
        -- the fluid cannot be read.
        if name == "<unknown_fluid>" then error("a fluid with no script") end
        return f:getFluidTypeString(), name
    end,
    trait = function(d) return d:getType():toString(), d:getLabel() end,
    profession = function(d) return d:getType():toString(), d:getUIName() end,
    skill = function(p)
        local id = p:getId()
        if id == "None" or id == "MAX" then return nil end
        return id, p:getName()
    end,
}
Defs.READ = READ

-- `sources` = { fluid = list, trait = list, profession = list, skill = list }, each behaving like a Java ArrayList
-- (size, get); a kind with no list (nil: the game would not give one) is not read and is said to be unread. Returns a
-- step function that is true when done. Built aside and put in place in the last step: a search meanwhile sees the
-- definitions as they were, never half of them (DAT-05).
function Defs.builder(sources)
    local list, byKey, failed, unread = {}, {}, 0, {}
    for _, kind in ipairs(Defs.KINDS) do list[kind] = {} end
    local k, i = 1, 0
    return function()
        for _ = 1, Defs.PER_STEP do
            local kind = Defs.KINDS[k]
            if not kind then
                Defs.list, Defs.byKey, Defs.failed, Defs.unread, Defs.ready = list, byKey, failed, unread, true
                if failed > 0 then Log.warn("defs", { what = "definitions not all readable", failed = failed }) end
                return true
            end
            local source = sources and sources[kind]
            if not source then
                unread[kind] = true
                Log.warn("defs", { what = "no list of definitions", kind = kind })
                k, i = k + 1, 0
            elseif i >= source:size() then
                k, i = k + 1, 0
            else
                local object = source:get(i)
                i = i + 1
                local ok, id, name = pcall(READ[kind], object)
                local into = list[kind]
                if ok and id and name and name ~= "" then
                    local key = kind .. ":" .. lower(id)
                    if not byKey[key] then
                        if #into >= Defs.MOST then
                            failed = failed + 1
                        else
                            local entry = { kind = kind, id = tostring(id), name = name, lower = lower(name), lid = lower(id) }
                            byKey[key] = entry
                            into[#into + 1] = entry
                        end
                    end
                elseif not (ok and id == nil) then
                    -- Threw, or gave no name. (A definition the game says is not one, such as the group "None" of skills, is
                    -- no failure: nil ID with no error.)
                    failed = failed + 1
                    if failed == 1 then Log.warn("defs", { what = "a definition could not be read", kind = kind, why = ok and "no name" or tostring(id) }) end
                end
            end
        end
        return false
    end
end

-- The plain version for tests.
function Defs.load(sources)
    local step = Defs.builder(sources)
    while not step() do end
end

-- Whether definitions of a kind may be missing from what a search found: not read yet, a registry that gave no list,
-- none in it (the game defines some of every kind, so an empty list is not read), an entry that could not be read.
function Defs.missing(kind)
    if not Defs.ready or Defs.failed > 0 or Defs.unread[kind] then return true end
    return #(Defs.list[kind] or {}) == 0
end

return Defs
