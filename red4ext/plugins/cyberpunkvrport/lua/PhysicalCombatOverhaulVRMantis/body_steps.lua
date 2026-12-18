-- Appui d'un ennemi planté : les pas, le soulèvement et la retombée. Géométrie pure, sans appel au jeu.
-- Les déplacements sont comptés à plat, dans le monde, depuis la place naturelle de chaque pied sous l'ennemi.
-- - Le corps penche d'abord. Au-delà, un pied part dans le sens de la poussée, puis l'autre le rejoint.
-- - Deux lames sous le ventre, ou un katana tenu à deux mains : les pieds quittent le sol, les jambes pendent.
local Steps = {}
Steps.__index = Steps

Steps.START = 0.17        -- m : corps déporté avant le premier pas
Steps.HOME = 0.05         -- m : même seuil quand l'ennemi, libéré, regagne sa place
Steps.CLOSE = 0.06        -- m : pieds désunis, le second doit rejoindre le premier
Steps.STRIDE = 0.40       -- m : longueur maximale d'un pas
Steps.SHORT = 0.04        -- m : en dessous, le pas n'en vaut pas la peine
Steps.TIME = 0.27         -- s
Steps.FAST = 0.19         -- s : pas pressé, le corps est déjà loin
Steps.RISE = 0.07         -- m : hauteur du pied au milieu du pas
Steps.WAIT = 0.06         -- s : appui entre deux pas
Steps.RETRY = 0.15        -- s : nouvel essai devant un obstacle
Steps.REACH = 0.54        -- m : écart maximal entre le corps montré et celui du jeu
Steps.LIFT_FREE = 0.05    -- m : montée de la main avant que les pieds décollent
Steps.LIFT_MAX = 0.50     -- m
Steps.LIFT_SPEED = 0.50   -- m/s : montée lente
Steps.LOWER_SPEED = 1.00  -- m/s : reposé par la main
Steps.AIR_SPEED = 1.10    -- m/s : déplacement d'un corps soulevé
Steps.HANG_FROM, Steps.HANG_TO = 0.04, 0.28 -- m : jambes de plus en plus pendantes

local function clamp(x, lo, hi) return x < lo and lo or (x > hi and hi or x) end
local function flat(x, y) return {x = x, y = y} end
local function size(v) return math.sqrt(v.x * v.x + v.y * v.y) end
local function bounded(v, most)
    local n = size(v)
    if n <= most then return flat(v.x, v.y) end
    return flat(v.x * most / n, v.y * most / n)
end
local function smooth(s) return s * s * (3 - 2 * s) end

function Steps.new(now)
    return setmetatable({at = now, restAt = now, feet = {{x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 0}},
        lift = 0, hang = 0, speed = 0, dip = 0, last = 1, taken = 0, highest = 0}, Steps)
end

-- Milieu des pieds : là où se tient le corps.
function Steps:center()
    local a, b = self.feet[1], self.feet[2]
    return flat((a.x + b.x) / 2, (a.y + b.y) / 2)
end

function Steps:still()
    return not self.swing and self.lift <= 0 and self.dip <= 0.002
        and size(self.feet[1]) < 0.01 and size(self.feet[2]) < 0.01
end

-- L'ennemi du jeu s'est déplacé : les pieds montrés restent où ils étaient dans le monde.
function Steps:shift(move)
    local function slide(p) p.x, p.y = p.x - move.x, p.y - move.y end
    slide(self.feet[1])
    slide(self.feet[2])
    if self.swing then
        slide(self.swing.from)
        slide(self.swing.to)
    end
end

-- Pied gauche (1) ou droit (2) ; `across` : poussée vers la droite de l'ennemi, `ahead` : vers l'avant.
local function firstFoot(across, ahead, last)
    if math.abs(across) > math.abs(ahead) * 1.2 then return across > 0 and 2 or 1 end
    return 3 - last
end

function Steps:begin(foot, goal, far, now, clear)
    local from = self.feet[foot]
    local step = bounded(flat(goal.x - from.x, goal.y - from.y), Steps.STRIDE)
    for _, share in ipairs({1, 0.5}) do
        local to = bounded(flat(from.x + step.x * share, from.y + step.y * share), Steps.REACH)
        local span = size(flat(to.x - from.x, to.y - from.y))
        if span < Steps.SHORT then break end
        if not clear or clear(from, to) then
            self.swing = {foot = foot, from = flat(from.x, from.y), to = to, at = now,
                time = far > 0.30 and Steps.FAST or Steps.TIME, rise = Steps.RISE * clamp(span / 0.20, 0.4, 1.2)}
            self.blocked, self.taken, self.last = false, self.taken + 1, foot
            return true
        end
    end
    self.blocked, self.restAt = true, now + Steps.RETRY - Steps.WAIT
    return false
end

-- want : déplacement demandé au corps (monde, à plat). up : montée de la main si le soulèvement est permis, sinon nil.
-- right, ahead : côtés de l'ennemi dans le monde. clear(from, to) : sol présent et passage libre.
function Steps:update(now, want, up, right, ahead, clear)
    local dt = clamp(now - self.at, 0, 0.10)
    self.at, self.landed = now, nil
    self.dip = self.dip * math.exp(-dt / 0.16)
    if self.dip < 0.002 then self.dip = 0 end

    if up then
        local goal = clamp(up - Steps.LIFT_FREE, 0, Steps.LIFT_MAX)
        local step = (goal - self.lift) * (1 - math.exp(-dt / 0.09))
        self.lift = clamp(self.lift + clamp(step, -Steps.LOWER_SPEED * dt, Steps.LIFT_SPEED * dt), 0, Steps.LIFT_MAX)
        if goal == 0 and self.lift < 0.004 then self.lift = 0 end
        self.speed = 0
    elseif self.lift > 0 then
        -- Plus rien ne le porte : chute libre, puis les genoux amortissent.
        self.speed = self.speed + 9.81 * dt
        self.lift = self.lift - self.speed * dt
        if self.lift <= 0 then
            self.landed, self.lift, self.speed = self.highest, 0, 0
            self.dip = clamp(0.04 + self.highest * 0.35, 0, 0.22)
            self.restAt = now + 0.10
        end
    end
    self.highest = self.lift > 0 and math.max(self.highest, self.lift) or 0
    self.hang = smooth(clamp((self.lift - Steps.HANG_FROM) / (Steps.HANG_TO - Steps.HANG_FROM), 0, 1))

    if self.lift > 0.02 then
        -- En l'air, le corps suit les mains ; les pieds traînent un peu derrière.
        self.swing, self.blocked = nil, false
        local goal = bounded(want, Steps.REACH)
        for _, p in ipairs(self.feet) do
            local k = 1 - math.exp(-dt / 0.16)
            local step = bounded(flat((goal.x - p.x) * k, (goal.y - p.y) * k), Steps.AIR_SPEED * dt)
            p.x, p.y, p.z = p.x + step.x, p.y + step.y, 0
        end
    else
        local swing = self.swing
        if swing then
            local p, s = self.feet[swing.foot], clamp((now - swing.at) / swing.time, 0, 1)
            local k = smooth(s)
            p.x = swing.from.x + (swing.to.x - swing.from.x) * k
            p.y = swing.from.y + (swing.to.y - swing.from.y) * k
            p.z = swing.rise * math.sin(math.pi * s)
            if s >= 1 then p.z, self.swing, self.restAt = 0, nil, now end
        elseif now - self.restAt >= Steps.WAIT then
            local c, a, b = self:center(), self.feet[1], self.feet[2]
            local lean = flat(want.x - c.x, want.y - c.y)
            local far, apart = size(lean), size(flat(a.x - b.x, a.y - b.y))
            if far >= (self.home and Steps.HOME or Steps.START) then
                local foot = apart > Steps.CLOSE and 3 - self.last
                    or firstFoot(lean.x * right.x + lean.y * right.y, lean.x * ahead.x + lean.y * ahead.y, self.last)
                self:begin(foot, want, far, now, clear)
            elseif apart > Steps.CLOSE then
                if not self:begin(3 - self.last, self.feet[self.last], far, now, clear) then
                    -- Le pied resté en arrière ne peut pas suivre : le premier revient.
                    self.last = 3 - self.last
                end
            else
                self.blocked = false
                if self.home then
                    local k = math.exp(-dt / 0.10)
                    a.x, a.y, b.x, b.y = a.x * k, a.y * k, b.x * k, b.y * k
                end
            end
        end
    end
    return self
end

return Steps
