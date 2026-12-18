-- Tests hors jeu du Lot 3 : parades physiques 3D Mantis (mêlée + renvoi de balles) et module parry.lua.
-- Usage : lua tests/mantis_lot3.lua red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis
local path = assert(arg[1])
local Parry = dofile(path .. '/parry.lua')
local count = 0
local function check(label, ok) assert(ok, label); count = count + 1 end

local function v(x, y, z, w) return {x = x, y = y, z = z, w = w or 0} end
local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-3) end

-- 1. Géométrie pure : normale de lame et segments 3D.
do
    -- Lame horizontale gauche->droite devant le joueur (fwd = +Y) : normale doit pointer vers +Y.
    local n = Parry.bladeNormal(v(-0.2, 0.4, 1.3), v(0.2, 0.4, 1.3), v(0, 1, 0))
    check('lame horizontale face au joueur : normale vers +Y', near(n.x, 0) and near(n.y, 1) and near(n.z, 0))

    -- Lame diagonale à 45° dans le plan XY : normale perpendiculaire à l'axe et orientée vers +Y.
    local nDiag = Parry.bladeNormal(v(0, 0, 1.3), v(0.3, 0.3, 1.3), v(0, 1, 0))
    local axisDot = nDiag.x * 0.7071 + nDiag.y * 0.7071
    check('lame diagonale 45° : normale orthogonale à la lame et orientée avant',
        math.abs(axisDot) < 1e-3 and nDiag.y > 0.6 and nDiag.x < -0.6)

    -- Distance segments croisés en X.
    local _, _, dCross = Parry.closestSegments(v(-0.2, 0.4, 1.1), v(0.2, 0.4, 1.5), v(0.2, 0.45, 1.1), v(-0.2, 0.45, 1.5))
    check('segments croisés en X espacés de 5 cm en Y', near(dCross, 0.05, 1e-3))
end

-- 2. Évaluation d'une lame : garde transversale vs lame baissée vs lame d'estoc.
do
    local head, playerPos, fwd = v(0, 0, 1.65), v(0, 0, 0), v(0, 1, 0)
    -- Garde transversale devant le torse (z = 1.30, y = 0.42).
    local bGuard = {base = v(-0.22, 0.42, 1.22), tip = v(0.18, 0.45, 1.40)}
    local evGuard = Parry.evaluateBlade(bGuard, nil, nil, 0.016, head, playerPos, fwd)
    check('lame levée transversale devant le torse = garde active', evGuard.open and evGuard.inFront and evGuard.guard)

    -- Lame pendante le long de la cuisse (z = 0.45) : jamais en garde !
    local bLow = {base = v(0.28, 0.10, 0.65), tip = v(0.30, 0.15, 0.25)}
    local evLow = Parry.evaluateBlade(bLow, nil, nil, 0.016, head, playerPos, fwd)
    check('lame pendante le long de la cuisse : refusée en garde', evLow.open and not evLow.guard and not evLow.inFront)

    -- Lame pointée tout droit devant en estoc (axe = +Y) : pas en garde statique, mais inFront = true.
    local bThrust = {base = v(0.15, 0.25, 1.30), tip = v(0.15, 0.72, 1.30)}
    local evThrust = Parry.evaluateBlade(bThrust, nil, nil, 0.016, head, playerPos, fwd)
    check('lame pointée droit devant : inFront mais pas garde statique', evThrust.inFront and not evThrust.guard)

    -- Mouvement vif d'interception compensé du déplacement du corps.
    local prev = {base = v(-0.22, 0.42, 1.22), tip = v(0.10, 0.45, 1.40)}
    local cur = {base = v(-0.22, 0.42, 1.22), tip = v(0.16, 0.45, 1.40)} -- 6 cm en 20 ms = 3.0 m/s
    local evFast = Parry.evaluateBlade(cur, prev, v(0, 0, 0), 0.02, head, playerPos, fwd)
    check('vitesse relative lame calculée correctement (3.0 m/s)', near(evFast.speed, 3.0, 0.05))
    -- Si le joueur court à la même vitesse (+0.06 m en X), vitesse relative = 0 !
    local curWalk = {base = v(-0.16, 0.42, 1.22), tip = v(0.16, 0.45, 1.40)}
    local evWalk = Parry.evaluateBlade(curWalk, prev, v(0.06, 0, 0), 0.02, head, playerPos, fwd)
    check('courir ne déclenche pas de fausse vitesse de parade (vitesse relative ~ 0)', evWalk.speed < 0.05)

    -- Garde croisée en X devant le buste.
    local bL = {base = v(-0.25, 0.40, 1.15), tip = v(0.15, 0.42, 1.50)}
    local bR = {base = v(0.25, 0.44, 1.15), tip = v(-0.15, 0.46, 1.50)}
    local evL = Parry.evaluateBlade(bL, nil, nil, 0.016, head, playerPos, fwd)
    local evR = Parry.evaluateBlade(bR, nil, nil, 0.016, head, playerPos, fwd)
    check('garde croisée en X détectée', Parry.detectCrossGuard(bL, bR, evL, evR))
    local parallel = {base = v(-0.25, 0.50, 1.15), tip = v(0.15, 0.52, 1.50)}
    local evParallel = Parry.evaluateBlade(parallel, nil, nil, 0.016, head, playerPos, fwd)
    check('deux lames parallèles proches ne donnent pas une garde croisée',
        not Parry.detectCrossGuard(bL, parallel, evL, evParallel))

    local bFarR = {base = v(0.65, 0.44, 1.15), tip = v(0.85, 0.46, 1.50)}
    local evFarR = Parry.evaluateBlade(bFarR, nil, nil, 0.016, head, playerPos, fwd)
    check('lames écartées : pas de garde croisée', not Parry.detectCrossGuard(bL, bFarR, evL, evFarR))
end

-- 3. Encodage exact des drapeaux bitmask pour parry_deflect.reds.
do
    local f = Parry.packFlags({
        enabled = true, bulletEnabled = true, requirePerk = false,
        leftOpen = true, rightOpen = true, leftGuard = true, rightGuard = false,
        leftParry = true, rightParry = false, crossGuard = false,
    })
    check('bitmask exact (1+2+8+16+32+128 = 187)', f == 187)
    local fAll = Parry.packFlags({
        enabled = true, bulletEnabled = true, requirePerk = true,
        leftOpen = true, rightOpen = true, leftGuard = true, rightGuard = true,
        leftParry = true, rightParry = true, crossGuard = true,
    })
    check('bitmask complet (1023)', fAll == 1023)
end

-- 4. Machine d'état complète : fenêtre d'entrée en parade, revers actif, pont Redscript, étincelles bornées et haptique latéralisé.
do
    local spawned, killed = {}, 0
    local haptics, holds, logs, guardCalls, clearCalls = {}, {}, {}, {}, 0
    local queuedEvents = {}

    Vector4 = {new = function(x, y, z, w) return {x = x, y = y, z = z, w = w or 0} end}
    FxResource = {new = function() return {} end}
    WorldTransform = {
        new = function() return {} end,
        SetPosition = function(t, p) t.pos = p end,
        SetOrientation = function(t, q) t.rot = q end,
    }
    Quaternion = {BuildFromDirectionVector = function(d) return d end}
    Game = {
        GetFxSystem = function()
            return {
                SpawnEffect = function(_, res, pose)
                    local inst = {
                        res = res, pose = pose, alive = true,
                        Kill = function(self) if self.alive then self.alive = false; killed = killed + 1 end end,
                    }
                    spawned[#spawned + 1] = inst
                    return inst
                end,
            }
        end,
    }

    local player = {
        GetWorldPosition = function() return v(0, 0, 0, 1) end,
        GetWorldForward = function() return v(0, 1, 0, 0) end,
        PCOMantisSetGuardState = function(_, flags, aimMode, lB, lT, lN, rB, rT, rN)
            guardCalls[#guardCalls + 1] = {flags = flags, aimMode = aimMode, lB = lB, lT = lT, lN = lN, rB = rB, rT = rT, rN = rN}
        end,
        PCOMantisClearGuardState = function() clearCalls = clearCalls + 1 end,
        PCOMantisParryEventCount = function() return math.floor(#queuedEvents / 2) end,
        PCOMantisPopParryEvents = function()
            local out = queuedEvents
            queuedEvents = {}
            return out
        end,
    }

    Parry.log = function(msg) logs[#logs + 1] = msg end
    local p = Parry.new({
        hapticPulse = function(handIdx, amp, ms) haptics[#haptics + 1] = {hand = handIdx, amp = amp, ms = ms} end,
        holdBlade = function(_, handIdx, mode, _, dir, dur) holds[#holds + 1] = {hand = handIdx, mode = mode, dir = dir, dur = dur} end,
    })
    check('Parry:init charge les ressources FX', p:init())

    local bLGuard = {base = v(-0.22, 0.42, 1.22), tip = v(0.18, 0.45, 1.40)}
    local bRLow = {base = v(0.30, 0.10, 0.55), tip = v(0.32, 0.15, 0.20)}

    -- t = 1.00 : entrée en garde sans geste transversal.
    local st1 = p:update({
        player = player, playerPos = v(0, 0, 0), headPos = v(0, 0, 1.65), headFwd = v(0, 1, 0),
        blades = {bLGuard, bRLow}, prevBlades = {bLGuard, bRLow}, deployed = {true, true},
        bodyDelta = v(0, 0, 0), dt = 0.016, now = 1.00,
        enabled = true, bulletEnabled = true, aimMode = 0, requirePerk = false,
    })
    check('la garde gauche immobile ne déclenche pas la parade active',
        st1.leftGuard and not st1.leftParry and not st1.rightGuard and not st1.rightParry)
    check('un seul signal léger indique la garde au bon bras',
        #haptics == 1 and haptics[1].hand == 0 and haptics[1].amp < .2)
    check('état publié vers Redscript', #guardCalls == 1 and guardCalls[1].aimMode == 0)

    -- t = 1.40 (> 1.00 + 0.35) : immobile en garde -> leftGuard=true, leftParry=false.
    local st2 = p:update({
        player = player, playerPos = v(0, 0, 0), headPos = v(0, 0, 1.65), headFwd = v(0, 1, 0),
        blades = {bLGuard, bRLow}, prevBlades = {bLGuard, bRLow}, deployed = {true, true},
        bodyDelta = v(0, 0, 0), dt = 0.016, now = 1.40,
        enabled = true, bulletEnabled = true, aimMode = 0, requirePerk = false,
    })
    check('après 0,40 s immobile en garde, la fenêtre parade retombe en garde simple',
        st2.leftGuard and not st2.leftParry)
    check('garder la pose ne répète pas le signal', #haptics == 1)

    -- t = 1.42 : revers vif de la lame gauche (2.5 m/s) -> réouvre leftParry !
    local bLSwing = {base = v(-0.22, 0.42, 1.22), tip = v(0.18, 0.45, 1.45)} -- +5 cm transversaux en 20 ms
    local st3 = p:update({
        player = player, playerPos = v(0, 0, 0), headPos = v(0, 0, 1.65), headFwd = v(0, 1, 0),
        blades = {bLSwing, bRLow}, prevBlades = {bLGuard, bRLow}, deployed = {true, true},
        bodyDelta = v(0, 0, 0), dt = 0.02, now = 1.42,
        enabled = true, bulletEnabled = true, aimMode = 1, requirePerk = true,
    })
    check('un revers vif depuis la garde réouvre la parade active', st3.leftParry)
    check('options aimMode et requirePerk propagées au pont Redscript',
        guardCalls[#guardCalls].aimMode == 1 and (guardCalls[#guardCalls].flags % 8 >= 4))

    local axialBefore = {base=v(.15, .12, 1.30), tip=v(.15, .52, 1.30)}
    local axialAfter = {base=v(.15, .18, 1.30), tip=v(.15, .58, 1.30)}
    local axial = p:update({
        player=player, playerPos=v(0, 0, 0), headPos=v(0, 0, 1.65), headFwd=v(0, 1, 0),
        blades={bLSwing, axialAfter}, prevBlades={bLGuard, axialBefore}, deployed={true, true},
        dt=.02, now=1.59, enabled=true,
    })
    check('un estoc vif ne pare pas et un revers continu ne renouvelle pas la fenêtre',
        not axial.rightParry and not axial.leftParry)

    -- Consommation d'un événement Redscript : parade parfaite mêlée bras gauche (kind=2, side=1 -> 21)
    -- + renvoi de balle bras droit (kind=5, side=2 -> 52) + garde croisée (kind=1, side=3 -> 13).
    local elemFx = {thermal = {effect = 'thermal_trail'}}
    haptics = {}
    queuedEvents = {
        v(0.05, 0.44, 1.35, 21), v(0, 1, 0, 1.0),
        v(0.20, 0.44, 1.30, 52), v(0.2, 0.9, 0.1, 0.9),
        v(0.00, 0.44, 1.32, 13), v(0, 1, 0, 0.7),
    }
    p:update({
        player = player, playerPos = v(0, 0, 0), headPos = v(0, 0, 1.65), headFwd = v(0, 1, 0),
        blades = {bLGuard, bRLow}, prevBlades = {bLGuard, bRLow}, deployed = {true, true},
        bodyDelta = v(0, 0, 0), dt = 0.016, now = 1.61,
        enabled = true, bulletEnabled = true, aimMode = 0, requirePerk = false,
        element = 'thermal', elemFx = elemFx,
    })
    -- 1 (L) + 1 (R) + 2 (Both) = 4 impulsions haptiques et 4 ImpactDrag !
    check('haptique latéralisé : gauche seul, droit seul, puis les deux sur garde croisée',
        #haptics == 4 and haptics[1].hand == 0 and haptics[2].hand == 1
        and haptics[3].hand == 0 and haptics[4].hand == 1)
    check('ImpactDrag ciblé sur le(s) bon(s) bras',
        #holds == 4 and holds[1].hand == 0 and holds[1].mode == 2 and near(holds[1].dur, 0.085)
        and holds[2].hand == 1 and near(holds[2].dur, 0.045)
        and holds[3].hand == 0 and holds[4].hand == 1)
    check('pool d\'étincelles borné à MAX_SPARKS (anciennes instances killées)',
        #p.sparks <= Parry.MAX_SPARKS and killed >= 1)
    check('journalisation structurée des 3 événements', #logs == 3 and logs[1]:find('kind=melee_parry side=left', 1, true) ~= nil
        and logs[2]:find('kind=bullet_parry side=right', 1, true) ~= nil
        and logs[3]:find('kind=melee_block side=both', 1, true) ~= nil)

    -- Désactivation : clear envoyé à Redscript + shutdown nettoie toutes les étincelles.
    p:update({player = player, deployed = {true, true}, blades = {bLGuard, bRLow}, dt = 0.016, now = 1.65, enabled = false})
    check('désactivation appelle PCOMantisClearGuardState', clearCalls == 1)
    p:shutdown(player)
    check('shutdown tue toutes les étincelles actives', #p.sparks == 0)

    Vector4, FxResource, WorldTransform, Quaternion, Game = nil, nil, nil, nil, nil
end

print(string.format('Mantis Lot 3: %d checks passed', count))
