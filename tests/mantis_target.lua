-- Tests hors jeu de la tenue et des réactions de la cible (finisher_target.lua).
-- Usage : lua tests/mantis_target.lua red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis
local path = assert(arg[1])
local count = 0
local function check(label, ok) assert(ok, label); count = count + 1 end

local calls
local function reset() calls = {applied={}, removed={}, events={}, statChanges={}, dilation={}, unset=0} end
reset()
local applyResult = true
CName = {new = function(name) return name end}
TweakDBID = {new = function(id) return id end}
Vector4 = {new = function(x, y, z, w) return {x=x, y=y, z=z, w=w} end}
gamedataStatPoolType = {Health = 'Health'}
StatusEffectHelper = {
    ApplyStatusEffect = function(_, id) calls.applied[#calls.applied + 1] = id; return applyResult end,
    RemoveStatusEffect = function(_, id) calls.removed[#calls.removed + 1] = id; return true end,
}
local health = {percent = 8, max = 500}
local stats = {
    GetStatPoolValue = function(_, _, kind, percent)
        assert(kind == 'Health')
        return percent and health.percent or health.percent * health.max / 100
    end,
    RequestChangingStatPoolValue = function(_, _, kind, delta, _, _, _)
        assert(kind == 'Health')
        calls.statChanges[#calls.statChanges + 1] = delta
        health.percent = health.percent + delta / health.max * 100
    end,
}
Game = {GetStatPoolsSystem = function() return stats end}
function NewObject(class) return {class = class} end
function CreateForceRagdollEvent(reason) return {class = 'ForceRagdoll', reason = reason} end
function CreateRagdollApplyImpulseEvent(point, impulse, radius)
    return {class = 'RagdollImpulse', point = point, impulse = impulse, radius = radius}
end
local dead = false
local guarded = {}
local npc = {
    GetWorldForward=function() return {x=0,y=-1,z=0} end,
    PCOMantisGuardCombo = function(_, active) guarded[#guarded+1] = active end,
    GetEntityID = function() return {hash = 42} end,
    IsDead = function() return dead end,
    QueueEvent = function(_, evt) calls.events[#calls.events + 1] = evt end,
    SetIndividualTimeDilation = function(_, reason, rate, _, _, _, ignoreGlobal)
        calls.dilation[#calls.dilation + 1] = {reason = reason, rate = rate, ignoreGlobal = ignoreGlobal}
    end,
    UnsetIndividualTimeDilation = function() calls.unset = calls.unset + 1 end,
    GetWorldPosition = function() return {x = 0, y = 1.2, z = 0} end,
}
local player = {GetEntityID = function() return {hash = 1} end, GetWorldPosition = function() return {x = 0, y = 0, z = 0} end}

local Target = dofile(path .. '/finisher_target.lua')

check('la tenue réussit', Target.hold(npc, player))
Target.keepHealth(npc, player, 0)
Target.keepHealth(npc, player, .12)
Target.keepHealth(npc, player, .26)
check('protection DLC renouvelée à cadence limitée', #guarded == 3 and guarded[1] and guarded[2] and guarded[3])
check("la tenue pose l'étourdissement natif du coup de grâce", calls.applied[1] == 'BaseStatusEffect.NewPerkFinisherStun')
check('la santé est remontée à 60 %', math.abs(health.percent - 60) < 1e-6)
check('la cible est exemptée du gel à vitesse 1', calls.dilation[1].rate == 1 and calls.dilation[1].ignoreGlobal == true)
for _, d in ipairs(calls.dilation) do check('jamais de dilatation à 0,0001 sur la cible', d.rate ~= .0001) end

-- Passages 9 et 10 : Impact (type 2) recule visiblement de 30 à 35 cm mais rompt la tenue ; l'IA repart
-- en marchant vers 1,25 s. Reposer l'étourdissement après le recul garde la cible à moins de 0,9 m.
-- Twitch par cet évènement ne passe jamais au graphe d'animation : invisible.
-- Passage 11 : le graphe lit la direction comme GetTargetAngleInInt (4 = face à face, 2 = de dos,
-- 1 et 3 = côtés). En 3, la cible pivotait jusqu'à 164° et avançait de 50 cm vers V ; en 4 et intensité
-- moyenne, elle reste face à V (33° au plus) et recule de 60 cm.
check('un estoc envoie une réaction Impact de face', Target.strike(npc, {side=2, kind='thrust'}, 1.0))
local e = calls.events[#calls.events]
check('réaction : type, intensité, direction de face', e.class == 'ForcedHitReactionEvent' and e.hitType == 2
    and e.hitIntensity == 1 and e.hitDirection == 4)
local applied = #calls.applied
Target.tick(npc, player, 1.5)
check('la tenue n\'est pas reposée pendant le recul', #calls.applied == applied and #calls.removed == 0)
Target.strike(npc, {side=1, kind='slash'}, 1.6)
e = calls.events[#calls.events]
-- Essai 0.8.0 : la réaction de côté (direction 2) jetait la cible d'un mètre vers V, avec contact.
check('une taille recule aussi de face, le côté ne change que la partie touchée', e.hitType == 2
    and e.hitIntensity == 1 and e.hitDirection == 4 and e.hitBodyPart == 3)
check('la direction 0 (mise au sol) n\'est jamais utilisée avant le final', e.hitDirection ~= 0)
Target.tick(npc, player, 2.0)
check('un nouveau coup repousse la remise en tenue après son propre recul', #calls.applied == applied)
Target.tick(npc, player, 2.5)
check('la tenue est reposée 0,9 s après le dernier coup, avant que l\'IA ne reparte',
    calls.removed[1] == 'BaseStatusEffect.NewPerkFinisherStun'
    and calls.applied[#calls.applied] == 'BaseStatusEffect.NewPerkFinisherStun' and #calls.applied == applied+1)
Target.tick(npc, player, 3.5)
check('la tenue n\'est reposée qu\'une fois par coup', #calls.applied == applied+1 and #calls.removed == 1)
-- Essai casque du 2 décembre : la réaction selon la zone faisait changer l'ennemi de place à chaque coup. Le coup
-- garde la réaction d'origine, quoi qu'on lui passe : Impact fort, de face, côté du torse de la lame.
Target.strike(npc, {side=2, kind='slash', reaction={hitType=2, intensity=0, bodyPart=1, direction=4}}, 3.6)
e = calls.events[#calls.events]
check('a combo strike always sends the original reaction', e.class == 'ForcedHitReactionEvent' and e.hitType == 2
    and e.hitIntensity == 1 and e.hitBodyPart == 2 and e.hitDirection == 4)
for i = 1, 5 do Target.strike(npc, {side=2, kind='thrust'}, 4+i) end
check('cinq coups ne retirent aucune vie', math.abs(health.percent - 60) < 1e-6 and not dead)
calls.applied, calls.removed = {}, {}

Target.release(npc)
check('protection retirée à la libération', guarded[#guarded] == false)
check('la libération retire la tenue et rend la santé d\'origine', calls.removed[1] == 'BaseStatusEffect.NewPerkFinisherStun'
    and math.abs(health.percent - 8) < 1e-6 and calls.unset == 1)
Target.release(npc)
check('la libération est idempotente', #calls.removed == 1 and calls.unset == 1)

reset(); health.percent = 8; applyResult = false
check('un échec du statut fait échouer la tenue sans rien laisser', not Target.hold(npc, player)
    and math.abs(health.percent - 8) < 1e-6 and #calls.dilation == 0)
applyResult = true

reset(); health.percent = 8
Target.hold(npc, player)
check('l\'exécution démarre', Target.execute(npc, player, 10.0))
check('protection retirée avant exécution', guarded[#guarded] == false)
e = calls.events[#calls.events]
check('l\'exécution projette la cible au sol, de face', e.class == 'ForcedHitReactionEvent' and e.hitType == 3
    and e.hitDirection == 4)
check('l\'exécution est en cours avant la mise à mort', Target.tickExecution(npc, player, 10.2) == 'playing')
local outcome, _, method = Target.tickExecution(npc, player, 10.4)
check('la mise à mort retire la tenue puis tue', outcome == 'done'
    and calls.applied[#calls.applied] == 'BaseStatusEffect.ForceKill')
local kinds = {}
for _, evt in ipairs(calls.events) do kinds[evt.class] = (kinds[evt.class] or 0) + 1 end
-- Essai casque du 2 décembre : la poussée finale projetait le corps. La chute passe par le ragdoll seul, sur place.
check('the fall goes through the ragdoll alone: no impulse, now or later', kinds.ForceRagdoll == 1
    and not kinds.RagdollImpulse and method == 'status')
dead = true
Target.release(npc)
check('une cible morte ne récupère pas sa santé', math.abs(health.percent - 60) < 1e-6)
check('l\'exécution ne tue qu\'une fois', Target.tickExecution(npc, player, 11.0) == 'done'
    and #calls.applied == 2)
Target.tick(npc, player, 20.0)
check('aucune remise en tenue après la libération', #calls.applied == 2)

-- Transpercement et coupes (conception du 2 décembre 2026).
DismembermentComponent = {RequestDismemberment = function(_, part, wound)
    calls.cut[#calls.cut + 1] = {part = part, wound = wound}
end}
gameDismBodyPart = {LEFT_ARM = 'LEFT_ARM', RIGHT_ARM = 'RIGHT_ARM', HEAD = 'HEAD'}
gameDismWoundType = {CLEAN = 'CLEAN'}
reset(); health.percent = 8; dead = false; calls.cut = {}
Target.hold(npc, player)
check('première lame dedans : cible figée', Target.impale(npc, 2) and calls.dilation[#calls.dilation].rate == Target.PINNED)
Target.impale(npc, 1)
check('base figée tant qu\'une lame est dedans', Target.baseRate(npc) == Target.PINNED)
local before = #calls.events
check('une lame sort, l\'autre reste : pas de recul', Target.withdraw(npc, 2, 1.0, true) == 1 and #calls.events == before)
check('dernière lame sortie : recul de face et dilatation rendue', Target.withdraw(npc, 1, 1.2, true) == 0
    and calls.events[#calls.events].hitType == 2 and calls.events[#calls.events].hitDirection == 4
    and calls.dilation[#calls.dilation].rate == 1 and Target.baseRate(npc) == 1)
before = #calls.events
Target.impale(npc, 2)
check('clouage : sortie sans recul', Target.withdraw(npc, 2, 2.0, false) == 0 and #calls.events == before)
check('retirer une lame absente : sans effet', Target.withdraw(npc, 1, 2.1, true) == 0 and #calls.events == before)
check('coupe nette du bras', Target.sever(npc, 'LEFT_ARM', {x = 0, y = 0, z = 1}) and calls.cut[1].part == 'LEFT_ARM'
    and calls.cut[1].wound == 'CLEAN')
check('même bras deux fois : refusé sans rappel', not Target.sever(npc, 'LEFT_ARM', {x = 0, y = 0, z = 1}) and #calls.cut == 1)
local request = DismembermentComponent.RequestDismemberment
DismembermentComponent.RequestDismemberment = function() error('refus du moteur') end
check('coupe refusée par le moteur : échec sans erreur', not Target.sever(npc, 'RIGHT_ARM', {x = 0, y = 0, z = 1}))
DismembermentComponent.RequestDismemberment = request
Target.execute(npc, player, 3.0, {sever = {'HEAD'}, stagger = true})
check('décapitation : réaction de chute avant la mort', calls.events[#calls.events].hitType == 3)
local outcome, cuts = Target.tickExecution(npc, player, 3.4)
check('la mise à mort rend les coupes de fin et leur issue', outcome == 'done' and cuts and cuts[1].part == 'HEAD'
    and cuts[1].ok == true)
check('décapitation à la mise à mort', calls.cut[#calls.cut].part == 'HEAD'
    and calls.applied[#calls.applied] == 'BaseStatusEffect.ForceKill')
Target.release(npc)
dead = false
reset(); health.percent = 8; calls.cut = {}
Target.hold(npc, player)
Target.impale(npc, 2); Target.impale(npc, 1)
Target.execute(npc, player, 5.0, {sever = {'LEFT_ARM', 'RIGHT_ARM'}, stagger = false})
check('clouage : aucune réaction de chute', #calls.events == 0)
check('mise à mort : les lames sortent, la cible n\'est plus figée', calls.dilation[#calls.dilation].rate == 1
    and Target.baseRate(npc) == 1)
Target.tickExecution(npc, player, 5.4)
local impulses = 0
for _, evt in ipairs(calls.events) do if evt.class == 'RagdollImpulse' then impulses = impulses + 1 end end
check('clouage : les deux bras tranchés, aucune impulsion', #calls.cut == 2 and impulses == 0)
Target.release(npc)

-- Ralenti du combo (10 décembre) : la cible tourne à la vitesse du monde, ses coupes de fin partent au geste.
dead = false
reset(); health.percent = 8; calls.cut = {}
Target.setRate(npc, .3)
Target.hold(npc, player)
check('la tenue pose la vitesse du combo, hors gel du monde', calls.dilation[#calls.dilation].rate == .3
    and calls.dilation[#calls.dilation].ignoreGlobal == true and Target.baseRate(npc) == .3)
Target.impale(npc, 1, true)
Target.impale(npc, 2, true)
check('deux contacts libres sans gel',Target.baseRate(npc)==.3 and calls.dilation[#calls.dilation].rate==.3)
Target.setRate(npc,.4)
check('ralenti modifiable pendant le contact',Target.baseRate(npc)==.4 and calls.dilation[#calls.dilation].rate==.4)
Target.withdraw(npc,1,5.7,false)
Target.withdraw(npc,2,5.8,false)
Target.setRate(npc,.3)
Target.impale(npc, 2)
local pinnedCalls = #calls.dilation
Target.setRate(npc, .5)
check('une cible plantée reste figée quand la vitesse change', #calls.dilation == pinnedCalls
    and Target.baseRate(npc) == Target.PINNED)
Target.withdraw(npc, 2, 6.0, false)
check('la lame sortie, la cible reprend la vitesse du combo', calls.dilation[#calls.dilation].rate == .5)
local stopCalls = #calls.dilation
Target.setRate(npc, 1, true)
check('dégel pendant un arrêt sur image : la vitesse attend la fin de l\'arrêt', #calls.dilation == stopCalls
    and Target.baseRate(npc) == 1)
local early = Target.severEnding(npc, {sever = {'HEAD'}})
check('coupe de fin au geste : la tête tombe avant la mise à mort', #early == 1 and early[1].part == 'HEAD'
    and early[1].ok == true and calls.cut[#calls.cut].part == 'HEAD')
Target.execute(npc, player, 7.0, {sever = {'HEAD'}, stagger = true})
local _, lateCuts = Target.tickExecution(npc, player, 7.4)
check('la mise à mort ne recoupe pas la tête', #lateCuts == 0 and #calls.cut == 1)
Target.release(npc)
check('sans cible tenue, aucune coupe de fin', #Target.severEnding(npc, {sever = {'HEAD'}}) == 0)
Target.setRate(npc, 1)
check('no final push is left', Target.IMPULSE == nil)
Target.release(npc)

-- Mode sur place (Twitch via AnimFeature_HitReactionsData) : garde l'ennemi à portée de bras sans recul de 60 cm.
do
    local graph = {}
    AnimFeature_HitReactionsData = {new = function() return {class = 'AnimFeature_HitReactionsData'} end}
    AnimationControllerComponent = {
        ApplyFeatureToReplicate = function(_, name, feature) graph[#graph + 1] = {name = name, feature = feature} end,
        PushEventToReplicate = function(_, name) graph[#graph + 1] = {event = name} end,
    }
    reset(); health.percent = 8; dead = false
    Target.hold(npc, player)
    check('secousse sur place au coup intermédiaire : aucun recul ForcedHitReactionEvent',
        Target.strike(npc, {side = 2, kind = 'slash'}, 1.0) and #calls.events == 0
        and #graph == 2 and graph[1].feature.hitType == 1 and graph[1].feature.hitDirection == 4
        and graph[1].feature.hitBodyPart == 2 and graph[2].event == 'hit')
    graph = {}
    Target.impale(npc, 1)
    check('retrait de la dernière lame en mode sur place : secousse sans recul hors portée',
        Target.withdraw(npc, 1, 1.5, true) == 0 and #calls.events == 0 and #graph == 2
        and graph[1].feature.hitType == 1 and graph[1].feature.hitBodyPart == 3)
    -- Lot 3 : alternance animVariation, nudge pour pending/pin, rafraîchissement stun ON_SPOT et récupération sur perte de stun.
    local v1 = graph[1].feature.animVariation
    graph = {}
    check('nudge sur place alterne animVariation pour rejouer la secousse',
        Target.nudge(npc, 2) and #graph == 2 and graph[1].feature.animVariation ~= v1)
    graph={}
    check('réaction au repère de la tête, angle latéral et intensité accrue en profondeur',
        Target.nudge(npc,2,{slot='Head',axis={x=.8,y=.6},deep=true}) and graph[1].feature.hitBodyPart==1
        and graph[1].feature.hitDirection==1 and graph[1].feature.hitIntensity==2)
    graph={}
    check('réaction ventrale de face',Target.nudge(npc,1,{slot='Hips',axis={x=0,y=1}})
        and graph[1].feature.hitBodyPart==4 and graph[1].feature.hitDirection==4)
    local appliedBefore = #calls.applied
    check('avant STUN_REFRESH, pas de rafraîchissement prématuré', not Target.tick(npc, player, 2.2) and #calls.applied == appliedBefore)
    check('en mode ON_SPOT, le stun est rafraîchi périodiquement pour empêcher l\'ennemi de fuir',
        Target.tick(npc, player, 3.0) and #calls.applied == appliedBefore + 1)
    local hasHold = false
    StatusEffectSystem = {ObjectHasStatusEffect = function() return hasHold end}
    appliedBefore = #calls.applied
    check('si le statut de tenue saute en cours de combo, Target.tick le réapplique aussitôt',
        Target.tick(npc, player, 3.1) and #calls.applied == appliedBefore + 1)
    hasHold = true
    appliedBefore = #calls.applied
    check('quand le statut est présent et frais, aucun appel inutile',
        not Target.tick(npc, player, 3.2) and #calls.applied == appliedBefore)
    StatusEffectSystem = nil
    local aiHolds = {}
    player.PCOMantisImpaleLiving = function(_, target, enable, kill)
        aiHolds[#aiHolds + 1] = {target = target, enable = enable, kill = kill}
        return true
    end
    Target.release(npc)
    check('Target.release libère aussi AIHoldPositionCommand', #aiHolds == 1 and aiHolds[1].enable == false)
    aiHolds = {}
    Target.hold(npc, player)
    check('Target.hold engage AIHoldPositionCommand si disponible', #aiHolds == 1 and aiHolds[1].enable == true)
    Target.execute(npc, player, 5.0, {sever = {}, stagger = false})
    Target.tickExecution(npc, player, 5.5)
    check('Target.tickExecution libère AIHoldPositionCommand avant le ragdoll', #aiHolds == 2 and aiHolds[2].enable == false)
    Target.release(npc)
    player.PCOMantisImpaleLiving = nil
    AnimFeature_HitReactionsData, AnimationControllerComponent = nil, nil
end

-- La mort persistante peut précéder ou survivre à la remise à jour du pool.
reset(); dead = false; health.percent = 12
local persistent = true
npc.IsDeadNoStatPool = function() return persistent end
check('un mort avec un pool positif ne peut pas entrer en combo', not Target.hold(npc, player) and #calls.statChanges == 0)
persistent = false
Target.hold(npc, player)
persistent = true
health.percent = 5
Target.keepHealth(npc, player, 0)
Target.release(npc)
check('aucune restitution après mort persistante', health.percent == 5)
persistent = false
reset(); health.percent = 12; calls.cut = {}
local policeKills = 0
npc.PCOMantisFinishPolice = function(_, killer, cut)
    assert(killer == player and cut)
    policeKills = policeKills+1
    return true
end
Target.hold(npc, player)
Target.severEnding(npc, {sever={'HEAD'}})
health.percent = 9
Target.keepHealth(npc, player, 1)
Target.release(npc)
check('coupure de suivi après décapitation sans soin ni double exécution', health.percent == 9
    and policeKills == 1 and #calls.applied == 1)
reset(); calls.cut = {}
Target.hold(npc, player)
Target.execute(npc, player, 1, {sever={'LEFT_ARM'}, stagger=false})
local result, _, route = Target.tickExecution(npc, player, 1.5)
Target.release(npc)
check('fin de combo police par le pont natif une seule fois',
    result == 'done' and route == 'police' and policeKills == 2 and #calls.applied == 1)
reset(); health.percent = 12; calls.cut = {}
local kept, voice = 0, {}
npc.PCOMantisKeepBody = function() kept = kept+1 end
npc.PCOMantisComboVoice = function(_, value) voice[#voice+1] = value end
Target.hold(npc, player)
Target.execute(npc, player, 0)
persistent = true
local _, _, route = Target.tickExecution(npc, player, .5)
Target.release(npc)
check('une mort confirmée pendant la chute ne réexécute pas la cible',
    route == 'already_dead' and kept == 1 and policeKills == 2 and #calls.applied == 1)
persistent = false
Target.hold(npc, player)
Target.release(npc)
check('une annulation libère immédiatement la voix de la cible', voice[#voice] == false)
print(string.format('Mantis target: %d checks passed', count))
