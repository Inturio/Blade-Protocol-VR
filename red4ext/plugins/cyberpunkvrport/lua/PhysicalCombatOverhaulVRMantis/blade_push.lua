-- Lame plantée et lâchée : la main la pousse sans la saisir.
-- La plaie est un pivot. Appuyer sur le manche l'incline, la paume sur le pommeau enfonce la lame jusqu'à la garde.
-- Tout se calcule dans le repère de l'os : la lame continue de suivre le corps.
local Push = {}

Push.GRIP_RADIUS = 0.016        -- m : demi-épaisseur du manche
Push.CLEAR = 0.008              -- m : la main a vraiment quitté le manche
Push.CROSS = 0.10               -- m : une main rapide n'est pas passée de l'autre côté
Push.MARGIN = 0.03              -- m entre la garde et la peau
Push.SINK_RATE = 16             -- 1/s : la chair freine la lame qui s'enfonce
Push.TURN_RATE = 34             -- 1/s : et cède plus vite sur les côtés
Push.ELASTIC = math.rad(4)      -- part que la chair rend quand la main s'en va
Push.RECOIL = 9                 -- 1/s
Push.WALL_CONE = math.rad(5)    -- flexion d'une lame tenue par un mur
Push.WALL_FREQ, Push.WALL_DAMP = 2 * math.pi * 6, 0.09
Push.CONE_SHALLOW, Push.CONE_DEEP = math.rad(40), math.rad(14)
Push.CONE_KNIFE = math.rad(44)
Push.CONE_SKULL = 0.45
Push.POMMEL_ANGLE = 0.5         -- cosinus : au-delà, la paume pousse dans l'axe
Push.CLOSING = 0.25             -- grip : la main se referme sur le manche, elle va le saisir
Push.NEAR = 0.30                -- m entre la paume et le manche : lire les doigts
Push.PALM = 0.045               -- m : sans les doigts, la main est une boule
Push.FEEL_SINK, Push.FEEL_TURN = 0.010, math.rad(1.6) -- pas d'une vibration

Push.log = function() end

local function vec(x, y, z) return {x = x, y = y, z = z} end
local function add(a, b, k) k = k or 1 return {x = a.x + b.x * k, y = a.y + b.y * k, z = a.z + b.z * k} end
local function sub(a, b) return {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z} end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function cross(a, b) return {x = a.y * b.z - a.z * b.y, y = a.z * b.x - a.x * b.z, z = a.x * b.y - a.y * b.x} end
local function len(a) return math.sqrt(dot(a, a)) end
local function unit(a)
    local n = len(a)
    return n > 1e-9 and vec(a.x / n, a.y / n, a.z / n) or nil
end
local function clamp(x, lo, hi) return x < lo and lo or x > hi and hi or x end
local function finite(a)
    return a and a.x == a.x and a.y == a.y and a.z == a.z
        and math.abs(a.x) < 1e6 and math.abs(a.y) < 1e6 and math.abs(a.z) < 1e6
end
local function mul(a, b)
    return {i = a.r * b.i + a.i * b.r + a.j * b.k - a.k * b.j, j = a.r * b.j + a.j * b.r + a.k * b.i - a.i * b.k,
        k = a.r * b.k + a.k * b.r + a.i * b.j - a.j * b.i, r = a.r * b.r - a.i * b.i - a.j * b.j - a.k * b.k}
end
local function inv(q) return {i = -q.i, j = -q.j, k = -q.k, r = q.r} end
local function rot(q, v)
    local u = vec(q.i, q.j, q.k)
    local t = cross(u, v)
    t = vec(t.x * 2, t.y * 2, t.z * 2)
    return add(add(v, t, q.r), cross(u, t))
end
local function angle(a, b) return math.atan2(len(cross(a, b)), dot(a, b)) end
-- Rotation la plus courte de a vers b, deux directions unitaires jamais opposées ici.
local function arc(a, b)
    local c = cross(a, b)
    local q = {i = c.x, j = c.y, k = c.z, r = 1 + dot(a, b)}
    local n = math.sqrt(q.i * q.i + q.j * q.j + q.k * q.k + q.r * q.r)
    return {i = q.i / n, j = q.j / n, k = q.k / n, r = q.r / n}
end
-- b ramenée à `most` radians de a au plus.
local function within(a, b, most)
    if angle(a, b) <= most then return b, false end
    local side = unit(add(b, a, -dot(a, b)))
    if not side then return a, true end
    return add(vec(a.x * math.cos(most), a.y * math.cos(most), a.z * math.cos(most)), side, math.sin(most)), true
end
-- Points les plus proches de deux segments ; t : place sur le second, de 0 à 1.
local function closest(a, b, c, d)
    local u, w, r = sub(b, a), sub(d, c), sub(a, c)
    local uu, ww, uw = math.max(dot(u, u), 1e-9), math.max(dot(w, w), 1e-9), dot(u, w)
    local ur, wr = dot(u, r), dot(w, r)
    local under = uu * ww - uw * uw
    local s = under > 1e-9 and clamp((uw * wr - ur * ww) / under, 0, 1) or 0.5
    local t = (uw * s + wr) / ww
    if t < 0 then t, s = 0, clamp(-ur / uu, 0, 1) elseif t > 1 then t, s = 1, clamp((uw - ur) / uu, 0, 1) end
    return add(a, u, s), add(c, w, t), t
end

-- Profondeur où la garde touche la peau.
function Push.deepest(shape) return shape.TIP.z - shape.HANDLE[2].z - Push.MARGIN end

-- Angle que la chair laisse à la lame : large au bord, serré quand elle est enfoncée, encore moins dans l'os du crâne.
function Push.cone(depth, shape, zone, pinned)
    if pinned then return Push.WALL_CONE end
    local deep = clamp(depth / Push.deepest(shape), 0, 1)
    local most = shape.TIP.z < 0.4 and Push.CONE_KNIFE or Push.CONE_SHALLOW
    return (most + (Push.CONE_DEEP - most) * deep) * (zone == 'Head' and Push.CONE_SKULL or 1)
end

local function begin(s)
    local out = unit(s.outLocal)
    local depth = s.stuck.depth or 0.3
    return {lp = s.lp, lq = s.lq, out = out, dir = out, rest = out, vel = vec(0, 0, 0), depth = depth, deeper = 0,
        entry = add(add(s.lp, rot(s.lq, s.shape.TIP)), out, depth), hands = {}}
end

function Push.tilt(s) return s.push and angle(s.push.out, s.push.dir) or 0 end

-- La main saisit le manche : elle devra le quitter avant de pouvoir le repousser.
function Push.grabbed(s) if s.push then s.push.hands = {} end end

local function pose(p)
    local q = arc(p.out, p.dir)
    return add(add(p.entry, rot(q, sub(p.lp, p.entry))), p.dir, -p.deeper), mul(q, p.lq)
end

-- Sans main dessus, la chair la rappelle un peu ; un mur la fait vibrer.
local function recoil(p, dt, pinned)
    local off = sub(p.dir, p.rest)
    if not pinned then
        if len(off) > 1e-5 then p.dir = unit(add(p.dir, off, -(1 - math.exp(-Push.RECOIL * dt)))) end
        return len(off) > 1e-4
    end
    if len(off) < 2e-4 and len(p.vel) < 0.01 then
        p.dir, p.vel = p.rest, vec(0, 0, 0)
        return false
    end
    local left, w = dt, Push.WALL_FREQ
    while left > 1e-6 do
        local h = math.min(left, 1 / 240)
        off = sub(p.dir, p.rest)
        p.vel = add(add(p.vel, off, -w * w * h), p.vel, -2 * Push.WALL_DAMP * w * h)
        p.dir = unit(add(p.dir, p.vel, h))
        left = left - h
    end
    return true
end

-- s : état de katana_drop (lp, lq, outLocal, shape, stuck.depth). bp, bq : l'os, dans le monde.
-- hands : {side, grip, parts = {{a, b, r}, ...}} dans le monde. o : cone, pinned, room(want) (place devant la pointe).
-- Rend ce qui s'est passé, ou nil si la lame n'a pas bougé et que rien ne la touche.
function Push.step(s, bp, bq, hands, dt, o)
    local p = s.push or begin(s)
    if not p.out then return nil end
    s.push = p
    local back, most = inv(bq), Push.deepest(s.shape)
    local e = {sunk = 0, moved = 0}
    local turned, from = false, p.dir
    local touching = false

    for _, hand in ipairs(hands) do
        local m = p.hands[hand.side]
        if not m then m = {normals = {}} p.hands[hand.side] = m end
        local on, shut = false, (hand.grip or 0) > Push.CLOSING
        -- Un poing fermé d'avance pousse comme une main ouverte.
        if shut and not m.fist then m.clear = false end
        for i, part in ipairs(hand.parts) do
            if finite(part.a) and finite(part.b) then
                local lp, lq = pose(p)
                local h, c, t = closest(rot(back, sub(part.a, bp)), rot(back, sub(part.b, bp)),
                    add(lp, rot(lq, s.shape.POMMEL)), add(lp, rot(lq, s.shape.HANDLE[2])))
                local gap = sub(c, h)
                local away, reach = len(gap), part.r + Push.GRIP_RADIUS
                local n, old = unit(gap), m.normals[i]
                local deep = reach - away
                if m.clear and old and away < Push.CROSS and (not n or dot(n, old) < -0.2) then n, deep = old, reach + away end
                if n then m.normals[i] = n end
                on = on or deep > -Push.CLEAR
                if n and deep > 0 and m.clear then
                    touching = true
                    e.side, e.at = hand.side, add(bp, rot(bq, c))
                    if not m.touching then m.touching, e.touch = true, hand.side end
                    local push = vec(n.x * deep, n.y * deep, n.z * deep)
                    local inward = -dot(push, p.dir)
                    if t < 0.03 and inward > deep * Push.POMMEL_ANGLE then
                        -- Paume sur le pommeau : elle s'enfonce, freinée par la chair.
                        local want = inward * (1 - math.exp(-Push.SINK_RATE * dt))
                        local free = math.min(want, most - p.depth - p.deeper)
                        if o.room then free = math.min(free, o.room(want) or want) end
                        free = math.max(0, free)
                        p.deeper, e.sunk = p.deeper + free, e.sunk + free
                        if free < want * 0.5 then
                            e.limit = true
                            e.strain = rot(bq, vec(-p.dir.x * inward, -p.dir.y * inward, -p.dir.z * inward))
                        end
                    else
                        local side = add(push, p.dir, inward)
                        local arm = sub(c, p.entry)
                        local lever = dot(arm, arm)
                        if lever > 0.0016 and len(side) > 1e-5 then
                            local spin = cross(arm, side)
                            local k = (1 - math.exp(-Push.TURN_RATE * dt)) / lever
                            local stopped
                            p.dir, stopped = within(p.out, unit(add(p.dir, cross(spin, p.dir), k)), o.cone)
                            p.vel, turned = vec(0, 0, 0), true
                            if stopped then
                                e.limit = true
                                e.strain = rot(bq, side)
                            end
                        end
                    end
                end
            end
        end
        if not on then m.clear, m.touching, m.fist = true, nil, shut end
    end

    if touching then
        if not o.pinned then p.rest = within(p.dir, p.rest, Push.ELASTIC) end
    elseif not recoil(p, dt, o.pinned) then
        return nil
    end
    e.moved = turned and angle(from, p.dir) or 0
    s.lp, s.lq = pose(p)
    s.outLocal, s.stuck.depth = p.dir, p.depth + p.deeper
    e.depth, e.tilt = s.stuck.depth, angle(p.out, p.dir)
    e.axis = rot(bq, vec(-p.dir.x, -p.dir.y, -p.dir.z))
    e.entry = add(bp, rot(bq, p.entry))
    return e
end

-- Os du port : poignet, base de l'index, du majeur, de l'auriculaire, puis leurs dernières phalanges.
Push.BONES = {{23, 46, 47, 49, 65, 66, 68}, {24, 51, 52, 54, 69, 70, 72}}
Push.WRIST_GAP = 0.06           -- m : les os et la paume suivie doivent parler de la même main

-- n : here(), toModel(point), dirToModel(dir), bone(index) (x, y, z, w). Rend parts(side, poignet) dans le monde.
function Push.reader(n)
    return function(side, palm)
        local here = n.here()
        local o = n.toModel(here)
        if not (finite(o) and (o.w or 0) >= 0.5) then return nil end
        local x, y, z = n.dirToModel(vec(1, 0, 0)), n.dirToModel(vec(0, 1, 0)), n.dirToModel(vec(0, 0, 1))
        local p = {}
        for i, index in ipairs(Push.BONES[side]) do
            local b = n.bone(index)
            if not (finite(b) and (b.w or 0) >= 0.5) then return nil end
            local d = sub(b, o)
            p[i] = add(here, vec(dot(d, x), dot(d, y), dot(d, z)))
        end
        if len(sub(p[1], palm)) > Push.WRIST_GAP then return nil end
        local function finger(from, to)
            local way = unit(sub(to, from))
            return {a = from, b = way and add(to, way, 0.018) or to, r = 0.010}
        end
        return {{a = add(p[1], sub(p[3], p[1]), 0.45), b = p[3], r = 0.030}, {a = p[2], b = p[4], r = 0.017},
            finger(p[2], p[5]), finger(p[3], p[6]), finger(p[4], p[7])}
    end
end

-- deps : palm(side) (point du monde), grip(side) (0 à 1), parts(side, palm) (os de la main : {{a, b, r}, ...}), ray(a, b) (décor),
--   haptic(side, amp, ms), felt(e, now) (le corps : sang, blessure, recul).
function Push.new(deps)
    local m = {deps = deps}

    local function feel(p, e)
        if e.touch then
            deps.haptic(e.touch, 0.30, 22)
            p.sunk, p.turned = 0, 0
        end
        if not e.side then return end
        p.pulse = (p.pulse or 0) + e.sunk / Push.FEEL_SINK + e.moved / Push.FEEL_TURN
        if e.limit and not p.limited then
            deps.haptic(e.side, 0.65, 40)
            p.pulse = 0
        elseif p.pulse >= 1 then
            deps.haptic(e.side, math.min(0.55, 0.16 + 0.10 * p.pulse), 18)
            p.pulse = 0
        end
        p.limited = e.limit
    end

    -- s : état de katana_drop, lame plantée et lâchée. bp, bq : l'os, ou le monde pour une lame clouée.
    function m:tick(s, bp, bq, dt, now)
        local st = s.stuck
        local low = add(bp, rot(bq, add(s.lp, rot(s.lq, s.shape.POMMEL))))
        local high = add(bp, rot(bq, add(s.lp, rot(s.lq, s.shape.HANDLE[2]))))
        local hands, near = {}, false
        for side = 1, 2 do
            local palm = deps.palm(side)
            if finite(palm) then
                local on = closest(palm, palm, low, high)
                local _, c = closest(palm, palm, low, high)
                local close = len(sub(c, on)) < Push.NEAR
                local bones = close and deps.parts(side, palm) or nil
                hands[#hands + 1] = {side = side, grip = deps.grip(side),
                    parts = close and (bones or {{a = palm, b = palm, r = Push.PALM}}) or {}}
                near = near or close
                -- Une main qui s'approche, une fois par approche : de quoi comprendre un contact manqué.
                if close and not (m.seen and m.seen[side]) then
                    Push.log(('event=blade_push_near side=%d gap_cm=%.0f fingers=%s grip=%.2f'):format(
                        side, len(sub(c, on)) * 100, tostring(bones ~= nil), deps.grip(side) or 0))
                end
                m.seen = m.seen or {}
                m.seen[side] = close or nil
            end
        end
        if not (near or s.push) then return end
        local e = Push.step(s, bp, bq, hands, dt, {
            pinned = st.pinned,
            cone = math.max(Push.cone(st.depth or 0.3, s.shape, st.bone, st.pinned), Push.tilt(s)),
            room = function(want)
                if st.pinned then return 0 end
                local tip = add(bp, rot(bq, add(s.lp, rot(s.lq, s.shape.TIP))))
                local ahead = unit(rot(bq, s.outLocal))
                local hit = deps.ray(add(tip, ahead, 0.05), add(tip, ahead, -want - 0.02))
                return hit and math.max(0, dot(sub(tip, hit.point), ahead) - 0.004) or want
            end,
        })
        local p = s.push
        if not (e and p) then
            if p and p.felt then
                p.felt = nil
                Push.log(('event=blade_push_end depth_cm=%.1f tilt_deg=%.0f'):format((st.depth or 0) * 100, math.deg(Push.tilt(s))))
            end
            return
        end
        if e.touch then
            p.felt = true
            Push.log(('event=blade_push side=%d depth_cm=%.1f tilt_deg=%.0f pinned=%s'):format(
                e.touch, (st.depth or 0) * 100, math.deg(e.tilt), tostring(st.pinned == true)))
        end
        feel(p, e)
        if e.side then deps.felt(e, now) end
    end

    return m
end

return Push
