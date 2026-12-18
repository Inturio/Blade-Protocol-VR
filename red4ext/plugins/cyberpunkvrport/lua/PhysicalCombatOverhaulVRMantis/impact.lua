-- Moteur d'impact Mantis du combat ordinaire : zone touchée, réaction animée sur place et arrêt sur image.
-- Conception : docs/superpowers/specs/2026-12-02-combat-physique-mantis-design.md. Valeurs : docs/TECHNIQUE.md.
-- Essai casque du 2 décembre : ni ragdoll ni poussée (ils projetaient les ennemis), le jeu gère les chutes et la mort.
local Impact = {}

Impact.LIGHT = 1.4             -- m/s : en dessous, secousse sur place (si visible) au lieu d'un Impact
Impact.MEDIUM = 2.4            -- m/s : à partir de là, Impact d'intensité forte
Impact.STAGGER = 4.4           -- m/s : frappe lourde VR -> vrai Stagger (chancellement sans envol ragdoll)
Impact.STAGGER_COOLDOWN = .85  -- s par ennemi entre deux Staggers
Impact.CONTACT_COOLDOWN = .25  -- s, par lame et par ennemi
Impact.MIN_HIT_SPEED = 1.35    -- m/s : vitesse mini réelle de la main pour un coup tranchant ordinaire
Impact.SWING_REARM_GAP = .09   -- s : la lame doit sortir de la hitbox au moins 90 ms avant un nouveau coup
Impact.REVERSE_REARM_COOLDOWN = .30 -- s : autorise un vrai revers franc dans le corps
Impact.REVERSE_REARM_SPEED = 1.85   -- m/s : vitesse mini d'un vrai revers
Impact.STOP_RATE = .1          -- dilatation de l'ennemi pendant l'arrêt sur image
Impact.REASON = 'pco_mantis_impact'
Impact.FRONT = 4               -- direction lue par le graphe d'animation (passage 17a : 1 et 3 font pivoter de 46 à 71°)
-- EAIHitBodyPart du jeu (passage 17b) : aucune partie « bras », la partie 0 fait tomber l'ennemi.
Impact.BODY_PART = {tete = 1, torse_gauche = 2, torse_droit = 3, ventre = 4, jambe_gauche = 5, jambe_droite = 6}
Impact.TWITCH = true           -- passage 17a : secousse sur place visible par AnimFeature_HitReactionsData.new()
Impact.ORDINARY_REACTION = true -- faux si le jeu réagit déjà aux dégâts du port (double réaction)
Impact.CORPSE_IMPULSE_MIN = 28
Impact.CORPSE_IMPULSE_MAX = 95
Impact.CORPSE_IMPULSE_PER_SPEED = 11
Impact.CORPSE_IMPULSE_RADIUS = .45
Impact.SHOVE_MIN, Impact.SHOVE_MAX, Impact.SHOVE_PER_METRE = 5, 30, 350 -- main qui appuie sur une lame plantée

Impact.log = function() end

local lastContact, lastInside, lastDir, lockedUntil, lastStagger, stops, pendingCorpse = {}, {}, {}, {}, {}, {}, {}

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

-- Zone d'après la hauteur au-dessus des pieds et le côté (droite propre de l'ennemi) ; un bras compte pour son côté.
function Impact.zone(point, feet, right)
    local h = point.z - feet.z
    if h >= 1.50 then return 'tete' end
    local lat = (point.x - feet.x) * right.x + (point.y - feet.y) * right.y
    local side = lat >= 0 and 'droit' or 'gauche'
    if h < 0.85 then return side == 'droit' and 'jambe_droite' or 'jambe_gauche' end
    if h < 1.10 then return 'ventre' end
    return 'torse_' .. side
end

function Impact.stop(speed)
    return .06 + .06 * clamp((speed - 1) / 3, 0, 1)
end

function Impact.reaction(zone, speed, allowStagger)
    if not Impact.ORDINARY_REACTION then return nil end
    local kind = 2
    if speed < Impact.LIGHT then
        if not Impact.TWITCH then return nil end
        kind = 1
    elseif allowStagger and speed >= Impact.STAGGER then
        kind = 3 -- animHitReactionType.Stagger : vrai recul/chancellement sur coup fort VR
    end
    return {hitType = kind, intensity = speed >= Impact.MEDIUM and 1 or 0, bodyPart = Impact.BODY_PART[zone] or 4,
        direction = Impact.FRONT}
end

function Impact.noteOverlap(key, side, now)
    local id = key .. ':' .. tostring(side)
    lastInside[id] = now
end

function Impact.isLocked(key, side, now)
    local id = key .. ':' .. tostring(side)
    local inside = lastInside[id]
    if inside and now - inside < Impact.SWING_REARM_GAP then return true end
    local lock = lockedUntil[id]
    return lock ~= nil and now < lock
end

function Impact.lockout(key, side, now, duration)
    local id = key .. ':' .. tostring(side)
    local untilAt = now + (duration or .35)
    if not lockedUntil[id] or untilAt > lockedUntil[id] then
        lockedUntil[id] = untilAt
    end
    lastInside[id] = now
end

function Impact.accept(key, side, now, moveDir, speed)
    local id = key .. ':' .. tostring(side)
    local lock = lockedUntil[id]
    if lock and now < lock then
        lastInside[id] = now
        return false
    end
    local last = lastContact[id]
    if last and now - last < Impact.CONTACT_COOLDOWN then
        lastInside[id] = now
        return false
    end
    -- Verrou d'entrée/sortie de hitbox : une lame qui reste dans le corps ne refrappe JAMAIS en boucle.
    -- Il faut ressortir (>= 90 ms hors hitbox) OU effectuer un vrai revers franc (>= 1,85 m/s en sens inverse).
    local inside = lastInside[id]
    if last and inside and now - inside < Impact.SWING_REARM_GAP then
        local prevDir = lastDir[id]
        local reversed = prevDir and moveDir and type(speed) == 'number'
            and speed >= Impact.REVERSE_REARM_SPEED
            and now - last >= Impact.REVERSE_REARM_COOLDOWN
            and (prevDir.x * moveDir.x + prevDir.y * moveDir.y + prevDir.z * moveDir.z) <= -.35
        if not reversed then
            lastInside[id] = now
            return false
        end
    end
    lastContact[id] = now
    lastInside[id] = now
    if moveDir then
        lastDir[id] = {x = moveDir.x, y = moveDir.y, z = moveDir.z}
    else
        lastDir[id] = nil
    end
    return true
end

local function flag(npc,name)
    local ok,value=pcall(function() return npc[name](npc) end)
    return ok and value==true
end

function Impact.downed(npc)
    if flag(npc,'IsIncapacitated') then return true end
    if not ScriptedPuppet then return false end
    local ok,defeated=pcall(function() return ScriptedPuppet.IsDefeated(npc) end)
    if ok and defeated then return true end
    local valid,unconscious=pcall(function() return ScriptedPuppet.IsUnconscious(npc) end)
    return valid and unconscious==true
end

function Impact.mounted(npc)
    if VehicleComponent then
        local ok,mounted=pcall(function() return VehicleComponent.IsMountedToVehicle(npc:GetGame(),npc) end)
        if ok and mounted~=nil then return mounted==true end
    end
    if not Game then return false end
    local found,vehicle=pcall(function() return Game.GetMountedVehicle(npc) end)
    return found and vehicle~=nil and vehicle~=false
end

-- Ne pas dissocier la vitesse d'un corps de celle du véhicule ou de sa chute.
function Impact.inTransit(npc)
    if Impact.mounted(npc) or flag(npc,'IsRagdollEnabled') or flag(npc,'IsRagdolling') then return true end
    local ok,fall=pcall(function()
        local reaction=npc:GetHitReactionComponent()
        return reaction and reaction:IsInKnockdown()
    end)
    if ok and fall then return true end
    local known,z=pcall(function() return npc:GetVelocity().z end)
    return known and z and math.abs(z)>.8 or false
end

local function knocked(npc)
    if npc:IsDead() or npc:IsRagdolling() then return true end
    local reaction = npc:GetHitReactionComponent()
    return reaction ~= nil and reaction:IsInKnockdown()
end

local function react(npc, r)
    if r.hitType == 1 then
        local feature = AnimFeature_HitReactionsData.new()
        feature.hitType, feature.hitIntensity, feature.hitDirection = r.hitType, r.intensity, r.direction
        feature.hitBodyPart, feature.hitSource, feature.stance, feature.animVariation = r.bodyPart, 1, 0, 0
        feature.npcMovementSpeed, feature.npcMovementDirection = 0, 0
        AnimationControllerComponent.ApplyFeatureToReplicate(npc, CName.new('hit'), feature)
        AnimationControllerComponent.PushEventToReplicate(npc, CName.new('hit'))
        return
    end
    local evt = NewObject('ForcedHitReactionEvent')
    evt.hitType, evt.hitIntensity, evt.hitSource = r.hitType, r.intensity, 1
    evt.hitDirection, evt.hitBodyPart = r.direction, r.bodyPart
    evt.hitNpcMovementDirection, evt.hitNpcMovementSpeed = -1, -1
    npc:QueueEvent(evt)
end

local function dilate(npc, rate)
    pcall(function()
        npc:SetIndividualTimeDilation(CName.new(Impact.REASON), rate, 120, CName.new('None'), CName.new('None'), true, true)
    end)
end

-- contact = {key, side, point, speed}. Rend {zone, reaction, stop}. Réaction sur place à toute vitesse.
function Impact.hit(npc, contact, now)
    local f = npc:GetWorldForward()
    local zone = Impact.zone(contact.point, npc:GetWorldPosition(), {x = f.y, y = -f.x})
    local plan = {zone = zone}
    if knocked(npc) or Impact.inTransit(npc) or Impact.downed(npc) then return plan end
    local prevStag = lastStagger[contact.key]
    local allowStagger = not contact.piercing and ((not prevStag) or (now - prevStag >= Impact.STAGGER_COOLDOWN))
    plan.reaction = Impact.reaction(zone, contact.speed, allowStagger)
    if plan.reaction and plan.reaction.hitType == 3 then lastStagger[contact.key] = now end
    if plan.reaction and not pcall(react, npc, plan.reaction) then plan.reaction = nil end
    if not contact.piercing then
        plan.stop = Impact.stop(contact.speed)
        dilate(npc, Impact.STOP_RATE)
        stops[contact.key] = {npc = npc, ends = now + plan.stop}
    end
    local r = plan.reaction
    Impact.log(('event=impact context=ordinaire side=%s zone=%s speed=%.2f reaction=%s'):format(
        contact.side == 1 and 'left' or 'right', zone, contact.speed,
        r and ('%d/%d/%d'):format(r.hitType, r.intensity, r.bodyPart) or 'none'))
    return plan
end

-- Cadavre touché par une lame : réveille le ragdoll si besoin et pousse localement dans le sens de la lame.
-- Passage 17 : une impulsion envoyée dans la même trame que CreateForceRagdollEvent est ignorée par REDengine ;
-- si le cadavre n'est pas encore en ragdoll, l'impulsion part à la trame suivante dans Impact.tick().
function Impact.hitCorpse(npc, contact)
    if not (npc and npc:IsDead() and CreateRagdollApplyImpulseEvent) then return nil end
    local dir = contact.direction or {x = 0, y = 0, z = 0}
    local norm = math.sqrt((dir.x or 0)^2 + (dir.y or 0)^2 + (dir.z or 0)^2)
    if norm < 1e-4 then return nil end
    local ux, uy, uz = dir.x / norm, dir.y / norm, (dir.z or 0) / norm + .08
    local uNorm = math.sqrt(ux * ux + uy * uy + uz * uz)
    local mag = clamp((contact.speed or 0) * Impact.CORPSE_IMPULSE_PER_SPEED,
        Impact.CORPSE_IMPULSE_MIN, Impact.CORPSE_IMPULSE_MAX)
    local p = contact.point
    local deferred = false
    local ok = pcall(function()
        local impulse = Vector4.new(ux / uNorm * mag, uy / uNorm * mag, uz / uNorm * mag, 0)
        local at = Vector4.new(p.x, p.y, p.z, 1)
        if CreateForceRagdollEvent and not npc:IsRagdolling() then
            npc:QueueEvent(CreateForceRagdollEvent(CName.new(Impact.REASON)))
            pendingCorpse[#pendingCorpse + 1] = {npc = npc, at = at, impulse = impulse}
            deferred = true
        else
            npc:QueueEvent(CreateRagdollApplyImpulseEvent(at, impulse, Impact.CORPSE_IMPULSE_RADIUS))
        end
    end)
    if not ok then return nil end
    Impact.log(('event=impact context=cadavre side=%s speed=%.2f impulse=%.1f'):format(
        contact.side == 1 and 'left' or 'right', contact.speed or 0, mag))
    return {impulse = mag, deferred = deferred}
end

-- Appui continu d'une main sur une lame plantée : petite impulsion, répétée tant que la main force.
function Impact.shove(npc, at, push)
    if not (CreateRagdollApplyImpulseEvent and CreateForceRagdollEvent) then return false end
    local n = math.sqrt(push.x * push.x + push.y * push.y + push.z * push.z)
    if n < 1e-4 then return false end
    if not npc:IsRagdolling() then
        npc:QueueEvent(CreateForceRagdollEvent(CName.new(Impact.REASON)))
        return false
    end
    local gain = clamp(n * Impact.SHOVE_PER_METRE, Impact.SHOVE_MIN, Impact.SHOVE_MAX) / n
    npc:QueueEvent(CreateRagdollApplyImpulseEvent(Vector4.new(at.x, at.y, at.z, 1),
        Vector4.new(push.x * gain, push.y * gain, push.z * gain, 0), Impact.CORPSE_IMPULSE_RADIUS))
    return true
end

local pendingDowned={}

local function stillDown(npc)
    return not npc:IsDead() and Impact.downed(npc) and not Impact.mounted(npc)
        and (not npc.IsAttached or npc:IsAttached())
end

-- Un KO reste vivant. Pas de réaction debout ni d'impulsion verticale vers le haut.
function Impact.hitDowned(npc,contact,now)
    if not (CreateRagdollApplyImpulseEvent and stillDown(npc)) then return false end
    local d,at=contact.direction,contact.point
    local gain=clamp(contact.speed*3,3,16)
    local impulse=Vector4.new(d.x*gain,d.y*gain,math.min(0,d.z)*gain,0)
    local pos=Vector4.new(at.x,at.y,at.z,1)
    if npc:IsRagdolling() then
        npc:QueueEvent(CreateRagdollApplyImpulseEvent(pos,impulse,.22))
        return true
    end
    if not (CreateForceRagdollEvent and ScriptedPuppet and ScriptedPuppet.CanRagdoll(npc)) then return false end
    local id=tostring(npc:GetEntityID().hash)
    if pendingDowned[id] then return false end
    npc:QueueEvent(CreateForceRagdollEvent(CName.new(Impact.REASON)))
    pendingDowned[id]={npc=npc,pos=pos,impulse=impulse,since=now}
    return true
end

function Impact.tick(now)
    for id,item in pairs(pendingDowned) do
        local ok,waiting=pcall(function()
            local actor=item.npc
            if now<item.since or now-item.since>.25 or not stillDown(actor)
                or tostring(actor:GetEntityID().hash)~=id then return false end
            if not actor:IsRagdolling() then return true end
            actor:QueueEvent(CreateRagdollApplyImpulseEvent(item.pos,item.impulse,.22))
        end)
        if not (ok and waiting) then pendingDowned[id]=nil end
    end
    if #pendingCorpse > 0 then
        local batch = pendingCorpse
        pendingCorpse = {}
        for _, item in ipairs(batch) do
            pcall(function()
                if item.npc and item.npc:IsDead() then
                    item.npc:QueueEvent(CreateRagdollApplyImpulseEvent(item.at, item.impulse, Impact.CORPSE_IMPULSE_RADIUS))
                end
            end)
        end
    end
    for key, stop in pairs(stops) do
        if now >= stop.ends then
            stops[key] = nil
            dilate(stop.npc, 1)
        end
    end
end

function Impact.forget(npc)
    local key = tostring(npc:GetEntityID().hash)
    pendingDowned[key]=nil
    if stops[key] then
        stops[key] = nil
        dilate(npc, 1)
    end
end

return Impact
