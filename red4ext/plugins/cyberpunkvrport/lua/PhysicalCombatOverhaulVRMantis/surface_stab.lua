-- Lame plantée directement dans le décor, sans corps : mur, sol, table, voiture.
-- Même rail natif que dans la chair. La profondeur vient de la matière (world_surface), et la pointe reste dans son trou.
-- Lâchée, la lame y reste. Dans une voiture, elle la suit.
local Stab = {}

Stab.ENABLED = true
Stab.SPEED, Stab.MAX_SPEED = 0.70, 9.0 -- m/s de la pointe dans l'axe ; au-delà, c'est un saut de suivi
Stab.ALIGN = 0.80             -- cosinus entre le geste et la lame : une taille ne plante rien
Stab.FACE = 0.45              -- cosinus avec la surface : de biais, la lame glisse
Stab.ENTER = 0.015            -- m de main au-delà de la surface, sur un estoc
Stab.LEAN, Stab.LEAN_SPEED = 0.09, 0.06 -- m et m/s : appuyer longtemps l'enfonce aussi
Stab.BEHIND = 0.30            -- m : lame déjà passée au travers, sans l'avoir touché
Stab.FIRST = 0.02             -- m d'entrée d'un coup
Stab.MIN_ROOM = 0.02          -- m : en dessous, la matière ne prend pas la lame
Stab.KNIFE = 0.7              -- part de la profondeur pour un couteau
Stab.KEEP = 0.018             -- m : moins profonde, une lame lâchée tombe
Stab.RAIL = 0.35              -- s : bail du rail natif, redit à chaque image
Stab.COOLDOWN = 0.35          -- s après une sortie
Stab.WINDOW = 0.075           -- s de geste
Stab.FIX, Stab.MAX_FIX = 0.3, 0.15 -- la pointe est ramenée dans son trou quand le poignet fléchit
Stab.MAX_STEP = 0.5           -- m en une image : la voiture a été déplacée par le jeu
Stab.PROBE, Stab.MISSES, Stab.SEEN = 0.25, 4, 25 -- s, fois, et m autour de V où l'absence du décor compte
Stab.log = function() end

local function vec(x, y, z) return {x = x, y = y, z = z} end
local function add(a, b, k) k = k or 1 return vec(a.x + b.x * k, a.y + b.y * k, a.z + b.z * k) end
local function sub(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function cross(a, b) return vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) end
local function len(a) return math.sqrt(dot(a, a)) end
local function unit(a)
    local n = len(a)
    return n > 1e-6 and vec(a.x / n, a.y / n, a.z / n) or nil
end
local function clamp(x, lo, hi) return x < lo and lo or x > hi and hi or x end
local function finite(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
        and math.abs(v.x) < 1e6 and math.abs(v.y) < 1e6 and math.abs(v.z) < 1e6
end
local function rot(q, v)
    local u = vec(q.i, q.j, q.k)
    local t = cross(u, v)
    t = vec(t.x * 2, t.y * 2, t.z * 2)
    return add(add(v, t, q.r), cross(u, t))
end
local function inv(q) return {i = -q.i, j = -q.j, k = -q.k, r = q.r} end

-- deps : rail(player, side, shift, depth, axis, hardness, max, seconds), state(side) (profondeur, vitesse, tension, tenue, motif),
--   clear(player, side), ray(a, b) (décor : point, normal, material, entity), bite(hit) (m), stab(player, hit, axis, side),
--   haptic(side, amp, ms), mute(player, seconds, side), frame(entity) (position et rotation, ou nil), scrape(player).
function Stab.new(deps)
    local m = {deps = deps, sides = {nil, nil}, motion = {{}, {}}, freeAt = {-10, -10}}

    local function call(name, ...)
        local f = deps[name]
        if not f then return nil end
        local ok, a, b, c, d, e = pcall(f, ...)
        if ok then return a, b, c, d, e end
        if m.fault ~= name then
            m.fault = name
            Stab.log(('event=surface_stab_error step=%s reason=%s'):format(name, tostring(a):gsub('[%c]', ' ')))
        end
        return nil
    end

    local function frameOf(entity)
        if not entity then return vec(0, 0, 0), {i = 0, j = 0, k = 0, r = 1} end
        local p, q = call('frame', entity)
        if finite(p) and q and type(q.r) == 'number' then return p, q end
    end
    local function toWorld(st)
        local p, q = frameOf(st.entity)
        if not p then return nil end
        return add(p, rot(q, st.entryLocal)), rot(q, st.axisLocal), rot(q, st.normalLocal)
    end

    -- Pointe voulue par la vraie main, même quand le mur retient la lame affichée.
    local function freeTip(blade, wrist)
        local shift = finite(wrist) and finite(blade.wrist) and sub(wrist, blade.wrist) or vec(0, 0, 0)
        if len(shift) > 0.55 then return blade.tip end
        return add(blade.tip, shift)
    end

    function m:isActive(side)
        if side then return self.sides[side] ~= nil end
        return self.sides[1] ~= nil or self.sides[2] ~= nil
    end

    -- À chaque image : le geste de la vraie main, déplacement de V retiré.
    function m:record(side, blade, wrist, body, now)
        if self.sides[side] or not (blade and finite(blade.tip) and finite(body)) then
            self.motion[side] = {}
            return
        end
        local list = self.motion[side]
        local last = list[#list]
        if last and (now <= last.at or now - last.at > 0.10) then
            list = {}
            self.motion[side] = list
        end
        list[#list + 1] = {at = now, p = sub(freeTip(blade, wrist), body)}
        while #list > 2 and now - list[1].at > Stab.WINDOW do table.remove(list, 1) end
    end

    local function gesture(side, axis)
        local list = m.motion[side]
        local first, last = list[1], list[#list]
        local span = first and last.at - first.at or 0
        if span < 0.018 then return nil end
        local way = sub(last.p, first.p)
        local far = len(way)
        if far < 1e-4 or far / span > Stab.MAX_SPEED then return nil end
        -- Une image qui saute ne compte pas comme un geste, même noyée dans la fenêtre.
        for i = 2, #list do
            if len(sub(list[i].p, list[i - 1].p)) > Stab.MAX_SPEED * (list[i].at - list[i - 1].at) then return nil end
        end
        return dot(way, axis) / span, dot(way, axis) / far
    end

    -- Rend vrai quand la lame vient d'entrer dans le décor.
    function m:scan(player, side, weapon, blade, wrist, now)
        if not (Stab.ENABLED and player and weapon and blade and blade.katana and finite(blade.tip) and finite(blade.base)) then return false end
        if self.sides[side] or now - self.freeAt[side] < Stab.COOLDOWN then return false end
        local axis = unit(sub(blade.tip, blade.base))
        if not axis then return false end
        local speed, align = gesture(side, axis)
        if not speed or align < Stab.ALIGN or speed < Stab.LEAN_SPEED then return false end
        local free = freeTip(blade, wrist)
        local ahead = math.max(0, dot(sub(free, blade.tip), axis))
        local size = len(sub(blade.tip, blade.base))
        local hit = call('ray', add(blade.tip, axis, -math.min(size * 0.85, Stab.BEHIND + 0.15)), add(blade.tip, axis, ahead + 0.01))
        if not (hit and finite(hit.point) and finite(hit.normal)) then return false end
        local normal = unit(hit.normal)
        if not normal or -dot(normal, axis) < Stab.FACE then return false end
        local deep, shown = dot(sub(free, hit.point), axis), dot(sub(blade.tip, hit.point), axis)
        if shown > Stab.BEHIND or deep < (speed >= Stab.SPEED and Stab.ENTER or Stab.LEAN) then return false end
        local room = (tonumber(call('bite', hit)) or 0) * (blade.knife and Stab.KNIFE or 1)
        if room < Stab.MIN_ROOM then return false end
        local p, q = frameOf(hit.entity)
        if not p then p, q, hit.entity = vec(0, 0, 0), {i = 0, j = 0, k = 0, r = 1}, nil end

        local first = clamp(math.max(shown, Stab.FIRST), Stab.FIRST, math.max(Stab.FIRST, room))
        local hardness = clamp(1.7 - room * 8, 0.45, 1.6)
        -- L'ancre native se prend sur la main. Le décalage ramène la pointe affichée à l'entrée : aucun saut.
        local shift = sub(add(hit.point, axis, first), free)
        if call('rail', player, side, vec(0, 0, 0), first, axis, hardness, room, Stab.RAIL) ~= true
            or call('rail', player, side, shift, first, axis, hardness, room, Stab.RAIL) ~= true then return false end
        local back = inv(q)
        local st = {
            weapon = weapon, knife = blade.knife, at = now, room = room, hardness = hardness, depth = first, peak = first,
            shift = shift, fix = vec(0, 0, 0), entry0 = hit.point, entry = hit.point, axis = axis, entity = hit.entity,
            entryLocal = rot(back, sub(hit.point, p)), axisLocal = rot(back, axis), normalLocal = rot(back, normal),
            slid = first, pulseAt = now,
        }
        self.sides[side], self.motion[side] = st, {}
        call('mute', player, 0.30, side)
        call('haptic', side, 1.0, 60)
        local kind = call('stab', player, hit, axis, side)
        Stab.log(('event=surface_stab side=%d blade=%s material=%s source=%s entity=%s speed=%.2f align=%.2f hand_cm=%.1f room_cm=%.1f'):format(
            side, blade.knife and 'knife' or 'katana', tostring(kind), tostring(hit.source), tostring(hit.entity ~= nil), speed, align,
            deep * 100, room * 100))
        return true
    end

    function m:release(player, side, reason, now)
        local st = self.sides[side]
        if not st then return false end
        self.sides[side], self.motion[side], self.freeAt[side] = nil, {}, now or self.freeAt[side]
        call('clear', player, side)
        local out = reason == 'extracted' or reason == 'lateral_break' or reason == 'rip' or reason == 'overrun'
        call('mute', player, out and 0.20 or 0, side)
        if out then
            call('haptic', side, 0.70, 45)
            call('scrape', player)
        end
        Stab.log(('event=surface_stab_end side=%d reason=%s peak_cm=%.1f held_ms=%.0f'):format(
            side, tostring(reason), st.peak * 100, ((now or st.at) - st.at) * 1000))
        return true
    end

    function m:releaseAll(player, reason, now)
        for side = 1, 2 do self:release(player, side, reason, now) end
    end

    -- Rend vrai tant que la lame tient.
    function m:tick(player, side, weapon, blade, now)
        local st = self.sides[side]
        if not st then return false end
        if not player or weapon ~= st.weapon then
            self:release(player, side, 'context', now)
            return false
        end
        local depth, slip, tension, held, ended = call('state', side)
        if held ~= true then
            self:release(player, side, ended or 'rail_lost', now)
            return false
        end
        st.depth = depth or st.depth
        st.peak = math.max(st.peak, st.depth)
        local entry, axis = toWorld(st)
        if not entry or len(sub(entry, st.entry)) > Stab.MAX_STEP then
            self:release(player, side, 'support_lost', now)
            return false
        end
        -- Le poignet peut fléchir : la pointe, elle, ne quitte pas son trou.
        if blade and finite(blade.tip) and now - st.at > 0.02 then
            local off = sub(add(st.entry, st.axis, st.depth), blade.tip)
            if len(off) < 0.25 then
                st.fix = add(st.fix, off, Stab.FIX)
                local far = len(st.fix)
                if far > Stab.MAX_FIX then st.fix = add(vec(0, 0, 0), st.fix, Stab.MAX_FIX / far) end
            end
        end
        st.entry, st.axis = entry, axis
        if call('rail', player, side, add(add(st.shift, sub(entry, st.entry0)), st.fix), st.depth, axis, st.hardness, st.room, Stab.RAIL) ~= true then
            self:release(player, side, 'rail_lost', now)
            return false
        end
        call('mute', player, 0.25, side)
        if math.abs(st.depth - st.slid) > 0.008 and now - st.pulseAt > 0.05 then
            st.slid, st.pulseAt = st.depth, now
            call('haptic', side, clamp(0.25 + st.hardness * 0.3, 0.3, 0.8), 22)
        elseif math.abs(slip or 0) < 0.05 and math.abs(tension or 0) > 0.015 and now - st.pulseAt > 0.08 then
            st.pulseAt = now
            call('haptic', side, clamp(math.abs(tension) * 6, 0.10, 0.28), 14)
        end
        return true
    end

    -- De quoi lâcher la lame sur place : elle finit d'entrer, et reste au monde ou à la voiture.
    function m:canLeave(side)
        local st = self.sides[side]
        if not st or st.depth < Stab.KEEP then return nil end
        return {solid = true, pinned = true, entity = st.entity, axis = st.axis, depth = st.depth, sink = clamp(st.room - st.depth, 0, 0.2)}
    end

    function m:leave(player, side, stuck, now)
        local st = self.sides[side]
        if not st then return false end
        self.left = {side = side, at = now, entity = st.entity, entryLocal = st.entryLocal, axisLocal = st.axisLocal,
            normalLocal = st.normalLocal, depth = stuck.depth + (stuck.sink or 0), missed = 0, probeAt = now + Stab.PROBE}
        self:release(player, side, 'left', now)
        Stab.log(('event=surface_stab_left side=%d depth_cm=%.1f entity=%s'):format(side, self.left.depth * 100, tostring(st.entity ~= nil)))
        return true
    end

    -- 'loose' : ce qui tenait la lame n'est plus là. Trop loin de V, le jeu décharge le décor : ne rien en conclure.
    function m:watch(player, now)
        local st = self.left
        if not st then return 'gone' end
        local entry, _, normal = toWorld(st)
        if not entry then return 'loose' end
        if now < st.probeAt then return nil end
        st.probeAt = now + Stab.PROBE
        if not finite(player) or len(sub(entry, player)) > Stab.SEEN then return nil end
        local hit = call('ray', add(entry, normal, 0.06), add(entry, normal, -0.06))
        st.missed = hit and 0 or st.missed + 1
        return st.missed >= Stab.MISSES and 'loose' or nil
    end

    function m:withdraw(player, how, now)
        local st = self.left
        if not st then return false end
        self.left = nil
        if how ~= 'abandoned' then
            self.freeAt[st.side] = now
            call('haptic', st.side, 0.80, 50)
            call('scrape', player)
        end
        Stab.log(('event=surface_stab_taken side=%d how=%s held_s=%.1f'):format(st.side, tostring(how), now - st.at))
        return true
    end

    return m
end

return Stab
