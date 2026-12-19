-- ox_inventory bridge for ascend-base, a framework derived from QBCore.
-- Based on ox_inventory's qb bridge (removed after v2.41.0) and its qbx bridge.

local Ascend = exports['ascend-base']:GetCoreObject()
local Weapon = require 'modules.weapon.client'

---Moves the player's ox_inventory group from their old job or gang to the new one.
---@param groupType 'job' | 'gang'
---@param group { name: string, grade: { level: number } }
local function updateGroup(groupType, group)
    if not PlayerData.loaded then return end

    local groups = PlayerData.groups
    local oldGroup = PlayerData[groupType]

    if oldGroup == group.name and groups[group.name] == group.grade.level then return end

    if oldGroup then groups[oldGroup] = nil end

    PlayerData[groupType] = group.name
    groups[group.name] = group.grade.level
    client.setPlayerData('groups', groups)
end

---@param metadata table ascend PlayerData.metadata
local function updateMetadata(metadata)
    local dead = metadata.isdead or metadata.inlaststand or false

    if dead ~= PlayerData.dead then
        PlayerData.dead = dead
        OnPlayerData('dead', dead)
    end

    local cuffed = metadata.ishandcuffed or false

    if cuffed ~= (PlayerData.cuffed or false) then
        PlayerData.cuffed = cuffed
        LocalPlayer.state:set('invBusy', cuffed, false)

        if cuffed then Weapon.Disarm() end
    end
end

RegisterNetEvent('Ascend:Client:OnPlayerUnload', client.onLogout)

-- ascend-base triggers these after it updates its own PlayerData.
AddEventHandler('Ascend:Client:OnJobUpdate', function(job)
    updateGroup('job', job)
end)

AddEventHandler('Ascend:Client:OnGangUpdate', function(gang)
    updateGroup('gang', gang)
end)

RegisterNetEvent('Ascend:Client:OnPlayerUpdated', function(key, value)
    if source == '' or not PlayerData.loaded then return end

    if key == 'all' then
        updateMetadata(value.metadata)
    elseif key == 'metadata' then
        updateMetadata(value)
    end
end)

-- Ascend resources still set the QBCore state bag name.
AddStateBagChangeHandler('inv_busy', ('player:%s'):format(cache.serverId), function(_, _, value)
    LocalPlayer.state:set('invBusy', value, false)
end)

---@diagnostic disable-next-line: duplicate-set-field
function client.setPlayerStatus(values)
    local metadata = Ascend.Functions.GetPlayerData().metadata

    for name, value in pairs(values) do
        -- ESX-style values run from -1000000 to 1000000
        if value > 100 or value < -100 then
            value = value * 0.0001
        end

        if name == 'hunger' then
            TriggerServerEvent('consumables:server:addHunger', metadata.hunger + value)
        elseif name == 'thirst' then
            TriggerServerEvent('consumables:server:addThirst', metadata.thirst + value)
        elseif name == 'stress' then
            if value > 0 then
                TriggerServerEvent('hud:server:GainStress', value)
            else
                TriggerServerEvent('hud:server:RelieveStress', -value)
            end
        end
    end
end

-- Answers exports['ascend-inventory']:HasItem for client scripts not yet moved to ox_inventory.
AddEventHandler('__cfx_export_ascend-inventory_HasItem', function(setCB)
    setCB(function(items, amount)
        return Ascend.Functions.HasItem(items, amount)
    end)
end)
