-- Comment la main porte l'emplacement de l'arme. Mesuré arme en main et main calme, jamais supposé :
-- c'est de là que viennent la place de la paume, celle de l'autre main et la prise libre (voir free_grip).
local Grip = require('free_grip')
local Hand = {}

Hand.SAME, Hand.SAME_TURN = 0.002, 0.7  -- m, degrés : deux lectures d'accord
Hand.REACH = 0.30                        -- m de l'os à l'emplacement : au-delà, la lecture est fausse
Hand.BLEND = 0.05
Hand.log = function() end

local function vec(x, y, z) return {x = x, y = y, z = z} end
local function len(v) return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end
local function apart(a, b)
    local d = math.abs(a.q.i * b.q.i + a.q.j * b.q.j + a.q.k * b.q.k + a.q.r * b.q.r)
    return len(vec(a.p.x - b.p.x, a.p.y - b.p.y, a.p.z - b.p.z)), math.deg(2 * math.acos(math.min(1, d)))
end
local function known(v) return Grip.finite(v) and (v.w or 0) >= 0.5 end

-- Rotation dont les axes sont x, y, z.
local function fromAxes(x, y, z)
    local t = x.x + y.y + z.z
    local q
    if t > 0 then
        local s = math.sqrt(t + 1) * 2
        q = {i = (y.z - z.y) / s, j = (z.x - x.z) / s, k = (x.y - y.x) / s, r = s / 4}
    elseif x.x > y.y and x.x > z.z then
        local s = math.sqrt(1 + x.x - y.y - z.z) * 2
        q = {i = s / 4, j = (y.x + x.y) / s, k = (z.x + x.z) / s, r = (y.z - z.y) / s}
    elseif y.y > z.z then
        local s = math.sqrt(1 + y.y - x.x - z.z) * 2
        q = {i = (y.x + x.y) / s, j = s / 4, k = (z.y + y.z) / s, r = (z.x - x.z) / s}
    else
        local s = math.sqrt(1 + z.z - x.x - y.y) * 2
        q = {i = (z.x + x.z) / s, j = (z.y + y.z) / s, k = s / 4, r = (x.y - y.x) / s}
    end
    return Grip.norm(q)
end

-- native : bone(index), turn(index), toModel(point), dirToModel(direction). Les lectures du port ont w = 1 quand elles valent.
-- Côtés : 1 gauche, 2 droite. Os des mains : 23 et 24.
function Hand.new(native)
    local m = {slots = {}, pending = {}}

    -- La pose du monde (p, q), vue de l'os de la main.
    function m:hold(side, p, q)
        q = Grip.norm(q)
        if not (Grip.finite(p) and q) then return nil end
        local at, turn = native.bone(side + 22), Grip.norm(native.turn(side + 22))
        local here = native.toModel(p)
        if not (known(at) and turn and known(here)) then return nil end
        local axes = {}
        for i, axis in ipairs({vec(1, 0, 0), vec(0, 1, 0), vec(0, 0, 1)}) do
            axes[i] = native.dirToModel(Grip.rot(q, axis))
            if not known(axes[i]) then return nil end
        end
        local seen = fromAxes(axes[1], axes[2], axes[3])
        return seen and Grip.within({p = at, q = turn}, {p = here, q = seen}) or nil
    end

    -- À chaque image où la main est calme : arme dans le monde, et sa pose dans l'emplacement.
    function m:learn(side, p, q, lp, lq)
        local raw = self:hold(side, p, q)
        lq = Grip.norm(lq)
        if not (raw and Grip.finite(lp) and lq) then self.pending[side] = nil return end
        local slot = Grip.join(raw, Grip.invert({p = lp, q = lq}))
        local was, have = self.pending[side], self.slots[side]
        self.pending[side] = slot
        if not was or len(slot.p) > Hand.REACH then return end
        local gap, deg = apart(slot, was)
        if gap > Hand.SAME or deg > Hand.SAME_TURN then return end
        if not have then
            self.slots[side] = slot
            Hand.log(('event=blade_hand side=%d p=%.3f,%.3f,%.3f q=%.3f,%.3f,%.3f,%.3f'):format(side, slot.p.x, slot.p.y, slot.p.z,
                slot.q.i, slot.q.j, slot.q.k, slot.q.r))
            return
        end
        -- Le jeu déplace un peu l'emplacement selon l'animation : le suivre sans à-coup.
        local u = Hand.BLEND
        local s = have.q.i * slot.q.i + have.q.j * slot.q.j + have.q.k * slot.q.k + have.q.r * slot.q.r < 0 and -1 or 1
        local function mix(a, b) return a + (b * s - a) * u end
        have.p = vec(have.p.x + (slot.p.x - have.p.x) * u, have.p.y + (slot.p.y - have.p.y) * u, have.p.z + (slot.p.z - have.p.z) * u)
        have.q = Grip.norm({i = mix(have.q.i, slot.q.i), j = mix(have.q.j, slot.q.j), k = mix(have.q.k, slot.q.k), r = mix(have.q.r, slot.q.r)}) or have.q
    end

    function m:slot(side) return self.slots[side] end

    -- VRGraspSet attend le centre et l'orientation de la section dans le repère du slot.
    -- Le plat du katana suit la tangente de sa courbure au point de saisie.
    function m:grasp(side, hold)
        local slot = self.slots[side]
        if not (slot and hold and hold.t and hold.p and hold.q) then return end
        local shape = Grip.SWORD
        local slope = hold.blade and 2 * shape.CURVE * hold.t / (shape.TIP ^ 2) or 0
        local angle = -.5 * math.atan(slope)
        local section = {p = Grip.point(shape, hold.t), q = {i = math.sin(angle), j = 0, k = 0, r = math.cos(angle)}}
        return Grip.join(Grip.within(slot, hold), section)
    end

    -- Creux de la paume. Dans la main du jeu `home`, l'arme est exactement dans son emplacement ; l'autre main est son reflet.
    function m:frame(side, shape, home)
        local f = self.slots[home] and Grip.frame(self.slots[home], shape)
        return side ~= home and Grip.mirror(f) or f or nil
    end

    return m
end

return Hand
