require("PicPeakAPI")
require("SharedDialogSections")
require("EventForm")
require("GalleryPasswordStore")

ExportDialogSections = {}

-- The new-event fields of the export settings, by v1 body key.
ExportDialogSections.EVENT_FIELD_MAP = {
    event_name = "newEventName",
    event_date = "newEventDate",
    customer_name = "newEventCustomerName",
    customer_email = "newEventCustomerEmail",
    admin_email = "newEventAdminEmail",
    require_password = "newEventRequirePassword",
    password = "newEventPassword",
    expires_at = "newEventExpiresAt",
}

-- Events for the picker, plus the event types and mandatory fields the
-- new-event form follows. One task, so the dialog settles once.
local function loadFromServer(propertyTable)
    LrTasks.startAsyncTask(function()
        -- Rebuilt from the fields as they are now: the URL or token may have
        -- changed since the dialog opened.
        if propertyTable.picpeak then
            propertyTable.picpeak:reconfigure(propertyTable.url, propertyTable.apiToken)
        else
            propertyTable.picpeak = PicPeakAPI:new(propertyTable.url, propertyTable.apiToken)
        end
        propertyTable.events = propertyTable.picpeak:getEvents()
        EventForm.load(propertyTable, propertyTable.picpeak, "newEventType")
    end)
end

function ExportDialogSections.startDialog(propertyTable)
    -- Keep prefs and the export settings in step, so configuring the
    -- connection here also enables the Import menu item (#745).
    SharedDialogSections.syncConnectionPrefs(propertyTable)
    -- The gallery password is not an export setting (those are plaintext on
    -- disk); it is read from and written back to the keychain.
    propertyTable.newEventPassword = GalleryPasswordStore.get()
    propertyTable:addObserver("newEventPassword", function(props)
        GalleryPasswordStore.set(props.newEventPassword)
    end)

    -- While a new event is being set up and the server would refuse it (no
    -- name, or protection without a password) the Export button stays
    -- disabled, with the reason shown beside it. The studio's other field
    -- switches are only marked, never enforced.
    EventForm.attach(propertyTable, ExportDialogSections.EVENT_FIELD_MAP, {
        watch = { "eventMode" },
        isActive = function(props) return props.eventMode == "new" end,
        onChange = function(missing)
            if #missing > 0 then
                propertyTable.LR_cantExportBecause = "New PicPeak event — "
                    .. EventForm.missingMessage(missing)
            else
                propertyTable.LR_cantExportBecause = nil
            end
        end,
    })
    loadFromServer(propertyTable)
end

-------------------------------------------------------------------------------

function ExportDialogSections.sectionsForBottomOfDialog(f, propertyTable)
    return {
        SharedDialogSections.getServerConnectionSection(f, propertyTable),
    }
end

-------------------------------------------------------------------------------

function ExportDialogSections.sectionsForTopOfDialog(_, propertyTable)
    local f = LrView.osFactory()
    local bind = LrView.bind
    local lw = LrView.share("labelWidth")

    return {
        {
            title = "PicPeak Gallery Event",
            bind_to_object = propertyTable,
            f:column({
                spacing = f:control_spacing(),

                -- Mode selector
                f:row({
                    EventForm.label(f, propertyTable, "Upload to event", lw),
                    f:popup_menu({
                        alignment = "left",
                        immediate = true,
                        items = {
                            { title = "Choose on export",     value = "onexport" },
                            { title = "Existing event",       value = "existing" },
                            { title = "Create new event",     value = "new" },
                            { title = "Do not use an event",  value = "none" },
                        },
                        value = bind("eventMode"),
                    }),
                }),

                -- Existing event picker
                f:row({
                    -- Explicit object + transform rather than
                    -- LrBinding.keyEquals: keyEquals was not resolving here,
                    -- so BOTH the existing-event picker and the new-event
                    -- fields rendered at once and the dialog read as though
                    -- an event name were required to upload to an existing
                    -- gallery. This form is bound to a named object, so it
                    -- cannot depend on bind_to_object reaching this depth.
                    visible = bind({
                        key = "eventMode",
                        object = propertyTable,
                        transform = function(value) return value == "existing" end,
                    }),
                    EventForm.label(f, propertyTable, "Event", lw),
                    f:popup_menu({
                        truncation = "middle",
                        width_in_chars = 30,
                        fill_horizontal = 1,
                        value = bind("eventId"),
                        items = bind("events"),
                        immediate = true,
                    }),
                    f:push_button({
                        title = "Refresh",
                        action = function()
                            loadFromServer(propertyTable)
                        end,
                    }),
                }),

                -- New event fields
                f:column({
                    visible = bind({
                        key = "eventMode",
                        object = propertyTable,
                        transform = function(value) return value == "new" end,
                    }),
                    spacing = f:control_spacing(),

                    -- Basic info
                    f:group_box({
                        title = "Event Details",
                        fill_horizontal = 1,
                        f:column({
                            spacing = f:control_spacing(),
                            fill_horizontal = 1,
                            f:row({
                                EventForm.label(f, propertyTable, "Event name", lw, "event_name"),
                                f:edit_field({ value = bind("newEventName"), fill_horizontal = 1, immediate = true }),
                            }),
                            f:row({
                                EventForm.label(f, propertyTable, "Event type", lw),
                                EventForm.typeMenu(f, propertyTable, "newEventType"),
                            }),
                            f:row({
                                EventForm.label(f, propertyTable, "Event date", lw, "event_date"),
                                f:edit_field({
                                    value = bind("newEventDate"),
                                    width_in_chars = 14,
                                    immediate = true,
                                }),
                                EventForm.hint(f, propertyTable, "event_date", "YYYY-MM-DD"),
                            }),
                        }),
                    }),

                    -- Customer information
                    f:group_box({
                        title = "Customer Information",
                        fill_horizontal = 1,
                        f:column({
                            spacing = f:control_spacing(),
                            fill_horizontal = 1,
                            f:row({
                                EventForm.label(f, propertyTable, "Customer name", lw, "customer_name"),
                                f:edit_field({ value = bind("newEventCustomerName"), fill_horizontal = 1, immediate = true }),
                            }),
                            f:row({
                                EventForm.label(f, propertyTable, "Customer email", lw, "customer_email"),
                                f:edit_field({ value = bind("newEventCustomerEmail"), fill_horizontal = 1, immediate = true }),
                            }),
                            f:row({
                                EventForm.label(f, propertyTable, "Customer phone", lw),
                                f:edit_field({
                                    value = bind("newEventCustomerPhone"),
                                    fill_horizontal = 1,
                                    immediate = true,
                                }),
                                f:static_text({ title = "optional", font = "<system/small>" }),
                            }),
                            f:row({
                                EventForm.label(f, propertyTable, "Admin email", lw, "admin_email"),
                                f:edit_field({ value = bind("newEventAdminEmail"), fill_horizontal = 1, immediate = true }),
                                f:static_text({ title = "for notifications", font = "<system/small>" }),
                            }),
                        }),
                    }),

                    -- Access & expiry
                    f:group_box({
                        title = "Access & Expiry",
                        fill_horizontal = 1,
                        f:column({
                            spacing = f:control_spacing(),
                            fill_horizontal = 1,
                            f:row({
                                EventForm.label(f, propertyTable, "Password protect", lw),
                                f:checkbox({
                                    title = "Require password to view gallery",
                                    value = bind("newEventRequirePassword"),
                                }),
                            }),
                            f:row({
                                visible = bind("newEventRequirePassword"),
                                EventForm.label(f, propertyTable, "Gallery password", lw, "password"),
                                f:password_field({
                                    value = bind("newEventPassword"),
                                    fill_horizontal = 1,
                                    immediate = true,
                                }),
                            }),
                            f:row({
                                EventForm.label(f, propertyTable, "Expires at", lw, "expires_at"),
                                f:edit_field({
                                    value = bind("newEventExpiresAt"),
                                    width_in_chars = 22,
                                    immediate = true,
                                }),
                                EventForm.hint(f, propertyTable, "expires_at", "YYYY-MM-DD or YYYY-MM-DDTHH:MM:SS"),
                            }),
                        }),
                    }),

                    -- Gallery options
                    f:group_box({
                        title = "Gallery Options",
                        fill_horizontal = 1,
                        f:column({
                            spacing = f:control_spacing(),
                            fill_horizontal = 1,
                            f:row({
                                EventForm.label(f, propertyTable, "Guest feedback", lw),
                                f:checkbox({
                                    title = "Enable ratings, likes, comments & favorites",
                                    value = bind("newEventFeedbackEnabled"),
                                }),
                            }),
                            f:row({
                                EventForm.label(f, propertyTable, "Color theme", lw),
                                f:edit_field({
                                    value = bind("newEventColorTheme"),
                                    width_in_chars = 20,
                                    immediate = true,
                                }),
                                f:static_text({ title = "PicPeak preset name, optional", font = "<system/small>" }),
                            }),
                        }),
                    }),

                    EventForm.statusRows(f, propertyTable),
                }),
            }),
        },
    }
end
