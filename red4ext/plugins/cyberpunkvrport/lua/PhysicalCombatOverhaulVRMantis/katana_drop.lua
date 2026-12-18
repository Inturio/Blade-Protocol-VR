-- Katana tenu comme les armes à feu du port 0.3.0 : il reste en main tant que le grip est serré.
-- Grip relâché, il tombe, reste au sol ou dans un corps, et se reprend par la poignée.
-- C'est la vraie arme équipée qui est détachée de la main.
-- Elle reste dans l'inventaire : perdue ou trop loin, elle est rangée par le jeu.
local Grip = require('free_grip')
local Drop = {}

Drop.ENABLED = true
Drop.GRIP_ON, Drop.GRIP_OFF = 0.60, 0.40
Drop.GRIP_FREE = 0.15       -- en dessous, la main est ouverte : l'arme part dans l'image
Drop.GRIP_SETTLE = 0.05     -- s entre les deux seuils : un grip mou n'est pas encore un relâchement
Drop.HOLSTER_NEAR = 0.34    -- m autour de l'étui, où le port range l'arme lui-même (à 0,22 m)
Drop.SINK_TIME = 0.09       -- s pour finir d'entrer dans le mur au lâcher
Drop.HOLSTER_WAIT = 0.50    -- s laissées au port pour la ranger, avant qu'elle tombe quand même
Drop.DRAW_TIME = 2.0        -- s entre le grip serré à l'étui et l'arme en main
Drop.HOLSTER = {x = 0.20, y = 0.10, z = 0.95} -- m depuis les pieds : hanche opposée, si le dégainage n'a pas été vu
Drop.MAX_SPEED = 9.0        -- m/s au lâcher
Drop.MAX_SPIN = 14.0        -- rad/s
Drop.GRAVITY = 9.81
Drop.BOUNCE = 0.22
Drop.FRICTION = 0.45
Drop.SKIN = 0.018           -- m : épaisseur de la lame et de la poignée
Drop.REST_SPEED, Drop.REST_SPIN = 0.16, 0.8
Drop.REST_TIME = 0.25
Drop.TOPPLE = 12            -- rad/s² : bascule d'une arme tombée debout
Drop.REACH = 0.30           -- m entre la paume et la poignée
Drop.CLAIM = 0.35           -- m : en dessous, la main n'est plus offerte aux étuis ni aux corps du port
Drop.REACH_BLADE = 0.12     -- m : par la lame, la main doit être dessus
Drop.BLADE_CLEAR = 0.16     -- m : plus près de la poignée que cela, c'est elle qui est prise
Drop.SECOND = 0.11          -- m : la deuxième main se ferme sur le manche ou sur la lame
Drop.SECOND_PORT = 0.35     -- m : le port, lui, l'a déjà reconnue
Drop.SECOND_OFF = 0.42      -- m : partie plus loin, elle n'y est plus
Drop.ASTRAY = 0.12          -- m entre l'arme et la main qui la tient : le jeu l'a remise ailleurs
Drop.REACH_DOWN = 0.75      -- m : au sol, se pencher suffit sans toucher le sol
Drop.FAR = 8.0              -- m : au-delà, le katana tombé revient à l'étui. Planté, il reste où il est.
Drop.MAX_FALL = 6.0         -- m sous le joueur
Drop.ROOT_SLACK = 0.015     -- m : en main, la racine de l'arme est à l'origine du slot
Drop.ROOT_TURN = 4          -- degrés
Drop.SUPPORT = 0.5          -- s entre deux vérifications du support d'une lame posée : un capot s'en va, une table casse
Drop.MAX_FLIGHT = 6.0       -- s sans trouver de repos
Drop.SEAT_TIME = 0.16       -- s pour rejoindre la main
Drop.ATTACH_TRIES = 0.35    -- s
Drop.RETURN_WAIT = 2.0      -- s laissées au jeu pour ranger l'arme
Drop.PULL_OUT = 0.35        -- m : course de la main qui sort une lame, au plus
Drop.BODY_DRIFT = 0.18     -- m : déplacement relatif maximal d'un corps libre une fois la poignée serrée
Drop.REFINE = 0.15          -- part de l'écart reprise à chaque image, main calme
Drop.REFINE_SLACK, Drop.REFINE_TURN = 0.0004, 0.3 -- m, degrés : assez juste
Drop.REFINE_MAX, Drop.REFINE_MAX_TURN = 0.05, 14  -- au-delà, la mesure est fausse
Drop.PULL_SIDE = 0.40       -- m : main partie de côté, la lame sort aussi

-- Repère du modèle : +Z vers la pointe, +Y le dos de la lame, X le plat. INERTIA : m², barre de masse 1.
Drop.KATANA = {CENTER = {x = 0, y = -0.01, z = 0.25}, TIP = {x = 0, y = -0.038, z = 0.878}, POMMEL = {x = 0, y = 0, z = -0.24},
    HANDLE = {{x = 0, y = 0, z = -0.18}, {x = 0, y = 0, z = 0.05}}, INERTIA = 0.10, PULL_MIN = 0.08, PULL_LEFT = 0.02}
Drop.KNIFE = {CENTER = {x = 0, y = 0, z = 0.04}, TIP = {x = 0, y = -0.01, z = 0.205}, POMMEL = {x = 0, y = 0, z = -0.10},
    HANDLE = {{x = 0, y = 0, z = -0.09}, {x = 0, y = 0, z = 0.01}}, INERTIA = 0.010, PULL_MIN = 0.04, PULL_LEFT = 0.01}
Drop.KATANA.grip, Drop.KNIFE.grip = Grip.SWORD, Grip.KNIFE
for _, name in ipairs({'CENTER', 'TIP', 'POMMEL', 'HANDLE', 'INERTIA'}) do Drop[name] = Drop.KATANA[name] end

Drop.log = function() end

local function vec(x, y, z) return {x = x, y = y, z = z} end
local function add(a, b, s) s = s or 1; return {x = a.x + b.x * s, y = a.y + b.y * s, z = a.z + b.z * s} end
local function sub(a, b) return {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z} end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function cross(a, b) return {x = a.y * b.z - a.z * b.y, y = a.z * b.x - a.x * b.z, z = a.x * b.y - a.y * b.x} end
local function len(v) return math.sqrt(dot(v, v)) end
local function clamp(x, lo, hi) return x < lo and lo or x > hi and hi or x end
local function capped(v, most)
    local n = len(v)
    return n > most and vec(v.x * most / n, v.y * most / n, v.z * most / n) or v
end
local function finite(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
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
    if not (q and q.i and q.j and q.k and q.r) then return nil end
    local n = math.sqrt(q.i * q.i + q.j * q.j + q.k * q.k + q.r * q.r)
    if not (n > 0.5 and n < 1.5) then return nil end
    return {i = q.i / n, j = q.j / n, k = q.k / n, r = q.r / n}
end
local function rot(q, v)
    local t = cross(vec(q.i, q.j, q.k), v)
    t = vec(t.x * 2, t.y * 2, t.z * 2)
    return add(add(v, t, q.r), cross(vec(q.i, q.j, q.k), t))
end
-- Rotation d'un vecteur angulaire (rad), dans le repère du monde.
local function turned(q, w)
    local a = len(w)
    if a < 1e-9 then return q end
    local s = math.sin(a / 2) / a
    return norm(mul({i = w.x * s, j = w.y * s, k = w.z * s, r = math.cos(a / 2)}, q)) or q
end
local function nlerp(a, b, u)
    local s = (a.i * b.i + a.j * b.j + a.k * b.k + a.r * b.r) < 0 and -1 or 1
    return norm({i = a.i + (b.i * s - a.i) * u, j = a.j + (b.j * s - a.j) * u,
        k = a.k + (b.k * s - a.k) * u, r = a.r + (b.r * s - a.r) * u}) or b
end
local ID = {i = 0, j = 0, k = 0, r = 1}
local function degrees(q) return math.deg(2 * math.acos(clamp(math.abs(q.r), 0, 1))) end
Drop.rot, Drop.mul, Drop.inv = rot, mul, inv

-- Vitesse de la lame au lâcher, sur les 50 à 120 dernières millisecondes.
function Drop.throwOf(trail, shape)
    local centre = (shape or Drop.KATANA).CENTER
    local last = trail[#trail]
    if not last then return vec(0, 0, 0), vec(0, 0, 0) end
    local from
    for i = #trail - 1, 1, -1 do
        local span = last.t - trail[i].t
        if span > 0.12 then break end
        from = trail[i]
        if span >= 0.05 then break end
    end
    if not from or last.t - from.t < 0.004 then return vec(0, 0, 0), vec(0, 0, 0) end
    local dt = last.t - from.t
    local v = sub(add(last.p, rot(last.q, centre)), add(from.p, rot(from.q, centre)))
    local d = mul(last.q, inv(from.q))
    if d.r < 0 then d = {i = -d.i, j = -d.j, k = -d.k, r = -d.r} end
    local s = math.sqrt(d.i * d.i + d.j * d.j + d.k * d.k)
    local w = vec(0, 0, 0)
    if s > 1e-6 then
        local a = 2 * math.atan2(s, d.r) / (s * dt)
        w = vec(d.i * a, d.j * a, d.k * a)
    end
    return capped(vec(v.x / dt, v.y / dt, v.z / dt), Drop.MAX_SPEED), capped(w, Drop.MAX_SPIN)
end

-- Un pas de chute : barre rigide contre le décor. `ray(a, b)` rend le premier point du décor statique.
-- Rend la plus forte vitesse d'impact, et le point touché.
function Drop.step(b, dt, ray)
    local from, shape = b.c, b.shape or Drop.KATANA
    b.v = vec(b.v.x, b.v.y, b.v.z - Drop.GRAVITY * dt)
    b.w = add(vec(0, 0, 0), b.w, math.exp(-0.5 * dt))
    b.c = add(b.c, b.v, dt)
    b.q = turned(b.q, vec(b.w.x * dt, b.w.y * dt, b.w.z * dt))
    local hardest, where, normal = 0, nil, nil
    b.touching = false

    local function contact(a, target, centre)
        local way = sub(target, a)
        local far = len(way)
        if far < 1e-5 then return end
        local hit = ray(a, add(target, way, Drop.SKIN / far))
        if not (hit and finite(hit.point) and finite(hit.normal)) then return end
        local n = hit.normal
        local size = len(n)
        if size < 0.5 then return end
        n = vec(n.x / size, n.y / size, n.z / size)
        if dot(n, way) > 0 then n = vec(-n.x, -n.y, -n.z) end
        local deep = Drop.SKIN - dot(sub(target, hit.point), n)
        if deep <= 0 then return end
        b.touching, b.floor = true, n.z > 0.6 and n or b.floor
        -- Le bout enfoncé est repoussé en tournant autour du centre : la barre ne rebondit pas d'un bout sur l'autre.
        local r = centre and vec(0, 0, 0) or sub(target, b.c)
        local turn = cross(r, n)
        local share = math.min(deep, 0.60) / (1 + dot(turn, turn) / shape.INERTIA)
        b.c = add(b.c, n, share)
        b.q = turned(b.q, capped(vec(turn.x * share / shape.INERTIA, turn.y * share / shape.INERTIA, turn.z * share / shape.INERTIA), 0.5))
        local speed = add(b.v, cross(b.w, r))
        local into = -dot(speed, n)
        if into <= 0 then return end
        local lever = cross(r, n)
        local j = (1 + (into > 1 and Drop.BOUNCE or 0)) * into / (1 + dot(lever, lever) / shape.INERTIA)
        local slide = add(speed, n, into)
        local fast = len(slide)
        local push = vec(n.x * j, n.y * j, n.z * j)
        if fast > 1e-4 then
            local t = vec(slide.x / fast, slide.y / fast, slide.z / fast)
            local arm = cross(r, t)
            push = add(push, t, -math.min(Drop.FRICTION * j, fast / (1 + dot(arm, arm) / shape.INERTIA)))
        end
        b.v = add(b.v, push)
        b.w = capped(add(b.w, cross(r, push), 1 / shape.INERTIA), Drop.MAX_SPIN)
        if into > hardest then hardest, where, normal = into, hit.point, n end
    end

    contact(from, b.c, true)
    contact(b.c, add(b.c, rot(b.q, sub(shape.TIP, shape.CENTER))))
    contact(b.c, add(b.c, rot(b.q, sub(shape.POMMEL, shape.CENTER))))

    if b.touching then
        b.w = add(vec(0, 0, 0), b.w, math.exp(-5 * dt))
        b.v = add(vec(0, 0, 0), b.v, math.exp(-2.5 * dt))
        -- Au sol, la lame se couche sur son plat.
        if b.floor then
            local along, flat = rot(b.q, vec(0, 0, 1)), rot(b.q, vec(1, 0, 0))
            if dot(flat, b.floor) < 0 then flat = vec(-flat.x, -flat.y, -flat.z) end
            local lean = dot(cross(flat, b.floor), along)
            local tilt = math.atan2(lean, dot(flat, b.floor))
            b.q = turned(b.q, add(vec(0, 0, 0), along, tilt * (1 - math.exp(-9 * dt))))
            -- Debout sur la pointe ou le pommeau, elle bascule : aucune arme ne tient en équilibre.
            local upright = dot(along, b.floor)
            b.standing = math.abs(upright) > 0.97
            if b.standing then
                local side = cross(vec(b.floor.x * upright, b.floor.y * upright, b.floor.z * upright), along)
                if len(side) < 1e-3 then side = flat end
                b.w = add(b.w, side, Drop.TOPPLE * dt / len(side))
            end
        end
    end
    -- Presque à plat et sans élan, sur un sol qui porte son centre : elle finit de se poser.
    local up = b.floor
    local level = up and math.abs(dot(rot(b.q, vec(0, 0, 1)), up)) < 0.14 and len(b.v) < 0.9 and len(b.w) < 2.5
        and ray(add(b.c, up, 0.02), add(b.c, up, -0.10))
    if level and finite(level.point) then
        local along = rot(b.q, vec(0, 0, 1))
        local u = 1 - math.exp(-14 * dt)
        b.q = turned(b.q, vec(cross(along, up).x * -dot(along, up) * u, cross(along, up).y * -dot(along, up) * u, cross(along, up).z * -dot(along, up) * u))
        b.c = add(b.c, up, (Drop.SKIN - dot(sub(b.c, level.point), up)) * u)
        b.v, b.w = add(vec(0, 0, 0), b.v, math.exp(-16 * dt)), add(vec(0, 0, 0), b.w, math.exp(-16 * dt))
        b.v = vec(b.v.x, b.v.y, math.max(b.v.z, -0.1))
        b.touching = true
    end
    return hardest, where, normal
end

-- Point du monde, vu du corps : x vers la droite, y devant, z depuis les pieds.
function Drop.fromBody(point, feet, forward)
    local n = math.sqrt(forward.x * forward.x + forward.y * forward.y)
    if n < 1e-3 then return nil end
    local d, fx, fy = sub(point, feet), forward.x / n, forward.y / n
    return vec(d.x * fy - d.y * fx, d.x * fx + d.y * fy, d.z)
end

local function handleGap(p, q, hand, shape)
    local grip = (shape or Drop.KATANA).HANDLE
    local a, b = add(p, rot(q, grip[1])), add(p, rot(q, grip[2]))
    local ab = sub(b, a)
    local t = clamp(dot(sub(hand, a), ab) / math.max(dot(ab, ab), 1e-6), 0, 1)
    local d = sub(hand, add(a, ab, t))
    return len(d), math.sqrt(d.x * d.x + d.y * d.y), d.z
end
Drop.handleGap = handleGap
function Drop.nearest(p,q,hand,shape)
    return Grip.gap(p,q,hand,shape.grip)
end

-- La main est à cette arme : elle tire dessus, ou s'ouvre près du manche. Déjà fermée, elle tient peut-être le corps,
-- et le port doit la garder.
function Drop.claims(s, side)
    if s.mode == 'pull' and s.side == side then return true end
    local h = s.hands and s.hands[side]
    return h ~= nil and (h.wait or not h.closed) and h.gap ~= nil and h.gap < Drop.CLAIM
end

-- deps : detach(weapon), attach(weapon, side), place(weapon, p, q), pose(weapon), getLocal(weapon), setLocal(weapon, p, q),
--   ray(a, b), stick(weapon, npc), bone(npc, bone), frame(entity) (position et rotation d'un objet du décor, ou nil), stow(), haptic(side, amp, ms), struck(point, normal, speed), withdraw(side, how),
--   watchStuck(side, now), push(s, bp, bq, dt, now) (main ouverte contre la lame plantée, voir blade_push),
--   reversed(home, side, sword) (pose du demi-tour), hold(side, p, q) (l'arme vue de l'os de la main), palmFrame(side, shape) (creux de la paume, voir free_grip),
--   slotFrame(side) (emplacement de l'arme vu de l'os, s'il est connu), gripPose(side, mode, p, q).
function Drop.new(deps)
    local m = {deps = deps or {}, trail = {}, grips = {{}, {}}, spots = {}}

    local function call(name, ...)
        local f = m.deps[name]
        if not f then return nil end
        local ok, a, b = pcall(f, ...)
        if ok then return a, b end
        if m.fault ~= name then
            m.fault = name
            Drop.log(('event=katana_drop_error step=%s reason=%s'):format(name, tostring(a):gsub('[%c]', ' ')))
        end
        return nil
    end

    local function readPose(weapon)
        local p, q = call('pose', weapon)
        q = norm(q)
        if finite(p) and q then return vec(p.x, p.y, p.z), q end
    end

    local function readLocal(weapon)
        local p, q = call('getLocal', weapon)
        q = norm(q)
        if finite(p) and q then return vec(p.x, p.y, p.z), q end
    end

    function m:active() return self.s ~= nil end
    function m:state() return self.s and self.s.mode or nil end

    -- La pointe tourne seule. Le grip déjà fermé doit rester armé.
    function m:stopSpin()
        self.trail, self.open = {}, nil
    end

    function m:forget()
        self:stopSpin()
        self.armed = false
    end

    -- À chaque image, arme en main ou non : où la main serre le grip. C'est de là que l'arme sort.
    function m:noteGrip(now, side, grip, where)
        local g = self.grips[side]
        grip = tonumber(grip) or 0
        if grip < Drop.GRIP_OFF then g.closed = false return end
        if g.closed or grip < Drop.GRIP_ON then return end
        g.closed = true
        local p = where()
        if finite(p) and math.sqrt(p.x * p.x + p.y * p.y) < 0.50 and p.z > 0.40 and p.z < 1.90 then g.at, g.p = now, p end
    end

    function m:nearHolster(side, p)
        local home = self.spots[side] or vec(side == 2 and -Drop.HOLSTER.x or Drop.HOLSTER.x, Drop.HOLSTER.y, Drop.HOLSTER.z)
        return finite(p) and len(sub(p, home)) <= Drop.HOLSTER_NEAR or false
    end

    -- Arme en main. Rend vrai quand elle doit tomber : grip relâché, et l'autre main ne la tient pas.
    -- s : id, grip (0 à 1), paired (tenue à deux mains), busy() (raison d'attendre), hand() (main vue du corps),
    --   shape (Drop.KNIFE ou rien), throwing() (le port lance l'arme : ouvrir la main ne la fait pas tomber).
    function m:watch(now, side, weapon, s)
        if self.s or self.broken or not Drop.ENABLED then return false end
        self.shape = s.shape or Drop.KATANA
        local id = s.id or weapon
        if self.id ~= id or self.side ~= side then
            self:forget()
            self:unhold()
            self.id, self.side = id, side
            if s.native then self.homeSide = s.native end
            local g = self.grips[side]
            if g.p and now - g.at <= Drop.DRAW_TIME then self.spots[side] = g.p end
        end
        local p, q = readPose(weapon)
        if not p then return false end
        local trail = self.trail
        -- Menu, scène ou suivi perdu : la main a pu s'ouvrir sans vouloir lâcher. Il faut resserrer d'abord.
        if trail[#trail] and (now <= trail[#trail].t or now - trail[#trail].t > 0.2) then
            self:forget()
            trail = self.trail
        end
        trail[#trail + 1] = {t = now, p = p, q = q}
        if #trail > 12 then table.remove(trail, 1) end
        local grip = tonumber(s.grip) or 0
        if grip >= Drop.GRIP_ON then self.armed = true end
        self.passing = nil
        if not self.armed or grip >= Drop.GRIP_OFF or s.paired then
            self.open = nil
            return false
        end
        -- La visée peut commencer pendant le desserrage ou l'attente de l'étui.
        if s.throwing and s.throwing() then
            Drop.log('event=katana_drop_wait reason=throw')
            self:forget()
            return false
        end
        local open = self.open
        if not open then
            open = {at = now}
            open.v, open.w = Drop.throwOf(trail, self.shape)
            self.open = open
        end
        local since = now - open.at
        if grip > Drop.GRIP_FREE and since < Drop.GRIP_SETTLE then return false end
        local wait = s.busy and s.busy() or not s.other and since < Drop.HOLSTER_WAIT and s.hand and self:nearHolster(side, s.hand()) and 'holster' or nil
        if wait then
            if open.wait ~= wait then Drop.log('event=katana_drop_wait reason=' .. wait) end
            open.wait, open.v, open.w = wait, nil, nil
            return false
        end
        self.passing = s.other
        return true
    end

    -- Une arme rangée pendant qu'elle était au loin garde sa dernière place : la remettre dans la main.
    function m:heal(weapon, now)
        if self.s or now < (self.healAt or 0) then return false end
        self.healAt = now + 0.5
        local p = readLocal(weapon)
        if not p or len(p) < 1.5 then return false end
        local home = self.side == self.homeSide and self.home or {p = vec(0, 0, 0), q = ID}
        self.held, self.target = nil, nil
        call('setLocal', weapon, home.p, home.q)
        Drop.log(('event=katana_drop_healed away_m=%.0f'):format(len(p)))
        return true
    end

    -- Arme ressortie de l'étui : sa racine garde parfois la place qu'elle avait dans une plaie ou au sol,
    -- et la main ne tient plus le manche. En main, la racine est à l'origine du slot.
    function m:clean(weapon)
        if self.s then return false end
        local p, q = readLocal(weapon)
        if not p then return false end
        local deg = degrees(q)
        if len(p) <= Drop.ROOT_SLACK and deg <= Drop.ROOT_TURN then return false end
        if call('setLocal', weapon, vec(0, 0, 0), {i = 0, j = 0, k = 0, r = 1}) == false then return false end
        Drop.log(('event=katana_root_healed cm=%.1f deg=%.0f'):format(len(p) * 100, deg))
        return true
    end

    -- La prise que la main trouve sur l'arme, là où elle se ferme. `s.natural` : la prise d'origine, dans sa main d'origine.
    -- Rend faux si cette main ne sait pas la tenir : sans mesure, seule la main d'origine a une place connue.
    local function choose(s, blade)
        s.hold, s.natural = nil, true
        local raw = call('hold', s.side, s.p, s.q)
        local frame = raw and call('palmFrame', s.side, s.shape.grip)
        local hold = frame and Grip.settle(frame, raw, s.shape.grip, {handle = not blade})
        if not hold then
            if s.side == m.homeSide then return true end
            Drop.log(('event=katana_hold_unknown side=%d'):format(s.side))
            return false
        end
        s.hold, s.natural = hold, s.side == m.homeSide and Grip.natural(frame, hold, s.shape.grip)
        return true
    end

    -- Emplacement de l'arme vu de l'os de la main : connu, ou lu sur l'arme telle qu'elle est.
    local function slotOf(side, p, q, lp, lq)
        local slot = call('slotFrame', side)
        if slot then return slot end
        local raw = p and lp and call('hold', side, p, q)
        return raw and Grip.join(raw, Grip.invert({p = lp, q = lq})) or nil
    end

    -- Rangée, changée, lancée : plus aucune prise à garder.
    function m:unhold()
        self.held, self.target, self.other, self.passing, self.otherClosed = nil, nil, nil, nil, nil
    end

    -- Arme déjà dans la main du jeu : la mettre dans la main `side`, avec la prise `hold`.
    function m:put(now, weapon, id, side, hold, shape, native)
        if self.s or not hold then return false end
        shape = shape or Drop.KATANA
        local zero = {p = vec(0, 0, 0), q = ID}
        if side ~= native then
            local p, q = readPose(weapon)
            if not p or call('detach', weapon) ~= true then return false end
            call('place', weapon, p, q)
            if call('attach', weapon, side) ~= true then
                call('attach', weapon, native)
                call('setLocal', weapon, zero.p, zero.q)
                return false
            end
        end
        local p, q = readPose(weapon)
        local lp, lq = readLocal(weapon)
        local slot = slotOf(side, p, q, lp, lq)
        local target = slot and Grip.within(slot, hold)
        if not target or call('setLocal', weapon, target.p, target.q) == false then
            if side ~= native then
                call('detach', weapon); call('place', weapon, p, q); call('attach', weapon, native)
            end
            call('setLocal', weapon, zero.p, zero.q)
            return false
        end
        self:unhold()
        if self.id ~= id or self.side ~= side then self:forget() end
        self.id, self.side, self.homeSide, self.home, self.shape = id, side, native, zero, shape
        self.held, self.target, self.armed = hold, target, true
        Drop.log(('event=katana_put side=%d reversed=%s blade=%s'):format(side, tostring(hold.reversed), tostring(hold.blade)))
        return true
    end

    -- Sortie de l'étui en revers. Sans mesure de la main, la pose du demi-tour suffit.
    function m:turnBack(weapon, id, side, shape)
        if self.s then return false end
        shape = shape or Drop.KATANA
        local rp, rq = call('reversed', {p = vec(0, 0, 0), q = ID}, side, shape ~= Drop.KNIFE)
        rq = norm(rq)
        if not (finite(rp) and rq) or call('setLocal', weapon, rp, rq) == false then return false end
        self:unhold()
        if self.id ~= id or self.side ~= side then self:forget() end
        self.id, self.side, self.homeSide, self.shape = id, side, side, shape
        self.home = {p = vec(0, 0, 0), q = ID}
        self.target = {p = vec(rp.x, rp.y, rp.z), q = rq}
        local slot = call('slotFrame', side)
        local hold = slot and Grip.join(slot, self.target) or {}
        hold.reversed, hold.blade, hold.t = true, false, shape ~= Drop.KNIFE and shape.grip.PALM or shape.grip.BACK
        self.held = hold
        return true
    end

    -- Le jeu a pu replacer l'arme dans son emplacement : lui rendre la prise de la main.
    function m:keep(weapon)
        local t = self.target
        if self.s or not (self.held and t) then return false end
        local p, q = readLocal(weapon)
        if not p or len(sub(p, t.p)) < .001 and math.abs(q.i * t.q.i + q.j * t.q.j + q.k * t.q.k + q.r * t.q.r) > .99999 then return false end
        return call('setLocal', weapon, t.p, t.q) ~= false
    end

    -- Retournée dans la main, à la gâchette : relire la prise.
    function m:remeasure(weapon, side)
        if self.s then return end
        local p, q = readPose(weapon)
        local lp, lq = readLocal(weapon)
        local raw = p and call('hold', side, p, q)
        local frame = raw and call('palmFrame', side, self.shape.grip)
        local hold = frame and Grip.settle(frame, raw, self.shape.grip, {handle = true})
        self:unhold()
        if not hold or side == self.homeSide and Grip.natural(frame, hold, self.shape.grip) then return end
        self.held, self.target = hold, lp and {p = lp, q = lq} or nil
        self.home = self.home or {p = vec(0, 0, 0), q = ID}
        self.homeSide = self.homeSide or side
    end

    -- La deuxième main : elle se ferme sur le manche ou sur la lame, là où elle est. `paired` : le port l'y a déjà mise.
    -- Rend son poignet vu de celui de la main qui porte, ou rien.
    function m:second(weapon, side, grip, palm, paired)
        local free = 3 - side
        grip = tonumber(grip) or 0
        local was = self.otherClosed
        self.otherClosed = grip >= (was and Drop.GRIP_OFF or Drop.GRIP_ON)
        local shape = self.shape or Drop.KATANA
        local p, q = readPose(weapon)
        if self.s or not (p and finite(palm)) or not (self.otherClosed or paired) then self.other = nil return nil end
        local o = self.other
        if o and not paired then
            local at = add(p, rot(q, Grip.point(shape.grip, o.t)))
            if len(sub(palm, at)) > Drop.SECOND_OFF then
                self.other = nil
                return nil
            end
        end
        if not o then
            if not paired and (was or not self.otherClosed) then return nil end
            local gap, where = Grip.gap(p, q, palm, shape.grip)
            if not gap or gap > (paired and Drop.SECOND_PORT or Drop.SECOND) then return nil end
            local raw = call('hold', free, p, q)
            local frame = raw and call('palmFrame', free, shape.grip)
            local lead = self.held and self.held.t or shape.grip.PALM
            o = frame and Grip.support(frame, raw, shape.grip, lead, where == 'blade' and not paired)
            if not o then return nil end
            self.other = o
            Drop.log(('event=katana_second_hand side=%d blade=%s reversed=%s at_cm=%.0f near_cm=%.1f port=%s'):format(
                free, tostring(o.blade), tostring(o.reversed), o.t * 100, gap * 100, tostring(paired == true)))
        end
        if not o.p then return nil end
        local lp, lq = readLocal(weapon)
        local slot = slotOf(side, p, q, lp, lq)
        local lead = slot and lp and Grip.join(slot, {p = lp, q = lq})
        return lead and Grip.join(lead, Grip.invert(o)) or nil
    end

    -- De quoi juger une reprise sans la voir : la main est-elle sur le manche, et où en est le geste ?
    local function tellPull(s, now, hand)
        if now < (s.tellAt or 0) then return end
        s.tellAt = now + 0.5
        local raw = call('controller', s.side)
        local g = s.hold
        Drop.log(('event=katana_pull_state side=%d bound=%s palm_cm=%.1f hand_cm=%.1f out_cm=%.1f aside_cm=%.1f reversed=%s at_cm=%.0f'):format(
            s.side, tostring(s.bound == true), hand and handleGap(s.p, s.q, hand, s.shape) * 100 or -1,
            finite(raw) and handleGap(s.p, s.q, raw, s.shape) * 100 or -1, (s.slide or 0) * 100, (s.aside or 0) * 100,
            tostring(g and g.reversed), (g and g.t or 0) * 100))
    end

    -- L'arme en main finit de se placer : la mesure de la prise, main en mouvement, n'était pas exacte.
    function m:refine(weapon, side, goal)
        if self.s or not goal then return false end
        local p, q = readPose(weapon)
        local lp, lq = readLocal(weapon)
        local seen = p and lp and call('hold', side, p, q)
        if not seen then return false end
        local off = Grip.within(seen, goal)
        local away, deg = len(off.p), degrees(off.q)
        if away > Drop.REFINE_MAX or deg > Drop.REFINE_MAX_TURN then return false end
        if away < Drop.REFINE_SLACK and deg < Drop.REFINE_TURN then return false end
        local u = Drop.REFINE
        local to = Grip.join({p = lp, q = lq}, {p = vec(off.p.x * u, off.p.y * u, off.p.z * u), q = nlerp(ID, off.q, u)})
        if call('setLocal', weapon, to.p, to.q) == false then return false end
        self.target = to
        return true, away, deg
    end

    -- L'inventaire peut annoncer le retour avant la première pose monde.
    -- Seule la vraie arme est recentrée, jamais la copie attachée au corps.
    function m:reseat(weapon, hand, state, now)
        if self.s or now-state.at > .45 or now < state.at then return 'end' end
        local p,q = readLocal(weapon)
        local home = state.home
        if not (p and home) then return 'wait' end
        local r = home.q
        local off = len(sub(p,home.p))
        if off > .002 or math.abs(q.i*r.i+q.j*r.j+q.k*r.k+q.r*r.r) < .9998 then
            if call('setLocal',weapon,home.p,r) ~= true then return 'wait' end
            state.adjusted = true
            state.frames = 0
        end
        local wp = readPose(weapon)
        if not (wp and finite(hand)) then return 'wait' end
        local at=wp
        if state.hold and state.hold.blade then
            local _,wq=readPose(weapon)
            if wq then at=add(wp,rot(wq,Grip.point(Grip.SWORD,state.hold.t))) end
        end
        local gap = len(sub(at,hand))
        local slot = call('slot',state.side)
        local missed = finite(slot) and len(sub(wp,slot)) > len(home.p)+.04
        if gap > .25 or missed then
            state.frames = 0
            -- Le port refuse l'attache d'une entité déjà parentée. Ne jamais la détacher de force.
            if not state.tried and now-state.at > .09 and finite(slot) and missed then
                state.tried = true
                if call('attach', weapon, state.side) then call('setLocal', weapon, home.p, r) end
            end
            return 'wait'
        end
        state.frames = (state.frames or 0)+1
        if state.frames == 2 then
            Drop.log(('event=katana_seated side=%d adjusted=%s gap_cm=%.1f'):format(state.side,tostring(state.adjusted==true),gap*100))
        end
        if state.frames >= 2 and now-state.at >= .16 then return 'end' end
        return state.frames >= 2 and 'held' or 'wait'
    end

    -- Repère d'une lame fixée au décor : le monde, ou l'objet (voiture, porte) qui l'emporte avec lui.
    local function anchorOf(stuck)
        if not stuck.entity then return vec(0, 0, 0), {i = 0, j = 0, k = 0, r = 1} end
        local p, q = call('frame', stuck.entity)
        q = norm(q)
        if finite(p) and q then return vec(p.x, p.y, p.z), q end
    end

    -- stuck : nil pour une chute, sinon {npc, bone, axis, depth, dead, pinned}, ou {solid, pinned, entity, axis, depth} sans corps.
    function m:let(now, side, weapon, stuck)
        if self.s or not Drop.ENABLED then return false end
        local open = self.open
        local p, q = readPose(weapon)
        local hp, hq = readLocal(weapon)
        -- Refusée, la chute n'est pas redemandée à chaque image : il faudra resserrer le grip.
        self.armed, self.open = false, nil
        if not (p and hp) then
            Drop.log('event=katana_drop_unavailable reason=' .. (p and 'local' or 'pose'))
            return false
        end
        if len(hp) > 1.5 then
            Drop.log('event=katana_drop_unavailable reason=home')
            return false
        end
        if call('detach', weapon) ~= true then
            Drop.log('event=katana_drop_unavailable reason=detach')
            return false
        end
        -- Tenue autrement, ou par l'autre main : la place d'origine reste celle d'avant.
        if not self.held then self.home, self.homeSide = {p = hp, q = hq}, side
        elseif not self.home then self.home, self.homeSide = {p = vec(0, 0, 0), q = ID}, self.homeSide or side end
        -- Détachée, l'arme n'est plus tenue que par le mod : sans pose possible, elle retourne aussitôt à la main.
        if call('place', weapon, p, q) ~= true then
            call('attach', weapon, side)
            call('setLocal', weapon, hp, hq)
            self.broken = true
            Drop.log('event=katana_drop_unavailable reason=place')
            return false
        end
        local v, w = open and open.v, open and open.w
        local shape = self.shape or Drop.KATANA
        if not v then v, w = Drop.throwOf(self.trail, shape) end
        self:forget()
        local passing = self.passing
        self:unhold()
        local s = {weapon = weapon, side = side, owner = side, p = p, q = q, at = now, since = now, shape = shape,
            hands = {{closed = true}, {closed = true}}}
        self.s = s
        if stuck then
            s.fromBody = true
            -- L'autre main tient déjà le manche : c'est elle qui garde la lame.
            if passing then s.hands[passing].closed = false end
            self:stick(stuck)
        else
            s.mode = 'fly'
            s.body = {c = add(p, rot(q, shape.CENTER)), q = q, v = v, w = w, shape = shape}
        end
        Drop.log(('event=katana_drop side=%d mode=%s speed=%.2f spin=%.1f'):format(side, s.mode, len(v), len(w)))
        return true
    end

    function m:stick(stuck)
        local s = self.s
        s.mode, s.stuck, s.out = 'stuck', stuck, vec(-stuck.axis.x, -stuck.axis.y, -stuck.axis.z)
        s.push = nil
        if stuck.pinned then
            local ap, aq = anchorOf(stuck)
            if not ap then stuck.entity, ap, aq = nil, vec(0, 0, 0), {i = 0, j = 0, k = 0, r = 1} end
            local back = inv(aq)
            s.lp, s.lq, s.outLocal = rot(back, sub(s.p, ap)), norm(mul(back, s.q)), rot(back, s.out)
            if (stuck.sink or 0) > 0 then s.sink = {at = s.at, from = s.lp, depth = stuck.sink} end
            return
        end
        s.sink = nil
        local bp, bq = call('bone', stuck.npc, stuck.bone)
        bq = norm(bq)
        if not (finite(bp) and bq) then
            s.mode, s.stuck = 'fly', nil
            s.body = {c = add(s.p, rot(s.q, s.shape.CENTER)), q = s.q, v = vec(0, 0, 0), w = vec(0, 0, 0), shape = s.shape}
            return
        end
        local back = inv(bq)
        s.lp, s.lq, s.outLocal = rot(back, sub(s.p, bp)), norm(mul(back, s.q)), rot(back, s.out)
        -- Enfant de l'os quand le moteur l'accepte : aucun retard sur l'animation. Sinon, placé à chaque image.
        s.carried = call('stick', s.weapon, stuck.npc, stuck.bone) == true
        -- Le moteur rattache depuis la dernière place qu'il a enregistrée : imposer celle qui se voit.
        if s.carried then call('setLocal', s.weapon, s.lp, s.lq) end
        Drop.log(('event=katana_drop_stuck bone=%s carried=%s depth_cm=%.0f dead=%s'):format(
            tostring(stuck.bone), tostring(s.carried), (stuck.depth or 0) * 100, tostring(stuck.dead)))
    end

    -- Reprend la lame plantée que suivait `from`, avec une autre entité à la même place.
    function m:adopt(from, entity)
        local s = from.s
        if self.s or not s or s.mode ~= 'stuck' and s.mode ~= 'pull' then return false end
        call('detach', entity)
        if call('place', entity, s.p, s.q) ~= true then return false end
        if s.carried then
            s.carried = call('stick', entity, s.stuck.npc, s.stuck.bone) == true
            if s.carried then call('setLocal', entity, s.lp, s.lq) end
        end
        s.weapon, s.mode, s.slide = entity, 'stuck', 0
        self.s, self.home, self.homeSide, from.s = s, from.home, from.homeSide, nil
        self:unhold()
        from:forget()
        return true
    end

    local function unlock(s)
        if s.bound then call('gripPose',s.side,0); s.bound=nil end
    end

    local function finish(reason)
        local s = m.s
        unlock(s)
        m.s = nil
        Drop.log(('event=katana_drop_end reason=%s mode=%s'):format(reason, tostring(s.mode)))
        return reason
    end

    -- L'arme n'est plus celle de la main (changée, rangée, scène, partie rechargée) : ne plus y toucher.
    function m:abandon(reason)
        if not self.s then return end
        if self.s.stuck then call('withdraw', self.s.owner, 'abandoned') end
        self:forget()
        self:unhold()
        return finish(reason or 'abandoned')
    end

    -- Arrêt du mod : rendre l'arme à la main tout de suite.
    function m:giveBack()
        local s = self.s
        if not s then return end
        if s.stuck then call('withdraw', s.owner, 'abandoned') end
        if s.carried or s.mode == 'seat' then call('detach', s.weapon) end
        call('place', s.weapon, s.p, s.q)
        call('attach', s.weapon, self.homeSide)
        call('setLocal', s.weapon, self.home.p, self.home.q)
        self.held, self.target, self.side = nil, nil, self.homeSide
        self:forget()
        return finish('given_back')
    end

    -- Arrêt du mod, l'arme tenue autrement que le jeu ne l'attend : la lui rendre dans sa main, à sa place.
    function m:restore(weapon)
        if self.s then return self:giveBack() end
        if not self.held or not self.home then return end
        if self.side ~= self.homeSide then
            local p, q = readPose(weapon)
            if not p or call('detach', weapon) ~= true then return end
            call('place', weapon, p, q)
            call('attach', weapon, self.homeSide)
        end
        call('setLocal', weapon, self.home.p, self.home.q)
        self.held, self.target, self.side = nil, nil, self.homeSide
        return 'given_back'
    end

    local function fall(now)
        local s = m.s
        unlock(s)
        if s.carried then call('detach', s.weapon) end
        s.mode, s.stuck, s.carried, s.since = 'fly', nil, nil, now
        s.body = {c = add(s.p, rot(s.q, s.shape.CENTER)), q = s.q, v = vec(0, 0, 0), w = vec(0, 0, 0), shape = s.shape}
        call('place', s.weapon, s.p, s.q)
    end

    local function goHome(now, reason)
        local s = m.s
        unlock(s)
        if s.stuck then call('withdraw', s.owner, 'abandoned') end
        if s.carried then call('detach', s.weapon) end
        s.side, s.hold, s.natural = m.homeSide, nil, true
        s.mode, s.stuck, s.carried, s.since = 'return', nil, nil, now
        -- Hors de vue pendant que le jeu la range.
        s.p = add(s.p, vec(0, 0, -30))
        call('place', s.weapon, s.p, s.q)
        local asked = call('stow') == true
        Drop.log(('event=katana_drop_return reason=%s asked=%s'):format(reason, tostring(asked)))
    end

    local function seize(now, how)
        local s = m.s
        unlock(s)
        if s.stuck then call('withdraw', s.owner, how or 'extracted') end
        if s.carried then call('detach', s.weapon) end
        s.mode, s.stuck, s.carried, s.since, s.seated, s.taken = 'seat', nil, nil, now, nil, true
        call('place', s.weapon, s.p, s.q)
        call('haptic', s.side, 0.55, 45)
    end

    -- Dans la main qui la prend. La place visée est calculée au moment de l'attache, où l'arme se voit encore du monde.
    local function settleIn(now)
        local s = m.s
        if call('attach', s.weapon, s.side) ~= true then return false end
        local p, q = readLocal(s.weapon)
        local home = m.home
        s.seated = now
        s.target = home
        if not p or len(p) > 2 then p, q = home.p, home.q
        elseif s.hold and not s.natural then
            local slot = slotOf(s.side, s.p, s.q, p, q)
            if slot then s.target = Grip.within(slot, s.hold) end
        end
        s.fromP, s.fromQ = p, q
        m.held = s.target ~= home and s.hold or nil
        m.target = s.target
        Drop.log(('event=katana_taken side=%d reversed=%s blade=%s at_cm=%.0f'):format(s.side, tostring(m.held ~= nil and m.held.reversed),
            tostring(m.held ~= nil and m.held.blade), (m.held and m.held.t or s.shape.grip.PALM) * 100))
        return true
    end

    -- D'une main à l'autre : `to` la tient déjà quand `from` s'ouvre.
    function m:pass(now, from, to, weapon)
        if self.s or not Drop.ENABLED then return false end
        local p, q = readPose(weapon)
        local hp, hq = readLocal(weapon)
        self.open = nil
        if not (p and hp) or len(hp) > 1.5 then return false end
        if not self.held then self.home, self.homeSide = {p = hp, q = hq}, from
        elseif not self.home then self.home, self.homeSide = {p = vec(0, 0, 0), q = ID}, self.homeSide or from end
        local s = {weapon = weapon, side = to, owner = to, p = p, q = q, at = now, since = now, shape = self.shape or Drop.KATANA,
            hands = {{closed = true}, {closed = true}}, mode = 'seat', taken = true}
        -- Le poignet visible est contraint à l'appui. Relire le contrôleur ici changerait
        -- la hauteur et le sens de cette prise dès que l'autre main s'ouvre.
        if self.other and self.other.p then s.hold, s.natural = self.other, false end
        if not (s.hold or choose(s, false)) or call('detach', weapon) ~= true then
            Drop.log('event=katana_drop_unavailable reason=pass')
            self.armed = false
            return false
        end
        self:forget()
        self:unhold()
        self.s = s
        call('place', weapon, p, q)
        settleIn(now)
        call('haptic', to, 0.45, 35)
        return true
    end

    -- hands : par côté, {p = paume (monde), grip = 0 à 1}, ou rien pour une main prise ou non suivie ; player : position du joueur.
    -- Rend 'held' quand l'arme est de nouveau en main (celle de `m.side`), 'lost' si le suivi s'arrête.
    function m:update(now, hands, player)
        local s = self.s
        if not s then return nil end
        local dt = clamp(now - s.at, 0, 0.10)
        s.at = now
        for side = 1, 2 do
            local h, seen = s.hands[side], hands and hands[side]
            h.p, h.pressed, h.gap = nil, false, nil
            if seen then
                local closed = (tonumber(seen.grip) or 0) >= (h.closed and Drop.GRIP_OFF or Drop.GRIP_ON)
                h.pressed = closed and not h.closed
                h.closed = closed
                h.p = finite(seen.p) and seen.p or nil
            end
            if not (h.closed and h.p and s.mode == 'stuck') then h.wait = nil end
        end
        local closed, hand = s.hands[s.side].closed, s.hands[s.side].p

        if s.mode == 'return' then
            call('place', s.weapon, s.p, s.q)
            if now - s.since > Drop.RETURN_WAIT then
                -- Le jeu a gardé l'arme en main : la lui rendre.
                s.mode, s.since, s.seated = 'seat', now, nil
            end
            return nil
        end

        if s.mode == 'seat' then
            if not s.seated then
                if not settleIn(now) and now - s.since > Drop.ATTACH_TRIES then
                    Drop.log('event=katana_drop_unavailable reason=attach')
                    if s.returned then
                        self.broken = true
                        return finish('lost')
                    end
                    s.returned = true
                    goHome(now, 'attach')
                end
                return nil
            end
            local u = clamp((now - s.seated) / (s.fromBody and .075 or Drop.SEAT_TIME), 0, 1)
            u = u * u * (3 - 2 * u)
            local to = s.target or self.home
            call('setLocal', s.weapon, add(s.fromP, sub(to.p, s.fromP), u), nlerp(s.fromQ, to.q, u))
            -- L'arme se voit là où la main l'emmène : c'est cette pose que suivent sa chaleur et son sang.
            local wp, wq = readPose(s.weapon)
            if wp then s.p, s.q = wp, wq end
            if u < 1 then return nil end
            call('setLocal', s.weapon, to.p, to.q)
            self:forget()
            self.side = s.side
            -- Reprise par le grip : elle n'est tenue que tant qu'il reste serré.
            self.armed = s.taken or closed and hands ~= nil and hands[s.side] ~= nil
            return finish('held')
        end

        if s.mode == 'fly' then
            local left, hardest, where, normal = dt, 0, nil, nil
            while left > 1e-5 do
                local h = math.min(left, 1 / 72)
                local hit, at, n = Drop.step(s.body, h, function(a, b) return call('ray', a, b) end)
                if hit > hardest then hardest, where, normal = hit, at, n end
                left = left - h
            end
            s.q = s.body.q
            s.p = sub(s.body.c, rot(s.q, s.shape.CENTER))
            call('place', s.weapon, s.p, s.q)
            if hardest > 0.8 and now - (s.struckAt or -1) > 0.12 then
                s.struckAt = now
                call('struck', where, normal, hardest)
            end
            local calm = s.body.touching and not s.body.standing and len(s.body.v) < Drop.REST_SPEED and len(s.body.w) < Drop.REST_SPIN
            s.calm = calm and (s.calm or now) or nil
            if s.calm and now - s.calm >= Drop.REST_TIME and s.body.floor then
                Drop.log(('event=katana_drop_rest air_s=%.2f'):format(now - s.since))
                s.mode, s.since = 'rest', now
            elseif now - s.since > Drop.MAX_FLIGHT then
                if s.body.floor then s.mode = 'rest' else goHome(now, 'no_ground') return nil end
            end
        elseif s.mode == 'rest' then
            call('place', s.weapon, s.p, s.q)
            -- Ce qui la portait est parti : elle retombe.
            if s.body and now - (s.heldAt or s.since) >= Drop.SUPPORT then
                s.heldAt = now
                local c = s.body.c
                if not call('ray', add(c, vec(0, 0, 1), 0.05), add(c, vec(0, 0, 1), -0.15)) then
                    s.mode, s.since, s.calm, s.heldAt = 'fly', now, nil, nil
                    s.body = {c = c, q = s.q, v = vec(0, 0, 0), w = vec(0, 0, 0), shape = s.shape}
                end
            end
        elseif s.mode == 'stuck' or s.mode == 'pull' then
            local st = s.stuck
            local keep = call('watchStuck', s.owner, now)
            if keep == 'slipped' and st.pinned then
                -- Le cadavre n'a pas pu être cloué : la lame reste dans son corps et le suit.
                st.pinned = nil
                self:stick(st)
                return nil
            end
            local bp, bq
            if st.pinned and keep ~= 'loose' then
                bp, bq = anchorOf(st)
            elseif keep ~= 'gone' and not st.pinned then
                bp, bq = call('bone', st.npc, st.bone)
                bq = norm(bq)
            end
            if not (finite(bp) and bq) then
                -- Le corps n'est plus là, ou l'ennemi s'est dégagé du mur : la lame tombe.
                Drop.log('event=katana_drop_freed reason=' .. tostring(keep or 'bone'))
                call('withdraw', s.owner, 'abandoned')
                fall(now)
                return nil
            end
            local slide = 0
            if s.mode == 'pull' then
                if not (closed and hand) then
                    unlock(s)
                    s.mode, s.slide = 'stuck', 0
                else
                    local handle = add(bp, rot(bq, add(s.lp, rot(s.lq, s.shape.HANDLE[2]))))
                    -- La paume affichée suit la lame, la manette libre mesure la traction.
                    local input = s.raw and call('controller',s.side) or hand
                    if not finite(input) then unlock(s); s.mode='stuck'; return nil end
                    local gap = sub(sub(input, s.grabbed), handle)
                    local out = rot(bq, s.outLocal)
                    local along = dot(gap, out)
                    local aside = len(add(gap, out, -along))
                    s.aside = aside
                    local course = math.min(Drop.PULL_OUT, math.max(s.shape.PULL_MIN, (st.depth or 0.3) - s.shape.PULL_LEFT))
                    -- La première traction est freinée par les mains du PNJ vivant. Le geste latéral reste libre.
                    local resistance=st.struggle and st.struggle.resistance or 0
                    along=along/(1+resistance)
                    slide = clamp(along, 0, course)
                    if math.abs(slide - (s.slide or 0)) > 0.012 then
                        call('haptic', s.side, clamp(0.18 + slide * 0.9 + resistance*.45, 0.18, 0.6), 18)
                        s.slide = slide
                    end
                    -- La physique peut soulever le cadavre en même temps que le grip.
                    -- Une fois la lame en main, ce mouvement relatif la dégage aussi,
                    -- même si le corps a basculé dans le sens opposé à l'extraction.
                    local drift = s.looseOrigin and len(sub(handle, s.looseOrigin)) or 0
                    local rip = aside > Drop.PULL_SIDE or drift > Drop.BODY_DRIFT and along < course
                        and len(gap) > Drop.BODY_DRIFT
                    if along >= course or rip then
                        s.p, s.q = add(bp, rot(bq, add(s.lp, s.outLocal, slide))), norm(mul(bq, s.lq))
                        if rip and drift > Drop.BODY_DRIFT then
                            Drop.log(('event=katana_body_shift cm=%.1f'):format(drift*100))
                        end
                        seize(now, rip and 'rip' or 'extracted')
                        return nil
                    end
                end
            end
            if s.sink then
                -- Elle finit d'entrer dans le mur, vite puis freinée par la matière.
                local t = clamp((now - s.sink.at) / Drop.SINK_TIME, 0, 1)
                s.lp = add(s.sink.from, s.outLocal, -s.sink.depth * (1 - (1 - t) * (1 - t)))
                if t >= 1 then st.depth, s.sink = (st.depth or 0.3) + s.sink.depth, nil end
            elseif s.mode == 'stuck' then
                call('push', s, bp, bq, dt, now)
            elseif s.push then
                -- La main qui l'a saisie devra la quitter avant de pouvoir la pousser.
                s.push.hands = {}
            end
            local lp = add(s.lp, s.outLocal, slide)
            s.p, s.q = add(bp, rot(bq, lp)), norm(mul(bq, s.lq)) or s.q
            if s.carried then
                -- Redite à chaque image : le port range encore la copie à l'étui pendant 0,35 s après le changement d'arme.
                call('setLocal', s.weapon, lp, s.lq)
            else
                call('place', s.weapon, s.p, s.q)
            end
        end

        -- Plantée, elle reste où elle est, si loin que V aille : seul le corps qui disparaît la libère.
        if finite(player) and not s.stuck then
            local away = sub(s.p, player)
            if len(away) > Drop.FAR or away.z < -Drop.MAX_FALL then
                goHome(now, 'far')
                return nil
            end
        end

        local best
        for side = 1, 2 do
            local h = s.hands[side]
            if h.p and s.mode ~= 'pull' then
                local gap, flat, above = handleGap(s.p, s.q, h.p, s.shape)
                -- Le contrôleur sur le manche réserve la main face aux étuis. Si le bras
                -- est encore trop court, attendre que V se rapproche, sans tirer de loin.
                local raw = s.stuck and call('controller', side) or nil
                local rawGap = finite(raw) and handleGap(s.p, s.q, raw, s.shape) or math.huge
                h.gap = math.min(gap, rawGap)
                if rawGap > Drop.REACH then h.wait = nil
                elseif h.pressed and gap > Drop.REACH then h.wait = true end
                local edge, where = Grip.gap(s.p, s.q, h.p, s.shape.grip)
                local blade = not s.stuck and where == 'blade' and edge <= Drop.REACH_BLADE and gap > Drop.BLADE_CLEAR
                local reach = blade or gap <= Drop.REACH
                    or s.mode == 'rest' and flat <= Drop.REACH and above >= 0 and above <= Drop.REACH_DOWN
                if reach and not h.near then call('haptic', side, 0.22, 25) end
                h.near = reach
                if blade then h.gap = math.min(h.gap, edge) end
                if reach and (h.pressed or h.wait) and (not best or h.gap < best.gap) then
                    best = {side = side, gap = h.gap, blade = blade, raw = raw, palm = h.p}
                end
            end
        end
        local was = s.side
        if best then
            s.side, s.hands[best.side].wait = best.side, nil
            if not choose(s, best.blade) then s.side, best = was, nil end
        end
        if best then
            if s.stuck then
                local handle = add(s.p, rot(s.q, s.shape.HANDLE[2]))
                s.raw = finite(best.raw)
                s.looseOrigin = s.raw and not s.stuck.pinned
                    and (s.stuck.dead or call('dead', s.stuck.npc) == true) and handle or nil
                s.mode, s.grabbed, s.slide, s.tellAt = 'pull', sub(s.raw and best.raw or best.palm, handle), 0, now + .15
                -- Le pont natif garde le poignet à sa place sur le manche, là où la main l'a saisi.
                local wrist = s.hold and Grip.invert(s.hold)
                s.placed = wrist ~= nil and call('gripPose', s.side, 3, wrist.p, wrist.q) == true
                Drop.log(('event=katana_pull side=%d near_cm=%.1f placed=%s reversed=%s'):format(s.side, best.gap * 100, tostring(s.placed),
                    tostring(s.hold and s.hold.reversed)))
                call('haptic', s.side, 0.45, 35)
            else
                seize(now)
            end
        end
        if s.mode == 'pull' then
            if s.placed then s.bound = call('gripPose', s.side, 2, s.p, s.q) == true end
            tellPull(s, now, s.hands[s.side].p)
        end
        return nil
    end

    return m
end

return Drop
