-- Mode hybride (arme 1 main + 1 lame Mantis sur le bras libre) pour Physical Combat Overhaul VR.
-- Le mécanisme et la lame sont cuits sur les os vivants du bras du joueur (archive hybride ArchiveXL) :
-- huit poses de l'ouverture native, sélectionnées par masque sur les composants du mécanisme, de la lame et du volet
-- du joueur. Les trois masques sont nuls au repos. Rendus par le
-- squelette lui-même, ils suivent l'avant-bras sans retard d'image ni torsion, même une arme dans l'autre main.
-- Geste unifié Gâchette main libre + coup de poignet, coopération SetVRTwoHandSuppress et rechargement,
-- PhysX unilatéral, combat ordinaire, parade et renvoi de balles, rayures, sang et démembrement.

local Flick = require('blade_input')
local Hybrid = {}
-- Réactivé le 9 décembre 2026 : le rendu du bras libre reste à valider en casque (journal `hybrid_render_ready`,
-- `hybrid_arm_open`, `hybrid_live`). Passer à false suffit à le remettre en sommeil sans toucher au reste du mod.
Hybrid.available = true
Hybrid.__index = Hybrid

Hybrid.log = function() end

-- Vecteurs dorsaux exacts mesurés sur `player_man_fpp_deformations.rig.json`.
Hybrid.DORSAL_HAND = {
    {x = -0.01113, y =  0.02129, z =  0.99971},
    {x =  0.01113, y = -0.02129, z = -0.99971},
}
Hybrid.DORSAL_FOREARM = {
    {x = -0.01113, y =  0.08126, z =  0.99663},
    {x =  0.01113, y = -0.08127, z = -0.99663},
}
-- Axe canonique avant-bras (coude -> poignet) dans le repère de la main (secours ultime si ni ForeArm ni Arm ne répondent).
Hybrid.HAND_ALONG_AXIS = {
    {x =  1.0, y = 0.0, z = 0.0},
    {x = -1.0, y = 0.0, z = 0.0},
}

-- Quaternions de `blade03_JNT` dans `mount_frame` (MantisDeployment.hpp:28, 55).
Hybrid.BLADE3_MOUNT_ROT = {
    {x =  0.0816022771, y = 0.0867413841, z = -0.68721317,  w = -0.71662756},
    {x = -0.71662905,   y = 0.687214357,  z =  0.0867321154, w = -0.0815890509},
}

-- Offsets mesurés en jeu dans `mount_frame` depuis `LeftHand` / `RightHand` (`geom audit` Quest 3).
Hybrid.OPEN_OFFSET = {
    {x = -0.048, y =  0.032, z = 0.200},
    {x =  0.046, y =  0.031, z = 0.199},
}
Hybrid.STOWED_OFFSET = {
    {x = -0.018, y = -0.165, z = 0.028},
    {x =  0.018, y = -0.165, z = 0.028},
}

-- Extrémités exactes de la lame visible dans `blade03_JNT` (`geom audit` : base b2L, pointe b5L).
Hybrid.BASE_LOCAL = {
    {x = -0.180, y = 0.0, z = -0.041},
    {x =  0.180, y = 0.0, z =  0.041},
}
Hybrid.TIP_LOCAL = {
    {x =  0.391, y = 0.0, z = -0.016},
    {x = -0.391, y = 0.0, z =  0.016},
}

Hybrid.TWO_HAND_GUARD_M = 0.18
Hybrid.OPEN_SECONDS = 0.28
Hybrid.CLOSE_SECONDS = 0.32
Hybrid.FOLD_ANGLE_RAD = 108.0 * math.pi / 180.0
Hybrid.RELOAD_OWNED_SLOT = 162
Hybrid.DUAL_WIELD_SLOT = 165
Hybrid.FOREARM_FALLBACK_M = 0.265
Hybrid.HAND_NAMES = {'left', 'right'}
Hybrid.FOREARM_SLOTS = {'hybrid_forearm_left', 'hybrid_forearm_right'}
Hybrid.TWIST_SLOTS = {'hybrid_twist_left', 'hybrid_twist_right'}
Hybrid.ARM_SLOTS = {'hybrid_arm_left', 'hybrid_arm_right'}
Hybrid.ITEM_ARM_SLOTS = {'LeftArm', 'RightArm'}
Hybrid.HAND_SLOTS = {'LeftHand', 'RightHand'}
Hybrid.BONE_PARTS = {'mech', 'edge'}

local okPoses, BonePoses = pcall(require, 'hybrid_bone_poses')
Hybrid.bonePoses = okPoses and type(BonePoses) == 'table' and type(BonePoses.frames) == 'table'
    and type(BonePoses.blade3) == 'table' and BonePoses or nil

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function smoothstep(t)
    t = clamp(t, 0, 1)
    return t * t * (3 - 2 * t)
end

local function finite3(v)
    return v ~= nil and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
        and math.abs(v.x) < 1e7 and math.abs(v.y) < 1e7 and math.abs(v.z) < 1e7
end

local function dot3(a, b)
    return a.x * b.x + a.y * b.y + a.z * b.z
end

local function cross3(a, b)
    return {
        x = a.y * b.z - a.z * b.y,
        y = a.z * b.x - a.x * b.z,
        z = a.x * b.y - a.y * b.x,
    }
end

local function len3(v)
    return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
end

local function sub3(a, b)
    return {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z}
end

local function add3(a, b)
    return {x = a.x + b.x, y = a.y + b.y, z = a.z + b.z}
end

local function scale3(v, s)
    return {x = v.x * s, y = v.y * s, z = v.z * s}
end

local function lerp3(a, b, t)
    return {
        x = a.x + (b.x - a.x) * t,
        y = a.y + (b.y - a.y) * t,
        z = a.z + (b.z - a.z) * t,
    }
end

local function qnorm(q)
    if not q then return nil end
    local x, y, z, w = q.x, q.y, q.z, q.w
    if type(x) ~= 'number' or type(y) ~= 'number' or type(z) ~= 'number' or type(w) ~= 'number' then return nil end
    local n = math.sqrt(x * x + y * y + z * z + w * w)
    if not (n == n) or n < 1e-6 then return nil end
    return {x = x / n, y = y / n, z = z / n, w = w / n}
end

local function qconj(q)
    return {x = -q.x, y = -q.y, z = -q.z, w = q.w}
end

local function qmul(a, b)
    return {
        x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        y = a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        z = a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
    }
end

local function qrot(q, v)
    local tx = 2 * (q.y * v.z - q.z * v.y)
    local ty = 2 * (q.z * v.x - q.x * v.z)
    local tz = 2 * (q.x * v.y - q.y * v.x)
    return {
        x = v.x + q.w * tx + (q.y * tz - q.z * ty),
        y = v.y + q.w * ty + (q.z * tx - q.x * tz),
        z = v.z + q.w * tz + (q.x * ty - q.y * tx),
    }
end

local function qfromAxisAngle(axis, rad)
    local h = rad * 0.5
    local s = math.sin(h)
    return {x = axis.x * s, y = axis.y * s, z = axis.z * s, w = math.cos(h)}
end

-- Normalise un quaternion Redscript (`i,j,k,r`) ou table Lua (`x,y,z,w`) en `{x,y,z,w}`.
local function readQuat(q)
    if not q then return nil end
    if type(q.i) == 'number' then
        return qnorm({x = q.i, y = q.j, z = q.k, w = q.r})
    end
    return qnorm(q)
end

-- Normalise un vecteur Redscript (`X,Y,Z`) ou (`x,y,z`) en `{x,y,z}`.
local function readVec(v)
    if not v then return nil end
    local x = v.x ~= nil and v.x or v.X
    local y = v.y ~= nil and v.y or v.Y
    local z = v.z ~= nil and v.z or v.Z
    local out = {x = x, y = y, z = z}
    return finite3(out) and out or nil
end

function Hybrid.appearanceForElement(element)
    local e = type(element) == 'string' and string.lower(element) or ''
    if e == 'thermal' or e == 'electric' or e == 'chemical' then return e end
    return 'default'
end

function Hybrid.warmAppearance(appearance, stage, stained)
    if stage and stage > 0 and (appearance == 'default' or appearance == 'max_tac'
        or appearance == 'electric' or appearance == 'chemical') then
        return ('pco_heat_%s_%d%s'):format(appearance, stage, stained and '_blood' or '')
    end
    if stained and (appearance == 'default' or appearance == 'max_tac' or appearance == 'thermal'
        or appearance == 'electric' or appearance == 'chemical') then return 'pco_blood_' .. appearance end
    return appearance
end

function Hybrid.updateFrictionEffect(state, entity, event, heat)
    if not (entity and CName and type(entity.PCOMantisFrictionEffect) == 'function') then return end
    if heat <= 0 and not state.heatBoard then return end
    if heat > 0 and state.heatBoard and math.abs(heat - state.effectHeat) < .0005 then return end
    local hadBoard = state.heatBoard ~= nil
    state.heatEvent = state.heatEvent or CName.new(event)
    local ok, board = pcall(entity.PCOMantisFrictionEffect, entity, state.heatEvent, state.heatBoard, heat)
    if ok then
        state.heatBoard, state.effectHeat = board, heat
        if board and not hadBoard then
            Hybrid.log(('event=blade_heat_native_track effect=%s level=%.2f'):format(event, heat))
        end
    end
end

-- Reconstruit exactement `mount_frame` (+Y = Coude -> Poignet, +Z = normale dorsale projetée).
function Hybrid.computeMountFrame(forearmPos, forearmRot, wristPos, handRot, side)
    if not (finite3(forearmPos) and finite3(wristPos)) then return nil end
    local hq = readQuat(handRot)
    local fq = readQuat(forearmRot)
    if not (hq or fq) then return nil end
    local axis = sub3(wristPos, forearmPos)
    local axisLen = len3(axis)
    if axisLen < 0.05 or axisLen > 0.90 then return nil end
    axis = {x = axis.x / axisLen, y = axis.y / axisLen, z = axis.z / axisLen}

    local dorsal
    if hq then
        local d = qrot(hq, Hybrid.DORSAL_HAND[side])
        local p = dot3(d, axis)
        d = {x = d.x - axis.x * p, y = d.y - axis.y * p, z = d.z - axis.z * p}
        local dl = len3(d)
        if dl >= 1e-3 then
            dorsal = {x = d.x / dl, y = d.y / dl, z = d.z / dl}
        end
    end
    if not dorsal and fq then
        local d = qrot(fq, Hybrid.DORSAL_FOREARM[side])
        local p = dot3(d, axis)
        d = {x = d.x - axis.x * p, y = d.y - axis.y * p, z = d.z - axis.z * p}
        local dl = len3(d)
        if dl >= 1e-3 then
            dorsal = {x = d.x / dl, y = d.y / dl, z = d.z / dl}
        end
    end
    if not dorsal then return nil end

    return Hybrid.orientMesh(axis, dorsal)
end

function Hybrid.orientMesh(axis, dorsal)
    -- Swing minimal de +Y vers la direction du mouvement.
    local cy = axis.y
    local swing
    if cy < -0.9999 then
        swing = {x = 1, y = 0, z = 0, w = 0}
    elseif cy < 0.9999 then
        local cr = cross3({x = 0, y = 1, z = 0}, axis)
        swing = qnorm({x = cr.x, y = cr.y, z = cr.z, w = 1 + cy})
    else
        swing = {x = 0, y = 0, z = 0, w = 1}
    end
    if not swing then return nil end

    local normal = qrot(swing, {x = 0, y = 0, z = 1})
    local cr2 = cross3(normal, dorsal)
    local half = 0.5 * math.atan2(dot3(cr2, axis), dot3(normal, dorsal))
    local sh = math.sin(half)
    local turn = {x = axis.x * sh, y = axis.y * sh, z = axis.z * sh, w = math.cos(half)}
    return qnorm(qmul(turn, swing)), axis
end

-- Calcule la pose monde et la pose locale dans le repère de `ItemAttachmentSlots / LeftHand|RightHand`
-- pour `progress ∈ [0, 1]`. `forearmPos` / `forearmRot` sont optionnels : si absents, utilise `armPos`
-- (`LeftArm`/`RightArm`) puis l'axe canonique de la main pour ne jamais échouer silencieusement.
function Hybrid.computeBladePose(side, forearmPos, forearmRot, wristPos, handRot, progress, armPos)
    if side ~= 1 and side ~= 2 then return nil end
    local hq = readQuat(handRot)
    if not (finite3(wristPos) and hq) then return nil end

    local effForearm = forearmPos
    local forearmSrc = 'slot'
    if not finite3(effForearm) or len3(sub3(wristPos, effForearm)) < 0.05 or len3(sub3(wristPos, effForearm)) > 0.75 then
        if finite3(armPos) then
            local aDelta = sub3(wristPos, armPos)
            local aLen = len3(aDelta)
            if aLen >= 0.12 and aLen <= 0.90 then
                effForearm = sub3(wristPos, scale3(aDelta, Hybrid.FOREARM_FALLBACK_M / aLen))
                forearmSrc = 'arm'
            end
        end
        if forearmSrc == 'slot' then
            local axisEst = qrot(hq, Hybrid.HAND_ALONG_AXIS[side])
            effForearm = sub3(wristPos, scale3(axisEst, Hybrid.FOREARM_FALLBACK_M))
            forearmSrc = 'hand'
        end
    end

    local mount, axis = Hybrid.computeMountFrame(effForearm, forearmRot, wristPos, hq, side)
    if not mount then return nil end

    local p = clamp(progress or 1, 0, 1)
    local offMount, animMount
    if p >= 0.999 then
        offMount = Hybrid.OPEN_OFFSET[side]
        animMount = mount
    else
        local u = smoothstep(p / 0.45)
        local v = smoothstep((p - 0.18) / 0.82)
        offMount = lerp3(Hybrid.STOWED_OFFSET[side], Hybrid.OPEN_OFFSET[side], u)
        local foldRad = (1 - v) * Hybrid.FOLD_ANGLE_RAD
        animMount = qnorm(qmul(mount, qfromAxisAngle({x = 1, y = 0, z = 0}, foldRad))) or mount
    end

    local blade3Pos = add3(wristPos, qrot(mount, offMount))
    local blade3Rot = qnorm(qmul(animMount, Hybrid.BLADE3_MOUNT_ROT[side]))
    if not (finite3(blade3Pos) and blade3Rot) then return nil end

    -- Pose locale exprimée directement dans le repère de `LeftHand` / `RightHand` (parentTransform du mesh).
    local invHand = qconj(hq)
    local localPos = qrot(invHand, sub3(blade3Pos, wristPos))
    local localRot = qnorm(qmul(invHand, blade3Rot))
    if not (finite3(localPos) and localRot) then return nil end

    local base = add3(blade3Pos, qrot(blade3Rot, Hybrid.BASE_LOCAL[side]))
    local tip = add3(blade3Pos, qrot(blade3Rot, Hybrid.TIP_LOCAL[side]))

    return {
        base = base,
        tip = tip,
        wrist = {x = wristPos.x, y = wristPos.y, z = wristPos.z},
        forearm = {x = effForearm.x, y = effForearm.y, z = effForearm.z},
        forearmSrc = forearmSrc,
        axis = axis,
        blade3Pos = blade3Pos,
        blade3Rot = blade3Rot,
        localPos = localPos,
        localRot = localRot,
        mount = mount,
    }
end

-- Pose cuite (1..n) la plus proche de l'avancement de l'ouverture ; nil tant que la lame est rentrée.
function Hybrid.poseIndex(progress, frames)
    frames = frames or Hybrid.bonePoses and Hybrid.bonePoses.frames
    if not (frames and frames[1] and progress) or progress <= 0.01 then return nil end
    local target = frames[1] + clamp(progress, 0, 1) * (frames[#frames] - frames[1])
    local best, bestGap = 1, math.huge
    for k, frame in ipairs(frames) do
        local gap = math.abs(frame - target)
        if gap < bestGap then best, bestGap = k, gap end
    end
    return best
end

-- `blade03_JNT` monde de la pose cuite `index`, posé sur l'os de torsion du poignet : la ligne de frappe épouse le visuel.
function Hybrid.boneBladePose(side, forearmPos, forearmRot, index)
    local poses = Hybrid.bonePoses
    local rel = poses and poses.blade3[side] and poses.blade3[side][index]
    local fq = readQuat(forearmRot)
    local rq = rel and readQuat(rel)
    if not (rq and fq and finite3(rel) and finite3(forearmPos)) then return nil end
    local blade3Pos = add3(forearmPos, qrot(fq, rel))
    local blade3Rot = qnorm(qmul(fq, rq))
    if not (finite3(blade3Pos) and blade3Rot) then return nil end
    return {
        base = add3(blade3Pos, qrot(blade3Rot, Hybrid.BASE_LOCAL[side])),
        tip = add3(blade3Pos, qrot(blade3Rot, Hybrid.TIP_LOCAL[side])),
        blade3Pos = blade3Pos,
        blade3Rot = blade3Rot,
        forearm = {x = forearmPos.x, y = forearmPos.y, z = forearmPos.z},
        forearmSrc = 'bone',
    }
end

function Hybrid.new(deps)
    local self = setmetatable({}, Hybrid)
    self.deps = deps or {}
    self.side = nil
    self.goal = 0
    self.progress = 0
    self.stroke = nil
    self.down = false
    self.blocked = false
    self.rearmWait = 0
    self.ltBlockUntil = -10
    self.twoHandSuppressed = false
    self.reloadSlotLive = false
    self.playerHash = nil
    self.hybridSlots = nil
    self.itemSlots = nil
    self.bones = {}
    self.openArms = {}
    self.heatStages = {0, 0}
    self.heatLevels = {0, 0}
    self.stained = {false, false}


    self.element = 'physical'
    self.elementAt = -10
    self.missingLogged = false
    self.liveLogged = false
    self.poseFailLogged = false
    return self
end

function Hybrid:_setTwoHandSuppress(on)
    local want = on == true
    if self.twoHandSuppressed == want then return end
    self.twoHandSuppressed = want
    local fn = self.deps.setTwoHandSuppress
    if type(fn) == 'function' then
        pcall(fn, want and 1 or 0)
    end
end

function Hybrid:_blockLeftTrigger(side, active)
    if side ~= 1 then return end
    local fn = self.deps.setLeftTriggerBlock
    if type(fn) == 'function' then
        pcall(fn, active and 1 or 0)
    end
end

function Hybrid:_resolveComponents(player)
    local hash = tostring(player:GetEntityID().hash)
    if self.playerHash ~= hash then
        self:_hideAll()
        self.bones = {}
        self.playerHash, self.hybridSlots, self.itemSlots = hash, nil, nil
        self.missingLogged = false
    end
    if type(player.FindComponentByName) ~= 'function' or not CName then return false end
    self.hybridSlots = self.hybridSlots or player:FindComponentByName(CName.new('pco_mantis_hybrid_slots'))
    self.itemSlots = self.itemSlots or player:FindComponentByName(CName.new('ItemAttachmentSlots'))
    if not self.itemSlots and not self.missingLogged then
        self.missingLogged = true
        Hybrid.log('event=hybrid_components_missing itemSlots=false')
    end
    return self.itemSlots ~= nil
end

local function readSlotWorld(slotComp, slotName)
    if not slotComp or not CName then return nil, nil end
    local ok, found, tr = pcall(function()
        return slotComp:GetSlotTransform(type(slotName)=='string' and CName.new(slotName) or slotName)
    end)
    if not (ok and found and tr) then return nil, nil end
    local pos, rot
    -- Syntaxe exacte prouvée par le port VR (`holsters.lua:259-260`) : `tr.Position` + `tr.Orientation`,
    -- avec repli sur `WorldTransform.GetWorldPosition/GetOrientation` pour compatibilité Redscript/tests.
    local okP, p = pcall(function()
        if WorldPosition then
            local wp = tr.Position
            if wp == nil and WorldTransform and type(WorldTransform.GetWorldPosition) == 'function' then
                wp = WorldTransform.GetWorldPosition(tr)
            end
            if wp ~= nil then
                return WorldPosition.ToVector4(wp)
            end
        end
        return tr.Position or tr.position
    end)
    if okP then pos = readVec(p) end
    local okR, r = pcall(function()
        local o = tr.Orientation or tr.orientation
        if o == nil and WorldTransform and type(WorldTransform.GetOrientation) == 'function' then
            o = WorldTransform.GetOrientation(tr)
        end
        return o
    end)
    if okR then rot = readQuat(r) end
    return pos, rot
end

-- Entité visuelle indépendante, sur la même voie que les objets du lobby du port (gouttes de sang).
-- Elle n'a aucun corps physique et ne prend aucun slot d'équipement.
function Hybrid.spawnWorldMesh(api, path, position, rotation, tag)
    if not (api and api.VRSpawnTemplate and CName and Vector4 and Quaternion) then return end
    local ok, id = pcall(api.VRSpawnTemplate, path, CName.new('default'),
        Vector4.new(position.x, position.y, position.z, 1),
        Quaternion.new(rotation.x, rotation.y, rotation.z, rotation.w), {CName.new(tag)})
    if ok and id and not tostring(id.hash or 0):match('^0[UuLl]*$') then return id end
end

function Hybrid.moveWorldMesh(api, id, entity, position, rotation)
    if not (api and id and api.VRSpawnedEntity and api.VREntitySetWorldTransform and WorldTransform) then return end
    local tr = WorldTransform.new()
    WorldTransform.SetPosition(tr, Vector4.new(position.x, position.y, position.z, 1))
    WorldTransform.SetOrientation(tr, Quaternion.new(rotation.x, rotation.y, rotation.z, rotation.w))
    local ok, found = pcall(function()
        local spawned = entity or api.VRSpawnedEntity(id)
        if spawned and api.VREntitySetWorldTransform(spawned, tr) == true then return spawned end
    end)
    if ok then return found end
end

function Hybrid.deleteWorldMesh(api, id)
    if api and api.VRSpawnDelete and id then pcall(api.VRSpawnDelete, id) end
end

-- Les géométries de contact sont dans le repère du slot. Le port attend les
-- traits sur le maillage dans le repère de l'os, décalage du slot compris.
function Hybrid.contactFrame(slots,name)
    local pos,rotation=readSlotWorld(slots,name)
    if not (pos and rotation) then return end
    local inverse=qconj(rotation)
    return {
        localPoint=function(p) return qrot(inverse,sub3(p,pos)) end,
        worldVector=function(v) return qrot(rotation,v) end,
        bone=function(def)
            local turn,shift=readQuat(def.relativeRotation),readVec(def.relativePosition)
            if not (turn and shift) then return end
            local q=qmul(turn,inverse)
            return function(p) return add3(qrot(q,sub3(p,pos)),shift) end,function(v) return qrot(q,v) end
        end,
    }
end

-- Conversion entre un impact en espace monde et le repère d'un os animé du PNJ.
function Hybrid.meshAtSlot(slots, name, point, orientation, inverse)
    local pos, rot = readSlotWorld(slots, name)
    if not (pos and rot) then return end
    if inverse then
        local inv = qconj(rot)
        return qrot(inv, sub3(point, pos)), qmul(inv, orientation)
    end
    return add3(pos, qrot(rot, point)), qmul(rot, orientation)
end

-- Les deux maillages sont attachés par ArchiveXL dès la création du joueur.
-- Ne jamais commuter l'activation d'un composant en cours de chargement.
function Hybrid:_boneState(player, side)
    local state = self.bones[side]
    if state then return state end
    state = {parts={},loaded={},missing={},refresh={}}
    for _, part in ipairs(Hybrid.BONE_PARTS) do
        local name = ('pco_mantis_hybrid_%s_%s'):format(part, Hybrid.HAND_NAMES[side])
        local ok, c = pcall(function() return player:FindComponentByName(CName.new(name)) end)
        if not (ok and c) then
            if not self.missingLogged then
                Hybrid.log('event=hybrid_bones_missing first='..name)
                self.missingLogged = true
            end
            return
        end
        state.parts[part] = c
    end
    self.bones[side] = state
    return state
end

local function applyPose(d,c,mask,look,load,force)
    local oldMask,oldLook=c.chunkMask,c.meshAppearance
    if not (load or force) and tonumber(oldMask)==mask and (not look or oldLook==look) then return true end
    if look then c.meshAppearance=look end
    c.chunkMask=mask
    local ok,done
    if tonumber(c.chunkMask)==mask then
        if load and d.poseLoad then
            ok,done=pcall(d.poseLoad,c,look,false)
        else
            ok,done=pcall(d.poseRefresh,c)
        end
    end
    if ok and done==true then return true end
    -- Une écriture Lua seule ne prouve pas que le moteur a accepté la pose.
    if mask~=0 then
        c.chunkMask=oldMask
        if look then c.meshAppearance=oldLook end
    end
    return false
end

-- Le bloc edge hybride est rigide. Tourner autour de blade02 sans déplacer le mécanisme,
-- avec le même ressort que les lames natives. Les deux composants partagent la racine.
local function restoreMotion(state)
    local prior=state and state.motion
    if not prior then return end
    if pcall(function() prior.edge:SetLocalTransform(prior.p,prior.q) end) then state.motion=nil end
end

local function moveEdge(state,side,pose,root,orientation,pitch,yaw)
    local edge=state.parts.edge
    local motion=state.motion
    if not motion then
        local p,q=edge:GetLocalPosition(),edge:GetLocalOrientation()
        local pos,rot=readVec(p),readQuat(q)
        if not (pos and rot and len3(pos)<.002 and math.abs(rot.w)>.99999) then return false end
        motion={edge=edge,p=p,q=q}
        state.motion=motion
    end
    local turn=qmul(qfromAxisAngle({x=0,y=1,z=0},pitch),qfromAxisAngle({x=0,y=0,z=1},yaw))
    local nextQ=qnorm(qmul(pose.blade3Rot,turn))
    local inv=qconj(orientation)
    local q=qnorm(qmul(qmul(inv,qmul(nextQ,qconj(pose.blade3Rot))),orientation))
    local pivot=qrot(inv,sub3(pose.base,root))
    local offset=sub3(pivot,qrot(q,pivot))
    if not finite3(offset) or len3(offset)>.55 then return false end
    edge:SetLocalTransform(Vector4.new(offset.x,offset.y,offset.z,1),Quaternion.new(q.x,q.y,q.z,q.w))
    -- Ne pas décaler la ligne de frappe si la transformation est refusée.
    local p2,q2=readVec(edge:GetLocalPosition()),readQuat(edge:GetLocalOrientation())
    if not (p2 and q2 and len3(sub3(p2,offset))<.002 and math.abs(qmul(qconj(q),q2).w)>.99999) then return false end
    pose.blade3Rot=nextQ
    pose.blade3Pos=sub3(pose.base,qrot(nextQ,Hybrid.BASE_LOCAL[side]))
    pose.tip=add3(pose.blade3Pos,qrot(nextQ,Hybrid.TIP_LOCAL[side]))
    return true
end

local function stepMotion(self,state,side,pose,fa,sh,hand,now,player)
    local d=self.deps
    local mode,amount,response=d.motionSettings(side)
    if mode==0 then restoreMotion(state); return end
    local matrix=state.parts.mech:GetLocalToWorld()
    local root=readVec(Matrix.GetTranslation(matrix))
    local orientation=readQuat(Matrix.ToQuat(matrix))
    if not (orientation and root and len3(sub3(pose.base,root))<2.8) then restoreMotion(state); return end
    local inv=qconj(orientation)
    local v=qrot(inv,sub3(pose.wrist,sh))
    local span=len3(sub3(fa,sh))+len3(sub3(pose.wrist,fa))
    if span<.3 or span>1 then restoreMotion(state); return end
    local mount=qmul(pose.blade3Rot,qconj(Hybrid.BLADE3_MOUNT_ROT[side]))
    local bend=dot3(qrot(hand,Hybrid.HAND_ALONG_AXIS[side]),qrot(mount,{x=0,y=0,z=1}))
    local m=qmul(inv,mount)
    local result=d.motion(side-1,mode,Vector4.new(v.x,v.y,v.z,len3(v)/span),
        Vector4.new(m.x,m.y,m.z,m.w),Vector4.new(amount,response,bend,0))
    if not (result and result.w==1 and math.abs(result.x)<=.251 and math.abs(result.y)<=.12)
        or math.abs(result.x)+math.abs(result.y)<.0001 then restoreMotion(state); return end
    if not moveEdge(state,side,pose,root,orientation,result.x,result.y) then return false end
    if not state.motionReported then
        state.motionReported=true
        Hybrid.log('event=hybrid_motion active=true side='..Hybrid.HAND_NAMES[side])
    end
    if result.z==1 and now>=(self.motionSoundAt or 0) and d.playSound and d.drawSounds and d.drawSounds[1] then
        self.motionSoundAt=now+1.1
        pcall(d.playSound,player,d.drawSounds[1][1])
    end
end

function Hybrid:_releaseBones(side)
    local state = self.bones[side]
    if not state then return end
    restoreMotion(state)
    for _, c in pairs(state.parts) do pcall(applyPose,self.deps,c,0) end
    state.shown, state.look, state.since, state.reported = nil,nil,nil,nil
end

local function usable(d,c)
    return c:IsEnabled() and d.armReady(c) and d.armAttached(c)
end

local function rendered(d,c,mask,look)
    local plane = d.posePlane and d.posePlane(c) or -2
    local groups = d.poseGroups and tonumber(d.poseGroups(c))
    -- Le port peut changer de plan stéréo sans perdre le proxy.
    local present=plane~=-1 or groups and groups>0 and d.poseCanReveal and d.poseCanReveal(c)
    return usable(d,c) and tonumber(c.chunkMask)==mask and present
        and (not d.poseGroups or (groups and groups>0 and c.meshAppearance==CName.new(look)))
        and (not d.poseCanReveal or d.poseCanReveal(c)), plane, groups
end

local function sameComponent(d,a,b)
    if a==b then return true end
    if not d.componentKey then return false end
    local ok,key,old=pcall(function() return d.componentKey(a),d.componentKey(b) end)
    return ok and key~=nil and key~=0 and key==old
end

-- Le remplacement d'une tenue peut laisser les deux anciens proxies vivants.
-- Vérifier l'identité à la fin du geste, puis à cadence réduite en maintien.
local function syncPair(d,player,state,side,now)
    state.nextCheck=now+.16
    state.missing={}
    for _,part in ipairs(Hybrid.BONE_PARTS) do
        local name=('pco_mantis_hybrid_%s_%s'):format(part,Hybrid.HAND_NAMES[side])
        local c=player:FindComponentByName(CName.new(name))
        local old=state.parts[part]
        if not c then
            state.missing[part]=true
        elseif not sameComponent(d,c,old) then
            restoreMotion(state)
            state.motionFailed=nil
            pcall(applyPose,d,old,0)
            state.parts[part]=c
            state.loaded[part]=nil
            state.shown,state.samples,state.confirm=nil,0,true
            state.since=state.since or now
            Hybrid.log(('event=hybrid_component_changed side=%s part=%s'):format(Hybrid.HAND_NAMES[side],part))
        end
    end
end

function Hybrid:_drawBones(player,side,app,now)
    local d, poses = self.deps, Hybrid.bonePoses
    if not (poses and poses.masks and d.armReady and d.armAttached and d.poseRefresh) then return end
    local state = self:_boneState(player,side)
    if not state then
        self.pairMissingAt=self.pairMissingAt or now
        if now-self.pairMissingAt>.65 then
            self.bones[side]={parts={},failed=true}
            Hybrid.log('event=hybrid_render_failed reason=components_missing side='..Hybrid.HAND_NAMES[side])
        end
        return
    end
    self.pairMissingAt=nil
    if state.failed then return end
    local k=Hybrid.poseIndex(self.progress)
    if not k then self:_releaseBones(side); return end
    if k==#poses.frames and (state.request~=k or now>=(state.nextCheck or 0) or state.since) then
        syncPair(d,player,state,side,now)
    end
    local mech,edge=state.parts.mech,state.parts.edge
    if state.request~=k then
        state.request,state.since,state.retried,state.samples=k,now,nil,0
    end
    local masks=poses.masks
    -- Le troisième groupe de chaque pose porte le sang. La matière est
    -- déjà chargée et sa visibilité ne dépend pas du changement de teinte.
    local stained=self.stained[side]==true
    local edgeMask=masks.edge[k]-(stained and 0 or 4*8^(k-1))
    local stage=k==#poses.frames and app~='thermal' and clamp(self.heatStages[side] or 0,0,30) or 0
    if stage>0 then
        -- Remplacer le métal de la dernière pose. Même au niveau 30, tous
        -- les bits utiles sont des multiples de 2^21 et restent exacts en Lua.
        edgeMask=edgeMask-2^21+2^(23+stage)
    end
    if state.shown~=k or state.look~=app or state.refresh.edge or state.refresh.mech
        or tonumber(edge.chunkMask)~=edgeMask
        or tonumber(mech.chunkMask)~=masks.mech[k] then
        if not (edge:IsEnabled() and mech:IsEnabled() and d.armReady(edge) and d.armReady(mech)) then
            if not state.since then state.since=now end
        else
            local function draw(part,c)
                if state.missing[part] then return false end
                -- Un seul chargement asynchrone par nouvel objet. Les changements
                -- de pose et les variations thermiques restent des rafraîchissements.
                local first=not state.loaded[part]
                state.loaded[part]=true
                local mask=part=='edge' and edgeMask or masks.mech[k]
                local look=CName.new(app)
                local accepted=applyPose(d,c,mask,look,first,state.refresh[part])
                state.refresh[part]=not accepted
                return accepted
            end
            local setEdge=draw('edge',edge)
            local setMech=draw('mech',mech)
            if setEdge and setMech then
                local needsConfirmation=state.shown~=k or state.look~=app
                state.shown,state.look=k,app
                if k==#poses.frames and needsConfirmation and (d.posePlane or d.poseGroups) then
                    state.samples,state.confirm=0,true
                end
            else
                state.shown=nil
            end
        end
    end
    local blade,bp,bg=rendered(d,edge,edgeMask,app)
    local joint,mp,mg=rendered(d,mech,masks.mech[k],app)
    blade,joint=blade and not state.missing.edge,joint and not state.missing.mech
    if not (blade and joint and state.shown==k) then
        state.since=state.since or now
        state.samples=0
        if k<#poses.frames or self.goal==0 then
            if self.goal==1 and not state.skipped then
                state.skipped=true
                Hybrid.log(('event=hybrid_intermediate_skipped side=%s pose=%d'):format(Hybrid.HAND_NAMES[side],k))
            end
            return
        end
        -- Les composants peuvent changer sans changement d'EntityID. Ne pas
        -- recharger un composant valide pour réparer l'autre.
        state.confirm=true
        if not state.retried and now-state.since>=.085 then
            state.retried=true
            self.hybridSlots,self.itemSlots=nil,nil
            local function recover(part,c)
                if state.missing[part] or not c:IsEnabled() or not d.armReady(c) then return end
                local needsLoad=not state.reported or (part=='edge' and bg==-4 or part=='mech' and mg==-4)
                applyPose(d,c,part=='edge' and edgeMask or masks.mech[k],CName.new(app),needsLoad,true)
            end
            if not blade then recover('edge',edge) end
            if not joint then recover('mech',mech) end
            Hybrid.log(('event=hybrid_render_retry side=%s pose=%d planes=%s,%s groups=%s,%s live=%s'):format(
                Hybrid.HAND_NAMES[side],k,tostring(bp),tostring(mp),tostring(bg),tostring(mg),tostring(state.reported==true)))
        end
        if now-state.since>.65 then
            Hybrid.log(('event=hybrid_render_failed side=%s pose=%d edge=%s mech=%s planes=%s,%s groups=%s,%s'):format(
                Hybrid.HAND_NAMES[side],k,tostring(blade),tostring(joint),tostring(bp),tostring(mp),tostring(bg),tostring(mg)))
            self:_releaseBones(side)
            state.failed=true
            self:_restoreArm(side)
        end
        return
    end
    if state.confirm then
        state.samples=state.samples+1
        if state.samples<2 then return end
        state.confirm=nil
    end
    state.since,state.retried=nil,nil
    if k==#poses.frames and state.stained~=stained then
        if stained or state.stained then
            Hybrid.log(('event=hybrid_blood side=%s visible=%s groups=%s'):format(
                Hybrid.HAND_NAMES[side],tostring(stained),tostring(bg)))
        end
        state.stained=stained
    end
    if k==#poses.frames and not state.reported then
        state.reported=true
        Hybrid.log(('event=hybrid_render_ready side=%s pose=%d look=%s planes=%s,%s groups=%s,%s'):format(
            Hybrid.HAND_NAMES[side],k,app,tostring(bp),tostring(mp),tostring(bg),tostring(mg)))
    end
    return k
end

function Hybrid:_hideBlade(side)
    if side==self.side then self.pairMissingAt=nil end
    local state=self.bones[side]
    if state then
        self:_releaseBones(side)
        self.bones[side]=nil
    end
    self:_restoreArm(side)
    self.heatStages[side] = 0
    self.heatLevels[side] = 0
    self.stained[side] = false
end

function Hybrid:_hideAll()
    for side = 1, 2 do self:_hideBlade(side) end
end

function Hybrid:_restoreArm(side)
    local arm = self.openArms[side]
    if not arm then return end
    for _, closed in pairs(arm.hidden) do self.deps.setArmMask(closed.component, closed.mask, 0) end
    if arm.staged then
        self.deps.setArmMask(arm.component, 0)
        if self.deps.armDissolve then self.deps.armDissolve(arm.component, false) end
    end
    self.openArms[side] = nil
end

-- La main et l'avant-bras partagent le même maillage. Seule une peau ouverte
-- effectivement rendue peut remplacer cette couche. La lame reste indépendante.
function Hybrid:_drawArm(player, side, shownPose, now)
    local d = self.deps
    if not (d.closedArmLayers and d.setArmMask and d.armReady and d.armAttached and d.armDissolve) then return end
    local masks=Hybrid.bonePoses and Hybrid.bonePoses.masks.skin
    if not masks then return end
    local arm = self.openArms[side]
    if not arm then
        arm = {hidden={},scanAt=0,samples=0}
        self.openArms[side] = arm
    end
    if arm.fallback then
        if not arm.retryAt or now<arm.retryAt or self.goal~=1 then return end
        arm={hidden={},scanAt=0,samples=0,recovered=true}
        self.openArms[side]=arm
    end
    local function fallback(reason)
        self:_restoreArm(side)
        local retry=not arm.recovered and (reason=='load' or reason=='timeout' or reason=='lost' or reason=='appearance' or reason=='changed' or reason=='mask')
        self.openArms[side]={hidden={},fallback=true,retryAt=retry and now+.35 or nil}
        Hybrid.log(('event=hybrid_arm_native side=%s reason=%s'):format(Hybrid.HAND_NAMES[side],reason))
    end
    if arm.stableAt and now>=arm.stableAt then arm.recovered=nil end
    local skin=arm.component
    if not skin or now>=(arm.checkAt or 0) then
        local current=player:FindComponentByName(CName.new('pco_mantis_hybrid_skin_' .. Hybrid.HAND_NAMES[side]))
        if skin and (not current or not sameComponent(d,current,skin)) then return fallback('changed') end
        skin=current
        arm.checkAt=now+.16
    end
    arm.component=skin
    local plane
    local currentPose=shownPose or Hybrid.poseIndex(self.progress)
    local mask=masks[currentPose] or arm.mask or masks[1]
    if arm.staged then
        plane = d.posePlane and d.posePlane(skin) or -2
        local groups=d.poseGroups and tonumber(d.poseGroups(skin))
        local surface=plane==0 or plane==2 or (groups==7 and d.poseCanReveal and d.poseCanReveal(skin))
        local ready=surface and (not d.poseGroups or groups==7) and tonumber(skin.chunkMask)==arm.mask and usable(d,skin)
        if arm.revealed then
            if not ready or (d.poseCanReveal and not d.poseCanReveal(skin)) then return fallback('lost') end
        else
            arm.samples = ready and arm.samples+1 or 0
            if arm.samples<2 then
                if now-arm.since>.65 then
                    fallback('timeout')
                elseif not arm.refreshed and now-arm.since>=.085 and d.armReady(skin) then
                    arm.refreshed=true
                    d.poseRefresh(skin)
                end
                return
            end
        end
    end
    -- Le changement de pose ne recharge pas l'apparence. Il suit aussi le repli.
    if arm.staged and mask~=arm.mask then
        if not applyPose(d,skin,mask,nil,false) then return fallback('mask') end
        arm.mask=mask
    end
    if now < arm.scanAt then return end
    local layers = d.closedArmLayers(player,side)
    if not arm.staged then
        if not (skin and layers[1] and skin:IsEnabled() and d.armReady(skin)) then return end
        if not d.posePlane then return fallback('no_plane') end
        if not d.armDissolve(skin,true) then return end
        arm.staged,arm.since,arm.look=true,now,layers[1].appearance
        arm.mask=mask
        local ok,loaded=pcall(applyPose,d,skin,mask,CName.new(arm.look),true)
        if not ok or not loaded then fallback('load') end
        return
    end
    if not arm.revealed then
        if not shownPose or not layers[1] then return end
        if layers[1].appearance~=arm.look then return fallback('appearance') end
        if not arm.visible then
            if not d.armDissolve(skin,false) then return fallback('dissolve') end
            arm.visible=true
            return
        end
        if d.poseCanReveal and not d.poseCanReveal(skin) then return fallback('hidden') end
        arm.revealed=true
        arm.stableAt=now+.25
        if self.bones[side] then self.bones[side].nextCheck=0 end
        Hybrid.log(('event=hybrid_arm_open side=%s look=%s closed=%d plane=%d'):format(
            Hybrid.HAND_NAMES[side],arm.look,#layers,plane))
    end
    arm.scanAt=now+.06
    for _,closed in ipairs(layers) do
        if not d.setArmMask(closed.component,0,closed.mask) then return fallback('swap') end
        arm.hidden[closed.key]=closed
    end
end

function Hybrid:_refreshElement(player, now)
    if now - self.elementAt < 0.8 then return self.element end
    self.elementAt = now
    self.maxTac = false
    if type(player.PCOMantisGetInstalledAppearance) == 'function' then
        local ok, appearance = pcall(player.PCOMantisGetInstalledAppearance, player)
        if ok and appearance then
            local name = NameToString and NameToString(appearance) or tostring(appearance)
            self.maxTac = name == 'max_tac'
        end
    end
    if type(player.PCOMantisGetInstalledElement) == 'function' then
        local ok, cn = pcall(function() return player:PCOMantisGetInstalledElement() end)
        if ok and cn then
            local name = type(NameToString) == 'function' and NameToString(cn) or tostring(cn)
            local lower = string.lower(name or '')
            if lower == 'thermal' or lower == 'electric' or lower == 'chemical' or lower == 'physical' then
                self.element = lower
                return self.element
            end
        end
    end
    self.element = 'physical'
    return self.element
end

function Hybrid:_isDualWielding(player, shared)
    if type(shared) == 'function' then
        local ok, v = pcall(shared, Hybrid.DUAL_WIELD_SLOT)
        if ok and type(v) == 'number' and v > 0.5 then return true end
    end
    if GameObject and type(GameObject.IsDualWielding) == 'function' then
        local ok, dw = pcall(GameObject.IsDualWielding, player)
        if ok and dw == true then return true end
    end
    return false
end

function Hybrid:_isHandClaimedByReload(side, shared)
    if type(shared) ~= 'function' then return false end
    local ok, owned = pcall(shared, Hybrid.RELOAD_OWNED_SLOT)
    if not (ok and type(owned) == 'number' and owned == owned) then return false end
    if owned < -0.5 or owned >= 0.5 then
        self.reloadSlotLive = true
    end
    if not self.reloadSlotLive then return false end
    return owned > -0.5 and math.floor(owned + 0.5) == (side - 1)
end

function Hybrid:_determineSide()
    local fn = self.deps.weaponInLeftHand
    if type(fn) == 'function' then
        local ok, inLeft = pcall(fn)
        if ok and inLeft == true then return 2 end -- Arme à gauche -> lame hybride à droite
    end
    return 1 -- Arme à droite (défaut droitier) -> lame hybride à gauche
end

function Hybrid:_handsTooCloseForDeploy()
    local rawFn = self.deps.rawHandWorld
    if type(rawFn) ~= 'function' then return false end
    local ok1, p1 = pcall(rawFn, 0)
    local ok2, p2 = pcall(rawFn, 1)
    local v1, v2 = ok1 and readVec(p1), ok2 and readVec(p2)
    if not (v1 and v2) then return false end
    return len3(sub3(v1, v2)) < Hybrid.TWO_HAND_GUARD_M
end

function Hybrid:_playCue(player, side, deploy)
    self.pendingDraw=nil
    self.drawCue = deploy and 1 or nil
    if not deploy and player and self.deps.playSound then
        for _, cue in ipairs(self.deps.foldSounds or {}) do pcall(self.deps.playSound, player, cue) end
    end
    if self.deps.hapticPulse then
        pcall(self.deps.hapticPulse, side - 1, deploy and 0.65 or 0.45, deploy and 45 or 35)
    end
end

-- Geste unifié avec les Mantis Blades normales : Gâchette de la main libre (`triggerSlots`) + coup sec du poignet.
-- Évite tout conflit avec les modules Grip du port VR (rechargement manuel, holsters, ceinture tactique, prise 2 mains).
function Hybrid:_updateGesture(side, dt, now, retract)
    local shared = self.deps.shared
    local handMotion = self.deps.handMotion
    local actSlots = self.deps.triggerSlots or self.deps.grabSlots or {154, 160}
    local trackedSlots = self.deps.trackedSlots or {0, 8}
    if not (shared and handMotion) then return nil end

    if shared(trackedSlots[side]) < 0.5 then
        self.down, self.blocked, self.stroke, self.rearmWait = true, true, nil, 0
        return nil
    end
    local trig = shared(actSlots[side])
    if trig < 0.35 then
        self.down, self.blocked, self.stroke, self.rearmWait = false, false, nil, 0
        if retract and self.deps.filterFold then return self.deps.filterFold(side,nil,dt) end
        return nil
    end
    local vel = handMotion(side - 1, false)
    local v = readVec(vel)
    if retract and self.deps.dashProtected and self.deps.dashProtected(side) then
        self.down,self.blocked,self.stroke=true,true,nil
        return nil
    end
    if retract and self.deps.filterFold then
        local late=self.deps.filterFold(side,nil,dt)
        if late then return late end
    end
    local speed=Flick.speed(v)
    if speed and speed<.25 then self.rearmWait = math.max(0,(self.rearmWait or 0)-dt) end
    if trig >= 0.55 and not self.blocked and not self.stroke and (not self.down or self.rearmWait == 0) then
        if not retract and self:_handsTooCloseForDeploy() then
            return nil
        end
        self.down = true
        self.stroke = {action = retract and 'retract' or 'deploy', travel = 0, peak = 0, pause = 0}
    end
    local stroke = self.stroke
    if not stroke then return nil end
    if (stroke.action == 'retract') ~= retract then
        self.stroke, self.rearmWait = nil, 0.18
        return nil
    end
    if speed and speed>=.35 then self.ltBlockUntil=math.max(self.ltBlockUntil or 0,now+.20) end
    local sensitivity=self.deps.sensitivity and self.deps.sensitivity(retract)
    if Flick.advance(stroke,v,speed,dt,sensitivity) then
        self.stroke,self.rearmWait=nil,.28
        self.ltBlockUntil=math.max(self.ltBlockUntil or 0,now+.25)
        if retract and self.deps.filterFold then return self.deps.filterFold(side,stroke.action,dt) end
        return stroke.action
    end
end

-- Transition fluide : si la lame du bras libre était déjà déployée en mode Mantis natif lorsqu'on dégaine une arme.
function Hybrid:handoffFromNative(side, player, now)
    if side ~= 1 and side ~= 2 then return end
    self.side = side
    self.goal = 1
    self.progress = 1
    self.drawCue,self.pendingDraw=nil,nil
    self.stroke = nil
    self.rearmWait = 0.28
    self.liveLogged = false
    self.poseFailLogged = false
    self:_setTwoHandSuppress(true)
    Hybrid.log('event=hybrid_handoff side=' .. Hybrid.HAND_NAMES[side])
    if player then self:_resolveComponents(player) end
end

function Hybrid:isOpen()
    if not self.side or self.goal~=1 or self.progress<.90 then return false end
    local state=self.bones[self.side]
    return not self.deps.poseRefresh or (state and state.reported and not state.since and not state.failed) or false
end

-- Maintien seulement si une prise existe déjà et si la paire a été vue.
function Hybrid:recovering()
    local state=self.bones[self.side]
    return self.goal==1 and state and state.reported and state.since~=nil and not state.failed
end

function Hybrid:isActive()
    return self.side ~= nil and (self.goal > 0 or self.progress > 0.01)
end

function Hybrid:clear(player, reason)
    local wasActive = self:isActive()
    self.goal = 0
    self.progress = 0
    self.stroke = nil
    self.drawCue,self.pendingDraw=nil,nil
    self.down, self.blocked, self.rearmWait = true, true, 0
    self.liveLogged = false
    self.poseFailLogged = false
    self.elementAt = -10
    self:_setTwoHandSuppress(false)
    self:_hideAll()
    self.hybridSlots,self.itemSlots=nil,nil
    if wasActive and reason then
        Hybrid.log('event=hybrid_cleared reason=' .. tostring(reason))
    end
    self.side = nil
end

-- Une lame déjà ouverte reste sur le même bras si l'autre main se libère.
-- `passive` (scanner ouvert) garde la lame sur le bras sans lire les gestes ni bloquer la gâchette gauche.
-- Retourne `blades, deployed, hSide, fullyOpen, element`.
function Hybrid:update(player, dt, now, hybridEnabled, hasMantisInstalled, scene, passive, unarmed)
    if not (player and hybridEnabled and hasMantisInstalled and not scene) then
        self:clear(player, not hybridEnabled and 'disabled' or scene and 'scene' or nil)
        return nil, {false, false}, nil, false, 'physical'
    end
    if not unarmed and self:_isDualWielding(player, self.deps.shared) then
        self:clear(player, 'dual_wield')
        return nil, {false, false}, nil, false, 'physical'
    end

    local hSide = unarmed and self.side or self:_determineSide()
    if self.side and self.side ~= hSide then
        self.drawCue=nil
        self:_hideBlade(self.side)
        self.goal, self.progress, self.stroke = 0, 0, nil
        self.drawCue,self.pendingDraw=nil,nil
        self.liveLogged, self.poseFailLogged = false, false
    end
    self.side = hSide

    local claimedByReload = not passive and not unarmed and self:_isHandClaimedByReload(hSide, self.deps.shared)
    -- Arme à lancer en main : la gâchette de la main libre vise et lance, comme dans le jeu. Une lame déjà sortie la garde.
    local throwing = self.goal == 0 and not unarmed and self.deps.throwHeld and self.deps.throwHeld() == true
    if throwing then self.ltBlockUntil = nil end
    if passive or claimedByReload or throwing or self.deps.swordDash and self.deps.swordDash() then
        -- Le chargeur et l'étui réservent la main sans modifier sa pose.
        self.down,self.blocked,self.stroke=true,true,nil
    else
        local retract = self.goal == 1
        local action = self:_updateGesture(hSide, dt, now, retract)
        if action == 'deploy' and self.goal == 0 and not unarmed then
            self.hybridSlots,self.itemSlots=nil,nil
            self.goal = 1
            self.liveLogged = false
            self.poseFailLogged = false
            Hybrid.log('event=hybrid_deploy side=' .. Hybrid.HAND_NAMES[hSide])
            self.pendingDraw=true
        elseif action == 'retract' and self.goal == 1 then
            self.goal = 0
            self.liveLogged = false
            Hybrid.log('event=hybrid_retract side=' .. Hybrid.HAND_NAMES[hSide] .. ' reason=gesture')
            self:_playCue(player, hSide, false)
        end
    end

    if not passive and self.ltBlockUntil and now < self.ltBlockUntil then
        self:_blockLeftTrigger(hSide, true)
    end

    local dur = self.goal == 1 and Hybrid.OPEN_SECONDS or Hybrid.CLOSE_SECONDS
    local prior = self.progress
    -- Les poses intermédiaires sont échantillonnées sur l'horloge du geste.
    -- Un proxy en retard ne bloque jamais l'arrivée à la paire ouverte.
    self.progress = clamp(self.goal, prior - dt / dur, prior + dt / dur)
    if prior ~= self.goal and self.progress == self.goal then
        Hybrid.log(('event=hybrid_animation_complete side=%s extension=%d'):format(
            Hybrid.HAND_NAMES[hSide], self.goal))
    end

    local activeVis = self.progress > 0.01 or self.goal == 1
    self:_setTwoHandSuppress(activeVis)

    local otherSide = hSide == 1 and 2 or 1
    self:_hideBlade(otherSide)
    if not activeVis then
        self:_hideBlade(hSide)
        return nil, {false, false}, hSide, false, self.element
    end

    local elem = self:_refreshElement(player, now)
    local app = self.maxTac and 'max_tac' or Hybrid.appearanceForElement(elem)
    if not self:_resolveComponents(player) then
        self:_hideBlade(hSide)
        return nil, {false, false}, hSide, false, elem
    end

    local okDraw, shown = pcall(self._drawBones,self,player,hSide,app,now)
    if not okDraw then
        self:_releaseBones(hSide)
        self:clear(player,'render_error')
        Hybrid.log('event=hybrid_render_failed reason=exception side='..Hybrid.HAND_NAMES[hSide]..' error='..tostring(shown))
        return nil,{false,false},hSide,false,elem
    end
    if self.bones[hSide] and self.bones[hSide].failed then
        self:clear(player,'render_incomplete')
        return nil,{false,false},hSide,false,elem
    end
    if shown and self.pendingDraw and self.goal==1 then self:_playCue(player,hSide,true) end
    local cues=self.deps.drawSounds
    while shown and self.drawCue and cues and self.deps.playSound and self.goal==1
        and self.progress >= (self.drawCue-1)/23 do
        for _, cue in ipairs(cues[self.drawCue]) do pcall(self.deps.playSound,player,cue) end
        self.drawCue = self.drawCue < #cues and self.drawCue+1 or nil
    end
    -- Préparer le volet dès le premier échantillon, même si la paire attend son proxy.
    do
        local ok,err=pcall(self._drawArm,self,player,hSide,shown,now)
        if not ok then
            self:_restoreArm(hSide)
            self.openArms[hSide]={hidden={},fallback=true}
            Hybrid.log('event=hybrid_arm_native reason=exception error='..tostring(err))
        end
    end
    local state=self.bones[hSide]
    if not shown or self.goal~=1 or self.progress<1 then restoreMotion(state) end
    if not shown and (self.deps.poseRefresh or self.deps.armReady) then
        return nil, {false, false}, hSide, false, elem
    end
    local faPos, faRot = readSlotWorld(self.hybridSlots, Hybrid.FOREARM_SLOTS[hSide])
    local shPos = readSlotWorld(self.hybridSlots, Hybrid.ARM_SLOTS[hSide])
        or readSlotWorld(self.itemSlots, Hybrid.ITEM_ARM_SLOTS[hSide])
    local wristPos, handRot = readSlotWorld(self.itemSlots, Hybrid.HAND_SLOTS[hSide])
    local index = shown or Hybrid.poseIndex(self.progress)
    local twistPos, twistRot = readSlotWorld(self.hybridSlots, Hybrid.TWIST_SLOTS[hSide])
    local pose = index and Hybrid.boneBladePose(hSide, twistPos, twistRot, index)
    if pose then
        pose.wrist, pose.forearm = wristPos, faPos
        pose.forearmSrc = 'twist'
    elseif not shown and wristPos and handRot then
        pose = Hybrid.computeBladePose(hSide, faPos, faRot, wristPos, handRot, self.progress, shPos)
    end
    if not pose then
        restoreMotion(state)
        self.hybridSlots,self.itemSlots=nil,nil
        if not self.poseFailLogged then
            self.poseFailLogged = true
            Hybrid.log(('event=hybrid_pose_failed side=%s wrist=%s handRot=%s fa=%s sh=%s'):format(
                Hybrid.HAND_NAMES[hSide], tostring(wristPos ~= nil), tostring(handRot ~= nil),
                tostring(faPos ~= nil), tostring(shPos ~= nil)))
        end
        return nil, {false, false}, hSide, false, elem
    end

    local fullyOpen = self.goal==1 and self.progress >= 0.90 and (not shown or shown == #Hybrid.bonePoses.frames)
    if fullyOpen and shown and self.progress==1 and state and not state.motionFailed and self.deps.motion
        and self.deps.motionSettings and handRot and wristPos and shPos and faPos and not passive and not claimedByReload then
        local ok,accepted=pcall(stepMotion,self,state,hSide,pose,faPos,shPos,handRot,now,player)
        if not ok or accepted==false then
            restoreMotion(state)
            state.motionFailed=true
            Hybrid.log('event=hybrid_motion fallback=stock side='..Hybrid.HAND_NAMES[hSide])
        end
    else
        restoreMotion(state)
    end
    local rigOk = false
    if fullyOpen and pose.wrist and type(self.deps.physxHybridRig) == 'function' and Vector4 then
        local okRig, resRig = pcall(self.deps.physxHybridRig,
            hSide - 1,
            Vector4.new(pose.wrist.x, pose.wrist.y, pose.wrist.z, 1),
            Vector4.new(pose.blade3Pos.x, pose.blade3Pos.y, pose.blade3Pos.z, 1),
            Vector4.new(pose.blade3Rot.x, pose.blade3Rot.y, pose.blade3Rot.z, pose.blade3Rot.w)
        )
        rigOk = okRig and resRig == true
        if rigOk and self.deps.physxHybridPose then
            local ok, solved = pcall(self.deps.physxHybridPose, hSide - 1)
            local p = ok and solved and readVec(solved[1])
            local q = p and readQuat(solved[2])
            -- Refuser une pose physique périmée qui placerait la ligne de contact hors de la lame visible.
            if q and len3(sub3(p, pose.blade3Pos)) < .08
                and len3(sub3(add3(p, qrot(q, Hybrid.TIP_LOCAL[hSide])), pose.tip)) < .10 then
                pose.blade3Pos, pose.blade3Rot = p, q
                pose.base = add3(p, qrot(q, Hybrid.BASE_LOCAL[hSide]))
                pose.tip = add3(p, qrot(q, Hybrid.TIP_LOCAL[hSide]))
            end
        end
    end

    if fullyOpen and not rigOk and self.deps.physxHybridRig and now>=(self.retryRigAfter or 0) then
        self.retryRigAfter=now+.25
        self.hybridSlots,self.itemSlots=nil,nil
    end
    if fullyOpen and not self.liveLogged then
        self.liveLogged = true
        local gap=pose.wrist and len3(sub3(pose.blade3Pos,pose.wrist)) or -1
        Hybrid.log(('event=hybrid_live side=%s app=%s forearm=%s pose=%s rig=%s wrist_m=%.3f'):format(
            Hybrid.HAND_NAMES[hSide], app, pose.forearmSrc, tostring(shown), tostring(rigOk),gap))
    end

    local blades = {
        [hSide] = {
            base = pose.base,
            tip = pose.tip,
            wrist = pose.wrist,
            handRotation = handRot,
            blade3Pos = pose.blade3Pos,
            blade3Rot = pose.blade3Rot,
            shoulder = shPos,
            forearm = pose.forearm,
        },
    }
    local deployed = {hSide == 1 and fullyOpen, hSide == 2 and fullyOpen}
    return blades, deployed, hSide, fullyOpen, elem
end

return Hybrid
