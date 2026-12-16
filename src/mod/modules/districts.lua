-- Night City Callouts :: districts
-- Where the player is, which gangs run that part of town, and which records spawn as gang members.

local Core = require("modules/core")

local D = {}

-- Gang member records per gang (all found in this patch's TweakDB). Fighters only: no netrunners,
-- so a fight is something the player can see.
D.GANGS = {
    maelstrom = { name = "Maelstrom", records = {
        "Character.maelstrom_grunt1_ranged1_lexington_ma", "Character.maelstrom_grunt1_melee1_wrench_wa",
        "Character.maelstrom_grunt2_ranged2_ajax_ma", "Character.maelstrom_grunt2_melee2_machete_ma" } },
    tygers = { name = "Tyger Claws", records = {
        "Character.tyger_claws_gangster1_melee1_knife_ma", "Character.tyger_claws_gangster1_ranged1_copperhead_wa",
        "Character.tyger_claws_biker1_ranged1_saratoga_ma", "Character.tyger_claws_gangster2_ranged2_shingen_ma" } },
    valentinos = { name = "Valentinos", records = {
        "Character.valentinos_grunt1_ranged1_nova_ma", "Character.valentinos_grunt1_melee1_knife_wa",
        "Character.valentinos_grunt2_ranged2_ajax_ma" } },
    sixth = { name = "6th Street", records = {
        "Character.sixthstreet_hooligan_melee1_ironpipe_ma", "Character.sixthstreet_hooligan_ranged1_nova_wa",
        "Character.sixthstreet_patrol2_ranged2_ajax_wa", "Character.sixthstreet_menace1_shotgun2_igla_ma" } },
    animals = { name = "Animals", records = {
        "Character.animals_grunt1_melee1_fists_mb", "Character.animals_grunt1_ranged1_nova_mb",
        "Character.animals_bouncer1_melee1_baton_mb", "Character.animals_grunt2_melee2_hammer_mb" } },
    voodoo = { name = "Voodoo Boys", records = {
        "Character.voodooboys_grunt1_ranged2_saratoga_ma", "Character.voodooboys_grunt1_ranged2_sidewinder_wa",
        "Character.voodooboys_grunt1coat_shotgun2_palica_ma" } },
    scavs = { name = "Scavengers", records = {
        "Character.scavenger_grunt1_melee1_fists_ma", "Character.scavenger_grunt1_ranged1_pulsar_wa",
        "Character.scavenger_grunt2_melee2_knife_ma", "Character.scavenger_grunt2_ranged2_copperhead_ma" } },
    wraiths = { name = "Wraiths", records = {
        "Character.wraiths_grunt1_melee1_tireiron_ma", "Character.wraiths_grunt1_ranged1_nova_wa",
        "Character.wraiths_grunt2_melee2_crowbar_ma", "Character.wraiths_grunt2_ranged2_pulsar_wa" } },
}

D.CIVILIANS = {
    "Character.DefaultNCResidentMale", "Character.DefaultNCResidentFemale", "Character.CorpoMan",
    "Character.CorpoWoman", "Character.LowlifeMale", "Character.CitizenRichMale",
}

-- Top-level districts: display name, gangs with weights, and how likely each event type is there.
-- Weights are relative; 0 means the event never happens in that district.
D.DISTRICTS = {
    Watson       = { name = "Watson", gangs = { maelstrom = 3, tygers = 3, scavs = 2 }, events = { robbery = 3, gangfight = 3, courier = 2 } },
    Westbrook    = { name = "Westbrook", gangs = { tygers = 4, animals = 1 }, events = { robbery = 2, gangfight = 2, courier = 3 } },
    CityCenter   = { name = "City Center", gangs = { tygers = 2, animals = 2, maelstrom = 1 }, events = { robbery = 3, gangfight = 1, courier = 3 } },
    Heywood      = { name = "Heywood", gangs = { valentinos = 4, sixth = 2 }, events = { robbery = 3, gangfight = 3, courier = 2 } },
    Pacifica     = { name = "Pacifica", gangs = { voodoo = 3, animals = 3, scavs = 1 }, events = { robbery = 2, gangfight = 4, courier = 1 } },
    SantoDomingo = { name = "Santo Domingo", gangs = { sixth = 4, valentinos = 1, scavs = 1 }, events = { robbery = 3, gangfight = 3, courier = 2 } },
    Badlands     = { name = "Badlands", gangs = { wraiths = 4, sixth = 1 }, events = { robbery = 1, gangfight = 3, courier = 2 } },
    Dogtown      = { name = "Dogtown", gangs = { scavs = 2, animals = 1, maelstrom = 1 }, events = { robbery = 2, gangfight = 3, courier = 1 } },
    Unknown      = { name = "Night City", gangs = { tygers = 1, maelstrom = 1, valentinos = 1, sixth = 1, scavs = 1 }, events = { robbery = 2, gangfight = 2, courier = 2 } },
}

-- gamedataDistrict names below the top level map to their parent here when ParentDistrict() is not
-- available. Anything not listed falls back to "Unknown".
local ALIAS = {
    NorthBadlands = "Badlands", SouthBadlands = "Badlands",
    Kabuki = "Watson", LittleChina = "Watson", Northside = "Watson", ArasakaWaterfront = "Watson",
    JapanTown = "Westbrook", CharterHill = "Westbrook", NorthOaks = "Westbrook",
    Downtown = "CityCenter", CorpoPlaza = "CityCenter",
    Glen = "Heywood", Wellsprings = "Heywood", VistaDelRey = "Heywood",
    Coastview = "Pacifica", WestWindEstate = "Pacifica",
    Arroyo = "SantoDomingo", RanchoCoronado = "SantoDomingo",
}

local function EnumName(rec)
    local ok, n = pcall(function() return rec:EnumName() end)
    if ok and type(n) == "string" and n ~= "" then return n end
    local ok2, t = pcall(function() return tostring(rec:Type()) end)
    if ok2 and type(t) == "string" then return t:match("(%w+)%s*%(") or t:match("%.(%w+)$") or t end
    return nil
end

local cache = { at = -math.huge, key = "Unknown" }

---Key into D.DISTRICTS for where the player is now (refreshed at most every 5 seconds).
function D.Current()
    if Core.time - cache.at < 5 then return cache.key end
    cache.at = Core.time
    local key = "Unknown"
    pcall(function()
        local rec = Game.GetScriptableSystemsContainer():Get("PreventionSystem"):GetCurrentDistrict():GetDistrictRecord()
        -- Climb from a sub-district (Kabuki) to its top-level district (Watson).
        for _ = 1, 4 do
            local name = EnumName(rec)
            if name and D.DISTRICTS[name] then key = name return end
            if name and ALIAS[name] then key = ALIAS[name] return end
            local okP, parent = pcall(function() return rec:ParentDistrict() end)
            if not okP or parent == nil then return end
            rec = parent
        end
    end)
    if key ~= cache.key and Core.config and Core.config.data.debugLog then
        Core.Log("info", "District: " .. key .. (key == "Unknown" and " (lookup gave nothing usable)" or ""))
    end
    cache.key = key
    return key
end

---The last known district, without asking the game (safe while drawing).
function D.Cached() return cache.key end

function D.Info(key)
    return D.DISTRICTS[key or D.Current()] or D.DISTRICTS.Unknown
end

---A gang key picked by the district's weights, optionally different from `except`.
function D.PickGang(key, except)
    local weights = {}
    for g, w in pairs(D.Info(key).gangs) do if g ~= except then weights[g] = w end end
    local pick = Core.Weighted(weights)
    if pick then return pick end
    -- The district has a single gang: bring in an outsider.
    local all = {}
    for g in pairs(D.GANGS) do if g ~= except then all[g] = 1 end end
    return Core.Weighted(all)
end

function D.GangRecord(gang)
    local g = D.GANGS[gang]
    return g and Core.Pick(g.records) or nil
end

function D.GangName(gang)
    local g = D.GANGS[gang]
    return g and g.name or "gangers"
end

return D
