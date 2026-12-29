local cooking = false
local stations = {} -- lista que manda el servidor (ver stations.json)
local runtime = {}  -- [stationId] = { grill = entity, fryer = entity, zones = {}, points = {}, fryerZone = id }

local function notify(description, ntype)
    lib.notify({ title = 'Cocina', description = description, type = ntype or 'inform' })
end

local function findStation(id)
    for _, s in ipairs(stations) do
        if s.id == id then return s end
    end
end

-- ========= Geometría relativa a un punto + heading (x = derecha, y = delante, z = arriba) =========
local function rel(pos, heading, off)
    local h = math.rad(heading or 0.0)
    return vec3(
        pos.x + math.cos(h) * off.x - math.sin(h) * off.y,
        pos.y + math.sin(h) * off.x + math.cos(h) * off.y,
        pos.z + off.z
    )
end

local function localX(pos, heading, world)
    local h = math.rad(heading or 0.0)
    local dx, dy = world.x - pos.x, world.y - pos.y
    return dx * math.cos(h) + dy * math.sin(h)
end

-- Posición y heading de un punto: del prop si existe, de las coordenadas guardadas si no
local function anchorOf(point, entity)
    if entity and DoesEntityExist(entity) then
        return GetEntityCoords(entity), GetEntityHeading(entity)
    end
    local c = point.coords
    return vec3(c.x, c.y, c.z), point.heading or 0.0
end

-- ========= Utilidades de dibujado =========
local function drawText2D(x, y, text, scale, r, g, b)
    SetTextScale(0.0, scale or 0.4)
    SetTextFont(4)
    SetTextProportional(true)
    SetTextColour(r or 255, g or 255, b or 255, 235)
    SetTextOutline()
    SetTextCentre(true)
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayText(x, y)
end

local function drawText3D(coords, text, scale, r, g, b)
    local onScreen, sx, sy = GetScreenCoordFromWorldCoord(coords.x, coords.y, coords.z)
    if onScreen then drawText2D(sx, sy, text, scale, r, g, b) end
end

local function drawZone(pos, scale, r, g, b, a)
    DrawMarker(1, pos.x, pos.y, pos.z - 0.015, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
        scale, scale, 0.01, r, g, b, a, false, false, 2, false, nil, nil, false)
end

local function drawGauge(coords, p, flipFrom, warnAt, label)
    local onScreen, sx, sy = GetScreenCoordFromWorldCoord(coords.x, coords.y, coords.z)
    if not onScreen then return end

    local w, h = 0.08, 0.012
    DrawRect(sx, sy, w + 0.004, h + 0.006, 0, 0, 0, 190)

    local function seg(a, b, r, g, bl)
        DrawRect(sx - w / 2 + w * (a + b) / 2, sy, w * (b - a), h, r, g, bl, 230)
    end
    seg(0.0, flipFrom, 68, 86, 106)    -- aún cruda
    seg(flipFrom, warnAt, 63, 191, 95) -- zona buena
    seg(warnAt, 1.0, 217, 70, 44)      -- a punto de quemarse

    DrawRect(sx - w / 2 + w * p, sy, 0.003, h + 0.012, 255, 255, 255, 255)
    drawText2D(sx, sy - 0.03, label, 0.3)
end

-- ========= Ratón -> mundo =========
local function rotToDir(rot)
    local z = math.rad(rot.z)
    local x = math.rad(rot.x)
    local c = math.abs(math.cos(x))
    return vec3(-math.sin(z) * c, math.cos(z) * c, math.sin(x))
end

-- Rayo que sale de la cámara por la posición actual del cursor
local function cursorRay(cam)
    local nx = GetDisabledControlNormal(0, 239)
    local ny = GetDisabledControlNormal(0, 240)
    local origin = GetCamCoord(cam)
    local rot = GetCamRot(cam, 2)
    local fwd = rotToDir(rot)
    local rz = math.rad(rot.z)
    local right = vec3(math.cos(rz), math.sin(rz), 0.0)
    local up = vec3(
        right.y * fwd.z - right.z * fwd.y,
        right.z * fwd.x - right.x * fwd.z,
        right.x * fwd.y - right.y * fwd.x
    )
    local tanH = math.tan(math.rad(GetCamFov(cam)) / 2.0)
    local aspect = GetAspectRatio(false)
    local dir = fwd + right * ((nx - 0.5) * 2.0 * tanH * aspect) + up * ((0.5 - ny) * 2.0 * tanH)
    return origin, dir
end

local function hitAtZ(origin, dir, z)
    if dir.z > -0.0001 then return nil end
    local t = (z - origin.z) / dir.z
    if t < 0.0 then return nil end
    return origin + dir * t
end

local function dist2D(a, b)
    return #(vec3(a.x, a.y, 0.0) - vec3(b.x, b.y, 0.0))
end

local function clamp(v, a, b)
    return math.max(a, math.min(b, v))
end

-- ========= El minijuego de la parrilla (todo en 3D) =========
-- pos / heading = punto de la parrilla. Devuelve cuántas hamburguesas han llegado bien al plato
local function play(recipe, pos, heading, cam)
    local cfg = Config.Grill
    local flipFrom = recipe.flipFrom / 100
    local warnAt = flipFrom + (1 - flipFrom) * 0.55
    local sideTime = recipe.sideTime
    local total = recipe.burgers or 1
    local radius = cfg.burgerRadius
    local pickR = cfg.pickRadius

    local function W(off)
        return rel(pos, heading, vec3(cfg.top.x + off.x, cfg.top.y + off.y, cfg.top.z + off.z))
    end
    local function lx(world)
        return localX(pos, heading, world)
    end

    local planeZ = W(vec3(0.0, 0.0, 0.0)).z
    local holdZ = planeZ + 0.10

    lib.requestModel(cfg.burgerProp)
    local hasSpatula = pcall(lib.requestModel, cfg.spatulaProp)

    local function newObj(model, p)
        local o = CreateObject(model, p.x, p.y, p.z, false, false, false)
        SetEntityCollision(o, false, false)
        FreezeEntityPosition(o, true)
        SetEntityHeading(o, heading)
        return o
    end

    local function setPos(b, p, pitch, roll)
        b.pos = p
        SetEntityCoordsNoOffset(b.obj, p.x, p.y, p.z + cfg.burgerLift, false, false, false)
        SetEntityRotation(b.obj, pitch or b.pitch, roll or 0.0, heading, 2, true)
    end

    -- Bandeja (izquierda)
    local trayBurgers = {}
    for i = 1, total do
        local p = W(cfg.trayOffset + vec3(0.0, (i - (total + 1) / 2) * 0.13, 0.0))
        local b = { home = p, side = 1, p = 0.0, topP = 0.0, pitch = 0.0, flipping = false }
        b.obj = newObj(cfg.burgerProp, p)
        setPos(b, p)
        trayBurgers[#trayBurgers + 1] = b
    end

    -- Huecos de la parrilla
    local slots = {}
    for i, off in ipairs(cfg.slotOffsets) do
        slots[i] = { pos = W(off), burger = nil }
    end

    local platePos = W(cfg.plateOffset)
    local trayPos = W(cfg.trayOffset)
    local platedList = {}

    -- Espátula (sigue al cursor)
    local spatula
    if hasSpatula then
        spatula = newObj(cfg.spatulaProp, platePos)
    end

    local plated, burnt = 0, 0
    local held, gesture = nil, nil
    local finishAt = nil
    local bannerText = ''
    local pops = {}

    local function addPop(p, text, r, g, b)
        pops[#pops + 1] = { pos = p, text = text, r = r, g = g, b = b, born = GetGameTimer() }
    end

    local function returnHome(b)
        local home = b.slot and b.slot.pos or b.home
        setPos(b, home)
    end

    local function checkEnd()
        if finishAt then return end
        if plated + burnt >= total then
            if plated == total then bannerText = '¡Perfecto!'
            elseif plated > 0 then bannerText = ('¡Has cocinado %d!'):format(plated)
            else bannerText = 'Todo quemado...' end
            finishAt = GetGameTimer() + 1600
        end
    end

    local function burn(s)
        local b = s.burger
        DeleteEntity(b.obj)
        s.burger = nil
        if held and held.b == b then held = nil end
        if gesture and gesture.b == b then gesture = nil end
        addPop(s.pos + vec3(0.0, 0.0, 0.12), '¡Se ha quemado!', 255, 90, 74)
        burnt = burnt + 1
        checkEnd()
    end

    local function attemptFlip(b)
        if b.flipping then return end
        local at = b.slot.pos + vec3(0.0, 0.0, 0.12)
        if b.side == 2 then
            addPop(at, b.p >= flipFrom and 'Llévala al plato' or 'Aún le falta', 255, 210, 122)
        elseif b.p < flipFrom then
            addPop(at, 'Aún está cruda', 255, 210, 122)
        else
            b.flipping = true
            b.flipStart = GetGameTimer()
            b.swapped = false
            addPop(at, '¡Vuelta!', 125, 255, 154)
        end
    end

    local function plate(b)
        b.slot.burger = nil
        b.slot = nil
        plated = plated + 1
        local p = platePos + vec3(0.0, 0.0, 0.025 * (plated - 1))
        setPos(b, p, 0.0)
        platedList[#platedList + 1] = b
        addPop(platePos + vec3(0.0, 0.0, 0.15), '¡Perfecta!', 125, 255, 154)
        checkEnd()
    end

    local function place(b, slot)
        for i, tb in ipairs(trayBurgers) do
            if tb == b then table.remove(trayBurgers, i) break end
        end
        b.slot = slot
        slot.burger = b
        b.side, b.p, b.topP, b.pitch = 1, 0.0, 0.0, 0.0
        b.sideStart = GetGameTimer()
        setPos(b, slot.pos)
    end

    while true do
        Wait(0)
        DisableAllControlActions(0)
        SetMouseCursorActiveThisFrame()
        local now = GetGameTimer()

        if IsEntityDead(cache.ped) or
            (not finishAt and (IsDisabledControlJustPressed(0, 177) or IsDisabledControlJustPressed(0, 200))) then
            break
        end
        if finishAt and now >= finishAt then break end

        local origin, dir = cursorRay(cam)
        local planeHit = hitAtZ(origin, dir, planeZ + 0.04)
        local holdHit = hitAtZ(origin, dir, holdZ)

        -- ----- Pulsar: agarrar hamburguesa -----
        if not finishAt and planeHit and IsDisabledControlJustPressed(0, 24) then
            local best, bestD, bestKind
            for _, b in ipairs(trayBurgers) do
                local d = dist2D(planeHit, b.pos)
                if d < pickR and (not bestD or d < bestD) then best, bestD, bestKind = b, d, 'tray' end
            end
            for _, s in ipairs(slots) do
                local b = s.burger
                if b and not b.flipping then
                    local d = dist2D(planeHit, b.pos)
                    if d < pickR and (not bestD or d < bestD) then best, bestD, bestKind = b, d, 'grill' end
                end
            end

            if best then
                if bestKind == 'tray' then
                    held = { kind = 'tray', b = best }
                else
                    -- ¿Agarrada por un lado (volteo) o por el centro (mover al plato)?
                    local dx = lx(planeHit) - lx(best.pos)
                    if math.abs(dx) > radius * 0.45 then
                        gesture = { b = best, dir = dx > 0 and 1 or -1, startX = lx(planeHit) }
                    else
                        held = { kind = 'grill', b = best }
                    end
                end
            end
        end

        -- ----- Gesto de volteo con la espátula -----
        if gesture then
            if IsDisabledControlPressed(0, 24) and planeHit then
                local b = gesture.b
                local g = clamp(((lx(planeHit) - gesture.startX) * -gesture.dir) / (radius * 2.0 * 0.85), 0.0, 1.0)
                SetEntityRotation(b.obj, b.pitch, -gesture.dir * g * 25.0, heading, 2, true)
                if g >= 1.0 then
                    gesture = nil
                    SetEntityRotation(b.obj, b.pitch, 0.0, heading, 2, true)
                    attemptFlip(b)
                end
            else
                SetEntityRotation(gesture.b.obj, gesture.b.pitch, 0.0, heading, 2, true)
                gesture = nil
            end
        end

        -- ----- Arrastrando una hamburguesa -----
        if held then
            if IsDisabledControlPressed(0, 24) and holdHit then
                setPos(held.b, holdHit - vec3(0.0, 0.0, cfg.burgerLift))
            else
                -- Soltar
                local b = held.b
                local drop = holdHit
                if held.kind == 'tray' then
                    local target
                    if drop then
                        for _, s in ipairs(slots) do
                            if not s.burger and dist2D(drop, s.pos) < cfg.dropRadius then target = s break end
                        end
                    end
                    if target then place(b, target) else setPos(b, b.home) end
                else
                    if drop and dist2D(drop, platePos) < cfg.plateRadius then
                        if b.side == 2 and b.p >= flipFrom then
                            plate(b)
                        else
                            addPop(b.slot.pos + vec3(0.0, 0.0, 0.12),
                                b.side == 1 and 'Dale la vuelta primero' or 'Aún está cruda', 255, 210, 122)
                            returnHome(b)
                        end
                    else
                        returnHome(b)
                    end
                end
                held = nil
            end
        end

        -- ----- Cocción -----
        for _, s in ipairs(slots) do
            local b = s.burger
            if b then
                if b.flipping then
                    local f = (now - b.flipStart) / 520.0
                    if f >= 0.5 and not b.swapped then
                        b.topP = b.p
                        b.side = 2
                        b.p = 0.0
                        b.swapped = true
                    end
                    if f >= 1.0 then
                        b.flipping = false
                        b.pitch = 180.0
                        b.sideStart = now
                        setPos(b, s.pos)
                    else
                        local z = math.sin(f * math.pi) * 0.16
                        SetEntityCoordsNoOffset(b.obj, s.pos.x, s.pos.y, s.pos.z + cfg.burgerLift + z, false, false, false)
                        SetEntityRotation(b.obj, 180.0 * f, 0.0, heading, 2, true)
                    end
                else
                    b.p = (now - b.sideStart) / sideTime
                    if b.p >= 1.0 then
                        burn(s)
                    elseif b.p >= warnAt and not (held and held.b == b) then
                        -- Tiembla cuando está a punto de quemarse
                        local j = 0.004
                        SetEntityCoordsNoOffset(b.obj,
                            s.pos.x + (math.random() - 0.5) * j,
                            s.pos.y + (math.random() - 0.5) * j,
                            s.pos.z + cfg.burgerLift, false, false, false)
                    end
                end
            end
        end

        -- ----- Espátula -----
        if spatula and planeHit then
            local sp
            if held then
                sp = (holdHit or planeHit) + vec3(0.0, 0.0, -0.03)
            else
                sp = planeHit
            end
            sp = sp + cfg.spatulaOffset
            SetEntityCoordsNoOffset(spatula, sp.x, sp.y, sp.z, false, false, false)
            SetEntityRotation(spatula, cfg.spatulaRot.x, cfg.spatulaRot.y, heading + cfg.spatulaRot.z, 2, true)
        end

        -- ----- Dibujado: zonas, barras, textos -----
        drawZone(trayPos, 0.42, 70, 120, 200, 70)
        drawText3D(trayPos + vec3(0.0, 0.0, 0.12), 'Bandeja', 0.4)
        drawZone(platePos, 0.34, 240, 240, 245, 80)
        drawText3D(platePos + vec3(0.0, 0.0, 0.12), 'Plato', 0.4)

        for _, s in ipairs(slots) do
            local highlight = held and held.kind == 'tray' and not s.burger and holdHit
                and dist2D(holdHit, s.pos) < cfg.dropRadius
            if highlight then
                drawZone(s.pos, 0.17, 93, 224, 122, 160)
            else
                drawZone(s.pos, 0.17, 255, 120, 30, 70)
            end

            local b = s.burger
            if b then
                local p = b.flipping and 0.0 or math.min(b.p, 1.0)
                drawGauge(s.pos + vec3(0.0, 0.0, 0.17), p, flipFrom, warnAt,
                    b.side == 1 and 'Lado 1 / 2' or 'Lado 2 / 2')
            end
        end

        if held and held.kind == 'grill' and holdHit and dist2D(holdHit, platePos) < cfg.plateRadius then
            drawZone(platePos, 0.34, 93, 224, 122, 140)
        end

        for i = #pops, 1, -1 do
            local pp = pops[i]
            local e = (now - pp.born) / 1600.0
            if e >= 1.0 then
                table.remove(pops, i)
            else
                drawText3D(pp.pos + vec3(0.0, 0.0, e * 0.25), pp.text, 0.55, pp.r, pp.g, pp.b)
            end
        end

        drawText2D(0.5, 0.04, ('%s  ·  Hechas %d/%d  ·  Quemadas %d'):format(recipe.label, plated, total, burnt), 0.5, 255, 210, 122)
        drawText2D(0.5, 0.095, '1. Arrastra una hamburguesa de la bandeja a la parrilla', 0.34)
        drawText2D(0.5, 0.122, '2. Cuando la barra esté en verde, agárrala POR UN LADO y arrástrala hacia dentro para darle la vuelta', 0.34)
        drawText2D(0.5, 0.149, '3. Cuando esté hecha por los dos lados, arrástrala por el centro al plato', 0.34)
        drawText2D(0.5, 0.176, 'Retroceso: cancelar', 0.3, 160, 160, 170)

        if finishAt then
            drawText2D(0.5, 0.42, bannerText, 1.1)
        end
    end

    -- Limpieza
    local function del(o) if o and DoesEntityExist(o) then DeleteEntity(o) end end
    for _, b in ipairs(trayBurgers) do del(b.obj) end
    for _, s in ipairs(slots) do if s.burger then del(s.burger.obj) end end
    for _, b in ipairs(platedList) do del(b.obj) end
    del(spatula)
    SetModelAsNoLongerNeeded(cfg.burgerProp)
    if hasSpatula then SetModelAsNoLongerNeeded(cfg.spatulaProp) end

    return plated
end

local function cook(recipeId, stationId)
    if cooking then return end
    local recipe = Config.Recipes[recipeId]
    local st = findStation(stationId)
    if not recipe or not st or not st.grill.enabled then return end

    local rt = runtime[stationId]
    local pos, heading = anchorOf(st.grill, rt and rt.grill)

    local ok, err = lib.callback.await('cocina:start', false, recipeId)
    if not ok then
        notify(err or 'No se pudo empezar.', 'error')
        return
    end

    cooking = true
    local ped = cache.ped
    local cfg = Config.Grill
    local top = rel(pos, heading, cfg.top)

    -- Jugador: se gira hacia la parrilla y hace la animación de barbacoa
    TaskTurnPedToFaceCoord(ped, top.x, top.y, top.z, 600)
    Wait(600)
    FreezeEntityPosition(ped, true)
    lib.requestAnimDict('amb@prop_human_bbq@male@base')
    TaskPlayAnim(ped, 'amb@prop_human_bbq@male@base', 'base', 4.0, -4.0, -1, 1, 0.0, false, false, false)

    -- Cámara cenital sobre la parrilla
    local camPos = rel(pos, heading, cfg.camera)
    local cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', camPos.x, camPos.y, camPos.z, 0.0, 0.0, 0.0, cfg.camFov, true, 2)
    PointCamAtCoord(cam, top.x, top.y, top.z)
    SetCamActive(cam, true)
    RenderScriptCams(true, true, 800, true, true)
    Wait(900)

    local cooked = play(recipe, pos, heading, cam)

    -- Limpieza de la escena
    RenderScriptCams(false, true, 600, true, true)
    Wait(600)
    DestroyCam(cam, false)
    ClearPedTasks(ped)
    FreezeEntityPosition(ped, false)

    local got, amount = lib.callback.await('cocina:finish', false, cooked)
    if got and amount and amount > 0 then
        notify(('¡Has cocinado %d x %s!'):format(amount, recipe.label), 'success')
    else
        notify('Se ha estropeado toda la comida...', 'error')
    end

    cooking = false
end

-- ========= Minijuego de la freidora =========
local function cookFry(recipeId, stationId)
    if cooking then return end
    local recipe = Config.Recipes[recipeId]
    local st = findStation(stationId)
    if not recipe or not st or not st.fryer.enabled then return end

    local ok, err = lib.callback.await('cocina:start', false, recipeId)
    if not ok then
        notify(err or 'No se pudo empezar.', 'error')
        return
    end

    cooking = true
    local ped = cache.ped
    local fc = st.fryer.coords

    -- El jugador se gira hacia la freidora
    TaskTurnPedToFaceCoord(ped, fc.x, fc.y, fc.z, 600)
    Wait(600)
    FreezeEntityPosition(ped, true)

    -- 1) Bajar las patatas al aceite
    local lowered = lib.progressBar({
        duration = recipe.dipTime or 2500,
        label = 'Sumergiendo las patatas en el aceite...',
        useWhileDead = false,
        canCancel = false,
        disable = { move = true, car = true, combat = true },
        anim = { dict = 'amb@prop_human_bbq@male@base', clip = 'base', flag = 1 },
    })

    -- 2) Teclas de ox_lib: una por cada dificultad de la receta
    local success = false
    if lowered then
        success = lib.skillCheck(recipe.skill, recipe.keys or { 'w', 'a', 's', 'd' })
    end

    ClearPedTasks(ped)
    FreezeEntityPosition(ped, false)

    local got, amount = lib.callback.await('cocina:finish', false, success and 1 or 0)
    if success and got and amount and amount > 0 then
        notify(('¡Has hecho %d x %s!'):format(amount, recipe.label), 'success')
    else
        notify('Se han quemado las patatas...', 'error')
    end

    cooking = false
end

-- kind = 'grill' o 'fryer': solo muestra las recetas de esa estación
local function openMenu(stationId, kind)
    local options = {}
    for id, recipe in pairs(Config.Recipes) do
        if (recipe.station or 'grill') == kind then
            options[#options + 1] = {
                title = recipe.label,
                description = recipe.description,
                icon = recipe.icon,
                onSelect = function()
                    CreateThread(function()
                        if kind == 'fryer' then
                            cookFry(id, stationId)
                        else
                            cook(id, stationId)
                        end
                    end)
                end,
            }
        end
    end

    lib.registerContext({
        id = 'cocina_menu',
        title = 'Cocina',
        options = options,
    })
    lib.showContext('cocina_menu')
end

-- ========= Props y zonas de interacción (se reconstruyen cuando cambian las estaciones) =========
local function fryerOptions(stationId)
    return {
        {
            name = ('cocina_fryer_%d'):format(stationId),
            label = Config.Fryer.label,
            icon = Config.Fryer.icon,
            distance = 2.0,
            onSelect = function() openMenu(stationId, 'fryer') end,
        },
    }
end

local function spawnGrillProp(st, rt)
    if rt.grill then return end
    local c = st.grill.coords
    lib.requestModel(Config.Grill.model)
    local obj = CreateObjectNoOffset(Config.Grill.model, c.x, c.y, c.z, false, false, false)
    SetEntityHeading(obj, st.grill.heading or 0.0)
    PlaceObjectOnGroundProperly(obj)
    FreezeEntityPosition(obj, true)
    rt.grill = obj
end

local function removeGrillProp(rt)
    if rt.grill and DoesEntityExist(rt.grill) then
        DeleteEntity(rt.grill)
    end
    rt.grill = nil
end

local function spawnFryerProp(st, rt)
    if rt.fryer or rt.fryerZone then return end
    local c = st.fryer.coords
    if pcall(lib.requestModel, Config.Fryer.model) then
        local f = CreateObjectNoOffset(Config.Fryer.model, c.x, c.y, c.z, false, false, false)
        SetEntityHeading(f, st.fryer.heading or 0.0)
        PlaceObjectOnGroundProperly(f)
        FreezeEntityPosition(f, true)
        rt.fryer = f
        -- El target va pegado al prop, da igual lo alto que sea
        exports.ox_target:addLocalEntity(f, fryerOptions(st.id))
    else
        -- El prop no carga: zona a nivel del suelo para poder apuntar donde estaría
        rt.fryerZone = exports.ox_target:addSphereZone({
            coords = vec3(c.x, c.y, c.z + (Config.Fryer.zoneZ or 0.3)),
            radius = Config.Fryer.radius,
            debug = false,
            options = fryerOptions(st.id),
        })
    end
end

local function removeFryerProp(rt)
    if rt.fryerZone then
        exports.ox_target:removeZone(rt.fryerZone)
        rt.fryerZone = nil
    end
    if rt.fryer then
        if DoesEntityExist(rt.fryer) then
            exports.ox_target:removeLocalEntity(rt.fryer)
            DeleteEntity(rt.fryer)
        end
        rt.fryer = nil
    end
end

local function clearStation(id)
    local rt = runtime[id]
    if not rt then return end
    for _, z in ipairs(rt.zones) do exports.ox_target:removeZone(z) end
    for _, p in ipairs(rt.points) do p:remove() end
    removeGrillProp(rt)
    removeFryerProp(rt)
    runtime[id] = nil
end

local function buildStation(st)
    local rt = { zones = {}, points = {} }
    runtime[st.id] = rt
    local G, F = Config.Grill, Config.Fryer

    -- Parrilla
    if st.grill and st.grill.enabled then
        local c = st.grill.coords
        rt.zones[#rt.zones + 1] = exports.ox_target:addSphereZone({
            coords = vec3(c.x, c.y, c.z + G.top.z),
            radius = G.radius or 1.2,
            debug = false,
            options = {
                {
                    name = ('cocina_grill_%d'):format(st.id),
                    label = G.label or 'Cocinar',
                    icon = G.icon or 'fa-solid fa-fire-burner',
                    distance = 2.0,
                    onSelect = function() openMenu(st.id, 'grill') end,
                },
            },
        })

        if st.grill.model then
            -- El prop solo existe cuando el jugador está cerca
            rt.points[#rt.points + 1] = lib.points.new({
                coords = vec3(c.x, c.y, c.z),
                distance = 60.0,
                onEnter = function() spawnGrillProp(st, rt) end,
                onExit = function() removeGrillProp(rt) end,
            })
        end
    end

    -- Freidora
    if st.fryer and st.fryer.enabled then
        local c = st.fryer.coords
        if st.fryer.model then
            rt.points[#rt.points + 1] = lib.points.new({
                coords = vec3(c.x, c.y, c.z),
                distance = 60.0,
                onEnter = function() spawnFryerProp(st, rt) end,
                onExit = function() removeFryerProp(rt) end,
            })
        else
            -- Sin modelo 3D: solo la zona para apuntar a tu freidora real
            rt.zones[#rt.zones + 1] = exports.ox_target:addSphereZone({
                coords = vec3(c.x, c.y, c.z + (F.surfaceZ or 0.9)),
                radius = F.radius,
                debug = false,
                options = fryerOptions(st.id),
            })
        end
    end
end

local function rebuild()
    for id in pairs(runtime) do clearStation(id) end
    for _, st in ipairs(stations) do buildStation(st) end
end

local function applyStations(new)
    new = new or {}
    if json.encode(new) == json.encode(stations) then return end
    stations = new
    rebuild()
end

RegisterNetEvent('cocina:syncStations', function(new)
    applyStations(new)
end)

CreateThread(function()
    applyStations(lib.callback.await('cocina:getStations', false))
end)

-- ========= Menú de administración (/cocinamenu) =========
local openAdminMenu, openStationMenu, openPointMenu

-- Llama al servidor. Devuelve ok y, si hace falta, el id nuevo
local function adminCall(action, data)
    local ok, result, extra = lib.callback.await('cocina:admin', false, action, data)
    if not ok then
        notify(type(result) == 'string' and result or 'No se pudo hacer el cambio.', 'error')
        return false
    end
    applyStations(result)
    return true, extra
end

-- Posición actual: a los pies del jugador (suelo) y hacia donde mira
local function currentPoint()
    local c = GetEntityCoords(cache.ped)
    return c.x, c.y, c.z - 1.0, GetEntityHeading(cache.ped)
end

local function pointSummary(point, name)
    local c = point.coords
    return ('%s: %s · Modelo 3D: %s\n%.2f, %.2f, %.2f'):format(
        name,
        point.enabled and 'Activada' or 'Desactivada',
        point.model and 'Sí' or 'No',
        c.x, c.y, c.z)
end

openPointMenu = function(stationId, kind)
    local st = findStation(stationId)
    if not st then return openAdminMenu() end
    local point = st[kind]
    local name = kind == 'grill' and 'Parrilla' or 'Freidora'

    lib.registerContext({
        id = 'cocina_admin_point',
        title = ('%s · %s'):format(st.label, name),
        options = {
            {
                title = 'Usar mi posición actual',
                description = 'El punto se coloca donde estás ahora, mirando hacia donde miras',
                icon = 'location-crosshairs',
                onSelect = function()
                    local x, y, z, h = currentPoint()
                    if adminCall('setPoint', { id = stationId, kind = kind, x = x, y = y, z = z, heading = h }) then
                        notify(('%s movida a tu posición.'):format(name), 'success')
                    end
                    openPointMenu(stationId, kind)
                end,
            },
            {
                title = 'Editar coordenadas a mano',
                description = ('Ahora: %.2f, %.2f, %.2f · rumbo %.0f'):format(
                    point.coords.x, point.coords.y, point.coords.z, point.heading or 0.0),
                icon = 'pen',
                onSelect = function()
                    local c = point.coords
                    local input = lib.inputDialog(('%s · coordenadas'):format(name), {
                        { type = 'number', label = 'X', default = c.x, precision = 4, required = true },
                        { type = 'number', label = 'Y', default = c.y, precision = 4, required = true },
                        { type = 'number', label = 'Z (suelo)', default = c.z, precision = 4, required = true },
                        { type = 'number', label = 'Rumbo (heading)', default = point.heading or 0.0, precision = 2, required = true },
                    })
                    if input then
                        adminCall('setPoint', { id = stationId, kind = kind, x = input[1], y = input[2], z = input[3], heading = input[4] })
                    end
                    openPointMenu(stationId, kind)
                end,
            },
            {
                title = ('Modelo 3D: %s'):format(point.model and 'Sí' or 'No'),
                description = 'Pulsa para cambiar. Sin modelo solo queda el punto de interacción (útil si ya tienes uno en tu mapa)',
                icon = 'cube',
                onSelect = function()
                    adminCall('toggle', { id = stationId, kind = kind, field = 'model' })
                    openPointMenu(stationId, kind)
                end,
            },
            {
                title = ('Activada: %s'):format(point.enabled and 'Sí' or 'No'),
                description = 'Pulsa para activar o desactivar este punto',
                icon = 'power-off',
                onSelect = function()
                    adminCall('toggle', { id = stationId, kind = kind, field = 'enabled' })
                    openPointMenu(stationId, kind)
                end,
            },
            {
                title = 'Volver',
                icon = 'arrow-left',
                onSelect = function() openStationMenu(stationId) end,
            },
        },
    })
    lib.showContext('cocina_admin_point')
end

openStationMenu = function(stationId)
    local st = findStation(stationId)
    if not st then return openAdminMenu() end

    lib.registerContext({
        id = 'cocina_admin_station',
        title = st.label,
        options = {
            {
                title = 'Parrilla',
                description = pointSummary(st.grill, 'Parrilla'),
                icon = 'fire',
                onSelect = function() openPointMenu(stationId, 'grill') end,
            },
            {
                title = 'Freidora',
                description = pointSummary(st.fryer, 'Freidora'),
                icon = 'fire-burner',
                onSelect = function() openPointMenu(stationId, 'fryer') end,
            },
            {
                title = 'Cambiar nombre',
                icon = 'tag',
                onSelect = function()
                    local input = lib.inputDialog('Nombre de la estación', {
                        { type = 'input', label = 'Nombre', default = st.label, required = true, max = 40 },
                    })
                    if input then adminCall('rename', { id = stationId, label = input[1] }) end
                    openStationMenu(stationId)
                end,
            },
            {
                title = 'Eliminar estación',
                icon = 'trash',
                onSelect = function()
                    local confirm = lib.alertDialog({
                        header = 'Eliminar estación',
                        content = ('¿Seguro que quieres eliminar "%s"?'):format(st.label),
                        centered = true,
                        cancel = true,
                    })
                    if confirm == 'confirm' then
                        if adminCall('delete', { id = stationId }) then
                            notify('Estación eliminada.', 'success')
                        end
                        openAdminMenu()
                    else
                        openStationMenu(stationId)
                    end
                end,
            },
            {
                title = 'Volver',
                icon = 'arrow-left',
                onSelect = function() openAdminMenu() end,
            },
        },
    })
    lib.showContext('cocina_admin_station')
end

openAdminMenu = function()
    local options = {}
    for _, st in ipairs(stations) do
        options[#options + 1] = {
            title = st.label,
            description = ('Parrilla: %.1f, %.1f, %.1f'):format(st.grill.coords.x, st.grill.coords.y, st.grill.coords.z),
            icon = 'kitchen-set',
            onSelect = function() openStationMenu(st.id) end,
        }
    end

    options[#options + 1] = {
        title = 'Crear estación en mi posición',
        description = 'Crea una parrilla aquí y una freidora a su derecha (luego puedes moverlas)',
        icon = 'plus',
        onSelect = function()
            local input = lib.inputDialog('Nueva estación', {
                { type = 'input', label = 'Nombre', default = ('Cocina %d'):format(#stations + 1), required = true, max = 40 },
            })
            if not input then return openAdminMenu() end

            local x, y, z, h = currentPoint()
            local ok, newId = adminCall('create', { label = input[1], x = x, y = y, z = z, heading = h })
            if ok and newId then
                notify('Estación creada.', 'success')
                openStationMenu(newId)
            else
                openAdminMenu()
            end
        end,
    }

    lib.registerContext({
        id = 'cocina_admin_main',
        title = 'Estaciones de cocina',
        options = options,
    })
    lib.showContext('cocina_admin_main')
end

RegisterNetEvent('cocina:openAdmin', function()
    openAdminMenu()
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for id in pairs(runtime) do clearStation(id) end
end)