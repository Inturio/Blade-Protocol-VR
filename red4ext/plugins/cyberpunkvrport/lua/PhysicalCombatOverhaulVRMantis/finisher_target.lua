-- Tenue, réactions natives et exécution de la cible du coup de grâce Mantis.
-- Mécanismes retenus par l'essai exploratoire 0.8.0 (docs/TECHNIQUE.md).
local Target = {}

Target.HOLD = 'BaseStatusEffect.NewPerkFinisherStun'  -- arrête aussi un ennemi déjà en mouvement (passage 8)
Target.KILL = 'BaseStatusEffect.ForceKill'
Target.HEALTH = 60          -- santé (%) tenue pendant le combo : réactions debout, aucune mort anticipée
Target.KILL_DELAY = 0.35    -- délai entre la projection finale et la mort
Target.RESTUN = 0.9         -- remise en tenue après un coup : recul fini (0,75 s, plus l'arrêt sur image), IA encore à l'arrêt (1,25 s)
Target.STUN_REFRESH = 1.8   -- rafraîchissement périodique du stun en mode ON_SPOT (empêche l'ennemi de repartir à 1.0x)
Target.REASON = 'pco_mantis_finisher'
Target.PINNED = .02         -- dilatation de l'ennemi figé sur une lame (réglable par essai)
-- Vitesse de la cible hors lame plantée : celle du ralenti du monde pendant le combo, 1 après le dégel. Ses membres
-- tranchés et la chute suivent l'horloge du monde : la cible doit tourner à la même vitesse (diagnostic du 10 décembre).
Target.RATE = 1
Target.PART_HEIGHT = {HEAD = 1.65, LEFT_ARM = 1.35, RIGHT_ARM = 1.35}  -- point de coupe au-dessus des pieds

local held = {}

local function key(npc) return tostring(npc:GetEntityID().hash) end

local function setHealth(npc, player, percent)
    local stats = Game.GetStatPoolsSystem()
    local id = npc:GetEntityID()
    local current = stats:GetStatPoolValue(id, gamedataStatPoolType.Health, true)
    local absolute = stats:GetStatPoolValue(id, gamedataStatPoolType.Health, false)
    if current <= 0 then return end
    local delta = absolute / current * (percent - current)
    if math.abs(delta) > 1e-4 then
        stats:RequestChangingStatPoolValue(id, gamedataStatPoolType.Health, delta, player, false, false)
    end
end

local function react(npc, hitType, intensity, direction, side)
    local evt = NewObject('ForcedHitReactionEvent')
    evt.hitType, evt.hitIntensity, evt.hitSource = hitType, intensity, 1
    evt.hitDirection = direction
    evt.hitBodyPart = side == 1 and 3 or 2
    evt.hitNpcMovementDirection, evt.hitNpcMovementSpeed = -1, -1
    npc:QueueEvent(evt)
end

local function dilate(npc, rate)
    local none = CName.new('None')
    npc:SetIndividualTimeDilation(CName.new(Target.REASON), rate, 120, none, none, true, true)
end

local function count(inside)
    local n = 0
    for _ in pairs(inside) do n = n + 1 end
    return n
end

local function setHoldAi(player, npc, enable)
    if player and type(player.PCOMantisImpaleLiving) == 'function' then
        pcall(function() player:PCOMantisImpaleLiving(npc, enable, false) end)
    end
end

local function guardCombo(npc, active)
    -- Les anciennes installations sans le pont gardent la surveillance de santé.
    return pcall(function() npc:PCOMantisGuardCombo(active) end)
end

-- Le pool et l'état persistant peuvent diverger pendant une transition de mort.
function Target.dead(npc)
    local ok, dead = pcall(function() return npc:IsDead() end)
    if not ok or dead then return true end
    local hasState, persistent = pcall(function() return npc:IsDeadNoStatPool() end)
    return hasState and persistent == true
end

function Target.kill(npc, player, cut)
    local ok, police = pcall(function() return npc:PCOMantisFinishPolice(player, cut == true, false) end)
    if ok and police then return 'police' end
    pcall(function() npc:PCOMantisKeepBody() end)
    StatusEffectHelper.ApplyStatusEffect(npc, TweakDBID.new(Target.KILL), player:GetEntityID())
    return 'status'
end

function Target.hold(npc, player)
    if Target.dead(npc) then return false end
    local existing = held[key(npc)]
    if existing and not existing.killed and not existing.killAt then return true end
    if not StatusEffectHelper.ApplyStatusEffect(npc, TweakDBID.new(Target.HOLD), player:GetEntityID()) then return false end
    local original = Game.GetStatPoolsSystem():GetStatPoolValue(npc:GetEntityID(), gamedataStatPoolType.Health, true)
    held[key(npc)] = {health = original, player = player, inside = {}, cut = {}, var = 0, lastStun = nil, onSpotDirty = false}
    guardCombo(npc, true)
    setHealth(npc, player, Target.HEALTH)
    dilate(npc, Target.RATE)
    setHoldAi(player, npc, true)
    return true
end

-- La lame reste dans la cible après le dernier coup : fin du combo sans mise à mort ni retour de la santé.
-- Le plantage du katana garde l'ennemi immobile et le tue au retrait.
function Target.handover(npc)
    held[key(npc)] = nil
    guardCombo(npc, false)
end

function Target.anyCut(npc)
    local state = held[key(npc)]
    return state ~= nil and next(state.cut) ~= nil
end

function Target.release(npc)
    local okKey, k = pcall(key, npc)
    local state = okKey and held[k]
    if not state then return end
    held[k] = nil
    guardCombo(npc, false)
    if not (state.killed or state.terminal or state.killAt) then
        pcall(function() npc:PCOMantisComboVoice(false) end)
    end
    setHoldAi(state.player, npc, false)
    if not state.killed then
        pcall(StatusEffectHelper.RemoveStatusEffect, npc, TweakDBID.new(Target.HOLD))
        if not Target.dead(npc) then
            if state.terminal or state.killAt then
                -- Perte du suivi après le dernier geste, entre la coupe et la chute.
                pcall(Target.kill, npc, state.player, next(state.cut) ~= nil)
            elseif next(state.cut) then
                -- Une demande de coupe peut avoir été refusée. Le pont vérifie le compteur réel.
                local ok, finished = pcall(function() return npc:PCOMantisFinishPolice(state.player, true, true) end)
                if not (ok and finished) then
                    pcall(function()
                        local hp = Game.GetStatPoolsSystem():GetStatPoolValue(npc:GetEntityID(), gamedataStatPoolType.Health, true)
                        if hp > state.health then setHealth(npc, state.player, state.health) end
                    end)
                end
            else
                pcall(setHealth, npc, state.player, state.health)
            end
        end
    end
    pcall(function() npc:UnsetIndividualTimeDilation(CName.new('None')) end)
end

-- Direction lue par le graphe d'animation : celle de GetTargetAngleInInt (4 = face à face, 2 = de dos,
-- 1 et 3 = côtés), et non l'énumération EAIHitDirection (Front = 3). Passage 11 : en 3, la cible pivotait
-- jusqu'à 164° et avançait vers V ; en 2, elle était jetée vers V.
Target.FRONT = 4
-- Essai casque du 2 décembre : un Impact (ForcedHitReactionEvent) fait reculer l'ennemi de ~60 cm à chaque coup,
-- déclenchant des catch_up en cascade. Quand le graphe d'animation (Twitch) est disponible, les coups intermédiaires
-- secouent le buste sur place (racine immobile) pour garder la cible à portée de bras pendant tout le combo.
Target.ON_SPOT = true

local function twitch(npc, side, state, impact)
    if not (AnimFeature_HitReactionsData and AnimationControllerComponent) then return false end
    local variation = state and (state.var or 0) or 0
    local ok = pcall(function()
        local feature = AnimFeature_HitReactionsData.new()
        feature.hitType, feature.hitIntensity, feature.hitDirection = 1, 1, Target.FRONT
        feature.hitBodyPart, feature.hitSource, feature.stance, feature.animVariation = side == 1 and 3 or 2, 1, 0, variation % 3
        if impact then
            -- EAIHitBodyPart et GetTargetAngleInInt du graphe de réaction.
            if impact.slot=='Head' then feature.hitBodyPart=1
            elseif impact.slot=='Hips' then feature.hitBodyPart=4 end
            local forward=npc:GetWorldForward()
            local across=forward.x*impact.axis.y-forward.y*impact.axis.x
            if math.abs(across)>.68 then feature.hitDirection=across>0 and 1 or 3 end
            if impact.deep then feature.hitIntensity=2 end
        end
        feature.npcMovementSpeed, feature.npcMovementDirection = 0, 0
        AnimationControllerComponent.ApplyFeatureToReplicate(npc, CName.new('hit'), feature)
        AnimationControllerComponent.PushEventToReplicate(npc, CName.new('hit'))
    end)
    if ok and state then state.var = variation + 1 end
    return ok
end

-- Secousse sur place légère (sans modifier le stun ni la dilatation) : rend lisibles les coups `pending` et `pin`.
function Target.nudge(npc, side, impact)
    local state = held[key(npc)]
    if not state then return false end
    return Target.ON_SPOT and twitch(npc, side, state, impact) or false
end

function Target.strike(npc, hit, now)
    local state = held[key(npc)]
    if not state then return false end
    if Target.ON_SPOT and twitch(npc, hit.side, state) then
        state.onSpotDirty = true
        state.lastStun = state.lastStun or now
        return true
    end
    react(npc, 2, 1, Target.FRONT, hit.side)
    state.restunAt = now + Target.RESTUN
    return true
end

-- Repose l'étourdissement une fois le recul joué (passage 10 : dérive bornée à 0,9 m),
-- et le rafraîchit en mode ON_SPOT (ou dès qu'il saute) pour empêcher la cible de fuir à vitesse 1.0x.
-- Essai casque du 10 décembre (21 h 34) : deux cibles tenues sont tombées à 20 % pendant le combo, renversées, et
-- le combo s'est arrêté au deuxième coup. La santé tenue remonte à HEALTH, au plus quatre fois par seconde.
-- Rend la santé lue (en %) quand elle a été remontée.
function Target.keepHealth(npc, player, now)
    local state = held[key(npc)]
    if not state or state.terminal or state.killAt or state.killed then return nil end
    if state.healthAt and now < state.healthAt then return nil end
    state.healthAt = now + .25
    if Target.dead(npc) then return nil end
    guardCombo(npc, true)
    local ok, hp = pcall(function()
        return Game.GetStatPoolsSystem():GetStatPoolValue(npc:GetEntityID(), gamedataStatPoolType.Health, true)
    end)
    if not ok or not hp or hp <= 0 or hp >= Target.HEALTH - 5 then return nil end
    if not pcall(setHealth, npc, player, Target.HEALTH) then return nil end
    return hp
end

function Target.tick(npc, player, now)
    local state = held[key(npc)]
    if not state or state.terminal or state.killAt then return false end
    if npc:IsDead() then return false end
    if state.restunAt then
        if now < state.restunAt then return false end
        state.restunAt = nil
        state.lastStun = now
        state.onSpotDirty = false
        StatusEffectHelper.RemoveStatusEffect(npc, TweakDBID.new(Target.HOLD))
        StatusEffectHelper.ApplyStatusEffect(npc, TweakDBID.new(Target.HOLD), player:GetEntityID())
        return true
    end
    if next(state.inside) ~= nil then return false end
    local lostHold = false
    if StatusEffectSystem and type(StatusEffectSystem.ObjectHasStatusEffect) == 'function' then
        local okHas, has = pcall(StatusEffectSystem.ObjectHasStatusEffect, npc, TweakDBID.new(Target.HOLD))
        if okHas and has == false then lostHold = true end
    end
    local staleOnSpot = state.onSpotDirty and state.lastStun and (now - state.lastStun >= Target.STUN_REFRESH)
    if not (lostHold or staleOnSpot) then return false end
    state.lastStun = now
    state.onSpotDirty = false
    if not lostHold then
        StatusEffectHelper.RemoveStatusEffect(npc, TweakDBID.new(Target.HOLD))
    end
    StatusEffectHelper.ApplyStatusEffect(npc, TweakDBID.new(Target.HOLD), player:GetEntityID())
    setHoldAi(player, npc, true)
    return true
end

-- Seuls les enchaînements guidés immobilisent la cible.
function Target.impale(npc, side, free)
    local state = held[key(npc)]
    if not state then return false end
    local first = next(state.inside) == nil
    state.inside[side] = true
    if first then state.moving=free==true end
    if first and not state.moving then dilate(npc, Target.PINNED) end
    return true
end

-- Retire une lame ; la dernière sortie rend le mouvement et, si `recoil`, joue le recul (comme un coup).
-- Rend le nombre de lames encore dedans.
function Target.withdraw(npc, side, now, recoil)
    local state = held[key(npc)]
    if not state then return 0 end
    if not state.inside[side] then return count(state.inside) end
    state.inside[side] = nil
    local remaining = count(state.inside)
    if remaining == 0 then
        if not state.moving then dilate(npc, Target.RATE) end
        state.moving=nil
        if recoil then
            if Target.ON_SPOT and twitch(npc, side, state) then
                state.onSpotDirty = true
                state.lastStun = state.lastStun or now
            else
                react(npc, 2, 1, Target.FRONT, side)
                state.restunAt = now + Target.RESTUN
            end
        end
    end
    return remaining
end

-- Dilatation de repos de l'ennemi : figée tant qu'une lame est dedans, sinon la vitesse du combo.
function Target.baseRate(npc)
    local state = held[key(npc)]
    return state and not state.moving and next(state.inside) and Target.PINNED or Target.RATE
end

-- Change la vitesse de la cible (ralenti du combo, 1 au dégel). Une cible figée sur une lame le reste. `deferred` :
-- un arrêt sur image est en cours, la nouvelle vitesse ne s'appliquera qu'à sa fin.
function Target.setRate(npc, rate, deferred)
    Target.RATE = rate
    local okKey, k = pcall(key, npc)
    local state = okKey and held[k]
    if state and not deferred and not state.killed and (state.moving or next(state.inside) == nil) then dilate(npc, rate) end
end

-- Le moteur choisit le trou sur le torse. La marque de surface suit le point exact du balayage.
function Target.pierce(npc, point)
    local state = held[key(npc)]
    if not state or state.hole or not gameDismBodyPart.BODY or not gameDismWoundType.HOLE then return false end
    state.hole = pcall(DismembermentComponent.RequestDismemberment, npc, gameDismBodyPart.BODY,
        gameDismWoundType.HOLE, Vector4.new(point.x, point.y, point.z, 1), false)
    return state.hole
end

function Target.sever(npc, part, point)
    local state = held[key(npc)]
    if not state or state.cut[part] or not gameDismBodyPart[part] then return false end
    pcall(function() npc:PCOMantisAllowCut() end)
    local ok = pcall(DismembermentComponent.RequestDismemberment, npc, gameDismBodyPart[part],
        gameDismWoundType.CLEAN, Vector4.new(point.x, point.y, point.z, 1), part == 'LEFT_LEG' or part == 'RIGHT_LEG')
    if ok then state.cut[part] = true end
    return ok
end

-- Coupes de la fin (tête, bras) qui ne sont pas encore faites. Appelée au geste final, pour que la coupe parte au
-- moment du coup ; la mort les rattrape si le combo finit autrement. Rend les coupes tentées, pour le journal.
function Target.severEnding(npc, ending)
    local state = held[key(npc)]
    if not state then return {} end
    local first = not state.terminal
    state.terminal = true
    if first then pcall(function() npc:PCOMantisComboVoice(true) end) end
    local at = npc:GetWorldPosition()
    local cuts = {}
    for _, part in ipairs(ending and ending.sever or {}) do
        if not state.cut[part] then
            cuts[#cuts + 1] = {part = part,
                ok = Target.sever(npc, part, {x = at.x, y = at.y, z = at.z + (Target.PART_HEIGHT[part] or 1.3)})}
        end
    end
    if first and next(state.cut) then pcall(function() npc:PCOMantisMarkPoliceFinish() end) end
    return cuts
end

-- Fin du coup de grâce. `ending` vient de Combo.FINISHERS (stagger, sever) ; par défaut l'ancienne fin.
function Target.execute(npc, player, now, ending)
    local state = held[key(npc)]
    if not state then return false end
    state.ending = ending or {sever = {}, stagger = true}
    guardCombo(npc, false)
    state.killAt = now + Target.KILL_DELAY
    -- Les lames sortent : une cible restée figée jouerait sa chute 50 fois trop lentement.
    if next(state.inside) then
        state.inside = {}
        dilate(npc, Target.RATE)
    end
    if state.ending.stagger then react(npc, 3, 0, Target.FRONT, 0) end
    return true
end

function Target.tickExecution(npc, player, now)
    local state = held[key(npc)]
    if not state or state.killed then return 'done' end
    if not state.killAt then return 'failed' end
    if now < state.killAt then return 'playing' end
    if Target.dead(npc) then
        state.killed = true
        setHoldAi(player, npc, false)
        pcall(StatusEffectHelper.RemoveStatusEffect, npc, TweakDBID.new(Target.HOLD))
        pcall(function() npc:PCOMantisKeepBody() end)
        return 'done', {}, 'already_dead'
    end
    -- Coupes de la fin restées à faire (le geste final les a d'ordinaire déjà faites).
    local cuts = Target.severEnding(npc, state.ending)
    state.killed = true
    setHoldAi(player, npc, false)
    StatusEffectHelper.RemoveStatusEffect(npc, TweakDBID.new(Target.HOLD))
    local method = Target.kill(npc, player, next(state.cut) ~= nil)
    -- Chute sur place, sans impulsion (essai casque du 2 décembre : la poussée projetait le corps).
    npc:QueueEvent(CreateForceRagdollEvent(CName.new(Target.REASON)))
    return 'done', cuts, method
end

return Target
