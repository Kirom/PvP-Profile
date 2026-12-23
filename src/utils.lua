local _, ns = ...

-- Utility functions module
ns.utils = {}

-- WoW Forever (WOW_PROJECT_CAMELOT) has no realms, every character has a surname instead.
-- PvP websites identify players by it, so the addon passes the surname around as the realm.
ns.utils.IS_FOREVER = WOW_PROJECT_ID == 18

-- Debug print function
function ns.utils.DebugPrint(...)
    if ns.config.DEBUG then
        print("|cff00ff00PvP Profile:|r", ...)
    end
end

-- Secret values only exist on Retail 12.0+; elsewhere nothing is secret
local issecretvalue = issecretvalue or function(_) return false end

-- Check if any of the given values is a secret value
function ns.utils.IsSecret(...)
    for i = 1, select("#", ...) do
        if issecretvalue((select(i, ...))) then
            return true
        end
    end
    return false
end

-- Parse name and realm from full name, or use the given realm if the name has none
function ns.utils.GetNameRealm(fullName, realm)
    ns.utils.DebugPrint("GetNameRealm: fullName =", fullName)
    if not fullName then return end
    if realm == "" then
        realm = nil
    end

    if ns.utils.IS_FOREVER then
        local firstName, surname = string.match(fullName, "^(%S+) ([^-]+)")
        return firstName or fullName, surname or realm
    end

    local name, parsedRealm = string.match(fullName, "^([^-]+)-(.+)$")
    if name then
        return name, parsedRealm
    end
    return fullName, realm or GetRealmName()
end

-- Simple closure generator for menu callbacks
function ns.utils.GenerateClosure(func)
    return function(owner, rootDescription, contextData)
        return func(owner, rootDescription, contextData)
    end
end

-- Function to check if we're in classic WoW
function ns.utils.IsClassicWoW()
    -- Use WOW_PROJECT_ID for reliable version detection
    -- Reference: https://warcraft.wiki.gg/wiki/WOW_PROJECT_ID
    local projectID = WOW_PROJECT_ID
    local isClassic = projectID ~= 1 and not ns.utils.IS_FOREVER -- Not mainline retail or Forever
    ns.utils.DebugPrint("Is Classic:", isClassic)
    return isClassic
end