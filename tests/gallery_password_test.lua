--[[
    The gallery password stays out of plaintext files.

    A new event's gallery password used to be written to the log (with
    logging on) and to every export preset. These checks pin both: request
    bodies are logged with the password blanked, the password is not an
    export preset field, and it round-trips through the keychain instead.

    Run from the repository root with any Lua 5.1+ interpreter:

        lua tests/gallery_password_test.lua
]]

local failures, passes = 0, 0

local function check(name, condition, detail)
    if condition then
        passes = passes + 1
    else
        failures = failures + 1
        print("FAIL  " .. name .. (detail and ("  (" .. detail .. ")") or ""))
    end
end

local SECRET = "hunter2-gallery"

local logged = {}
local function record(_, line) logged[#logged + 1] = tostring(line) end
_G.log = { trace = record, info = record, warn = record, error = record }
_G.LrTasks = { pcall = pcall }
_G.ErrorHandler = { handleError = function() end }
_G.LrPathUtils = { leafName = function(p) return p end }
-- Enough of an encoder to show every value that would reach the log.
_G.JSON = {
    decode = function(_, response) return response end,
    encode = function(_, t)
        local parts = {}
        for k, v in pairs(t) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(v) end
        table.sort(parts)
        return table.concat(parts, ",")
    end,
}

dofile("picpeak-plugin.lrplugin/util.lua")
dofile("picpeak-plugin.lrplugin/PicPeakAPI.lua")
dofile("picpeak-plugin.lrplugin/GalleryPasswordStore.lua")

-- Logging
do
    local sentBody
    _G.LrHttp = {
        post = function(_, body)
            sentBody = body
            return { id = 9, share_url = "https://g.example/s" }, { status = 201 }
        end,
    }
    local api = PicPeakAPI:new("https://gallery.example.com", "pp_live_x")
    local id = api:createEvent({
        event_name = "Anna & Tom", event_type = "wedding",
        require_password = true, password = SECRET,
    })
    check("the event is created", id == 9)
    check("the server still receives the password", string.find(sentBody or "", SECRET, 1, true) ~= nil)
    local all = table.concat(logged, "\n")
    check("the password is not logged", string.find(all, SECRET, 1, true) == nil)
    check("the rest of the body is still logged", string.find(all, "Anna & Tom", 1, true) ~= nil)
    check("the log shows that a password was sent", string.find(all, "password=<redacted>", 1, true) ~= nil)
end

-- Export preset fields
do
    package.loaded.ExportDialogSections = true
    package.loaded.ExportTask = true
    _G.ExportDialogSections, _G.ExportTask = {}, {}
    local provider = dofile("picpeak-plugin.lrplugin/ExportServiceProvider.lua")
    local found = false
    for _, field in ipairs(provider.exportPresetFields) do
        if string.find(string.lower(field.key), "password", 1, true) and field.key ~= "newEventRequirePassword" then
            found = true
        end
    end
    check("no password is an export preset field", not found)
end

-- Keychain round-trip
do
    local keychain = {}
    _G.LrPasswords = {
        store = function(key, value) keychain[key] = value end,
        retrieve = function(key) return keychain[key] end,
    }
    check("an empty keychain reads as no password", GalleryPasswordStore.get() == "")
    GalleryPasswordStore.set(SECRET)
    check("the password round-trips through the keychain", GalleryPasswordStore.get() == SECRET)
    GalleryPasswordStore.set("")
    check("clearing it clears the keychain entry", GalleryPasswordStore.get() == "")

    _G.LrPasswords = { store = function() error("denied") end, retrieve = function() error("denied") end }
    check("an unavailable keychain reads as no password", GalleryPasswordStore.get() == "")
    check("an unavailable keychain reports the failed write", GalleryPasswordStore.set("x") == false)
end

print(string.format("%d passed, %d failed", passes, failures))
os.exit(failures == 0 and 0 or 1)
