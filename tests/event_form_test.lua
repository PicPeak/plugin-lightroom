--[[
    Server-driven event form: event types and mandatory fields.

    The event type catalogue and the mandatory-field switches both belong to
    the server's admin. These checks cover reading them (with LrHttp stubbed)
    and the rules the three "create event" dialogs share.

    Run from the repository root with any Lua 5.1+ interpreter:

        lua tests/event_form_test.lua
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

local function noop() end
_G.log = { trace = noop, info = noop, warn = noop, error = noop }
_G.LrTasks = { pcall = pcall }
_G.ErrorHandler = { handleError = noop }
_G.LrPathUtils = { leafName = function(p) return (p:match("[^/]+$")) end }
-- Responses are handed over as tables already; decode passes them through.
_G.JSON = { decode = function(_, response) return response end, encode = function() return "" end }

dofile("picpeak-plugin.lrplugin/util.lua")
dofile("picpeak-plugin.lrplugin/PicPeakAPI.lua")
dofile("picpeak-plugin.lrplugin/EventForm.lua")

-- Answers every GET from a table keyed by URL, and records what was asked.
local function serve(routes)
    local asked = {}
    _G.LrHttp = {
        get = function(url, headers)
            asked[#asked + 1] = { url = url, headers = headers }
            local r = routes[url]
            if not r then return nil, nil end
            return r.body, { status = r.status }
        end,
    }
    return asked
end

local BASE = "https://gallery.example.com"
local api = PicPeakAPI:new(BASE, "pp_live_x")

-- ---------------------------------------------------------------------------
-- Event types
-- ---------------------------------------------------------------------------

do
    serve({ [BASE .. "/api/v1/event-types"] = { status = 200, body = { eventTypes = {
        { slug_prefix = "wedding", name = "Hochzeit", emoji = "x" },
        { slug_prefix = "boudoir", name = "Boudoir" },
        { slug_prefix = "noname" },
        { name = "no slug" },
    } } } })
    local items = api:getEventTypes()
    check("types come back as popup items", items and #items == 3, items and tostring(#items))
    check("the server's name is the title", items and items[1].title == "Hochzeit" and items[1].value == "wedding")
    check("a custom type is offered", items and items[2].value == "boudoir")
    check("a type without a name shows its slug", items and items[3].title == "noname")
end

do
    serve({ [BASE .. "/api/v1/event-types"] = { status = 404, body = { error = "Not found" } } })
    check("a server without the endpoint yields nil", api:getEventTypes() == nil)
    serve({ [BASE .. "/api/v1/event-types"] = { status = 200, body = { eventTypes = {} } } })
    check("an empty catalogue yields nil", api:getEventTypes() == nil)
    serve({})
    check("no response yields nil", api:getEventTypes() == nil)
end

-- ---------------------------------------------------------------------------
-- Mandatory fields
-- ---------------------------------------------------------------------------

do
    local asked = serve({ [BASE .. "/api/public/settings"] = { status = 200, body = {
        event_require_customer_name = true,
        event_require_customer_email = false,
        event_require_admin_email = true,
        event_require_event_date = false,
        event_require_expiration = true,
    } } })
    local req = api:getEventFieldRequirements()
    check("requirements are keyed by body key",
        req and req.customer_name == true and req.customer_email == false
            and req.admin_email == true and req.event_date == false and req.expires_at == true)
    local sentAuth = false
    for _, h in ipairs(asked[1].headers or {}) do
        if h.field == "Authorization" then sentAuth = true end
    end
    check("the public settings are read without the token", not sentAuth)
end

do
    serve({ [BASE .. "/api/public/settings"] = { status = 200, body = { branding = {} } } })
    local req = api:getEventFieldRequirements()
    check("a switch the server does not report is off", req and req.customer_name == false)
    serve({ [BASE .. "/api/public/settings"] = { status = 500, body = {} } })
    check("unreadable settings yield nil", api:getEventFieldRequirements() == nil)
    serve({})
    check("no response yields nil for requirements", api:getEventFieldRequirements() == nil)
end

-- ---------------------------------------------------------------------------
-- Form rules
-- ---------------------------------------------------------------------------

local ALL = { event_date = true, customer_name = true, customer_email = true, admin_email = true, expires_at = true }

do
    local missing = EventForm.missingFields({ event_name = "Anna & Tom" }, nil)
    check("with unknown requirements only the name is needed", #missing == 0, table.concat(missing, ","))
    missing = EventForm.missingFields({}, nil)
    check("the name is always needed", #missing == 1 and missing[1] == "Event name")
    missing = EventForm.missingFields({ event_name = "   " }, {})
    check("a blank name is missing", #missing == 1)
end

do
    local missing = EventForm.missingFields({ event_name = "x" }, ALL)
    check("every switched-on field is reported, in form order",
        table.concat(missing, ",") == "Event date,Customer name,Customer email,Admin email,Expiry date",
        table.concat(missing, ","))
    missing = EventForm.missingFields({
        event_name = "x", event_date = "2026-06-01", customer_name = "Anna",
        customer_email = "a@example.com", admin_email = "b@example.com", expires_at = "2026-12-01",
    }, ALL)
    check("a complete form has nothing missing", #missing == 0, table.concat(missing, ","))
    missing = EventForm.missingFields({}, ALL, { skip = { event_name = true } })
    check("the publish form does not ask for a name", missing[1] == "Event date")
end

do
    local missing = EventForm.missingFields({ event_name = "x", require_password = true }, {})
    check("a password is needed when protection is on", #missing == 1 and missing[1] == "Gallery password")
    missing = EventForm.missingFields({ event_name = "x", require_password = false }, {})
    check("no password is needed when protection is off", #missing == 0)
    check("no message when nothing is missing", EventForm.missingMessage({}) == "")
    check("the message names the fields", EventForm.missingMessage({ "A", "B" }) == "Required: A, B")
end

do
    local server = { { title = "Hochzeit", value = "wedding" }, { title = "Boudoir", value = "boudoir" } }
    check("a type the server still has is kept", EventForm.reconcileType(server, "boudoir") == "boudoir")
    check("a deleted type moves to the server's first", EventForm.reconcileType(server, "other") == "wedding")
    check("'other' is preferred when it exists",
        EventForm.reconcileType(EventForm.FALLBACK_EVENT_TYPES, "gone") == "other")
end

-- attach + load against a plain table standing in for a property table.
do
    serve({
        [BASE .. "/api/v1/event-types"] = { status = 200, body = { eventTypes = {
            { slug_prefix = "portrait", name = "Portrait" },
        } } },
        [BASE .. "/api/public/settings"] = { status = 200, body = { event_require_customer_name = true } },
    })
    local observers = {}
    local props = { newEventName = "Shoot", newEventType = "other" }
    function props:addObserver(key, fn) observers[key] = fn end
    local seen
    local map = { event_name = "newEventName", customer_name = "newEventCustomerName" }
    EventForm.attach(props, map, { onChange = function(missing) seen = missing end })
    check("before the server answers the fallback list is shown", props.eventTypeItems == EventForm.FALLBACK_EVENT_TYPES)
    check("before the server answers nothing extra is required", seen and #seen == 0)

    EventForm.load(props, api, "newEventType")
    check("the server's types replace the fallback", props.eventTypeItems[1].value == "portrait")
    check("a stored type the server lacks is replaced", props.newEventType == "portrait")
    observers.eventRequirements()
    -- The studio's switch is a recommendation: v1 does not enforce it, so it
    -- never blocks the dialog (issue 15 review).
    check("a studio switch is shown as a notice",
        props.eventFormNotice == "Your PicPeak settings ask for: Customer name", props.eventFormNotice)
    check("a studio switch does not block", props.eventFormStatus == "" and #seen == 0, props.eventFormStatus)
    props.newEventCustomerName = "Anna"
    observers.newEventCustomerName()
    check("filling the field clears the notice", props.eventFormNotice == "")
    props.newEventName = ""
    observers.newEventName()
    check("an empty name blocks", props.eventFormStatus == "Required: Event name" and #seen == 1, props.eventFormStatus)
end

do
    local blocking = EventForm.blockingFields({ event_name = "x" }, { skip = {} })
    check("only enforced fields block", #blocking == 0)
    blocking = EventForm.blockingFields({ event_name = "x", require_password = true })
    check("protection without a password blocks", #blocking == 1 and blocking[1] == "Gallery password")
    check("no notice when nothing is recommended", EventForm.recommendedMessage({}) == "")
end

-- A preset or an older collection never opens the dialog that reconciles the
-- type, so createEvent's caller checks it against the server (issue 15).
do
    serve({ [BASE .. "/api/v1/event-types"] = { status = 200, body = { eventTypes = {
        { slug_prefix = "hochzeit", name = "Hochzeit" }, { slug_prefix = "anderes", name = "Anderes" },
    } } } })
    check("a stored type the server lacks is replaced before create",
        EventForm.typeForServer(api, "other") == "hochzeit")
    check("a stored type the server has is kept", EventForm.typeForServer(api, "anderes") == "anderes")
    serve({})
    check("without an answer the stored type is sent unchanged", EventForm.typeForServer(api, "other") == "other")
end

-- A rejected event carries express-validator's reason, not a bare HTTP 400.
do
    _G.LrHttp = {
        post = function()
            return { errors = { { path = "event_type", msg = "Unknown event type" } } }, { status = 400 }
        end,
    }
    local id, reason = api:createEvent({ event_name = "x", event_type = "gone" })
    check("createEvent reports the server's validation message",
        id == nil and reason == "HTTP 400 - event_type: Unknown event type", tostring(reason))
end

print(string.format("%d passed, %d failed", passes, failures))
os.exit(failures == 0 and 0 or 1)
