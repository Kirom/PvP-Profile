-- Checks the copied text for every client, using the real TOC files and a stubbed WoW API.
-- Run from the repo root: luajit scripts/test_menu.lua (or lua5.1)

local ADDON = "PvPProfile"
local SECRET = "secret"

-- Accepts any field access or call, enough for the frames the addon creates
local mock = {}
setmetatable(mock, { __index = function() return mock end, __call = function() return mock end })

-- Load the addon the way a client would and return its menu callbacks by tag
local function loadAddon(toc, projectID, units)
    local callbacks = {}
    WOW_PROJECT_ID = projectID
    CreateFrame = function() return mock end
    UIParent, Settings, SlashCmdList, C_Timer = mock, mock, {}, mock
    for _, name in ipairs({ "SetWidth", "SetText", "Initialize", "CreateInfo", "SetSelectedValue", "AddButton" }) do
        _G["UIDropDownMenu_" .. name] = mock
    end
    UnitExists = function(unit) return units[unit] ~= nil end
    UnitName = function(unit) return unpack(units[unit] or {}) end
    -- Server 1 is a US realm in the Retail database, while the client itself reports EU
    UnitGUID = function() return "Player-" .. (projectID == 18 and 1 or 99999) .. "-00000001" end
    GetCurrentRegion = function() return 3 end
    GetRealmName = function() return "MyRealm" end
    issecretvalue = function(value) return value == SECRET end
    C_LFGList = {
        GetSearchResultInfo = function() return { leaderName = units.leader } end,
        GetApplicantMemberInfo = function() return units.leader end,
    }
    Menu = { ModifyMenu = function(tag, callback) callbacks[tag] = callback end, PopulateDescription = function() end }
    hooksecurefunc = function(_, name, callback) callbacks[name] = callback end
    -- The cursor is over an LFG entry, with a forbidden frame on top that must not be read
    GetMouseFoci = function()
        local forbidden = setmetatable({ IsForbidden = function() return true end }, {
            __index = function() error("read a forbidden frame") end,
        })
        return { forbidden, { resultID = 1, IsForbidden = function() return false end } }
    end

    local ns = {}
    for line in io.lines(toc) do
        line = line:gsub("%s+$", "")
        if line:match("%.lua$") then
            assert(loadfile(line))(ADDON, ns)
        end
    end
    assert(ns.menu.RegisterMenuHooks())
    return ns, callbacks
end

-- Open a menu the way the client does: Forever's LFG menu is untagged and never reaches ModifyMenu
local function trigger(client, root, contextData)
    if client.id == "Forever" and not contextData then
        root.tag = nil
        client.callbacks.PopulateDescription(nil, client.owner or UIParent, root)
    else
        client.callbacks[root.tag]({ resultID = 1 }, root, contextData)
    end
end

-- Text copied by every menu button, sorted because the button order is not fixed
local function copiedText(client, tag, contextData)
    local copied = {}
    client.ns.ui.ShowCopyURLDialog = function(text) copied[#copied + 1] = text end
    local root = {
        tag = tag,
        CreateDivider = function() end,
        CreateTitle = function() end,
        CreateButton = function(_, _, onClick) onClick() end,
    }
    trigger(client, root, contextData)
    table.sort(copied)
    return #copied > 0 and table.concat(copied, " | ") or "no menu entry"
end

local FORMATS = {
    Forever = {
        "https://forever.check-pvp.fr/eu/{realm}/{name}",
        "https://drustvar.com/forever/character/eu/{name}-{realm}",
        "https://seramate.com/forever/eu/{name}-{realm}",
        "{name} {realm}",
    },
    Retail = {
        "https://check-pvp.fr/eu/{realm}/{name}",
        "https://drustvar.com/character/eu/{realm}/{name}",
        "https://seramate.com/eu/{realm}/{name}",
        "{name}-{realm}",
    },
    Classic = { "https://check-pvp-classic.fr/eu/{realm}/{name}", "{name}-{realm}" },
}

local function expectedText(client, name, realm)
    local texts = {}
    for i, format in ipairs(FORMATS[client.id]) do
        texts[i] = format:gsub("{(%w+)}", { name = name, realm = realm })
    end
    table.sort(texts)
    return table.concat(texts, " | ")
end

local LFG = "MENU_LFG_FRAME_SEARCH_ENTRY"
local failures = 0

local function check(what, client, contextData, expectedName, expectedRealm)
    local tag = contextData and "MENU_UNIT_" .. contextData.which or LFG
    local actual = copiedText(client, tag, contextData)
    local expected = expectedName and expectedText(client, expectedName, expectedRealm) or "no menu entry"
    if actual ~= expected then
        failures = failures + 1
        print(("FAIL %s %s\n  expected: %s\n  actual:   %s"):format(client.id, what, expected, actual))
    end
end

local function client(id, toc, projectID, units)
    local ns, callbacks = loadAddon(toc, projectID, units)
    return { id = id, ns = ns, callbacks = callbacks }
end

local function bnet(name, realm)
    return { which = "BN_FRIEND", name = "Real Name",
        accountInfo = { gameAccountInfo = { characterName = name, realmName = realm } } }
end

-- Each client is loaded right before its checks, because the stubs are shared globals
local forever = client("Forever", ADDON .. "_Camelot.toc", 18, { target = { "Hidra", "Sactum" }, leader = "Hidra Sactum" })
check("unit", forever, { which = "PLAYER", unit = "target", name = "Hidra", surname = "Sactum" }, "Hidra", "Sactum")
check("unit without context name", forever, { which = "PLAYER", unit = "target" }, "Hidra", "Sactum")
check("chat, guild and communities", forever, { which = "GUILD", name = "Hidra Sactum" }, "Hidra", "Sactum")
check("LFG leader", forever, nil, "Hidra", "Sactum")
check("Battle.net friend", forever, bnet("Hidra Sactum", "CAMWOWEU4Realm1PvE"), "Hidra", "Sactum")
check("Battle.net friend on Retail", forever, bnet("Hidra", "Kazzak"), nil)
check("no surname", forever, { which = "GUILD", name = "Hidra" }, nil)
check("empty surname", forever, { which = "PLAYER", name = "Hidra", surname = "" }, nil)
check("non-ASCII name", forever, { which = "GUILD", name = "Пилянка Палянка" }, "Пилянка", "Палянка")
check("surname equal to a realm", forever, { which = "GUILD", name = "Hidra AeriePeak" }, "Hidra", "AeriePeak")
check("secret surname", forever, { which = "PLAYER", name = "Hidra", surname = SECRET }, nil)

-- Rows of the "LFG - How It Should Be" addon
LFGEnhanced = {}
local function row(fields)
    fields.IsForbidden = function() return false end
    return fields
end
forever.owner = row({ entry = { id = 1, name = "Hidra Sactum" } })
check("LFG addon listing", forever, nil, "Hidra", "Sactum")
forever.owner = row({ whisperName = "Hidra Sactum" })
check("LFG addon group member", forever, nil, "Hidra", "Sactum")
forever.owner = row({ entry = { id = 1, name = SECRET } })
check("LFG addon secret name", forever, nil, nil)
forever.owner = row({ entry = { id = 1 } })
check("LFG addon listing without a name", forever, nil, nil)
forever.owner = row({ entry = 5 })
check("unrelated untagged menu", forever, nil, nil)
forever.owner = setmetatable({ IsForbidden = function() return true end }, {
    __index = function() error("read a forbidden frame") end,
})
check("forbidden menu owner", forever, nil, nil)
LFGEnhanced = nil
forever.owner = row({ entry = { id = 1, name = "Hidra Sactum" } })
check("same row without the LFG addon", forever, nil, nil)
-- A tagged menu already goes through ModifyMenu; root has no CreateButton, so a second entry would fail
forever.callbacks.PopulateDescription(nil, UIParent, { tag = "MENU_UNIT_PLAYER" })

local retail = client("Retail", ADDON .. ".toc", 1, {
    target = { "Foo", "AeriePeak" }, party1 = { "Foo" }, leader = "Foo-AeriePeak",
})
check("cross-realm unit", retail, { which = "PLAYER", unit = "target", name = "Foo", surname = "AeriePeak" },
    "Foo", "Aerie Peak")
check("cross-realm unit before 12.1.7", retail, { which = "PLAYER", name = "Foo", server = "AeriePeak" },
    "Foo", "Aerie Peak")
check("cross-realm unit without context name", retail, { which = "PLAYER", unit = "target" }, "Foo", "Aerie Peak")
check("same realm unit", retail, { which = "PARTY", unit = "party1", name = "Foo" }, "Foo", "MyRealm")
check("same realm guild member", retail, { which = "GUILD", name = "Foo" }, "Foo", "MyRealm")
check("LFG leader", retail, nil, "Foo", "Aerie Peak")
check("Battle.net friend", retail, bnet("Foo", "AeriePeak"), "Foo", "Aerie Peak")
check("secret name", retail, { which = "PLAYER", name = SECRET }, nil)

local classic = client("Classic", ADDON .. "_Classic.toc", 19, { target = { "Foo", "ArathiBasin" } })
check("cross-realm unit", classic, { which = "PLAYER", unit = "target", name = "Foo", server = "ArathiBasin" },
    "Foo", "Arathi Basin")
check("same realm", classic, { which = "GUILD", name = "Foo" }, "Foo", "MyRealm")

if failures > 0 then
    os.exit(1)
end
print("All menu checks passed")
