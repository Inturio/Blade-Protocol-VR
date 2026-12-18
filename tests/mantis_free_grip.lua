-- Prise libre : où et comment la main se ferme sur une lame. Calcul pur, hors jeu.
local path = arg and arg[1] or 'red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis'
local Grip = dofile(path .. '/free_grip.lua')
local count = 0
local function check(name, ok) count = count + 1; if not ok then error('FAILED: ' .. name, 2) end end
local function v(x, y, z) return {x = x, y = y, z = z} end
local function axisQ(x, y, z, deg)
    local n, a = math.sqrt(x * x + y * y + z * z), math.rad(deg) / 2
    local s = math.sin(a) / n
    return {i = x * s, j = y * s, k = z * s, r = math.cos(a)}
end
local ID = {i = 0, j = 0, k = 0, r = 1}
local rot, mul, inv = Grip.rot, Grip.mul, Grip.inv
local function near(a, b, most) return math.abs(a - b) <= (most or 1e-6) end
local function dist(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end
local function angle(a, b)
    local d = math.abs(a.i * b.i + a.j * b.j + a.k * b.k + a.r * b.r)
    return math.deg(2 * math.acos(math.min(1, d)))
end
local SWORD, KNIFE = Grip.SWORD, Grip.KNIFE
-- Une main droite quelconque : la prise d'origine, vue de l'os.
local HOME = {p = v(.02, .09, -.03), q = axisQ(.3, -.5, .8, 70)}
local right = Grip.frame(HOME, SWORD)
local left = Grip.mirror(right)
-- Le point du manche que la paume tient.
local function at(hold, p) local o = rot(hold.q, p); return v(hold.p.x + o.x, hold.p.y + o.y, hold.p.z + o.z) end
local function onAxis(frame, hold, t) return dist(at(hold, Grip.point(SWORD, t)), frame.c) end

-- 1. Prise d'origine
local h = Grip.settle(right, HOME, SWORD)
check('déjà en place, rien ne bouge', dist(h.p, HOME.p) < 1e-6 and angle(h.q, HOME.q) < .01 and not h.reversed and not h.blade)
check('le milieu de la paume est sur le manche', near(h.t, SWORD.PALM))

-- 2. La main garde son angle autour du manche
local function taken(q, p) return {p = p or HOME.p, q = mul(HOME.q, q)} end
h = Grip.settle(right, taken(axisQ(0, 0, 1, 70)), SWORD)
check('tournée de 70° autour du manche, elle reste tournée de 70°', near(angle(h.q, HOME.q), 70, .5))
check('et le manche reste au creux de la paume', onAxis(right, h, h.t) < 1e-6)
h = Grip.settle(right, taken(axisQ(0, 0, 1, 10)), SWORD)
check('à 10° près, le fil se range bien droit', angle(h.q, HOME.q) < .01)
h = Grip.settle(right, taken(axisQ(1, 0, 0, 35)), SWORD)
check('de travers, la lame se redresse dans la main sans tourner sur elle-même', angle(h.q, HOME.q) < .01)

-- 3. En revers : la pointe du côté du petit doigt, sans angle imposé
h = Grip.settle(right, taken(axisQ(1, 0, 0, 160)), SWORD)
local z = rot(inv(HOME.q), rot(h.q, v(0, 0, 1)))
check('pointe vers le bas : en revers', h.reversed and near(z.z, -1, 1e-6))
check('toujours au creux de la paume', onAxis(right, h, h.t) < 1e-6)
local a, b = Grip.settle(right, taken(axisQ(1, 0, 0, 180)), SWORD), Grip.settle(right, taken(axisQ(0, 1, 0, 180)), SWORD)
check('deux façons de la retourner, deux prises', near(angle(a.q, b.q), 180, .5))
-- Le poignet ne fait jamais plus que redresser la lame : c'est ce qui le tordait en 0.9.20.
for i = 0, 35 do
    local raw = taken(mul(axisQ(0, 0, 1, i * 10), axisQ(1, .3, 0, 25)))
    local got = Grip.settle(right, raw, SWORD)
    check('angle libre ' .. i, angle(got.q, raw.q) < 25 + Grip.SNAP + .5)
end

-- 4. La main glisse le long de l'arme
local function shifted(dz) local o = rot(HOME.q, v(0, 0, -dz)); return {p = v(HOME.p.x + o.x, HOME.p.y + o.y, HOME.p.z + o.z), q = HOME.q} end
h = Grip.settle(right, shifted(-.08), SWORD)
check('prise au pommeau, elle est tenue au pommeau', near(h.t, SWORD.PALM - .08, 1e-6) and not h.blade)
h = Grip.settle(right, shifted(-.50), SWORD)
check('au-delà du pommeau, le bout du manche', near(h.t, SWORD.LOW, 1e-6))
h = Grip.settle(right, shifted(.45), SWORD)
check('prise sur la lame, elle est tenue par la lame', h.blade and near(h.t, SWORD.PALM + .45, .01) and onAxis(right, h, h.t) < 1e-6)
h = Grip.settle(right, shifted(2), SWORD)
check('jamais au-delà de la pointe', near(h.t, SWORD.TOP, 1e-6))
h = Grip.settle(right, shifted(.10), SWORD)
check('sur la garde, la main va au manche', near(h.t, SWORD.HIGH, 1e-6) and not h.blade)
h = Grip.settle(right, shifted(.45), SWORD, {handle = true})
check('lame plantée : le manche seulement', near(h.t, SWORD.HIGH, 1e-6) and not h.blade)
h = Grip.settle(Grip.frame(HOME, KNIFE), shifted(.30), KNIFE)
check('un couteau ne se prend que par le manche', near(h.t, KNIFE.HIGH, 1e-6) and not h.blade)

h = Grip.settle(Grip.frame(HOME, KNIFE), {p = HOME.p, q = mul(HOME.q, axisQ(1, 0, 0, 180))}, KNIFE)
check('un couteau en revers se tient plus près de la garde', h.reversed and h.t <= KNIFE.BACK + 1e-9 and KNIFE.BACK > KNIFE.HIGH)

-- 5. Main gauche : le miroir de la droite
check('même distance à la paume', near(dist(left.c, v(0, 0, 0)), dist(right.c, v(0, 0, 0))) and near(left.c.x, -right.c.x))
local function mirrored(hold)
    -- Une arme vue dans le miroir d'un point : chaque axe change de sens, et le plat reste le même.
    return {p = v(-hold.p.x, -hold.p.y, -hold.p.z), q = mul(hold.q, {i = 1, j = 0, k = 0, r = 0})}
end
local canon = Grip.settle(left, mirrored(HOME), SWORD)
local thumb = rot(canon.q, v(0, 0, 1))
check('à gauche aussi, la pointe sort du côté du pouce', not canon.reversed and near(thumb.x, left.a.x) and near(thumb.z, left.a.z))
check('et le manche est au creux de la paume gauche', dist(at(canon, Grip.point(SWORD, canon.t)), left.c) < 1e-6)

-- 6. Passer d'un repère à l'autre
local slot = {p = v(.01, -.02, .05), q = axisQ(1, 2, 3, 40)}
local local_ = Grip.within(slot, canon)
local back = Grip.join(slot, local_)
check('aller et retour par l emplacement de l arme', dist(back.p, canon.p) < 1e-6 and angle(back.q, canon.q) < .01)
local wrist = Grip.invert(canon)
local unit = Grip.join(canon, wrist)
check('le poignet vu de l arme est l inverse de la prise', dist(unit.p, v(0, 0, 0)) < 1e-6 and angle(unit.q, ID) < .01)

-- 7. Deuxième main : sur le manche, sous la première
local lead = Grip.settle(right, HOME, SWORD)
local messy = {p = v(left.c.x + .06, left.c.y - .05, left.c.z + .04), q = mul(mirrored(HOME).q, axisQ(1, 1, 0, 30))}
local second = Grip.support(left, messy, SWORD, lead.t)
check('la deuxième main est sur le manche, pas à côté', dist(at(second, Grip.point(SWORD, second.t)), left.c) < 1e-6)
check('sous la première, sans la toucher', second.t <= lead.t - .08 and second.t >= SWORD.LOW - 1e-9)
check('une main mal placée ne change pas la place', near(Grip.support(left, mirrored(HOME), SWORD, lead.t).t, second.t, .03))

for _, t in ipairs({SWORD.LOW, -.12, -.08, -.075, -.07, 0, .13, .52, .8}) do
    local support = Grip.support(left, messy, SWORD, t)
    check('appui dans le manche à ' .. t, support.t >= SWORD.LOW and support.t <= SWORD.HIGH
        and math.abs(support.t - t) >= .075 - 1e-8 and onAxis(left, support, support.t) < 1e-6)
    support = Grip.support(left, messy, SWORD, t, true)
    check('appui sur la lame à ' .. t, support.blade and support.t >= SWORD.EDGE and support.t <= SWORD.TOP
        and math.abs(support.t - t) >= Grip.HAND - 1e-8 and onAxis(left, support, support.t) < 1e-6)
end

-- 8. Près de quoi la main se ferme
local P, Q = v(10, 20, 1), axisQ(1, 0, 0, 20)
local function inWorld(t, off) local o = rot(Q, v(off or 0, Grip.point(SWORD, t).y, t)); return v(P.x + o.x, P.y + o.y, P.z + o.z) end
local gap, where = Grip.gap(P, Q, inWorld(-.1, .03), SWORD)
check('à 3 cm du manche', near(gap, .03, 1e-3) and where == 'handle')
gap, where = Grip.gap(P, Q, inWorld(.6, .05), SWORD)
check('à 5 cm de la lame', near(gap, .05, 2e-3) and where == 'blade')
gap, where = Grip.gap(P, Q, inWorld(.15, .05), KNIFE)
check('la lame d un couteau ne compte pas', where == 'handle')
check('mesure illisible : rien', Grip.settle(right, nil, SWORD) == nil and Grip.settle(right, {p = v(0/0, 0, 0), q = ID}, SWORD) == nil
    and Grip.gap(nil, Q, P, SWORD) == nil)
print(('free grip: %d checks passed'):format(count))
