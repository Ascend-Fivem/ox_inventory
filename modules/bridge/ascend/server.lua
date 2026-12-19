-- ox_inventory bridge for ascend-base, a framework derived from QBCore.
-- Based on ox_inventory's qb bridge (removed after v2.41.0) and its qbx bridge.

assert(GetResourceState('ascend-base') == 'started', 'ascend-base must be started before ox_inventory')

local Inventory = require 'modules.inventory.server'
local Items = require 'modules.items.server'
local db = require 'modules.mysql.server'

local Ascend = exports['ascend-base']:GetCoreObject()

db.setup({
    user = { table = 'players', col = 'citizenid' },
    vehicle = { table = 'player_vehicles', col = 'plate' },
})

---ox_inventory's money item is ascend's cash. Any other account item is named after its money type.
---@param account string
---@return string
local function getMoneyType(account)
    return account == 'money' and 'cash' or account
end

---Copies a slot and adds the field names QBCore-style resources read: info and amount.
---@param slot SlotWithItem?
---@return table?
local function toAscendItem(slot)
    if not slot then return end

    local item = table.clone(slot)
    item.info = item.metadata
    item.amount = item.count

    return item
end

---@param slots SlotWithItem[]
---@return table[]
local function toAscendItems(slots)
    for i = 1, #slots do
        slots[i] = toAscendItem(slots[i])
    end

    return slots
end

---Moves the player's ox_inventory group from their old job or gang to the new one.
---@param source number
---@param groupType 'job' | 'gang'
---@param group { name: string, grade: { level: number } }
local function updateGroup(source, groupType, group)
    local inventory = Inventory(source)

    if not inventory then return end

    local player = inventory.player
    local oldGroup = player[groupType]

    if oldGroup then player.groups[oldGroup] = nil end

    player[groupType] = group.name
    player.groups[group.name] = group.grade.level
end

---Gives the player's ascend object the QBCore-style item functions, run by ox_inventory.
---@param source number
local function addPlayerMethods(source)
    local methods = {
        AddItem = function(item, amount, slot, info)
            return Inventory.AddItem(source, item, amount, info or nil, slot or nil) and true or false
        end,
        RemoveItem = function(item, amount, slot)
            return Inventory.RemoveItem(source, item, amount, nil, slot or nil) and true or false
        end,
        GetItemBySlot = function(slot)
            return toAscendItem(Inventory.GetSlot(source, slot))
        end,
        GetItemByName = function(itemName)
            return toAscendItem(Inventory.GetSlotWithItem(source, itemName))
        end,
        GetItemsByName = function(itemName)
            return toAscendItems(Inventory.GetSlotsWithItem(source, itemName) or {})
        end,
        ClearInventory = function(filterItems)
            Inventory.Clear(source, filterItems)
        end,
        SetInventory = function()
            error('Player.Functions.SetInventory is not supported by ox_inventory: use ClearInventory, then add the items.')
        end,
    }

    for name, method in pairs(methods) do
        Ascend.Functions.AddPlayerMethod(source, name, method)
    end
end

---@param playerData table ascend PlayerData
local function setupPlayer(playerData)
    local source = playerData.source

    playerData.identifier = playerData.citizenid
    playerData.name = ('%s %s'):format(playerData.charinfo.firstname, playerData.charinfo.lastname)
    server.setPlayerInventory(playerData)

    for account in pairs(server.accounts) do
        local balance = playerData.money[getMoneyType(account)]

        if balance then Inventory.SetItem(source, account, balance) end
    end

    addPlayerMethods(source)
end

AddEventHandler('Ascend:Server:PlayerLoaded', function(player)
    setupPlayer(player.PlayerData)
end)

AddEventHandler('Ascend:Server:OnPlayerUnload', server.playerDropped)

AddEventHandler('Ascend:Server:OnJobUpdate', function(source, job)
    updateGroup(source, 'job', job)
end)

AddEventHandler('Ascend:Server:OnGangUpdate', function(source, gang)
    updateGroup(source, 'gang', gang)
end)

AddEventHandler('Ascend:Server:OnMoneyChange', function(source, moneyType, amount, changeType)
    local account = moneyType == 'cash' and 'money' or moneyType

    if not server.accounts[account] or not Inventory(source) then return end

    local count = Inventory.GetItemCount(source, account)

    if changeType == 'add' then
        count += amount
    elseif changeType == 'remove' then
        count -= amount
    else
        count = amount
    end

    Inventory.SetItem(source, account, math.max(count, 0))
end)

-- Players who were already loaded when ox_inventory (re)started.
CreateThread(function()
    for _, player in pairs(Ascend.Functions.GetQBPlayers()) do
        setupPlayer(player.PlayerData)
    end
end)

function server.UseItem(source, itemName, data)
    local usable = Ascend.Functions.CanUseItem(itemName)

    if not usable then return end

    return usable.func(source, toAscendItem(data))
end

---@diagnostic disable-next-line: duplicate-set-field
function server.setPlayerData(player)
    return {
        source = player.source,
        name = ('%s %s'):format(player.charinfo.firstname, player.charinfo.lastname),
        groups = {
            [player.job.name] = player.job.grade.level,
            [player.gang.name] = player.gang.grade.level,
        },
        sex = player.charinfo.gender,
        dateofbirth = player.charinfo.birthdate,
        job = player.job.name,
        gang = player.gang.name,
    }
end

---@diagnostic disable-next-line: duplicate-set-field
function server.syncInventory(inv)
    local accounts = Inventory.GetAccountItemCounts(inv)

    if not accounts then return end

    local player = Ascend.Functions.GetPlayer(inv.id)

    if not player then return end

    player.Functions.SetPlayerData('items', inv.items)

    for account, amount in pairs(accounts) do
        local moneyType = getMoneyType(account)
        local balance = player.Functions.GetMoney(moneyType)

        if balance and balance ~= amount then
            player.Functions.SetMoney(moneyType, amount, ('Sync %s with inventory'):format(moneyType))
        end
    end
end

---@diagnostic disable-next-line: duplicate-set-field
function server.hasLicense(inv, license)
    local player = Ascend.Functions.GetPlayer(inv.id)

    return player and player.PlayerData.metadata.licences[license]
end

---@diagnostic disable-next-line: duplicate-set-field
function server.buyLicense(inv, license)
    local player = Ascend.Functions.GetPlayer(inv.id)

    if not player then return end

    local licences = player.PlayerData.metadata.licences

    if licences[license.name] then
        return false, 'already_have'
    elseif Inventory.GetItemCount(inv, 'money') < license.price then
        return false, 'can_not_afford'
    end

    Inventory.RemoveItem(inv, 'money', license.price)
    licences[license.name] = true
    player.Functions.SetMetaData('licences', licences)

    return true, 'have_purchased'
end

---@diagnostic disable-next-line: duplicate-set-field
function server.isPlayerBoss(playerId, group)
    local player = Ascend.Functions.GetPlayer(playerId)

    if not player then return false end

    local job, gang = player.PlayerData.job, player.PlayerData.gang

    return job.name == group and job.isboss or gang.name == group and gang.isboss or false
end

---Converts an inventory saved by ascend-inventory (QBCore format) to ox_inventory's format when the player loads.
---```
---Old: [{"name": "cola", "amount": 1, "info": {}, "slot": 1}]
---New: [{"name": "cola", "count": 1, "metadata": {}, "slot": 1}]
---```
---@diagnostic disable-next-line: duplicate-set-field
function server.convertInventory(playerId, items)
    if type(items) ~= 'table' then return end

    local player = Ascend.Functions.GetPlayer(playerId)

    if player then
        local saved = {}

        for _, data in pairs(items) do
            if type(data) == 'table' then saved[data.name] = true end
        end

        for account in pairs(server.accounts) do
            local balance = player.Functions.GetMoney(getMoneyType(account))

            if not saved[account] and balance and balance > 0 then
                items[#items + 1] = { name = account, amount = balance }
            end
        end
    end

    local converted, totalWeight, slot = {}, 0, 0

    for _, data in pairs(items) do
        local item = type(data) == 'table' and type(data.name) == 'string' and Items(data.name)

        if item then
            local metadata, count = Items.Metadata(playerId, item, data.info or data.metadata, data.amount or data.count or 1)
            local weight = Inventory.SlotWeight(item, { count = count, metadata = metadata })

            totalWeight += weight
            slot += 1
            converted[slot] = {
                name = item.name,
                label = item.label,
                weight = weight,
                slot = slot,
                count = count,
                description = item.description,
                metadata = metadata,
                stack = item.stack,
                close = item.close,
            }
        end
    end

    return converted, totalWeight
end

---Answers calls to exports['ascend-inventory'] for resources not yet moved to ox_inventory's own exports.
---@param exportName string
---@param func? function leave out for an export ox_inventory can't support
local function export(exportName, func)
    AddEventHandler(('__cfx_export_ascend-inventory_%s'):format(exportName), function(setCB)
        setCB(func or function()
            error(("exports['ascend-inventory']:%s is not supported by ox_inventory"):format(exportName))
        end)
    end)
end

export('LoadInventory', function(playerId)
    if Inventory(playerId) then return end

    local player = Ascend.Functions.GetPlayer(playerId)

    if not player then return end

    setupPlayer(player.PlayerData)

    return Inventory(playerId).items
end)

export('SaveInventory', function(playerId)
    if type(playerId) ~= 'number' then
        TypeError('playerId', 'number', type(playerId))
    end

    Inventory.Save(playerId)
end)

export('AddItem', function(invId, itemName, amount, slot, metadata)
    return Inventory.AddItem(invId, itemName, amount, metadata or nil, slot or nil) and true or false
end)

export('RemoveItem', function(invId, itemName, amount, slot)
    return Inventory.RemoveItem(invId, itemName, amount, nil, slot or nil) and true or false
end)

export('GetItemBySlot', function(playerId, slotId)
    return toAscendItem(Inventory.GetSlot(playerId, slotId))
end)

export('GetItemByName', function(playerId, itemName)
    return toAscendItem(Inventory.GetSlotWithItem(playerId, itemName))
end)

export('GetItemsByName', function(playerId, itemName)
    return toAscendItems(Inventory.GetSlotsWithItem(playerId, itemName) or {})
end)

export('HasItem', function(source, items, amount)
    return Ascend.Functions.HasItem(source, items, amount)
end)

export('CanAddItem', function(playerId, itemName, amount)
    return (Inventory.CanCarryAmount(playerId, itemName) or 0) >= amount
end)

export('ClearInventory', function(playerId, filter)
    Inventory.Clear(playerId, filter)
end)

export('CloseInventory', function(playerId, inventoryId)
    local playerInventory = Inventory(playerId)

    if not playerInventory then return end

    local inventory = Inventory(playerInventory.open)

    if inventory and (inventoryId == inventory.id or not inventoryId) then
        playerInventory:closeInventory()
    end
end)

export('OpenInventoryById', function(playerId, targetId)
    server.forceOpenInventory(playerId, 'player', targetId)
end)

-- Opens inventories ox_inventory already knows. A stash must be registered first with
-- exports.ox_inventory:RegisterStash, which the calling resource has to do itself.
export('OpenInventory', function(playerId, invId)
    local inventory = Inventory(invId)

    if not inventory then
        return lib.print.warn(("%s tried to open '%s', which is not registered with ox_inventory"):format(
            GetInvokingResource(), invId))
    end

    server.forceOpenInventory(playerId, inventory.type, inventory.id)
end)

export('CreateInventory')
export('CreateShop')
export('OpenShop')
export('SetInventory')
export('SetItemData')
export('UseItem')
