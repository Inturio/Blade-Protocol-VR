-- Katana lâché : chute, repos, reprise, lame laissée dans un corps, retour. Hors jeu, moteur simulé.
local path = arg and arg[1] or 'red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis'
package.path = path .. '/?.lua;' .. package.path
local Drop = require('katana_drop')
local Grip = require('free_grip')
local count = 0
local function check(name, ok) count = count + 1; if not ok then error('FAILED: ' .. name, 2) end end
local logs = {}
Drop.log = function(line) logs[#logs + 1] = line end
local function logged(text) for _, l in ipairs(logs) do if l:find(text, 1, true) then return true end end return false end
local function v(x, y, z) return {x = x, y = y, z = z} end
local ID = {i = 0, j = 0, k = 0, r = 1}
local function axisQ(x, y, z, a) local s = math.sin(a / 2) return {i = x * s, j = y * s, k = z * s, r = math.cos(a / 2)} end
local rot = Drop.rot

-- Décor : sol à z = 0, mur à y = wallY, trou éventuel.
local wallY, floorZ = nil, 0
local function ray(a, b)
    local best
    if floorZ and a.z > floorZ and b.z <= floorZ then
        local t = (a.z - floorZ) / (a.z - b.z)
        best = {t = t, normal = v(0, 0, 1)}
    end
    if wallY and a.y < wallY and b.y >= wallY then
        local t = (wallY - a.y) / (b.y - a.y)
        if not best or t < best.t then best = {t = t, normal = v(0, -1, 0)} end
    end
    if not best then return nil end
    local t = best.t
    best.point = v(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)
    return best
end

-- Moteur : une arme dans la main, une pose locale et un parent.
local engine
local function newEngine()
    local e = {hand = {p = v(0, 0.4, 1.1), q = ID}, left = {p = v(-.4, 0.4, 1.1), q = ID}, parent = 'hand', local_ = {p = v(0, 0, 0), q = ID}, world = nil,
        bone = {p = v(0, 1.5, 1.2), q = ID}, calls = {}, haptics = 0, refuse = {}}
    local function parentPose() return e.parent == 'hand' and e.hand or e.parent == 'left' and e.left or e.parent == 'bone' and e.bone or nil end
    local function pose()
        local par = parentPose()
        if not par then return e.world.p, e.world.q end
        local o = rot(par.q, e.local_.p)
        return v(par.p.x + o.x, par.p.y + o.y, par.p.z + o.z), Drop.mul(par.q, e.local_.q)
    end
    local function attachTo(name)
        if e.parent then return false end
        local p, q = e.world.p, e.world.q
        e.parent = name
        local par = parentPose()
        local back = Drop.inv(par.q)
        e.local_ = {p = rot(back, v(p.x - par.p.x, p.y - par.p.y, p.z - par.p.z)), q = Drop.mul(back, q)}
        return true
    end
    e.pose = pose
    e.deps = {
        pose = function() return pose() end,
        getLocal = function() if e.parent then return e.local_.p, e.local_.q end return e.world.p, e.world.q end,
        setLocal = function(_, p, q) if e.parent then e.local_ = {p = p, q = q} else e.world = {p = p, q = q} end end,
        detach = function()
            if e.refuse.detach then return false end
            local p, q = pose()
            -- Le port a mesuré jusqu'à 25 cm d'écart : l'appelant doit replacer l'arme.
            e.world, e.parent = {p = v(p.x + .25, p.y, p.z), q = q}, nil
            return true
        end,
        attach = function(_, side) if e.refuse.attach then return false end return attachTo(side == 1 and 'left' or 'hand') end,
        stick = function() if e.refuse.stick then return false end return attachTo('bone') end,
        place = function(_, p, q) assert(not e.parent, 'placée alors qu elle est portée'); e.world = {p = p, q = q} return true end,
        bone = function() if e.noBone then return nil end return e.bone.p, e.bone.q end,
        ray = ray,
        stow = function() e.stowed = (e.stowed or 0) + 1 return not e.refuse.stow end,
        haptic = function() e.haptics = e.haptics + 1 end,
        struck = function(_, _, speed) e.struck = math.max(e.struck or 0, speed) end,
        withdraw = function(_, how) e.withdrawn = how end,
        watchStuck = function() return e.keep end,
        -- L'arme vue de l'os de la main. Ici l'os et l'emplacement de l'arme ne font qu'un.
        hold = function(side, p, q)
            local h = e.wrist or side == 1 and e.left or e.hand
            return Grip.within(h, {p = p, q = q})
        end,
        palmFrame = function(side, shape)
            if e.noFrame then return nil end
            local f = Grip.frame({p = v(0, 0, 0), q = ID}, shape)
            return side == 1 and Grip.mirror(f) or f
        end,
    }
    return e
end
local now, d
local function start()
    engine, now, logs = newEngine(), 100, {}
    wallY, floorZ = nil, 0
    d = Drop.new(engine.deps)
    return engine
end
local HZ = 1 / 45
local weapon = {}
local function hold(seconds, grip, s)
    s = s or {}
    s.grip, s.id = grip, s.id or 'katana'
    for _ = 1, math.max(1, math.floor(seconds / HZ + .5)) do
        now = now + HZ
        if s.move then s.move(HZ) end
        -- CET rend un nouvel objet Lua à chaque lecture de l'arme : seul son identifiant compte.
        if d:watch(now, 2, setmetatable({}, {__index = weapon}), s) then return true end
    end
    return false
end
local player = v(0, 0, 0)
local function run(seconds, hand, grip, side)
    for _ = 1, math.max(1, math.floor(seconds / HZ + .5)) do
        now = now + HZ
        local done = d:update(now, hand and {[side or 2] = {p = hand, grip = grip or 0}} or {}, player)
        if done then return done end
    end
end

-- 1. Tenue par le grip
start()
check('sortie sans le grip, elle reste en main', not hold(1, 0))
check('serrée un instant puis lâchée : elle tombe à l image suivante', not hold(HZ, 1) and hold(HZ, 0))
start()
check('tenue, elle reste', not hold(5, 1) and not hold(5, .7))
check('un grip à demi serré garde l arme', not hold(.5, .5))
check('une main molle ne lâche pas sur une image', not hold(HZ, .3) and not hold(HZ, .5) and not hold(HZ, .3))
check('mais elle finit par lâcher', hold(.1, .3))
start()
check('tenue aussi par l autre main', not hold(.5, 1) and not hold(2, 0, {paired = true}))
check('l autre main lâche à son tour', hold(HZ, 0))
start()
check('en plein bond, elle attend', not hold(.5, 1) and not hold(1, 0, {busy = function() return 'dive' end}) and logged('katana_drop_wait reason=dive'))
check('et tombe à la réception, main ouverte', hold(HZ, 0))
start()
check('en plein bond, resserrer la garde', not hold(.5, 1) and not hold(.3, 0, {busy = function() return 'dive' end}) and not hold(.5, 1))
start()
hold(.5, 1); now = now + 3
check('après un menu, la main ouverte ne la lâche pas', not hold(1, 0))
check('il suffit de resserrer', not hold(HZ, 1) and hold(HZ, 0))
start()
hold(.5, 1)
check('une autre arme repart de zéro', not hold(.5, 0, {id = 'autre'}))

-- L'étui : le port range l'arme lui-même, elle ne tombe que s'il ne le fait pas.
local function body(x, y, z) return function() return v(x, y, z) end end
local B = Drop.fromBody(v(11, 20, 1), v(10, 20, 0), v(0, 2, 0))
check('vu du corps, la droite est à droite', math.abs(B.x - 1) < 1e-9 and math.abs(B.y) < 1e-9 and B.z == 1)
B = Drop.fromBody(v(10, 21, 1), v(10, 20, 0), v(1, 0, .4))
check('et tourne avec lui', math.abs(B.x + 1) < 1e-9 and math.abs(B.y) < 1e-9)
check('regard à la verticale', Drop.fromBody(v(1, 0, 0), v(0, 0, 0), v(0, 0, 1)) == nil)
start()
check('près de la hanche opposée, le port a le temps de ranger', not hold(.5, 1) and not hold(.4, 0, {hand = body(-.2, .1, .95)})
    and logged('katana_drop_wait reason=holster'))
check('sinon elle tombe quand même', hold(.2, 0, {hand = body(-.2, .1, .95)}))
start()
check('devant soi, aucun délai', not hold(.5, 1) and hold(HZ, 0, {hand = body(.1, .5, 1.2)}))
start()
d:noteGrip(now, 2, 0, body(.2, -.1, 1.45)); d:noteGrip(now, 2, 1, body(.2, -.1, 1.45))
now = now + .6
check('dégainée à l épaule, l étui est à l épaule', not hold(.5, 1) and not hold(.2, 0, {hand = body(.15, -.05, 1.5)}))
check('et la hanche n est plus un étui', not hold(.1, 1) and hold(HZ, 0, {hand = body(-.2, .1, .95)}))
start()
d:noteGrip(now, 2, 1, body(0, .9, 1.2)); now = now + .5
check('un grip serré loin du corps n est pas un étui', not hold(.2, 1) and not hold(.2, 0, {hand = body(-.2, .1, .95)}))
start()
d:noteGrip(now, 2, 1, body(.2, -.1, 1.45)); now = now + 5
check('un vieux grip non plus', not hold(.2, 1) and hold(HZ, 0, {hand = body(.2, -.1, 1.45)}))
check('sans main suivie, aucun délai', (function() start() return not hold(.2, 1) and hold(HZ, 0, {hand = function() end}) end)())

-- 2. Chute
local function drop(setup)
    start()
    if setup then setup(engine) end
    assert(not hold(.5, 1, {move = engine.move}) and hold(.1, 0, {move = engine.move}))
    local p0 = engine.pose()
    assert(d:let(now, 2, weapon))
    return p0
end
local p0 = drop()
local p1 = engine.world.p
check('détachée sans saut visible', engine.parent == nil and math.abs(p1.x - p0.x) < 1e-6 and math.abs(p1.z - p0.z) < 1e-6)
check('elle tombe et se pose', run(3) == nil and d:state() == 'rest' and logged('katana_drop_rest'))
local function ends()
    local p, q = engine.world.p, engine.world.q
    local t, c = rot(q, Drop.TIP), rot(q, Drop.POMMEL)
    return p.z + t.z, p.z + c.z, rot(q, v(1, 0, 0)).z
end
local tip, pommel, flat = ends()
check('lame et poignée au ras du sol', tip > -.005 and tip < .07 and pommel > -.005 and pommel < .07)
check('couchée sur le plat', math.abs(flat) > .95)
check('elle a sonné en touchant', engine.struck and engine.struck > 1)
local still = engine.world.p
run(1)
check('immobile ensuite', math.abs(engine.world.p.x - still.x) + math.abs(engine.world.p.y - still.y) < 1e-6)

-- Toutes les orientations finissent posées, jamais sous le sol.
local worst, slow = 0, 0
for i = 0, 23 do
    local ax = math.sin(i * 1.7)
    local ay = math.cos(i * 1.7)
    drop(function(e) e.hand.q = axisQ(ax, ay, 0, i * .27) end)
    local t0 = now
    while d:state() == 'fly' and now - t0 < 6 do
        run(HZ)
        local a, b = ends()
        worst = math.min(worst, a, b)
    end
    slow = math.max(slow, now - t0)
    local a, b = ends()
    check('posée, orientation ' .. i, d:state() == 'rest' and a < .08 and b < .08)
end
check('jamais enfoncée de plus de 6 cm', worst > -.06)
check('toujours posée en moins de 4 s', slow < 4)

-- Lancée contre un mur
drop(function(e)
    wallY = 3
    e.move = function(dt) e.hand.p = v(0, e.hand.p.y + 4 * dt, 1.2) end
    e.hand.p = v(0, -.9, 1.2)
end)
local thrown = d.s.body.v.y
check('elle garde l élan de la main', thrown > 3 and thrown < 5)
local far = 0
for _ = 1, 200 do run(HZ) local p = engine.world.p; far = math.max(far, p.y + rot(engine.world.q, Drop.TIP).y, p.y) end
check('le mur l arrête', far < 3.06 and d:state() == 'rest')

-- 3. Reprise
drop()
run(3)
local p, q = engine.world.p, engine.world.q
local handle = rot(q, v(0, 0, -.06))
local above = v(p.x + handle.x, p.y + handle.y, p.z + .55)
check('main trop loin : rien', run(.2, v(p.x + 2, p.y, 1), 1) == nil and d:state() == 'rest')
run(.1, v(p.x + 2, p.y, 1), 0)
local buzz = engine.haptics
run(.1, above, 0)
check('une vibration annonce la poignée', engine.haptics == buzz + 1)
check('grip déjà serré en arrivant : pas de prise', (function()
    run(.1, v(p.x + 2, p.y, 1), 1)
    run(.1, above, 1)
    local same = d:state() == 'rest'
    run(.1, above, 0)
    return same
end)())
do
    -- Main posée comme en prise ordinaire.
    local o = rot(q, v(0, 0, .035))
    engine.hand = {p = v(above.x + o.x, above.y + o.y, above.z + o.z), q = q}
end
check('serrer le grip la reprend', run(.5, above, 1) == 'held' and not d:active() and engine.parent == 'hand')
check('elle retrouve exactement sa place', math.abs(engine.local_.p.x) + math.abs(engine.local_.p.y) + math.abs(engine.local_.p.z) < 1e-9
    and math.abs(engine.local_.q.r) > .999999)
check('la relâcher la fait retomber', hold(HZ, 0))
assert(d:let(now, 2, weapon))
check('rattrapée au vol', (function()
    local at = engine.hand.p
    run(.1, at, 0)
    return d:state() == 'fly' and run(.4, at, 1) == 'held'
end)())
check('reprise puis lâchée avant d être en place : elle retombe', (function()
    assert(not hold(HZ, 1) and hold(HZ, 0) and d:let(now, 2, weapon))
    local at = engine.hand.p
    run(.1, at, 0); run(HZ, at, 1)
    return run(.4, at, 0) == 'held' and hold(HZ, 0)
end)())

-- 4. Refus : l'arme reste en main
start(); engine.refuse.detach = true
hold(.5, 1); hold(.1, 0)
check('détache refusée', not d:let(now, 2, weapon) and not d:active() and engine.parent == 'hand')
check('et n est pas redemandée à chaque image', not hold(.5, 0))
start(); engine.deps.place = function() return false end
check('pose refusée : l arme revient aussitôt', not d:let(now, 2, weapon) and not d:active() and engine.parent == 'hand'
    and math.abs(engine.local_.p.x) < 1e-9 and not hold(.5, 1) and not hold(.1, 0))
start(); engine.deps.getLocal = function() return nil end
check('pose locale illisible', not d:let(now, 2, weapon) and not d:active() and engine.parent == 'hand')
drop(); run(3); engine.refuse.attach = true
p = engine.world.p
run(.1, v(p.x, p.y, .3), 0); run(.6, v(p.x, p.y, .3), 1)
check('reprise refusée : le jeu la range', engine.stowed == 1 and d:state() == 'return')

-- 5. Retour
drop(); run(3)
player = v(0, 9.5, 0)
run(.1)
check('trop loin, elle est rangée', engine.stowed == 1 and d:state() == 'return' and logged('katana_drop_return reason=far'))
player = v(0, 0, 0)
check('l arme changée met fin au suivi', d:abandon('weapon_changed') == 'weapon_changed' and not d:active())
drop(); run(3); player = v(0, 9.5, 0); run(.1); player = v(0, 0, 0)
check('rangement ignoré par le jeu : elle revient en main', run(3) == 'held' and engine.parent == 'hand')
check('et y reste, main ouverte', not hold(1, 0))
drop(function() floorZ = nil end)
run(3)
check('pas de sol : elle revient', engine.stowed == 1)

-- 6. Arme ressortie de l'étui avec une vieille place
start()
engine.local_.p = v(1200, -800, 30)
check('remise dans la main', d:heal(weapon, 10) and engine.local_.p.x == 0 and logged('katana_drop_healed'))
check('une arme bien placée n est pas touchée', not d:heal(weapon, 11))

-- 7. Laissée dans un corps
local function leave(setup, stuck)
    start()
    engine.hand = {p = v(0, 1.0, 1.2), q = axisQ(1, 0, 0, -math.pi / 2)}
    if setup then setup(engine) end
    stuck = stuck or {}
    stuck.npc, stuck.bone, stuck.axis, stuck.depth = {}, 'Chest', v(0, 1, 0), stuck.depth or .4
    assert(d:let(now, 2, weapon, stuck))
end
leave()
check('portée par l os', d:state() == 'stuck' and engine.parent == 'bone' and logged('carried=true'))
local a = engine.pose()
engine.bone = {p = v(1, 2, .9), q = axisQ(0, 0, 1, .5)}
run(.1)
local b = engine.pose()
check('elle suit le corps', math.abs(b.z - a.z + .3) < 1e-6 and b.x > .7)
local function grabHandle()
    local pp, qq = engine.pose()
    local h = rot(qq, v(0, 0, .05))
    return v(pp.x + h.x, pp.y + h.y, pp.z + h.z), qq
end
local locked
d.s.calibrated=true
d.deps.gripPose=function(side,mode,p,q)
    assert(side==2)
    if mode==0 then locked=nil else locked=p end
    return true
end
local h, qq = grabHandle()
run(.1, h, 0); run(.1, h, 1)
check('saisir la poignée ne la sort pas', d:state() == 'pull' and engine.withdrawn == nil and engine.parent == 'bone')
local out = rot(qq, v(0, 0, -1))
local function pulled(s) return v(h.x + out.x * s, h.y + out.y * s, h.z + out.z * s) end
local before = engine.pose()
check('pose liée au manche',locked and math.abs(locked.y-before.y)<.001)
run(.1, pulled(.2), 1)
local mid = engine.pose()
check('elle glisse avec la main', math.abs(math.sqrt((mid.x - before.x) ^ 2 + (mid.y - before.y) ^ 2 + (mid.z - before.z) ^ 2) - .2) < .01)
run(.1, pulled(.2), 0)
check('poignet libéré à mi-course',not locked)
check('lâchée en route, elle reste plantée', d:state() == 'stuck' and engine.withdrawn == nil)
run(.1, h, 0); run(.1, h, 1)
engine.hand.p = pulled(.5)
check('tirée jusqu au bout, elle sort', run(.6, pulled(.5), 1) == 'held' and engine.withdrawn == 'extracted' and engine.parent == 'hand')
check('poignet libéré à la sortie',not locked)
leave()
h = grabHandle(); run(.1, h, 0); run(.1, h, 1)
check('tirée de côté, elle est arrachée', (function() run(.1, v(h.x + .6, h.y, h.z), 1) return engine.withdrawn == 'rip' end)())
-- Corps que la physique du port soulève à la saisie. La poignée ne doit
-- jamais emmener le poignet à 60 cm de la manette restée fixe.
do
    local function shifted(dead)
        leave()
        local hand=grabHandle()
        d.deps.controller=function() return hand end
        d.deps.dead=function() return dead end
        d.s.calibrated=true
        run(.05,hand,0); run(.05,hand,1)
        engine.bone.p.x=engine.bone.p.x+.24
        run(.05,hand,1)
        return engine.withdrawn,d:state()
    end
    check('une lame saisie sort si le cadavre est déplacé à part',shifted(true)=='rip')
    local how,state=shifted(false)
    check('un mouvement du vivant reste soumis à la résistance normale',how==nil and state=='pull')
end
leave(function(e) e.refuse.stick = true end)
engine.bone.p = v(.3, 1.5, 1.2)
run(.1)
check('attache refusée : placée à chaque image', engine.parent == nil and math.abs(engine.world.p.x - .3) < 1e-6)
engine.noBone = true
run(.1)
check('corps disparu : elle tombe', d:state() == 'fly' and engine.withdrawn == 'abandoned')
run(3)
check('et se pose', d:state() == 'rest')

-- 8. Clouée au mur
-- Même profondeur, même déplacement de la manette. Seule la résistance change.
do
    local function take(resistance, sideways)
        leave(nil, {pinned=true, depth=.32, struggle={resistance=resistance}})
        local grip=grabHandle()
        run(.1,grip,0)
        run(.1,grip,1)
        local hand=v(grip.x+(sideways and .6 or 0),grip.y-.33,grip.z)
        run(.12,hand,1)
        return engine.withdrawn,d:state()
    end
    check('33 cm suffisent pour une course libre de 30 cm', take(0)=='extracted')
    local reason,state=take(.25)
    check('la même traction reste en prise contre 25 % de résistance',reason==nil and state=='pull')
    check('la résistance ne bloque pas une sortie latérale',take(.25,true)=='rip')
end
leave(nil, {pinned = true, depth = .32, sink = .05})
do
    local from = engine.world.p
    run(HZ)
    local early = engine.world.p.y - from.y
    run(.2)
    check('la pointe finit sa course dans le mur', early < .05 and math.abs(engine.world.p.y - from.y - .05) < 1e-6
        and math.abs(engine.world.p.x - from.x) < 1e-6 and d.s.sink == nil and math.abs(d.s.stuck.depth - .37) < 1e-6)
end
leave(nil, {pinned = true})
local w0 = engine.world.p
engine.bone.p = v(5, 5, 0)
run(.5)
check('dans le mur, elle ne bouge plus', engine.parent == nil and engine.world.p.x == w0.x and d:state() == 'stuck')
engine.keep = 'gone'; engine.noBone = true
run(.2)
check('même si le corps tombe', d:state() == 'stuck' and engine.world.p.y == w0.y)
engine.keep = 'loose'
run(.1)
check('l ennemi qui se dégage la fait tomber', d:state() == 'fly')
leave(nil, {pinned = true})
engine.keep = 'slipped'; run(HZ); engine.keep = nil
check('cadavre impossible à clouer : la lame le suit', d:state() == 'stuck' and engine.parent == 'bone')
a = engine.pose()
engine.bone.p = v(0, 1.5, .9); run(.1)
b = engine.pose()
check('et descend avec lui', math.abs(b.z - a.z + .3) < 1e-6)
-- Laissée dans un corps, elle y reste, si loin que V aille : seul le corps qui disparaît la libère.
leave(nil, {pinned = true})
player = v(0, -40, 0); run(.5)
check('V loin : elle reste dans le corps', d:state() == 'stuck' and engine.withdrawn == nil and not engine.stowed)
player = v(0, 0, 30); run(.5); player = v(0, 0, 0)
check('V tout en haut : elle y reste aussi', d:state() == 'stuck' and engine.withdrawn == nil and not engine.stowed)
leave()
player = v(0, 60, 0); run(.5); player = v(0, 0, 0)
check('portée par l os, elle suit le corps sans revenir', d:state() == 'stuck' and engine.parent == 'bone' and not engine.stowed)

-- 8. Arme ressortie de l'étui avec la place d'une plaie dans sa racine : la main ne la tiendrait plus au manche.
start()
engine.local_ = {p = v(.11, -.15, -.18), q = axisQ(1, 0, 0, 1.2)}
check('remise droite dans la main', d:clean(weapon) and engine.local_.p.x == 0 and engine.local_.p.z == 0
    and engine.local_.q.r == 1 and logged('katana_root_healed'))
engine.local_ = {p = v(.004, 0, 0), q = axisQ(0, 0, 1, .02)}
check('quelques millimètres : pas touchée', not d:clean(weapon) and engine.local_.p.x == .004)
drop()
check('arme lâchée : pas touchée', not d:clean(weapon))

-- 9. Reprise libre : l'arme garde l'angle et le sens que la main lui trouve.
local function near(a, b, most) return math.abs(a - b) < (most or 1e-6) end
local function turnOf(a, b) return math.deg(2 * math.acos(math.min(1, math.abs(a.i * b.i + a.j * b.j + a.k * b.k + a.r * b.r)))) end
local function away(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end
local function onFloor(shape)
    start()
    assert(not hold(.5, 1, {shape = shape}) and hold(.1, 0, {shape = shape}))
    assert(d:let(now, 2, weapon))
    run(3)
    assert(d:state() == 'rest')
end
-- La main posée sur l'arme à la hauteur `t`, tournée de `turn` par rapport à une prise ordinaire.
local function handOn(t, turn, side)
    local p, q = engine.world.p, engine.world.q
    local hq = Drop.mul(q, Drop.inv(turn or ID))
    if side == 1 then hq = Drop.mul(hq, {i = 1, j = 0, k = 0, r = 0}) end
    local c = engine.deps.palmFrame(side or 2, Grip.SWORD).c
    local at, o = rot(q, v(0, 0, t)), rot(hq, c)
    local palm = v(p.x + at.x, p.y + at.y, p.z + at.z)
    local h = {p = v(palm.x - o.x, palm.y - o.y, palm.z - o.z), q = hq}
    if side == 1 then engine.left = h else engine.hand = h end
    return palm
end
local function pick(t, turn, side)
    local palm = handOn(t, turn, side)
    run(.1, palm, 0, side)
    return run(.6, palm, 1, side)
end
-- Le manche est-il au creux de la paume ?
local function seatedAt(side)
    local p, q = engine.pose()
    local h = side == 1 and engine.left or engine.hand
    local f = engine.deps.palmFrame(side or 2, Grip.SWORD)
    local c = rot(h.q, f.c)
    local o = rot(q, Grip.point(Grip.SWORD, d.held and d.held.t or Grip.SWORD.PALM))
    return away(v(p.x + o.x, p.y + o.y, p.z + o.z), v(h.p.x + c.x, h.p.y + c.y, h.p.z + c.z))
end
onFloor()
check('prise ordinaire : exactement à sa place', pick(-.035) == 'held' and away(engine.local_.p, v(0, 0, 0)) < 1e-9 and turnOf(engine.local_.q, ID) < .01
    and d.held == nil and engine.parent == 'hand')
onFloor()
check('tournée de 60° dans la main, elle y reste', pick(-.035, axisQ(0, 0, 1, math.rad(60))) == 'held' and near(turnOf(engine.local_.q, ID), 60, .5)
    and not d.held.reversed and seatedAt() < 1e-6)
onFloor()
check('pointe en bas : en revers', pick(-.035, axisQ(1, 0, 0, math.pi)) == 'held' and d.held.reversed and near(turnOf(engine.local_.q, ID), 180, .5) and seatedAt() < 1e-6)
onFloor()
check('par la lame', pick(.45) == 'held' and d.held.blade and near(d.held.t, .45, .01) and seatedAt() < 1e-6)
onFloor()
local palm = handOn(.45)
palm = v(palm.x, palm.y, palm.z + .2)
run(.1, palm, 0); run(.2, palm, 1)
check('à 20 cm de la lame, la main ne l attrape pas', d:state() == 'rest')
onFloor(Drop.KNIFE)
check('un couteau aussi se prend en revers', pick(-.04, axisQ(1, 0, 0, math.pi)) == 'held' and d.held.reversed and not d.held.blade)
onFloor()
palm = handOn(-.035, axisQ(1, 0, 0, math.pi)); engine.noFrame = true
run(.1, palm, 0)
check('sans mesure de la main, la prise ordinaire', run(.6, palm, 1) == 'held' and turnOf(engine.local_.q, ID) < .01 and d.held == nil)

-- L'autre main
onFloor()
check('l autre main peut la ramasser', pick(-.035, nil, 1) == 'held' and engine.parent == 'left' and d.side == 1 and seatedAt(1) < 1e-6
    and logged('event=katana_taken side=1'))
check('et la relâcher', (function()
    now = now + HZ
    for _ = 1, 5 do now = now + HZ; d:watch(now, 1, weapon, {id = 'katana', grip = 1}) end
    now = now + HZ
    return d:watch(now, 1, weapon, {id = 'katana', grip = 0}) == true and d:let(now, 1, weapon) and d:state() == 'fly'
end)())

-- D'une main à l'autre, sans la lâcher
start()
hold(.5, 1)
check('serrée par l autre main, elle passe quand la première s ouvre', hold(.2, 0, {other = 1}) and d.passing == 1)
local before = {engine.pose()}
engine.left = {p = v(before[1].x, before[1].y, before[1].z + .3), q = axisQ(1, 0, 0, math.pi)}
check('elle ne tombe pas', d:pass(now, 2, 1, weapon) and engine.parent == 'left' and d:state() == 'seat')
local moved = {engine.pose()}
check('et ne saute pas', away(moved[1], before[1]) < 1e-6 and turnOf(moved[2], before[2]) < .01)
check('l autre main l a', run(.5, engine.left.p, 1, 1) == 'held' and d.side == 1 and seatedAt(1) < 1e-6)
start()
hold(.5, 1)
check('sans autre main, elle tombe', hold(.2, 0) and d.passing == nil)
start(); engine.refuse.detach = true
hold(.5, 1); hold(.2, 0, {other = 1})
check('passage refusé : elle reste où elle est', not d:pass(now, 2, 1, weapon) and not d:active() and engine.parent == 'hand')

-- Pendant la mise en place, la pose donnée est celle qui se voit : la chauffe et le sang la suivent.
onFloor()
palm = handOn(-.035, axisQ(0, 0, 1, math.rad(60)))
run(.1, palm, 0); run(HZ, palm, 1); run(HZ * 2, palm, 1)
engine.hand.p = v(engine.hand.p.x + .3, engine.hand.p.y, engine.hand.p.z)
run(HZ, palm, 1)
check('mise en place', d:state() == 'seat')
check('la pose suivie est celle de l arme', away(d.s.p, (engine.pose())) < .02)

-- Correction lente une fois en main : la mesure prise main en mouvement n'est pas exacte.
onFloor()
assert(pick(-.035, axisQ(1, 0, 0, math.pi)) == 'held')
engine.local_.p = v(engine.local_.p.x + .015, engine.local_.p.y, engine.local_.p.z)
local goal = d.held
for _ = 1, 30 do d:refine(weapon, 2, goal) end
check('elle revient au creux de la paume', seatedAt() < 5e-4)
local still2 = engine.local_
check('et n y bouge plus', d:refine(weapon, 2, goal) == false and engine.local_ == still2)
engine.local_.p = v(3, 0, 0)
check('une mesure folle ne déplace rien', d:refine(weapon, 2, goal) == false and engine.local_.p.x == 3)

-- Couteau ou katana planté : la main va sur le manche avec son propre angle.
local function wristAfter(turn, side)
    leave()
    local relation, posed
    d.deps.gripPose = function(who, mode, p, q)
        if mode == 3 then relation = {p = p, q = q, side = who} elseif mode == 2 then posed = Grip.join({p = p, q = q}, relation) end
        return true
    end
    local p, q = engine.pose()
    local hq = Drop.mul(q, Drop.inv(turn or ID))
    if side == 1 then hq = Drop.mul(hq, {i = 1, j = 0, k = 0, r = 0}) end
    local c = engine.deps.palmFrame(side or 2, Grip.SWORD).c
    local at, o = rot(q, v(0, 0, -.06)), rot(hq, c)
    local palm = v(p.x + at.x + .05, p.y + at.y, p.z + at.z)
    local h = {p = v(palm.x - o.x, palm.y - o.y, palm.z - o.z), q = hq}
    if side == 1 then engine.left = h else engine.hand = h end
    run(.1, palm, 0, side); run(.1, palm, 1, side)
    return posed, h, relation, q, palm
end
for _, side in ipairs({2, 1}) do
    for _, deg in ipairs({0, 70, 180, 250}) do
        local posed, h, relation = wristAfter(axisQ(0, 0, 1, math.rad(deg)), side)
        check('main ' .. side .. ' posée sur le manche, angle ' .. deg, d:state() == 'pull' and relation.side == side and d.s.bound
            and turnOf(posed.q, h.q) < .01 and away(posed.p, h.p) < .06)
    end
    local posed, h = wristAfter(axisQ(1, .2, 0, math.rad(150)), side)
    check('en revers, le poignet reste près de la vraie main', d:state() == 'pull' and turnOf(posed.q, h.q) < 45 and away(posed.p, h.p) < .12)
end
local _, _, _, q, palm = wristAfter(axisQ(1, 0, 0, math.pi))
local out = rot(q, v(0, 0, -1))
local gone = v(palm.x + out.x * .6, palm.y + out.y * .6, palm.z + out.z * .6)
check('sortie en revers, elle est tenue en revers', run(.6, gone, 1) == 'held' and d.held.reversed and engine.withdrawn == 'extracted')

-- Sans mesure, l'autre main ne peut pas la tenir : elle la laisse où elle est.
onFloor()
palm = handOn(-.035, nil, 1); engine.noFrame = true
run(.1, palm, 0, 1); run(.3, palm, 1, 1)
check('autre main sans mesure : rien ne bouge', d:state() == 'rest' and engine.parent == nil and logged('event=katana_hold_unknown side=1'))

-- L'arme se remet dans sa prise si le jeu la déplace, et l'oublie une fois rangée.
onFloor()
assert(pick(-.035, axisQ(1, 0, 0, math.pi)) == 'held')
do
    local kept = engine.local_
    engine.local_ = {p = v(0, 0, 0), q = ID}
    check('replacée par le jeu, elle revient en revers', d:keep(weapon) and away(engine.local_.p, kept.p) < 1e-9 and turnOf(engine.local_.q, kept.q) < .01)
    check('sinon rien à faire', not d:keep(weapon))
    d:unhold()
    engine.local_ = {p = v(0, 0, 0), q = ID}
    check('rangée, la prise est oubliée', d.held == nil and not d:keep(weapon) and engine.local_.p.x == 0)
end

-- Vraie arme revenue dans la main du jeu : elle rejoint la main et la prise de la copie.
start()
do
    local f = engine.deps.palmFrame(1, Grip.SWORD)
    local want = Grip.settle(f, {p = v(0, 0, .07), q = ID}, Grip.SWORD)
    check('remise à gauche', d:put(now, weapon, 'katana', 1, want, nil, 2) and engine.parent == 'left' and d.side == 1 and d.held == want and seatedAt(1) < 1e-6)
    now = now + HZ
    check('le suivi garde la prise', not d:watch(now, 1, weapon, {id = 'katana', grip = 1}) and d.held == want)
    check('arrêt du mod : rendue à la main du jeu', d:restore(weapon) and engine.parent == 'hand' and engine.local_.p.x == 0 and d.held == nil)
    start(); engine.refuse.attach = nil
    f = engine.deps.palmFrame(2, Grip.SWORD)
    want = Grip.settle(f, {p = v(0, 0, -.07), q = axisQ(1, 0, 0, math.pi)}, Grip.SWORD)
    check('remise en revers dans la même main', d:put(now, weapon, 'katana', 2, want, nil, 2) and engine.parent == 'hand' and seatedAt(2) < 1e-6)
end

-- Sortie de l'étui en revers : la garde contre la main, sans mesure s'il le faut.
start()
d.deps.reversed = function() return v(0, 0, -.07), {i = 0, j = 1, k = 0, r = 0} end
check('sortie en revers', d:turnBack(weapon, 'katana', 2, nil) and d.held.reversed and engine.local_.p.z == -.07)
start(); engine.noFrame = true; engine.deps.hold = function() end
d.deps.reversed = function() return v(0, 0, -.07), {i = 0, j = 1, k = 0, r = 0} end
check('même sans mesure', d:turnBack(weapon, 'katana', 2, nil) and d.held.reversed and engine.local_.p.z == -.07)

-- Demi-tour du couteau dans la main : la nouvelle prise est relue.
start()
hold(.1, 1, {shape = Drop.KNIFE})
engine.local_ = {p = v(0, 0, -.044), q = {i = 0, j = 1, k = 0, r = 0}}
d:remeasure(weapon, 2)
check('couteau retourné : prise en revers connue', d.held and d.held.reversed and math.abs(d.held.t + .004) < 1e-6)
d:refine(weapon, 2, d.held)
check('et il ne glisse pas ensuite', away(engine.local_.p, v(0, 0, -.044)) < 1e-6)
engine.local_ = {p = v(0, 0, 0), q = ID}
d:remeasure(weapon, 2)
check('retourné encore : prise d origine', d.held == nil)

-- Deuxième main : sur le manche ou sur la lame, à une place calculée.
start()
hold(.1, 1)
local function leftAt(t, off)
    local p, q = engine.pose()
    local f = engine.deps.palmFrame(1, Grip.SWORD)
    local at, o = rot(q, Grip.point(Grip.SWORD, t)), rot(q, f.c)
    local palm = v(p.x + at.x + (off or 0), p.y + at.y, p.z + at.z)
    engine.left = {p = v(palm.x - o.x, palm.y - o.y, palm.z - o.z), q = q}
    return palm
end
local function second(t, off, grip, paired) return d:second(weapon, 2, grip, leftAt(t, off), paired) end
check('main ouverte : rien', not second(-.12, .02, 0))
local rel = second(-.12, .04, 1)
check('elle se ferme sur le manche', rel ~= nil and d.other and not d.other.blade and logged('event=katana_second_hand side=1 blade=false'))
local function leftPalm(r)
    local lead = engine.hand
    local p, q = Grip.rot(lead.q, r.p), Grip.mul(lead.q, r.q)
    local c = Grip.rot(q, engine.deps.palmFrame(1, Grip.SWORD).c)
    return v(lead.p.x + p.x + c.x, lead.p.y + p.y + c.y, lead.p.z + p.z + c.z)
end
local function onBlade(palm) local p, q = engine.pose(); return Grip.gap(p, q, palm, Grip.SWORD) end
check('sa place est sur le manche, même fermée à 4 cm', onBlade(leftPalm(rel)) < 1e-6)
engine.hand = {p = v(.3, .5, 1.3), q = axisQ(0, 1, 0, .6)}
check('et suit la lame', onBlade(leftPalm(second(-.12, .10, 1))) < 1e-6)
check('la main partie trop loin lâche', second(-.12, .60, 1) == nil and d.other == nil)
check('il faut rouvrir pour reprendre', second(-.12, .02, 1) == nil and second(-.12, .02, 0) == nil and second(-.12, .02, 1) ~= nil)
check('ouverte, elle lâche', second(-.12, .02, 0) == nil and d.other == nil)
rel = second(.50, .05, 1)
check('elle se ferme aussi sur la lame', rel and d.other.blade and onBlade(leftPalm(rel)) < .002)
second(.5, .02, 0)
check('trop loin, elle ne prend rien', second(-.12, .20, 0) == nil and second(-.12, .20, 1) == nil)
second(-.12, .02, 0)
check('déjà prise à deux mains par le port : même place', second(-.12, .14, .5, true) and onBlade(leftPalm(second(-.12, .14, .5, true))) < 1e-6)
check('la première s ouvre : la lame passe à l autre', (function()
    d.other = nil
    local palm = leftAt(-.12, .02)
    d:second(weapon, 2, 0, palm); d:second(weapon, 2, 1, palm)
    hold(.2, 1)
    return d.other ~= nil
end)())

do
    second(-.12, 0, 0)
    local pose = second(.44, .02, 1)
    local grip = d.other
    leftAt(.53, .02)
    check('appui initial sur la lame', pose and grip and grip.blade)
    check('le passage préserve la prise de la main visible', d:pass(now, 2, 1, weapon) and d.s.hold == grip and d.held == grip)
    check('pas d appui fantôme après la relève', not d.other and not d.otherClosed)
end

-- 10. Plantée directement dans le décor, sans corps
do
    local car = {p = v(3, 0, .4), q = axisQ(0, 0, 1, .5)}
    local function plant(entity)
        start()
        engine.deps.frame = function(e) if e.gone then return nil end return e.p, e.q end
        hold(.2, 1)
        engine.hand.p = v(0, .4, 1.1)
        hold(.1, 1)
        hold(.1, 0)
        local p = engine.pose()
        check('décor : la lame y reste', d:let(now, 2, weapon, {solid = true, pinned = true, entity = entity, axis = v(0, 0, 1), depth = .05, sink = .04}))
        return v(p.x, p.y, p.z)
    end
    local from = plant(nil)
    run(.5, nil, 0)
    local p = engine.pose()
    check('décor : elle finit d entrer, puis ne bouge plus', near(p.z - from.z, .04, 1e-3) and near(p.x, from.x, 1e-6) and near(p.y, from.y, 1e-6))
    car.p, car.q, car.gone = v(3, 0, .4), axisQ(0, 0, 1, .5), nil
    from = plant(car)
    run(.5, nil, 0)
    p = engine.pose()
    check('voiture arrêtée : rien ne bouge', near(p.x, from.x, 1e-4) and near(p.y, from.y, 1e-4) and near(p.z - from.z, .04, 1e-3))
    car.p = v(4, 2, .4)
    run(.1, nil, 0)
    p = engine.pose()
    check('la voiture part avec la lame', near(p.x - from.x, 1, 1e-4) and near(p.y - from.y, 2, 1e-4))
    car.gone = true
    run(.1, nil, 0)
    check('la voiture disparue, la lame tombe', d:state() == 'fly' and engine.withdrawn == 'abandoned')
    plant(nil)
    engine.keep = 'loose'
    run(.1, nil, 0)
    check('la table cassée, la lame tombe', d:state() == 'fly')
    -- Posée sur un capot qui s'en va.
    start()
    hold(.3, 1)
    floorZ = .8
    check('capot : lâchée', hold(.2, 0) and d:let(now, 2, weapon))
    run(2.5, nil, 0)
    check('capot : posée', d:state() == 'rest' and engine.pose().z > .75)
    run(2, nil, 0)
    check('capot : elle y reste', d:state() == 'rest')
    floorZ = 0
    run(2.5, nil, 0)
    check('capot parti : elle tombe plus bas', engine.pose().z < .1)
end

print(('Katana drop: %d checks passed'):format(count))
