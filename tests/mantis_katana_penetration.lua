-- Tests unitaires pour katana_penetration.lua v2 (pénétration anatomique 1-DOF stick-slip au katana)
local dir = assert(arg[1])
package.path = dir .. '/?.lua;' .. package.path

local count = 0
local function check(msg, cond) assert(cond, msg); count = count + 1 end

Vector4 = {new = function(x, y, z, w) return {x = x, y = y, z = z, w = w} end}
CName = {new = function(s) return s end}
WorldPosition = {ToVector4 = function(p) return p end}
WorldTransform = {GetWorldPosition = function(tr) return tr.position end}

local Pen = require('katana_penetration')
local logs = {}
Pen.log = function(msg) logs[#logs + 1] = msg end

local function makeNpc(opts)
    opts = opts or {}
    local pos = opts.pos or {x = 0, y = 1.5, z = 0}
    local q = opts.q or {i = 0, j = 0, k = 0, r = 1}
    local dead = opts.dead == true
    local attached = opts.attached ~= false
    local boneOffset = opts.boneOffset or {x = 0, y = 0, z = 1.25}
    local eventsOrder = opts.order
    local npc = {
        setPos = function(p) pos = p end,
        setQ = function(nq) q = nq end,
        setDead = function(d) dead = d end,
        setAttached = function(a) attached = a end,
        IsDead = function() return dead end,
        IsRagdolling = function() return false end,
        IsAttached = function() return attached end,
        GetWorldPosition = function() return {x = pos.x, y = pos.y, z = pos.z} end,
        SetIndividualTimeDilation = function(_, _, rate)
            if eventsOrder then eventsOrder[#eventsOrder + 1] = 'slow:' .. tostring(rate) end
        end,
        UnsetIndividualTimeDilation = function()
            if eventsOrder then eventsOrder[#eventsOrder + 1] = 'unslow' end
        end,
        GetSlotComponent = function()
            return {
                GetSlotTransform = function(_, name)
                    if name == 'Chest' then
                        return true, {position = {x = pos.x + boneOffset.x, y = pos.y + boneOffset.y, z = pos.z + boneOffset.z}, orientation = q}
                    elseif name == 'Hips' then
                        return true, {position = {x = pos.x, y = pos.y, z = pos.z + 0.92}, orientation = q}
                    elseif name == 'Head' then
                        return true, {position = {x = pos.x, y = pos.y, z = pos.z + 1.65}, orientation = q}
                    end
                    return false, nil
                end
            }
        end,
    }
    return npc
end

-- 1) Discrimination Katana-only + Estoc vs Taille + Vitesse naturelle
local katBlade = {base = {x = 0, y = 0.7, z = 1.25}, tip = {x = 0, y = 1.52, z = 1.25}, katana = true}
local mantisBlade = {base = {x = 0, y = 0.7, z = 1.25}, tip = {x = 0, y = 1.20, z = 1.25}, katana = false}
local okT, axis, vAx = Pen.isKatanaThrust(katBlade, {x = 0, y = 0.012, z = 0}, {x = 0, y = 0.014, z = 0}, 0.02, 0.85, false)
check('estoc katana naturel (0,7 m/s) accepté', okT and axis and axis.y > 0.99 and vAx > 0.65)
local okSlowCorpse = Pen.isKatanaThrust(katBlade, {x = 0, y = 0.006, z = 0}, {x = 0, y = 0.007, z = 0}, 0.02, 0.85, true)
check('estoc calme sur cadavre (0,35 m/s) accepté', okSlowCorpse)
check('Mantis Blades refusé (katana uniquement)', not Pen.isKatanaThrust(mantisBlade, {x = 0, y = 0.04, z = 0}, {x = 0, y = 0.045, z = 0}, 0.02, 0.85, false))
check('taille latérale katana refusée', not Pen.isKatanaThrust(katBlade, {x = 0.06, y = 0.005, z = 0}, {x = 0.08, y = 0.005, z = 0}, 0.02, 0.85, false))
check('contact près de la garde refusé', not Pen.isKatanaThrust(katBlade, {x = 0, y = 0.04, z = 0}, {x = 0, y = 0.045, z = 0}, 0.02, 0.25, false))
check('poussée immobile refusée', not Pen.isKatanaThrust(katBlade, {x = 0, y = 0.002, z = 0}, {x = 0, y = 0.002, z = 0}, 0.02, 0.85, false))

-- 2) Détection anatomique STRICTE : zéro coup à côté + hitbox cadavre au sol !
local npcAnat = makeNpc()
local offsideBlade = {base = {x = 0.24, y = 0.7, z = 1.25}, tip = {x = 0.24, y = 1.55, z = 1.25}, katana = true}
check('lame à 24 cm à côté du torse REJETÉE (zéro coup fantôme)', Pen.findAnatomicalContact(npcAnat, nil, offsideBlade) == nil)
local centerHit = Pen.findAnatomicalContact(npcAnat, nil, katBlade)
check('lame dans le torse ACCEPTÉE sur Chest', centerHit ~= nil and centerHit.zone.name == 'Chest' and centerHit.anatDist < 0.05)

-- Cadavre allongé au sol (os à z=0.22) : lame agitée au-dessus (z=0.72) REJETÉE, lame dans le corps (z=0.24) ACCEPTÉE !
local lyingCorpse = {
    GetWorldPosition = function() return {x = 0, y = 1.5, z = 0} end,
    GetSlotComponent = function()
        return {
            GetSlotTransform = function(_, name)
                if name == 'Hips' then return true, {position = {x = 0, y = 1.2, z = 0.22}, orientation = {i=0,j=0,k=0,r=1}}
                elseif name == 'Chest' then return true, {position = {x = 0, y = 1.6, z = 0.22}, orientation = {i=0,j=0,k=0,r=1}}
                elseif name == 'Head' then return true, {position = {x = 0, y = 1.9, z = 0.22}, orientation = {i=0,j=0,k=0,r=1}}
                end
                return false, nil
            end
        }
    end,
}
local highSlash = {base = {x = -0.3, y = 1.4, z = 0.72}, tip = {x = 0.4, y = 1.4, z = 0.72}, katana = true}
local lowSlash  = {base = {x = -0.3, y = 1.4, z = 0.24}, tip = {x = 0.4, y = 1.4, z = 0.24}, katana = true}
local cHigh, hasSkel1 = Pen.findCorpseBodyContact(lyingCorpse, nil, highSlash)
local cLow,  hasSkel2 = Pen.findCorpseBodyContact(lyingCorpse, nil, lowSlash)
check('lame agitée 50 cm au-dessus d un cadavre allongé REJETÉE (fix vidéo)', hasSkel1 and cHigh == nil)
check('lame qui touche le cadavre allongé ACCEPTÉE', hasSkel2 and cLow ~= nil and cLow.zone.name == 'Chest')

-- 3) Cycle complet vivant via scanAndBegin : ordre slow -> entry_dmg (0.35), rail relatif (shift=0), deep (0.55), extract (1.0)
local railCalls, haptics, sounds, bloods, hits, pins, mutes, order = {}, {}, {}, {}, {}, {}, {}, {}
local simState = {depth = 0.06, slip = 0, tension = 0, active = 1}
local pen = Pen.new({
    penetrationRail = function(_, side, anchorInit, axisHard, depthDur)
        railCalls[#railCalls + 1] = {side = side, anchor = anchorInit, axis = axisHard, params = depthDur}
        return true
    end,
    penetrationState = function()
        return {x = simState.depth, y = simState.slip, z = simState.tension, w = simState.active}
    end,
    hapticPulse = function(side, amp, ms) haptics[#haptics + 1] = {side = side, amp = amp, ms = ms} end,
    playSound = function(_, cue) sounds[#sounds + 1] = cue end,
    bloodFx = function(pt, dir) bloods[#bloods + 1] = {fx = true, pt = pt, dir = dir} end,
    onBloodGain = function(side, amt) bloods[#bloods + 1] = {side = side, amt = amt} end,
    penetrationHit = function(_, _, _, _, heavy, scale)
        hits[#hits + 1] = {heavy = heavy, scale = scale}
        order[#order + 1] = 'hit:' .. tostring(heavy) .. ':' .. tostring(scale)
        return 1
    end,
    impaleLiving = function(_, _, enable, kill)
        pins[#pins + 1] = {enable = enable, kill = kill}
        order[#order + 1] = 'pin:' .. tostring(enable)
        return true
    end,
    muteKatana = function(_, secs)
        mutes[#mutes + 1] = secs
        order[#order + 1] = 'mute:' .. tostring(secs)
    end,
})

local player, weapon = {tag = 'player'}, {tag = 'katana'}
local npc = makeNpc({order = order})
local entry = {actor = npc, key = 'npc1', dead = false, boss = false, gap = 1.5}

-- Estoc à côté (24 cm -> dans l'enveloppe preThrust de 16.5+18 cm -> pré-mute anti-double-coup mais ZÉRO pénétration ni dégât)
local didOffside, _, _, _, preOff = pen:scanAndBegin(player, {entry}, 2, weapon,
    {base = {x = 0.24, y = 0.66, z = 1.25}, tip = {x = 0.24, y = 1.51, z = 1.25}, katana = true},
    offsideBlade, {x = 0.24, y = 0.68, z = 1.25}, {x = 0, y = 0, z = 0},
    {x = 0, y = 0.02, z = 0}, {x = 0, y = 0.022, z = 0}, 0.02, 0.90)
check('scanAndBegin rejette un estoc 24 cm à côté sans aucun dégât (preThrust pré-mute OK)',
    not didOffside and preOff == true and #hits == 0 and #railCalls == 0)
-- Reset order/mutes avant le vrai test d'entrée
order, mutes = {}, {}
npc = makeNpc({order = order})
entry = {actor = npc, key = 'npc1', dead = false, boss = false, gap = 1.5}

-- Estoc dans le torse (vitesse naturelle 0,65 m/s, en dessous de Impact.MIN_HIT_SPEED=1,4 !)
local oldKat = {base = {x = 0, y = 0.687, z = 1.25}, tip = {x = 0, y = 1.507, z = 1.25}, katana = true}
local started, hitEntry = pen:scanAndBegin(player, {entry}, 2, weapon, oldKat, katBlade,
    {x = 0, y = 0.68, z = 1.25}, {x = 0, y = 0, z = 0},
    {x = 0, y = 0.012, z = 0}, {x = 0, y = 0.013, z = 0}, 0.02, 1.0)
check('scanAndBegin démarre sur estoc naturel 0,65 m/s dans Chest', started and hitEntry == entry and pen:isActive(2) and pen:yieldsNpc('npc1', 2))
check('rail C++ en mode RELATIF (params.z=1) avec shift=(0,0,0) -> zéro saut à l entrée',
    #railCalls == 1 and railCalls[1].params.z == 1
    and railCalls[1].anchor.x == 0 and railCalls[1].anchor.y == 0 and railCalls[1].anchor.z == 0
    and math.abs(railCalls[1].axis.w - 0.78) < 0.01)
check('ordre garanti : mute -> slow(0.08) -> pin -> entry_dmg(0.35)',
    order[1] == 'mute:0.3' and order[2] == 'slow:0.08' and order[3] == 'pin:true' and order[4] == 'hit:false:0.35')
check('dégâts d entrée modulés à 35 % (pas de one-shot instantané en 2 frames)', #hits == 1 and hits[1].heavy == false and math.abs(hits[1].scale - 0.35) < 0.01)

-- Stick tension hum
simState = {depth = 0.06, slip = 0.01, tension = 0.02, active = 1}
check('tick en zone STICK actif', pen:tick(player, 2, weapon, {x = 0, y = 0.70, z = 1.25}, 1.10))
check('haptique tension stick déclenchée', #haptics >= 2)

-- Anti-rafale : à t + 0.08 s, même à depth = 0.32 m, le palier profond attend la stabilisation (>= 0.24 s) !
simState = {depth = 0.32, slip = 0.45, tension = 0.04, active = 1}
check('tick à 0,08 s ne déclenche pas encore le palier profond (zéro rafale multi-coups)',
    pen:tick(player, 2, weapon, {x = 0, y = 0.85, z = 1.25}, 1.08) and #hits == 1)

-- Deep slide + organ milestone (11 cm de plus que l entrée ET >= 0.24 s) même si l'os tourne pendant l'animation de recul
npc.setPos({x = 0.03, y = 1.54, z = 0})
npc.setQ({i = 0, j = 0, k = math.sin(0.45), r = math.cos(0.45)})
simState = {depth = 0.32, slip = 0.45, tension = 0.04, active = 1}
check('tick profond + suivi relatif actif malgré torsion torse', pen:tick(player, 2, weapon, {x = 0, y = 0.95, z = 1.25}, 1.28))
check('dégâts palier profond (55 %) appliqués une fois après stabilisation', #hits == 2 and hits[2].heavy == false and math.abs(hits[2].scale - 0.55) < 0.01)
check('shift relatif os transmis dans le rail C++ (params.z=1)',
    railCalls[#railCalls].params.z == 1 and math.abs(railCalls[#railCalls].anchor.x - 0.03) < 0.08)

-- Extraction côté C++ (active = 0) -> dégâts lourds d'arrachage (100 %) + libération pin IA + unmute
simState = {depth = 0.0, slip = -0.60, tension = -0.05, active = 0}
check('extraction détectée proprement', not pen:tick(player, 2, weapon, {x = 0, y = 0.50, z = 1.25}, 1.45))
check('lame libérée après extraction', not pen:isActive(2) and not pen:yieldsNpc('npc1', 2))
check('dégâts extraction (heavy 100 %) appliqués', #hits == 3 and hits[3].heavy == true and math.abs(hits[3].scale - 1.0) < 0.01)
check('pin IA libéré et gate katana réouvert', pins[#pins].enable == false and mutes[#mutes] <= 0.2)

-- Cooldown anti-recollage
check('cooldown empêche recollage immédiat', not pen:tryBegin(player, entry, 2, weapon, katBlade,
    {x = 0, y = 1.48, z = 1.25}, {x = 0, y = 0.68, z = 1.25}, {x = 0, y = 0.04, z = 0}, {x = 0, y = 0.045, z = 0}, 0.02, 1.55, 0.85))

-- 4) Cadavre au sol : pénétration calme (0,32 m/s) SANS pin IA, SANS explosion ragdoll et SANS dégât
local corpse = makeNpc({dead = true})
local corpseEntry = {actor = corpse, key = 'corpse1', dead = true, gap = 1.4}
simState = {depth = 0.08, slip = 0, tension = 0, active = 1}
local pinCountBefore, hitCountBefore = #pins, #hits
local okCorpse = pen:scanAndBegin(player, {corpseEntry}, 2, weapon,
    {base = {x = 0, y = 0.693, z = 1.25}, tip = {x = 0, y = 1.513, z = 1.25}, katana = true},
    katBlade, {x = 0, y = 0.68, z = 1.25}, {x = 0, y = 0, z = 0},
    {x = 0, y = 0.006, z = 0}, {x = 0, y = 0.0065, z = 0}, 0.02, 1.80)
check('pénétration calme sur cadavre (0,32 m/s) acceptée après cooldown', okCorpse)
check('cadavre ne crée aucun pin IA et aucun dégât', #pins == pinCountBefore and #hits == hitCountBefore)
check('cadavre reste calme au-delà de 1,5 s (pas coupé à DEAD_HANDOFF_TIME)',
    pen:tick(player, 2, weapon, {x = 0, y = 0.72, z = 1.25}, 3.40))
corpse.setPos({x = 0, y = 2.40, z = 0})
check('saut brusque d os libère immédiatement', not pen:tick(player, 2, weapon, {x = 0, y = 0.72, z = 1.25}, 3.45))

-- 5) Transition vivant -> mort pendant pénétration : LA MORT N'ANNULE PLUS LA PÉNÉTRATION !
-- Le corps s'affaisse au ralenti (0.22) sur la lame jusqu'à ce que le joueur la retire lui-même !
local order2 = {}
local npc2 = makeNpc({order = order2})
local entry2 = {actor = npc2, key = 'npc2', dead = false, gap = 1.4}
simState = {depth = 0.12, slip = 0, tension = 0, active = 1}
check('pénétration vivant 2', pen:tryBegin(player, entry2, 2, weapon, katBlade,
    {x = 0, y = 1.48, z = 1.25}, {x = 0, y = 0.68, z = 1.25}, {x = 0, y = 0.04, z = 0}, {x = 0, y = 0.045, z = 0}, 0.02, 3.90, 0.85))
npc2.setDead(true)
check('mort pendant pénétration : garde la lame plantée + active ralenti suspendu (0.02)',
    pen:tick(player, 2, weapon, {x = 0, y = 0.75, z = 1.25}, 4.50) and order2[#order2] == 'slow:0.02')
check('pin IA libéré dès la mort', pins[#pins].enable == false)
-- Le corps s'affaisse de 35 cm sur la lame -> la lame reste plantée au-delà de 2,5 s !
npc2.setPos({x = 0, y = 1.55, z = -0.35})
check('lame reste plantée 2,5 s après la mort pendant l affaissement (pas annulée !)',
    pen:tick(player, 2, weapon, {x = 0, y = 0.75, z = 0.90}, 6.40) and pen:isActive(2))
-- Le joueur retire la lame -> extraction propre + libération de la dilatation (unslow) !
simState = {depth = 0, slip = -0.60, tension = -0.06, active = 0}
check('retrait volontaire du cadavre libère la lame et rétablit la gravité normale',
    not pen:tick(player, 2, weapon, {x = 0, y = 0.45, z = 0.85}, 6.50) and not pen:isActive(2) and order2[#order2] == 'unslow')

-- Validation hitbox exacte vivant (findBodyContact) : 28 cm à côté rejeté, taille traversant le buste acceptée
local livingOff = Pen.findBodyContact(npc2,
    {base = {x = 0.28, y = 0.70, z = 1.25}, tip = {x = 0.28, y = 1.55, z = 1.25}, katana = true},
    {base = {x = 0.28, y = 0.75, z = 1.25}, tip = {x = 0.28, y = 1.60, z = 1.25}, katana = true})
check('findBodyContact rejette un passage à 28 cm à côté d un PNJ vivant', livingOff == nil)
local livingSlash = Pen.findBodyContact(npc2,
    {base = {x = -0.35, y = 1.00, z = 1.25}, tip = {x = -0.25, y = 1.55, z = 1.25}, katana = true},
    {base = {x = 0.35, y = 1.00, z = 1.25}, tip = {x = 0.25, y = 1.55, z = 1.25}, katana = true})
check('findBodyContact valide une taille traversant le torse par balayage milieu de lame', livingSlash ~= nil)

-- 6) 17a : la lame s'enfonce jusqu'à la garde, quelle que soit la zone touchée
local bladeLen = 0.82
local anat = Pen.findAnatomicalContact(makeNpc(), nil, katBlade)
check('plaie placée à la surface du torse (rayon 16,5 cm)', math.abs(anat.entryPoint.y - 1.335) < 0.006)
local init, maxDepth = Pen.railGeometry(katBlade, anat.entryPoint, {x = 0, y = 1, z = 0})
check('profondeur initiale réelle (18,5 cm) au lieu de 10 cm au plus', math.abs(init - 0.185) < 0.008)
check('butée à la garde et non à 42 cm', math.abs(maxDepth - (bladeLen - Pen.GUARD_MARGIN)) < 1e-6 and maxDepth > 0.75)
local armNpc = {
    GetSlotComponent = function()
        return {GetSlotTransform = function(_, name)
            if name == 'LeftArm' then return true, {position = {x = 0, y = 1.5, z = 1.35}, orientation = {i=0,j=0,k=0,r=1}} end
            if name == 'LeftForeArm' then return true, {position = {x = 0, y = 1.5, z = 1.10}, orientation = {i=0,j=0,k=0,r=1}} end
            return false
        end}
    end,
    IsDead = function() return true end, IsRagdolling = function() return true end, IsAttached = function() return true end,
}
railCalls = {}
simState = {depth = 0.10, slip = 0, tension = 0, active = 1}
check('estoc dans un bras', (pen:scanAndBegin(player, {{actor = armNpc, key = 'arm', dead = true, gap = 1.4}}, 2, weapon, nil, katBlade,
    {x = 0, y = 0.68, z = 1.25}, {x = 0, y = 0, z = 0}, {x = 0, y = 0.02, z = 0}, {x = 0, y = 0.022, z = 0}, 0.02, 20.0)))
check('un bras se traverse aussi jusqu à la garde', railCalls[1].params.x > 0.75)
pen:releaseAll(player, 'test', 20.1)

-- 7) Balayage de pointe à travers le corps : contact rendu, sans erreur avalée
local sweepOld = {base = {x = -0.60, y = 0.75, z = 1.25}, tip = {x = -0.50, y = 1.50, z = 1.25}, katana = true}
local sweepNew = {base = {x = 0.60, y = 0.75, z = 1.25}, tip = {x = 0.50, y = 1.50, z = 1.25}, katana = true}
local okSweep, sweepHit = pcall(Pen.findBodyContact, makeNpc(), sweepOld, sweepNew)
check('la pointe qui traverse le corps en une image est un contact', okSweep and sweepHit ~= nil and sweepHit.entryPoint ~= nil)
local okInside, insideHit = pcall(Pen.findAnatomicalContact, makeNpc(), sweepOld, sweepNew)
check('mais ce n est pas un plantage : la lame n est plus dans le corps', okInside and insideHit == nil)
local driftOld = {base = {x = 0.02, y = 0.60, z = 1.31}, tip = {x = 0.10, y = 1.36, z = 1.31}, katana = true}
local okDrift, driftHit = pcall(Pen.findAnatomicalContact, makeNpc(), driftOld, katBlade)
check('un estoc dont la pointe glisse de côté reste un estoc valable', okDrift and driftHit ~= nil)

-- 8) Tailles et sauts de suivi ne sont plus pris pour des estocs
local function thrustAt(angle, speed)
    local step = speed * 0.02
    local move = {x = math.sin(angle) * step, y = math.cos(angle) * step, z = 0}
    return Pen.isKatanaThrust(katBlade, move, move, 0.02, 0.9, false)
end
check('mouvement à 55° (taille en biais) refusé', not thrustAt(math.rad(55), 3))
check('estoc incliné de 45° accepté', (thrustAt(math.rad(45), 3)))
check('saut de suivi à 15 m/s refusé', not thrustAt(0, 15))
check('estoc très rapide à 7 m/s accepté', (thrustAt(0, 7)))

-- 9) Blessure mortelle lame plantée : le corps reste sur la lame jusqu'au retrait, puis meurt
local order3, lodges, kills3, mortal = {}, {}, 0, false
local npc3 = makeNpc({order = order3})
hits, pins = {}, {}
pen.deps.lodge = function(target, active) lodges[#lodges + 1] = active; return mortal end
pen.deps.killLodged = function(_, target) kills3 = kills3 + 1; order3[#order3 + 1] = 'kill' end
simState = {depth = 0.20, slip = 0, tension = 0, active = 1}
check('pénétration vivant 3', (pen:scanAndBegin(player, {{actor = npc3, key = 'npc3', dead = false, gap = 1.4}}, 2, weapon, nil, katBlade,
    {x = 0, y = 0.68, z = 1.25}, {x = 0, y = 0, z = 0}, {x = 0, y = 0.02, z = 0}, {x = 0, y = 0.022, z = 0}, 0.02, 30.0)))
check('garde de mort posée avant les dégâts d entrée', lodges[1] == true)
check('encore vivant', pen:tick(player, 2, weapon, {x = 0, y = 0.7, z = 1.25}, 30.5, katBlade))
mortal = true
for i = 1, 40 do pen:tick(player, 2, weapon, {x = 0, y = 0.7, z = 1.25}, 30.5 + i * 0.5, katBlade) end
check('lame toujours plantée 20 s après le coup mortel', pen:isActive(2) and kills3 == 0)
check('ennemi mourant figé sur la lame', order3[#order3] == 'slow:' .. tostring(Pen.MORTAL_SLOW_RATE) and pins[#pins].enable == true)
simState = {depth = 0, slip = -0.5, tension = -0.05, active = 0}
check('le retrait le libère', not pen:tick(player, 2, weapon, {x = 0, y = 0.4, z = 1.25}, 51.0, katBlade))
check('et il meurt à cet instant, une seule fois, garde levée', kills3 == 1 and order3[#order3] == 'kill' and lodges[#lodges] == false)
mortal = false

-- 10) Corps porté : la lame suit le corps sur plusieurs mètres
local carried = makeNpc({dead = true})
railCalls = {}
simState = {depth = 0.20, slip = 0, tension = 0, active = 1}
check('cadavre tenu transpercé', (pen:scanAndBegin(player, {{actor = carried, key = 'carried', dead = true, gap = 1.4}}, 2, weapon, nil, katBlade,
    {x = 0, y = 0.68, z = 1.25}, {x = 0, y = 0, z = 0}, {x = 0, y = 0.02, z = 0}, {x = 0, y = 0.022, z = 0}, 0.02, 60.0)))
local kept = true
for i = 1, 60 do
    carried.setPos({x = 0.05 * i, y = 1.5, z = 0})
    kept = kept and pen:tick(player, 2, weapon, {x = 0.05 * i, y = 0.7, z = 1.25}, 60 + i * 0.1)
end
check('lame gardée dans un corps déplacé de 3 m', kept and math.abs(railCalls[#railCalls].anchor.x - 3.0) < 0.01)

-- 11) Motif de fin lu côté natif
logs = {}
simState = {depth = 0.30, slip = 0, tension = 0, active = -3}
hits = {}
pen:tick(player, 2, weapon, {x = 3, y = 0.7, z = 1.25}, 66.1)
check('rail expiré distingué d une sortie', logs[#logs]:find('reason=rail_expired', 1, true) ~= nil)
local function lodgeThenEnd(code, t0)
    logs, hits = {}, {}
    simState = {depth = 0.30, slip = 0, tension = 0, active = 1}
    local target = makeNpc()
    assert(pen:scanAndBegin(player, {{actor = target, key = 'x' .. t0, dead = false, gap = 1.4}}, 2, weapon, nil, katBlade,
        {x = 0, y = 0.68, z = 1.25}, {x = 0, y = 0, z = 0}, {x = 0, y = 0.02, z = 0}, {x = 0, y = 0.022, z = 0}, 0.02, t0))
    pen:tick(player, 2, weapon, {x = 0, y = 0.7, z = 1.25}, t0 + 0.1)
    hits = {}
    simState.active = code
    pen:tick(player, 2, weapon, {x = 0, y = 0.7, z = 1.25}, t0 + 0.2)
    return logs[#logs], #hits
end
local line, n = lodgeThenEnd(-1, 70)
check('arrachement latéral : motif exact et dégâts', line:find('reason=lateral_break', 1, true) and n == 1)
line, n = lodgeThenEnd(-3, 80)
check('perte du rail : aucun dégât d arrachage', line:find('reason=rail_expired', 1, true) and n == 0)

-- 12) La butée est recalée sur la position visible de la garde
railCalls = {}
simState = {depth = 0.185, slip = 0, tension = 0, active = 1}
assert(pen:scanAndBegin(player, {{actor = makeNpc(), key = 'guard', dead = false, gap = 1.4}}, 2, weapon, nil, katBlade,
    {x = 0, y = 0.68, z = 1.25}, {x = 0, y = 0, z = 0}, {x = 0, y = 0.02, z = 0}, {x = 0, y = 0.022, z = 0}, 0.02, 90))
local ahead = {base = {x = 0, y = 0.74, z = 1.25}, tip = {x = 0, y = 1.56, z = 1.25}, katana = true}
for i = 1, 30 do pen:tick(player, 2, weapon, {x = 0, y = 0.74, z = 1.25}, 90 + i * 0.02, ahead) end
check('main avancée de 4 cm à la capture : butée raccourcie d autant',
    math.abs(railCalls[#railCalls].params.x - (maxDepth - 0.04)) < 0.008)
pen:releaseAll(player, 'test', 91)

-- 13) Classement estoc / taille sur une courte fenêtre (combos)
local function strokeOf(step)
    local h = {}
    for i = 0, 5 do
        local b = {base = {x = step.x * i, y = 0.7 + step.y * i, z = 1.25}, tip = {x = (step.tx or step.x) * i, y = 1.52 + step.y * i, z = 1.25}, katana = true}
        Pen.pushSample(h, b, b.base, {x = 0, y = 0, z = 0}, i * 0.012)
    end
    return Pen.strokeKind(h, katBlade, {x = 0, y = 1, z = 0})
end
check('combo : poussée droite = estoc', strokeOf({x = 0.004, y = 0.02}) == 'thrust')
check('combo : balayage = taille', strokeOf({x = 0.01, y = 0.004, tx = 0.04}) == 'slash')
check('combo : main immobile = indécis', strokeOf({x = 0, y = 0.0005}) == nil)

-- 14) 18a : décor, plaies, torsion, arrachage, armure, chaleur, deux mains, lames Mantis
do
    local rail, taps, marks, spared, strikes, muted, smokes, burns, sparks, stops, log18 = {}, {}, {}, {}, {}, {}, {}, 0, 0, 0, {}
    local floorY, twist, heatNow, armor, support, mortalNow, killed = nil, 0, 0, 0, false, false, {}
    local sim = {{depth = 0.185, w = 1}, {depth = 0.185, w = 1}}
    Pen.log = function(m) log18[#log18 + 1] = m end
    local function logged(term) for _, l in ipairs(log18) do if l:find(term, 1, true) then return true end end return false end
    local p18 = Pen.new({
        penetrationRail = function(_, side, a, h, d) if a.w > -5 then rail[#rail + 1] = {side = side, max = d.x, hard = h.w} end return true end,
        penetrationState = function(side) local s = sim[side + 1]; return {x = s.depth, y = s.slip or 0, z = 0, w = s.w} end,
        penetrationTwist = function() return twist end,
        hapticPulse = function(hand, amp) taps[#taps + 1] = {hand = hand, amp = amp} end,
        supportHand = function() return support end,
        playSound = function() end, bloodFx = function() end, onBloodGain = function() end,
        spareLimbs = function(_, s) spared[#spared + 1] = s end,
        bodyHardness = function() return armor end,
        sparks = function() sparks = sparks + 1 end,
        surface = function(a, b)
            if floorY and a.y < floorY and b.y > floorY then return {point = {x = a.x, y = floorY, z = a.z}, normal = {x = 0, y = -1, z = 0}} end
        end,
        surfaceHit = function() stops = stops + 1 end,
        wound = function(_, _, zone, pt, out, face) marks[#marks + 1] = {zone = zone, pt = pt, out = out, face = face}; return true end,
        heat = function() return heatNow end,
        smoke = function(fx, pt) if pt then fx = fx or {}; smokes[#smokes + 1] = pt; return fx end smokes.stopped = true end,
        burn = function() burns = burns + 1 end,
        penetrationHit = function(_, _, _, wep, heavy, scale) strikes[#strikes + 1] = {wep = wep, heavy = heavy, scale = scale}; return 1 end,
        impaleLiving = function() return true end,
        lodge = function() return mortalNow end,
        killLodged = function(_, npc) killed[#killed + 1] = npc end,
        muteKatana = function(_, s, side) muted[#muted + 1] = {s = s, side = side} end,
    })
    local pl = {}
    local function plant(npc, key, side, t, blade, wep, dead)
        blade = blade or katBlade
        return (p18:scanAndBegin(pl, {{actor = npc, key = key, dead = dead == true, gap = 1.4}}, side, wep or weapon, nil, blade,
            {x = 0, y = 0.68, z = 1.25}, {x = 0, y = 0, z = 0}, {x = 0, y = 0.03, z = 0}, {x = 0, y = 0.032, z = 0}, 0.02, t))
    end
    local function run(side, t0, t1, wep) for t = t0, t1, 0.02 do if not p18:tick(pl, side, wep or weapon, {x = 0, y = 0.7, z = 1.25}, t) then return false end end return true end

    -- Mur juste derrière le torse : entrée à 1,335 m, mur à 1,70 m -> 36 cm au plus
    floorY = 1.70
    local walled = makeNpc()
    check('18a plantage dos au mur', plant(walled, 'w', 2, 200))
    check('18a la lame s arrête au mur dès l entrée', math.abs(rail[#rail].max - (0.365 - Pen.STOP_SKIN)) < 0.008)
    check('18a plaie d entrée posée face au joueur', marks[1] and marks[1].face == 'entry' and marks[1].out.y < -0.99
        and math.abs(marks[1].pt.y - 1.335) < 0.01)
    check('18a membres protégés avant les dégâts', #spared >= 1)
    sim[2].depth = 0.36
    check('18a toujours plantée contre le mur', run(2, 200.02, 200.5) and stops == 1 and logged('penetration_stop'))
    for _, r in ipairs(rail) do assert(r.max <= 0.37, 'butée dépassée') end
    -- Décor qui s'éloigne : la butée remonte sans bond
    local before = rail[#rail].max
    floorY = nil
    run(2, 200.52, 200.60)
    check('18a la butée recule progressivement', rail[#rail].max > before and rail[#rail].max < before + 0.12)
    run(2, 200.62, 201.8)
    check('18a puis la lame retrouve sa garde', rail[#rail].max > 0.70)
    check('18a plaie de sortie dans le dos, une seule fois', (function()
        local n, m = 0, nil
        for _, w in ipairs(marks) do if w.face == 'exit' then n, m = n + 1, w end end
        return n == 1 and m.out.y > 0.99 and m.pt.y > 1.6 and m.pt.y < 1.75
    end)())
    -- Torsion
    local n = #strikes
    twist = math.rad(50); run(2, 201.82, 201.9)
    check('18a 50 degrés ne déchirent rien', #strikes == n)
    twist = math.rad(-70); run(2, 201.92, 202.6)
    check('18a 70 degrés déchirent une fois', #strikes == n + 1 and strikes[#strikes].scale == 0.9 and logged('penetration_twist'))
    twist = 0; run(2, 202.62, 202.7); twist = math.rad(70); run(2, 202.72, 202.8)
    check('18a la torsion se réarme', #strikes == n + 2)
    twist = 0; run(2, 202.82, 202.9); twist = math.rad(70); run(2, 203.6, 203.7)
    check('18a deux torsions blessantes au plus', #strikes == n + 2)
    twist = 0
    -- Arrachage volontaire
    sim[2].w = -4
    p18:tick(pl, 2, weapon, {x = 0.3, y = 0.7, z = 1.25}, 203.72)
    check('18a arrachage : motif et dégâts majorés', logged('reason=rip') and strikes[#strikes].heavy and strikes[#strikes].scale == 1.5)
    check('18a pas de taille juste après le retrait', p18:justReleased(2, 203.9) and not p18:justReleased(2, 204.5)
        and muted[#muted].s == 0.20 and muted[#muted].side == 2 and spared[#spared] == Pen.SPARE_AFTER)

    -- Armure
    sim[2] = {depth = 0.185, w = 1, slip = 0.4}
    armor = 2
    check('18a châssis plus dur que la chair', plant(makeNpc(), 'bot', 2, 210) and rail[#rail].hard > 1.3 and sparks == 1)
    run(2, 210.02, 210.6)
    check('18a étincelles pendant le glissement', sparks >= 3)
    p18:releaseAll(pl, 'test', 210.7); armor = 0

    -- Lame chaude
    sim[2] = {depth = 0.185, w = 1}
    heatNow = 0.9
    check('18a plantage à chaud', plant(makeNpc(), 'hot', 2, 220))
    run(2, 220.02, 220.3)
    check('18a pas de fumée avant 0,4 s', #smokes == 0)
    run(2, 220.32, 222.9)
    check('18a fumée à la plaie et essais d inflammation', #smokes > 10 and math.abs(smokes[1].y - 1.335) < 0.01 and burns >= 2 and burns <= 4)
    p18:releaseAll(pl, 'test', 223); heatNow = 0
    check('18a fumée coupée au retrait', smokes.stopped == true)

    -- Deux mains
    support, taps = true, {}
    check('18a deux mains', plant(makeNpc(), 'two', 2, 230))
    check('18a le choc passe dans les deux mains', taps[1].hand == 1 and taps[2].hand == 0 and taps[2].amp < taps[1].amp)
    p18:releaseAll(pl, 'test', 231); support = false

    -- Lames Mantis : même rail, estoc plus franc, deux lames dans le même corps
    local mL = {base = {x = 0, y = 0.9, z = 1.25}, tip = {x = 0, y = 1.52, z = 1.25}, mantis = true}
    check('18a Mantis : poussée lente refusée', not Pen.isKatanaThrust(mL, {x=0,y=.012,z=0}, {x=0,y=.014,z=0}, .02, .85, false))
    check('18a Mantis : estoc franc accepté', (Pen.isKatanaThrust(mL, {x=0,y=.03,z=0}, {x=0,y=.032,z=0}, .02, .85, false)))
    check('18a Mantis : taille refusée', not Pen.isKatanaThrust(mL, {x=.05,y=.02,z=0}, {x=.06,y=.02,z=0}, .02, .85, false))
    local both = makeNpc()
    sim = {{depth = 0.185, w = 1}, {depth = 0.185, w = 1}}
    check('18a double empalement', plant(both, 'both', 1, 240, mL, 'mantis') and plant(both, 'both', 2, 240.1, mL, 'mantis')
        and p18:isActive(1) and p18:isActive(2) and strikes[#strikes].wep == 'mantis')
    mortalNow = true
    run(1, 240.12, 240.4, "mantis"); run(2, 240.12, 240.4, "mantis")
    sim[1].w = 0
    p18:tick(pl, 1, 'mantis', {x = 0, y = 0.5, z = 1.25}, 240.5)
    check('18a première lame retirée : le corps tient sur la seconde', #killed == 0 and p18:isActive(2))
    sim[2].w = 0
    p18:tick(pl, 2, 'mantis', {x = 0, y = 0.5, z = 1.25}, 240.6)
    check('18a dernière lame retirée : il meurt une fois', #killed == 1)

    -- 19a : ce que le plantage transmet au corps
    mortalNow, killed = false, {}
    local asked, freed = {}, {}
    p18.deps.lean = {
        tick = function(_, side, s, t) asked[#asked + 1] = {side = side, zone = s.zone, guard = s.guard, dead = s.dead, entry = s.entry, axis = s.axis, t = t} end,
        stop = function(_, side, reason) freed[#freed + 1] = reason end,
    }
    sim = {{depth = 0.185, w = 1}, {depth = 0.185, w = 1}}
    floorY = 1.70
    check('19a plantage dos au mur', plant(makeNpc(), 'lean', 2, 260) and run(2, 260.02, 260.2))
    check('19a le mur arrête la pointe, la garde ne pousse pas', #asked >= 8 and asked[#asked].guard == nil and asked[#asked].zone == 'Chest')
    floorY = nil
    run(2, 260.22, 262)
    check('19a voie libre : la garde peut pousser', asked[#asked].guard and asked[#asked].guard > 0.5 and asked[#asked].axis.y > 0.9)
    sim[2].w = 0
    p18:tick(pl, 2, weapon, nil, 262.1)
    check('19a le retrait rend le corps à son animation', freed[#freed] == 'extracted')
    sim[2].w = 1
    p18.deps.lean.tick = function() error('lean failure') end
    check('19a une erreur du corps ne retire pas la lame', plant(makeNpc(), 'lean2', 2, 270) and run(2, 270.02, 270.4) and logged('body_lean_error'))
    p18:releaseAll(pl, 'test', 271)

    -- 19c : réactions du jeu, jamais mortelles, et conditions du soulèvement
    local reactions, last = {}, {}
    local motion = {push = {x = 0.10, y = 0, z = 0}, amount = 0.10, left = 0.02, lift = 0, offset = 0}
    p18.deps.react = function(_, kind, push) reactions[#reactions + 1] = {kind = kind, push = push}; return true end
    p18.deps.lean = {motion = {}, stop = function(l, side) l.motion[side] = nil end,
        tick = function(l, side, s) l.motion[side] = motion; last[side] = {walk = s.walk, held = s.held, lift = s.lift} end}
    local function out(key, t, code)
        sim[2].w = 1
        assert(plant(makeNpc(), key, 2, t) and run(2, t + .02, t + .3))
        sim[2].w = code
        p18:tick(pl, 2, weapon, nil, t + .32)
    end
    local dead = #killed
    out('calm', 280, 0)
    check('19c une lame retirée normalement ne fait pas trébucher', #reactions == 0)
    check('19c l ennemi tenu peut marcher, une lame seule ne le soulève pas', last[2].walk == true and last[2].held == true and last[2].lift == false)
    out('rip', 282, -4)
    check('19c arracher une lame peu enfoncée fait trébucher dans le sens du geste', #reactions == 1
        and reactions[1].kind == 'stagger' and reactions[1].push.x == 0.10)
    motion.left = 0.30
    out('far', 284, -1)
    check('19c une main partie bien plus loin que le corps le fait tomber', #reactions == 2 and reactions[2].kind == 'fall')
    check('19c il survit à sa chute', #killed == dead and logged('katana_penetration_reaction kind=fall'))
    motion.lift = 0.30
    out('air', 286, -4)
    check('19c un ennemi en l air retombe sans double réaction', #reactions == 2)
    motion.lift = 0; mortalNow = true
    out('mortal', 288, -4)
    check('19c blessé à mort, il meurt au lieu de trébucher', #reactions == 2 and #killed == dead + 1)
    mortalNow = false
    support = true
    sim[2].w = 1
    check('19c katana à deux mains', plant(makeNpc(), 'lift', 2, 292) and run(2, 292.02, 292.2) and last[2].lift == true)
    support = false
    run(2, 292.22, 292.3)
    check('19c une main lâchée, le corps redescend', last[2].lift == false)
    p18:releaseAll(pl, 'test', 293)
    local pair = makeNpc()
    sim = {{depth = 0.185, w = 1}, {depth = 0.185, w = 1}}
    check('19c deux Mantis dans le même ventre', plant(pair, 'pair', 1, 294, mL, 'mantis') and plant(pair, 'pair', 2, 294.1, mL, 'mantis')
        and run(1, 294.12, 294.2, 'mantis') and last[1].lift == true)
    p18:release(pl, 2, 'extracted', 294.3)
    run(1, 294.32, 294.4, 'mantis')
    check('19c une seule ne le soulève plus', last[1].lift == false)
    p18:releaseAll(pl, 'test', 295)

    -- 20 : katana laissé dans un corps
    sim = {{depth = 0.185, w = 1}, {depth = 0.185, w = 1}}
    reactions, motion.lift, motion.left = {}, 0, 0.02
    local function inBody(key, t)
        local npc = makeNpc()
        assert(plant(npc, key, 2, t) and run(2, t + .02, t + .3))
        return npc
    end
    check('20 rien à laisser sans lame plantée', p18:canLeave(2) == nil)
    inBody('alive', 300)
    local stuck = p18:canLeave(2)
    check('20 elle peut rester dans le buste', stuck and stuck.bone == 'Chest' and stuck.axis.y > .9 and stuck.depth > .15 and stuck.pinned == false)
    dead, strikes = #killed, {}
    check('20 laissée : l ennemi non mortel survit', p18:leave(pl, 2, stuck, 300.4) and not p18:isActive(2) and #killed == dead and #strikes == 0
        and logged('reason=left') and p18:watchLeft(pl, 300.5) == nil)
    check('20 reprise : il saigne, il est blessé et il recule', p18:withdrawLeft(pl, 'extracted', 302) and #strikes == 1 and strikes[1].heavy
        and #killed == dead and reactions[#reactions].kind == 'stagger' and reactions[#reactions].push.y < -.9)
    check('20 une seule fois', not p18:withdrawLeft(pl, 'extracted', 303))
    inBody('mortal2', 304)
    mortalNow = true; run(2, 304.32, 304.4)
    check('20 blessé à mort, il meurt lame dedans', p18:leave(pl, 2, p18:canLeave(2), 304.5) and #killed == dead + 1)
    mortalNow = false
    p18:withdrawLeft(pl, 'abandoned', 305)

    -- Cloué au mur
    floorY = 1.70
    sim[2].depth = 0.36
    local onWall = inBody('wall', 310)
    stuck = p18:canLeave(2)
    check('20 pointe dans le mur : cloué', stuck.pinned == true)
    check('26 sans matière connue, la pointe reste à la surface', stuck.sink == 0)
    -- 26 : la pointe entre dans le mur de ce que sa matière permet.
    local stabs = {}
    p18.deps.bite = function(hit) return hit.material == 'wood' and .11 or .05 end
    p18.deps.stab = function(_, hit, axis, side) stabs[#stabs + 1] = {hit = hit, axis = axis, side = side} end
    run(2, 310.42, 310.6)
    check('26 la butée recule dans le mur', math.abs(rail[#rail].max - (0.365 - Pen.STOP_SKIN + .05)) < 0.012)
    check('26 effleurer le mur n y laisse rien', #stabs == 0)
    stuck = p18:canLeave(2)
    check('26 lâchée au contact, elle finira sa course', stuck.pinned and math.abs(stuck.sink - (0.365 - Pen.STOP_SKIN + .05 - stuck.depth)) < .004)
    sim[2].depth = 0.40
    run(2, 310.62, 310.9)
    check('26 poussée, elle mord le mur une seule fois', #stabs == 1 and stabs[1].side == 2 and stabs[1].axis.y > .9
        and stabs[1].hit.point.y == floorY and logged('event=katana_wall_bite'))
    check('26 toujours clouable', p18:canLeave(2).pinned and p18:canLeave(2).sink < .02)
    sim[2].depth = 0.33
    run(2, 310.92, 311.3)
    stuck = p18:canLeave(2)
    local leaned = {}
    p18.deps.lean.tick = function(_, side, s) leaned.fixed, leaned.side = s.fixed, side end
    dead = #killed
    p18:leave(pl, 2, stuck, 310.4)
    check('26 clouée, la marque est dans le mur', #stabs == 2)
    p18.deps.bite, p18.deps.stab = nil, nil
    check('20 le corps reste en place', p18:watchLeft(pl, 310.5) == nil and leaned.fixed == true and leaned.side == 2 and logged('katana_wall_pin'))
    check('20 vivant, il finit par se dégager', p18:watchLeft(pl, 310.5 + Pen.MAX_LIVING_PIN) == 'loose' and #killed == dead)
    p18:withdrawLeft(pl, 'abandoned', 320)
    sim[2].depth = 0.36
    inBody('wall2', 330)
    mortalNow = true
    p18:leave(pl, 2, p18:canLeave(2), 330.4)
    check('20 blessé à mort, il reste au mur', p18:watchLeft(pl, 330.5) == nil and p18:watchLeft(pl, 380) == nil and #killed == dead)
    check('20 et meurt quand la lame sort', p18:withdrawLeft(pl, 'extracted', 381) and #killed == dead + 1)
    mortalNow = false
    local corpse = inBody('wall3', 390)
    p18:leave(pl, 2, p18:canLeave(2), 390.4)
    corpse.IsDead = function() return true end
    check('20 tué au mur par autre chose : le corps tombe, la lame reste', p18:watchLeft(pl, 390.5) == 'gone')
    strikes = {}
    check('20 la reprendre ne blesse plus personne', p18:withdrawLeft(pl, 'extracted', 391) and #strikes == 0 and #killed == dead + 1)
    floorY = nil
    -- 28 : la main nue pousse la lame laissée dans le corps
    floorY = nil
    sim[2].depth = 0.20
    local shoves = {}
    p18.deps.shove = function(npc, at, push) shoves[#shoves + 1] = {npc = npc, at = at, push = push} end
    local function push(t, depth, e)
        e = e or {}
        e.depth, e.sunk, e.moved = depth, e.sunk or 0, e.moved or 0
        e.axis, e.entry, e.side = e.axis or {x = 0, y = 1, z = 0}, e.entry or {x = 0, y = 1.4, z = 1.2}, 1
        return p18:pushLeft(pl, e, t)
    end
    check('28 sans lame laissée, rien', push(390.5, .3, {sunk = .1}) == nil)
    inBody('pushed', 391.5)
    stuck = p18:canLeave(2)
    p18:leave(pl, 2, stuck, 391.9)
    strikes, reactions = {}, {}
    push(392.5, stuck.depth + .02, {sunk = .02})
    check('28 un appui léger ne blesse pas', #strikes == 0 and #reactions == 0)
    push(392.6, stuck.depth + .09, {sunk = .07})
    check('28 enfoncer la lame blesse et fait reculer', #strikes == 1 and strikes[1].heavy == false and #reactions == 1
        and reactions[1].kind == 'stagger' and reactions[1].push.y > .9)
    push(392.62, stuck.depth + .18, {sunk = .09})
    check('28 pas deux blessures dans le même geste', #strikes == 1)
    check('28 le retrait connaît la nouvelle profondeur', math.abs(p18.left.peakDepth - (stuck.depth + .18)) < .03)
    strikes = {}
    push(394.5, stuck.depth + .18, {moved = math.rad(12), axis = {x = 0, y = .98, z = .2}})
    check('28 la faire bouger saigne sans blesser', #strikes == 0)
    push(394.7, stuck.depth + .18, {moved = math.rad(14), axis = {x = 0, y = .95, z = .31}})
    check('28 la faire tourner franchement déchire la plaie', #strikes == 1 and p18.left.lastAxis.z > .3)
    check('28 un vivant ne reçoit pas de poussée de corps mou', #shoves == 0)
    dead, strikes = #killed, {}
    p18:withdrawLeft(pl, 'extracted', 395.5)
    check('28 il survit à tout cela', #killed == dead and #strikes == 1)

    sim[2].depth = 0.20
    local body = makeNpc(); body.IsDead = function() return true end
    assert(plant(body, 'pushedDead', 2, 397.5, nil, nil, true) and run(2, 397.52, 397.8))
    p18:leave(pl, 2, p18:canLeave(2), 397.9)
    strikes, reactions = {}, {}
    push(398.5, .5, {sunk = .2, limit = true, strain = {x = 0, y = 0, z = -.05}, at = {x = 0, y = 1.2, z = 1.1}})
    check('28 un mort ne souffre plus, mais la poussée le déplace', #strikes == 0 and #reactions == 0 and #shoves == 1
        and shoves[1].npc == body and shoves[1].push.z < 0 and shoves[1].at.y == 1.2)
    push(398.52, .5, {limit = true, strain = {x = 0, y = 0, z = -.05}, at = {x = 0, y = 1.2, z = 1.1}})
    check('28 sans l inonder d impulsions', #shoves == 1)
    p18:withdrawLeft(pl, 'extracted', 399.5)
    floorY = 1.70

    sim[2].depth = 0.05
    inBody('shallow', 400)
    check('20 une pointe à peine entrée ne reste pas', p18:canLeave(2) == nil)
    p18:releaseAll(pl, 'test', 401)

    -- 21 : cadavre cloué au décor
    local N = Pen.NAIL
    local function deadBody(key, t, zones)
        local npc = makeNpc()
        npc.IsDead = function() return true end
        assert(plant(npc, key, 2, t, nil, nil, true) and run(2, t + .02, t + .3))
        return npc
    end
    floorY = 1.70
    sim[2].depth = 0.36
    deadBody('old', 410)
    check('21 sans la DLL, le cadavre garde la lame comme avant', p18:canLeave(2).pinned == false)
    p18:releaseAll(pl, 'test', 411)

    local asked, state, proxy, woken, slid = {}, N.SEEKING, 0, {}, 0
    p18.deps.nail = function(mode, point, axis, bone)
        if mode ~= 2 then asked[#asked + 1] = {mode = mode, point = point, axis = axis, bone = bone} end
        return state, proxy, 0, slid
    end
    p18.deps.wake = function(npc, p) woken[#woken + 1] = {npc = npc, proxy = p} end
    local hung = deadBody('corpse', 420)
    stuck = p18:canLeave(2)
    check('21 cadavre plaqué au mur : la lame peut le clouer', stuck.dead and stuck.pinned == true)
    dead, strikes = #killed, {}
    check('21 le clou est demandé au milieu du corps', p18:leave(pl, 2, stuck, 420.4) and #asked == 1 and asked[1].mode == 1
        and asked[1].axis.y > .9 and asked[1].point.y > 1.35 and asked[1].point.y < 1.70 and asked[1].bone ~= nil)
    -- Glissière : la garde d'un côté, le mur de l'autre.
    local on = p18.left
    local guardRoom, wallRoom = asked[1].axis.w, asked[1].bone.w
    check('29 il peut coulisser jusqu à la garde', guardRoom and math.abs(guardRoom - (on.maxDepth - .36)) < .03 and guardRoom > .05)
    check('29 et jusqu au mur', wallRoom and math.abs(wallRoom - math.max(0, on.stop - on.exitDepth)) < 1e-6 and wallRoom < .30)
    check('21 le temps de le trouver, rien ne bouge', p18:watchLeft(pl, 420.5) == nil)
    state, proxy = N.HELD, 777
    check('21 puis il tient', p18:watchLeft(pl, 420.6) == nil and logged('event=katana_nail_held proxy=777') and p18:watchLeft(pl, 500) == nil)
    check('21 retirer la lame le fait tomber, sans blesser un mort', p18:withdrawLeft(pl, 'extracted', 500.1) and #asked == 2 and asked[2].mode == 0
        and #killed == dead and #strikes == 0)
    check('21 endormi au mur, il est réveillé pour tomber', #woken == 1 and woken[1].npc == hung and woken[1].proxy == 777)
    sim[2].depth, state, proxy = 0.36, N.HELD, 5
    deadBody('short', 510)
    p18:leave(pl, 2, p18:canLeave(2), 510.4); p18:watchLeft(pl, 510.5)
    p18:withdrawLeft(pl, 'extracted', 511)
    check('21 encore mou, pas besoin de le réveiller', #woken == 1 and asked[#asked].mode == 0)

    -- Il glisse vers la garde : la lame est alors plus profonde dans son corps, il faut tirer d'autant plus.
    deadBody('slides', 512)
    stuck = p18:canLeave(2)
    local before = stuck.depth
    p18:leave(pl, 2, stuck, 512.4); p18:watchLeft(pl, 512.5)
    slid = -.12; p18:watchLeft(pl, 512.6)
    check('29 le corps qui glisse vers la garde enfonce la lame', math.abs(stuck.depth - before - .12) < 1e-6 and logged('event=katana_nail_slide cm=-12'))
    p18:watchLeft(pl, 512.7)
    check('29 sans compter deux fois le même trajet', math.abs(stuck.depth - before - .12) < 1e-6)
    stuck.depth = stuck.depth + .02
    slid = -.02; p18:watchLeft(pl, 512.8)
    check('29 et il peut revenir vers le mur', math.abs(stuck.depth - before - .04) < 1e-6)
    p18:withdrawLeft(pl, 'extracted', 513)
    slid = 0

    state = N.MISSING
    deadBody('stiff', 520)
    p18:leave(pl, 2, p18:canLeave(2), 520.4)
    check('21 aucun corps mou : la lame reste dans le cadavre', p18:watchLeft(pl, 521) == 'slipped' and p18:watchLeft(pl, 521.1) == nil)
    p18:withdrawLeft(pl, 'abandoned', 522)
    state = -1
    deadBody('off', 530)
    p18:leave(pl, 2, p18:canLeave(2), 530.4)
    check('21 physique coupée : pareil', p18:watchLeft(pl, 530.5) == 'slipped')
    p18:withdrawLeft(pl, 'abandoned', 531)
    state = N.HELD
    deadBody('pulled', 540)
    p18:leave(pl, 2, p18:canLeave(2), 540.4); p18:watchLeft(pl, 540.5)
    state = N.TORN
    check('21 arraché du mur : la lame y reste seule', p18:watchLeft(pl, 541) == 'gone' and asked[#asked].mode == 0 and p18:watchLeft(pl, 541.1) == nil)
    strikes = {}
    p18:withdrawLeft(pl, 'extracted', 542)
    state = N.HELD
    local slept = deadBody('asleep', 550)
    p18:leave(pl, 2, p18:canLeave(2), 550.4); p18:watchLeft(pl, 550.5)
    state = N.LOST
    check('21 retiré de la physique, il reste où il pend', p18:watchLeft(pl, 555) == nil)
    slept.setPos({x = 0, y = 1.5, z = -.9})
    check('21 tombé entre-temps : la lame reste seule au mur', p18:watchLeft(pl, 556) == 'gone')
    p18:withdrawLeft(pl, 'extracted', 557)

    -- Un vivant cloué qui meurt pend à la lame au lieu de tomber.
    state = N.HELD
    local shot = inBody('shot', 560)
    p18:leave(pl, 2, p18:canLeave(2), 560.4)
    local nails = #asked
    check('21 vivant, il n est pas cloué comme un corps mou', p18:watchLeft(pl, 560.5) == nil and #asked == nails)
    shot.IsDead = function() return true end
    check('21 tué au mur, il y pend', p18:watchLeft(pl, 561) == nil and #asked == nails + 1 and asked[#asked].mode == 4
        and p18:watchLeft(pl, 561.1) == nil and #killed == dead)
    p18:withdrawLeft(pl, 'extracted', 570)
    inBody('dying', 580)
    mortalNow = true
    p18:leave(pl, 2, p18:canLeave(2), 580.4)
    check('21 blessé à mort, il agonise un instant', p18:watchLeft(pl, 580.5) == nil and #killed == dead)
    check('21 puis meurt et pend', p18:watchLeft(pl, 580.5 + Pen.MORTAL_HANG) == nil and #killed == dead + 1 and asked[#asked].mode == 4)
    mortalNow = false
    check('21 la lame sortie ne le tue pas deux fois', p18:withdrawLeft(pl, 'extracted', 590) and #killed == dead + 1 and asked[#asked].mode == 0)

    -- 23b : à la mort, le jeu repose d'un coup le corps au sol. Le clou reçoit l'os d'avant et celui de maintenant.
    local limp = 0
    p18.deps.limp = function() limp = limp + 1 end
    state, proxy = N.SEEKING, 0
    local dropped = inBody('dropped', 600)
    p18:leave(pl, 2, p18:canLeave(2), 600.4)
    p18:watchLeft(pl, 600.5)
    local before = Pen.readBone(dropped, p18.left.bone)
    dropped.IsDead = function() return true end
    dropped.setPos({x = .7, y = .9, z = -1.1})
    p18:watchLeft(pl, 600.52)
    local nailAt = asked[#asked]
    check('23b le clou vise la dernière pose vivante', nailAt.mode == 4 and math.abs(nailAt.bone.z - before.z) < 1e-6)
    p18:watchLeft(pl, 600.54)
    local back = asked[#asked]
    local lying = Pen.readBone(dropped, p18.left.bone)
    check('23b le corps tombé est rappelé à la lame', back.mode == 3 and math.abs(back.point.z - lying.z) < 1e-6
        and math.abs(back.bone.z - before.z) < 1e-6 and math.abs(back.point.z - back.bone.z) > .5)
    check('23b sans rotation, aucun tour n est demandé', math.abs(back.axis.x) + math.abs(back.axis.y) + math.abs(back.axis.z) < 1e-6)
    check('23b le corps est rendu mou, sans insister à chaque image', limp == 1)
    p18:watchLeft(pl, 600.70)
    check('23b puis redemandé si le jeu tarde', limp == 2)
    state, proxy = N.HELD, 9
    check('23b une fois tenu, plus aucun rappel', p18:watchLeft(pl, 600.8) == nil and p18:watchLeft(pl, 601) == nil
        and limp == 2 and logged('event=katana_nail_held proxy=9'))
    p18:withdrawLeft(pl, 'extracted', 602)
    state = N.SEEKING
    nails = #asked
    deadBody('already', 610)
    p18:leave(pl, 2, p18:canLeave(2), 610.4); p18:watchLeft(pl, 610.5)
    check('23b un cadavre déjà mou est cloué où il est', #asked == nails + 1 and limp == 2)
    p18:withdrawLeft(pl, 'abandoned', 611)
    -- Blessé à mort : mou et cloué d'abord, mort ensuite.
    local function dying(key, t)
        local npc = inBody(key, t)
        mortalNow = true
        p18:leave(pl, 2, p18:canLeave(2), t + .4)
        p18:watchLeft(pl, t + .5)
        dead = #killed
        p18:watchLeft(pl, t + .5 + Pen.MORTAL_HANG)
        mortalNow = false
        return npc, t + .5 + Pen.MORTAL_HANG
    end
    state, proxy = N.SEEKING, 0
    local _, t0 = dying('order', 620)
    check('23b le clou est demandé avant la mort', asked[#asked].mode == 4 and #killed == dead)
    p18:watchLeft(pl, t0 + .03)
    check('23b rendu mou, pas encore tué', #killed == dead and limp == 3)
    state, proxy = N.HELD, 11
    p18:watchLeft(pl, t0 + .06)
    check('23b une fois tenu par la lame, il meurt', #killed == dead + 1)
    p18:watchLeft(pl, t0 + 5)
    p18:withdrawLeft(pl, 'extracted', t0 + 6)
    check('23b et une seule fois', #killed == dead + 1)
    state = N.SEEKING
    _, t0 = dying('slow', 640)
    p18:watchLeft(pl, t0 + Pen.KILL_AFTER + .01)
    check('23b corps introuvable : il meurt quand même', #killed == dead + 1)
    p18:withdrawLeft(pl, 'abandoned', 650)
    state = N.SEEKING
    _, t0 = dying('pulled out', 660)
    p18:withdrawLeft(pl, 'extracted', t0 + .05)
    check('23b lame reprise entre-temps : il meurt quand même, une fois', #killed == dead + 1)
    state = -1
    _, t0 = dying('no physics', 680)
    check('23b sans la DLL : tué tout de suite', #killed == dead + 1)
    p18:withdrawLeft(pl, 'abandoned', 690)

    -- Entre le coup et la mort, il a reculé contre le mur : le clou suit son torse, pas l'endroit du coup.
    state, proxy = N.SEEKING, 0
    local function pushed(key, t, by)
        local npc = inBody(key, t)
        p18:leave(pl, 2, p18:canLeave(2), t + .4)
        npc.setPos({x = 0, y = 1.5 + by, z = 0})
        p18:watchLeft(pl, t + .5)
        npc.IsDead = function() return true end
        p18:watchLeft(pl, t + .52)
        local got, chest = asked[#asked], Pen.readBone(npc, 'Chest')
        p18:withdrawLeft(pl, 'abandoned', t + 2)
        return got, chest
    end
    local got, chest = pushed('pushed', 700, -.12)
    check('23b le clou est au milieu du torse, là où il était vivant', got.mode == 4 and got.point.w == Pen.NAIL_LIFT.Chest
        and math.abs(got.point.y - (chest.y - Pen.NAIL_FRONT)) < .02)
    got, chest = pushed('into the wall', 705, .12)
    check('23b sans jamais entrer dans le mur', got.mode == 4 and got.point.y <= 1.70 - Pen.NAIL_ROOM + .02 and got.point.y < chest.y - Pen.NAIL_FRONT)

    -- Un coup trop fort peut l'assommer sans le tuer : le jeu le relève, la lame le garde mou.
    state, proxy = N.HELD, 21
    local out = false
    local function knocked(key, t)
        local npc = deadBody(key, t)
        npc.IsDead = function() return false end
        npc.IsIncapacitated = function() return out end
        p18:leave(pl, 2, p18:canLeave(2), t + .4)
        return npc
    end
    knocked('ko', 710)
    limp, nails = 0, #asked
    p18:watchLeft(pl, 710.5); p18:watchLeft(pl, 710.6)
    check('23b assommé : il reste mou à la lame, sans insister à chaque image', limp == 1)
    p18:watchLeft(pl, 710.5 + Pen.KO_LIMP + .01)
    check('23b assommé : rappelé avant que le jeu ne le relève', limp == 2 and #asked == nails)
    state = N.LOST
    dead = #killed
    p18.deps.nail = function(mode, point, axis, bone)
        if mode ~= 2 then
            asked[#asked + 1] = {mode = mode, point = point, axis = axis, bone = bone}
            state = N.SEEKING
        end
        return state, proxy, 0, 0
    end
    local first = asked[#asked]
    p18.left.slid = -.10
    check('23b le jeu l a relevé quand même : recloué au même endroit', p18:watchLeft(pl, 711.5) == nil and #asked == nails + 1
        and asked[#asked].mode == 1 and limp == 3 and #killed == dead)
    local again = asked[#asked]
    check('29 recloué là où il avait glissé', math.abs(again.point.y - first.point.y + .10) < 1e-3 and again.point.w == first.point.w
        and math.abs(again.axis.w - first.axis.w + .10) < 1e-6 and math.abs(again.bone.w - first.bone.w - .10) < 1e-6)
    state, out = N.HELD, true
    limp = 0
    p18:watchLeft(pl, 713)
    check('23b vaincu pour de bon : plus besoin d insister', limp == 0)
    out = false
    p18:watchLeft(pl, 710.4 + Pen.KO_HANG + .1)
    check('23b au bout de quelques secondes, il n est plus retenu mou', limp == 0)
    p18:withdrawLeft(pl, 'abandoned', 725)
    p18.deps.limp = nil
    floorY = nil
end

-- 27. Lame plantée dans le décor, sans corps : le même module répond pour elle.
do
    local on, deep, shifts = false, .05, 0
    local solid = dofile((arg and arg[1] or 'red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis') .. '/surface_stab.lua')
    local pulses, mutes27, table27 = 0, {}, true
    local p27 = Pen.new({
        solid = solid,
        penetrationRail = function(_, side, shift, axis, params)
            if shift.w < -5 then on = false return true end
            check('27 rail relatif de la bonne main', side == 1 and params.z == 1)
            on, shifts = true, shifts + 1
            return true
        end,
        penetrationState = function() return {x = deep, y = 0, z = 0, w = on and 1 or 0} end,
        hapticPulse = function() pulses = pulses + 1 end,
        muteKatana = function(_, secs, side) mutes27[#mutes27 + 1] = {secs, side} end,
        surface = function(a, b)
            if table27 and a.y <= 1 and b.y >= 1 then return {point = {x = a.x, y = 1, z = a.z}, normal = {x = 0, y = -1, z = 0}, material = 'wood'} end
        end,
        bite = function() return .11 end,
        stab = function() return 'wood' end,
    })
    local pl, arm = {GetWorldPosition = function() return {x = 0, y = 0, z = 0} end}, {}
    local function blade(y)
        return {katana = true, wrist = {x = 0, y = y - .92, z = 1.2}, base = {x = 0, y = y - .89, z = 1.2}, tip = {x = 0, y = y, z = 1.2}}
    end
    local t27 = 900
    local function thrust()
        local began = false
        for i = 0, 8 do
            t27 = t27 + 1 / 72
            local y = math.min(1, .86 + i * .025)
            local b = blade(y)
            local hand = {x = 0, y = .86 + i * .025 - .92, z = 1.2}
            p27:recordMotion(2, b, hand, {x = 0, y = 0, z = 0}, t27)
            began = began or p27:scanSolid(pl, 2, arm, b, hand, t27)
        end
        return began
    end
    check('27 un estoc dans une table y plante la lame', thrust() and p27:isActive(2) and p27:isActive() and shifts >= 2)
    check('27 aucun ennemi n est concerné', not p27:yieldsNpc('x', 2) and not p27:yieldsNpc(nil))
    check('27 elle tient d une image à l autre', p27:tick(pl, 2, arm, nil, t27 + .01, blade(1.05)) == true)
    check('27 le port se tait sur cette main', mutes27[#mutes27][2] == 2 and mutes27[#mutes27][1] > 0)
    local stuck = p27:canLeave(2)
    check('27 elle peut y rester', stuck and stuck.solid and stuck.pinned)
    check('27 lâchée', p27:leave(pl, 2, stuck, t27 + .02) and not p27:isActive() and not on)
    p27:pushLeft(pl, {sunk = .1, moved = .5, depth = .1, axis = {x = 0, y = 1, z = 0}, entry = {x = 0, y = 1, z = 1.2}}, t27 + .1)
    check('27 la bousculer ne blesse personne', p27:watchLeft(pl, t27 + .5) == nil)
    table27 = false
    local word
    for i = 1, 20 do word = word or p27:watchLeft(pl, t27 + .5 + i * .2) end
    check('27 la table disparue, elle se libère', word == 'loose')
    check('27 reprise ou abandonnée, le suivi s arrête', p27:withdrawLeft(pl, 'abandoned', t27 + 6) and p27:watchLeft(pl, t27 + 6.1) == 'gone')
    table27, t27 = true, t27 + 10
    check('27 plantée à nouveau', thrust())
    p27:releaseAll(pl, 'menu', t27 + .1)
    check('27 tout relâcher libère aussi le décor', not p27:isActive() and not on)
    t27 = t27 + 10
    thrust()
    on = false
    check('27 retirée, la main est libre', p27:tick(pl, 2, arm, nil, t27 + .1, blade(.9)) == false and not p27:isActive(2))
    t27 = t27 + 10
    thrust()
    p27:release(pl, 2, 'stowed', t27 + .1)
    check('27 rangée, elle ne reste pas au mur', not p27:isActive(2) and not on)
end

print(('Katana penetration: %d checks passed'):format(count))
