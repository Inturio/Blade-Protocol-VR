-- Le corps d'un ennemi vivant suit la lame plantée : la tête et le cou d'abord, puis le buste, le bassin et les genoux.
-- - La vraie main dit où la plaie devrait être (PCOMantisPenetrationPull) ; l'écart avec la place de repos du
--   corps devient un déplacement de l'os, dans le repère de l'ennemi. Rien ne dépend du corps déjà penché.
-- - La tête et le buste sont pliés par le port (VRNpcGrip), avec ses limites de cou et de colonne.
-- - Le bassin et les jambes sont les nôtres (PCOMantisBodyPose) : les pieds restent plantés, les genoux se plient.
--   Le port passe après, dans la même pose : la colonne part donc du bassin déjà déplacé.
-- - Un geste lent penche le corps. Un geste vif va plus vite que lui : le rail natif arrache la lame.
-- - Poussé plus loin qu'il ne peut pencher, l'ennemi fait des pas (body_steps). Le corps montré avance d'abord ; celui
--   du jeu le rattrape par très petits déplacements, pendant que les pieds restent où ils sont dans le monde.
local Lean = {}
local okSteps, Steps = pcall(require, 'body_steps')
Lean.Steps = okSteps and type(Steps) == 'table' and Steps or nil

Lean.ENABLED = true
Lean.START = 0.020        -- m : poussée mini avant de prendre le corps
Lean.GUARD_SLACK = 0.030  -- m : la garde touche le corps avant de le pousser
Lean.GUARD_NEAR = 0.020   -- m : lame considérée enfoncée jusqu'à la garde
Lean.FRICTION = 0.30      -- part de la poussée transmise par la chair quand la lame glisse encore
Lean.MAX_DRAG_PUSH = 0.06 -- m
Lean.MAX_DRAG_PULL = 0.05 -- m
Lean.TAU = 0.07           -- s : lissage
Lean.SETTLE = 0.05        -- s : le port repère la place de départ de l'os
Lean.SPILL = 0.07         -- m : au-delà, la tête entraîne le buste
Lean.SPILL_SHARE = 0.70
Lean.RETRY = 0.10         -- s entre deux essais de prise
Lean.GIVE_UP = 1.20       -- s sans prise possible : squelette non pris en charge
Lean.SAMPLE = 0.50        -- s entre deux mesures au journal

-- Amplitudes en mètres autour de la place de repos. L'ennemi regarde vers +Y.
Lean.PARTS = {
    head  = {name = 'head',  part = 4, bone = 'Head',  hand = 1, side = 0.13, front = 0.12, back = 0.10, up = 0.03, down = 0.10, speed = 1.3},
    chest = {name = 'chest', part = 5, bone = 'Chest', hand = 0, side = 0.20, front = 0.26, back = 0.14, up = 0.03, down = 0.12, speed = 0.9},
}
Lean.ZONES = {Head = 'head', Chest = 'chest', Hips = 'chest'}

-- Le bassin suit une plaie au ventre presque tout de suite, une plaie au buste quand la colonne a déjà plié.
Lean.HIPS = {side = 0.14, front = 0.18, back = 0.16, up = 0, down = 0.24, speed = 0.7}
Lean.HIPS_FREE = 0.07     -- m : déplacement d'une plaie au buste sans l'aide du bassin
Lean.HIPS_CHEST = 0.40    -- part du déplacement prise par le bassin, plaie au buste
Lean.HIPS_BELLY = 0.90    -- plaie à hauteur du bassin
Lean.HIPS_START = 0.010   -- m
Lean.KNEES_FREE = 0.03    -- m : poussée vers le bas avant que les genoux plient
Lean.KNEES_SHARE = 0.85
Lean.HIPS_WAIT = 1.50     -- s sans pose calculée avant de le signaler au journal

Lean.STAND_HIPS = 0.62    -- m : bassin d'un ennemi debout, au-dessus de ses pieds
Lean.STAND_HEAD = 1.15    -- m
Lean.TRAVEL_FROM = 0.03   -- m : écart avec le corps du jeu avant de le déplacer
Lean.TRAVEL_STEP = 0.02   -- m : avance maximale demandée au jeu, même s'il répond en retard
Lean.TRAVEL_WAIT = 0.80   -- s sans réponse du jeu : seul le corps montré bouge
Lean.JUMP = 0.50          -- m : le jeu a placé l'ennemi ailleurs, tout oublier
Lean.HOME_TIME = 2.50     -- s pour regagner sa place après le retrait
Lean.LAND_HEIGHT = 0.12   -- m : chute qui fait trébucher

Lean.log = function() end

local function finite(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
        and math.abs(v.x) < 1e6 and math.abs(v.y) < 1e6 and math.abs(v.z) < 1e6
end
local function vec(x, y, z) return {x = x, y = y, z = z} end
local function sub(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
local function add(a, b, s) s = s or 1; return vec(a.x + b.x * s, a.y + b.y * s, a.z + b.z * s) end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function len(v) return math.sqrt(dot(v, v)) end
local function clamp(x, lo, hi) return x < lo and lo or (x > hi and hi or x) end

local function rotate(q, v, inverse)
    local i, j, k, r = q.i, q.j, q.k, q.r
    if inverse then i, j, k = -i, -j, -k end
    local tx, ty, tz = 2 * (j * v.z - k * v.y), 2 * (k * v.x - i * v.z), 2 * (i * v.y - j * v.x)
    return vec(v.x + r * tx + j * tz - k * ty, v.y + r * ty + k * tx - i * tz, v.z + r * tz + i * ty - j * tx)
end

local function toLocal(frame, point) return rotate(frame.q, sub(point, frame.p), true) end
local function toWorld(frame, point) return add(frame.p, rotate(frame.q, point)) end

-- Le corps résiste de plus en plus : déplacement fidèle au début, puis il plafonne sans à-coup.
-- `extra` et `sunk` : ce que le bassin apporte déjà, de côté et vers le bas.
function Lean.soften(want, part, scale, extra, sunk)
    sunk = sunk or 0
    local flat = math.sqrt(want.x * want.x + want.y * want.y)
    local z = clamp(math.min(want.z, 0) + sunk, -part.down * scale, 0) - sunk + clamp(want.z, 0, part.up * scale)
    if flat < 1e-5 then return vec(0, 0, z) end
    local ux, uy = want.x / flat, want.y / flat
    local ahead = uy >= 0 and part.front or part.back
    local limit = scale / math.sqrt((ux / part.side) ^ 2 + (uy / ahead) ^ 2) + (extra or 0)
    local e = math.exp(-2 * flat / limit)
    local kept = limit * (1 - e) / (1 + e)
    return vec(ux * kept, uy * kept, z)
end

-- Le veilleur ne regarde que la victime choisie. Le bail moteur de 300 ms
-- reste distinct du délai d'approche, qui ne se prolonge jamais sur place.
Lean.APPROACH_TIME = 4.5
Lean.APPROACH_NEAR = 1.35
Lean.APPROACH_FAR = 1.85

local function behind(player, npc)
    local p, at, f = player:GetWorldPosition(), npc:GetWorldPosition(), npc:GetWorldForward()
    if not (finite(p) and finite(at) and finite(f)) then return false end
    local x,y = p.x-at.x,p.y-at.y
    local d = math.sqrt(x*x+y*y)
    local front = (f.x*x+f.y*y)/math.max(.001,d*math.sqrt(f.x*f.x+f.y*f.y))
    return math.abs(p.z-at.z)<.95 and front<-.40, d, front
end

function Lean.newWatch(deps)
    local m = {}
    function m:close(reason)
        local e = self.target
        self.target, self.expires, self.renew = nil,nil,nil
        if not e then return end
        if self.spent==e then pcall(deps.listen,e.actor) end
        Lean.log(('event=knife_approach_end reason=%s'):format(reason))
    end

    function m:owns(actor, now)
        if not self.target or now>=self.expires then return false end
        if self.target.actor==actor then return true end
        local ok, key=pcall(function() return tostring(actor:GetEntityID().hash) end)
        return ok and key==self.target.key
    end

    -- Un seul déclenchement dans la zone, même après un demi-tour ou
    -- un changement d'arme. S'éloigner pour préparer un autre passage.
    local function refresh(self, player, weapon, now)
        local e = self.target
        if not e then return end
        if now>=self.expires then self:close('timeout'); return end
        if now<self.renew then return end
        local ok,valid=pcall(function()
            local _,dist,front=behind(player,e.actor)
            return dist and dist<Lean.APPROACH_FAR and front<.18
                and math.abs(player:GetWorldPosition().z-e.actor:GetWorldPosition().z)<.95
                and deps.live(player,e.actor,true) and not deps.blocked(player,e.actor)
                and deps.reserve(player,e.actor,weapon,math.min(.30,self.expires-now))
        end)
        if not (ok and valid) then self:close('lost'); return end
        self.renew=now+.10
    end

    function m:update(player,weapon,now,targets)
        if not weapon then self:close('context'); return end
        if self.target then refresh(self,player,weapon,now); return end
        if self.nextScan and now<self.nextScan then return end
        self.nextScan=now+.10
        if self.spent then
            local ok,_,dist=pcall(behind,player,self.spent.actor)
            if ok and dist and dist<Lean.APPROACH_FAR then
                local owned,active=pcall(function() return self.spent.actor:IsAttached() and not self.spent.actor:IsDead() end)
                if not owned or active then return end
            end
            self.spent=nil
        end
        local ok,velocity=pcall(function() return player:GetVelocity() end)
        if ok and finite(velocity) and velocity.x^2+velocity.y^2>2.5^2 then return end
        local best,distance
        for _,e in ipairs(targets() or {}) do
            if not (e.dead or e.down or e.boss) then
                local read,d=pcall(function()
                    local back,dist=behind(player,e.actor)
                    if back and dist<=Lean.APPROACH_NEAR and deps.live(player,e.actor,false)
                        and not deps.blocked(player,e.actor) then return dist end
                end)
                if read and d and (not distance or d<distance) then best,distance=e,d end
            end
        end
        if not best then return end
        self.target,self.expires,self.renew=best,now+Lean.APPROACH_TIME,now
        refresh(self,player,weapon,now)
        if self.target then
            self.spent=best
            Lean.log(('event=knife_approach distance_cm=%.1f duration=%.1f'):format(distance*100,Lean.APPROACH_TIME))
        end
    end
    return m
end

-- Le menton et les lèvres ne sont pas publiés pour tous les squelettes.
-- Repère de tête dans celui du PNJ, face vers +Y. Pas de téléportation du poignet.
function Lean.mouth(p, head)
    if not (finite(p) and finite(head)) then return false end
    local d=sub(p,head)
    return d.y>.035 and len(sub(d,vec(0,.095,-.040)))<.110
end

-- Ajuster les phalanges autour de la mâchoire, dans le repère du poignet rendu.
function Lean.jaw(side, head, bones)
    if not head then return bones.clear(side) end
    local p,q=bones.pos(23+side),bones.rot(23+side)
    local at=bones.model(head)
    if not (finite(p) and finite(at) and q and p.w~=0 and at.w~=0) then return false end
    local center=rotate(q,sub(at,p),true)
    local axis=rotate(q,vec(0,0,1),true)
    if len(center)>.32 then return false end
    return bones.capsule(side,center,axis)
end

function Lean.new(deps)
    local m = {deps = deps or {}, demands = {}, holds = {}, refused = {}, pelvis = {}, support = {}, motion = {}}

    local function available()
        return Lean.ENABLED and m.deps.grip and m.deps.pull and m.deps.readBone and Vector4 and true or false
    end

    -- Position et orientation de l'ennemi, pieds au sol.
    local function frameOf(npc)
        local okP, p = pcall(function() return npc:GetWorldPosition() end)
        local okQ, q = pcall(function() return npc:GetWorldOrientation() end)
        if not (okP and finite(p) and okQ and q) then return nil end
        local i, j, k, r = q.i, q.j, q.k, q.r
        if not (i and j and k and r) then return nil end
        local n = math.sqrt(i * i + j * j + k * k + r * r)
        if not (n > 0.8 and n < 1.2) then return nil end
        return {p = vec(p.x, p.y, p.z), q = {i = i / n, j = j / n, k = k / n, r = r / n}}
    end

    local function boneLocal(npc, frame, bone)
        local ok, p = pcall(m.deps.readBone, npc, bone)
        return ok and finite(p) and toLocal(frame, p) or nil
    end

    local function grip(hold, target)
        local w = target and 1 or 0
        target = target or vec(0, 0, 0)
        local ok, miss = pcall(m.deps.grip, hold.npc, hold.hand, hold.part.part,
            Vector4.new(target.x, target.y, target.z, w), Vector4.new(0, 0, 0, 1))
        return ok and type(miss) == 'number' and miss or -1
    end

    local function letGo(hand, reason)
        local hold = m.holds[hand]
        if not hold then return end
        m.holds[hand] = nil
        if hold.held then
            grip(hold, nil)
            Lean.log(('event=body_lean_end part=%s reason=%s asked_cm=%.1f got_cm=%.1f lost=%d'):format(
                hold.part.name, tostring(reason), hold.peak * 100, hold.got * 100, hold.lost))
        end
    end

    local function findHold(key, part)
        for hand = 0, 1 do
            local hold = m.holds[hand]
            if hold and hold.key == key and hold.part == part then return hold end
        end
    end

    -- Place de l'appui dans le repère de l'ennemi : pas faits, hauteur soulevée.
    local function supportAt(key, frame)
        local s = m.support[key]
        if not s then return vec(0, 0, 0) end
        local c = s.steps:center()
        local at = rotate(frame.q, vec(c.x, c.y, 0), true)
        return vec(at.x, at.y, s.steps.lift)
    end

    local function pelvisMove(key)
        local hips, s = m.pelvis[key], m.support[key]
        return hips and hips.ready and vec(hips.cur.x, hips.cur.y, (s and s.steps.lift or 0) - hips.lowered) or vec(0, 0, 0)
    end

    -- Déplacement mesuré d'un os tenu, ou rien s'il ne l'est pas.
    local function heldMove(key, name, npc, frame)
        local hold = findHold(key, Lean.PARTS[name])
        if not (hold and hold.held) then return nil end
        local seen = boneLocal(npc, frame, hold.part.bone)
        return seen and sub(seen, hold.base) or hold.cur
    end

    -- Ce que le reste du corps donne déjà à cet os : le bassin au buste, le buste à la tête.
    local function carriedBy(key, name, npc, frame)
        return name == 'head' and heldMove(key, 'chest', npc, frame) or pelvisMove(key)
    end

    -- Certaines versions du port cessent de proposer les PNJ aux mains physiques
    -- dès qu'une arme de mêlée est sortie. Ne prendre que la main effectivement libre.
    local reach = {
        {bone='Head',part=4,radius=.21}, {bone='Chest',part=5,radius=.24},
        {bone='LeftArm',part=0,radius=.15}, {bone='RightArm',part=1,radius=.15},
        {bone='LeftForeArm',part=0,radius=.13}, {bone='RightForeArm',part=1,radius=.13},
        {bone='LeftHand',part=0,radius=.12}, {bone='RightHand',part=1,radius=.12},
    }
    function m:freeRelease(reason, portOwns)
        local h = self.free
        self.free, self.freeReady, self.freeUntil = nil,nil,nil
        if not h then return end
        if not portOwns then
            grip(h,nil)
            if h.fitted and self.deps.jaw then pcall(self.deps.jaw,h.hand,nil) end
        end
        Lean.log(('event=free_grip_end hand=%d reason=%s'):format(h.hand,tostring(reason)))
    end

    local function canGrip(npc)
        local ok, live = pcall(function()
            return npc:IsAttached() and not npc:IsDead() and not npc:IsRagdolling()
                and (not npc.IsActive or npc:IsActive())
        end)
        return ok and live
    end

    function m:freeHand(hand, amount, palm, allowed, now, targets, watch)
        local h = self.free
        if not allowed or not finite(palm) or h and h.hand~=hand then
            self:freeRelease('context')
            return false
        end
        if amount < .36 then
            self:freeRelease('open')
            self.freeReady=hand
            return false
        end
        if self.freeReady==hand and amount >= .62 then
            self.freeReady,self.freeUntil,self.nextTry=nil,now+.70,nil
        end
        if not h and (not self.freeUntil or now>self.freeUntil) then return false end
        if self.deps.handBusy then
            local ok,busy=pcall(self.deps.handBusy,hand)
            if ok and busy then self:freeRelease('port',true) return false end
        end
        if self.holds[hand] then self:freeRelease('occupied') return false end
        if not h then
            if self.nextTry and now<self.nextTry then return false end
            self.nextTry=now+.04
            local best = 1
            for _,e in ipairs(targets() or {}) do
                if not (e.dead or e.down or e.boss) and canGrip(e.actor)
                    and (not self.deps.blocked or not self.deps.blocked(e.actor)) then
                    local frame=frameOf(e.actor)
                    if frame then
                        local p=toLocal(frame,palm)
                        for _,part in ipairs(reach) do
                            local bone=boneLocal(e.actor,frame,part.bone)
                            local gap=bone and len(sub(p,bone))/part.radius
                            if gap and part.part==4 and watch and watch:owns(e.actor,now) and Lean.mouth(p,bone) then
                                gap=gap*.25
                            end
                            if gap and gap<best then
                                best=gap
                                h={npc=e.actor,key=e.key,hand=hand,part=part,origin=p}
                            end
                        end
                    end
                end
            end
            if not h then return false end
        end
        local frame=canGrip(h.npc) and frameOf(h.npc)
        local point=frame and toLocal(frame,palm)
        if not point or len(sub(point,h.origin))>.50 then self:freeRelease('reach') return false end
        local miss=grip(h,point)
        if miss < 0 or miss > .30 then
            if not self.free and miss >= 0 then grip(h,nil) end
            self:freeRelease('limit')
            return false
        end
        if h.part.part==4 then
            local face=watch and watch:owns(h.npc,now) and boneLocal(h.npc,frame,'Head')
            local mouth=face and Lean.mouth(point,face) or false
            if mouth and not h.mouth then
                Lean.log(('event=knife_mouth hand=%d'):format(hand))
                if self.deps.haptic then pcall(self.deps.haptic,hand+1,.24,32) end
            end
            if self.deps.jaw then
                if mouth and (not h.mouth or now>=(h.fitAt or 0)) then
                    local ok,fit=pcall(self.deps.jaw,hand,add(frame.p,rotate(frame.q,face)))
                    h.fitted,h.fitAt=h.fitted or ok and fit,now+.10
                elseif h.fitted and not mouth then
                    pcall(self.deps.jaw,hand,nil)
                    h.fitted=nil
                end
            end
            h.mouth=mouth
        end
        if not self.free then
            self.free=h
            Lean.log(('event=free_grip hand=%d bone=%s'):format(hand,h.part.bone))
            if self.deps.haptic then pcall(self.deps.haptic,hand+1,.18,22) end
        end
        return true
    end

    local function take(npc, key, part, frame, now)
        local hand = part.hand
        if m.free and m.free.key==key and m.free.part.part==part.part then return nil end
        if m.holds[hand] or m.free and m.free.hand==hand then hand = 1 - hand end
        if m.holds[hand] or m.free and m.free.hand==hand or m.refused[key .. part.name] then return nil end
        -- La main physique du port tient déjà quelqu'un : ne pas lui voler sa prise.
        if m.deps.handBusy then
            local ok, busy = pcall(m.deps.handBusy, hand)
            if ok and busy == true then return nil end
        end
        local base = boneLocal(npc, frame, part.bone)
        if not base then return nil end
        local hold = {npc = npc, key = key, part = part, hand = hand, base = base, cur = vec(0, 0, 0),
            since = now, at = now, askedAt = -10, sampleAt = now + Lean.SAMPLE, peak = 0, got = 0, lost = 0}
        m.holds[hand] = hold
        return hold
    end

    local function drive(hold, goal, speed, frame, now)
        local dt = clamp(now - hold.at, 0, 0.10)
        hold.at = now
        if not hold.held then
            if now - hold.askedAt < Lean.RETRY then return end
            hold.askedAt = now
            hold.cur = carriedBy(hold.key, hold.part.name, hold.npc, frame)
            local seen = boneLocal(hold.npc, frame, hold.part.bone)
            hold.base = seen and sub(seen, hold.cur) or hold.base
            if grip(hold, add(hold.base, hold.cur)) < 0 then
                if now - hold.since >= Lean.GIVE_UP then
                    m.refused[hold.key .. hold.part.name] = true
                    Lean.log(('event=body_lean_unavailable part=%s'):format(hold.part.name))
                    letGo(hold.hand, 'unavailable')
                end
                return
            end
            hold.held, hold.heldAt = true, now
            Lean.log(('event=body_lean_begin part=%s hand=%d'):format(hold.part.name, hold.hand))
            return
        end
        if now - hold.heldAt >= Lean.SETTLE then
            local step = sub(goal, hold.cur)
            local far = len(step)
            if far > 1e-6 then
                local move = math.min(far * (1 - math.exp(-dt / Lean.TAU)), speed * dt)
                hold.cur = add(hold.cur, step, move / far)
            end
        end
        local miss = grip(hold, add(hold.base, hold.cur))
        if miss < 0 then
            -- Prise perdue (image sautée, autre niveau de détail) : repartir de la pose normale.
            hold.held, hold.lost, hold.since, hold.askedAt = false, hold.lost + 1, now, now
            return
        end
        hold.peak = math.max(hold.peak, len(hold.cur))
        if now >= hold.sampleAt then
            hold.sampleAt = now + Lean.SAMPLE
            local seen = boneLocal(hold.npc, frame, hold.part.bone)
            local got = seen and len(sub(seen, hold.base)) or 0
            hold.got = math.max(hold.got, got)
            if len(hold.cur) >= 0.03 then
                Lean.log(('event=body_lean part=%s goal_cm=%.1f asked_cm=%.1f got_cm=%.1f miss_cm=%.1f'):format(
                    hold.part.name, len(goal) * 100, len(hold.cur) * 100, got * 100, miss * 100))
            end
        end
    end

    local function dropPelvis(key, reason)
        local hips = m.pelvis[key]
        if not hips then return end
        m.pelvis[key] = nil
        if not hips.off then pcall(m.deps.body, hips.npc, nil) end
        if hips.began then
            Lean.log(('event=body_hips_end reason=%s asked_cm=%.1f lowered_cm=%.1f passes=%.0f refused=%.0f'):format(
                tostring(reason), hips.peak * 100, hips.deepest * 100, hips.passes, hips.refused))
        end
    end

    -- Bassin et genoux. Rend le déplacement réellement appliqué et la descente du bassin.
    local function drivePelvis(key, npc, goal, scale, now, frame)
        local hips, s = m.pelvis[key], m.support[key]
        if not m.deps.body then return vec(0, 0, 0), 0 end
        if not hips then
            -- Un soulèvement part sans que le corps penche : le bassin doit déjà être pris.
            if len(goal) < Lean.HIPS_START and not (s and s.mayLift) then return vec(0, 0, 0), 0 end
            hips = {npc = npc, cur = vec(0, 0, 0), at = now, since = now, sampleAt = now + Lean.SAMPLE,
                lowered = 0, peak = 0, deepest = 0, passes = 0, refused = 0}
            m.pelvis[key] = hips
        end
        if hips.off then return vec(0, 0, 0), 0 end
        local dt = clamp(now - hips.at, 0, 0.10)
        hips.at = now
        if hips.ready then
            local step = sub(goal, hips.cur)
            local far = len(step)
            if far > 1e-6 then
                local speed = Lean.HIPS.speed * (0.5 + 0.5 * scale) + (s and 0.7 + s.steps.speed * 1.5 or 0)
                local move = math.min(far * (1 - math.exp(-dt / Lean.TAU)), speed * dt)
                hips.cur = add(hips.cur, step, move / far)
            end
        end
        local feet
        if s then
            -- Pendant une chute, le bassin ne reste pas au-dessus des jambes.
            hips.cur.z = math.min(hips.cur.z, s.steps.lift)
            feet = {hang = s.steps.hang}
            for i, foot in ipairs(s.steps.feet) do
                feet[i] = rotate(frame.q, vec(foot.x, foot.y, 0), true)
                feet[i].z = foot.z + s.steps.lift
            end
        end
        local ok, status, lowered, passes, refused = pcall(m.deps.body, npc, hips.cur, feet)
        if not ok or type(status) ~= 'number' or status == -1 or status == -3 or status <= -6 then
            -- Squelette inconnu ou version du jeu non vérifiée : le buste garde son comportement seul.
            hips.off = true
            m.support[key] = nil
            Lean.log(('event=body_hips_unavailable status=%s'):format(ok and tostring(status) or 'error'))
            return vec(0, 0, 0), 0
        end
        hips.passes, hips.refused = passes or hips.passes, refused or hips.refused
        if status < 2 then
            -- Aucune pose calculée pour l'instant : ne rien compter, et repartir de zéro sans saut.
            hips.ready, hips.cur, hips.lowered = false, vec(0, 0, 0), 0
            if not hips.silent and now - hips.since >= Lean.HIPS_WAIT then
                hips.silent = true
                Lean.log(('event=body_hips_waiting status=%.0f refused=%.0f'):format(status, hips.refused))
            end
            return vec(0, 0, 0), 0
        end
        if not hips.ready then
            hips.ready = true
            if not hips.began then
                hips.began = true
                Lean.log('event=body_hips_begin')
            end
        end
        hips.lowered = clamp(lowered or 0, 0, 0.5)
        hips.peak = math.max(hips.peak, len(hips.cur))
        hips.deepest = math.max(hips.deepest, hips.lowered)
        if now >= hips.sampleAt then
            hips.sampleAt = now + Lean.SAMPLE
            if len(hips.cur) >= 0.02 then
                Lean.log(('event=body_hips goal_cm=%.1f asked_cm=%.1f lowered_cm=%.1f passes=%.0f refused=%.0f'):format(
                    len(goal) * 100, len(hips.cur) * 100, hips.lowered * 100, hips.passes, hips.refused))
            end
        end
        return hips.cur, hips.lowered
    end

    local function dropSupport(key, reason)
        local s = m.support[key]
        if not s then return end
        m.support[key] = nil
        if s.asked and m.deps.travel then pcall(m.deps.travel, s.npc, nil, false) end
        if s.steps.taken > 0 or s.peakLift > 0 then
            Lean.log(('event=body_steps_end reason=%s steps=%d travel_cm=%.1f lift_cm=%.1f game_moves=%s'):format(
                tostring(reason), s.steps.taken, len(s.moved) * 100, s.peakLift * 100,
                s.noTravel and 'none' or s.asked and 'yes' or 'unasked'))
        end
    end

    -- L'ennemi du jeu a bougé depuis la dernière image : tout ce qui est compté depuis lui recule d'autant.
    local function follow(key, frame)
        local s = m.support[key]
        if not s then return end
        local move = vec(frame.p.x - s.p.x, frame.p.y - s.p.y, 0)
        s.p = frame.p
        local far = len(move)
        if far < 1e-5 then return end
        if far > Lean.JUMP then
            s.steps = Lean.Steps.new(s.steps.at)
            return
        end
        if s.leaving then
            -- Libéré, il bouge aussi de lui-même : ne compter que ce qui le ramène sous le corps montré.
            local c = s.steps:center()
            local away = math.sqrt(c.x * c.x + c.y * c.y)
            if away < 1e-4 then return end
            local back = clamp((move.x * c.x + move.y * c.y) / away, 0, away)
            move = vec(c.x * back / away, c.y * back / away, 0)
        elseif not s.held then
            return
        end
        s.moved = add(s.moved, move)
        s.steps:shift(move)
        local shift = rotate(frame.q, move, true)
        local hips = m.pelvis[key]
        if hips and hips.ready then hips.cur = sub(hips.cur, shift) end
        for hand = 0, 1 do
            local hold = m.holds[hand]
            if hold and hold.key == key then hold.cur = sub(hold.cur, shift) end
        end
        for side = 1, 2 do
            local d = m.demands[side]
            if d and d.key == key then d.want = sub(d.want, shift) end
        end
    end

    -- Passage libre à hauteur de genou et de buste, et sol à peu près au même niveau sous le pied.
    local function clearPath(s, frame)
        if not m.deps.surface then return nil end
        return function(from, to)
            local dx, dy = to.x - from.x, to.y - from.y
            local n = math.sqrt(dx * dx + dy * dy)
            if n < 1e-4 then return false end
            local far = (n + 0.24) / n
            for _, height in ipairs({0.40, 1.05}) do
                local a = vec(frame.p.x + from.x, frame.p.y + from.y, frame.p.z + height)
                local ok, hit = pcall(m.deps.surface, a, vec(a.x + dx * far, a.y + dy * far, a.z))
                if ok and hit then
                    s.wallAt = height
                    return false
                end
            end
            local foot = vec(frame.p.x + to.x, frame.p.y + to.y, frame.p.z)
            local ok, hit = pcall(m.deps.surface, add(foot, vec(0, 0, 1), 0.45), add(foot, vec(0, 0, 1), -0.35))
            local level = ok and hit and finite(hit.point) and math.abs(hit.point.z - frame.p.z) <= 0.12
            s.wallAt = nil
            return level and true or false
        end
    end

    -- Demande au jeu d'amener son ennemi sous le corps montré, par pas trop petits pour se voir.
    local function travel(key, frame, now)
        local s = m.support[key]
        if not (s and m.deps.travel) or s.noTravel then return end
        local c = s.steps:center()
        local away = math.sqrt(c.x * c.x + c.y * c.y)
        if away < Lean.TRAVEL_FROM then
            if s.asked and not s.leaving and now - s.askedAt > 0.4 then
                s.asked = nil
                pcall(m.deps.travel, s.npc, nil, true)
            end
            return
        end
        if not s.asked then s.asked, s.askedFrom = now, s.moved end
        s.askedAt = now
        if now - s.asked > Lean.TRAVEL_WAIT and len(sub(s.moved, s.askedFrom)) < 0.015 then
            s.noTravel = true
            pcall(m.deps.travel, s.npc, nil, not s.leaving)
            Lean.log('event=body_travel_unavailable')
            return
        end
        local step = math.min(away, Lean.TRAVEL_STEP)
        pcall(m.deps.travel, s.npc, vec(frame.p.x + c.x * step / away, frame.p.y + c.y * step / away, frame.p.z))
    end

    local function tickSupport(key, frame, want, up, now)
        local s = m.support[key]
        local right, ahead = rotate(frame.q, vec(1, 0, 0)), rotate(frame.q, vec(0, 1, 0))
        local aim = rotate(frame.q, vec(want.x, want.y, 0))
        local before, steps = s.steps.lift, s.steps
        steps:update(now, aim, up, right, ahead, clearPath(s, frame))
        s.peakLift = math.max(s.peakLift, steps.lift)
        if steps.lift > 0.03 and before <= 0.03 then Lean.log('event=body_lift_begin') end
        if steps.landed then
            Lean.log(('event=body_land height_cm=%.1f'):format(steps.landed * 100))
            if m.deps.land then pcall(m.deps.land, s.npc, steps.landed, steps.landed >= Lean.LAND_HEIGHT) end
        end
        travel(key, frame, now)
    end

    -- Ce que les lames plantées dans cet ennemi demandent à sa tête, à son buste et à son bassin.
    local function apply(key, npc, frame, now)
        local want = {head = vec(0, 0, 0), chest = vec(0, 0, 0)}
        local fixed=false
        local count, scale, lever, share = {head = 0, chest = 0}, 1, 0, 0
        for side = 1, 2 do
            local d = m.demands[side]
            if d and d.key == key then
                fixed=fixed or d.wallPose
                want[d.part] = add(want[d.part], d.want)
                count[d.part] = count[d.part] + 1
                if d.part == 'chest' then lever, share = lever + d.lever, share + d.hips end
                scale = math.min(scale, d.scale)
            end
        end
        for name, n in pairs(count) do
            if n > 1 then want[name] = vec(want[name].x / n, want[name].y / n, want[name].z / n) end
        end
        -- Tout se compte depuis l'appui : les pas faits et la hauteur soulevée ne font pas pencher le corps.
        local s, hips0 = m.support[key], m.pelvis[key]
        if s then
            local c = supportAt(key, frame)
            if fixed then
                -- Le mur fixe les appuis. Finir la demande de marche éventuelle
                -- et ne jamais envoyer un pas différé pendant la lutte ou le retour.
                if s.asked and m.deps.travel then pcall(m.deps.travel,s.npc,nil,true) end
                s.asked,s.noTravel,s.steps.at=nil,true,now
            elseif hips0 and hips0.ready then
                local aim = count.chest > 0 and want.chest or nil
                if count.head > 0 then
                    local away = math.sqrt((want.head.x - c.x) ^ 2 + (want.head.y - c.y) ^ 2)
                    local part = away > Lean.SPILL and (away - Lean.SPILL) * Lean.SPILL_SHARE / away or 0
                    aim = add(aim or c, vec((want.head.x - c.x) * part, (want.head.y - c.y) * part, 0))
                end
                tickSupport(key, frame, aim or c, s.mayLift and count.chest > 0 and want.chest.z or nil, now)
                c = supportAt(key, frame)
            else
                s.steps.at = now
            end
            for name, n in pairs(count) do if n > 0 then want[name] = sub(want[name], c) end end
        end
        local base = supportAt(key, frame)
        local n = math.max(count.chest, 1)
        lever, share = count.chest > 0 and lever / n or 1, count.chest > 0 and share / n or Lean.HIPS_CHEST
        local pull = math.sqrt(want.head.x ^ 2 + want.head.y ^ 2)
        local spill = vec(0, 0, 0)
        if pull > Lean.SPILL then
            local part = (pull - Lean.SPILL) * Lean.SPILL_SHARE / pull
            spill = vec(want.head.x * part, want.head.y * part, 0)
        end

        -- Le bassin d'abord : la colonne et le cou ne plient que pour le reste.
        local body = add(want.chest, spill)
        local flat = math.sqrt(body.x ^ 2 + body.y ^ 2)
        local belly = clamp((share - Lean.HIPS_CHEST) / (Lean.HIPS_BELLY - Lean.HIPS_CHEST), 0, 1)
        local kept = flat > 1e-5 and math.max(0, flat - Lean.HIPS_FREE * (1 - belly)) * share / flat or 0
        local sink = math.min(0, math.min(want.chest.z, want.head.z) + Lean.KNEES_FREE) * Lean.KNEES_SHARE
        if s then sink = math.min(sink, -s.steps.dip) end
        local hips, lowered = drivePelvis(key, npc,
            add(base, Lean.soften(vec(body.x * kept, body.y * kept, sink), Lean.HIPS, scale)), scale, now, frame)
        if m.pelvis[key] and m.pelvis[key].off then base = vec(0, 0, 0) end
        hips = m.pelvis[key] and m.pelvis[key].ready and sub(hips, base) or vec(0, 0, 0)

        -- Une plaie au ventre est plus près du pivot : le buste doit aller plus loin qu'elle.
        want.chest = vec(hips.x + (want.chest.x - hips.x) / lever + spill.x,
            hips.y + (want.chest.y - hips.y) / lever + spill.y, want.chest.z)
        if count.chest == 0 then want.chest = vec(spill.x, spill.y, 0) end
        local carried = math.sqrt(hips.x ^ 2 + hips.y ^ 2)
        local moving = carried > 0.002 or lowered > 0.002
        for _, name in ipairs({'chest', 'head'}) do
            local part = Lean.PARTS[name]
            local hold = findHold(key, part)
            local asked = len(want[name])
            -- Le port recalcule la colonne après notre IK. Une seule autorité sur le haut du corps.
            if fixed and hold then letGo(hold.hand,'wall_pose');hold=nil end
            if not fixed and not hold and asked >= Lean.START then hold = take(npc, key, part, frame, now) end
            if hold then
                drive(hold, add(base, Lean.soften(want[name], part, scale, carried, lowered)),
                    part.speed * (0.5 + 0.5 * scale) + (s and 0.5 + s.steps.speed * 1.5 or 0), frame, now)
                if name == 'chest' then carried = math.sqrt((hold.cur.x - base.x) ^ 2 + (hold.cur.y - base.y) ^ 2) end
                if count[name] == 0 and asked == 0 and len(sub(hold.cur, base)) < 0.01 then letGo(hold.hand, 'rested') end
            end
        end
        local pelvis = m.pelvis[key]
        if pelvis and not pelvis.off and not moving and flat < Lean.HIPS_START and sink == 0 and now - pelvis.since > 1
            and (not s or s.steps:still()) then
            dropPelvis(key, 'rested')
        end
        return want, base
    end

    -- Déplacement que le corps donne déjà à une plaie : une lame qui arrive, ou une prise qui change de main, part de là.
    local function displaced(key, part, lever, npc, frame)
        if part == 'head' then return heldMove(key, 'head', npc, frame) or carriedBy(key, 'head', npc, frame) end
        local hips, chest = pelvisMove(key), heldMove(key, 'chest', npc, frame)
        return chest and add(hips, sub(chest, hips), lever) or hips
    end

    -- state : npc, key, zone, entry (plaie à l'entrée, monde), axis, depth, guard, dead, boss.
    function m:tick(side, state, now)
        local part = Lean.ZONES[state.zone]
        if not available() or state.dead or not part then
            self:stop(side, state.dead and 'dead' or 'context')
            return false
        end
        local frame = frameOf(state.npc)
        if not frame then return false end
        if self.demands[side] and self.demands[side].key ~= state.key then self:stop(side, 'other') end
        local d = self.demands[side]
        -- La même lame change de suivi (fin d'un combo) : le corps garde sa position au lieu de se redresser.
        if d and d.key == state.key and (d.entry ~= state.entry or d.part ~= part) then
            self.demands[side], d = nil, nil
        end
        if not d then
            local scale = 1
            if self.deps.weight then
                local ok, value = pcall(self.deps.weight, state.npc)
                scale = ok and tonumber(value) or 1
            end
            if state.boss then scale = math.min(scale, 0.5) end
            local rest = toLocal(frame, state.wound or state.entry)
            d = {npc = state.npc, key = state.key, part = part, entry = state.entry, want = vec(0, 0, 0), scale = scale,
                lever = 1, hips = Lean.HIPS_CHEST, hapticAt = now}
            if part == 'chest' then
                local hips = boneLocal(state.npc, frame, 'Hips')
                local chest = boneLocal(state.npc, frame, 'Chest')
                if hips and chest and chest.z - hips.z > 0.10 then
                    local height = (rest.z - hips.z) / (chest.z - hips.z)
                    d.lever = clamp(height, 0.45, 1.15)
                    d.hips = Lean.HIPS_BELLY + (Lean.HIPS_CHEST - Lean.HIPS_BELLY) * clamp(height, 0, 1)
                end
            end
            d.want = displaced(d.key, part, d.lever, d.npc, frame)
            d.rest = sub(rest, d.want)
            self.demands[side] = d
        end
        if d.scale <= 0 then return false end
        local s = self.support[d.key]
        if not s and state.walk and Lean.Steps and self.deps.body and not (self.pelvis[d.key] and self.pelvis[d.key].off) then
            -- Debout seulement : un ennemi à terre ou assis ne fait pas de pas.
            local hips, head = boneLocal(state.npc, frame, 'Hips'), boneLocal(state.npc, frame, 'Head')
            if hips and head and hips.z >= Lean.STAND_HIPS and head.z >= Lean.STAND_HEAD then
                s = {npc = state.npc, p = frame.p, steps = Lean.Steps.new(now), moved = vec(0, 0, 0), peakLift = 0}
                self.support[d.key] = s
            end
        end
        if s then
            s.leaving, s.steps.home = nil, nil
            s.held = state.held == true
            s.mayLift = state.lift == true and d.scale >= 1
            follow(d.key, frame)
        end

        -- Lame laissée dans un mur à travers le corps : la main n'y est plus, le corps reste où il est.
        local ok, pull = false, nil
        if not state.fixed then ok, pull = pcall(self.deps.pull, side - 1) end
        if ok and finite(pull) and (pull.w or 0) >= 0.5 then
            local gap = sub(add(state.entry, pull), toWorld(frame, d.rest))
            local along = dot(gap, state.axis)
            local across = add(gap, state.axis, -along)
            local push
            if along > 0 and state.guard and (state.depth or 0) >= state.guard - Lean.GUARD_NEAR then
                push = math.max(along - Lean.GUARD_SLACK, math.min(along, Lean.GUARD_SLACK) * Lean.FRICTION)
            else
                push = clamp(along * Lean.FRICTION, -Lean.MAX_DRAG_PULL, Lean.MAX_DRAG_PUSH)
            end
            d.want = rotate(frame.q, add(across, state.axis, push), true)
        end
        -- Effort autour de l'appui initial, sans addition d'une image à l'autre.
        if state.fixed and state.strain then
            d.wallPose=true
            d.resting=d.resting or d.want
            d.want=add(vec(d.resting.x*.35,d.resting.y*.35,math.min(0,d.resting.z*.25)),state.strain)
        end
        local want, base = apply(d.key, d.npc, frame, now)

        -- Le corps arrive au bout de ce qu'il peut plier : la main le sent.
        local hold = findHold(d.key, Lean.PARTS[part])
        local left = hold and hold.held and len(want[part]) - len(sub(hold.cur, base)) or 0
        local weight = s and s.steps.lift > 0.02 and 0.14 + s.steps.lift * 0.30 or 0
        if self.deps.haptic and not state.fixed and now - d.hapticAt >= 0.08 and (left > 0.04 or weight > 0) then
            d.hapticAt = now
            pcall(self.deps.haptic, side, clamp(math.max(left > 0.04 and 0.06 + left * 0.9 or 0, weight), 0.10, 0.32), 18)
        end
        -- Ce que la lame a fait du corps : l'arrachage en déduit la réaction de l'ennemi.
        local push = rotate(frame.q, vec(want[part].x, want[part].y, 0))
        self.motion[side] = {push = push, amount = len(push), left = math.max(0, left), blocked = s and s.steps.blocked or false,
            lift = s and s.steps.lift or 0, offset = s and len(add(s.moved, rotate(frame.q, vec(base.x, base.y, 0)))) + s.steps.lift or 0}
        return hold ~= nil and hold.held == true
    end

    function m:stop(side, reason)
        local d = self.demands[side]
        if not d then return end
        self.demands[side], self.motion[side] = nil, nil
        local other = self.demands[3 - side]
        for hand = 0, 1 do
            local hold = self.holds[hand]
            if hold and hold.key == d.key and not (other and other.key == d.key
                and (other.part == hold.part.name or other.part == 'head')) then
                letGo(hand, reason)
            end
        end
        if other and other.key == d.key then return end
        local s = self.support[d.key]
        if s and reason ~= 'dead' and not s.steps:still() and self.pelvis[d.key] and not self.pelvis[d.key].off then
            -- Le corps montré n'est plus au-dessus de celui du jeu : il y revient, ou retombe, sans saut.
            s.leaving, s.held, s.mayLift, s.steps.home, s.scale = self.clock or s.steps.at, false, false, true, d.scale
            return
        end
        dropSupport(d.key, reason)
        dropPelvis(d.key, reason)
    end

    -- À chaque image, lames plantées ou non : retour des ennemis que plus aucune lame ne tient.
    function m:update(now)
        self.clock = now
        for key, s in pairs(self.support) do
            if s.leaving then
                local ok, gone = pcall(function() return not s.npc:IsAttached() or s.npc:IsDead() or s.npc:IsRagdolling() end)
                local frame = ok and not gone and frameOf(s.npc) or nil
                if not frame or s.steps:still() or now - s.leaving > Lean.HOME_TIME then
                    dropSupport(key, not frame and 'gone' or 'home')
                    dropPelvis(key, not frame and 'gone' or 'home')
                else
                    follow(key, frame)
                    tickSupport(key, frame, vec(0, 0, 0), nil, now)
                    drivePelvis(key, s.npc, add(supportAt(key, frame), vec(0, 0, -s.steps.dip)), s.scale or 1, now, frame)
                end
            end
        end
    end

    function m:reset(reason)
        self:freeRelease(reason)
        for side = 1, 2 do self:stop(side, reason) end
        for key in pairs(self.support) do dropSupport(key, reason) end
        for hand = 0, 1 do letGo(hand, reason) end
        for key in pairs(self.pelvis) do dropPelvis(key, reason) end
        self.refused = {}
    end

    return m
end

return Lean
