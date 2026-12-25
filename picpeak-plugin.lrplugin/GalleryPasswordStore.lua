--[[
    Where the Export dialog's "gallery password" for a new event lives.

    It used to be an export preset field. Lightroom writes those to disk in
    plaintext — into every saved preset and into the "last used" export
    settings — so a client's gallery password ended up in files that get
    shared, synced and backed up. It is kept in the OS keychain instead
    (LrPasswords), like the API token (TokenStore).

    One entry, not one per preset: the password belongs to the event being
    set up, and the dialog shows whichever was typed last. A preset that
    creates password-protected events therefore relies on this machine's
    keychain — on another machine the password has to be typed in once.

    There is no migration: a field Lightroom no longer knows is not handed to
    the plugin, so a password saved in an older preset cannot be read back.
    It stays in that preset file until the preset is re-saved or deleted.
]]

GalleryPasswordStore = {}

local KEY = "picpeak:newEventPassword"

-- @return the stored password, or "" when there is none or the keychain
--         cannot be read
function GalleryPasswordStore.get()
    local stored
    local ok = LrTasks.pcall(function()
        stored = LrPasswords.retrieve(KEY)
    end)
    if not ok then
        log:warn("GalleryPasswordStore: keychain read failed")
        return ""
    end
    return stored or ""
end

function GalleryPasswordStore.set(password)
    local ok = LrTasks.pcall(function()
        LrPasswords.store(KEY, password or "")
    end)
    if not ok then
        log:error("GalleryPasswordStore: could not write to the keychain")
    end
    return ok
end

return GalleryPasswordStore
