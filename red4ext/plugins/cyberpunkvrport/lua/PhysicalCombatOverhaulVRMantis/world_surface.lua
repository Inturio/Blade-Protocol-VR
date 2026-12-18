-- Lot 2 : impacts matériaux, rayures continues sur murs/voitures/décors, destructibles et crevaison de pneus.
-- Utilise uniquement des .effect memory-resident vérifiés dans Cyberpunk 2077 2.50 GOG.
local Surface = {}

Surface.MAX_MARKS = 256
Surface.MAX_SPARKS = 2
Surface.MARK_SPACING = 0.032      -- m : espacement net entre deux rayures consécutives
Surface.START_TRAVEL = 0.032      -- m : déplacement net minimal avant la 1re rayure (immunisé au tremblement)
Surface.SAME_FACE_DOT = 0.90
Surface.SAME_FACE_PLANE = 0.055   -- m
Surface.CONTACT_REACH = 0.095     -- m : proximité de la lame résolue après un micro-recul
Surface.HAND_RELEASE = 0.016      -- m : dégagement de la pointe brute du côté libre (hors contact PhysX)
Surface.HAND_RELEASE_TOUCH = 0.028 -- m : tolérance de maintien tant que PhysX confirme le contact mural
Surface.SCRAPE_MIN_SPEED = 0.20   -- m/s : vitesse tangentielle vectorielle mini pour engager une rayure
Surface.SCRAPE_STOP_SPEED = 0.11  -- m/s : en dessous, le grattage s'arrête et réancre la pointe
Surface.SCRAPE_STOP_HOLD = 0.09   -- s : durée d'immobilité avant coupure complète du grattage
Surface.AUDIO_MIN_SPEED = 0.30    -- m/s : vitesse vectorielle lissée mini pour son/haptique de frottement
Surface.STRIKE_SPEED = 1.05       -- m/s : vitesse mini pour endommager destructibles / vitres / pneus
Surface.STRIKE_INTO_MIN = 0.35    -- m/s : composante d'impact vers la surface requise pour un coup normal
Surface.STRIKE_COOLDOWN = 0.22    -- s par lame
Surface.SPARK_COOLDOWN = 0.24     -- s par lame (sobre, pas "too much")
Surface.SOUND_COOLDOWN = 0.24     -- s par lame
Surface.HAPTIC_COOLDOWN = 0.11    -- s par lame
Surface.SPARK_LIFE = 0.20         -- s

Surface.log = function() end

-- Chemins .effect vérifiés dans memoryresident_1_general.archive (CP2077 2.50).
Surface.DECAL_PATHS = {
    metal_car = {
        impact  = 'base\\fx\\weapons\\impacts\\metal_car\\melee\\imp_metal_car_decal_knife.effect',
        scratch = 'base\\fx\\weapons\\impacts\\metal_car\\melee\\imp_metal_car_decal_katana.effect',
    },
    metal = {
        impact  = 'base\\fx\\weapons\\impacts\\metal\\melee\\imp_metal_decal_knife.effect',
        scratch = 'base\\fx\\weapons\\impacts\\metal\\melee\\imp_metal_decal_katana.effect',
    },
    concrete = {
        impact  = 'base\\fx\\weapons\\impacts\\concrete\\melee\\imp_concrete_decal_knife.effect',
        scratch = 'base\\fx\\weapons\\impacts\\concrete\\melee\\imp_concrete_decal_katana.effect',
    },
    wood = {
        impact  = 'base\\fx\\weapons\\impacts\\wood\\melee\\imp_wood_decal_knife.effect',
        scratch = 'base\\fx\\weapons\\impacts\\wood\\melee\\imp_wood_decal_katana.effect',
    },
    glass = {
        impact  = 'base\\fx\\weapons\\impacts\\glass\\imp_glass_decal.effect',
        scratch = 'base\\fx\\weapons\\impacts\\glass\\melee\\imp_glass_decal_quick_melee.effect',
    },
    plastic = {
        impact  = 'base\\fx\\weapons\\impacts\\plastic\\melee\\imp_plastic_decal_knife.effect',
        scratch = 'base\\fx\\weapons\\impacts\\plastic\\melee\\imp_plastic_decal_katana.effect',
    },
    rubber = {
        impact  = 'base\\fx\\weapons\\impacts\\rubber\\imp_rubber_decal.effect',
        scratch = 'base\\fx\\weapons\\impacts\\rubber\\imp_rubber_decal.effect',
    },
    fabric = {
        impact  = 'base\\fx\\weapons\\impacts\\upholstery_car\\melee\\imp_upholstery_car_decal_katana.effect',
        scratch = 'base\\fx\\weapons\\impacts\\upholstery_car\\melee\\imp_upholstery_car_decal_katana.effect',
    },
    default = {
        impact  = 'base\\fx\\weapons\\impacts\\default\\imp_default_decal.effect',
        scratch = 'base\\fx\\weapons\\impacts\\default\\melee\\imp_default_decal_katana.effect',
    },
}

-- Familles qui produisent des étincelles au choc/frottement contre l'acier (false sur bois, verre, plastique, tissu).
Surface.SPARK_FAMILIES = {
    metal_car = 1.05,
    metal = 1.00,
    concrete = 1.45,
}

-- Lame plantée dans le décor : profondeur où la pointe disparaît (m), éclats et entaille propres à la matière.
-- `names` : reconnues avant les familles ci-dessus. Chemins vérifiés dans les archives du jeu 2.51.
local IMP = 'base\\fx\\weapons\\impacts\\'
Surface.STAB = {
    sand     = {depth = .16, like = 'fabric', names = {'sand', 'dirt', 'soil', 'mud', 'gravel'},
        burst = IMP .. 'sand\\imp_sand_refl.effect', mark = IMP .. 'sand\\imp_sand_decal.effect'},
    grass    = {depth = .16, like = 'fabric', names = {'grass', 'vegetation', 'foliage'},
        burst = IMP .. 'grass\\imp_grass_refl.effect', mark = IMP .. 'sand\\imp_sand_decal.effect'},
    paper    = {depth = .12, like = 'wood', names = {'paper', 'cardboard'},
        burst = IMP .. 'paper\\imp_paper_refl.effect', mark = IMP .. 'paper\\imp_paper_decal.effect'},
    plaster  = {depth = .10, like = 'concrete', names = {'plaster'},
        burst = IMP .. 'plaster\\imp_plaster_refl.effect', mark = IMP .. 'plaster\\imp_plaster_decal.effect'},
    brick    = {depth = .07, like = 'concrete', names = {'brick'},
        burst = IMP .. 'brick\\imp_brick_refl.effect', mark = IMP .. 'brick\\imp_brick_decal.effect'},
    ceramic  = {depth = .06, like = 'concrete', names = {'ceramic', 'tile'},
        burst = IMP .. 'ceramic\\imp_ceramic_refl.effect', mark = IMP .. 'ceramic\\imp_ceramic_decal.effect'},
    fabric   = {depth = .13, mark = IMP .. 'upholstery_car\\melee\\imp_upholstery_car_decal_knife.effect'},
    wood     = {depth = .11, burst = IMP .. 'wood\\melee\\imp_wood_refl_katana.effect'},
    plastic  = {depth = .09, burst = IMP .. 'plastic\\imp_plastic_refl.effect'},
    rubber   = {depth = .09, burst = IMP .. 'rubber\\imp_rubber_refl.effect'},
    metal_car = {depth = .07, burst = IMP .. 'metal\\melee\\imp_metal_refl_katana.effect'},
    concrete = {depth = .06, burst = IMP .. 'concrete\\melee\\imp_concrete_refl_katana.effect'},
    default  = {depth = .06, burst = IMP .. 'concrete\\melee\\imp_concrete_refl_katana.effect'},
    glass    = {depth = .05, burst = IMP .. 'glass\\imp_glass_refl.effect'},
    metal    = {depth = .045, burst = IMP .. 'metal\\melee\\imp_metal_refl_katana.effect', cue = 'w_melee_katana_impact_block'},
    flesh    = {depth = 0},
}
Surface.STAB_ORDER = {'plaster', 'brick', 'ceramic', 'sand', 'grass', 'paper'}

local function finite3(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
        and math.abs(v.x) < math.huge and math.abs(v.y) < math.huge and math.abs(v.z) < math.huge
end

local function sub(a, b) return {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z} end
local function add(a, b, s) return {x = a.x + b.x * s, y = a.y + b.y * s, z = a.z + b.z * s} end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function cross(a, b)
    return {x = a.y*b.z-a.z*b.y, y = a.z*b.x-a.x*b.z, z = a.x*b.y-a.y*b.x}
end
local function unit(v)
    local n = math.sqrt(dot(v, v))
    if n > 1e-4 then return {x = v.x / n, y = v.y / n, z = v.z / n}, n end
end
local function v4(v, w) return Vector4.new(v.x, v.y, v.z, w) end

function Surface.materialName(raw)
    if raw == nil then return '' end
    if type(raw) == 'string' then return raw:lower() end
    if type(NameToString) == 'function' then
        local ok, s = pcall(NameToString, raw)
        if ok and type(s) == 'string' then return s:lower() end
    end
    return tostring(raw):lower()
end

function Surface.classify(rawMaterial)
    local m = Surface.materialName(rawMaterial)
    if m == '' then return 'default' end
    if m:find('flesh', 1, true) or m:find('meat', 1, true) or m:find('blood', 1, true) then
        return 'flesh'
    end
    if m:find('tire', 1, true) or m:find('rubber', 1, true) then return 'rubber' end
    if m:find('glass', 1, true) or m:find('plexiglass', 1, true) or m:find('neon', 1, true) then return 'glass' end
    if m:find('metal_car', 1, true) or m:find('car_metal', 1, true) then return 'metal_car' end
    if m:find('metal', 1, true) or m:find('cyberware', 1, true) or m:find('armor', 1, true)
        or m:find('chrome', 1, true) or m:find('ricochet', 1, true) then
        return 'metal'
    end
    if m:find('wood', 1, true) or m:find('cardboard', 1, true) or m:find('paper', 1, true) then return 'wood' end
    if m:find('plastic', 1, true) or m:find('vinyl', 1, true) or m:find('electronic', 1, true) then return 'plastic' end
    if m:find('upholstery', 1, true) or m:find('fabric', 1, true) or m:find('carpet', 1, true)
        or m:find('leather', 1, true) then
        return 'fabric'
    end
    if m:find('concrete', 1, true) or m:find('asphalt', 1, true) or m:find('stone', 1, true)
        or m:find('brick', 1, true) or m:find('plaster', 1, true) or m:find('tile', 1, true)
        or m:find('ceramic', 1, true) then
        return 'concrete'
    end
    return 'default'
end

-- Réglages de la matière touchée par une lame plantée, et son nom.
function Surface.stabOf(rawMaterial)
    local m = Surface.materialName(rawMaterial)
    local family = Surface.classify(m)
    if family == 'default' or family == 'concrete' or family == 'wood' then
        for _, kind in ipairs(Surface.STAB_ORDER) do
            for _, name in ipairs(Surface.STAB[kind].names) do
                if m:find(name, 1, true) then return Surface.STAB[kind], kind end
            end
        end
    end
    return Surface.STAB[family] or Surface.STAB.default, Surface.STAB[family] and family or 'default'
end

function Surface.new(deps)
    local s = {
        deps = deps or {},
        marks = {},
        sparks = {},
        resources = {},
        bulletPreset = nil,
        staticGroup = nil,
        hands = {
            {active = false, scratching = false, struckFace = false, stillTime = 0, smoothVel = {x = 0, y = 0, z = 0},
             strikeAt = 0, sparkAt = 0, soundAt = 0, hapticAt = 0},
            {active = false, scratching = false, struckFace = false, stillTime = 0, smoothVel = {x = 0, y = 0, z = 0},
             strikeAt = 0, sparkAt = 0, soundAt = 0, hapticAt = 0},
        },
        initialized = false,
    }

    local function makeFx(path)
        if not FxResource then return nil end
        local ok, res = pcall(function()
            local r = FxResource.new()
            r.effect = path
            return r
        end)
        return ok and res or nil
    end

    function s:init()
        if self.initialized then return end
        self.initialized = true
        if CName then
            self.bulletPreset = CName.new('Bullet logic')
            self.staticGroup = CName.new('Static')
            self.soundScrapeFast = CName.new('w_cyb_mantis_scrape_fast')
            self.soundScrapeMed = CName.new('w_cyb_mantis_scrape_medium')
            self.soundRing = CName.new('w_cyb_mantis_ring')
            self.soundWhoosh = CName.new('w_cyb_mantis_whoosh_fast')
        end
        for fam, paths in pairs(Surface.DECAL_PATHS) do
            self.resources[fam] = {
                impact = makeFx(paths.impact),
                scratch = makeFx(paths.scratch),
            }
        end
        self.sparkImpact = makeFx('base\\fx\\weapons\\impacts\\metal\\melee\\imp_metal_refl_chainsword.effect')
        self.sparkScrape = makeFx('base\\fx\\weapons\\impacts\\metal\\melee\\imp_metal_refl_katana.effect')
    end

    local function spawnFx(res, point, direction, up)
        if not res then return nil end
        local fx = Game and Game.GetFxSystem and Game.GetFxSystem()
        if not fx then return nil end
        local pose = WorldTransform.new()
        WorldTransform.SetPosition(pose, v4(point, 1))
        local oriented = false
        if Quaternion and Quaternion.BuildFromDirectionVector and WorldTransform.SetOrientation then
            oriented = pcall(function()
                local vert = up or (math.abs(direction.z) > .9 and {x = 0, y = 1, z = 0} or {x = 0, y = 0, z = 1})
                local rot = Quaternion.BuildFromDirectionVector(v4(direction, 0), v4(vert, 0))
                if not rot then error('missing decal orientation') end
                if up and Quaternion.GetRight and Quaternion.GetUp then
                    local right, actualUp = Quaternion.GetRight(rot), Quaternion.GetUp(rot)
                    if not (finite3(right) and finite3(actualUp) and dot(right, cross(direction, up)) > .90
                        and dot(actualUp, up) > .90) then error('decal axes rejected') end
                end
                WorldTransform.SetOrientation(pose, rot)
            end)
        end
        if up and not oriented then return nil, 'orientation' end
        local ok, inst = pcall(function() return fx:SpawnEffect(res, pose, false) end)
        return ok and inst or nil
    end

    local function spawnDecal(self, family, point, normal, tangent, own)
        local pair = self.resources[family] or self.resources.default
        if not pair then return false end
        local useScratch = family == 'default'
        local res = own or useScratch and (pair.scratch or pair.impact) or (pair.impact or pair.scratch)
        if not res then return false end
        local placed = add(point, normal, 0.009)
        -- Le projecteur a sa profondeur suivant Z et sa longueur suivant X.
        -- Canonicalise le sens horizontal (droite->gauche = gauche->droite) pour une projection strictement symétrique.
        local across = unit(cross(normal, tangent))
        if not across then return false end
        if across.z < -0.15 then
            across = {x = -across.x, y = -across.y, z = -across.z}
        end
        local inst, errorReason = spawnFx(res, placed, across, normal)
        if errorReason and not self.orientationWarned then
            self.orientationWarned = true
            Surface.log('event=surface_scratch_rejected reason=orientation')
        end
        if not inst then return false end
        if #self.marks >= Surface.MAX_MARKS then
            local old = table.remove(self.marks, 1)
            pcall(function() old:Kill() end)
        end
        self.marks[#self.marks + 1] = inst
        local paths = Surface.DECAL_PATHS[family] or Surface.DECAL_PATHS.default
        return true, useScratch and (paths.scratch or paths.impact) or paths.impact
    end

    local function spawnSpark(self, family, point, normal, tangent, speed, element, elemFxTable)
        local elemRes = element and element ~= 'physical' and elemFxTable and elemFxTable[element]
        local minSpd = Surface.SPARK_FAMILIES[family]
        local res = nil
        if elemRes and speed >= 0.70 then
            res = elemRes
        elseif minSpd and speed >= minSpd then
            res = (speed >= 2.6 and self.sparkImpact) or self.sparkScrape or self.sparkImpact
        end
        if not res then return false end
        local dir = tangent and unit(add(normal, tangent, 1.1)) or normal
        local inst = spawnFx(res, add(point, normal, 0.02), dir)
        if not inst then return false end
        if #self.sparks >= Surface.MAX_SPARKS then
            local old = table.remove(self.sparks, 1)
            pcall(function() old:Kill() end)
        end
        self.sparks[#self.sparks + 1] = {instance = inst, remaining = Surface.SPARK_LIFE}
        return true
    end

    local function playCue(self, player, family, speed)
        local play = self.deps.playSound
        if not (play and player) then return end
        local cue = self.soundScrapeMed
        if family == 'glass' then
            cue = self.soundRing or self.soundScrapeMed
        elseif family == 'fabric' or family == 'wood' then
            cue = self.soundWhoosh or self.soundScrapeMed
        elseif (family == 'metal' or family == 'metal_car') and speed >= 2.2 then
            cue = self.soundScrapeFast or self.soundScrapeMed
        end
        if cue then pcall(play, player, cue) end
    end

    -- Une lame s'enfonce dans ce mur : éclats, entaille et son de sa matière. Rend le nom de la matière.
    function s:stab(player, hit, axis)
        if not (hit and finite3(hit.point) and finite3(hit.normal)) then return nil end
        self:init()
        local stab, kind = Surface.stabOf(hit.material)
        if stab.depth <= 0 then return nil end
        self.stabFx = self.stabFx or {}
        local fx = self.stabFx[kind]
        if not fx then
            fx = {burst = stab.burst and makeFx(stab.burst), mark = stab.mark and makeFx(stab.mark), cue = stab.cue and CName and CName.new(stab.cue)}
            self.stabFx[kind] = fx
        end
        if fx.burst then spawnFx(fx.burst, add(hit.point, hit.normal, 0.01), hit.normal) end
        local up = math.abs(hit.normal.z) > .9 and {x = 0, y = 1, z = 0} or {x = 0, y = 0, z = 1}
        spawnDecal(self, stab.like or kind, hit.point, hit.normal, up, fx.mark)
        if fx.cue then
            if self.deps.playSound and player then pcall(self.deps.playSound, player, fx.cue) end
        else playCue(self, player, stab.like or kind, 1) end
        return kind
    end

    local function haptic(self, side, amp, ms)
        local fn = self.deps.hapticPulse
        if fn then pcall(fn, side - 1, amp, ms) end
    end

    local function isPuppetHit(res)
        if not (res and TraceResult and type(TraceResult.GetHitEntity) == 'function') then return false end
        local ok, ent = pcall(TraceResult.GetHitEntity, res)
        if not (ok and ent) then return false end
        local okA, isPuppet = pcall(function() return ent:IsA('ScriptedPuppet') end)
        return okA and isPuppet == true
    end

    local function raySurface(self, queries, from, to)
        local a, b = v4(from, 1), v4(to, 1)
        local ok, hit, res
        if self.bulletPreset and queries.SyncRaycastByQueryPreset then
            ok, hit, res = pcall(function()
                return queries:SyncRaycastByQueryPreset(a, b, self.bulletPreset, false, false)
            end)
            if ok and hit and res and finite3(res.position) and finite3(res.normal) then
                if isPuppetHit(res) then return nil end
                local n = unit(res.normal)
                if n then return {point = res.position, normal = n, material = res.material} end
            end
        end
        if self.staticGroup and queries.SyncRaycastByCollisionGroup then
            ok, hit, res = pcall(function()
                return queries:SyncRaycastByCollisionGroup(a, b, self.staticGroup, false, false)
            end)
            if ok and hit and res and finite3(res.position) and finite3(res.normal) then
                if isPuppetHit(res) then return nil end
                local n = unit(res.normal)
                if n then return {point = res.position, normal = n, material = res.material} end
            end
        end
        return nil
    end

    function s:ageSparks(dt)
        for i = #self.sparks, 1, -1 do
            self.sparks[i].remaining = self.sparks[i].remaining - dt
            if self.sparks[i].remaining <= 0 then
                pcall(function() self.sparks[i].instance:Kill() end)
                table.remove(self.sparks, i)
            end
        end
    end

    local function resetHand(h)
        h.active = false
        h.lastTip = nil
        h.markAnchor = nil
        h.normal = nil
        h.scratching = false
        h.struckFace = false
        h.stillTime = 0
        h.hadVel = false
        h.smoothVel = {x = 0, y = 0, z = 0}
        h.revDir = nil
        h.revDist = 0
        h.revCount = 0
        h.frictionSpeed = 0
    end

    function s:clearHands()
        for side = 1, 2 do resetHand(self.hands[side]) end
    end

    function s:frictionSpeed(side, now)
        if self.frictionAt ~= now then return 0 end
        return self.hands[side].frictionSpeed or 0
    end

    function s:shutdown()
        self:clearHands()
        for _, sp in ipairs(self.sparks) do pcall(function() sp.instance:Kill() end) end
        for _, m in ipairs(self.marks) do pcall(function() m:Kill() end) end
        self.sparks, self.marks = {}, {}
    end

    -- Appelé à chaque image hors grimpe / hors finisher pour les 2 lames déployées.
    -- ctx = {player, weapon, blades, prevBlades, deployed, dt, now, touching, lastFleshHit, bladeClash, element, elemFx}
    function s:update(ctx)
        if not self.initialized then self:init() end
        self:ageSparks(ctx.dt or 0.016)
        local queries = Game and Game.GetSpatialQueriesSystem and Game.GetSpatialQueriesSystem()
        if not (queries and ctx.player and ctx.blades) then
            self:clearHands()
            return
        end
        local now = ctx.now or 0
        local dt = ctx.dt or 0.016
        self.frictionAt = now
        for side = 1, 2 do
            local h = self.hands[side]
            h.frictionSpeed = 0
            local cur = ctx.deployed and ctx.deployed[side] and ctx.blades[side]
            local prev = ctx.prevBlades and ctx.prevBlades[side]
            local fleshRecent = ctx.lastFleshHit and (now - (ctx.lastFleshHit[side] or 0) < 0.35)
            local impaling = ctx.skewerActive and ctx.skewerActive[side] == true
            local nearCorpse = ctx.nearCorpse and ctx.nearCorpse[side] == true
            if not (cur and cur.base and cur.tip) or ctx.bladeClash or fleshRecent or impaling or nearCorpse then
                resetHand(h)
            else
                local axis, bladeLen = unit(sub(cur.tip, cur.base))
                local tipMove = prev and prev.tip and sub(cur.tip, prev.tip) or {x = 0, y = 0, z = 0}
                local tipSpeed = dt > 0 and (math.sqrt(dot(tipMove, tipMove)) / dt) or 0
                local physxTouch = ctx.touching and ctx.touching[side] == true
                if axis and (physxTouch or tipSpeed >= 0.55 or h.active) then
                    -- Balaye de la base vers 4,5 cm au-delà de la pointe + sondes transverses guidées par PhysX
                    -- afin que la lame raye dans TOUS les sens (aller, retour, haut, bas, revers oblique).
                    local endPt = add(cur.tip, axis, 0.045)
                    local path = ctx.pathBlades and ctx.pathBlades[side]
                    local rawTip = path and path.tip
                    local releaseLimit = physxTouch and Surface.HAND_RELEASE_TOUCH or Surface.HAND_RELEASE
                    local hit, supported
                    if h.active and h.normal and h.point then
                        local rawDepth = rawTip and dot(sub(rawTip, h.point), h.normal)
                        local solvedDepth = dot(sub(cur.tip, h.point), h.normal)
                        if rawDepth and rawDepth <= releaseLimit and math.abs(solvedDepth) <= Surface.CONTACT_REACH then
                            -- Revérifie la face à l'endroit visé, même si la pointe simulée a légèrement reculé.
                            local center = add(rawTip, h.normal, -rawDepth)
                            hit = raySurface(self, queries, add(center, h.normal, .035), add(center, h.normal, -.035))
                            supported = hit and dot(h.normal, hit.normal) >= Surface.SAME_FACE_DOT
                                and math.abs(dot(sub(hit.point, h.point), h.normal)) <= Surface.SAME_FACE_PLANE
                        end
                        if not hit then
                            hit = raySurface(self, queries, add(cur.tip, h.normal, .035), add(cur.tip, h.normal, -.035))
                        end
                    end
                    if not hit and rawTip then
                        local pushVec = sub(rawTip, cur.tip)
                        local pushDir, pushLen = unit(pushVec)
                        if pushDir and pushLen >= 0.004 then
                            hit = raySurface(self, queries, add(cur.tip, pushDir, -0.045), add(cur.tip, pushDir, 0.095))
                            if not hit and bladeLen and bladeLen > 0.12 then
                                local mid70 = add(cur.base, axis, bladeLen * 0.72)
                                hit = raySurface(self, queries, add(mid70, pushDir, -0.045), add(mid70, pushDir, 0.095))
                            end
                        end
                    end
                    if not hit then hit = raySurface(self, queries, cur.base, endPt) end
                    if not hit and prev and prev.tip and tipSpeed >= 0.60 then
                        hit = raySurface(self, queries, prev.tip, endPt)
                    end
                    if not hit and physxTouch then
                        -- Lame quasi parallèle au mur (revers / tranchant plat) : sonde orthogonalement autour de la pointe.
                        local ref = math.abs(axis.z) < 0.85 and {x = 0, y = 0, z = 1} or {x = 1, y = 0, z = 0}
                        local u1 = unit(cross(axis, ref))
                        local u2 = u1 and unit(cross(axis, u1))
                        if u1 and u2 then
                            local dirs = {u1, {x = -u1.x, y = -u1.y, z = -u1.z}, u2, {x = -u2.x, y = -u2.y, z = -u2.z}}
                            for _, d in ipairs(dirs) do
                                hit = raySurface(self, queries, add(cur.tip, d, -0.03), add(cur.tip, d, 0.075))
                                if hit then break end
                            end
                        end
                    end
                    local family = hit and Surface.classify(hit.material) or nil
                    if hit and family ~= 'flesh' then
                        local material = Surface.materialName(hit.material)
                        local tipSolved = cur.tip
                        local tipRaw = rawTip
                        local depth = dot(sub(tipSolved, hit.point), hit.normal)
                        if math.abs(depth) > Surface.SAME_FACE_PLANE and bladeLen and bladeLen > 0.12 then
                            -- Si le contact a lieu sur le tranchant avant plutôt qu'à l'extrême pointe,
                            -- projette le suivi sur ce point réel de la lame (permet les rayures en revers/oblique).
                            local projT = math.max(0.25, math.min(1.0, dot(sub(hit.point, cur.base), axis) / bladeLen))
                            local bladePt = add(cur.base, axis, projT * bladeLen)
                            local bladeDepth = dot(sub(bladePt, hit.point), hit.normal)
                            if math.abs(bladeDepth) < math.abs(depth) then
                                tipSolved = bladePt
                                depth = bladeDepth
                                if rawTip then
                                    tipRaw = add(bladePt, sub(rawTip, cur.tip), 1)
                                end
                            end
                        end
                        local rawDepth = tipRaw and dot(sub(tipRaw, hit.point), hit.normal)
                        local useRaw = rawDepth and rawDepth <= releaseLimit
                        local close = math.abs(depth) <= (supported and Surface.CONTACT_REACH or Surface.SAME_FACE_PLANE)
                        local held = close and (not rawDepth or useRaw)
                        local tip = useRaw and tipRaw or tipSolved
                        local projected = add(tip, hit.normal, -dot(sub(tip, hit.point), hit.normal))
                        local travel = h.lastTip and sub(projected, h.lastTip)
                        local sameFace = h.active and travel and h.markAnchor and material == h.material
                            and dot(h.normal, hit.normal) >= Surface.SAME_FACE_DOT
                            and math.abs(dot(travel, hit.normal)) <= Surface.SAME_FACE_PLANE
                        local segment = sameFace and add(travel, hit.normal, -dot(travel, hit.normal))
                        local stepDist = segment and math.sqrt(dot(segment, segment)) or 0
                        local markResource
                        local smoothSpeed = 0
                        local activeTangent = nil
                        if not sameFace or not held or stepDist > .22 then
                            h.markAnchor = held and projected or nil
                            h.scratching = false
                            if not sameFace then h.struckFace = false end
                            h.stillTime = 0
                            h.hadVel = false
                            h.smoothVel = {x = 0, y = 0, z = 0}
                            h.revDir = nil
                            h.revDist = 0
                            h.revCount = 0
                        else
                            -- Filtre vectoriel EMA : les tremblements +/- en va-et-vient s'annulent à ~0 m/s,
                            -- tandis qu'un vrai demi-tour soutenu (>= 2 images cohérentes dans le nouveau sens) réagit vite.
                            local instVel = dt > 0 and {x = segment.x / dt, y = segment.y / dt, z = segment.z / dt}
                                or {x = 0, y = 0, z = 0}
                            local instDir = stepDist > 0.001 and unit(segment) or nil
                            local reversed = false
                            if h.scratching and h.hadVel and instDir and dot(instVel, h.smoothVel) < -0.02 then
                                if h.revDir and dot(instDir, h.revDir) >= 0.70 then
                                    h.revCount = (h.revCount or 0) + 1
                                    h.revDist = (h.revDist or 0) + stepDist
                                    if h.revCount >= 2 and h.revDist >= 0.016 then
                                        reversed = true
                                    end
                                else
                                    h.revDir = instDir
                                    h.revCount = 1
                                    h.revDist = stepDist
                                end
                            else
                                h.revDir = nil
                                h.revCount = 0
                                h.revDist = 0
                            end
                            if reversed then
                                h.smoothVel = instVel
                                h.stillTime = 0
                                h.revDir = nil
                                h.revCount = 0
                                h.revDist = 0
                                if h.lastTip then h.markAnchor = h.lastTip end
                            elseif not h.hadVel and stepDist >= Surface.START_TRAVEL then
                                h.smoothVel = instVel
                                h.hadVel = true
                            else
                                local alpha = 1 - math.exp(-math.max(dt, 0.004) / 0.050)
                                h.smoothVel = {
                                    x = h.smoothVel.x + (instVel.x - h.smoothVel.x) * alpha,
                                    y = h.smoothVel.y + (instVel.y - h.smoothVel.y) * alpha,
                                    z = h.smoothVel.z + (instVel.z - h.smoothVel.z) * alpha,
                                }
                                h.hadVel = true
                            end
                            smoothSpeed = math.sqrt(dot(h.smoothVel, h.smoothVel))

                            -- Mesure le déplacement NET depuis l'ancre sur la face (jamais d'accumulation de tremblement).
                            local anchorVec = sub(projected, h.markAnchor)
                            local anchorTang = add(anchorVec, hit.normal, -dot(anchorVec, hit.normal))
                            local anchorDist = math.sqrt(dot(anchorTang, anchorTang))
                            if smoothSpeed < Surface.SCRAPE_STOP_SPEED then
                                h.stillTime = (h.stillTime or 0) + dt
                                if h.stillTime >= Surface.SCRAPE_STOP_HOLD then
                                    h.scratching = false
                                    h.markAnchor = projected
                                    anchorDist = 0
                                end
                            else
                                h.stillTime = 0
                            end

                            local needed = h.scratching and Surface.MARK_SPACING or Surface.START_TRAVEL
                            if anchorDist >= needed and (h.scratching or smoothSpeed >= Surface.SCRAPE_MIN_SPEED) then
                                h.scratching = true
                                local chordDir = unit(anchorTang)
                                local stepDir = stepDist > .001 and unit(segment) or chordDir
                                activeTangent = stepDir or chordDir
                                if chordDir then
                                    if anchorDist < Surface.MARK_SPACING * 1.85 then
                                        local marked, resource = spawnDecal(self, family, projected, hit.normal, activeTangent)
                                        if marked then markResource = resource end
                                        h.markAnchor = projected
                                    else
                                        local placedCount = 0
                                        while anchorDist >= Surface.MARK_SPACING and placedCount < 6 do
                                            h.markAnchor = add(h.markAnchor, chordDir, Surface.MARK_SPACING)
                                            anchorDist = anchorDist - Surface.MARK_SPACING
                                            local marked, resource = spawnDecal(self, family, h.markAnchor, hit.normal, chordDir)
                                            if marked then markResource = resource end
                                            placedCount = placedCount + 1
                                        end
                                    end
                                end
                            elseif h.scratching and smoothSpeed >= Surface.AUDIO_MIN_SPEED then
                                activeTangent = unit(h.smoothVel) or (stepDist > .001 and unit(segment) or nil)
                            end
                        end
                        h.lastTip = held and projected or nil
                        if markResource and not self.scratchReported then
                            self.scratchReported = true
                            Surface.log(('event=surface_scratch side=%d family=%s spacing_m=%.2f effect=%s'):format(
                                side, family, Surface.MARK_SPACING, markResource))
                        end
                        -- La chaleur du katana suit le frottement même entre deux traces sonores.
                        if ctx.katana and ctx.katana.side==side and sameFace and held and stepDist<=.22 and family~='rubber' then
                            h.frictionSpeed = smoothSpeed
                        end
                        if sameFace and held and h.scratching and smoothSpeed >= Surface.AUDIO_MIN_SPEED and stepDist <= .22 then
                            if family ~= 'rubber' then h.frictionSpeed = smoothSpeed end
                            local tangent = activeTangent or unit(h.smoothVel) or unit(segment)
                            if now - h.sparkAt >= Surface.SPARK_COOLDOWN
                                and spawnSpark(self, family, hit.point, hit.normal, tangent, smoothSpeed,
                                    ctx.katana and ctx.katana.side~=side and ctx.katana.otherElement or ctx.element, ctx.elemFx) then
                                h.sparkAt = now
                            end
                            if now - h.hapticAt >= Surface.HAPTIC_COOLDOWN then
                                h.hapticAt = now
                                haptic(self, side, math.min(0.28, 0.12 + smoothSpeed * 0.05), 18)
                            end
                            if now - h.soundAt >= 0.34 then
                                h.soundAt = now
                                playCue(self, ctx.player, family, smoothSpeed)
                            end
                        end
                        h.active, h.normal, h.material, h.point = held, hit.normal, material, hit.point

                        -- Destruction caméras / vitres / objets destructibles et crevaison de pneus :
                        -- Un seul impact franc par contact (jamais de coups répétés quand la lame reste posée
                        -- ou glisse sur une carrosserie de voiture ; il faut décoller la lame pour refrapper).
                        local strikeMove = ctx.bodyDelta and sub(tipMove, ctx.bodyDelta) or tipMove
                        local strikeSpeed = ctx.strikeSpeeds and (ctx.strikeSpeeds[side] or 0)
                            or (dt > 0 and math.sqrt(dot(strikeMove, strikeMove)) / dt or 0)
                        local intoSpeed = dt > 0 and (-dot(strikeMove, hit.normal) / dt) or 0
                        local freshImpact = (not sameFace)
                            and (intoSpeed >= Surface.STRIKE_INTO_MIN or strikeSpeed >= 1.85)
                        local thrustOnRest = sameFace and not h.struckFace
                            and intoSpeed >= 0.95 and strikeSpeed >= 1.40
                        local weapon=ctx.katana and ctx.katana.side==side and ctx.katana.weapon or ctx.weapon
                        if (weapon or ctx.hybrid) and not h.struckFace and (freshImpact or thrustOnRest)
                            and strikeSpeed >= Surface.STRIKE_SPEED
                            and now - h.strikeAt >= Surface.STRIKE_COOLDOWN
                            and type(ctx.player.PCOMantisWorldStrike) == 'function' then
                            h.strikeAt = now
                            h.struckFace = true
                            -- Traverse directement le point d'impact trouvé le long de la normale pour garantir
                            -- l'atteinte des vitres de voiture / écrans / destructibles même sur un coup oblique.
                            local strikeFrom = add(hit.point, hit.normal, 0.14)
                            local strikeTo = add(hit.point, hit.normal, -0.14)
                            local okS, code = pcall(function()
                                return ctx.player:PCOMantisWorldStrike(weapon, v4(strikeFrom, 1), v4(strikeTo, 1), strikeSpeed >= 2.6)
                            end)
                            if okS and type(code) == 'number' and code >= 2 then
                                if code == 3 then
                                    haptic(self, side, 0.72, 55)
                                    playCue(self, ctx.player, 'rubber', tipSpeed)
                                    Surface.log(('event=world_tire_popped side=%d speed=%.2f'):format(side, strikeSpeed))
                                else
                                    haptic(self, side, 0.55, 40)
                                    if family == 'glass' then playCue(self, ctx.player, 'glass', strikeSpeed) end
                                    Surface.log(('event=world_destructible_hit side=%d family=%s speed=%.2f'):format(side, family, strikeSpeed))
                                end
                            end
                        elseif held and sameFace and strikeSpeed < 0.85 then
                            -- Une lame posée calmement sur une carrosserie/objet verrouille la face :
                            -- aucun coup parasite tant qu'on ne la décolle pas.
                            h.struckFace = true
                        end
                    else
                        resetHand(h)
                    end
                else
                    resetHand(h)
                end
            end
        end
    end

    return s
end

return Surface
