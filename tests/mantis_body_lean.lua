-- Le corps suit la lame plantée : module seul, avec un port et un squelette simulés.
local root = assert(arg[1])
package.path = root .. '/?.lua;' .. package.path
local Lean = require('body_lean')
local checks = 0
local function check(label, ok) assert(ok, label); checks = checks + 1 end

Vector4 = {new = function(x, y, z, w) return {x = x, y = y, z = z, w = w} end}
local logs = {}
Lean.log = function(msg) logs[#logs + 1] = msg end
local function count(text)
    local n = 0
    for _, line in ipairs(logs) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end

-- Monde : un ennemi tourné de `yaw`, ses os au repos, et le port qui les déplace.
local function world(yaw)
    local w = {now = 10, pull = {{x=0,y=0,z=0,w=1}, {x=0,y=0,z=0,w=1}}, grips = {}, calls = 0, busy = {}, refuse = false, pulses = 0}
    w.rest = {Head = {x=0,y=0,z=1.62}, Chest = {x=0,y=.02,z=1.32}, Hips = {x=0,y=0,z=.95}}
    w.pos, w.yaw = {x = 100, y = -50, z = 7}, yaw or 0
    local function turn(v, a) return {x = v.x*math.cos(a)-v.y*math.sin(a), y = v.x*math.sin(a)+v.y*math.cos(a), z = v.z} end
    w.turn = turn
    function w:bone(name)
        local p = {x = self.rest[name].x, y = self.rest[name].y, z = self.rest[name].z}
        for _, g in pairs(self.grips) do
            if g.bone == name then p = {x = p.x+g.off.x, y = p.y+g.off.y, z = p.z+g.off.z} end
        end
        return p
    end
    function w:place(v) local t = turn(v, self.yaw); return {x = t.x+self.pos.x, y = t.y+self.pos.y, z = t.z+self.pos.z} end
    w.npc = {
        GetWorldPosition = function() return w.pos end,
        GetWorldOrientation = function() return {i=0, j=0, k=math.sin(w.yaw/2), r=math.cos(w.yaw/2)} end,
        IsAttached = function() return true end,
        IsDead = function() return w.dead == true end,
        IsRagdolling = function() return false end,
    }
    w.lean = Lean.new({
        grip = function(npc, hand, part, target, spin)
            assert(npc == w.npc and spin.w == 1 and (hand == 0 or hand == 1) and (part == 4 or part == 5))
            w.calls = w.calls+1
            local g = w.grips[hand]
            if target.w < .5 then w.grips[hand] = nil; w.released = (w.released or 0)+1; return 0 end
            if w.refuse then return -1 end
            if not g then
                w.grips[hand] = {bone = part == 4 and 'Head' or 'Chest', from = {x=target.x,y=target.y,z=target.z}, off = {x=0,y=0,z=0}}
                return 0
            end
            if g.part and g.part ~= part then return -1 end
            g.off = {x = target.x-g.from.x, y = target.y-g.from.y, z = target.z-g.from.z}
            return .01
        end,
        pull = function(side) return w.pull[side+1] end,
        readBone = function(_, name) return w:place(w:bone(name)) end,
        handBusy = function(hand) return w.busy[hand] == true end,
        weight = function() return w.weight or 1 end,
        haptic = function() w.pulses = w.pulses+1 end,
    })
    function w:state(zone, at, axis, depth, guard)
        local entry = self:place(at)
        return {npc = self.npc, key = 'a', zone = zone, entry = entry, wound = entry, axis = turn(axis, self.yaw), depth = depth or .2, guard = guard or .5}
    end
    -- v : poussée dans le repère de l'ennemi.
    function w:run(side, s, v, seconds, peak)
        self.pull[side] = turn(v, self.yaw); self.pull[side].w = 1
        for _ = 1, math.floor(seconds/.011+.5) do self.now = self.now+.011; self.last = self.lean:tick(side, s, self.now) end
    end
    function w:offset(name)
        for _, g in pairs(self.grips) do if g.bone == name then return g.off end end
        return {x=0, y=0, z=0}
    end
    return w
end
local function size(v) return math.sqrt(v.x^2+v.y^2+(v.z or 0)^2) end

-- 1. Lame de côté dans la tête, poussée : la tête part dans le même sens, quel que soit le cap de l'ennemi.
for _, yaw in ipairs({0, 1.1, -2.6}) do
    local w = world(yaw)
    local s = w:state('Head', {x=.1,y=0,z=1.64}, {x=-1,y=0,z=0}, .5, .5)
    w:run(1, s, {x=0,y=0,z=0}, .3)
    check('a still blade does not take the body', w.calls == 0)
    w:run(1, s, {x=-.12,y=0,z=0}, 1)
    local off = w:offset('Head')
    check('pushing a blade planted to the guard from the right leans the head left', off.x < -.05 and off.x > -.14 and math.abs(off.y) < .01)
    w:run(1, s, {x=0,y=0,z=0}, 1)
    check('the head comes back with the hand', size(w:offset('Head')) < .01)
    w.lean:stop(1, 'extracted')
    check('withdrawing releases the bones', next(w.grips) == nil and w.released >= 1)
end

-- 2. La chair transmet peu tant que la lame glisse : enfoncer reste possible.
do
    local w = world()
    local s = w:state('Head', {x=.1,y=0,z=1.64}, {x=-1,y=0,z=0}, .1, .5)
    w:run(1, s, {x=-.09,y=0,z=0}, 1)
    check('pushing a sliding blade barely moves the head', size(w:offset('Head')) < .035)
    w:run(1, s, {x=0,y=.10,z=0}, 1)
    check('a sideways push moves it even half way in', w:offset('Head').y > .05)
end

-- 3. Anatomie : limites, cascade tête puis buste.
do
    local w = world()
    local s = w:state('Head', {x=.1,y=0,z=1.64}, {x=-1,y=0,z=0}, .5, .5)
    w:run(1, s, {x=0,y=.06,z=0}, 1)
    check('a small push is for the head alone', size(w:offset('Chest')) < 1e-6 and size(w:offset('Head')) > .03)
    w:run(1, s, {x=0,y=.35,z=0}, 1.5)
    local head, chest = size(w:offset('Head')), size(w:offset('Chest'))
    check('a long one brings the chest, less than the head', chest > .08 and head > chest and head < .33)
    check('the hand feels a body that cannot bend further', w.pulses > 0)
    w:run(1, s, {x=0,y=0,z=0}, 1.5)
    check('the chest is let go once back', w.grips[0] == nil and w.grips[1] ~= nil)
    for _, v in ipairs({{x=3,y=0,z=0}, {x=0,y=-3,z=0}, {x=2,y=2,z=-2}}) do
        for _, part in pairs(Lean.PARTS) do
            local kept = Lean.soften(v, part, 1)
            check('a part never goes past its own reach', math.sqrt(kept.x^2+kept.y^2) <= math.max(part.front, part.side)+1e-6
                and kept.z >= -part.down and kept.z <= part.up)
        end
    end
end

-- 4. Vitesse : le corps ne suit pas un geste vif.
do
    local w = world()
    local s = w:state('Chest', {x=0,y=.15,z=1.25}, {x=0,y=-1,z=0}, .5, .5)
    w:run(2, s, {x=.03,y=0,z=0}, .3)
    local before = w:offset('Chest').x
    w:run(2, s, {x=.60,y=0,z=0}, .055)
    check('a fast pull outruns the chest', w:offset('Chest').x-before < .055*.9+.012)
    w:run(2, s, {x=.60,y=0,z=0}, 1.5)
    check('then the chest reaches its side limit', w:offset('Chest').x > .15 and w:offset('Chest').x <= .20)
end

-- 5. Plaie au ventre : le buste va plus loin que la plaie.
do
    local high, low = world(), world()
    high:run(1, high:state('Chest', {x=0,y=.15,z=1.32}, {x=0,y=-1,z=0}), {x=.05,y=0,z=0}, 1)
    low:run(1, low:state('Chest', {x=0,y=.15,z=1.12}, {x=0,y=-1,z=0}), {x=.05,y=0,z=0}, 1)
    check('a belly wound needs more of the chest', low:offset('Chest').x > high:offset('Chest').x*1.4)
end

-- 6. L'ennemi se déplace : sa marche n'est pas une poussée si la main le suit, et en est une sinon.
do
    local w = world(.7)
    local s = w:state('Chest', {x=0,y=.15,z=1.3}, {x=0,y=-1,z=0})
    w:run(1, s, {x=0,y=0,z=0}, .1)
    w.pos = {x = w.pos.x+.30, y = w.pos.y, z = w.pos.z}
    w.pull[1] = {x=.30, y=0, z=0, w=1}
    for _ = 1, 40 do w.now = w.now+.011; w.lean:tick(1, s, w.now) end
    check('walking together bends nothing', w.calls == 0)
    w.pull[1] = {x=0, y=0, z=0, w=1}
    for _ = 1, 80 do w.now = w.now+.011; w.lean:tick(1, s, w.now) end
    check('a blade held back retains the chest', size(w:offset('Chest')) > .08)
end

-- 7. Deux lames : dans la même partie, la moyenne ; en retirer une garde l'autre.
do
    local w = world()
    local a = w:state('Chest', {x=-.1,y=.15,z=1.32}, {x=0,y=-1,z=0})
    local b = w:state('Chest', {x=.1,y=.15,z=1.32}, {x=0,y=-1,z=0})
    w.pull = {{x=.12,y=0,z=0,w=1}, {x=0,y=0,z=0,w=1}}
    for _ = 1, 120 do w.now = w.now+.011; w.lean:tick(1, a, w.now); w.lean:tick(2, b, w.now) end
    local both, held = w:offset('Chest').x, 0
    for _ in pairs(w.grips) do held = held+1 end
    check('two blades in the chest share one hold', held == 1 and both > .04 and both < .07)
    w.lean:stop(1, 'extracted')
    check('the other blade keeps it', next(w.grips) ~= nil)
    w.lean:stop(2, 'extracted')
    check('the last one frees it', next(w.grips) == nil)
end

-- 8. Refus : mort, robot lourd, squelette inconnu, main du port déjà prise, bras et jambes.
do
    local w = world()
    local s = w:state('Chest', {x=0,y=.15,z=1.3}, {x=0,y=-1,z=0})
    w:run(1, s, {x=.12,y=0,z=0}, .5)
    s.dead = true
    w:run(1, s, {x=.12,y=0,z=0}, .05)
    check('a dead body is left to the ragdoll', next(w.grips) == nil)
    w = world(); w.weight = 0
    w:run(1, w:state('Chest', {x=0,y=.15,z=1.3}, {x=0,y=-1,z=0}), {x=.2,y=0,z=0}, .5)
    check('a heavy machine does not bend', w.calls == 0)
    w = world(); w.refuse = true
    s = w:state('Chest', {x=0,y=.15,z=1.3}, {x=0,y=-1,z=0})
    w:run(1, s, {x=.2,y=0,z=0}, 3)
    local tries = w.calls
    check('an unsupported rig is given up after a few tries', tries < 20 and count('event=body_lean_unavailable') == 1)
    w:run(1, s, {x=.2,y=0,z=0}, 1)
    check('and not asked again', w.calls == tries)
    w = world(); w.busy = {[0]=true, [1]=true}
    w:run(1, w:state('Chest', {x=0,y=.15,z=1.3}, {x=0,y=-1,z=0}), {x=.2,y=0,z=0}, .5)
    check('a person held by the port is not stolen', w.calls == 0)
    w = world()
    w:run(1, w:state('LegLeft', {x=0,y=.1,z=.6}, {x=0,y=-1,z=0}), {x=.2,y=0,z=0}, .5)
    check('limbs are left alone for now', w.calls == 0)
end

-- 9. Prise perdue par le port : reprise sans saut.
do
    local w = world()
    local s = w:state('Chest', {x=0,y=.15,z=1.3}, {x=0,y=-1,z=0})
    w:run(1, s, {x=.12,y=0,z=0}, .8)
    w.grips, w.refuse = {}, true
    w:run(1, s, {x=.12,y=0,z=0}, .05)
    w.refuse = false
    w:run(1, s, {x=.12,y=0,z=0}, .14)
    check('a lost hold starts again from the natural pose', w:offset('Chest').x < .06)
    w:run(1, s, {x=.12,y=0,z=0}, 1)
    check('and bends again', w:offset('Chest').x > .07 and count('event=body_lean part=chest') > 0)
    w.lean:reset('reload')
    check('a reset frees everything', next(w.grips) == nil)
end

-- Bassin et genoux simulés : la pose suit la demande, les os au-dessus sont emportés tant que le port ne les tient pas.
local function withHips(w, opts)
    opts = opts or {}
    w.hips = {x=0,y=0,z=0}; w.lowered = 0; w.bodyCalls, w.bodyFreed, w.status = 0, 0, opts.status or 2
    w.lean.deps.body = function(npc, shift, feet)
        assert(npc == w.npc)
        w.feet = feet
        if not shift then w.bodyFreed = w.bodyFreed+1; w.hips = {x=0,y=0,z=0}; w.lowered = 0; return 0, 0, 0, 0 end
        w.bodyCalls = w.bodyCalls+1
        local up = feet and math.min(feet[1].z, feet[2].z) or 0
        assert(shift.x == shift.x and shift.z <= up + .02)
        if w.status ~= 2 then return w.status, 0, 0, 0 end
        w.step = math.max(w.step or 0, size({x=shift.x-w.hips.x,y=shift.y-w.hips.y,z=shift.z-w.hips.z}))
        w.hips = {x=shift.x,y=shift.y,z=shift.z}
        -- La descente est comptée depuis le milieu des pieds, comme dans le pont natif.
        local cx, cy = feet and (feet[1].x+feet[2].x)/2 or 0, feet and (feet[1].y+feet[2].y)/2 or 0
        local sunk = up - shift.z + ((shift.x-cx)^2+(shift.y-cy)^2)*.6
        w.lowered = sunk - up
        return 2, sunk, w.bodyCalls, 0
    end
    local bone = w.bone
    function w:bone(name)
        if name == 'Hips' then return {x=self.rest.Hips.x+self.hips.x, y=self.rest.Hips.y+self.hips.y, z=self.rest.Hips.z-self.lowered} end
        for _, g in pairs(self.grips) do if g.bone == name then return bone(self, name) end end
        local p = self.rest[name]
        return {x=p.x+self.hips.x, y=p.y+self.hips.y, z=p.z-self.lowered}
    end
    return w
end

-- 10. Le bassin : presque toute une plaie au ventre, peu et plus tard pour le buste, tard pour la tête.
do
    local belly, chest, head = withHips(world(.4)), withHips(world(.4)), withHips(world(.4))
    belly:run(1, belly:state('Hips', {x=0,y=.15,z=1.00}, {x=0,y=-1,z=0}), {x=.10,y=0,z=0}, 1.5)
    chest:run(1, chest:state('Chest', {x=0,y=.15,z=1.32}, {x=0,y=-1,z=0}), {x=.10,y=0,z=0}, 1.5)
    head:run(1, head:state('Head', {x=.1,y=0,z=1.64}, {x=-1,y=0,z=0}), {x=0,y=.10,z=0}, 1.5)
    check('a belly wound takes the hips along', belly.hips.x > .05 and belly.hips.x > chest.hips.x*3)
    check('a chest wound bends the spine first', chest.hips.x < .03)
    check('a short push on the head leaves the hips', size(head.hips) < 1e-6)
    check('the hips move without a jerk', belly.step < .7*.011+1e-4)
    local w = withHips(world())
    w:run(1, w:state('Chest', {x=0,y=.15,z=1.32}, {x=0,y=-1,z=0}), {x=.45,y=0,z=0}, 2)
    check('a long push takes them to their limit, not further', w.hips.x > .07 and w.hips.x <= Lean.HIPS.side)
    check('the chest then goes further than with its spine alone', w:offset('Chest').x > .21)
    w.lean:stop(1, 'extracted')
    check('withdrawing frees hips and chest', w.bodyFreed == 1 and next(w.grips) == nil and next(w.lean.pelvis) == nil)
end

-- 11. Pousser vers le bas plie les genoux, jamais au-delà.
do
    local w = withHips(world())
    local s = w:state('Chest', {x=0,y=.15,z=1.32}, {x=0,y=-1,z=0})
    w:run(1, s, {x=0,y=0,z=-.02}, 1)
    check('a hand that shakes does not bend the knees', w.hips.z == 0)
    w:run(1, s, {x=0,y=0,z=-.15}, 1.5)
    check('pushing down does', w.hips.z < -.07 and w:offset('Chest').z < -.07)
    w:run(1, s, {x=0,y=0,z=-.80}, 2)
    check('to a crouch, not to the ground', w.hips.z >= -Lean.HIPS.down-1e-6 and w.hips.z < -.20)
    w:run(1, s, {x=0,y=0,z=0}, 2)
    check('and the enemy stands up with the hand', size(w.hips) < .01)
end

-- 12. La fin d'un combo passe la lame au suivi ordinaire : le corps garde sa place.
do
    local w = withHips(world(1.2))
    local s = w:state('Chest', {x=0,y=.15,z=1.2}, {x=0,y=-1,z=0})
    w:run(1, s, {x=.14,y=0,z=0}, 1.5)
    local chest, hips, freed = w:offset('Chest').x, w.hips.x, w.released or 0
    local lever = w.lean.demands[1].lever
    -- Nouveau rail : la plaie est mesurée là où elle est, et la poussée repart de zéro.
    local at = {x=hips+(chest-hips)*lever, y=.15, z=1.2}
    local after = w:state('Chest', at, {x=0,y=-1,z=0})
    w:run(1, after, {x=0,y=0,z=0}, .05)
    check('the hand-over does not straighten the body', math.abs(w:offset('Chest').x-chest) < .02 and math.abs(w.hips.x-hips) < .02)
    check('nor lets it go for an instant', (w.released or 0) == freed and w.bodyFreed == 0)
    w:run(1, after, {x=-.14,y=0,z=0}, 1.5)
    check('the hand can still bring it back', math.abs(w:offset('Chest').x) < .04)
end

-- 13. Une deuxième lame plantée dans un corps déjà penché ne le redresse pas et ne le pousse pas plus loin.
do
    local w = withHips(world())
    local s = w:state('Chest', {x=0,y=.15,z=1.2}, {x=0,y=-1,z=0})
    w:run(1, s, {x=.14,y=0,z=0}, 1.5)
    local chest = w:offset('Chest').x
    w.pull[2] = {x=0,y=0,z=0,w=1}
    local second = w:state('Chest', {x=chest,y=.15,z=1.25}, {x=0,y=-1,z=0})
    for _ = 1, 60 do w.now = w.now+.011; w.lean:tick(1, s, w.now); w.lean:tick(2, second, w.now) end
    check('a second blade joins a leaning body', math.abs(w:offset('Chest').x-chest) < .05)
    w.lean:stop(1, 'extracted')
    check('its hips stay while one blade holds it', w.bodyFreed == 0 and next(w.lean.pelvis) ~= nil)
    w.lean:stop(2, 'extracted')
    check('then are freed', w.bodyFreed == 1)
end

-- 14. Bassin indisponible : exactement le comportement de la 19a.
do
    for _, status in ipairs({-1, -3, -6}) do
        local plain, w = world(), withHips(world(), {status=status})
        for _, one in ipairs({plain, w}) do
            one:run(1, one:state('Chest', {x=0,y=.15,z=1.1}, {x=0,y=-1,z=0}), {x=.15,y=0,z=-.1}, 1)
        end
        local a, b = plain:offset('Chest'), w:offset('Chest')
        check('without hips the chest behaves as before', size({x=a.x-b.x,y=a.y-b.y,z=a.z-b.z}) < 1e-9 and w.bodyCalls == 1)
    end
    local w = withHips(world(), {status=1})
    local s = w:state('Hips', {x=0,y=.15,z=1.0}, {x=0,y=-1,z=0})
    w:run(1, s, {x=.12,y=0,z=0}, 2)
    check('hips without a pose yet are not counted', size(w.lean.pelvis.a.cur) == 0 and count('event=body_hips_waiting') == 1)
    w.status = 2
    w:run(1, s, {x=.12,y=0,z=0}, .02)
    check('and start from zero once it comes', w.hips.x < .03)
end

-- 15. Mort pendant que le corps est penché : tout est rendu au jeu.
do
    local w = withHips(world())
    local s = w:state('Hips', {x=0,y=.15,z=1.0}, {x=0,y=-1,z=0})
    w:run(1, s, {x=.12,y=0,z=-.1}, 1)
    s.dead = true
    w:run(1, s, {x=.12,y=0,z=-.1}, .02)
    check('a dead body keeps neither hips nor chest', w.bodyFreed == 1 and next(w.grips) == nil)
end
-- Place montrée d'un pied dans le monde (le déplacement seul, à plat), et ennemi du jeu qui répond ou non.
local function walking(w, opts)
    opts = opts or {}
    withHips(w, opts)
    w.travels, w.held = 0, 0
    w.lean.deps.travel = function(npc, to)
        assert(npc == w.npc)
        if not to then w.held = w.held+1; return end
        w.travels = w.travels+1
        assert(math.sqrt((to.x-w.pos.x)^2+(to.y-w.pos.y)^2) <= Lean.TRAVEL_STEP+1e-9, 'the game is only asked for tiny moves')
        w.asked = to
    end
    w.lean.deps.surface = function(a, b)
        if math.abs(a.x-b.x)+math.abs(a.y-b.y) < 1e-9 then return not w.hole and {point={x=a.x,y=a.y,z=w.pos.z+(w.stair or 0)}} or nil end
        return w.wall and b.x > w.wall and {point={x=w.wall,y=a.y,z=a.z}} or nil
    end
    w.lean.deps.land = function(_, height, hard) w.landed, w.hard = height, hard end
    function w:foot(i)
        local f = self.feet and self.feet[i] or {x=0,y=0,z=0}
        local t = self.turn(f, self.yaw)
        return {x=t.x+self.pos.x, y=t.y+self.pos.y, z=f.z}
    end
    -- Une image : la lame, le retour des corps libérés, puis le jeu qui exécute ses ordres.
    function w:frames(seconds, each)
        for _ = 1, math.floor(seconds/.011+.5) do
            self.now = self.now+.011
            if each then each() end
            self.lean:update(self.now)
            if self.asked and opts.obeys then self.pos = {x=self.asked.x, y=self.asked.y, z=self.pos.z} end
            self.asked = nil
        end
    end
    function w:plant(zone, at, axis)
        local s = self:state(zone, at, axis, .5)
        s.walk, s.held = true, true
        return s
    end
    return w
end

-- 16. Poussé plus loin qu'il ne peut pencher, l'ennemi fait des pas ; chaque pied se pose et ne glisse pas.
for _, yaw in ipairs({0, 2.2}) do
    local w = walking(world(yaw), {obeys=true})
    local s = w:plant('Chest', {x=0,y=.15,z=1.2}, {x=0,y=-1,z=0})
    local hand, slid, jump, moving, before = 0, 0, 0, 0, nil
    w:frames(3, function()
        hand = math.max(hand-.60*.011, -1.0)
        w.pull[1] = w.turn({x=0,y=hand,z=0}, yaw); w.pull[1].w = 1
        w.lean:tick(1, s, w.now)
        local a, b = w:foot(1), w:foot(2)
        if before then
            local da, db = size({x=a.x-before[1].x,y=a.y-before[1].y,z=0}), size({x=b.x-before[2].x,y=b.y-before[2].y,z=0})
            if a.z == 0 and before[1].z == 0 then slid = math.max(slid, da) end
            if b.z == 0 and before[2].z == 0 then slid = math.max(slid, db) end
            jump = math.max(jump, da, db)
            if a.z > 0 and b.z > 0 then moving = moving+1 end
        end
        before = {a, b}
    end)
    local start = {x=100, y=-50}
    local away = {x=w.pos.x-start.x, y=w.pos.y-start.y}
    check('the enemy walks back under a long push', w.lean.support.a.steps.taken >= 4 and size({x=away.x,y=away.y,z=0}) > .60)
    local back = w.turn({x=0,y=-1,z=0}, yaw)
    check('in the direction of the push', (away.x*back.x+away.y*back.y)/size({x=away.x,y=away.y,z=0}) > .99)
    check('a planted foot does not slide, even while the game moves its enemy', slid < .012)
    check('one foot at a time, without a jump', moving == 0 and jump < .06)
    check('the wound stays near the hand', w.lean.motion[1].left < .12)
    check('the game enemy ends under the one that is seen', size(w.lean.support.a.steps:center()) < .05)
end

-- 17. Une poussée ordinaire penche le corps sans pas ; le comportement de la 19b ne change pas.
do
    local plain, w = withHips(world(.7)), walking(world(.7), {obeys=true})
    local a, b = plain:state('Chest', {x=0,y=.15,z=1.2}, {x=0,y=-1,z=0}, .5), w:plant('Chest', {x=0,y=.15,z=1.2}, {x=0,y=-1,z=0})
    plain:run(1, a, {x=.14,y=-.02,z=-.05}, 1.5)
    w:run(1, b, {x=.14,y=-.02,z=-.05}, 1.5)
    check('a small push makes no step', w.lean.support.a.steps.taken == 0 and w.travels == 0)
    check('and leans the body exactly as before', size({x=plain:offset('Chest').x-w:offset('Chest').x, y=plain:offset('Chest').y-w:offset('Chest').y,
        z=plain:offset('Chest').z-w:offset('Chest').z}) < .004 and size({x=plain.hips.x-w.hips.x,y=plain.hips.y-w.hips.y,z=plain.hips.z-w.hips.z}) < .004)
    w.lean:stop(1, 'extracted')
    check('the body is given back at once', w.bodyFreed == 1 and next(w.lean.support) == nil)
end

-- 18. Le jeu n'obéit pas : seuls les pas montrés comptent, bornés, puis l'ennemi revient à sa place en marchant.
do
    local w = walking(world(), {})
    local s = w:plant('Chest', {x=0,y=.15,z=1.2}, {x=0,y=-1,z=0})
    w.pull[1] = {x=0,y=-1.2,z=0,w=1}
    w:frames(3, function() w.lean:tick(1, s, w.now) end)
    local c = w.lean.support.a.steps:center()
    check('a game that does not answer is not asked forever', w.lean.support.a.noTravel == true and count('event=body_travel_unavailable') == 1)
    check('the shown body keeps its reach', size({x=c.x,y=c.y,z=0}) <= Lean.Steps.REACH+1e-6 and size({x=c.x,y=c.y,z=0}) > .40)
    local last, jump = w.hips.y, 0
    w.lean:stop(1, 'extracted')
    check('it is not thrown back on withdrawal', w.bodyFreed == 0)
    w:frames(3, function() jump = math.max(jump, math.abs(w.hips.y-last)); last = w.hips.y end)
    check('it walks home, then is given back', w.bodyFreed == 1 and next(w.lean.support) == nil and jump < .035)
end

-- 19. Mur, trou ou marche : pas de pas au travers.
for _, case in ipairs({{wall=100.30}, {hole=true}, {stair=.4}}) do
    local w = walking(world(), {obeys=true})
    w.wall, w.hole, w.stair = case.wall, case.hole, case.stair
    local s = w:plant('Chest', {x=-.15,y=0,z=1.2}, {x=1,y=0,z=0})
    w.pull[1] = {x=.8,y=0,z=0,w=1}
    w:frames(2, function() w.lean:tick(1, s, w.now) end)
    check('no step through a wall or into a hole', w.pos.x < 100.10 and w.lean.support.a.steps.blocked == true)
    check('the lean still works against it', w:offset('Chest').x > .10)
end

-- 20. À terre ou assis : pas de pas, seulement le suivi d'avant.
do
    local w = walking(world(), {obeys=true})
    w.rest.Head.z, w.rest.Hips.z, w.rest.Chest.z = .7, .3, .5
    w:run(1, w:plant('Chest', {x=0,y=.15,z=.5}, {x=0,y=-1,z=0}), {x=.6,y=0,z=0}, 1)
    check('an enemy on the ground makes no step', next(w.lean.support) == nil and w.travels == 0)
end

-- 21. Soulever : lentement, seulement si c'est permis ; les pieds quittent le sol et le corps reste droit.
do
    local w = walking(world(.5), {obeys=true})
    local s = w:plant('Chest', {x=0,y=.15,z=1.1}, {x=0,y=-1,z=0})
    w.pull[1] = {x=0,y=0,z=.50,w=1}
    w:frames(1, function() w.lean:tick(1, s, w.now) end)
    check('one blade alone does not lift', w.feet == nil or w.feet[1].z == 0)
    s.lift = true
    w:frames(.3, function() w.lean:tick(1, s, w.now) end)
    local early = w.feet[1].z
    check('two blades lift, slowly', early > .05 and early <= .50*.3+.01)
    w:frames(1.5, function() w.lean:tick(1, s, w.now) end)
    check('up to the hands', w.feet[1].z > .42 and w.feet[2].z == w.feet[1].z and w.feet.hang > .9)
    check('hips and chest rise together', math.abs(w.hips.z-w.feet[1].z) < .03 and math.abs(w:bone('Chest').z-1.32-w.feet[1].z) < .05)
    check('the hands feel the weight', w.pulses > 5 and count('event=body_lift_begin') == 1)
    local at = {x=w.pos.x,y=w.pos.y}
    w.pull[1] = w.turn({x=.5,y=0,z=.50}, w.yaw); w.pull[1].w = 1
    w:frames(1.5, function() w.lean:tick(1, s, w.now) end)
    check('a lifted body is carried', size({x=w.pos.x-at.x,y=w.pos.y-at.y,z=0}) > .30 and w.feet[1].z > .40)
    w.pull[1].z = 0
    w:frames(1.5, function() w.lean:tick(1, s, w.now) end)
    check('and put down by the hands without a fall', w.feet[1].z == 0 and w.landed == nil)
    w.pull[1].z = .5
    w:frames(1.5, function() w.lean:tick(1, s, w.now) end)
    local high = w.feet[1].z
    w.lean:stop(1, 'extracted')
    check('pulling the blades out does not put it down at once', w.bodyFreed == 0)
    local t, lowest = nil, 0
    w:frames(1.5, function()
        if w.feet then
            if not t and w.feet[1].z <= 0 then t = w.now end
            if t then lowest = math.min(lowest, w.hips.z) end
        end
    end)
    check('it falls, the knees take it, and the game hears of it', high > .40 and w.landed and w.landed > .40 and w.hard == true and lowest < -.06)
    check('then the body is given back', w.bodyFreed == 1 and next(w.lean.support) == nil)
end

-- 22. Mort soulevé : le jeu reprend le corps tout de suite. Ennemi lourd ou boss : jamais soulevé.
do
    local w = walking(world(), {obeys=true})
    local s = w:plant('Chest', {x=0,y=.15,z=1.1}, {x=0,y=-1,z=0})
    s.lift = true
    w.pull[1] = {x=0,y=0,z=.50,w=1}
    w:frames(1, function() w.lean:tick(1, s, w.now) end)
    s.dead = true
    w.lean:tick(1, s, w.now)
    check('a dead body is not kept in the air', w.bodyFreed == 1 and next(w.lean.support) == nil)
    local heavy = walking(world(), {obeys=true})
    heavy.weight = .5
    local h = heavy:plant('Chest', {x=0,y=.15,z=1.1}, {x=0,y=-1,z=0})
    h.lift = true
    heavy.pull[1] = {x=0,y=0,z=.50,w=1}
    heavy:frames(1.5, function() heavy.lean:tick(1, h, heavy.now) end)
    check('a massive enemy stays on the ground', heavy.feet == nil or heavy.feet[1].z == 0)
end

-- 23. Ennemi qui n'est plus immobilisé : sa propre marche n'est pas prise pour un pas.
do
    local w = walking(world(), {})
    local s = w:plant('Chest', {x=0,y=.15,z=1.2}, {x=0,y=-1,z=0})
    s.held = false
    w:frames(1, function() w.pos = {x=w.pos.x+.004,y=w.pos.y,z=w.pos.z}; w.pull[1]={x=w.pos.x-100,y=0,z=0,w=1}; w.lean:tick(1, s, w.now) end)
    check('a free enemy walks by itself', w.lean.support.a.steps.taken == 0)
end
-- 24. Cloué au mur : la main lâche la lame, le corps reste où il est, même en l'air, sans vibrer dans la main.
do
    local w = walking(world(), {obeys=true})
    local s = w:plant('Chest', {x=0,y=.15,z=1.1}, {x=0,y=-1,z=0})
    s.lift = true
    w.pull[1] = {x=0,y=0,z=.50,w=1}
    w:frames(2, function() w.lean:tick(1, s, w.now) end)
    local high, pulses = w.feet[1].z, w.pulses
    s.fixed, w.pull[1] = true, {x=2,y=0,z=0,w=1}
    w:frames(2, function() w.lean:tick(1, s, w.now) end)
    check('a nailed body stays where it is', high > .40 and math.abs(w.feet[1].z-high) < .03 and w.bodyFreed == 0)
    check('the empty hand feels nothing', w.pulses == pulses)
    w.lean:stop(1, 'extracted')
    w:frames(1.5, function() end)
    check('and falls when the blade leaves', w.landed and w.bodyFreed == 1)
end
do
    local w=world(.7)
    local near=w:place(w.rest.Head)
    local function list() return {{actor=w.npc,key='a'}} end
    local function take(hand,amount,p,allowed)
        w.now=w.now+.03
        return w.lean:freeHand(hand,amount,p or near,allowed~=false,w.now,list)
    end
    check('26 pas de saisie automatique à l’équipement',not take(0,1))
    take(0,0)
    check('26 main libre sur la tête',take(0,1) and w.grips[0].bone=='Head')
    check('26 la tête suit le poignet',take(0,.7,w:place({x=.09,y=0,z=1.62})) and w.grips[0].off.x>.08)
    check('26 seconde prise katana prioritaire',not take(0,1,nil,false) and not w.grips[0])
    check('26 pas de reprise sans réouverture',not take(0,1))
    take(1,0); w.busy[1]=true
    check('26 le port garde une prise existante',not take(1,1))
    w.busy[1]=false; take(1,0)
    check('26 prise droite au torse',take(1,1,w:place(w.rest.Chest)) and w.grips[1].bone=='Chest')
    w.dead=true
    check('26 fin sur mort',not take(1,1) and not w.grips[1])
    w.dead=false; take(1,0)
    check('26 hors portée',not take(1,1,w.pos))
    take(1,0); take(1,1)
    w.lean:reset('test')
    check('26 fin au rechargement',not w.grips[1])
end
do
    local player={GetWorldPosition=function() return {x=0,y=0,z=0} end}
    local speed=0
    function player:GetVelocity() return {x=0,y=speed,z=0} end
    local target={x=0,y=1.1,z=0}
    local facing={x=0,y=1,z=0}
    local npc={GetWorldPosition=function()return target end,GetWorldForward=function()return facing end}
    local starts,stops=0,0
    local near,wall=true,false
    local watch=Lean.newWatch({
        live=function(_,n,ongoing) return n==npc and (ongoing or near) end,
        blocked=function()return wall end,
        reserve=function(p,n,weapon,t)
            assert(p==player and n==npc and weapon=='blade' and t>0 and t<=.30)
            starts=starts+1
            return true
        end,
        listen=function(n)assert(n==npc);stops=stops+1 end,
    })
    local e={actor=npc,key='id'}
    local function step(t,weapon)
        watch:update(player,weapon or 'blade',t,function()return {e} end)
        return watch:owns(npc,t)
    end
    speed=5
    check('28 pas de surprise en courant',not step(1))
    speed=1
    facing.y=-1
    check('28 pas de surprise de face',not step(2))
    facing.y=1
    wall=true
    check('28 aucun effet à travers un mur',not step(3))
    wall=false
    e.boss=true
    check('28 aucun effet sur un boss',not step(4))
    e.boss=false
    near=false
    check('28 aucun effet sur une cible méfiante',not step(5))
    near=true
    check('28 début du délai dès approche',step(6) and starts==1)
    near=false
    check('28 se relever ne coupe pas la réservation',step(6.5) and starts==2)
    check('28 seul le PNJ approché est concerné',not watch:owns({},6.5))
    check('28 juste avant expiration',step(10.49))
    check('28 expiration même si on reste sur place',not step(10.5) and stops==1)
    near=true
    check('28 pas de renouvellement sans sortir',not step(11))
    target.y=2.2
    step(12)
    target.y=.95
    check('28 retour possible après éloignement',step(13))
    watch:update(player,nil,13.1)
    check('28 fin immédiate au rangement',not watch:owns(npc,13.1) and stops==2)
end
do
    local w=world(.7)
    local p=w:place(w.rest.Head)
    local function list() return {{actor=w.npc,key='a'}} end
    local watch={owns=function(_,n)return w.npc==n end}
    local function try(grip,t,at) return w.lean:freeHand(0,grip,at or p,true,t,list,watch) end
    local fitted
    w.lean.deps.jaw=function(_,h) fitted=h;return true end
    try(0,1)
    try(1,1.1,w.pos)
    local lip=w:place({x=w.rest.Head.x,y=w.rest.Head.y+.095,z=w.rest.Head.z-.04})
    check('28 grip anticipé accepté quand la paume atteint la mâchoire',try(1,1.58,lip) and fitted and w.lean.free.mouth)
    check('28 la bouche suit le mouvement du visage',try(1,1.64) and fitted and w.lean.free.mouth)
    watch.owns=function()return false end
    check('28 retour des doigts en fin de fenêtre',try(1,1.7) and not fitted and not w.lean.free.mouth)
    try(0,1.8)
    try(1,1.9,w.pos)
    check('28 aucun verrouillage tardif sans réouverture',not try(1,2.7,lip))
    local id={i=0,j=0,k=0,r=1}
    local bones={pos=function() return p end,rot=function()return id end,model=function(v)return v end,
        capsule=function(side,center,axis)return side==0 and axis.z==1 and center.z==0 end}
    check('28 capsule de mâchoire dans le repère du poignet',Lean.jaw(0,p,bones))
    check('28 aucune capsule à distance',not Lean.jaw(0,w.pos,bones))
end
print(('Mantis body lean: %d checks passed'):format(checks))
