local _, addon = ...
local L = addon.L
local Trips = addon.WritTrips
local Planner = {}
addon.TripPlanner = Planner

local function font(parent, template, x, y, width)
    local label = parent:CreateFontString(nil, "OVERLAY", template)
    label:SetPoint("TOPLEFT", x, y)
    label:SetWidth(width)
    label:SetJustifyH("LEFT")
    label:SetJustifyV("TOP")
    label:SetWordWrap(true)
    return label
end

local function shoppingBlocker()
    if not addon.scanner.open then
        return L["Open the auction house to shop."]
    end
    if not addon.Providers.ShoppingAvailable(true) then
        return L["Auctionator's shopping API is unavailable. Install/enable a compatible Auctionator release."]
    end
    if addon.Providers.scan then
        return L["Another addon is scanning."]
    end
end

function Planner.UpdateShopping()
    local state = Planner.state
    if state and state.host:IsVisible() and not state.saved then
        state.send:SetEnabled(state.send:IsShown() and shoppingBlocker() == nil)
    end
end

local function layoutScroll(state, height, resetScroll)
    state.content:SetHeight(height)
    local scroll = state.scroll
    local position = resetScroll and 0 or scroll:GetVerticalScroll()
    scroll:SetVerticalScroll(math.min(position, math.max(0, height - scroll:GetHeight())))
    addon.Navigation.RefreshTripView(state)
end

local function update(state, resetScroll)
    local trip = state.plans[state.index]
    local plan = trip and Trips.Recalculate(trip, state.selected[trip])
    local deliverable = plan and plan.count > 0
    state.selector:SetShown(plan ~= nil)
    state.save:SetShown(deliverable == true)
    local saved = Trips.Saved()
    addon.Localization.ButtonText(state.save, saved and L["Replace saved trip"] or L["Save trip"])
    state.savedButton:SetEnabled(saved ~= nil)
    addon.Localization.ButtonText(state.savedButton, L["Saved trip"])
    state.savedDetails:Hide()
    state.refresh:Show()
    state.returns:SetText(deliverable and Trips.ReturnLabel(plan.coinReturn) or "")
    state.send:SetShown(deliverable == true)
    state.send:SetEnabled(deliverable == true and shoppingBlocker() == nil)
    state.summary:SetText(
        deliverable and Trips.Summary(plan) or (plan and L["No remaining writs in this trip."] or state.status)
    )
    state.totals:SetText(deliverable and Trips.Totals(plan) or "")
    state.note:SetShown(plan ~= nil)
    if trip then
        state.note:SetText(
            string.format(L["Time value · %s per hour"], addon.Money(math.floor(trip.goldPerHour * 10000 + 0.5)))
                .. "    "
                .. L["Uses saved prices and your bags. Flight fares are separate."]
        )
    end
    state.heading:SetShown(plan ~= nil)
    state.empty:SetShown(plan ~= nil and #plan.additions == 0)
    state.details:SetText(deliverable and Trips.Describe(plan) or "")

    local offset = 25
    for index, addition in ipairs(plan and plan.additions or {}) do
        local row = state.rows[index]
        if not row then
            row = CreateFrame("CheckButton", nil, state.content, "UICheckButtonTemplate")
            row:SetSize(26, 26)
            row.label = font(row, "GameFontHighlightSmall", 30, -4, state.leftWidth - 32)
            row:SetScript("OnClick", function(self)
                local current = state.plans[state.index]
                state.selected[current][self.itemID] = self:GetChecked() and true or nil
                update(state)
            end)
            state.rows[index] = row
        end
        row.itemID = addition.candidate.itemID
        row:SetChecked(state.selected[trip][row.itemID] == true)
        row.label:SetText(Trips.OptionLabel(addition))
        local height = math.max(44, (row.label:GetStringHeight() or 0) + 12)
        row:SetHitRectInsets(0, 26 - state.leftWidth, 0, 26 - height)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", state.content, "TOPLEFT", 0, -offset)
        row:Show()
        offset = offset + height
    end
    for index = (plan and #plan.additions or 0) + 1, #state.rows do
        state.rows[index]:Hide()
    end
    local height = math.max(offset, (state.details:GetStringHeight() or 0) + 30)
    layoutScroll(state, height, resetScroll)
    return plan
end

local function updateSaved(state, resetScroll)
    local saved = Trips.Saved()
    local summary, nextStop, details, coinReturn, delivered
    if saved then
        summary, nextStop, details, coinReturn, delivered = Trips.SavedRoute(saved)
    end
    state.summary:SetText(summary or L["No writ trip saved for this character."])
    state.totals:SetText(nextStop or "")
    state.returns:SetText(
        saved and (Trips.ReturnLabel(coinReturn) .. "    " .. Trips.ReturnLabel(delivered, true)) or ""
    )
    state.refresh:Hide()
    state.note:Hide()
    state.heading:Hide()
    state.empty:Hide()
    state.details:SetText("")
    state.savedDetails:SetText(details or "")
    state.savedDetails:Show()
    state.selector:Hide()
    state.send:Hide()
    state.save:Hide()
    state.savedButton:SetEnabled(true)
    addon.Localization.ButtonText(state.savedButton, L["Plan trips"])
    for _, row in ipairs(state.rows) do
        row:Hide()
    end
    local height = (state.savedDetails:GetStringHeight() or 0) + 30
    layoutScroll(state, height, resetScroll)
end

function Planner.QuestTurnedIn(questID, knownWrit)
    local changed = Trips.RecordTurnIn(questID)
    local state = Planner.state
    if state and state.host:IsVisible() then
        if state.saved and changed then
            updateSaved(state)
        elseif not state.saved and knownWrit then
            update(state)
        end
    end
end

local function sendShopping(state)
    local blocked = shoppingBlocker()
    if blocked then
        addon:Print(blocked)
        return
    end
    local trip = state.plans[state.index]
    if not trip then
        return
    end
    trip.owned = Trips.ReadBags()
    local plan = update(state)
    if plan.count == 0 then
        return
    end
    if #plan.basket == 0 then
        addon:Print(L["You have everything in your bags."])
        return
    end
    local terms, reason = addon.Shopping.BasketTerms(plan.basket)
    if not terms then
        addon:Print(reason)
    else
        addon:SendBasketToAuctionator(terms)
    end
end

local function fit(state)
    local width = math.max(550, state.host:GetWidth() - 51)
    local left = math.floor(width * 0.45)
    state.leftWidth = left
    state.selector:SetWidth(width - 254)
    state.content:SetWidth(width)
    for _, label in ipairs({ state.summary, state.totals, state.returns, state.note, state.savedDetails }) do
        label:SetWidth(width)
    end
    state.heading:SetWidth(left)
    state.empty:SetWidth(left)
    state.details:ClearAllPoints()
    state.details:SetPoint("TOPLEFT", state.content, "TOPLEFT", left + 18, 0)
    state.details:SetWidth(width - left - 18)
    for _, row in ipairs(state.rows) do
        row.label:SetWidth(left - 32)
    end
end

function Planner.Create(window, owner)
    local state = {
        host = window,
        owner = owner,
        cached = owner ~= nil,
        kind = "trips",
        rows = {},
        plans = {},
        selected = {},
        index = 1,
    }
    local send = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
    send:SetSize(245, 24)
    send:SetPoint("TOPRIGHT", -16, -8)
    addon.Localization.ButtonText(send, L["Send to Auctionator"])
    send:SetMotionScriptsWhileDisabled(true)
    send:SetScript("OnClick", function()
        sendShopping(state)
    end)
    send:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(
                shoppingBlocker() or L["Search for the items and quantities still missing from your bags."],
                1,
                1,
                1,
                true
            )
            GameTooltip:Show()
        end
    end)
    send:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    state.send = send

    local selector = CreateFrame("DropdownButton", nil, window, "WowStyle1DropdownTemplate")
    selector:SetSize(365, 25)
    selector:SetPoint("TOPLEFT", 16, -8)
    selector:SetupMenu(function(_, menu)
        for i, trip in ipairs(state.plans) do
            local index = i
            menu:CreateRadio(trip.stop.name, function()
                return state.index == index
            end, function()
                state.index = index
                update(state, true)
            end)
        end
    end)
    state.selector = selector

    local function action(label, x, callback)
        local control = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
        control:SetSize(155, 24)
        control:SetPoint("TOPLEFT", x, -38)
        addon.Localization.ButtonText(control, L[label])
        control:SetScript("OnClick", callback)
        return control
    end
    state.save = action("Save trip", 16, function()
        local plan = update(state)
        if plan and Trips.Save(plan) then
            state.savedButton:SetEnabled(true)
            addon.Localization.ButtonText(state.save, L["Replace saved trip"])
            addon:Print(L["Trip saved. Open it with /wll trip."])
        end
    end)
    state.savedButton = action("Saved trip", 181, function()
        if state.saved then
            if #state.plans > 0 then
                state.saved = false
                update(state, true)
            else
                Trips.Open(state)
            end
        else
            state.saved = true
            updateSaved(state, true)
        end
    end)

    state.refresh = action("Rebuild trips", 346, function()
        Trips.Open(state)
    end)
    state.summary = font(window, "GameFontNormal", 16, -73, 752)
    state.totals = font(window, "GameFontHighlight", 16, -93, 752)
    state.returns = font(window, "GameFontHighlight", 16, -113, 752)
    state.note = font(window, "GameFontDisableSmall", 16, -133, 752)
    local scroll = CreateFrame("ScrollFrame", nil, window, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 16, -159)
    scroll:SetPoint("BOTTOMRIGHT", -35, 16)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(745, 1)
    scroll:SetScrollChild(content)
    state.scroll, state.content = scroll, content
    state.heading = font(content, "GameFontNormal", 0, 0, 340)
    state.heading:SetText(L["Optional writs"])
    state.empty = font(content, "GameFontDisableSmall", 0, -25, 340)
    state.empty:SetText(L["No optional writs for this trip."])
    state.details = font(content, "GameFontHighlightSmall", 365, 0, 380)
    state.details:SetSpacing(3)
    state.savedDetails = font(content, "GameFontHighlight", 0, 0, 745)
    state.savedDetails:SetSpacing(5)
    state.target = function()
        if state.saved or (Trips.Saved() and #state.plans == 0) then
            return state.savedButton
        end
        return #state.plans > 0 and selector or state.refresh
    end
    fit(state)
    window:SetScript("OnSizeChanged", function()
        fit(state)
        if window:IsVisible() and (state.started or state.saved) then
            if state.saved then
                updateSaved(state)
            else
                update(state)
            end
        end
    end)
    return state
end

function Planner.Open(state, plans, status)
    Planner.state = state
    state.plans, state.status, state.index, state.started = plans, status, 1, true
    state.selected, state.saved = {}, false
    for _, trip in ipairs(plans) do
        state.selected[trip] = {}
    end
    state.selector:GenerateMenu()
    update(state, true)
end

function Planner.Activate(state, saved)
    Planner.state = state
    if saved or state.saved then
        state.saved = true
        updateSaved(state, true)
    elseif
        not state.started
        or #state.plans == 0
        or state.continent ~= Trips.CurrentContinent()
        or state.pricingKey ~= Trips.PricingKey()
    then
        Trips.Open(state)
    else
        local owned = Trips.ReadBags()
        for _, trip in ipairs(state.plans) do
            trip.owned = owned
        end
        update(state)
    end
end
