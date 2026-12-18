-- Parades physiques 3D Mantis (mêlée + renvoi de balles) pour Physical Combat Overhaul VR (Lot 3).
-- Analyse la géométrie réelle des lames gauche et droite, publie l'état de garde/parade vers parry_deflect.reds,
-- et déclenche étincelles 3D exactes sur la lame, haptique latéralisé et choc physique ImpactDrag.
local Parry = {}
Parry.__index = Parry

Parry.PARRY_SWING_SPEED = 1.8
Parry.PARRY_SWING_WINDOW = 0.14
Parry.CROSS_MAX_DIST = 0.12
Parry.MAX_SPARKS = 3
Parry.SPARK_LIFE = 0.20

Parry.AIM_MODES = {
    'Hybride lame + tireur',
    'Physique lame pure',
    'Auto vers le tireur',
}

Parry.KIND_NAMES = {
    [1] = 'melee_block',
    [2] = 'melee_parry',
    [3] = 'bullet_block',
    [4] = 'bullet_deflect',
    [5] = 'bullet_parry',
}

Parry.SIDE_NAMES = {
    [1] = 'left',
    [2] = 'right',
    [3] = 'both',
}

Parry.log = function() end

local function valid(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
end

local function dot(a, b)
    return a.x * b.x + a.y * b.y + a.z * b.z
end

local function cross(a, b)
    return {
        x = a.y * b.z - a.z * b.y,
        y = a.z * b.x - a.x * b.z,
        z = a.x * b.y - a.y * b.x,
    }
end

local function sub(a, b)
    return {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z}
end

local function addScaled(a, b, s)
    return {x = a.x + b.x * s, y = a.y + b.y * s, z = a.z + b.z * s}
end

local function len(v)
    return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
end

local function unit(v)
    local n = len(v)
    if n < 1e-5 then return nil end
    return {x = v.x / n, y = v.y / n, z = v.z / n}
end

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

local function horizUnit(v)
    if not valid(v) then return {x = 0, y = 1, z = 0} end
    local n = math.sqrt(v.x * v.x + v.y * v.y)
    if n < 1e-4 then return {x = 0, y = 1, z = 0} end
    return {x = v.x / n, y = v.y / n, z = 0}
end

-- Distance minimale entre deux segments 3D [p1,q1] et [p2,q2] (Ericson §5.1.9).
function Parry.closestSegments(p1, q1, p2, q2)
    local d1, d2, r = sub(q1, p1), sub(q2, p2), sub(p1, p2)
    local a, e, f = dot(d1, d1), dot(d2, d2), dot(d2, r)
    if a <= 1e-6 or e <= 1e-6 then return nil, nil, math.huge end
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
    local c1 = addScaled(p1, d1, s)
    local c2 = addScaled(p2, d2, t)
    return c1, c2, len(sub(c1, c2))
end

-- Normale du plat de la lame perpendiculaire à l'axe [base -> tip] et orientée vers l'avant (fwd).
function Parry.bladeNormal(base, tip, fwd)
    local axis = unit(sub(tip, base))
    local f = unit(fwd) or {x = 0, y = 1, z = 0}
    if not axis then return f end
    local proj = dot(f, axis)
    local perp = {x = f.x - axis.x * proj, y = f.y - axis.y * proj, z = f.z - axis.z * proj}
    local n = unit(perp)
    if not n then
        n = unit(cross(axis, {x = 0, y = 0, z = 1})) or {x = 0, y = 1, z = 0}
    end
    if dot(n, f) < 0 then
        n = {x = -n.x, y = -n.y, z = -n.z}
    end
    return n
end

-- Évalue la géométrie défensive d'une lame Mantis (garde statique, zone avant, vitesse relative, normale).
function Parry.evaluateBlade(blade, prevBlade, bodyDelta, dt, headPos, playerPos, fwd)
    if not (blade and valid(blade.base) and valid(blade.tip)) then
        return {open = false, inFront = false, guard = false, speed = 0}
    end
    local hf = horizUnit(fwd)
    local mid = {
        x = (blade.base.x + blade.tip.x) * 0.5,
        y = (blade.base.y + blade.tip.y) * 0.5,
        z = (blade.base.z + blade.tip.z) * 0.5,
    }
    local axis = unit(sub(blade.tip, blade.base)) or hf
    local origin = valid(headPos) and {x = headPos.x, y = headPos.y, z = headPos.z - 0.30}
        or (valid(playerPos) and {x = playerPos.x, y = playerPos.y, z = playerPos.z + 1.25})
        or mid
    local floorZ = valid(playerPos) and playerPos.z or (origin.z - 1.25)
    local topZ = valid(headPos) and headPos.z or (floorZ + 1.65)
    local rel = sub(mid, origin)
    local fwdDist = rel.x * hf.x + rel.y * hf.y
    local inFront = fwdDist >= -0.06 and fwdDist <= 0.95
        and mid.z >= floorZ + 0.68 and mid.z <= topZ + 0.40
    -- Une lame tenue transversale, diagonale ou verticale devant le buste compte en garde ;
    -- une lame pointée tout droit devant (|dot| > 0.82) est une posture d'estoc, pas de garde statique.
    local axisFwd = math.abs(axis.x * hf.x + axis.y * hf.y)
    local guard = inFront and mid.z >= floorZ + 0.74 and axisFwd <= 0.82
    local speed, transverseSpeed = 0, 0
    if prevBlade and valid(prevBlade.tip) and valid(prevBlade.base) and dt and dt > 0 and dt <= 0.15 then
        local bx = bodyDelta and bodyDelta.x or 0
        local by = bodyDelta and bodyDelta.y or 0
        local bz = bodyDelta and bodyDelta.z or 0
        local dTip = {
            x = blade.tip.x - prevBlade.tip.x - bx,
            y = blade.tip.y - prevBlade.tip.y - by,
            z = blade.tip.z - prevBlade.tip.z - bz,
        }
        local dMid = {
            x = mid.x - (prevBlade.base.x + prevBlade.tip.x) * 0.5 - bx,
            y = mid.y - (prevBlade.base.y + prevBlade.tip.y) * 0.5 - by,
            z = mid.z - (prevBlade.base.z + prevBlade.tip.z) * 0.5 - bz,
        }
        speed = math.max(len(dTip), len(dMid)) / dt
        transverseSpeed = math.max(len(addScaled(dTip, axis, -dot(dTip, axis))),
            len(addScaled(dMid, axis, -dot(dMid, axis)))) / dt
    end
    local norm = Parry.bladeNormal(blade.base, blade.tip, hf)
    return {
        open = true,
        inFront = inFront,
        guard = guard,
        speed = speed,
        transverseSpeed = transverseSpeed,
        mid = mid,
        axis = axis,
        norm = norm,
    }
end

function Parry.detectCrossGuard(bL, bR, lEval, rEval)
    if not (bL and bR and lEval and rEval and lEval.open and rEval.open) then return false end
    if not (lEval.inFront and rEval.inFront) then return false end
    local _, _, dist = Parry.closestSegments(bL.base, bL.tip, bR.base, bR.tip)
    if not dist or dist > Parry.CROSS_MAX_DIST then return false end
    -- Les lames doivent se croiser ou former un V/X devant soi (pas deux pointes parallèles tendues loin devant).
    local align = math.abs(dot(lEval.axis, rEval.axis))
    return align < 0.85
end

function Parry.packFlags(cfg)
    local f = 0
    if cfg.enabled then f = f + 1 end
    if cfg.bulletEnabled then f = f + 2 end
    if cfg.requirePerk then f = f + 4 end
    if cfg.leftOpen then f = f + 8 end
    if cfg.rightOpen then f = f + 16 end
    if cfg.leftGuard then f = f + 32 end
    if cfg.rightGuard then f = f + 64 end
    if cfg.leftParry then f = f + 128 end
    if cfg.rightParry then f = f + 256 end
    if cfg.crossGuard then f = f + 512 end
    return f
end

function Parry.new(deps)
    return setmetatable({
        deps = deps or {},
        swinging = {false, false},
        guard = {false, false},
        guardCue = {-math.huge, -math.huge},
        parryUntil = {0, 0},
        sparks = {},
        publishedActive = false,
        bridgeChecked = false,
        bridgeAvailable = true,
        sparkHeavy = nil,
        sparkLight = nil,
    }, Parry)
end

function Parry:init()
    if not FxResource then return false end
    local function makeFx(path)
        local ok, r = pcall(function()
            local fx = FxResource.new()
            fx.effect = path
            return fx
        end)
        return ok and r or nil
    end
    self.sparkHeavy = makeFx('base\\fx\\weapons\\impacts\\metal\\melee\\imp_metal_refl_chainsword.effect')
    self.sparkLight = makeFx('base\\fx\\weapons\\impacts\\metal\\melee\\imp_metal_refl_katana.effect')
    return self.sparkHeavy ~= nil or self.sparkLight ~= nil
end

function Parry:ageSparks(dt)
    local list = self.sparks
    for i = #list, 1, -1 do
        list[i].remaining = list[i].remaining - dt
        if list[i].remaining <= 0 then
            pcall(function() list[i].instance:Kill() end)
            table.remove(list, i)
        end
    end
end

function Parry:spawnSpark(resource, point, direction)
    if not (resource and valid(point)) then return end
    local fxSys = Game and Game.GetFxSystem and Game.GetFxSystem()
    if not fxSys then return end
    local dir = unit(direction) or {x = 0, y = 1, z = 0}
    local ok, inst = pcall(function()
        local pose = WorldTransform.new()
        WorldTransform.SetPosition(pose, Vector4.new(point.x, point.y, point.z, 1))
        if Quaternion and Quaternion.BuildFromDirectionVector then
            WorldTransform.SetOrientation(pose, Quaternion.BuildFromDirectionVector(Vector4.new(dir.x, dir.y, dir.z, 0)))
        end
        return fxSys:SpawnEffect(resource, pose, false)
    end)
    if not (ok and inst) then return end
    if #self.sparks >= Parry.MAX_SPARKS then
        local oldest = table.remove(self.sparks, 1)
        pcall(function() oldest.instance:Kill() end)
    end
    self.sparks[#self.sparks + 1] = {instance = inst, remaining = Parry.SPARK_LIFE}
end

function Parry:clear(player)
    self.swinging[1], self.swinging[2] = false, false
    self.guard[1], self.guard[2] = false, false
    self.parryUntil[1], self.parryUntil[2] = 0, 0
    if self.publishedActive then
        self.publishedActive = false
        if player and self.bridgeAvailable and type(player.PCOMantisClearGuardState) == 'function' then
            pcall(function() player:PCOMantisClearGuardState() end)
        end
    end
end

function Parry:shutdown(player)
    self:clear(player)
    for i = #self.sparks, 1, -1 do
        pcall(function() self.sparks[i].instance:Kill() end)
        self.sparks[i] = nil
    end
end

local HAPTIC_SPEC = {
    [1] = {0.65, 65, 0.060}, -- melee_block
    [2] = {0.95, 110, 0.085}, -- melee_parry
    [3] = {0.45, 38, 0.030}, -- bullet_block
    [4] = {0.62, 50, 0.035}, -- bullet_deflect
    [5] = {0.85, 75, 0.045}, -- bullet_parry
}

function Parry:consumeEvents(player, element, elemFx)
    if not (player and self.bridgeAvailable) then return 0 end
    local okCnt, count = pcall(function() return player:PCOMantisParryEventCount() end)
    if not (okCnt and type(count) == 'number' and count > 0) then return 0 end
    local okEv, list = pcall(function() return player:PCOMantisPopParryEvents() end)
    if not (okEv and type(list) == 'table' and #list >= 2) then return 0 end
    local processed = 0
    local zero = Vector4 and Vector4.new(0, 0, 0, 0) or {x = 0, y = 0, z = 0, w = 0}
    for i = 1, #list - 1, 2 do
        local v1, v2 = list[i], list[i + 1]
        if valid(v1) and valid(v2) and type(v1.w) == 'number' then
            local code = math.floor(v1.w + 0.5)
            local kind = math.floor(code / 10)
            local side = code % 10
            local spec = HAPTIC_SPEC[kind]
            if spec and (side == 1 or side == 2 or side == 3) then
                processed = processed + 1
                local hitPos = {x = v1.x, y = v1.y, z = v1.z}
                local outDir = {x = v2.x, y = v2.y, z = v2.z}
                local strength = type(v2.w) == 'number' and clamp(v2.w, 0.25, 1.0) or 0.75
                -- 1. Étincelles 3D exactes sur la lame qui a paré (+ flash élémentaire sur parade parfaite).
                local fxRes = (kind == 2 or kind == 5) and (self.sparkHeavy or self.sparkLight)
                    or (self.sparkLight or self.sparkHeavy)
                self:spawnSpark(fxRes, hitPos, outDir)
                local elem=type(element)=='table' and element[side] or element
                if (kind == 2 or kind == 5) and elem and elem ~= 'physical' and elemFx and elemFx[elem] then
                    self:spawnSpark(elemFx[elem], hitPos, outDir)
                end
                -- 2. Impulsion haptique latéralisée sur le(s) bras exact(s) + choc physique ImpactDrag.
                local amp = clamp(spec[1] * (0.75 + 0.25 * strength), 0.25, 1.0)
                local ms = spec[2]
                local dragDur = spec[3]
                for s = 1, 2 do
                    if side == 3 or side == s then
                        if self.deps.hapticPulse then pcall(self.deps.hapticPulse, s - 1, amp, ms) end
                        if self.deps.holdBlade then
                            pcall(self.deps.holdBlade, player, s - 1, 2, zero, outDir, dragDur)
                        end
                    end
                end
                Parry.log(('event=mantis_parry kind=%s side=%s strength=%.2f'):format(
                    Parry.KIND_NAMES[kind] or tostring(kind),
                    Parry.SIDE_NAMES[side] or tostring(side),
                    strength))
            end
        end
    end
    return processed
end

function Parry:update(ctx)
    local dt = ctx and ctx.dt or 0.016
    self:ageSparks(dt)
    local player = ctx and ctx.player
    if not (player and ctx.enabled) then
        self:clear(player)
        return nil
    end
    local deployed = ctx.deployed or {}
    local blades = ctx.blades or {}
    local prevBlades = ctx.prevBlades or {}
    if not (deployed[1] or deployed[2]) then
        self:clear(player)
        return nil
    end

    local now = ctx.now or 0
    local playerPos = ctx.playerPos
    if not valid(playerPos) then
        local okP, p = pcall(function() return player:GetWorldPosition() end)
        if okP and valid(p) then playerPos = p end
    end
    local fwd = ctx.headFwd
    if not valid(fwd) then
        local okF, f = pcall(function() return player:GetWorldForward() end)
        if okF and valid(f) then fwd = f end
    end
    fwd = horizUnit(fwd)

    local evals = {
        deployed[1] and Parry.evaluateBlade(blades[1], prevBlades[1], ctx.bodyDelta, dt, ctx.headPos, playerPos, fwd)
            or {open = false, inFront = false, guard = false, speed = 0},
        deployed[2] and Parry.evaluateBlade(blades[2], prevBlades[2], ctx.bodyDelta, dt, ctx.headPos, playerPos, fwd)
            or {open = false, inFront = false, guard = false, speed = 0},
    }
    local crossGuard = Parry.detectCrossGuard(
        deployed[1] and blades[1], deployed[2] and blades[2], evals[1], evals[2])
    if crossGuard then
        evals[1].guard = true
        evals[2].guard = true
    end

    local parryActive = {false, false}
    for s = 1, 2 do
        local ev = evals[s]
        if ev.guard and not self.guard[s] and now - self.guardCue[s] >= .75 and self.deps.hapticPulse then
            self.guardCue[s] = now
            pcall(self.deps.hapticPulse, s - 1, .14, 22)
        end
        self.guard[s] = ev.guard
        if ev.open then
            local swing = ev.guard and ev.transverseSpeed >= Parry.PARRY_SWING_SPEED
                and ev.transverseSpeed >= .72 * ev.speed
            if swing and not self.swinging[s] then
                self.parryUntil[s] = now + Parry.PARRY_SWING_WINDOW
            end
            parryActive[s] = ev.guard and now < self.parryUntil[s]
            self.swinging[s] = swing
        else
            self.swinging[s] = false
            self.parryUntil[s] = 0
        end
    end

    local state = {
        enabled = true,
        bulletEnabled = ctx.bulletEnabled ~= false,
        requirePerk = ctx.requirePerk == true,
        leftOpen = evals[1].open,
        rightOpen = evals[2].open,
        leftGuard = evals[1].guard,
        rightGuard = evals[2].guard,
        leftParry = parryActive[1],
        rightParry = parryActive[2],
        crossGuard = crossGuard,
        aimMode = clamp(math.floor(tonumber(ctx.aimMode) or 0), 0, 2),
        staminaEnabled = ctx.staminaEnabled ~= false,
    }
    local flags = Parry.packFlags(state)

    if self.bridgeAvailable then
        local bL = evals[1].open and blades[1] or nil
        local bR = evals[2].open and blades[2] or nil
        local nL = evals[1].norm or fwd
        local nR = evals[2].norm or fwd
        local ok = pcall(function()
            player:PCOMantisSetGuardState(
                flags,
                state.aimMode,
                Vector4.new(bL and bL.base.x or 0, bL and bL.base.y or 0, bL and bL.base.z or 0, evals[1].speed),
                Vector4.new(bL and bL.tip.x or 0, bL and bL.tip.y or 0, bL and bL.tip.z or 0, state.staminaEnabled and 1 or 0),
                Vector4.new(nL.x, nL.y, nL.z, 0),
                Vector4.new(bR and bR.base.x or 0, bR and bR.base.y or 0, bR and bR.base.z or 0, evals[2].speed),
                Vector4.new(bR and bR.tip.x or 0, bR and bR.tip.y or 0, bR and bR.tip.z or 0, 0),
                Vector4.new(nR.x, nR.y, nR.z, 0)
            )
        end)
        if not ok then
            if not self.bridgeChecked then
                self.bridgeChecked = true
                self.bridgeAvailable = false
                Parry.log('event=mantis_parry_bridge available=false')
            end
        else
            self.bridgeChecked = true
            self.publishedActive = true
            self:consumeEvents(player, ctx.element, ctx.elemFx)
        end
    end

    state.flags = flags
    state.evals = evals
    return state
end

return Parry
