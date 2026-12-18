-- Lame laissée dans un corps ou un mur pendant que la main prend une autre arme.
-- Le jeu range alors la vraie arme. Le port garde à l'étui une copie cachée de l'arme en main :
-- c'est elle qui reste plantée. Elle retourne au port quand la vraie arme revient.
local Planted = {}

Planted.KEEP = 0.5        -- s : réservation de la copie, redite à chaque image
Planted.DRAW_WAIT = 2.5   -- s laissées au jeu pour remettre l'arme en main
Planted.log = function() end

-- deps : copies() (entités du port), parts(entity) ({class, name, mesh, look, on, toggle}), alive(entity),
--   keep(entity, seconds), busy(side, seconds), ask(item), grasp(side, on),
--   orphan() (vrai si le port a voulu supprimer la copie), despawn(entity).
function Planted.new(Drop, dropDeps, deps)
    local m = {}
    local own = {}
    for k, f in pairs(dropDeps) do own[k] = f end
    -- Réservée, la copie refuserait aussi nos propres attaches.
    for _, name in ipairs({'detach', 'attach', 'stick'}) do
        local f = dropDeps[name]
        own[name] = function(entity, ...)
            deps.keep(entity, 0)
            local ok, done = pcall(f, entity, ...)
            deps.keep(entity, Planted.KEEP)
            return ok and done
        end
    end
    own.stow = function() return true end
    m.drop = Drop.new(own)

    local function meshes(entity)
        local found, n = {}, 0
        for _, c in ipairs(deps.parts(entity) or {}) do
            if c.class:find('Mesh', 1, true) and c.mesh then
                found[('%s|%s|%s'):format(tostring(c.name), tostring(c.mesh), tostring(c.look))] = true
                n = n + 1
            end
        end
        return found, n
    end

    local function show(on)
        for _, c in ipairs(deps.parts(m.copy) or {}) do
            if c.class:find('Mesh', 1, true) and c.on ~= on then c.toggle(on) end
        end
    end

    function m:active() return self.live == true end

    -- La copie dont tous les modèles sont ceux de l'arme. Jamais celle d'une autre arme, ni d'un autre aspect.
    local function find(want)
        local best, most, seen = nil, 0, {count = 0, shaped = 0, closest = 0}
        for _, e in ipairs(deps.copies() or {}) do
            seen.count = seen.count + 1
            local have, n = meshes(e)
            if n > 0 then seen.shaped = seen.shaped + 1 end
            local same, hits = n > 0, 0
            for key in pairs(have) do
                if want[key] then hits = hits + 1 else same = false end
            end
            seen.closest = math.max(seen.closest, hits)
            if same and n > most and deps.alive(e) then best, most = e, n end
        end
        return best, seen
    end

    -- Cette copie est-elle celle de cette arme ?
    function m:same(entity, weapon)
        local ok, same = pcall(function()
            if not deps.alive(entity) then return false end
            local want, have, n = meshes(weapon), meshes(entity)
            for key in pairs(have) do if not want[key] then return false end end
            return n > 0
        end)
        return ok and same
    end

    -- Arme plantée, encore en main pour le jeu : retrouver sa copie, et garder son modèle pour la chercher encore.
    function m:prepare(weapon)
        if self.live then return false end
        self.copy, self.want = nil, nil
        local seen
        local ok = pcall(function()
            self.want = meshes(weapon)
            self.copy, seen = find(self.want)
        end)
        if ok and not self.copy and seen then
            Planted.log(('event=katana_planted_ready copy=false candidates=%d shaped=%d closest=%d')
                :format(seen.count, seen.shaped, seen.closest))
        else
            Planted.log('event=katana_planted_ready copy=' .. tostring(ok and self.copy ~= nil))
        end
        return self.copy ~= nil
    end

    -- `drop` : le suivi de la vraie arme. La copie reprend sa place exacte.
    function m:take(drop, now, item)
        if self.live then return false end
        -- Le port refait parfois ses copies : celle du plantage n'est peut-être plus là, une autre l'a remplacée.
        if not (self.copy and deps.alive(self.copy)) and self.want then
            local ok, again = pcall(find, self.want)
            self.copy = ok and again or nil
            if self.copy then Planted.log('event=katana_planted_found late=true') end
        end
        if not (self.copy and deps.alive(self.copy)) then return false end
        -- Un ancien changement de monde peut avoir laissé un avis de suppression.
        deps.orphan()
        if not self.drop:adopt(drop, self.copy) then
            deps.keep(self.copy, 0)
            return false
        end
        self.live, self.item, self.asked, self.hand = true, item, nil, nil
        show(true)
        deps.keep(self.copy, Planted.KEEP)
        Planted.log('event=katana_planted_copy')
        return true
    end

    local function finish(reason, visible)
        local side = m.closing
        m.live, m.item, m.asked, m.closing = false, nil, nil, nil
        if m.drop:active() then m.drop:abandon(reason) end
        if visible ~= nil then
            if side then pcall(deps.grasp, side, false) end
            -- Sans arme à représenter, la copie ne sert plus à personne.
            local useless = deps.orphan()
            pcall(show, visible and not useless)
            if useless then pcall(own.detach, m.copy) end
            pcall(deps.keep, m.copy, 0)
            if useless then pcall(deps.despawn, m.copy) end
        end
        m.copy, m.want = nil, nil
        Planted.log('event=katana_planted_end reason=' .. reason)
        return reason
    end

    -- `untouched` : partie quittée, les entités ne sont plus valables.
    function m:release(reason, untouched)
        if not self.live then return end
        if untouched then return finish(reason) end
        return finish(reason, true)
    end

    function m:hold() if self.live then deps.keep(self.copy, Planted.KEEP) end end

    -- hands, player : comme Drop:update. item : l'arme que le jeu tient en main.
    -- Rend 'back' (la vraie arme est revenue), 'recalled', 'home', 'late' ou 'lost' quand le suivi s'arrête.
    -- `m.hand` : la main qui a repris la lame et sa prise (nil : la prise d'origine), pour la vraie arme.
    function m:update(now, hands, player, item)
        if not self.live then return nil end
        if not deps.alive(self.copy) then return finish('lost') end
        deps.keep(self.copy, Planted.KEEP)
        if item ~= nil and item == self.item then return finish(self.asked and 'back' or 'recalled', false) end
        local d = self.drop
        if d:active() then
            d:update(now, hands, player)
            local s = d.s
            if s and s.mode == 'return' then
                d.s = nil
                return finish('home', true)
            end
            for side = 1, 2 do
                if s and (s.mode == 'seat' and s.side == side or Drop.claims(s, side)) then deps.busy(side, .25) end
            end
            local taken = s and (s.mode == 'pull' or s.mode == 'seat')
            if taken and not self.closing then
                self.closing = s.side
                deps.grasp(s.side, true, s)
            elseif self.closing and not self.asked and not taken then
                deps.grasp(self.closing, false)
                self.closing = nil
            end
            if s and s.mode == 'seat' and not self.asked then
                self.asked, self.hand = now, {side = s.side, hold = not s.natural and s.hold or nil}
                deps.grasp(s.side, true, s)
                Planted.log('event=katana_planted_taken asked=' .. tostring(deps.ask(self.item)))
            end
        end
        if self.asked then
            deps.busy(self.hand.side, .25)
            -- Le port la cache dès que l'arme est demandée, bien avant qu'elle soit là.
            show(true)
            if now - self.asked > Planted.DRAW_WAIT then return finish('late', true) end
        end
        return nil
    end

    return m
end

return Planted
