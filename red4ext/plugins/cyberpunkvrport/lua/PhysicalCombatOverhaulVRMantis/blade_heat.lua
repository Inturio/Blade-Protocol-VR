-- Chauffe de friction du matériau natif, avec la fumée et sa lumière indépendantes.
local Heat = {}
local Hybrid = require('hybrid_visual')

Heat.FX_PATH = 'pco_vr\\mantis\\pco_mantis_wall_smoke.effect'
Heat.WARMUP_DELAY = .45
Heat.SLIDE_MIN_SPEED = 1.20
Heat.HEAT_RATE_BASE = .36
Heat.COOL_DURATION = 66.0
Heat.GRACE_BEFORE_RESET = .35
Heat.STOP_THRESHOLD = .001
Heat.MAX_GLOW = .28
Heat.MATERIAL_LEVELS = 30
Heat.MATERIAL_INTERVAL = .085
Heat.MATERIAL_RESUME_TIME = .18
Heat.WATER_POLL = .07
Heat.WATER_COOL_RATE = 4.0
Heat.BURN_MIN = .32
Heat.log = function() end

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

local function finite3(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
        and math.abs(v.x) < math.huge and math.abs(v.y) < math.huge and math.abs(v.z) < math.huge
end

local function sub(a, b) return {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z} end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function unit(v)
    local n = math.sqrt(dot(v, v))
    if n > 1e-4 then return {x = v.x / n, y = v.y / n, z = v.z / n}, n end
end

local function stopFx(hand)
    if not hand.fx then return end
    pcall(function() hand.fx:BreakLoop() end)
    hand.fx = nil
end

function Heat.new(deps)
    local m = {deps=deps or {}, time=0, hands={
        {heat=0, slideTime=0, idleSince=0, retry=0},
        {heat=0, slideTime=0, idleSince=0, retry=0},
    }}

    function m:init()
        if self.initialized then return end
        self.initialized = true
        if CName then
            self.slotCompName = CName.new('fx_slots')
            self.slotNames = {CName.new('mantis_main_L'), CName.new('mantis_main_R')}
            self.steamSound = CName.new('w_gun_warden_mag_in_steam')
        end
        if Vector4 then self.rightOffset = Vector4.new(.025, 0, 0, 1) end
        if FxResource then
            self.res = FxResource.new()
            self.res.effect = Heat.FX_PATH
            self.plumes={}
            for index,name in ipairs({'tip','mid','edge'}) do
                local fx=FxResource.new()
                fx.effect='pco_vr\\katana\\'..name..'_smoke.effect'
                self.plumes[index]=fx
            end
        end
    end

    local function resolvePose(self, weapon, side, blade, along)
        if not along and weapon and self.slotCompName and self.slotNames and WorldTransform and WorldPosition then
            local okId, wId = pcall(function() return tostring(weapon:GetEntityID().hash) end)
            if okId and wId then
                if self.slotWeaponId ~= wId then
                    self.slotWeaponId = wId
                    self.slotComp = nil
                end
                if not self.slotComp then
                    local okC, comp = pcall(function() return weapon:FindComponentByName(self.slotCompName) end)
                    if okC and comp then self.slotComp = comp end
                end
                if self.slotComp then
                    local okT, found, pose = pcall(function() return self.slotComp:GetSlotTransform(self.slotNames[side]) end)
                    if okT and found and pose then
                        if side == 2 and self.rightOffset then
                            pcall(function()
                                local p = WorldPosition.ToVector4(WorldTransform.TransformPoint(pose, self.rightOffset))
                                WorldTransform.SetPosition(pose, p)
                            end)
                        end
                        return pose
                    end
                end
            end
        end
        -- Repli géométrique depuis `base -> tip` (mode hybride ou slot indisponible).
        if blade and finite3(blade.base) and finite3(blade.tip) and WorldTransform and Vector4 then
            local axis = unit(sub(blade.tip, blade.base))
            if axis then
                local mid = {
                    x = blade.base.x + (blade.tip.x - blade.base.x) * (along or .62),
                    y = blade.base.y + (blade.tip.y - blade.base.y) * (along or .62),
                    z = blade.base.z + (blade.tip.z - blade.base.z) * (along or .62),
                }
                local pose = WorldTransform.new()
                WorldTransform.SetPosition(pose, Vector4.new(mid.x, mid.y, mid.z, 1.0))
                if Quaternion and Quaternion.BuildFromDirectionVector then
                    pcall(function()
                        local up = math.abs(axis.z) > 0.9 and {x = 0, y = 1, z = 0} or {x = 0, y = 0, z = 1}
                        local rot = Quaternion.BuildFromDirectionVector(
                            Vector4.new(axis.x, axis.y, axis.z, 0.0),
                            Vector4.new(up.x, up.y, up.z, 0.0)
                        )
                        if rot then
                            if WorldTransform.SetOrientation then WorldTransform.SetOrientation(pose, rot)
                            else pose.Orientation = rot end
                        end
                    end)
                end
                return pose
            end
        end
        return nil
    end

    function m:heat(side)
        return self.hands[side].heat
    end

    function m:setHeat(side, value)
        if side ~= 1 and side ~= 2 then return end
        local hand = self.hands[side]
        local clamped = clamp(tonumber(value) or 0, 0, 1)
        hand.heat = clamped > Heat.STOP_THRESHOLD and clamped or 0
        hand.reportedHot = hand.heat >= .25
        hand.reportedWhite = hand.heat >= .98
        hand.resumeCooling = hand.heat > 0
    end

    local function restoreLight(hand)
        if hand.light then pcall(function() hand.light:SetIntensity(hand.baseIntensity) end) end
        hand.light, hand.lightOwner, hand.glow = nil, nil, nil
    end

    local function restoreMaterial(self, hand)
        if not hand.materials then return end
        for _, entry in pairs(hand.materials) do
            Hybrid.updateFrictionEffect(entry, entry.owner, entry.event, 0)
            if (not self.deps.bladeReady or self.deps.bladeReady(entry.component))
                and self.deps.appearance(entry.component) == entry.applied then
                pcall(self.deps.changeAppearance, entry.component, entry.cold)
            end
        end
        hand.materials, hand.materialWeapon, hand.materialStage, hand.bladeComponents = nil, nil, nil, nil
        hand.materialSettled = false
    end

    local function updateMaterial(self, hand, side, visible, ctx)
        local deps = self.deps
        local prepared = visible or ctx.weapon ~= nil
        local resuming = ctx.weapon ~= nil and hand.resumeCooling
        -- During a resumed cooldown never select a material hotter than the blade.
        -- Keep the same rounding until new friction heats it, including subsequent frames.
        local stage = prepared and math.floor(hand.heat * Heat.MATERIAL_LEVELS + (resuming and 0 or .5)) or 0
        local stained = prepared and deps.bloodLevel and deps.bloodLevel(side) >= .12 or false
        if deps.setHybridStage then
            deps.setHybridStage(side, not ctx.weapon and stage or 0, not ctx.weapon and hand.heat or 0, not ctx.weapon and stained)
        end
        local owner
        if ctx.weapon then
            local ok, hash = pcall(function() return tostring(ctx.weapon:GetEntityID().hash) end)
            owner = ok and hash or ctx.weapon
        end
        if hand.materialWeapon ~= owner or not owner then restoreMaterial(self, hand) end
        if not (owner and deps.findBlades and deps.changeAppearance and deps.appearance) then return end

        hand.materialWeapon = owner
        local emission = stage > 0 and hand.heat or 0
        if resuming then emission = math.min(emission, stage / Heat.MATERIAL_LEVELS) end
        local ready = visible and (not ctx.materialReady or ctx.materialReady[side])
        if not ready then
            hand.materialSettled = false
            for _, entry in pairs(hand.materials or {}) do
                if entry.heatBoard then
                    Hybrid.updateFrictionEffect(entry, entry.owner, entry.event, math.min(emission, entry.effectHeat))
                end
            end
            return
        end
        if hand.materialSettled and stage == 0 and not stained and not next(hand.materials or {}) then return end

        hand.materials = hand.materials or {}
        local rescan = not hand.bladeComponents or not hand.materialSettled or self.time >= (hand.scanAt or 0)
        local throttled = hand.materialSettled and stage > 0 and hand.materialStage and hand.materialStage > 0
            and hand.stained == stained and self.time < (hand.appearanceAt or 0)
        if (rescan or hand.materialStage ~= stage or hand.stained ~= stained) and not throttled then
            if rescan then
                hand.bladeComponents = deps.findBlades(ctx.player, ctx.weapon, side)
                hand.scanAt = self.time + .25
            end
            hand.materialStage, hand.stained = stage, stained
            local rendered = false
            for _, blade in ipairs(hand.bladeComponents) do
                local comp = blade.component
                if not deps.bladeReady or deps.bladeReady(comp) then
                    local name = deps.appearance(comp)
                    local entry = hand.materials[blade.key]
                    local cold = name and (name:match('^pco_heat_(.+)_%d+_blood$') or name:match('^pco_heat_(.+)_%d+$')
                        or name:match('^pco_blood_(.+)$') or name)
                    local wanted = Hybrid.warmAppearance(cold, stage, stained)
                    local applied = wanted ~= nil and wanted == name
                    if wanted and not applied then
                        local ok, changed = pcall(deps.changeAppearance, comp, wanted)
                        applied = ok and changed == true
                        if applied then hand.appearanceAt = self.time + Heat.MATERIAL_INTERVAL end
                    end
                    if applied then
                        rendered = true
                        if wanted ~= name then
                            Heat.log(('event=blade_heat_material side=%d asset=%s from=%s to=%s heat=%.3f reattach=%s'):format(
                                side, blade.asset or '', name or '', wanted, hand.heat, tostring(not hand.materialSettled)))
                        end
                        if wanted ~= cold then
                            entry = entry or {event='pco_friction_' .. Hybrid.HAND_NAMES[side]}
                            entry.component, entry.applied, entry.cold, entry.owner = comp, wanted, cold, blade.owner
                            if resuming and wanted ~= name and not entry.heatBoard then
                                -- Appearance refresh runs in a render job. Do not start a new
                                -- effect over the previous material in the same update.
                                entry.effectReadyAt = self.time + Heat.MATERIAL_INTERVAL
                            end
                            hand.materials[blade.key] = entry
                        elseif entry then
                            Hybrid.updateFrictionEffect(entry, entry.owner, entry.event, 0)
                            hand.materials[blade.key] = nil
                        end
                    end
                end
            end
            hand.materialSettled = rendered
        end
        for _, entry in pairs(hand.materials) do
            if emission > 0 and self.time >= (entry.effectReadyAt or 0)
                and (entry.heatBoard or not deps.bladeReady or deps.bladeReady(entry.component)) then
                entry.effectStart = entry.effectStart or self.time
                local limit = .02 + (self.time - entry.effectStart) / Heat.MATERIAL_RESUME_TIME
                Hybrid.updateFrictionEffect(entry, entry.owner, entry.event, math.min(emission, limit))
            elseif entry.heatBoard and emission == 0 then
                Hybrid.updateFrictionEffect(entry, entry.owner, entry.event, 0)
                entry.effectStart = nil
            end
        end
    end

    local function inWater(self, hand, side, ctx, blade, deployed, sliding, sword)
        if not (deployed and blade and finite3(blade.tip) and self.deps.waterAt
            and (hand.heat > 0 or sliding)) then
            hand.submerged, hand.waterAt = false, nil
            return false
        end
        if self.time >= (hand.waterAt or 0) then
            hand.waterAt = self.time + Heat.WATER_POLL
            local ok, wet = pcall(self.deps.waterAt, ctx.player, blade.tip)
            wet = ok and wet == true
            -- Pour une lame longue (katana 82 cm), tester aussi le tiers chaud si seule la partie médiane plonge dans l'eau.
            if not wet and sword and finite3(blade.base) then
                local mid = {
                    x = blade.base.x + (blade.tip.x - blade.base.x) * .60,
                    y = blade.base.y + (blade.tip.y - blade.base.y) * .60,
                    z = blade.base.z + (blade.tip.z - blade.base.z) * .60,
                }
                local okM, wetM = pcall(self.deps.waterAt, ctx.player, mid)
                wet = okM and wetM == true
            end
            if wet and not hand.submerged and hand.heat >= .08 then
                Heat.log(('event=blade_heat_quench side=%d heat=%.2f'):format(side, hand.heat))
                if self.steamSound and self.deps.playSound and self.time >= (self.steamAt or 0) then
                    pcall(self.deps.playSound, ctx.player, self.steamSound)
                    self.steamAt = self.time + .24
                end
            end
            hand.submerged = wet
        end
        return hand.submerged
    end

    local function clearStrike(self, hand, side)
        if hand.strikePlayer then
            pcall(self.deps.publishStrike, hand.strikePlayer, side, nil, nil, 0)
            hand.strikePlayer, hand.strikeAt = nil, nil
        end
    end

    local function publishStrike(self, hand, side, ctx, blade, deployed)
        local weapon=ctx.katana and ctx.katana.side==side and ctx.katana.weapon or ctx.weapon
        if not (self.deps.publishStrike and ctx.canBurn and weapon and ctx.player and deployed and blade
            and finite3(blade.base) and finite3(blade.tip)) then
            clearStrike(self, hand, side)
            return
        end
        if self.time < (hand.strikeAt or 0) then return end
        hand.strikeAt = self.time + .033
        local ok, published = pcall(self.deps.publishStrike, ctx.player, side, weapon, blade, hand.heat)
        if ok and published ~= false then hand.strikePlayer = ctx.player end
    end

    local function updateLight(self, hand, ctx, side, deployed, dt)
        local weapon = deployed and ctx.weapon or nil
        local owner
        if weapon then
            local ok, hash = pcall(function() return tostring(weapon:GetEntityID().hash) end)
            owner = ok and hash or weapon
        end
        if hand.light and (owner ~= hand.lightOwner or hand.heat <= Heat.STOP_THRESHOLD) then restoreLight(hand) end
        if not (weapon and self.deps.findLight and hand.heat > Heat.STOP_THRESHOLD) then return end

        if not hand.light then
            hand.lightRetry = math.max(0, (hand.lightRetry or 0) - dt)
            if hand.lightRetry > 0 then return end
            hand.lightRetry = .15
            local ok, light = pcall(self.deps.findLight, ctx.player, weapon, side)
            if not (ok and light) then return end
            hand.light, hand.lightOwner = light, owner
            local gotIntensity, intensity = pcall(function() return light.intensity end)
            hand.baseIntensity = gotIntensity and tonumber(intensity) or 0
            hand.baseIntensity = hand.baseIntensity or 0
        end
        local glow = hand.baseIntensity + Heat.MAX_GLOW * hand.heat^1.55
        if not hand.glow or math.abs(glow - hand.glow) >= .0006 then
            local ok = pcall(function() hand.light:SetIntensity(glow) end)
            if ok then
                if not hand.glow then Heat.log(('event=blade_heat_light side=%d'):format(side)) end
                hand.glow = glow
            elseif not hand.reportedLightError then
                Heat.log(('event=blade_heat_light_failed side=%d'):format(side))
                hand.reportedLightError = true
            end
        end
    end

    function m:resetSide(side)
        local hand=self.hands[side]
        restoreMaterial(self, hand)
        clearStrike(self, hand, side)
        if self.deps.setHybridStage then self.deps.setHybridStage(side, 0, 0, false) end
        restoreLight(hand)
        stopFx(hand)
        self.hands[side] = {heat=0, slideTime=0, idleSince=0, retry=0}
    end

    function m:clear()
        for side=1,2 do self:resetSide(side) end
    end

    function m:shutdown()
        self:clear()
        self.slotWeaponId, self.slotComp = nil, nil
    end

    local function updateSmoke(self,hand,pose,side,dt,res)
        if res~=hand.smokeRes then
            stopFx(hand)
            hand.smokeRes,hand.retry=res,0
        end
        if not pose then
            stopFx(hand)
        else
            if hand.fx then
                hand.smokeAge = hand.smokeAge + dt
                if hand.smokeAge >= .20 and type(hand.fx.IsValid) == 'function' and not hand.fx:IsValid() then
                    if not hand.reportedSmokeFailure then
                        Heat.log(('event=blade_heat_smoke_unready side=%d'):format(side))
                        hand.reportedSmokeFailure = true
                    end
                    hand.fx = nil
                end
            end
            if hand.fx then
                hand.fx:UpdateTransform(pose)
            elseif res and Game and Game.GetFxSystem then
                hand.retry = math.max(0, hand.retry - dt)
                if hand.retry == 0 then
                    hand.retry = .25
                    local fxSys = Game.GetFxSystem()
                    local ok, fx = pcall(function() return fxSys:SpawnEffect(res, pose, false) end)
                    if ok and fx then
                        hand.fx, hand.smokeAge = fx, 0
                        Heat.log(('event=blade_heat_smoke side=%d'):format(side))
                    elseif not hand.reportedSmokeFailure then
                        Heat.log(('event=blade_heat_smoke_failed side=%d'):format(side))
                        hand.reportedSmokeFailure = true
                    end
                end
            end
        end
    end

    function m:update(ctx)
        if not self.initialized then self:init() end
        local dt = type(ctx.dt) == 'number' and ctx.dt > 0 and math.min(ctx.dt, .12) or .016
        self.time = self.time + dt
        local function isThermal(side)
            local k=ctx.katana
            return (k and k.side==side and k.element or ctx.element)=='thermal'
        end
        for side, hand in ipairs(self.hands) do
            local thermal=isThermal(side)
            local previousHeat = hand.heat
            local blade = ctx.blades and ctx.blades[side]
            local visible = ctx.visible ~= false and ctx.deployed and ctx.deployed[side] == true
            local deployed = not thermal and visible
            local speed = ctx.slideSpeeds and ctx.slideSpeeds[side] or 0
            local sword = ctx.katana and ctx.katana.side==side
            local sliding = deployed and ctx.sliding and ctx.sliding[side] and speed >= (sword and .42 or Heat.SLIDE_MIN_SPEED)
            local wet = inWater(self, hand, side, ctx, blade, deployed, sliding, sword)
            if thermal then
                hand.heat, hand.slideTime, hand.idleSince = 0, 0, 0
                hand.reportedHot, hand.reportedWhite = false, false
            elseif wet then
                hand.slideTime, hand.idleSince = 0, 0
                hand.heat = hand.heat * math.exp(-dt * Heat.WATER_COOL_RATE)
            elseif sliding then
                hand.idleSince = 0
                hand.slideTime = hand.slideTime + dt
                if hand.slideTime >= (sword and .12 or Heat.WARMUP_DELAY) then
                    hand.heat = clamp(hand.heat + dt * Heat.HEAT_RATE_BASE * clamp(speed / (sword and 1.8 or 5.5), .55, 1.50), 0, 1)
                    if hand.heat >= .25 and not hand.reportedHot then
                        hand.reportedHot = true
                        Heat.log(('event=blade_heat_warming side=%d heat=%.2f speed=%.2f'):format(side, hand.heat, speed))
                    end
                    if hand.heat >= .98 and not hand.reportedWhite then
                        hand.reportedWhite = true
                        Heat.log(('event=blade_heat_peak side=%d'):format(side))
                    end
                end
            else
                hand.idleSince = hand.idleSince + dt
                if hand.idleSince > Heat.GRACE_BEFORE_RESET then hand.slideTime = 0 end
                if hand.heat > 0 then
                    hand.heat = math.max(0, hand.heat - dt * (.65 + .70 * hand.heat) / Heat.COOL_DURATION)
                end
            end
            if hand.heat <= Heat.STOP_THRESHOLD then
                hand.heat = 0
                if hand.reportedHot then Heat.log(('event=blade_heat_cooled side=%d'):format(side)) end
                hand.reportedHot, hand.reportedWhite = false, false
            end
            if hand.heat == 0 or hand.heat > previousHeat then
                hand.resumeCooling = false
            elseif not visible or ctx.materialReady and not ctx.materialReady[side] then
                hand.resumeCooling = true
            end
            if hand.heat >= .35 and self.deps.evaporateBlood then
                local bLvl = self.deps.bloodLevel and self.deps.bloodLevel(side,sword) or 0
                if bLvl >= .12 and hand.heat >= .45 and not wet and self.steamSound and self.deps.playSound
                    and self.time >= (hand.boilSoundAt or 0) then
                    pcall(self.deps.playSound, ctx.player, self.steamSound)
                    hand.boilSoundAt = self.time + 4.0
                    Heat.log(('event=blade_heat_boil_blood side=%d heat=%.2f blood=%.2f'):format(side, hand.heat, bLvl))
                end
                pcall(self.deps.evaporateBlood, side, dt * .18 * hand.heat, sword)
            end
            updateLight(self, hand, ctx, side, deployed, dt)
            if not ctx.katana or ctx.katana.side~=side then updateMaterial(self, hand, side, visible, ctx) end

            local along,resource=nil,self.res
            if sword and self.plumes then
                -- Zone chaude croissante, toujours en retrait de la pointe.
                local stage=hand.heat>=.81 and 3 or hand.heat>=.56 and 2 or 1
                along=stage==3 and .74 or stage==2 and .82 or .88
                resource=self.plumes[stage]
            end
            local pose = deployed and not wet and hand.heat >= (hand.fx and .16 or .25)
                and resolvePose(self, ctx.weapon, side, blade,along)
            updateSmoke(self,hand,pose,side,dt,resource)
        end
        local active = self.hands[1].heat >= Heat.BURN_MIN or self.hands[2].heat >= Heat.BURN_MIN
        for side, hand in ipairs(self.hands) do
            publishStrike(self, hand, side, ctx, ctx.blades and ctx.blades[side],
                active and not isThermal(side) and ctx.visible ~= false and ctx.deployed and ctx.deployed[side])
        end
    end
    return m
end

return Heat
