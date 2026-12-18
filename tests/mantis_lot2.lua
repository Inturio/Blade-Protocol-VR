-- Tests unitaires hors jeu du Lot 2 : world_surface.lua (matériaux, rayures continues, destructibles, pneus)
-- et impale.lua (empalement vivant, cadavres portés, têtes/membres en brochette PxD6Joint, démembrement 3D).
-- Usage : lua tests/mantis_lot2.lua red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis
local path = assert(arg[1])
package.path = path .. '/?.lua;' .. package.path
local count = 0
local function check(label, ok) assert(ok, label); count = count + 1 end

-- Mocks minimaux REDengine / CET
CName = {new = function(name) return name end}
NameToString = function(n) return tostring(n) end
Vector4 = {new = function(x, y, z, w) return {x=x, y=y, z=z, w=w} end}
FxResource = {new = function() return {} end}
WorldTransform = {
    new = function() return {} end,
    SetPosition = function(t, p) t.pos = p end,
    SetOrientation = function(t, q) t.rot = q end,
    GetWorldPosition = function(t) return t.pos end,
}
WorldPosition = {ToVector4 = function(p) return p end}
Quaternion = {BuildFromDirectionVector = function(d, u) return {d=d, u=u} end}
function CreateForceRagdollEvent(reason) return {class='ForceRagdoll', reason=reason} end

local spawnedFx, killedFx = {}, 0
local rayHit = nil
Game = {
    GetFxSystem = function()
        return {
            SpawnEffect = function(_, res, pose)
                local inst = {effect = res.effect, pos = pose.pos, rot = pose.rot, killed = false, updates = 0, bb = {}}
                function inst:UpdateTransform(newPose)
                    self.pos = newPose and newPose.pos or self.pos
                    self.rot = newPose and newPose.rot or self.rot
                    self.updates = self.updates + 1
                end
                function inst:SetBlackboardValue(name, val)
                    self.bb[tostring(name)] = val
                end
                function inst:BreakLoop()
                    self.loopBroken = true
                end
                function inst:Kill()
                    if not self.killed then
                        self.killed = true
                        killedFx = killedFx + 1
                    end
                end
                spawnedFx[#spawnedFx + 1] = inst
                return inst
            end
        }
    end,
    GetSpatialQueriesSystem = function()
        return {
            SyncRaycastByQueryPreset = function()
                if rayHit then return true, rayHit end
                return false, nil
            end,
            SyncRaycastByCollisionGroup = function()
                if rayHit then return true, rayHit end
                return false, nil
            end,
        }
    end,
}

local Surface = require('world_surface')
local Impale = require('impale')

-- =========================================================================
-- 1. world_surface.lua : classification, rayures continues, étincelles, pneus/destructibles
-- =========================================================================
check('classify metal_car', Surface.classify('metal_car') == 'metal_car')
check('classify metal painted', Surface.classify('metal_painted') == 'metal')
check('classify concrete/asphalt', Surface.classify('asphalt') == 'concrete' and Surface.classify('concrete') == 'concrete')
check('classify wood', Surface.classify('wood_tree') == 'wood')
check('classify glass', Surface.classify('glass_car') == 'glass' and Surface.classify('plexiglass') == 'glass')
check('classify plastic', Surface.classify('plastic_electronics') == 'plastic')
check('classify rubber/tire', Surface.classify('tire_car') == 'rubber')
check('classify fabric', Surface.classify('upholstery_car') == 'fabric')
check('classify flesh', Surface.classify('character_flesh') == 'flesh')
check('classify fallback', Surface.classify('unknown_mat') == 'default')

-- 26 : lame plantée dans un mur, selon sa matière.
do
    local function bite(name) return Surface.stabOf(name).depth end
    check('26 une pointe cachée dans toutes les matières', bite('metal_solid') >= .04 and bite('unknown_mat') >= .04)
    check('26 le bois cède plus que la brique, la brique plus que le béton, le béton plus que le métal',
        bite('wood_solid') > bite('brick') and bite('brick') > bite('concrete') and bite('concrete') > bite('metal_solid'))
    check('26 le sable et le tissu cèdent le plus', bite('sand') > bite('wood') and bite('upholstery_car') > bite('wood'))
    check('26 rien dans un corps', bite('character_flesh') == 0)
    local cues = {}
    local surf = Surface.new({playSound = function(_, cue) cues[#cues + 1] = tostring(cue) end})
    surf:init()
    spawnedFx = {}
    local hit = {point = {x = 1, y = 2, z = 1.2}, normal = {x = 0, y = -1, z = 0}, material = 'wood_solid'}
    check('26 bois : éclats et entaille', surf:stab({}, hit, {x = 0, y = 1, z = 0}) == 'wood' and #spawnedFx == 2
        and spawnedFx[1].effect == 'base\\fx\\weapons\\impacts\\wood\\melee\\imp_wood_refl_katana.effect'
        and spawnedFx[2].effect == 'base\\fx\\weapons\\impacts\\wood\\melee\\imp_wood_decal_knife.effect')
    hit.material = 'brick'
    spawnedFx = {}
    check('26 brique : sa poussière', surf:stab({}, hit, {x = 0, y = 1, z = 0}) == 'brick'
        and spawnedFx[1].effect == 'base\\fx\\weapons\\impacts\\brick\\imp_brick_refl.effect'
        and spawnedFx[2].effect == 'base\\fx\\weapons\\impacts\\brick\\imp_brick_decal.effect')
    hit.material = 'metal_solid'
    spawnedFx = {}
    check('26 métal : étincelles', surf:stab({}, hit, {x = 0, y = 1, z = 0}) == 'metal'
        and spawnedFx[1].effect == 'base\\fx\\weapons\\impacts\\metal\\melee\\imp_metal_refl_katana.effect')
    check('26 le son change avec la matière', #cues == 3 and cues[1] ~= cues[3])
    hit.material = 'character_flesh'
    spawnedFx = {}
    check('26 aucune entaille dans un corps', surf:stab({}, hit, {x = 0, y = 1, z = 0}) == nil and #spawnedFx == 0)
    surf:shutdown()
end

do
    local sounds, haptics, strikes = {}, {}, {}
    local surf = Surface.new({
        playSound = function(_, cue) sounds[#sounds + 1] = cue end,
        hapticPulse = function(side, amp, ms) haptics[#haptics + 1] = {side=side, amp=amp, ms=ms} end,
    })
    surf:init()
    local strikeCode = 2
    local player = {
        PCOMantisWorldStrike = function(_, w, a, b, strong)
            strikes[#strikes + 1] = {w=w, a=a, b=b, strong=strong}
            return strikeCode
        end
    }
    local weapon = {id='mantis'}

    -- Un contact frontal peut toucher un destructible sans graver de rayure.
    spawnedFx = {}
    rayHit = {position={x=0, y=1, z=1}, normal={x=0, y=-1, z=0}, material='wood'}
    local b0 = {base={x=0, y=0.6, z=1}, tip={x=0, y=0.95, z=1}}
    local b1 = {base={x=0, y=0.65, z=1}, tip={x=0, y=1.02, z=1}}
    surf:update({player=player, weapon=weapon, blades={b1, nil}, prevBlades={b0, nil}, deployed={true, false},
        dt=0.02, now=1.0, touching={true, false}, lastFleshHit={0, 0}, bladeClash=false})
    check('wood impact without sliding leaves no scratch or spark', #spawnedFx == 0)
    check('fast strike triggers PCOMantisWorldStrike on destructible', #strikes == 1 and strikes[1].strong == true)
    surf:clearHands()
    surf:update({player=player, weapon=weapon, blades={b1}, prevBlades={b0}, deployed={true},
        dt=.02, now=1.5, touching={true}, strikeSpeeds={0,0}})
    check('fast solver movement with stationary controller never dispatches a world attack', #strikes == 1)

    -- Rayure continue sur carrosserie voiture (metal_car) : impact + rayure katana + étincelles !
    spawnedFx = {}
    rayHit = {position={x=0, y=1, z=1}, normal={x=0, y=-1, z=0}, material='metal_car'}
    surf:clearHands()
    surf:update({player=player, weapon=weapon, blades={b1, nil}, prevBlades={b0, nil}, deployed={true, false},
        dt=0.02, now=2.0, touching={true, false}, lastFleshHit={0, 0}, bladeClash=false})
    check('initial car body contact leaves no scratch', #spawnedFx == 0)

    -- Glissement de 16 cm le long de la même portière -> rayure continue (katana decal).
    local strikesBeforeDrag = #strikes
    local prevFxCount = #spawnedFx
    rayHit = {position={x=0.16, y=1, z=1}, normal={x=0, y=-1, z=0}, material='metal_car'}
    local b2 = {base={x=0.16, y=0.65, z=1}, tip={x=0.16, y=1.02, z=1}}
    surf:update({player=player, weapon=weapon, blades={b2, nil}, prevBlades={b1, nil}, deployed={true, false},
        dt=0.04, now=2.30, touching={true, false}, lastFleshHit={0, 0}, bladeClash=false})
    check('continuous scrape along car door samples five short tangent decals and a spark',
        #spawnedFx == prevFxCount + 6
        and spawnedFx[prevFxCount + 1].effect:find('imp_metal_car_decal_knife', 1, true) ~= nil
        and spawnedFx[prevFxCount + 1].rot.d.z > .99 and spawnedFx[prevFxCount + 1].rot.u.y < -.99)
    check('dragging or resting blade across car door never repeats world strikes on the same face',
        #strikes == strikesBeforeDrag)

    do
        -- Frottement à 0,90 m/s sans prise au mur, à la cadence du casque.
        local sword={side=2,element='physical',weapon=weapon}
        local heat=require('blade_heat').new({})
        local surface=Surface.new()
        local before=b1
        for tick=1,60 do
            local x,now=tick*.01,10+tick/90
            rayHit={position={x=x,y=1,z=1},normal={x=0,y=-1,z=0},material='metal_car'}
            local edge={base={x=x,y=.65,z=1},tip={x=x,y=1.02,z=1}}
            surface:update({player=player,katana=sword,blades={[2]=edge},prevBlades={[2]=before},
                deployed={false,true},dt=1/90,now=now,touching={false,true},strikeSpeeds={0,0}})
            local v=surface:frictionSpeed(2,now)
            heat:update({player=player,katana=sword,blades={[2]=edge},deployed={false,true},
                dt=1/90,sliding={false,v>0},slideSpeeds={0,v}})
            before=edge
        end
        local peak=heat:heat(2)
        check('scraping a katana at 90 Hz crosses the first visible heat stage on the correct side',
            peak>.0625 and heat:heat(1)==0 and surface:frictionSpeed(2,11)==0)
        for _=1,90 do heat:update({player=player,katana=sword,deployed={false,true},dt=1/90}) end
        check('katana cools off when contact ends',heat:heat(2)<peak)
        local beforeFx=#spawnedFx
        for _=1,70 do
            heat:update({player=player,katana=sword,blades={[2]=before},deployed={false,true},
                dt=.02,sliding={false,true},slideSpeeds={0,1.8}})
        end
        local p=spawnedFx[beforeFx+1]
        local q=spawnedFx[#spawnedFx]
        check('plume starts at the tip and extends towards the grip',
            p.effect=='pco_vr\\katana\\tip_smoke.effect' and p.rot.d.y>.99 and
            q.pos.y<=p.pos.y and q.pos.y>=before.base.y+(before.tip.y-before.base.y)*.739)
        for j=beforeFx+1,#spawnedFx-1 do check('no overlapping smoke loops',spawnedFx[j].loopBroken) end
        heat:shutdown()
        check('holster stops the smoke loop',q.loopBroken)
    end
    -- Anti-coups-répétés sur carrosserie de voiture (instance isolée) :
    -- 1) Lame posée doucement puis remuée/appuyée à 1,35 m/s sur la portière sans décoller -> 0 coup !
    -- 2) Coup franc d'entrée puis 6 images maintenues/vibrées à 1,50 m/s -> 1 SEUL coup, puis 1 autre après retrait !
    do
        local carStrikes = #strikes
        local carSurf = Surface.new()
        carSurf:init()
        rayHit = {position={x=0, y=1, z=1}, normal={x=0, y=-1, z=0}, material='metal_car'}
        local rest0 = {base={x=0, y=0.65, z=1}, tip={x=0, y=1.00, z=1}}
        local rest1 = {base={x=0, y=0.652, z=1}, tip={x=0, y=1.002, z=1}}
        carSurf:update({player=player, weapon=weapon, blades={rest1}, prevBlades={rest0}, deployed={true},
            dt=0.02, now=1.0, touching={true}})
        for k = 1, 15 do
            local x = (k % 2 == 0) and 0.025 or 0.0
            local y = 1.00 + ((k % 2 == 0) and 0.010 or 0.0)
            local curB = {base={x=x, y=y - 0.35, z=1}, tip={x=x, y=y, z=1}}
            local prevB = {base={x=0, y=0.65, z=1}, tip={x=0, y=1.00, z=1}}
            rayHit = {position={x=x, y=1, z=1}, normal={x=0, y=-1, z=0}, material='metal_car'}
            carSurf:update({player=player, weapon=weapon, blades={curB}, prevBlades={prevB}, deployed={true},
                dt=0.02, now=1.02 + k * 0.03, touching={true}, strikeSpeeds={1.35, 0}})
        end
        check('resting blade on car door and wiggling it never triggers repeated damage hits', #strikes == carStrikes)
        -- Retrait hors surface puis vrai coup franc -> exactement 1 coup (pas 2+) même si la lame reste posée ensuite.
        rayHit = nil
        carSurf:update({player=player, weapon=weapon, blades={{base={x=0,y=0.5,z=1}, tip={x=0,y=0.85,z=1}}},
            prevBlades={rest1}, deployed={true}, dt=0.02, now=1.60, touching={false}})
        rayHit = {position={x=0, y=1, z=1}, normal={x=0, y=-1, z=0}, material='metal_car'}
        carSurf:update({player=player, weapon=weapon, blades={b1}, prevBlades={b0}, deployed={true},
            dt=0.02, now=1.90, touching={true}})
        for k = 1, 6 do
            carSurf:update({player=player, weapon=weapon, blades={b1}, prevBlades={b0}, deployed={true},
                dt=0.02, now=1.90 + k * 0.25, touching={true}, strikeSpeeds={1.50, 0}})
        end
        check('fresh strong impact on car fires exactly one world strike until blade lifts off',
            #strikes == carStrikes + 1)
    end
    rayHit = {position={x=0.16, y=1, z=1}, normal={x=0, y=-1, z=0}, material='metal_car'}
    prevFxCount = #spawnedFx
    rayHit.position = {x=.32, y=1, z=1.16}
    surf:update({player=player, blades={b2}, prevBlades={b2}, deployed={true},
        dt=.02, now=2.33, touching={true}})
    check('raycast drift from a stationary blade leaves no scratch', #spawnedFx == prevFxCount)

    local old = b2
    for i, dir in ipairs({{x=0, z=1}, {x=1, z=1}}) do
        local newBlade = {base={x=old.base.x + .12*dir.x, y=old.base.y, z=old.base.z + .12*dir.z},
            tip={x=old.tip.x + .12*dir.x, y=old.tip.y, z=old.tip.z + .12*dir.z}}
        rayHit.position = {x=old.tip.x, y=1, z=old.tip.z}
        surf:clearHands()
        surf:update({player=player, blades={old}, prevBlades={old}, deployed={true},
            dt=.03, now=2.4+i*.1, touching={true}})
        local before = #spawnedFx
        rayHit.position = {x=newBlade.tip.x, y=1, z=newBlade.tip.z}
        surf:update({player=player, blades={newBlade}, prevBlades={old}, deployed={true},
            dt=.03, now=2.43+i*.1, touching={true}})
        local across = spawnedFx[before + 1] and spawnedFx[before + 1].rot.d
        check('vertical and diagonal scratches follow the surface travel', across and across.x < -.69
            and math.abs(across.z + dir.x*across.x) < .01)
        old = newBlade
    end

    -- Pneu de voiture (code 3) : crevaison + décal caoutchouc sans étincelles.
    spawnedFx, strikes, strikeCode = {}, {}, 3
    surf:clearHands()
    rayHit = {position={x=0.5, y=1, z=0.35}, normal={x=0, y=-1, z=0}, material='tire_car'}
    local t0 = {base={x=0.5, y=0.6, z=0.35}, tip={x=0.5, y=0.95, z=0.35}}
    local t1 = {base={x=0.5, y=0.65, z=0.35}, tip={x=0.5, y=1.02, z=0.35}}
    surf:update({player=player, weapon=weapon, blades={t1, nil}, prevBlades={t0, nil}, deployed={true, false},
        dt=0.02, now=3.0, touching={true, false}, lastFleshHit={0, 0}, bladeClash=false})
    check('tire strike pops tire without leaving a scratch at first contact',
        #spawnedFx == 0 and #strikes == 1)

    -- Chair (flesh) ignorée par world_surface (jamais de décal mural sur un PNJ).
    spawnedFx, strikes = {}, {}
    surf:clearHands()
    rayHit = {position={x=0, y=1, z=1}, normal={x=0, y=-1, z=0}, material='character_flesh'}
    surf:update({player=player, weapon=weapon, blades={b1, nil}, prevBlades={b0, nil}, deployed={true, false},
        dt=0.02, now=4.0, touching={true, false}, lastFleshHit={0, 0}, bladeClash=false})
    check('flesh surface never receives wall decals or world strikes', #spawnedFx == 0 and #strikes == 0)

    spawnedFx = {}
    surf:clearHands()
    local radius = .04
    local previous
    for i = 0, 72 do
        local angle = i * 2 * math.pi / 72
        local x, z = radius * math.cos(angle), 1 + radius * math.sin(angle)
        local blade = {base={x=x, y=.65, z=z}, tip={x=x, y=1, z=z}}
        rayHit = {position={x=x, y=1, z=z}, normal={x=0, y=-1, z=0}, material='concrete'}
        surf:update({player=player, blades={blade}, prevBlades={previous}, deployed={true},
            dt=1/72, now=4.5+i/72, touching={true}})
        previous = blade
    end
    check('a closed circle smaller than the old mark spacing still leaves a full track',
        #spawnedFx >= 7 and #spawnedFx <= 9)
    for _, mark in ipairs(spawnedFx) do
        local x, z = mark.pos.x, mark.pos.z-1
        check('short marks follow the tip around the circle with the decal normal facing the wall',
            math.abs(math.sqrt(x*x+z*z)-radius) < .002 and mark.rot.u.y < -.99
            and math.abs(mark.rot.d.x*z-mark.rot.d.z*x) < .003
            and mark.effect == 'base\\fx\\weapons\\impacts\\concrete\\melee\\imp_concrete_decal_knife.effect')
    end

    local originalQueries = Game.GetSpatialQueriesSystem
    local function castWall(_, from, to)
        if from.y >= 1 or to.y < 1 then return false end
        local t = (1-from.y)/(to.y-from.y)
        return true, {position={x=from.x+(to.x-from.x)*t, y=1, z=from.z+(to.z-from.z)*t},
            normal={x=0, y=-1, z=0}, material='metal'}
    end
    Game.GetSpatialQueriesSystem = function()
        return {SyncRaycastByQueryPreset=castWall, SyncRaycastByCollisionGroup=castWall}
    end
    local interrupted = Surface.new()
    spawnedFx = {}
    for i = 0, 4 do
        local x = i*.016
        local solvedY = i%2 == 0 and 1 or .93
        local blade = {base={x=x, y=solvedY-.35, z=1}, tip={x=x, y=solvedY, z=1}}
        interrupted:update({player=player, blades={blade}, pathBlades={{tip={x=x, y=1.02, z=1}}},
            deployed={true}, dt=.02, now=5+i*.02, touching={i%2 == 0}})
    end
    check('real wall queries preserve a dragged line across short solver rebounds',
        #interrupted.marks == 2 and math.abs(interrupted.marks[2].pos.x-.064) < .002)
    interrupted:update({player=player, blades={{base={x=.12,y=.6,z=1}, tip={x=.12,y=.97,z=1}}},
        pathBlades={{tip={x=.12,y=.9,z=1}}}, deployed={true}, dt=.02, now=5.1, touching={true}})
    check('withdrawing the controller ends the mark even before the solver reaches the hand', #interrupted.marks == 2)

    -- Test anti-tremblement : lame posée immobile sur un mur mais tremblant +/- 1,4 cm pendant 100 images ->
    -- ZERO rayure, ZERO son continu, ZERO étincelle, ZERO haptique !
    local tremorSounds, tremorHaptics = {}, {}
    local tremorSurf = Surface.new({
        playSound = function(_, cue) tremorSounds[#tremorSounds + 1] = cue end,
        hapticPulse = function(side, amp, ms) tremorHaptics[#tremorHaptics + 1] = {side=side, amp=amp, ms=ms} end,
    })
    tremorSurf:init()
    spawnedFx = {}
    for i = 0, 100 do
        local jitterX = (i % 2 == 0) and .013 or -.013
        local jitterZ = (i % 3 == 0) and .006 or -.006
        local tip = {x=jitterX, y=1.0, z=1.0 + jitterZ}
        local blade = {base={x=jitterX, y=.65, z=1.0 + jitterZ}, tip=tip}
        tremorSurf:update({player=player, blades={blade}, pathBlades={{tip={x=jitterX, y=1.008, z=1.0 + jitterZ}}},
            deployed={true}, dt=.018, now=6.0 + i * .018, touching={true}})
    end
    check('stationary trembling blade on wall produces zero scratches, sounds, sparks or haptics',
        #spawnedFx == 0 and #tremorSounds == 0 and #tremorHaptics == 0)

    -- Glissement volontaire après appui -> rayures + son ; puis arrêt avec tremblement -> arrêt immédiat !
    for i = 1, 10 do
        local x = i * .016
        local blade = {base={x=x, y=.65, z=1.0}, tip={x=x, y=1.0, z=1.0}}
        tremorSurf:update({player=player, blades={blade}, pathBlades={{tip={x=x, y=1.01, z=1.0}}},
            deployed={true}, dt=.02, now=8.0 + i * .02, touching={true}})
    end
    local marksAfterDrag, soundsAfterDrag = #tremorSurf.marks, #tremorSounds
    check('deliberate drag after resting produces clean scratches and scrape sound',
        marksAfterDrag >= 4 and soundsAfterDrag >= 1)
    for i = 1, 60 do
        local jitterX = .16 + ((i % 2 == 0) and .008 or -.008)
        local blade = {base={x=jitterX, y=.65, z=1.0}, tip={x=jitterX, y=1.0, z=1.0}}
        tremorSurf:update({player=player, blades={blade}, pathBlades={{tip={x=jitterX, y=1.008, z=1.0}}},
            deployed={true}, dt=.018, now=8.25 + i * .018, touching={true}})
    end
    check('stopping after a drag silences scratches and scrape sound immediately despite hand tremor',
        #tremorSurf.marks == marksAfterDrag and #tremorSounds == soundsAfterDrag)

    -- Test bidirectionnel : gauche->droite PUIS retour droite->gauche, et haut->bas PUIS bas->haut + lame oblique !
    local biSurf = Surface.new()
    biSurf:init()
    spawnedFx = {}
    -- Aller gauche -> droite
    for i = 0, 8 do
        local x = i * .018
        local blade = {base={x=x, y=.65, z=1.0}, tip={x=x, y=1.0, z=1.0}}
        biSurf:update({player=player, blades={blade}, pathBlades={{tip={x=x, y=1.01, z=1.0}}},
            deployed={true}, dt=.02, now=10.0 + i * .02, touching={true}})
    end
    local marksLR = #biSurf.marks
    check('left-to-right drag produces wall scratches', marksLR >= 3)
    -- Retour immédiat droite -> gauche (sens inverse !)
    for i = 1, 8 do
        local x = .144 - i * .018
        local blade = {base={x=x, y=.65, z=1.0}, tip={x=x, y=1.0, z=1.0}}
        biSurf:update({player=player, blades={blade}, pathBlades={{tip={x=x, y=1.01, z=1.0}}},
            deployed={true}, dt=.02, now=10.18 + i * .02, touching={true}})
    end
    local marksRL = #biSurf.marks
    check('immediate right-to-left reverse drag produces wall scratches symmetrically', marksRL >= marksLR + 3)
    -- Haut -> bas puis retour bas -> haut
    biSurf:clearHands()
    for i = 0, 8 do
        local z = 1.40 - i * .018
        local blade = {base={x=0, y=.65, z=z}, tip={x=0, y=1.0, z=z}}
        biSurf:update({player=player, blades={blade}, pathBlades={{tip={x=0, y=1.01, z=z}}},
            deployed={true}, dt=.02, now=11.0 + i * .02, touching={true}})
    end
    local marksTD = #biSurf.marks
    check('top-to-bottom drag produces vertical scratches', marksTD >= marksRL + 3)
    for i = 1, 8 do
        local z = 1.256 + i * .018
        local blade = {base={x=0, y=.65, z=z}, tip={x=0, y=1.0, z=z}}
        biSurf:update({player=player, blades={blade}, pathBlades={{tip={x=0, y=1.01, z=z}}},
            deployed={true}, dt=.02, now=11.18 + i * .02, touching={true}})
    end
    check('bottom-to-top reverse drag produces vertical scratches', #biSurf.marks >= marksTD + 3)

    -- Lame parallèle au mur (revers) : base->tip ne coupe pas y=1, mais pushDir = rawTip - cur.tip trouve le mur !
    biSurf:clearHands()
    local beforePar = #biSurf.marks
    for i = 0, 8 do
        local x = .50 - i * .018
        local blade = {base={x=x + .35, y=.995, z=1.0}, tip={x=x, y=.995, z=1.0}}
        biSurf:update({player=player, blades={blade}, pathBlades={{tip={x=x, y=1.015, z=1.0}}},
            deployed={true}, dt=.02, now=12.0 + i * .02, touching={true}})
    end
    check('blade parallel to wall in reverse still scratches via PhysX push direction', #biSurf.marks >= beforePar + 3)
    -- Silence total de world_surface près d'un cadavre ou pendant qu'un corps est empalé sur la lame.
    local corpseSounds = {}
    local quietSurf = Surface.new({playSound = function(_, cue) corpseSounds[#corpseSounds + 1] = cue end})
    quietSurf:init()
    for i = 0, 6 do
        local x = i * .03
        local blade = {base={x=x, y=.65, z=1.0}, tip={x=x, y=1.0, z=1.0}}
        quietSurf:update({player=player, blades={blade}, pathBlades={{tip={x=x, y=1.01, z=1.0}}},
            deployed={true}, dt=.02, now=13.0 + i * .02, touching={true}, nearCorpse={true}})
        quietSurf:update({player=player, blades={blade}, pathBlades={{tip={x=x, y=1.01, z=1.0}}},
            deployed={true}, dt=.02, now=13.2 + i * .02, touching={true}, skewerActive={true}})
    end
    check('world_surface stays completely silent near a corpse or while impaling a body',
        #quietSurf.marks == 0 and #corpseSounds == 0)

    Game.GetSpatialQueriesSystem = originalQueries

    local oldRotation = Quaternion.BuildFromDirectionVector
    Quaternion.BuildFromDirectionVector = function() error('mock rejected orientation') end
    surf:clearHands()
    spawnedFx = {}
    rayHit = {position={x=0, y=1, z=1}, normal={x=0, y=-1, z=0}, material='concrete'}
    surf:update({player=player, blades={b1}, prevBlades={b0}, deployed={true}, dt=.02, now=5.6, touching={true}})
    rayHit.position = {x=.16, y=1, z=1}
    surf:update({player=player, blades={b2}, prevBlades={b1}, deployed={true}, dt=.02, now=5.62, touching={true}})
    check('a rejected decal orientation leaves no vertical mark but preserves scrape sparks',
        #spawnedFx == 1 and spawnedFx[1].effect:find('imp_metal_refl_', 1, true) and surf.orientationWarned)
    Quaternion.BuildFromDirectionVector = oldRotation

    -- Cap de 256 décals et libération propre à shutdown.
    surf:clearHands()
    for i = 1, Surface.MAX_MARKS + 8 do
        surf:clearHands()
        rayHit = {position={x=0, y=1, z=1}, normal={x=0, y=-1, z=0}, material='concrete'}
        surf:update({player=player, weapon=weapon, blades={b1, nil}, prevBlades={b0, nil}, deployed={true, false},
            dt=0.02, now=5.0 + i * 0.1, touching={true, false}})
        rayHit.position = {x=.16, y=1, z=1}
        surf:update({player=player, blades={b2}, prevBlades={b1}, deployed={true},
            dt=.04, now=5.04+i*.1, touching={true}})
    end
    check('decal pool stays bounded at MAX_MARKS=256', #surf.marks == Surface.MAX_MARKS and Surface.MAX_MARKS == 256)
    local beforeKill = killedFx
    surf:shutdown()
    check('shutdown kills every active decal and spark', #surf.marks == 0 and #surf.sparks == 0 and killedFx >= beforeKill + Surface.MAX_MARKS)
end

-- =========================================================================
-- 2. impale.lua : estoc, empalement vivant, portage cadavre, brochette têtes, démembrement 3D
-- =========================================================================
do
    local isT, ax, spd = Impale.isThrust({x=0, y=0, z=1}, {x=0, y=0.4, z=1}, {x=0, y=0.04, z=0}, 0.02)
    check('axial thrust at 2 m/s detected', isT == true and ax and ax.y > 0.99 and spd >= 1.99)
    local isSlash = Impale.isThrust({x=0, y=0, z=1}, {x=0, y=0.4, z=1}, {x=0.08, y=0, z=0}, 0.02)
    check('lateral slash is NOT detected as thrust', isSlash == false)
    local initStroke = Impale.thrustSample({x=0,y=0,z=1}, {x=0,y=.4,z=1}, {x=0,y=.025,z=0}, .02, 2)
    check('a raw forward thrust stays armed briefly despite the tip stopping on a body',
        initStroke and Impale.thrustSample({x=0,y=0,z=1}, {x=0,y=.4,z=1}, {x=0,y=0,z=0}, .02, 2.08, initStroke))
    check('a real retreat cancels thrust acquisition immediately',
        not Impale.thrustSample({x=0,y=0,z=1}, {x=0,y=.4,z=1}, {x=0,y=-.012,z=0}, .02, 2.08, initStroke))

    -- Cadavre allongé au sol : pickCorpsePart sélectionne le membre exact par os 3D (Head vs RightForeArm vs LegLeft).
    local lyingCorpse = {
        dead = true, ragdoll = true, events = {},
        GetSlotComponent = function()
            return {
                GetSlotTransform = function(_, slot)
                    local map = {
                        Head         = {pos={x=0.0, y=1.8, z=0.15}},
                        LeftForeArm  = {pos={x=-0.4, y=1.3, z=0.15}},
                        RightForeArm = {pos={x=0.4, y=1.3, z=0.15}},
                        LegLeft      = {pos={x=-0.2, y=0.3, z=0.15}},
                        LegRight     = {pos={x=0.2, y=0.3, z=0.15}},
                    }
                    return map[slot] ~= nil, map[slot]
                end
            }
        end,
        GetWorldPosition = function() return {x=0, y=1.0, z=0.15} end,
        IsDead = function(self) return self.dead end,
        IsRagdolling = function(self) return self.ragdoll end,
        QueueEvent = function(self, e) self.events[#self.events + 1] = e end,
    }
    check('lying corpse head pick', Impale.pickCorpsePart(lyingCorpse, {x=0.02, y=1.78, z=0.18}, {}) == Impale.PARTS.HEAD)
    check('lying corpse right arm pick', Impale.pickCorpsePart(lyingCorpse, {x=0.38, y=1.31, z=0.16}, {}) == Impale.PARTS.RIGHT_ARM)
    check('lying corpse skips already severed head',
        Impale.pickCorpsePart(lyingCorpse, {x=0.02, y=1.78, z=0.18}, {[Impale.PARTS.HEAD]=true}) ~= Impale.PARTS.HEAD)

    -- Intégration complète impale.lua
    local holds, impaleReqs, unimpales, impulses, dismembers, livingCalls, moves, impSounds, impStrikes, livingRel =
        {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
    local pxCounts = {[0]=0, [1]=0}
    local imp = Impale.new({
        playSound = function(_, cue) impSounds[#impSounds + 1] = cue end,
        hapticPulse = function() end,
        holdBlade = function(_, s, m) holds[#holds + 1] = {s=s, m=m} end,
        bloodFx = function() end,
        onImpaleStrike = function(_, _, _, _, _, _, _, reason) impStrikes[#impStrikes + 1] = reason end,
        onLivingReleased = function(k, s) livingRel[#livingRel + 1] = {k=k, s=s} end,
        physxImpale = function(s, pt, dir, cap, proxy, body)
            impaleReqs[#impaleReqs + 1] = {s=s, pt=pt, dir=dir, cap=cap, proxy=proxy, body=body}
            return pxCounts[s]
        end,
        physxUnimpale = function(s) unimpales[#unimpales + 1] = s; return true end,
        physxImpaleCount = function(s) return pxCounts[s] end,
        physxImpulse = function(pt, v, r) impulses[#impulses + 1] = {pt=pt, v=v, r=r}; return true end,
    })
    local player = {
        PCOMantisDismemberCorpse = function(_, npc, part, pt)
            dismembers[#dismembers + 1] = {npc=npc, part=part, pt=pt}
            return true
        end,
        PCOMantisImpaleLiving = function(_, npc, en, kill)
            livingCalls[#livingCalls + 1] = {npc=npc, en=en, kill=kill}
            if kill then npc.dead = true; npc.ragdoll = true end
            return true
        end,
        PCOMantisMoveImpaledLiving = function(_, npc, pos, yaw)
            moves[#moves + 1] = {npc=npc, pos=pos, yaw=yaw}
            return true
        end,
    }

    -- A. Coup tranchant rapide sur cadavre -> démembrement local 3D, sans poussée ni empalement.
    local slashBlade = {base={x=0, y=1.4, z=0.18}, tip={x=0, y=1.8, z=0.18}}
    local brush = imp:onCorpseContact(player, lyingCorpse, 'c1', 2, slashBlade.tip, slashBlade,
        {x=0.024, y=0, z=0}, 0.02, 9.0)
    check('light corpse contact never applies an impulse or impale', brush == nil and #impulses == 0 and #impaleReqs == 0)
    local mode = imp:onCorpseContact(player, lyingCorpse, 'c1', 2, {x=0, y=1.8, z=0.18}, slashBlade, {x=0.10, y=0, z=0}, 0.02, 10.0)
    check('fast transverse corpse slash dismembers the touched head and plays slash sound on player',
        mode == 'dismember' and #dismembers == 1 and dismembers[1].part == Impale.PARTS.HEAD and #impulses == 0
        and #impSounds == 1 and impSounds[1] == 'w_cyb_finisher_mantis01_hit_R')

    -- B. Empalement libre désactivé : un estoc sur cadavre, vivant ou membre ne déclenche JAMAIS de PxD6Joint ni FleshPin.
    impSounds = {}
    local modeImp = imp:onCorpseContact(player, lyingCorpse, 'c1', 2, {x=0, y=1.3, z=0.18}, slashBlade, {x=0, y=0.05, z=0}, 0.02, 10.5)
    check('corpse thrust never requests PxD6Joint impale or plays speculative audio',
        modeImp == nil and #impaleReqs == 0 and #impSounds == 0 and not imp:hasSkewer(2))

    local living = {
        dead = false, ragdoll = false,
        IsDead = function(self) return self.dead end,
        IsRagdolling = function(self) return self.ragdoll end,
        IsBoss = function() return false end,
        IsMaxTac = function() return false end,
        GetWorldPosition = function() return {x=0, y=1.5, z=0} end,
        GetWorldForward = function() return {x=0, y=-1, z=0} end,
    }
    local curL = {base={x=0, y=1.0, z=1.2}, tip={x=0, y=1.45, z=1.2}, wrist={x=0, y=.95, z=1.2}}
    local taken = imp:onLivingContact(player, living, 'e1', 1, {x=0, y=1.45, z=1.2}, curL, curL, {x=0, y=0.05, z=0}, 0.02, 20.0)
    check('free living impale is disabled so ordinary slashes stay crisp',
        taken == false and not imp:hasLiving(1) and not imp:yieldsNpc('e1', 1) and #livingCalls == 0)

    local prevR = {base={x=0, y=0.6, z=0.5}, tip={x=0, y=1.0, z=0.5}}
    local thrustR = {base={x=0, y=0.65, z=0.5}, tip={x=0, y=1.05, z=0.5}}
    imp:tick(player, {nil, thrustR}, {nil, prevR}, {false, true}, 0.02, 21.0)
    check('free air thrust near severed limbs never requests a skewer joint', #impaleReqs == 0 and not imp:hasSkewer(2))
    imp:releaseAll(player, 'test_end')
    check('releaseAll cleanly unimpales native fallback if needed', unimpales[#unimpales] == -1)
end

-- =========================================================================
-- 3. blade_blood.lua : gouttes de sang au sol et projection samouraï (chiburi)
-- =========================================================================
do
    local Blood = require('blade_blood')
    local oldQuaternionNew, oldQueries, oldGetMod = Quaternion.new, Game.GetSpatialQueriesSystem, GetMod
    Quaternion.new = function(i,j,k,r) return {i=i,j=j,k=k,r=r} end
    GetMod = function(name) return name == '##GoreRunners' and {} or nil end
    local sounds, buzzes = 0, {}
    local blood = Blood.new({
        playSound = function() sounds = sounds + 1 end,
        hapticPulse = function(side) buzzes[#buzzes+1] = side end,
    })
    local player = {}
    local function blade(x)
        return {base={x=x,y=.2,z=1.1}, tip={x=x,y=.6,z=1.1}}
    end
    local function update(now, cur, prev, raw, rawPrev, dt, lastFlesh)
        blood:update({player=player, now=now, dt=dt or .02, blades={blade(-.4),blade(cur)},
            prevBlades={blade(-.4),blade(prev)}, deployed={true,true}, lastFleshHit={0,lastFlesh or 0},
            rawHands={nil,raw and {x=raw,y=.2,z=1.1}}, prevRawHands={nil,rawPrev and {x=rawPrev,y=.2,z=1.1}}})
    end
    local obstacle, floor = nil, true
    local function ray(_, a, b)
        if obstacle and a.x < obstacle and b.x >= obstacle then
            local t = (obstacle-a.x)/(b.x-a.x)
            return true, {position={x=obstacle,y=a.y+(b.y-a.y)*t,z=a.z+(b.z-a.z)*t},
                normal={x=-1,y=0,z=0}, material='concrete'}
        end
        if floor and a.z > 0 and b.z <= 0 then
            return true, {position={x=a.x,y=a.y,z=0}, normal={x=0,y=0,z=1}, material='concrete'}
        end
        return false
    end
    Game.GetSpatialQueriesSystem = function()
        return {SyncRaycastByCollisionGroup=ray, SyncRaycastByQueryPreset=ray}
    end

    spawnedFx = {}
    blood:addBlood(2, .8, 1)
    update(1.40, 0, 0)
    check('ordinary drip uses one falling drop and delays the floor mark',
        #spawnedFx == 1 and spawnedFx[1].effect == Blood.FX_PATHS.fallingDrop and #blood.decals == 0)
    for i=1,20 do update(1.40+i*.03, 0, 0, nil, nil, .03) end
    check('drip leaves a small GoreRunners floor mark without changing the plugin',
        #blood.decals == 1 and spawnedFx[1].killed and blood.decals[1].instance.effect:find('gorerunners_droplets',1,true))
    check('a blade holds blood until the gesture or drying clears it', blood:level(2) >= .7 and blood:level(1) == 0)
    blood:shutdown()

    local function gesture(start, samples, lastFlesh)
        for i=2,#samples do
            update(start+(i-2)*.02, samples[i], samples[i-1], samples[i], samples[i-1], .02, lastFlesh)
        end
    end
    spawnedFx, obstacle, floor = {}, 1.15, false
    blood:addBlood(1, .80, 5)
    blood:addBlood(2, .80, 5)
    gesture(5.1, {0,.1,.2,.3,.3}, 5)
    check('combat grace suppresses even a strong flick', sounds == 0)
    gesture(7, {0,.075,.15,.22,.22})
    check('a slight arm movement at 3.75 m/s does not trigger shiburi', sounds == 0 and blood:level(2) >= .7)
    gesture(7.5, {0,.28,.28})
    check('an isolated tracking spike cannot trigger shiburi', sounds == 0)
    update(7.8, .14, 0, 0, 0)
    update(7.82, .28, .14, 0, 0)
    update(7.84, .28, .28, 0, 0)
    check('a moving computed blade with a still controller cannot trigger shiburi', sounds == 0)

    spawnedFx = {}
    local flying = blood.res.flyingBlood
    blood.res.flyingBlood = nil
    local spawnedMeshes, movedMeshes, removedMeshes, regularDrops = 0, 0, 0, 0
    blood.deps.world = {
        VRSpawnTemplate=function(path)
            if path:find('blood_drop_red',1,true) then regularDrops=regularDrops+1; return {hash=100+regularDrops} end
            assert(path:find('blood_flick_red',1,true)); spawnedMeshes=spawnedMeshes+1; return {hash=spawnedMeshes}
        end,
        VRSpawnedEntity=function(id) return id end,
        VREntitySetWorldTransform=function(id, tr)
            assert(tr.pos.x < obstacle)
            if id.hash < 100 then movedMeshes=movedMeshes+1 end
            return true
        end,
        VRSpawnDelete=function(id) if id.hash < 100 then removedMeshes=removedMeshes+1 end end,
    }
    gesture(8, {0,.10,.20,.30,.30})
    check('a deliberate directional flick cleans only the selected hand', sounds == 1 and buzzes[1] == 1
        and blood:level(2) == 0 and blood:level(1) > .65)
    check('the shiburi begins at the blade and has no immediate decal', spawnedMeshes == 1 and #spawnedFx == 0 and #blood.decals == 0)
    for i=1,22 do update(8.06+i*.022, .30, .30, .30, .30, .022) end
    local hits = 0
    for _, fx in ipairs(spawnedFx) do
        if fx.effect == Blood.GORERUNNER_PATHS.sweepWall then
            check('GoreRunner wall mark lands at the first obstacle', math.abs(fx.pos.x - (obstacle-.009)) < 1e-6)
            hits = hits + 1
        else
            check('only the tangent streak can accompany the impact', fx.effect == Blood.FX_PATHS.trailMark and fx.pos.x < obstacle)
        end
    end
    check('the directional trail shows four red droplets before a single main impact',
        hits == 1 and spawnedMeshes == 4 and movedMeshes >= 8 and removedMeshes == 4)
    blood:shutdown()
    blood.deps.world = nil
    blood.res.flyingBlood = flying

    obstacle, spawnedFx = nil, {}
    blood:addBlood(2, .75, 12)
    gesture(14, {0,.10,.20,.30,.30})
    check('native streak starts immediately from the blade with no decal', #spawnedFx == 1
        and spawnedFx[1].effect == Blood.FX_PATHS.flyingBlood
        and math.abs(spawnedFx[1].pos.x - .30) < 1e-6 and #blood.decals == 0)
    for i=1,34 do update(14.06+i*.022, .30, .30, .30, .30, .022) end
    check('one trail in open air does not invent an obstacle or a floor stain', sounds == 2 and #blood.decals == 0
        and blood.trails[2] == nil and blood:level(2) == 0)
    blood:shutdown()

    GetMod = function() return nil end
    blood = Blood.new()
    spawnedFx, floor = {}, true
    blood:addBlood(2, .8, 20)
    update(20.40, 0, 0)
    check('without GoreRunner the same visible drop starts before any mark',
        #spawnedFx == 1 and spawnedFx[1].effect == Blood.FX_PATHS.fallingDrop and #blood.decals == 0)
    for i=1,20 do update(20.40+i*.03, 0, 0, nil, nil, .03) end
    check('the vanilla drop uses only the single small mark on impact', #blood.decals == 1
        and blood.decals[1].instance.effect == Blood.FX_PATHS.dropMark and Blood.FX_PATHS.dropMark ~= Blood.FX_PATHS.drip)
    blood:shutdown()

    local flicks = 0
    blood = Blood.new({playSound=function() flicks = flicks + 1 end})
    floor = false
    blood:addBlood(2, .8, 24)
    gesture(26, {0,.20,.20,.20})
    check('a single controller jump below the maximum speed is still rejected', flicks == 0)
    gesture(27, {0,.079,.185,.217,.22,.22})
    check('a compact flick counts forward travel while the hand slows down', flicks == 1 and blood:level(2) == 0)
    blood:shutdown()

    do
        -- Rejeu de l'arrêt à 13 cm de l'image 18732, avec et sans gâchette.
        local short=Blood.new({})
        short:addBlood(2,1,25)
        local function flick(at,busy)
            local path={0,.065,.13,.13}
            for j=2,#path do
                local cur=blade(0)
                cur.katana=true
                short:update({player=player,now=at+j*.02,dt=.02,blades={[2]=cur},deployed={false,true},
                    katanaSide=2,katanaBusy=busy,rawHands={[2]={x=path[j],y=.2,z=1}},
                    prevRawHands={[2]={x=path[j-1],y=.2,z=1}}})
            end
        end
        flick(26.0,true)
        check('no chiburi during a katana dash input',short:level(2)>.9)
        flick(26.2,false)
        check('short sword flick cleans the entire edge',short:level(2)==0)
        short:shutdown()
    end
    blood:addBlood(2, .8, 30)
    local arc = {{x=0,z=0},{x=.075,z=0},{x=.169,z=0},{x=.193,z=.09},{x=.225,z=.16},{x=.225,z=.16}}
    for i=2,#arc do
        local a, b = arc[i-1], arc[i]
        blood:update({player=player, now=32+(i-2)*.02, dt=.02, blades={nil,blade(0)}, deployed={false,true},
            rawHands={nil,{x=b.x,y=.2,z=1+b.z}}, prevRawHands={nil,{x=a.x,y=.2,z=1+a.z}}})
        if i < #arc then check('turning without decelerating is not the end of the flick', flicks == 1) end
    end
    check('a curved flick triggers once on actual deceleration', flicks == 2)
    blood:shutdown()
    Quaternion.new, Game.GetSpatialQueriesSystem, GetMod = oldQuaternionNew, oldQueries, oldGetMod
end

-- =========================================================================
-- 4. blade_heat.lua : même maillage, apparence thermique réversible
-- =========================================================================
do
    local Heat = require('blade_heat')
    local blade = {base={x=-.2,y=.3,z=1.2}, tip={x=-.2,y=.7,z=1.2}}
    local otherBlade = {base={x=.2,y=.3,z=1.2}, tip={x=.2,y=.7,z=1.2}}
    local changes, stages, spent = {}, {}, 0
    local wet, waterPolls, steam, samples, player = false, 0, 0, {}, {}
    local left = {intensity=.03, SetIntensity=function(self, level)
        self.intensity = level
        changes[#changes+1] = level
    end}
    local right = {intensity=.02, SetIntensity=function() error('right blade was never heated') end}
    local originalBlade = {appearance='max_tac'}
    local discoverable, attached = true, true
    local hybridStages = {0, 0}
    local bloodLevel, effects = 0, {}
    local effectOwner = {PCOMantisFrictionEffect=function(_, event, board, amount)
        assert(event == 'pco_friction_left')
        effects[#effects+1] = amount
        if amount > 0 then return board or {} end
    end}
    local originalFx = Game.GetFxSystem
    Game.GetFxSystem = function()
        local spawn = originalFx()
        local origSpawn = spawn.SpawnEffect
        function spawn:SpawnEffect(resource, pose)
            local fx = origSpawn(self, resource, pose)
            function fx:IsValid() return self.updates > 0 end
            return fx
        end
        return spawn
    end
    local heat = Heat.new({
        findLight = function(_, _, side) return side == 1 and left or right end,
        waterAt = function(p, tip)
            assert(p == player)
            waterPolls = waterPolls + 1
            return wet and tip == blade.tip
        end,
        playSound = function(p, cue)
            assert(p == player and cue == 'w_gun_warden_mag_in_steam')
            steam = steam + 1
        end,
        publishStrike = function(p, side, w, geom, level)
            assert(p == player)
            if w then
                assert(geom == (side == 1 and blade or otherBlade))
                samples[side] = level
            else
                assert(not geom and level == 0)
                samples[side] = nil
            end
        end,
        evaporateBlood = function(side, amount) assert(side == 1); spent = spent + amount end,
        findBlades = function(_, _, side)
            if side == 2 then return {} end
            return discoverable and {{component=originalBlade, key=1, owner=effectOwner}} or {}
        end,
        bladeReady = function() return attached end,
        bloodLevel = function(side) return side == 1 and bloodLevel or 0 end,
        appearance = function(component) return component.appearance end,
        changeAppearance = function(component, appearance)
            assert(component == originalBlade)
            assert(attached, 'appearance reload touched a detached renderer')
            component.appearance = appearance
            stages[#stages+1] = tonumber(appearance:match('^pco_heat_max_tac_(%d+)$')) or 0
            return true
        end,
        setHybridStage = function(side, stage) hybridStages[side] = stage end,
    })
    local oldQuaternionNew = Quaternion.new
    Quaternion.new = function(i,j,k,r) return {i=i,j=j,k=k,r=r} end
    local weapon = {GetEntityID=function() return {hash=7} end}
    local ctx = {weapon=weapon, player=player, blades={blade, otherBlade}, deployed={true,true}, dt=.05,
        sliding={false,false}, slideSpeeds={6,0}, canBurn=true}
    spawnedFx = {}
    heat:update(ctx)
    ctx.sliding[1] = true
    for _=1,8 do heat:update(ctx) end
    check('cold and warmup keep the stock light and publish no strikes', #changes == 0 and #spawnedFx == 0 and not next(samples))
    for _=1,64 do heat:update(ctx) end
    check('friction gradually lights the blade while leaving its mesh untouched',
        changes[1] < .05 and left.intensity <= .03 + Heat.MAX_GLOW
        and left.intensity >= .03 + .95 * Heat.MAX_GLOW and right.intensity == .02 and heat:heat(1) == 1 and spent > .1)
    local rise = #stages >= 24 and stages[1] == 1 and stages[#stages] == Heat.MATERIAL_LEVELS
    for i=2,#stages do rise = rise and stages[i] > stages[i-1] and stages[i] - stages[i-1] <= 2 end
    check('heat rises in small material steps all the way to peak', rise)
    check('native hits can distinguish the heated blade from the nearby cold blade', samples[1] == 1 and samples[2] == 0)
    check('the native material effect runs on the owner of the actual blade', effects[1] < .15 and effects[#effects] >= .99)
    local smoke = spawnedFx[1]
    check('the smoke instance can become valid on a later frame', #spawnedFx == 1
        and smoke.effect == Heat.FX_PATH and smoke.updates > 0)
    ctx.dt = .1
    ctx.sliding[1] = false
    local time = 0
    local start = #effects
    local peakStageIndex = #stages
    for _=1,100 do heat:update(ctx); time = time + ctx.dt end
    check('the glow is still strong after ten seconds with visibly lower material heat',
        heat:heat(1) > .75 and stages[#stages] < Heat.MATERIAL_LEVELS and stages[#stages] >= 22)
    for _=1,800 do
        heat:update(ctx)
        time = time + ctx.dt
        if heat:heat(1) == 0 then break end
    end
    local smooth = #effects - start > 400 and #stages - peakStageIndex == Heat.MATERIAL_LEVELS
    for i = peakStageIndex+1, #stages do
        smooth = smooth and stages[i-1] - stages[i] == 1
    end
    for i = start+1, #effects-1 do
        smooth = smooth and effects[i] <= effects[i-1] and effects[i-1] - effects[i] < .004
    end
    check('the native emission and blade appearance both decrease in small increments', smooth)
    check('the longer air cooldown restores the original light intensity and ends its smoke', time >= 68 and time <= 72
        and left.intensity == .03 and changes[#changes-1] < .045 and smoke.loopBroken and stages[#stages] == 0
        and originalBlade.appearance == 'max_tac' and effects[#effects] == 0 and not next(samples))

    ctx.sliding[1], ctx.dt = true, .05
    for _=1,38 do heat:update(ctx) end
    ctx.sliding[1] = false
    ctx.deployed[1] = false
    heat:update(ctx)
    check('a folded blade retains its cooling material with its light and smoke hidden', left.intensity == .03
        and heat.hands[1].fx == nil and heat:heat(1) > 0 and originalBlade.appearance:match('^pco_heat_max_tac_'))
    ctx.weapon, ctx.visible = nil, false
    heat:update(ctx)
    local stopped = #effects
    check('a completely holstered blade releases the old material track', effects[stopped] == 0)
    originalBlade = {appearance='pco_heat_max_tac_30_blood'}
    ctx.weapon, ctx.visible, ctx.materialReady = weapon, true, {false,false}
    ctx.deployed[1], attached = true, false
    -- Same rounding interval as the 0.359 sample from the headset log.
    heat.hands[1].heat = .361
    heat:update(ctx)
    local beforeOpen = heat:heat(1)
    check('opening does not rebuild the mesh or launch a new material effect',
        originalBlade.appearance == 'pco_heat_max_tac_30_blood' and #effects == stopped)
    ctx.materialReady[1], discoverable = true, false
    heat:update(ctx)
    discoverable = true
    heat:update(ctx)
    check('the track waits for the replacement render component to attach', #effects == stopped
        and originalBlade.appearance == 'pco_heat_max_tac_30_blood')
    attached = true
    heat:update(ctx)
    check('remaining heat of 0.359 restores stage 10 without requesting the warmer stage 11',
        originalBlade.appearance == 'pco_heat_max_tac_10' and heat:heat(1) < beforeOpen)
    check('native emission waits for the material request before starting', #effects == stopped)
    for _=1,8 do heat:update(ctx) end
    check('native emission stays under the applied stage and the stage never rises on later frames',
        originalBlade.appearance == 'pco_heat_max_tac_10' and #effects > stopped + 1
        and effects[stopped+1] > 0 and effects[stopped+1] < .15
        and effects[#effects] <= 10 / Heat.MATERIAL_LEVELS)
    ctx.materialReady[1], ctx.deployed[1] = false, false
    for _=1,60 do heat:update(ctx) end
    check('one folded blade keeps cooling while the equipped mesh is untouched',
        heat:heat(1) < 10 / Heat.MATERIAL_LEVELS and originalBlade.appearance == 'pco_heat_max_tac_10')
    ctx.materialReady[1], ctx.deployed[1] = true, true
    heat:update(ctx)
    check('reopening just one blade corrects its retained material at the current stage',
        originalBlade.appearance == 'pco_heat_max_tac_' .. math.floor(heat:heat(1) * Heat.MATERIAL_LEVELS))
    ctx.deployed[1] = false
    ctx.element = 'thermal'
    heat:update(ctx)
    originalBlade.appearance = 'pco_heat_max_tac_30'
    ctx.element, ctx.deployed[1] = 'physical', true
    heat:update(ctx)
    check('a cold blade discards a stale peak appearance once attached', originalBlade.appearance == 'max_tac')
    ctx.materialReady = nil
    local n = #stages
    ctx.deployed[1], ctx.element = true, 'thermal'
    ctx.sliding[1] = true
    for _=1,80 do heat:update(ctx) end
    check('native thermal keeps its effect and cannot accumulate friction heat', heat:heat(1) == 0 and #stages == n)
    ctx.weapon, ctx.element = nil, 'chemical'
    for _=1,80 do heat:update(ctx) end
    check('hybrid forwards the heat appearance to its existing blade', hybridStages[1] == Heat.MATERIAL_LEVELS and #stages == n)
    ctx.element = 'thermal'
    heat:update(ctx)
    check('switching to thermal also clears any hybrid friction stage', hybridStages[1] == 0 and heat:heat(1) == 0)
    originalBlade.appearance, ctx.weapon, bloodLevel = 'thermal', weapon, .8
    heat:update(ctx)
    check('blood can mark stock thermal without enabling friction', originalBlade.appearance == 'pco_blood_thermal'
        and heat:heat(1) == 0 and effects[#effects] == 0)
    bloodLevel = 0
    heat:update(ctx)
    check('clearing blood returns the native appearance', originalBlade.appearance == 'thermal')
    check('stock thermal never publishes friction damage', not next(samples))
    originalBlade.appearance, ctx.element = 'max_tac', 'physical'
    for _=1,80 do heat:update(ctx) end
    wet = true
    local waterStart = waterPolls
    for _=1,21 do heat:update(ctx) end
    check('a submerged tip quenches rapidly with one steam cue even during continued rubbing',
        heat:heat(1) < .035 and steam == 1 and not heat.hands[1].fx and waterPolls - waterStart < 16
        and not next(samples) and heat:heat(2) == 0 and stages[#stages] <= 1)
    wet = false
    for _=1,80 do heat:update(ctx) end
    ctx.visible = false
    heat:update(ctx)
    check('suspending the visible blade clears both published poses immediately', not next(samples))

    -- Parité katana : chauffe, évaporation + grésillement du sang, refroidissement eau (pointe ou milieu de lame),
    -- publication dégâts thermiques, et exclusion complète d'Errata / katana thermique natif.
    local kWeapon = {GetEntityID=function() return {hash=901} end}
    local kBlade = {base={x=0, y=0, z=1.0}, tip={x=0, y=.82, z=1.0}, katana=true}
    local kWetMode, kSteam, kSpent, kPublished = 'none', 0, 0, {}
    local kBlood = .80
    local kHeat = Heat.new({
        waterAt = function(p, pt)
            assert(p == player)
            if kWetMode == 'tip' then return math.abs(pt.y - .82) < .01 end
            if kWetMode == 'mid' then return math.abs(pt.y - .82 * .60) < .02 end
            return false
        end,
        playSound = function(p, cue)
            assert(p == player and cue == 'w_gun_warden_mag_in_steam')
            kSteam = kSteam + 1
        end,
        publishStrike = function(p, side, w, geom, level)
            assert(p == player)
            if w then kPublished[side] = {weapon=w, level=level} else kPublished[side] = nil end
        end,
        bloodLevel = function(side) return side == 2 and kBlood or 0 end,
        evaporateBlood = function(side, amount)
            assert(side == 2)
            kSpent = kSpent + amount
            kBlood = math.max(0, kBlood - amount)
        end,
    })
    local kCtx = {
        player=player, weapon=nil, blades={[2]=kBlade}, deployed={false, true}, dt=.05,
        sliding={false, true}, slideSpeeds={0, 1.9}, visible=true, canBurn=true,
        katana={side=2, weapon=kWeapon, element='physical'},
    }
    for _=1,60 do kHeat:update(kCtx) end
    check('normal katana heats up, evaporates blood with sizzle sound and publishes strike heat',
        kHeat:heat(2) > .70 and kSpent > .15 and kBlood < .65 and kSteam == 1
        and kPublished[2] and kPublished[2].weapon == kWeapon and kPublished[2].level > .70)
    kWetMode = 'mid'
    for _=1,24 do kHeat:update(kCtx) end
    check('dipping the hot mid-blade of a katana into water quenches it rapidly with steam',
        kHeat:heat(2) < .04 and kSteam == 2 and not kPublished[2])
    kWetMode = 'none'
    kCtx.katana.element = 'thermal'
    for _=1,60 do kHeat:update(kCtx) end
    check('thermal katana (Errata) never accumulates friction heat or publishes extra friction burn',
        kHeat:heat(2) == 0 and not kPublished[2])
    kHeat:shutdown()

    heat:shutdown()
    Quaternion.new = oldQuaternionNew
    Game.GetFxSystem = originalFx
end

-- =========================================================================
-- 5. air_dive.lua : verrouillage aérien VR + plongeon ciblé 3D + impact + protection chute
-- =========================================================================
do
    local AirDive = require('air_dive')
    local adLogs, previousLog = {}, AirDive.log
    AirDive.log = function(line) adLogs[#adLogs+1] = line end
    local function adHas(text)
        for _, line in ipairs(adLogs) do if line:find(text, 1, true) then return true end end
        return false
    end
    local approachCalls, adSounds, adHaptics, adBlood, adImpacts = {}, {}, {}, {}, {}
    local enemyPos = {x = 0, y = 5.0, z = 0}
    local enemy = {
        dead = false,
        GetEntityID = function() return {hash = 777} end,
        IsA = function(_, c) return c == 'NPCPuppet' end,
        IsHumanoid = function() return true end,
        IsDead = function(self) return self.dead end,
        IsActive = function() return true end,
        GetWorldPosition = function() return enemyPos end,
    }
    local prevTS, prevAtt, prevQuery, prevSet, prevPart, prevGO =
        Game.GetTargetingSystem, _G.EAIAttitude, _G.TargetSearchQuery, _G.TargetingSet, _G.TS_TargetPartInfo, _G.GameObject
    _G.EAIAttitude = {AIA_Friendly = 1, AIA_Hostile = 2}
    _G.TargetSearchQuery = {new = function() return {} end}
    _G.TargetingSet = {Complete = 1}
    _G.TS_TargetPartInfo = {GetComponent = function(p) return p end}
    _G.GameObject = {GetAttitudeTowards = function() return EAIAttitude.AIA_Hostile end}
    Game.GetTargetingSystem = function()
        return {
            GetTargetParts = function()
                return {{GetEntity = function() return enemy end}}
            end,
        }
    end
    local impactCalled, muted = 0, 0
    local nativeWeapon = {}
    local adPlayer = {
        PCOMantisAirDiveImpact = function(_, tgt, pos, weapon, ...)
            assert(tgt == enemy and weapon == nativeWeapon and select('#', ...) == 0)
            impactCalled = impactCalled + 1
            return 1
        end,
    }
    local dive = AirDive.new({
        approach = function(_, mode, goal)
            approachCalls[#approachCalls + 1] = {mode = mode, goal = goal}
            return 1
        end,
        muteContacts = function(claimed) assert(claimed); muted = muted + 1; return true end,
        playSound = function(_, c) adSounds[#adSounds + 1] = c end,
        hapticPulse = function(s, a, ms) adHaptics[#adHaptics + 1] = {s=s, a=a, ms=ms} end,
        onBloodGain = function(s, amt) adBlood[#adBlood + 1] = {s=s, amt=amt} end,
        onImpact = function(_, _, _, drop, code) adImpacts[#adImpacts + 1] = {drop=drop, code=code} end,
        rayClear = function() return true end,
    })
    local pAir = {x = 0, y = 0, z = 4.5}
    local hPos = {x = 0, y = 0, z = 6.1}
    local hFwd = {x = 0, y = 0.72, z = -0.69}
    local b0 = {base={x=0.2, y=0.3, z=5.4}, tip={x=0.2, y=0.65, z=5.05}}
    local b1 = {base={x=0.2, y=0.38, z=5.32}, tip={x=0.2, y=0.78, z=4.92}}
    local function step(mode, position, grounded, grip, now, blade, wall)
        mode:observe(position, grounded, wall, {0, grip})
        return mode:update({player=adPlayer, weapon=nativeWeapon, headPos=hPos, headFwd=hFwd,
            blades={nil,blade}, deployed={false,true}, climbing=wall, now=now})
    end

    local actG, tgtG = step(dive, pAir, true, 0, 1, nil)
    check('grounded player never locks an air-dive target', not actG and tgtG == nil)

    local flat = AirDive.new(dive.deps)
    step(flat, {x=0,y=0,z=0}, true, 0, 1, nil)
    local _, flatTarget = step(flat, pAir, false, 1, 1.1, b1)
    check('double jumping from the same floor never offers an air dive', flatTarget == nil)
    local _, unknownTarget = step(flat, pAir, nil, 0, 1.3, b1)
    check('an unavailable grounded state does not become a platform', unknownTarget == nil)

    local act1, tgt1 = step(dive, pAir, false, 0, 1.2, b0)
    check('airborne player looking down at enemy locks air-dive target with subtle haptic',
        not act1 and tgt1 == enemy and #adHaptics == 1)
    check('le verrou seul ne lance aucun déplacement',
        not step(dive, pAir, false, 0, 1.22, b0) and #approachCalls == 0)
    check('releasing the grip with a stationary blade never launches the dash',
        not step(dive, pAir, false, 0, 1.24, b0) and #approachCalls == 0)
    local away = {base=b1.base, tip={x=0.2,y=0,z=5.42}}
    check('a fresh grip press with the blade aimed away does not take precedence',
        not step(dive, pAir, false, 1, 1.26, away) and not dive:ownsGrip(2))
    check('a press with the blade aimed away logs its aim against the threshold',
        adHas('event=air_dive_grip_ignored side=2 reason=aim aim_dot=') and adHas('need=0.60'))
    step(dive, pAir, false, 0, 1.28, b0)

    local act2, tgt2 = step(dive, pAir, false, 1, 1.30, b1)
    check('a new grip press aimed at a locked target starts the dash and takes ownership of that hand',
        act2 == true and tgt2 == enemy and dive:isActive() and dive:needsNoFall(1.32)
        and #approachCalls == 1 and approachCalls[1].mode == 8 and approachCalls[1].goal.z < -3.0
        and dive:ownsGrip(2) and muted == 1)

    -- Suivi dynamique en vol puis arrivée à portée -> impact plongeant + son final + sang sur lame + grâce chute.
    enemyPos = {x = 0.2, y = 5.3, z = 0}
    step(dive, {x=0.1,y=2.5,z=2.2}, false, 1, 1.35, nil)
    check('air-dive retargets moving target mid-flight with mode 2 W=1',
        #approachCalls == 2 and approachCalls[2].mode == 2 and approachCalls[2].goal.w == 1)

    local landed = {x=0.2,y=4.4,z=0.2}
    step(dive, landed, false, 1, 1.5, nil)
    step(dive, landed, true, 1, 1.55, b1)
    check('landing delivers one native strong strike and keeps ordinary sweeps quiet during the contact grace',
        not dive:isActive() and impactCalled == 1 and #adImpacts == 1 and adImpacts[1].code == 1
        and dive:ownsGrip(2) and dive:protectsContacts(1.55) and not dive:protectsContacts(1.80))
    check('air-dive arrival keeps the sound, blade blood and post-landing no-fall grace',
        muted == 3
        and adSounds[#adSounds] == 'w_cyb_finisher_mantis01_hit_final' and #adBlood == 1 and dive:needsNoFall(1.80))
    step(dive, landed, true, 0, 1.60, nil)
    check('a physical release hands the grip back after the dash', not dive:ownsGrip(2))

    local stale = AirDive.new(dive.deps)
    local _, attached = step(stale, pAir, false, 0, 2.8, nil, true)
    local _, locked = step(stale, pAir, false, 0, 3, b0)
    check('a wall grip records a real support and allows the dive only after letting go', not attached and locked == enemy)
    check('an old lock cannot start a dive after dropping below the minimum height',
        not step(stale, {x=0,y=0,z=.66}, false, 1, 3.02, b1) and not stale:isActive())
    local _, shallow = step(stale, {x=0,y=0,z=1.2}, false, 0, 3.2, b0)
    check('a shallow dive cannot lock a distant target', shallow == nil)
    local blocked = AirDive.new({approach=function() return 3 end, rayClear=dive.deps.rayClear})
    step(blocked, pAir, true, 0, 4.0, nil)
    step(blocked, pAir, false, 0, 4.2, b0)
    check('an aimed attempt refused by the movement controller still takes precedence over folding',
        not step(blocked, pAir, false, .62, 4.22, b0) and blocked:ownsGrip(2))
    check('a dive refused by the movement controller logs its phase',
        adHas('event=air_dive_grip_ignored side=2 reason=approach phase=3'))
    local before = #adLogs
    step(dive, landed, true, 0, 5.0, nil)
    step(dive, landed, true, 1, 5.02, b1)
    check('a press on the ground logs nothing', #adLogs == before)
    do
        local function thrust(y,z,away)
            return {base={x=.2,y=y,z=z},tip={x=.2,y=y+(away and -.35 or .35),z=z-.35}}
        end
        do
            -- Le jeu ne livre pas systématiquement de pièces à GetTargetParts.
            local oldSystem=Game.GetTargetingSystem
            for _,channel in ipairs({'parts','look','ray'}) do
                local calls,rayLength=0,0
                Game.GetTargetingSystem=function()
                    return {
                        GetTargetParts=function() return channel=='parts' and {{GetEntity=function() return enemy end}} or {} end,
                        GetLookAtObject=function() if channel=='look' then return enemy end end,
                    }
                end
                local mode=AirDive.new({
                    approach=function(_,op) if op==8 then calls=calls+1 end; return 1 end,
                    muteContacts=function() return true end,
                    aimedActor=function(_,_,distance)
                        rayLength=distance
                        if channel=='ray' then return enemy end
                    end,
                })
                step(mode,pAir,true,0,5,nil)
                check('premier appui aérien pointé avec source '..channel,
                    step(mode,pAir,false,1,5.02,b0) and calls==1 and mode:ownsGrip(2)
                    and (channel~='ray' or rayLength==AirDive.SCAN_RANGE))
            end
            Game.GetTargetingSystem=oldSystem
        end
        do
            local wall=AirDive.new(dive.deps)
            step(wall,pAir,true,0,9,nil)
            check('la prise sur le mur gagne sur le dash aérien',
                not step(wall,pAir,false,1,9.02,b0,true) and not wall:isActive())
            check('le même grip maintenu après la prise ne suffit pas',
                not step(wall,pAir,false,1,9.04,b0) and not wall:isActive())
            local scanner=AirDive.new({handFree=function() return false,'scanner' end,
                approach=function() return 1 end,muteContacts=function() return true end})
            step(scanner,pAir,true,0,10,nil)
            check('pas de plongeon pendant un autre geste au grip',
                not step(scanner,pAir,false,1,10.02,b0) and not scanner:isActive())
        end
        local function airborne()
            local ad=AirDive.new(dive.deps)
            step(ad,pAir,true,0,6,nil)
            step(ad,pAir,false,0,6.1,b0)
            return ad
        end
        local arm=airborne()
        check('une première avancée courte se contente d’armer le plongeon',
            not step(arm,pAir,false,0,6.12,thrust(.35,5.36)))
        check('un geste plongeant vers la cible lance le dash sans poignée',
            step(arm,pAir,false,0,6.14,thrust(.41,5.31)) and arm:isActive()
            and adHas('event=air_dive_start source=plunge_gesture') and not arm:ownsGrip(2))
        local fast=airborne()
        check('le geste rapide des versions du 9 décembre lance encore le dash',
            step(fast,pAir,false,0,6.12,b1) and fast:isActive())
        local tracked=AirDive.new(dive.deps)
        step(tracked,pAir,true,0,6,nil)
        for j=0,3 do
            local sample=thrust(.3+.06*j,5.4-.05*j)
            sample.wrist={x=.2,y=.3,z=5.4,w=1}
            step(tracked,pAir,false,0,6.1+.02*j,sample)
        end
        check('le déplacement de la lame seule ne lance rien si le poignet est suivi',not tracked:isActive())
        local fall=airborne()
        for j=1,5 do
            local dz=.13*j
            check('chute du corps sans geste '..j,not step(fall,{x=0,y=0,z=4.5-dz},false,0,6.1+.02*j,thrust(.3,5.4-dz)))
        end
        local reverse=airborne()
        for j=1,4 do step(reverse,pAir,false,0,6.1+.02*j,thrust(.3+.08*j,5.4-.07*j,true)) end
        check('une lame dirigée à l’opposé ne plonge pas',not reverse:isActive())
        local missing=airborne()
        step(missing,pAir,false,0,6.12,thrust(.35,5.36))
        step(missing,pAir,false,0,6.14,nil)
        check('un trou de suivi coupe le geste',not step(missing,pAir,false,0,6.16,thrust(.50,5.20)))
        local blockedGesture=airborne()
        step(blockedGesture,pAir,false,0,6.12,thrust(.35,5.36))
        local savedRay=dive.deps.rayClear
        dive.deps.rayClear=function() return false end
        check('la ligne de vue est revérifiée juste avant le geste',not step(blockedGesture,pAir,false,0,6.14,thrust(.41,5.31)))
        dive.deps.rayClear=savedRay
        local early=AirDive.new(dive.deps)
        step(early,pAir,true,0,7,nil)
        enemy.dead=true
        step(early,pAir,false,1,7.05,b0)
        enemy.dead=false
        check('appui aérien juste avant le verrou conservé brièvement',
            step(early,pAir,false,1,7.15,b0) and early:ownsGrip(2))
        local earlyReleased=AirDive.new(dive.deps)
        step(earlyReleased,pAir,true,0,7,nil)
        enemy.dead=true
        step(earlyReleased,pAir,false,1,7.05,b0)
        enemy.dead=false
        check('un appui relâché avant le verrou ne déclenche rien',not step(earlyReleased,pAir,false,0,7.15,b0))
        local stalePress=AirDive.new(dive.deps)
        step(stalePress,pAir,true,0,8,nil)
        enemy.dead=true
        step(stalePress,pAir,false,1,8.05,b0)
        enemy.dead=false
        check('un ancien appui ne peut pas lancer un dash tardif',not step(stalePress,pAir,false,1,8.36,b0))
    end
    do
        enemyPos={x=0,y=5,z=0}
        local pos,head={x=0,y=0,z=0},{x=0,y=0,z=1.6}
        local forward={x=0,y=1,z=0}
        local cost,hits,commands,gate,clear,phase=0,0,{},0,true,1
        local player={
            PCOMantisLeapCost=function(_,distance) assert(distance==5); cost=cost+1 end,
            PCOMantisLeapImpact=function(_,npc,point,weapon)
                assert(npc==enemy and weapon==nativeWeapon and point.y==5)
                hits=hits+1
                return 1
            end,
        }
        local floor=true
        local function leap()
            return AirDive.new({
                approach=function(_,mode,goal) commands[#commands+1]={mode,goal}; return phase end,
                support=function() return floor end,
                pathClear=function() return clear end, rayClear=function() return clear end,
                muteContacts=function() gate=gate+1; return true end,
            })
        end
        local function tick(a,now,right,y,p,look,enabled,left)
            a:observe(p or pos,not (p and p.air),false,{0,0},{left or 0,right})
            return a:update({player=player,weapon=nativeWeapon,headPos=head,headFwd=look or forward,
                blades={nil,{wrist={x=0,y=y or .2,z=1.2,w=1}}},deployed={false,true},
                leap=enabled~=false,now=now})
        end
        local function ready()
            local a=leap()
            tick(a,0,0)
            for i=1,5 do tick(a,i*.1,1) end
            return a
        end
        -- 13h, session 40436. Les deux gâchettes arrivent ensemble ou avec
        -- quelques images de décalage. Le PNJ peut apparaître après l'appui.
        do
            local function replay(delay,late,rightFirst,source)
                local starts,spent,hits=0,0,0
                local owner={
                    PCOMantisLeapCost=function() spent=spent+1 end,
                    PCOMantisLeapImpact=function(_,npc) assert(npc==enemy); hits=hits+1; return 1 end,
                }
                local sample=leap()
                sample.deps.muteContacts=function() return true end
                sample.deps.approach=function(_,mode)
                    if mode==9 then starts=starts+1 end
                    return 1
                end
                local function update(now,first,second,advance,arrived)
                    local p=arrived and {x=0,y=4.1,z=0} or pos
                    local buttons=rightFirst and {second,first} or {first,second}
                    sample:observe(p,true,false,{0,0},buttons)
                    local blades={{wrist={x=-.2,y=.2,z=1.2}}, {wrist={x=.2,y=.2,z=1.2}}}
                    blades[rightFirst and 1 or 2].wrist.y=.2+(advance or 0)
                    if source=='push' then blades[rightFirst and 2 or 1].wrist.y=.2+(advance or 0) end
                    return sample:update({player=owner,weapon=nativeWeapon,headPos=head,headFwd=forward,
                        blades=blades,deployed={true,true},leap=true,now=now})
                end
                update(0,0,0)
                enemy.dead=late
                update(.02,1,delay==0 and 1 or 0)
                if delay>0 then update(.02+delay,1,1) end
                for j=5,31 do
                    if j>=20 then enemy.dead=false end
                    update(j*.02,1,1)
                end
                check('prise simultanée ou décalée '..delay,sample.charge and sample.charge.ready
                    and starts==0 and spent==0 and sample:ownsTrigger(1) and sample:ownsTrigger(2))
                update(.64,1,1,.065)
                update(.66,1,1,.13)
                if source=='push' then
                    check('départ à deux bras',starts==1 and spent==1 and sample:isActive())
                    update(.68,0,0,0,true)
                    update(.70,0,0,0,true)
                    check('impact unique',hits==1 and not sample:isActive())
                else
                    check('aucun départ sur un seul bras avant relâchement '..source,
                        starts==0 and spent==0 and hits==0 and not sample:isActive() and sample.charge and sample.charge.armed)
                    update(.68,source=='first' and 0 or 1,source=='first' and 1 or 0)
                    check('départ au relâchement après maintien armé '..source,
                        starts==1 and spent==1 and sample:isActive())
                    update(.70,0,0,0,true)
                    update(.72,0,0,0,true)
                    check('impact unique après relâchement '..source,hits==1 and not sample:isActive())
                end
            end
            for _,delay in ipairs({0,.016,.031,.078}) do
                replay(delay,false,false,'first')
                replay(delay,true,true,'second')
            end
            replay(.031,false,true,'push')
        end
        do
            -- Session 42288. Les gâchettes précèdent le repli de 31 ms.
            -- Au premier balayage la cible manque, puis les bras sont déjà tendus.
            local function delayed(release,never,lateral)
                local a=leap()
                local fired,folds=0,0
                a.deps.approach=function(_,mode)
                    if mode==9 then fired=fired+1 end
                    return 1
                end
                a.deps.muteContacts=function() return true end
                local owner={PCOMantisLeapImpact=function() return 1 end}
                local function update(at,down,advance,fold)
                    a:observe(pos,true,false,{0,0},{down,down})
                    for side=1,2 do
                        if a:filterFold(side,fold and 'retract' or nil,.025) then folds=folds+1 end
                    end
                    local dy=lateral and 0 or advance
                    local hands={{x=-.18-advance*.1,y=.20+dy,z=1.20},{x=.18+advance*.1,y=.20+dy,z=1.2}}
                    a:update({player=owner,weapon=nativeWeapon,headPos=head,headFwd=forward,raw=hands,
                        deployed={true,true},blades={{},{}},leap=true,now=at})
                end
                enemy.dead=true
                update(0,0,0)
                update(.025,1,0)
                update(.05,1,.06,true)
                update(.075,1,.07)
                check('two pending folds do not win before the second target scan',folds==0 and fired==0)
                enemy.dead=never
                update(.10,release and 0 or 1,.12)
                if never then
                    for j=5,12 do update(j*.025,1,.12) end
                    if lateral then
                        check('manual fold still works without forward intent',folds==2 and fired==0)
                    else
                        check('thrust wins over fold even with no NPC',folds==0 and fired==1 and a.active.free)
                    end
                elseif release then
                    check('release during acquisition cannot start a dash',fired==0 and not a:isActive())
                else
                    check('retained raw motion launches exactly once without a new gesture',
                        fired==1 and folds==0 and a:isActive() and a:ownsTrigger(1) and a:ownsTrigger(2))
                end
                enemy.dead=false
            end
            delayed(false,false)
            delayed(true,false)
            delayed(false,true)
            delayed(false,true,true)
        end
        -- 14y, durée du verrouillage 15684–15689. Trajectoires synthétiques.
        do
            local function attempt(mode)
                local a=leap()
                local fired=0
                a.deps.muteContacts=function() return true end
                a.deps.approach=function(_,cmd) if cmd==9 then fired=fired+1 end; return 1 end
                local owner={PCOMantisLeapImpact=player.PCOMantisLeapImpact}
                local function push(at,left,right,y,x)
                    local dy=mode=='walk' and y or 0
                    a:observe({x=0,y=dy,z=0},true,false,{0,0},{left,right})
                    local hands={{x=-.2+x,y=.2+y,z=1},{x=.2+x,y=.2+(mode=='single' and 0 or y),z=1}}
                    a:update({player=owner,weapon=nativeWeapon,headPos=head,headFwd=forward,
                        raw=hands,deployed={true,true},blades={{},{}},leap=true,now=at})
                end
                push(0,0,0,0,0)
                push(.02,1,0,0,0)
                if mode=='early' then
                    push(.045,1,0,.032,.01)
                    push(.070,1,1,.058,.01)
                    push(.095,1,1,.104,.01)
                    return fired
                end
                push(.045,1,1,0,0)
                if mode~='still' then
                    push(.070,1,1,.028,.002)
                    push(.095,1,1,.029,.03)
                    push(.095,1,1,.029,.034)
                    push(.120,1,1,.064,.03)
                    push(.145,1,1,.109,.024)
                end
                push(.170,0,0,.109,.024)
                return fired
            end
            check('retain the onset between left and right trigger presses',attempt('early')==1)
            check('paired curved thrust with duplicated timestamp launches once',attempt('paired')==1)
            for _,mode in ipairs({'still','single','walk'}) do
                check('no thrust on '..mode,attempt(mode)==0)
            end
        end
        -- 13f, trames 27069–27076. Sept images à 50 Hz avant le relâchement.
        do
            local sample=leap()
            local traveled={}
            sample.deps.approach=function(_,mode,goal) traveled[#traveled+1]=mode; return 1 end
            sample.deps.muteContacts=function() return true end
            local impact,costFn=player.PCOMantisLeapImpact,player.PCOMantisLeapCost
            local spent,received=0,0
            player.PCOMantisLeapCost=function(_,distance) assert(distance==4.52);spent=spent+1 end
            player.PCOMantisLeapImpact=function(_,npc) assert(npc==enemy); received=received+1;return 1 end
            enemyPos={x=0,y=4.52,z=0}
            tick(sample,0,0)
            for j=1,7 do tick(sample,j*.02,1) end
            check('13f, la charge est prête avant la septième image',sample.charge and sample.charge.ready)
            check('à 4,52 m le geste suffit',tick(sample,.16,1,.32) and traveled[1]==9 and spent==1)
            tick(sample,.18,0,nil,{x=0,y=3.63,z=0})
            tick(sample,.20,0,nil,{x=0,y=3.63,z=0})
            check('13f, coût et impact uniques après le relâchement',received==1 and spent==1 and not sample:isActive())
            player.PCOMantisLeapImpact,player.PCOMantisLeapCost=impact,costFn
            enemyPos={x=0,y=5,z=0}
        end
        do
            local sample=leap()
            tick(sample,0,0)
            for j=1,36 do tick(sample,j*.02,1,nil,nil,{x=1,y=0,z=0}) end
            check('la recherche reste ouverte si la visée arrive après 650 ms',sample.seeking and not sample:ownsGrip(2))
            for j=37,47 do tick(sample,j*.02,1) end
            check('acquisition tardive, charge complète sans nouvel appui',sample.charge and sample.charge.ready)
            sample=leap()
            tick(sample,0,0)
            tick(sample,.02,1,nil,nil,{x=1,y=0,z=0})
            tick(sample,.10,1,nil,{x=0,y=0,z=.01,air=true})
            check('une perte de signal de sol pendant la recherche tolère un sol mesuré',sample.charge)
            sample=leap()
            tick(sample,0,0)
            tick(sample,.02,1,nil,{x=0,y=0,z=.01,air=true})
            check('appui à la première perte de signal de sol, surface confirmée',sample.charge)
            tick(sample,.04,1,nil,{x=0,y=0,z=.45,air=true})
            check('la charge reste annulée en quittant réellement le sol',not sample.charge and not sample:isActive())
            sample=leap()
            tick(sample,0,0)
            for j=1,70 do tick(sample,j*.02,1,nil,nil,{x=1,y=0,z=0}) end
            check('une charge armée reste disponible au-delà de 1,20 s tant que la gâchette est maintenue',
                sample.seeking and sample.seeking.armed)
            for j=71,230 do tick(sample,j*.02,1,nil,nil,{x=1,y=0,z=0}) end
            tick(sample,4.65,1)
            check('une visée trop tardive (> 4,5 s) reste sans effet et le journal identifie le refus',
                not sample.charge and not sample.seeking and adHas('detail=aim'))
        end
        do
            local sample=leap()
            tick(sample,0,0)
            tick(sample,.02,.50)
            check('une gâchette à demi pressée ne charge rien',not sample.charge)
            tick(sample,.04,.62)
            tick(sample,.16,.50)
            check('la charge reste active entre les seuils de la gâchette',sample.charge and sample.charge.ready)
            sample:observe(pos,true,true,{0,0},{0,1})
            sample:update({player=player,weapon=nativeWeapon,climbing=true,now=.18})
            check('une prise acquise pendant la charge bloque le départ au relâchement',
                not tick(sample,.2,0) and not sample.charge and not sample:isActive())
        end
        do
            local system,frustum=Game.GetTargetingSystem,TargetingSet.Frustum
            TargetingSet.Frustum=2
            local prop={GetEntityID=function() return {hash=400} end,IsA=function() return false end}
            Game.GetTargetingSystem=function()
                return {
                    GetLookAtObject=function() return prop end,
                    GetTargetParts=function(_,_,q)
                        if q.testedSet==TargetingSet.Frustum then
                            return true,{{GetEntity=function() return enemy end}}
                        end
                        return true,{}
                    end,
                }
            end
            local fallback=ready()
            check('cible visible dans le seul champ de vue malgré un objet devant le rayon',
                fallback.charge and fallback.charge.ready)
            clear=false
            check('une cible masquée reste inaccessible dans le champ de vue',not ready().charge)
            clear=true
            Game.GetTargetingSystem=function()
                return {GetLookAtObject=function() return prop end,GetTargetParts=function() return true,{} end}
            end
            for _,source in ipairs({'recentTarget','bodyRay'}) do
                local a=leap()
                a.deps[source]=function() return enemy end
                tick(a,0,0)
                tick(a,.02,1)
                check('hostile acquired through '..source,a.charge and a.charge.actor==enemy)
                enemy.dead=true
                tick(a,.04,1,.32)
                check('a stale actor can never launch '..source,not a:isActive() and not a.charge)
                enemy.dead=false
                clear=false
                tick(a,.06,0)
                tick(a,.08,1)
                check('cover blocks '..source,not a.charge)
                clear=true
            end
            Game.GetTargetingSystem,TargetingSet.Frustum=system,frustum
        end
        do
            enemyPos={x=0,y=1.34,z=0}
            check('pas de bond à portée de contact',not ready().charge)
            enemyPos.y=1.45
            check('bond court en visant un adversaire proche',ready().charge)
            enemyPos.y=6.10
            check('acquisition limitée à 6 mètres',not ready().charge)
            enemyPos.y=5.95
            local moving=ready()
            enemyPos.y=6.15
            tick(moving,.53,1)
            check('une cible déjà verrouillée peut reculer de quelques centimètres',moving.charge)
            enemyPos.y=6.40
            check('sortie de la marge sans départ',not tick(moving,.55,0) and not moving.charge)
            enemyPos.y=5
        end
        local savedQuery,savedSystem=TargetSearchQuery,Game.GetTargetingSystem
        TargetSearchQuery=nil
        Game.GetTargetingSystem=function() return {GetLookAtObject=function() return enemy end} end
        local direct=ready()
        check('cible directe sans liste de parties du corps',direct.charge and direct.charge.ready)
        TargetSearchQuery,Game.GetTargetingSystem=savedQuery,savedSystem
        local a=ready()
        check('appui seul, vibration à la charge sans départ',a.charge and a.charge.ready and a:ownsTrigger(2)
            and not a:isActive() and not a:needsNoFall(.5) and #commands==0)
        check('geste en avant, arrêt à 90 cm',tick(a,.53,1,.32) and cost==1 and gate==1
            and not a:needsNoFall(.53) and commands[1][1]==9 and math.abs(commands[1][2].y-4.1)<.001)
        check('suivi horizontal',tick(a,.56,0,nil,{x=0,y=2,z=0}) and commands[2][1]==2 and commands[2][2].w==1)
        check('frappe unique à portée',not tick(a,.58,0,nil,{x=0,y=4,z=0}) and hits==1 and gate==3
            and commands[3][1]==2 and commands[4][1]==0 and a:protectsContacts(.6) and not a:needsNoFall(.6))
        tick(a,.62,0)
        check('impact non répété',hits==1)
        a=ready()
        tick(a,.52,1,.26)
        check('poussée du poignet après la charge',tick(a,.54,1,.32) and cost==2 and a:ownsTrigger(2))
        clear=false
        check('obstacle, annulation avant impact',not tick(a,.56,1,nil,{x=0,y=4,z=0})
            and hits==1 and not a:isActive() and a:ownsTrigger(2))
        clear=true
        a=ready()
        tick(a,.54,1,.32)
        phase=2
        check('fin du moteur hors de portée, aucun impact',not tick(a,.56,0) and hits==1)
        phase=1
        a=ready()
        check('regarder ailleurs annule',not tick(a,.54,0,nil,nil,{x=1,y=0,z=0}) and not a.charge)
        a=ready()
        enemy.dead=true
        check('cible perdue',not tick(a,.54,0) and not a.charge)
        enemy.dead=false
        local host=GameObject.GetAttitudeTowards
        GameObject.GetAttitudeTowards=function() return 0 end
        check('aucune charge sur cible neutre',not ready().charge)
        GameObject.GetAttitudeTowards=host
        a=leap()
        tick(a,0,0)
        tick(a,.05,1,nil,nil,{x=1,y=0,z=0})
        check('recherche sans prise de poignée hors cible',a.seeking and not a.charge and not a:ownsTrigger(2))
        tick(a,.14,1)
        check('la visée peut suivre la pression',a.charge and a:ownsTrigger(2))
        tick(a,.17,0)
        check('un appui trop bref reste annulable',not a.charge and not a.seeking)
        a=leap()
        tick(a,0,0)
        a:observe(pos,true,false,{0,0},{0,1})
        a:update({player=player,hybrid=true,headPos=head,headFwd=forward,blades={nil,{wrist=head}},deployed={false,true},leap=true,now=.10})
        check('charge de la lame hybride sans arme native',a.charge and a:ownsTrigger(2))
        a=leap()
        tick(a,0,0)
        tick(a,.1,1)
        check('appui court',not tick(a,.2,0) and not a.charge)
        tick(a,.3,1,nil,nil,nil,false)
        check('option désactivée',not a.charge and not a:ownsTrigger(2))
        tick(a,.4,0)
        tick(a,.5,1,nil,nil,nil,true,1)
        check('la main libre ne reprend pas la gâchette de la lame',a.charge and a.charge.side==2)
        tick(a,.6,0)
        check('aucun départ au relâchement',not a:isActive() and not a.charge)
        a=ready()
        tick(a,.53,1,.32)
        check('sol confirmé malgré indicateur de vol',tick(a,.55,0,nil,{x=0,y=.2,z=.02,air=true}))
        floor=false
        check('une mesure manquante tolérée',tick(a,.57,0,nil,{x=0,y=.3,z=.02,air=true}))
        check('sortie réelle du sol',not tick(a,.65,0,nil,{x=0,y=.3,z=.02,air=true}) and not a:isActive() and hits==1)
        a=ready()
        floor=true
        tick(a,.53,1,.32)
        check('la chute interrompt aussi sur un autre étage',not tick(a,.55,0,nil,{x=0,y=.2,z=-.36,air=true}) and not a:isActive())
        a=ready()
        tick(a,.53,1,.32)
        check('pas de charge aérienne de substitution',not tick(a,.55,0,nil,{x=0,y=.2,z=.02,air=true},nil,false)
            and not a:isActive() and hits==1)
        -- 15b : décalage 150 ms entre gâchettes, repli de distance libre (1,25 m), et non-repli sur poussée avant.
        do
            local a2=leap()
            local launchedDist
            local freeOwner={PCOMantisLeapCost=function(_,d) launchedDist=launchedDist or d end}
            a2.deps.approach=function(_,mode,goal)
                if mode==9 then launchedDist=math.sqrt(goal.x*goal.x+goal.y*goal.y) end
                return 1
            end
            a2.deps.pathClear=function(_,_,dist) return dist<=1.30, dist<=1.30 and nil or 'obstacle_low' end
            enemy.dead=true
            local function stepRaw(at,l,r,y)
                a2:observe(pos,true,false,{0,0},{l,r})
                a2:update({player=freeOwner,weapon=nativeWeapon,headPos=head,headFwd=forward,
                    raw={{x=-.2,y=.2+y,z=1.2},{x=.2,y=.2+y,z=1.2}},deployed={true,true},blades={{},{}},leap=true,now=at})
            end
            stepRaw(0,0,0,0)
            stepRaw(.02,1,0,.02)
            stepRaw(.08,1,0,.04)
            stepRaw(.17,1,1,.08)
            stepRaw(.19,1,1,.10)
            check('150 ms stagger + adaptive free distance (1.25 m) launches cleanly',
                a2:isActive() and a2.active.free and launchedDist and math.abs(launchedDist-1.25)<.01)
            -- Une poussée avant déjà mesurée ne replie pas les lames si le chemin est bloqué.
            local a3=leap()
            a3.deps.pathClear=function() return false, 'obstacle_high' end
            local folded=0
            local function stepBlocked(at,l,r,y,retractAct)
                a3:observe(pos,true,false,{0,0},{l,r})
                if a3:filterFold(1,retractAct,.025)=='retract' then folded=folded+1 end
                a3:update({player=freeOwner,weapon=nativeWeapon,headPos=head,headFwd=forward,
                    raw={{x=-.2,y=.2+y,z=1.2},{x=.2,y=.2+y,z=1.2}},deployed={true,true},blades={{},{}},leap=true,now=at})
            end
            stepBlocked(0,0,0,0,nil)
            stepBlocked(.025,1,1,0,nil)
            stepBlocked(.050,1,1,.065,'retract')
            stepBlocked(.075,0,0,.065,nil)
            check('forward push does not accidentally fold blades on release',folded==0)
            enemy.dead=false
        end
        -- 15c : dash au sol chargé (maintien >= 0,30 s + relâchement), cible sur marche et arc diagonal (26 cm).
        do
            local a4=leap()
            local started,impacted,freeDist=0,0,nil
            local owner={
                PCOMantisLeapCost=function(_,d) freeDist=d end,
                PCOMantisLeapImpact=function(_,npc) assert(npc==enemy); impacted=impacted+1; return 1 end,
            }
            a4.deps.approach=function(_,mode) if mode==9 then started=started+1 end; return 1 end
            a4.deps.muteContacts=function() return true end
            enemyPos={x=0,y=5.60,z=0.55}
            local function holdTick(a,at,down,x,y,look)
                a:observe(pos,true,false,{0,0},{0,down})
                return a:update({player=owner,weapon=nativeWeapon,headPos=head,headFwd=look or forward,
                    raw={nil,{x=x or .2,y=y or .2,z=1.2}},deployed={false,true},blades={nil,{}},leap=true,now=at})
            end
            holdTick(a4,0,0)
            for j=1,6 do holdTick(a4,j*.06,1) end
            check('15c charge armed after 0.30s hold on stair target at 5.6 m',
                a4.charge and a4.charge.armed and started==0 and adHas('event=charged_leap_armed'))
            holdTick(a4,.40,0)
            check('15c charged release launches onto target',started==1 and a4:isActive() and adHas('source=release'))
            a4:observe({x=0,y=4.70,z=0.55},true,false,{0,0},{0,0})
            a4:update({player=owner,weapon=nativeWeapon,headPos=head,headFwd=forward,
                raw={nil,{x=.2,y=.2,z=1.2}},deployed={false,true},blades={nil,{}},leap=true,now=.44})
            check('15c charged release impact delivered once',impacted==1 and not a4:isActive())
            -- Dash libre chargé : maintien >= 0,30 s sans cible + relâchement -> dash avant 1,60 m.
            enemy.dead=true
            local a5=leap()
            local freeStarts=0
            a5.deps.approach=function(_,mode) if mode==9 then freeStarts=freeStarts+1 end; return 1 end
            a5.deps.muteContacts=function() return true end
            holdTick(a5,0,0)
            for j=1,6 do holdTick(a5,j*.06,1) end
            check('15c free ground dash arms after 0.30s hold',a5.seeking and a5.seeking.armed and freeStarts==0)
            holdTick(a5,.40,0)
            check('15c free ground dash launches on release',freeStarts==1 and a5:isActive() and a5.active.free and math.abs((freeDist or 0)-1.60)<.01)
            -- Appui bref (< 0,30 s) sans poussée : aucun départ.
            local a6=leap()
            local tapStarts=0
            a6.deps.approach=function(_,mode) if mode==9 then tapStarts=tapStarts+1 end; return 1 end
            a6.deps.muteContacts=function() return true end
            holdTick(a6,0,0)
            holdTick(a6,.05,1)
            holdTick(a6,.18,1)
            holdTick(a6,.22,0)
            check('15c quick tap under 0.30s never launches',tapStarts==0 and not a6:isActive())
            -- Poussée en arc diagonal (comme session 43784 : dx=0,20, dy=0,11 -> ~61° du regard) : part immédiatement.
            local a7=leap()
            local arcStarts=0
            a7.deps.approach=function(_,mode) if mode==9 then arcStarts=arcStarts+1 end; return 1 end
            a7.deps.muteContacts=function() return true end
            holdTick(a7,0,0,.20,.20)
            holdTick(a7,.03,1,.20,.20)
            holdTick(a7,.08,1,.30,.26)
            holdTick(a7,.13,1,.40,.31)
            check('15c arcing diagonal forward swing launches immediately',arcStarts==1 and a7:isActive())
            enemy.dead=false
            enemyPos={x=0,y=5,z=0}
        end
    end
    AirDive.log = previousLog

    Game.GetTargetingSystem, _G.EAIAttitude, _G.TargetSearchQuery, _G.TargetingSet, _G.TS_TargetPartInfo, _G.GameObject =
        prevTS, prevAtt, prevQuery, prevSet, prevPart, prevGO
end

print(('mantis_lot2: %d checks passed'):format(count))
