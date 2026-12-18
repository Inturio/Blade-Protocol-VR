-- Mesure de la main : comment l'emplacement de l'arme est porté par l'os de la main. Hors jeu.
local path = arg and arg[1] or 'red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis'
package.path = path .. '/?.lua;' .. package.path
local Hand, Grip = require('blade_hand'), require('free_grip')
local count = 0
local function check(name, ok) count = count + 1; if not ok then error('FAILED: ' .. name, 2) end end
local function v(x, y, z, w) return {x = x, y = y, z = z, w = w} end
local function axisQ(x, y, z, deg)
    local n, a = math.sqrt(x * x + y * y + z * z), math.rad(deg) / 2
    local s = math.sin(a) / n
    return {i = x * s, j = y * s, k = z * s, r = math.cos(a)}
end
local function dist(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end
local function angle(a, b) return math.deg(2 * math.acos(math.min(1, math.abs(a.i * b.i + a.j * b.j + a.k * b.k + a.r * b.r)))) end
local ZERO = {p = v(0, 0, 0), q = {i = 0, j = 0, k = 0, r = 1}}

-- Le joueur, tourné dans le monde ; les os se lisent dans son repère.
local body = {p = v(120, -40, 8), q = axisQ(0, 0, 1, 130)}
local K = {p = v(.03, .07, -.02), q = axisQ(1, .4, -.3, 80)}   -- emplacement vu de l'os, ce qu'il faut retrouver
local bones, ready = {}, true
local h = Hand.new({
    bone = function(i) local b = bones[i]; return b and v(b.p.x, b.p.y, b.p.z, ready and 1 or 0) end,
    turn = function(i) return bones[i] and bones[i].q end,
    toModel = function(p) local m = Grip.join(Grip.invert(body), {p = p, q = ZERO.q}).p; return v(m.x, m.y, m.z, 1) end,
    dirToModel = function(d) local m = Grip.rot(Grip.inv(body.q), d); return v(m.x, m.y, m.z, 1) end,
})
local logs = {}
Hand.log = function(l) logs[#logs + 1] = l end
local function weaponAt(bone, side, slot, loc)
    bones[side + 22] = bone
    return Grip.join(body, Grip.join(bone, Grip.join(slot or K, loc or ZERO)))
end
local bone = {p = v(.2, .5, 1.2), q = axisQ(2, 1, 5, 110)}
local w = weaponAt(bone, 2)
local raw = h:hold(2, w.p, w.q)
check('l arme vue de l os, quelle que soit la direction du joueur', dist(raw.p, K.p) < 1e-5 and angle(raw.q, K.q) < .05)
-- Toutes les orientations, y compris les demi-tours
for i = 0, 11 do
    local b = {p = bone.p, q = axisQ(math.sin(i), math.cos(i * 2), math.sin(i * 3), 30 * i + 5)}
    local at = weaponAt(b, 2)
    check('orientation ' .. i, angle(h:hold(2, at.p, at.q).q, K.q) < .05)
end
ready = false
check('os illisible : rien', h:hold(2, w.p, w.q) == nil)
ready = true
check('avant la mesure, pas de creux de main', h:frame(2, Grip.SWORD, 2) == nil and h:slot(2) == nil)

w = weaponAt(bone, 2)
h:learn(2, w.p, w.q, ZERO.p, ZERO.q)
check('une seule lecture ne suffit pas', h:slot(2) == nil)
local blur = weaponAt(bone, 2, {p = v(.05, .07, -.02), q = K.q})
h:learn(2, blur.p, blur.q, ZERO.p, ZERO.q)
check('ni deux lectures différentes', h:slot(2) == nil)
for _ = 1, 3 do w = weaponAt(bone, 2); h:learn(2, w.p, w.q, ZERO.p, ZERO.q) end
check('main calme : mesurée', h:slot(2) and dist(h:slot(2).p, K.p) < 1e-5 and #logs == 1 and logs[1]:find('event=blade_hand side=2', 1, true))
local f = h:frame(2, Grip.SWORD, 2)
local want = Grip.frame(K, Grip.SWORD)
check('creux de la main droite', dist(f.c, want.c) < 1e-5)
check('creux de la main gauche, en miroir', dist(h:frame(1, Grip.SWORD, 2).c, v(-want.c.x, -want.c.y, -want.c.z)) < 1e-5)

-- Arme tenue autrement : c'est toujours l'emplacement qui est mesuré.
local KL = {p = v(-.02, -.05, .03), q = axisQ(1, 1, 0, 50)}
local loc = {p = v(.01, .02, -.07), q = axisQ(1, 0, 0, 175)}
for _ = 1, 3 do w = weaponAt(bone, 1, KL, loc); h:learn(1, w.p, w.q, loc.p, loc.q) end
check('main gauche apprise', dist(h:slot(1).p, KL.p) < 1e-4 and angle(h:slot(1).q, KL.q) < .1)
-- Une mesure folle ne remplace pas la bonne.
for _ = 1, 5 do w = weaponAt(bone, 2, {p = v(.6, .07, 0), q = K.q}); h:learn(2, w.p, w.q, ZERO.p, ZERO.q) end
check('une arme loin de la main n apprend rien', dist(h:slot(2).p, K.p) < 1e-5)
-- Le jeu change un peu la tenue : suivie en douceur.
local K2 = {p = v(.034, .07, -.02), q = K.q}
for _ = 1, 200 do w = weaponAt(bone, 2, K2); h:learn(2, w.p, w.q, ZERO.p, ZERO.q) end
check('un petit changement est suivi', dist(h:slot(2).p, K2.p) < 1e-3)
-- La fermeture des doigts suit le plat et la courbe, dans le repère du slot.
local handle=Grip.join(KL,loc)
handle.t=-.12
local hand=h:grasp(1,handle)
local middle=Grip.join(loc,{p=Grip.point(Grip.SWORD,handle.t),q=ZERO.q})
check('centre de la paume au point saisi',dist(hand.p,middle.p)<1e-5 and angle(hand.q,middle.q)<.01)
handle.t,handle.blade=.61,true
local thin=h:grasp(1,handle)
middle=Grip.join(loc,{p=Grip.point(Grip.SWORD,handle.t),q=ZERO.q})
check('prise sur la lame courbe',dist(thin.p,middle.p)<1e-5 and angle(thin.q,middle.q)>2)
check('aucune prise imposée sans mesure',not Hand.new({}):grasp(1,handle) and not h:grasp(2,{}))
print(('blade hand: %d checks passed'):format(count))
