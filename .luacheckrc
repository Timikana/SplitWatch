-- luacheck config for SplitWatch
-- Run locally: `luacheck .` (CI: .github/workflows/lint.yml)

std = "lua51"

exclude_files = { "Libs/" }

-- Game globals the addon uses. Unlike BossWatch, undefined globals (113) are
-- reported: a name missing from this list is a typo or a new API. Check that
-- it exists on every supported client before adding it.
read_globals = {
    -- Lua extensions
    "format", "tinsert", "wipe", "issecretvalue",

    -- Client, addons, timers
    "WOW_PROJECT_ID", "WOW_PROJECT_MAINLINE", "WOW_PROJECT_CAMELOT",
    "C_AddOns", "C_Timer", "Enum", "GetLocale", "GetTime", "LibStub", "ReloadUI",

    -- Raid and units
    "GetNumGroupMembers", "GetRaidRosterInfo", "IsInRaid", "IsInInstance",
    "SetRaidSubgroup", "SwapRaidSubgroup", "InCombatLockdown",
    "UnitClass", "UnitExists", "UnitGUID", "UnitIsUnit", "UnitName",
    "UnitGroupRolesAssigned", "UnitIsGroupAssistant", "UnitIsGroupLeader",
    "GetNormalizedRealmName", "GetRealmName",

    -- Damage meter, inspect, chat
    "C_ChatInfo", "C_DamageMeter", "C_Item", "C_PaperDollInfo", "C_SpecializationInfo",
    "CanInspect", "ClearInspectPlayer", "NotifyInspect", "InspectFrame",
    "GetAverageItemLevel", "GetInventoryItemLink",

    -- Interface
    "ACCEPT", "CANCEL", "CreateFrame", "GameTooltip", "HideUIPanel", "IsShiftKeyDown", "MenuUtil",
    "MinimalSliderWithSteppersMixin", "Settings", "SettingsPanel", "UIParent",
    "PanelTemplates_DeselectTab", "PanelTemplates_SelectTab", "PanelTemplates_TabResize",
    "StaticPopup_Show", "ToggleDropDownMenu", "UIDropDownMenu_AddButton",
    "UIDropDownMenu_CreateInfo", "UIDropDownMenu_Initialize", "UISpecialFrames",
}

globals = {
    "SplitWatchDB", "SlashCmdList", "SLASH_SPLITWATCH1", "SLASH_SPLITWATCH2",
    "StaticPopupDialogs",
}

ignore = {
    "211",       -- unused variable (`local addonName, SplitW = ...`, widget handles)
    "212",       -- unused argument (callbacks, `self` in methods)
    "213",       -- unused loop variable
    "311",       -- value assigned to a variable is unused
    "43.",       -- shadowing an upvalue
    "631",       -- line too long (user-facing strings)
}
