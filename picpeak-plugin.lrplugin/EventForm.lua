--[[
    EventForm – what the "create new event" forms share.

    Three dialogs create events (the Export dialog, the "choose on export"
    modal and the publish collection settings), and two things about that form
    are decided by the server, not by the plugin:

      * the event types. The catalogue is admin-editable (Settings -> Event
        Types), so a hardcoded list offers slugs the server may reject and
        hides the custom ones. They are read from GET /api/v1/event-types.

      * which fields the studio asks for (Settings -> Events). The v1 API
        deliberately does NOT enforce those switches — eventCreationService
        skips them for source "v1" — so the plugin only marks them: a "*"
        and "recommended", never a disabled button. What blocks is what the
        server itself refuses: no event name, or password protection
        without a password. The switches are read from /api/public/settings.

    When the server cannot be reached, or predates either endpoint, the form
    falls back to the legacy type list and marks nothing beyond the event
    name: unknown is not the same as required.

    The logic at the top is free of Lightroom SDK calls so it can run under a
    plain Lua interpreter (tests/event_form_test.lua).
]]

EventForm = {}

-- Used until the server has answered, and when it cannot.
EventForm.FALLBACK_EVENT_TYPES = {
    { title = "Other", value = "other" },
    { title = "Wedding", value = "wedding" },
    { title = "Birthday", value = "birthday" },
    { title = "Corporate", value = "corporate" },
    { title = "Family", value = "family" },
}

-- Field ids are the v1 API body keys. The order is the order they are named
-- in when something is missing, which follows the form top to bottom.
local FIELDS = {
    { id = "event_name", label = "Event name" },
    { id = "event_date", label = "Event date" },
    { id = "customer_name", label = "Customer name" },
    { id = "customer_email", label = "Customer email" },
    { id = "admin_email", label = "Admin email" },
    { id = "password", label = "Gallery password" },
    { id = "expires_at", label = "Expiry date" },
}

local function isBlank(value)
    if value == nil then
        return true
    end
    if type(value) == "string" then
        return value:match("^%s*$") ~= nil
    end
    return false
end

--[[
    @param fieldId       a v1 body key
    @param requirements  table from PicPeakAPI:getEventFieldRequirements(),
                         or nil/empty when the server did not say
    @param values        the form values; only read for the password, which is
                         mandatory exactly when password protection is on
]]
function EventForm.isRequired(fieldId, requirements, values)
    if fieldId == "event_name" then
        return true
    end
    if fieldId == "password" then
        return type(values) == "table" and values.require_password == true
    end
    return type(requirements) == "table" and requirements[fieldId] == true
end

--[[
    Labels of the mandatory fields that are still empty, in form order.

    @param opts.skip  set of field ids to leave out — the publish form has no
                      name field, because the collection name is the name
]]
function EventForm.missingFields(values, requirements, opts)
    values = values or {}
    local skip = (opts and opts.skip) or {}
    local missing = {}
    for _, field in ipairs(FIELDS) do
        if not skip[field.id]
            and EventForm.isRequired(field.id, requirements, values)
            and isBlank(values[field.id]) then
            missing[#missing + 1] = field.label
        end
    end
    return missing
end

-- What the server itself refuses to create an event without: a name, and a
-- password when protection is on. Only these block a dialog or an export.
function EventForm.isEnforced(fieldId, values)
    return EventForm.isRequired(fieldId, nil, values)
end

-- Labels of the enforced fields that are still empty, in form order.
function EventForm.blockingFields(values, opts)
    return EventForm.missingFields(values, nil, opts)
end

function EventForm.missingMessage(missing)
    if type(missing) ~= "table" or #missing == 0 then
        return ""
    end
    return "Required: " .. table.concat(missing, ", ")
end

function EventForm.recommendedMessage(missing)
    if type(missing) ~= "table" or #missing == 0 then
        return ""
    end
    return "Your PicPeak settings ask for: " .. table.concat(missing, ", ")
end

local function containsValue(items, value)
    for _, item in ipairs(items or {}) do
        if item.value == value then
            return true
        end
    end
    return false
end

-- The type to fall back to when the stored one is no longer in the server's
-- catalogue: "other" where it still exists, else the server's first type.
function EventForm.defaultType(items)
    if containsValue(items, "other") then
        return "other"
    end
    return items and items[1] and items[1].value or nil
end

-- Returns the type to use: the current one if the catalogue has it.
function EventForm.reconcileType(items, current)
    if containsValue(items, current) then
        return current
    end
    return EventForm.defaultType(items)
end

--[[
    The type to send to POST /events for a stored choice, checked against the
    server's catalogue: an export preset or a publish collection made before
    the menu came from the server still holds e.g. "other" or "family", which
    a customised catalogue refuses. Makes an HTTP call (async task only).
    Without an answer from the server the stored type is sent unchanged.
]]
function EventForm.typeForServer(api, current)
    local types = api and api:getEventTypes()
    if not types then
        return current
    end
    local reconciled = EventForm.reconcileType(types, current)
    if reconciled ~= current and log then
        log:info("EventForm: event type '" .. tostring(current) .. "' is not on the server, using '"
            .. tostring(reconciled) .. "'")
    end
    return reconciled or current
end

-- Read the form's values out of a property table.
-- `map` is { <v1 body key> = <property key> }.
function EventForm.collect(props, map)
    local values = {}
    for fieldId, key in pairs(map) do
        values[fieldId] = props[key]
    end
    return values
end

-- ---------------------------------------------------------------------------
-- Dialog state
-- ---------------------------------------------------------------------------

--[[
    Put the form's server-driven state on a property table and keep it current.

    Sets four properties the views below bind to:
      eventTypeItems     popup items for the type menu
      eventRequirements  the studio's field switches
      eventFormStatus    "Required: …" while an enforced field is empty
      eventFormNotice    the studio's other fields that are still empty

    @param props  the dialog's property table
    @param map    { <v1 body key> = <property key> } for the fields in the form
    @param opts.skip      see missingFields
    @param opts.watch     further property keys whose change re-runs the check
    @param opts.isActive  function(props) -> bool; while false nothing counts
                          as missing (the form is hidden behind another mode)
    @param opts.onChange  function(blocking) called after every re-check, with
                          the enforced fields that are still empty
]]
function EventForm.attach(props, map, opts)
    opts = opts or {}
    props.eventTypeItems = EventForm.FALLBACK_EVENT_TYPES
    props.eventRequirements = {}
    props.eventFormStatus = ""
    props.eventFormNotice = ""

    local function recompute()
        local blocking, recommended = {}, {}
        if not opts.isActive or opts.isActive(props) then
            local values = EventForm.collect(props, map)
            blocking = EventForm.blockingFields(values, opts)
            local enforced = {}
            for _, label in ipairs(blocking) do
                enforced[label] = true
            end
            for _, label in ipairs(EventForm.missingFields(values, props.eventRequirements, opts)) do
                if not enforced[label] then
                    recommended[#recommended + 1] = label
                end
            end
        end
        props.eventFormStatus = EventForm.missingMessage(blocking)
        props.eventFormNotice = EventForm.recommendedMessage(recommended)
        if opts.onChange then
            opts.onChange(blocking)
        end
    end

    -- A plain table has no observers; the check then only runs once here and
    -- again when the caller validates before creating the event.
    if type(props.addObserver) == "function" then
        local keys = { "eventRequirements" }
        for _, key in pairs(map) do
            keys[#keys + 1] = key
        end
        for _, key in ipairs(opts.watch or {}) do
            keys[#keys + 1] = key
        end
        for _, key in ipairs(keys) do
            props:addObserver(key, recompute)
        end
    end
    recompute()
    return recompute
end

--[[
    Ask the server for its event types and mandatory fields. Makes HTTP calls,
    so it must run inside an async task.

    @param typeKey  property holding the chosen type; moved to a valid one
                    when the server's catalogue no longer contains it
]]
function EventForm.load(props, api, typeKey)
    if not api then
        return
    end
    local types = api:getEventTypes()
    if types then
        props.eventTypeItems = types
        if typeKey then
            local reconciled = EventForm.reconcileType(types, props[typeKey])
            if reconciled ~= props[typeKey] then
                props[typeKey] = reconciled
            end
        end
    end
    local requirements = api:getEventFieldRequirements()
    if requirements then
        props.eventRequirements = requirements
    end
end

-- ---------------------------------------------------------------------------
-- Views
-- ---------------------------------------------------------------------------

--[[
    A form label with room for a "*" after it.

    The star is its own view with a `visible` binding rather than part of the
    title: Lightroom sizes a static_text once, from its first title, so a
    label that grew a " *" after the server answered would be cut off. Every
    row of a form uses this, starred or not, so the fields stay aligned.

    @param fieldId  v1 body key; nil for a row that is never mandatory;
                    "password" and "event_name" are always starred
]]
function EventForm.label(f, props, text, width, fieldId)
    local star
    if fieldId == "event_name" or fieldId == "password" then
        star = f:static_text({ title = "*", font = "<system/bold>" })
    else
        star = f:static_text({
            title = "*",
            font = "<system/bold>",
            visible = fieldId ~= nil and LrView.bind({
                key = "eventRequirements",
                object = props,
                transform = function(requirements)
                    return EventForm.isRequired(fieldId, requirements)
                end,
            }) or false,
        })
    end
    return f:row({
        spacing = 2,
        f:static_text({ title = text .. ":", alignment = "right", width = width }),
        star,
    })
end

-- The small text after a field: "<format>, optional" or "<format>, recommended".
-- `format` may be nil for a field with nothing to explain.
function EventForm.hint(f, props, fieldId, format)
    local function text(requirements)
        local word = EventForm.isRequired(fieldId, requirements) and "recommended" or "optional"
        return format and (format .. ", " .. word) or word
    end
    return f:static_text({
        title = LrView.bind({ key = "eventRequirements", object = props, transform = text }),
        font = "<system/small>",
        -- Sized for the longer of the two words; see EventForm.label.
        width_in_chars = math.floor(string.len(text({ [fieldId] = true })) * 0.8) + 2,
    })
end

function EventForm.typeMenu(f, props, valueKey)
    return f:popup_menu({
        value = LrView.bind({ key = valueKey, object = props }),
        items = LrView.bind({ key = "eventTypeItems", object = props }),
        width_in_chars = 20,
        immediate = true,
    })
end

-- The legend and the list of what is still missing, for the foot of a form.
function EventForm.statusRows(f, props)
    return f:column({
        spacing = 2,
        fill_horizontal = 1,
        f:static_text({
            title = "* Asked for in PicPeak → Settings → Events. Only the event name (and the password, when protected) is required.",
            font = "<system/small>",
        }),
        f:static_text({
            title = LrView.bind({ key = "eventFormNotice", object = props }),
            font = "<system/small>",
            fill_horizontal = 1,
            width_in_chars = 60,
        }),
        f:static_text({
            title = LrView.bind({ key = "eventFormStatus", object = props }),
            font = "<system/small/bold>",
            text_color = LrColor(0.75, 0.1, 0.1),
            fill_horizontal = 1,
            width_in_chars = 60,
        }),
    })
end

return EventForm
