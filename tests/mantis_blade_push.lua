-- Lame plantée et lâchée, poussée à main ouverte. Géométrie pure, hors jeu.
local path = arg and arg[1] or 'red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis'
package.path = path .. '/?.lua;' .. package.path
local Drop = require('katana_drop')
local Push = dofile(path .. '/blade_push.lua')
local count = 0
local function check(name, ok) count = count + 1; if not ok then error('FAILED: ' .. name, 2) end end
local function v(x, y, z) return {x = x, y = y, z = z} end
local function add(a, b, k) k = k or 1 return v(a.x + b.x * k, a.y + b.y * k, a.z + b.z * k) end
local function sub(a, b) return add(a, b, -1) end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function len(a) return math.sqrt(dot(a, a)) end
local HZ, ID = 1 / 45, {i = 0, j = 0, k = 0, r = 1}
-- Lame horizontale, pointe vers +Y : le +Z du modèle devient +Y.
local LYING = {i = -math.sin(math.pi / 4), j = 0, k = 0, r = math.cos(math.pi / 4)}

local s, bp, bq, opts
local function plant(shape, depth, pinned, turn)
    shape = shape or Drop.KATANA
    depth = depth or .40
    bp, bq = v(0, 1.5, 1.2), turn or ID
    -- Plaie en (0, 1.4, 1.2).
    local entry = v(0, 1.4, 1.2)
    local tip = add(entry, v(0, 1, 0), depth)
    local p = sub(tip, Drop.rot(LYING, shape.TIP))
    local back = Drop.inv(bq)
    s = {shape = shape, mode = 'stuck', stuck = {depth = depth, pinned = pinned}, lp = Drop.rot(back, sub(p, bp)),
        lq = Drop.mul(back, LYING), outLocal = Drop.rot(back, v(0, -1, 0))}
    opts = {pinned = pinned, cone = Push.cone(depth, shape, 'Chest', pinned)}
    return entry
end
local function world(p) return add(bp, Drop.rot(bq, p)) end
local function pose() return world(s.lp), Drop.mul(bq, s.lq) end
local function at(point) local p, q = pose() return add(p, Drop.rot(q, point)) end
local function palm(p, side) return {side = side or 2, parts = {{a = add(p, v(-.04, 0, 0)), b = add(p, v(.04, 0, 0)), r = .031}}} end
local function step(p, side) return Push.step(s, bp, bq, {palm(p, side)}, HZ, opts) end
-- Trajet régulier de la main ; rend la somme de ce qui s'est passé.
local function go(from, to, seconds)
    local all = {sunk = 0, moved = 0, touches = 0}
    local n = math.max(1, math.floor(seconds / HZ + .5))
    for i = 1, n do
        local e = step(add(from, sub(to, from), i / n))
        if e then
            all.sunk, all.moved, all.last = all.sunk + e.sunk, all.moved + e.moved, e
            all.limit, all.strain = all.limit or e.limit, e.strain or all.strain
            if e.touch then all.touches = all.touches + 1 end
        end
    end
    return all
end
-- Distance de la plaie à la droite de la lame.
local function offEntry(entry)
    local p, tip = at(v(0, s.shape.TIP.y, 0)), at(s.shape.TIP)
    local d = sub(tip, p)
    local k = dot(sub(entry, p), d) / dot(d, d)
    return len(sub(entry, add(p, d, k)))
end

-- 1. Loin du manche, rien ne bouge
plant()
local before = at(s.shape.POMMEL)
check('loin, rien', step(v(0, .6, 2)) == nil and len(sub(at(s.shape.POMMEL), before)) < 1e-9)

-- 2. Appuyer sur le manche par-dessus l'abaisse, en pivotant autour de la plaie
local entry = plant()
local mid = at(v(0, 0, -.06))
local done = go(add(mid, v(0, 0, .20)), add(mid, v(0, 0, -.06)), .6)
check('le manche descend sous la main', at(v(0, 0, -.06)).z < mid.z - .06)
check('la pointe remonte de l autre côté', at(s.shape.TIP).z > 1.2 + .02)
check('la lame passe toujours par la plaie', offEntry(entry) < .002)
check('sans entrer ni sortir', math.abs(s.stuck.depth - .40) < 1e-6 and done.sunk == 0)
check('un seul contact annoncé', done.touches == 1 and done.moved > math.rad(5))
check('la main ne traverse pas le manche', at(v(0, 0, -.06)).z <= mid.z - .06 - .02)

-- 3. Par-dessous, elle le relève ; de côté, elle l'écarte
plant(); mid = at(v(0, 0, -.06))
go(add(mid, v(0, 0, -.20)), add(mid, v(0, 0, .06)), .6)
check('le manche monte', at(v(0, 0, -.06)).z > mid.z + .06)
plant(); mid = at(v(0, 0, -.06))
local flat = {side = 2, parts = {{a = v(0, 0, 0), b = v(0, 0, 0), r = .031}}}
for i = 0, 30 do
    local p = add(mid, v(.20 - .26 * i / 30, 0, 0))
    flat.parts[1] = {a = add(p, v(0, 0, -.04)), b = add(p, v(0, 0, .04)), r = .031}
    Push.step(s, bp, bq, {flat}, HZ, opts)
end
check('le manche part de côté', at(v(0, 0, -.06)).x < mid.x - .06 and math.abs(at(v(0, 0, -.06)).z - mid.z) < .01)

-- 4. La main qui vient de lâcher est encore sur le manche : elle ne pousse qu'après l'avoir quitté
plant(); mid = at(v(0, 0, -.06))
go(mid, add(mid, v(0, 0, -.03)), .2)
check('au lâcher, rien ne bouge', len(sub(at(v(0, 0, -.06)), mid)) < 1e-9)
go(add(mid, v(0, 0, -.03)), add(mid, v(0, 0, .20)), .3)
check('la main qui s en va n emporte rien', len(sub(at(v(0, 0, -.06)), mid)) < 1e-9)
go(add(mid, v(0, 0, .20)), add(mid, v(0, 0, -.02)), .3)
check('revenue, elle pousse', at(v(0, 0, -.06)).z < mid.z - .02)

-- 5. Paume sur le pommeau : la lame s'enfonce jusqu'à la garde, jamais plus
entry = plant()
local pommel = at(s.shape.POMMEL)
done = go(add(pommel, v(0, -.20, 0)), add(pommel, v(0, .10, 0)), .8)
check('la lame s enfonce', done.sunk > .04 and math.abs(s.stuck.depth - .40 - done.sunk) < 1e-6)
check('le pommeau suit la paume', at(s.shape.POMMEL).y > pommel.y + .04 and offEntry(entry) < .002)
go(add(pommel, v(0, .10, 0)), add(pommel, v(0, .80, 0)), 2)
check('la garde arrête la course', math.abs(s.stuck.depth - Push.deepest(s.shape)) < .002)
check('la garde reste devant la plaie', at(s.shape.HANDLE[2]).y < entry.y)
entry = plant(Drop.KNIFE, .10)
pommel = at(s.shape.POMMEL)
go(add(pommel, v(0, -.20, 0)), add(pommel, v(0, .20, 0)), .8)
check('un couteau s enfonce aussi jusqu à la garde', s.stuck.depth > .16 and s.stuck.depth <= Push.deepest(Drop.KNIFE) + 1e-6)

-- 6. Le décor derrière le corps arrête la pointe
plant(); opts.room = function(want) return math.min(want, math.max(0, .44 - s.stuck.depth)) end
pommel = at(s.shape.POMMEL)
done = go(add(pommel, v(0, -.20, 0)), add(pommel, v(0, .20, 0)), .8)
check('la pointe s arrête au mur', s.stuck.depth <= .441 and s.stuck.depth > .43 and done.limit)

-- 7. La chair ne laisse pas la lame tourner sans fin ; plus elle est profonde, moins elle tourne
plant(); mid = at(v(0, 0, -.06))
done = go(add(mid, v(0, 0, .20)), add(mid, v(0, 0, -.30)), 1.2)
local lean = Push.tilt(s)
check('butée angulaire', lean <= opts.cone + 1e-6 and lean > opts.cone - .02 and done.limit)
check('la poussée en trop va au corps, vers le bas', done.strain and done.strain.z < 0)
check('profonde, elle tourne moins', Push.cone(.70, Drop.KATANA) < Push.cone(.20, Drop.KATANA))
check('dans le crâne aussi', Push.cone(.20, Drop.KATANA, 'Head') < Push.cone(.20, Drop.KATANA, 'Chest'))

-- 8. Lâchée, elle reste où on l'a mise, à peine rappelée par la chair
plant(); mid = at(v(0, 0, -.06))
go(add(mid, v(0, 0, .20)), add(mid, v(0, 0, -.06)), .6)
local pressed = Push.tilt(s)
for _ = 1, 45 do Push.step(s, bp, bq, {palm(v(0, 0, 3))}, HZ, opts) end
check('elle garde sa nouvelle place', Push.tilt(s) > pressed - Push.ELASTIC - .01 and Push.tilt(s) < pressed)

-- 9. Dans un mur, elle fléchit puis vibre et revient
plant(nil, .40, true); mid = at(v(0, 0, -.06))
go(add(mid, v(0, 0, .20)), add(mid, v(0, 0, -.10)), .5)
check('tenue par le mur, elle fléchit à peine', Push.tilt(s) > .02 and Push.tilt(s) <= Push.WALL_CONE + 1e-6)
pommel = at(s.shape.POMMEL)
local low, high = 0, 0
for _ = 1, 90 do
    Push.step(s, bp, bq, {palm(v(0, 0, 3))}, HZ, opts)
    local z = at(v(0, 0, -.06)).z - mid.z
    low, high = math.min(low, z), math.max(high, z)
end
check('elle vibre des deux côtés', low < -.002 and high > .002)
check('puis retrouve sa place', math.abs(at(v(0, 0, -.06)).z - mid.z) < .001)
plant(nil, .40, true); opts.room = function() return 0 end
pommel = at(s.shape.POMMEL)
go(add(pommel, v(0, -.20, 0)), add(pommel, v(0, .10, 0)), .5)
check('clouée, elle ne s enfonce plus', s.stuck.depth == .40)

-- 10. Geste vif : la main ne passe pas de l'autre côté du manche
plant(); mid = at(v(0, 0, -.06))
go(add(mid, v(0, 0, .20)), add(mid, v(0, 0, -.07)), .09)
check('gifle sur le manche', at(v(0, 0, -.06)).z < mid.z - .05)

-- 11. Le corps bouge ou tourne : la lame suit l'os, et le même geste marche
local turn = {i = 0, j = 0, k = math.sin(.4), r = math.cos(.4)}
entry = plant(nil, .40, false, turn); mid = at(v(0, 0, -.06))
go(add(mid, v(0, 0, .20)), add(mid, v(0, 0, -.06)), .6)
check('corps tourné, même geste', at(v(0, 0, -.06)).z < mid.z - .06 and offEntry(entry) < .002)
local here = Push.tilt(s)
bp = add(bp, v(.3, .2, 0))
Push.step(s, bp, bq, {palm(v(0, 0, 3))}, HZ, opts)
check('le corps parti, la lame part avec lui', math.abs(Push.tilt(s) - here) < Push.ELASTIC)

-- 12. Une main invalide ou absente ne casse rien
plant(); check('sans main', Push.step(s, bp, bq, {}, HZ, opts) == nil)
check('main illisible', Push.step(s, bp, bq, {{side = 1, parts = {{a = v(0 / 0, 0, 0), b = v(0, 0, 0), r = .03}}}}, HZ, opts) == nil)
check('deux mains à la fois', Push.step(s, bp, bq, {palm(v(0, 0, 3), 1), palm(v(0, 0, 3), 2)}, HZ, opts) == nil)
-- 13. Branchée sur la lame lâchée : le vrai suivi de katana_drop
local pulses, felt, placed, withdrawn, wall, grips = {}, {}, {}, {}, nil, {0, 0}
local hands = {nil, v(0, .6, 2)}
local body = {p = v(0, 1.5, 1.2), q = ID}
local push = Push.new({
    palm = function(side) return hands[side] end,
    grip = function(side) return grips[side] end,
    parts = function(side) return palm(hands[side], side).parts end,
    ray = function(a, b)
        if wall and a.y < wall and b.y > wall then return {point = v(a.x, wall, a.z), normal = v(0, -1, 0)} end
    end,
    haptic = function(side, amp, ms) pulses[#pulses + 1] = {side = side, amp = amp} end,
    felt = function(e, now) felt[#felt + 1] = e end,
})
local weapon = {p = v(0, 1.4 + .40 - .878, 1.2 - .038), q = LYING, lp = v(0, 0, 0), lq = ID}
local deps = {
    pose = function(w) return w.p, w.q end, getLocal = function(w) return w.lp, w.lq end,
    setLocal = function(w, p, q) w.lp, w.lq, w.sets = p, q, (w.sets or 0) + 1 return true end,
    detach = function() return true end, attach = function() return true end, stick = function() return true end,
    place = function(w, p, q) w.p, w.q = p, q placed[#placed + 1] = p return true end,
    bone = function() return body.p, body.q end, ray = function() end, haptic = function() end,
    withdraw = function(_, how) withdrawn[#withdrawn + 1] = how end,
    push = function(...) return push:tick(...) end,
}
local drop = Drop.new(deps)
local clock = 10
local function frame()
    clock = clock + HZ
    return drop:update(clock, {nil, hands[2] and {p = hands[2], grip = grips[2]}}, v(0, 0, 0))
end
local function sweep(side, from, to, seconds)
    local n = math.floor(seconds / HZ + .5)
    for i = 1, n do hands[side] = add(from, sub(to, from), i / n) frame() end
end
assert(drop:let(clock, 2, weapon, {npc = {}, bone = 'Chest', axis = v(0, 1, 0), depth = .40, dead = true}))
local st = drop.s
check('lame lâchée dans le corps, portée par l os', st.mode == 'stuck' and st.carried)
local grip = add(st.p, Drop.rot(st.q, v(0, 0, -.06)))
frame(); local still = weapon.lp
for _ = 1, 5 do frame() end
check('sans main, la lame ne bouge pas', len(sub(weapon.lp, still)) < 1e-9 and #felt == 0)
sweep(2, add(grip, v(0, 0, .25)), add(grip, v(0, 0, -.05)), .6)
local lowered = add(st.p, Drop.rot(st.q, v(0, 0, -.06)))
check('la main ouverte abaisse le manche', lowered.z < grip.z - .05)
check('l arme du jeu suit', len(sub(weapon.lp, still)) > .02 and len(sub(weapon.lp, st.lp)) < 1e-9)
check('la main le sent, le corps aussi', #pulses > 2 and pulses[1].side == 2 and #felt > 5 and felt[#felt].side == 2)
check('elle reste lâchée', drop.s == st and st.mode == 'stuck')

-- 14. Saisie ensuite par le grip : la traction part de sa nouvelle place
hands[2], grips[2] = lowered, 1
frame()
check('elle se saisit là où elle est', st.mode == 'pull')
check('la main refermée ne la pousse plus', len(sub(add(st.p, Drop.rot(st.q, v(0, 0, -.06))), lowered)) < .02)
local out = Drop.rot(body.q, st.outLocal)
for i = 1, 40 do hands[2] = add(lowered, out, .012 * i) frame() if drop.s.mode ~= 'pull' then break end end
check('et sort dans son nouvel axe', withdrawn[1] == 'extracted')

-- 15. L'autre main peut appuyer sur le pommeau, jusqu'au mur derrière le corps
drop = Drop.new(deps)
weapon = {p = v(0, 1.4 + .40 - .878, 1.2 - .038), q = LYING, lp = v(0, 0, 0), lq = ID}
hands, grips, wall, pulses, felt = {v(0, -.3, 1.2), v(0, .6, 2)}, {0, 0}, 1.9, {}, {}
assert(drop:let(clock, 2, weapon, {npc = {}, bone = 'Chest', axis = v(0, 1, 0), depth = .40, dead = true}))
st = drop.s
local knob = add(st.p, Drop.rot(st.q, Drop.KATANA.POMMEL))
sweep(1, add(knob, v(0, -.2, 0)), add(knob, v(0, .20, 0)), .8)
local tip = add(st.p, Drop.rot(st.q, Drop.KATANA.TIP))
check('la main gauche l enfonce jusqu au mur', st.stuck.depth > .48 and tip.y < 1.9 and tip.y > 1.88)
check('vibration dans la main qui pousse', pulses[1] and pulses[1].side == 1)

-- 16. Clouée au mur : elle fléchit, jamais plus profond
drop = Drop.new(deps)
weapon = {p = v(0, 1.4 + .40 - .878, 1.2 - .038), q = LYING, lp = v(0, 0, 0), lq = ID}
hands, wall = {v(0, -.3, 1.2), v(0, .6, 2)}, nil
assert(drop:let(clock, 2, weapon, {npc = {}, bone = 'Chest', axis = v(0, 1, 0), depth = .40, dead = true, pinned = true}))
st = drop.s
sweep(1, add(knob, v(0, -.2, 0)), add(knob, v(0, .20, 0)), .8)
check('clouée, rien ne bouge en profondeur', st.stuck.depth == .40)

hands, grips = {v(0, -.3, 1.2), v(0, .6, 2)}, {1, 0}
frame()
sweep(1, add(knob, v(0, .1, -.2)), add(knob, v(0, .1, .05)), .5)
check('un poing fermé d avance pousse aussi', Push.tilt(st) > .01)
grips[1] = 0

-- 17. Une main perdue par le suivi, puis des os illisibles
hands[1] = nil; frame()
push.deps.parts = function() return nil end
drop = Drop.new(deps)
weapon = {p = v(0, 1.4 + .40 - .878, 1.2 - .038), q = LYING, lp = v(0, 0, 0), lq = ID}
assert(drop:let(clock, 2, weapon, {npc = {}, bone = 'Chest', axis = v(0, 1, 0), depth = .40, dead = true}))
st = drop.s
sweep(2, add(grip, v(0, 0, .30)), add(grip, v(0, 0, -.05)), .6)
check('sans les doigts, la paume suffit', add(st.p, Drop.rot(st.q, v(0, 0, -.06))).z < grip.z - .05)

-- 18. Les os de la main, lus dans le repère du corps de V tourné et loin de l'origine
local feet, yaw = v(-1420, 1230, 18), 2.1
local function toModel(p) local d = sub(p, feet) return v(d.x * math.cos(yaw) - d.y * math.sin(yaw), d.x * math.sin(yaw) + d.y * math.cos(yaw), d.z) end
local real = {[24] = v(0, 0, 1.1), [51] = v(.03, .085, 1.1), [52] = v(.01, .09, 1.1), [54] = v(-.03, .075, 1.1),
    [69] = v(.03, .15, 1.1), [70] = v(.01, .16, 1.1), [72] = v(-.03, .13, 1.1)}
local shift, missing = v(0, 0, 0), nil
local read = Push.reader({
    here = function() return add(feet, v(.2, .1, 0)) end,
    toModel = function(p) local m = toModel(p) m.w = 1 return m end,
    dirToModel = function(d) return toModel(add(feet, d)) end,
    bone = function(i) local m = toModel(add(feet, real[i])) m.w = i == missing and 0 or 1 return m end,
})
local wrist = add(feet, real[24])
local parts = read(2, wrist)
check('cinq morceaux : paume, phalanges, trois doigts', parts and #parts == 5)
check('la paume est entre le poignet et le majeur', len(sub(parts[1].b, add(feet, real[52]))) < 1e-6
    and len(sub(parts[1].a, wrist)) > .02 and len(sub(parts[1].a, wrist)) < .07)
check('les doigts vont jusqu au bout', len(sub(parts[3].b, parts[3].a)) > .075 and len(sub(parts[3].b, parts[3].a)) < .10)
check('une main lue ailleurs est refusée', read(2, add(wrist, v(.2, 0, 0))) == nil)
missing = 70
check('un doigt manquant aussi', read(2, wrist) == nil)
print(('Blade push: %d checks passed'):format(count))
