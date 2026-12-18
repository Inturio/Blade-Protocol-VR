-- Lame plantée directement dans le décor : mur, table, voiture. Le rail natif est rejoué ici, en simplifié.
local root = assert(arg[1], 'dossier Lua attendu')
package.path = root .. '/?.lua;' .. package.path
local Stab = require('surface_stab')
local count = 0
local function check(msg, cond) assert(cond, msg); count = count + 1 end

local function v(x, y, z) return {x = x, y = y, z = z} end
local function add(a, b, k) k = k or 1 return v(a.x + b.x * k, a.y + b.y * k, a.z + b.z * k) end
local function sub(a, b) return add(a, b, -1) end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function len(a) return math.sqrt(dot(a, a)) end
local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end

-- Le rail de la DLL (blade_constraint.hpp), mode relatif : l'ancre se prend sur la main à l'image suivante.
local function newRail()
    local r = {ended = 'extracted', calls = 0}
    function r.set(_, _, shift, init, axis, hard, max)
        r.calls = r.calls + 1
        if r.on then r.shift = shift else r.anchor, r.depth, r.shift = nil, clamp(init, .02, .9), v(0, 0, 0) end
        r.on, r.axis, r.hard, r.max = true, axis, clamp(hard, .35, 1.6), clamp(max, .03, .9)
        return true
    end
    function r.apply(raw, dt)
        if not r.on then return raw end
        r.anchor = r.anchor or add(raw, r.axis, -r.depth)
        local from = add(r.anchor, r.shift)
        local d = sub(raw, from)
        local along = dot(d, r.axis)
        local side = len(add(d, r.axis, -along))
        if side > .34 then r.on, r.ended = false, 'lateral_break' return raw end
        local k = 1 + .45 * clamp(r.depth / .30, 0, 1)
        local tension, was = along - r.depth, r.depth
        if tension > (.018 + .020 * r.hard) * k then
            local goal = clamp(along - (.016 + .020 * r.hard) * k, -.025, r.max)
            if goal > r.depth then r.depth = r.depth + (goal - r.depth) * (1 - math.exp(-dt / .048)) end
        elseif tension < -(.026 + .030 * r.hard) * k then
            local goal = clamp(along + (.016 + .020 * r.hard) * k, -.025, r.max)
            if goal < r.depth then r.depth = r.depth + (goal - r.depth) * (1 - math.exp(-dt / .040)) end
        end
        if r.depth > r.max then r.depth = r.max + (r.depth - r.max) * math.exp(-dt / .045) end
        r.slip = (r.depth - was) / dt
        if r.depth <= -.008 or r.depth < .024 and along < -.065 then r.on, r.ended = false, 'extracted' return raw end
        return add(from, r.axis, r.depth)
    end
    return r
end

local DT, TIP, BASE = 1 / 72, .9177, .0254
-- Un monde : un mur à y = 1 (ou une autre matière), et une main qui bouge.
local function world(o)
    o = o or {}
    local w = {now = 10, hand = v(0, 0, 1.2), axis = o.axis or v(0, 1, 0), rail = newRail(), haptics = {}, stabs = 0, muted = 0, wall = 1, log = {}}
    Stab.log = function(line) w.log[#w.log + 1] = line end
    local normal = o.normal or v(0, -1, 0)
    w.stab = Stab.new({
        rail = w.rail.set,
        state = function() return w.rail.depth, w.rail.slip or 0, 0, w.rail.on == true, w.rail.ended end,
        clear = function() w.rail.on = false end,
        ray = function(a, b)
            if not w.wall then return nil end
            local da, db = a.y - w.wall, b.y - w.wall
            if da > 0 or db < 0 then return nil end
            local t = da / (da - db)
            return {point = add(a, sub(b, a), t), normal = normal, material = o.material or 'wood', entity = o.entity}
        end,
        bite = function(hit) return ({wood = .11, metal = .045, flesh = 0})[hit.material] end,
        stab = function() w.stabs = w.stabs + 1 return 'wood' end,
        haptic = function(side, amp) w.haptics[#w.haptics + 1] = {side = side, amp = amp} end,
        mute = function() w.muted = w.muted + 1 end,
        frame = function(entity) if entity.gone then return nil end return entity.p, entity.q end,
    })
    w.wrist = w.hand
    -- Une image : la main va en `to`, le rendu s'arrête au mur tant que le rail ne tient pas la lame.
    function w:frame(to)
        self.now = self.now + DT
        self.hand = to
        local shown = self.rail.apply(to, DT)
        if not self.rail.on and self.wall and not o.ghost then
            local deep = shown.y + self.axis.y * TIP - self.wall
            if deep > 0 then shown = add(shown, v(0, -1, 0), deep) end
        end
        self.wrist = shown
        self.blade = {wrist = shown, base = add(shown, self.axis, BASE), tip = add(shown, self.axis, TIP), katana = true, knife = o.knife}
        self.stab:record(2, self.blade, to, v(0, 0, 0), self.now)
        local held = self.stab:isActive(2)
        if held then held = self.stab:tick('player', 2, 'arme', self.blade, self.now)
        else held = self.stab:scan('player', 2, 'arme', self.blade, to, self.now) end
        return held
    end
    function w:move(delta, seconds)
        local n = math.max(1, math.floor(seconds / DT + .5))
        local held
        for _ = 1, n do held = self:frame(add(self.hand, delta, 1 / n)) end
        return held
    end
    function w:deep() return self.blade.tip.y - 1 end
    return w
end

-- 1. Un estoc franc entre dans une table en bois, sans saut, et s'arrête à la profondeur de la matière.
do
    local w = world()
    w:move(v(0, .05, 0), .05)
    local before, jump = nil, 0
    for _ = 1, 20 do
        w:frame(add(w.hand, v(0, 1.6 * DT, 0)))
        if before and w.stab:isActive(2) then jump = math.max(jump, w.blade.tip.y - before) end
        before = w.blade.tip.y
    end
    check('un estoc plante la lame dans le bois', w.stab:isActive(2))
    check('la matière est marquée une fois', w.stabs == 1)
    check('la lame entre sans saut', jump < .045)
    w:frame(w.hand)
    w:move(v(0, 0, 0), .5)
    check('elle entre de la profondeur du bois', w:deep() > .05 and w:deep() < .125)
    check('le port ne frappe pas pendant ce temps', w.muted > 0)
    -- La main bouge sur le côté : la pointe reste dans son trou.
    local tip = w.blade.tip
    w:move(v(.10, 0, .04), .3)
    w:move(v(0, 0, 0), .3)
    check('la pointe ne glisse pas dans le bois', len(sub(w.blade.tip, tip)) < .012)
    w:move(v(0, -.60, 0), .5)
    check('tirer franchement la ressort', not w.stab:isActive(2))
    check('et elle ne se replante pas en reculant', not w:move(v(0, -.05, 0), .1))
end

-- 2. Ce qui ne plante pas.
do
    local w = world()
    w:move(v(0, .0823 + .03, 0), .6)
    check('poser la pointe doucement ne plante rien', not w.stab:isActive(2))
    w = world()
    w:move(v(0, .08, 0), .2)
    w:move(v(.6, .05, 0), .2)
    check('une taille ne plante pas la lame', not w.stab:isActive(2))
    w = world({normal = v(.94, -.34, 0)})
    w:move(v(0, .40, 0), .25)
    check('une surface prise de biais la laisse glisser', not w.stab:isActive(2))
    w = world({material = 'flesh'})
    w:move(v(0, .40, 0), .25)
    check('la chair appartient à la pénétration des corps', not w.stab:isActive(2))
    w = world()
    w:move(v(0, 0, 0), .1)
    w:frame(add(w.hand, v(0, .5, 0)))
    check('un saut de suivi ne plante rien', not w.stab:isActive(2))
end

-- 3. Appuyer longtemps finit par l'enfoncer.
do
    local w = world()
    w:move(v(0, .0823 + .20, 0), .9)
    check('appuyer de tout son poids la fait entrer', w.stab:isActive(2))
end

-- 4. La tôle d'une voiture : moins profond ; sans collision de la lame, rien ne change.
do
    local w = world({material = 'metal', ghost = true})
    w:move(v(0, .30, 0), .2)
    w:move(v(0, 0, 0), .4)
    check('la tôle prend la lame', w.stab:isActive(2))
    check('peu profondément', w:deep() > .015 and w:deep() < .06)
    local k = world({material = 'metal', knife = true})
    k:move(v(0, .30, 0), .2)
    k:move(v(0, 0, 0), .4)
    check('un couteau aussi', k.stab:isActive(2) and k:deep() > .01)
end

-- 5. Lâchée, elle reste plantée ; elle tombe seulement si ce qui la porte n'est plus là.
do
    local w = world()
    check('rien à laisser sans lame plantée', w.stab:canLeave(2) == nil)
    w:move(v(0, .28, 0), .2)
    w:move(v(0, 0, 0), .2)
    local stuck = w.stab:canLeave(2)
    check('une lame plantée peut être lâchée', stuck and stuck.pinned and stuck.solid and stuck.npc == nil)
    check('elle finit sa course', stuck.depth > .02 and stuck.sink >= 0 and stuck.depth + stuck.sink > .10 and stuck.depth + stuck.sink < .12)
    check('dans le sens de la lame', stuck.axis.y > .99)
    w.stab:leave('player', 2, stuck, w.now)
    check('la main est libre', not w.stab:isActive(2) and not w.rail.on and w.stab.left ~= nil)
    local word
    for _ = 1, 40 do w.now = w.now + .1 word = word or w.stab:watch(w.hand, w.now) end
    check('elle reste dans le bois', word == nil)
    w.wall = nil
    for _ = 1, 40 do w.now = w.now + .1 word = word or w.stab:watch(add(w.hand, v(0, -60, 0)), w.now) end
    check('loin de V, le décor déchargé ne la fait pas tomber', word == nil)
    for _ = 1, 20 do w.now = w.now + .1 word = word or w.stab:watch(w.hand, w.now) end
    check('la table détruite, elle tombe', word == 'loose')
    w.stab:withdraw('player', 'abandoned', w.now)
    check('le suivi s arrête', w.stab.left == nil)
end

-- 6. Une voiture qui bouge emporte la lame, tenue ou laissée.
do
    local car = {p = v(0, 2, .5), q = {i = 0, j = 0, k = 0, r = 1}}
    local w = world({material = 'metal', entity = car})
    w:move(v(0, .30, 0), .2)
    w:move(v(0, 0, 0), .3)
    check('plantée dans la voiture', w.stab:isActive(2))
    local tip = w.blade.tip
    for _ = 1, 30 do
        car.p = add(car.p, v(.004, 0, 0))
        w.wall = 1
        w:frame(add(w.hand, v(.004, 0, 0)))
    end
    check('la lame suit la voiture', math.abs(w.blade.tip.x - tip.x - .12) < .02)
    local stuck = w.stab:canLeave(2)
    check('la voiture est retenue', stuck and stuck.entity == car)
    w.stab:leave('player', 2, stuck, w.now)
    check('elle y reste', w.stab:watch(w.hand, w.now + 1) == nil)
    car.gone = true
    check('la voiture disparue, elle tombe', w.stab:watch(w.hand, w.now + 2) == 'loose')
end

-- 7. Reprise, abandon, interruption.
do
    local w = world()
    w:move(v(0, .28, 0), .2)
    w.stab:leave('player', 2, w.stab:canLeave(2), w.now)
    local pulses = #w.haptics
    w.stab:withdraw('player', 'extracted', w.now + 1)
    check('l arracher se sent', #w.haptics > pulses and w.stab.left == nil)
    w = world()
    w:move(v(0, .28, 0), .2)
    w.stab:release('player', 2, 'menu', w.now)
    check('une interruption libère le rail', not w.rail.on and not w.stab:isActive())
    w = world()
    w:move(v(0, .28, 0), .2)
    check('une autre arme en main la libère', w.stab:tick('player', 2, 'autre', w.blade, w.now + DT) == false and not w.rail.on)
end

print(('surface_stab: %d contrôles passés'):format(count))
