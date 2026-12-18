-- Prise libre d'une lame : la main se ferme où elle est et dans le sens où elle est.
-- Seuls deux défauts sont repris : le manche rejoint le creux de la paume, et la lame s'aligne sur l'axe du poing.
-- L'angle autour du manche, le sens et la hauteur de la prise restent ceux de la vraie main.
-- Une prise `{p, q}` est la pose de l'arme vue de l'os de la main. Repère de l'arme : +Z vers la pointe, Y le fil.
local Grip = {}

Grip.SNAP = 15            -- degrés : fil presque droit, il se range droit
-- PALM : milieu de la paume en prise normale. LOW, HIGH : où elle peut se fermer sur le manche, BACK : au plus haut en revers.
-- EDGE, TOP : sur la lame.
Grip.SWORD = {PALM = -.035, LOW = -.15, HIGH = 0, BACK = 0, EDGE = .13, TOP = .80, TIP = .878, CURVE = -.0382, HANDLE = {-.18, .05}}
Grip.KNIFE = {PALM = -.040, LOW = -.055, HIGH = -.030, BACK = -.004, TIP = .205, CURVE = -.01, HANDLE = {-.09, .01}}
Grip.SLIP = .03           -- m : même hauteur que d'habitude
Grip.HAND = .08           -- m : largeur d'un poing, entre deux mains sur le même manche

local function vec(x, y, z) return {x = x, y = y, z = z} end
local function add(a, b, s) s = s or 1; return vec(a.x + b.x * s, a.y + b.y * s, a.z + b.z * s) end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function cross(a, b) return vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) end
local function len(v) return math.sqrt(dot(v, v)) end
local function clamp(x, lo, hi) return x < lo and lo or x > hi and hi or x end
local function finite(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and math.abs(v.x) < 1e6 and math.abs(v.y) < 1e6 and math.abs(v.z) < 1e6
end
local function mul(a, b)
    return {i = a.r * b.i + a.i * b.r + a.j * b.k - a.k * b.j,
        j = a.r * b.j + a.j * b.r + a.k * b.i - a.i * b.k,
        k = a.r * b.k + a.k * b.r + a.i * b.j - a.j * b.i,
        r = a.r * b.r - a.i * b.i - a.j * b.j - a.k * b.k}
end
local function inv(q) return {i = -q.i, j = -q.j, k = -q.k, r = q.r} end
local function norm(q)
    if not (q and type(q.i) == 'number' and type(q.j) == 'number' and type(q.k) == 'number' and type(q.r) == 'number') then return nil end
    local n = math.sqrt(q.i * q.i + q.j * q.j + q.k * q.k + q.r * q.r)
    if not (n > 0.5 and n < 1.5) then return nil end
    return {i = q.i / n, j = q.j / n, k = q.k / n, r = q.r / n}
end
local function rot(q, v)
    local u = vec(q.i, q.j, q.k)
    local t = cross(u, v)
    t = vec(t.x * 2, t.y * 2, t.z * 2)
    return add(add(v, t, q.r), cross(u, t))
end
-- Plus petite rotation qui amène `a` sur `b`, unitaires. Opposés : demi-tour autour de `side`.
local function arc(a, b, side)
    local c = cross(a, b)
    local w = 1 + dot(a, b)
    if w < 1e-6 then return {i = side.x, j = side.y, k = side.z, r = 0} end
    return norm({i = c.x / math.sqrt(2 * w), j = c.y / math.sqrt(2 * w), k = c.z / math.sqrt(2 * w), r = math.sqrt(w / 2)})
end
Grip.rot, Grip.mul, Grip.inv, Grip.norm, Grip.finite = rot, mul, inv, norm, finite

-- L'axe de l'arme à la hauteur `t` : droit au manche, courbe sur la lame.
function Grip.point(shape, t)
    return vec(0, t > 0 and shape.CURVE * (t / shape.TIP) ^ 2 or 0, t)
end

local function posed(hold)
    local q = hold and norm(hold.q)
    if q and finite(hold.p) then return {p = vec(hold.p.x, hold.p.y, hold.p.z), q = q} end
end

-- Creux de la paume, axe du poing (du côté du pouce) et direction du fil, lus sur la prise d'origine.
function Grip.frame(home, shape)
    home = posed(home)
    if not home then return nil end
    return {c = add(home.p, rot(home.q, Grip.point(shape, shape.PALM))), a = rot(home.q, vec(0, 0, 1)), e = rot(home.q, vec(0, 1, 0))}
end

-- Les os des deux mains sont le reflet l'un de l'autre par un point.
function Grip.mirror(f)
    local function back(v) return vec(-v.x, -v.y, -v.z) end
    return f and {c = back(f.c), a = back(f.a), e = back(f.e)} or nil
end

function Grip.join(a, b) return {p = add(a.p, rot(a.q, b.p)), q = norm(mul(a.q, b.q))} end
function Grip.invert(a) local q = inv(a.q); return {p = rot(q, vec(-a.p.x, -a.p.y, -a.p.z)), q = q} end
function Grip.within(a, b) return Grip.join(Grip.invert(a), b) end

-- Arme droite dans le poing, dans le sens où la main l'a saisie.
local function straight(f, raw)
    local along = rot(raw.q, vec(0, 0, 1))
    local reversed = dot(along, f.a) < 0
    local axis = reversed and vec(-f.a.x, -f.a.y, -f.a.z) or f.a
    local q = norm(mul(arc(along, axis, f.e), raw.q))
    local edge = rot(q, vec(0, 1, 0))
    local wanted = dot(edge, f.e) < 0 and vec(-f.e.x, -f.e.y, -f.e.z) or f.e
    if dot(edge, wanted) > math.cos(math.rad(Grip.SNAP)) then q = norm(mul(arc(edge, wanted, axis), q)) end
    return q, reversed
end

local function seated(f, shape, q, t) return add(f.c, rot(q, Grip.point(shape, t)), -1) end

-- La prise à donner à une arme vue en `raw` au moment où la main se ferme. `only.handle` : pas par la lame.
function Grip.settle(f, raw, shape, only)
    raw = posed(raw)
    if not (f and raw) then return nil end
    local q, reversed = straight(f, raw)
    local t = rot(inv(raw.q), add(f.c, raw.p, -1)).z
    local blade = shape.TOP ~= nil and not (only and only.handle) and t > (shape.HANDLE[2] + shape.EDGE) / 2 + .02
    if blade then t = clamp(t, shape.EDGE, shape.TOP) else t = clamp(t, shape.LOW, reversed and shape.BACK or shape.HIGH) end
    return {p = seated(f, shape, q, t), q = q, t = t, reversed = reversed, blade = blade or false}
end

-- La prise d'origine, à la largeur d'un doigt près.
function Grip.natural(f, hold, shape)
    return not hold.blade and math.abs(hold.t - shape.PALM) < Grip.SLIP and dot(rot(hold.q, vec(0, 0, 1)), f.a) > .9999
        and dot(rot(hold.q, vec(0, 1, 0)), f.e) > .9999
end

-- Garder la prise en dessous du premier poing si possible, au-dessus s'il est au pommeau.
-- Sur la lame, garder le côté que la main a choisi. Au milieu exact d'un manche de 15 cm,
-- le plus grand écart possible est de 7,5 cm.
function Grip.support(f, raw, shape, lead, blade)
    raw = posed(raw)
    if not (f and raw) then return nil end
    local q, reversed = straight(f, raw)
    local t = rot(inv(raw.q), add(f.c, raw.p, -1)).z
    local lo, hi = shape.LOW, shape.HIGH
    if blade and shape.TOP then lo, hi = shape.EDGE, shape.TOP else blade = false end
    local below, above = lead - Grip.HAND, lead + Grip.HAND
    if below >= lo and not (blade and t > lead and above <= hi) then
        t = clamp(t, lo, math.min(hi, below))
    elseif above <= hi then
        t = clamp(t, math.max(lo, above), hi)
    else
        t = lead - lo >= hi - lead and lo or hi
    end
    return {p = seated(f, shape, q, t), q = q, t = t, reversed = reversed, blade = blade}
end

-- Distance d'un point du monde au manche, ou à la lame si elle est plus proche et se prend.
function Grip.gap(p, q, hand, shape)
    q = norm(q)
    if not (finite(p) and q and finite(hand)) then return nil end
    local at = rot(inv(q), add(hand, p, -1))
    local function far(lo, hi) return len(add(at, Grip.point(shape, clamp(at.z, lo, hi)), -1)) end
    local handle = far(shape.HANDLE[1], shape.HANDLE[2])
    if shape.TOP then
        local blade = far(shape.EDGE, shape.TOP + .04)
        if blade < handle then return blade, 'blade' end
    end
    return handle, 'handle'
end

return Grip
