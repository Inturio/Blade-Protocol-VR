local triggerSlots, trackedSlots, grabSlots = {154, 160}, {0, 8}, {155, 49}
local handNames = {'left', 'right'}
local hands = {{}, {}}
local pending, playerId, setMantisPose, cyberwareFrame, confirmClosed
local enabled, controlled, overlayOpen = false, false, false
local shared, handMotion, lobbyActive, rawHandWorld, hapticEvent, readActiveWeapon
local pairedAction, closedSeconds, holsterHandoff = nil, 0, nil
local wallFrame, wallGroup
local wallSample, wallCooldown = nil, {0, 0}
local climb, stopClimb = {sparks={}, marks={}}, nil
-- Fonctions retirées de la version publique par tools/Build-MantisNexus.py (combos, mode hybride, salto arrière).
local finisher = {freeze=true, enabled=false, combatIndicators=true, combosAvailable = true,
    hybridAvailable = true, backflipAvailable = true, chargedLeapAvailable = false, katanaPenAvailable = true}
finisher.flick = require('blade_input')
finisher.Katana = require('katana')
if finisher.katanaPenAvailable then
    local okKP, kpMod = pcall(require, 'katana_penetration')
    if okKP and type(kpMod) == 'table' then finisher.KatanaPen = kpMod end
    okKP, kpMod = pcall(require, 'body_lean')
    if okKP and type(kpMod) == 'table' then finisher.BodyLean = kpMod end
end
local perf = {frame=0, elapsed=0, weapon='unarmed', combat=-1, nextCombatPoll=0, nextSpike=0,
    hud={lookups=0, builds=0, projections=0, positions=0, anchors=0, glyphWrites=0, nextProbe=0}}
local entityComponents, sceneOwnsBody, meshComponentClass, lightComponentClass, weaponSlots
local changeMesh, meshReady, meshAttached, visualKey, defaultAppearance
local meshCanReveal, dissolveMesh, meshPlane
local edgeOwners, edgeProbe, edgeWeapon, edgeStatus, appearanceState, appearanceBurst = {}, 0, nil, nil, nil, 0
local sleeves, skinLayers, retiredSleeves, pendingReveal = {}, {}, {}, {}
local renderedStowed, nativeHandoff = {}, {}
local idleSleeves = false
local parkedOpenLayers = {}
local restoreOpeningSleeve
local stowedLook, stowedProfile, avatarBody = {}, {}, nil
local playSound, drawSounds, foldSounds
local thermalResource, thermalIdle, thermalSlots, thermalSlotComponent, thermalRightOffset
local thermal, thermalBladeSeen
local edgeMeshes = {
    ['5485625504502337650'] = 1, ['6561498289995154912'] = 1, ['12670533389191713348'] = 1,
    ['13873959305800823305'] = 2, ['12742805585538019767'] = 2, ['6428493069994195059'] = 2,
}
local edgeLights = {Light1L_Heat_Blade=1, Light1R_Heat_Blade=2}
local mechanismMeshes = {
    ['1493641883745618612'] = {1, 'ma', '6425049843978974652'},
    ['17172489714109460529'] = {2, 'ma', '15245066974529976177'},
    ['12549198157465642982'] = {1, 'wa', '6221173500735319214'},
    ['15397803133116183675'] = {2, 'wa', '12719771951750588747'},
}
local stowedMeshes = {
    ['6425049843978974652'] = 1, ['6221173500735319214'] = 1,
    ['15245066974529976177'] = 2, ['12719771951750588747'] = 2,
}
local stowedByBody = {ma={'6425049843978974652','15245066974529976177'}, wa={'6221173500735319214','12719771951750588747'}}
local deployedSkinMeshes = {
    ['3423433941723271661'] = 1, ['17846711017785137905'] = 1,
    ['1748399154797644391'] = 1, ['9226941075780524139'] = 1, ['356199892077708724'] = 1,
    ['6837157005374640834'] = 2, ['2204778456280483454'] = 2,
    ['5931927856048630436'] = 2, ['17687735962381215728'] = 2, ['11971601624094272895'] = 2,
}
local meshDirectory = 'base/characters/cyberware/player/a0_003__mantisblade/entities/meshes/'

local function log(message)
    if perf.frame > 0 then message = message .. ' frame=' .. perf.frame end
    spdlog.info('pco_mantis=0.9.21 ' .. message)
end

local function portNative(name, legacy)
    if type(legacy) == 'function' then return legacy end
    local ok, native = pcall(function() return Game[name] end)
    if ok and type(native) == 'function' then return native end
end

local function resetInput(reason, keepHybrid, keepClimb)
    if reason~='other_weapon' and finisher.bodyLean then finisher.bodyLean:freeRelease(reason) end
    if not keepClimb then climb.MoveX,climb.MoveY=nil,nil end
    local p = Game and Game.GetPlayer and Game.GetPlayer()
    if finisher.updateBackflipSpin then pcall(finisher.updateBackflipSpin, 0, reason or 'context') end
    if finisher.stop then finisher.stop(reason or 'context') end
    if reason~='other_weapon' and finisher.stopThrusts then finisher.stopThrusts(p) end
    if finisher.airDive and not keepHybrid then
        local okNowR, nowR = false, nil
        if finisher.realTime then okNowR, nowR = pcall(finisher.realTime) end
        pcall(function() finisher.airDive:clear(p, reason or 'context', (okNowR and nowR) or os.clock()) end)
    end
    if finisher.impale then pcall(function() finisher.impale:releaseAll(p, reason or 'context') end) end
    if not keepHybrid then
        if finisher.hybrid then pcall(function() finisher.hybrid:clear(p, reason or 'context') end) end
        if finisher.parry then pcall(function() finisher.parry:clear(p) end) end
        if finisher.surface then pcall(function() finisher.surface:clearHands() end) end
        if finisher.blood then pcall(function() finisher.blood:suspend() end) end
    end
    if stopClimb and not keepClimb then stopClimb() end
    for _, hand in ipairs(hands) do hand.down, hand.blocked, hand.stroke, hand.rearmWait = true, true, nil, 0 end
    wallSample = nil
    pairedAction, closedSeconds = nil, 0
end

local function meshHash(component)
    local ok, hash = pcall(function() return component.mesh.hash end)
    if ok and hash ~= nil then return (tostring(hash):gsub('U?LL$', '')) end
end

local function componentName(component)
    local name = component:GetName()
    return type(NameToString) == 'function' and NameToString(name) or tostring(name)
end

local function isThermalEdge(component)
    local ok, name = pcall(function()
        local appearance = component.meshAppearance
        return type(NameToString) == 'function' and NameToString(appearance) or tostring(appearance)
    end)
    return ok and name == 'thermal'
end

local function swapShell(component, resource, appearance, mask)
    component.meshAppearance = appearance
    component.chunkMask = mask
    return changeMesh(component, resource, false)
end

local function restoreSleevePlane(sleeve)
    if sleeve.planeParam == nil then return end
    pcall(function() sleeve.component.renderingPlaneAnimationParam = sleeve.planeParam end)
    sleeve.planeParam = nil
end

local function restoreDonorPlane(sleeve)
    restoreSleevePlane(sleeve)
    if sleeve.donorPlane == nil then return end
    pcall(function() sleeve.component.renderingPlaneAnimationParam = sleeve.donorPlane end)
    sleeve.donorPlane = nil
end

local function pinSleevePlanes()
    if not meshPlane then return end
    for _, layer in pairs(renderedStowed) do
        local sleeve = sleeves[layer.key]
        if sleeve and (sleeve.permanent or meshPlane(sleeve.component) >= 0) then
            pcall(function()
                local prior = sleeve.component.renderingPlaneAnimationParam
                if prior and prior ~= CName.new('None') then
                    sleeve.component.renderingPlaneAnimationParam = CName.new('None')
                    sleeve.planeParam = prior
                    log('event=stowed_arm_plane_pinned side=' .. handNames[layer.side])
                end
            end)
        end
    end
end

local function setSkinMask(component, mask)
    component.chunkMask = mask
    if component:IsEnabled() then
        component:Toggle(false)
        component:Toggle(true)
    end
end

local function restoreSleeve(sleeve)
    restoreDonorPlane(sleeve)
    return pcall(function()
        if sleeve.permanent then
            if tonumber(sleeve.component.chunkMask) ~= 0 then setSkinMask(sleeve.component, 0) end
            return true
        end
        if meshHash(sleeve.component) == sleeve.closedHash then
            local mask = sleeve.staged and 0 or sleeve.mask
            local restored = swapShell(sleeve.component, sleeve.resource, sleeve.appearance, mask)
            if restored and sleeve.staged then sleeve.component.chunkMask = sleeve.mask end
            return restored
        end
        if meshHash(sleeve.component) == sleeve.openHash and sleeve.restoring then
            sleeve.component.chunkMask = sleeve.mask
        end
        return true
    end)
end

local function restoreEdge(edge)
    pcall(function()
        local id = edge.light and componentName(edge.component) or meshHash(edge.component)
        if id == edge.id and not edge.component:IsEnabled() then
            edge.component:Toggle(true)
        end
    end)
end

local function restoreSkinLayer(layer)
    pcall(function()
        if meshHash(layer.component) == layer.hash and tonumber(layer.component.chunkMask) == 0 then
            setSkinMask(layer.component, layer.mask)
        end
    end)
end

local function releaseEdges(restore, keepRetired)
    idleSleeves = false
    for key, layer in pairs(skinLayers) do
        if stowedMeshes[layer.hash] and not sleeves[key] then
            restoreSkinLayer(layer)
            skinLayers[key] = nil
        end
    end
    for key, sleeve in pairs(sleeves) do
        if sleeve.staged and keepRetired then
            pcall(function()
                if tonumber(sleeve.component.chunkMask) ~= 0 then setSkinMask(sleeve.component, 0) end
            end)
            restoreSleevePlane(sleeve)
            retiredSleeves[key] = sleeve
        else
            restoreSleeve(sleeve)
        end
    end
    for key, layer in pairs(skinLayers) do
        if keepRetired and layer.player and (mechanismMeshes[layer.hash] or deployedSkinMeshes[layer.hash]) then
            parkedOpenLayers[key] = layer
        else
            restoreSkinLayer(layer)
        end
    end
    if restore then
        for _, sleeve in pairs(retiredSleeves) do restoreSleeve(sleeve) end
        retiredSleeves = {}
        for _, layer in pairs(parkedOpenLayers) do restoreSkinLayer(layer) end
        parkedOpenLayers = {}
    end
    sleeves = {}
    skinLayers = {}
    pendingReveal = {}
    renderedStowed, nativeHandoff = {}, {}
    thermalBladeSeen = nil
    if restore then
        for _, edges in pairs(edgeOwners) do
            for _, edge in pairs(edges) do restoreEdge(edge) end
        end
    end
    edgeOwners, edgeProbe, edgeWeapon, edgeStatus, appearanceState, appearanceBurst = {}, 0, nil, nil, nil, 0
end

local function dressStowedArm(layer, stage)
    local component, hash, key = layer.component, layer.hash, layer.key
    local profile = mechanismMeshes[hash]
    if not changeMesh or not profile then return end
    local side, sex = profile[1], profile[2]
    local donorPrefix = meshDirectory .. 'a0_003_' .. sex .. '__mantisblade_'
    local body = avatarBody or stowedProfile[side] or sex
    local closedHash = stowedByBody[body][side]
    local hidden = skinLayers[key]
    local sleeve = {component=component, side=side, closedHash=closedHash, openHash=hash, staged=stage,
        player=layer.player,
        resource=donorPrefix .. handNames[side] .. '_mechanisms.mesh',
        appearance=component.meshAppearance, mask=hidden and hidden.mask or component.chunkMask}
    sleeves[key] = sleeve
    -- Keep the component's avatar binding and render layer while loading the factory sleeve.
    local resource = meshDirectory .. 'a0_003_' .. body .. '__mantisblade_holstered_' .. handNames[side] .. '.mesh'
    local native = stowedLook[closedHash]
    local appearance = native and native.appearance or defaultAppearance
    local mask = native and native.mask or (side == 1 and 15 or 7)
    sleeve.closedMask = mask
    pcall(function()
        local donorPlane = component.renderingPlaneAnimationParam
        local closedPlane = CName.new(side == 1 and 'renderPlaneLeftArm' or 'renderPlane')
        if donorPlane and donorPlane ~= closedPlane then
            component.renderingPlaneAnimationParam = closedPlane
            sleeve.donorPlane = donorPlane
        end
    end)
    if stage then setSkinMask(component, 0) end
    local ok, swapped = pcall(swapShell, component, resource, appearance, stage and 0 or mask)
    if ok and swapped and meshHash(component) == closedHash then
        skinLayers[key] = nil
        log('event=stowed_arm_mesh side=' .. handNames[side] .. ' asset=' .. closedHash .. ' component=' .. layer.name
            .. ' owner=' .. (layer.player and 'player' or 'item') .. ' staged=' .. tostring(not not stage))
        return not meshReady
    end
    restoreSleeve(sleeve)
    if meshHash(component) == hash then
        pcall(function() component.meshAppearance, component.chunkMask = sleeve.appearance, sleeve.mask end)
    end
    sleeves[key] = nil
    log('event=stowed_arm_mesh_unavailable side=' .. handNames[side])
end

local function revealStowedArm(layer, sleeve)
    local loaded = meshReady(layer.component)
    if loaded and sleeve.ready then return true end
    -- The configured path changes before the load and renderer refresh have run.
    if not loaded or not sleeve.loaded then
        sleeve.loaded = loaded
        sleeve.ready = false
        return false
    end
    sleeve.ready = true
    log('event=stowed_arm_ready side=' .. handNames[layer.side] .. ' component=' .. layer.name)
    return true
end

restoreOpeningSleeve = function(sleeve)
    if not sleeve.staged or sleeve.permanent then
        local ok, restored = restoreSleeve(sleeve)
        return ok and restored
    end
    if not sleeve.restoring then
        if meshHash(sleeve.component) ~= sleeve.closedHash then return true end
        restoreDonorPlane(sleeve)
        setSkinMask(sleeve.component, 0)
        if not swapShell(sleeve.component, sleeve.resource, sleeve.appearance, 0) then
            local ok, restored = restoreSleeve(sleeve)
            return ok and restored
        end
        sleeve.restoring = true
    end
    if meshHash(sleeve.component) ~= sleeve.openHash then return true end
    if not meshReady(sleeve.component) then return false end
    setSkinMask(sleeve.component, sleeve.mask)
    return true
end

local function visualLayer(component, ownerId, id, player)
    local profile = mechanismMeshes[id]
    local side = stowedMeshes[id] or deployedSkinMeshes[id] or (profile and profile[1])
    if not side then return end
    local name = componentName(component)
    local address = visualKey and visualKey(component)
    local key = address and tonumber(address) ~= 0 and tostring(address) or ownerId .. ':' .. name
    local permanent = player and stowedMeshes[id] and name == 'pco_mantis_stowed_' .. handNames[side]
    return {component=component, hash=id, key=key, name=name, side=side, player=player, permanent=permanent}
end

local function hideSkinLayer(layer)
    if not skinLayers[layer.key] then
        layer.mask = sleeves[layer.key] and sleeves[layer.key].closedMask or layer.component.chunkMask
        skinLayers[layer.key] = layer
        log('event=stowed_skin_layer_hidden side=' .. handNames[layer.side] .. ' asset=' .. layer.hash
            .. ' component=' .. layer.name)
    end
    if meshHash(layer.component) == layer.hash and tonumber(layer.component.chunkMask) ~= 0 then
        setSkinMask(layer.component, 0)
    end
end

local function setStowedSkin(layers, closed, retiring, dt)
    if idleSleeves then
        local kept = {}
        local visible = {}
        for _, layer in ipairs(layers) do
            local sleeve = sleeves[layer.key]
            if sleeve and sleeve.player and not sleeve.restoring and layer.hash == sleeve.closedHash
                and tonumber(layer.component.chunkMask) ~= 0 then
                visible[layer.side] = layer.component:IsEnabled() and 'detached' or 'disabled'
                if meshReady(layer.component) and meshAttached(layer.component) and layer.component:IsEnabled()
                    and (sleeve.permanent or meshPlane(layer.component) >= 0) then
                    kept[layer.side] = layer
                end
            end
        end
        if kept[1] and kept[2] then
            for _, layer in ipairs(layers) do
                if layer.key ~= kept[layer.side].key then hideSkinLayer(layer) end
            end
            renderedStowed = kept
            return true
        end
        idleSleeves = false
        log('event=stowed_arm_retained_lost left=' .. (kept[1] and 'ready' or visible[1] or 'missing')
            .. ' right=' .. (kept[2] and 'ready' or visible[2] or 'missing'))
    end
    if retiring then
        local attached, backups = {}, {}
        for _, layer in ipairs(layers) do
            local sleeve = sleeves[layer.key]
            if layer.player and sleeve and sleeve.closedHash == layer.hash and not sleeve.restoring
                and (not meshReady or meshReady(layer.component)) then
                backups[layer.side] = {component=layer.component, mask=sleeve.closedMask}
            end
            local body = avatarBody or stowedProfile[layer.side]
            if layer.player and closed[layer.side] and stowedMeshes[layer.hash] and not sleeves[layer.key]
                and (not body or stowedByBody[body][layer.side] == layer.hash) then
                local hidden = skinLayers[layer.key]
                if hidden then
                    restoreSkinLayer(hidden)
                    skinLayers[layer.key] = nil
                elseif tonumber(layer.component.chunkMask) ~= 0 and (not meshReady or meshReady(layer.component))
                    and (not meshAttached or meshAttached(layer.component)) then
                    attached[layer.side] = attached[layer.side] or {}
                    table.insert(attached[layer.side], layer)
                end
            end
        end
        for side = 1, 2 do
            local prior, current, stable = nativeHandoff[side] or {}, {}, false
            for _, layer in ipairs(attached[side] or {}) do
                local entry = prior[layer.key] or {seconds=0}
                local plane = meshPlane and meshPlane(layer.component)
                if plane ~= entry.plane then
                    log('event=stowed_arm_native_plane side=' .. handNames[side] .. ' plane=' .. tostring(plane))
                    entry.plane, entry.seconds = plane, 0
                end
                if meshCanReveal and dissolveMesh then
                    if not meshCanReveal(layer.component) then
                        entry.revealed, entry.seconds = false, 0
                    elseif not entry.revealed and dissolveMesh(layer.component, false, 2) == true then
                        entry.revealed = true
                        log('event=stowed_arm_clear_fade side=' .. handNames[side])
                    elseif entry.revealed then
                        entry.seconds = entry.seconds+dt
                    end
                else
                    entry.seconds = entry.seconds+dt
                end
                current[layer.key] = entry
                local native = stowedLook[layer.hash]
                local matching = not meshPlane or plane == -2
                    or plane >= 0 and (not native or native.plane == nil or plane == native.plane)
                stable = stable or matching and entry.seconds >= .075
            end
            nativeHandoff[side] = current
            attached[side] = stable
            local backup = backups[side]
            if backup then
                local mask = stable and 0 or backup.mask
                if tonumber(backup.component.chunkMask) ~= tonumber(mask) then setSkinMask(backup.component, mask) end
            end
        end
        for _, layer in ipairs(layers) do
            if closed[layer.side] and (attached[layer.side] or backups[layer.side])
                and (mechanismMeshes[layer.hash] or deployedSkinMeshes[layer.hash]) and not sleeves[layer.key] then
                hideSkinLayer(layer)
            end
        end
        -- Keep backup meshes loaded but hide them as soon as their replacements are drawable.
        return attached[1] and attached[2]
    end
    local shown, candidates, spares, loading = {}, {}, {}, {}
    for _, layer in ipairs(layers) do
        local sleeve, hidden = sleeves[layer.key], skinLayers[layer.key]
        local visibleMask = hidden and hidden.mask or layer.component.chunkMask
        if stowedMeshes[layer.hash] then
            local preferredBody = avatarBody or stowedProfile[layer.side]
            if layer.permanent and meshReady and closed[layer.side] and not sleeve
                and (not preferredBody or stowedByBody[preferredBody][layer.side] == layer.hash) then
                local native = stowedLook[layer.hash]
                if native and layer.component.meshAppearance ~= native.appearance then
                    local changeAppearance = portNative('VRComponentChangeAppearance')
                    if not changeAppearance or not changeAppearance(layer.component, native.appearance, false) then
                        layer.component.meshAppearance = native.appearance
                    end
                end
                sleeve = {component=layer.component, side=layer.side, closedHash=layer.hash,
                    closedMask=native and native.mask or (layer.side == 1 and 15 or 7),
                    player=true, staged=true, permanent=true}
                sleeves[layer.key] = sleeve
            end
            local ready = sleeve and (not meshReady or revealStowedArm(layer, sleeve))
                or not sleeve and tonumber(visibleMask) ~= 0 and (not meshReady or meshReady(layer.component))
            if ready and meshAttached and not sleeve and not hidden then
                ready = meshAttached(layer.component)
            end
            if sleeve and not ready then loading[layer.side] = true end
            -- Keep the independent sleeve ahead of the game's temporary layers.
            local current = shown[layer.side]
            if closed[layer.side] and ready and (not preferredBody or stowedByBody[preferredBody][layer.side] == layer.hash)
                and (not current or layer.permanent or not current.permanent and sleeves[current.key] and not sleeve) then
                shown[layer.side] = layer
            end
        elseif mechanismMeshes[layer.hash] and not sleeve then
            if meshReady and layer.player and layer.name:match('_mechanisms%d+$') then spares[layer.side] = layer end
            local current = candidates[layer.side]
            if not current or layer.player and not current.player
                or (layer.player == current.player and not current.name:match('_mechanisms$') and layer.name:match('_mechanisms$')) then
                candidates[layer.side] = layer
            end
        end
    end
    for side, candidate in pairs(candidates) do
        if not loading[side] then
            local spare = spares[side]
            local hidden = skinLayers[candidate.key]
            local staged = spare and spare.key ~= candidate.key and candidate.player
                and tonumber(hidden and hidden.mask or candidate.component.chunkMask) ~= 0
            if not shown[side] and (closed[side] or staged) then
                if dressStowedArm(staged and spare or candidate, staged) then shown[side] = candidate end
            elseif shown[side] and hands[side].closedGuard and staged and not sleeves[shown[side].key] then
                -- Warm the spare while the factory sleeve is still visible.
                dressStowedArm(spare, true)
            end
        end
    end
    for side, primary in pairs(shown) do
        local hidden, sleeve = skinLayers[primary.key], sleeves[primary.key]
        local revealed = false
        if hidden then
            restoreSkinLayer(hidden)
            skinLayers[primary.key] = nil
            revealed = true
        end
        if sleeve and sleeve.staged and tonumber(primary.component.chunkMask) == 0 then
            if sleeve.permanent and not sleeve.planeParam then
                sleeve.planeParam = primary.component.renderingPlaneAnimationParam
                primary.component.renderingPlaneAnimationParam = CName.new('None')
            end
            setSkinMask(primary.component, sleeve.closedMask)
            revealed = true
        end
        if revealed and meshAttached then pendingReveal[primary.key] = 0 end
        local waited = pendingReveal[primary.key]
        if waited then
            -- Turning on the chunks only requests attachment. Keep the previous
            -- drawables available until the incoming proxy joins the renderer.
            if not revealed and meshAttached(primary.component) then
                pendingReveal[primary.key] = nil
                log('event=stowed_arm_attached side=' .. handNames[side])
            elseif waited < .08 then
                pendingReveal[primary.key] = waited + dt
                shown[side], loading[side] = nil, true
            else
                pendingReveal[primary.key] = nil
                log('event=stowed_arm_attach_timeout side=' .. handNames[side])
            end
        end
    end
    for _, layer in ipairs(layers) do
        local primary = shown[layer.side]
        local hideOpen = closed[layer.side] and hands[layer.side].closedGuard and not loading[layer.side] and not sleeves[layer.key]
            and (mechanismMeshes[layer.hash] or deployedSkinMeshes[layer.hash])
        if hideOpen or primary and layer.key ~= primary.key then
            hideSkinLayer(layer)
        elseif not primary and not loading[layer.side] and skinLayers[layer.key] then
            restoreSkinLayer(skinLayers[layer.key])
            skinLayers[layer.key] = nil
        end
    end
    renderedStowed = shown
end

local function visualOwners(player, weapon)
    local owners = {player, weapon}
    if weapon and weaponSlots then
        local ok, slots = pcall(function()
            local tx = Game.GetTransactionSystem()
            if not tx then return {} end
            local arms = {}
            local item = tostring(weapon:GetItemID())
            for _, slot in ipairs(weaponSlots) do
                local entity = tx:GetItemInSlot(player, slot)
                if entity and tostring(entity:GetItemID()) == item then arms[#arms+1] = entity end
            end
            return arms
        end)
        if ok then
            for _, entity in ipairs(slots) do owners[#owners+1] = entity end
        end
    end
    return owners
end

local function rememberStowedLook(player)
    if not entityComponents then return end
    pcall(function()
        local ok, gender = pcall(function() return player:GetResolvedGenderName() end)
        if ok then
            if gender == CName.new('Male') then avatarBody = 'ma'
            elseif gender == CName.new('Female') then avatarBody = 'wa' end
        end
        for _, component in ipairs(entityComponents(player, meshComponentClass) or {}) do
            local hash = meshHash(component)
            local side = stowedMeshes[hash]
            if side and componentName(component) ~= 'pco_mantis_stowed_' .. handNames[side]
                and component:IsEnabled() and tonumber(component.chunkMask) ~= 0 then
                local plane = meshPlane and meshPlane(component)
                stowedLook[hash] = {appearance=component.meshAppearance, mask=component.chunkMask,
                    plane=plane and plane >= 0 and plane or (stowedLook[hash] or {}).plane}
                local body = hash == stowedByBody.ma[side] and 'ma' or 'wa'
                if not avatarBody or body == avatarBody then stowedProfile[side] = body end
            end
        end
    end)
end

local function scanEdges(owner, ownerId, class, edges, counts, light, closed, layers, dressing, player)
    local known = light and edgeLights or edgeMeshes
    for _, component in ipairs(entityComponents(owner, class) or {}) do
        local id = light and componentName(component) or meshHash(component)
        if not light then
            local layer = visualLayer(component, ownerId, id, player)
            if layer and dressing[layer.side] then
                if idleSleeves and player and closed[layer.side] and not component:IsEnabled() then
                    local sleeve = sleeves[layer.key]
                    if sleeve and sleeve.planeParam and sleeve.closedHash == id and meshReady(component)
                        and tonumber(component.chunkMask) ~= 0 and not sleeve.reattach then
                        sleeve.reattach = true
                        component:Toggle(true)
                        log('event=stowed_arm_reattach side=' .. handNames[layer.side])
                    end
                end
            end
            if layer and dressing[layer.side] and (component:IsEnabled() or idleSleeves and sleeves[layer.key]) then
                local cached = retiredSleeves[layer.key]
                if cached then
                    if not cached.restoring and cached.closedHash == id then
                        cached.component = component
                        sleeves[layer.key] = cached
                    end
                    retiredSleeves[layer.key] = nil
                end
                layers[#layers+1] = layer
            end
        end
        local side = known[id]
        if side then
            if not light and not thermalBladeSeen and isThermalEdge(component) then thermalBladeSeen = true end
            counts[side] = counts[side]+1
            if closed[side] and component:IsEnabled() then
                local key = (light and 'light:' or 'mesh:') .. componentName(component) .. ':' .. id
                local newlyHidden = edges[key] == nil
                edges[key] = {component=component, side=side, id=id, light=light}
                component:Toggle(false)
                if newlyHidden then
                    log('event=stowed_edge_hidden side=' .. handNames[side] .. ' asset=' .. id)
                end
            end
        end
    end
end

local function updateEdges(player, weapon, dt, retiring)
    if not entityComponents then return end
    if weapon then
        local weaponId = tostring(weapon:GetEntityID().hash)
        if edgeWeapon and edgeWeapon ~= weaponId then releaseEdges() end
        if edgeWeapon ~= weaponId then
            edgeWeapon, edgeProbe, appearanceBurst = weaponId, 0, .25
        end
    end
    local closed, dressing = {}, {}
    local state = 0
    for side, hand in ipairs(hands) do
        closed[side] = hand.progress == 0 and hand.goal == 0
        local folding = hand.goal == 0
        dressing[side] = closed[side] or meshReady and hand.retractClip and folding and hand.progress <= .38
        if closed[side] then state = state + side end
        if dressing[side] then state = state + side*4 end
    end
    if not retiring then
        for key, layer in pairs(parkedOpenLayers) do
            if not closed[layer.side] then
                restoreSkinLayer(layer)
                parkedOpenLayers[key] = nil
            end
        end
    end
    for key, layer in pairs(skinLayers) do
        if not closed[layer.side] then
            if not (sleeves[key] and sleeves[key].staged) then restoreSkinLayer(layer) end
            skinLayers[key] = nil
        end
    end
    for key, sleeve in pairs(sleeves) do
        if sleeve.restoring or not (closed[sleeve.side] or sleeve.staged and dressing[sleeve.side]) then
            pendingReveal[key] = nil
            if restoreOpeningSleeve(sleeve) then sleeves[key] = nil end
        end
    end
    -- Release immediately on opening, independent of the component discovery rate.
    for _, edges in pairs(edgeOwners) do
        for key, edge in pairs(edges) do
            if not closed[edge.side] then
                restoreEdge(edge)
                edges[key] = nil
            end
        end
    end
    if state ~= appearanceState then
        appearanceState, edgeProbe, appearanceBurst = state, 0, .25
    end
    appearanceBurst = math.max(0, appearanceBurst-dt)
    edgeProbe = edgeProbe - dt
    if edgeProbe > 0 and appearanceBurst == 0 and not retiring then return end
    edgeProbe = .10
    local scanned, meshes, lights, layers = {}, {0,0}, {0,0}, {}
    for position, owner in ipairs(visualOwners(player, weapon)) do
        local ownerId = tostring(owner:GetEntityID().hash)
        if not scanned[ownerId] then
            scanned[ownerId] = true
            local edges = edgeOwners[ownerId] or {}
            edgeOwners[ownerId] = edges
            scanEdges(owner, ownerId, meshComponentClass, edges, meshes, false, closed, layers, dressing, position == 1)
            if lightComponentClass then
                local ok = pcall(scanEdges, owner, ownerId, lightComponentClass, edges, lights, true, closed)
                if not ok then
                    lightComponentClass = nil
                    log('event=stowed_light_unavailable')
                end
            end
        end
    end
    local nativeSleeves = setStowedSkin(layers, closed, retiring, dt)
    local status = string.format('mesh_left=%d mesh_right=%d light_left=%d light_right=%d',
        meshes[1], meshes[2], lights[1], lights[2])
    if status ~= edgeStatus then
        log('event=stowed_visual_components ' .. status)
        edgeStatus = status
    end
    return nativeSleeves
end

local function stopArmEffect(state, side)
    local effect = state.effects[side]
    if effect then
        pcall(function() effect:Kill() end)
        state.effects[side] = nil
    end
end

local function releaseThermal(restore)
    if not thermal then return end
    stopArmEffect(thermal, 1)
    stopArmEffect(thermal, 2)
    if restore and thermal.suppressed then
        pcall(GameObjectEffectHelper.StartEffectEvent, thermal.weapon, thermalIdle, true)
    end
    thermal = nil
end

local function bladeDamageElement(weapon)
    if not weapon then return 'physical' end
    local ok, kind = pcall(function()
        -- Errata (Items.Preset_Katana_E3) et tout katana thermique natif : détection combinée
        -- (RecordID, apparence, stat ThermalDamage > 0,5 ou type dominant), même si PhysicalDamage >= ThermalDamage.
        local itemId = type(weapon.GetItemID) == 'function' and weapon:GetItemID() or nil
        if TDBID and type(TDBID.ToStringDEBUG) == 'function' then
            local recId = itemId and itemId.id or (type(weapon.GetRecordID) == 'function' and weapon:GetRecordID() or nil)
            if recId then
                local recName = tostring(TDBID.ToStringDEBUG(recId) or ''):lower()
                if recName:find('katana_e3', 1, true) or recName:find('errata', 1, true)
                    or (recName:find('katana', 1, true) and recName:find('thermal', 1, true)) then
                    return 'thermal'
                end
            end
        end
        if type(weapon.GetCurrentAppearanceName) == 'function' and NameToString then
            local app = tostring(NameToString(weapon:GetCurrentAppearanceName()) or ''):lower()
            if app:find('thermal', 1, true) or app:find('errata', 1, true) then
                return 'thermal'
            end
        end
        local itemData = type(weapon.GetItemData) == 'function' and weapon:GetItemData() or nil
        if not itemData and itemId and Game and Game.GetTransactionSystem and Game.GetPlayer then
            local ts, pl = Game.GetTransactionSystem(), Game.GetPlayer()
            if ts and pl then
                local okD, data = pcall(function() return ts:GetItemData(pl, itemId) end)
                if okD and data then itemData = data end
            end
        end
        if itemData and gamedataStatType and type(itemData.GetStatValueByType) == 'function' then
            local isKat = itemId and gamedataItemType and WeaponObject
                and WeaponObject.IsOfType(itemId, gamedataItemType.Wea_Katana)
            local therm = tonumber(itemData:GetStatValueByType(gamedataStatType.ThermalDamage)) or 0
            local elec = tonumber(itemData:GetStatValueByType(gamedataStatType.ElectricDamage)) or 0
            local chem = tonumber(itemData:GetStatValueByType(gamedataStatType.ChemicalDamage)) or 0
            if isKat and therm > 0.5 then return 'thermal' end
            if therm > 0.5 and therm >= elec and therm >= chem then return 'thermal' end
            if elec > 0.5 and elec >= chem then return 'electric' end
            if chem > 0.5 then return 'chemical' end
        end
        local dt = RPGManager and gamedataDamageType and itemData and type(weapon.GetGame) == 'function'
            and RPGManager.GetDominatingDamageType(weapon:GetGame(), itemData)
        if dt == gamedataDamageType.Thermal then return 'thermal' end
        if dt == gamedataDamageType.Electric then return 'electric' end
        if dt == gamedataDamageType.Chemical then return 'chemical' end
        return 'physical'
    end)
    return ok and kind or 'physical'
end

local function hasThermalDamage(weapon)
    return bladeDamageElement(weapon) == 'thermal'
end

local function bladeEffectPose(state, side)
    state.slots = state.slots or state.weapon:FindComponentByName(thermalSlotComponent)
    if not state.slots then return end
    local found, pose = state.slots:GetSlotTransform(thermalSlots[side])
    if not found or not pose then return end
    if side == 2 then
        local position = WorldPosition.ToVector4(WorldTransform.TransformPoint(pose, thermalRightOffset))
        WorldTransform.SetPosition(pose, position)
    end
    return pose
end

local function updateArmEffect(state, side, dt)
    local pose = bladeEffectPose(state, side)
    if not pose then
        stopArmEffect(state, side)
        return
    end
    if state.effects[side] then
        state.effects[side]:UpdateTransform(pose)
    else
        state.retry = math.max(0, state.retry-dt)
        if state.retry > 0 then return end
        state.retry = .25
        local system = Game.GetFxSystem()
        if not system then return end
        state.effects[side] = system:SpawnEffect(thermalResource, pose, false)
        log('event=thermal_arm side=' .. handNames[side] .. ' spawned=' .. tostring(state.effects[side] ~= nil))
    end
end

local function syncThermal(weapon, dt)
    if not (thermalIdle and GameObjectEffectHelper) then return end
    local id = tostring(weapon:GetEntityID().hash)
    if thermal and thermal.id ~= id then releaseThermal() end
    if not thermal then
        local elem = bladeDamageElement(weapon)
        climb.bladeElement = elem
        thermal = {weapon=weapon, id=id, hot=(elem == 'thermal'), element=elem, effects={}, retry=0, clock=0}
    end
    if not thermal.hot and thermalBladeSeen then
        thermal.hot = true
        thermal.element = 'thermal'
        climb.bladeElement = 'thermal'
    end
    if thermal.hot ~= thermal.reported then
        thermal.reported = thermal.hot
        log('event=thermal_detected active=' .. tostring(thermal.hot))
    end
    if not thermal.hot then return end
    local left = hands[1].goal == 1 and hands[1].progress >= .65
    local right = hands[2].goal == 1 and hands[2].progress >= .65
    if left and right then
        stopArmEffect(thermal, 1)
        stopArmEffect(thermal, 2)
        if thermal.suppressed then
            GameObjectEffectHelper.StartEffectEvent(weapon, thermalIdle, true)
            thermal.suppressed = false
            log('event=thermal_shared_restored')
        end
        return
    end
    local side = left and 1 or right and 2
    for hand = 1, 2 do
        if hand ~= side then
            stopArmEffect(thermal, hand)
        end
    end
    thermal.clock = thermal.clock + dt
    -- The paired idle may start again when the game's equipment graph finishes loading.
    if not thermal.suppressed or thermal.clock >= .30 then
        GameObjectEffectHelper.StopEffectEvent(weapon, thermalIdle)
        if not thermal.suppressed then log('event=thermal_shared_suppressed') end
        thermal.suppressed, thermal.clock = true, 0
    end
    if side and thermalResource then
        local ok, failure = pcall(updateArmEffect, thermal, side, dt)
        if not ok then
            stopArmEffect(thermal, side)
            thermalResource = nil
            log('event=thermal_arm_unavailable message=' .. tostring(failure):gsub('[%c]', ' '))
        end
    end
end

local function releaseAnimation(restore, keepVisuals, keepClimb)
    local hadPose = controlled or holsterHandoff ~= nil
    if stopClimb and not keepClimb then stopClimb() end
    if not keepVisuals then
        holsterHandoff = nil
        releaseEdges(restore)
        for key, sleeve in pairs(retiredSleeves) do
            restoreSleeve(sleeve)
            retiredSleeves[key] = nil
        end
    end
    releaseThermal(restore)
    if hadPose and not keepVisuals then pcall(setMantisPose, -1, false, -1, false) end
    controlled = false
    closedSeconds = 0
end

local function finitePosition(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
        and math.abs(v.x) < math.huge and math.abs(v.y) < math.huge and math.abs(v.z) < math.huge
end

local function valid(v)
    return finitePosition(v) and type(v.w) == 'number' and v.w > .5
end

local function subtract(a, b)
    return {x = a.x-b.x, y = a.y-b.y, z = a.z-b.z}
end

local function dot(a, b)
    return a.x*b.x + a.y*b.y + a.z*b.z
end

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

local function traceWall(side, from, blade, elapsed)
    local motion, axis = subtract(blade.tip, from), subtract(blade.tip, blade.base)
    local travel2, length2 = dot(motion, motion), dot(axis, axis)
    if travel2 < .012^2 or travel2 > .45^2 or length2 < .16^2
        or dot(motion, axis) < .45 * math.sqrt(travel2 * length2) then return end
    local queries = Game.GetSpatialQueriesSystem()
    if not queries then return end
    local start = Vector4.new(from.x, from.y, from.z, 1)
    local hit, result = queries:SyncRaycastByCollisionGroup(start, blade.tip, wallGroup, false, false)
    if not hit or not result or not finitePosition(result.position) or not finitePosition(result.normal) then return end
    local normal = result.normal
    local norm2 = dot(normal, normal)
    if norm2 < .8 or norm2 > 1.2 or math.abs(normal.z) > .28 * math.sqrt(norm2)
        or dot(normal, motion) >= -.45 * math.sqrt(norm2 * travel2)
        or dot(normal, axis) >= -.35 * math.sqrt(norm2 * length2) then return end
    local position = result.position
    log(string.format('event=wall_tip_contact side=%s x=%.3f y=%.3f z=%.3f nx=%.3f ny=%.3f nz=%.3f speed_mps=%.2f',
        handNames[side], position.x, position.y, position.z, normal.x, normal.y, normal.z,
        math.sqrt(travel2) * 1000 / elapsed))
    wallCooldown[side] = .65
end

local function sampleWall(dt)
    local frame = wallFrame()
    local header, origin = frame and frame[1], frame and frame[2]
    if not header or header.x ~= 2 or not finitePosition(origin)
        or type(origin.w) ~= 'number' or not (origin.w >= 0 and origin.w < 16777216)
        or (header.y ~= 2 and header.y ~= 0) or (header.z ~= 2 and header.z ~= 0) then
        wallSample = nil
        return
    end
    local tracked = {shared(trackedSlots[1]) > .5, shared(trackedSlots[2]) > .5}
    for side, count in ipairs({header.y, header.z}) do
        wallCooldown[side] = math.max(0, wallCooldown[side] - dt)
        if wallSample and (not tracked[side] or count == 0) then
            wallSample[side] = nil
        end
    end
    local age = wallSample and (origin.w - wallSample.stamp) % 16777216
    if age and age < 28 then return end
    local prior = wallSample
    wallSample = {origin = origin, stamp = origin.w}
    local first = 7
    for side, count in ipairs({header.y, header.z}) do
        if tracked[side] and count == 2 and valid(frame[first]) and valid(frame[first+1]) then
            wallSample[side] = {base = frame[first], tip = frame[first+1]}
        end
        first = first + count
    end
    if not age or age > 130 then return end
    local displacement = subtract(origin, prior.origin)
    if dot(displacement, displacement) > .25^2 then return end
    for side = 1, 2 do
        local blade = wallSample[side]
        if blade and prior[side] and wallCooldown[side] == 0 then
            traceWall(side, prior[side].tip, blade, age)
        end
    end
end

local function gameplayAllowed()
    if overlayOpen or lobbyActive() or shared(31) > .5 or shared(81) > .5
        or shared(164) > .5 then return false end
    local requests = Game.GetSystemRequestsHandler()
    if not requests or requests:IsPreGame() or requests:IsGamePaused() then return false end
    local definitions, boards = Game.GetAllBlackboardDefs(), Game.GetBlackboardSystem()
    local menu, scanner = boards:Get(definitions.UI_System), boards:Get(definitions.UI_Scanner)
    if not menu or not scanner or menu:GetBool(definitions.UI_System.IsInMenu) then return false end
    -- Le scanner suspend les gestes mais pas les lames : l'appelant garde la pose et la lame hybride.
    if scanner:GetBool(definitions.UI_Scanner.UIVisible) then return false, 'scanner' end
    return true
end

local function installedMantis(player)
    local systems = Game.GetScriptableSystemsContainer()
    local equipment = systems and systems:Get(CName.new('EquipmentSystem'))
    local data = equipment and equipment:GetPlayerData(player)
    local item = data and data:GetActiveItem(gamedataEquipmentArea.ArmsCW)
    if item and ItemID.IsValid(item) and WeaponObject.IsOfType(item, gamedataItemType.Cyb_MantisBlades) then
        return equipment, tostring(item)
    end
end

local function isMantis(item)
    return item ~= nil and WeaponObject.IsOfType(item, gamedataItemType.Cyb_MantisBlades)
end

local function pulse(side)
    if type(SetVRHapticPulse) == 'function' then
        pcall(SetVRHapticPulse, side-1, .5, 65)
    elseif hapticEvent then
        pcall(hapticEvent, 20, side)
    end
end

local function scaled(v, factor)
    return {x=v.x*factor, y=v.y*factor, z=v.z*factor}
end

local function shifted(a, b, factor)
    return {x=a.x+b.x*factor, y=a.y+b.y*factor, z=a.z+b.z*factor}
end

local function unit(v)
    local length = math.sqrt(dot(v, v))
    if length > .001 then return scaled(v, 1/length) end
end

local function cross(a, b)
    return {x=a.y*b.z-a.z*b.y, y=a.z*b.x-a.x*b.z, z=a.x*b.y-a.y*b.x}
end

local function climbRow(v, w)
    return Vector4.new(v.x, v.y, v.z, w)
end

local function climbRay(queries, origin, destination, accept, extra)
    local a, b = climbRow(origin, 1), climbRow(destination, 1)
    local function read(hit, result, source)
        if not hit or not result or not finitePosition(result.position) or not finitePosition(result.normal) then return end
        local normal = unit(result.normal)
        if normal and (not accept or accept(normal, result.position)) then
            return {point=result.position, normal=normal, source=source, material=result.material}
        end
    end
    local hit, result = queries:SyncRaycastByCollisionGroup(a, b, wallGroup, false, false)
    local surface = read(hit, result, 'static')
    if surface or not extra then return surface end
    if climb.bulletPreset then
        local ok
        ok, hit, result = pcall(function() return queries:SyncRaycastByQueryPreset(a, b, climb.bulletPreset, true, false) end)
        if ok then surface = read(hit, result, 'bullet_static') end
    end
    if surface then return surface end
    hit, result = queries:SyncRaycastByCollisionGroup(a, b, climb.interactionGroup, true, false)
    return read(hit, result, 'interaction_static')
end

local function climbImpact(queries, base, tip, prior, otherHold)
    local axis = unit(subtract(tip, base))
    if not axis then return end
    local front = shifted(tip, axis, .16)
    local function accepts(normal, point)
        local residual = subtract(point, tip)
        return normal.z <= .36 and dot(axis, normal) < -.43 and dot(residual, residual) <= .21^2
    end
    local function sameWallFace(pt, refN)
        return climbRay(queries, shifted(pt, refN, .09), shifted(pt, refN, -.08), function(n, p)
            return math.abs(n.z) <= .36 and dot(n, refN) >= .90
                and math.abs(dot(subtract(p, pt), refN)) <= .04
        end, true)
    end
    local function refineWallHold(cand)
        if not cand or math.abs(cand.normal.z) > .36 then return cand end
        local across = unit({x = -cand.normal.y, y = cand.normal.x, z = 0})
        if not across then return cand end
        -- Si l'autre main est déjà plantée sur un mur, privilégie sa façade au lieu d'accrocher une tranche de coin.
        if otherHold and otherHold.normal and math.abs(otherHold.normal.z) <= .36
            and dot(cand.normal, otherHold.normal) < .50 then
            local pref = climbRay(queries, shifted(tip, otherHold.normal, .14), shifted(tip, otherHold.normal, -.14),
                function(n, p)
                    local r = subtract(p, tip)
                    return math.abs(n.z) <= .36 and dot(n, otherHold.normal) >= .78
                        and dot(axis, n) < -.32 and dot(r, r) <= .21^2
                end, true)
            if pref then
                local pAcross = unit({x = -pref.normal.y, y = pref.normal.x, z = 0})
                if not pAcross or sameWallFace(shifted(pref.point, pAcross, -.065), pref.normal)
                    or sameWallFace(shifted(pref.point, pAcross, .065), pref.normal) then
                    return pref
                end
            end
            -- Autorise le changement vers une face perpendiculaire uniquement si c'est un vrai pan large (>= 22 cm).
            if dot(cand.normal, otherHold.normal) < .35 then
                if not (sameWallFace(shifted(cand.point, across, -.11), cand.normal)
                    and sameWallFace(shifted(cand.point, across, .11), cand.normal)) then
                    return nil
                end
            end
        end
        -- Filtre anti-coin / anti-arête : vérifie la continuité horizontale à +/- 6,8 cm.
        local leftOk = sameWallFace(shifted(cand.point, across, -.068), cand.normal)
        local rightOk = sameWallFace(shifted(cand.point, across, .068), cand.normal)
        if leftOk and rightOk then return cand end
        if leftOk or rightOk then
            -- Près d'un coin : recentre doucement l'ancre vers l'intérieur de la vraie façade.
            local inward = leftOk and -.055 or .055
            local shiftedHit = sameWallFace(shifted(cand.point, across, inward), cand.normal)
            if shiftedHit then
                local r = subtract(shiftedHit.point, tip)
                if dot(r, r) <= .21^2 then return shiftedHit end
            end
            return cand
        end
        -- Arête fine / coin saillant (< 13 cm de large) : rejette pour ne jamais coincer la grimpade.
        return nil
    end
    if prior then
        local travel = subtract(front, prior)
        if dot(travel, axis) > .018 and dot(travel, travel) < .36^2 then
            local hit = refineWallHold(climbRay(queries, prior, front, accepts, true))
            if hit then return hit end
        end
    end
    local start = shifted(tip, axis, -.18)
    local hit = refineWallHold(climbRay(queries, start, front, accepts, true))
    if hit then return hit end
    -- The two close traces catch the faces of shutters and rails when the tip crosses a slot.
    for _, offset in ipairs({-.035, .035}) do
        local low, high = {x=start.x,y=start.y,z=start.z+offset}, {x=front.x,y=front.y,z=front.z+offset}
        hit = refineWallHold(climbRay(queries, low, high, accepts, true))
        if hit then return hit end
    end
end

local function slideSurface(queries, hold, dt, bodyDelta)
    local normal = hold.normal
    local down = unit({x=normal.x*normal.z, y=normal.y*normal.z, z=normal.z^2-1})
    if not down then return end
    local travel = scaled(hold.scrapeVelocity or scaled(down,hold.speed),dt)
    if hold.scrapeVelocity and bodyDelta then
        local actual = shifted(bodyDelta,normal,-dot(bodyDelta,normal))
        -- Une collision peut freiner la capsule entre deux images. Ne pas laisser la prise filer seule.
        if dot(actual,travel)>0 and dot(actual,actual)<(hold.speed*dt+.13)^2 then travel=actual end
    end
    local nextPoint = shifted(hold.point,travel,1)
    local across = unit({x=-normal.y, y=normal.x, z=0})
    local function accepts(other) return math.abs(other.z) <= .36 and dot(normal, other) >= .63 end
    local function sample(point)
        return climbRay(queries, shifted(point, normal, .25), shifted(point, normal, -.19), accepts, true)
    end
    return sample(nextPoint) or sample(shifted(nextPoint, across, -.045))
        or sample(shifted(nextPoint, across, .045))
end

local function climbFx(resource, point, direction, up, ignoreDilation)
    if not resource then return end
    local pose = WorldTransform.new()
    WorldTransform.SetPosition(pose, climbRow(point, 1))
    if Quaternion and Quaternion.BuildFromDirectionVector and WorldTransform.SetOrientation then
        pcall(function()
            local vertical = up or (math.abs(direction.z) > .9 and {x=0,y=1,z=0} or {x=0,y=0,z=1})
            WorldTransform.SetOrientation(pose, Quaternion.BuildFromDirectionVector(climbRow(direction, 0), climbRow(vertical, 0)))
        end)
    end
    local fx = Game.GetFxSystem()
    if fx then return fx:SpawnEffect(resource, pose, ignoreDilation == true) end
end

local function stopWallSpark(side)
    local spark = climb.sparks[side]
    if not spark then return end
    pcall(function() spark.instance:Kill() end)
    climb.sparks[side] = nil
end

local function wallSpark(side, hold, tangent, elemental)
    stopWallSpark(side)
    local point = shifted(hold.point, hold.normal, .025)
    local direction = tangent and unit(shifted(hold.normal, tangent, 1.15)) or hold.normal
    if elemental and climb.weapon then
        local elem = bladeDamageElement(climb.weapon)
        if elem == 'physical' and thermalBladeSeen then elem = 'thermal' end
        climb.bladeElement = elem
    end
    local elemFx = elemental and climb.elementSlideFx and climb.bladeElement
        and climb.elementSlideFx[climb.bladeElement]
    local resource = elemFx or (tangent and climb.slideSparks or climb.impactSparks)
    local ok, spark = pcall(climbFx, resource, point, direction)
    if ok and spark then climb.sparks[side] = {instance=spark, remaining=(elemFx and .34 or .26)} end
    return ok and spark ~= nil
end

local function wallMark(hold, slide, direction)
    local material = hold.material
    if material and type(NameToString) == 'function' then
        local ok, name = pcall(NameToString, material)
        if ok then material = name end
    end
    local metal = tostring(material or ''):lower():find('metal', 1, true) ~= nil
    local resources = climb.markResources and climb.markResources[metal and 2 or 1]
    if not resources then return false end
    local axis = direction or (math.abs(hold.normal.z) > .8 and {x=0,y=1,z=0} or {x=0,y=0,z=-1})
    local transverse = unit(cross(hold.normal, axis))
    if not transverse then return false end
    local point = shifted(hold.point, hold.normal, .009)
    local ok, mark = pcall(climbFx, resources[slide and 2 or 1], point, transverse, hold.normal)
    if not ok or not mark then return false end
    if #climb.marks >= 72 then
        local old = table.remove(climb.marks, 1)
        pcall(function() old:Kill() end)
    end
    climb.marks[#climb.marks+1] = mark
    return true
end

local function ageWallSparks(dt)
    for side, spark in pairs(climb.sparks) do
        spark.remaining = spark.remaining-dt
        if spark.remaining <= 0 then stopWallSpark(side) end
    end
end

stopClimb = function()
    stopWallSpark(1)
    stopWallSpark(2)
    local okNowS, nowS = false, nil
    if finisher.realTime then okNowS, nowS = pcall(finisher.realTime) end
    local diveKeepsNoFall = finisher.airDive and finisher.airDive:needsNoFall((okNowS and nowS) or os.clock())
    if climb.noFallFxActive and not diveKeepsNoFall then
        local p = climb.player or (Game and Game.GetPlayer and Game.GetPlayer())
        if p and type(p.PCOMantisSetClimbNoFallFx) == 'function' then
            pcall(function() p:PCOMantisSetClimbNoFallFx(false) end)
        end
        climb.noFallFxActive = false
    end
    climb.noFallGrace = 0
    climb.carryLeft,climb.carrySide,climb.nativeBridge,climb.hybridSide=nil,nil,nil,nil
    if not climb.player then return end
    pcall(climb.step, climb.player, 0, {})
    climb.player, climb.sample = nil, nil
end

local function climbFeedback(player, side, hold, previous, action, dt, hit, loss, surface, queries)
    local location = hold or previous
    if action > 0 then
        local names = {'plant', 'slide_start', 'pull_out', 'lost_contact'}
        local reasons = {'tracking', 'ground', 'surface', 'reach'}
        log('event=climb_' .. names[action] .. ' side=' .. handNames[side]
            .. (hit and ' surface=' .. hit.source or '') .. (hold and hold.normal.z < -.36 and ' ceiling=true' or '')
            .. (loss and loss < 0 and ' reason=' .. (reasons[-loss] or 'unknown') or ''))
        if action ~= 4 and location then
            local cue = climb.sounds and climb.sounds[action]
            if playSound and cue then pcall(playSound, player, cue) end
            pulse(side)
            if action == 1 or action == 2 and not previous then
                local sparked = wallSpark(side, location, nil, action == 2)
                local marked = wallMark(location, false)
                if not climb.impactReported then
                    log('event=climb_impact_fx sparks=' .. tostring(sparked) .. ' mark=' .. tostring(marked))
                    climb.impactReported = true
                end
            end
        end
    end
    if not hold or hold.speed <= 0 then
        if not hold or previous and previous.speed > 0 then stopWallSpark(side) end
        return
    end
    if not surface then
        hold.markStation = hold.point
        if previous and previous.speed > 0 then stopWallSpark(side) end
        return
    end
    hold.scrape = math.max(0, (previous and previous.scrape or 0)-dt)
    hold.sound = math.max(0, (previous and previous.sound or 0)-dt)
    local station = previous and previous.speed > 0 and previous.markStation or previous and previous.point or hold.point
    local travel = subtract(hold.point, station)
    local distance = math.sqrt(dot(travel, travel))
    local tangent = distance > .02 and unit(shifted(travel, hold.normal, -dot(travel, hold.normal))) or nil
    hold.markStation = station
    local sameFace = not previous or (dot(previous.normal, hold.normal) > .94
        and math.abs(dot(subtract(hold.point, previous.point), hold.normal)) <= .055)
    if not sameFace or distance > .62 then
        hold.markStation = hold.point
        stopWallSpark(side)
        return
    end
    if tangent and distance >= .14 and math.abs(dot(travel, hold.normal)) <= .05 then
        local midpoint = shifted(station, travel, .5)
        local traced = climbRay(queries, shifted(midpoint, hold.normal, .055), shifted(midpoint, hold.normal, -.05), function(n, p)
            return dot(hold.normal, n) >= .94 and math.abs(dot(subtract(p, midpoint), hold.normal)) <= .025
        end, true)
        local marked = traced and wallMark(traced, true, tangent) or false
        hold.markStation = hold.point
        if not climb.trailReported then
            log('event=climb_trail_fx mark=' .. tostring(marked))
            climb.trailReported = true
        end
    elseif math.abs(dot(travel, hold.normal)) > .05 then
        hold.markStation = hold.point
    end
    if hold.scrape == 0 then
        if not climb.sparks[side] then wallSpark(side, hold, tangent or {x=0,y=0,z=-1}, true) end
        local hotSlide = finisher.heat and finisher.heat:heat(side) >= .50
        hold.scrape = hotSlide and (hold.speed >= 5.5 and .14 or .22) or (hold.speed >= 5.5 and .22 or .32)
    end
    if hold.sound == 0 and playSound and climb.sounds then
        if action == 0 then pcall(playSound, player, climb.sounds[2]) end
        hold.sound = .62
    end
end

local function probeClimbFoot(queries, hip, hold, side, movement)
    local n = hold.normal
    local across = unit({x=-n.y, y=n.x, z=0})
    local down = {x=0, y=0, z=-1}
    if valid(movement) then
        local tangent = shifted(movement, n, -dot(movement, n))
        local pace = math.sqrt(dot(tangent, tangent))
        if pace > .01 then
            local leading = shifted(hip, tangent, math.min(.17, .36/pace))
            leading.w = hip.w
            hip = leading
        end
    end
    local wallGap = math.max(0, dot(subtract(hip, hold.point), n)-.105)
    local stride = hip.w*.77
    local preferred = shifted(hip, down, clamp(math.sqrt(math.max(0, stride^2-wallGap^2))+.035, .42, .84))
    preferred = shifted(preferred, n, -dot(subtract(preferred, hold.point), n))
    preferred = shifted(preferred, across, side == 1 and -.07 or .07)
    local results = {}
    local function add(origin, destination)
        local hit = climbRay(queries, origin, destination, nil, true)
        if hit then results[#results+1] = hit end
    end
    -- Probe the wall at ankle height, then on either side for adjoining faces and downward for a lip.
    add(shifted(preferred, n, .50), shifted(preferred, n, -.24))
    local lower = shifted(preferred, down, .10)
    add(shifted(lower, n, .50), shifted(lower, n, -.24))
    local upper = shifted(preferred, down, -.13)
    add(shifted(upper, n, .50), shifted(upper, n, -.24))
    add(shifted(shifted(preferred, n, .38), across, -.22), shifted(shifted(preferred, n, -.16), across, .10))
    add(shifted(shifted(preferred, n, .38), across, .22), shifted(shifted(preferred, n, -.16), across, -.10))
    local outer = shifted(preferred, n, .07)
    add(shifted(outer, down, -.32), shifted(outer, down, .16))
    local outerToe = shifted(outer, across, side == 1 and -.10 or .10)
    add(shifted(outerToe, down, -.29), shifted(outerToe, down, .17))
    return preferred, results
end

local function updateClimbFeet(queries, result, holds, sample, dt)
    local leftWall = holds[1] and math.abs(holds[1].normal.z) <= .36 and holds[1]
    local rightWall = holds[2] and math.abs(holds[2].normal.z) <= .36 and holds[2]
    if not (leftWall or rightWall) then return end
    sample.footClock = (sample.footClock or 0)-dt
    local a, b = result[7], result[8]
    local leftReady, rightReady = valid(a) and a.w >= .25, valid(b) and b.w >= .25
    if sample.footClock > 0 or not (leftReady or rightReady) then return end
    sample.footClock = (sample.runWeight or 0)>.1 and .030 or .045
    local preferredLeft, preferredRight = {x=0,y=0,z=0}, {x=0,y=0,z=0}
    local left, right = {}, {}
    if leftReady then preferredLeft, left = probeClimbFoot(queries, a, leftWall or rightWall, 1, result[10]) end
    if rightReady then preferredRight, right = probeClimbFoot(queries, b, rightWall or leftWall, 2, result[10]) end
    local probes = {Vector4.new(#left, #right, 0, 0), climbRow(preferredLeft, 1), climbRow(preferredRight, 1)}
    for _, foot in ipairs({left, right}) do
        for _, hit in ipairs(foot) do
            probes[#probes+1] = climbRow(hit.point, 1)
            probes[#probes+1] = climbRow(hit.normal, 0)
        end
    end
    local accepted = climb.feet(probes)
    if accepted and not sample.feetReported then
        log('event=climb_foot_contact')
        sample.feetReported = true
    end
end

local function climbGrounded(queries, player)
    local ok, grounded = pcall(function()
        local p = player:GetWorldPosition()
        if not finitePosition(p) then return false end
        local a, b = {x=p.x,y=p.y,z=p.z+.095}, {x=p.x,y=p.y,z=p.z-.10}
        return climbRay(queries, a, b, function(n) return n.z >= .58 end, true) ~= nil
    end)
    return ok and grounded
end

local function nativeClimbing(player)
    local ok, mode = pcall(function()
        local defs = Game.GetAllBlackboardDefs().PlayerStateMachine
        local board = defs and Game.GetBlackboardSystem():GetLocalInstanced(player:GetEntityID(), defs)
        return board and board:GetInt(defs.LocomotionDetailed)
    end)
    return ok and (mode == 8 or mode == 9)
end

local function ledgeLanding(queries, origin, hold, player)
    if not finitePosition(origin) then return end
    local n = unit({x=hold.normal.x,y=hold.normal.y,z=0})
    if not n then return end
    local distance = dot(subtract(origin, hold.point), n)
    if distance < .06 or distance > 1.04 then return nil, 'wall_gap' end
    local up = {x=0,y=0,z=1}
    local rim = shifted(origin, n, -distance)
    rim.z = hold.point.z
    local function flat(normal) return normal.z >= .68 end
    local sideways = {x=-n.y,y=n.x,z=0}
    local function topAllowed(normal, point)
        local rise = point.z-origin.z
        return flat(normal) and rise >= .10 and rise <= 1.60
    end
    local nativeTop
    local ok, native = pcall(function() return queries:GetPlayerObstacleSystem():GetCurrentClimbInfo(player) end)
    if ok and native and (native.climbValid or native.vaultValid) then
        local geo = native.descResult
        local pos, face, normal = geo.topPoint, geo.collisionNormal, geo.topNormal
        if finitePosition(pos) and finitePosition(face) and finitePosition(normal) and topAllowed(normal, pos)
            and math.abs(dot(subtract(pos,rim),n)) <= .65 and dot(face,n) > .52
            and math.abs(dot(subtract(pos,rim),sideways)) <= .40 then
            nativeTop = {point=pos, depth=clamp(.42-dot(subtract(pos,rim),n), .42, .75), source='native'}
        end
    end
    local function checkLanding(top)
        local lane = clamp(dot(subtract(top.point,rim),sideways), -.31, .31)
        local lip = shifted(rim, sideways, lane)
        lip.z = top.point.z
        local landing = shifted(lip, n, -top.depth)
        local floor = climbRay(queries, shifted(landing, up, .27), shifted(landing, up, -.32), flat, true)
        if not floor or math.abs(floor.point.z-lip.z) > .24 then return nil, 'landing' end
        landing.z = floor.point.z
        for _, offset in ipairs({-.19,.19}) do
            local station = shifted(landing, sideways, offset)
            local support = climbRay(queries, shifted(station, up, .19), shifted(station, up, -.19), flat, true)
            if not support or math.abs(support.point.z-landing.z) > .13 then return nil, 'width' end
        end
        local clearance = math.max(lip.z, landing.z)
        local launch = {x=origin.x,y=origin.y,z=clearance}
        local crossEnd = {x=landing.x,y=landing.y,z=clearance}
        for _, height in ipairs({.28, .95, 1.61}) do
            if climbRay(queries, shifted(launch, up, height), shifted(crossEnd, up, height), nil, true) then return nil, 'passage' end
        end
        local head = shifted(origin, up, 1.66)
        if climbRay(queries, head, shifted(head, up, clearance-origin.z+.24), nil, true) then return nil, 'headroom' end
        landing.clearance = clearance-landing.z
        return landing, top.source
    end
    local reason = 'no_top'
    if nativeTop then
        local landing, why = checkLanding(nativeTop)
        if landing then return landing, why end
        reason = why
    end
    local handLane = clamp(dot(subtract(hold.point, rim), sideways), -.28, .28)
    for _, lane in ipairs({handLane, handLane+.17, handLane-.17}) do
        for _, depth in ipairs({.16,.31,.48,.62,.08,.77}) do
            local close = shifted(shifted(rim,n,-depth),sideways,lane)
            local high = {x=close.x,y=close.y,z=origin.z+1.77}
            local low = {x=close.x,y=close.y,z=origin.z+.08}
            local top = climbRay(queries, high, low, topAllowed, true)
            if top then
                top.depth, top.source = math.min(1.63-distance,math.max(.44,depth+.12)), 'rays'
                local landing, why = checkLanding(top)
                if landing then return landing, why end
                reason = why
            end
        end
    end
    return nil, reason
end

-- Avec une arme en main le port ne publie plus la trame cyberware. Reconstruire
-- uniquement le poignet libre, en coordonnées monde, avec la même horloge en ms.
function climb.freeFrame(player, hybrid)
    if not (rawHandWorld and finisher.realTime) then return end
    local side = hybrid.side
    local wrist = rawHandWorld(side-1)
    if not valid(wrist) or shared(trackedSlots[side]) < .5 then return end
    local prev = climb.sample and climb.sample.hands[side]
    local q = hybrid.rotation or prev and prev.rotation
    if not (q and finitePosition(q) and type(q.w)=='number') then return end
    local p = player:GetWorldPosition()
    local frame = {Vector4.new(2,0,0,0), climbRow(p, math.floor(finisher.realTime()*1000+.5)%16777216)}
    frame[2+side], frame[4+side] = wrist, Vector4.new(q.x,q.y,q.z,q.w)
    if not climb.freeReported then
        log('event=climb_hybrid_tracking side='..handNames[side]..' source=raw')
        climb.freeReported = true
    end
    return frame
end

-- `hybrid` (grimpe hybride) : {side, open, base, tip}. Seule la lame du bras libre compte, l'autre main tient
-- une arme ; sans ligne de lame (relais pendant le changement d'arme), la prise existante tient sans en planter.
local function updateClimb(player, dt, hybrid)
    ageWallSparks(dt)
    local frame = wallFrame()
    local raw=false
    -- Pendant la confirmation d'équipement le port peut publier une trame
    -- vide avant la première paire native. Seule la prise existante est relayée.
    local bridge=climb.nativeBridge
    if bridge and not hybrid then
        local side=bridge.side
        local validFrame=frame and frame[1] and frame[1].x==2 and frame[1][side==1 and 'y' or 'z']==2
            and valid(frame[2+side])
        bridge.left=bridge.left-dt
        if not validFrame and bridge.left>0 and climb.sample and climb.sample.holds[side] then
            hybrid={side=side,open=true}
        else
            climb.nativeBridge=nil
        end
    end
    if hybrid and not (frame and frame[1] and frame[1].x==2 and frame[2] and valid(frame[2+hybrid.side])) then
        frame = climb.freeFrame(player, hybrid)
        raw=true
    end
    local header, origin = frame and frame[1], frame and frame[2]
    if not header or header.x ~= 2 or not finitePosition(origin) or type(origin.w) ~= 'number'
        or (header.y ~= 2 and header.y ~= 0) or (header.z ~= 2 and header.z ~= 0) then
        if hybrid and not climb.hybridFrameLogged then
            -- Diagnostic casque : la trame cyberware doit rester publiée avec une arme en main.
            climb.hybridFrameLogged = true
            log(('event=climb_hybrid_frame_invalid family=%s left=%s right=%s'):format(tostring(header and header.x),
                tostring(header and header.y), tostring(header and header.z)))
        end
        stopClimb()
        return
    end
    local prior = climb.sample
    if prior and (prior.mounting or prior.holds[1] or prior.holds[2]) and nativeClimbing(player) then
        log('event=climb_ledge_handoff')
        stopClimb()
        return
    end
    local age = prior and (origin.w-prior.origin.w) % 16777216
    -- Ne pas soustraire l'horloge de la trame du port de celle de la main brute.
    local switched=prior and prior.raw~=raw
    if switched then age=nil end
    if age == 0 then
        prior.stale = prior.stale + dt
        if prior.stale > .085 then stopClimb() end
        return
    end
    if age and age > 90 then stopClimb(); prior, age = nil, nil end
    local queries = Game.GetSpatialQueriesSystem()
    if not queries then stopClimb(); return end
    local delta = age and age*.001 or math.min(dt, .09)
    local sample = {origin=origin, raw=raw, stale=0, holds={}, hands={}, footClock=prior and prior.footClock,
        feetReported=prior and prior.feetReported, ledgeClock=math.max(0,(prior and prior.ledgeClock or 0)-delta),
        ledgeLog=math.max(0,(prior and prior.ledgeLog or 0)-delta)}
    local zero = Vector4.new(0,0,0,0)
    local payload = {zero}
    sample.releaseTime=math.max(0,(prior and prior.releaseTime or 0)-delta)
    local first, needsGround = 7, sample.releaseTime>0
    local jumpEdge = climb.jumpPending ~= nil and (perf.elapsed - climb.jumpPending) <= .14
    if jumpEdge then climb.jumpPending = nil end
    for side, count in ipairs({header.y, header.z}) do
        local old = prior and prior.hands[side]
        local hold = prior and prior.holds[side]
        local wrist, rotation = frame[2+side], frame[4+side]
        local hand = {wrist=wrist, rotation=rotation, tip=count == 2 and frame[first+1], base=count == 2 and frame[first]}
        if hybrid then
            hand.base = side == hybrid.side and hybrid.base or false
            hand.tip = side == hybrid.side and hybrid.tip or false
        end
        local tracked = shared(trackedSlots[side]) > .5 and valid(wrist) and finitePosition(rotation)
        local grabbed = shared(grabSlots[side]) >= (old and old.grabbed and .42 or .62)
        hand.grabbed = grabbed
        local sliding = grabbed and shared(triggerSlots[side]) >= (old and old.slideRequested and .40 or .57)
        hand.slideRequested = sliding
        local deployed = tracked and valid(hand.tip) and valid(hand.base) and hands[side].goal == 1 and hands[side].progress >= .97
        if hybrid then
            deployed = tracked and side == hybrid.side and hybrid.open == true
                and (valid(hand.tip) and valid(hand.base) or hold ~= nil)
        end
        local velocity = zero
        if age and tracked and old and valid(old.wrist) then
            local move = subtract(subtract(wrist, old.wrist), subtract(origin, prior.origin))
            if dot(move, move) < .22^2 then velocity = scaled(move, 1/delta) end
        end
        local newIntent = hybrid and not old and deployed or old and not old.grabbed or sliding and not (old and old.slideRequested)
        hand.intent = grabbed and (sliding and .73 or newIntent and .56 or old and math.max(0,old.intent-delta) or 0) or 0
        local hit, slide
        if deployed and grabbed and hold and (sliding or hold.speed > 0) and math.abs(hold.normal.z) <= .36 then
            if hold.speed > 0 then
                slide=slideSurface(queries,hold,delta,age and subtract(origin,prior.origin))
            end
            needsGround = true
        elseif deployed and grabbed and not hold and hand.intent > 0
            and not (finisher.katanaPen and finisher.katanaPen:isActive(side)) then
            local otherHold = prior and prior.holds[3 - side]
            hit = climbImpact(queries, hand.base, hand.tip, old and old.tip, otherHold)
            needsGround = needsGround or hit ~= nil
        end
        sample.hands[side] = hand
        hand.impact = hit
        hand.slideContact = slide
        hand.hitSeen = hit ~= nil or not newIntent and old and old.hitSeen
        hand.reportClock = math.max(0, (old and old.reportClock or 0)-delta)
        if grabbed and not hold and old and old.intent > 0 and hand.intent == 0 and hand.reportClock == 0 then
            log('event=climb_grip_miss side=' .. handNames[side] .. ' reason=' .. (not deployed and 'blade_not_ready'
                or hand.hitSeen and 'approach' or 'no_wall'))
            hand.reportClock = .85
        end
        first = first+count
        payload[#payload+1] = Vector4.new(tracked and 1 or 0, deployed and 1 or 0, grabbed and 1 or 0, sliding and 1 or 0)
        payload[#payload+1] = hand.base or zero
        payload[#payload+1] = hand.tip or zero
        payload[#payload+1] = wrist or zero
        -- Une seule paire d’axes logiques, quelle que soit la main qui porte la lame.
        local axis=side==1 and 'MoveX' or 'MoveY'
        local value=climb[axis]
        payload[#payload+1] = climbRow(velocity, value and perf.elapsed-value.time<=.25 and value.input or 0)
        payload[#payload+1] = hit and climbRow(hit.point, 1) or zero
        local normalW = side == 1 and jumpEdge and 1 or 0
        payload[#payload+1] = hit and climbRow(hit.normal, normalW) or (normalW > 0 and Vector4.new(0, 0, 0, normalW) or zero)
        payload[#payload+1] = slide and climbRow(slide.point, 1) or zero
        payload[#payload+1] = slide and climbRow(slide.normal, 0) or zero
        payload[#payload+1] = rotation or zero
        local liveVelocity = tracked and (grabbed or hold) and handMotion(side-1, false)
        payload[#payload+1] = valid(liveVelocity) and liveVelocity or zero
    end
    local landing, rejected, landingSource
    if prior and valid(prior.bodyVelocity) and prior.bodyVelocity.z > .18 then
        sample.ledgeIntent = .26
    else
        sample.ledgeIntent = math.max(0, (prior and prior.ledgeIntent or 0)-delta)
    end
    if prior and sample.ledgeIntent > 0 and not prior.mounting and sample.ledgeClock == 0 then
        sample.ledgeClock = .055
        for side = 1, 2 do
            local hold = prior.holds[side]
            local hand = sample.hands[side]
            if hold and hold.speed <= 0 and math.abs(hold.normal.z) <= .36 and hand.grabbed and not hand.slideRequested then
                local reason
                local feet = valid(prior.capsule) and prior.capsule or player:GetWorldPosition()
                landing, reason = ledgeLanding(queries, feet, hold, player)
                if landing then landingSource = reason; break end
                rejected = rejected or reason
            end
        end
    end
    payload[#payload+1] = landing and climbRow(landing, 1+landing.clearance) or zero
    local slideCruise = clamp((finisher.climbSlideSpeed or 55) * .1, 2.5, 10.0)
    payload[1] = Vector4.new(1, needsGround and climbGrounded(queries, player) and 1 or 0, slideCruise,
        finisher.backflipAvailable and finisher.climbBackflip ~= false and 1 or 0)
    climb.player = player
    local result = climb.step(player, delta, payload)
    local status = result and result[1]
    if not valid(status) then stopClimb(); return end
    sample.bodyVelocity = result[10]
    sample.capsule = result[11]
    local mantle = result[9]
    local travel = result[12]
    sample.wallSpeed = valid(mantle) and mantle.z or 0
    sample.runWeight = finitePosition(travel) and clamp(travel.w,0,1) or 0
    local running = math.abs(sample.wallSpeed)>.4
    local wasRunning = prior and math.abs(prior.wallSpeed or 0)>.4
    if running and not wasRunning then
        log(('event=wallrun_start source=%s speed=%.2f hybrid=%s'):format(
            travel and travel.w>1.5 and 'catch' or 'stick',sample.wallSpeed,tostring(hybrid~=nil)))
    elseif wasRunning and not running then
        sample.releaseTime=.24
        log('event=wallrun_end')
    end
    sample.mounting = valid(mantle) and mantle.y > .5
    if sample.ledgeLog == 0 and (rejected or landing and not sample.mounting) then
        log('event=climb_ledge_rejected reason=' .. (landing and 'capsule' or rejected))
        sample.ledgeLog = .45
    end
    if valid(mantle) and mantle.x > 0 then
        local phases = {'started','finished','blocked'}
        log('event=climb_ledge_' .. phases[mantle.x] .. (mantle.x == 1 and ' source=' .. (landingSource or 'unknown') or ''))
        if mantle.x == 1 then
            if playSound then pcall(playSound, player, climb.ledgeCue) end
            pulse(1)
            pulse(2)
        end
    end
    for side = 1, 2 do
        local point, normal = result[2*side], result[2*side+1]
        local old = prior and prior.holds[side]
        local hand = sample.hands[side]
        local hold = valid(point) and {point=point, normal=normal, speed=normal.w > .5 and status.z or 0,
            material=hand.impact and hand.impact.material or old and old.material} or nil
        if hold and hold.speed>0 and finitePosition(travel) and (sample.runWeight>0 or running) then
            -- Le solveur donne la vitesse sur le plan de la paroi, sans la correction vers le mur.
            hold.scrapeVelocity=shifted(travel,normal,-dot(travel,normal))
        end
        sample.holds[side] = hold
        climbFeedback(player, side, hold, old, side == 1 and status.x or status.y, delta, hand.impact, normal.w,
            hand.slideContact, queries)
    end
    climb.sample = sample
    -- W = 2 : salto arrière à deux lames. W = 3 : saut projeté depuis un mur ou un wall run (bouton Saut).
    local launch = result[6]
    local backflip = valid(launch) and launch.w > 1.5 and launch.w < 2.5
    local wallJump = valid(launch) and launch.w > 2.5
    if backflip then
        climb.noFallGrace = math.max(climb.noFallGrace or 0, math.max(0, launch.z)/9.81 + .30 + .90)
    elseif wallJump then
        climb.noFallGrace = math.max(climb.noFallGrace or 0, .35)
    end
    local onWallNow = sample.mounting or sample.holds[1] ~= nil or sample.holds[2] ~= nil
    local slidingNow = (sample.holds[1] and sample.holds[1].speed > 0)
        or (sample.holds[2] and sample.holds[2].speed > 0)
    if (onWallNow or valid(launch)) and type(player.PCOMantisResetWallAirJump) == 'function' then
        pcall(function() player:PCOMantisResetWallAirJump() end)
    end
    if slidingNow then
        climb.noFallGrace = .45
    elseif onWallNow then
        climb.noFallGrace = math.max(climb.noFallGrace or 0, .20)
    elseif jumpEdge and not wallJump then
        -- Un double saut en plein vol reprend immédiatement la physique d'air native.
        climb.noFallGrace = 0
    else
        climb.noFallGrace = math.max(0, (climb.noFallGrace or 0) - delta)
    end
    local okNowC, nowC = false, nil
    if finisher.realTime then okNowC, nowC = pcall(finisher.realTime) end
    local diveNeedsNoFall = finisher.airDive and finisher.airDive:needsNoFall((okNowC and nowC) or os.clock())
    local suppressFallFx = onWallNow or (climb.noFallGrace or 0) > 0 or diveNeedsNoFall == true
    if type(player.PCOMantisSetClimbNoFallFx) == 'function'
        and (suppressFallFx ~= (climb.noFallFxActive == true) or slidingNow or backflip or wallJump) then
        pcall(function() player:PCOMantisSetClimbNoFallFx(suppressFallFx) end)
        climb.noFallFxActive = suppressFallFx
    end
    if valid(launch) then
        local launchSource = backflip and 'backflip' or wallJump and 'wall_jump' or 'grip_release'
        log(string.format('event=climb_launch speed_mps=%.2f vertical_mps=%.2f source=%s',
            math.sqrt(dot(launch, launch)), launch.z, launchSource))
        if wallJump then
            if playSound and climb.ledgeCue then pcall(playSound, player, climb.ledgeCue) end
            for side = 1, 2 do
                if prior and prior.holds[side] then pulse(side) end
            end
        end
    end
    if backflip then
        log(string.format('event=climb_backflip vertical_mps=%.2f grace_s=%.2f', launch.z, climb.noFallGrace))
        if finisher.startBackflipSpin then finisher.startBackflipSpin(player, math.max(0, launch.z)/9.81 + .30) end
        if playSound then
            if climb.ledgeCue then pcall(playSound, player, climb.ledgeCue) end
            if climb.flipCue then pcall(playSound, player, climb.flipCue) end
        end
        pulse(1)
        pulse(2)
    end
    updateClimbFeet(queries, result, sample.holds, sample, delta)
end

-- V dégaine pendant qu'une lame tient le mur : la prise du bras libre passe à la grimpe hybride. Le relais
-- (`carryLeft`, en secondes de jeu) couvre le changement d'arme, avant que la lame hybride ne soit sortie.
climb.beginCarry = function(scene)
    local sample = climb.sample
    if scene or not (climb.step and sample and finisher.hybrid and finisher.hybridEnabled ~= false) then return false end
    local okSide, inLeft = false, false
    if finisher.weaponInLeftHand then okSide, inLeft = pcall(finisher.weaponInLeftHand) end
    local side = okSide and inLeft == true and 2 or 1
    if not sample.holds[side] then return false end
    climb.carryLeft, climb.carrySide,climb.nativeBridge = .8, side,nil
    log('event=climb_hybrid_carry side=' .. handNames[side])
    return true
end

-- Pas de grimpe des lames Mantis. Le moteur lâche la prise si aucun pas n'arrive pendant 100 ms.
local function stepClimb(player, dt)
    climb.retry = math.max(0, (climb.retry or 0)-dt)
    if climb.retry > 0 then return end
    local ok, failure = pcall(updateClimb, player, dt)
    if not ok then
        stopClimb()
        climb.retry = .35
        local message = tostring(failure):gsub('[%c]', ' ')
        if climb.lastFault ~= message then log('event=climb_retry message=' .. message) end
        climb.lastFault = message
    end
end

-- Grimpe hybride, une lame : plante, tient, glisse et se lance comme la grimpe native ; le salto arrière reste
-- réservé aux deux lames. Retourne vrai tant qu'elle tourne. `blade` porte la ligne de lame du bras libre.
climb.updateHybrid = function(player, dt, scene, side, blade, open, recovering)
    climb.carryLeft = math.max(0, (climb.carryLeft or 0)-dt)
    local carrying = climb.carryLeft > 0
    local sample = climb.sample
    local holding = sample ~= nil and (sample.holds[1] ~= nil or sample.holds[2] ~= nil)
    side = side or carrying and climb.carrySide or nil
    local allowed = climb.step and wallFrame and side and not scene and dt <= .10 and not finisher.run
        and not (finisher.airDive and finisher.airDive:isActive())
    if not allowed or not (open or carrying and holding or recovering and sample and sample.holds[side]) then
        if climb.hybridSide then
            log('event=climb_hybrid_end side=' .. handNames[climb.hybridSide] .. ' holding=' .. tostring(holding))
            climb.hybridSide = nil
        end
        if climb.player then stopClimb() end
        return false
    end
    local override = {side=side, open=true}
    if open and blade and Vector4 then
        local base, tip = blade.climbBase or blade.base, blade.climbTip or blade.tip
        override.base = Vector4.new(base.x, base.y, base.z, 1)
        override.tip = Vector4.new(tip.x, tip.y, tip.z, 1)
        override.rotation = blade.handRotation
    end
    if climb.hybridSide ~= side then
        climb.hybridSide = side
        log('event=climb_hybrid side=' .. handNames[side] .. ' blade=' .. tostring(override.tip ~= nil))
    end
    climb.retry = math.max(0, (climb.retry or 0)-dt)
    if climb.retry == 0 then
        local ok, failure = pcall(updateClimb, player, dt, override)
        if not ok then
            stopClimb()
            climb.retry = .35
            local message = tostring(failure):gsub('[%c]', ' ')
            if climb.lastFault ~= message then log('event=climb_retry message=' .. message) end
            climb.lastFault = message
        end
    end
    return true
end

-- Coup de grâce Mantis : une fonction à part, car Lua 5.1 et LuaJIT limitent chaque fonction à 200 variables
-- locales, et le corps du fichier en approchait.
;(function()
    local Combo = finisher.combosAvailable and require('finisher_combo')
    local Resistance = finisher.combosAvailable and require('finisher_resistance')
    local Gestures = finisher.combosAvailable and require('finisher_gestures')
    local Target = finisher.combosAvailable and require('finisher_target')
    finisher.wounds = finisher.combosAvailable and require('finisher_wounds')
    -- Robots, androïdes, drones et mechas ne saignent pas : étincelles à la place du sang et des plaies de chair.
    function finisher.bleeds(npc)
        if not npc then return true end
        local okId, id = pcall(function() return tostring(npc:GetEntityID().hash) end)
        local known = finisher.metal
        if okId and known and known[id] ~= nil then return not known[id] end
        local ok, hardness = pcall(function() return npc:PCOMantisBodyHardness() end)
        if not ok or type(hardness) ~= 'number' then return true end
        if okId then
            if not known or finisher.metalCount >= 200 then known, finisher.metal, finisher.metalCount = {}, {}, 0 end
            finisher.metal[id], finisher.metalCount = hardness >= 2, finisher.metalCount+1
        end
        return hardness < 2
    end
    if finisher.wounds then finisher.wounds.bleeds = finisher.bleeds end
    function finisher.stain(npc, side, amount, now)
        if finisher.blood and finisher.bleeds(npc) then finisher.blood:addBlood(side, amount, now) end
    end
    function finisher.spray(npc, point, dir, up, ignoreDilation)
        local resource = finisher.contactFx
        if not finisher.bleeds(npc) then resource = climb.impactSparks end
        if resource then pcall(climbFx, resource, point, dir, up, ignoreDilation) end
    end
    -- Horloge des lames : celle du katana, sinon le temps réel.
    function finisher.bladeNow(fallback)
        if finisher.katana then return finisher.katana.now end
        local ok, now = pcall(function() return finisher.realTime() end)
        return ok and now or fallback
    end
    if finisher.wounds then finisher.wounds.log = log end
    local comboSeconds = 58
    local Cues = require('finisher_cues')
    local cueScale = 1.8
    -- Combat physique : réaction sur place et arrêt sur image au contact d'une lame, en combat ordinaire seulement.
    local Impact = require('impact')
    Impact.log = function(message) log(message) end

    local function enabledHands()
        local k=finisher.katana
        if k then return k.deployed[1],k.deployed[2] end
        return (hands[1].goal == 1 and hands[1].progress >= .97), (hands[2].goal == 1 and hands[2].progress >= .97)
    end

    local function geometry(readFrame)
        local k=finisher.katana
        if k then return k.blades,k.stamp,k.origin end
        local frame = readFrame()
        local header, origin = frame and frame[1], frame and frame[2]
        if not header or header.x ~= 2 or not finitePosition(origin) or type(origin.w) ~= 'number' then return end
        local out = {}
        local first = 7
        for side, count in ipairs({header.y, header.z}) do
            if count ~= 0 and count ~= 2 then return end
            if count == 2 and valid(frame[first]) and valid(frame[first+1]) then
                out[side] = {base=frame[first], tip=frame[first+1], wrist=frame[2+side]}
            end
            first = first+count
        end
        return out, origin.w, origin
    end

    local function directionTo(from, to)
        local v = subtract(to, from)
        return unit({x=v.x,y=v.y,z=0}), math.sqrt(v.x^2+v.y^2), v.z
    end

    local function slotPoint(target, slot)
        local ok, point = pcall(function()
            local slots = target:GetSlotComponent()
            if not slots then return end
            local found, transform = slots:GetSlotTransform(slot)
            if found and transform then
                local position = WorldPosition.ToVector4(WorldTransform.GetWorldPosition(transform))
                if finitePosition(position) then return position end
            end
        end)
        return ok and point or nil
    end

    local function strikePoint(target)
        local point = slotPoint(target, finisher.chestSlot)
        if point then return point end
        local pos = target:GetWorldPosition()
        return Vector4.new(pos.x,pos.y,pos.z+1.13,1)
    end

    local function headsetAim()
        if not finisher.headPosition or not finisher.headRotation then return end
        local origin, q = finisher.headPosition(), finisher.headRotation()
        if not valid(origin) or not q or type(q.r) ~= 'number' then return end
        local i,j,k,r = q.i,q.j,q.k,q.r
        if i*i+j*j+k*k+r*r < .5 then return end
        local direction = {x=2*(i*j-r*k), y=1-2*(i*i+k*k), z=2*(j*k+r*i)}
        return origin, unit(direction)
    end

    local function eligibleTarget(player, target)
        return target and target:IsA('NPCPuppet') and target:IsHumanoid() and target:IsActive()
            and not Impact.mounted(target) and not Impact.downed(target)
            and not (finisher.katanaPen and finisher.katanaPen:yieldsNpc(tostring(target:GetEntityID().hash)))
            and not target:IsBoss() and not target:IsMaxTac() and player:HasFinisherAvailable()
            and PlayerDevelopmentSystem.GetData(player):IsNewPerkBought(finisher.perk) >= 3
            and finisher.eligible:Test(player, target)
    end

    local function targetInView(queries, origin, aim, target)
        local point = strikePoint(target)
        local offset = subtract(point, origin)
        local direction = unit(offset)
        if not direction or dot(offset,offset) > 4.55^2 then return end
        local score = dot(aim,direction)
        if score >= .92 and not climbRay(queries, origin, point, nil, true) then return score end
    end

    local function findTargetInFrustum(targeting, player, queries, origin, aim)
        if not (TargetSearchQuery and TargetingSet and TS_TargetPartInfo) then return end
        local query = TargetSearchQuery.new()
        query.testedSet, query.maxDistance, query.filterObjectByDistance = TargetingSet.Frustum, 4.55, true
        query.includeSecondaryTargets, query.ignoreInstigator = false, true
        local result, parts = targeting:GetTargetParts(player, query)
        parts = parts or result
        if type(parts) ~= 'table' then return end
        local best, bestScore, seen = nil, 0, {}
        for _, part in ipairs(parts) do
            local component = TS_TargetPartInfo.GetComponent(part)
            local actor = component and component:GetEntity()
            local id = actor and tostring(actor:GetEntityID().hash)
            if id and not seen[id] then
                seen[id] = true
                if eligibleTarget(player, actor) then
                    local score = targetInView(queries, origin, aim, actor)
                    if score and score > bestScore then best, bestScore = actor, score end
                end
            end
        end
        return best
    end

    local function scanTarget(player, stamp)
        local targeting = Game.GetTargetingSystem()
        local direct = targeting:GetLookAtObject(player, true, false)
        local origin, aim = headsetAim()
        local queries = origin and aim and Game.GetSpatialQueriesSystem()
        if queries and TraceResult and queries.SyncRaycastByQueryPreset then
                local hit, result = queries:SyncRaycastByQueryPreset(climbRow(origin,1),
                    climbRow(shifted(origin,aim,4.55),1), finisher.meleePreset, false, false)
                local actor = hit and result and TraceResult.GetHitEntity(result)
                if eligibleTarget(player, actor) and not climbRay(queries, origin, strikePoint(actor), nil, true) then
                    finisher.targetSeenAt = stamp
                    return actor
                end
        end
        if eligibleTarget(player, direct) then
            finisher.targetSeenAt = stamp
            return direct
        end
        local prior = finisher.target
        -- Preserve a gesture through a brief gap in the reticle query. The old target still
        -- has to be in view, reachable and eligible. A different qualifying target wins above.
        if prior and finisher.targetSeenAt and (stamp-finisher.targetSeenAt)%16777216 <= 430
            and queries and eligibleTarget(player, prior) then
            if targetInView(queries, origin, aim, prior) then
                return prior
            end
        end
        if queries then
            local ok, candidate = pcall(findTargetInFrustum, targeting, player, queries, origin, aim)
            if ok and candidate then finisher.targetSeenAt = stamp; return candidate end
        end
    end

    local function highlight(target, data, apply)
        local event = NewObject('ForceVisionApperanceEvent')
        event.forcedHighlight, event.apply = data, apply
        target:QueueEvent(event)
    end

    local function selectTarget(player, target)
        local id = target and tostring(target:GetEntityID().hash)
        if finisher.targetId == id then return end
        if finisher.outline then pcall(highlight, finisher.target, finisher.outline, false) end
        finisher.target, finisher.targetId, finisher.outline = target, id, nil
        finisher.stroke, finisher.previous = nil, nil
        if target then
            log('event=finisher_target_acquired')
            if finisher.combatIndicators and finisher.outlineEnabled and EFocusOutlineType and EFocusForcedHighlightType and EPriority then
                pcall(function()
                    local data = NewObject('FocusForcedHighlightData')
                    data.sourceID, data.sourceName = player:GetEntityID(), finisher.markerName
                    data.outlineType, data.highlightType, data.priority = EFocusOutlineType.HOSTILE, EFocusForcedHighlightType.INVALID, EPriority.High
                    data.inTransitionTime, data.outTransitionTime = .06, .12
                    data.isRevealed, data.isSavable = false, false
                    highlight(target, data, true)
                    finisher.outline = data
                end)
            end
        end
    end

    local function cardVisibility(card, visible)
        if card.shown == visible then return end
        card.canvas:SetVisible(visible)
        card.shown = visible
        if not visible then card.anchorAt = nil end
    end

    local function cardHide()
        local card = finisher.card
        if not card then return end
        card.target, card.targetKey = nil, nil
        pcall(cardVisibility, card, false)
    end

    function finisher.dropCombatCue()
        local card = finisher.card
        finisher.card = nil
        perf.hud.nextProbe = 0
        if not card then return end
        pcall(cardVisibility, card, false)
        pcall(function() card.window:RemoveChild(card.canvas) end)
    end

    local function cardBuild(window)
        local card = Cues.build(window, cueScale)
        perf.hud.builds = perf.hud.builds + 1
        finisher.card = card
        return card
    end

    local function drawGlyph(card, kind, side, phase, final, engage)
        local dynamic = kind ~= 'ready' and kind ~= 'confirm' and kind ~= 'wrong' and kind ~= 'dash' and kind ~= 'dual'
        local frame = dynamic and Cues.frameIndex(phase) or 0
        local tier = dynamic and Cues.engageTier(engage) or 0
        local color, opacity = finisher.cueColor or 1, finisher.cueOpacity or 1
        local glyph = card.glyph
        if glyph and glyph.kind == kind and glyph.side == side and glyph.frame == frame and glyph.final == final
            and glyph.tier == tier and glyph.color == color and glyph.opacity == opacity then return end
        local preset = Cues.PRESETS[color] or Cues.PRESETS[1]
        perf.hud.glyphWrites = perf.hud.glyphWrites + Cues.apply(card,
            Cues.layout(kind, side, phase, final, engage), preset.rgb, opacity)
        card.glyph = {kind=kind, side=side, frame=frame, final=final, tier=tier, color=color, opacity=opacity}
    end

    -- `height` : décalage de la zone visée (Cues.ZONE) ; `final` : losange rouge du dernier geste.
    -- `chestPos` : buste déjà relevé dans la trame pour éviter un second GetSlotTransform.
    -- `engage` : proximité/réactivité de la lame attendue [0..1] (accélère et éclaire le repère).
    local function cardDraw(target, kind, side, phase, player, contact, height, final, chestPos, engage)
        if not finisher.combatIndicators or not perf.playing then return end
        if not (finisher.ink and finisher.project and finisher.anchor and inkCanvas) then return end
        local ok, failure = pcall(function()
            local now, hud, card = perf.elapsed, perf.hud, finisher.card
            local targetKey = card and card.target == target and card.targetKey or tostring(target:GetEntityID().hash)
            local changed = card and (card.kind ~= kind or card.side ~= side or card.targetKey ~= targetKey)
            if card then card.target = target end
            if card and not changed and now < card.projectAt then
                if card.shown then drawGlyph(card, kind, side, phase, final, engage) end
                return
            end
            if card then
                card.targetKey, card.kind, card.side, card.projectAt = targetKey, kind, side, now + .05
            elseif now < hud.nextProbe then
                return
            end
            local point = contact and climbRow(contact,1) or climbRow(chestPos or strikePoint(target),1)
            if player and kind ~= 'ready' and not contact then
                -- Repère ancré dans l'espace du joueur, sur l'axe vers le buste (Cues.place).
                local origin = player:GetWorldPosition()
                local axis = directionTo(origin, target:GetWorldPosition())
                if axis then
                    local placed = Cues.place(origin, {x=axis.y, y=-axis.x}, point, 0)
                    point = Vector4.new(placed.x, placed.y, placed.z+.10+(height or 0), 1)
                end
            end
            local screen = finisher.project(point)
            hud.projections = hud.projections + 1
            if not valid(screen) or math.abs(screen.x) > .94 or math.abs(screen.y) > .94 then
                if card then cardVisibility(card, false) else hud.nextProbe = now + .05 end
                return
            end
            if not card then
                hud.nextProbe = now + .25
                hud.lookups = hud.lookups + 1
                local layer = finisher.ink(finisher.hudLayer)
                local window = layer and layer:GetVirtualWindow()
                if not window then return end
                card = cardBuild(window)
                card.target, card.targetKey, card.kind, card.side, card.projectAt = target, targetKey, kind, side, now + .05
            end
            if not card.size or now >= card.sizeAt then
                card.size, card.sizeAt = card.window:GetSize(), now + .5
            end
            local x, y = (screen.x+1)*card.size.X*.5, (screen.y+1)*card.size.Y*.5
            local moved = not card.x or math.abs(x-card.x) > 5 or math.abs(y-card.y) > 5
            if moved then
                card.canvas:SetTranslation(Vector2.new({X=x-160*cueScale, Y=y-80*cueScale}))
                hud.positions = hud.positions + 1
                card.x, card.y = x, y
            end
            local a = card.anchor
            -- The port expires stereo depth after one second even if the cue stays still.
            if moved or changed or not card.anchorAt or now >= card.anchorAt
                or (point.x-a.x)^2+(point.y-a.y)^2+(point.z-a.z)^2 > .0004 then
                finisher.anchor(card.canvas, point)
                hud.anchors = hud.anchors + 1
                card.anchor, card.anchorAt = point, now + .45
            end
            drawGlyph(card, kind, side, phase, final, engage)
            cardVisibility(card, true)
        end)
        if not ok then
            finisher.dropCombatCue()
            log('event=finisher_hud_unavailable message=' .. tostring(failure):gsub('[%c]', ' '))
            finisher.ink = nil
        end
    end

    local function hint(run)
        -- La pulsation générique des deux mains écraserait le retour de contact du combo libre.
        if run.combo and run.combo.free and finisher.resistance then return end
        local step = run.combo and run.combo:expected()
        if not step then return end
        if step.side == 1 or step.side == 2 then pulse(step.side) else pulse(1); pulse(2) end
    end

    -- Gel des autres personnages : chacun reçoit sa propre dilatation, absolue, car le monde ne peut pas rester gelé.
    -- Le moteur n'a qu'une horloge pour la physique et ses effets : un membre tranché, la giclée de la plaie et la chute
    -- tournent à la vitesse du monde. Sous le gel à 4 %, un bras coupé restait suspendu jusqu'au dégel (diagnostic du
    -- 10 décembre). Le monde passe donc au ralenti du combo, et seuls les personnages sont gelés.
    local STILL_RADIUS, STILL_SCAN = 40, .5

    local function releaseStill(actor,curve)
        if not actor then return end
        pcall(function()
            if not actor.HasIndividualTimeDilation or actor:HasIndividualTimeDilation(finisher.stillReason) then
                actor:UnsetIndividualTimeDilation(curve)
            end
        end)
    end

    local function mayFreeze(actor)
        return actor:IsA('NPCPuppet') and not actor:IsDead() and not Impact.inTransit(actor)
            and not Impact.downed(actor) and actor:IsActive()
    end

    local function slowOther(run,actor)
        -- Limite de secours en temps réel, renouvelée pendant le combo uniquement.
        actor:SetIndividualTimeDilation(finisher.stillReason,run.stillRate,1.5,finisher.none,finisher.none,true,true)
    end

    local function freezeOthers(run)
        if not run.still then return end
        local scan=not run.stillScanAt or run.clock>=run.stillScanAt
        if scan or not run.stillCheck or run.clock>=run.stillCheck then
            run.stillCheck=run.clock+.10
            for id,actor in pairs(run.still) do
                if actor then
                    local ok,keep=pcall(mayFreeze,actor)
                    if not ok or not keep then
                        releaseStill(actor,finisher.none)
                        run.still[id]=false
                        log('event=finisher_other_released npc='..id..' reason=state')
                    elseif scan then
                        if not pcall(slowOther,run,actor) then
                            releaseStill(actor,finisher.none)
                            run.still[id]=false
                        end
                    end
                end
            end
        end
        if not scan then return end
        run.stillScanAt = run.clock+STILL_SCAN
        if not (TargetSearchQuery and TargetingSet and TS_TargetPartInfo) then return end
        local query = TargetSearchQuery.new()
        query.testedSet, query.maxDistance, query.filterObjectByDistance = TargetingSet.Complete, STILL_RADIUS, true
        query.includeSecondaryTargets, query.ignoreInstigator = false, true
        local ok, result, parts = pcall(function() return Game.GetTargetingSystem():GetTargetParts(run.player, query) end)
        parts = ok and (parts or result)
        if type(parts) ~= 'table' then return end
        local okId, targetId = pcall(function() return tostring(run.target:GetEntityID().hash) end)
        local added = 0
        for _, part in ipairs(parts) do
            local component = TS_TargetPartInfo.GetComponent(part)
            local actor = component and component:GetEntity()
            local id = actor and tostring(actor:GetEntityID().hash)
            if id and id ~= (okId and targetId) and run.still[id] == nil then
                local alive = pcall(function()
                    if not mayFreeze(actor) then error('skip') end
                    -- Essai du 10 décembre : des passants « téléportés » à la fin du combo. La foule suit sa propre
                    -- simulation ; figée seule, elle sautait à sa place au dégel. Elle reste au ralenti du monde.
                    local okCrowd, crowd = pcall(function() return actor:IsCrowd() end)
                    if okCrowd and crowd then run.crowdSkipped = (run.crowdSkipped or 0)+1; error('crowd') end
                    slowOther(run,actor)
                end)
                run.still[id] = alive and actor or false
                if alive then added = added+1 end
            end
        end
        if added > 0 then
            run.stillCount = (run.stillCount or 0)+added
            log(('event=finisher_others_frozen added=%d total=%d rate=%.4f crowd_skipped=%d'):format(added, run.stillCount,
                run.stillRate, run.crowdSkipped or 0))
        end
    end

    local function releaseOthers(run)
        local still = run.still
        run.still = nil
        local watch = finisher.after
        for _, actor in pairs(still or {}) do
            -- Reprise en douceur : un personnage relâché d'un coup semblait se téléporter.
            if actor then
                releaseStill(actor,finisher.easeOut)
                -- Suivi 2 s après le dégel : un saut d'une image à l'autre est journalisé (finisher_after_npc_jump).
                local okPos, pos = pcall(function() return actor:GetWorldPosition() end)
                if watch and okPos and pos and #(watch.others or {}) < 24 then
                    watch.others = watch.others or {}
                    watch.others[#watch.others+1] = {actor=actor, pos=pos}
                end
            end
        end
    end

    local function thaw(run)
        releaseOthers(run)
        if run.timeSystem then
            pcall(function() run.timeSystem:UnsetTimeDilation(finisher.worldReason, finisher.none) end)
            pcall(function() run.timeSystem:UnsetTimeDilationOnLocalPlayerZero(finisher.playerReason, finisher.none) end)
            run.timeSystem = nil
        end
        pcall(Target.setRate, run.target, 1, run.hitStopUntil ~= nil)
    end

    function finisher.holdBlade(player, side, mode, point, axis, duration)
        if not (finisher.bladeHold and player) then return false end
        local p = point or finisher.zero
        local a = axis and climbRow(axis, 0) or finisher.axisDefault
        local ok, result = pcall(finisher.bladeHold, player, side, mode, p, a, duration or .1)
        return ok and result == true
    end

    function finisher.leanStop(side, reason)
        local lean = finisher.bodyLean
        if lean then pcall(lean.stop, lean, side, reason) end
    end

    function finisher.stop(reason)
        local run = finisher.run
        local lodged = run and run.lodged
        -- Une lame laissée dans le corps garde sa prise : le suivi ordinaire la reprend à l'image suivante.
        for side = 1, run and 2 or 0 do
            if not (lodged == 3 or lodged == side) then finisher.leanStop(side, 'combo_stop') end
        end
        if run and finisher.flushStats then finisher.flushStats(true) end
        -- Le retour des bras après un combo ne doit pas relancer un autre coup de grâce.
        if run and finisher.realTime then
            local ok, now = pcall(finisher.realTime)
            if ok and now then
                finisher.calmUntil = now+1.5
                -- Essai casque 0.8.0 : V « téléporté en arrière » en fin de combo, cause non identifiée. Pendant 3 s,
                -- les sauts du corps et de la tête sont journalisés pour la localiser.
                local okBody, body = pcall(function() return run.player:GetWorldPosition() end)
                local okHead, head = pcall(function() return Game.VRViewWorldPos() end)
                local okFoe, foe = pcall(function() return run.target:GetWorldPosition() end)
                finisher.after = {since=now, reason=reason, body=okBody and body or nil, head=okHead and head or nil,
                    target=reason == 'complete' and not lodged and run.target or nil, startBody=okBody and body or nil,
                    startHead=okHead and head or nil, foe=okFoe and foe or nil}
            end
        end
        finisher.run, finisher.stroke, finisher.previous, finisher.scanAt, finisher.targetSeenAt = nil, nil, nil, nil, nil
        if finisher.target then selectTarget(run and run.player, nil) end
        cardHide()
        if not run then return end
        if lodged then
            -- 1 = gauche, 2 = droite, 3 = les deux lames restent plantées.
            if lodged < 3 then finisher.holdBlade(run.player, 2-lodged, 0) end
        else finisher.holdBlade(run.player, -1, 0) end
        pcall(finisher.contacts, false)
        if run.positioning then pcall(finisher.approach, run.player, 0, finisher.zero) end
        if run.held then pcall(Target.release, run.target) end
        thaw(run)
        local st = run.stats or {}
        log(('event=finisher_strike_summary absent=%d wide=%d aimless=%d miss=%d wall=%d hit=%d'):format(st.absent or 0,
            st.wide or 0, st.aimless or 0, st.miss or 0, st.wall or 0, st.hit or 0))
        if reason ~= 'complete' then log('event=finisher_cancel reason=' .. reason) end
    end

    -- Retours d'impact : vibration (force, ms), arrêt de temps sur la cible (s), sang, son.
    local feel = {
        -- Essai casque du 2 décembre : un vrai contact doit se sentir nettement plus qu'un coup aidé.
        entry={.68, 26, .16, true, 'side'}, release={.52, 48, 0, true, 'side'},
        impale={1.0, 220, .28, true, 'side'}, withdraw={.6, 60, 0, true, 'side'},
        slash={1.0, 220, .12, true, 'side'}, final={1.0, 260, .50, true, 'final'}, wrong={.35, 35, 0, false, nil},
        inside={.45, 40, 0, true, nil},   -- lame enfoncée : impulsion toutes les 0,1 s
        tear={1.0, 150, 0, true, 'side'}, -- lame plantée arrachée
    }
    -- Recul qui ressort une lame : 15 cm pour une lame plantée (essai casque : à 5,5 cm, elle ressortait aussitôt),
    -- 5,5 cm pour réarmer une lame après une taille ou un coup.
    local PINNED_PULL, PULL = .15, .055

    -- L'arrêt sur image ne relâche jamais un ennemi figé sur une lame : il revient à la dilatation de base de la cible.
    local function hitStop(run, seconds)
        run.hitStopUntil = run.clock+seconds
        -- Environ un tiers de la vitesse de la cible (10 % au plus), jamais en dessous d'une cible figée sur une lame.
        local rate = math.max(Target.PINNED, math.min(.1, Target.baseRate(run.target)*.34))
        pcall(function()
            run.target:SetIndividualTimeDilation(finisher.reason, rate, 120, finisher.none, finisher.none, true, true)
        end)
    end

    local function tickHitStop(run)
        if run.hitStopUntil and run.clock >= run.hitStopUntil then
            run.hitStopUntil = nil
            local rate = Target.baseRate(run.target)
            pcall(function()
                run.target:SetIndividualTimeDilation(finisher.reason, rate, 120, finisher.none, finisher.none, true, true)
            end)
        end
    end

    -- Vibration, sang et son d'un coup sur `target` ; rend la durée d'arrêt sur image prévue pour le combo.
    -- `noBlood` empêche d'ajouter le gros FX de finisher en combat ordinaire (overdraw GPU + doublon GoreRunners).
    -- `audioOwner` (en pratique `player`) garantit que le cue 1re personne w_cyb_finisher_mantis01_hit_* reste
    -- nettement audible en VR sur les ennemis vivants, mourants, ragdolls et cadavres.
    local function sense(target, event, side, point, axis, noBlood, audioOwner)
        local spec = feel[event]
        local amplitude, ms, stop = spec[1], spec[2], spec[3]
        for hand = 1, 2 do
            if side == 0 or side == hand then
                if not finisher.hapticPulse or not pcall(finisher.hapticPulse,hand-1,amplitude,ms,
                    event=='entry' and 11 or event=='release' and 10 or nil) then pulse(hand) end
            end
        end
        if spec[4] and point and not noBlood and finisher.extraBlood then
            finisher.spray(target, point, axis, nil, true)
        end
        local sounds = finisher.sounds
        local sound = spec[5] == 'final' and sounds[3] or spec[5] == 'side' and sounds[side == 1 and 1 or 2]
        if event == 'release' and climb.sounds then sound = climb.sounds[3] end
        if sound and playSound then
            local speaker = audioOwner or target
            if speaker then pcall(playSound, speaker, sound) end
        end
        return stop
    end

    local function feedback(run, event, side, point, axis)
        local stop = sense(run.target, event, side, point, axis, false, run.player)
        local moving=run.combo and run.combo.free and (event=='entry' or event=='impale')
        if moving and run.hitStopUntil then
            run.hitStopUntil=nil
            Target.setRate(run.target,run.slowRate or Target.RATE)
        elseif not moving and stop>0 then hitStop(run,stop) end
        log(('event=finisher_feedback kind=%s side=%s step=%d'):format(event, side == 0 and 'both' or handNames[side],
            run.combo and run.combo.index or 0))
    end

    -- Réglages du joueur : ralenti du combo (10 à 100 %) et gel des autres personnages (0 à 20 %, 0 = 0,01 %).
    -- Les autres ne vont jamais plus vite que la cible.
    local function comboRates()
        local slow = math.max(10, math.min(100, math.floor(finisher.comboSlow or 30)))/100
        local still = math.max(0, math.min(20, math.floor(finisher.comboFreeze or 4)))
        still = still == 0 and .0001 or still/100
        return slow, math.min(still, slow)
    end

    local function freezeWorld(run)
        local time = Game.GetTimeSystem()
        local slow, still = comboRates()
        run.timeSystem, run.slowRate, run.stillRate, run.still = time, slow, still, {}
        if slow < 1 then
            time:SetTimeDilation(finisher.worldReason, slow, comboSeconds+2, finisher.none, finisher.none, nil)
            time:SetTimeDilationOnLocalPlayerZero(finisher.playerReason, 1, comboSeconds+2, finisher.none, finisher.none)
        else
            run.worldConfirmed = true
        end
        pcall(Target.setRate, run.target, slow)
        freezeOthers(run)
    end

    -- Un obstacle statique à 0,8 m au plus derrière l'ennemi (à l'opposé de V), à hauteur de hanche ou de buste,
    -- impose le Clouage.
    local function wallBehind(run)
        local queries = Game.GetSpatialQueriesSystem()
        local root = run.target:GetWorldPosition()
        local forward = directionTo(run.player:GetWorldPosition(), root)
        if not queries or not forward then return false end
        for _, lift in ipairs({.9, 1.3}) do
            local from = shifted(root, {x=0,y=0,z=1}, lift)
            if climbRay(queries, from, shifted(from, forward, .8), nil, false) then return true end
        end
        return false
    end

    local function chooseFinisher(run)
        local wall = wallBehind(run)
        run.wall = wall
        if finisher.katana or not finisher.guided and not finisher.force then
            log(('event=finisher_combo_selected name=libre wall=%s'):format(tostring(wall)))
            return Combo.FREE
        end
        local name = finisher.force or Combo.select(wall, finisher.lastOpen)
        if not wall then finisher.lastOpen = name end
        log(('event=finisher_combo_selected name=%s wall=%s'):format(name, tostring(wall)))
        return Combo.FINISHERS[name]
    end

    local function playerEyeRef(player)
        local root = player:GetWorldPosition()
        if finisher.headPosition then
            local okH, head = pcall(finisher.headPosition)
            if okH and valid(head) then
                local dx, dy = head.x - root.x, head.y - root.y
                if dx * dx + dy * dy <= 1.0 then
                    return {x = head.x, y = head.y, z = root.z}, root
                end
            end
        end
        return root, root
    end

    local function targetChestRef(target, chest)
        local root = target:GetWorldPosition()
        local pt = chest or strikePoint(target)
        if valid(pt) then
            local dx, dy = pt.x - root.x, pt.y - root.y
            if dx * dx + dy * dy <= 1.0 then
                return {x = pt.x, y = pt.y, z = root.z}, root
            end
        end
        return root, root
    end

    -- Distance horizontale réelle visage VR <-> torse PNJ (élimine biais roomscale et penchement du buste).
    local function combatGap(player, target, chest, altTarget)
        local eyeRef, root = playerEyeRef(player)
        local tgtRef = altTarget or targetChestRef(target, chest)
        local forward, gap, height = directionTo(eyeRef, tgtRef)
        return forward, gap, height, eyeRef, root, tgtRef
    end

    local function healthText(target)
        local ok, value = pcall(function()
            return Game.GetStatPoolsSystem():GetStatPoolValue(target:GetEntityID(), gamedataStatPoolType.Health, true)
        end)
        return ok and value and ('%.0f'):format(value) or 'nil'
    end

    -- Le combo commence : la cible est tenue, le monde ralentit, les autres se figent. Essai casque du 10 décembre :
    -- lancé à l'arrivée de l'élan, il semblait ne partir qu'au premier coup ; il part désormais au départ de l'élan.
    local function engage(run)
        local time = Game.GetTimeSystem()
        if not time or time:IsTimeDilationActive(finisher.none) then finisher.stop('world_time_busy'); return false end
        local before = healthText(run.target)
        if not Target.hold(run.target, run.player) then finisher.stop('hold'); return false end
        if finisher.flushStats then finisher.flushStats(false) end
        run.held = true
        run.worldUntil = run.clock + .55
        freezeWorld(run)
        run.finisher = chooseFinisher(run)
        local hitsNeeded = finisher.katana
            and math.max(2, math.ceil((finisher.comboHits or Combo.MIN_HITS) * .5))
            or finisher.comboHits
        run.combo = Combo.new(run.finisher, run.clock, hitsNeeded)
        log(('event=finisher_started freeze=true slow=%.2f others=%.4f lunge=%s hits_needed=%d hp_before=%s hp=%s')
            :format(run.slowRate, run.stillRate, tostring(run.leap == true), run.combo.minHits, before,
            healthText(run.target)))
        cardDraw(run.target, 'ready', 0, 0)
        return true
    end

    local function startCombo(run, blades, stamp, fromLunge)
        if not run.held and not engage(run) then return end
        run.worldUntil = math.max(run.worldUntil, run.clock + .55)
        run.combo.lastProgress = run.clock
        run.anchor = run.player:GetWorldPosition()
        run.rest = targetChestRef(run.target)
        run.readyAt = run.clock + (fromLunge and .08 or .20)
        run.nextAutoDashAt = 0
    end

    -- Distance visage VR / torse. Le katana conserve 8 cm de plus pendant
    -- tout le combo pour garder une allonge franche sans rater les tailles.
    local strikeDistance, catchUpDistance, closeDistance = .82, 1.30, .77

    local function stepBand(run,step)
        if step and (step.kind == 'outward' or step.kind == 'up' or step.kind == 'finish') then return nil end
        local center = (step and step.kind=='slash' and .86 or strikeDistance) + run.spacing
        return {target=center, min=center-.12, max=center+.12}
    end

    -- Vitesse maximale du contrôleur pendant le dernier élan (diagnostic du greffon natif).
    local function peakText()
        if not finisher.peak then return '' end
        local ok, value = pcall(finisher.peak)
        return ok and value and (' peak_mps=%.1f'):format(value) or ''
    end

    local function lungeLength(distance, targetDist)
        return distance-(targetDist or strikeDistance)
    end

    local function lunge(run, distance, forward, height, stamp, targetDist)
        local displacement = scaled(forward, lungeLength(distance, targetDist))
        displacement.z = height
        if finisher.approach(run.player, 1, climbRow(displacement, 0)) ~= 1 then return false end
        run.positioning, run.lungeAt = true, stamp
        return true
    end

    -- Chemin d'un élan dégagé, à hauteur de genou et de buste. Essai 0.8.0 : un élan sans contrôle a poussé
    -- V sur un obstacle de 0,88 m, et la chute sous gel l'a tué.
    local function stepClear(player, forward, length, height)
        local queries = Game.GetSpatialQueriesSystem()
        if not queries then return false end
        for _, lift in ipairs({.30, .85}) do
            local from = shifted(player:GetWorldPosition(), {x=0,y=0,z=1}, lift)
            local landing = shifted(from, forward, length)
            landing.z = landing.z+(height or 0)
            if climbRay(queries, from, landing, nil, true) then return false end
        end
        return true
    end

    -- Chemin dédié au dash au sol : tolère trottoirs, marches et pentes douces tout en bloquant
    -- murs, véhicules, rambardes et vide. Retourne (ok, detail) pour diagnostiquer tout refus.
    local function dashPathClear(player, forward, length, free)
        local queries = Game.GetSpatialQueriesSystem()
        if not queries then return false, 'no_queries' end
        local pos = player:GetWorldPosition()
        local function solidRay(from, to)
            local a, b = climbRow(from, 1), climbRow(to, 1)
            if wallGroup then
                local hit, res = queries:SyncRaycastByCollisionGroup(a, b, wallGroup, false, false)
                if hit and res and finitePosition(res.position) then return res end
            end
            if climb.interactionGroup then
                local hit, res = queries:SyncRaycastByCollisionGroup(a, b, climb.interactionGroup, true, false)
                if hit and res and finitePosition(res.position) then return res end
            end
        end
        for idx, lift in ipairs({.52, 1.15}) do
            local from = shifted(pos, {x=0,y=0,z=1}, lift)
            local to = shifted(from, forward, length)
            if solidRay(from, to) then return false, idx == 1 and 'obstacle_low' or 'obstacle_high' end
        end
        if not wallGroup then return not free, free and 'no_group' or nil end
        local function floorAt(at)
            local from = Vector4.new(at.x, at.y, at.z + .65, 1)
            local to = Vector4.new(at.x, at.y, at.z - 1.15, 1)
            local ok, hit, res = pcall(queries.SyncRaycastByCollisionGroup, queries, from, to, wallGroup, false, false)
            if ok and hit and res and finitePosition(res.position) then return res end
            if climb.interactionGroup then
                ok, hit, res = pcall(queries.SyncRaycastByCollisionGroup, queries, from, to, climb.interactionGroup, true, false)
                if ok and hit and res and finitePosition(res.position) then return res end
            end
        end
        local cur = floorAt(pos)
        local refZ = cur and cur.position.z or pos.z
        local steps = length >= 1.4 and {.5, 1.0} or {1.0}
        for _, f in ipairs(steps) do
            local landing = floorAt(shifted(pos, forward, length * f))
            if not landing then
                if cur or free then return false, f < 1 and 'mid_drop' or 'no_floor' end
            else
                local nz = landing.normal and landing.normal.z or 1
                if nz < .45 then return false, 'steep' end
                local dz = landing.position.z - refZ
                if dz < -.78 then return false, 'drop' end
                if dz > .58 then return false, 'slope' end
            end
        end
        return true
    end

    -- Sonde sol anti-vide pour le micro-recul : si le sol sous V répond au raycast, exige un sol stable au point reculé.
    local function groundSafe(player, dir, length, requireFloor)
        local queries = Game.GetSpatialQueriesSystem()
        if not (queries and wallGroup) then return not requireFloor end
        local pos = player:GetWorldPosition()
        local function floorAt(at)
            local ok, hit, res = pcall(queries.SyncRaycastByCollisionGroup, queries,
                Vector4.new(at.x, at.y, at.z + .45, 1),
                Vector4.new(at.x, at.y, at.z - .85, 1), wallGroup, false, false)
            if ok and hit and res and finitePosition(res.position) then return res end
        end
        local cur = floorAt(pos)
        if not cur then return not requireFloor end
        local landing = floorAt(shifted(pos, dir, length))
        if not landing then return false end
        local nz = landing.normal and landing.normal.z or 1
        return nz >= .55 and math.abs(landing.position.z - cur.position.z) <= .28
    end

    local function retreatSafeLength(player, backDir, wantLen)
        for _, factor in ipairs({1.0, 0.60, 0.35}) do
            local cand = wantLen * factor
            if cand >= .08 and stepClear(player, backDir, cand, 0) and groundSafe(player, backDir, cand) then
                return cand
            end
        end
    end

    -- Recalage bidirectionnel par coup dans le repère réel visage VR <-> torse PNJ
    -- (mode 6 micro-dash avant dès 8 cm, mode 1 long rattrapage, mode 7 micro-recul doux).
    local function startStepDash(run, step, targetRef, reason, triggerSide, triggerKind, stamp, triggerMax)
        if not (run and step and targetRef) or next(run.inside) or run.leap or run.catchUp then return false end
        local band = stepBand(run,step)
        if not band then return false end
        local forward, gap, height = combatGap(run.player, run.target, nil, targetRef)
        if not forward then return false end
        local highLimit = triggerMax or band.max
        if gap > highLimit then
            local wantDist = band.target
            if reason == 'gesture' and (gap - band.target) < .45 then
                wantDist = math.max(.78, band.target - .02)
            end
            local moveLen = gap - wantDist
            if moveLen < .08 then return false end
            if not stepClear(run.player, forward, moveLen, 0) then
                log('event=finisher_catch_up_blocked')
                return false
            end
            local mode = moveLen >= .45 and 1 or 6
            local disp = scaled(forward, moveLen)
            disp.z = height or 0
            local ok, phase = pcall(finisher.approach, run.player, mode, climbRow(disp, 0))
            if not (ok and phase == 1) then return false end
            run.positioning, run.lungeAt = true, stamp or run.stamp
            run.catchUp = {
                side = triggerSide or step.side,
                kind = triggerKind or step.kind,
                mode = mode,
                retreat = false,
                targetDist = wantDist,
                closeStop = math.max(.76, wantDist - .03),
                allowHit = mode == 6 and reason == 'gesture',
                reason = reason or 'step',
                giveUpAt = run.clock + (mode == 6 and .38 or .50),
                sides = triggerSide and {[triggerSide] = triggerKind} or {},
            }
            log(('event=finisher_catch_up distance=%.2f move=%.2f mode=%d reason=%s side=%s'):format(
                gap, moveLen, mode, run.catchUp.reason,
                triggerSide and handNames[triggerSide] or 'auto'))
            return true
        elseif gap < band.min then
            local wantBack = band.target - gap
            if wantBack < .08 then return false end
            local backDir = scaled(forward, -1)
            local safeLen = retreatSafeLength(run.player, backDir, wantBack)
            if not safeLen then
                log(('event=finisher_step_back_blocked distance=%.2f'):format(gap))
                return false
            end
            local disp = scaled(backDir, safeLen)
            disp.z = 0
            local ok, phase = pcall(finisher.approach, run.player, 7, climbRow(disp, 0))
            if not (ok and phase == 1) then return false end
            run.positioning, run.lungeAt = true, stamp or run.stamp
            run.catchUp = {
                side = step.side,
                kind = step.kind,
                mode = 7,
                retreat = true,
                targetDist = gap + safeLen,
                allowHit = false,
                reason = reason or 'step',
                giveUpAt = run.clock + .38,
                sides = {},
            }
            log(('event=finisher_step_back distance=%.2f move=%.2f reason=%s'):format(
                gap, safeLen, run.catchUp.reason))
            return true
        end
        return false
    end

    local function approachTarget(run, blades, stamp)
        local target, player = run.target, run.player
        local forward, distance, height = combatGap(player, target)
        if not forward or math.abs(height) > math.tan(math.rad(35))*distance then finisher.stop('range'); return end
        if distance <= math.max(catchUpDistance,strikeDistance+run.spacing+.44) then startCombo(run, blades, stamp, false); return end
        local arrival=strikeDistance+run.spacing
        if not stepClear(player, forward, lungeLength(distance,arrival), height) then finisher.stop('approach_blocked'); return end
        stopClimb()
        if not lunge(run, distance, forward, height, stamp,arrival) then finisher.stop('approach_blocked'); return end
        run.leap = true
        log(('event=finisher_lunge distance=%.2f goal_m=%.2f'):format(distance,arrival))
        if not engage(run) then pcall(finisher.approach, run.player, 0, finisher.zero) end
    end

    local function begin(player, target, blades, stamp)
        if not finisher.combosAvailable then return end
        if finisher.katana and not finisher.katana.blades[finisher.katana.side] then return end
        local part = target:FindComponentByName(finisher.hitShape)
        if not part then log('event=finisher_refused reason=hit_shape'); return end
        if not eligibleTarget(player, target) then log('event=finisher_refused reason=eligibility_changed'); return end
        local forward, distance, height = directionTo(player:GetWorldPosition(), target:GetWorldPosition())
        if not forward or math.abs(height) > math.tan(math.rad(35))*distance then
            log(('event=finisher_refused reason=height dz_m=%.2f distance_m=%.2f'):format(height or 0, distance or 0))
            return
        end
        local board = Game.GetBlackboardSystem():GetLocalInstanced(player:GetEntityID(), finisher.psm)
        local left, right = enabledHands()
        local reaction = target:GetHitReactionComponent()
        if not reaction then log('event=finisher_refused reason=no_reaction'); return end
        -- Essai casque du 10 décembre (21 h 34) : 9 élans sur 21 refusés ici sans dire pourquoi. Chaque condition est
        -- nommée. Le vacillement de la cible (HitReactionStagger, posé par les coups ordinaires) ne bloque plus :
        -- le combo tient la cible lui-même.
        local why = {}
        if not board then why[#why+1] = 'missing_psm'
        elseif not board:GetBool(finisher.psm.IsOnGround) then why[#why+1] = 'air' end
        if target:BlockWorkspotFinishers() then why[#why+1] = 'workspot' end
        if reaction:IsInKnockdown() then why[#why+1] = 'knockdown' end
        if not target:IsInFinisherHealthThreshold(player) then why[#why+1] = 'health' end
        if StatusEffectSystem.ObjectHasStatusEffect(player, finisher.blockWorkspot) then why[#why+1] = 'player_blocked' end
        if StatusEffectSystem.ObjectHasStatusEffect(player, finisher.berserk) then why[#why+1] = 'berserk' end
        if #why > 0 then
            log('event=finisher_refused reason=native_path_unavailable why=' .. table.concat(why, ','))
            return
        end
        if StatusEffectSystem.ObjectHasStatusEffect(target, finisher.stagger) then log('event=finisher_staggered_target') end
        if not finisher.katana and not (left and right) then log('event=finisher_refused reason=two_blades'); return end
        if StatusEffectSystem.ObjectHasStatusEffect(target, TweakDBID.new(Target.HOLD)) then
            log('event=finisher_refused reason=target_already_held'); return
        end
        if not finisher.contacts(true) then return end
        -- Libère tout empalement Lot 2 / état de garde Lot 3 et arrêt sur image ordinaire avant d'entrer en combo.
        if finisher.impale then pcall(function() finisher.impale:releaseAll(player, 'finisher') end) end
        if finisher.parry then pcall(function() finisher.parry:clear(player) end) end
        pcall(Impact.forget, target)
        finisher.run = {target=target, player=player, part=part, weapon=readActiveWeapon(player),
            spacing=finisher.katana and .08 or 0,
            deadline=os.time()+comboSeconds, cooldown={0,0}, resetting={}, inside={}, armed={}, clock=0, stamp=stamp,
            last=blades}
        approachTarget(finisher.run, blades, stamp)
    end

    -- Classe un mouvement de lame qui touche la cible : estoc (vers la cible) ou taille (vers l'intérieur).
    local function stageHit(run, side, old, current, body, chest, axis, expected)
        if not current then run.stats = run.stats or {}; run.stats.absent = (run.stats.absent or 0)+1; return end
        local freeKatana = current.katana and expected and expected.free and expected.side == 3 and finisher.KatanaPen
        if freeKatana and finisher.KatanaPen.pushSample then
            run.strokeHistory = run.strokeHistory or {}
            run.strokeHistory[side] = finisher.KatanaPen.pushSample(run.strokeHistory[side], current,
                run.raw and run.raw[side] or current.wrist, run.lastOrigin, run.clock)
        end
        -- Écarter ou arracher se joue lame enfoncée : la lame est lue malgré le retrait attendu.
        local tearing = run.inside[side] and expected and expected.side == 0
            and (expected.kind == 'outward' or expected.kind == 'up' or expected.kind == 'finish')
        if not old or (run.resetting[side] and not tearing) or run.cooldown[side] > run.clock then return end
        local tipMotion = subtract(current.tip, old.tip)
        local tipMove = subtract(tipMotion, body)
        local rawCur, rawOld = tearing and run.raw and run.raw[side], tearing and run.lastRaw and run.lastRaw[side]
        local motion = valid(rawCur) and valid(rawOld) and subtract(subtract(rawCur, rawOld), body)
            or (valid(current.wrist) and valid(old.wrist) and subtract(subtract(current.wrist, old.wrist), body))
            or tipMove
        local travel = math.sqrt(dot(motion, motion))
        local toward = unit(subtract(chest, old.base))
        if not toward then return end
        local tipForward = dot(tipMove, toward)
        local stats = run.stats
        if not stats then stats = {}; run.stats = stats end
        if current.katana and travel<.65*math.sqrt(dot(tipMove,tipMove)) then
            -- La rotation de la lame peut suffire pour une taille du poignet.
            motion=scaled(tipMove,.65)
            travel=math.sqrt(dot(motion,motion))
        end
        if travel < math.max(.0035, .30*run.delta) then return end
        if travel > .38 then stats.wide = (stats.wide or 0)+1; return end
        local kind = Gestures.kind(motion, tipForward, toward, axis, side, expected)
        if current.katana and expected and expected.free and expected.side==3 then
            local bladeAxis = unit(subtract(current.tip, current.base))
            local alongAxis = dot(motion, axis)
            local alongTarget = dot(motion, toward)
            local alongBlade = bladeAxis and dot(motion, bladeAxis) or 0
            local lateral = math.sqrt(math.max(0, travel*travel - alongAxis*alongAxis))
            if kind == 'thrust' and (not bladeAxis or alongBlade < .62*travel or alongTarget < .55*travel) then
                kind = 'slash'
            elseif not kind and bladeAxis and alongBlade >= .68*travel and alongTarget >= .60*travel then
                kind = 'thrust'
            elseif not kind and (lateral >= .45*travel or alongAxis >= .35*travel) then
                kind = 'slash'
            end
            -- Une image isolée se trompe souvent : le geste entier (~75 ms) décide quand il est franc.
            if freeKatana and run.strokeHistory then
                kind = finisher.KatanaPen.strokeKind(run.strokeHistory[side], current, toward) or kind
            end
        end
        -- Deux lames sur rail : les bouger doucement dans la plaie n'est pas encore les écarter ou les arracher.
        if tearing and expected.free and run.inside[side].penRail and travel < run.delta then return end
        -- En combo libre, autoriser aussi les franches tailles de revers (vers l'extérieur) à toutes
        -- hauteurs, tout en ignorant les simples placements lents de la main entre deux zones.
        local reverse = not kind and expected and expected.free and expected.side == 3
            and math.abs(motion.x*axis.y-motion.y*axis.x) > .6*travel
        if not kind and not reverse then stats.aimless = (stats.aimless or 0)+1; return end
        local overlap = finisher.sweep(run.part, old.base, old.tip, current.base, current.tip)
        if valid(overlap) and kind == 'thrust' and freeKatana and finisher.resistance
            and not finisher.KatanaPen.findAnatomicalContact(run.target, nil, current, nil, .04) then
            -- La capsule de combat dépasse le corps de 20 cm : attendre que la lame y entre vraiment.
            overlap = nil
        end
        -- Lame Mantis : même attente, mais un estoc qui s'arrête juste avant le corps compte toujours (voir `grazed`).
        local early = valid(overlap) and kind == 'thrust' and not current.katana and expected and expected.free
            and expected.side == 3 and finisher.KatanaPen and finisher.penetrationRail and finisher.penetrationState
            and finisher.resistance and not finisher.KatanaPen.findAnatomicalContact(run.target, nil, current, nil, .04)
        if valid(overlap) then
            local along, when = clamp(overlap.y, 0, 1), clamp(overlap.x, 0, 1)
            local base = shifted(old.base, subtract(current.base, old.base), when)
            local tip = shifted(old.tip, tipMotion, when)
            local point = shifted(base, subtract(tip, base), along)
            if reverse then
                if point.z > chest.z-.44 and travel < math.max(.012, .75*run.delta) then return end
                kind = 'slash'
            end
            local queries = Game.GetSpatialQueriesSystem()
            if queries and climbRay(queries, base, point, nil, true) then stats.wall = (stats.wall or 0)+1; return end
            stats.hit = (stats.hit or 0)+1
            -- Orientation de l'entaille à la fraction touchée de la lame, même si le poignet pivote.
            local baseMove = subtract(subtract(current.base, old.base), body)
            local contactMove = shifted(baseMove, subtract(tipMove, baseMove), along)
            local surface = finisher.wounds.entry(point,subtract(tip,base),along,overlap.z,old,current,run.part)
            if early then
                run.grazed = run.grazed or {}
                local prior = run.grazed[side]
                run.grazed[side] = {since=prior and prior.since or run.clock, at=run.clock, point=point,
                    motion=contactMove, sample=surface}
                return kind, nil, travel/run.delta
            end
            return kind, point, nil, contactMove, surface
        end
        stats.miss = (stats.miss or 0)+1
        return kind, nil, travel/run.delta
    end

    -- Essai casque 0.8.0 : « parfois les coups ne sont pas validés ». Chaque geste vif d'une lame est suivi ; s'il
    -- finit sans être compté alors que cette lame était attendue, il est journalisé avec ses mesures.
    local function trackStroke(run, side, old, current, body, chest, restChest, kind, step, distance)
        if not old or not current or not valid(chest) or not run.delta or run.delta <= 0 then return end
        run.strokes = run.strokes or {}
        local stroke = run.strokes[side] or {}
        run.strokes[side] = stroke
        local move = subtract(subtract(current.tip, old.tip), body)
        local speed = math.sqrt(dot(move, move))/run.delta
        if speed >= 1.2 then
            if not stroke.active then
                stroke.active, stroke.landed, stroke.closest, stroke.peak, stroke.kinds, stroke.distance =
                    true, false, math.huge, 0, {}, distance
            end
            stroke.quietSince = nil
            local function gap(at)
                local offset = subtract(current.tip, at)
                return math.sqrt(dot(offset, offset))
            end
            stroke.closest = math.min(stroke.closest, gap(chest), restChest and gap(restChest) or math.huge)
            stroke.peak = math.max(stroke.peak, speed)
            if kind then stroke.kinds[kind] = true end
        elseif stroke.active then
            stroke.quietSince = stroke.quietSince or run.clock
            if run.clock-stroke.quietSince < .12 then return end
            stroke.active = false
            if stroke.landed or stroke.peak < 1.5 or not Combo.allows(step, side) then return end
            local kinds = {}
            for name in pairs(stroke.kinds) do kinds[#kinds+1] = name end
            table.sort(kinds)
            log(('event=finisher_stroke_missed side=%s expected=%s:%s kinds=%s min_chest_m=%.2f peak_mps=%.1f distance_m=%.2f')
                :format(handNames[side], step.side == 0 and 'both' or handNames[step.side] or 'any', step.kind or 'any',
                    #kinds > 0 and table.concat(kinds, '+') or 'none', stroke.closest, stroke.peak, stroke.distance))
        end
    end

    local function strokeCounted(run, side)
        if run.strokes and run.strokes[side] then run.strokes[side].landed = true end
    end

    local function recordFinisher(run)
        if type(run.player.PCOMantisRecordFinisher) == 'function' then
            if run.player:PCOMantisRecordFinisher(run.target, run.weapon) then return end
        end
        local context = AttackInitContext.new()
        context.record = TweakDBInterface.GetAttackRecord(finisher.attack)
        context.instigator, context.source, context.weapon = run.player, run.player, run.weapon
        local attack = IAttack.Create(context)
        if not attack then error('native attack unavailable') end
        local event, data = NewObject('gameHitEvent'), NewObject('AttackData')
        event.attackData, event.target, event.hitPosition = data, run.target, run.target:GetWorldPosition()
        data:SetAttackDefinition(attack)
        data:AddFlag(hitFlag.DealNoDamage, finisher.nativeTag)
        data:AddFlag(hitFlag.FinisherTriggered, finisher.nativeTag)
        data:SetSource(run.player)
        data:SetInstigator(run.player)
        data:SetWeapon(run.weapon)
        Game.GetDamageSystem():QueueHitEvent(event, run.target)
        RPGManager.AwardExperienceFromDamage(event, 25)
    end

    local function complete(run)
        pcall(recordFinisher, run)
        pcall(StatusEffectHelper.ApplyStatusEffect, run.player, finisher.block, run.player:GetEntityID())
        -- Ce combo ne joue aucun workspot. Ne pas ajouter les six secondes de blocage.
        pcall(FinisherEndEvents.ApplyFinisherBuffs, run.player, false)
        log('event=finisher_complete')
    end

    -- En libre, suivre le contact de combo indépendamment de la pose de la main.
    local function resist(run,side,state,axis,previous)
        if not run.combo.free then return finisher.holdBlade(run.player,side-1,1,finisher.zero,axis,.35) end
        if not state then return false end
        local sample=previous and climbRow(previous,1) or finisher.zero
        return finisher.holdBlade(run.player,side-1,4,sample,axis,.12)
    end

    local function bladeOverlap(part,blade)
        local a,b=climbRow(blade.base,1),climbRow(blade.tip,1)
        return finisher.sweep(part,a,b,a,b)
    end

    local function pin(run, side, point, replant, axis, hit)
        if not Target.impale(run.target, side, run.combo.free) then return false end
        local enhanced
        local raw, blade = run.raw and run.raw[side], run.last and run.last[side]
        if run.combo.free and finisher.resistance and hit and raw and blade then
            local line = unit(subtract(blade.tip,blade.base))
            if not line then line=axis end
            local ok, state = pcall(Resistance.begin,run.target,hit,raw,line,blade.tip)
            if ok and state then
                state.part=run.part
                enhanced,axis,point=state,line,hit.point
                log(('event=finisher_resistance side=%s slot=%s hard=%s'):format(
                    handNames[side],state.slot,tostring(state.hard)))
            end
        end
        if not replant then Target.nudge(run.target,side,enhanced) end
        if run.exitPulse then run.exitPulse[side]=nil end
        local penRail = nil
        local held = false
        -- En combo libre : vrai rail 1-DOF stick-slip natif au lieu du simple FreeDrag, au katana comme aux Mantis.
        if run.combo.free and finisher.KatanaPen and finisher.penetrationRail and finisher.penetrationState
            and finisher.resistance and Vector4 then
            local line = blade and unit(subtract(blade.tip, blade.base))
            local body = line and finisher.KatanaPen.findAnatomicalContact(run.target, nil, blade, nil, .04)
            -- Une lame Mantis arrêtée au bord du corps garde le frottement simple.
            if line and (body or blade.katana) then
                local slot = body and body.boneName ~= 'World' and body.boneName
                    or (hit and hit.slot) or (enhanced and enhanced.slot) or 'Chest'
                local zone = body and body.zone or finisher.KatanaPen.zoneForSlot(slot)
                local entry = body and body.entryPoint or point
                local bPos = finisher.KatanaPen.readBone(run.target, slot)
                local init, maxDepth = finisher.KatanaPen.railGeometry(blade, entry, line)
                local stop = finisher.katanaPen and finisher.katanaPen:stopDepth(entry, line, maxDepth)
                local through = body and finisher.katanaPen and finisher.katanaPen:thickness(run.target, false, entry, line, body)
                local okR, resR = pcall(finisher.penetrationRail, run.player, side - 1,
                    Vector4.new(0, 0, 0, init),
                    Vector4.new(line.x, line.y, line.z, zone.hardness),
                    Vector4.new(math.min(maxDepth, stop or maxDepth), 0.35, 1, 0))
                if okR and resR == true then
                    held = true
                    enhanced = nil
                    axis, point = line, climbRow(entry, 1)
                    penRail = {
                        bone = slot, bonePos0 = bPos, axis = line,
                        hardness = zone.hardness, maxDepth = maxDepth, stop = stop, stopAt = run.clock,
                        entry = entry, through = through, zone = zone.name,
                        init = init, depth = init, peak = init, deepDone = false,
                        lastSlideAt = run.clock, lastStickAt = run.clock,
                    }
                    log(('event=finisher_katana_penetration_begin side=%s slot=%s hard=%.2f init_cm=%.1f max_cm=%.0f body=%s'):format(
                        handNames[side], slot, zone.hardness, init * 100, maxDepth * 100, tostring(body ~= nil)))
                end
            end
        end
        run.inside[side] = {point=point, since=run.clock, pulseAt=run.clock, axis=axis, resistance=enhanced, penRail=penRail}
        run.combo:plant(side)
        if not penRail then
            local previous=enhanced and run.lastRaw and run.lastRaw[side]
            if previous then
                local step=subtract(raw,previous)
                if dot(step,step)>.20^2 or dot(step,axis)<=0 then previous=nil end
            end
            held=resist(run,side,enhanced,axis,previous)
            if run.combo.free and not enhanced then finisher.holdBlade(run.player,side-1,0) end
        end
        log(('event=finisher_pinned side=%s%s native=%s inset_cm=%.1f'):format(
            handNames[side],replant and ' replant=true' or '',tostring(held),penRail and penRail.init*100 or (enhanced and enhanced.inset*100 or 0)))
        return true
    end

    -- VRCyberwareFrame publie aussi des poignets bruts. Distinguer le pic
    -- réellement calculé par le hook et la paume à l'issue de la résolution.
    local function dragReadout(side,state)
        local peak
        if finisher.dragPeak then
            local ok,n=pcall(finisher.dragPeak,side-1)
            if ok and n and n>=0 then peak=n*100 end
        end
        local function cm(value) return value and ('%.1f'):format(value) or 'n/a' end
        return ('palm_peak_cm=%s ik_peak_cm=%s overlaps=%d rubs=%d haptic=%s'):format(
            cm(state.maxGap),cm(peak),state.overlaps or 0,state.rubs or 0,state.direct and 'pulse' or 'profile')
    end

    local function logDrag(run,side,reason)
        local inside=run.inside[side]
        local state=inside and inside.resistance
        if state then
            log(('event=finisher_drag side=%s end=%s duration_ms=%.0f depth_cm=%.1f %s contact=%s gap_cm=%.1f tip_cm=%.1f passage=%s'):format(
                handNames[side],reason,(run.clock-inside.since)*1000,state.peak*100,dragReadout(side,state),
                state.exitReason or 'other',(state.gap or 0)*100,(state.contactDepth or 0)*100,tostring(state.deep==true)))
        end
    end

    local function unpin(run, side)
        logDrag(run,side,'withdraw')
        finisher.leanStop(side, 'combo_withdraw')
        run.inside[side] = nil
        run.combo:drop(side)
        finisher.holdBlade(run.player, side-1, 0)
        -- Aucun déplacement forcé au retrait dans les combos libres.
        local recoil = run.finisher.name ~= 'clouage' and not run.combo.free
        local remaining = Target.withdraw(run.target, side, run.clock, recoil)
        log(('event=finisher_unpinned side=%s recoil=%s'):format(handNames[side], tostring(recoil and remaining == 0)))
    end

    -- Clouage : une lame dont l'estoc est déjà accepté, ressortie trop tôt, se replante sans compter comme un geste.
    local function replantable(run, side, kind)
        if kind ~= 'thrust' or run.finisher.name ~= 'clouage' or run.inside[side] then return false end
        for index = 1, run.combo.index-1 do
            local step = run.combo.steps[index]
            if step.side == side and step.effect == 'pin' then return true end
        end
        return false
    end

    local function tickExit(owner,side,now,available)
        if not Resistance then return end
        local due,passage,deep=Resistance.takeExit(owner,side,now,available and finisher.resistance)
        if due then
            local sent=finisher.hapticPulse and pcall(finisher.hapticPulse,side-1,passage and 1 or .52,passage and 55 or 48,passage and 14 or 10)
            if not sent then pulse(side) end
            local sound=not passage and deep and climb.sounds and climb.sounds[3]
            if sound and playSound then pcall(playSound,Game.GetPlayer(),sound) end
            log(('event=%s side=%s pulse_call=%s'):format(passage and 'short_passage' or 'short_withdraw',handNames[side],tostring(sent==true)))
        end
    end

    local function friction(state,side,now,last)
        if not finisher.hapticPulse then return last end
        local strength,ms,profile=Resistance.friction(state,now-last)
        if not strength then return last end
        pcall(finisher.hapticPulse,side-1,strength,ms,profile)
        return now
    end

    -- Pendant un combo, le corps suit la lame plantée comme hors combo.
    function finisher.leanInside(run, side, pr, wound)
        local lean = finisher.bodyLean
        if not (lean and wound) then return end
        local s = pr.lean
        if not s then
            local okB, boss = pcall(function() return run.target:IsBoss() end)
            s = {npc = run.target, key = tostring(run.target:GetEntityID().hash), zone = pr.zone, entry = pr.entry,
                boss = okB and boss == true}
            pr.lean = s
        end
        s.wound, s.axis, s.depth = wound, pr.axis, pr.depth
        -- Une pointe arrêtée par un mur ne pousse pas le corps avec la garde.
        s.guard = (not pr.stop or pr.stop >= pr.maxDepth) and pr.maxDepth or nil
        local ok, err = pcall(lean.tick, lean, side, s, finisher.bladeNow(run.clock))
        if not ok and not finisher.leanFailed then
            finisher.leanFailed = true
            log('event=body_lean_error context=combo reason=' .. tostring(err):gsub('[%c]', ' '))
        end
    end

    local function tickInside(run, axis)
        if run.exitPulse then
            for side=1,2 do tickExit(run,side,run.clock,not run.inside[side] and run.raw and valid(run.raw[side])) end
        end
        for side, inside in pairs(run.inside) do
            local pr = inside.penRail
            if pr and finisher.penetrationRail and Vector4 then
                local shift = {x = 0, y = 0, z = 0}
                if pr.bonePos0 and finisher.KatanaPen then
                    local curB = finisher.KatanaPen.readBone(run.target, pr.bone)
                    if curB then
                        shift = subtract(curB, pr.bonePos0)
                    end
                end
                local wound = pr.entry and shifted(pr.entry, shift, 1)
                if wound and finisher.katanaPen and run.clock - pr.stopAt >= finisher.KatanaPen.STOP_PROBE then
                    pr.stopAt = run.clock
                    pr.stop = finisher.katanaPen:stopDepth(wound, pr.axis, pr.maxDepth)
                end
                pcall(finisher.penetrationRail, run.player, side - 1,
                    Vector4.new(shift.x, shift.y, shift.z, pr.depth or 0.06),
                    Vector4.new(pr.axis.x, pr.axis.y, pr.axis.z, pr.hardness),
                    Vector4.new(math.min(pr.maxDepth, pr.stop or pr.maxDepth), 0.35, 1, 0))
                finisher.leanInside(run, side, pr, wound)
                if wound and pr.through and not pr.crossed and (pr.depth or 0) >= pr.through + .02 then
                    pr.crossed = true
                    local out = shifted(wound, pr.axis, pr.through)
                    local okW, shown = pcall(finisher.penWound, run.target, tostring(run.target:GetEntityID().hash),
                        pr.zone, out, pr.axis, 'exit')
                    finisher.spray(run.target, out, pr.axis)
                    if finisher.hapticPulse then pcall(finisher.hapticPulse, side - 1, .62, 28) end
                    log(('event=katana_wound face=exit zone=%s decal=%s'):format(tostring(pr.zone), tostring(okW and shown)))
                end
                local absSlip = math.abs(pr.slip or 0)
                local absTens = math.abs(pr.tension or 0)
                if absSlip >= 0.06 and (run.clock - pr.lastSlideAt) >= 0.045 then
                    pr.lastSlideAt = run.clock
                    local amp = clamp(0.24 + absSlip * 0.25 + (pr.depth or 0) * 0.40, 0.26, 0.84)
                    if finisher.hapticPulse then pcall(finisher.hapticPulse, side - 1, amp, 26) else pulse(side) end
                elseif absSlip < 0.05 and absTens >= 0.012 and (run.clock - pr.lastStickAt) >= 0.075 then
                    pr.lastStickAt = run.clock
                    if finisher.hapticPulse then pcall(finisher.hapticPulse, side - 1, clamp(absTens * 7.5, 0.10, 0.26), 14) end
                end
                if not pr.deepDone and (run.clock - inside.since) >= 0.20
                    and (pr.depth or 0) >= math.max(0.20, (pr.init or 0) + 0.08) then
                    pr.deepDone = true
                    if finisher.hapticPulse then pcall(finisher.hapticPulse, side - 1, 0.94, 75) else pulse(side) end
                    if playSound then pcall(playSound, run.player, finisher.sounds[side]) end
                    finisher.stain(run.target, side, 0.35, finisher.bladeNow(run.clock))
                    log(('event=finisher_katana_penetration_deep side=%s slot=%s depth_cm=%.1f'):format(
                        handNames[side], pr.bone, (pr.depth or 0) * 100))
                end
            else
                local state = inside.resistance
                local held=resist(run,side,state,inside.axis or axis)
                local raw,visual=run.raw and run.raw[side],nil
                if state and finisher.solvedPalm then
                    local ok,v=pcall(finisher.solvedPalm,side-1)
                    if ok then visual=v end
                end
                local gap=state and valid(raw) and valid(visual) and dot(subtract(raw,visual),state.axis)*100
                if gap then state.maxGap=math.max(state.maxGap or 0,math.abs(gap)) end
                if state and state.crossed then
                    if playSound then pcall(playSound,run.player,finisher.sounds[side]) end
                    local sent=finisher.hapticPulse and pcall(finisher.hapticPulse,side-1,state.hard and 1 or .95,75,14)
                    if not sent then pulse(side) end
                    log(('event=finisher_passage side=%s native=%s pulse_call=%s depth_cm=%.1f %s'):format(
                        handNames[side],tostring(held),tostring(sent==true),state.depth*100,dragReadout(side,state)))
                    inside.pulseAt=run.clock
                    state.crossed=false
                elseif state then
                    inside.pulseAt=friction(state,side,run.clock,inside.pulseAt)
                elseif not state and run.clock-inside.pulseAt >= .1 then
                    inside.pulseAt = run.clock
                    -- La manette se tend avec la part du recul déjà faite.
                    local reset = run.resetting[side]
                    local pull = reset and reset.pinned and math.min(1, reset.distance/PINNED_PULL) or 0
                    if type(SetVRHapticPulse) == 'function' then
                        pcall(SetVRHapticPulse, side-1, feel.inside[1]+(1-feel.inside[1])*pull, feel.inside[2])
                    else
                        pulse(side)
                    end
                end
            end
        end
    end

    -- Écarter et arracher sortent la lame de la chair, sans recul : l'ennemi reste face à V.
    local function tearOut(run, side)
        if not run.inside[side] then return end
        logDrag(run,side,'separation')
        finisher.leanStop(side, 'combo_separation')
        run.inside[side] = nil
        finisher.holdBlade(run.player, side-1, 0)
        Target.withdraw(run.target, side, run.clock, false)
        log(('event=finisher_unpinned side=%s recoil=false'):format(handNames[side]))
    end

    -- Face à face, la lame droite de V tranche le bras gauche de l'ennemi. Une coupe refusée ne bloque rien.
    local function sever(run, side, point, part)
        part = part or (side == 2 and 'LEFT_ARM' or 'RIGHT_ARM')
        local ok = Target.sever(run.target, part, point or strikePoint(run.target))
        if not ok and run.combo.free then run.combo.cut[part] = nil end
        log(('event=finisher_sever part=%s ok=%s hp=%s'):format(part, tostring(ok), healthText(run.target)))
    end

    -- Hauteurs des zones visées : cou (tête − 0,10 m), torse (buste), ventre (buste − 0,30 m).
    local function zoneMarks(target)
        local chest = strikePoint(target)
        local head = slotPoint(target, finisher.headSlot)
        return {cou=head and head.z-.10 or chest.z+.32, torse=chest.z, ventre=chest.z-.30}
    end

    -- Le dernier coup d'un combo laisse la lame dans l'ennemi (estoc, ou lame déjà plantée) : il reste figé dessus et
    -- meurt au retrait de la dernière. Une fin qui tranche la tête ou les bras garde sa mise à mort immédiate.
    local function lodgeFinal(run, side, kind)
        if not (run.combo.free and run.combo.ending == 'impact' and finisher.katanaPen and finisher.resistance) then
            return false
        end
        local k, now, lodged = finisher.katana, finisher.bladeNow(), 0
        if not now then return false end
        for hand = 1, 2 do
            local blade = run.last and run.last[hand]
            local weapon = blade and (not blade.katana and 'mantis' or k and k.weapon)
            if weapon and (run.inside[hand] or kind == 'thrust' and hand == side) then
                if not blade.katana then blade.mantis = true end
                finisher.holdBlade(run.player, hand-1, 0)
                local ok, done = pcall(finisher.katanaPen.lodge, finisher.katanaPen, run.player, run.target,
                    tostring(run.target:GetEntityID().hash), hand, weapon, blade, now, Target.anyCut(run.target))
                log(('event=finisher_katana_lodged side=%s ok=%s'):format(handNames[hand], tostring(ok and done)))
                if ok and done then lodged = lodged+hand end
            end
        end
        if lodged == 0 then return false end
        Target.handover(run.target)
        run.lodged, finisher.lodgedAt = lodged, now
        return true
    end

    -- `hand` : hauteur du poignet. La zone se lit à la hauteur de la main : une lame longue et inclinée touche bien
    -- plus haut (simulateur : estoc au ventre lu au cou). À défaut, la hauteur du point touché.
    -- `contact` : vrai seulement si le point vient du balayage de la lame (pas de l'aide ni d'un pas en avant).
    local function strike(run, side, kind, point, axis, here, hand, contact, motion, sample)
        local height = finisher.katana and point and point.z or hand or (point and point.z)
        local marks = height and zoneMarks(run.target)
        local zone = marks and Gestures.zone(height, marks)
        -- La zone guide le repère ; elle ne refuse aucun geste (essai casque : 7 croix rouges
        -- sur 10 venaient d'elle). En combo libre, elle choisit l'effet : taille au cou, au buste ou au ventre.
        local fedZone = zone
        if run.combo.free and zone == 'cou' and height < marks.torse+.65*(marks.cou-marks.torse) then
            -- Filtrer les tailles au-dessus du buste sans bloquer les vraies tailles au cou.
            fedZone = 'torse'
        end
        local chest = contact and strikePoint(run.target)
        if chest and run.combo.free and point.z < chest.z-.18 then fedZone = 'ventre' end
        local leg = chest and point.z < chest.z-.28 and finisher.wounds.leg(run.target, point, chest, slotPoint)
        if leg then zone, fedZone = 'jambe', 'jambe' end
        if leg == 'low' then leg = nil end
        local arm = chest and run.combo.free and kind == 'slash' and fedZone == 'torse'
            and finisher.wounds.arm(run.target, point, slotPoint)
        local body = arm == 'body'
        local part = leg or (not body and arm or nil)
        local verdict = run.combo:feed({side=side, kind=kind, zone=fedZone, part=part, body=body, contact=contact}, run.clock)
        local effect = run.combo.effect
        if run.combo.free and verdict == 'accepted' and run.combo.hits == run.combo.minHits then
            -- Préserver le motif de contact de la main active.
            if side==1 or side==2 then
                if not run.inside[3-side] then pulse(3-side) end
            end
            log(('event=finisher_free_unlocked hits=%d'):format(run.combo.hits))
        end
        if verdict == 'ignored' then
            -- Étape à deux lames : un geste non attendu (premières images d'un écartement) passe en silence,
            -- sans attente : l'image suivante du même geste reste lue.
            run.stats = run.stats or {}
            run.stats.ignored = (run.stats.ignored or 0)+1
            return verdict
        end
        strokeCounted(run, side)
        if finisher.katana and finisher.blood and contact and (verdict=='accepted' or verdict=='final') then
            finisher.stain(run.target,side,.50,finisher.katana.now)
        end
        local pinning = kind == 'thrust' and effect == 'pin'
        local hit
        if chest and motion and (kind=='thrust' or kind=='slash') and not (part and effect=='sever') then
            hit = finisher.wounds.locate(run.target,point,axis,chest,marks.cou,slotPoint,sample,part)
            local ok, mark, note = pcall(finisher.wounds.mark, run.target, kind, point, motion, axis, chest, hit)
            local hole = kind=='thrust' and hit and hit.near and (hit.slot=='Chest' or hit.slot=='Hips')
                and finisher.bleeds(run.target) and Target.pierce(run.target, hit.point) or false
            log(('event=finisher_wound kind=%s decal=%s hole=%s dz=%.2f source=%s result=%s'):format(
                kind,tostring(ok and mark),tostring(hole),point.z-chest.z,
                hit and hit.source or 'sweep',ok and tostring(note) or tostring(mark)))
        end
        -- dz : hauteur de la main (ou du point touché) moins celle du buste, pour régler les zones en casque.
        log(('event=finisher_gesture side=%s kind=%s verdict=%s step=%d zone=%s dz=%s contact=%s'):format(handNames[side],
            kind, verdict, run.combo.index, zone or 'none', marks and ('%.2f'):format(height-marks.torse) or 'nil',
            tostring(contact == true)))
        run.cooldown[side] = run.clock+.14
        if (kind == 'outward' or kind == 'up') and (verdict == 'accepted' or verdict == 'pending' or verdict == 'final') then
            tearOut(run, side)
        end
        if verdict == 'accepted' then
            local pinned = pinning and pin(run, side, point, false, axis, hit)
            if not pinned then
                Target.strike(run.target, {side=side, kind=kind}, run.clock)
                finisher.holdBlade(run.player, side-1, 2, finisher.zero, axis, .08)
            end
            if effect == 'sever' and (zone ~= 'jambe' or leg) then
                sever(run, side, point, part)
            elseif kind == 'slash' and leg and not run.combo.free then
                sever(run, side, point, leg)
            end
            local enhanced = pinned and run.inside[side].resistance
            feedback(run, enhanced and 'entry' or kind == 'thrust' and 'impale' or 'slash', side, point, axis)
            if enhanced then enhanced.direct=finisher.directHaptics end
            run.resetting[side] = {distance=0, kind=kind, impaled=kind == 'thrust', pinned=pinned, point=point, since=run.clock}
            if motion and (kind == 'slash' or (finisher.katana and side==finisher.katana.side)) then
                run.resetting[side].direction=unit(motion)
            end
            run.anchor, run.impact = here, {point=point, since=run.clock}
            hint(run)
        elseif verdict == 'pending' then
            if not pinning then Target.nudge(run.target, side) end
            local pinned = pinning and pin(run, side, point, false, axis, hit)
            if pinned then run.combo:keep(side)
            else finisher.holdBlade(run.player, side-1, 2, finisher.zero, axis, .07) end
            feedback(run, kind == 'thrust' and 'impale' or 'slash', side, point, axis)
            run.resetting[side] = {distance=0, kind=kind, impaled=pinned, pinned=pinned, point=point, since=run.clock}
        elseif verdict == 'final' then
            if run.combo.free then
                -- Le dernier contact peut conclure même sans geste spécial.
                run.finisher = Combo.FINISHERS[run.combo.ending]
                log(('event=finisher_free_ending name=%s hits=%d'):format(run.combo.ending, run.combo.hits))
            end
            if run.combo.ending == 'impact' and kind == 'slash' and part then
                sever(run, side, point, part)
            end
            finisher.holdBlade(run.player, side-1, 2, finisher.zero, axis, .09)
            feedback(run, 'final', 0, point, axis)
            -- La tête ou les bras de la fin tombent au geste, et non plus 0,85 s plus tard à la mort.
            for _, cut in ipairs(Target.severEnding(run.target, run.finisher.ending)) do
                log(('event=finisher_sever part=%s ok=%s at=gesture'):format(cut.part, tostring(cut.ok)))
            end
            thaw(run)
            run.executeAt, run.impact = run.clock+feel.final[3], {point=point, since=run.clock}
            if lodgeFinal(run, side, kind) then run.executeAt = run.clock end
        else
            feedback(run, 'wrong', side)
            run.wrongAt, run.wrongSide = run.clock, side
        end
        return verdict
    end

    -- Coup qui arrive sur la cible : replantage d'une lame du Clouage, ou geste donné au combo. Rend le verdict
    -- ('replant' pour un replantage).
    local function land(run, side, kind, point, axis, here, hand, contact, motion, sample)
        if replantable(run, side, kind) then
            strokeCounted(run, side)
            pin(run, side, point, true, axis)
            feedback(run, 'impale', side, point, axis)
            run.resetting[side] = {distance=0, kind=kind, impaled=true, pinned=true, point=point, since=run.clock}
            run.cooldown[side] = run.clock+.14
            return 'replant'
        end
        return strike(run, side, kind, point, axis, here, hand, contact, motion, sample)
    end

    -- Fin du coup de grâce : celle du coup choisi (coupes, chute, impulsion) ; le Démembrement vide le ventre.
    local function finish(run)
        run.inside = {}
        for side = 1, 2 do finisher.leanStop(side, 'combo_end') end
        finisher.holdBlade(run.player, -1, 0)
        local ending = run.finisher.ending
        Target.execute(run.target, run.player, run.clock, ending)
        if finisher.blood then
            pcall(function()
                for side=1,2 do
                    local k=finisher.katana
                    if not k or k.deployed[side] then finisher.stain(run.target,side,.85,k and k.now or run.clock) end
                end
            end)
        end
        if ending.gore == 'belly' and finisher.extraBlood then
            local chest = strikePoint(run.target)
            local axis = directionTo(run.player:GetWorldPosition(), run.target:GetWorldPosition())
            for i = -1, 1 do
                finisher.spray(run.target, Vector4.new(chest.x, chest.y, chest.z-.30+.05*i, 1), axis, nil, true)
            end
        end
        cardHide()
    end

    -- Rend 'ragdoll' ou 'knockdown' si l'ennemi est à terre, sinon nil.
    local function fallen(run)
        local ok, down = pcall(function()
            if run.target:IsRagdolling() then return 'ragdoll' end
            local reaction = run.target:GetHitReactionComponent()
            return reaction ~= nil and reaction:IsInKnockdown() and 'knockdown' or nil
        end)
        return ok and down or nil
    end

    local function tickCombo(run, blades, stamp, origin)
        if run.target:IsDead() and not run.executing then
            log('event=finisher_target_died step=' .. tostring(run.combo and run.combo.index))
            finisher.stop('target'); return
        end
        if not run.target:IsActive() or not run.player:HasFinisherAvailable() then finisher.stop('target'); return end
        local elapsed = (stamp-run.stamp)%16777216
        if elapsed == 0 then return end
        if elapsed > 280 then finisher.stop('tracking'); return end
        local body = run.lastOrigin and subtract(origin, run.lastOrigin) or {x=0,y=0,z=0}
        run.lastOrigin = origin
        run.delta = math.min(elapsed, 80)*.001
        run.clock = run.clock+run.delta
        local last = run.last
        run.last, run.stamp = blades, stamp
        run.lastRaw = run.raw
        if rawHandWorld then
            local ok1, r1 = pcall(rawHandWorld, 0)
            local ok2, r2 = pcall(rawHandWorld, 1)
            run.raw = {ok1 and valid(r1) and r1 or nil, ok2 and valid(r2) and r2 or nil}
        else
            run.raw = nil
        end
        tickHitStop(run)
        if run.still then freezeOthers(run) end
        if not run.executing and not run.executeAt and not run.combo.done then
            local lowHp = Target.keepHealth(run.target, run.player, run.clock)
            if lowHp then log(('event=finisher_health_restored hp=%.0f to=%d'):format(lowHp, Target.HEALTH)) end
            Target.tick(run.target, run.player, run.clock)
        end
        if run.executing then
            local outcome, cuts, method = Target.tickExecution(run.target, run.player, run.clock)
            if method then
                log(('event=finisher_kill npc=%s method=%s'):format(tostring(run.target:GetEntityID().hash), method))
            end
            for _, cut in ipairs(cuts or {}) do
                log(('event=finisher_sever part=%s ok=%s'):format(cut.part, tostring(cut.ok)))
            end
            if outcome ~= 'playing' then
                complete(run)
                finisher.stop('complete')
            end
            return
        end
        if run.lodged then
            complete(run)
            finisher.stop('complete')
            return
        end
        if run.executeAt then
            if run.clock >= run.executeAt then
                run.executeAt, run.executing = nil, true
                finish(run)
            end
            return
        end
        -- Filet de sécurité : sous gel, un atterrissage est jugé mortel. V soulevé ou tombé de plus de 0,3 m
        -- arrête le combo, et le monde reprend avant l'atterrissage.
        local altitude = run.player:GetWorldPosition().z
        run.groundZ = run.groundZ or altitude
        -- Essai du 10 décembre : trois élans arrêtés à -0,31 m. Pendant l'élan, V suit le sol vers la cible : 0,8 m.
        if math.abs(altitude-run.groundZ) > (run.leap and .8 or .3) then
            log(('event=finisher_airborne rise_m=%.2f lunging=%s'):format(altitude-run.groundZ,
                tostring(run.leap or run.catchUp ~= nil)) .. peakText())
            pcall(finisher.approach, run.player, 0, finisher.zero)
            finisher.stop('airborne'); return
        end
        local down = run.combo and not run.leap and fallen(run)
        if down then
            -- Une chute ne remplace jamais le geste final du combo libre.
            log(('event=finisher_fallen step=%d reason=%s hp=%s'):format(run.combo.index, down, healthText(run.target)))
            if run.combo.free then
                finisher.stop('fallen')
                return
            end
            if run.catchUp then
                pcall(finisher.approach, run.player, 0, finisher.zero)
                run.catchUp, run.positioning = nil, nil
            end
            thaw(run)
            run.executing = true
            finish(run)
            return
        end
        if run.leap or run.catchUp then
            local chestNow = strikePoint(run.target)
            local axisNow, gapNow, heightNow, _, hereNow = combatGap(run.player, run.target, chestNow)
            local retreat = run.catchUp and run.catchUp.retreat == true
            local wantDist = (run.catchUp and run.catchUp.targetDist) or (strikeDistance+run.spacing)
            local stopDist = (run.catchUp and run.catchUp.closeStop) or (closeDistance+run.spacing)
            local close = false
            if gapNow then
                if retreat then
                    close = gapNow >= (wantDist - .03)
                else
                    local bounds = stepBand(run,run.combo and run.combo:expected())
                    close = gapNow >= (bounds and bounds.min or .70+run.spacing) and gapNow <= math.max(stopDist, wantDist + .03)
                end
            end
            if close then
                pcall(finisher.approach, run.player, 0, finisher.zero)
                log(('event=finisher_%s_close distance=%.2f'):format(
                    run.leap and 'lunge' or (retreat and 'step_back' or 'catch_up'), gapNow) .. peakText())
            end
            -- Pendant un micro-dash court de recalage (modes 6/7), autorise un vrai contact physique de la lame
            -- afin que le geste amorcé connecte dès l'arrivée sans exiger un deuxième mouvement.
            if run.catchUp and run.catchUp.allowHit and run.combo and axisNow and not close then
                local stepNow = run.combo:expected()
                if stepNow and valid(chestNow) then
                    for s = 1, 2 do
                        local k, p, _, motion, sample = stageHit(run, s, last[s], blades[s], body, chestNow, axisNow, stepNow)
                        if k and p then
                            pcall(finisher.approach, run.player, 0, finisher.zero)
                            run.positioning, run.catchUp = nil, nil
                            run.anchor = hereNow
                            run.groundZ = hereNow.z
                            run.nextAutoDashAt = run.clock + .28
                            local wrist = blades[s] and blades[s].wrist
                            land(run, s, k, p, axisNow, hereNow, valid(wrist) and wrist.z or nil, true, motion, sample)
                            return
                        end
                    end
                end
            end
            local final = run.catchUp and not retreat and run.combo and run.combo:expected().side == 0
            if final then
                -- Final à deux lames : l'autre lame peut encore rejoindre le coup pendant l'élan.
                for s = 1, 2 do
                    if not run.catchUp.sides[s] and axisNow and valid(chestNow) then
                        local k, p, sp = stageHit(run, s, last[s], blades[s], body, chestNow, axisNow, run.combo:expected())
                        if k and (p or (sp and sp >= 1.0)) then run.catchUp.sides[s] = k end
                    end
                end
            end
            -- Suivi dynamique en vol (`retarget` C++ via W = 1) : si la cible bouge pendant l'élan ou le micro-dash,
            -- ajuste la destination en continu pour atterrir exactement à `wantDist` devant son torse.
            local pollGoal = finisher.zero
            if not close and axisNow and gapNow then
                if retreat then
                    local remBack = wantDist - gapNow
                    local safe = remBack >= .08 and remBack <= 1.2 and retreatSafeLength(run.player, scaled(axisNow, -1), remBack)
                    if safe then
                        local disp = scaled(axisNow, -safe)
                        disp.z = 0
                        pollGoal = climbRow(disp, 1)
                    end
                else
                    local remFwd = gapNow - wantDist
                    if remFwd > .02 and remFwd <= 9.0 then
                        local disp = scaled(axisNow, remFwd)
                        disp.z = run.leap and (heightNow or 0) or 0
                        pollGoal = climbRow(disp, 1)
                    end
                end
            end
            local phase = close and 2 or finisher.approach(run.player, 2, pollGoal)
            if phase == 2 then
                run.positioning = nil
                if run.leap then
                    run.leap = nil
                    log(('event=finisher_lunge_arrived gap_m=%.2f'):format(gapNow or 0) .. peakText())
                    run.groundZ = run.player:GetWorldPosition().z
                    startCombo(run, blades, stamp, true)
                else
                    local wasRetreat = run.catchUp and run.catchUp.retreat == true
                    run.catchUp = nil
                    log((wasRetreat and 'event=finisher_step_back_arrived' or 'event=finisher_catch_up_arrived') .. peakText())
                    -- Essai casque du 2 décembre : un catch_up qui validait automatiquement le coup en contact=false
                    -- donnait l'impression de frapper dans le vide. Il rapproche V à distance de frappe et laisse le
                    -- vrai contact de la lame valider le geste.
                    run.anchor = run.player:GetWorldPosition()
                    run.groundZ = run.anchor.z
                    run.nextAutoDashAt = run.clock + .28
                    if wasRetreat then run.readyAt = math.max(run.readyAt, run.clock + .05) end
                end
            elseif run.catchUp and (phase ~= 1 or run.clock >= run.catchUp.giveUpAt) then
                -- Un rattrapage qui n'aboutit pas ne bloque pas le combo : le gel revient et le geste suivant reste attendu.
                pcall(finisher.approach, run.player, 0, finisher.zero)
                local wasRetreat = run.catchUp.retreat == true
                run.positioning, run.catchUp = nil, nil
                run.nextAutoDashAt = run.clock + .28
                log((wasRetreat and 'event=finisher_step_back_abandoned' or 'event=finisher_catch_up_abandoned') .. peakText())
            elseif run.leap and phase ~= 1 and (select(2, combatGap(run.player, run.target)) or math.huge) <= catchUpDistance then
                gapNow = select(2, combatGap(run.player, run.target))
                -- Élan arrêté court (un obstacle, un autre personnage) mais la cible est à portée : le combo continue,
                -- le recalage par coup comble l'écart.
                pcall(finisher.approach, run.player, 0, finisher.zero)
                run.positioning, run.leap = nil, nil
                log(('event=finisher_lunge_short gap_m=%.2f phase=%s'):format(gapNow, tostring(phase)) .. peakText())
                run.groundZ = run.player:GetWorldPosition().z
                startCombo(run, blades, stamp, true)
            elseif phase ~= 1 then
                if run.leap then gapNow = select(2, combatGap(run.player, run.target)) end
                log(('event=finisher_lunge_blocked gap_m=%s phase=%s'):format(gapNow and ('%.2f'):format(gapNow) or 'nil',
                    tostring(phase)) .. peakText())
                finisher.stop('approach_blocked')
            end
            return
        end
        local chest = strikePoint(run.target)
        local axis, distance, _, eyeRef, here, spot = combatGap(run.player, run.target, chest)
        if not axis then finisher.stop('range'); return end
        -- Point posé du torse : suit la cible avec environ 0,5 s de retard. Pendant un recul (0,75 s), il reste en
        -- arrière ; une dérive réelle, même oscillante (±0,2 m sous étourdissement), est vite rattrapée.
        run.rest = run.rest or spot
        local blend = 1-math.exp(-run.delta/.5)
        run.rest = {x=run.rest.x+(spot.x-run.rest.x)*blend, y=run.rest.y+(spot.y-run.rest.y)*blend,
            z=run.rest.z+(spot.z-run.rest.z)*blend}
        local away = math.sqrt((spot.x-run.rest.x)^2+(spot.y-run.rest.y)^2)
        local drift = math.sqrt((here.x-run.anchor.x)^2+(here.y-run.anchor.y)^2)
        local left, right = enabledHands()
        local reason = run.combo:check({playerDrift=drift, bladesOut=finisher.katana~=nil or left and right, menu=false,
            targetDead=run.target:IsDead(), playerDown=false}, run.clock)
        if reason then finisher.stop(reason); return end
        if run.timeSystem and not run.worldConfirmed then
            local world = run.timeSystem:GetActiveTimeDilation()
            local cap = math.max(.02, (run.slowRate or .3)*1.25)
            if run.timeSystem:IsTimeDilationActive(finisher.worldReason) and world <= cap then
                run.worldConfirmed = true
                log('event=finisher_world_frozen scale=' .. tostring(world))
            elseif run.clock >= run.worldUntil then
                log('event=finisher_world_unconfirmed scale=' .. tostring(world))
                finisher.stop('world_freeze'); return
            else
                return
            end
        end
        local expectedStep = run.combo:expected()
        local tearingStep = expectedStep and expectedStep.side == 0
            and (expectedStep.kind == 'outward' or expectedStep.kind == 'up' or expectedStep.kind == 'finish')
        for side = 1, 2 do
            local reset = run.resetting[side]
            if reset and last[side] and blades[side] then
                local before, after = last[side], blades[side]
                local rawB, rawA = reset.pinned and run.lastRaw and run.lastRaw[side],
                    reset.pinned and run.raw and run.raw[side]
                local wrist = valid(rawB) and valid(rawA) and subtract(subtract(rawA, rawB), body)
                    or (valid(before.wrist) and valid(after.wrist) and subtract(subtract(after.wrist, before.wrist), body))
                    or subtract(subtract(after.tip, before.tip), body)
                local inside = run.inside[side]
                local pr = inside and inside.penRail
                local state = inside and inside.resistance
                local lost = false
                if pr then
                    if not finisher.resistance then
                        finisher.holdBlade(run.player, side - 1, 0)
                        inside.penRail, pr = nil, nil
                        lost = true
                    elseif finisher.penetrationState then
                        local okS, pst = pcall(finisher.penetrationState, side - 1)
                        if okS and pst and type(pst.w) == 'number' then
                            if pst.w < 0.5 then
                                lost = true
                                log(('event=finisher_katana_penetration_end side=%s slot=%s peak_cm=%.1f code=%.0f'):format(
                                    handNames[side], pr.bone, (pr.peak or 0) * 100, pst.w))
                            else
                                pr.depth = pst.x or pr.depth
                                pr.slip = pst.y or 0
                                pr.tension = pst.z or 0
                                if pr.depth > (pr.peak or 0) then pr.peak = pr.depth end
                            end
                        end
                    end
                elseif state and not finisher.resistance then
                    -- Désactiver le frottement sans ramener la main à sa pose d'entrée.
                    finisher.holdBlade(run.player,side-1,0)
                    inside.resistance,inside.axis,state=nil,axis,nil
                end
                if state then
                    local ok, active = pcall(Resistance.step,state,rawA,run.clock-inside.since,after,bladeOverlap)
                    lost = not ok or not active
                    reset.point,inside.point=state.point,state.point
                end
                local signed = dot(wrist, pr and pr.axis or (state and state.axis) or axis)
                if reset.kind == 'slash' and after.katana then
                    -- Réarmer aussi une taille de revers ou verticale sur un retour réel.
                    local retreat=subtract(subtract(after.tip,before.tip),body)
                    signed=reset.direction and dot(retreat,reset.direction) or signed
                elseif reset.kind == 'slash' then
                    local lateral = (wrist.x*axis.y-wrist.y*axis.x)*(side == 1 and 1 or -1)
                    local along = reset.direction and dot(wrist, reset.direction)
                    signed = along and math.min(signed, lateral, along) or math.min(signed, lateral)
                end
                reset.distance = math.max(0, reset.distance-signed)
                local pullLimit = pr and 99 or (reset.pinned and (tearingStep and .28 or state and state.pull or PINNED_PULL) or PULL)
                local slashResetLimit = after.katana and .18 or .28
                local slashTimeout = not reset.pinned and reset.kind == 'slash' and (run.clock - (reset.since or run.clock)) >= slashResetLimit
                if lost or slashTimeout or reset.distance >= pullLimit then
                    if lost then
                        if pr then
                            feedback(run, 'release', side, reset.point, pr.axis)
                            unpin(run, side)
                        else
                            if valid(rawA) and valid(rawB) and dot(wrist,wrist)<.30^2 and state and state.exited then
                                if run.clock-inside.pulseAt>=.10 then
                                    feedback(run,'release',side,reset.point,axis)
                                else
                                    Resistance.queueExit(run,side,state,run.clock,inside.pulseAt)
                                end
                            end
                            tearOut(run, side)
                            run.combo:drop(side)
                        end
                    elseif reset.pinned then
                        if not state or run.clock-inside.pulseAt>=.10 then
                            feedback(run, state and 'release' or 'tear', side, reset.point, axis)
                        else
                            state.exited=true
                            Resistance.queueExit(run,side,state,run.clock,inside.pulseAt)
                        end
                        unpin(run, side)
                    elseif reset.impaled then
                        feedback(run, 'withdraw', side, reset.point, axis)
                    end
                    run.resetting[side], run.cooldown[side] = nil, run.clock + (after.katana and .08 or .10)
                end
            end
        end
        tickInside(run, axis)
        local flash = run.impact and run.clock-run.impact.since
        if flash and flash < .11 then
            -- Conserver la temporisation de l'impact sans afficher l'éclat dans le combo libre.
            if run.combo.free then
                cardDraw(run.target, 'ready', 0, 0, run.player, nil, nil, false, chest)
            else
                cardDraw(run.target, 'confirm', 0, flash/.11, run.player, run.impact.point, nil, nil, chest)
            end
            return
        end
        if run.clock < run.readyAt then return end
        local step = run.combo:expected()
        local restDistance = select(2, directionTo(eyeRef, run.rest)) or distance
        local band = stepBand(run,step)
        if run.cuedIndex ~= run.combo.index then
            if band and not next(run.inside) and run.clock >= (run.nextAutoDashAt or 0)
                and (distance < band.min or math.min(distance, restDistance) > band.max)
                and startStepDash(run, step, spot, 'step', nil, nil, stamp) then
                run.armed, run.strokeTelemetry = {}, {}
                return
            end
            run.cuedIndex, run.cueSince, run.cuePhase = run.combo.index, run.clock, 0
            hint(run)
        elseif band and not next(run.inside) then
            -- Maintien anti-collé en continu : si l'ennemi se penche/avance dans le visage de V en plein milieu d'étape
            -- (< band.min - 0,06 m), micro-recul doux immédiat pour éviter tout contact "collé sur moi".
            local crowdNow = distance < (band.min - .06)
            if crowdNow and (run.clock >= (run.nextAutoDashAt or 0) or distance < .56) then
                if startStepDash(run, step, spot, 'crowd', nil, nil, stamp) then return end
            end
        end
        -- Le buste au point de repos : pendant un recul, la cible est jusqu'à 45 cm plus loin puis revient.
        -- Au-delà de 0,7 m, elle est considérée comme partie : seul son buste réel compte.
        local restChest = valid(chest) and away <= .7
            and {x=chest.x-(spot.x-run.rest.x), y=chest.y-(spot.y-run.rest.y), z=chest.z}
        -- Un geste est armé près de la hauteur de la zone attendue (cou, torse, ventre) : à hauteur de cou, une taille
        -- passait à 0,70 m du buste (simulateur).
        local aim, restAim = chest, restChest
        if valid(chest) and step.zone then
            local zoneHeight = zoneMarks(run.target)[step.zone]
            if zoneHeight then
                aim = Vector4.new(chest.x, chest.y, zoneHeight, 1)
                restAim = restChest and {x=restChest.x, y=restChest.y, z=zoneHeight}
            end
        end
        -- Réactivité style Arkham Shadow : plus la lame attendue approche la zone visée (ou est armée/plantée prête
        -- à arracher), plus le pictogramme s'intensifie et accélère sa boucle de guidage.
        local engage = 0
        if (step.side == 1 or step.side == 2) and run.armed[step.side] then
            engage = 1
        elseif step.side == 3 and (run.armed[1] or run.armed[2]) then
            engage = 1
        elseif step.side == 0 and ((run.inside[1] and run.inside[2]
                and (step.kind == 'outward' or step.kind == 'up' or step.kind == 'finish'))
            or run.armed[1] or run.armed[2]) then
            engage = 1
        elseif valid(aim) then
            local best = math.huge
            for s = 1, 2 do
                if Combo.allows(step, s) and blades[s] and valid(blades[s].tip) then
                    local offset = subtract(blades[s].tip, aim)
                    best = math.min(best, math.sqrt(dot(offset, offset)))
                end
            end
            if best < .65 then engage = clamp((.65 - best) / .45, 0, 1) end
        end
        run.cuePhase = (run.cuePhase or 0) + run.delta * (1 + .45 * engage)
        local height = Cues.ZONE[step.zone] or 0
        if not step.free and run.wrongAt and run.clock-run.wrongAt < .15 then
            cardDraw(run.target, 'wrong', run.wrongSide, (run.clock-run.wrongAt)/.15, run.player, nil, height, nil, chest)
        elseif step.free then
            -- Combo libre : aucun geste imposé ni suggéré, seul l'anneau de la cible reste affiché.
            cardDraw(run.target, 'ready', 0, run.cuePhase, run.player, nil, height, false, chest, engage)
        else
            cardDraw(run.target, Cues.state(step), step.side, run.cuePhase, run.player, nil, height,
                step.effect == 'final', chest, engage)
        end
        for side = 1, 2 do
            local kind, point, speed, motion, sample = stageHit(run, side, last[side], blades[side], body, chest, axis, step)
            -- Estoc Mantis au bord du corps : attendre la chair 0,12 s au plus, puis le compter comme avant.
            local grazed, entering = run.grazed and run.grazed[side], false
            if grazed then
                if point or not blades[side] then
                    run.grazed[side] = nil
                elseif grazed.at < run.clock or run.clock-grazed.since >= .12 then
                    run.grazed[side] = nil
                    kind, point, motion, sample = 'thrust', grazed.point, grazed.motion, grazed.sample
                else
                    entering = true
                end
            end
            local contact = point ~= nil
            trackStroke(run, side, last[side], blades[side], body, chest, restChest, kind, step, distance)
            -- Une taille se fait bras plié : sa pointe passe plus loin du buste qu'un estoc.
            -- Écarter ou arracher une lame plantée : elle est dans la chair, le geste compte à son point d'entrée
            -- sans contact de balayage (simulateur : l'écartement passait hors de portée de l'aide à la visée).
            local inside = run.inside[side]
            if kind and not point and inside and inside.point and step.side == 0 and Combo.finishes(step, kind)
                and (kind == 'outward' or kind == 'up') and speed and speed >= 1.0 then
                point = inside.point
            end
            local reach = kind == 'slash' and .65 or .55
            -- Étape à deux lames dont l'autre lame est déjà plantée : la cible est à portée, l'aide porte plus loin.
            if step.side == 0 and next(run.inside) and not run.inside[side] then reach = .75 end
            local function gapTo(at)
                local gap = subtract(blades[side].tip, at)
                return math.sqrt(dot(gap, gap))
            end
            local wrist = blades[side] and blades[side].wrist
            local hand = valid(wrist) and wrist.z or nil
            local armed, verdict = run.armed[side], nil
            -- Essai casque du 2 décembre : validé dès la première image d'un geste près de la cible, le coup partait la
            -- lame encore à 30-50 cm du corps. Un geste sans contact est armé ; il part au premier contact réel. S'il
            -- finit sans contact (main arrêtée, pointe qui repart de plus de 2 cm, ou 0,25 s), il n'est pas validé.
            if kind and point then
                run.armed[side] = nil
                verdict = land(run, side, kind, point, axis, here, hand, contact, motion, sample)
            elseif entering then
                run.armed[side], verdict = nil, 'armed'
            else
                local gap = kind and speed and speed >= 1.0 and math.min(distance, restDistance) <= 1.55 and valid(chest)
                    and math.min(gapTo(aim), restAim and gapTo(restAim) or math.huge)
                local assisted = gap and gap <= reach
                local ended = armed ~= nil
                if assisted then
                    if not armed then
                        armed = {kind=kind, since=run.clock, best=gap, hand=hand, kinds={}}
                        run.armed[side] = armed
                    end
                    armed.kinds[kind] = true
                    ended = gap > armed.best+.02 or run.clock-armed.since >= .25
                    if gap < armed.best then armed.best, armed.hand = gap, hand end
                end
                if ended then
                    run.armed[side] = nil
                    -- Combat physique : un geste qui finit sans contact n'est pas validé, sans croix rouge ni retour
                    -- (l'ennemi tenu ne peut pas être rapproché sans à-coup : passage 17, docs/TECHNIQUE.md).
                    log(('event=finisher_gesture_missed side=%s kind=%s best_m=%.2f'):format(handNames[side],
                        armed.kind, armed.best))
                    verdict = 'missed'
                elseif assisted then
                    verdict = 'armed'
                end
            end
            if verdict and verdict ~= 'missed' then
                -- Une étape à deux lames attend l'autre lame : elle peut toucher dans la même image. En combo libre, les
                -- deux lames frappent aussi dans la même image.
                if verdict ~= 'pending' and verdict ~= 'ignored' and verdict ~= 'armed' and verdict ~= 'replant'
                    and not (run.combo.free and verdict == 'accepted') then
                    return
                end
            elseif kind and speed and speed >= 1.0 and run.catchUp and step.side == 0 then
                run.catchUp.sides[side] = kind
                strokeCounted(run, side)
            else
                local dashKind = kind or (verdict == 'missed' and armed and armed.kind)
                local dashFast = (kind and speed and speed >= 1.0) or verdict == 'missed'
                if dashKind and dashFast and (step.side == 0 or step.side == 3 or (step.side == side and step.kind == dashKind))
                    and not next(run.inside) then
                    local gBand = stepBand(run,step)
                    -- Cible posée (`away <= 0,20 m`) : dash-frappe dès `target + 8 cm` (0,90 / 0,94 m).
                    -- Cible en plein recul (`away > 0,20 m`) : attend que le point de repos sorte vraiment (`max + 6 cm`).
                    local gestLimit = gBand and (away > .20 and (gBand.max + .06) or (gBand.target + .08))
                    if gBand and math.min(distance, restDistance) > gestLimit then
                        -- Aucun pas en avant tant qu'une lame est enfoncée : V traînerait l'ennemi figé.
                        -- Dès que le coup attendu passe court, le micro-dash (mode 6) porte V au contact.
                        if startStepDash(run, step, spot, 'gesture', side, dashKind, stamp, gestLimit) then
                            strokeCounted(run, side)
                            if step.side ~= 0 then return end
                        end
                    end
                end
            end
        end
    end

    -- L'entrée du combo demande deux poussées simultanées, sans commande
    -- de lame, de grimpe ou de dash. Ne pas additionner les seuls allers.
    local function doubleThrust(player, target, blades, origin, stamp)
        local prior = finisher.previous
        local k=finisher.katana
        for side=1,2 do
            local blade=blades[side]
            if not blade or not valid(blade.wrist) or shared(trackedSlots[side]) < .5
                or shared(triggerSlots[side]) >= .35 or (not k or k.side~=side) and shared(grabSlots[side]) >= .42 then
                finisher.stroke,finisher.previous=nil,nil
                return false
            end
        end
        local dt=prior and (stamp-prior.stamp)%16777216
        if dt==0 then return false end
        local head,look=headsetAim()
        local toward=directionTo(player:GetWorldPosition(),target:GetWorldPosition())
        if not toward or not head or not look or dot(toward,look)<.70 then
            finisher.stroke,finisher.previous=nil,nil
            return false
        end
        local relativeHead=subtract(head,origin)
        finisher.previous={blades=blades,origin=origin,stamp=stamp,head=relativeHead}
        if not dt or dt>105 then finisher.stroke=nil; return false end
        local body=subtract(origin,prior.origin)
        local both=finisher.stroke or {}
        for side=1,2 do
            local wrist,old=blades[side].wrist,prior.blades[side].wrist
            local move=subtract(subtract(wrist,old),body)
            local length=math.sqrt(dot(move,move))
            if length>math.min(.31,.010*dt) then
                finisher.stroke=nil
                return false
            end
            local stroke=both[side]
            if stroke and (stamp-stroke.start)%16777216>(k and 320 or 260) then stroke=nil end
            local progress=dot(move,toward)
            local speed=progress*1000/dt
            if not stroke and speed>=.65 and progress>=(k and .68 or .80)*length then
                stroke={start=prior.stamp,from=subtract(old,prior.origin),axis=toward,
                    head=prior.head,path=0,speed=0,samples=0}
            end
            if stroke then
                local net=subtract(subtract(wrist,origin),stroke.from)
                stroke.distance=dot(net,stroke.axis)
                stroke.path=stroke.path+length
                stroke.speed=math.max(stroke.speed,speed)
                if speed>=.65 then stroke.samples=stroke.samples+1 end
                -- Le joueur qui se penche avance aussi le casque. Vérifier
                -- qu'il a réellement allongé les bras par rapport à celui-ci.
                local reach=stroke.distance-dot(subtract(relativeHead,stroke.head),stroke.axis)
                if progress<-.025 or stroke.distance<=0 then
                    stroke=nil
                elseif stroke.distance>=(k and .16 or .24) and reach>=(k and .12 or .18)
                    and stroke.distance>=(k and .70 or .80)*stroke.path
                    and stroke.speed>=(k and 1.15 or 1.6) and stroke.samples>=2 then
                    stroke.done=stroke.done or stamp
                else
                    stroke.done=nil
                end
            end
            both[side]=stroke
        end
        finisher.stroke=both
        local left,right=both[1],both[2]
        if not (left and right and left.done and right.done) then return false end
        local function gap(a,b) return math.abs(((a-b+8388608)%16777216)-8388608) end
        local startGap,finishGap=gap(left.start,right.start),gap(left.done,right.done)
        if startGap>(k and 135 or 80) or finishGap>(k and 130 or 75) then
            if k and (not k.gapAt or k.now-k.gapAt>.5) then
                k.gapAt=k.now
                log(('event=katana_combo_miss reason=timing start_ms=%d end_ms=%d'):format(startGap,finishGap))
            end
            return false
        end
        return true, ('left_m=%.2f right_m=%.2f left_mps=%.2f right_mps=%.2f gap_ms=%d start_gap_ms=%d'):format(
            left.distance,right.distance,left.speed,right.speed,finishGap,startGap)
    end

    local function watchAfter(player)
        local watch = finisher.after
        if not watch or not finisher.realTime then return end
        local ok, now = pcall(finisher.realTime)
        if not ok or not now or now-watch.since > 3 then finisher.after = nil; return end
        local okBody, body = pcall(function() return player:GetWorldPosition() end)
        local okHead, head = pcall(function() return Game.VRViewWorldPos() end)
        local function gap(a, b)
            if not a or not b then return 0 end
            return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2)
        end
        body, head = okBody and body or nil, okHead and head or nil
        local dt = now - (watch.lastAt or watch.since)
        watch.lastAt = now
        local bodyMove, headMove = gap(body, watch.body), gap(head, watch.head)
        if not watch.drifted then
            watch.largest = math.max(watch.largest or 0, bodyMove)
            local read, velocity = pcall(function() return player:GetVelocity() end)
            if read and velocity then
                watch.speed = math.max(watch.speed or 0, math.sqrt(velocity.x^2 + velocity.y^2))
            end
        end
        if bodyMove > .25 or headMove > .25 then
            log(('event=finisher_after_jump body_m=%.2f head_m=%.2f after_s=%.2f end=%s dt_ms=%.1f'):format(bodyMove, headMove,
                now-watch.since, tostring(watch.reason), dt*1000))
        end
        watch.body, watch.head = body or watch.body, head or watch.head
        -- Glissement lent (non vu image par image) : déplacement total 1 s après la fin, et sa part « en arrière »,
        -- à l'opposé de la cible.
        if not watch.drifted and now-watch.since >= 1 and watch.startBody then
            watch.drifted = true
            local s, f = watch.startBody, watch.foe
            local back = 0
            if body and f then
                local ax, ay = s.x-f.x, s.y-f.y
                local len = math.sqrt(ax*ax+ay*ay)
                if len > .01 then back = ((body.x-s.x)*ax+(body.y-s.y)*ay)/len end
            end
            log(('event=finisher_after_drift body_m=%.2f head_m=%.2f back_m=%.2f end=%s max_step_m=%.2f max_speed_mps=%.2f inputs=%d peak_x=%.2f peak_y=%.2f'):format(
                gap(body, s), gap(head, watch.startHead), back, tostring(watch.reason), watch.largest, watch.speed or -1,
                watch.samples or 0, watch.MoveX or 0, watch.MoveY or 0))
        end
        if watch.others and now-watch.since <= 2 then
            for _, other in ipairs(watch.others) do
                local okPos, pos = pcall(function() return other.actor:GetWorldPosition() end)
                if okPos and pos then
                    local jump = gap(pos, other.pos)
                    if jump > .6 then
                        log(('event=finisher_after_npc_jump m=%.2f after_s=%.2f'):format(jump, now-watch.since))
                    end
                    other.pos = pos
                end
            end
        end
        -- Essai casque de 17:26 : des ennemis se relevaient après la fin du combo. Une cible encore vivante 0,8 s après
        -- la mise à mort est tuée une seconde fois, une seule.
        if watch.target and not watch.checked and now-watch.since >= .8 then
            watch.checked = true
            local okDead, dead = pcall(function() return watch.target:IsDead() end)
            local hasState, persistent = pcall(function() return watch.target:IsDeadNoStatPool() end)
            local hasID, id = pcall(function() return watch.target:GetEntityID().hash end)
            log(('event=finisher_kill_check dead=%s after_s=%.2f persistent=%s npc=%s'):format(
                tostring(okDead and dead), now-watch.since, hasState and tostring(persistent) or 'unknown',
                hasID and tostring(id) or 'detached'))
            local hasAttach, attached = pcall(function() return watch.target:IsAttached() end)
            if okDead and not dead and not (hasState and persistent) and hasID and (not hasAttach or attached) then
                pcall(Target.kill, watch.target, player, false)
                log('event=finisher_rekill')
            end
        end
    end

    -- Combat ordinaire (combat physique) : hors combo et hors grimpe, une lame Mantis sortie qui touche un des deux
    -- ennemis humains (ou cadavres) les plus proches (2,5 m au plus) le fait réagir / bouger avec frein physique
    -- sur la lame. Le port garde les dégâts. Recense aussi jusqu'à 3 PNJ vivants (<= 2,2 m) pour les capsules PhysX Phase 2.
    local ordinaryState = {
        list={}, npcList={}, npcYield={}, bodies={}, lastFleshHit={0, 0}, wallHold={false, false}, wallCue={0, 0}, wallPlane={},
        nearCorpse={false, false},
        thrust={},
        rub={near=false, nearAt=0, prevDist=nil, prevBL=nil, prevBR=nil, sparkAt=0, soundAt=0, hapticAt=0, fx={}},
    }
    function finisher.stopThrusts(player)
        ordinaryState.exitPulse=nil
        if finisher.katanaPen then pcall(finisher.katanaPen.releaseAll, finisher.katanaPen, player, 'reset') end
        for side in pairs(ordinaryState.thrust) do
            ordinaryState.thrust[side]=nil
            finisher.holdBlade(player,side-1,0)
        end
    end

    -- Un corps mort quitte la liste de visée du jeu, et sa position reste parfois là où il est tombé : garder les
    -- humains croisés récemment, pour retrouver un cadavre porté ou traîné (90 s, 12 corps).
    local function remember(actor, key, now)
        local bodies = ordinaryState.bodies
        local known = bodies[key]
        if known then known.at = now; return end
        local count, oldest = 0, nil
        for name, body in pairs(bodies) do
            count = count+1
            if not oldest or body.at < bodies[oldest].at then oldest = name end
        end
        if count >= 12 then bodies[oldest] = nil end
        local ok, id = pcall(function() return actor:GetEntityID() end)
        if ok and id then bodies[key] = {id=id, at=now} end
    end

    local function nearestBone(actor, from)
        local best
        for _, name in ipairs({'Chest', 'Hips', 'Head'}) do
            local at = finisher.KatanaPen and finisher.KatanaPen.readBone(actor, name)
            local gap = at and math.sqrt((at.x-from.x)^2+(at.y-from.y)^2)
            if gap and (not best or gap < best) then best = gap end
        end
        return best
    end

    local function rememberedCorpses(from, seen, dead, now)
        if not finisher.katana then return end
        for key, body in pairs(ordinaryState.bodies) do
            if now-body.at > 90 or now < body.at then
                ordinaryState.bodies[key] = nil
            elseif not seen[key] then
                local ok, actor, gone = pcall(function()
                    local npc = Game.FindEntityByID(body.id)
                    return npc, not npc or not npc:IsDead()
                end)
                local gap = ok and not gone and nearestBone(actor, from)
                if gap and gap <= 2.2 then
                    body.at = now
                    dead[#dead+1] = {actor=actor, key=key, gap=gap, dead=true, down=false, boss=false, recalled=true}
                end
            end
        end
    end

    local function carryingBody(player)
        local ok, held = pcall(function()
            local board = finisher.psm and Game.GetBlackboardSystem():GetLocalInstanced(player:GetEntityID(), finisher.psm)
            return board and board:GetBool(finisher.psm.Carrying)
        end)
        return ok and held == true
    end

    local function ordinaryTargets(player, now)
        local state = ordinaryState
        if state.scanAt and now-state.scanAt < .1 then return state.list end
        state.scanAt, state.list, state.npcList = now, {}, {}
        if not (TargetSearchQuery and TargetingSet and TS_TargetPartInfo and EAIAttitude) then return state.list end
        local query = TargetSearchQuery.new()
        query.testedSet, query.maxDistance, query.filterObjectByDistance = TargetingSet.Complete, 2.5, true
        query.includeSecondaryTargets, query.ignoreInstigator = true, true
        local result, parts = Game.GetTargetingSystem():GetTargetParts(player, query)
        parts = parts or result
        if type(parts) ~= 'table' then return state.list end
        local from, seen, alive, dead, solid, down = player:GetWorldPosition(), {}, {}, {}, {}, {}
        for _, part in ipairs(parts) do
            local component = TS_TargetPartInfo.GetComponent(part)
            local actor = component and component:GetEntity()
            local id = actor and tostring(actor:GetEntityID().hash)
            if id and not seen[id] then
                seen[id] = true
                local ok, kind, isLivingBody, isBoss = pcall(function()
                    if not (actor:IsA('NPCPuppet') and actor:IsHumanoid()) then return nil, false, false end
                    if actor:IsDead() then return 'dead', false, false end
                    if Impact.mounted(actor) then return nil, false, false end
                    local mirror = false
                    if type(actor.GetRecordID) == 'function' and TDBID and type(TDBID.ToStringDEBUG) == 'function' then
                        local rec = TDBID.ToStringDEBUG(actor:GetRecordID())
                        mirror = rec == 'Character.q110_tpp_male_v' or rec == 'Character.q110_tpp_female_v'
                            or rec == 'Character.johnny_mirror'
                    end
                    local boss = actor:IsBoss() or actor:IsMaxTac()
                    local hostile = not mirror
                        and GameObject.GetAttitudeTowards(actor, player) ~= EAIAttitude.AIA_Friendly
                    if Impact.downed(actor) then
                        return hostile and not boss and GameObject.GetAttitudeTowards(actor,player)==EAIAttitude.AIA_Hostile
                            and 'ko' or nil, false, false
                    end
                    if not actor:IsActive() or Impact.inTransit(actor) then return nil,false,false end
                    local combat = hostile and (not boss or finisher.hybridActive == true)
                    return combat and 'alive' or nil, not mirror, boss
                end)
                local at = ok and (kind or isLivingBody) and actor:GetWorldPosition()
                local gap = at and math.sqrt((at.x-from.x)^2+(at.y-from.y)^2)
                if kind == 'dead' and gap then gap = math.min(gap, nearestBone(actor, from) or gap) end
                if gap and gap <= 2.5 then
                    if kind then
                        remember(actor, id, now)
                        local bucket = kind=='dead' and dead or kind=='ko' and down or alive
                        bucket[#bucket+1] = {actor=actor, key=id, gap=gap, dead=kind == 'dead', down=kind=='ko', boss=isBoss == true}
                    end
                    if isLivingBody and gap <= 2.2 then
                        solid[#solid+1] = {actor=actor, key=id, gap=gap}
                    end
                end
            end
        end
        rememberedCorpses(from, seen, dead, now)
        table.sort(alive, function(a, b) return a.gap < b.gap end)
        table.sort(dead, function(a, b) return a.gap < b.gap end)
        table.sort(solid, function(a, b) return a.gap < b.gap end)
        table.sort(down, function(a,b) return a.gap<b.gap end)
        for k=1,math.min(3,#down) do state.list[#state.list+1]=down[k] end
        for i = 1, math.min(2, #alive) do state.list[#state.list+1] = alive[i] end
        for i = 1, math.min(5, #dead) do state.list[#state.list+1] = dead[i] end
        for i = 1, math.min(3, #solid) do state.npcList[#state.npcList+1] = solid[i] end
        return state.list
    end

    -- Les cibles inactives peuvent quitter TargetingSet et perdre HitRepresentation.
    -- Une trace basse doit identifier le corps lui-même, même après la perte
    -- de sa représentation de combat. Les vivants gardent le filtre hostile.
    local function downedTrace(player,old,current)
        local queries=Game.GetSpatialQueriesSystem()
        if not (queries and TraceResult and queries.SyncRaycastByQueryPreset) then return end
        local function trace(a,b,all)
            local hit,result
            if all then
                hit,result=queries:SyncRaycastByQueryFilter(climbRow(a,1),climbRow(b,1),QueryFilter.ALL(),false,true)
            else
                hit,result=queries:SyncRaycastByQueryPreset(climbRow(a,1),climbRow(b,1),CName.new('Melee'),false,false)
            end
            if not hit or not result or not finitePosition(result.position) then return end
            local actor=TraceResult.GetHitEntity(result)
            if not actor or not actor:IsA('NPCPuppet') or not actor:IsHumanoid()
                or actor:IsBoss() or actor:IsMaxTac() or Impact.mounted(actor) then return end
            local dead=actor:IsDead()
            if dead and not current.katana then return end
            if not dead and (not Impact.downed(actor) or
                GameObject.GetAttitudeTowards(actor,player)~=EAIAttitude.AIA_Hostile) then return end
            local delta=subtract(dead and result.position or actor:GetWorldPosition(),player:GetWorldPosition())
            if dot(delta,delta)>2.5^2 then return end
            return {actor=actor,key=tostring(actor:GetEntityID().hash),dead=dead,down=not dead,trace=result.position,
                surface={point=result.position,normal=result.normal,material=result.material,confirmed=true}}
        end
        local found=trace(old.tip,current.tip) or trace(current.base,current.tip)
        if found or not current.katana then return found end
        -- Certains corps ne participent plus à la requête Melee. Exiger
        -- aussi sur ce trajet une entité identifiée et un contact réel.
        if QueryFilter and queries.SyncRaycastByQueryFilter then
            local ok,hit=pcall(trace,current.base,current.tip,true)
            if ok and hit then return hit end
        end
        for _,u in ipairs({.38,.72}) do
            local hit=trace(shifted(old.base,subtract(old.tip,old.base),u),
                shifted(current.base,subtract(current.tip,current.base),u))
            if hit then return hit end
        end
    end

    local function impactWound(entry,current,point,hitMove,dir,sample,thrust)
        if not finisher.wounds then return end
        if not finisher.bleeds(entry.actor) then
            finisher.spray(entry.actor,point,scaled(dir,-1))
        end
        local context=entry.down and 'ko' or 'ordinary'
        local contact
        local ok,marked,note,source=pcall(function()
            local chest=strikePoint(entry.actor)
            local line=unit(subtract(current.tip,current.base))
            local kind=(thrust or line and dot(line,dir)>.75) and 'thrust' or 'slash'
            local hit=finisher.wounds.locate(entry.actor,point,dir,chest,nil,slotPoint,sample)
            if not hit then return false,'normal','none' end
            contact=hit
            local mark,result=finisher.wounds.mark(entry.actor,kind,point,hitMove,dir,chest,hit)
            return mark,result,hit.source
        end)
        log(('event=impact_wound context=%s decal=%s source=%s result=%s'):format(
            context,tostring(ok and marked),source or 'none',tostring(ok and note or marked)))
        return contact
    end

    local function ordinaryContact(player, entry, side, old, current, speed, tipMove, rawMove, rawHand, previous, dtStep, now, visibleTip, hybridMode, wristMove)
        if (finisher.impale and finisher.impale:hasLiving(side))
            or (finisher.katanaPen and finisher.katanaPen:isActive(side)) then return end
        -- Sur cadavre, exige le mouvement réel du contrôleur (`rawMove`) afin qu'un ressaut du solveur main immobile
        -- ne déclenche jamais d'impact ni de bruit de slash fantôme.
        if (entry.dead or entry.down) and not rawMove then return end
        if entry.down and (entry.actor:IsDead() or not Impact.downed(entry.actor) or Impact.mounted(entry.actor)
            or GameObject.GetAttitudeTowards(entry.actor,player)~=EAIAttitude.AIA_Hostile) then return end
        local base,point,sample=current.base,entry.trace,entry.surface
        local part, hitAlong = nil, 0.85
        -- Sur un cadavre (toutes lames) ou un ennemi vivant au katana, valider STRICTEMENT le contact
        -- contre les vraies capsules osseuses 3D dès que le squelette existe :
        -- empêche la capsule HitRepresentation géante (debout à 1,80 m sur cadavre couché, ou ~40 cm
        -- de rayon sur vivant) de déclencher sang/dégâts dans le vide !
        if (entry.dead or current.katana) and finisher.KatanaPen and finisher.KatanaPen.findCorpseBodyContact then
            local bodyHit, hasSkel = finisher.KatanaPen.findCorpseBodyContact(entry.actor, old, current)
            if hasSkel then
                if not bodyHit then return end
                point = point or bodyHit.entryPoint
                hitAlong = bodyHit.along or 0.85
            end
        end
        if not point then
            part = entry.actor:FindComponentByName(finisher.hitShape)
            if not part then return end
            local ok, overlap = pcall(finisher.sweep, part, climbRow(old.base, 1), climbRow(old.tip, 1),
                climbRow(current.base, 1), climbRow(current.tip, 1))
            if not ok or not valid(overlap) then return end
            local along, when = clamp(overlap.y, 0, 1), clamp(overlap.x, 0, 1)
            hitAlong = along
            base = shifted(old.base, subtract(current.base, old.base), when)
            local tip = shifted(old.tip, subtract(current.tip, old.tip), when)
            point = shifted(base, subtract(tip, base), along)
            if not entry.dead and finisher.wounds then
                sample=finisher.wounds.entry(point,subtract(tip,base),along,overlap.z,old,current,part)
            end
        end
        local queries = Game.GetSpatialQueriesSystem()
        if queries and climbRay(queries, base, point, nil, true) then return end
        -- Si la lame est lente (< MIN_HIT_SPEED), entretient uniquement le verrou hitbox sans refrapper ni sonner.
        if speed < Impact.MIN_HIT_SPEED then
            Impact.noteOverlap(entry.key, side, now)
            return
        end
        local hitMove = rawMove or tipMove
        local dir = unit({x=hitMove.x, y=hitMove.y, z=hitMove.z}) or unit({x=tipMove.x, y=tipMove.y, z=tipMove.z}) or {x=0, y=1, z=0}
        if not Impact.accept(entry.key, side, now, dir, speed) then return end
        ordinaryState.lastFleshHit[side] = now
        -- Un nouveau contact de la même main remplace le retour différé du précédent.
        if ordinaryState.exitPulse then ordinaryState.exitPulse[side]=nil end
        if entry.down then
            -- Le port réserve ses coups aux acteurs actifs. Réutiliser l'attaque de
            -- mêlée du mod pour cette cible hors combat une fois le contact confirmé.
            local sent,damage=pcall(function()
                if current.katana then
                    if not finisher.katana:mute(player,.10) then return false end
                    return player:PCOMantisLeapImpact(entry.actor,climbRow(point,1),finisher.katana.weapon)==1
                end
                return player:PCOMantisHybridStrike(entry.actor,climbRow(point,1),climbRow(old.tip,1),
                    climbRow(current.tip,1),speed>=Impact.MEDIUM,speed,finisher.heat and finisher.heat:heat(side) or 0)
            end)
            local ok,reacted=pcall(Impact.hitDowned,entry.actor,{point=point,direction=dir,speed=speed},now)
            pcall(finisher.stain,entry.actor,side,.42,now)
            sense(entry.actor,'slash',side,point,dir,true,player)
            impactWound(entry,current,point,hitMove,dir,sample)
            log(('event=impact context=ko side=%s physics=%s attack=%s source=%s'):format(handNames[side],
                tostring(ok and reacted),tostring(sent and damage==true),entry.trace and 'ray' or 'sweep'))
            return
        end
        if entry.dead then
            -- Pénétration 1-DOF stick-slip au katana sur cadavre (zéro PxD6Joint, zéro ragdoll qui s'envole).
            if current.katana and finisher.katana and finisher.katanaPen and rawHand
                and not ordinaryState.wallHold[side] then
                local okPen, penetrated = pcall(finisher.katanaPen.tryBegin, finisher.katanaPen,
                    player, entry, side, finisher.katana.weapon, current, point, rawHand,
                    wristMove, rawMove, dtStep, now, hitAlong, old)
                if okPen and penetrated then return end
            end
            if current.katana and entry.actor:IsDead() and not Impact.mounted(entry.actor) then
                Impact.hitCorpse(entry.actor,{point=point,side=side,speed=math.min(speed,5),direction=dir})
                finisher.stain(entry.actor,side,.48,now)
            end
            local corpseMode = nil
            if finisher.impale and not current.knife and not (finisher.katanaPen and finisher.katanaPen:justReleased(side, now)) then
                local okImp, res = pcall(function()
                    return finisher.impale:onCorpseContact(player, entry.actor, entry.key, side, point, current,
                        rawMove, dtStep, now)
                end)
                if okImp then corpseMode = res end
            end
            if corpseMode ~= 'dismember' then
                if not current.katana then pcall(finisher.stain, entry.actor, side, .48, now) end
                finisher.spray(entry.actor, point, dir)
                sense(entry.actor, 'slash', side, point, dir, true, player)
            end
            return
        end
        -- Phase 2 hybride : une frappe rapide tranche pendant 160 ms (morsure ImpactDrag 55 ms) sans rebondir sur la capsule.
        ordinaryState.npcYield[entry.key] = ordinaryState.npcYield[entry.key] or {0, 0}
        ordinaryState.npcYield[entry.key][side] = now + .16
        -- Pénétration physique 1-DOF stick-slip au katana sur PNJ vivant (avant FreeDrag / ImpactDrag).
        if current.katana and finisher.katana and finisher.katanaPen and rawHand
            and not ordinaryState.wallHold[side] then
            local okPen, penetrated = pcall(finisher.katanaPen.tryBegin, finisher.katanaPen,
                player, entry, side, finisher.katana.weapon, current, point, rawHand,
                wristMove, rawMove, dtStep, now, hitAlong, old)
            if okPen and penetrated then
                ordinaryState.npcYield[entry.key][side] = now + .35
                ordinaryState.thrust[side] = nil
                return
            end
        end
        if hybridMode and not current.katana and type(player.PCOMantisHybridStrike) == 'function' and Vector4 then
            pcall(function()
                player:PCOMantisHybridStrike(
                    entry.actor,
                    Vector4.new(point.x, point.y, point.z, 1),
                    Vector4.new(old.tip.x, old.tip.y, old.tip.z, 1),
                    Vector4.new(current.tip.x, current.tip.y, current.tip.z, 1),
                    speed >= Impact.MEDIUM,
                    speed,finisher.heat and finisher.heat:heat(side) or 0
                )
            end)
        end
        -- La rotation de l'avant-bras déplace la pointe latéralement, même
        -- quand le contrôleur avance. Retirer aussi la translation du joueur.
        local axis=unit(subtract(current.tip,current.base))
        local forward=wristMove and unit(wristMove)
        local thrust=axis and forward and dot(axis,forward)>.60 and dot(wristMove,axis)>.003
            and dot(axis,hitMove)>0 and dot(wristMove,wristMove)<=.25^2
        local hit=impactWound(entry,current,point,hitMove,dir,sample,thrust)
        local state
        if Resistance and finisher.resistance and thrust and rawHand and previous
            and not ordinaryState.wallHold[side] then
            local ok,s=pcall(Resistance.begin,entry.actor,hit,rawHand,axis,current.tip)
            if not ok or not s then
                s=Resistance.begin(entry.actor,{point=point,slot='Chest',near=false},rawHand,axis,current.tip)
            end
            local travel=subtract(rawHand,previous)
            if s and dot(travel,axis)>.003 and dot(travel,travel)<=.25^2 then
                state=s
                state.part=part or entry.actor:FindComponentByName(finisher.hitShape)
                state.since,state.pulseAt,state.actor=now,now,entry.actor
                ordinaryState.thrust[side]=state
                local held=finisher.holdBlade(player,side-1,4,climbRow(previous,1),axis,.12)
                log(('event=impact_entry side=%s hybrid=%s native=%s'):format(handNames[side],tostring(hybridMode==true),tostring(held)))
            end
        end
        if not entry.boss then
            -- Une petite lame blesse sans ébranler : réaction légère, même à pleine vitesse.
            Impact.hit(entry.actor, {key=entry.key, side=side, point=point,piercing=state~=nil,
                speed=current.knife and math.min(speed,Impact.MEDIUM-.01) or speed}, now)
        end
        pcall(finisher.stain, entry.actor, side, .55, now)
        -- Pas de gros FX de finisher en combat ordinaire (overdraw GPU + doublon GoreRunners).
        sense(entry.actor, state and 'entry' or 'slash', side, point, dir, true, player)
        if state then state.direct=finisher.directHaptics end
        if not state then
            ordinaryState.thrust[side]=nil
            finisher.holdBlade(player, side-1, 2, finisher.zero, dir, current.katana and .075 or .055)
        end
    end

    -- Secours mural quand le solveur natif est indisponible ou désactivé.
    local function updateWallStop(player, blades, deployed, now)
        local state = ordinaryState
        local nativeWalls = finisher.physxReady and finisher.physxEnabled and finisher.physxCensusReady
        if (nativeWalls and not finisher.katana) or not (finisher.wallStop and finisher.bladeHold and wallGroup) then
            for s = 1, 2 do
                if state.wallHold[s] then
                    state.wallHold[s] = false
                    finisher.holdBlade(player, s-1, 0)
                end
                state.wallPlane[s] = nil
            end
            return
        end
        local queries = Game.GetSpatialQueriesSystem()
        if not queries then return end
        local function wallRay(from, to)
            local ok, hit, result = pcall(queries.SyncRaycastByCollisionGroup, queries,
                climbRow(from, 1), climbRow(to, 1), wallGroup, false, false)
            if ok then return hit, result end
        end
        for side = 1, 2 do
            local blade = deployed[side] and blades[side]
            local gripping = shared(grabSlots[side]) >= .42
            if nativeWalls and (not blade or not blade.katana) then
                blade=nil
            end
            if blade and (blade.katana or not gripping) and valid(blade.wrist)
                and not (finisher.impale and finisher.impale:hasLiving(side))
                and not (finisher.katanaPen and finisher.katanaPen:isActive(side)) then
                local rawOk, rawPos
                if rawHandWorld then rawOk, rawPos = pcall(rawHandWorld, side-1) end
                local wrist = rawOk and valid(rawPos) and rawPos or blade.wrist
                local shift = subtract(wrist, blade.wrist)
                local freeBase = shifted(blade.base, shift, 1)
                local freeTip = shifted(blade.tip, shift, 1)
                local previous = state.wallPlane[side]
                local contactTip = freeTip
                if previous then
                    local depth = dot(subtract(freeTip, previous.point), previous.normal)
                    contactTip = shifted(freeTip, previous.normal, -depth)
                end
                local hit, result
                if previous then
                    hit, result = wallRay(shifted(contactTip, previous.normal, .035), shifted(contactTip, previous.normal, -.035))
                end
                if not hit then
                    local axis = unit(subtract(freeTip, freeBase))
                    if axis then
                        hit, result = wallRay(freeBase, shifted(freeTip, axis, .012))
                    end
                end
                local p = hit and result and result.position
                local n = hit and result and result.normal and unit(result.normal)
                if finitePosition(p) and n then
                    if previous and dot(previous.normal, n) >= .98 and math.abs(dot(subtract(p, previous.point), n)) <= .012 then
                        p, n = previous.point, previous.normal
                    end
                    state.wallPlane[side] = {point=p, normal=n, at=now}
                elseif previous and now - previous.at <= .035 then
                    p, n = previous.point, previous.normal
                else
                    state.wallPlane[side] = nil
                end
                if finitePosition(p) and n then
                    local pen = math.min(dot(subtract(freeTip, p), n), dot(subtract(freeBase, p), n))
                    if pen <= .006 and pen >= -.42 then
                        local planeWrist = shifted(wrist, n, .003-pen)
                        finisher.holdBlade(player, side-1, 3, climbRow(planeWrist, 1), n, .14)
                        if not state.wallHold[side] and now - state.wallCue[side] >= .28 then
                            state.wallCue[side] = now
                            if finisher.hapticPulse then pcall(finisher.hapticPulse, side-1, .30, 32) else pulse(side) end
                            if playSound and climb.sounds and climb.sounds[2] then pcall(playSound, player, climb.sounds[2]) end
                        end
                        state.wallHold[side] = true
                    elseif state.wallHold[side] then
                        state.wallHold[side] = false
                        finisher.holdBlade(player, side-1, 0)
                    end
                elseif state.wallHold[side] then
                    state.wallHold[side] = false
                    finisher.holdBlade(player, side-1, 0)
                end
            elseif state.wallHold[side] then
                state.wallHold[side] = false
                state.wallPlane[side] = nil
                finisher.holdBlade(player, side-1, 0)
            end
        end
    end

    -- Distance et points les plus proches entre deux segments 3D [p1,q1] et [p2,q2] (Ericson §5.1.9).
    local function closestSegments(p1, q1, p2, q2)
        local d1, d2, r = subtract(q1, p1), subtract(q2, p2), subtract(p1, p2)
        local a, e, f = dot(d1, d1), dot(d2, d2), dot(d2, r)
        if a <= 1e-6 or e <= 1e-6 then return nil end
        local c, b = dot(d1, r), dot(d1, d2)
        local denom = a * e - b * b
        local s = denom > 1e-6 and clamp((b * f - c * e) / denom, 0, 1) or 0
        local t = (b * s + f) / e
        if t < 0 then
            t = 0
            s = clamp(-c / a, 0, 1)
        elseif t > 1 then
            t = 1
            s = clamp((b - c) / a, 0, 1)
        end
        local c1 = shifted(p1, d1, s)
        local c2 = shifted(p2, d2, t)
        local gap = subtract(c1, c2)
        return c1, c2, math.sqrt(dot(gap, gap)), d1, d2, s, t, math.sqrt(a), math.sqrt(e)
    end

    local function stainCorpse(entry, side, blade, now)
        local state = ordinaryState
        if now - state.lastFleshHit[side] < .16 then return end
        local ok, slots = pcall(entry.actor.GetSlotComponent, entry.actor)
        if not (ok and slots) then return end
        local points = {}
        for index, name in ipairs(finisher.npcSlotNames) do
            local got, pos = pcall(function()
                local found, transform = slots:GetSlotTransform(name)
                if found then return WorldPosition.ToVector4(WorldTransform.GetWorldPosition(transform)) end
            end)
            if got and finitePosition(pos) then points[index] = pos end
        end
        for _, bone in ipairs(finisher.npcBones) do
            local a, b = points[bone[1]], points[bone[2]]
            if a and b then
                local _, _, distance = closestSegments(blade.base, blade.tip, a, b)
                if distance and distance <= bone[3] * .8 then
                    state.lastFleshHit[side] = now
                    if not finisher.bleeds(entry.actor) then return end
                    finisher.stain(entry.actor, side, .28, now)
                    log(('event=blade_blood_corpse side=%s'):format(handNames[side]))
                    return
                end
            end
        end
    end

    local function ageRubSparks(dt)
        local fx = ordinaryState.rub.fx
        for i = #fx, 1, -1 do
            fx[i].remaining = fx[i].remaining - dt
            if fx[i].remaining <= 0 then
                pcall(function() fx[i].instance:Kill() end)
                table.remove(fx, i)
            end
        end
    end

    local function spawnRubSpark(resource, point, direction)
        if not resource then return end
        local ok, inst = pcall(climbFx, resource, point, direction)
        if not (ok and inst) then return end
        local fx = ordinaryState.rub.fx
        if #fx >= 2 then
            local oldest = table.remove(fx, 1)
            pcall(function() oldest.instance:Kill() end)
        end
        fx[#fx+1] = {instance=inst, remaining=.18}
    end

    -- Étincelles sobres, grincement métallique et retour haptique bilatéral lorsqu'on entrechoque ou frotte les 2 lames :
    -- - Poser doucement une lame sur l'autre : léger clic métal + micro-haptique, ZÉRO étincelle.
    -- - Choc franc (>= 1,25 m/s) ou vrai frottement en vitesse 3D réelle (>= 0,65 m/s) : étincelles mesurées au point exact.
    local function updateBladeRub(player, blades, deployed, dt, now)
        ageRubSparks(dt)
        local rub = ordinaryState.rub
        local bL, bR = deployed[1] and blades[1], deployed[2] and blades[2]
        if not (bL and bR and bL.base and bL.tip and bR.base and bR.tip) then
            rub.near, rub.prevDist, rub.prevBL, rub.prevBR = false, nil, nil, nil
            return
        end
        local dL0, dR0 = subtract(bL.tip, bL.base), subtract(bR.tip, bR.base)
        local pL, pR, dist, dL, dR, s, t = closestSegments(bL.base, bL.tip, bR.base, bR.tip)
        if not dist then
            rub.near, rub.prevDist, rub.prevBL, rub.prevBR = false, nil, nil, nil
            return
        end
        local closingSpeed = (rub.prevDist and dt > 0) and ((rub.prevDist - dist) / dt) or 0
        -- Vitesse relative 3D réelle au point exact (s, t) courant : invariante à la marche du joueur
        -- et immunisée contre la divergence de (s, t) lorsque les 2 lames reposent presque parallèles.
        local rubSpeed = 0
        if rub.prevBL and rub.prevBR and dt > 0 then
            local prevPL = shifted(rub.prevBL.base, rub.prevBL.seg, s)
            local prevPR = shifted(rub.prevBR.base, rub.prevBR.seg, t)
            local vRel = scaled(subtract(subtract(pL, prevPL), subtract(pR, prevPR)), 1 / dt)
            local uL, uR = unit(dL), unit(dR)
            -- Projette dans le plan des deux lames pour ne retenir que le vrai glissement acier-sur-acier.
            local planeN = unit(cross(dL, dR))
            if planeN then
                vRel = shifted(vRel, planeN, -dot(vRel, planeN))
            elseif uL then
                local along = dot(vRel, uL)
                vRel = scaled(uL, along)
            elseif uR then
                local along = dot(vRel, uR)
                vRel = scaled(uR, along)
            end
            rubSpeed = math.sqrt(dot(vRel, vRel))
        end
        rub.prevDist = dist
        rub.prevBL = {base=bL.base, seg=dL0}
        rub.prevBR = {base=bR.base, seg=dR0}

        if dist > .052 then
            rub.near = false
            return
        end
        if dist > .036 and not rub.near then return end

        rub.nearAt = now
        local contact = scaled(shifted(pL, pR, 1), .5)
        local spray = unit(cross(dL, dR)) or {x=0, y=0, z=1}
        if spray.z < -.35 then spray = scaled(spray, -1) end
        local hapticFn = finisher.hapticPulse
        if not rub.near then
            rub.near = true
            local impactSpeed = math.max(closingSpeed, rubSpeed)
            if impactSpeed >= 1.25 and now - rub.sparkAt >= .18 then
                rub.sparkAt = now
                local fxRes = (impactSpeed >= 2.60 and climb.impactSparks) or climb.slideSparks or climb.impactSparks
                spawnRubSpark(fxRes, contact, spray)
            end
            if now - rub.soundAt >= .22 and playSound and climb.sounds and climb.sounds[2] then
                rub.soundAt = now
                pcall(playSound, player, climb.sounds[2])
            end
            if now - rub.hapticAt >= .14 then
                rub.hapticAt = now
                local amp = impactSpeed >= 1.25 and .44 or .20
                local ms = impactSpeed >= 1.25 and 38 or 20
                for side = 1, 2 do
                    if hapticFn then pcall(hapticFn, side-1, amp, ms) else pulse(side) end
                end
            end
        elseif rubSpeed >= .65 then
            if now - rub.sparkAt >= .18 then
                rub.sparkAt = now
                spawnRubSpark(climb.slideSparks or climb.impactSparks, contact, spray)
            end
            if now - rub.hapticAt >= .10 then
                rub.hapticAt = now
                local amp = math.min(.28, .12 + rubSpeed * .08)
                for side = 1, 2 do
                    if hapticFn then pcall(hapticFn, side-1, amp, 20) else pulse(side) end
                end
            end
            if now - rub.soundAt >= .30 and playSound and climb.sounds then
                rub.soundAt = now
                local cue = rubSpeed >= 1.45 and climb.sounds[1] or climb.sounds[2]
                if cue then pcall(playSound, player, cue) end
            end
        end
    end

    -- Le contact bref hors combo ne change ni l'orientation ni la position du PNJ.
    local function ordinaryDrag(player,side,blade,wrist,now)
        local s=ordinaryState.thrust[side]
        if ordinaryState.exitPulse then
            tickExit(ordinaryState,side,now,not s and blade and wrist and not ordinaryState.wallHold[side])
        end
        if not s then return end
        local wall=ordinaryState.wallHold[side]
        local elapsed=now-s.since
        local ok,active=pcall(function()
            return finisher.resistance and not wall and elapsed>=0 and elapsed<.55 and blade and wrist
                and s.actor:IsActive() and not s.actor:IsDead() and Resistance.step(s,wrist,elapsed,blade,bladeOverlap)
                and s.stroke>-.09
        end)
        if not ok or not active then
            ordinaryState.thrust[side]=nil
            if not wall then finisher.holdBlade(player,side-1,0) end
            if ok and wrist and blade and not wall and finisher.resistance and elapsed<.55
                and (s.exited or s.retracting) then
                if now-s.pulseAt>=.10 then sense(s.actor,'release',side,s.point,s.axis,true,player)
                else Resistance.queueExit(ordinaryState,side,s,now,s.pulseAt) end
            end
            log(('event=impact_drag side=%s duration_ms=%.0f contact=%s depth_cm=%.1f gap_cm=%.1f passage=%s'):format(
                handNames[side],elapsed*1000,s.exitReason or 'other',s.peak*100,(s.gap or 0)*100,tostring(s.deep==true)))
            return
        end
        finisher.holdBlade(player,side-1,4,finisher.zero,s.axis,.12)
        if s.crossed then
            s.pulseAt=now
            if finisher.hapticPulse then pcall(finisher.hapticPulse,side-1,.95,75,14) else pulse(side) end
            log(('event=impact_passage side=%s depth_cm=%.1f %s'):format(handNames[side],s.depth*100,dragReadout(side,s)))
        else
            s.pulseAt=friction(s,side,now,s.pulseAt)
        end
    end

    -- Une erreur du plantage faisait perdre l'estoc sans laisser de trace dans le journal.
    local function penError(where, err, now)
        if now-(ordinaryState.penErrorAt or -10) < 2 then return end
        ordinaryState.penErrorAt = now
        log(('event=katana_penetration_error at=%s reason=%s'):format(where, tostring(err):gsub('[%c]', ' ')))
    end

    local function ordinary(player, blades, deployed, now, hybridMode)
        local k=finisher.katana
        if k then hybridMode=k.deployed[3-k.side] end
        finisher.hybridActive = hybridMode == true
        local state = ordinaryState
        local prior, priorAt, priorBody = state.blades, state.at, state.body
        local priorHands, rawHands = state.rawHands, {}
        local priorRaw, rawBlades = state.rawBlades, {}
        if rawHandWorld then
            for side = 1, 2 do
                local ok, pos = pcall(rawHandWorld, side-1)
                if ok and valid(pos) then
                    rawHands[side] = pos
                    local blade = blades[side]
                    if blade and valid(blade.wrist) then
                        local shift = subtract(pos, blade.wrist)
                        if dot(shift, shift) <= .55^2 then
                            rawBlades[side] = {base=shifted(blade.base, shift, 1), tip=shifted(blade.tip, shift, 1)}
                        end
                    end
                end
            end
        end
        local body = player:GetWorldPosition()
        state.blades, state.at, state.body, state.rawHands = blades, now, body, rawHands
        state.rawBlades = rawBlades
        -- Un combo vient de se terminer lame plantée : la reprendre ici, sans la relâcher.
        local lodged = finisher.lodgedAt and now-finisher.lodgedAt < 1 and now >= finisher.lodgedAt
        finisher.lodgedAt = nil
        -- Un à-coup du jeu n'arrache pas une lame plantée. Au-delà d'une demi-seconde, c'est une vraie interruption.
        local stutter = priorAt and now-priorAt<=.5 and finisher.katanaPen
            and (finisher.katanaPen:isActive(1) or finisher.katanaPen:isActive(2))
        if (not priorAt or now-priorAt>.1) and not lodged and not stutter then finisher.stopThrusts(player) end
        updateWallStop(player, blades, deployed, now)
        if not prior or not priorAt or now-priorAt <= 0 or now-priorAt > .1 then
            ageRubSparks(.016)
            return
        end
        local dtStep = now - priorAt
        local moved, targets = subtract(body, priorBody), nil
        updateBladeRub(player, blades, deployed, dtStep, now)
        local thrustMoves, strikeSpeeds = {}, {0, 0}
        for side = 1, 2 do
            local old, current = prior[side], blades[side]
            -- Les lames Mantis empruntent le même rail que le katana, chacune de son côté.
            if current and not current.katana then current.mantis = true end
            local penWeapon = current and (not current.katana and 'mantis' or k and k.weapon) or nil
            if finisher.katanaPen and current and deployed[side] then
                pcall(finisher.katanaPen.recordMotion, finisher.katanaPen, side, current,
                    rawHands[side] or current.wrist, body, now)
            end
            local wasPen = finisher.katanaPen and finisher.katanaPen:isActive(side) or false
            local penActive = false
            if wasPen and not deployed[side] then
                finisher.katanaPen:release(player, side, 'stowed', now)
                state.penJustEnded = state.penJustEnded or {0, 0}
                state.penJustEnded[side] = now + 0.20
            elseif wasPen then
                local okTick, stillIn = pcall(finisher.katanaPen.tick, finisher.katanaPen,
                    player, side, penWeapon, rawHands[side] or (current and current.wrist), now, current)
                if not okTick then penError('tick', stillIn, now) end
                penActive = okTick and stillIn == true
                if not penActive then
                    state.penJustEnded = state.penJustEnded or {0, 0}
                    state.penJustEnded[side] = now + 0.20
                end
            end
            local penCooldown = state.penJustEnded and now < (state.penJustEnded[side] or 0)
            if not penActive then
                ordinaryDrag(player,side,deployed[side] and current,rawHands[side],now)
            end
            if not penActive and not penCooldown and deployed[side] and old and current and old.katana==current.katana then
                local tipMove = subtract(subtract(current.tip, old.tip), moved)
                local rawMove = priorHands and priorHands[side] and rawHands[side]
                    and subtract(subtract(rawHands[side], priorHands[side]), moved)
                local free, oldFree = rawBlades[side], priorRaw and priorRaw[side]
                local rawTipMove = free and oldFree and subtract(subtract(free.tip, oldFree.tip), moved) or rawMove
                local solvedSpeed = math.sqrt(dot(tipMove, tipMove)) / dtStep
                local realTipSpeed = rawTipMove and (math.sqrt(dot(rawTipMove, rawTipMove)) / dtStep) or solvedSpeed
                -- Mesure la vitesse de frappe réelle sur la main/lame brute plafonnée à 10 m/s (élimine les pics solveur 17+ m/s).
                local speed = math.min(realTipSpeed, 10.0)
                if rawMove then strikeSpeeds[side] = math.sqrt(dot(rawMove, rawMove)) / dtStep end
                if current.katana and now-(state.carryAt or 0) >= .05 then
                    state.carryAt = now
                    local carrying = carryingBody(player)
                    if carrying then
                        -- Cadavre tenu à hauteur du buste : l'identifier sur la lame, quelle que soit sa vitesse.
                        local ok, entry = pcall(downedTrace, player, old, current)
                        if ok and entry and entry.dead then remember(entry.actor, entry.key, now) end
                    end
                    if carrying ~= state.carrying then
                        state.carrying = carrying
                        local bodies = 0
                        for _ in pairs(state.bodies) do bodies = bodies+1 end
                        log(('event=katana_body_held held=%s known=%d'):format(tostring(carrying), bodies))
                    end
                end
                targets = targets or ordinaryTargets(player, now)
                -- Détection anatomique directe pour les estocs au katana (vivants dès 0,42 m/s, cadavres dès 0,24 m/s),
                -- strictement sur les capsules osseuses réelles (zéro coup à côté dans HitRepresentation).
                -- `preThrust` pré-mute le port VR et saute `ordinaryContact` sur la frame d'approche pour éviter les multi-coups.
                local skipOrdinary = false
                if penWeapon and finisher.katanaPen and finisher.penetrationRail and not state.wallHold[side] then
                    local okScan, didPen, penEntry, _, _, preThrust = pcall(finisher.katanaPen.scanAndBegin,
                        finisher.katanaPen, player, targets, side, penWeapon, old, current,
                        rawHands[side] or current.wrist, body, rawMove, rawTipMove or tipMove, dtStep, now)
                    if okScan and didPen then
                        penActive = true
                        skipOrdinary = true
                        state.thrust[side] = nil
                        if penEntry then
                            Impact.noteOverlap(penEntry.key, side, now)
                            if not penEntry.dead then
                                state.npcYield[penEntry.key] = state.npcYield[penEntry.key] or {0, 0}
                                state.npcYield[penEntry.key][side] = now + .35
                            end
                        end
                    elseif okScan and preThrust then
                        skipOrdinary = true
                    elseif not okScan then
                        penError('scan', didPen, now)
                    end
                end
                -- Aucun corps : mur, table, voiture. La lame tenue contre un mur compte aussi.
                if penWeapon and current.katana and not penActive and not skipOrdinary and finisher.katanaPen and finisher.penetrationRail then
                    local okSolid, stuck = pcall(finisher.katanaPen.scanSolid, finisher.katanaPen, player, side, penWeapon, current,
                        rawHands[side] or current.wrist, now)
                    if not okSolid then penError('solid', stuck, now)
                    elseif stuck then
                        penActive, skipOrdinary = true, true
                        state.thrust[side], state.wallHold[side], state.wallPlane[side] = nil, false, nil
                    end
                end
                if not penActive and not skipOrdinary then
                    local traced
                    if rawTipMove and speed>=Impact.MIN_HIT_SPEED and math.min(current.tip.z,old.tip.z)<body.z+.92 then
                        local ok,entry=pcall(downedTrace,player,old,current)
                        if ok and entry then
                            remember(entry.actor,entry.key,now)
                            traced=entry.key
                            ordinaryContact(player,entry,side,old,current,speed,tipMove,rawTipMove,
                                rawHands[side],nil,dtStep,now,current.tip,hybridMode,rawMove)
                        end
                    end
                    for _, entry in ipairs(targets) do
                        if entry.key~=traced and (speed >= Impact.MIN_HIT_SPEED or Impact.isLocked(entry.key, side, now)) then
                            ordinaryContact(player, entry, side, old, current, speed,
                                tipMove, rawTipMove, rawHands[side], priorHands and priorHands[side], dtStep, now, current.tip, hybridMode, rawMove)
                        end
                        if entry.dead and rawMove and speed >= .08 and finisher.blood and finisher.npcBones then
                            stainCorpse(entry, side, current, now)
                        end
                    end
                end
            else
                state.thrust[side] = nil
            end
        end
        if finisher.impale then
            pcall(function()
                finisher.impale:tick(player, blades, prior, deployed, dtStep, now)
            end)
        end
        if finisher.parry then
            local guards = k and k.knife and {k.side==2 and deployed[1], k.side==1 and deployed[2]} or deployed
            local hPos, hFwd = headsetAim()
            pcall(function()
                finisher.parry:update({
                    player = player,
                    playerPos = body,
                    headPos = hPos,
                    headFwd = hFwd,
                    blades = blades,
                    prevBlades = prior,
                    deployed = guards,
                    bodyDelta = moved,
                    dt = dtStep,
                    now = now,
                    enabled = finisher.parryEnabled ~= false,
                    bulletEnabled = finisher.bulletDeflectEnabled ~= false,
                    aimMode = (finisher.bulletAimMode or 1) - 1,
                    requirePerk = finisher.bulletRequirePerk == true,
                    staminaEnabled = true,
                    element = k and {[k.side]=k.element,[3-k.side]=k.otherElement,[3]=k.element} or climb.bladeElement,
                    elemFx = climb.elementSlideFx,
                })
            end)
        end
        local nearCorpse = {false, false}
        local checkTargets = targets or (state.scanAt and now - state.scanAt < .25 and state.list) or ordinaryTargets(player, now)
        if checkTargets and #checkTargets > 0 then
            local function pointSegDistSq(p, a, b)
                local ab = subtract(b, a)
                local ab2 = dot(ab, ab)
                local t = ab2 > 1e-6 and clamp(dot(subtract(p, a), ab) / ab2, 0, 1) or 0
                local d = subtract(p, shifted(a, ab, t))
                return dot(d, d)
            end
            for _, entry in ipairs(checkTargets) do
                if entry.dead and entry.gap and entry.gap <= 1.85 and entry.actor then
                    local pts = {}
                    local okP, p0 = pcall(function() return entry.actor:GetWorldPosition() end)
                    if okP and finitePosition(p0) then pts[#pts+1] = p0 end
                    local okS, slots = pcall(function() return entry.actor:GetSlotComponent() end)
                    if okS and slots and CName then
                        for _, sname in ipairs({'Chest', 'Hips', 'Head'}) do
                            local okT, found, tr = pcall(function() return slots:GetSlotTransform(CName.new(sname)) end)
                            if okT and found and tr then
                                local okSp, sp = pcall(function() return WorldPosition.ToVector4(WorldTransform.GetWorldPosition(tr)) end)
                                if okSp and finitePosition(sp) then pts[#pts+1] = sp end
                            end
                        end
                    end
                    for side = 1, 2 do
                        local cur = deployed[side] and blades[side]
                        if cur and cur.base and cur.tip and not nearCorpse[side] then
                            for _, pt in ipairs(pts) do
                                if pointSegDistSq(pt, cur.base, cur.tip) <= .46 * .46 then
                                    nearCorpse[side] = true
                                    break
                                end
                            end
                        end
                    end
                end
            end
        end
        state.nearCorpse = nearCorpse
        local skewerActive = {
            finisher.impale and (finisher.impale:hasSkewer(1) or finisher.impale:hasLiving(1)) or false,
            finisher.impale and (finisher.impale:hasSkewer(2) or finisher.impale:hasLiving(2)) or false,
        }
        if finisher.surface then
            local clashNow = ordinaryState.rub.near or (now - (ordinaryState.rub.nearAt or 0) < .18)
            pcall(function()
                finisher.surface:update({
                    player = player,
                    weapon = climb.weapon,
                    katana = finisher.katana,
                    blades = blades,
                    pathBlades = rawBlades,
                    strikeSpeeds = strikeSpeeds,
                    prevBlades = prior,
                    deployed = deployed,
                    bodyDelta = moved,
                    dt = dtStep,
                    now = now,
                    touching = {state.wallHold[1] or finisher.physxTouch[1], state.wallHold[2] or finisher.physxTouch[2]},
                    lastFleshHit = ordinaryState.lastFleshHit,
                    skewerActive = {
                        skewerActive[1] or finisher.katanaPen and finisher.katanaPen:isActive(1) or false,
                        skewerActive[2] or finisher.katanaPen and finisher.katanaPen:isActive(2) or false,
                    },
                    nearCorpse = nearCorpse,
                    bladeClash = clashNow,
                    element = climb.bladeElement,
                    elemFx = climb.elementSlideFx,
                    hybrid = hybridMode == true,
                })
            end)
        end
        if finisher.blood then
            pcall(function()
                local blockL = skewerActive[1] or state.wallHold[1] or finisher.physxTouch[1] == true
                local blockR = skewerActive[2] or state.wallHold[2] or finisher.physxTouch[2] == true
                finisher.blood:update({
                    player = player,
                    weapon = climb.weapon,
                    blades = blades,
                    prevBlades = prior,
                    rawHands = rawHands,
                    prevRawHands = priorHands,
                    deployed = deployed,
                    bodyDelta = moved,
                    dt = dtStep,
                    now = now,
                    lastFleshHit = ordinaryState.lastFleshHit,
                    blocked = {blockL, blockR},
                    katanaSide = k and k.side,
                    katanaBusy = k and (k.turnAt~=nil or k.paired or shared(triggerSlots[k.side])>=.35
                        or finisher.airDive and (finisher.airDive.seeking or finisher.airDive.charge)),
                })
            end)
        end
    end

    local function climbing()
        return climb.sample and (climb.sample.mounting or climb.sample.holds[1] or climb.sample.holds[2])
    end

    -- Codes MotionMode partagés avec articulation.hpp. Garder la position exacte d'une prise.
    function finisher.motionMode(side,hybrid)
        if (not hybrid and hands[side].progress~=1) or shared(trackedSlots[side])<.5 then return 0 end
        if climbing() or finisher.run or ordinaryState.thrust[side]
            -- Une posture de garde passive ne bloque pas la mécanique.
            or finisher.parry and finisher.parry.parryUntil and ordinaryState.at
                and (finisher.parry.parryUntil[side] or 0)>ordinaryState.at
            or finisher.airDive and finisher.airDive:isActive() then return 2 end
        if ordinaryState.wallHold[side] or finisher.physxTouch and finisher.physxTouch[side] then return 3 end
        return 1
    end

    -- Phase 2 : projette les capsules cinématiques des 3 PNJ vivants les plus proches (<= 2,2 m) vers PhysX.
    function finisher.syncPhysXPeople(player, leftSim, rightSim, now)
        if not finisher.physxPeople then return end
        if not (player and finisher.physxReady and finisher.physxEnabled and finisher.physxCensusReady
            and (leftSim or rightSim)) then
            if finisher.physxPeopleActive then
                pcall(finisher.physxPeople, {})
                finisher.physxPeopleActive = false
            end
            return
        end
        ordinaryTargets(player, now)
        local npcs = ordinaryState.npcList
        if not npcs or #npcs == 0 then
            if finisher.physxPeopleActive then
                pcall(finisher.physxPeople, {})
                finisher.physxPeopleActive = false
            end
            return
        end
        local rows = {}
        local slotNames = finisher.npcSlotNames
        local bones = finisher.npcBones
        -- La capsule cède dès la vitesse brute d'un coup franc, avant le balayage.
        if handMotion then
            local minSpeed = Impact.MIN_HIT_SPEED
            for s = 1, 2 do
                local okM, vel = pcall(handMotion, s-1, false)
                if okM and valid(vel) and dot(vel, vel) >= minSpeed * minSpeed then
                    finisher.physxFastSlash[s] = now + .14
                end
            end
        end
        local solidL = leftSim and now >= (finisher.physxFastSlash[1] or 0)
        local solidR = rightSim and now >= (finisher.physxFastSlash[2] or 0)
        for _, entry in ipairs(npcs) do
            if #rows >= 62 then break end
            local okAlive, stillAlive = pcall(function()
                return not entry.actor:IsDead() and not entry.actor:IsRagdolling() and entry.actor:IsActive()
            end)
            if okAlive and stillAlive then
                local y = ordinaryState.npcYield[entry.key]
                local impL = (finisher.impale and finisher.impale:yieldsNpc(entry.key, 1))
                    or (finisher.katanaPen and finisher.katanaPen:yieldsNpc(entry.key, 1))
                local impR = (finisher.impale and finisher.impale:yieldsNpc(entry.key, 2))
                    or (finisher.katanaPen and finisher.katanaPen:yieldsNpc(entry.key, 2))
                local mask = ((solidL and not impL and not (y and y[1] and now < y[1])) and 1 or 0)
                    + ((solidR and not impR and not (y and y[2] and now < y[2])) and 2 or 0)
                if mask > 0 then
                    local added = 0
                    if slotNames and bones then
                        local okSlots, slots = pcall(function() return entry.actor:GetSlotComponent() end)
                        if okSlots and slots then
                            local pts = {}
                            for i = 1, #slotNames do
                                local okT, found, tr = pcall(function() return slots:GetSlotTransform(slotNames[i]) end)
                                if okT and found and tr then
                                    local okP, pos = pcall(function() return WorldPosition.ToVector4(WorldTransform.GetWorldPosition(tr)) end)
                                    if okP and finitePosition(pos) then pts[i] = pos end
                                end
                            end
                            for _, bone in ipairs(bones) do
                                if #rows >= 62 then break end
                                local pa, pb = pts[bone[1]], pts[bone[2]]
                                if pa and pb then
                                    local bx, by, bz = pb.x, pb.y, pb.z
                                    if bone[4] then bz = bz + bone[4] end
                                    rows[#rows+1] = Vector4.new(pa.x, pa.y, pa.z, bone[3])
                                    rows[#rows+1] = Vector4.new(bx, by, bz, mask)
                                    added = added + 1
                                end
                            end
                        end
                    end
                    if added == 0 then
                        local okPos, pos = pcall(function() return entry.actor:GetWorldPosition() end)
                        if okPos and finitePosition(pos) and #rows <= 60 then
                            rows[#rows+1] = Vector4.new(pos.x, pos.y, pos.z + .30, .155)
                            rows[#rows+1] = Vector4.new(pos.x, pos.y, pos.z + 1.32, mask)
                            rows[#rows+1] = Vector4.new(pos.x, pos.y, pos.z + 1.48, .105)
                            rows[#rows+1] = Vector4.new(pos.x, pos.y, pos.z + 1.66, mask)
                        end
                    end
                end
            end
        end
        pcall(finisher.physxPeople, rows)
        finisher.physxPeopleActive = #rows > 0
    end

    function finisher.syncPhysX(player, allowed, active, scene, pendingReq, hybridSide)
        local okNow, now = false, nil
        if finisher.realTime then okNow, now = pcall(finisher.realTime) end
        if not (okNow and now) then now = os.clock() end
        if not finisher.langAt or now < finisher.langAt or now - finisher.langAt >= 1 then
            finisher.langAt = now
            finisher.refreshLanguage()
        end
        if not finisher.nsRegistered and finisher.registerNativeSettings
            and (not finisher.nsRetryAt or now - finisher.nsRetryAt >= 1.0) then
            finisher.nsRetryAt = now
            finisher.registerNativeSettings()
        end
        if player and finisher.pollModSettings then
            finisher.pollModSettings(player, now)
        end
        -- Le moteur PhysX s'attache à l'état Running (après onInit) : rattrapage paresseux dès qu'il devient prêt.
        if finisher.physxAvailable and not finisher.physxReady
            and (not finisher.physxRetryAt or now - finisher.physxRetryAt >= .5) then
            finisher.physxRetryAt = now
            local okPx, availPx = pcall(finisher.physxAvailable)
            if okPx and availPx == true then
                finisher.physxReady = true
                if finisher.physxEnable then pcall(finisher.physxEnable, finisher.physxEnabled == true) end
                log(('event=physx_probe available=true enabled=%s'):format(tostring(finisher.physxEnabled == true)))
            end
        end
        if not finisher.physxReady then return end
        if not (player and allowed and not scene) then
            finisher.physxCensusReady = false
            finisher.physxTouch[1], finisher.physxTouch[2] = false, false
            ageRubSparks(1)
            ordinaryState.rub.near, ordinaryState.rub.prevS, ordinaryState.rub.prevT = false, nil, nil
            if finisher.physxSync and finisher.zero then pcall(finisher.physxSync, false, false, finisher.zero, -1) end
            finisher.syncPhysXPeople(nil, false, false, now)
            return
        end
        local leftSim, rightSim = false, false
        if finisher.physxSync then
            local okPos, pos = pcall(function() return player:GetWorldPosition() end)
            if okPos and finitePosition(pos) then
                local scale = 1
                local okTs, ts = pcall(function()
                    local sys = Game.GetTimeSystem()
                    return sys and sys:GetActiveTimeDilation() or 1
                end)
                if okTs and type(ts) == 'number' and ts == ts and ts > 0 then scale = ts end
                local bladeSim = finisher.physxEnabled == true and not pendingReq
                    and not finisher.run and not climbing()
                    and not (finisher.airDive and finisher.airDive:isActive()) and scale >= .95
                if bladeSim and controlled and active then
                    local leftDeploy, rightDeploy = enabledHands()
                    leftSim = leftDeploy and shared(grabSlots[1]) < .42
                    rightSim = rightDeploy and shared(grabSlots[2]) < .42
                elseif bladeSim and (hybridSide == 1 or hybridSide == 2) then
                    leftSim = hybridSide == 1
                    rightSim = hybridSide == 2
                end
                local mode=hybridSide and hybridSide - 1 or -1
                local k=finisher.katana
                if k and bladeSim and k.sim then
                    leftSim,rightSim=k.side==1 or leftSim,k.side==2 or rightSim
                    mode=k.side+1
                end
                pcall(finisher.physxSync, leftSim == true, rightSim == true,
                    Vector4.new(pos.x, pos.y, pos.z, math.max(.0001, scale)), mode)
            elseif finisher.zero then
                pcall(finisher.physxSync, false, false, finisher.zero, -1)
            end
        end
        if not finisher.physxEnabled then
            finisher.physxCensusReady = false
            finisher.physxTouch[1], finisher.physxTouch[2] = false, false
            finisher.syncPhysXPeople(nil, false, false, now)
            return
        end
        finisher.syncPhysXPeople(player, leftSim, rightSim, now)
        local pollInterval = (leftSim or rightSim) and .05 or .5
        if finisher.physxStats and (not finisher.physxPollAt or now - finisher.physxPollAt >= pollInterval) then
            finisher.physxPollAt = now
            local okS, st = pcall(finisher.physxStats)
            if okS and type(st) == 'table' and st[1] and st[2] then
                perf.physx = st
                perf.physxFrame = perf.frame
                if not finisher.physxLogged and st[1].x > 0 and st[1].y > 0 and st[1].z >= .5 then
                    finisher.physxLogged = true
                    log(('event=physx_probe_live sim=%d fetch=%d scene=true changes=%d origin=%.1f,%.1f,%.1f dt_ms=%.2f'):format(
                        math.floor(st[1].x + .5), math.floor(st[1].y + .5),
                        math.floor((st[3] and st[3].x or 0) + .5), st[2].x, st[2].y, st[2].z, st[2].w * 1000))
                end
                local censusOk = st[1].w >= .5 and st[3] ~= nil and st[3].z >= .5
                finisher.physxCensusReady = censusOk
                if censusOk and not finisher.physxCensusLogged then
                    finisher.physxCensusLogged = true
                    log(('event=physx_phase1_ready actors=%d bit=%d statics=%d'):format(
                        math.floor(st[3].w + .5),
                        math.floor((st[4] and st[4].z or 0) + .5),
                        math.floor((st[4] and st[4].w or 0) + .5)))
                end
                if st[4] then
                    local counts = {st[4].x, st[4].y}
                    local offset = st[6] and {st[6].x, st[6].y} or {0, 0}
                    local simulating = {leftSim, rightSim}
                    for side = 1, 2 do
                        local newHit = counts[side] > finisher.physxContacts[side]
                        finisher.physxContacts[side] = counts[side]
                        local touching = censusOk and simulating[side] and (newHit or offset[side] >= .008)
                        local impalingNow = finisher.impale and (finisher.impale:hasSkewer(side) or finisher.impale:hasLiving(side))
                        if touching and not finisher.physxTouch[side] and not ordinaryState.rub.near
                            and not impalingNow and not ordinaryState.nearCorpse[side]
                            and now - ordinaryState.lastFleshHit[side] >= .35 and now - ordinaryState.wallCue[side] >= .28 then
                            ordinaryState.wallCue[side] = now
                            if finisher.hapticPulse then pcall(finisher.hapticPulse, side-1, .30, 32) end
                        end
                        finisher.physxTouch[side] = touching
                    end
                end
            end
        end
    end

    -- Ennemis que plus aucune lame ne tient : retour au-dessus de leurs pieds, chute en cours.
    function finisher.followBodies()
        local lean = finisher.bodyLean
        if not (lean and (next(lean.support) or finisher.falling)) then return end
        local ok, now = pcall(finisher.realTime)
        if not ok or not now then return end
        local done, err = pcall(function()
            lean:update(now)
            if finisher.tickFall then finisher.tickFall(now) end
        end)
        if not done and not finisher.leanFault then
            finisher.leanFault = true
            log('event=body_lean_error reason=' .. tostring(err):gsub('[%c]', ' '))
        end
    end

    function finisher.observeAirDive(player, scene)
        local dive = finisher.airDive
        if not dive then return end
        local ok, grounded, pos = pcall(function()
            if scene then return nil, nil end
            local board = finisher.psm and Game.GetBlackboardSystem():GetLocalInstanced(player:GetEntityID(), finisher.psm)
            return board and board:GetBool(finisher.psm.IsOnGround), player:GetWorldPosition()
        end)
        local holds = climb.sample and climb.sample.holds
        if not ok then pos, grounded = nil, nil end
        dive:observe(pos, grounded, holds and (holds[1] or holds[2]),
            {shared(grabSlots[1]), shared(grabSlots[2])}, {shared(triggerSlots[1]),shared(triggerSlots[2])})
    end

    local function tickAirDive(player, weapon, blades, deployed, enabled, now)
        if not finisher.airDive then return false, nil end
        -- Une lame plantée dans un corps ne lance pas de bond.
        if enabled and finisher.katanaPen and finisher.katanaPen:isActive() and not finisher.airDive:isActive() then
            enabled = false
        end
        local okD, activeDive, diveTarget = pcall(function()
            local hPos, hFwd
            local raw
            if rawHandWorld and deployed and finisher.chargedLeap
                and (finisher.airDive.grounded or finisher.airDive.wasGrounded
                    or (finisher.airDive.needsChargePose and finisher.airDive:needsChargePose())) then
                raw={}
                for side=1,2 do
                    if deployed[side] then
                        local ok,p=pcall(rawHandWorld,side-1)
                        if not ok or not valid(p) then raw=nil; break end
                        raw[side]=p
                    end
                end
            end
            if blades or raw or (finisher.airDive.needsChargePose and finisher.airDive:needsChargePose()) then
                hPos, hFwd = headsetAim()
            end
            return finisher.airDive:update({
                raw = raw,
                previousRaw = raw and ordinaryState.rawHands,
                previousBody = ordinaryState.body,
                previousAt = ordinaryState.at,
                player = player,
                weapon = weapon,
                headPos = hPos,
                headFwd = hFwd,
                blades = blades,
                deployed = deployed,
                climbing = not not climbing(),
                enabled = enabled and finisher.airDiveEnabled ~= false,
                hybrid=not weapon and blades~=nil and not not finisher.hybrid and finisher.hybrid:isOpen(),
                allowGripDash = finisher.katana == nil or finisher.katana.knife == true,
                dodging=perf.elapsed<(finisher.dodgeUntil or 0),
                leap = finisher.chargedLeap and perf.elapsed>=(finisher.dodgeUntil or 0),
                now = now,
            })
        end)
        if not okD then
            pcall(finisher.airDive.clear,finisher.airDive,player,'fault',now)
            local message=tostring(activeDive)
            if finisher.lastDiveError~=message then log('event=air_dive_error message='..message) end
            finisher.lastDiveError=message
            return false,nil
        end
        finisher.lastDiveError=nil
        local wantNoFall = finisher.airDive:needsNoFall(now)
        if type(player.PCOMantisSetClimbNoFallFx) == 'function' then
            local climbNeeds = not not climbing() or (climb.noFallGrace or 0) > 0
            local want = wantNoFall or climbNeeds
            if want ~= (climb.noFallFxActive == true) or activeDive then
                pcall(function() player:PCOMantisSetClimbNoFallFx(want) end)
                climb.noFallFxActive = want
            end
        end
        return activeDive == true, diveTarget
    end

    function finisher.prepareAirDive(player, eligible)
        finisher.diveActive, finisher.diveTarget = false, nil
        local dive = finisher.airDive
        if not dive then return end
        local ok, now = pcall(finisher.realTime)
        if not (ok and now) then return end
        local blades, deployed
        if eligible then
            deployed = {enabledHands()}
            if (deployed[1] or deployed[2]) and (dive:canAim(now) or finisher.chargedLeap and dive:needsChargePose())
                and not dive:isActive() and not climbing() then
                local frameOk, sample = pcall(geometry, cyberwareFrame)
                if frameOk and sample and (deployed[1] and sample[1] or deployed[2] and sample[2]) then blades = sample end
            end
        end
        finisher.diveActive, finisher.diveTarget = tickAirDive(player, climb.weapon, blades, deployed, eligible, now)
    end

    local function resetOrdinarySweep()
        if next(ordinaryState.thrust) or ordinaryState.exitPulse then finisher.stopThrusts(Game.GetPlayer()) end
        ordinaryState.blades, ordinaryState.at, ordinaryState.body = nil, nil, nil
        ordinaryState.rawHands, ordinaryState.rawBlades = nil, nil
    end

    local function katanaPersistKey(weapon, element)
        local ok, key = pcall(function()
            if weapon and type(weapon.GetItemID) == 'function' then
                local itemId = weapon:GetItemID()
                if type(itemId) == 'string' and itemId ~= '' then return itemId end
                if itemId then
                    if ItemID and type(ItemID.GetTDBID) == 'function' and TDBID and type(TDBID.ToStringDEBUG) == 'function' then
                        local s = TDBID.ToStringDEBUG(ItemID.GetTDBID(itemId))
                        if s and s ~= '' then
                            local okSeed,seed=pcall(function() return itemId.rngSeed end)
                            return okSeed and seed and s..':'..tostring(seed) or s
                        end
                    end
                    if itemId.id and itemId.id.hash then return tostring(itemId.id.hash) end
                end
            end
            if weapon and type(weapon.GetRecordID) == 'function' and TDBID and type(TDBID.ToStringDEBUG) == 'function' then
                local s = TDBID.ToStringDEBUG(weapon:GetRecordID())
                if s and s ~= '' then return s end
            end
        end)
        if ok and key then return key end
        return 'katana:' .. tostring(element or 'physical')
    end

    local function coolStowedHeat(heat, dtAway)
        if not (heat and heat > .001) or dtAway <= 0 then return heat or 0 end
        local steps = math.min(300, math.max(1, math.ceil(dtAway * 2)))
        local stepDt = dtAway / steps
        local h = heat
        for _ = 1, steps do
            h = math.max(0, h - stepDt * (.65 + .70 * h) / 66.0)
            if h <= .001 then return 0 end
        end
        return h
    end

    -- `keep` : la lame quitte la main sans disparaître, ses traces restent visibles.
    function finisher.clearKatana(player,reason,keep)
        if finisher.knifeWatch then
            finisher.knifeWatch:close(reason)
            if reason=='shutdown' or reason=='player_lost' or reason=='player_changed' then
                finisher.knifeWatch.spent,finisher.knifeWatch.nextScan=nil,nil
            end
        end
        local k=finisher.katana
        if reason=='shutdown' or reason=='player_lost' or reason=='player_changed' then
            finisher.katanaPersist={}
            finisher.reseat,finisher.gripNext=nil,nil
            if finisher.handSlots then finisher.handSlots.slots,finisher.handSlots.pending={},{} end
            if finisher.katanaAway then
                if reason=='shutdown' and player and IsDefined(player) then
                    pcall(finisher.katanaDrop.giveBack,finisher.katanaDrop)
                elseif reason=='shutdown' then
                    finisher.katanaDrop:abandon('player_lost')
                else pcall(finisher.katanaDrop.abandon,finisher.katanaDrop,reason) end
                finisher.pullFingers(finisher.katanaAway,nil)
                pcall(finisher.katanaAway.clear,finisher.katanaAway,player)
                finisher.katanaAway=nil
            end
            if finisher.plantedKatana then finisher.releasePlanted(reason,reason~='shutdown' or not(player and IsDefined(player))) end
            if finisher.openHand then finisher.openHand(0,0) end
        end
        if finisher.bodyLean then finisher.bodyLean:freeRelease(reason) end
        if not k then return end
        if finisher.suppressTwoHand then finisher.suppressTwoHand('katana',false) end
        if finisher.releaseSupport then finisher.releaseSupport(k) end
        if finisher.carrySide then finisher.carrySide(-1,0) end
        if reason~='shutdown' and reason~='player_lost' and reason~='player_changed' and k.persistKey then
            local savedAt = k.now or (finisher.realTime and finisher.realTime()) or 0
            finisher.katanaPersist = finisher.katanaPersist or {}
            finisher.katanaPersist[k.persistKey] = {
                blood = finisher.blood and finisher.blood:level(k.side) or 0,
                faces = finisher.blood and finisher.blood:faces(k.side) or 0,
                wet = finisher.blood and finisher.blood.hands[k.side].wet,
                heat = finisher.heat and finisher.heat:heat(k.side) or 0,
                at = savedAt,
            }
        end
        finisher.stop(reason)
        if finisher.airDive then finisher.airDive:clear(player,reason,k.now or 0) end
        if climb.noFallFxActive and player and not climbing() and (climb.noFallGrace or 0)<=0 then
            pcall(function() player:PCOMantisSetClimbNoFallFx(false) end)
            climb.noFallFxActive=false
        end
        if finisher.parry then pcall(finisher.parry.clear,finisher.parry,player) end
        if finisher.katanaPen then pcall(finisher.katanaPen.releaseAll,finisher.katanaPen,player,reason,k.now) end
        if finisher.impale then pcall(finisher.impale.releaseAll,finisher.impale,player,reason) end
        if finisher.surface then pcall(finisher.surface.clearHands,finisher.surface) end
        if not keep then
            k:clear(player)
            local d=finisher.katanaDrop
            if d and d.unhold and not d:active() then
                -- Retirer la prise et la main forcée ensemble, avant que le port ne reprenne l'arme.
                if reason~='player_lost' and reason~='player_changed' then pcall(d.restore,d,k.weapon) end
                d:unhold()
            end
        end
        if finisher.blood then
            finisher.blood:suspend()
            finisher.blood:resetSide(k.side)
        end
        if finisher.heat then finisher.heat:resetSide(k.side) end
        finisher.holdBlade(player,k.side-1,0)
        ordinaryState.wallHold[k.side],ordinaryState.wallPlane[k.side]=false,nil
        ordinaryState.lastFleshHit[k.side]=-10
        ordinaryState.scanAt=nil
        resetOrdinarySweep()
        finisher.diveActive,finisher.diveTarget=false,nil
        finisher.katana=nil
        log('event=katana_end reason='..reason)
    end

    local function restoreKatana(k,side,now)
        local saved=finisher.katanaPersist and finisher.katanaPersist[k.persistKey]
        if saved and now>=saved.at then
            local away=now-saved.at
            local bLevel=saved.blood or 0
            local hLevel=k.element=='thermal' and 0 or coolStowedHeat(saved.heat or 0,away)
            if finisher.blood and finisher.blood.setLevel and bLevel>.02 then
                finisher.blood:setLevel(side,bLevel,now,saved.faces,math.max(0,(saved.wet or bLevel)-away*.012))
            end
            if finisher.heat and finisher.heat.setHeat and hLevel>.001 then
                finisher.heat:setHeat(side,hLevel)
            end
            if bLevel>.02 or hLevel>.001 then
                log(('event=katana_state_restored side=%d blood=%.2f heat=%.2f away_s=%.1f'):format(
                    side,bLevel,hLevel,away))
            end
        end
    end

    local function palmOf(side)
        if shared(trackedSlots[side])<.5 then return end
        local ok,p=pcall(finisher.solvedPalm,side-1)
        if ok and valid(p) then return p end
        ok,p=pcall(rawHandWorld,side-1)
        if ok and valid(p) then return p end
    end

    finisher.palm=palmOf

    -- La main vue du corps : sert à reconnaître l'étui d'où le katana est sorti.
    function finisher.handOnBody(player,side)
        local hand=palmOf(side)
        return hand and finisher.DropMod.fromBody(hand,player:GetWorldPosition(),player:GetWorldForward()) or nil
    end

    -- À chaque image : où chaque main serre le grip.
    function finisher.noteGrips(player)
        local drop=finisher.katanaDrop
        if not drop then return end
        local now=finisher.realTime()
        for side=1,2 do
            local was=drop.grips[side].closed
            drop:noteGrip(now,side,shared(grabSlots[side]),function() return finisher.handOnBody(player,side) end)
            if drop.grips[side].closed and not was then
                finisher.noteDraw(side,now)
                finisher.tellOtherHand(side)
            end
        end
    end

    -- Tracer la main qui tente de reprendre une arme lâchée par son opposée.
    function finisher.tellOtherHand(side)
        for _,m in ipairs({finisher.katanaDrop,finisher.planted and finisher.planted.drop}) do
            local s=m and m.s
            local hand=s and s.side~=side and s.p and s.q and palmOf(side)
            local gap=hand and finisher.DropMod.handleGap(s.p,s.q,hand,s.shape)
            if gap and gap<.25 then
                log(('event=katana_other_hand side=%d blade_side=%d near_cm=%.0f'):format(side,s.side,gap*100))
            end
        end
    end

    -- Grip serré près d'une arme rangée : le sens de la main sur elle. Dégainée, elle sera tenue ainsi.
    function finisher.noteDraw(side,now)
        finisher.drawn=finisher.drawn or {}
        finisher.drawn[side]=nil
        local mine=finisher.katana or finisher.katanaAway
        if mine and mine.side==side and not mine.knife then return end
        local hand=finisher.portCopies and finisher.bladeAim and palmOf(side)
        if not hand then return end
        local seen={}
        for _,e in ipairs(finisher.portCopies()) do
            local ok,p,q=pcall(function() return e:GetWorldPosition(),e:GetWorldOrientation() end)
            if ok and valid(p) and q then
                local gap=finisher.DropMod.handleGap(p,q,hand)
                local aim=gap<.45 and finisher.bladeAim(side,q)
                if aim then seen[#seen+1]={entity=e,aim=aim,gap=gap} end
            end
        end
        if #seen>0 then finisher.drawn[side]={at=now,seen=seen} end
    end

    -- Katana qui arrive en main : la main l'avait-elle saisi à l'envers ? Seul un vrai retournement compte :
    -- à l'étui, la main arrive souvent de travers.
    local DRAW_TURNED=-.60
    function finisher.drawnReversed(k,side,now)
        local d=finisher.drawn and finisher.drawn[side]
        if not d then return false end
        finisher.drawn[side]=nil
        if now<d.at or now-d.at>3 then return false end
        local best
        for _,c in ipairs(d.seen) do
            if (not best or c.gap<best.gap) and finisher.planted and finisher.planted:same(c.entity,k.weapon) then best=c end
        end
        local held=best and finisher.bladeAim(side,k.orientation)
        if not held then return false end
        local cos=held.x*best.aim.x+held.y*best.aim.y+held.z*best.aim.z
        log(('event=katana_draw_grip side=%d dot=%.2f near_cm=%.0f wait_ms=%.0f reverse=%s'):format(
            side,cos,best.gap*100,(now-d.at)*1000,tostring(cos<DRAW_TURNED)))
        return cos<DRAW_TURNED
    end

    -- L'emplacement du jeu ne change pas quand la main porteuse change.
    function finisher.nativeHand()
        local read=finisher.nativeLeft or finisher.weaponInLeftHand
        local left=read and read()
        return left and 1 or 2
    end

    function finisher.takeReversed(k,home,now)
        local d=finisher.katanaDrop
        if not (d and d.turnBack and d:turnBack(k.weapon,k.id,k.side,k.knife and finisher.DropMod.KNIFE)) then return false end
        k:setHold(d.held)
        k.drawChecked=true
        log(('event=%s_grip side=%d reverse=true'):format(k.knife and 'knife' or 'katana',k.side))
        return true
    end

    -- Deux lames proches : une seule reçoit le front de fermeture d'une main.
    -- Une main déjà occupée ne peut ni tirer sur l'autre lame ni la prendre en passant.
    function finisher.bladeHands(d,other,held)
        local hands={}
        local mine,alt=d.s,other and other.s
        local gap=finisher.DropMod.handleGap
        for side=1,2 do
            local hand=palmOf(side)
            local pulling=mine and mine.side==side and mine.mode=='pull'
            local reserved=held and (held.side==side or held.paired)
                or alt and alt.side==side and (alt.mode=='pull' or alt.mode=='seat')
                or shared(162)==side-1
            if hand and mine and alt and not pulling then
                local a,b=gap(mine.p,mine.q,hand,mine.shape),gap(alt.p,alt.q,hand,alt.shape)
                if b<a or a==b and d~=finisher.katanaDrop then reserved=true end
            end
            if hand and not reserved then hands[side]={p=hand,grip=shared(grabSlots[side])} end
        end
        return hands
    end

    -- Plusieurs raisons de garder la deuxième main hors du manche : elle n'y revient que sans aucune.
    local lone,loneSent={},false
    function finisher.suppressTwoHand(who,on)
        lone[who]=on and true or nil
        local want=next(lone)~=nil
        if want==loneSent or not finisher.setTwoHandSuppress then return end
        loneSent=want
        pcall(finisher.setTwoHandSuppress,want and 1 or 0)
    end

    -- Le port peut envoyer UnequipWeapon au même instant que le lâcher.
    -- Réserver uniquement la pose dans le décor et uniquement le temps de cette transition.
    function finisher.pinPriority(now)
        local d,k=finisher.katanaDrop,finisher.katanaAway
        local s=d and d.s
        if k and s and s.stuck and s.stuck.pinned and s.mode=='stuck' then
            return now>=s.since and now-s.since<.18 and k or nil
        end
        k=finisher.katana
        if not (d and d.armed and k and not k.paired and finisher.dropKatana~=false
            and finisher.katanaPen and shared(grabSlots[k.side])<.40) then return nil end
        local stuck=finisher.katanaPen:canLeave(k.side)
        return stuck and stuck.pinned and k or nil
    end

    function finisher.guardPin(request)
        if not request or request.requestType~=EquipmentManipulationAction.UnequipWeapon
            or request.removeItemFromEquipSlot or not finisher.realTime then return false end
        -- La copie est prête à prendre la place : ranger la vraie ne se voit pas.
        if finisher.katanaAway and finisher.planted and finisher.planted.copy then return false end
        local k=finisher.pinPriority(finisher.realTime())
        if not k then return false end
        local player=Game.GetPlayer()
        return player and request.owner and request.owner:GetEntityID().hash==player:GetEntityID().hash
            and tostring(player:GetActiveWeapon():GetEntityID().hash)==k.id
    end

    -- L'arme telle que l'inventaire la connaît : la même une fois rangée puis ressortie.
    function finisher.itemKey(weapon)
        local ok,key=pcall(function() return tostring(weapon:GetItemID()) end)
        return ok and key or nil
    end

    -- `untouched` : partie quittée, les entités ne sont plus valables.
    function finisher.releasePlanted(reason,untouched)
        local m=finisher.planted
        if not (m and m:active()) then return end
        local ok,err=pcall(m.release,m,reason,untouched)
        if not ok then log('event=katana_planted_error reason='..tostring(err):gsub('[%c]',' ')) end
        local k=finisher.plantedKatana
        if k and not untouched then pcall(k.dropSurface,k) end
        finisher.plantedKatana=nil
    end

    -- Lame plantée, une autre arme en main : la suivre et la reprendre à la main vide.
    function finisher.trackPlanted(player,weapon,playing)
        local m,k=finisher.planted,finisher.plantedKatana
        if not (m and k and m:active()) then return end
        if not playing then m:hold() return end
        local now=finisher.realTime()
        local hands=finisher.bladeHands(m.drop,finisher.katanaDrop,finisher.katana)
        local result=m:update(now,hands,player:GetWorldPosition(),weapon and finisher.itemKey(weapon) or nil)
        local s=m.drop.s
        if result then
            if result=='back' or result=='recalled' then
                local side=finisher.nativeHand()
                local hand=result=='back' and m.hand or nil
                -- L'inventaire finit l'attache native avant le passage éventuel à l'autre main.
                finisher.reseat={at=now,side=side,item=k.itemKey,home=m.drop.home}
                if finisher.drawn then finisher.drawn[side]=nil end
                if hand then finisher.gripNext={item=k.itemKey,side=hand.side,hold=hand.hold,at=now} end
            end
            k:dropSurface()
            finisher.plantedKatana=nil
        elseif s then
            k:carry(now,s.p,s.q,s.mode=='seat',m.copy)
        end
    end

    -- Main vide : les doigts s'ouvrent avec le grip, au lieu de rester sur le manche.
    function finisher.relaxHand(k,now)
        if not finisher.openHand then return end
        local want=math.max(0,math.min(1,1-(shared(grabSlots[k.side]) or 0)))
        local step=math.max(0,math.min(.1,now-(k.relaxAt or now)))/.12
        local was=k.relaxed or 0
        k.relaxAt,k.relaxed=now,want>was and math.min(want,was+step) or math.max(want,was-step)
        finisher.openHand(k.side-1,k.relaxed)
    end

    local function meleeState(player)
        local ok,state=pcall(function()
            return Game.GetBlackboardSystem():GetLocalInstanced(player:GetEntityID(),finisher.psm):GetInt(finisher.psm.MeleeWeapon)
        end)
        return ok and tonumber(state) or nil
    end
    -- Le port lance une arme visée à la gâchette gauche (état 9) quand le grip s'ouvre.
    local AIMING_THROW,THROWN=9,19
    -- Lancé, le couteau reste « en main » pour le jeu jusqu'à son retour : pas de lame pendant ce temps.
    function finisher.knifeThrown(player) return meleeState(player)==THROWN end

    -- Arme à lancer en main : la gâchette de l'autre main est celle de la visée du jeu.
    function finisher.throwHeld()
        local player=Game.GetPlayer()
        local weapon=player and player:GetActiveWeapon()
        if not weapon then return false end
        local id,known=tostring(weapon:GetEntityID().hash),finisher.throwable
        -- À l'apparition de l'arme, le jeu n'a pas encore calculé ses droits : un refus se redemande.
        local now=finisher.realTime and finisher.realTime() or 0
        if not known or known.id~=id or not known.can and now>=known.again then
            local ok,can=pcall(function()
                return weapon:WeaponHasTag(CName.new('Throwable')) and MeleeTransition.CanThrowWeaponObject(player,weapon)
            end)
            known={id=id,can=ok and can==true,again=now+.25}
            finisher.throwable=known
        end
        return known.can
    end

    -- Grip relâché : le katana tombe, ou reste dans le corps qu'il traverse.
    function finisher.letKatanaGo(player,weapon,k,now)
        local drop,pen=finisher.katanaDrop,finisher.katanaPen
        local stuck=pen and pen:canLeave(k.side) or nil
        local passing=drop.passing and not stuck
        if passing then
            if not drop:pass(now,k.side,3-k.side,weapon) then return false end
        elseif not drop:let(now,k.side,weapon,stuck) then return false end
        if k.turnHome then
            if k.side==drop.homeSide and not k.hold then drop.home=k.turnHome end
            k:resetTurn(true)
        end
        if stuck then
            -- Une seule lame reste plantée à la fois : la précédente rentre à l'étui.
            finisher.releasePlanted('replaced')
            pen:leave(player,k.side,stuck,now)
            if finisher.planted then finisher.planted:prepare(weapon) end
        end
        finisher.clearKatana(player,'dropped',true)
        finisher.katanaAway=k
        k.item,k.itemKey,k.relaxed,k.relaxAt=weapon:GetItemID(),finisher.itemKey(weapon),0,now
        k:mute(player,.30)
        return true
    end

    -- L'arme réelle reste équipée pendant la traction. Si la main libre tire,
    -- elle a aussi besoin de fermer les doigts jusqu'à ce que le port prenne le relais.
    function finisher.pullFingers(k,side)
        if k.pulling==side then return end
        if k.pulling then finisher.fingerGrip(k.pulling,false) end
        k.pulling=side and finisher.fingerGrip(side,true,false) and side or nil
    end

    -- Vrai tant que le katana équipé n'est pas dans la main. `ready` : jeu actif, pas de menu ni de scène, arme suivie.
    -- `playing` : jeu actif, quelle que soit l'arme.
    function finisher.trackKatana(player,weapon,ready,playing)
        local drop,k=finisher.katanaDrop,finisher.katanaAway
        if not (k and drop) then return false end
        local known,id=pcall(function() return tostring(weapon:GetEntityID().hash) end)
        if not ready or not drop:active() or not known or id~=k.id then finisher.pullFingers(k,nil) end
        if not drop:active() or not known or id~=k.id then
            finisher.openHand(k.side-1,0)
            if playing and finisher.planted and finisher.planted:take(drop,finisher.realTime(),k.itemKey) then
                finisher.plantedKatana=k
            else
                drop:abandon('weapon_changed')
                pcall(k.clear,k,player)
            end
            finisher.katanaAway=nil
            return false
        end
        if not ready then
            finisher.openHand(k.side-1,0)
            k.relaxed,k.relaxAt=0,nil
            return true
        end
        local now=finisher.realTime()
        k:mute(player,.30)
        local prior=drop.s
        local hands=finisher.bladeHands(drop,finisher.planted and finisher.planted.drop)
        local result=drop:update(now,hands,player:GetWorldPosition())
        local s=drop.s
        if s and s.mode~='seat' then
            -- Le port croit toujours l'arme en main : ni souffle, ni frappe, ni poing fermé sur le vide.
            if finisher.emptyHand then finisher.emptyHand(.25) end
            if s.mode=='pull' then finisher.openHand(k.side-1,0) else finisher.relaxHand(k,now) end
        else finisher.openHand(k.side-1,0) end
        finisher.pullFingers(k,s and s.mode=='pull' and s.side~=k.side and s.side or nil)
        -- Pas plus loin que la poignée : cette main peut dégainer autre chose, la copie garde alors la place.
        if s then
            for side=1,2 do
                if finisher.DropMod.claims(s,side) or s.mode=='seat' and s.side==side then finisher.keepFromHolster(side) end
            end
        end
        k:carry(now,s and s.p or k.position,s and s.q or k.orientation,s and s.mode=='seat')
        if not result then return true end
        finisher.katanaAway=nil
        if result~='held' then
            pcall(k.clear,k,player)
            return true
        end
        k.side=drop.side
        k:setHold(drop.held)
        k.drawChecked=true
        k:rebind()
        if finisher.carrySide and k.side~=drop.homeSide then finisher.carrySide(k.side-1,.20) end
        if prior and prior.fromBody then
            finisher.reseat={at=now,side=k.side,item=k.itemKey,home=drop.target or drop.home,hold=drop.held}
        end
        resetInput('katana',true,true)
        resetOrdinarySweep()
        k.blades,k.deployed,k.support=nil,nil,nil
        finisher.katana=k
        restoreKatana(k,k.side,now)
        k:mute(player,.30)
        log(('event=katana_begin side=%d element=%s source=picked_up'):format(k.side,k.element))
        return true
    end

    -- Détache, pose et rattache la vraie arme équipée, avec les fonctions du port. Sans elles, rien ne change.
    function finisher.createKatanaDrop()
        finisher.katanaDrop,finisher.katanaAway,finisher.turnKnife=nil,nil,nil
        local detach,attach=portNative('VRDetachFromSlot',VRDetachFromSlot),portNative('VRAttachToSlot',VRAttachToSlot)
        local move,parts=portNative('VREntitySetWorldTransform',VREntitySetWorldTransform),portNative('VREntityComponents',VREntityComponents)
        local ok,Drop=pcall(require,'katana_drop')
        local ready=ok and type(Drop)=='table' and detach and attach and move and parts and finisher.solidBetween and finisher.realTime
        log('event=katana_drop_ready available='..tostring(ready and true or false))
        if not ready then return end
        Drop.log,finisher.DropMod=log,Drop
        local rootOf,root
        -- Racine de l'entité, choisie comme par le moteur : le repère, ou le seul composant placé sans parent.
        local function rootFor(weapon)
            if rootOf==weapon and root then return root end
            local found=weapon:FindComponentByName(CName.new('entPlaceholderComponent'))
            if not found then
                for _,c in ipairs(parts(weapon) or {}) do
                    if c:IsA(CName.new('entIPlacedComponent')) and c.parentTransform==nil then
                        if found then return nil end
                        found=c
                    end
                end
            end
            rootOf,root=weapon,found
            return found
        end
        local function quat(q) return Quaternion.new(q.i,q.j,q.k,q.r) end
        local grasp=portNative('VRGraspSet',VRGraspSet)
        local pin=portNative('VRGraspPin',VRGraspPin)
        local blend=portNative('VRGraspBlend',VRGraspBlend)
        local clear=portNative('VRGraspClear',VRGraspClear)
        local fingers=grasp and pin and blend and clear
        local busy=portNative('PCOMantisHandBusy')
        finisher.emptyHand=portNative('PCOMantisHandEmpty')
        function finisher.fingerGrip(side,on,hold)
            if not fingers then return false end
            if not on then clear(side-1); return false end
            local blade=hold and hold.blade
            local x,y=blade and .005 or .014,blade and .018 or .014
            local slots=finisher.handSlots
            local section=slots and slots.grasp and slots:grasp(side,hold)
            local p=section and section.p
            local center=p and Vector4.new(p.x,p.y,p.z,1) or Vector4.new(0,0,-.02,1)
            local rotation=section and quat(section.q) or Quaternion.new(0,0,0,1)
            if grasp(side-1,0,x,y,.050,center,rotation) then
                if not pin(side-1,false) then clear(side-1); return false end
                blend(side-1,1)
                return true
            end
            return false
        end
        -- Le port range ou dégaine quand la main s'ouvre ou se ferme près d'un étui : pas avec cette main.
        function finisher.keepFromHolster(side) if busy then busy(side-1,.25) end end
        -- Profil de main vide du port, sans enregistrer ni modifier les fichiers du joueur.
        local profile=portNative('PCOMantisRestGrip')
        local reset=portNative('VRReloadFingerClear',VRReloadFingerClear)
        local finger=portNative('VRReloadFingerSet',VRReloadFingerSet)
        local mix=portNative('VRReloadFingerBlend',VRReloadFingerBlend)
        local use=portNative('VRReloadFingerApply',VRReloadFingerApply)
        local bones={'InHandThumb','InHandIndex','InHandMiddle','InHandRing','InHandPinky','HandThumb1','HandIndex1','HandMiddle1','HandRing1','HandPinky1','HandThumb2','HandIndex2','HandMiddle2','HandRing2','HandPinky2','HandIndex3','HandMiddle3','HandRing3','HandPinky3'}
        local opened,resting
        local function startRest(side)
            if not (profile and reset and finger and mix and use) then return false end
            local pose=profile(side)
            if not pose or #pose~=#bones then return false end
            local prefix=side==1 and 'Right' or 'Left'
            reset(side)
            for i,bone in ipairs(bones) do
                local q=pose[i]
                local idx=finger(side,prefix..bone,q.x,q.y,q.z,q.w)
                if not idx or idx<0 then reset(side) return false end
            end
            return true
        end
        function finisher.openHand(side,amount)
            if opened and (opened~=side or amount<=0 or shared(162)==opened) then
                -- La pose de repos recouvre tous les gestes et toutes les prises du port. Elle s'éteint donc toujours,
                -- même quand le port vient de prendre ce poignet pour dégainer : sinon la main reste figée ouverte.
                if resting then use(opened,0); reset(opened)
                elseif shared(162)~=opened then clear(opened) end
                opened,resting=nil,nil
            end
            if amount<=0 or shared(162)==side then return end
            if not opened then
                resting=startRest(side)
                if not resting then
                    if not fingers or not grasp(side,0,.026,.027,.052,Vector4.new(0,0,-.02,1),Quaternion.new(0,0,0,1)) then return end
                    pin(side,false)
                end
                opened=side
                log(('event=hand_rest side=%d profile=%s'):format(side,tostring(resting)))
            end
            if resting then
                mix(side,.93*amount)
                use(side,1)
            else blend(side,.52*amount) end
        end
        local bind=portNative('PCOMantisGripPose')
        local bonePos=portNative('VRBoneModelPos',VRBoneModelPos)
        local boneRot=portNative('VRBoneModelRot',VRBoneModelRot)
        local function gripPose(side,mode,p,q)
            if not (bind and bonePos and boneRot) then return false end
            local zero=Vector4.new(0,0,0,0)
            local pos=mode==1 and bonePos(side+22) or zero
            local turn=mode==1 and boneRot(side+22) or zero
            if not pos or not turn then return false end
            if mode==1 then turn=Vector4.new(turn.i,turn.j,turn.k,turn.r) end
            return bind(side-1,mode,p and Vector4.new(p.x,p.y,p.z,1) or zero,
                q and Vector4.new(q.i,q.j,q.k,q.r) or zero,pos,turn)
        end
        local function read(weapon)
            local c=rootFor(weapon)
            if c then return c:GetLocalPosition(),c:GetLocalOrientation() end
        end
        local function set(weapon,p,q)
            local c=rootFor(weapon)
            if not c then return false end
            c:SetLocalTransform(Vector4.new(p.x,p.y,p.z,1),quat(q))
            return true
        end
        local function closeOnHandle(side,center,q,opening)
            -- Boîte dans le repère du slot, élargie vers les doigts pour couvrir le passage du manche.
            -- Le poignet reste libre de suivre le contrôleur.
            if not grasp(side,0,.009+.0185*opening,.016+.012*opening,.050,center,quat(q)) then return false end
            local ok,free=pcall(pin,side,false)
            if not ok or not free then clear(side); return false end
            blend(side,.85*opening*opening)
            return true
        end
        finisher.turnKnife={read=read,set=set,pulse=finisher.hapticPulse,
            reserve=function(weapon,seconds)
                local player=Game.GetPlayer()
                return player:PCOKnifeContact(weapon,seconds)
            end,
            grasp=grasp and clear and pin and blend and closeOnHandle or nil,clear=clear}
        -- La lame vue de la manette seule : +Z de l'arme dans le repère du contrôleur, tout en repère du corps.
        local rawTurn=portNative('VRHandRawRot',VRHandRawRot)
        local dirInModel=portNative('VRWorldDirToModel',VRWorldDirToModel)
        local DropMath=finisher.DropMod
        local dropDeps={
            aim=function(side,q)
                if not (rawTurn and dirInModel) then return nil end
                local b=DropMath.rot(q,{x=0,y=0,z=1})
                local m=dirInModel(Vector4.new(b.x,b.y,b.z,0))
                local c=rawTurn(side-1)
                if not (m and c) or (m.w or 0)<.5 then return nil end
                return DropMath.rot(DropMath.inv({i=c.i,j=c.j,k=c.k,r=c.r}),{x=m.x,y=m.y,z=m.z})
            end,
            reversed=function(home,side,sword) return finisher.Katana.reversedPose(home,side,sword) end,
            detach=function(weapon) return detach(weapon)==true end,
            attach=function(weapon,side)
                local owner=Game.GetPlayer()
                if not owner or not IsDefined(owner) then return false end
                local slots=owner:FindComponentByName(CName.new('ItemAttachmentSlots'))
                return slots~=nil and attach(weapon,slots,CName.new(side==1 and 'WeaponLeft' or 'WeaponRight'))==true
            end,
            stick=function(weapon,npc,bone)
                local slots=npc:GetSlotComponent()
                return slots~=nil and attach(weapon,slots,CName.new(bone))==true
            end,
            place=function(weapon,p,q)
                local tr=WorldTransform.new()
                WorldTransform.SetPosition(tr,Vector4.new(p.x,p.y,p.z,1))
                WorldTransform.SetOrientation(tr,quat(q))
                return move(weapon,tr)==true
            end,
            pose=function(weapon) return weapon:GetWorldPosition(),weapon:GetWorldOrientation() end,
            getLocal=read,setLocal=set,gripPose=gripPose,
            controller=function(side) return rawHandWorld(side-1) end,
            slot=function(side)
                local slots=Game.GetPlayer():FindComponentByName(CName.new('ItemAttachmentSlots'))
                if not slots or type(slots.GetSlotTransform)~='function' then return end
                local found,tr=slots:GetSlotTransform(CName.new(side==1 and 'WeaponLeft' or 'WeaponRight'))
                if found then return WorldPosition.ToVector4(WorldTransform.GetWorldPosition(tr)) end
            end,
            ray=finisher.solidBetween,frame=finisher.frameOf,
            bone=finisher.KatanaPen and finisher.KatanaPen.readBone,
            stow=function()
                local player=Game.GetPlayer()
                -- Le rangement de mêlée du port : il coupe aussi les frappes un instant, sinon le jeu peut refuser.
                if pcall(function() player:VRHolsterMelee() end) then return true end
                local request=NewObject('EquipmentSystemWeaponManipulationRequest')
                request.owner=player
                request.requestType=EquipmentManipulationAction.UnequipWeapon
                Game.GetScriptableSystemsContainer():Get('EquipmentSystem'):QueueRequest(request)
                return true
            end,
            haptic=function(side,amp,ms) if finisher.hapticPulse then finisher.hapticPulse(side-1,amp,ms) end end,
            struck=function(point,normal,speed)
                if climb.sounds and playSound then playSound(Game.GetPlayer(),climb.sounds[speed>2.5 and 1 or 2]) end
                if speed>2.5 then pcall(climbFx,climb.impactSparks,point,normal) end
            end,
            withdraw=function(side,how)
                local k,pen=finisher.plantedKatana or finisher.katanaAway,finisher.katanaPen
                if not pen then return end
                local saved=how~='abandoned' and k and finisher.katanaPersist and finisher.katanaPersist[k.persistKey]
                if saved and pen.left then
                    saved.blood=math.min(1,(saved.blood or 0)+.30)
                    saved.faces,saved.wet=3,saved.blood
                end
                pen:withdrawLeft(Game.GetPlayer(),how,finisher.realTime())
            end,
            dead=function(npc) return npc and npc:IsDead() end,
            watchStuck=function(_,now) return finisher.katanaPen and finisher.katanaPen:watchLeft(Game.GetPlayer(),now) or nil end,
        }
        finisher.bladeAim,finisher.drawn=dropDeps.aim,nil
        -- Lame plantée et lâchée : la main la pousse sans la saisir.
        local toModel,dirToModel=portNative('VRWorldToModel',VRWorldToModel),portNative('VRWorldDirToModel',VRWorldDirToModel)
        local loaded,Hand=pcall(require,'blade_hand')
        finisher.handSlots=nil
        if loaded and bonePos and boneRot and toModel and dirToModel then
            Hand.log=log
            local slots=Hand.new({bone=bonePos,turn=boneRot,toModel=function(p)
                return toModel(Vector4.new(p.x,p.y,p.z,1))
            end,dirToModel=function(v)
                return dirToModel(Vector4.new(v.x,v.y,v.z,0))
            end})
            finisher.handSlots=slots
            dropDeps.hold=function(side,p,q) return slots:hold(side,p,q) end
            dropDeps.palmFrame=function(side,shape) return slots:frame(side,shape,finisher.nativeHand()) end
            dropDeps.slotFrame=function(side) return slots:slot(side) end
            dropDeps.palm=palmOf
        end
        local pushes,Push=pcall(require,'blade_push')
        pushes=pushes and type(Push)=='table' and bonePos and toModel and dirToModel and true or false
        log('event=blade_push_ready available='..tostring(pushes))
        if pushes then
            Push.log=log
            local hands=Push.new({palm=palmOf,ray=finisher.solidBetween,
                grip=function(side) return shared(grabSlots[side]) end,
                parts=Push.reader({
                    here=function() return Game.GetPlayer():GetWorldPosition() end,
                    toModel=function(p) return toModel(Vector4.new(p.x,p.y,p.z,1)) end,
                    dirToModel=function(d) return dirToModel(Vector4.new(d.x,d.y,d.z,0)) end,
                    bone=bonePos,
                }),
                haptic=function(side,amp,ms) if finisher.hapticPulse then finisher.hapticPulse(side-1,amp,ms) end end,
                felt=function(e,now) if finisher.katanaPen then finisher.katanaPen:pushLeft(Game.GetPlayer(),e,now) end end,
            })
            dropDeps.push=function(...) return hands:tick(...) end
        end
        finisher.katanaDrop=Drop.new(dropDeps)
        -- La copie d'étui du port prend la suite d'une lame plantée quand la main prend une autre arme.
        local copies,keep,orphan=portNative('PCOMantisPortCopies'),portNative('PCOMantisKeepCopy'),portNative('PCOMantisCopyOrphan')
        local found,Planted=pcall(require,'planted_blade')
        finisher.planted,finisher.plantedKatana,finisher.portCopies=nil,nil,nil
        if not (found and type(Planted)=='table' and copies and keep) then
            log('event=katana_planted_available available=false')
            return
        end
        Planted.log=log
        local named=function(name) return type(NameToString)=='function' and NameToString(name) or tostring(name) end
        finisher.portCopies=function()
            local list={}
            for _,id in ipairs(copies() or {}) do list[#list+1]=Game.FindEntityByID(id) end
            return list
        end
        finisher.planted=Planted.new(Drop,dropDeps,{
            copies=finisher.portCopies,
            parts=function(entity)
                local list={}
                for _,c in ipairs(parts(entity) or {}) do
                    local class=named(c:GetClassName())
                    if class:find('Mesh',1,true) then
                        local ok,mesh=pcall(function() return tostring(c.mesh.hash) end)
                        local looked,look=pcall(function() return named(c.meshAppearance) end)
                        list[#list+1]={class=class,name=named(c:GetName()),mesh=ok and mesh or nil,look=looked and look or nil,
                            on=c:IsEnabled(),toggle=function(on) c:Toggle(on) end}
                    end
                end
                return list
            end,
            alive=function(entity) return IsDefined(entity) and entity:IsAttached() end,
            orphan=function() return orphan~=nil and orphan()==true end,
            despawn=function(entity) exEntitySpawner.Despawn(entity) end,
            keep=keep,
            busy=function(side) finisher.keepFromHolster(side) end,
            ask=function()
                local request=DrawItemRequest.new()
                request.owner,request.itemID=Game.GetPlayer(),finisher.plantedKatana.item
                Game.GetScriptableSystemsContainer():Get('EquipmentSystem'):QueueRequest(request)
                return true
            end,
            grasp=function(side,on,s) return finisher.fingerGrip(side,on,s and s.hold) end,
        })
    end

    function finisher.releaseSupport(k)
        if k.linked and finisher.linkSupport then finisher.linkSupport(-1) end
        if k.otherFingers then finisher.fingerGrip(k.otherFingers,false) end
        if k.mainFingers then finisher.fingerGrip(k.mainFingers,false) end
        k.linked,k.seated,k.otherFingers,k.mainFingers,k.paired=nil,nil,nil,nil,nil
    end

    function finisher.updateSupport(k,d,blocked)
        local side,free=k.side,3-k.side
        local paired=not blocked and not k.knife and finisher.twoHanded and finisher.twoHanded() or false
        local pose
        if d and d.second and finisher.supportPose and not k.knife then
            local hand=not blocked and palmOf(free)
            local amount=shared(grabSlots[free])
            -- Avant le front de fermeture, laisser la priorité au manche à portée.
            if hand and k.position and amount<.40 and finisher.handSlots then
                local gap=finisher.DropMod.nearest(k.position,k.orientation,hand,finisher.DropMod.KATANA)
                if gap and gap<=finisher.DropMod.SECOND then finisher.keepFromHolster(free) end
            end
            pose=d:second(k.weapon,side,amount,hand,paired)
        end
        k.paired=paired or pose~=nil
        if pose then
            finisher.keepFromHolster(side)
            finisher.keepFromHolster(free)
            if not paired and not k.otherFingers and finisher.fingerGrip(free,true,d.other) then k.otherFingers=free end
        end
        if k.otherFingers and (not pose or paired) then
            finisher.fingerGrip(k.otherFingers,false)
            k.otherFingers=nil
        end
        if k.paired or k.linked then
            local seated
            if pose then
                local p,q=pose.p,pose.q
                seated=finisher.supportPose(side-1,Vector4.new(p.x,p.y,p.z,1),Vector4.new(q.i,q.j,q.k,q.r))
            elseif finisher.linkSupport then seated=finisher.linkSupport(paired and side-1 or -1) end
            if seated and not k.seated then log(('event=katana_support side=%d'):format(free)) end
            k.seated,k.linked=seated,k.paired
        end
        if k.paired then finisher.stroke,finisher.previous=nil,nil end
        return pose and d.otherClosed and free or nil
    end

    -- Un seul ennemi et un seul bail moteur, avant le contact de la lame.
    function finisher.approachLive(player,npc,ongoing)
        if GameObject.GetAttitudeTowards(npc,player)~=EAIAttitude.AIA_Hostile
            or npc:IsCrowd() or npc:IsBoss() or npc:IsMaxTac() then return false end
        local state=npc:GetHighLevelStateFromBlackboard()
        if ongoing then
            return state~=gamedataNPCHighLevelState.Combat and npc:IsAttached()
                and npc:IsActive() and not npc:IsDead() and not npc:IsRagdolling()
        end
        return state==gamedataNPCHighLevelState.Relaxed and npc:GetDetectionPercentage()==0
    end

    function finisher.approachBlocked(player,npc)
        if not finisher.staticBetween then return false end
        local from,to=player:GetWorldPosition(),npc:GetWorldPosition()
        local a=Vector4.new(from.x,from.y,from.z+1.15,1)
        local b=Vector4.new(to.x,to.y,to.z+1.15,1)
        local ok,hit=pcall(finisher.staticBetween,a,b)
        return ok and hit~=nil
    end

    function finisher.initApproach()
        local lean=finisher.BodyLean
        if not (lean and lean.newWatch) then return end
        if finisher.knifeWatch then finisher.knifeWatch:close('reload') end
        lean.log=log
        finisher.knifeWatch=lean.newWatch({
            live=finisher.approachLive, blocked=finisher.approachBlocked,
            listen=function(npc) npc:PCOKnifeWatchEnd() end,
            reserve=function(player,npc,weapon,duration) return player:PCOKnifeContact(weapon,duration,npc) end,
        })
    end

    function finisher.jawPose()
        local capsule=portNative('VRGraspCapsule',VRGraspCapsule)
        local pos=portNative('VRBoneModelPos',VRBoneModelPos)
        local rot=portNative('VRBoneModelRot',VRBoneModelRot)
        local model=portNative('VRWorldToModel',VRWorldToModel)
        if not (capsule and pos and rot and model and finisher.BodyLean.jaw) then return nil end
        local bones={pos=pos,rot=rot,model=function(p) return model(climbRow(p,1)) end,
            capsule=function(hand,c,a)
                local result=capsule(hand,4,climbRow(c,1),climbRow(a,0),.035,.088,-1)
                return result and result.w>-.5
            end,
            clear=function(hand)
                local zero=Vector4.new(0,0,0,0)
                capsule(hand,0,zero,zero,0,0,-1)
            end}
        return function(hand,head) return finisher.BodyLean.jaw(hand,head,bones) end
    end

    function finisher.tryFreeHand(player,free,palm,available,now)
        local lean=finisher.bodyLean
        if not lean then return end
        lean:freeHand(free-1,shared(grabSlots[free]) or 0,palm,available and shared(162)~=free-1,
            now,function() return ordinaryTargets(player,now) end,finisher.knifeWatch)
    end

    function finisher.gunFreeHand(player,available)
        local free=finisher.weaponInLeftHand and finisher.weaponInLeftHand() and 2 or 1
        finisher.tryFreeHand(player,free,palmOf(free),available and not (climbing() or finisher.run
            or finisher.plantedKatana or finisher.katanaAway or finisher.reseat
            or shared(triggerSlots[free])>.35 or finisher.handHolds and finisher.handHolds(free-1)),
            finisher.realTime())
    end

    function finisher.updateKatana(player,weapon,dt,otherBlade,otherSide,element)
        local native=finisher.nativeHand()
        local id=tostring(weapon:GetEntityID().hash)
        local now=finisher.realTime()
        local k,drop=finisher.katana,finisher.katanaDrop
        local side=drop and drop.id==id and drop.held and drop.homeSide==native and drop.side or native
        if not k or k.id~=id or k.side~=side or now<(k.now or 0) then
            finisher.clearKatana(player,'weapon_changed')
            resetInput('katana',true,true)
            if finisher.airDive then finisher.airDive:cancel(player,'katana',now) end
            resetOrdinarySweep()
            local next=finisher.gripNext
            finisher.gripNext=nil
            local kind=finisher.Katana.equipped(weapon:GetItemID())
            local picked=next and now>=next.at and now-next.at<3 and next.item==finisher.itemKey(weapon)
            side=native
            if picked and next.hold and drop and drop.put then
                local shape=kind=='knife' and finisher.DropMod.KNIFE or finisher.DropMod.KATANA
                if drop:put(now,weapon,id,next.side,next.hold,shape,native) then
                    side=next.side
                    finisher.reseat=nil
                end
            end
            if finisher.blood then finisher.blood:resetSide(side) end
            if finisher.heat then finisher.heat:resetSide(side) end
            k=finisher.Katana.new(weapon,side,id,log,finisher.katanaVisual,kind)
            k.element=bladeDamageElement(weapon)
            k.persistKey=katanaPersistKey(weapon,k.element)
            restoreKatana(k,side,now)
            finisher.katana=k
            if picked then k.drawChecked=true end
            if drop and drop.id==id and drop.held then k:setHold(drop.held)
            elseif drop and drop.clean then drop:clean(weapon) end
            if type(player.PCOMantisCleanBladeBlood)=='function' then
                pcall(player.PCOMantisCleanBladeBlood, player, weapon)
            end
            log(('event=katana_begin side=%d element=%s%s'):format(side,k.element,k.knife and ' blade=knife' or ''))
        end
        k.now=now
        if side~=native and finisher.carrySide then
            finisher.carrySide(side-1,.20)
            finisher.keepFromHolster(side)
        end
        if not k.mainFingers and not k.turnAt and (side~=native or k.hold and k.hold.blade)
            and finisher.fingerGrip and finisher.fingerGrip(side,true,k.hold) then k.mainFingers=side end
        if k.readTurn and drop then
            k.readTurn=nil
            drop:remeasure(weapon,side)
            if drop.held then k:setHold(drop.held) else k.hold=nil end
        end
        if drop and drop.held and not k.turnAt then drop:keep(weapon) end
        k.otherElement=element or 'physical'
        local palm=palmOf
        local physics=finisher.physxReady and finisher.physxEnabled and not finisher.run
            and not climbing() and not (finisher.airDive and finisher.airDive:isActive())
        local blade=k:sample(now,palm(side),physics,finisher.katanaRig)
        if not blade then
            if drop then drop:heal(weapon,now) end
            finisher.clearKatana(player,'tracking')
            finisher.syncPhysX(player,false,false,false,false)
            return
        end
        if k.blades and k.blades[side] then
            local prior=k.blades[side]
            -- Retirer le déplacement du joueur (dash, bond ou approche de combo)
            -- avant de chercher un saut du suivi de la main.
            local leap=subtract(subtract(blade.base,prior.base),subtract(player:GetWorldPosition(),k.origin))
            if dot(leap,leap)>.60^2 then
                finisher.clearKatana(player,'pose_jump')
                finisher.syncPhysX(player,false,false,false,false)
                return
            end
        end
        if finisher.handSlots and drop and drop.deps and k.stepDist<.005 and not k.turnAt and not finisher.reseat then
            local lp,lq=drop.deps.getLocal(weapon)
            if lp then finisher.handSlots:learn(side,k.position,k.orientation,lp,lq) end
            if k.hold and k.hold.p then drop:refine(weapon,side,k.hold) end
        end
        local other=finisher.updateSupport(k,drop,otherBlade or finisher.run or climbing()
            or finisher.bodyLean and finisher.bodyLean.free or shared(162)==2-side)

        if not k.knife and not k.drawChecked then
            k.drawChecked=true
            if finisher.turnKnife and finisher.drawnReversed(k,side,now) then
                local p,q=finisher.turnKnife.read(weapon)
                if p and q and finisher.takeReversed(k,{p=Vector4.new(p.x,p.y,p.z,1),q={i=q.i,j=q.j,k=q.k,r=q.r}},now) then
                    -- La pointe change de côté sans frappe de la main.
                    k:mute(player,.10)
                    k.blades,k.deployed=nil,nil
                    resetOrdinarySweep()
                    if finisher.katanaPen then finisher.katanaPen.history[side]={} end
                    if drop then drop:stopSpin() end
                    finisher.syncPhysX(player,false,false,false,false)
                    return
                end
            end
        end
        -- Les prises libres utilisent la position mesurée, hors de la pose imposée par le port.
        finisher.suppressTwoHand('katana',not k.knife and (k.reversed==true or side~=native or k.hold and k.hold.blade))
        if k.knife and meleeState(player)==AIMING_THROW then k.aimAt=now end
        if k.knife and finisher.turnKnife then
            -- Tenir la gâchette arme l'attaque chargée du jeu, dont l'animation retourne aussi le couteau.
            if now>=(k.triggerAt or 0) then
                k.triggerAt=now+.25
                pcall(function() player:PCOKnifeTrigger(weapon,1) end)
            end
            -- Seul un vrai coup de lame interdit le demi-tour : ni la marche ni la course n'y changent rien.
            local speed=k:handSpeed(player:GetWorldPosition(),dt)
            local busy=k.paired and 'two_hands' or finisher.run and 'finisher' or climbing() and 'climb'
                or k.aimAt==now and 'aim' or shared(triggerSlots[3-side])>.35 and 'other_trigger'
                or shared(grabSlots[side])<.40 and 'grip'
                or finisher.katanaPen and finisher.katanaPen:isActive(side) and 'lodged'
                or speed>2.4 and 'swing' or nil
            local clicked=shared(triggerSlots[side])>=.60
            if busy and clicked and not k.refused then
                log(('event=knife_turn_refused side=%d reason=%s hand_ms=%.1f'):format(side,busy,speed))
            end
            k.refused=clicked and (k.refused or busy~=nil) or nil
            busy=busy~=nil
            if k:turn(now,shared(triggerSlots[side]),busy,finisher.turnKnife) then
                if not k.turnAt then
                    k.mainFingers=nil
                    if drop and drop.remeasure then k.readTurn=true end
                end
                -- Le demi-tour déplace la pointe sans frappe de la main.
                k:mute(player,.10)
                k.blades,k.deployed=nil,nil
                resetOrdinarySweep()
                if finisher.katanaPen then finisher.katanaPen.history[side]={} end
                if drop then drop:stopSpin() end
                finisher.syncPhysX(player,false,false,false,false)
                return
            end
        end
        -- Lame plantée : ouvrir la main la laisse toujours dans le corps. Le port compte depuis toute la poignée
        -- de la copie à l'étui, jamais vue d'ici : aucun rayon n'est sûr.
        if drop and finisher.dropKatana~=false and finisher.katanaPen and finisher.katanaPen:isActive(side)
            and finisher.katanaPen:canLeave(side) then
            finisher.keepFromHolster(side)
        end
        if drop and finisher.dropKatana~=false and drop:watch(now,side,weapon,{id=id,native=native,
                grip=shared(grabSlots[side]),paired=k.paired and not other,other=other,
                shape=k.knife and finisher.DropMod.KNIFE or nil,
                throwing=k.knife and function()
                    -- Les deux mains s'ouvrent souvent ensemble : la visée peut finir juste avant le lancer.
                    local state=meleeState(player)
                    return side==native and (state==AIMING_THROW or state==THROWN or now-(k.aimAt or -10)<=.25)
                end or nil,
                busy=function() return finisher.airDive and finisher.airDive:isActive() and 'dive' or nil end,
                hand=function()
                    if finisher.katanaPen and finisher.katanaPen:isActive(side) then return end
                    return finisher.handOnBody(player,side)
                end}) and finisher.letKatanaGo(player,weapon,k,now) then
            finisher.syncPhysX(player,false,false,false,false)
            return
        end
        k.blades,k.deployed={[side]=blade},{side==1,side==2}
        if otherSide==3-side and otherBlade then
            k.blades[otherSide],k.deployed[otherSide]=otherBlade,true
        end
        k.support=palm(3-side)
        if finisher.knifeWatch then
            local ready=k.knife and not (finisher.run or climbing() or k.aimAt==now)
            finisher.knifeWatch:update(player,ready and weapon or nil,now,
                function() return ordinaryTargets(player,now) end)
        end
        if finisher.bodyLean then
            local free=3-side
            local available=not (k.paired or otherBlade or finisher.run or climbing()
                or k.knife and shared(triggerSlots[free])>.35)
            finisher.tryFreeHand(player,free,k.support,available,now)
        end
        k.stamp,k.origin=math.floor(now*1000+.5)%16777216,player:GetWorldPosition()
        climb.bladeElement=k.element
        finisher.syncPhysX(player,true,false,false,false,otherBlade and otherSide==3-side and otherSide or nil)
        -- Le grip de soutien sert à la prise à deux mains. Le dash katana
        -- est commandé par la gâchette de la main porteuse.
        finisher.diveActive,finisher.diveTarget=false,nil
        if not finisher.run and not (finisher.katanaPen and finisher.katanaPen:isActive(side)) then
            if k.knife then
                -- Pas de dash au couteau ; la lame Mantis de l'autre bras garde le sien.
                local free=k.deployed[3-side]==true
                finisher.diveActive,finisher.diveTarget=tickAirDive(player,nil,free and {[3-side]=otherBlade} or nil,
                    {free and side==2,free and side==1},free,now)
            else
                finisher.diveActive,finisher.diveTarget=tickAirDive(player,weapon,k.blades,{side==1,side==2},not k.paired,now)
            end
        end
        if climbing() and finisher.run then finisher.stop('climb') end
        -- Les poses de combo du jeu sont faites pour une lame tenue à l'endroit.
        finisher.update(player,k.knife or k.reversed or not finisher.combosAvailable or not finisher.enabled)
        local hot=k.deployed
        if k.knife then hot={side==2 and hot[1],side==1 and hot[2]} end
        finisher.updateHeat(player,nil,dt,false,false,false,k.blades,hot,element or 'physical',now)
        local level=finisher.blood and finisher.blood:level(side) or 0
        local faces=finisher.blood and finisher.blood:faces(side) or 0
        -- L'effet natif recouvre les deux côtés. L'effacer dès le premier plat essuyé.
        k:stain(player,k.knife and faces~=3 and 0 or level)
        k:finish(level,finisher.heat and finisher.heat:heat(side) or 0,finisher.poseRefresh,finisher.katanaLoad,faces)
    end

    function finisher.updateHybrid(player, blades, deployed, element, now)
        if not (player and blades and now) then return end
        Impact.tick(now)
        if climbing() then
            if finisher.airDive then finisher.airDive.charge,finisher.airDive.seeking=nil,nil end
            -- La lame hybride tient le mur : ni contacts de combat, ni rayures, ni sang tant qu'elle grimpe.
            if finisher.parry then pcall(function() finisher.parry:clear(player) end) end
            if finisher.surface then pcall(function() finisher.surface:clearHands() end) end
            if finisher.blood then pcall(function() finisher.blood:suspend() end) end
            resetOrdinarySweep()
            return
        end
        climb.bladeElement = element or 'physical'
        local diveActive = tickAirDive(player, nil, blades, deployed, true, now)
        if diveActive or finisher.airDive and finisher.airDive:protectsContacts(now) then
            resetOrdinarySweep()
        else
            ordinary(player, blades, deployed, now, true)
        end
    end

    -- `ordinaryOnly` : coups de grâce désactivés, seuls les contacts du combat ordinaire et l'air-dash sont lus.
    function finisher.update(player, ordinaryOnly)
        local okNow, now = pcall(finisher.realTime)
        -- Surface et chauffe doivent partager la même trame de mesure.
        if finisher.katana then okNow,now=true,finisher.katana.now end
        if okNow and now then Impact.tick(now) end
        local diveTarget = finisher.diveTarget
        if finisher.diveActive or finisher.airDive and (finisher.airDive.charge or okNow and now and finisher.airDive:protectsContacts(now)) then
            finisher.stroke,finisher.previous=nil,nil
            resetOrdinarySweep()
            if finisher.target then selectTarget(player, nil) end
            cardHide()
            return
        end
        if ordinaryOnly then
            finisher.stop('equipment')
            local blades = okNow and now and not climbing() and geometry(cyberwareFrame)
            if blades then
                ordinary(player, blades, {enabledHands()}, now)
            else resetOrdinarySweep() end
            return
        end
        watchAfter(player)
        if finisher.cleanup then return end
        local run = finisher.run
        if run and os.time() >= run.deadline then finisher.stop('timeout'); return end
        if run and not finisher.contacts(true) then finisher.stop('contact_gate'); return end
        local blades, stamp, origin
        if run or (finisher.impaleMask and finisher.impaleMask ~= 0) then
            blades, stamp, origin = geometry(finisher.contactFrame)
        end
        if not blades and not run then blades, stamp, origin = geometry(cyberwareFrame) end
        if not blades then
            if not run then
                finisher.stroke,finisher.previous=nil,nil
                resetOrdinarySweep()
            end
            if run then
                run.frameMissSince = run.frameMissSince or (finisher.realTime and finisher.realTime())
                if not run.frameMissSince or finisher.realTime()-run.frameMissSince > .18 then finisher.stop('tracking') end
            end
            cardHide()
            return
        end
        if run then run.frameMissSince = nil end
        if run then
            tickCombo(run, blades, stamp, origin)
            return
        end
        if climbing() then
            resetOrdinarySweep()
            if ordinaryState.wallHold[1] or ordinaryState.wallHold[2] then
                ordinaryState.wallHold[1], ordinaryState.wallHold[2] = false, false
                finisher.holdBlade(player, -1, 0)
            end
            if finisher.impale then pcall(function() finisher.impale:releaseAll(player, 'climb') end) end
            if finisher.parry then pcall(function() finisher.parry:clear(player) end) end
            if finisher.surface then pcall(function() finisher.surface:clearHands() end) end
            if finisher.blood then pcall(function() finisher.blood:suspend() end) end
            if finisher.target then finisher.stop('climb') end
            cardHide()
            return
        end
        local left, right = enabledHands()
        if okNow and now then
            ordinary(player, blades, {left, right}, now)
        end
        if diveTarget then
            if finisher.target then selectTarget(player, nil) end
            cardHide()
            return
        end
        if (finisher.katana and finisher.katana.paired) or (not finisher.katana and (not left or not right)) then
            if finisher.target then finisher.stop('equipment') end
            cardHide()
            return
        end
        if not finisher.scanAt or (stamp-finisher.scanAt)%16777216 >= 115 then
            selectTarget(player, scanTarget(player, stamp))
            finisher.scanAt = stamp
            if not finisher.target then
                cardHide()
                finisher.previous = nil
            end
        end
        if finisher.target then cardDraw(finisher.target,'ready',0,0) end
        if not finisher.target then return end
        -- Pousser des lames déjà plantées dans un corps ne lance pas un nouveau combo.
        if finisher.katanaPen and finisher.katanaPen:isActive() then
            finisher.stroke, finisher.previous = nil, nil
            return
        end
        if finisher.calmUntil and finisher.realTime then
            local ok, now = pcall(finisher.realTime)
            if ok and now and now < finisher.calmUntil then
                finisher.stroke, finisher.previous = nil, nil
                return
            end
        end
        -- Les deux contrôleurs lancent le combo. La géométrie rendue reste
        -- réservée aux contacts. Ne jamais cumuler les deux référentiels.
        local wrists=blades
        local k=finisher.katana
        if k then
            local raw=ordinaryState.rawHands
            local tracked=raw and valid(raw[1]) and valid(raw[2]) or false
            if k.rawCombo~=tracked then
                finisher.previous,finisher.stroke=nil,nil
                k.rawCombo=tracked
            end
            wrists={}
            for side=1,2 do
                wrists[side]={wrist=tracked and raw[side] or side==k.side and blades[side].wrist or k.support}
            end
        end
        local thrust, measures = doubleThrust(player, finisher.target, wrists, origin, stamp)
        if thrust then
            finisher.stopThrusts(player)
            if ordinaryState.wallHold[1] or ordinaryState.wallHold[2] then
                ordinaryState.wallHold[1], ordinaryState.wallHold[2] = false, false
                finisher.holdBlade(player, -1, 0)
            end
            finisher.stroke, finisher.previous = nil, nil
            log('event=finisher_double_thrust ' .. measures)
            begin(player, finisher.target, blades, stamp)
        end
    end

    function finisher.initialize()
        finisher.headPosition = portNative('VRViewWorldPos', VRViewWorldPos)
        finisher.headRotation = portNative('VRViewWorldRot', VRViewWorldRot)
        finisher.sweep = portNative('VRBladeSweptContact')
        if finisher.wounds then
            finisher.wounds.native={
                shapes=portNative('VRBladeEdgeShapes'),capsule=portNative('VRBladeReadSlotCapsule'),
                queue=portNative('VRBladeQueueSurfaceMark'),paint=portNative('VRBladePaintPoint')
            }
        end
        finisher.approach = portNative('PCOMantisApproach')
        finisher.peak = portNative('PCOMantisApproachPeak')
        finisher.bladeHold = portNative('PCOMantisBladeHold')
        finisher.penetrationRail = portNative('PCOMantisPenetrationRail')
        finisher.penetrationState = portNative('PCOMantisPenetrationState')
        finisher.penetrationTwist = portNative('PCOMantisPenetrationTwist')
        finisher.corpsePin = portNative('PCOMantisCorpsePin')
        finisher.corpseFreeze = portNative('VRCorpseFreeze', VRCorpseFreeze)
        finisher.penetrationPull = portNative('PCOMantisPenetrationPull')
        finisher.bodyPose = portNative('PCOMantisBodyPose')
        finisher.wallPose = portNative('PCOMantisWallPose')
        finisher.npcGrip = portNative('VRNpcGrip')
        finisher.dragPeak = portNative('PCOMantisDragPeak')
        finisher.solvedPalm = portNative('VRPalmWorldPos',VRPalmWorldPos)
        finisher.katanaRig=portNative('PCOMantisPhysXKatanaRig')
        finisher.twoHanded=portNative('VRMeleeTwoHandedActive')
        finisher.linkSupport=portNative('PCOMantisSupport')
        finisher.supportPose=portNative('PCOMantisSupportPose')
        finisher.carrySide=portNative('PCOMantisCarrySide')
        finisher.nativeLeft=portNative('PCOMantisNativeLeft')
        local nativeContacts=portNative('PCOMantisFinisherContacts')
        finisher.contacts=nativeContacts and function(claim)
            if finisher.katana then
                return finisher.katana:mute(Game.GetPlayer(),claim and .28 or .15)
            end
            return nativeContacts(claim)
        end
        finisher.impaleContacts = portNative('PCOMantisImpaleContacts')
        finisher.contactFrame = portNative('PCOMantisFinisherFrame')
        finisher.realTime = portNative('VRMeleeRealTime')
        finisher.physxAvailable = portNative('PCOMantisPhysXAvailable')
        finisher.physxEnable = portNative('PCOMantisPhysXEnable')
        finisher.physxSync = portNative('PCOMantisPhysXSync')
        finisher.physxPeople = portNative('PCOMantisPhysXPeople')
        finisher.physxStats = portNative('PCOMantisPhysXStats')
        finisher.physxImpale = portNative('PCOMantisPhysXImpale')
        finisher.physxUnimpale = portNative('PCOMantisPhysXUnimpale')
        finisher.physxImpaleCount = portNative('PCOMantisPhysXImpaleCount')
        finisher.physxHybridRig = portNative('PCOMantisPhysXHybridRig')
        local readStats=portNative('PCOMantisHapticStats')
        local checks={}
        if readStats then
            finisher.checkPulse=function()
                for side,check in pairs(checks) do
                    if perf.elapsed>=check.due then
                        checks[side]=nil
                        local ok,v=pcall(readStats)
                        if ok and v and v.x>=0 then
                            local applied=(side==1 and v.x or v.y)-check.before
                            log(('event=controller_feedback side=%s segments=%d dropped=%d xr_last=%d'):format(
                                handNames[side],applied,v.w-check.dropped,v.z))
                        end
                    end
                end
            end
        end
        local directPulse=portNative('SetVRHapticPulse',SetVRHapticPulse)
        local eventPulse=portNative('VRHapticEvent',VRHapticEvent)
        finisher.directHaptics=directPulse~=nil
        -- Le port récent expose les événements de la manette par masque (1/2).
        finisher.hapticPulse = (directPulse or eventPulse) and function(hand,amplitude,ms,profile)
            if profile==11 and readStats and not checks[hand+1] then
                local ok,v=pcall(readStats)
                if ok and v and v.x>=0 then
                    checks[hand+1]={due=perf.elapsed+.16,before=hand==0 and v.x or v.y,dropped=v.w}
                end
            end
            if directPulse then
                local ok,result=pcall(directPulse,hand,amplitude,ms)
                if ok and result~=false then return true end
                directPulse,finisher.directHaptics=nil,false
            end
            if not eventPulse then error('haptics unavailable') end
            -- VRHapticEvent choisit un motif entier. Le port ne reçoit ni les ms
            -- ni l'amplitude des impulsions directes sur ce chemin.
            eventPulse(profile or (amplitude>=.8 and 14 or amplitude>=.45 and 15 or 20),hand+1)
            return true
        end
        finisher.weaponInLeftHand = portNative('VRWeaponInLeftHand', VRWeaponInLeftHand)
        finisher.setTwoHandSuppress = portNative('SetVRTwoHandSuppress', SetVRTwoHandSuppress)
        finisher.hybridEnabled = finisher.hybridAvailable
        finisher.physxReady, finisher.physxEnabled, finisher.physxLogged, finisher.physxPollAt = false, true, false, nil
        finisher.physxCensusReady, finisher.physxCensusLogged, finisher.physxPeopleActive = false, false, false
        finisher.physxFastSlash = {0, 0}
        finisher.physxTouch, finisher.physxContacts = {false, false}, {0, 0}
        do
            local okS, SurfaceMod = pcall(require, 'world_surface')
            if okS and type(SurfaceMod) == 'table' and type(SurfaceMod.new) == 'function' then
                SurfaceMod.log = function(msg) log(msg) end
                finisher.surface = SurfaceMod.new({
                    playSound = function(p, cue) if playSound then playSound(p, cue) end end,
                    hapticPulse = finisher.hapticPulse,
                })
                finisher.surface:init()
            end
            if finisher.katanaPenAvailable and finisher.KatanaPen and type(finisher.KatanaPen.new) == 'function' then
                finisher.KatanaPen.log = function(msg) log(msg) end
                -- Un estoc trace une plaie localisée. BODY/HOLE ouvre toute la cage thoracique.
                local slotOf = {World = 'Chest'}
                function finisher.penWound(npc, key, zone, point, normal, face)
                    if not finisher.wounds or not finisher.bleeds(npc) then return false end
                    local slot = slotOf[zone] or zone
                    local hit = {point = climbRow(point, 1), normal = normal, slot = slot, near = true, source = 'penetration'}
                    return finisher.wounds.mark(npc, 'thrust', hit.point, normal, normal, nil, hit)
                end
                local smokeRes
                if FxResource then
                    smokeRes = FxResource.new()
                    smokeRes.effect = 'pco_vr\\katana\\tip_smoke.effect'
                end
                local function fxPose(point)
                    local pose = WorldTransform.new()
                    WorldTransform.SetPosition(pose, climbRow(point, 1))
                    return pose
                end
                -- Décor fixe seul, jamais un corps : le sol sous les pieds d'un ennemi qui se penche.
                function finisher.staticBetween(a, b)
                    local q = Game.GetSpatialQueriesSystem()
                    if not q then return end
                    local hit = climbRay(q, a, b)
                    if hit or not climb.bulletPreset then return hit end
                    local ok, res = q:SyncRaycastByQueryPreset(climbRow(a, 1), climbRow(b, 1), climb.bulletPreset, true, false)
                    if ok and res and finitePosition(res.position) and finitePosition(res.normal)
                        and not (finisher.surface and SurfaceMod.classify(res.material) == 'flesh') then
                        return {point = res.position, normal = res.normal, material = res.material, source = 'bullet_static'}
                    end
                end
                -- Tout ce où une lame peut se planter ou se poser : décor fixe, voitures, meubles et objets. Le plus proche de `a`.
                local movable = {}
                for _, group in ipairs({'Vehicle', 'Dynamic', 'Destructible'}) do
                    movable[#movable + 1] = {name = group:lower(), group = CName.new(group)}
                end
                function finisher.solidBetween(a, b)
                    local best = finisher.staticBetween(a, b)
                    local q = Game.GetSpatialQueriesSystem()
                    if not q then return best end
                    local function away(p) local d = subtract(p, a) return math.sqrt(dot(d, d)) end
                    local near = best and away(best.point) or math.huge
                    local function consider(ok, hit, res, source, known)
                        if ok and hit and res and finitePosition(res.position) and finitePosition(res.normal)
                            and away(res.position) < near - .001
                            and not (finisher.surface and SurfaceMod.classify(res.material) == 'flesh') then
                            local read, entity = pcall(function() return TraceResult.GetHitEntity(res) end)
                            entity = read and entity or nil
                            local living, item = false, false
                            if entity then
                                pcall(function() living = entity:IsA('ScriptedPuppet') end)
                                pcall(function() item = entity:IsA('gameItemObject') end)
                            end
                            -- Ni un corps, ni l'arme de quelqu'un, ni notre propre lame.
                            if not living and not item and (entity or not known) then
                                best = {point = res.position, normal = res.normal, material = res.material, source = source, entity = entity}
                                near = away(res.position)
                            end
                        end
                    end
                    for _, kind in ipairs(movable) do
                        local ok, hit, res = pcall(q.SyncRaycastByCollisionGroup, q, climbRow(a, 1),
                            climbRow(best and best.point or b, 1), kind.group, false, false)
                        consider(ok, hit, res, kind.name)
                    end
                    -- Le rayon du port contre les portières. Il voit aussi les murs invisibles : exiger un objet du jeu.
                    if not best and QueryFilter then
                        local ok, hit, res = pcall(function()
                            return q:SyncRaycastByQueryFilter(climbRow(a, 1), climbRow(b, 1), QueryFilter.ALL(), false, false)
                        end)
                        consider(ok, hit, res, 'object', true)
                    end
                    return best
                end
                -- Réaction du jeu dans le sens de la poussée. Le graphe attend 4 de face, 2 de dos, 1 et 3 sur les côtés.
                local function bodyReact(npc, hitType, part, push)
                    local f = npc:GetWorldForward()
                    local n = math.sqrt(push.x * push.x + push.y * push.y)
                    local along = n > 1e-4 and (f.x * push.x + f.y * push.y) / n or -1
                    local evt = NewObject('ForcedHitReactionEvent')
                    evt.hitType, evt.hitIntensity, evt.hitSource = hitType, 1, 1
                    evt.hitDirection = along <= -.6 and 4 or along >= .6 and 2 or f.x * push.y - f.y * push.x > 0 and 1 or 3
                    evt.hitBodyPart = part
                    evt.hitNpcMovementDirection, evt.hitNpcMovementSpeed = -1, -1
                    npc:QueueEvent(evt)
                    return true
                end
                local function hipsAt(npc)
                    local ok, p = pcall(finisher.KatanaPen.readBone, npc, 'Hips')
                    return ok and p and p.z or nil
                end
                function finisher.bodyFall(npc, kind, push, now)
                    if kind ~= 'fall' then return bodyReact(npc, 3, 4, push) end
                    local start=hipsAt(npc)
                    local origin=npc:GetWorldPosition().z
                    local ok, applied=pcall(function()
                        return Game.GetStatusEffectSystem():ApplyStatusEffect(npc:GetEntityID(),TweakDBID.new('BaseStatusEffect.Knockdown'))
                    end)
                    log('event=body_knockdown applied='..tostring(ok and applied))
                    finisher.falling={npc=npc,at=now,origin=origin,z=start,tries=1}
                    if ok and applied then return true end
                    return bodyReact(npc,5,4,push)
                end
                function finisher.tickFall(now)
                    local f=finisher.falling
                    if not f or now-f.at<.55 then return end
                    local ok,alive=pcall(function() return f.npc:IsAttached() and not f.npc:IsDead() end)
                    if not ok or not alive then
                        finisher.falling=nil
                        log('event=body_fall result=unavailable')
                        return
                    end
                    local z=hipsAt(f.npc)
                    -- Sur un trottoir, la racine change de hauteur pendant le recul.
                    local world=z and f.z and f.z-z
                    local delta=world and world+f.npc:GetWorldPosition().z-f.origin
                    local down=delta and delta>.25 or false
                    local state,knocked=pcall(function() return f.npc:GetHitReactionComponent():IsInKnockdown() end)
                    log(('event=body_fall try=%d down=%s drop_cm=%s world_cm=%s knockdown=%s'):format(f.tries,tostring(down),
                        delta and ('%.0f'):format(delta*100) or 'unknown',world and ('%.0f'):format(world*100) or 'unknown',tostring(state and knocked)))
                    if down or f.tries>=3 then finisher.falling=nil return end
                    f.tries,f.at=f.tries+1,now
                end
                -- Un ennemi vivant se penche avec la lame plantée : os pliés par le port, jamais un robot lourd.
                finisher.initApproach()
                finisher.handHolds=portNative('VRHandHolds',VRHandHolds)
                if finisher.bodyLean then finisher.bodyLean:reset('reload') end
                finisher.bodyLean = nil
                if finisher.BodyLean and finisher.npcGrip and finisher.penetrationPull then
                    finisher.BodyLean.log = function(msg) log(msg) end
                    local grab = portNative('VRPhysHandsGrab')
                    finisher.bodyLean = finisher.BodyLean.new({
                        grip = finisher.npcGrip,
                        jaw = finisher.jawPose(),
                        blocked = function(npc) return finisher.approachBlocked(Game.GetPlayer(),npc) end,
                        pull = finisher.penetrationPull,
                        readBone = finisher.KatanaPen.readBone,
                        handBusy = grab and function(hand) return grab(hand).w > .5 end or nil,
                        weight = function(npc)
                            if npc:IsMech() or npc:IsCerberus() or npc:IsDrone() then return 0 end
                            return npc:IsMassive() and .5 or 1
                        end,
                        haptic = function(side, amp, ms)
                            if finisher.hapticPulse then finisher.hapticPulse(side - 1, amp, ms) end
                        end,
                        -- Bassin, genoux pliés et pieds plantés ; sans `shift`, rendre le corps au jeu.
                        body = finisher.bodyPose and function(npc, shift, feet)
                            local none = Vector4.new(0, 0, 0, 0)
                            local l, r = feet and feet[1], feet and feet[2]
                            local out = finisher.bodyPose(npc,
                                shift and Vector4.new(shift.x, shift.y, shift.z, 1 + (feet and feet.hang or 0)) or none,
                                l and Vector4.new(l.x, l.y, l.z, 0) or none, r and Vector4.new(r.x, r.y, r.z, 0) or none)
                            return out.w, out.y, out.x, out.z
                        end or nil,
                        surface = finisher.staticBetween,
                        -- Le corps du jeu rejoint le corps montré. `to` absent : fini, et l'ennemi encore planté est tenu à nouveau.
                        travel = function(npc, to, still)
                            local p = Game.GetPlayer()
                            if not (p and npc and type(p.PCOMantisMoveImpaledLiving) == 'function') then return end
                            if to then
                                if finisher.travelled ~= npc then
                                    finisher.travelled = npc
                                    npc:PCOMantisClearImpaleHold()
                                end
                                p:PCOMantisMoveImpaledLiving(npc, climbRow(to, 1), npc:GetWorldYaw())
                            elseif finisher.travelled then
                                finisher.travelled = nil
                                if still then p:PCOMantisImpaleLiving(npc, true, false) end
                            end
                        end,
                        land = function(npc, height, hard)
                            if finisher.hapticPulse then
                                for side = 0, 1 do finisher.hapticPulse(side, .30, 40) end
                            end
                            if hard and not npc:IsDead() then
                                local f = npc:GetWorldForward()
                                bodyReact(npc, 3, 4, {x = -f.x, y = -f.y})
                            end
                        end,
                    })
                end
                log(('event=body_lean_ready available=%s grip=%s pull=%s hips=%s'):format(
                    tostring(finisher.bodyLean ~= nil), tostring(finisher.npcGrip ~= nil), tostring(finisher.penetrationPull ~= nil),
                    tostring(finisher.bodyPose ~= nil)))
                -- Lame plantée dans le décor sans corps. Une voiture emporte la sienne.
                local okStab, SurfaceStab = pcall(require, 'surface_stab')
                finisher.SurfaceStab = okStab and type(SurfaceStab) == 'table' and SurfaceStab or nil
                log('event=surface_stab_ready available=' .. tostring(finisher.SurfaceStab ~= nil))
                function finisher.frameOf(entity)
                    if not IsDefined(entity) then return nil end
                    local p, q = entity:GetWorldPosition(), entity:GetWorldOrientation()
                    if p and q then return p, {i = q.i, j = q.j, k = q.k, r = q.r} end
                end
                finisher.katanaPen = finisher.KatanaPen.new({
                    lean = finisher.bodyLean,
                    wall = finisher.wallPose and require('wall_struggle') or nil,
                    wallPose = finisher.wallPose,
                    resistance = function()
                        local m=finisher.planted
                        local s=m and m:active() and m.drop.s or finisher.katanaDrop and finisher.katanaDrop.s
                        return s and s.mode=='pull' or false,s and s.slide or 0,s and s.lp,s and s.lq
                    end,
                    penetrationRail = finisher.penetrationRail,
                    penetrationState = finisher.penetrationState,
                    penetrationTwist = finisher.penetrationTwist,
                    supportHand = function(side)
                        local k = finisher.katana
                        return k ~= nil and k.side == side and k.paired == true
                    end,
                    -- Ennemi qui ne se doute de rien, joueur dans son dos : les conditions du coup furtif du port.
                    unaware = function(player, npc)
                        local now=finisher.realTime()
                        if finisher.knifeWatch and finisher.knifeWatch:owns(npc,now) then
                            return finisher.approachLive(player,npc,true)
                        end
                        local from, at, ahead = player:GetWorldPosition(), npc:GetWorldPosition(), npc:GetWorldForward()
                        return finisher.approachLive(player,npc,false)
                            and (from.x-at.x)*ahead.x+(from.y-at.y)*ahead.y < 0
                    end,
                    spareLimbs = function(npc, seconds) npc:PCOMantisSpareLimbs(seconds) end,
                    bodyHardness = function(npc) return npc:PCOMantisBodyHardness() end,
                    surface = finisher.solidBetween,
                    solid = finisher.SurfaceStab,
                    frame = finisher.frameOf,
                    -- Cadavre cloué au décor : mode 1 cloue, 0 retire, 2 lit. Rend le code, le corps tenu, l'écart et le glissement.
                    -- axis.w et bone.w : sa course le long de la lame, vers la garde et vers le décor.
                    nail = finisher.corpsePin and function(mode, point, axis, bone)
                        local v = finisher.corpsePin(mode, climbRow(point, point.w or 1), climbRow(axis, axis.w or 0), climbRow(bone, bone.w or 0))
                        return v.x, v.y, v.z, v.w
                    end or nil,
                    -- Le jeu peut jouer une mort debout ou au sol : le corps devient mou tout de suite.
                    limp = function(npc, force)
                        if npc:IsRagdolling() and not force then return end
                        if ScriptedPuppet and not ScriptedPuppet.CanRagdoll(npc) then return end
                        npc:QueueEvent(CreateForceRagdollEvent(CName.new('pco_katana_nail')))
                    end,
                    wake = function(npc, proxy)
                        -- Le port fige ou endort un corps resté immobile trois secondes.
                        if finisher.corpseFreeze and proxy and proxy > 0 then pcall(finisher.corpseFreeze, proxy, false) end
                        npc:QueueEvent(CreateForceRagdollEvent(CName.new('pco_katana_nail')))
                    end,
                    react = finisher.bodyFall,
                    -- Main qui appuie sur une lame en butée : c'est le corps mou qui bouge.
                    shove = function(npc, at, push) Impact.shove(npc, at, push) end,
                    surfaceHit = function(p, hit, axis)
                        local family = finisher.surface and SurfaceMod.classify(hit.material) or 'default'
                        if SurfaceMod.SPARK_FAMILIES[family] then pcall(climbFx, climb.impactSparks, hit.point, hit.normal) end
                        if playSound and climb.sounds and climb.sounds[2] then playSound(p, climb.sounds[2]) end
                    end,
                    -- La pointe entre dans le mur : course et entaille selon sa matière.
                    bite = finisher.surface and function(hit) return (SurfaceMod.stabOf(hit.material)).depth end or nil,
                    stab = finisher.surface and function(p, hit, axis) return finisher.surface:stab(p, hit, axis) end or nil,
                    sparks = function(point, dir) climbFx(climb.impactSparks, point, dir) end,
                    -- Entrée et sortie sur les hitbox du jeu, relatives à la plaie estimée sur l'os.
                    bodySpan = function(npc, point, axis)
                        local part = finisher.sweep and npc:FindComponentByName(finisher.hitShape)
                        if not part then return end
                        local a, b = climbRow(shifted(point, axis, -.15), 1), climbRow(shifted(point, axis, .55), 1)
                        local v = finisher.sweep(part, a, b, a, b)
                        if not (v and valid(v)) then return end
                        return v.y * .70 - v.z * .5 - .15, v.y * .70 + v.z * .5 - .15
                    end,
                    wound = finisher.penWound,
                    listen = function(npc)
                        if not (finisher.knifeWatch and finisher.knifeWatch:owns(npc,finisher.realTime())) then
                            npc:PCOKnifeWatchEnd()
                        end
                    end,
                    abdomen = function(p,npc,weapon) return p:PCOKnifeAbdomen(npc,weapon) end,
                    silence = function(p, npc, weapon, seconds)
                        return p:PCOKnifeContact(weapon, seconds, npc)
                    end,
                    heat = function(side)
                        local k = finisher.katana
                        local element = k and (k.side == side and k.element or k.otherElement) or climb.bladeElement
                        if element == 'thermal' then return 1 end
                        return finisher.heat and finisher.heat:heat(side) or 0
                    end,
                    burn = function(p, npc, heat) return p:PCOMantisLodgedBurn(npc, heat) end,
                    smoke = function(fx, point)
                        if not point then
                            if fx then fx:BreakLoop() end
                            return
                        end
                        if fx and (type(fx.IsValid) ~= 'function' or fx:IsValid()) then
                            fx:UpdateTransform(fxPose(point))
                            return fx
                        end
                        return smokeRes and Game.GetFxSystem():SpawnEffect(smokeRes, fxPose(point), false) or nil
                    end,
                    holdBlade = function(p, s, m, pt, ax, d) finisher.holdBlade(p, s, m, pt, ax, d) end,
                    hapticPulse = finisher.hapticPulse,
                    playSound = function(p, cue) if playSound then playSound(p, cue) end end,
                    bloodFx = function(pt, d, npc)
                        finisher.spray(npc, pt, d)
                    end,
                    onBloodGain = function(side, amount, nowT, npc)
                        if side == 1 or side == 2 then ordinaryState.lastFleshHit[side] = nowT or os.clock() end
                        finisher.stain(npc, side, amount, nowT or os.clock())
                    end,
                    penetrationHit = function(p, npc, pt, wep, heavy, scale)
                        if p and npc and wep and pt then
                            if wep == 'mantis' then
                                -- Lame Mantis : arme équipée, ou implant seul en mode hybride.
                                wep = nil
                                if not finisher.hybridActive then wep = climb.weapon end
                                return p:PCOKatanaPenetrationStrike(npc, climbRow(pt, 1), wep, heavy == true, scale or 1.0)
                            end
                            if type(p.PCOKatanaPenetrationStrike) == 'function' then
                                return p:PCOKatanaPenetrationStrike(npc, climbRow(pt, 1), wep, heavy == true, scale or 1.0)
                            elseif type(p.PCOKatanaPenetrationHit) == 'function' then
                                return p:PCOKatanaPenetrationHit(npc, climbRow(pt, 1), wep, heavy == true)
                            end
                        end
                        return 0
                    end,
                    wallBlocked = function(a, b)
                        local q = Game.GetSpatialQueriesSystem and Game.GetSpatialQueriesSystem()
                        return q ~= nil and climbRay(q, a, b) ~= nil
                    end,
                    impaleLiving = function(p, npc, enable, killToRagdoll)
                        if p and npc and type(p.PCOMantisImpaleLiving) == 'function' then
                            return p:PCOMantisImpaleLiving(npc, enable == true, killToRagdoll == true)
                        end
                        return false
                    end,
                    lodge = function(npc, active)
                        return type(npc.PCOMantisLodge) == 'function' and npc:PCOMantisLodge(active == true) == true
                    end,
                    killLodged = function(p, npc, cut, silent)
                        if silent then pcall(function() npc:PCOKnifeFinal() end) end
                        local ok, police = pcall(function() return npc:PCOMantisFinishPolice(p, cut == true, false) end)
                        if not (ok and police) then pcall(function() npc:PCOMantisKeepBody() end) end
                        -- Tue (si ce n'est pas déjà fait), libère l'IA et laisse tomber le corps tout de suite.
                        p:PCOMantisImpaleLiving(npc, false, true)
                        log(('event=katana_lodged_kill police=%s'):format(tostring(ok and police == true)))
                    end,
                    muteKatana = function(p, secs, side)
                        local k = finisher.katana
                        if k and (not side or k.side == side) then
                            if p then k:mute(p, secs) end
                        elseif side and not k and not finisher.hybridActive and finisher.impaleContacts then
                            -- Mantis équipées : le port se tait sur cette lame seulement (180 ms, renouvelés).
                            local mask = secs > 0 and side or 0
                            if finisher.katanaPen:isActive(3 - side) then mask = mask + 3 - side end
                            finisher.impaleContacts(mask)
                            finisher.impaleMask = mask
                        end
                    end,
                    impactHit = function(npc, info, nowT)
                        if npc and info then Impact.hit(npc, info, nowT) end
                    end,
                })
            end
            local okI, ImpaleMod = pcall(require, 'impale')
            if okI and type(ImpaleMod) == 'table' and type(ImpaleMod.new) == 'function' then
                local traceInfo = portNative('VRTraceInfo')
                local meleePreset = CName.new('Melee')
                local function flesh(trace)
                    return okS and SurfaceMod.classify(trace.material) == 'flesh'
                end
                finisher.impaleMod = ImpaleMod
                ImpaleMod.log = function(msg) log(msg) end
                finisher.impale = ImpaleMod.new({
                    playSound = function(p, cue) if playSound then playSound(p, cue) end end,
                    hapticPulse = finisher.hapticPulse,
                    holdBlade = function(p, s, m, pt, ax, d) finisher.holdBlade(p, s, m, pt, ax, d) end,
                    bloodFx = function(pt, d, npc)
                        finisher.spray(npc, pt, d)
                    end,
                    onBloodGain = function(side, amount, npc)
                        local okT, tNow = false, nil
                        if finisher.realTime then okT, tNow = pcall(finisher.realTime) end
                        local nowT = (okT and tNow) or os.clock()
                        if side == 1 or side == 2 then
                            ordinaryState.lastFleshHit[side] = nowT
                        end
                        finisher.stain(npc, side, amount, nowT)
                    end,
                    onImpaleStrike = function(_, npc, key, side, pt, ax, spd, reason, tNow)
                        if npc and pt then
                            -- À l'entrée d'un empalement vivant, plafonne sous Impact.STAGGER (4,4 m/s) afin
                            -- d'infliger une vraie réaction sur place SANS envoyer le PNJ en recul arrière hors lame.
                            local rawSpd = math.max(spd or 2.2, 2.2)
                            local strikeSpd = reason == 'entry' and math.min(rawSpd, 3.6) or rawSpd
                            pcall(Impact.hit, npc, {key=key, side=side, point=pt, speed=strikeSpd}, tNow or os.clock())
                        end
                    end,
                    onLivingReleased = function(key, side, tNow)
                        Impact.lockout(key, side, tNow or os.clock(), .35)
                    end,
                    findSkewer = function(previous, tip, axis, recentSevers, visibleTip)
                        if not (traceInfo and finisher.physxEnabled and finisher.physxCensusReady) then return end
                        local queries = Game.GetSpatialQueriesSystem()
                        if not queries then return end
                        local motion = subtract(tip, previous)
                        local start = dot(motion, motion) <= .36 and previous or shifted(tip, axis, -.14)
                        local endpoint = climbRow(shifted(tip, axis, .050), 1)
                        local function inspect(from, preset)
                            local hit, result = queries:SyncRaycastByQueryPreset(climbRow(from, 1), endpoint, preset, false, false)
                            if not (hit and result and finitePosition(result.position)) then return end
                            local info = traceInfo(result)
                            if not (finitePosition(info) and info.y >= 1 and info.y < 16777216
                                and info.z >= 0 and info.z <= 65535) then return end
                            local eligible = info.x == 12 or (info.x == 1 and flesh(result))
                            if not eligible and info.x == 1 then
                                for _, cut in ipairs(recentSevers) do
                                    local delta = subtract(result.position, cut.pos)
                                    if dot(delta, delta) <= .16^2 then eligible = true; break end
                                end
                            end
                            if eligible then
                                local beforeHit = shifted(result.position, axis, -.012)
                                if not climbRay(queries, from, beforeHit, nil, true) then
                                    return result.position, info.y, info.z
                                end
                            end
                        end
                        local point, proxy, body = inspect(start, meleePreset)
                        if point then return point, proxy, body end
                        if climb.bulletPreset and visibleTip then
                            return inspect(shifted(visibleTip, axis, -.04), climb.bulletPreset)
                        end
                    end,
                    physxImpale = function(...)
                        finisher.physxImpale = finisher.physxImpale or portNative('PCOMantisPhysXImpale')
                        if finisher.physxImpale then return finisher.physxImpale(...) end
                    end,
                    physxUnimpale = function(...)
                        finisher.physxUnimpale = finisher.physxUnimpale or portNative('PCOMantisPhysXUnimpale')
                        if finisher.physxUnimpale then return finisher.physxUnimpale(...) end
                    end,
                    physxImpaleCount = function(...)
                        finisher.physxImpaleCount = finisher.physxImpaleCount or portNative('PCOMantisPhysXImpaleCount')
                        if finisher.physxImpaleCount then return finisher.physxImpaleCount(...) end
                    end,
                })
            end
            local okP, ParryMod = pcall(require, 'parry')
            if okP and type(ParryMod) == 'table' and type(ParryMod.new) == 'function' then
                ParryMod.log = function(msg) log(msg) end
                finisher.parryMod = ParryMod
                finisher.parry = ParryMod.new({
                    hapticPulse = finisher.hapticPulse,
                    holdBlade = function(p, s, m, pt, ax, d) finisher.holdBlade(p, s, m, pt, ax, d) end,
                })
                finisher.parry:init()
            end
            local okB, BloodMod = pcall(require, 'blade_blood')
            if okB and type(BloodMod) == 'table' and type(BloodMod.new) == 'function' then
                BloodMod.log = function(msg) log(msg) end
                local okW,Wipe=pcall(require,'blade_wipe')
                finisher.blood = BloodMod.new({
                    wipe=okW and Wipe.new(portNative('VRBoneModelPos',VRBoneModelPos),
                        portNative('VRWorldToModel',VRWorldToModel),portNative('VRWorldDirToModel',VRWorldDirToModel)) or nil,
                    -- Sans entités de particules, conserver le nettoyage et les effets disponibles.
                    world = portNative('VRSpawnTemplate') and Game or nil,
                    playSound = function(p, cue) if playSound then playSound(p, cue) end end,
                    hapticPulse = finisher.hapticPulse,
                })
                finisher.blood:init()
            end
            local okHeat, HeatMod = pcall(require, 'blade_heat')
            if okHeat and type(HeatMod) == 'table' and type(HeatMod.new) == 'function' then
                HeatMod.log = function(msg) log(msg) end
                local refresh = portNative('VRComponentRefreshAppearance')
                local change = portNative('VRComponentChangeAppearance')
                -- Éviter la recharge asynchrone du mesh pendant le frottement hybride.
                finisher.poseRefresh,finisher.katanaLoad = refresh,change
                finisher.setBladeAppearance = function(component, name)
                    local wanted = CName.new(name)
                    if component.meshAppearance == wanted then return true end
                    if change and change(component, wanted, false) == true then return true end
                    if refresh then
                        component.meshAppearance = wanted
                        return refresh(component) == true
                    end
                end
                finisher.heat = HeatMod.new({
                    waterAt = function(player, tip)
                        if player and type(player.PCOMantisBladeInWater) == 'function' then
                            return player:PCOMantisBladeInWater(Vector4.new(tip.x, tip.y, tip.z, 1))
                        end
                    end,
                    playSound = function(p, cue) if playSound then playSound(p, cue) end end,
                    publishStrike = function(player, side, weapon, blade, heat)
                        if type(player.PCOMantisSetStrikeHeat) ~= 'function' then return false end
                        -- The geometry reader already returns a native Vector4 for each end of the blade.
                        local zero = not blade and Vector4.new(0, 0, 0, 1)
                        player:PCOMantisSetStrikeHeat(side, weapon, blade and blade.base or zero, blade and blade.tip or zero, heat)
                        return true
                    end,
                    appearance = function(component)
                        local ok, name = pcall(function() return component.meshAppearance end)
                        if ok and name then return NameToString and NameToString(name) or tostring(name) end
                    end,
                    changeAppearance = finisher.setBladeAppearance,
                    bladeReady = function(component)
                        local ok, ready = pcall(function()
                            return component:IsEnabled() and tonumber(component.chunkMask) ~= 0
                                and (not meshAttached or meshAttached(component))
                        end)
                        return ok and ready == true
                    end,
                    findBlades = function(player, weapon, side)
                        local found, seen = {}, {}
                        if not entityComponents then return found end
                        for _, owner in ipairs(visualOwners(player, weapon)) do
                            for _, mesh in ipairs(entityComponents(owner, meshComponentClass) or {}) do
                                local hash = meshHash(mesh)
                                if (hash == '12670533389191713348' or hash == '6428493069994195059')
                                    and edgeMeshes[hash] == side then
                                    local key = visualKey and tostring(visualKey(mesh)) or componentName(mesh)
                                    if not seen[key] then
                                        local ok, parent = pcall(function() return mesh:GetEntity() end)
                                        found[#found+1] = {component=mesh, key=key, asset=hash, owner=ok and parent or owner}
                                        seen[key] = true
                                    end
                                end
                            end
                        end
                        return found
                    end,
                    bloodLevel = function(side,wetOnly) return finisher.blood and finisher.blood:level(side,wetOnly) or 0 end,
                    setHybridStage = function(side, stage, heat, stained)
                        if finisher.hybrid then
                            finisher.hybrid.heatStages[side] = stage
                            finisher.hybrid.heatLevels[side] = heat
                            finisher.hybrid.stained[side] = stained
                        end
                    end,
                    findLight = function(player, weapon, side)
                        if not (entityComponents and lightComponentClass) then return end
                        for _, owner in ipairs(visualOwners(player, weapon)) do
                            for _, light in ipairs(entityComponents(owner, lightComponentClass) or {}) do
                                if edgeLights[componentName(light)] == side and light:IsEnabled() then return light end
                            end
                        end
                    end,
                    evaporateBlood = function(side, amt, dryOnly)
                        if finisher.blood then finisher.blood:evaporate(side, amt, dryOnly) end
                    end,
                })
                finisher.heat:init()
            end
            local okAD, AirDiveMod = pcall(require, 'air_dive')
            if okAD and type(AirDiveMod) == 'table' and type(AirDiveMod.new) == 'function' then
                AirDiveMod.log = function(msg) log(msg) end
                finisher.airDiveEnabled = true
                finisher.airDive = AirDiveMod.new({
                    handFree = function(side,hybrid,ground,btn)
                        if finisher.katana and finisher.katana.paired then return false,'two_hands' end
                        if shared(trackedSlots[side])<.5 then return false,'tracking' end
                        if not ground and shared(triggerSlots[side])>=.35 then return false,'index' end
                        if finisher.scannerGesture.wait then return false,'scanner' end
                        if ground and btn=='grip' then
                            local hp=finisher.headPosition and select(2,pcall(finisher.headPosition))
                            local rp=rawHandWorld and select(2,pcall(rawHandWorld,side-1))
                            if valid(hp) and valid(rp) then
                                local d=subtract(rp,hp)
                                if dot(d,d)<.28^2 then return false,'scanner' end
                            end
                        end
                        if hybrid and finisher.hybrid:_isHandClaimedByReload(side,shared) then
                            return false,'reload'
                        end
                        return true
                    end,
                    support = function(p) return climbGrounded(Game.GetSpatialQueriesSystem(),p) end,
                    recentTarget = function() return finisher.target end,
                    bodyRay = function(origin,aim)
                        local queries=Game.GetSpatialQueriesSystem()
                        if not (queries and TraceResult and QueryFilter and queries.SyncRaycastByQueryFilter) then return end
                        local from=Vector4.new(origin.x,origin.y,origin.z-.32,1)
                        local hit,result=queries:SyncRaycastByQueryFilter(from,
                            climbRow(shifted(from,aim,5.25),1),QueryFilter.ALL(),false,true)
                        return hit and result and TraceResult.GetHitEntity(result) or nil
                    end,
                    aimedActor = function(origin,aim,range)
                        local queries=Game.GetSpatialQueriesSystem()
                        if not (origin and aim and queries and TraceResult and finisher.meleePreset) then return end
                        local hit,result=queries:SyncRaycastByQueryPreset(climbRow(origin,1),
                            climbRow(shifted(origin,aim,range),1),finisher.meleePreset,false,false)
                        return hit and result and TraceResult.GetHitEntity(result) or nil
                    end,
                    pathClear = function(p,dir,travel,free)
                        return dashPathClear(p,dir,travel,free)
                    end,
                    approach = finisher.approach,
                    muteContacts = finisher.contacts,
                    playSound = function(p, cue) if playSound then playSound(p, cue) end end,
                    hapticPulse = finisher.hapticPulse,
                    strikePoint = strikePoint,
                    rayClear = function(a, b)
                        local q = Game and Game.GetSpatialQueriesSystem and Game.GetSpatialQueriesSystem()
                        return not (q and climbRay(q, a, b, nil, true))
                    end,
                    bloodFx = function(pt, d, npc)
                        finisher.spray(npc, pt, d)
                    end,
                    onBloodGain = function(side, amt, tNow, npc)
                        finisher.stain(npc, side, amt, tNow)
                    end,
                    onImpact = function(actor, key, pt, _, code, tNow)
                        if code == 1 and actor and not actor:IsDead() and not actor:IsBoss() and not actor:IsMaxTac() then
                            pcall(Impact.hit, actor, {key=key, side=finisher.katana and finisher.katana.side or 2, point=pt, speed=5.2}, tNow or os.clock())
                        end
                    end,
                })
            end
            finisher.createKatanaDrop()
            local okH, HybridMod = pcall(require, 'hybrid_visual')
            if okH and type(HybridMod) == 'table' then
                HybridMod.log = function(msg) log(msg) end
                if portNative('VRSpawnTemplate') and portNative('VRSpawnDelete')
                    and portNative('VRSpawnedEntity') then
                    finisher.katanaVisual={api=Game,world=HybridMod,ready=meshAttached,
                        components=portNative('VREntityComponents',VREntityComponents),
                        attach=portNative('VRAttachToSlot',VRAttachToSlot),
                        detach=portNative('VRDetachFromSlot',VRDetachFromSlot)}
                end
            end
            if finisher.hybridAvailable and okH and type(HybridMod) == 'table' and HybridMod.available
                and type(HybridMod.new) == 'function' then
                finisher.hybrid = HybridMod.new({
                    sensitivity = function(retract) return retract and finisher.closeSensitivity or finisher.openSensitivity end,
                    motion = portNative('PCOMantisHybridMotion'),
                    motionSettings = function(side)
                        if not finisher.dynamicBlades or finisher.bladeAmplitude==0 then return 0 end
                        return finisher.motionMode(side,true),finisher.bladeAmplitude*.01,finisher.bladeResponse*.01
                    end,
                    swordDash = function()
                        local k=finisher.katana
                        return k and not k.knife and not k.paired and finisher.chargedLeap and finisher.airDive
                            and finisher.airDive.grounded and shared(triggerSlots[k.side])>=.55
                    end,
                    filterFold = function(side,action,dt)
                        local dive=finisher.airDive
                        if dive and dive.filterFold and finisher.chargedLeap and (not finisher.katana or finisher.katana.knife) then
                            return dive:filterFold(side,action,dt)
                        end
                        return action
                    end,
                    dashProtected = function(side)
                        local dive=finisher.airDive
                        return perf.elapsed<(finisher.dodgeUntil or 0)
                            or climb.step and shared(grabSlots[side])>=.42
                            or climb.sample and climb.sample.holds[side]
                            or dive and (dive.airborne or dive:isActive() or dive:ownsGrip(side) or dive:ownsTrigger(side))
                    end,
                    shared = shared,
                    handMotion = handMotion,
                    rawHandWorld = rawHandWorld,
                    triggerSlots = triggerSlots,
                    grabSlots = grabSlots,
                    trackedSlots = trackedSlots,
                    weaponInLeftHand = finisher.weaponInLeftHand,
                    setTwoHandSuppress = finisher.setTwoHandSuppress and function(on) finisher.suppressTwoHand('hybrid',on==1) end,
                    setLeftTriggerBlock = portNative('SetVRLeftTriggerBlock', SetVRLeftTriggerBlock),
                    throwHeld = function()
                        local ok,held=pcall(finisher.throwHeld)
                        return ok and held
                    end,
                    componentKey = visualKey,
                    poseRefresh = finisher.poseRefresh,
                    poseGroups = portNative('PCOMantisHybridGroups'),
                    poseLoad = portNative('VRComponentChangeAppearance'),
                    posePlane = meshPlane,
                    poseCanReveal = meshCanReveal,
                    drawSounds = drawSounds, foldSounds = foldSounds,
                    armReady = meshReady,
                    armAttached = meshAttached,
                    armDissolve = function(mesh, hidden)
                        return dissolveMesh and dissolveMesh(mesh, hidden, 2) == true
                    end,
                    closedArmLayers = function(player, side)
                        local found = {}
                        if not entityComponents then return found end
                        for _, mesh in ipairs(entityComponents(player, meshComponentClass) or {}) do
                            local mask = mesh.chunkMask
                            if stowedMeshes[meshHash(mesh)] == side and mesh:IsEnabled() and tonumber(mask) ~= 0 then
                                local app = mesh.meshAppearance
                                local name = NameToString and NameToString(app) or tostring(app)
                                local key = visualKey and tostring(visualKey(mesh)) or componentName(mesh)
                                found[#found+1] = {component=mesh, key=key, mask=mask, appearance=name}
                            end
                        end
                        return found
                    end,
                    setArmMask = function(mesh, mask, expected)
                        local ok, applied = pcall(function()
                            if expected ~= nil and tonumber(mesh.chunkMask) ~= tonumber(expected) then return false end
                            local old=mesh.chunkMask
                            if tonumber(old)==tonumber(mask) then return true end
                            -- La restauration doit survivre au rechargement du composant.
                            -- Rendre son masque d'origine même si le proxy n'est pas encore revenu.
                            local restoring=expected==0 or expected==nil and mask==0
                            local ready=mesh:IsEnabled() and meshReady(mesh) and finisher.poseRefresh
                            if not ready and not restoring then return false end
                            mesh.chunkMask=mask
                            if tonumber(mesh.chunkMask)~=tonumber(mask) then return false end
                            if not ready then return restoring end
                            local refreshed,success=pcall(finisher.poseRefresh,mesh)
                            if refreshed and success then return true end
                            if restoring then return true end
                            mesh.chunkMask=old
                            return false
                        end)
                        return ok and applied
                    end,
                    physxHybridRig = finisher.physxHybridRig,
                    physxHybridPose = portNative('PCOMantisPhysXHybridPose'),
                    playSound = function(p, cue) if playSound then playSound(p, cue) end end,
                    hapticPulse = finisher.hapticPulse,
                })
            end
        end
        if CName then
            finisher.npcSlotNames = {
                CName.new('Head'), CName.new('Chest'), CName.new('Hips'),
                CName.new('LeftArm'), CName.new('RightArm'),
                CName.new('LeftForeArm'), CName.new('RightForeArm'),
                CName.new('LeftHand'), CName.new('RightHand'),
                CName.new('LegLeft'), CName.new('LegRight'),
            }
            finisher.npcBones = {
                {3, 2, .145}, {2, 1, .085}, {1, 1, .105, .08},
                {4, 6, .062}, {5, 7, .062}, {6, 8, .052}, {7, 9, .052},
                {3, 10, .105}, {3, 11, .105},
            }
        end
        if finisher.physxAvailable then
            local okPx, availPx = pcall(finisher.physxAvailable)
            finisher.physxReady = okPx and availPx == true
        end
        if not (finisher.sweep and finisher.approach and finisher.contacts and finisher.contactFrame
            and cyberwareFrame and TweakDBID and gamedataNewPerkType) then return end
        finisher.perk = gamedataNewPerkType.Reflexes_Right_Milestone_3
        finisher.psm = Game.GetAllBlackboardDefs().PlayerStateMachine
        finisher.eligible = NewObject('NewPerkFinisherCondition')
        finisher.hitShape = CName.new('HitRepresentation')
        finisher.chestSlot, finisher.meleePreset = CName.new('Chest'), CName.new('Melee')
        finisher.headSlot = CName.new('Head')
        finisher.enabled = finisher.combosAvailable
        finisher.resistance = finisher.combosAvailable
        finisher.combatIndicators = true
        -- Défauts orientés performances VR (DLSS stéréo / FrameGen) : pas de contour stéréo ni sang extra.
        -- Combo : monde au ralenti à 30 %, autres personnages gelés à 4 % (pourcentages réglables).
        finisher.comboSlow, finisher.comboFreeze = 30, 4
        -- Version publique sans combos : le module des combos est absent, la valeur par défaut reste lisible.
        finisher.hitsDefault = Combo and Combo.MIN_HITS or 6
        finisher.comboHits = finisher.hitsDefault
        finisher.outlineEnabled, finisher.extraBlood, finisher.wallStop = false, false, true
        finisher.dropKatana = true
        finisher.openSensitivity,finisher.closeSensitivity,finisher.chargedLeap=50,50,finisher.chargedLeapAvailable == true
        finisher.dynamicBlades,finisher.bladeAmplitude,finisher.bladeResponse=true,65,50
        finisher.climbSlideSpeed = 55
        finisher.climbBackflip = finisher.backflipAvailable
        finisher.parryEnabled, finisher.bulletDeflectEnabled = true, true
        finisher.bulletAimMode, finisher.bulletRequirePerk = 1, false
        finisher.markerName, finisher.hudLayer = CName.new('PCOMantisFinisher'), CName.new('inkHUDLayer')
        finisher.ink, finisher.project, finisher.anchor = portNative('VRInkLayer'), portNative('VRWorldMarkerScreenPoint'), portNative('VRWorldMarkerAnchor')
        finisher.reason, finisher.none = CName.new('pco_mantis_finisher'), CName.new('None')
        finisher.worldReason, finisher.playerReason = CName.new('pco_mantis_world'), CName.new('pco_mantis_player')
        finisher.stillReason = CName.new('pco_mantis_still')
        finisher.easeOut = CName.new('KereznikovDodgeEaseOut')
        finisher.impulseName = CName.new('impulse')
        finisher.zero, finisher.axisDefault = Vector4.new(0,0,0,0), Vector4.new(0,1,0,0)
        if FxResource then
            local ok, resource = pcall(function()
                local effect = FxResource.new()
                effect.effect = 'base\\fx\\weapons\\cyberware\\mantisblades\\blood\\w_matisblades_finisher_new_blod_01.effect'
                return effect
            end)
            if ok then finisher.contactFx = resource end
        end
        finisher.attack, finisher.nativeTag = TweakDBID.new('Attacks.Finisher_Fake_Attack'), CName.new('Finisher')
        finisher.stagger = TweakDBID.new('BaseStatusEffect.HitReactionStagger')
        finisher.block = TweakDBID.new('BaseStatusEffect.BlockFinisherStatusEffect')
        finisher.blockWorkspot = TweakDBID.new('BaseStatusEffect.BlockWorkspotFinisherStatusEffect')
        finisher.berserk = TweakDBID.new('BaseStatusEffect.AdvancedBerserkPlayerBuff')
        finisher.sounds = {CName.new('w_cyb_finisher_mantis01_hit_L'), CName.new('w_cyb_finisher_mantis01_hit_R'),
            CName.new('w_cyb_finisher_mantis01_hit_final')}
        if db then pcall(function()
            db:exec('CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value INTEGER NOT NULL)')
            for row in db:nrows("SELECT value FROM settings WHERE key = 'finisher_enabled'") do
                finisher.enabled = finisher.enabled and row.value == 1
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'combat_indicators'") do
                finisher.combatIndicators = row.value == 1
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'cue_color'") do
                if Cues.PRESETS[row.value] then finisher.cueColor = row.value end
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'cue_opacity'") do
                finisher.cueOpacity = math.max(30, math.min(100, row.value)) / 100
            end
            -- L'ancien gel strict (0,01 %) devient un gel des autres à 0 %, sauf réglage plus récent.
            for row in db:nrows("SELECT value FROM settings WHERE key = 'finisher_strict_freeze'") do
                if row.value == 1 then finisher.comboFreeze = 0 end
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'combo_freeze_percent'") do
                finisher.comboFreeze = math.max(0, math.min(20, row.value))
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'combo_slow_percent'") do
                finisher.comboSlow = math.max(10, math.min(100, row.value))
            end
            if finisher.combosAvailable then
                for row in db:nrows("SELECT value FROM settings WHERE key = 'combo_resistance'") do
                    finisher.resistance = row.value == 1
                end
            end
            for _,key in ipairs({'openSensitivity','closeSensitivity','bladeAmplitude','bladeResponse'}) do
                for row in db:nrows("SELECT value FROM settings WHERE key = '"..key.."'") do
                    finisher[key]=math.max(0,math.min(100,row.value))
                end
            end
            if finisher.chargedLeapAvailable then
                for row in db:nrows("SELECT value FROM settings WHERE key = 'chargedLeap'") do
                    finisher.chargedLeap=row.value==1
                end
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'dynamicBlades'") do
                finisher.dynamicBlades=row.value==1
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'combo_hits'") do
                finisher.comboHits = math.max(2, math.min(12, row.value))
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'finisher_outline'") do
                finisher.outlineEnabled = row.value == 1
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'finisher_extra_blood'") do
                finisher.extraBlood = row.value == 1
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'katana_drop'") do
                finisher.dropKatana = row.value == 1
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'mantis_wall_stop'") do
                finisher.wallStop = row.value == 1
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'mantis_physx_blades'") do
                finisher.physxEnabled = row.value == 1
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'climb_slide_speed'") do
                finisher.climbSlideSpeed = math.max(25, math.min(100, row.value))
            end
            if finisher.backflipAvailable then
                for row in db:nrows("SELECT value FROM settings WHERE key = 'climb_backflip'") do
                    finisher.climbBackflip = row.value == 1
                end
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'mantis_parry_enabled'") do
                finisher.parryEnabled = row.value == 1
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'mantis_bullet_deflect'") do
                finisher.bulletDeflectEnabled = row.value == 1
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'mantis_bullet_aim_mode'") do
                if row.value >= 1 and row.value <= 3 then finisher.bulletAimMode = row.value end
            end
            for row in db:nrows("SELECT value FROM settings WHERE key = 'mantis_bullet_require_perk'") do
                finisher.bulletRequirePerk = row.value == 1
            end
            if finisher.hybridAvailable then
                for row in db:nrows("SELECT value FROM settings WHERE key = 'mantis_hybrid_enabled'") do
                    finisher.hybridEnabled = row.value == 1
                end
            end
            -- Diagnostic (simulateur) : 1 clouage, 2 décapitation, 3 démembrement ; aucun réglage dans le panneau.
            finisher.force, finisher.guided = nil, false
            if finisher.combosAvailable then
                for row in db:nrows("SELECT value FROM settings WHERE key = 'finisher_force_combo'") do
                    finisher.force = ({'clouage', 'decapitation', 'demembrement'})[row.value]
                end
                -- Diagnostic : les anciens combos guidés par pictogrammes, à la place du combo libre.
                for row in db:nrows("SELECT value FROM settings WHERE key = 'finisher_guided_combo'") do
                    finisher.guided = row.value == 1
                end
            end
            if finisher.force then log('event=finisher_force_combo name=' .. finisher.force) end
            if finisher.guided then log('event=finisher_guided_combo') end
        end) end
        if finisher.physxEnable then
            pcall(finisher.physxEnable, finisher.physxReady and finisher.physxEnabled == true)
        end
        if finisher.physxAvailable then
            log(('event=physx_probe available=%s enabled=%s'):format(tostring(finisher.physxReady),
                tostring(finisher.physxReady and finisher.physxEnabled == true)))
        end
        finisher.ready = finisher.eligible ~= nil and finisher.psm ~= nil
        finisher.nsRegistered, finisher.nsRetryAt, finisher.ns, finisher.nsWidgets = false, nil, nil, nil
        finisher.msStatus, finisher.msPollAt, finisher.msSnap = nil, nil, nil
        if finisher.registerNativeSettings then finisher.registerNativeSettings() end
    end

    local function saveSetting(key, value)
        if db then pcall(function()
            db:exec(("INSERT OR REPLACE INTO settings VALUES ('%s', %d)"):format(key, value))
        end) end
    end

    function finisher.pushModSettings(player)
        local p = player or (Game and Game.GetPlayer and Game.GetPlayer())
        if not p or finisher.msStatus == 'absent' then return end
        local vals = {
            finisher.physxEnabled == true and 1 or 0,
            finisher.wallStop ~= false and 1 or 0,
            finisher.enabled == true and 1 or 0,
            math.max(0, math.min(20, math.floor(finisher.comboFreeze or 4))),
            finisher.outlineEnabled == true and 1 or 0,
            finisher.extraBlood == true and 1 or 0,
            finisher.cueColor or 1,
            math.max(30, math.min(100, math.floor((finisher.cueOpacity or 1) * 100 + .5))),
            math.max(25, math.min(100, math.floor((finisher.climbSlideSpeed or 55) + .5))),
            finisher.parryEnabled ~= false and 1 or 0,
            finisher.bulletDeflectEnabled ~= false and 1 or 0,
            math.max(1, math.min(3, math.floor(finisher.bulletAimMode or 1))),
            finisher.bulletRequirePerk == true and 1 or 0,
            finisher.hybrid and finisher.hybridEnabled ~= false and 1 or 0,
            finisher.climbBackflip ~= false and 1 or 0,
            math.max(10, math.min(100, math.floor(finisher.comboSlow or 30))),
            math.max(2, math.min(12, math.floor(finisher.comboHits or finisher.hitsDefault))),
            finisher.combatIndicators and 1 or 0,
            finisher.resistance and 1 or 0,
            finisher.openSensitivity,finisher.closeSensitivity,finisher.chargedLeap and 1 or 0,
            finisher.dynamicBlades and 1 or 0,finisher.bladeAmplitude,finisher.bladeResponse,
        }
        local ok = pcall(function() p:PCOMantisVRPushModSettings(vals) end)
        if ok then
            finisher.msSnap = table.concat(vals, ',')
        end
    end

    function finisher.applySetting(key, value, source)
        if not finisher.combosAvailable and (key == 'enabled' or key == 'comboSlow' or key == 'comboFreeze'
            or key == 'comboHits' or key == 'resistance' or key == 'outline' or key == 'extraBlood') then return end
        if key == 'chargedLeap' and not finisher.chargedLeapAvailable then return end
        local nsVal = value
        if key=='openSensitivity' or key=='closeSensitivity' or key=='chargedLeap'
            or key=='dynamicBlades' or key=='bladeAmplitude' or key=='bladeResponse' then
            local toggle=key=='chargedLeap' or key=='dynamicBlades'
            if not toggle then nsVal=math.max(0,math.min(100,math.floor(value))) end
            if finisher[key]==nsVal and source=='modsettings' then return end
            finisher[key]=nsVal
            saveSetting(key,toggle and (nsVal and 1 or 0) or nsVal)
        elseif key == 'indicators' then
            local on = value == true
            if on == finisher.combatIndicators and source == 'modsettings' then return end
            finisher.combatIndicators = on
            if not on then
                finisher.dropCombatCue()
                if finisher.outline then
                    pcall(highlight, finisher.target, finisher.outline, false)
                    finisher.outline = nil
                end
            end
            saveSetting('combat_indicators', on and 1 or 0)
            log('event=combat_indicators enabled=' .. tostring(on))
            nsVal = on
        elseif key == 'enabled' then
            local on = value == true
            if finisher.enabled == on and source == 'modsettings' then return end
            finisher.enabled = on
            if not on then finisher.stop('disabled') end
            saveSetting('finisher_enabled', on and 1 or 0)
            nsVal = on
        elseif key == 'wallStop' then
            local on = value == true
            if (finisher.wallStop ~= false) == on and source == 'modsettings' then return end
            finisher.wallStop = on
            saveSetting('mantis_wall_stop', on and 1 or 0)
            nsVal = on
        elseif key == 'physx' then
            local on = value == true
            if (finisher.physxEnabled == true) == on and source == 'modsettings' then return end
            finisher.physxEnabled = on
            if not on then finisher.physxCensusReady = false end
            saveSetting('mantis_physx_blades', on and 1 or 0)
            if finisher.physxEnable then pcall(finisher.physxEnable, on) end
            log('event=physx_toggle enabled=' .. tostring(on) .. (source and (' source=' .. source) or ''))
            nsVal = on
        elseif key == 'comboSlow' or key == 'comboFreeze' then
            local slow = key == 'comboSlow'
            local pct = math.floor(tonumber(value) or (slow and 30 or 4))
            pct = slow and math.max(10, math.min(100, pct)) or math.max(0, math.min(20, pct))
            if finisher[key] == pct and source == 'modsettings' then return end
            finisher[key] = pct
            saveSetting(slow and 'combo_slow_percent' or 'combo_freeze_percent', pct)
            nsVal = pct
        elseif key == 'resistance' then
            local on = value == true
            if on == finisher.resistance and source == 'modsettings' then return end
            finisher.resistance = on
            if not on then finisher.stopThrusts(Game.GetPlayer()) end
            saveSetting('combo_resistance', on and 1 or 0)
            nsVal = on
        elseif key == 'comboHits' then
            local hits = math.max(2, math.min(12, math.floor(tonumber(value) or finisher.hitsDefault)))
            if finisher.comboHits == hits and source == 'modsettings' then return end
            finisher.comboHits = hits
            saveSetting('combo_hits', hits)
            nsVal = hits
        elseif key == 'outline' then
            local on = value == true
            if (finisher.outlineEnabled == true) == on and source == 'modsettings' then return end
            finisher.outlineEnabled = on
            saveSetting('finisher_outline', on and 1 or 0)
            nsVal = on
        elseif key == 'extraBlood' then
            local on = value == true
            if (finisher.extraBlood == true) == on and source == 'modsettings' then return end
            finisher.extraBlood = on
            saveSetting('finisher_extra_blood', on and 1 or 0)
            nsVal = on
        elseif key == 'dropKatana' then
            finisher.dropKatana = value == true
            saveSetting('katana_drop', finisher.dropKatana and 1 or 0)
            nsVal = finisher.dropKatana
        elseif key == 'cueColor' then
            local idx = math.floor(tonumber(value) or 1)
            if not Cues.PRESETS[idx] then return end
            if (finisher.cueColor or 1) == idx and source == 'modsettings' then return end
            finisher.cueColor = idx
            saveSetting('cue_color', idx)
            nsVal = idx
        elseif key == 'cueOpacity' then
            local pct = math.max(30, math.min(100, math.floor(tonumber(value) or 100)))
            if math.floor((finisher.cueOpacity or 1) * 100 + .5) == pct and source == 'modsettings' then return end
            finisher.cueOpacity = pct / 100
            saveSetting('cue_opacity', pct)
            nsVal = pct
        elseif key == 'climbSlideSpeed' then
            local spd = math.max(25, math.min(100, math.floor(tonumber(value) or 55)))
            if (finisher.climbSlideSpeed or 55) == spd and source == 'modsettings' then return end
            finisher.climbSlideSpeed = spd
            saveSetting('climb_slide_speed', spd)
            nsVal = spd
        elseif key == 'climbBackflip' then
            if not finisher.backflipAvailable then return end
            local on = value == true
            if (finisher.climbBackflip ~= false) == on and source == 'modsettings' then return end
            finisher.climbBackflip = on
            saveSetting('climb_backflip', on and 1 or 0)
            log('event=climb_backflip_option enabled=' .. tostring(on) .. (source and (' source=' .. source) or ''))
            nsVal = on
        elseif key == 'parryEnabled' then
            local on = value == true
            if (finisher.parryEnabled ~= false) == on and source == 'modsettings' then return end
            finisher.parryEnabled = on
            if not on and finisher.parry then pcall(function() finisher.parry:clear(Game and Game.GetPlayer and Game.GetPlayer()) end) end
            saveSetting('mantis_parry_enabled', on and 1 or 0)
            nsVal = on
        elseif key == 'bulletDeflect' then
            local on = value == true
            if (finisher.bulletDeflectEnabled ~= false) == on and source == 'modsettings' then return end
            finisher.bulletDeflectEnabled = on
            saveSetting('mantis_bullet_deflect', on and 1 or 0)
            nsVal = on
        elseif key == 'bulletAimMode' then
            local idx = math.max(1, math.min(3, math.floor(tonumber(value) or 1)))
            if (finisher.bulletAimMode or 1) == idx and source == 'modsettings' then return end
            finisher.bulletAimMode = idx
            saveSetting('mantis_bullet_aim_mode', idx)
            nsVal = idx
        elseif key == 'bulletRequirePerk' then
            local on = value == true
            if (finisher.bulletRequirePerk == true) == on and source == 'modsettings' then return end
            finisher.bulletRequirePerk = on
            saveSetting('mantis_bullet_require_perk', on and 1 or 0)
            nsVal = on
        elseif key == 'hybridEnabled' then
            if not finisher.hybrid then return end
            local on = value == true
            if (finisher.hybridEnabled ~= false) == on and source == 'modsettings' then return end
            finisher.hybridEnabled = on
            if not on and finisher.hybrid then
                pcall(function() finisher.hybrid:clear(Game and Game.GetPlayer and Game.GetPlayer(), 'disabled') end)
            end
            saveSetting('mantis_hybrid_enabled', on and 1 or 0)
            nsVal = on
        else
            return
        end
        if source ~= 'native' and finisher.ns and finisher.ns.setOption and finisher.nsWidgets and finisher.nsWidgets[key] then
            finisher.nsSyncing = true
            pcall(finisher.ns.setOption, finisher.nsWidgets[key], nsVal)
            finisher.nsSyncing = false
        end
        if source ~= 'modsettings' then
            finisher.pushModSettings()
        end
    end

    local UI = require('settings_ui')
    function finisher.registerNativeSettings()
        if finisher.nsRegistered or type(GetMod) ~= 'function' then return false end
        local ok, ns = pcall(GetMod, 'nativeSettings')
        if not (ok and type(ns) == 'table' and ns.addTab and ns.addSwitch) then return false end
        local success, err = pcall(UI.register, finisher, ns)
        if success then
            log('event=native_settings registered=true tab=' .. UI.path .. ' language=' .. finisher.uiLang)
        else
            log('event=native_settings registered=false message=' .. tostring(err):gsub('[%c]', ' '))
        end
        return success
    end

    function finisher.refreshLanguage()
        UI.refresh(finisher)
    end

    function finisher.pollModSettings(player, now)
        if finisher.msStatus == 'absent' then return end
        if finisher.msPollAt and now - finisher.msPollAt < .35 then return end
        finisher.msPollAt = now
        local ok, vals = pcall(function() return player:PCOMantisVRModSettings() end)
        if not ok then
            finisher.msStatus = 'absent'
            return
        end
        if type(vals) ~= 'table' or #vals < 8 then return end
        local slideVal = vals[9] or 55
        local pEn = vals[10] ~= nil and vals[10] or 1
        local bEn = vals[11] ~= nil and vals[11] or 1
        local bAim = vals[12] ~= nil and vals[12] or 1
        local bPerk = vals[13] ~= nil and vals[13] or 0
        local hEn = vals[14] ~= nil and vals[14] or 1
        local flipEn = vals[15] ~= nil and vals[15] or 1
        local slowVal = vals[16] ~= nil and vals[16] or 30
        local hitsVal = vals[17] ~= nil and vals[17] or finisher.hitsDefault
        local sig = ('%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d'):format(
            vals[1], vals[2], vals[3], vals[4], vals[5], vals[6], vals[7], vals[8], slideVal, pEn, bEn, bAim, bPerk, hEn,
            flipEn, slowVal, hitsVal)
        sig = sig .. ',' .. (vals[18] or 1) .. ',' .. (vals[19] or 1)
        sig=sig..','..(vals[20] or 50)..','..(vals[21] or 50)..','..(vals[22] or 1)
        sig=sig..','..(vals[23] or 1)..','..(vals[24] or 65)..','..(vals[25] or 50)
        if finisher.msSnap == nil and sig == '1,1,1,4,0,0,1,100,55,1,1,1,0,1,1,30,' .. finisher.hitsDefault .. ',1,1,50,50,1,1,65,50' then
            finisher.msStatus = 'active'
            finisher.pushModSettings(player)
            if finisher.msSnap == nil then finisher.msSnap = sig end
            return
        end
        if sig == finisher.msSnap then return end
        finisher.msSnap = sig
        finisher.msStatus = 'active'
        -- Depuis le 18e champ, les options avancées appartiennent à CET et SQLite.
        -- Ne pas leur substituer les valeurs par défaut des anciennes propriétés REDscript.
        if vals[18] == nil then
            finisher.applySetting('wallStop', vals[2] ~= 0, 'modsettings')
            finisher.applySetting('comboFreeze', vals[4], 'modsettings')
            finisher.applySetting('outline', vals[5] ~= 0, 'modsettings')
            finisher.applySetting('extraBlood', vals[6] ~= 0, 'modsettings')
            finisher.applySetting('cueColor', vals[7], 'modsettings')
            finisher.applySetting('cueOpacity', vals[8], 'modsettings')
            if vals[12] ~= nil then finisher.applySetting('bulletAimMode', vals[12], 'modsettings') end
            if vals[13] ~= nil then finisher.applySetting('bulletRequirePerk', vals[13] ~= 0, 'modsettings') end
        end
        finisher.applySetting('physx', vals[1] ~= 0, 'modsettings')
        finisher.applySetting('enabled', vals[3] ~= 0, 'modsettings')
        if vals[9] ~= nil then finisher.applySetting('climbSlideSpeed', vals[9], 'modsettings') end
        if vals[10] ~= nil then finisher.applySetting('parryEnabled', vals[10] ~= 0, 'modsettings') end
        if vals[11] ~= nil then finisher.applySetting('bulletDeflect', vals[11] ~= 0, 'modsettings') end
        if vals[14] ~= nil then finisher.applySetting('hybridEnabled', vals[14] ~= 0, 'modsettings') end
        if vals[15] ~= nil then finisher.applySetting('climbBackflip', vals[15] ~= 0, 'modsettings') end
        if vals[16] ~= nil then finisher.applySetting('comboSlow', vals[16], 'modsettings') end
        if vals[17] ~= nil then finisher.applySetting('comboHits', vals[17], 'modsettings') end
        if vals[22]~=nil then
            finisher.applySetting('openSensitivity',vals[20],'modsettings')
            finisher.applySetting('closeSensitivity',vals[21],'modsettings')
            finisher.applySetting('chargedLeap',vals[22]~=0,'modsettings')
        end
        if #vals>=25 then
            finisher.applySetting('dynamicBlades',vals[23]~=0,'modsettings')
            finisher.applySetting('bladeAmplitude',vals[24],'modsettings')
            finisher.applySetting('bladeResponse',vals[25],'modsettings')
        end
        if vals[19] ~= nil then finisher.applySetting('resistance', vals[19] ~= 0, 'modsettings') end
        if vals[18] ~= nil then finisher.applySetting('indicators', vals[18] ~= 0, 'modsettings') end
        log('event=mod_settings_sync values=' .. sig)
    end

    function finisher.updateHeat(player, weapon, dt, active, scene, pendingReq, hybridBlades, hybridDeployed, hybridElement, now)
        if not finisher.heat then return end
        local leftSlide = climb.sample and climb.sample.holds[1] and climb.sample.holds[1].speed or 0
        local rightSlide = climb.sample and climb.sample.holds[2] and climb.sample.holds[2].speed or 0
        if hybridBlades and finisher.surface then
            leftSlide = math.max(leftSlide,finisher.surface:frictionSpeed(1, now) or 0)
            rightSlide = math.max(rightSlide,finisher.surface:frictionSpeed(2, now) or 0)
        end
        local sword = finisher.katana and not finisher.katana.knife and finisher.katana or nil
        local deployed
        if active then
            deployed = {
                not controlled or hands[1].progress >= .45,
                not controlled or hands[2].progress >= .45,
            }
        elseif hybridDeployed then
            deployed = hybridDeployed
        else
            deployed = {false, false}
        end
        pcall(function()
            local visible = (active or hybridBlades ~= nil) and not scene and not pendingReq
            local blades = hybridBlades
            if active and visible and cyberwareFrame and (leftSlide > 0 or rightSlide > 0
                or finisher.heat:heat(1) > 0 or finisher.heat:heat(2) > 0) then
                blades = geometry(cyberwareFrame)
            end
            finisher.heat:update({
                player = player,
                weapon = active and not scene and weapon or nil,
                blades = blades,
                deployed = deployed,
                -- Let the native animation attach the whole blade before changing its render material.
                materialReady = active and controlled and {
                    hands[1].goal == 1 and hands[1].progress == 1,
                    hands[2].goal == 1 and hands[2].progress == 1,
                } or nil,
                sliding = {leftSlide > 0, rightSlide > 0},
                slideSpeeds = {leftSlide, rightSlide},
                element = active and ((thermalBladeSeen or thermal and thermal.hot) and 'thermal'
                    or thermal and thermal.element or bladeDamageElement(weapon)) or hybridElement,
                dt = dt,
                visible = visible,
                katana = sword,
                canBurn = (active and controlled or sword~=nil) and not finisher.run,
            })
        end)
    end

    function finisher.drawSettings()
        if not (overlayOpen and finisher.ready and ImGui) then return end
        if finisher.physxAvailable and not finisher.physxReady then
            local okPx, availPx = pcall(finisher.physxAvailable)
            if okPx and availPx == true then
                finisher.physxReady = true
                if finisher.physxEnable then pcall(finisher.physxEnable, finisher.physxEnabled == true) end
            end
        end
        UI.draw(finisher)
    end
end)()

local function requestMantis(player, action, side, activeItem)
    local equipment, id = installedMantis(player)
    if not equipment then log('event=refused reason=no_mantis_equipped'); return false end
    local retract = action == 'retract'
    if retract then
        if not activeItem or tostring(activeItem) ~= id then return false end
    elseif activeItem then
        return false
    end
    local request = NewObject('EquipmentSystemWeaponManipulationRequest')
    request.owner = player
    request.requestType = retract and EquipmentManipulationAction.UnequipWeapon
        or EquipmentManipulationAction.RequestActiveMeleeware
    equipment:QueueRequest(request)
    pending = { item = id, action = action, side = side, seconds = 1.2 }
    log('event=request action=' .. action .. ' side=' .. handNames[side])
    return true
end

local function checkRequest(activeItem, dt)
    local active = activeItem and tostring(activeItem) == pending.item
    local confirmed = (pending.action == 'deploy' and active) or (pending.action == 'retract' and not active)
    pending.seconds = pending.seconds - dt
    if confirmed then
        log('event=confirmed action=' .. pending.action)
        if not controlled then
            for _, h in ipairs(hands) do
                if h.down then h.rearmWait = math.max(h.rearmWait or 0, .28) end
            end
        elseif hands[pending.side] and hands[pending.side].down then
            hands[pending.side].rearmWait = math.max(hands[pending.side].rearmWait or 0, .28)
        end
        if pending.action == 'retract' and controlled and meshReady then holsterHandoff = 1.0 end
        if not controlled then pulse(pending.side) end
        pending = nil
    elseif pending.seconds <= 0 then
        log('event=timeout action=' .. pending.action)
        local hybridRequest=pending.fromHybrid
        pending = nil
        if not hybridRequest then releaseAnimation() end
    end
end

local function gestureLog(side, stroke, event, reason)
    log(string.format('event=%s action=%s side=%s reason=%s travel_m=%.3f peak_mps=%.3f samples=%d',
        event, stroke.action, handNames[side], reason, stroke.bestTravel, stroke.bestPeak, stroke.samples))
end

local function gesture(side, dt, retract)
    local hand = hands[side]
    local trigger = shared(triggerSlots[side])
    if shared(trackedSlots[side]) < .5 then
        if hand.stroke then gestureLog(side, hand.stroke, 'gesture_cancelled', 'tracking') end
        hand.down, hand.blocked, hand.stroke, hand.rearmWait = true, true, nil, 0
        return
    end
    if trigger < .35 then
        if hand.stroke then gestureLog(side, hand.stroke, 'gesture_cancelled', 'released') end
        hand.down, hand.blocked, hand.stroke, hand.rearmWait = false, false, nil, 0
        return
    end
    local velocity = handMotion(side-1, false)
    local speed = finisher.flick.speed(valid(velocity) and velocity)
    -- Une nouvelle impulsion sur le même appui exige un temps de repos.
    if speed and speed < .25 then hand.rearmWait = math.max(0, (hand.rearmWait or 0) - dt) end
    if trigger >= .55 and not hand.blocked and not hand.stroke and (not hand.down or hand.rearmWait == 0) then
        hand.down = true
        hand.stroke = {action = retract and 'retract' or 'deploy', travel = 0, peak = 0,
            pause = 0, bestTravel = 0, bestPeak = 0, samples = 0}
    end
    local stroke = hand.stroke
    if not stroke then return end
    if (stroke.action == 'retract') ~= retract then
        gestureLog(side, stroke, 'gesture_cancelled', 'equipment_changed')
        hand.stroke, hand.rearmWait = nil, .18
        return
    end
    local sensitivity = retract and finisher.closeSensitivity or finisher.openSensitivity
    if finisher.flick.advance(stroke,velocity,speed,dt,sensitivity) then
        gestureLog(side, stroke, 'gesture_detected', 'threshold')
        hand.stroke,hand.rearmWait = nil,.28
        return stroke.action
    end
end

local function claimAnimation(active)
    controlled = true
    for _, hand in ipairs(hands) do
        hand.progress, hand.goal, hand.retractClip = active and 1 or 0, active and 1 or 0, false
        hand.closedGuard = not active
        hand.drawCue = nil
        hand.publishedProgress, hand.foldSoundPlayed = hand.progress, false
    end
end

local function setGoal(side, goal)
    local hand = hands[side]
    if hand.progress == 0 or hand.progress == 1 then hand.retractClip = goal == 0 end
    if goal == 0 then hand.drawCue = nil
    elseif hand.goal == 0 and hand.progress == 0 then hand.drawCue = 1 end
    if goal == 1 then hand.closedGuard = false end
    hand.goal = goal
end

local function playMantisSounds(player, sounds, event)
    for _, sound in ipairs(sounds) do
        if pcall(playSound, player, sound) then log(event) end
    end
end

function finisher.publishAnimation(dt, player)
    local l,r=hands[1],hands[2]
    finisher.motionCooldown=math.max(0,(finisher.motionCooldown or 0)-dt)
    if player and dt>0 and dt<=.12 and finisher.dynamicPose and finisher.dynamicBlades and finisher.ready
        and finisher.bladeAmplitude>0 and (l.progress==1 or r.progress==1
            or l.retractClip and l.progress>.72 or r.retractClip and r.progress>.72) then
        local ok,flags=pcall(finisher.dynamicPose,l.progress,l.retractClip,r.progress,r.retractClip,
            finisher.bladeAmplitude*.01,finisher.bladeResponse*.01,finisher.motionMode(1),finisher.motionMode(2))
        if ok and type(flags)=='number' and flags>=0 then
            if flags>=4 and not finisher.motionReported then
                finisher.motionReported=true
                log('event=blade_motion active=true amplitude='..finisher.bladeAmplitude..' response='..finisher.bladeResponse)
            end
            if flags%4~=0 and finisher.motionCooldown==0 and drawSounds and playSound
                and l.progress==l.goal and r.progress==r.goal then
                finisher.motionCooldown=1.1
                pcall(playSound,player,drawSounds[1][1])
            end
            return true
        end
        finisher.dynamicPose=nil
        log('event=blade_motion fallback=stock')
    end
    return setMantisPose(l.progress,l.retractClip,r.progress,r.retractClip)
end

local function driveAnimation(dt, player, scene)
    local cues = {}
    for side, hand in ipairs(hands) do
        local seconds = hand.retractClip and .32 or .28
        local prior = hand.progress
        hand.progress = clamp(hand.goal, prior-dt/seconds, prior+dt/seconds)
        while drawSounds and player and hand.drawCue and hand.progress > prior
            and hand.progress >= (hand.drawCue-1)/23 do
            local cue = hand.drawCue
            cues[cue] = true
            hand.drawCue = cue < #drawSounds and cue+1 or nil
        end
        if prior ~= hand.goal and hand.progress == hand.goal then
            log('event=animation_complete side=' .. handNames[side] .. ' extension=' .. hand.goal)
            pulse(side)
        end
    end
    local accepted = finisher.publishAnimation(scene and 0 or dt,player)
    if accepted then
        local folding = false
        for _, hand in ipairs(hands) do
            if hand.progress == 1 then
                hand.foldSoundPlayed = false
            elseif player and hand.progress < hand.publishedProgress and not hand.foldSoundPlayed then
                hand.foldSoundPlayed, folding = true, true
            end
            hand.publishedProgress = hand.progress
        end
        if player and drawSounds then
            for cue, sounds in ipairs(drawSounds) do
                if cues[cue] then playMantisSounds(player, sounds, 'event=draw_sound cue=' .. tostring(cue)) end
            end
        end
        if player and folding and foldSounds then playMantisSounds(player, foldSounds, 'event=fold_sound') end
    end
    return accepted
end

-- Scanner lames sorties : secours du geste du port (Grip gauche près de l'oreille gauche). Le port garde la priorité :
-- si l'état du contrôleur de vision ou du HUD change dans les 0,30 s, rien n'est rebasculé.
do
    local gesture = {held=false}
    finisher.scannerGesture=gesture

    local function signature(player)
        local okS, value = pcall(function() return player:PCOMantisScannerSignature() end)
        local okU, visible = pcall(function()
            local definitions, boards = Game.GetAllBlackboardDefs(), Game.GetBlackboardSystem()
            local board = boards and boards:Get(definitions.UI_Scanner)
            return board and board:GetBool(definitions.UI_Scanner.UIVisible) == true
        end)
        return (okS and tonumber(value) or -1)*2 + (okU and visible and 1 or 0)
    end

    local function nearLeftEar()
        if not (rawHandWorld and finisher.headPosition and finisher.headRotation) then return false end
        local okH, head = pcall(finisher.headPosition)
        local okQ, q = pcall(finisher.headRotation)
        local okP, hand = pcall(rawHandWorld, 0)
        if not (okH and okQ and okP and valid(head) and valid(hand) and q and type(q.r) == 'number') then return false end
        local i, j, k, r = q.i, q.j, q.k, q.r
        if i*i+j*j+k*k+r*r < .5 then return false end
        local right = {x=1-2*(j*j+k*k), y=2*(i*j+r*k), z=2*(i*k-r*j)}
        local forward = {x=2*(i*j-r*k), y=1-2*(i*i+k*k), z=2*(j*k+r*i)}
        local ear = shifted(shifted(head, right, -.085), forward, -.05)
        local offset = subtract(hand, ear)
        return dot(offset, offset) <= .18^2
    end

    function finisher.updateScannerGesture(player, dt, armed)
        local pressed = shared(grabSlots[1]) >= (gesture.held and .42 or .62)
        local rising = pressed and not gesture.held
        gesture.held = pressed
        if not armed or type(player.PCOMantisToggleScanner) ~= 'function' then
            gesture.wait = nil
            return
        end
        if gesture.wait then
            gesture.wait.time = gesture.wait.time - dt
            if gesture.wait.time > .001 then return end
            local before = gesture.wait.signature
            gesture.wait = nil
            if signature(player) ~= before then
                log('event=scanner_gesture handled=port')
                return
            end
            local ok, opening = pcall(function() return player:PCOMantisToggleScanner() end)
            log('event=scanner_gesture handled=mantis result=' .. (not ok and 'failed' or opening and 'open' or 'close'))
            if ok then pulse(1) end
            return
        end
        if rising and nearLeftEar() then gesture.wait = {time=.30, signature=signature(player)} end
    end

    -- Priorité au tangage du repère VR commun aux deux yeux. La caméra FPP seule peut être
    -- ignorée par le port. view_turn_deg mesure l'écart maximal de la vue, pas le cumul du tour.
    local director = finisher.backflipAvailable and require('backflip_camera')
    local spin = {active=false, t=0}
    finisher.backflipSpin = spin

    local function qmul(a, b)
        return {
            i = a.r*b.i + a.i*b.r + a.j*b.k - a.k*b.j,
            j = a.r*b.j - a.i*b.k + a.j*b.r + a.k*b.i,
            k = a.r*b.k + a.i*b.j - a.j*b.i + a.k*b.r,
            r = a.r*b.r - a.i*b.i - a.j*b.j - a.k*b.k,
        }
    end

    local function readQuat(q)
        local ok, v = pcall(function() return {i=q.i, j=q.j, k=q.k, r=q.r} end)
        if ok and type(v.i) == 'number' and type(v.j) == 'number' and type(v.k) == 'number'
            and type(v.r) == 'number' and v.i*v.i+v.j*v.j+v.k*v.k+v.r*v.r > .5 then
            return v
        end
    end

    local function sameRotation(a, b)
        return a ~= nil and b ~= nil and math.abs(a.i*b.i + a.j*b.j + a.k*b.k + a.r*b.r) > .99999
    end

    local function viewForward()
        if not finisher.headRotation then return nil end
        local ok, q = pcall(finisher.headRotation)
        if not (ok and q and type(q.r) == 'number') then return nil end
        local i, j, k, r = q.i, q.j, q.k, q.r
        return {x=2*(i*j-r*k), y=1-2*(i*i+k*k), z=2*(j*k+r*i)}
    end

    local function writeCamera(q)
        return pcall(function() spin.cam:SetLocalOrientation(Quaternion.new(q.i, q.j, q.k, q.r)) end)
    end

    local function finishSpin(reason)
        if not spin.active then return end
        if spin.bridge then
            pcall(spin.bridge, 0)
        elseif spin.external then
            spin.external:close()
        elseif spin.cam and spin.base then
            writeCamera(spin.base)
        end
        local observed = not spin.measured and 'unmeasured' or spin.viewTurn >= 150 and 'inverted' or 'partial'
        local route = spin.bridge and 'vr' or spin.external and 'director' or 'fpp'
        local function degrees(track)
            if not track or (track.samples or 0)<2 then return 'n/a' end
            return ('%.0f'):format(math.deg(track.measured))
        end
        log(string.format('event=climb_backflip_spin end=%s turned_deg=%.0f view_turn_deg=%.0f rebased=%d route=%s view=%s director_signed_deg=%s component_signed_deg=%s local_signed_deg=%s',
            reason, math.deg(spin.angle), spin.viewTurn, spin.rebased, route, observed,
            degrees(spin.external), degrees(spin.external and spin.external.component),
            degrees(spin.external and spin.external.localView)))
        spin.bridge, spin.external = nil, nil
        spin.active, spin.cam, spin.base, spin.written = false, nil, nil, nil
    end

    function finisher.startBackflipSpin(player, duration)
        finishSpin('restart')
        local bridge = portNative('SetBPVRBackflipPitch')
        if bridge then
            local ok, accepted = pcall(bridge, 0)
            if ok and accepted == true then spin.bridge = bridge end
        end
        if not spin.bridge and director then
            local ok, route, reason = pcall(director.new,player,shared,finisher.headPosition,finisher.headRotation)
            if ok and reason then
                log('event=climb_backflip_spin ready=false reason='..reason)
                return false
            end
            if ok then spin.external = route
            else log('event=climb_backflip_camera setup_error='..tostring(route)) end
        end
        local okC, cam = pcall(function() return not spin.bridge and not spin.external and player:GetFPPCameraComponent() end)
        local okB, base = false, nil
        if okC and cam then okB, base = pcall(function() return readQuat(cam:GetLocalOrientation()) end) end
        if not spin.bridge and not spin.external and not (okB and base and Quaternion and type(Quaternion.new) == 'function') then
            log('event=climb_backflip_spin ready=false')
            return false
        end
        spin.active, spin.cam, spin.base, spin.written = true, cam, base, base
        spin.t, spin.angle, spin.rebased = 0, 0, 0
        spin.duration = math.max(.60, math.min(1.0, duration or .84))
        spin.viewStart, spin.viewTurn, spin.measured = viewForward(), 0, false
        log(string.format('event=climb_backflip_spin ready=true duration_s=%.2f', spin.duration))
        return true
    end

    function finisher.updateBackflipSpin(dt, cancel)
        if not spin.active then return end
        if cancel then finishSpin(cancel); return end
        if not spin.bridge and not spin.external then
            local okR, current = pcall(function() return readQuat(spin.cam:GetLocalOrientation()) end)
            if okR and current and not sameRotation(current, spin.written) then
                spin.base, spin.rebased = current, spin.rebased + 1
            end
        end
        spin.t = spin.t + math.max(0, dt or 0)
        local u = math.min(1, spin.t/spin.duration)
        if u >= 1 then
            if spin.external then pcall(spin.external.sample, spin.external) end
            finishSpin('done')
            return
        end
        spin.angle = 2*math.pi*u*u*(3-2*u)
        if spin.external then
            local ok, accepted, angle = pcall(spin.external.step,spin.external,dt,spin.duration)
            if not ok or not accepted then
                if not ok then log('event=climb_backflip_camera step_error='..tostring(accepted)) end
                finishSpin(spin.external.stalled and 'director_stalled' or 'director_failed')
                return
            end
            spin.angle = angle
        elseif spin.bridge then
            local ok, accepted = pcall(spin.bridge, spin.angle)
            if not ok or not accepted then finishSpin('write_failed'); return end
        else
            local half = spin.angle/2
            local q = qmul(spin.base, {i=math.sin(half), j=0, k=0, r=math.cos(half)})
            if not writeCamera(q) then finishSpin('write_failed'); return end
            spin.written = q
        end
        local forward = viewForward()
        if forward and spin.viewStart then
            local c = math.max(-1, math.min(1, dot(forward, spin.viewStart)))
            spin.measured = true
            spin.viewTurn = math.max(spin.viewTurn, math.deg(math.acos(c)))
        end
    end
end

local function update(dt)
    local player = Game.GetPlayer()
    if not player then
        finisher.clearKatana(nil,'player_lost')
        if finisher.updateBackflipSpin then finisher.updateBackflipSpin(0,'player_lost') end
        if finisher.wounds then finisher.wounds.clear() end
        perf.playing, perf.weapon, perf.combat = false, 'unarmed', -1
        finisher.dropCombatCue()
        pending, playerId = nil, nil
        releaseAnimation()
        resetInput()
        if finisher.syncPhysX then finisher.syncPhysX(nil, false, false, false, false) end
        return
    end
    local currentPlayer = player:GetEntityID().hash
    if playerId ~= currentPlayer then
        finisher.clearKatana(nil,'player_changed')
        if finisher.updateBackflipSpin then finisher.updateBackflipSpin(0,'player_changed') end
        if finisher.wounds then finisher.wounds.clear() end
        playerId, pending = currentPlayer, nil
        finisher.dropCombatCue()
        stowedLook, stowedProfile, avatarBody = {}, {}, nil
        if finisher.heat then pcall(function() finisher.heat:clear() end) end
        releaseAnimation()
        resetInput()
        rememberStowedLook(player)
    end
    local weapon = readActiveWeapon(player)
    local item = weapon and weapon:GetItemID()
    local active = isMantis(item)
    local fistsSelected = item ~= nil and WeaponObject.IsOfType(item, gamedataItemType.Wea_Fists)
    perf.weapon = active and 'mantis' or item and 'other' or 'unarmed'
    climb.weapon = active and weapon or nil
    local scene = sceneOwnsBody and sceneOwnsBody()
    if controlled and (active or pending) then
        for key, sleeve in pairs(retiredSleeves) do
            if hands[sleeve.side].goal == 1 then
                local ok, restored = pcall(restoreOpeningSleeve, sleeve)
                if not ok or restored then retiredSleeves[key] = nil end
            end
        end
    end
    if not active and not pending and not holsterHandoff then
        if idleSleeves and not scene and (not item or fistsSelected) then
            local ok, kept = pcall(updateEdges, player, nil, dt, true)
            if not ok or not kept or not idleSleeves then releaseEdges(true) end
        else
            releaseEdges(idleSleeves)
        end
    elseif active and scene and (edgeWeapon == tostring(weapon:GetEntityID().hash) or next(retiredSleeves)) then
        releaseEdges(true)
    end
    if not active or scene then releaseThermal(active and scene) end
    local allowed, blocker = gameplayAllowed()
    local scanning = blocker == 'scanner'
    if finisher.updateBackflipSpin then
        finisher.updateBackflipSpin(math.min(dt, .12), scene and 'scene' or not allowed and (blocker or 'menu')
            or dt > (finisher.run and .35 or .12) and 'update_gap' or nil)
    end
    perf.playing = allowed and not scene
    if scene or not allowed and not overlayOpen then finisher.dropCombatCue() end
    if perf.playing and perf.elapsed >= perf.nextCombatPoll then
        perf.nextCombatPoll = perf.elapsed + .25
        local ok, state = pcall(function()
            local bb = player:GetPlayerStateMachineBlackboard()
            return bb and bb:GetInt(Game.GetAllBlackboardDefs().PlayerStateMachine.Combat)
        end)
        perf.combat = ok and tonumber(state) or -1
    end
    if finisher.updateScannerGesture then
        finisher.updateScannerGesture(player, math.min(dt, .12), (allowed or scanning) and not scene
            and (active or finisher.hybrid ~= nil and finisher.hybrid:isActive()))
    end
    local maxDt = finisher.run and .35 or .12
    if finisher.noteGrips and allowed and not scene then pcall(finisher.noteGrips,player) end
    local katana=finisher.ready and allowed and dt<=maxDt and not scene and not pending and finisher.Katana.equipped(item)
    if katana=='knife' and finisher.knifeThrown(player) then katana=false end
    -- L'image de la reprise saute le suivi ordinaire : le katana est déjà rendu à la main.
    finisher.pickedKatana=false
    if finisher.katanaAway and finisher.trackKatana(player,weapon,katana,allowed and not scene) then
        katana,finisher.pickedKatana=false,finisher.katana~=nil
    end
    -- Plus d'arme lâchée, plus de main au repos, quelle que soit la raison.
    if not finisher.katanaAway and finisher.openHand then finisher.openHand(0,0) end
    if finisher.plantedKatana then finisher.trackPlanted(player,weapon,allowed and not scene and dt<=maxDt) end
    if finisher.reseat and not finisher.pickedKatana then
        local s=finisher.reseat
        if not katana or not weapon or finisher.itemKey(weapon)~=s.item or finisher.katana and finisher.katana.turnAt then
            finisher.reseat=nil
        else
            local phase=finisher.katanaDrop:reseat(weapon,finisher.palm(s.side),s,finisher.realTime())
            if phase=='end' then finisher.reseat=nil end
            if phase=='wait' then
                -- Une reprise directe a déjà son instance et sa prise. Attendre la seconde
                -- mesure stable sans effacer cette prise ni remettre l'arme à l'autre main.
                local held=finisher.katana
                finisher.pickedKatana=held and held.id==tostring(weapon:GetEntityID().hash) or false
                if finisher.pickedKatana and finisher.carrySide and held.side~=finisher.nativeHand() then
                    finisher.carrySide(held.side-1,.20)
                end
                katana=false
            end
        end
    end
    if not katana and finisher.katana and not finisher.pickedKatana then finisher.clearKatana(player,'context') end
    if not allowed or dt > maxDt then
        if finisher.airDive then finisher.airDive.charge,finisher.airDive.seeking=nil,nil end
        local holdWall = scanning and climb.player ~= nil and controlled and active and not pending and not scene
            and dt <= .10 and climb.step and wallFrame
        resetInput(allowed and 'update_gap' or scanning and 'scanner' or 'context', scanning, holdWall)
        if scanning then
            -- Scanner ouvert : les lames restent sorties, seuls les gestes et contacts sont suspendus.
            -- Une lame plantée dans un mur garde V accroché : la grimpe continue sous le scanner.
            if holdWall then stepClimb(player, dt) end
            if finisher.parry then pcall(function() finisher.parry:clear(player) end) end
            if finisher.surface then pcall(function() finisher.surface:clearHands() end) end
            if finisher.hybrid and finisher.hybrid:isActive() and not active and not fistsSelected then
                local okNowS, nowS = false, nil
                if finisher.realTime then okNowS, nowS = pcall(finisher.realTime) end
                pcall(function()
                    finisher.hybrid:update(player, math.min(dt, .12), (okNowS and nowS) or os.clock(),
                        finisher.hybridEnabled ~= false, installedMantis(player) ~= nil, scene, true, not item)
                end)
            end
        end
        if controlled then
            if active or pending then driveAnimation(0) else releaseAnimation() end
        end
        if finisher.syncPhysX then finisher.syncPhysX(player, false, false, scene, pending ~= nil) end
        return
    end
    dt = math.min(dt, .12)
    if pending then
        local carried=pending.fromHybrid
        local confirmed=carried and active and tostring(item)==pending.item
        checkRequest(item, dt)
        if confirmed and setMantisPose and finisher.hybrid and finisher.hybrid.goal==1
            and (finisher.hybrid:isOpen() or finisher.hybrid:recovering()) then
            if climb.sample and climb.sample.holds[carried] then
                climb.nativeBridge={side=carried,left=.8}
                log('event=climb_native_carry side='..handNames[carried])
            end
            climb.hybridSide,climb.carrySide,climb.carryLeft=nil,nil,nil
            claimAnimation(false)
            local open=hands[carried]
            open.progress,open.publishedProgress,open.goal,open.closedGuard=1,1,1,false
            setGoal(3-carried,1)
            log('event=hybrid_native_pair side='..handNames[carried])
        end
    end
    if finisher.observeAirDive then finisher.observeAirDive(player, scene) end
    if finisher.followBodies then finisher.followBodies() end
    if not active and not pending and controlled then
        releaseAnimation(false, holsterHandoff ~= nil, climb.beginCarry(scene))
    end
    local otherWeapon = item and not active and not fistsSelected
    if holsterHandoff and not active then
        holsterHandoff = holsterHandoff - dt
        if otherWeapon or scene or not setMantisPose then
            holsterHandoff = nil
            releaseEdges()
            if setMantisPose then pcall(setMantisPose, -1, false, -1, false) end
        else
            local held = setMantisPose(0, true, 0, true)
            local ok, nativeSleeves = pcall(updateEdges, player, nil, dt, true)
            if not ok or not held or nativeSleeves and holsterHandoff <= .52 or holsterHandoff <= 0 then
                log('event=stowed_arm_handoff result=' .. (nativeSleeves == true and 'native_ready'
                    or ok and 'timeout' or 'unavailable'))
                holsterHandoff = nil
                if ok and nativeSleeves and idleSleeves then
                    log('event=stowed_arm_retained unarmed=true')
                else
                    releaseEdges(false, ok and nativeSleeves)
                end
                pcall(setMantisPose, -1, false, -1, false)
            end
        end
    end
    -- Le rangement de l'autre main n'est pas une commande de repli.
    local carryHybrid = not item and not controlled and not scene and (not pending or pending.fromHybrid)
        and finisher.hybridEnabled~=false and finisher.hybrid and finisher.hybrid:isActive()
    if otherWeapon or carryHybrid then
        -- Transition fluide : si la lame du bras libre était déjà déployée en mode Mantis natif, la garde sortie.
        if finisher.hybrid and finisher.hybridEnabled ~= false and not finisher.hybrid:isActive()
            and (finisher.lastNativeOpen or climb.carrySide) and not scene then
            local wantSide = (finisher.weaponInLeftHand and select(2, pcall(finisher.weaponInLeftHand)) == true) and 2 or 1
            if (finisher.lastNativeOpen and finisher.lastNativeOpen[wantSide]) or (climb.carrySide==wantSide and (climb.carryLeft or 0)>0) then
                local okNowH, nowH = false, nil
                if finisher.realTime then okNowH, nowH = pcall(finisher.realTime) end
                finisher.hybrid:handoffFromNative(wantSide, player, (okNowH and nowH) or os.clock())
            end
        end
        finisher.lastNativeOpen = nil
        if not carryHybrid and not katana then resetInput('other_weapon', true, true) end
        local hBlades, hDeployed, hSide, hOpen, hElem, now
        if finisher.hybrid and finisher.hybridEnabled ~= false then
            local hasMantis = installedMantis(player) ~= nil
            local okNow
            if finisher.realTime then okNow, now = pcall(finisher.realTime) end
            now = (okNow and now) or os.clock()
            local okH, b, dep, hs, ho, hel = pcall(function()
                return finisher.hybrid:update(player, dt, now, true, hasMantis, scene, false, carryHybrid or false)
            end)
            if okH then
                hBlades, hDeployed, hSide, hOpen, hElem = b, dep, hs, ho, hel
                finisher.hybridFault=nil
            elseif finisher.hybridFault~=tostring(b) then
                finisher.hybridFault=tostring(b)
                log('event=hybrid_update_failed message='..tostring(b))
                pcall(finisher.hybrid.clear,finisher.hybrid,player,'update_failed')
            end
        end
        climb.updateHybrid(player, dt, scene, hSide, hBlades and hSide and hBlades[hSide], hOpen == true,
            hSide and finisher.hybrid:recovering())
        if katana then
            perf.weapon='katana'
            local ok,err=pcall(finisher.updateKatana,player,weapon,dt,
                hOpen and hSide and hBlades and hBlades[hSide],hSide,hElem)
            if not ok then
                finisher.clearKatana(player,'fault')
                finisher.syncPhysX(player,false,false,false,false)
                if finisher.katanaError~=tostring(err) then log('event=katana_error message='..tostring(err)) end
                finisher.katanaError=tostring(err)
            else finisher.katanaError=nil end
            return
        end
        if finisher.bodyLean and finisher.gunFreeHand then
            local ok=pcall(finisher.gunFreeHand,player,otherWeapon and not scene and not pending and not hOpen)
            if not ok then finisher.bodyLean:freeRelease('unavailable') end
        end
        if not hOpen and finisher.stopThrusts then finisher.stopThrusts(player) end
        if carryHybrid and hSide and not pending and setMantisPose then
            local free=3-hSide
            if not hOpen or finisher.hybrid.goal~=1 or (finisher.airDive and finisher.airDive:isActive()) then
                hands[free].stroke=nil
                hands[free].blocked=shared(triggerSlots[free])>=.35
            elseif gesture(free,dt,false)=='deploy' and requestMantis(player,'deploy',free,nil) then
                pending.fromHybrid=hSide
            end
        end
        if hOpen and hBlades and hSide then
            if finisher.syncPhysX then finisher.syncPhysX(player, true, false, scene, false, hSide) end
            if finisher.updateHybrid then pcall(finisher.updateHybrid, player, hBlades, hDeployed, hElem, now) end
            if finisher.updateHeat then finisher.updateHeat(player, nil, dt, false, scene, false, hBlades, hDeployed, hElem, now) end
        else
            if finisher.prepareAirDive then finisher.prepareAirDive(player, false) end
            if finisher.parry then pcall(function() finisher.parry:clear(player) end) end
            if finisher.surface then pcall(function() finisher.surface:clearHands() end) end
            if finisher.syncPhysX then finisher.syncPhysX(player, true, false, scene, false, nil) end
            if finisher.updateHeat then finisher.updateHeat(player, nil, dt, false, scene, false) end
        end
        return
    end
    if finisher.hybrid and finisher.hybrid:isActive() then
        pcall(function() finisher.hybrid:clear(player, active and 'native_mantis' or 'unarmed') end)
    end
    if finisher.bodyLean then finisher.bodyLean:freeRelease('no_weapon') end
    if finisher.hybrid and active and controlled then
        finisher.lastNativeOpen = {
            (hands[1].progress or 0) >= .75 or hands[1].goal == 1,
            (hands[2].progress or 0) >= .75 or hands[2].goal == 1,
        }
    else
        if (climb.carryLeft or 0)<=0 then finisher.lastNativeOpen = nil end
    end
    if setMantisPose and active and not controlled then claimAnimation(true) end

    local pairedTriggers = shared(triggerSlots[1]) >= .55 and shared(triggerSlots[2]) >= .55
    if controlled and pairedTriggers and not finisher.diveActive then
        if pending and pending.action == 'deploy' then
            pairedAction = 'deploy'
        elseif pairedAction == 'retract' and hands[1].goal == 0 and hands[2].goal == 0 then
            pairedAction = nil
        elseif pairedAction == 'deploy' and hands[1].goal == 1 and hands[2].goal == 1 then
            pairedAction = nil
        end
        pairedAction = pairedAction or ((hands[1].goal == 1 or hands[2].goal == 1) and 'retract' or 'deploy')
    else
        pairedAction = nil
    end
    for side, hand in ipairs(hands) do
        local retract = controlled and hand.goal == 1 or not controlled and active
        local sample = climb.sample
        local hold = sample and sample.holds[side]
        -- Suspendu, V est aussi déclaré en l'air. L'autre lame peut se replier
        -- tant que la prise opposée tient et que le franchissement n'a pas démarré.
        local freeAtWall = sample and not sample.mounting and not hold and sample.holds[3-side]
        local wasGripping = freeAtWall and sample.hands[side] and sample.hands[side].grabbed
        local reservingSlide = climb.step and controlled and active and retract and not scene
            and (hold or shared(grabSlots[side]) >= (freeAtWall and not wasGripping and .62 or .42))
        local action
        local dive=finisher.airDive
        local dashProtectsBlade=finisher.diveActive or (retract and perf.elapsed<(finisher.dodgeUntil or 0))
            or (dive and (dive:ownsGrip(side) or retract and (dive:ownsTrigger(side) or dive.airborne and not freeAtWall)))
        if fistsSelected or dashProtectsBlade or reservingSlide or finisher.run then
            -- Attendre le relâchement après une glisse, un dash ou un coup de poing.
            local down = shared(triggerSlots[side]) >= .35
            hand.down, hand.blocked, hand.stroke = down, (fistsSelected or dashProtectsBlade or hold ~= nil) and down, nil
        else
            action = gesture(side, dt, retract)
        end
        if dive and dive.filterFold then
            if retract and not (fistsSelected or dashProtectsBlade or reservingSlide or finisher.run)
                and finisher.chargedLeap then
                action=dive:filterFold(side,action,dt)
            else
                dive.deferredFold[side]=nil
            end
        end
        if action and not (action == 'deploy' and pairedAction == 'retract')
            and (not pending or controlled and pending.action == 'deploy') then
            if setMantisPose then
                if not controlled then
                    -- Arm the two closed poses before the game's shared equipment request reveals the rig.
                    holsterHandoff = nil
                    idleSleeves = false
                    claimAnimation(false)
                    if pairedTriggers then pairedAction = 'deploy' end
                    setGoal(side, 1)
                    rememberStowedLook(player)
                    if entityComponents then pcall(updateEdges, player, nil, 0) end
                    if not driveAnimation(0) then
                        releaseAnimation()
                        setMantisPose = nil
                    end
                    if not requestMantis(player, 'deploy', side, item) then releaseAnimation() end
                end
                if controlled then
                    setGoal(side, action == 'deploy' and 1 or 0)
                    log('event=gesture action=' .. action .. ' side=' .. handNames[side])
                end
            else
                requestMantis(player, action, side, item)
            end
        end
    end

    if climb.step and wallFrame and controlled and active and not pending and not scene and dt <= .10
        and not finisher.run and not (finisher.airDive and finisher.airDive:isActive()) then
        stepClimb(player, dt)
    elseif not climb.step and wallFrame and active and not pending then
        local ok, failure = pcall(sampleWall, dt)
        if not ok then
            wallFrame, wallSample = nil, nil
            log('event=wall_probe_unavailable message=' .. tostring(failure):gsub('[%c]', ' '))
        end
    elseif not active and (climb.carryLeft or 0) > 0 and climb.updateHybrid(player, dt, scene, nil, nil, false) then
        -- Entre deux armes : la prise du bras libre tient le temps que l'arme arrive.
        wallSample = nil
    else
        stopClimb()
        wallSample = nil
    end

    -- La grimpe traite d'abord le grip de cette image. Une prise réelle
    -- doit bloquer un départ, y compris au premier appui en plein vol.
    if finisher.prepareAirDive then
        finisher.prepareAirDive(player, finisher.ready and controlled and active and not scene and not pending
            and not finisher.run and not finisher.cleanup)
    end
    if finisher.syncPhysX then finisher.syncPhysX(player, true, active, scene, pending ~= nil) end
    if finisher.ready and controlled and active and not scene and not pending then
        local ok, failure = pcall(finisher.update, player, not finisher.combosAvailable or not finisher.enabled)
        if not ok then
            finisher.stop('runtime')
            finisher.ready = false
            log('event=finisher_unavailable message=' .. tostring(failure):gsub('[%c]', ' '))
        end
    else
        finisher.stop('equipment')
        if finisher.parry then pcall(function() finisher.parry:clear(player) end) end
        if finisher.blood then pcall(function() finisher.blood:suspend() end) end
    end
    if not controlled then
        if finisher.updateHeat then finisher.updateHeat(player, nil, dt, false, scene, false) end
        return
    end
    if not driveAnimation(active and dt or 0, active and player or nil, scene) then
        log('event=animation_unavailable')
        releaseAnimation(true)
        setMantisPose = nil
        return
    end
    if (active or pending and pending.action == 'deploy') and not scene and entityComponents then
        local ok, failure = pcall(updateEdges, player, active and weapon or nil, dt, pending and pending.action == 'retract')
        if not ok then
            releaseEdges(true)
            entityComponents = nil
            log('event=stowed_edge_unavailable message=' .. tostring(failure):gsub('[%c]', ' '))
        end
    end
    if active and not scene and thermalIdle then
        local ok, failure = pcall(syncThermal, weapon, dt)
        if not ok then
            releaseThermal(true)
            thermalIdle = nil
            log('event=thermal_unavailable message=' .. tostring(failure):gsub('[%c]', ' '))
        end
    end
    if finisher.updateHeat then
        finisher.updateHeat(player, weapon, dt, active, scene, pending ~= nil)
    end
    if active and not pending and hands[1].progress == 0 and hands[2].progress == 0 then
        closedSeconds = closedSeconds + dt
        local left, right = renderedStowed[1], renderedStowed[2]
        local sleevesReady = meshReady and meshAttached and entityComponents and left and right and left.player and right.player
            and not (pendingReveal[left.key] or pendingReveal[right.key]) and meshAttached(left.component) and meshAttached(right.component)
        local poseClosed = closedSeconds >= .12 and (not confirmClosed or confirmClosed())
        if poseClosed and (sleevesReady or not (meshReady and meshAttached and entityComponents)) or closedSeconds >= .85 then
            if closedSeconds >= .85 then
                log(('event=closed_pose_timeout pose=%s sleeves=%s left=%s right=%s'):format(tostring(poseClosed),
                    tostring(sleevesReady == true), left and left.name or 'missing', right and right.name or 'missing'))
            end
            nativeHandoff = {}
            pinSleevePlanes()
            idleSleeves = not not (meshPlane and sleevesReady and sleeves[left.key] and sleeves[right.key]
                and (sleeves[left.key].permanent and sleeves[right.key].permanent
                    or sleeves[left.key].planeParam and sleeves[right.key].planeParam))
            if not requestMantis(player, 'retract', 2, item) then
                idleSleeves = false
                for _, sleeve in pairs(sleeves) do restoreSleevePlane(sleeve) end
            end
        end
    else
        closedSeconds = 0
    end
end

function finisher.installPerfObservers()
    if type(ObserveAfter) ~= 'function' then return end
    pcall(ObserveAfter, 'NPCPuppet', 'PCOMantisTraceBody', function(npc, phase)
        log(('event=finisher_body npc=%s phase=%s'):format(tostring(npc:GetEntityID().hash), tostring(phase)))
    end)
    pcall(ObserveAfter, 'NPCPuppet', 'PCOMantisTracePoliceRevive', function(npc)
        log('event=finisher_police_revive npc=' .. tostring(npc:GetEntityID().hash))
    end)
    pcall(ObserveAfter, 'NPCPuppet', 'PCOMantisTraceBreach', function(npc)
        log('event=finisher_breach_blocked npc=' .. tostring(npc:GetEntityID().hash))
    end)
    pcall(ObserveAfter, 'PlayerPuppet', 'OnAction', function(_, action)
        local rawName=action:GetName(action)
        local name=type(rawName)=="string" and rawName or Game.NameToString(rawName)
        if name=='Dodge' or name=='DodgeForward' or name=='DodgeBack' or name=='DodgeLeft' or name=='DodgeRight' then
            finisher.dodgeUntil=perf.elapsed+.38
            return
        end
        if name=='Jump' then
            local okType, kind = pcall(function() return action.GetType and action:GetType(action) end)
            local kindName = okType and kind and tostring(kind) or ''
            if kindName == '' or kindName:find('BUTTON_PRESSED', 1, true) then
                if not climb.jumpLast or perf.elapsed - climb.jumpLast >= .10 then
                    climb.jumpPending = perf.elapsed
                    climb.jumpLast = perf.elapsed
                end
            end
            return
        end
        if name == 'MoveY' or name == 'MoveX' then
            local value = action:GetValue(action)
            if type(value)~='number' or value~=value then return end
            climb[name] = {input=clamp(value,-1,1),time=perf.elapsed}
            local watch = finisher.after
            if not watch or watch.drifted then return end
            if math.abs(value) > math.abs(watch[name] or 0) then watch[name] = value end
            watch.samples = (watch.samples or 0) + 1
        end
    end)
    perf.deaths = pcall(ObserveAfter, 'NPCPuppet', 'OnDeath', function(npc, evt)
        pcall(function()
            local player = Game.GetPlayer()
            if not (npc and player and evt) then return end
            local instigator = evt.instigator
            local playerKill = instigator and instigator:IsPlayer() == true
            if not playerKill then
                local offset = subtract(npc:GetWorldPosition(), player:GetWorldPosition())
                if dot(offset, offset) > 15^2 then return end
            end
            log(('event=perf_death npc=%s source=%s weapon=%s combat=%d clock_ms=%.0f'):format(
                tostring(npc:GetEntityID().hash), playerKill and 'player' or 'nearby', perf.weapon, perf.combat, os.clock()*1000))
        end)
    end)
    perf.cuts = pcall(ObserveAfter, 'NPCPuppet', 'PCOMantisTraceCorpseCut', function(npc, phase, part, limbCount)
        pcall(function()
            local name = NameToString and NameToString(phase) or tostring(phase)
            log(('event=perf_corpse_cut npc=%s phase=%s part=%d limb_count=%d clock_ms=%.0f'):format(
                tostring(npc:GetEntityID().hash), name, part, limbCount, os.clock()*1000))
        end)
    end)
end

registerForEvent('onInit', function()
    if type(Override)=='function' and not finisher.pinGuard then
        finisher.pinGuard=pcall(Override,'EquipmentSystem','OnEquipmentSystemWeaponManipulationRequest',
            function(_,request,original)
                local ok,hold=pcall(finisher.guardPin,request)
                if ok and hold then log('event=katana_pin_priority') return end
                return original(request)
            end)
    end
    shared = portNative('GetVRSharedSlot', GetVRSharedSlot)
    handMotion = portNative('VRHandMotion', VRHandMotion)
    lobbyActive = portNative('VRLobbyActive', VRLobbyActive)
    rawHandWorld = portNative('PCOMantisHandRaw') or portNative('VRHandRawWorld', VRHandRawWorld)
    entityComponents = portNative('VREntityComponentsOf')
    changeMesh = portNative('VRComponentChangeResource')
    meshReady = portNative('PCOMantisMeshReady')
    meshAttached = portNative('VRComponentDissolveReady')
    meshCanReveal = portNative('PCOMantisSleeveCanReveal')
    meshPlane = portNative('PCOMantisSleevePlane')
    dissolveMesh = portNative('VRComponentDissolve')
    visualKey = portNative('VRComponentKey')
    sceneOwnsBody = portNative('VRSceneOwnsBody')
    if entityComponents then
        meshComponentClass = CName.new('entSkinnedMeshComponent')
        lightComponentClass = CName.new('entLightComponent')
        defaultAppearance = CName.new('default')
        local ok, slots = pcall(function()
            return {TweakDBID.new('AttachmentSlots.WeaponLeft'), TweakDBID.new('AttachmentSlots.WeaponRight')}
        end)
        if ok then weaponSlots = slots end
    end
    hapticEvent = portNative('VRHapticEvent', VRHapticEvent)
    if GameObjectEffectHelper then
        thermalIdle = CName.new('idle_thermal')
        thermalSlots = {CName.new('mantis_main_L'), CName.new('mantis_main_R')}
        thermalSlotComponent = CName.new('fx_slots')
        local ok, resource = pcall(function()
            local fx = FxResource.new()
            fx.effect = 'base\\fx\\weapons\\cyberware\\mantisblades\\idle\\w_mantisblades_idle_thermal.effect'
            return fx
        end)
        if ok then
            thermalResource = resource
            thermalRightOffset = Vector4.new(.025, 0, 0, 1)
        end
    end
    if GameObject and type(GameObject.PlaySoundEvent) == 'function' then
        playSound = GameObject.PlaySoundEvent
        drawSounds = {
            {CName.new('w_cyb_mantis_mechanical')},
            {CName.new('w_cyb_mantis_whoosh_synth')},
            {CName.new('w_cyb_mantis_scrape_medium'), CName.new('w_cyb_mantis_whoosh_fast')},
        }
        foldSounds = {
            CName.new('w_cyb_mantis_unequip'), CName.new('w_cyb_mantis_whoosh_synth'), CName.new('w_cyb_mantis_ring'),
        }
    end
    setMantisPose = portNative('PCOMantisPose')
    finisher.dynamicPose = portNative('PCOMantisPoseDynamic')
    confirmClosed = portNative('PCOMantisBothClosed')
    local checkAnimation = portNative('PCOMantisAnimationReady')
    if checkAnimation then
        local ok, ready = pcall(checkAnimation)
        if not ok or not ready then setMantisPose = nil end
    end
    cyberwareFrame = portNative('VRCyberwareFrame')
    if not cyberwareFrame then setMantisPose = nil end
    wallFrame = cyberwareFrame
    wallGroup = wallFrame and CName.new('Static')
    local checkClimb = portNative('PCOMantisClimbReady')
    if checkClimb and wallFrame and setMantisPose then
        local ready, available = pcall(checkClimb)
        if ready and available then
            climb.feet = portNative('PCOMantisClimbFeet')
            climb.step = climb.feet and portNative('PCOMantisClimbStep')
        end
    end
    if FxResource then
        local fxSparks, impactSparks, slideSparks, elemFx = pcall(function()
            local function fxOf(path)
                local r = FxResource.new()
                r.effect = path
                return r
            end
            return fxOf('base\\fx\\weapons\\impacts\\metal\\melee\\imp_metal_refl_chainsword.effect'),
                fxOf('base\\fx\\weapons\\impacts\\metal\\melee\\imp_metal_refl_katana.effect'),
                {
                    thermal = fxOf('base\\fx\\weapons\\cyberware\\mantisblades\\trail\\w_mantis_blade_thermal_trail.effect'),
                    electric = fxOf('base\\fx\\weapons\\cyberware\\mantisblades\\trail\\w_mantis_blade_electric_trail.effect'),
                    chemical = fxOf('base\\fx\\weapons\\cyberware\\mantisblades\\trail\\w_mantis_blade_chemical_trail.effect'),
                }
        end)
        if fxSparks then
            climb.impactSparks, climb.slideSparks, climb.elementSlideFx = impactSparks, slideSparks, elemFx
        end
    end
    if CName then
        climb.sounds = {CName.new('w_cyb_mantis_scrape_fast'), CName.new('w_cyb_mantis_scrape_medium'),
            CName.new('w_cyb_mantis_mechanical_back')}
    end
    if climb.step then
        local function effect(path)
            local resource = FxResource.new()
            resource.effect = path
            return resource
        end
        climb.bulletPreset, climb.interactionGroup = CName.new('Bullet logic'), CName.new('Interaction')
        local fx, marks = pcall(function()
            local function marksFor(material)
                local root = 'base\\fx\\weapons\\impacts\\' .. material
                local impact = material == 'concrete' and '\\imp_concrete_decal.effect' or '\\large_cal\\imp_metal_decal_lc.effect'
                local groove = material == 'concrete' and 'katana' or 'chainsword'
                return {effect(root .. impact), effect(root .. '\\melee\\imp_' .. material .. '_decal_' .. groove .. '.effect')}
            end
            return {marksFor('concrete'), marksFor('metal')}
        end)
        if fx then climb.markResources = marks end
        climb.ledgeCue = CName.new('ono_v_effort_short')
        climb.flipCue = CName.new('w_cyb_mantis_whoosh_fast')
    end
    local ok, getWeapon = pcall(function() return ScriptedPuppet.GetActiveWeapon end)
    readActiveWeapon = ok and type(getWeapon) == 'function' and getWeapon
        or function(player) return player:GetActiveWeapon() end
    enabled = shared ~= nil and handMotion ~= nil and lobbyActive ~= nil
    local finisherOk, finisherFailure = pcall(finisher.initialize)
    if not finisherOk then log('event=finisher_unavailable message=' .. tostring(finisherFailure):gsub('[%c]', ' ')) end
    resetInput()
    log('event=startup ready=' .. tostring(enabled) .. ' animation=' .. tostring(setMantisPose ~= nil)
        .. ' tracking_lookup=' .. (type(GetVRSharedSlot) == 'function' and 'global' or 'game')
        .. ' tracking_api=' .. tostring(shared ~= nil)
        .. ' motion_api=' .. tostring(handMotion ~= nil) .. ' lobby_api=' .. tostring(lobbyActive ~= nil)
        .. ' wall_probe=' .. tostring(wallFrame ~= nil) .. ' mesh_ready_api=' .. tostring(meshReady ~= nil)
        .. ' climb=' .. tostring(climb.step ~= nil) .. ' finisher=' .. tostring(finisher.ready == true))
    if finisher.ready then
        log('event=finisher_configuration enabled=' .. tostring(finisher.enabled)
            .. ' leap=lunge')
    end
    finisher.installPerfObservers()
    log(('event=perf_trial indicators=%s death_observer=%s cut_observer=%s hud=pooled'):format(
        tostring(finisher.combatIndicators), tostring(perf.deaths == true), tostring(perf.cuts == true)))
end)

-- dt is CET update cadence. os.clock bounds the Lua callback including synchronous calls.
local frameStats = {frames=0, sum=0, max=0, own=0, ownMax=0, slow=0, severe=0, dash=0, raised=0, hudVisible=0}
local function flushFrameStats(inCombo)
    local s = frameStats
    if s.frames == 0 then return end
    local native = perf.physx
    local physics = native and (' sim=%d fetch=%d scene_changes=%d contacts_l=%d contacts_r=%d npc_capsules=%d physx_frame=%d'):format(
        native[1].x, native[1].y, native[3] and native[3].x or -1, native[4] and native[4].x or -1,
        native[4] and native[4].y or -1, native[5] and native[5].x or -1, perf.physxFrame) or ''
    local hud = perf.hud
    log(('event=frame_stats combo=%s frames=%d mean_ms=%.1f max_ms=%.1f mantis_mean_ms=%.2f mantis_max_ms=%.1f '
        .. 'weapon=%s combat=%d indicators=%s blades_frames=%d dash_frames=%d slow_50ms=%d slow_100ms=%d first_frame=%d '
        .. 'hud_visible_frames=%d hud_lookups=%d hud_builds=%d hud_projections=%d hud_positions=%d hud_anchors=%d hud_glyph_writes=%d'):format(
        tostring(inCombo == true), s.frames, s.sum/s.frames*1000, s.max*1000, s.own/s.frames*1000, s.ownMax*1000,
        s.weapon, s.combat, tostring(s.indicators), s.raised, s.dash, s.slow, s.severe, s.firstFrame,
        s.hudVisible, hud.lookups, hud.builds, hud.projections, hud.positions, hud.anchors, hud.glyphWrites) .. physics)
    s.frames, s.sum, s.max, s.own, s.ownMax = 0, 0, 0, 0, 0
    s.slow, s.severe, s.dash, s.raised, s.hudVisible = 0, 0, 0, 0, 0
end
finisher.flushStats = flushFrameStats

local function recordFrame(dt, own, started)
    local s = frameStats
    if not perf.playing then
        flushFrameStats(s.combo)
        return
    end
    local combo = finisher.run ~= nil
    local dash = finisher.airDive and finisher.airDive:isActive() == true
    local blades = finisher.katana ~= nil or perf.weapon == 'mantis' and controlled
        and (hands[1].progress >= .97 or hands[2].progress >= .97)
    if s.frames > 0 and (s.weapon ~= perf.weapon or s.combat ~= perf.combat
        or s.combo ~= combo or s.indicators ~= finisher.combatIndicators) then flushFrameStats(s.combo) end
    if s.frames == 0 then
        s.weapon, s.combat, s.combo, s.indicators, s.firstFrame = perf.weapon, perf.combat, combo, finisher.combatIndicators, perf.frame
    end
    s.frames, s.sum, s.max = s.frames+1, s.sum+dt, math.max(s.max, dt)
    s.own, s.ownMax = s.own+own, math.max(s.ownMax, own)
    if blades then s.raised = s.raised + 1 end
    if dash then s.dash = s.dash + 1 end
    if finisher.card and finisher.card.shown then s.hudVisible = s.hudVisible + 1 end
    if dt >= .05 then
        s.slow = s.slow + 1
        if dt >= .10 then s.severe = s.severe + 1 end
        if perf.elapsed >= perf.nextSpike then
            perf.nextSpike = perf.elapsed + .5
            log(('event=frame_spike dt_ms=%.1f mantis_ms=%.1f weapon=%s combat=%d blades=%s combo=%s dash=%s indicators=%s clock_ms=%.0f'):format(
                dt*1000, own*1000, perf.weapon, perf.combat, tostring(blades == true), tostring(combo),
                tostring(dash == true), tostring(finisher.combatIndicators), started*1000))
        end
    end
    if s.sum >= 5 then flushFrameStats(combo) end
end

registerForEvent('onUpdate', function(dt)
    if not enabled or type(dt) ~= 'number' or dt ~= dt or dt <= 0 then return end
    local clock = os and os.clock
    local started = clock and clock()
    perf.frame, perf.elapsed = perf.frame+1, perf.elapsed+dt
    if finisher.wounds then finisher.wounds.update(dt) end
    if finisher.checkPulse then pcall(finisher.checkPulse) end
    local ok, failure = pcall(update, dt)
    if started then pcall(recordFrame, dt, math.max(0, clock()-started), started) end
    if not ok then
        if finisher.updateBackflipSpin then pcall(finisher.updateBackflipSpin, 0, 'fault') end
        if finisher.wounds then finisher.wounds.clear() end
        finisher.stop('runtime')
        pcall(finisher.clearKatana,Game.GetPlayer(),'fault')
        releaseAnimation()
        enabled = false
        local msg = 'event=fault message=' .. tostring(failure):gsub('[%c]', ' ')
        log(msg)
        if spdlog and type(spdlog.error) == 'function' then pcall(spdlog.error, 'pco_mantis=0.9.21 ' .. msg) end
    end
end)

registerForEvent('onOverlayOpen', function()
    overlayOpen = true
    if finisher.updateBackflipSpin then finisher.updateBackflipSpin(0, 'overlay') end
    finisher.clearKatana(Game.GetPlayer(),'overlay')
    finisher.stop('overlay')
end)
registerForEvent('onOverlayClose', function() overlayOpen = false end)
registerForEvent('onDraw', finisher.drawSettings)
registerForEvent('onShutdown', function()
    flushFrameStats(frameStats.combo)
    local p = Game and Game.GetPlayer and Game.GetPlayer()
    finisher.clearKatana(p,'shutdown')
    if finisher.stopThrusts then finisher.stopThrusts(p) end
    if finisher.katanaPen then pcall(function() finisher.katanaPen:releaseAll(p, 'shutdown') end) end
    if finisher.impale then pcall(function() finisher.impale:releaseAll(p, 'shutdown') end) end
    if finisher.hybrid then pcall(function() finisher.hybrid:clear(p, 'shutdown') end) end
    if finisher.parry then pcall(function() finisher.parry:shutdown(p) end) end
    if finisher.surface then pcall(function() finisher.surface:shutdown() end) end
    if finisher.blood then pcall(function() finisher.blood:shutdown() end) end
    if finisher.heat then pcall(function() finisher.heat:shutdown() end) end
    if finisher.airDive then pcall(function() finisher.airDive:clear(p, 'shutdown', 0) end) end
    if finisher.updateBackflipSpin then pcall(finisher.updateBackflipSpin, 0, 'shutdown') end
    if p and type(p.PCOMantisSetClimbNoFallFx) == 'function' then
        pcall(function() p:PCOMantisSetClimbNoFallFx(false) end)
    end
    if finisher.physxEnable then pcall(finisher.physxEnable, false) end
    if finisher.wounds then finisher.wounds.clear() end
    finisher.stop('shutdown')
    finisher.dropCombatCue()
    releaseAnimation(true)
    for _, mark in ipairs(climb.marks) do pcall(function() mark:Kill() end) end
    climb.marks = {}
end)
