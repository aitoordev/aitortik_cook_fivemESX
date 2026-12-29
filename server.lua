local pending = {} -- [src] = { recipe = 'id', startedAt = os.time() }

-- ========= Puente de inventario =========
local Inv = {}

if Config.Inventory == 'ox' or Config.Inventory == 'ox_inventory' then
    function Inv.count(src, item) return exports.ox_inventory:GetItemCount(src, item) or 0 end
    function Inv.remove(src, item, n) return exports.ox_inventory:RemoveItem(src, item, n) end
    function Inv.canCarry(src, item, n) return exports.ox_inventory:CanCarryItem(src, item, n) end
    function Inv.add(src, item, n) return exports.ox_inventory:AddItem(src, item, n) end

elseif Config.Inventory == 'esx' then
    local ESX = exports['es_extended']:getSharedObject()
    function Inv.count(src, item)
        local p = ESX.GetPlayerFromId(src)
        local i = p and p.getInventoryItem(item)
        return i and i.count or 0
    end
    function Inv.remove(src, item, n) ESX.GetPlayerFromId(src).removeInventoryItem(item, n) return true end
    function Inv.canCarry(src, item, n) return ESX.GetPlayerFromId(src).canCarryItem(item, n) end
    function Inv.add(src, item, n) ESX.GetPlayerFromId(src).addInventoryItem(item, n) return true end

elseif Config.Inventory == 'qb' then
    local QBCore = exports['qb-core']:GetCoreObject()
    function Inv.count(src, item)
        local p = QBCore.Functions.GetPlayer(src)
        local i = p and p.Functions.GetItemByName(item)
        return i and i.amount or 0
    end
    function Inv.remove(src, item, n) return QBCore.Functions.GetPlayer(src).Functions.RemoveItem(item, n) end
    function Inv.canCarry(src, item, n) return true end
    function Inv.add(src, item, n) return QBCore.Functions.GetPlayer(src).Functions.AddItem(item, n) end
end

-- ========= Estaciones (se guardan en stations.json) =========
local RES = GetCurrentResourceName()
local FILE = 'stations.json'
local stations = {}

local function round(n)
    return math.floor(n * 10000 + 0.5) / 10000
end

local function num(v)
    v = tonumber(v)
    if v and v == v and math.abs(v) < 100000 then return v end
    return nil
end

-- Punto relativo a una posición y un heading (x = derecha, y = delante, z = arriba)
local function rel(c, heading, off)
    local h = math.rad(heading or 0.0)
    return {
        x = c.x + math.cos(h) * off.x - math.sin(h) * off.y,
        y = c.y + math.sin(h) * off.x + math.cos(h) * off.y,
        z = c.z + off.z,
    }
end

local function defaultFryer(grillCoords, heading)
    local p = rel(grillCoords, heading, Config.Fryer.offset)
    return {
        coords = { x = round(p.x), y = round(p.y), z = round(p.z) },
        heading = (heading or 0.0) + (Config.Fryer.headingOffset or 0.0),
        model = true,
        enabled = true,
    }
end

local function save()
    SaveResourceFile(RES, FILE, json.encode(stations, { indent = true }), -1)
end

local function loadStations()
    local raw = LoadResourceFile(RES, FILE)
    if raw and raw ~= '' then
        local ok, data = pcall(json.decode, raw)
        if ok and type(data) == 'table' then
            stations = data
            return
        end
    end

    -- Primera vez: creamos las estaciones a partir de Config.Stations
    for i, s in ipairs(Config.Stations) do
        local c = { x = s.coords.x, y = s.coords.y, z = s.coords.z }
        stations[i] = {
            id = i,
            label = ('Cocina %d'):format(i),
            grill = { coords = c, heading = s.heading or 0.0, model = true, enabled = true },
            fryer = defaultFryer(c, s.heading or 0.0),
        }
    end
    save()
end

local function findStation(id)
    for i, s in ipairs(stations) do
        if s.id == id then return s, i end
    end
end

local function nextId()
    local max = 0
    for _, s in ipairs(stations) do
        if s.id > max then max = s.id end
    end
    return max + 1
end

local function broadcast()
    TriggerClientEvent('cocina:syncStations', -1, stations)
end

loadStations()

lib.callback.register('cocina:getStations', function()
    return stations
end)

-- ========= Comando /cocinamenu =========
lib.addCommand('cocinamenu', {
    help = 'Configurar las estaciones de cocina (parrilla y freidora)',
    restricted = Config.AdminAce,
}, function(source)
    TriggerClientEvent('cocina:openAdmin', source)
end)

local function isAdmin(src)
    return IsPlayerAceAllowed(src, 'command.cocinamenu')
end

-- Acciones de administración. Devuelve: ok, estaciones, (id nuevo)
lib.callback.register('cocina:admin', function(src, action, data)
    if not isAdmin(src) then return false, 'No tienes permiso.' end
    data = type(data) == 'table' and data or {}

    if action == 'create' then
        local x, y, z, h = num(data.x), num(data.y), num(data.z), num(data.heading)
        if not (x and y and z and h) then return false, 'Coordenadas inválidas.' end
        local id = nextId()
        local c = { x = round(x), y = round(y), z = round(z) }
        local label = type(data.label) == 'string' and data.label:sub(1, 40) or ''
        if label == '' then label = ('Cocina %d'):format(id) end
        stations[#stations + 1] = {
            id = id,
            label = label,
            grill = { coords = c, heading = h, model = true, enabled = true },
            fryer = defaultFryer(c, h),
        }
        save() broadcast()
        return true, stations, id
    end

    local station, index = findStation(tonumber(data.id))
    if not station then return false, 'La estación no existe.' end

    if action == 'setPoint' then
        local point = (data.kind == 'grill' or data.kind == 'fryer') and station[data.kind]
        local x, y, z, h = num(data.x), num(data.y), num(data.z), num(data.heading)
        if not point or not (x and y and z and h) then return false, 'Datos inválidos.' end
        point.coords = { x = round(x), y = round(y), z = round(z) }
        point.heading = h

    elseif action == 'toggle' then
        local point = (data.kind == 'grill' or data.kind == 'fryer') and station[data.kind]
        if not point or (data.field ~= 'model' and data.field ~= 'enabled') then return false, 'Datos inválidos.' end
        point[data.field] = not point[data.field]

    elseif action == 'rename' then
        local label = type(data.label) == 'string' and data.label:sub(1, 40) or ''
        if label == '' then return false, 'Nombre inválido.' end
        station.label = label

    elseif action == 'delete' then
        table.remove(stations, index)

    else
        return false, 'Acción desconocida.'
    end

    save() broadcast()
    return true, stations
end)

-- ========= Lógica de cocinado =========

-- Cuántas unidades produce una tanda (hamburguesas en la bandeja, o 1 tanda de la freidora)
local function batchOf(recipe)
    return recipe.batch or recipe.burgers or 1
end

local function hasIngredients(src, recipe)
    for item, amount in pairs(recipe.ingredients) do
        if Inv.count(src, item) < amount then
            return false
        end
    end
    return true
end

local function refund(src, recipe)
    for item, amount in pairs(recipe.ingredients) do
        Inv.add(src, item, amount)
    end
end

-- Segundos mínimos que tiene que durar el minijuego (anti-trampas básico)
local function minSeconds(recipe)
    if recipe.minTime then return recipe.minTime end
    local flipFrom = (recipe.flipFrom or 55) / 100
    return math.floor((recipe.sideTime or 6000) * 2 * flipFrom / 1000) - 1
end

-- El cliente pide empezar a cocinar: validamos y quitamos ingredientes
lib.callback.register('cocina:start', function(src, recipeId)
    local recipe = Config.Recipes[recipeId]
    if not recipe then return false, 'Receta inválida.' end
    if pending[src] then return false, 'Ya estás cocinando.' end

    if not hasIngredients(src, recipe) then
        return false, 'Te faltan ingredientes.'
    end

    -- Quitamos primero los ingredientes para que cuenten como espacio libre
    for item, amount in pairs(recipe.ingredients) do
        Inv.remove(src, item, amount)
    end

    -- Comprobamos que cabe TODA la tanda
    local total = recipe.result.amount * batchOf(recipe)
    if not Inv.canCarry(src, recipe.result.item, total) then
        refund(src, recipe)
        return false, 'No tienes espacio en el inventario.'
    end

    pending[src] = { recipe = recipeId, startedAt = os.time() }
    return true
end)

-- El cliente termina el minijuego e indica cuántas unidades salieron bien
lib.callback.register('cocina:finish', function(src, cooked)
    local job = pending[src]
    if not job then return false end
    pending[src] = nil

    local recipe = Config.Recipes[job.recipe]
    if not recipe then return false end

    cooked = math.floor(tonumber(cooked) or 0)
    cooked = math.max(0, math.min(cooked, batchOf(recipe)))

    if cooked > 0 then
        if os.time() - job.startedAt < minSeconds(recipe) then
            return false, 0
        end

        Inv.add(src, recipe.result.item, recipe.result.amount * cooked)
        return true, cooked
    end

    -- Nada salió bien: devolvemos ingredientes si así está configurado
    if not Config.LoseIngredientsOnFail then
        refund(src, recipe)
    end
    return false, 0
end)

AddEventHandler('playerDropped', function()
    pending[source] = nil
end)