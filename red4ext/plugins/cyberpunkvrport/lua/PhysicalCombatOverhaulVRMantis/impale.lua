-- Lot 2 : démembrement 3D des cadavres par os (allongés ou debout).
-- L'empalement libre (vivants, cadavres et membres en brochette) a été volontairement retiré (décision utilisateur)
-- afin de conserver des coups tranchants secs et fiables en combat ordinaire ; seuls les finishers gèrent le clouage.
local Impale = {}

Impale.FREE_IMPALE_ENABLED = false
Impale.THRUST_SPEED = 0.85        -- m/s : utilitaire géométrique d'estoc
Impale.THRUST_DOT = 0.74          -- cos(~42°) : alignement mouvement pointe / axe lame
Impale.SLASH_DISMEMBER_SPEED = 2.00 -- m/s : vitesse mini pour trancher un membre / tête sur cadavre
Impale.DISMEMBER_COOLDOWN = 0.28  -- s entre deux sections sur un même cadavre

-- Indices enum gameDismBodyPart : 0=LEFT_ARM, 1=RIGHT_ARM, 2=LEFT_LEG, 3=RIGHT_LEG, 4=HEAD, 5=BODY
Impale.PARTS = {
    LEFT_ARM = 0, RIGHT_ARM = 1, LEFT_LEG = 2, RIGHT_LEG = 3, HEAD = 4, BODY = 5
}

Impale.log = function() end

local function finite3(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
        and math.abs(v.x) < math.huge and math.abs(v.y) < math.huge and math.abs(v.z) < math.huge
end

local function sub(a, b) return {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z} end
local function add(a, b, s) return {x = a.x + b.x * s, y = a.y + b.y * s, z = a.z + b.z * s} end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function len(v) return math.sqrt(dot(v, v)) end
local function unit(v)
    local n = len(v)
    if n > 1e-4 then return {x = v.x / n, y = v.y / n, z = v.z / n}, n end
end
local function v4(v, w) return Vector4.new(v.x, v.y, v.z, w) end

function Impale.isThrust(base, tip, tipMove, dt)
    if not (finite3(base) and finite3(tip) and finite3(tipMove) and dt and dt > 0) then
        return false, nil, 0
    end
    local axis = unit(sub(tip, base))
    local moveDir, moveLen = unit(tipMove)
    if not (axis and moveDir) then return false, axis, 0 end
    local speed = moveLen / dt
    local align = dot(moveDir, axis)
    return speed >= Impale.THRUST_SPEED and align >= Impale.THRUST_DOT, axis, speed
end

function Impale.isLivingThrust(base, tip, tipMove, dt)
    if not (finite3(base) and finite3(tip) and finite3(tipMove) and dt and dt > 0) then
        return false, nil, 0
    end
    local axis = unit(sub(tip, base))
    local moveDir, moveLen = unit(tipMove)
    if not (axis and moveDir) then return false, axis, 0 end
    local speed = moveLen / dt
    local align = dot(moveDir, axis)
    return speed >= Impale.LIVING_THRUST_SPEED and align >= Impale.LIVING_THRUST_DOT, axis, speed
end

function Impale.thrustSample(base, tip, move, dt, now, prior)
    if not finite3(move) or not (dt and dt > 0) then return nil end
    local thrust, axis, speed = Impale.isThrust(base, tip, move, dt)
    if thrust then
        local peak = (prior and prior.speed and prior.speed > speed) and prior.speed or speed
        return {axis = axis, speed = math.min(peak, 8.0), untilAt = now + .14}
    end
    if prior and axis and now < prior.untilAt and dot(axis, prior.axis) >= .84 and dot(move, axis) >= -.004 then
        return prior
    end
end

-- Choisit le membre intact le plus proche en 3D sur un cadavre (tête, bras G/D, jambe G/D),
-- indépendant de la posture (allongé au sol, assis ou suspendu).
function Impale.pickCorpsePart(npc, hitPoint, severedSet)
    severedSet = severedSet or {}
    local slotMap = {
        {name = 'Head',         part = Impale.PARTS.HEAD,      bias = 0.03},
        {name = 'LeftForeArm',  part = Impale.PARTS.LEFT_ARM,  bias = 0.00},
        {name = 'LeftArm',      part = Impale.PARTS.LEFT_ARM,  bias = 0.02},
        {name = 'RightForeArm', part = Impale.PARTS.RIGHT_ARM, bias = 0.00},
        {name = 'RightArm',     part = Impale.PARTS.RIGHT_ARM, bias = 0.02},
        {name = 'LegLeft',      part = Impale.PARTS.LEFT_LEG,  bias = 0.00},
        {name = 'LegRight',     part = Impale.PARTS.RIGHT_LEG, bias = 0.00},
    }
    local bestPart, bestScore = nil, 1e9
    local okSlots, slots = pcall(function() return npc:GetSlotComponent() end)
    if okSlots and slots and CName then
        for _, item in ipairs(slotMap) do
            if not severedSet[item.part] then
                local okT, found, tr = pcall(function() return slots:GetSlotTransform(CName.new(item.name)) end)
                if okT and found and tr then
                    local okP, pos = pcall(function() return WorldPosition.ToVector4(WorldTransform.GetWorldPosition(tr)) end)
                    if okP and finite3(pos) then
                        local d = len(sub(hitPoint, pos)) - item.bias
                        if d < bestScore then
                            bestScore = d
                            bestPart = item.part
                        end
                    end
                end
            end
        end
    end
    if bestPart ~= nil and bestScore <= 0.72 then
        return bestPart
    end
    -- Repli par géométrie simple si le composant de slots est indisponible.
    local okPos, pos = pcall(function() return npc:GetWorldPosition() end)
    if not (okPos and finite3(pos)) then return nil end
    local fallbackOrder = {Impale.PARTS.HEAD, Impale.PARTS.RIGHT_ARM, Impale.PARTS.LEFT_ARM,
        Impale.PARTS.RIGHT_LEG, Impale.PARTS.LEFT_LEG}
    for _, part in ipairs(fallbackOrder) do
        if not severedSet[part] then return part end
    end
    return nil
end

local function pickCoreSlotPoint(npc, refPoint, maxDist)
    local okSlots, slots = pcall(function() return npc:GetSlotComponent() end)
    if not (okSlots and slots and CName) then return nil end
    local bestPos, bestDist, bestName = nil, maxDist or 0.45, nil
    for _, slotName in ipairs({'Chest', 'Head', 'Hips'}) do
        local okT, found, tr = pcall(function() return slots:GetSlotTransform(CName.new(slotName)) end)
        if okT and found and tr then
            local okP, pos = pcall(function() return WorldPosition.ToVector4(WorldTransform.GetWorldPosition(tr)) end)
            if okP and finite3(pos) then
                local d = len(sub(refPoint, pos))
                if d < bestDist then
                    bestDist = d
                    bestPos = pos
                    bestName = slotName
                end
            end
        end
    end
    return bestPos, bestName
end

local function readSlotPoint(npc, slotName)
    if not (npc and slotName and CName) then return nil end
    local okSlots, slots = pcall(function() return npc:GetSlotComponent() end)
    if not (okSlots and slots) then return nil end
    local okT, found, tr = pcall(function() return slots:GetSlotTransform(CName.new(slotName)) end)
    if not (okT and found and tr) then return nil end
    local okP, pos = pcall(function() return WorldPosition.ToVector4(WorldTransform.GetWorldPosition(tr)) end)
    if okP and finite3(pos) then return pos end
    return nil
end

local function pickLivingHandoffPoint(npc, curBlade, axis)
    local fallback = add(curBlade.tip, axis, -0.16)
    if not (npc and curBlade and finite3(curBlade.base) and finite3(curBlade.tip) and finite3(axis)) then
        return fallback
    end
    local core = pickCoreSlotPoint(npc, fallback, 0.55)
    if not core then return fallback end
    local seg = sub(curBlade.tip, curBlade.base)
    local bladeLen = len(seg)
    if bladeLen < 0.15 then return fallback end
    local proj = math.max(0.10, math.min(bladeLen - 0.08, dot(sub(core, curBlade.base), axis)))
    local onBlade = add(curBlade.base, axis, proj)
    if len(sub(core, onBlade)) <= 0.26 then
        return onBlade
    end
    return fallback
end

function Impale.new(deps)
    local m = {
        deps = deps or {},
        living = {nil, nil},       -- état d'empalement vivant par lame (1=G, 2=D)
        severed = {},              -- [entityKey] = { [partInt] = true, lastAt = t }
        skewerAt = {-10, -10},
        skewerSoundAt = {-10, -10},
        fleshDragHapticAt = {-10, -10},
        pendingSkewer = {nil, nil},
        freeStroke = {false, false},
        lastSkewerCount = {0, 0},
        recentSevers = {},         -- positions récentes de membres/têtes sectionnés (fenêtre 12 s)
    }

    local function haptic(self, side, amp, ms)
        if self.deps.hapticPulse then pcall(self.deps.hapticPulse, side - 1, amp, ms) end
    end

    local function playSound(self, player, cueName)
        if self.deps.playSound and player and CName then
            pcall(self.deps.playSound, player, CName.new(cueName))
        end
    end

    local function bloodFx(self, npc, point, dir)
        if self.deps.bloodFx then pcall(self.deps.bloodFx, point, dir, npc) end
    end

    local function bloodGain(self, npc, side, amount)
        if self.deps.onBloodGain then pcall(self.deps.onBloodGain, side, amount, npc) end
    end

    local function holdBlade(self, player, side, mode, point, axis, dur)
        if self.deps.holdBlade then pcall(self.deps.holdBlade, player, side - 1, mode, point, axis, dur) end
    end

    local function releaseLiving(self, player, side, reason, killToRagdoll, bladeTip, bladeAxis, now)
        local st = self.living[side]
        if not st then return end
        self.living[side] = nil
        if not killToRagdoll then
            holdBlade(self, player, side, 0)
        end
        if player and st.npc then
            pcall(function()
                if type(player.PCOMantisImpaleLiving) == 'function' then
                    player:PCOMantisImpaleLiving(st.npc, false, killToRagdoll == true)
                end
                if not killToRagdoll and st.npc.UnsetIndividualTimeDilation then
                    st.npc:UnsetIndividualTimeDilation(CName.new('None'))
                end
            end)
        end
        local heldSec = (now and st.startedAt) and (now - st.startedAt) or 0
        if not killToRagdoll and reason == 'pull_out' and heldSec >= 0.30
            and self.deps.onImpaleStrike and st.npc and finite3(bladeTip) and finite3(bladeAxis) then
            pcall(self.deps.onImpaleStrike, player, st.npc, st.key, side, bladeTip, bladeAxis, 2.4, reason, now)
        end
        if self.deps.onLivingReleased and st.key then
            pcall(self.deps.onLivingReleased, st.key, side, now or 0)
        end
        if killToRagdoll and self.deps.physxImpale and finite3(bladeTip) and finite3(bladeAxis) then
            -- Transfert immédiat au rail C++ PxD6Joint : garde brièvement FleshPin (<= 420 ms, coupé dès c > 0)
            -- pour que la lame reste dans le torse pendant que REDengine bascule le PNJ en ragdoll !
            local pinAnchor = (st.wristFromNpc and finite3(st.lastTrackRef))
                and add(st.lastTrackRef, st.wristFromNpc, 1) or nil
            if pinAnchor then
                holdBlade(self, player, side, 1, v4(pinAnchor, 1), v4(bladeAxis, 0), Impale.HANDOFF_PIN_HOLD)
            else
                holdBlade(self, player, side, 0)
            end
            self.pendingSkewer[side] = {
                point = bladeTip, axis = bladeAxis, at = now or 0, lastRetryAt = now or 0,
                handoff = true, npc = st.npc, holdingPin = pinAnchor ~= nil,
            }
            pcall(self.deps.physxImpale, side - 1, v4(bladeTip, 1), v4(bladeAxis, 0), Impale.MAX_SKEWER_SLOTS, 0, 0)
            haptic(self, side, 0.78, 65)
            bloodGain(self, st.npc, side, 0.85)
        else
            if killToRagdoll then holdBlade(self, player, side, 0) end
            haptic(self, side, 0.42, 35)
            bloodGain(self, st.npc, side, 0.45)
        end
        self.skewerSoundAt[side] = now or self.skewerSoundAt[side]
        playSound(self, player, side == 1 and 'w_cyb_finisher_mantis01_hit_L' or 'w_cyb_finisher_mantis01_hit_R')
        if finite3(bladeTip) and finite3(bladeAxis) then
            bloodFx(self, st.npc, bladeTip, bladeAxis)
        end
        Impale.log(('event=living_impale_release side=%d reason=%s ragdoll_handoff=%s'):format(
            side, tostring(reason), tostring(killToRagdoll == true)))
    end

    -- Indique à syncPhysXPeople si la lame `side` empale un PNJ vivant (toujours false : empalement libre retiré).
    function m:yieldsNpc()
        return false
    end

    function m:hasLiving()
        return false
    end

    function m:hasSkewer()
        return false
    end

    function m:releaseAll()
        if self.deps.physxUnimpale then
            pcall(self.deps.physxUnimpale, -1)
        end
        self.lastSkewerCount[1], self.lastSkewerCount[2] = 0, 0
        self.freeStroke[1], self.freeStroke[2] = false, false
        self.pendingSkewer[1], self.pendingSkewer[2] = nil, nil
    end

    -- Empalement libre sur PNJ vivant désactivé : laisse toujours la main au combat tranchant ordinaire.
    function m:onLivingContact()
        return false
    end

    -- Contact lame <-> cadavre : démembrement 3D du membre/tête touché sur coupe franche (>= 2,0 m/s),
    -- avec son de slash chair audible sur le joueur. Les coups non-démembants sont sonorisés par ordinaryContact.
    function m:onCorpseContact(player, npc, key, side, point, curBlade, tipMove, dt, now)
        if not (player and npc and curBlade and curBlade.base and curBlade.tip and tipMove and dt and dt > 0) then
            return nil
        end
        local axis = unit(sub(curBlade.tip, curBlade.base))
        local dir, moveLen = unit(tipMove)
        local speed = moveLen and (moveLen / dt) or 0
        if speed < Impale.SLASH_DISMEMBER_SPEED or not (dir and axis) or math.abs(dot(dir, axis)) > .68 then
            return nil
        end
        local rec = self.severed[key]
        if not rec then
            rec = {lastAt = -math.huge}
            self.severed[key] = rec
        end
        if now - rec.lastAt < Impale.DISMEMBER_COOLDOWN then return nil end
        rec.lastAt = now

        if type(player.PCOMantisDismemberCorpse) == 'function' then
            local part = Impale.pickCorpsePart(npc, point, rec)
            if part ~= nil then
                local okD, cut = pcall(function()
                    return player:PCOMantisDismemberCorpse(npc, part, v4(point, 1))
                end)
                if okD and cut then
                    rec[part] = true
                    self.recentSevers[#self.recentSevers + 1] = {
                        pos = {x = point.x, y = point.y, z = point.z}, at = now, part = part
                    }
                    if #self.recentSevers > 12 then table.remove(self.recentSevers, 1) end
                    haptic(self, side, 0.72, 55)
                    playSound(self, player, side == 1 and 'w_cyb_finisher_mantis01_hit_L' or 'w_cyb_finisher_mantis01_hit_R')
                    bloodFx(self, npc, point, dir or {x = 0, y = 0, z = 1})
                    bloodGain(self, npc, side, 0.80)
                    Impale.log(('event=corpse_dismember side=%d part=%d speed=%.2f'):format(side, part, speed))
                    return 'dismember'
                end
            end
        end
        return nil
    end

    -- Mise à jour légère : purge uniquement les repères de membres sectionnés expirés (> 14 s).
    function m:tick(_, _, _, _, _, now)
        for i = #self.recentSevers, 1, -1 do
            if now - self.recentSevers[i].at > 14 then table.remove(self.recentSevers, i) end
        end
    end

    return m
end

return Impale
