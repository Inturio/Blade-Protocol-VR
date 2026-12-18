-- Tests unitaires du mode hybride (arme 1 main + 1 lame Mantis sur le bras libre) :
-- 1. Poses cuites sur l'os ForeArm (table générée), estimation de secours `mount_frame` sans slot coude.
-- 2. Cycle `Hybrid:update` (geste unifié Gâchette main libre + blocage ADS, droitier/gaucher, garde 2 mains,
--    composants de pose préparés fondus puis révélés, apparences, maintien pendant le rechargement sur le slot 162, dual-wield).
-- 3. Intégration complète `init.lua` : pistolet actif + Mantis installées -> PhysX unilatéral -> PCOMantisHybridStrike.

local dir = assert(arg[1], 'usage: lua tests/mantis_hybrid.lua <lua_dir>')
package.path = dir .. '/?.lua;' .. package.path

local Hybrid = require('hybrid_visual')
local checks = 0
local function check(name, ok)
    assert(ok, 'FAIL: ' .. name)
    checks = checks + 1
end

local function v3(x, y, z) return {x = x, y = y, z = z} end
local function dist3(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- 1. Mathématiques pures & apparences
check('appearance mapping matches vanilla mesh appearances',
    Hybrid.appearanceForElement('physical') == 'default'
    and Hybrid.appearanceForElement('Thermal') == 'thermal'
    and Hybrid.appearanceForElement('ELECTRIC') == 'electric'
    and Hybrid.appearanceForElement('chemical') == 'chemical')

local faPosL = v3(-0.25, 0.10, 1.20)
local shPosL = v3(-0.25, -0.15, 1.35)
local wristPosL = v3(-0.25, 0.37, 1.20)
local idQ = {x = 0, y = 0, z = 0, w = 1}
local openL = Hybrid.computeBladePose(1, faPosL, idQ, wristPosL, idQ, 1.0, shPosL)
local midL = Hybrid.computeBladePose(1, faPosL, idQ, wristPosL, idQ, 0.25, shPosL)
local swingL = Hybrid.computeBladePose(1, faPosL, idQ, wristPosL, idQ, 0.55, shPosL)
local closedL = Hybrid.computeBladePose(1, faPosL, idQ, wristPosL, idQ, 0.0, shPosL)
check('left open blade pose is valid and has exact ~57 cm length in LeftHand local space',
    openL ~= nil and openL.forearmSrc == 'slot'
    and math.abs(dist3(openL.base, openL.tip) - 0.5715) < 0.01
    and math.abs(openL.localPos.z - 0.200) < 0.005)
check('left open blade extends forward (+Y) above forearm (+Z)',
    openL.tip.y > openL.base.y + 0.50 and openL.blade3Pos.z > wristPosL.z + 0.15)
check('left animation moves blade smoothly from stowed forearm into open pose',
    closedL ~= nil and midL ~= nil and swingL ~= nil
    and closedL.blade3Pos.z < midL.blade3Pos.z and midL.blade3Pos.z < openL.blade3Pos.z
    and swingL.tip.y < openL.tip.y - 0.05)

-- Secours sans pco_mantis_hybrid_slots : LeftArm puis axe main produisent toujours une pose valide.
local fallbackArm = Hybrid.computeBladePose(1, nil, nil, wristPosL, idQ, 1.0, shPosL)
local fallbackHand = Hybrid.computeBladePose(1, nil, nil, wristPosL, idQ, 1.0, nil)
check('missing custom forearm slot falls back cleanly to LeftArm and hand frame without silent failure',
    fallbackArm ~= nil and fallbackArm.forearmSrc == 'arm' and math.abs(dist3(fallbackArm.base, fallbackArm.tip) - 0.5715) < 0.01
    and fallbackHand ~= nil and fallbackHand.forearmSrc == 'hand' and math.abs(dist3(fallbackHand.base, fallbackHand.tip) - 0.5715) < 0.01)

local faPosR = v3(0.25, 0.10, 1.20)
local shPosR = v3(0.25, -0.15, 1.35)
local wristPosR = v3(0.25, 0.37, 1.20)
local idQR = {x = 0, y = 1, z = 0, w = 0}
local openR = Hybrid.computeBladePose(2, faPosR, idQR, wristPosR, idQR, 1.0, shPosR)
check('right open blade pose mirrors left cleanly with ~57 cm length',
    openR ~= nil and math.abs(dist3(openR.base, openR.tip) - 0.5715) < 0.01
    and openR.tip.y > openR.base.y + 0.50 and openR.blade3Pos.z > wristPosR.z + 0.15)

check('baked poses follow the opening progress and stay closed at rest',
    Hybrid.bonePoses ~= nil and #Hybrid.bonePoses.frames == 8 and #Hybrid.bonePoses.blade3[2] == 8
    and Hybrid.poseIndex(0) == nil and Hybrid.poseIndex(.02) == 1
    and Hybrid.poseIndex(.5) == 5 and Hybrid.poseIndex(1) == 8)
local relL = Hybrid.bonePoses.blade3[1][8]
local onBone = Hybrid.boneBladePose(1, faPosL, idQ, 8)
check('blade03 keeps the place the native opening gives it from the forearm, with a ~57 cm edge',
    onBone ~= nil and onBone.forearmSrc == 'bone'
    and dist3(onBone.blade3Pos, v3(faPosL.x + relL.x, faPosL.y + relL.y, faPosL.z + relL.z)) < 1e-9
    and math.abs(dist3(onBone.base, onBone.tip) - 0.5715) < 0.01
    and Hybrid.boneBladePose(1, nil, idQ, 8) == nil and Hybrid.boneBladePose(1, faPosL, idQ, 9) == nil)
for side = 1, 2 do
    local blade = Hybrid.boneBladePose(side, faPosL, idQ, 8)
    local along = (side == 1 and 1 or -1) * (blade.tip.x - blade.base.x)
    check('open blade aligned with the live forearm on side ' .. side,
        along > .55 and math.abs(blade.blade3Pos.x - faPosL.x) < .05)
end
local quarter = {x = 0, y = 0, z = math.sqrt(.5), w = math.sqrt(.5)}
local turned = Hybrid.boneBladePose(1, faPosL, quarter, 8)
check('the blade turns with the forearm bone',
    dist3(turned.blade3Pos, v3(faPosL.x - relL.y, faPosL.y + relL.x, faPosL.z + relL.z)) < 1e-6)

-- 2. Machine à états Hybrid:update (geste Gâchette main libre, Toggle/ChangeAppearance, grâce reload_hand, dual-wield)
CName = {new = function(s) return s end}
Vector4 = {new = function(x, y, z, w) return {x = x, y = y, z = z, w = w or 1} end}
Quaternion = {new = function(i, j, k, r) return {i = i, j = j, k = k, r = r} end}
NameToString = function(s) return tostring(s) end

local triggers = {0, 0}
local tracked = {1, 1}
local reloadOwned = -1
local dualSlot = 0
local weaponLeft = false
local handVel = {v3(0, 0, 0), v3(0, 0, 0)}
local rawPos = {v3(-0.25, 0.37, 1.20), v3(0.25, 0.37, 1.20)}
local suppressState, ltBlocks, throwHeld = 0, 0, false
local rigCalls, appCalls, sounds, lastTarget = 0, 0, {}, nil
local hybridLogs = {}
Hybrid.log = function(m) hybridLogs[#hybridLogs + 1] = m end

local function makeSlot(pos, rot)
    return {Position = pos, Orientation = rot or idQ}
end
WorldTransform = {new=function() return {} end,
    SetPosition=function(tr,p) tr.pos=p end, SetOrientation=function(tr,q) tr.rot=q end}
local entities, worldSeq, hybridSpawns = {}, 0, 0
local world = {
    VRSpawnTemplate=function(path)
        if path:find('hybrid', 1, true) then hybridSpawns = hybridSpawns + 1 end
        worldSeq = worldSeq + 1
        entities[worldSeq] = {path=path}
        return {hash=worldSeq}
    end,
    VRSpawnedEntity=function(id) return entities[id.hash] end,
    VRSpawnDelete=function(id) entities[id.hash]=nil; return true end,
    VREntitySetWorldTransform=function() return true end,
}

-- Les deux composants restent actifs, masque nul au repos. Toggle est interdit ici.
local poseComps, reveals, toggles, refreshes = {}, {}, 0, 0
local function poseName(part, sideName) return 'pco_mantis_hybrid_'..part..'_'..sideName end
for _, part in ipairs({'mech', 'edge'}) do
    for _, sideName in ipairs({'left', 'right'}) do
        local c = {name=poseName(part,sideName),on=true,chunkMask=0,meshAppearance='default',polls=0}
        function c:IsEnabled() return self.on end
        function c:Toggle() toggles=toggles+1; error('activation interdite') end
        poseComps[c.name]=c
    end
end
local function visible(part, sideName)
    local c=poseComps[poseName(part,sideName)]
    if not c.on or c.chunkMask==0 then return {} end
    for k,mask in ipairs(Hybrid.bonePoses.masks[part]) do
        if mask == c.chunkMask or part=="edge" and mask-4*8^(k-1)==c.chunkMask then return {k-1} end
        if part=="edge" and k==8 and c.chunkMask>=2^24 and c.chunkMask%2^23==2^22 then return {7} end
    end
    error('masque invalide')
end
local function shows(sideName, k)
    for _, part in ipairs({'mech', 'edge'}) do
        local seen = visible(part, sideName)
        if k == nil and #seen ~= 0 or k ~= nil and not (#seen == 1 and seen[1] == k) then return false end
    end
    return true
end
local function released(sideName) return shows(sideName,nil) and toggles==0 end
local function lookOf(part, sideName, k) return poseComps[poseName(part, sideName, k)].meshAppearance end
local function poseReady(c) return c.on == true end
local function poseAttached(c)
    if not c.on then return false end
    c.polls = c.polls + 1
    return c.polls > 1
end
local function poseDissolve(c, hidden)
    if not hidden and c.on and c.hidden and c.name then reveals[#reveals + 1] = c.name end
    c.hidden = hidden
    return true
end
local compStates
compStates = {
    pco_mantis_hybrid_slots = {
        GetSlotTransform = function(_, name)
            if name == 'hybrid_twist_left' then return true, makeSlot(wristPosL, idQ) end
            if name == 'hybrid_twist_right' then return true, makeSlot(wristPosR, idQR) end
            if name == 'hybrid_forearm_left' then return true, makeSlot(faPosL, idQ) end
            if name == 'hybrid_arm_left' then return true, makeSlot(shPosL, idQ) end
            if name == 'hybrid_forearm_right' then return true, makeSlot(faPosR, idQR) end
            if name == 'hybrid_arm_right' then return true, makeSlot(shPosR, idQR) end
            return false, nil
        end,
    },
    ItemAttachmentSlots = {
        GetSlotTransform = function(_, name)
            if name == 'LeftHand' then return true, makeSlot(wristPosL, idQ) end
            if name == 'WeaponLeft' then return true, makeSlot(v3(wristPosL.x+.04, wristPosL.y, wristPosL.z), idQ) end
            if name == 'WeaponRight' then return true, makeSlot(v3(wristPosR.x-.04, wristPosR.y, wristPosR.z), idQ) end
            if name == 'RightHand' then return true, makeSlot(wristPosR, idQR) end
            if name == 'LeftArm' then return true, makeSlot(shPosL, idQ) end
            if name == 'RightArm' then return true, makeSlot(shPosR, idQR) end
            return false, nil
        end,
    },
}

for name, c in pairs(poseComps) do compStates[name] = c end

local player = {
    GetEntityID = function() return {hash = 42} end,
    FindComponentByName = function(_, name) return compStates[name] end,
    PCOMantisGetInstalledElement = function() return 'Thermal' end,
    PCOMantisSetHybridVisual = function() return true end,
}

local h = Hybrid.new({
    poseRefresh = function(c)
        if c.name=='pco_mantis_hybrid_edge_left' and c.chunkMask~=0 then
            reveals[#reveals+1]=c.name..'_'..visible('edge','left')[1]
        end
        return true
    end,
    armReady = poseReady,
    armAttached = poseAttached,
    armDissolve = poseDissolve,
    shared = function(slot)
        if slot == 154 then return triggers[1] end
        if slot == 160 then return triggers[2] end
        if slot == 0 then return tracked[1] end
        if slot == 8 then return tracked[2] end
        if slot == 162 then return reloadOwned end
        if slot == 165 then return dualSlot end
        return 0
    end,
    handMotion = function(side) return handVel[side + 1] end,
    rawHandWorld = function(side) return rawPos[side + 1] end,
    triggerSlots = {154, 160},
    weaponInLeftHand = function() return weaponLeft end,
    setTwoHandSuppress = function(v) suppressState = v end,
    setLeftTriggerBlock = function(v) if v == 1 then ltBlocks = ltBlocks + 1 end end,
    throwHeld = function() return throwHeld end,
    changeAppearance = function(comp, cname)
        appCalls = appCalls + 1
        comp.meshAppearance = cname
        return true
    end,
    refreshLook = function(comp, name)
        assert(comp.on and not comp.hidden and comp.name:match('edge_'))
        refreshes = refreshes+1
        comp.meshAppearance = name
        return true
    end,
    drawSounds={{'mechanical'},{'synth'},{'scrape','whoosh'}},
    foldSounds={'fold','synth','ring'},
    physxHybridRig = function(side, wrist, blade, rot)
        assert((side == 0 or side == 1) and wrist.w == 1 and blade.w == 1 and rot.w)
        rigCalls = rigCalls + 1
        lastTarget = blade
        return true
    end,
    playSound = function(_, cue) sounds[#sounds + 1] = cue end,
    hapticPulse = function() end,
})

local t = 1.0
local function stepH(n)
    local b, dep, hs, ho, el
    for _ = 1, n do
        t = t + 0.05
        b, dep, hs, ho, el = h:update(player, 0.05, t, true, true, false)
    end
    return b, dep, hs, ho, el
end

-- Garde 2 mains : mains à 10 cm -> gâchette + mouvement avant NE DOIT PAS sortir la lame hybride.
rawPos[1], rawPos[2] = v3(0.18, 0.37, 1.20), v3(0.25, 0.37, 1.20)
triggers[1] = 1
handVel[1] = v3(0, 1.2, 0)
stepH(4)
triggers[1], handVel[1] = 0, v3(0, 0, 0)
stepH(1)
check('free-hand trigger right next to the weapon hand never opens hybrid blade',
    not h:isActive() and suppressState == 0)

-- 26. Couteau lançable en main : la gâchette gauche vise et lance, elle ne sort pas la lame Mantis.
do
    rawPos[1], rawPos[2] = v3(-0.25, 0.37, 1.20), v3(0.25, 0.37, 1.20)
    throwHeld, ltBlocks = true, 0
    triggers[1], handVel[1] = 1, v3(0, 1.2, 0)
    stepH(4)
    check('26 viser un lancer avec la main gauche en mouvement ne sort pas la lame', not h:isActive())
    check('26 la visée du jeu garde la gâchette gauche', ltBlocks == 0)
    throwHeld = false
    stepH(3)
    check('26 la gâchette encore tenue après le lancer ne sort pas la lame', not h:isActive() and ltBlocks == 0)
    triggers[1], handVel[1] = 0, v3(0, 0, 0)
    stepH(1)
end

-- Mains écartées -> gâchette gauche + mouvement avant ouvre la lame hybride gauche (droitier).
rawPos[1], rawPos[2] = v3(-0.25, 0.37, 1.20), v3(0.25, 0.37, 1.20)
triggers[1] = 1
handVel[1] = v3(0, 1.2, 0)
stepH(3)
triggers[1], handVel[1] = 0, v3(0, 0, 0)
local blades, deployed, hSide, hOpen, elem = stepH(8)
local openPose = Hybrid.boneBladePose(1, wristPosL, idQ, 8)
check('right-handed free-hand trigger opens the blade baked on the left forearm',
    hSide == 1 and hOpen and deployed[1] and not deployed[2] and blades[1] ~= nil
    and elem == 'thermal' and suppressState == 1 and ltBlocks > 0 and rigCalls > 0
    and dist3(blades[1].blade3Pos, openPose.blade3Pos) < 1e-9 and dist3(blades[1].wrist, wristPosL) < 1e-9)
local revealedEdges = {}
for _, name in ipairs(reveals) do
    local k = name:match('^pco_mantis_hybrid_edge_left_(%d)$')
    if k then revealedEdges[#revealedEdges + 1] = tonumber(k) end
end
check('the opening walks through the baked poses, one shown at a time, to the open one',
    shows('left', 7) and released('right') and #revealedEdges >= 3 and revealedEdges[#revealedEdges] == 7
    and revealedEdges[1] < revealedEdges[2] and revealedEdges[2] < revealedEdges[3]
    and lookOf('mech', 'left', 7) == 'thermal' and lookOf('edge', 'left', 7) == 'thermal' and hybridSpawns == 0)
check('same sequence as native deployment', table.concat(sounds, ',') == 'mechanical,synth,scrape,whoosh')
do
    throwHeld, ltBlocks = true, 0
    triggers[1], handVel[1] = 1, v3(0, 1.2, 0)
    stepH(1)
    check('26 lame déjà sortie : la gâchette gauche reste à la lame', h.goal == 1 and ltBlocks > 0)
    triggers[1], handVel[1], throwHeld = 0, v3(0, 0, 0), false
    stepH(2)
    check('26 la lame sortie le reste', h.goal == 1 and h:isOpen())
end
do
    local edge=h.bones[1].parts.edge
    local mech=h.bones[1].parts.mech
    local p,q=v3(0,0,0),Quaternion.new(0,0,0,1)
    local mode,reject=1,false
    function edge:GetLocalPosition() return p end
    function edge:GetLocalOrientation() return q end
    function edge:SetLocalTransform(pos,rot) if not reject then p,q=pos,rot end end
    function mech:GetLocalToWorld() return 7 end
    Matrix={GetTranslation=function(v) assert(v==7); return v3(0,0,0) end,
        ToQuat=function(v) assert(v==7); return idQ end}
    h.deps.motionSettings=function(side) assert(side==1); return mode,.65,.5 end
    h.deps.motion=function(side,code,w,m,c)
        assert(side==0 and code==1 and w.w>.9 and w.w<=1 and c.x==.65 and c.y==.5)
        return Vector4.new(.15,-.04,0,1)
    end
    local moving=stepH(1)[1]
    check('hybrid hinge stays fixed and the tip follows',dist3(moving.base,openPose.base)<1e-6
        and dist3(moving.tip,openPose.tip)>.065 and shows('left',7))
    check('hybrid rig receives articulated carrier',dist3(lastTarget,moving.blade3Pos)<1e-6)
    local function visual(v)
        local a,b,c=q.i,q.j,q.k
        local x,y,z=2*(b*v.z-c*v.y),2*(c*v.x-a*v.z),2*(a*v.y-b*v.x)
        return v3(p.x+v.x+q.r*x+b*z-c*y,p.y+v.y+q.r*y+c*x-a*z,p.z+v.z+q.r*z+a*y-b*x)
    end
    check('hybrid mesh transform matches both endpoints',dist3(visual(openPose.tip),moving.tip)<1e-6
        and dist3(visual(openPose.base),moving.base)<1e-6)
    local stationary=stepH(5)[1]
    check('hybrid reference never accumulates motion',dist3(stationary.tip,moving.tip)<1e-7)
    mode=0
    check('hybrid off restores local pose and original contacts',dist3(stepH(1)[1].tip,openPose.tip)<1e-6
        and q.r==1 and dist3(p,v3(0,0,0))<1e-7)
    mode,reject=1,true
    check('refused mesh stays on rigid physics target',dist3(stepH(1)[1].tip,openPose.tip)<1e-6
        and dist3(lastTarget,openPose.blade3Pos)<1e-6 and h.bones[1].motionFailed)
    h.deps.motion,h.deps.motionSettings,Matrix=nil,nil,nil
end
local aim = blades[1].blade3Pos
local aimRot = blades[1].blade3Rot
h.deps.physxHybridPose = function()
    return {{x=aim.x+.04,y=aim.y,z=aim.z}, aimRot}
end
local touching = stepH(1)
check('hybrid contact hits with the solved blade while the visual stays on the arm bones',
    math.abs(touching[1].blade3Pos.x - aim.x - .04) < 1e-6 and math.abs(lastTarget.x - aim.x) < 1e-6
    and shows('left', 7))
h.deps.physxHybridPose = function()
    return {aim, {x=0, y=0, z=1, w=0}}
end
local stale = stepH(1)
check('stale rotated physics pose cannot turn the hit line across the forearm',
    dist3(stale[1].tip, blades[1].tip) < 1e-6)
h.deps.physxHybridPose = nil

-- La réservation du chargeur bloque le geste, sans modifier la lame.
reloadOwned = 0
local beforeReload=#sounds
triggers[1],handVel[1]=1,v3(0,0,-1.2)
stepH(16)
reloadOwned = -1
stepH(6)
check('la lame reste sortie pendant et après le rechargement', h:isOpen() and shows('left',7)
    and suppressState==1 and #sounds==beforeReload)
triggers[1]=0
stepH(1)
triggers[1]=1
stepH(3)
triggers[1],handVel[1]=0,v3(0,0,0)
stepH(10)
check('un geste vertical volontaire peut ensuite replier la lame',not h:isActive() and suppressState==0 and released('left'))

-- Gaucher (weaponLeft = true) -> ouvre sur le bras droit (side = 2), puis dual-wield coupe tout.
weaponLeft = true
triggers[2] = 1
handVel[2] = v3(0, 1.2, 0)
stepH(3)
triggers[2], handVel[2] = 0, v3(0, 0, 0)
blades, deployed, hSide, hOpen = stepH(8)
check('left-handed player opens hybrid blade on right arm',
    hSide == 2 and hOpen and deployed[2] and not deployed[1]
    and shows('right', 7) and released('left') and suppressState == 1)

weaponLeft,reloadOwned=false,1
for j=1,10 do
    t=t+.05
    h:update(player,.05,t,true,true,false,false,true)
end
check('à vide le bras droit reste ouvert malgré une latéralité et un holster périmés',
    h.side==2 and h:isOpen() and shows('right',7))
reloadOwned,weaponLeft=-1,true
dualSlot = 1
stepH(1)
check('dual-wielding immediately clears both hybrid masks',
    not h:isActive() and suppressState == 0 and released('right'))
dualSlot = 0
weaponLeft = false

do
    local prev=compStates.ItemAttachmentSlots
    compStates.ItemAttachmentSlots={GetSlotTransform=prev.GetSlotTransform}
    check('même personnage rechargé, nouveaux repères du bras', h:_resolveComponents(player)
        and h.itemSlots==compStates.ItemAttachmentSlots)
    compStates.ItemAttachmentSlots=prev
    h:clear(player,'test')
end

-- Transition fluide depuis Mantis natives (handoffFromNative) + fermeture par geste arrière gâchette.
player.PCOMantisGetInstalledAppearance = function() return 'max_tac' end
player.PCOMantisGetInstalledElement = function() return 'physical' end
local opened = {on=true,chunkMask=0, meshAppearance='default',IsEnabled=function(c) return c.on end}
local closed = {chunkMask=7, meshAppearance='dark_skin'}
local armReady, armAttached = false, false
compStates.pco_mantis_hybrid_skin_left = opened
h.deps.armReady = function(c) if c == opened then return armReady end return poseReady(c) end
h.deps.armAttached = function(c) if c == opened then return armAttached end return poseAttached(c) end
h.deps.closedArmLayers = function(_, side)
    if side ~= 1 or closed.chunkMask == 0 then return {} end
    return {{component=closed, key='native_left', mask=closed.chunkMask, appearance=closed.meshAppearance}}
end
h.deps.setArmMask = function(comp, mask, expected)
    if expected and comp.chunkMask ~= expected then return false end
    comp.chunkMask = mask
    return true
end
poseComps[poseName('edge','left')].polls=0
h:handoffFromNative(1, player, t)
blades, deployed, hSide, hOpen = stepH(1)
check('handoffFromNative waits for the visible blade before enabling contacts',
    hSide == 1 and not hOpen and suppressState == 1 and blades == nil)
stepH(2)
check('the MaxTac blade appears fully open on the arm two frames later',
    shows('left', 7) and lookOf('mech', 'left', 7) == 'max_tac' and lookOf('edge', 'left', 7) == 'max_tac')
check('closed skin survives while the open mesh is loading', opened.chunkMask == 0 and closed.chunkMask == 7)
local skinLoads,skinPlane=0,-1
h.deps.posePlane=function(c) return c==opened and skinPlane or 0 end
h.deps.poseLoad=function(c,look,wait)
    if c==opened then
        assert(look=='dark_skin' and c.chunkMask>15 and wait==false)
        skinLoads=skinLoads+1
    end
    return true
end
armReady = true
stepH(7)
check('the open skin preserves the native look and waits for attachment', opened.meshAppearance == 'dark_skin'
    and opened.chunkMask > 15 and opened.hidden and closed.chunkMask == 7)
armAttached = true
stepH(2)
check('une peau sans proxy ne fait jamais disparaître la main',closed.chunkMask==7 and skinLoads==1 and opened.hidden)
skinPlane=0
stepH(1)
check('une seule image valide ne suffit pas pour masquer la main',closed.chunkMask==7)
local revealCount, toggleCount, changes = #reveals, toggles, appCalls
h.heatStages[1] = 6
stepH(3)
check('the open forearm replaces only the free side once attached', opened.hidden == false and closed.chunkMask == 0)
check('heating a MaxTac hybrid warms the shown edge in place, the mechanism keeps its look',
    shows('left', 7) and #reveals == revealCount+1 and lookOf('edge', 'left', 7) == 'max_tac'
    and poseComps[poseName('edge','left')].chunkMask==2^29+2^22
    and lookOf('mech', 'left', 7) == 'max_tac')
for j=0,60 do
    h.heatStages[1], h.stained[1] = 30-math.abs(30-j), j > 36
    stepH(3)
    local level=h.heatStages[1]
    local metal=level>0 and 2^(23+level) or 2^21
    check('métal, tranchant et sang indépendants '..j,poseComps[poseName('edge','left')].chunkMask==
        metal+2^22+(j>36 and 2^23 or 0) and h:isOpen())
end
check('MaxTac 0-30-0 and blood never toggle or reload any mesh', refreshes==0 and toggles==toggleCount and appCalls==changes)
assert(toggles==0)
do
    local masks=Hybrid.bonePoses.masks.skin
    for _,k in ipairs({7,6,5,4,3,2,1,2,3,4,5,6,7,8}) do
        h:_drawArm(player,1,k,t)
        check('le volet suit la pose '..k,opened.chunkMask==masks[k] and closed.chunkMask==0 and skinLoads==1)
    end
end
do
    local edge=poseComps[poseName('edge','left')]
    local looks=refreshes
    check('la géométrie du sang est active',edge.chunkMask==7*8^7 and not edge.meshAppearance:match('blood'))
    h.stained[1]=false
    stepH(1)
    check('chiburi sans changement de matière ni interruption',edge.chunkMask==3*8^7 and h:isOpen() and looks==refreshes)
    h.deps.poseGroups=function(c) return c==opened and 7 or c==edge and 2 or 11 end
    h.deps.poseCanReveal=function() return true end
    skinPlane=-1
    stepH(2)
    check('un changement de plan avec proxy valide conserve le volet',closed.chunkMask==0 and h:isOpen())
    h.deps.poseGroups,h.deps.poseCanReveal=nil,nil
end
skinPlane=-1
stepH(1)
check('perte du proxy de peau après ouverture, la main originale revient immédiatement',
    closed.chunkMask==7 and opened.chunkMask==0 and shows('left',7))
stepH(5)
check('aucun cycle de masquage après une perte',skinLoads==1 and closed.chunkMask==7)
skinPlane=0
stepH(7)
check('le volet se rétablit après une perte temporaire',skinLoads==2 and closed.chunkMask==0 and opened.chunkMask==Hybrid.bonePoses.masks.skin[8])
h:_restoreArm(1)
skinPlane=-1
stepH(17)
check('expiration du chargement sans perte de la main',skinLoads==3 and closed.chunkMask==7 and opened.chunkMask==0)
skinPlane=0
stepH(11)
check('nouvelle tentative après expiration',skinLoads==4 and closed.chunkMask==0 and not opened.hidden)
h:_restoreArm(1)
h.deps.poseCanReveal=function(c) return c~=opened end
stepH(6)
check('un autre motif de masquage du jeu laisse la main native visible',
    closed.chunkMask==7 and opened.chunkMask==0 and shows('left',7))
h.deps.posePlane,h.deps.poseLoad,h.deps.poseCanReveal=nil,nil,nil
triggers[1] = 1
handVel[1] = v3(0, -1.2, 0)
stepH(3)
triggers[1], handVel[1] = 0, v3(0, 0, 0)
stepH(8)
check('backward trigger gesture retracts hybrid blade cleanly',
    not h:isActive() and suppressState == 0 and shows('left', nil)
    and closed.chunkMask == 7 and opened.chunkMask == 0)
h:clear(player, 'test')
check('clearing hides both meshes without a toggle', released('left') and released('right'))

do
    local edge = poseComps[poseName('edge','left')]
    h.goal,h.progress=1,1
    assert(h:_drawBones(player,1,'default',t)==8)
    edge.chunkMask=0
    check('la pose ouverte répare le masque de lame perdu',
        h:_drawBones(player,1,'default',t)==8 and shows('left',7))
    h.deps.posePlane = function(c) return c==edge and -1 or 0 end
    check('une lame sans proxy interdit le contact',not h:_drawBones(player,1,'default',t))
    local retry=#reveals
    h:_drawBones(player,1,'default',t+.20)
    h:_drawBones(player,1,'default',t+.25)
    check('une seule tentative de récupération sans réactivation',#reveals==retry+1 and toggles==0)
    check('aucun mécanisme isolé si la lame tarde',not h:_drawBones(player,1,'default',t+.72) and released('left'))
    h.side=1
    local absent=stepH(1)
    check('la panne libère les commandes de la main',not absent and not h:isActive() and suppressState==0)
    h.deps.posePlane=nil
    h:clear(player,'test')
end

do
    local ready, loads, soundCount=false,0,#sounds
    local mech=poseComps[poseName('mech','left')]
    h.deps.posePlane=function(c) return c==mech and not ready and -1 or 0 end
    h.deps.poseLoad=function(c,look)
        if c==opened then return true end
        assert(c.on and c.chunkMask~=0 and look=='max_tac')
        loads=loads+1
        return true
    end
    h.goal,h.progress,h.side=1,0,1
    h.pendingDraw=true
    stepH(6)
    check('le proxy absent pendant 300 ms ne fait ni clignoter ni sonner',
        h:isActive() and not h:isOpen() and h.progress>.90 and #sounds==soundCount and closed.chunkMask==7 and loads==2)
    stepH(2)
    check('seul le composant resté absent reçoit une relance',loads==3)
    ready=true
    stepH(14)
    check('un mécanisme tardif termine le geste et une seule séquence sonore',
        shows('left',7) and #sounds==soundCount+4 and h:isOpen() and toggles==0)
    local charged=loads
    stepH(7)
    check('aucune recharge continue en pose finale',loads==charged)
    h:clear(player,'test')
    h.deps.posePlane,h.deps.poseLoad=nil,nil
end

do
    local old=poseComps[poseName('edge','left')]
    h.deps.posePlane=function(c) return c==old and old.gone and -1 or 0 end
    h:handoffFromNative(1,player,t)
    stepH(6)
    old.gone=true
    local fresh={name=old.name,on=true,chunkMask=0,meshAppearance='default',polls=0,IsEnabled=old.IsEnabled}
    poseComps[old.name],compStates[old.name]=fresh,fresh
    local _,_,_,open=stepH(1)
    check('aucun nouveau contact pendant la disparition du composant',not open)
    stepH(8)
    check('reprise sur la nouvelle lame sans refaire le geste', h:isOpen() and fresh.chunkMask~=0 and old.chunkMask==0)
    h:clear(player,'test')
    old.gone=nil
    poseComps[old.name],compStates[old.name]=old,old
    h.deps.posePlane=nil
end

-- Le remplacement est silencieux : les anciens composants restent actifs, plane=0.
do
    local old={}
    h.deps.posePlane=function() return 0 end
    h:handoffFromNative(1,player,t)
    stepH(8)
    for _,part in ipairs({'edge','mech'}) do
        local name=poseName(part,'left')
        old[name]=poseComps[name]
        local fresh={name=name,on=true,chunkMask=0,meshAppearance='default',polls=0,IsEnabled=old[name].IsEnabled}
        poseComps[name],compStates[name]=fresh,fresh
    end
    stepH(7)
    for name,c in pairs(old) do
        check('remplacement silencieux '..name,h:isOpen() and c.chunkMask==0 and poseComps[name].chunkMask~=0)
    end
    h:clear(player,'test')
    for name,c in pairs(old) do poseComps[name],compStates[name]=c,c end
    local refresh=h.deps.poseRefresh
    h.deps.poseRefresh=function() return false end
    h.goal,h.progress,h.side=1,1,1
    for j=1,5 do h:_drawBones(player,1,'default',t+j*.05) end
    check('un rafraîchissement refusé ne valide jamais les écritures Lua',not h:isOpen() and released('left'))
    h:clear(player,'test')
    h.deps.poseRefresh=refresh
    local loads,edge=0,poseComps[poseName('edge','left')]
    h.deps.poseGroups=function(c) if c==edge and loads<2 then return -4 end return 3 end
    h.deps.poseLoad=function(c) if c==edge then loads=loads+1 end return true end
    h.goal,h.progress,h.side=1,1,1
    h:_drawBones(player,1,'default',t)
    h:_drawBones(player,1,'default',t+.05)
    check('apparence native différente malgré le masque et le proxy',not h:isOpen() and loads==1)
    for j=2,10 do h:_drawBones(player,1,'default',t+j*.05) end
    check('relance unique de l’apparence manquante',h:isOpen() and loads==2)
    h:clear(player,'test')
    h.deps.posePlane,h.deps.poseLoad,h.deps.poseGroups=nil,nil,nil
    compStates[edge.name]=nil
    h:handoffFromNative(1,player,t)
    stepH(16)
    check('une paire absente au premier geste finit par rendre les commandes',not h:isActive() and suppressState==0)
    compStates[edge.name]=edge
end

-- En casque, les masques temporaires 2, 4 ou 5 perdaient le mécanisme.
do
    local mech=poseComps[poseName('mech','left')]
    for _,missing in ipairs({2,4,5}) do
        h.deps.posePlane=function(c)
            return c==mech and c.chunkMask==Hybrid.bonePoses.masks.mech[missing] and -1 or 0
        end
        h.goal,h.progress,h.side=1,0,1
        local total,ready=0,false
        while total<.45 and not ready do
            total=total+.02
            t=t+.02
            local _,_,_,open=h:update(player,.02,t,true,true,false)
            ready=open and shows('left',7)
        end
        check('une pose intermédiaire manquante ne bloque pas la sortie '..missing,ready and h.progress>.90)
        h:clear(player,'test')
    end
    h.deps.posePlane=nil
end

-- 3. Intégration complète dans init.lua, frappe hybride et PhysX unilatéral.
local events, logs, hybridStrikes, physxLast = {}, {}, 0, nil
local nowT = 10.0
local climbRows
local enemy = {
    GetEntityID = function() return {hash = 999} end,
    IsA = function(_, c) return c == 'NPCPuppet' end,
    IsHumanoid = function() return true end,
    IsDead = function() return false end,
    IsActive = function() return true end,
    IsRagdolling = function() return false end,
    IsBoss = function() return false end,
    IsMaxTac = function() return false end,
    GetWorldPosition = function() return v3(0, 0.9, 0) end,
    GetWorldForward = function() return v3(0, -1, 0) end,
    FindComponentByName = function() return 'hit_part' end,
    GetHitReactionComponent = function() return {IsInKnockdown = function() return false end} end,
    QueueEvent = function() end,
    SetIndividualTimeDilation = function() end,
}
local activeWeapon='pistol'
local guardState, hybridHeat
local fullPlayer = {
    GetEntityID = function() return {hash = 100} end,
    GetActiveWeapon = function() return activeWeapon and {GetItemID = function() return activeWeapon end} end,
    GetWorldPosition = function() return v3(0, 0, 0) end,
    FindComponentByName = function(_, name) return compStates[name] end,
    PCOMantisGetInstalledElement = function() return 'Electric' end,
    PCOMantisSetHybridVisual = function() return true end,
    PCOMantisSetGuardState = function(_, flags, aim, baseL, tipL, normL, baseR, tipR)
        guardState = {flags=flags, left=baseL, right=baseR}
    end,
    PCOMantisClearGuardState = function() guardState=nil end,
    PCOMantisParryEventCount = function() return 0 end,
    PCOMantisHybridStrike = function(_, target, hp, sp, ep, strong, speed, frictionHeat)
        hybridHeat = frictionHeat
        assert(target == enemy and speed >= 1.35)
        hybridStrikes = hybridStrikes + 1
        return true
    end,
}
local eqSys = {
    GetPlayerData = function() return {GetActiveItem = function() return 'mantis' end} end,
    QueueRequest = function() error('hybrid mode must never swap active weapon') end,
}
local hitToggle = false
local scannerVisible, scannerToggles, scannerSignature, headPos = false, 0, 0, nil
local grips = {0, 0}
fullPlayer.PCOMantisToggleScanner = function()
    scannerToggles = scannerToggles + 1
    scannerVisible = not scannerVisible
    return scannerVisible
end
fullPlayer.PCOMantisScannerSignature = function() return scannerSignature end
Game = {
    GetPlayer = function() return fullPlayer end,
    GetSystemRequestsHandler = function() return {IsPreGame = function() return false end, IsGamePaused = function() return false end} end,
    GetAllBlackboardDefs = function()
        return {UI_System = {IsInMenu = 'm'}, UI_Scanner = {UIVisible = 's'}, PlayerStateMachine = {IsOnGround = 'g'}}
    end,
    GetBlackboardSystem = function()
        return {Get = function() return {GetBool = function(_, key) return key == 's' and scannerVisible end} end}
    end,
    VRViewWorldPos = function() return headPos end,
    VRViewWorldRot = function() return {i = 0, j = 0, k = 0, r = 1} end,
    GetScriptableSystemsContainer = function() return {Get = function() return eqSys end} end,
    GetTimeSystem = function() return {GetActiveTimeDilation = function() return 1.0 end} end,
    GetTargetingSystem = function()
        return {GetTargetParts = function() return true, {{comp = {GetEntity = function() return enemy end}}} end}
    end,
    GetSpatialQueriesSystem = function()
        return {SyncRaycastByCollisionGroup = function() return false, nil end}
    end,
    PCOMantisPhysXAvailable = function() return true end,
    PCOMantisPhysXEnable = function() return true end,
    PCOMantisPhysXSync = function(l, r, _, side) physxLast = {l, r, side}; return true end,
    PCOMantisPhysXPeople = function() return 0 end,
    PCOMantisPhysXStats = function() return {{x=1,y=1,z=1,w=1},{x=0,y=0,z=0,w=0.01},{x=0,y=1,z=1,w=2},{x=0,y=0,z=32,w=10}} end,
    PCOMantisPhysXHybridRig = function(side) rigCalls = rigCalls + 1; return side == 0 end,
    PCOMantisPose = function() return true end,
    PCOMantisClimbReady = function() return true end,
    PCOMantisClimbFeet = function() return true end,
    PCOMantisClimbStep = function(_, dt, rows)
        if rows[1].x==1 then climbRows=rows end
    end,
    PCOMantisBladeHold = function() return true end,
    PCOMantisApproach = function(_,mode) return mode==0 and 0 or 1 end,
    PCOMantisFinisherContacts = function() return true end,
    PCOMantisFinisherFrame = function() return nil end,
    VRMeleeRealTime = function() return nowT end,
    VRBladeSweptContact = function() return hitToggle and {x = 0.5, y = 0.7, z = 0, w = 1} or nil end,
    VRCyberwareFrame = function() return nil end,
    VRWeaponInLeftHand = function() return false end,
    VRComponentRefreshAppearance = function() return true end,
    VRComponentChangeAppearance = function(comp, cn) comp.meshAppearance = cn; return true end,
    PCOMantisMeshReady = poseReady,
    VRComponentDissolveReady = poseAttached,
    VRComponentDissolve = function(comp, hidden, mode) assert(mode == 2); return poseDissolve(comp, hidden) end,
    SetVRTwoHandSuppress = function(v) suppressState = v end,
    SetVRLeftTriggerBlock = function() end,
    SetVRHapticPulse = function() end,
}
ScriptedPuppet = {GetActiveWeapon = function(p) return p:GetActiveWeapon() end}
GameObject = {
    GetAttitudeTowards = function() return 'hostile' end,
    IsDualWielding = function() return false end,
    PlaySoundEvent = function() end,
}
WeaponObject = {IsOfType = function(id, kind) return id == kind end}
ItemID = {IsValid = function(id) return id ~= nil end}
gamedataEquipmentArea = {ArmsCW = 'ArmsCW'}
gamedataItemType = {Cyb_MantisBlades = 'mantis', Wea_Fists = 'fists'}
gamedataNewPerkType = {Reflexes_Right_Milestone_3 = 'p'}
EAIAttitude = {AIA_Friendly = 'friendly'}
TargetSearchQuery = {new = function() return {} end}
TargetingSet = {Complete = 'Complete'}
TS_TargetPartInfo = {GetComponent = function(p) return p.comp end}
TweakDBID = {new = function(s) return s end}
NewObject = function() return {} end
EquipmentManipulationAction={RequestActiveMeleeware=1}
function VRLobbyActive() return false end
function GetVRSharedSlot(slot)
    if slot == 154 then return triggers[1] end
    if slot == 160 then return triggers[2] end
    if slot == 155 then return grips[1] end
    if slot == 49 then return grips[2] end
    if slot == 0 or slot == 8 then return 1 end
    if slot == 162 then return reloadOwned end
    if slot == 165 then return 0 end
    return 0
end
function VRHandMotion(side) return handVel[side + 1] end
function VRHandRawWorld(side)
    local p=rawPos[side + 1]
    return {x=p.x,y=p.y,z=p.z,w=1}
end
function registerForEvent(ev, cb) events[ev] = cb end
spdlog = {info = function(m) logs[#logs + 1] = m end, error = function(m) error(m) end}

for name, fn in pairs(world) do Game[name] = fn end
local savedHybridRead, savedHybridWrites, savedHybridValue = 0, 0, 0
db = {
    nrows = function(_, sql)
        if sql:find("'mantis_hybrid_enabled'", 1, true) then
            savedHybridRead = savedHybridRead + 1
            local pending = true
            return function()
                if pending then pending = false; return {value=savedHybridValue} end
            end
        end
        return function() end
    end,
    exec = function(_, sql)
        if sql:find("'mantis_hybrid_enabled'", 1, true) then savedHybridWrites = savedHybridWrites + 1 end
    end,
}
local integrations = rigCalls
dofile(dir .. '/init.lua')
events.onInit()
rawPos[1], rawPos[2] = v3(-0.25, 0.37, 1.20), v3(0.25, 0.37, 1.20)
triggers[1], handVel[1] = 0, v3(0, 0, 0)
nowT = nowT + 0.05; events.onUpdate(.05)
triggers[1], handVel[1] = 1, v3(0, 1.2, 0)
for _ = 1, 3 do nowT = nowT + 0.05; events.onUpdate(.05) end
triggers[1], handVel[1] = 0, v3(0, 0, 0)
for _ = 1, 6 do nowT = nowT + 0.05; events.onUpdate(.05) end
check('a saved disabled preference keeps the hybrid off',
    Hybrid.available == true and savedHybridRead == 1 and savedHybridWrites == 0 and rigCalls == integrations
    and physxLast and not physxLast[1] and not physxLast[2] and released('left') and suppressState == 0)
events.onShutdown()

savedHybridValue = 1
dofile(dir .. '/init.lua')
events.onInit()
triggers[1], handVel[1] = 0, v3(0, 0, 0)
nowT = nowT + 0.05; events.onUpdate(0.05)

-- Ouvre la lame hybride gauche (Gâchette gauche + geste) pendant que le pistolet est actif.
rawPos[1], rawPos[2] = v3(-0.25, 0.37, 1.20), v3(0.25, 0.37, 1.20)
triggers[1] = 1
handVel[1] = v3(0, 1.2, 0)
for _ = 1, 3 do nowT = nowT + 0.05; events.onUpdate(0.05) end
triggers[1], handVel[1] = 0, v3(0, 0, 0)
for _ = 1, 8 do nowT = nowT + 0.05; events.onUpdate(0.05) end
local hasLiveLog = false
for _, m in ipairs(logs) do if m:find('event=hybrid_live side=left app=electric', 1, true) then hasLiveLog = true end end
check('init.lua activates unilateral PhysX (left only) and logs hybrid_live while pistol stays equipped',
    physxLast ~= nil and physxLast[1] == true and physxLast[2] == false and physxLast[3] == 0
    and suppressState == 1 and hasLiveLog and shows('left', 7))

check('la parade hybride publie uniquement le bras gauche libre',
    guardState and math.floor(guardState.flags/8)%4==1 and guardState.flags%2==1
    and guardState.left.z>0 and guardState.right.x==0 and guardState.right.y==0 and guardState.right.z==0)
do
    local fin
    for i = 1, 200 do
        local name, value = debug.getupvalue(events.onInit, i)
        if not name then break end
        if name == 'finisher' then fin = value break end
    end
    assert(fin, 'missing finisher upvalue')
    check('dash au sol désactivé par défaut en hybride', fin.chargedLeapAvailable == false and fin.chargedLeap == false)
    local board,npcPos,body=Game.GetBlackboardSystem,enemy.GetWorldPosition,fullPlayer.GetWorldPosition
    Game.GetBlackboardSystem=function()
        local system=board()
        system.GetLocalInstanced=function() return {GetBool=function(_,key) return key=='g' end} end
        return system
    end
    EAIAttitude.AIA_Hostile='hostile'
    headPos={x=0,y=0,z=1.6,w=1}
    enemy.GetWorldPosition=function() return v3(0,4,0) end
    local impacts=0
    fullPlayer.PCOMantisLeapImpact=function(_,target,pt,weapon)
        assert(target==enemy and weapon==nil and activeWeapon=='pistol')
        impacts=impacts+1
        return 1
    end
    local function step(grip)
        grips[1]=grip
        nowT=nowT+.05
        events.onUpdate(.05)
    end
    local function logged(event, from)
        for i = from or 1, #logs do if logs[i]:find('event='..event,1,true) then return true end end
        return false
    end
    step(0)
    local beforeDisabled=#logs+1
    triggers[1]=1
    for j=1,8 do step(0) end
    triggers[1]=0
    step(0)
    check('dash au sol désactivé : maintien + relâchement ne déclenche rien',not logged('charged_leap_start',beforeDisabled) and impacts==0)
    fin.chargedLeapAvailable, fin.chargedLeap = true, true
    local beforeTap=#logs+1
    triggers[1]=1
    for j=1,4 do step(0) end
    triggers[1]=0
    step(0)
    check('en hybride, un appui bref sans mouvement ne lance rien',logged('charged_leap_ready',beforeTap) and not logged('charged_leap_start',beforeTap) and impacts==0)
    local beforeHold=#logs+1
    triggers[1]=1
    for j=1,8 do step(0) end
    triggers[1]=0
    step(0)
    check('en hybride, un maintien >= 0,30 s suivi du relâchement lance le dash',logged('charged_leap_armed',beforeHold) and logged('charged_leap_start source=release',beforeHold))
    fullPlayer.GetWorldPosition=function() return v3(0,3.1,0) end
    step(0)
    step(0)
    check('impact hybride après relâchement armé',impacts==1 and shows('left',7))
    fullPlayer.GetWorldPosition=body
    for j=1,18 do step(0) end
    impacts=0
    local afterRelease=#logs+1
    local oldHand=rawPos[1]
    rawPos[1]={x=-.12,y=-.03,z=1.62,w=1}
    step(1)
    step(0)
    scannerSignature=scannerSignature+1
    rawPos[1]=oldHand
    for j=1,7 do step(0) end
    check('la poignée près de l’oreille est réservée au scanner',not logged('charged_leap_charge') and scannerToggles==0)
    scannerSignature=0
    reloadOwned=0
    triggers[1]=1
    step(0)
    triggers[1]=0
    reloadOwned=-1
    step(0)
    check('aucun départ en manipulant un chargeur',logged('charged_leap_refused side=1 reason=reload',afterRelease) and not logged('charged_leap_start',afterRelease))
    triggers[1]=1
    step(0)
    reloadOwned=0
    step(0)
    triggers[1]=0
    reloadOwned=-1
    step(0)
    check('la recharge annule une charge prête sans simuler un départ',not logged('charged_leap_start',afterRelease))
    grips[2]=1
    triggers[1]=1
    step(0)
    rawPos[1],wristPosL,faPosL=v3(-.25,.49,1.20),v3(-.25,.49,1.20),v3(-.25,.22,1.20)
    step(0)
    check('impulsion du bras libre avec le grip du pistolet serré',logged('charged_leap_start source=thrust') and impacts==0 and shows('left',7))
    rawPos[1],wristPosL,faPosL=oldHand,oldHand,v3(-.25,.10,1.20)
    triggers[1]=0
    fullPlayer.GetWorldPosition=function() return v3(0,3.1,0) end
    step(0)
    step(0)
    check('impact hybride unique sans replier la lame',impacts==1 and shows('left',7))
    fin.chargedLeapAvailable, fin.chargedLeap = false, false
    grips[2]=0
    Game.GetBlackboardSystem,enemy.GetWorldPosition,fullPlayer.GetWorldPosition=board,npcPos,body
    fullPlayer.PCOMantisLeapImpact,headPos=nil,nil
    for j=1,8 do step(0) end
end
activeWeapon=nil
for j=1,5 do nowT=nowT+.02; events.onUpdate(.02) end
check('ranger le pistolet garde la lame et les contacts du bras libre',
    shows('left',7) and suppressState==1 and physxLast[1] and not physxLast[2] and physxLast[3]==0)
grips[1]=1
nowT = nowT + .02; events.onUpdate(.02)
check('no cyberware frame: hybrid supplies world tracking, free arm and grip to native climb',
    climbRows and #climbRows==24 and climbRows[2].x==1 and climbRows[2].y==1 and climbRows[2].z==1
    and climbRows[5].x==rawPos[1].x and climbRows[11].w==1 and climbRows[13].y==0)
grips[1]=0
-- Frappe rapide sur ennemi vivant en mode hybride -> appelle PCOMantisHybridStrike.
hitToggle = true
rawPos[1] = v3(-0.25, 0.55, 1.20)
wristPosL = v3(-0.25, 0.55, 1.20)
faPosL = v3(-0.25, 0.28, 1.20)
nowT = nowT + 0.05
events.onUpdate(0.05)
check('hybrid slash delivers Redscript PCOMantisHybridStrike damage on living enemy',
    hybridStrikes == 1)
check('la frappe transmet la chaleur du bras libre à REDscript',type(hybridHeat)=='number' and hybridHeat>=0)

-- Scanner ouvert : la lame hybride reste sur le bras, recalée à chaque trame, sans geste ni effacement.
local function hasLog(text)
    for _, m in ipairs(logs) do if m:find(text, 1, true) then return true end end
    return false
end
hitToggle = false
nowT = nowT + .02; events.onUpdate(.02)
check('un contact hybride trace du sang sur la lame du bon côté',
    poseComps[poseName('edge','left')].chunkMask==7*8^7 and hasLog('event=hybrid_blood side=left visible=true')
    and released('right'))
scannerVisible = true
local rigBefore = rigCalls
for _ = 1, 4 do nowT = nowT + 0.05; events.onUpdate(0.05) end
check('opening the scanner keeps the hybrid blade out and its hit line on the arm',
    shows('left', 7) and suppressState == 1 and not hasLog('event=hybrid_cleared reason=scanner')
    and not hasLog('event=hybrid_retract') and rigCalls > rigBefore)
scannerVisible = false
for _ = 1, 2 do nowT = nowT + 0.05; events.onUpdate(0.05) end
check('closing the scanner resumes the hybrid without redeploying', shows('left', 7) and suppressState == 1
    and physxLast and physxLast[1] == true)

activeWeapon='pistol'
for j=1,4 do nowT=nowT+.02; events.onUpdate(.02) end
check('redégainer conserve le même bras sans repli',shows('left',7) and physxLast[1]
    and not hasLog('event=hybrid_cleared reason=unarmed'))

-- Geste de secours : Grip gauche près de l'oreille gauche, lame sortie, sans réaction du port en 0,30 s.
headPos = {x = 0, y = 0, z = 1.6, w = 1}
rawPos[1] = {x = -0.12, y = -0.03, z = 1.62, w = 1}
grips[1] = 1
for _ = 1, 7 do nowT = nowT + 0.05; events.onUpdate(0.05) end
check('the left grip near the left ear toggles the scanner once when the port did not',
    scannerToggles == 1 and scannerVisible and hasLog('event=scanner_gesture handled=mantis result=open')
    and shows('left', 7))
grips[1] = 0
nowT = nowT + 0.05; events.onUpdate(0.05)
grips[1] = 1
nowT = nowT + 0.05; events.onUpdate(0.05)
scannerSignature = 1
for _ = 1, 7 do nowT = nowT + 0.05; events.onUpdate(0.05) end
check('a gesture already handled by the port is never toggled twice',
    scannerToggles == 1 and scannerVisible and hasLog('event=scanner_gesture handled=port'))
grips[1] = 0
rawPos[1] = v3(-0.25, 0.37, 1.20)
nowT = nowT + 0.05; events.onUpdate(0.05)
grips[1] = 1
for _ = 1, 7 do nowT = nowT + 0.05; events.onUpdate(0.05) end
check('a grip away from the ear never touches the scanner', scannerToggles == 1)
grips[1], scannerVisible, headPos = 0, false, nil

do
    local requests,original=0,eqSys.QueueRequest
    eqSys.QueueRequest=function() requests=requests+1 end
    activeWeapon=nil
    for j=1,6 do nowT=nowT+.02; events.onUpdate(.02) end
    check('mains vides sans équipement automatique',requests==0 and shows('left',7))
    triggers[2],handVel[2]=1,{x=0,y=1.8,z=0,w=1}
    for j=1,6 do nowT=nowT+.02; events.onUpdate(.02) end
    check('la seconde main demande les Mantis une seule fois sans trou visuel',requests==1 and shows('left',7))
    triggers[2],handVel[2],activeWeapon=0,v3(0,0,0),'mantis'
    nowT=nowT+.02; events.onUpdate(.02)
    check('relais au bras natif après confirmation',released('left') and hasLog('event=hybrid_native_pair'))
    eqSys.QueueRequest,activeWeapon=original,'pistol'
end
events.onShutdown()
db = nil
check('shutdown switches the hybrid components off and releases SetVRTwoHandSuppress',
    suppressState == 0 and released('left') and released('right') and hybridSpawns == 0)

-- 4. Grimpe hybride : la lame du bras libre plante, tient et lâche seule ; la main armée ne tient jamais le mur.
do
    local climbRows, climbResets, climbClock, family, holdLeft = nil, 0, 0, 2, false
    local missingEdge=false
    Game.PCOMantisSleevePlane=function(c)
        return missingEdge and c==poseComps[poseName('edge','left')] and -1 or 0
    end
    local runHybrid,stickEvent
    local function rowZero(r) return r.x == 0 and r.y == 0 and r.z == 0 end
    Game.PCOMantisPose = function() return true end
    Game.PCOMantisClimbReady = function() return true end
    Game.PCOMantisClimbFeet = function() return true end
    Game.PCOMantisClimbStep = function(owner, dt, rows)
        assert(owner == fullPlayer)
        if dt == 0 then climbResets = climbResets + 1; return {} end
        assert(#rows == 24)
        climbRows = rows
        local status, none = {x = 0, y = 0, z = 0, w = 1}, {x = 0, y = 0, z = 0, w = 0}
        if rows[2].y == 1 and rows[2].z == 1 then
            if not holdLeft then status.x = 1 end
            holdLeft = true
        elseif holdLeft then
            holdLeft, status.x = false, 3
        end
        assert(activeWeapon=='mantis' or rows[13].y == 0, 'the hand holding the gun never counts as a deployed blade')
        local hold = holdLeft and {x = -0.25, y = 0.9, z = 1.2, w = 1} or none
        local normal = holdLeft and {x = 0, y = -1, z = 0, w = 0} or none
        if runHybrid and holdLeft and rows[2].w==1 then
            local speed=rows[6].w*5
            normal.w,status.z=1,math.abs(speed)
            local velocity=Vector4.new(speed,0,0,1)
            return {status,hold,normal,none,none,none,none,none,Vector4.new(0,0,speed,1),velocity,none,velocity}
        end
        return {status, hold, normal, none, none, none, none, none, none, none, none}
    end
    Game.VRCyberwareFrame = function()
        -- Lames fermées : la trame native porte encore leurs points, la grimpe hybride doit les ignorer.
        return {{x = family, y = 2, z = 2, w = 0}, {x = 0, y = 0, z = 0, w = climbClock},
            {x = -0.25, y = 0.37, z = 1.20, w = 1}, {x = 0.25, y = 0.37, z = 1.20, w = 1},
            {x = 0, y = 0, z = 0, w = 1}, {x = 0, y = 0, z = 0, w = 1},
            {x = -0.25, y = 0.30, z = 1.15, w = 1}, {x = -0.25, y = 0.36, z = 1.15, w = 1},
            {x = 0.25, y = 0.30, z = 1.15, w = 1}, {x = 0.25, y = 0.36, z = 1.15, w = 1}}
    end
    local function climbTicks(n)
        for _ = 1, n do
            nowT, climbClock = nowT + 0.05, climbClock + 50
            events.onUpdate(0.05)
        end
    end
    ObserveAfter=function(_,method,cb) if method=='OnAction' then stickEvent=cb end end
    dofile(dir .. '/init.lua')
    events.onInit()
    ObserveAfter=nil
    hitToggle, scannerVisible, grips[1], grips[2] = false, false, 0, 1
    rawPos[1], wristPosL, faPosL = v3(-0.25, 0.37, 1.20), v3(-0.25, 0.37, 1.20), v3(-0.25, 0.10, 1.20)
    triggers[1], handVel[1] = 0, v3(0, 0, 0)
    climbTicks(1)
    triggers[1], handVel[1] = 1, v3(0, 1.2, 0)
    climbTicks(3)
    triggers[1], handVel[1] = 0, v3(0, 0, 0)
    climbTicks(8)
    check('the open hybrid blade feeds the climb with its own edge, the gun hand stays out of it',
        shows('left', 7) and hasLog('event=climb_hybrid side=left blade=true') and climbRows
        and climbRows[2].y == 1 and not rowZero(climbRows[3]) and not rowZero(climbRows[4])
        and math.abs(dist3(climbRows[3], climbRows[4]) - 0.5715) < 0.02 and climbRows[3].y ~= 0.30
        and climbRows[13].z == 1 and rowZero(climbRows[14]) and rowZero(climbRows[15])
        and not hasLog('event=climb_retry'))
    grips[1] = 1
    climbTicks(2)
    check('gripping plants the single hybrid blade on the wall', holdLeft and hasLog('event=climb_plant side=left'))
    runHybrid=true
    triggers[1],handVel[1]=1,v3(0,-2.5,0)
    stickEvent(fullPlayer,{GetName=function() return 'MoveX' end,GetValue=function() return -1 end})
    climbTicks(3)
    check('wallrun uses only the free arm in hybrid and never folds that blade',holdLeft and shows('left',7)
        and climbRows[2].w==1 and climbRows[6].w==-1 and climbRows[13].y==0
        and hasLog('event=wallrun_start source=stick speed=-5.00 hybrid=true') and climbResets==0)
    runHybrid=false
    triggers[1],handVel[1]=0,v3(0,0,0)
    climbTicks(1)
    check('ending a hybrid run keeps the grip',holdLeft and hasLog('event=wallrun_end'))
    missingEdge=true
    climbTicks(3)
    check('une perte visuelle brève ne lâche pas le mur et coupe les nouveaux contacts',
        holdLeft and climbResets==0 and not physxLast[1] and physxLast[3]==-1)
    missingEdge=false
    climbTicks(3)
    check('retour de la lame sur la prise sans combat',holdLeft and climbResets==0 and not physxLast[1] and physxLast[3]==0)
    local strikes = hybridStrikes
    hitToggle = true
    rawPos[1], wristPosL, faPosL = v3(-0.25, 0.55, 1.20), v3(-0.25, 0.55, 1.20), v3(-0.25, 0.28, 1.20)
    climbTicks(1)
    hitToggle = false
    check('a blade planted in the wall never strikes', hybridStrikes == strikes and holdLeft and climbResets == 0)
    grips[1] = 0
    climbTicks(2)
    check('letting go pulls the hybrid blade out while the climb keeps running',
        not holdLeft and hasLog('event=climb_pull_out side=left') and climbResets == 0)
    family, grips[1] = 0, 1
    climbTicks(3)
    check('empty family still plants and holds with the raw controller', holdLeft and climbRows[2].x == 1
        and hasLog('event=climb_hybrid_tracking side=left source=raw') and not hasLog('event=climb_retry'))
    local requests,original=0,eqSys.QueueRequest
    eqSys.QueueRequest=function() requests=requests+1 end
    grips[2],activeWeapon=0,nil
    climbTicks(3)
    triggers[2],handVel[2]=1,{x=0,y=1.8,z=0,w=1}
    climbTicks(4)
    check('sortie du bras libre pendant la prise',requests==1 and holdLeft and climbResets==0)
    triggers[2],handVel[2]=0,v3(0,0,0)
    climbTicks(26)
    check('un équipement refusé laisse la prise hybride au mur',holdLeft and climbResets==0 and shows('left',7))
    triggers[2],handVel[2]=1,{x=0,y=1.8,z=0,w=1}
    climbTicks(4)
    check('nouvel essai après expiration',requests==2 and holdLeft)
    triggers[2],handVel[2],activeWeapon=0,v3(0,0,0),'mantis'
    climbTicks(3)
    check('prise conservée en attendant la trame du port',holdLeft and climbResets==0 and hasLog('event=climb_native_carry'))
    family = 2
    climbTicks(8)
    check('deux lames sans relâcher la prise',holdLeft and climbResets==0 and climbRows[13].y==1 and released('left'))
    -- Sur une prise normale le jeu signale IsOnGround=false comme en chute libre.
    local previousBoard=Game.GetBlackboardSystem
    Game.GetBlackboardSystem=function()
        local system=previousBoard()
        system.GetLocalInstanced=function() return {GetBool=function() return false end} end
        return system
    end
    climbTicks(2)
    grips[2]=.50
    triggers[1],handVel[1]=1,{x=0,y=-2.5,z=0,w=1}
    triggers[2],handVel[2]=1,{x=0,y=-2.5,z=0,w=1}
    climbTicks(3)
    check('les deux gâchettes préservent la glisse du bras porteur',
        holdLeft and climbRows[2].w==1 and climbRows[2].y==1 and climbRows[13].z==0)
    triggers[1],handVel[1],grips[2]=0,v3(0,0,0),0
    triggers[2],handVel[2]=0,v3(0,0,0)
    climbTicks(9)
    check('au mur, repli de la lame droite libre sans lâcher la prise gauche',
        holdLeft and climbRows[13].y==0 and climbRows[2].y==1 and climbResets==0 and requests==2)
    triggers[2],handVel[2]=1,{x=1.7,y=0,z=0,w=1}
    climbTicks(3)
    triggers[2],handVel[2]=0,v3(0,0,0)
    climbTicks(9)
    check('au mur, redéploiement du bras libre sans sortie de grimpe',
        holdLeft and climbRows[13].y==1 and climbResets==0 and requests==2)
    Game.GetBlackboardSystem=previousBoard
    activeWeapon,family=nil,0
    climbTicks(3)
    activeWeapon='pistol'
    climbTicks(5)
    check('retour au bras hybride au mur malgré le délai de changement',holdLeft and climbResets==0 and shows('left',7))
    eqSys.QueueRequest=original
    events.onShutdown()
    Game.PCOMantisPose, Game.PCOMantisClimbReady, Game.PCOMantisClimbFeet, Game.PCOMantisClimbStep = nil, nil, nil, nil
    Game.VRCyberwareFrame = function() return nil end
end

print(('mantis_hybrid passed (%d checks)'):format(checks))
