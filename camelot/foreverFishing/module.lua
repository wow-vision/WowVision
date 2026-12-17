-- Forever Fishing with WowVision: optional (OptionalDeps in WowVision_Camelot.toc), only with that addon installed.
-- Forever Fishing's small window stays up for the whole fishing session, so it counts as a display that is always on
-- screen: Shift+F7 opens the screen, what the window shows and hides is said, and /wv fishing does the rest. The
-- window itself is opened the addon's own way (/fish, or by itself when a rod is equipped); /wv fishing start does
-- the same.
local loaded = WowVision.loadedAddons
if loaded == nil or not (loaded["ForeverFishing"] or loaded["foreverfishing"]) then
    return
end

local ns = WowVision.foreverFishing
local L = ns.L
local Game = ns.Game
local Fishing = ns.Fishing
local Screen = ns.Screen

local module = WowVision.base.windows:createModule("foreverFishing")
module:setLabel(L["Forever Fishing"])
ns.module = module
local settings = module:hasSettings()
settings:add({ type = "Bool", key = "messages", label = L["Say the Fishing Window's Messages"], default = true })
-- Not a setting of the player's: the version of Forever Fishing's settings whose Focus Splash Sound was looked at.
settings:add({ type = "String", key = "splashFocusHandled", default = "", showInUI = false })

ns.BINDING_KEY = "foreverFishing/open"
ns.DEFAULT_KEY = "SHIFT-F7"

module:registerBinding({
    type = "Function",
    key = ns.BINDING_KEY,
    label = L["Open the fishing window screen"],
    -- the key opens a WowVision window: in combat it takes the menu keys with it (graph/combatKeys.lua)
    opensWindow = true,
    inputs = { ns.DEFAULT_KEY },
    interruptSpeech = true,
    func = Game.guarded(function()
        Screen.toggle()
    end),
})

-- Whether the window's own messages (gear results, warnings) and its opening and closing are said by themselves.
function ns.messagesOn()
    return module.settings.messages ~= false
end

function ns.setMessages(on)
    module.settings.messages = on == true
end

-- A frameless window of WowVision's own: registered, so the key that opens it works in combat too. The game cannot
-- close it for us, so the screen holds Escape (captureClose in Screen.config).
module:registerWindow({
    type = "ManualWindow",
    name = Game.WINDOW,
    graphScreen = Screen.config(),
})

-- Forever Fishing's settings window and what opens from it: the screens follow those windows, with no key of their own.
for _, window in ipairs(ns.Settings.windows()) do
    module:registerWindow(window)
end

-- /wv fishing start: it does what /fish does and names the key that reads what opened.
function ns.startFishing()
    return Fishing.start(Game, Game.speak, ns.Screen.keyName())
end

-- ------------------------------------------------------------- what is said

local lastNotice, lastNoticeAt = nil, nil

local function now()
    return GetTime ~= nil and GetTime() or 0
end

-- The same message is not said twice in a row within a few seconds (the window can put one up again and again).
local function sayNotice(message)
    if type(message) ~= "string" or message == "" then
        return
    end
    local when = now()
    if message == lastNotice and lastNoticeAt ~= nil and when - lastNoticeAt < 5 and when >= lastNoticeAt then
        return
    end
    lastNotice, lastNoticeAt = message, when
    Game.notify(message)
end
ns.sayNotice = sayNotice

-- The window opened: said once for each opening. The game also fires the show and hide of a frame when its PARENT is
-- shown or hidden (Forever Fishing hides the game's interface while you fish), so a hide that leaves the window shown
-- is not a closing, and a show while it is already announced as open is not an opening.
ns.announcedOpen = false

function ns.onShown()
    if ns.announcedOpen then
        return
    end
    ns.announcedOpen = true
    if not ns.messagesOn() then
        return
    end
    local info = Fishing.read(Game)
    Game.notify(Fishing.openedText(info, Screen.keyName()))
end

function ns.onHidden()
    if Game.isOpen() then
        return
    end
    local wasOpen = ns.announcedOpen
    ns.announcedOpen = false
    if not wasOpen or not ns.messagesOn() or Game.quiet then
        return
    end
    Game.notify(L["Fishing window closed."])
end

function ns.onNotice(message, kind)
    if ns.messagesOn() and Fishing.noticeWanted(kind) then
        sayNotice(message)
    end
end

function ns.onWarning(message)
    if ns.messagesOn() then
        sayNotice(message)
    end
end

-- Forever Fishing's settings were reset, which turns its Focus Splash Sound on again: looked at anew. Its functions run
-- in combat too and refuse, so nothing was reset then; after all its data was erased, the new settings only come with
-- the next login.
function ns.onSettingsReset()
    local addon = Game.addon()
    if addon ~= nil and addon.dataResetPendingReload then
        module.settings.splashFocusHandled = ""
    elseif not Game.inCombat() then
        module.settings.splashFocusHandled = ""
        ns.checkSplashFocus()
    end
end

-- The hooks need Forever Fishing's window, which is made a moment after the player logs in: tried at once, then again
-- a few times.
function ns.installHooks()
    local ok, installed = pcall(Game.installHooks, {
        shown = ns.onShown,
        hidden = ns.onHidden,
        notice = ns.onNotice,
        warning = ns.onWarning,
        reset = ns.onSettingsReset,
    })
    if not ok then
        Game.report(installed)
        return false
    end
    ns.hooked = installed == true
    return ns.hooked
end

-- Forever Fishing's Focus Splash Sound can silence speech: turned off the first time it is found on, and said.
function ns.checkSplashFocus()
    local version, changed = Game.disableSplashFocus(module.settings.splashFocusHandled)
    if version ~= nil then
        module.settings.splashFocusHandled = version
    end
    if changed then
        Game.notify(L["WowVision turned off Forever Fishing's Focus Splash Sound, because it can silence speech while you fish."])
    end
end

local function retryHooks(attempt)
    if ns.installHooks() then
        -- its window exists, so its settings are loaded; before anything is said, as speech may be silent until then
        ns.checkSplashFocus()
        -- the window may already be open: it was shown before the hook was there
        if Game.isOpen() and ns.messagesOn() then
            ns.onShown()
        end
        return
    end
    if attempt < 6 and C_Timer ~= nil and C_Timer.After ~= nil then
        C_Timer.After(5, function()
            retryHooks(attempt + 1)
        end)
    end
end
ns.retryHooks = retryHooks

-- ----------------------------------------------------------------- command

local function words(list)
    local set = {}
    for _, word in ipairs(list) do
        set[word] = true
    end
    return set
end

local START = words({ "start", "commencer", "beginnen", "demarrer", "démarrer", "pecher", "pêcher", "angeln" })
local CLOSE = words({ "close", "fermer", "schliessen", "schließen", "stop", "arreter", "arrêter" })
local READ = words({ "read", "lire", "lesen", "dire", "say" })
local MESSAGES = words({ "messages", "message", "meldungen" })
local GOLD = words({ "or", "gold", "argent", "gewinn" })
local HELP = words({ "help", "aide", "hilfe", "?" })
local ON = words({ "on", "oui", "yes", "an", "ja", "1", "true" })
local OFF = words({ "off", "non", "no", "aus", "nein", "0", "false" })

function ns.handleCommand(message)
    local word, rest = (message or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
    word, rest = word or "", rest or ""
    local argument = rest:match("^(%S*)") or ""
    if word == "" then
        Screen.toggle()
    elseif START[word] then
        ns.startFishing()
    elseif CLOSE[word] then
        Fishing.close(Game, Game.speak)
    elseif READ[word] then
        local info = Fishing.read(Game)
        Game.speak(Fishing.sentence(info))
    elseif GOLD[word] then
        -- the gold per hour and what the session holds, from Life on Azeroth Market and the vendor's prices
        local info = Fishing.read(Game)
        local texts = {}
        for _, line in ipairs(info.valueLines or {}) do
            texts[#texts + 1] = line.text
        end
        if #texts == 0 then
            Game.speak(L["Nothing caught yet this session."])
        else
            Game.speak(table.concat(texts, " "))
        end
    elseif MESSAGES[word] then
        if ON[argument] then
            ns.setMessages(true)
        elseif OFF[argument] then
            ns.setMessages(false)
        else
            ns.setMessages(not ns.messagesOn())
        end
        Game.notify(ns.messagesOn() and L["Fishing messages are on."] or L["Fishing messages are off."])
    elseif HELP[word] then
        Game.speak(L["Fishing: /wv fishing opens the screen, /wv fishing start opens the fishing window and equips the gear, /wv fishing close closes it, /wv fishing read says what is on it, /wv fishing gold says the gold per hour, /wv fishing messages on or off."])
    else
        Screen.toggle()
    end
end

module:registerCommand({
    name = "fishing",
    description = L["Forever Fishing: screen, start, close, read, gold, messages."],
    func = function(args)
        ns.handleCommand(args)
    end,
})

-- Forever Fishing builds its window a moment after login: the hooks are tried a few seconds after entering the world.
module.HOOK_AFTER = 3

module:registerEvent("event", "PLAYER_ENTERING_WORLD")

function module:onEvent()
    if ns.hooksAsked then
        return
    end
    ns.hooksAsked = true
    C_Timer.After(self.HOOK_AFTER, Game.guarded(function()
        ns.retryHooks(1)
    end))
end
