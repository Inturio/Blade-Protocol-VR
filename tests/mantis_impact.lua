-- Tests hors jeu du module d'impact (impact.lua) : zone, réaction et arrêt sur image du combat ordinaire.
-- Usage : lua tests/mantis_impact.lua red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis
local path = assert(arg[1])
package.path = path .. '/?.lua;' .. package.path
local count = 0
local function check(label, ok) assert(ok, label); count = count + 1 end
local function near(a, b) return math.abs(a - b) < 1e-6 end

CName = {new = function(name) return name end}
Vector4 = {new = function(x, y, z, w) return {x=x, y=y, z=z, w=w} end}
NewObject = function(class) return {class=class} end
function CreateForceRagdollEvent() return {class='ForceRagdoll'} end
function CreateRagdollApplyImpulseEvent(point, impulse, radius)
    return {class='RagdollImpulse', point=point, impulse=impulse, radius=radius}
end
local graph = {}
AnimFeature_HitReactionsData = {new = function() return {class='AnimFeature_HitReactionsData'} end}
AnimationControllerComponent = {
    ApplyFeatureToReplicate = function(_, name, feature) graph[#graph+1] = {name=name, feature=feature} end,
    PushEventToReplicate = function(_, name) graph[#graph+1] = {event=name} end,
}

local function enemy(id)
    local npc = {id=id, events={}, rates={}, dead=false, ragdoll=false, down=false, pos={x=0, y=2, z=0},
        forward={x=0, y=-1, z=0}}
    function npc:GetEntityID() return {hash=self.id} end
    function npc:QueueEvent(event) self.events[#self.events+1] = event end
    function npc:IsDead() return self.dead end
    function npc:IsRagdolling() return self.ragdoll end
    function npc:GetHitReactionComponent()
        local owner = self
        return {IsInKnockdown = function() return owner.down end}
    end
    function npc:SetIndividualTimeDilation(_, rate) self.rates[#self.rates+1] = rate end
    function npc:GetWorldPosition() return self.pos end
    function npc:GetWorldForward() return self.forward end
    return npc
end
local function classes(npc, class)
    local n = 0
    for _, event in ipairs(npc.events) do if event.class == class then n = n + 1 end end
    return n
end
local function find(npc, class)
    for _, event in ipairs(npc.events) do if event.class == class then return event end end
end

local Impact = require('impact')
local logs = {}
Impact.log = function(message) logs[#logs+1] = message end
local function logged(term)
    for _, line in ipairs(logs) do if line:find(term, 1, true) then return true end end
    return false
end

check('contact cooldown', Impact.CONTACT_COOLDOWN == .25)
-- Essai casque du 2 décembre : les ragdolls et les poussées projetaient les ennemis. Il n'en reste rien.
check('no knock-down nor push setting is left', Impact.STRONG == nil and Impact.IMPULSE_MAX == nil
    and Impact.IMPULSE_PER_SPEED == nil and Impact.RAGDOLL_COOLDOWN == nil and Impact.KILL_WINDOW == nil
    and Impact.later == nil)

-- Zone : hauteur au-dessus des pieds, écart à la droite propre de l'ennemi.
do
    local feet, right = {x=0, y=0, z=10}, {x=1, y=0, z=0}
    check('head zone', Impact.zone({x=0, y=0, z=11.60}, feet, right) == 'tete')
    check('right leg zone', Impact.zone({x=.1, y=0, z=10.50}, feet, right) == 'jambe_droite')
    check('left leg zone', Impact.zone({x=-.1, y=0, z=10.50}, feet, right) == 'jambe_gauche')
    check('belly zone', Impact.zone({x=.05, y=0, z=11.00}, feet, right) == 'ventre')
    check('an arm counts for its side of the torso', Impact.zone({x=.30, y=0, z=11.20}, feet, right) == 'torse_droit'
        and Impact.zone({x=-.30, y=0, z=11.20}, feet, right) == 'torse_gauche')
    check('the game body parts, never 0 (it floors the enemy)', Impact.BODY_PART.tete == 1 and Impact.BODY_PART.torse_gauche == 2
        and Impact.BODY_PART.torse_droit == 3 and Impact.BODY_PART.ventre == 4 and Impact.BODY_PART.jambe_gauche == 5
        and Impact.BODY_PART.jambe_droite == 6)
end

-- Arrêt sur image : 0,06 s à 1 m/s ou moins, 0,12 s à 4 m/s ou plus, linéaire entre les deux.
check('short stop for slow blows', near(Impact.stop(.5), .06))
check('stop between', near(Impact.stop(2.5), .09))
check('long stop for fast blows', near(Impact.stop(6), .12))

-- Réactions.
do
    local twitch, ordinary = Impact.TWITCH, Impact.ORDINARY_REACTION
    Impact.TWITCH, Impact.ORDINARY_REACTION = false, true
    local r = Impact.reaction('torse_droit', 3.5, true)
    check('medium-fast blow: strong impact where it lands, from the front', r and r.hitType == 2 and r.intensity == 1
        and r.bodyPart == 3 and r.direction == Impact.FRONT)
    local stag = Impact.reaction('tete', 5.0, true)
    check('heavy blow (>= STAGGER): stagger reaction when allowed', stag and stag.hitType == 3 and stag.intensity == 1
        and stag.bodyPart == 1)
    local noStag = Impact.reaction('tete', 5.0, false)
    check('heavy blow during stagger cooldown falls back to strong impact', noStag and noStag.hitType == 2 and noStag.intensity == 1)
    check('light blow without twitch: no reaction', Impact.reaction('torse', 1.1) == nil)
    r = Impact.reaction('torse_gauche', 1.8)
    check('blow from LIGHT: light impact', r and r.hitType == 2 and r.intensity == 0 and r.bodyPart == 2)
    Impact.TWITCH = true
    r = Impact.reaction('torse', 1.1)
    check('light blow with twitch', r and r.hitType == 1)
    Impact.ORDINARY_REACTION = false
    check('no reaction when the game already reacts', Impact.reaction('torse', 3.5) == nil)
    Impact.TWITCH, Impact.ORDINARY_REACTION = twitch, ordinary
end

-- Un contact par lame et par ennemi toutes les 0,25 s, + verrou d'entrée/sortie de hitbox (zéro multi-coups).
check('first contact accepted', Impact.accept('a', 1, 10))
check('same blade too soon', not Impact.accept('a', 1, 10.2))
check('same blade later', Impact.accept('a', 1, 10.3))
check('other blade', Impact.accept('a', 2, 10.31))
check('other enemy', Impact.accept('b', 1, 10.31))

do
    local fwd = {x=1, y=0, z=0}
    local rev = {x=-1, y=0, z=0}
    check('initial directional slash accepted', Impact.accept('lock_npc', 1, 100.0, fwd, 3.0))
    -- La lame reste à l'intérieur de la hitbox pendant 0,40 s -> aucune refrappe !
    for k = 1, 20 do
        local t = 100.0 + k * 0.02
        Impact.noteOverlap('lock_npc', 1, t)
        check('blade lingering inside enemy hitbox never triggers repeated hits',
            not Impact.accept('lock_npc', 1, t + 0.01, fwd, 2.2))
    end
    check('blade stays locked while overlapping', Impact.isLocked('lock_npc', 1, 100.44))
    -- Un vrai revers rapide (>= 1,85 m/s en sens inverse après >= 0,30 s) reste autorisé !
    check('deliberate fast reverse backhand is accepted', Impact.accept('lock_npc', 1, 100.46, rev, 2.6))
    -- Après sortie de la hitbox (>= 90 ms sans overlap) et cooldown 0,25 s -> nouveau coup accepté !
    check('after exiting hitbox for >= 90ms a fresh swing is accepted', Impact.accept('lock_npc', 1, 100.80, fwd, 2.5))
    -- Verrou explicite après sortie d'empalement -> bloque toute frappe parasite pendant 0,35 s.
    Impact.lockout('lock_npc', 1, 101.0, .35)
    check('post-impale lockout blocks follow-up phantom hits', not Impact.accept('lock_npc', 1, 101.30, fwd, 3.0))
    check('post-impale lockout releases cleanly after duration + exit gap', Impact.accept('lock_npc', 1, 101.46, fwd, 3.0))
end

local function contact(npc, speed, now, extra)
    local c = {key=tostring(npc.id), side=2, point={x=0, y=2, z=1.2}, speed=speed}
    for k, v in pairs(extra or {}) do c[k] = v end
    return Impact.hit(npc, c, now)
end

do
    local plan=contact(enemy(99),6,19,{piercing=true})
    check('un estoc confirmé ne fige ni ne fait reculer la cible',plan.stop==nil and plan.reaction.hitType~=3)
end

-- Coup fort (>= 4,4 m/s) : vrai Stagger (hitType=3, intensity=1) avec cooldown par PNJ, jamais de ragdoll/projection.
do
    for i, speed in ipairs({5, 8, 25}) do
        local npc = enemy(100 + i)
        local plan = contact(npc, speed, 20)
        Impact.tick(20.02)
        Impact.tick(20.04)
        local reaction = find(npc, 'ForcedHitReactionEvent')
        check(('a %.0f m/s blow staggers strongly without launching'):format(speed), reaction and reaction.hitType == 3
            and reaction.hitIntensity == 1 and plan.impulse == nil)
        check(('a %.0f m/s blow never knocks down nor pushes'):format(speed),
            classes(npc, 'ForceRagdoll') == 0 and classes(npc, 'RagdollImpulse') == 0)
    end
    check('impact logged without ragdoll',
        logged('event=impact context=ordinaire side=right zone=torse_droit speed=5.00 reaction=3/1/3')
        and not logged('ragdoll='))
end

-- Coup ordinaire : réaction et arrêt sur image de l'ennemi seul, remis à 1 par tick.
do
    local npc = enemy(4)
    local plan = contact(npc, 3.5, 30)
    local reaction = find(npc, 'ForcedHitReactionEvent')
    check('ordinary blow reacts', reaction and reaction.hitType == 2 and reaction.hitIntensity == 1
        and reaction.hitBodyPart == Impact.BODY_PART.torse_droit and reaction.hitDirection == Impact.FRONT)
    check('ordinary blow slows the enemy', npc.rates[1] == Impact.STOP_RATE and near(plan.stop, Impact.stop(3.5)))
    Impact.tick(30 + plan.stop/2)
    check('still slowed during the stop', #npc.rates == 1)
    Impact.tick(30 + plan.stop + .01)
    check('stop released', npc.rates[2] == 1)
    -- Arrêt puis départ d'un coup de grâce : la dilatation du module d'impact ne reste pas.
    local next = enemy(5)
    contact(next, 3.5, 40)
    Impact.forget(next)
    check('forget releases the stop at once', next.rates[#next.rates] == 1)
    Impact.tick(40.5)
    check('no release twice after forget', #next.rates == 2)
end

-- Ennemi mort, en ragdoll ou au sol : rien.
do
    for _, state in ipairs({'dead', 'ragdoll', 'down'}) do
        local npc = enemy('s' .. state)
        npc[state] = true
        contact(npc, 6, 50)
        check('nothing on an enemy ' .. state, #npc.events == 0 and #npc.rates == 0)
    end
end

-- Mise à mort par la lame : le jeu fait tomber l'ennemi lui-même, le module n'y touche pas.
do
    local npc = enemy(6)
    contact(npc, 3, 60)
    npc.dead = true
    Impact.tick(60.2)
    Impact.tick(60.25)
    check('killed by the blade: no ragdoll nor push from the module', classes(npc, 'ForceRagdoll') == 0
        and classes(npc, 'RagdollImpulse') == 0 and not logged('impact_kill_push'))
end

-- Secousse sur place : passe par le graphe d'animation.
do
    local twitch = Impact.TWITCH
    Impact.TWITCH = true
    local npc = enemy(9)
    graph = {}
    contact(npc, 1.1, 90)
    check('twitch goes to the animation graph', #graph == 2 and graph[1].name == 'hit' and graph[1].feature.hitType == 1
        and graph[2].event == 'hit' and classes(npc, 'ForcedHitReactionEvent') == 0)
    Impact.TWITCH = twitch
end


-- Cadavre touché par une lame : réveille le ragdoll puis applique une impulsion locale franche à la trame suivante.
do
    local corpse = enemy(10)
    corpse.dead, corpse.ragdoll = true, false
    local plan = Impact.hitCorpse(corpse, {key = '10', side = 2, point = {x = 0, y = 2, z = .3},
        speed = 5, direction = {x = 1, y = 0, z = 0}})
    check('corpse hit wakes ragdoll first and defers strong impulse to the next frame', plan and near(plan.impulse, 55)
        and plan.deferred == true and classes(corpse, 'ForceRagdoll') == 1 and classes(corpse, 'RagdollImpulse') == 0)
    Impact.tick(100)
    check('deferred corpse impulse fires on the next tick', classes(corpse, 'RagdollImpulse') == 1)
    local imp = find(corpse, 'RagdollImpulse')
    check('corpse impulse follows blade direction with small lift and clamped radius',
        imp and imp.impulse.x > 0 and imp.impulse.z > 0 and near(imp.radius, Impact.CORPSE_IMPULSE_RADIUS))
    local fast = enemy(11)
    fast.dead, fast.ragdoll = true, true
    local planFast = Impact.hitCorpse(fast, {key = '11', side = 1, point = {x = 0, y = 2, z = .3},
        speed = 25, direction = {x = 0, y = 1, z = 0}})
    check('already ragdolling corpse gets immediate clamped impulse without re-forcing ragdoll',
        planFast and planFast.impulse == Impact.CORPSE_IMPULSE_MAX and planFast.deferred == false
        and classes(fast, 'ForceRagdoll') == 0 and classes(fast, 'RagdollImpulse') == 1)
    local living = enemy(12)
    check('hitCorpse ignores living enemies', Impact.hitCorpse(living, {key = '12', side = 1,
        point = {x = 0, y = 2, z = 1}, speed = 5, direction = {x = 1, y = 0, z = 0}}) == nil)
    check('corpse hit logged', logged('event=impact context=cadavre side=right speed=5.00 impulse=55.0'))

    -- Main qui force sur une lame plantée : le corps suit la main, même vers le bas.
    local leaned = enemy(13)
    leaned.dead = true
    check('a stiff corpse goes soft before it is pushed', Impact.shove(leaned, {x = 0, y = 2, z = .4}, {x = 0, y = 0, z = -.04}) == false
        and classes(leaned, 'ForceRagdoll') == 1 and classes(leaned, 'RagdollImpulse') == 0)
    leaned.ragdoll = true
    Impact.shove(leaned, {x = 0, y = 2, z = .4}, {x = 0, y = 0, z = -.04})
    local lean = find(leaned, 'RagdollImpulse')
    check('then it is pushed where the hand pushes', lean and near(lean.impulse.z, -14) and lean.impulse.x == 0 and lean.point.z == .4)
    local slammed = enemy(14)
    slammed.ragdoll = true
    Impact.shove(slammed, {x = 0, y = 2, z = .4}, {x = .5, y = 0, z = 0})
    check('a violent push stays bounded', near(find(slammed, 'RagdollImpulse').impulse.x, Impact.SHOVE_MAX))
    check('no push without a direction', Impact.shove(slammed, {x = 0, y = 2, z = .4}, {x = 0, y = 0, z = 0}) == false)
end

do
    local rider=enemy(19)
    local priorGame,priorVehicle=Game,VehicleComponent
    Game={GetMountedVehicle=function(actor) return actor==rider and {} or nil end}
    VehicleComponent=nil
    check('conducteur détecté sans classe VehicleComponent',Impact.inTransit(rider) and not Impact.mounted(enemy(18)))
    VehicleComponent={IsMountedToVehicle=function() error('indisponible') end}
    check('conducteur détecté si le premier appel échoue',Impact.mounted(rider))
    Game,VehicleComponent=priorGame,priorVehicle
    local ko=enemy(20)
    ko.IsIncapacitated=function() return ko.down end
    ko.down=true
    local contact={point={x=0,y=2,z=.25},direction={x=1,y=0,z=.7},speed=7,side=1}
    ScriptedPuppet={CanRagdoll=function() return true end}
    check('KO se met en physique sur un vrai contact',Impact.hitDowned(ko,contact,110) and classes(ko,'ForceRagdoll')==1)
    Impact.tick(110.05)
    check('attend que la physique soit active',classes(ko,'RagdollImpulse')==0)
    ko.ragdoll=true
    Impact.tick(110.11)
    check('impulsion locale sans éjection',classes(ko,'RagdollImpulse')==1 and find(ko,'RagdollImpulse').impulse.z==0)
    ko.ragdoll=false
    Impact.hitDowned(ko,contact,111)
    ko.down=false
    ko.ragdoll=true
    Impact.tick(111.05)
    check('aucune impulsion tardive sur un PNJ rétabli',classes(ko,'RagdollImpulse')==1)
    ScriptedPuppet=nil
end

print(('mantis_impact: %d checks passed'):format(count))
