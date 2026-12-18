-- Sang sur les lames Mantis : gouttes au sol durables + projection samouraï (chiburi) sur geste brusque
-- Le film partage l'apparence du tranchant et se pilote avec level().
-- Utilise exclusivement des .effect 100 % DRM_AllStatic (ROT_Static, loops=0, ar=0, profondeur Z >= 15 cm) vérifiés
-- dans memoryresident_1_general.archive (CP2077 2.50 GOG), et exploite automatiquement les décals haute visibilité
-- de ##GoreRunners s'il est installé.
local Blood = {}
local Hybrid = require('hybrid_visual')

Blood.MAX_DECALS = 36
Blood.DECAL_TTL = 28.0             -- s : nettoyage garanti des taches au sol/mur
Blood.DRY_RATE = 0.012             -- /s : séchage lent (~45–60 s pour laisser le temps de voir goutter puis faire chiburi)
Blood.DRIP_MIN_LEVEL = 0.08        -- quantité minimale de sang pour continuer à goutter
Blood.DRIP_COST = 0.018            -- perte douce à chaque goutte (~30 gouttes visibles après un combat)
Blood.DRIP_MIN_INTERVAL = 0.45     -- s entre deux gouttes lame trempée
Blood.DRIP_MAX_INTERVAL = 1.20     -- s entre deux gouttes lame presque sèche
Blood.DRIP_MAX_BLADE_SPEED = 1.85  -- m/s : au-dessus, la lame fend l'air (pas de goutte verticale calme)
Blood.DRIP_RAY_DROP = 2.80         -- m : portée verticale vers le sol
-- Vitesse et accélération verticales de l'émetteur de la goutte dans l'archive.
local dropGravity, dropLifetime = 9.81, .80
local dropMesh = 'pco_vr\\mantis\\blood_drop_red.ent'
local flickMesh = 'pco_vr\\mantis\\blood_flick_red.ent'
local dropOrientation = {x=0, y=0, z=0, w=1}

Blood.CHIBURI_MIN_LEVEL = 0.12     -- sang minimal pour déclencher un geste chiburi
Blood.CHIBURI_ARM_SPEED = 2.4      -- m/s : début du mouvement du contrôleur
Blood.CHIBURI_PEAK_SPEED = 4.4     -- m/s : pic d'un fouet volontaire
Blood.CHIBURI_MAX_SPEED = 11.50    -- m/s : rejette tout pic non-humain (saut solveur / VRIK)
Blood.CHIBURI_COMBAT_GRACE = 1.55  -- s : grâce post-combat courte (évite les faux chiburi en plein coup sans bloquer le fouet juste après un kill)
Blood.CHIBURI_MIN_TRAVEL = 0.21    -- m : déplacement net du contrôleur dans la direction du geste
Blood.CHIBURI_MIN_DURATION = 0.035
Blood.CHIBURI_WINDOW = 0.28
Blood.CHIBURI_STOP_RATIO = 0.38
Blood.CHIBURI_AXIS_MAX_DOT = 0.78  -- tolère les fouets latéraux, diagonaux ET vers le bas sans bloquer le poignet
Blood.CHIBURI_COOLDOWN = 0.55      -- s entre deux chiburi sur une même lame
Blood.CHIBURI_CLEAN = 0.96         -- nettoyage franc du sang sur la lame après un vrai chiburi
local trailTime, trailStep, trailSpeed = .52, .04, 3.1
local trailDroplets, trailInterval = 4, .017
-- Chemins .effect 100 % vanilla vérifiés dans memoryresident_1_general.archive (CP2077 2.50 GOG) :
-- DRM_AllStatic, ROT_Static, effectLoops=0, timeBegin=0, normalThreshold=0, profondeur Z >= 15..50 cm.
Blood.FX_PATHS = {
    drip              = 'base\\fx\\quest\\q001\\00cc_boss\\boss_blood_ground.effect',
    dropMark          = 'pco_vr\\mantis\\pco_mantis_blood_dot.effect',
    fallingDrop       = 'pco_vr\\mantis\\pco_mantis_blood_drop.effect',
    flyingBlood       = 'pco_vr\\mantis\\pco_mantis_blood_flick.effect',
    trailMark         = 'pco_vr\\mantis\\pco_mantis_blood_trail.effect',
    wallMark          = 'base\\fx\\quest\\q001\\00cc_boss\\boss_blood_wall.effect',
}

-- Chemins optionnels utilisés UNIQUEMENT si le mod ##GoreRunners est détecté (GetMod('##GoreRunners') ~= nil) :
-- évite les conflits avec les surcharges d'archive ##GoreRunners et réutilise ses décals haute visibilité.
Blood.GORERUNNER_PATHS = {
    drops = {
        'base\\fx\\characters\\_damage\\impacts\\gorerunners_droplets_test\\droplet_1.effect',
        'base\\fx\\characters\\_damage\\impacts\\gorerunners_droplets_test\\droplet_2.effect',
    },
    sweepFloor = 'base\\fx\\characters\\_damage\\impacts\\_splatters\\ch_floor_blades_splatter_01.effect',
    sweepWall = 'base\\fx\\characters\\_damage\\impacts\\_splatters\\ch_wall_splatter_blades_01.effect',

}

Blood.log = function() end

local function finite3(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
        and math.abs(v.x) < math.huge and math.abs(v.y) < math.huge and math.abs(v.z) < math.huge
end

local function sub(a, b) return {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z} end
local function add(a, b, s) return {x = a.x + b.x * s, y = a.y + b.y * s, z = a.z + b.z * s} end
local function lerp3(a, b, t)
    return {x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t, z = a.z + (b.z - a.z) * t}
end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function unit(v)
    local n = math.sqrt(dot(v, v))
    if n > 1e-4 then return {x = v.x / n, y = v.y / n, z = v.z / n}, n end
end
local function v4(v, w) return Vector4.new(v.x, v.y, v.z, w) end

-- Quaternion orthonormal alignant l'axe Z local exactement sur la normale sortante de la surface (mur ou sol),
-- avec roulis optionnel autour de la normale (identique à la projection native REDengine / GoreRunners).
local function surfaceQuat(normal, rollRad)
    if not (Quaternion and Quaternion.new and finite3(normal)) then return nil end
    local n = unit(normal)
    if not n then return nil end
    local zx, zy, zz = n.x, n.y, n.z
    local ux, uy, uz = 0.0, 0.0, 1.0
    if math.abs(zz) > 0.995 then ux, uy, uz = 0.0, 1.0, 0.0 end
    local xx = uy * zz - uz * zy
    local xy = uz * zx - ux * zz
    local xz = ux * zy - uy * zx
    local xl = math.sqrt(xx * xx + xy * xy + xz * xz)
    if xl < 1e-6 then return nil end
    xx, xy, xz = xx / xl, xy / xl, xz / xl
    local yx = zy * xz - zz * xy
    local yy = zz * xx - zx * xz
    local yz = zx * xy - zy * xx
    if rollRad and rollRad ~= 0 then
        local cs, sn = math.cos(rollRad), math.sin(rollRad)
        local nxx, nxy, nxz = xx * cs + yx * sn, xy * cs + yy * sn, xz * cs + yz * sn
        local nyx, nyy, nyz = yx * cs - xx * sn, yy * cs - xy * sn, yz * cs - xz * sn
        xx, xy, xz, yx, yy, yz = nxx, nxy, nxz, nyx, nyy, nyz
    end
    local m00, m01, m02 = xx, yx, zx
    local m10, m11, m12 = xy, yy, zy
    local m20, m21, m22 = xz, yz, zz
    local tr = m00 + m11 + m22
    local i, j, k, r
    if tr > 0 then
        local s = math.sqrt(tr + 1.0) * 2.0
        r, i, j, k = 0.25 * s, (m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s
    elseif m00 > m11 and m00 > m22 then
        local s = math.sqrt(1.0 + m00 - m11 - m22) * 2.0
        r, i, j, k = (m21 - m12) / s, 0.25 * s, (m01 + m10) / s, (m02 + m20) / s
    elseif m11 > m22 then
        local s = math.sqrt(1.0 + m11 - m00 - m22) * 2.0
        r, i, j, k = (m02 - m20) / s, (m01 + m10) / s, 0.25 * s, (m12 + m21) / s
    else
        local s = math.sqrt(1.0 + m22 - m00 - m11) * 2.0
        r, i, j, k = (m10 - m01) / s, (m02 + m20) / s, (m12 + m21) / s, 0.25 * s
    end
    local ok, q = pcall(Quaternion.new, i, j, k, r)
    return ok and q or nil
end

local function isFleshMaterial(raw)
    if raw == nil then return false end
    local s
    if type(raw) == 'string' then
        s = raw:lower()
    elseif type(NameToString) == 'function' then
        local ok, n = pcall(NameToString, raw)
        s = (ok and type(n) == 'string') and n:lower() or tostring(raw):lower()
    else
        s = tostring(raw):lower()
    end
    return s:find('flesh', 1, true) ~= nil or s:find('meat', 1, true) ~= nil
end

function Blood.new(deps)
    local b = {
        deps = deps or {},
        decals = {},
        trails = {},
        drops = {},
        res = {},
        grRes = {drops = {}},
        hasGoreRunners = false,
        stepSeq = 0,
        hands = {
            {level = 0, dripAt = 0, step = 0, flick = nil, chiburiAt = -10, lastBloodAt = -10, unblockedAt = -10, dripCount = 0},
            {level = 0, dripAt = 0, step = 0, flick = nil, chiburiAt = -10, lastBloodAt = -10, unblockedAt = -10, dripCount = 0},
        },
        initialized = false,
    }

    local function makeFx(path)
        if not FxResource then return nil end
        local ok, r = pcall(function()
            local res = FxResource.new()
            res.effect = path
            return res
        end)
        return ok and r or nil
    end

    function b:init()
        if self.initialized then return end
        self.initialized = true
        if CName then
            self.bulletPreset = CName.new('Bullet logic')
            self.staticGroup = CName.new('Static')
            self.terrainGroup = CName.new('Terrain')
            self.soundChiburi = CName.new('w_cyb_mantis_whoosh_fast')
        end
        if Quaternion and Quaternion.new then self.dropRotation = Quaternion.new(0, 0, 0, 1) end
        for key, path in pairs(Blood.FX_PATHS) do
            self.res[key] = makeFx(path)
        end
        local okGr, grMod = pcall(function()
            return type(GetMod) == 'function' and GetMod('##GoreRunners') or nil
        end)
        self.hasGoreRunners = okGr and grMod ~= nil
        if self.hasGoreRunners then
            for i, path in ipairs(Blood.GORERUNNER_PATHS.drops) do
                self.grRes.drops[i] = makeFx(path)
            end
            self.grRes.sweepFloor = makeFx(Blood.GORERUNNER_PATHS.sweepFloor)
            self.grRes.sweepWall = makeFx(Blood.GORERUNNER_PATHS.sweepWall)
        end
    end

    local function applyPoseOrientation(pose, rot)
        if not rot then return end
        local ok = pcall(function() pose.Orientation = rot end)
        if not ok and WorldTransform and WorldTransform.SetOrientation then
            pcall(WorldTransform.SetOrientation, pose, rot)
        end
    end

    local function spawnFx(res, point, direction, up, explicitQuat)
        if not res then return nil end
        local fx = Game and Game.GetFxSystem and Game.GetFxSystem()
        if not fx then return nil end
        local pose = WorldTransform.new()
        WorldTransform.SetPosition(pose, v4(point, 1))
        if explicitQuat then
            applyPoseOrientation(pose, explicitQuat)
        elseif direction and Quaternion and Quaternion.BuildFromDirectionVector then
            pcall(function()
                local dir = unit(direction) or {x = 0, y = 1, z = 0}
                local vert = up or (math.abs(dir.z) > 0.9 and {x = 0, y = 1, z = 0} or {x = 0, y = 0, z = 1})
                local rot = Quaternion.BuildFromDirectionVector(v4(dir, 0), v4(vert, 0))
                if rot then
                    if WorldTransform.SetOrientation then
                        WorldTransform.SetOrientation(pose, rot)
                    else
                        pose.Orientation = rot
                    end
                end
            end)
        end
        local ok, inst = pcall(function() return fx:SpawnEffect(res, pose, false) end)
        return ok and inst or nil
    end

    local function killEntry(entry)
        if entry.instance then pcall(function() entry.instance:Kill() end) end
    end

    local function pushDecal(self, inst)
        if not inst then return false end
        if #self.decals >= Blood.MAX_DECALS then
            local old = table.remove(self.decals, 1)
            killEntry(old)
        end
        self.decals[#self.decals + 1] = {instance = inst, remaining = Blood.DECAL_TTL}
        return true
    end

    local function rayWorld(self, queries, from, to)
        local a, bPt = v4(from, 1), v4(to, 1)
        if self.staticGroup and queries.SyncRaycastByCollisionGroup then
            local ok, hit, res = pcall(function()
                return queries:SyncRaycastByCollisionGroup(a, bPt, self.staticGroup, false, false)
            end)
            if ok and hit and res and finite3(res.position) and finite3(res.normal) then
                local n = unit(res.normal)
                if n and not isFleshMaterial(res.material) then
                    return {point = res.position, normal = n, material = res.material}
                end
            end
        end
        if self.terrainGroup and queries.SyncRaycastByCollisionGroup then
            local ok, hit, res = pcall(function()
                return queries:SyncRaycastByCollisionGroup(a, bPt, self.terrainGroup, false, false)
            end)
            if ok and hit and res and finite3(res.position) and finite3(res.normal) then
                local n = unit(res.normal)
                if n and not isFleshMaterial(res.material) then
                    return {point = res.position, normal = n, material = res.material}
                end
            end
        end
        if self.bulletPreset and queries.SyncRaycastByQueryPreset then
            local ok, hit, res = pcall(function()
                return queries:SyncRaycastByQueryPreset(a, bPt, self.bulletPreset, false, false)
            end)
            if ok and hit and res and finite3(res.position) and finite3(res.normal) then
                local n = unit(res.normal)
                if n and not isFleshMaterial(res.material) then
                    return {point = res.position, normal = n, material = res.material}
                end
            end
        end
        return nil
    end

    local function placeDripDecal(self, point, normal)
        self.stepSeq = self.stepSeq + 1
        local roll = (self.stepSeq * 1.17) % (math.pi * 2)
        local rotation = surfaceQuat(normal, roll)
        local drops = self.grRes.drops
        local at = add(point, normal, .008)
        local inst
        if #drops > 0 then inst = spawnFx(drops[(self.stepSeq % #drops) + 1], at, nil, nil, rotation) end
        return pushDecal(self, inst or spawnFx(self.res.dropMark, at, nil, nil, rotation))
    end

    local function agePool(list, dt)
        for i = #list, 1, -1 do
            list[i].remaining = list[i].remaining - dt
            if list[i].remaining <= 0 then
                killEntry(list[i])
                table.remove(list, i)
            end
        end
    end

    local function spawnDrop(self, side, origin, hit)
        local id = Hybrid.spawnWorldMesh(self.deps.world, dropMesh, origin, dropOrientation, 'PCOMantisBlood')
        local inst = not id and spawnFx(self.res.fallingDrop, origin, nil, nil, self.dropRotation) or nil
        local remaining = dropLifetime
        if hit then
            local depth = math.max(0, origin.z - hit.point.z)
            remaining = math.sqrt(2 * depth / dropGravity)
        end
        self.drops[#self.drops + 1] = {instance=inst, id=id, remaining=remaining, elapsed=0, origin=origin, hit=hit, side=side}
    end

    local function landDrops(self, dt)
        for i = #self.drops, 1, -1 do
            local drop = self.drops[i]
            drop.remaining = drop.remaining - dt
            drop.elapsed = drop.elapsed + dt
            if drop.id and drop.remaining > 0 then
                local p = add(drop.origin, {x=0,y=0,z=-.5*dropGravity}, drop.elapsed^2)
                drop.entity = Hybrid.moveWorldMesh(self.deps.world, drop.id, drop.entity, p, dropOrientation)
                if drop.entity and not self.dropMeshReported then
                    self.dropMeshReported = true
                    Blood.log('event=blade_blood_drop_mesh_live')
                end
            end
            if not self.dropFxVerified and drop.instance and type(drop.instance.IsValid) == 'function' then
                local ok, valid = pcall(drop.instance.IsValid, drop.instance)
                if ok and valid then
                    self.dropFxVerified = true
                    Blood.log('event=blade_blood_drop_fx_live')
                end
            end
            if drop.remaining <= 0 then
                killEntry(drop)
                Hybrid.deleteWorldMesh(self.deps.world, drop.id)
                table.remove(self.drops, i)
                local hit = drop.hit
                if hit and placeDripDecal(self, hit.point, hit.normal) then
                    local h = self.hands[drop.side]
                    h.dripCount = h.dripCount + 1
                    if h.dripCount <= 3 or h.dripCount % 5 == 0 then
                        Blood.log(('event=blade_blood_drip side=%d n=%d level=%.2f mode=%s'):format(
                            drop.side, h.dripCount, h.level, self.hasGoreRunners and 'gr' or 'vanilla'))
                    end
                end
            end
        end
    end

    local function clearTrail(self, trail)
        for _, particle in ipairs(trail.particles) do Hybrid.deleteWorldMesh(self.deps.world, particle.id) end
        killEntry(trail)
    end

    local function updateTrail(self, side, dt)
        local trail = self.trails[side]
        if not trail then return end
        trail.elapsed = trail.elapsed + dt
        if trail.elapsed < trail.duration then
            local p = add(trail.origin, trail.velocity, trail.elapsed)
            if trail.fx and not trail.fxChecked and trail.elapsed >= .06 then
                trail.fxChecked = true
                if type(trail.instance.IsValid) == 'function' and not trail.instance:IsValid() then
                    killEntry(trail)
                    trail.instance, trail.fx = nil, false
                end
            end
            while not trail.fx and #trail.particles < trailDroplets
                and trail.elapsed >= #trail.particles * trailInterval and not trail.spawnFailed do
                local delay = #trail.particles * trailInterval
                local t = trail.elapsed - delay
                local position = add(trail.origin, trail.velocity, t)
                position.z = position.z - .5 * dropGravity * t^2
                local id = Hybrid.spawnWorldMesh(self.deps.world, flickMesh, position, trail.rotation, 'PCOMantisBlood')
                if not id then
                    trail.spawnFailed = true
                    if #trail.particles == 0 then trail.instance = spawnFx(self.res.fallingDrop, p, nil, nil, self.dropRotation) end
                    break
                end
                trail.particles[#trail.particles+1] = {id=id, delay=delay}
            end
            for _, particle in ipairs(trail.particles) do
                local t = trail.elapsed - particle.delay
                local point = add(trail.origin, trail.velocity, t)
                point.z = point.z - .5 * dropGravity * t^2
                local entity = Hybrid.moveWorldMesh(self.deps.world, particle.id, particle.entity, point, trail.rotation)
                if entity and not particle.entity then trail.visible = trail.visible + 1 end
                particle.entity = entity
            end
            if trail.instance and not trail.fx then
                -- La particule vanilla simule déjà la gravité dans le repère de son FX.
                local pose = WorldTransform.new()
                WorldTransform.SetPosition(pose, v4(p, 1))
                applyPoseOrientation(pose, self.dropRotation)
                pcall(function() trail.instance:UpdateTransform(pose) end)
            end
            return
        end
        clearTrail(self, trail)
        self.trails[side] = nil
        Blood.log(('event=blade_blood_projection side=%d fx=%s transform_ok=%d flight_ms=%d'):format(
            side, tostring(trail.fx), trail.visible, math.floor(1000 * trail.duration + .5)))
        local hit = trail.hit
        if not hit then return end

        local point, normal = hit.point, hit.normal
        local incoming = add(trail.velocity, {x=0,y=0,z=-dropGravity}, trail.duration)
        local tangent = unit(add(incoming, normal, -dot(incoming, normal)))
        local rot = tangent and Quaternion and Quaternion.BuildFromDirectionVector
            and Quaternion.BuildFromDirectionVector(v4(tangent, 0), v4(normal, 0))
            or surfaceQuat(normal, 0)
        local floor = math.abs(normal.z) >= .65
        local deposit = floor and (self.grRes.sweepFloor or self.res.drip)
            or (self.grRes.sweepWall or self.res.wallMark)
        pushDecal(self, spawnFx(deposit, add(point, normal, .009), tangent, normal, rot))
        if tangent then
            local queries = Game and Game.GetSpatialQueriesSystem and Game.GetSpatialQueriesSystem()
            local center = add(point, tangent, -.33)
            local surface = queries and rayWorld(self, queries, add(center, normal, .08), add(center, normal, -.12))
            if surface and dot(surface.normal, normal) >= .85 then
                pushDecal(self, spawnFx(self.res.trailMark, add(surface.point, normal, .009), tangent, normal, rot))
            end
        end
    end

    function b:addBlood(side, amount, now)
        if side ~= 1 and side ~= 2 then return end
        local h = self.hands[side]
        local gain = type(amount) == 'number' and amount or 0.55
        if gain <= 0 then return end
        local wasClean = h.level < Blood.DRIP_MIN_LEVEL
        h.level = math.min(1.0, h.level + gain)
        h.faces,h.wipe,h.wet=3,nil,h.level
        local t = type(now) == 'number' and now or 0
        h.lastBloodAt = t
        if wasClean or h.dripAt <= t then
            h.dripAt = t + Blood.DRIP_MIN_INTERVAL * 0.85
        end
    end

    -- Sur une arme tenue, le sang sèche sans disparaître. Seule sa part
    -- liquide peut encore couler ou bouillir. Les Mantis gardent leur réglage.
    function b:faces(side)
        local h=self.hands[side]
        return h.level>0 and (h.faces or 3) or 0
    end

    function b:evaporate(side, amount, dryOnly)
        if side ~= 1 and side ~= 2 then return end
        local h = self.hands[side]
        if not h or h.level <= 0 then return end
        if dryOnly then
            h.wet=math.max(0,(h.wet or h.level)-(amount or 0))
            return
        end
        h.level = math.max(0, h.level - (amount or 0))
        if h.level < Blood.DRIP_MIN_LEVEL then
            h.level = 0
        end
    end

    function b:level(side,wetOnly)
        local h = self.hands[side]
        return h and (wetOnly and h.wet or h.level) or 0
    end

    function b:setLevel(side, level, now, faces, wet)
        if side ~= 1 and side ~= 2 then return end
        local h = self.hands[side]
        local clamped = math.max(0, math.min(1, tonumber(level) or 0))
        h.level = clamped > 0.02 and clamped or 0
        h.faces,h.wipe,h.wet=faces or 3,nil,wet or h.level
        h.flick=nil
        h.unblockedAt=now or 0
        local t = type(now) == 'number' and now or 0
        if h.level >= Blood.DRIP_MIN_LEVEL then
            h.dripAt = t + Blood.DRIP_MIN_INTERVAL
        end
    end

    function b:suspend()
        for _, drop in ipairs(self.drops) do
            killEntry(drop)
            Hybrid.deleteWorldMesh(self.deps.world, drop.id)
        end
        self.drops = {}
        for side = 1, 2 do
            local trail = self.trails[side]
            if trail then
                clearTrail(self, trail)
                self.trails[side] = nil
            end
        end
    end

    function b:resetSide(side)
        if self.trails[side] then
            clearTrail(self,self.trails[side])
            self.trails[side]=nil
        end
        self.hands[side]={level=0,dripAt=0,step=0,chiburiAt=-10,lastBloodAt=-10,unblockedAt=-10,dripCount=0}
    end

    function b:clear()
        self:suspend()
        for side = 1, 2 do
            local h = self.hands[side]
            h.level,h.wipe,h.wet,h.faces = 0,nil,0,nil
            h.flick = nil
            h.dripAt = 0
        end
    end

    function b:shutdown()
        self:clear()
        for _, d in ipairs(self.decals) do killEntry(d) end
        self.decals = {}
    end

    local function logFlickMiss(hand, side, flick, now, reason)
        if flick.peakSpeed < Blood.CHIBURI_PEAK_SPEED or flick.travel < .12 or now < (hand.flickLogAt or 0) then return end
        hand.flickLogAt = now + 1.5
        Blood.log(('event=blade_blood_chiburi_rejected side=%d reason=%s speed=%.2f travel=%.2f active_ms=%.0f samples=%d'):format(
            side, reason, flick.peakSpeed, flick.travel, flick.duration * 1000, flick.frames))
    end

    local function performChiburi(self, queries, player, side, blade, flick, now)
        local h = self.hands[side]
        local levelBefore = h.level
        local origin = lerp3(blade.base, blade.tip, .92)
        local velocity = add({x=0,y=0,z=0}, flick.direction, trailSpeed)
        local rotation = dropOrientation
        if Quaternion and Quaternion.BuildFromDirectionVector then
            local dir = flick.direction
            local up = math.abs(dir.z) < .94 and {x=0,y=0,z=1} or {x=0,y=1,z=0}
            local ok, q = pcall(Quaternion.BuildFromDirectionVector, v4(dir, 0), v4(up, 0))
            if ok and q and q.r then rotation = {x=q.i,y=q.j,z=q.k,w=q.r} end
        end
        local trail = {origin=origin, velocity=velocity, duration=trailTime, elapsed=0, rotation=rotation, particles={}, visible=0}
        if queries then
            local from = origin
            for step = 1, math.floor(trailTime / trailStep + .5) do
                local t = step * trailStep
                local to = add(origin, velocity, t)
                to.z = to.z - .5 * dropGravity * t^2
                local hit = rayWorld(self, queries, from, to)
                if hit then
                    local segment = sub(to, from)
                    local f = dot(sub(hit.point, from), segment) / dot(segment, segment)
                    trail.hit = hit
                    trail.duration = (step - 1 + math.max(0, math.min(1, f))) * trailStep
                    break
                end
                from = to
            end
        end
        local hasObstacle = trail.hit ~= nil
        local projection = surfaceQuat(flick.direction, 0)
        if projection and trail.duration >= .045 then
            trail.instance = spawnFx(self.res.flyingBlood, origin, nil, nil, projection)
            trail.fx = trail.instance ~= nil
        end
        self.trails[side] = trail
        updateTrail(self, side, 0)
        if self.deps.playSound and player and self.soundChiburi then
            pcall(self.deps.playSound, player, self.soundChiburi)
        end
        if self.deps.hapticPulse then
            pcall(self.deps.hapticPulse, side - 1, 0.55, 40)
        end
        h.level = blade.katana and 0 or math.max(0, h.level - Blood.CHIBURI_CLEAN)
        if h.level < Blood.DRIP_MIN_LEVEL then h.level = 0 end
        if blade.katana then h.wet,h.wipe,h.faces=0,nil,nil end
        h.chiburiAt = now
        h.flick = nil
        h.dripAt = now + Blood.DRIP_MIN_INTERVAL
        Blood.log(('event=blade_blood_chiburi side=%d level=%.2f->%.2f obstacle=%s speed=%.2f travel=%.2f'):format(
            side, levelBefore, h.level, tostring(hasObstacle), flick.peakSpeed, flick.travel))
        return true
    end

    -- Appelé à chaque image hors grimpe / hors finisher.
    -- ctx = {player, weapon, blades, prevBlades, rawHands, prevRawHands, deployed, bodyDelta, dt, now, lastFleshHit, blocked}
    function b:update(ctx)
        if not self.initialized then self:init() end
        local dt = ctx.dt or 0.016
        local now = ctx.now or 0
        agePool(self.decals, dt)
        landDrops(self, dt)
        local queries = Game and Game.GetSpatialQueriesSystem and Game.GetSpatialQueriesSystem()
        local bodyDelta = ctx.bodyDelta or {x = 0, y = 0, z = 0}

        for side = 1, 2 do
            local h = self.hands[side]
            updateTrail(self, side, dt)
            local blocked = ctx.blocked and ctx.blocked[side] == true
            if blocked then h.unblockedAt = now end
            local cur = ctx.deployed and ctx.deployed[side] and ctx.blades and ctx.blades[side]
            if h.level <= 0.02 then
                h.level = 0
                h.flick = nil
            else
                local sword=ctx.katanaSide==side
                if sword then h.wet=math.max(0,(h.wet or h.level)-dt*Blood.DRY_RATE)
                else h.level = math.max(0, h.level - dt * Blood.DRY_RATE) end
                local prev = ctx.prevBlades and ctx.prevBlades[side]
                if not (cur and cur.base and cur.tip) or blocked then
                    h.flick = nil
                else
                    local axis = unit(sub(cur.tip, cur.base))
                    local relMove = prev and prev.tip and sub(sub(cur.tip, prev.tip), bodyDelta) or {x = 0, y = 0, z = 0}
                    local _, tipTravel = unit(relMove)
                    local speed = dt > 0 and (tipTravel or 0) / dt or 0
                    local rawCur = ctx.rawHands and ctx.rawHands[side]
                    local rawPrev = ctx.prevRawHands and ctx.prevRawHands[side]
                    local handMove = finite3(rawCur) and finite3(rawPrev) and sub(sub(rawCur, rawPrev), bodyDelta)
                        or (prev and finite3(prev.base) and sub(sub(cur.base, prev.base), bodyDelta))
                    local moveDir, moveLen
                    if handMove then moveDir, moveLen = unit(handMove) end
                    local handSpeed = dt > 0 and (moveLen or 0) / dt or 0
                    speed = math.max(speed, handSpeed)
                    local grace=sword and .75 or Blood.CHIBURI_COMBAT_GRACE
                    if sword and cur.knife and self.deps.wipe and not ctx.katanaBusy
                        and now-(h.lastBloodAt or -10)>.35 then
                        local ok,touch,face,tag,distance=pcall(self.deps.wipe,h,side,cur,now)
                        if ok and touch then
                            h.unblockedAt=now
                            local mask=h.faces or 3
                            if face and (mask==3 or mask==face) then
                                h.faces=mask-face
                                if h.faces==0 then h.level,h.wet=0,0 end
                                if self.deps.hapticPulse then pcall(self.deps.hapticPulse,side-1,.24,42) end
                                Blood.log(('event=knife_wipe side=%d face=%d on=%s travel_cm=%.1f remaining=%d'):format(
                                    side,face,tag,100*distance,h.faces))
                            end
                        elseif not ok and not self.wipeWarning then
                            self.wipeWarning=true
                            Blood.log('event=knife_wipe_error reason='..tostring(touch))
                        end
                    else h.wipe=nil end
                    local inCombatGrace = (sword and ctx.katanaBusy)
                        or (ctx.lastFleshHit and (now - (ctx.lastFleshHit[side] or -10) < grace))
                        or (now - (h.lastBloodAt or -10) < grace)
                        or (now - (h.unblockedAt or -10) < 0.20)
                    local didChiburi = false
                    if dt > 0 and handMove and handSpeed <= Blood.CHIBURI_MAX_SPEED and not inCombatGrace
                        and h.level >= (sword and .04 or Blood.CHIBURI_MIN_LEVEL) and now - h.chiburiAt >= Blood.CHIBURI_COOLDOWN and axis then
                        local flick = h.flick
                        if flick and now - flick.start > Blood.CHIBURI_WINDOW then
                            logFlickMiss(h, side, flick, now, 'window')
                            h.flick = nil
                            flick = nil
                        end
                        if flick then
                            local forward = dot(handMove, flick.direction)
                            flick.travel = flick.travel + math.max(0, forward)
                            local braking = handSpeed <= flick.peakSpeed * (sword and .52 or Blood.CHIBURI_STOP_RATIO)
                                or moveDir and dot(moveDir, flick.direction) < -.5
                            if braking then
                                h.flick = nil
                                if flick.travel >= (sword and .10 or Blood.CHIBURI_MIN_TRAVEL) and flick.duration >= (sword and .026 or Blood.CHIBURI_MIN_DURATION)
                                    and flick.frames >= 2 and flick.peakSpeed >= (sword and 2.45 or Blood.CHIBURI_PEAK_SPEED) then
                                    didChiburi = performChiburi(self, queries, ctx.player, side, cur, flick, now)
                                else
                                    logFlickMiss(h, side, flick, now, 'brake')
                                end
                            elseif forward > 0 then
                                flick.duration = flick.duration + dt
                                flick.frames = flick.frames + 1
                                flick.peakSpeed = math.max(flick.peakSpeed, handSpeed)
                            end
                        elseif moveDir and handSpeed >= (sword and 1.50 or Blood.CHIBURI_ARM_SPEED) and math.abs(dot(moveDir, axis)) <= Blood.CHIBURI_AXIS_MAX_DOT then
                            h.flick = {direction=moveDir, peakSpeed=handSpeed, start=now, travel=moveLen, duration=dt, frames=1}
                        end
                    else
                        h.flick = nil
                    end

                    -- 2. Gouttes de sang visibles tombant de la lame sur le sol tant que la lame est encore humide.
                    if not didChiburi and queries and (sword and h.wet or h.level) >= Blood.DRIP_MIN_LEVEL
                        and speed <= Blood.DRIP_MAX_BLADE_SPEED and now >= h.dripAt then
                        h.step = h.step + 1
                        local t = 0.62 + ((h.step * 3) % 4) * 0.11
                        local dropOrigin = lerp3(cur.base, cur.tip, t)
                        local hit = rayWorld(self, queries, dropOrigin, {
                            x = dropOrigin.x, y = dropOrigin.y, z = dropOrigin.z - Blood.DRIP_RAY_DROP
                        })
                        spawnDrop(self, side, dropOrigin, hit)
                        if sword then h.wet=math.max(0,h.wet-Blood.DRIP_COST)
                        else h.level = math.max(0, h.level - Blood.DRIP_COST) end
                        local interval = Blood.DRIP_MIN_INTERVAL
                            + (1.0 - (sword and h.wet or h.level)) * (Blood.DRIP_MAX_INTERVAL - Blood.DRIP_MIN_INTERVAL)
                        h.dripAt = now + interval
                    end
                end
            end
        end
    end

    return b
end

return Blood
