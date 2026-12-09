local addon, test, equal = ...

local function fixture(action)
    local originalRead, source, profile = addon.Providers.Read, addon.db.writSource, addon.db.profile
    local prices = { auctionator = {}, tsm = {} }
    addon.db.writSource, addon.db.profile = "auto", "default"
    addon.Providers.Read = function(provider, id)
        return prices[provider][id]
    end
    local ok, err = pcall(action, prices)
    addon.Providers.Read, addon.db.writSource, addon.db.profile = originalRead, source, profile
    if not ok then
        error(err)
    end
end
local function price(source, unitPrice, stale)
    return {
        source = source,
        unitPrice = unitPrice,
        stale = stale,
        ageDays = source == "auctionator" and (stale and 2 or 0) or nil,
    }
end

test("synthetic writs have positive delivery requirements and do not expand crate scans", function()
    local count, items, newItems = 0, {}, 0
    for writID, writ in pairs(addon.Writs) do
        count = count + 1
        for _, requirement in ipairs(writ.requirements) do
            assert(requirement.itemID ~= writID and requirement.quantity > 0)
            assert(addon.WritMaterialNames[requirement.itemID])
            items[requirement.itemID] = true
        end
        equal(#addon.Catalog.Materials({ writID }), 0)
    end
    for id in pairs(items) do
        if not addon.MaterialNames[id] then
            newItems = newItems + 1
        end
    end
    equal(count, 150)
    equal(newItems, 148)
    equal(#addon.Catalog.AllCrates(), 30)
    equal(#addon.Catalog.Materials(addon.Catalog.AllCrates()), 96)
    equal(addon.Writs[264050].requirements[1].itemID, 4245)
    equal(addon.Writs[264050].requirements[1].quantity, 1)
end)
test("writ Auto reads providers even when the crate source is Own, without querying AH", function()
    fixture(function(prices)
        local oldSource = addon.db.source
        addon.db.source = "own"
        prices.auctionator[4245] = price("auctionator", 12345)
        local before = #addon.scanner.requests
        local rows, total = addon.WritPricing.Rows(264050)
        equal(rows[1].source, "auctionator")
        equal(total, 12345)
        equal(rows[1].estimated, true)
        equal(rows[1].bestEstimate, false)
        equal(rows[1].best, false)
        equal(#addon.scanner.requests, before)
        addon.db.source = oldSource
    end)
end)
test("writ delivery estimate multiplies the full ammo quantity", function()
    fixture(function(prices)
        local found
        for id, writ in pairs(addon.Writs) do
            local requirement = writ.requirements[1]
            if requirement.quantity == 200 then
                found = true
                prices.tsm[requirement.itemID] = price("tsm", 3)
                local rows, total = addon.WritPricing.Rows(id)
                equal(rows[1].quantity, 200)
                equal(total, 600)
            end
        end
        assert(found)
    end)
end)
test("writ provider fallback, stale age and forced-source behavior match crates", function()
    fixture(function(prices)
        prices.auctionator[4245] = price("auctionator", 5, true)
        prices.tsm[4245] = price("tsm", 9)
        local rows, total, stale = addon.WritPricing.Rows(264050)
        equal(rows[1].source, "tsm")
        equal(total, 9)
        equal(stale, false)
        addon.db.writSource = "auctionator"
        rows, total, stale = addon.WritPricing.Rows(264050)
        equal(total, 5)
        equal(stale, true)
        equal(rows[1].ageDays, 2)
        prices.auctionator[4245] = nil
        rows, total = addon.WritPricing.Rows(264050)
        equal(rows[1].status, "unknown")
        equal(total, nil)
        addon.db.writSource = "auto"
        addon.db.profile = "neutral"
        rows, total = addon.WritPricing.Rows(264050)
        equal(total, nil)
        equal(rows[1].source, "own")
    end)
end)
test("a partially priced writ bundle never gets a fabricated full total", function()
    fixture(function(prices)
        addon.Writs[999999] = { requirements = { { itemID = 4245, quantity = 1 }, { itemID = 999998, quantity = 2 } } }
        prices.auctionator[4245] = price("auctionator", 10)
        local rows, total = addon.WritPricing.Rows(999999)
        equal(#rows, 2)
        equal(rows[1].cost, 10)
        equal(total, nil)
        prices.tsm[999998] = price("tsm", 20)
        local _, completeTotal = addon.WritPricing.Rows(999999)
        equal(completeTotal, 50)
        addon.Writs[999999] = nil
    end)
end)
test("writ hover is compact, suppresses duplicates and preserves the selected crate", function()
    fixture(function(prices)
        prices.auctionator[4245] = price("auctionator", 12345)
        local oldCrate = addon.lastCrateID
        local tip = CreateFrame("GameTooltip")
        addon.Tooltip.Append(tip, 264050)
        equal(#tip.lines, 4)
        equal(tip.lines[3][1], "Maximum gold reward")
        equal(tip.lines[4][1], "1x Small Silk Pack")
        assert(not tip.lines[4][2]:match("~"))
        assert(not tip.lines[4][2]:match("%[A%]"))
        equal(addon.lastCrateID, oldCrate)
        equal(addon.lastWritID, 264050)
        addon.Tooltip.Append(tip, 264050)
        equal(#tip.lines, 4)
        addon.db.writSource = "off"
        local disabled = CreateFrame("GameTooltip")
        addon.Tooltip.Append(disabled, 264050)
        equal(#disabled.lines, 0)
    end)
end)
test("writ source setting persists, rejects invalid sources and is visible in settings", function()
    local oldSource = addon.db.writSource
    addon:Command("writsource tsm")
    equal(addon.db.writSource, "tsm")
    addon:Command("writsource invalid")
    equal(addon.db.writSource, "tsm")
    addon.UI.ToggleSettings()
    equal(addon.UI.writSourceButton.text, "TSM")
    addon.UI.settings:Hide()
    addon:SetWritSource(oldSource)
end)

test("one-time completion follows the individual quest for the active character", function()
    local oldQuestLog = C_QuestLog
    local completed = { [94250] = true }
    C_QuestLog = {
        IsQuestFlaggedCompleted = function(questID)
            return completed[questID] or false
        end,
    }
    equal(addon.WritPricing.IsCompleted(264050), true)
    equal(addon.WritPricing.IsCompleted(264037), false)
    local tip = CreateFrame("GameTooltip")
    addon.Tooltip.Append(tip, 264050)
    equal(tip.lines[4][1], "Delivered")
    completed = {}
    equal(addon.WritPricing.IsCompleted(264050), false)
    C_QuestLog = oldQuestLog
end)

test("recorded turn-ins survive missing quest data without leaking across characters", function()
    local oldCurrentID, oldRecords, oldQuest = addon.Inventory.CurrentID, addon.db.completedWrits, C_QuestLog
    local character = "writ-character-a"
    addon.Inventory.CurrentID = function()
        return character
    end
    addon.db.completedWrits, C_QuestLog = nil, nil
    equal(addon.WritPricing.RecordTurnIn(100362), false)
    equal(addon.db.completedWrits, nil)
    equal(addon.WritPricing.RecordTurnIn(94250), true)
    equal(addon.WritPricing.IsCompleted(264050), true)
    equal(addon.WritPricing.IsCompleted(264037), false)
    equal(addon.WritPricing.IsCompleted(999999), false)
    character = "writ-character-b"
    equal(addon.WritPricing.IsCompleted(264050), false)
    character = "writ-character-a"
    equal(addon.WritPricing.IsCompleted(264050), true)
    addon.Inventory.CurrentID, addon.db.completedWrits, C_QuestLog = oldCurrentID, oldRecords, oldQuest
end)

test("tier level gates and gold caps use post-hotfix boundaries", function()
    local oldLevel = UnitLevel
    local playerLevel = 19
    UnitLevel = function()
        return playerLevel
    end
    local rewards, writs = addon.Rewards, addon.WritPricing
    equal(writs.RequiredLevel(264055), nil)
    equal(writs.RequiredLevel(264056), 20)
    equal(writs.RequiredLevel(264115), 20)
    equal(writs.RequiredLevel(264116), 35)
    equal(writs.RequiredLevel(264160), 35)
    equal(writs.RequiredLevel(264161), nil)
    playerLevel = 20
    equal(writs.RequiredLevel(264056), nil)
    playerLevel = 34
    equal(writs.RequiredLevel(264116), 35)
    playerLevel = 35
    equal(writs.RequiredLevel(264116), nil)
    playerLevel = 0
    equal(writs.RequiredLevel(264116), nil)
    UnitLevel = oldLevel
    equal(rewards.WritMaxCopper(264055), 10000)
    equal(rewards.WritMaxCopper(264056), 25000)
    equal(rewards.WritMaxCopper(264116), 60000)
    equal(rewards.WritMaxCopper(264161), nil)
end)

test("writ deals compare against the median of prior days using the same market and scan type", function()
    local pricing, market, day = addon.WritPricing, {}, 86400
    local itemID, now = 264050, 100 * day + 120
    local function record(daysAgo, copper)
        pricing.RecordPrice(market, itemID, { kind = "estimate", scannedAt = now - daysAgo * day, unitPrice = copper })
    end
    record(15, 400)
    record(0, 800)
    record(1, 1000)
    record(2, 2000)
    local quote = { source = "replicate", status = "ok", cost = 800, age = 10 }
    equal(pricing.Discount(market, itemID, quote, now), nil)
    record(3, 950)
    record(3, 900)
    local discount, median = pricing.Discount(market, itemID, quote, now)
    equal(discount, 20)
    equal(median, 1000)
    equal(pricing.Discount({}, itemID, quote, now), nil)
    quote.cost = 901
    equal(pricing.Discount(market, itemID, quote, now), nil)
    quote.cost, quote.stale = 800, true
    equal(pricing.Discount(market, itemID, quote, now), nil)
    quote.stale, quote.source = false, "own"
    equal(pricing.Discount(market, itemID, quote, now), nil)
end)
