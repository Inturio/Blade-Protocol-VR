-- Pénétration physique 1-DOF stick-slip au katana et aux lames Mantis (style Immersive Weapon Penetration VR) :
-- - S'applique aux katanas équipés (vivants, cadavres et combos libres).
-- - Détection anatomique stricte par capsules osseuses réelles du PNJ (torse 16,5 cm, tête 11,5 cm,
--   membres 7,5–9,5 cm) : une lame qui passe à côté dans le vide ne pénètre JAMAIS et n'inflige aucun dégât.
-- - Hitbox cadavre exacte sur les os réels au sol (`findCorpseBodyContact`) : agiter la lame au-dessus
--   d'un cadavre allongé dans le vide ne déclenche plus jamais d'impact ni de sang fantôme.
-- - Capture d'ancre 100 % native dans VRIK_ApplyHandStop (mode relatif -> 0,0 mm de saut visuel) +
--   suivi par translation relative pure de la plaie sur l'os cible.
-- - La lame s'enfonce jusqu'à la garde, quelle que soit la zone : la butée vient de sa longueur réelle.
-- - Un coup mortel lame plantée est retenu : l'ennemi reste figé sur la lame et meurt au retrait.
-- - Pré-mute d'estoc + délai de stabilisation (240 ms avant palier profond) : zéro multi-coups à l'entrée.
local Pen = {}

Pen.ENABLED = true
Pen.MIN_LIVING_TIP_SPEED = 0.42   -- m/s : vitesse axiale mini de la pointe sur PNJ vivant
Pen.MIN_LIVING_WRIST_SPEED = 0.24 -- m/s : vitesse axiale mini du poignet sur PNJ vivant
Pen.MIN_LIVING_TIP_ALIGN = 0.62   -- cos(~52°) : entre .56 et .60, des tailles en biais ressortaient en 100 à 200 ms
Pen.MIN_LIVING_WRIST_ALIGN = 0.48 -- cos(~61°) : tolère l'arc naturel du poignet sur un sabre de 88 cm
Pen.MAX_TIP_SPEED = 9.0           -- m/s : au-delà, saut de suivi ou balayage, pas une poussée du bras
Pen.MIN_CORPSE_TIP_SPEED = 0.24   -- m/s : poussée calme vers un cadavre au sol
Pen.MIN_CORPSE_WRIST_SPEED = 0.14 -- m/s
Pen.MIN_CORPSE_TIP_ALIGN = 0.54
Pen.MIN_CORPSE_WRIST_ALIGN = 0.30
Pen.MIN_ALONG = 0.42              -- moitié avant de la lame uniquement (jamais la garde)
Pen.COOLDOWN = 0.28               -- s entre la sortie et une nouvelle pénétration
Pen.MAX_LIVING_PIN = 8.00         -- s max de maintien / dilatation individuelle sur un PNJ vivant
Pen.MAX_LODGED_TIME = 12.00       -- s max lame plantée dans un ennemi encore valide
Pen.MAX_DEAD_LODGED_TIME = 60.00  -- s max dans un cadavre ou un ennemi mortellement touché
Pen.MORTAL_SLOW_RATE = 0.04       -- ennemi mortellement touché : figé sur la lame jusqu'au retrait
Pen.DEAD_SLOW_RATE = 0.02         -- repli : mort survenue malgré la retenue (autre cause que la lame)
Pen.MAX_BONE_STEP = 0.34          -- m : saut d'os en 1 image sur vivant -> libération
Pen.MAX_BONE_DRIFT = 0.65         -- m : éloignement total d'un PNJ vivant -> libération
Pen.MAX_DEAD_BONE_STEP = 0.52     -- m : saut d'os toléré en 1 image sur un corps mou (porté, qui s'affaisse)
Pen.GUARD_MARGIN = 0.03           -- m : la base mesurée de la lame touche presque la garde ; garder 3 cm de peau
Pen.MAX_DEPTH_BIAS = 0.08         -- m : recalage max entre profondeur mesurée et profondeur du rail
Pen.DEEP_MILESTONE = 0.20         -- m : palier organes (choc haptique + dégâts profonds 55 %)
Pen.DEEP_MIN_ELAPSED = 0.24       -- s : délai mini après l'entrée (empêche entry+deep en rafale à 80 ms)
Pen.DEEP_MIN_GAIN = 0.11          -- m : enfoncement supplémentaire mini après l'entrée
Pen.EXTRACT_DMG_MIN_PEAK = 0.12   -- m : profondeur mini pour les dégâts d'arrachage (100 %)
Pen.RAIL_DURATION = 0.35          -- s : fenêtre de rafraîchissement du rail C++
Pen.HISTORY_WINDOW = 0.075        -- s : fenêtre glissante anti-bruit de suivi VR
Pen.SCAN_MAX_GAP = 2.15           -- m : portée max de recherche anatomique
Pen.PRE_THRUST_MARGIN = 0.18      -- m : enveloppe de pré-mute autour des capsules avant entrée (évite double coup vanilla)

-- Lames Mantis : seuils plus hauts, pour que les tailles et crochets restent des coups secs.
Pen.MANTIS_TIP_SPEED = 1.10
Pen.MANTIS_WRIST_SPEED = 0.70
Pen.MANTIS_TIP_ALIGN = 0.80
Pen.MANTIS_WRIST_ALIGN = 0.70
Pen.MANTIS_CORPSE_TIP_SPEED = 0.55
Pen.MANTIS_CORPSE_WRIST_SPEED = 0.35
Pen.STOP_PROBE = 0.05             -- s entre deux sondes du sol ou du mur derrière le corps
Pen.STOP_RELAX = 0.80             -- m/s : recul progressif de la butée quand le décor s'éloigne
Pen.STOP_SKIN = 0.004             -- m : la pointe s'arrête juste avant la surface
Pen.BITE_MARK = 0.015             -- m dans le mur : il s'entaille
Pen.BITE_KNIFE = 0.5              -- part de cette course pour un couteau
Pen.EXIT_OVERSHOOT = 0.02         -- m : pointe visible hors du dos avant la plaie de sortie
Pen.TWIST_ANGLE = math.rad(60)    -- rotation du poignet qui déchire la plaie
Pen.TWIST_REARM = math.rad(28)
Pen.TWIST_MIN_DEPTH = 0.10        -- m
Pen.TWIST_COOLDOWN = 0.60         -- s
Pen.LIFT_DEPTH = 0.12         -- m : profondeur mini pour soulever un corps
Pen.STUMBLE_PUSH = 0.05       -- m : poussée mini pour donner un sens à la réaction
Pen.FALL_PUSH = 0.24          -- m : main partie bien au-delà du corps, l'ennemi tombe au lieu de trébucher
Pen.RIP_FALL_DEPTH = 0.20     -- m : arrachage d'une lame bien enfoncée
Pen.SPARE_AFTER = 0.60            -- s après le retrait pendant lesquelles ni tête ni membre ne peut tomber
Pen.BELLY = {Chest = true, Hips = true}
Pen.LEAVE_DEPTH = 0.10        -- m : en dessous, une lame lâchée tombe au lieu de rester plantée
Pen.MAX_WALL_PIN = 90.0       -- s : ennemi blessé à mort cloué au mur
Pen.WALL_ZONES = {Chest = true, Hips = true, Neck = true, Head = true}
-- m : hauteur de la zone au-dessus du centre du corps. La DLL y reconnaît le morceau à clouer.
Pen.NAIL_LIFT = {Hips = 0.10, Chest = 0.38, Neck = 0.60, Head = 0.75}
-- Cadavre cloué : la DLL tient le morceau traversé au point de la plaie, le reste du corps pend.
Pen.NAIL = {SEEKING = 1, HELD = 2, MISSING = 3, TORN = 4, LOST = 5}
Pen.MORTAL_HANG = 2.5         -- s : blessé à mort et cloué, il meurt et pend à la lame
Pen.NAIL_SLIP = 0.35          -- m : sans physique, un corps parti de plus que ça n'est plus au clou
Pen.NAIL_FRONT = 0.05         -- m : le milieu du torse est un peu en avant de l'os du buste
Pen.NAIL_ROOM = 0.15          -- m : demi-épaisseur du torse, gardée entre le clou et le mur
Pen.KILL_AFTER = 0.60         -- s : mort donnée au plus tard, même si le corps n'a pas pu être cloué
Pen.KO_HANG = 8.0             -- s : assommé par le coup, il pend au mur ce temps-là puis se dégage
Pen.KO_LIMP = 0.40            -- s : le jeu relève un assommé au bout d'une seconde et demie
Pen.LIMP_EVERY = 0.12         -- s : rappel du corps mou tant que le jeu joue encore la mort
Pen.NAIL_TELL = 0.05          -- m : un glissement plus petit n'est pas écrit au journal
Pen.NAIL_REST = 2.5           -- s : au-delà, le jeu ou le port a pu endormir le corps cloué
Pen.HEAT_DELAY = 0.40             -- s lame chaude plantée avant la fumée
Pen.HEAT_MIN = 0.25
Pen.PUSH_BLOOD = 0.035           -- m gagnés à main nue entre deux jets de sang
Pen.PUSH_HURT = 0.07             -- m gagnés : nouvelle blessure
Pen.TEAR_BLOOD, Pen.TEAR_HURT = math.rad(9), math.rad(22) -- rotation de la lame dans la plaie
Pen.PUSH_COOLDOWN = 0.60         -- s entre deux blessures
Pen.PUSH_STAGGER = 0.05          -- m de main au-delà de la butée : l'ennemi recule
Pen.SHOVE_EVERY = 0.12           -- s entre deux poussées d'un corps mou
Pen.WOUND_REFRESH = 4.0           -- s : au-delà, les plaies sont reposées au retrait (elles durent 16 s)

-- Couteau : mêmes règles, à l'échelle d'une lame de 16 à 21 cm. Jamais de clouage, de soulèvement ni de chute.
Pen.KNIFE = {
    GUARD_MARGIN = 0.01, MIN_DEPTH = 0.06, MIN_BLADE = 0.08, PRE_THRUST_MARGIN = 0.10,
    DEEP_MILESTONE = 0.09, DEEP_MIN_GAIN = 0.04, EXTRACT_DMG_MIN_PEAK = 0.05, TWIST_MIN_DEPTH = 0.06, LEAVE_DEPTH = 0.05,
}
-- Un coup par derrière sur un ennemi tranquille y est mortel, comme le coup furtif du port.
Pen.VITAL_ZONES = {Chest = true, Neck = true, Head = true}
Pen.ABDOMEN_COOLDOWN = .12

-- La même capsule couvre le bassin et le thorax. La moitié basse suit la
-- direction de la colonne, même sur une victime penchée.
function Pen.abdomen(a)
    if a.zone.name=='Hips' then return true end
    if a.zone.name~='Chest' or not (a.capA and a.bonePos and a.closestOnBone) then return false end
    local low,high,point=a.capA,a.bonePos,a.closestOnBone
    local x,y,z=high.x-low.x,high.y-low.y,high.z-low.z
    local square=x*x+y*y+z*z
    return square>.015 and (point.x-low.x)*x+(point.y-low.y)*y+(point.z-low.z)*z < .55*square
end

-- Réglage de la lame tenue : celui du couteau s'il en a un.
local function of(blade, name) return blade.knife and Pen.KNIFE[name] or Pen[name] end

-- Capsules anatomiques strictes sur le squelette réel du PNJ :
-- aucune zone ne peut être accrochée si la lame ne pénètre pas réellement dans le rayon `radius`.
Pen.SEGMENTS = {
    {name = 'Chest',    a = 'Hips',     b = 'Chest',        bZ = 0.08, radius = 0.165, hardness = 0.78, priority = 0.04},
    {name = 'Head',     a = 'Chest',    aZ = 0.14, b = 'Head', bZ = 0.08, radius = 0.115, hardness = 0.92, priority = 0.03},
    {name = 'LeftArm',  a = 'LeftArm',  b = 'LeftForeArm',  radius = 0.075, hardness = 0.56, priority = 0.00},
    {name = 'RightArm', a = 'RightArm', b = 'RightForeArm', radius = 0.075, hardness = 0.56, priority = 0.00},
    {name = 'LegLeft',  a = 'Hips',     b = 'LegLeft',      radius = 0.095, hardness = 0.62, priority = 0.00},
    {name = 'LegRight', a = 'Hips',     b = 'LegRight',     radius = 0.095, hardness = 0.62, priority = 0.00},
}

-- Fallback sphère stricte sur os isolés (seulement si un segment n'a qu'une extrémité dispo).
Pen.ZONES = {
    {name = 'Chest',        radius = 0.17, hardness = 0.78, priority = 0.04},
    {name = 'Hips',         radius = 0.15, hardness = 0.68, priority = 0.03},
    {name = 'Head',         radius = 0.12, hardness = 0.92, priority = 0.03},
    {name = 'LeftArm',      radius = 0.08, hardness = 0.56, priority = 0.00},
    {name = 'RightArm',     radius = 0.08, hardness = 0.56, priority = 0.00},
    {name = 'LeftForeArm',  radius = 0.07, hardness = 0.52, priority = -0.01},
    {name = 'RightForeArm', radius = 0.07, hardness = 0.52, priority = -0.01},
    {name = 'LegLeft',      radius = 0.10, hardness = 0.62, priority = 0.00},
    {name = 'LegRight',     radius = 0.10, hardness = 0.62, priority = 0.00},
}

Pen.log = function() end

local function finite3(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
        and math.abs(v.x) < 1e6 and math.abs(v.y) < 1e6 and math.abs(v.z) < 1e6
end

local function sub(a, b) return {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z} end
local function add(a, b, s) s = s or 1; return {x = a.x + b.x * s, y = a.y + b.y * s, z = a.z + b.z * s} end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function len(v) return math.sqrt(dot(v, v)) end
local vec0 = {x = 0, y = 0, z = 0}
local function clamp(x, lo, hi) return x < lo and lo or (x > hi and hi or x) end

local function unit(v)
    if not finite3(v) then return nil, 0 end
    local n = len(v)
    if n > 1e-4 then return {x = v.x / n, y = v.y / n, z = v.z / n}, n end
    return nil, 0
end

local function normQ(q)
    if not q then return nil end
    local i, j, k, r = q.i or q.x, q.j or q.y, q.k or q.z, q.r or q.w
    if not (i and j and k and r) then return nil end
    local n = math.sqrt(i*i + j*j + k*k + r*r)
    if n > 0.8 and n < 1.2 then return {i = i/n, j = j/n, k = k/n, r = r/n} end
    return nil
end

local function invQ(q) return {i = -q.i, j = -q.j, k = -q.k, r = q.r} end

local function mulQ(a, b)
    return {
        i = a.r*b.i + a.i*b.r + a.j*b.k - a.k*b.j,
        j = a.r*b.j + a.j*b.r + a.k*b.i - a.i*b.k,
        k = a.r*b.k + a.k*b.r + a.i*b.j - a.j*b.i,
        r = a.r*b.r - a.i*b.i - a.j*b.j - a.k*b.k,
    }
end

local function rotQ(q, v)
    local p = mulQ(mulQ(q, {i = v.x, j = v.y, k = v.z, r = 0}), invQ(q))
    return {x = p.i, y = p.j, z = p.k}
end

-- Distance exacte segment [p1,q1] <-> segment [p2,q2] (Ericson, Real-Time Collision Detection).
local function segSegClosest(p1, q1, p2, q2)
    local d1 = sub(q1, p1)
    local d2 = sub(q2, p2)
    local r = sub(p1, p2)
    local a = dot(d1, d1)
    local e = dot(d2, d2)
    local f = dot(d2, r)
    local s, t
    if a <= 1e-8 and e <= 1e-8 then
        s, t = 0, 0
    elseif a <= 1e-8 then
        s = 0
        t = clamp(f / e, 0, 1)
    else
        local c = dot(d1, r)
        if e <= 1e-8 then
            t = 0
            s = clamp(-c / a, 0, 1)
        else
            local b = dot(d1, d2)
            local denom = a * e - b * b
            if denom > 1e-8 then
                s = clamp((b * f - c * e) / denom, 0, 1)
            else
                s = 0
            end
            t = (b * s + f) / e
            if t < 0 then
                t = 0
                s = clamp(-c / a, 0, 1)
            elseif t > 1 then
                t = 1
                s = clamp((b - c) / a, 0, 1)
            end
        end
    end
    local c1 = add(p1, d1, s)
    local c2 = add(p2, d2, t)
    return len(sub(c1, c2)), s, t, c1, c2
end

local function readBoneTransform(npc, slotName)
    if not (npc and slotName and CName) then return nil end
    local okS, slots = pcall(function() return npc:GetSlotComponent() end)
    if not (okS and slots) then return nil end
    local okT, found, tr = pcall(function() return slots:GetSlotTransform(CName.new(slotName)) end)
    if not (okT and found and tr) then return nil end
    local okP, pos = pcall(function() return WorldPosition.ToVector4(WorldTransform.GetWorldPosition(tr)) end)
    if not (okP and finite3(pos)) then return nil end
    local q = normQ(tr.Orientation or tr.orientation) or {i = 0, j = 0, k = 0, r = 1}
    return {x = pos.x, y = pos.y, z = pos.z}, q
end

Pen.readBone = readBoneTransform

local function usable(blade) return blade ~= nil and (blade.katana or blade.mantis) and true or false end

-- Point où la lame entre dans la capsule, en remontant vers la garde depuis un point déjà dans le corps.
local function entryAlongBlade(blade, axis, inside, pa, pb, rad)
    local function out(back)
        local p = add(inside, axis, -back)
        return segSegClosest(p, p, pa, pb) > rad
    end
    local limit = math.max(0, dot(sub(inside, blade.base), axis))
    local near, far = 0, nil
    while near < limit do
        local back = math.min(near + 0.03, limit)
        if out(back) then far = back; break end
        near = back
    end
    if far then
        for _ = 1, 5 do
            local mid = (near + far) * 0.5
            if out(mid) then far = mid else near = mid end
        end
    end
    return add(inside, axis, -near)
end

-- Épaisseur du corps le long de la lame, depuis la plaie d'entrée.
local function bodyThickness(entryPoint, axis, pa, pb, rad)
    local depth, inside = 0.02, false
    while depth <= 0.60 do
        local p = add(entryPoint, axis, depth)
        if segSegClosest(p, p, pa, pb) <= rad then inside = true
        elseif inside then return depth end
        depth = depth + 0.01
    end
end

-- Profondeur déjà atteinte par la pointe et profondeur où la garde touche la plaie.
function Pen.railGeometry(blade, entryPoint, axis)
    local maxDepth = math.max(blade.knife and Pen.KNIFE.MIN_DEPTH or 0.20,
        dot(sub(blade.tip, blade.base), axis) - of(blade, 'GUARD_MARGIN'))
    return clamp(dot(sub(blade.tip, entryPoint), axis), 0.03, maxDepth), maxDepth
end

function Pen.zoneForSlot(slotName)
    for _, z in ipairs(Pen.ZONES) do
        if z.name == slotName then return z end
    end
    return Pen.ZONES[1]
end

local function readNpcSkeleton(npc)
    if not (npc and CName) then return nil end
    local okS, slots = pcall(function() return npc:GetSlotComponent() end)
    if not (okS and slots) then return nil end
    local bones = {}
    local any = false
    for _, name in ipairs({'Hips', 'Chest', 'Head', 'LeftArm', 'LeftForeArm', 'RightArm', 'RightForeArm', 'LegLeft', 'LegRight'}) do
        local okT, found, tr = pcall(function() return slots:GetSlotTransform(CName.new(name)) end)
        if okT and found and tr then
            local okP, pos = pcall(function() return WorldPosition.ToVector4(WorldTransform.GetWorldPosition(tr)) end)
            if okP and finite3(pos) then
                local q = normQ(tr.Orientation or tr.orientation) or {i = 0, j = 0, k = 0, r = 1}
                bones[name] = {pos = {x = pos.x, y = pos.y, z = pos.z}, q = q}
                any = true
            end
        end
    end
    return any and bones or nil
end

local function scanSkeletonCapsules(skel, segStart, segEnd, sweepStart, sweepEnd, axis, minAlong, radiusBoost)
    local best = nil
    local hasSweep = sweepStart ~= nil
    local boost = radiusBoost or 0
    for _, seg in ipairs(Pen.SEGMENTS) do
        local ba, bb = skel[seg.a], skel[seg.b]
        if ba and bb then
            local pa = seg.aZ and {x = ba.pos.x, y = ba.pos.y, z = ba.pos.z + seg.aZ} or ba.pos
            local pb = seg.bZ and {x = bb.pos.x, y = bb.pos.y, z = bb.pos.z + seg.bZ} or bb.pos
            local d1, s1, _, cBlade1, cBone1 = segSegClosest(segStart, segEnd, pa, pb)
            local d2, cBlade2, cBone2, _ = 1e9, nil, nil, nil
            if hasSweep then d2, _, _, cBlade2, cBone2 = segSegClosest(sweepStart, sweepEnd, pa, pb) end
            local useSweep = hasSweep and d2 < d1
            local d = useSweep and d2 or d1
            local rad = seg.radius + boost
            if d <= rad then
                local cBlade = useSweep and cBlade2 or cBlade1
                local cBone = useSweep and cBone2 or cBone1
                local along = useSweep and 0.96 or (minAlong + s1 * (1 - minAlong))
                local score = (d / rad) - seg.priority
                if not best or score < best.score then
                    local chord = math.sqrt(math.max(0, rad * rad - d * d))
                    local entryPt = add(cBlade, axis, -math.min(chord, 0.08))
                    local anchorBone = skel[seg.name] or bb
                    best = {
                        zone = {name = seg.name, hardness = seg.hardness},
                        capA = pa, capB = pb,
                        boneName = seg.name,
                        bonePos = anchorBone.pos,
                        boneQ = anchorBone.q,
                        entryPoint = entryPt,
                        closestOnBlade = cBlade,
                        closestOnBone = cBone,
                        anatDist = d,
                        radius = seg.radius,
                        along = along,
                        score = score,
                    }
                end
            end
        end
    end
    if not best then
        for _, z in ipairs(Pen.ZONES) do
            local b = skel[z.name]
            if b then
                local d1, s1, _, cBlade1 = segSegClosest(segStart, segEnd, b.pos, b.pos)
                local d2, cBlade2, _ = 1e9, nil, nil
                if hasSweep then d2, _, _, cBlade2 = segSegClosest(sweepStart, sweepEnd, b.pos, b.pos) end
                local useSweep = hasSweep and d2 < d1
                local d = useSweep and d2 or d1
                local rad = z.radius + boost
                if d <= rad then
                    local cBlade = useSweep and cBlade2 or cBlade1
                    local along = useSweep and 0.96 or (minAlong + s1 * (1 - minAlong))
                    local score = (d / rad) - z.priority
                    if not best or score < best.score then
                        local chord = math.sqrt(math.max(0, rad * rad - d * d))
                        local entryPt = add(cBlade, axis, -math.min(chord, 0.08))
                        best = {
                            zone = {name = z.name, hardness = z.hardness},
                            capA = b.pos, capB = b.pos,
                            boneName = z.name,
                            bonePos = b.pos,
                            boneQ = b.q,
                            entryPoint = entryPt,
                            closestOnBlade = cBlade,
                            closestOnBone = b.pos,
                            anatDist = d,
                            radius = z.radius,
                            along = along,
                            score = score,
                        }
                    end
                end
            end
        end
    end
    return best
end

-- Test anatomique STRICT entre la moitié avant du katana et le squelette réel du PNJ.
-- Retourne nil si la lame n'est pas dans un segment du corps à cette image : une pointe qui a seulement
-- traversé le corps entre deux images est une taille, pas un plantage.
function Pen.findAnatomicalContact(npc, _, curBlade, _, radiusBoost)
    if not (npc and curBlade and finite3(curBlade.base) and finite3(curBlade.tip)) then return nil end
    local axis, bladeLen = unit(sub(curBlade.tip, curBlade.base))
    if not axis or bladeLen < (curBlade.knife and Pen.KNIFE.MIN_BLADE or 0.20) then return nil end

    local frontStart = add(curBlade.base, axis, bladeLen * Pen.MIN_ALONG)
    local skel = readNpcSkeleton(npc)
    if skel then
        local hit = scanSkeletonCapsules(skel, frontStart, curBlade.tip, nil, nil, axis, Pen.MIN_ALONG, radiusBoost)
        if hit then
            hit.entryPoint = entryAlongBlade(curBlade, axis, hit.closestOnBlade, hit.capA, hit.capB,
                hit.radius + (radiusBoost or 0))
        end
        return hit
    end

    -- Ultime repli (tests unitaires sans SlotComponent) : cylindre torse STRICT rayon 16,5 cm (jamais 68 cm !).
    local okP, wpos = pcall(function() return npc:GetWorldPosition() end)
    if okP and finite3(wpos) then
        local pa = {x = wpos.x, y = wpos.y, z = wpos.z + 0.85}
        local pb = {x = wpos.x, y = wpos.y, z = wpos.z + 1.50}
        local radius = 0.165 + (radiusBoost or 0)
        local d, s1, _, cBlade, cBone = segSegClosest(frontStart, curBlade.tip, pa, pb)
        if d <= radius then
            return {
                zone = {name = 'World', hardness = 0.74},
                capA = pa, capB = pb,
                boneName = 'World',
                bonePos = {x = wpos.x, y = wpos.y, z = wpos.z + 1.15},
                boneQ = {i = 0, j = 0, k = 0, r = 1},
                entryPoint = entryAlongBlade(curBlade, axis, cBlade, pa, pb, radius),
                closestOnBlade = cBlade,
                closestOnBone = cBone,
                anatDist = d,
                radius = 0.165,
                along = Pen.MIN_ALONG + s1 * (1 - Pen.MIN_ALONG),
                score = d / radius,
            }
        end
    end
    return nil
end

-- Validation hitbox EXACTE sur le squelette réel (cadavres au sol ET ennemis vivants au katana) :
-- teste toute la lame (0.15..1.0) + balayage pointe + balayage milieu de lame.
-- Empêche la capsule verticale fantôme HitRepresentation (1,80 m de haut, ~40 cm de rayon) de déclencher
-- du sang ou des coups quand le joueur agite sa lame dans le vide au-dessus d'un cadavre allongé ou à 28 cm à côté !
-- Retourne (contact, hasSkeleton). Si hasSkeleton == true et contact == nil -> le coup est dans le vide !
function Pen.findCorpseBodyContact(npc, oldBlade, curBlade)
    if not (npc and curBlade and finite3(curBlade.base) and finite3(curBlade.tip)) then
        return nil, false
    end
    local skel = readNpcSkeleton(npc)
    if not skel then return nil, false end
    local axis, bladeLen = unit(sub(curBlade.tip, curBlade.base))
    if not axis or bladeLen < (curBlade.knife and Pen.KNIFE.MIN_BLADE or 0.15) then return nil, true end
    local minAlong = 0.15
    local segStart = add(curBlade.base, axis, bladeLen * minAlong)
    local sweepStart = (oldBlade and finite3(oldBlade.tip)) and oldBlade.tip or nil
    local hit = scanSkeletonCapsules(skel, segStart, curBlade.tip, sweepStart, curBlade.tip, axis, minAlong, 0.015)
    if not hit and oldBlade and finite3(oldBlade.base) and finite3(oldBlade.tip) then
        local oldMid = add(oldBlade.base, sub(oldBlade.tip, oldBlade.base), 0.55)
        local curMid = add(curBlade.base, sub(curBlade.tip, curBlade.base), 0.55)
        hit = scanSkeletonCapsules(skel, curMid, curMid, oldMid, curMid, axis, 0.55, 0.015)
    end
    return hit, true
end

Pen.findBodyContact = Pen.findCorpseBodyContact

function Pen.isKatanaThrust(blade, wristMove, rawTipMove, dt, along, isDead)
    if not (usable(blade) and finite3(blade.base) and finite3(blade.tip) and dt and dt > 0) then
        return false
    end
    if along ~= nil and along < Pen.MIN_ALONG then return false end
    local axis = unit(sub(blade.tip, blade.base))
    if not axis then return false end

    local minTipSpeed = isDead and Pen.MIN_CORPSE_TIP_SPEED or Pen.MIN_LIVING_TIP_SPEED
    local minTipAlign = isDead and Pen.MIN_CORPSE_TIP_ALIGN or Pen.MIN_LIVING_TIP_ALIGN
    local minWristSpeed = isDead and Pen.MIN_CORPSE_WRIST_SPEED or Pen.MIN_LIVING_WRIST_SPEED
    local minWristAlign = isDead and Pen.MIN_CORPSE_WRIST_ALIGN or Pen.MIN_LIVING_WRIST_ALIGN

    if not blade.katana then
        minTipSpeed = isDead and Pen.MANTIS_CORPSE_TIP_SPEED or Pen.MANTIS_TIP_SPEED
        minWristSpeed = isDead and Pen.MANTIS_CORPSE_WRIST_SPEED or Pen.MANTIS_WRIST_SPEED
        minTipAlign, minWristAlign = Pen.MANTIS_TIP_ALIGN, Pen.MANTIS_WRIST_ALIGN
    end

    local tipVec = finite3(rawTipMove) and rawTipMove or (finite3(wristMove) and wristMove or nil)
    if not tipVec then return false end
    local tipDir = unit(tipVec)
    local vTip = dot(tipVec, axis) / dt
    local alignTip = tipDir and dot(tipDir, axis) or -1
    if alignTip < minTipAlign or vTip < minTipSpeed or vTip > Pen.MAX_TIP_SPEED then
        return false, axis, vTip, alignTip
    end

    if finite3(wristMove) then
        local wristDir, wristLen = unit(wristMove)
        if wristDir and wristLen > 1e-4 then
            local vWrist = dot(wristMove, axis) / dt
            local alignWrist = dot(wristDir, axis)
            if alignWrist < minWristAlign or vWrist < minWristSpeed then
                return false, axis, vTip, alignTip
            end
        end
    end

    return true, axis, vTip, alignTip
end

-- Historique court (~75 ms) de la pointe et du poignet : une image isolée ne suffit pas à juger un geste VR.
-- Retourne l'historique à conserver (nouveau si la continuité est rompue).
function Pen.pushSample(h, blade, wrist, bodyPos, now)
    if not (usable(blade) and finite3(blade.tip) and finite3(bodyPos) and now) then return {} end
    local last = h and h[#h]
    if not h or last and (now < last.at or (now - last.at) > 0.14) then h = {} end
    h[#h + 1] = {
        at = now,
        tip = {x = blade.tip.x, y = blade.tip.y, z = blade.tip.z},
        wrist = finite3(wrist) and {x = wrist.x, y = wrist.y, z = wrist.z} or nil,
        body = {x = bodyPos.x, y = bodyPos.y, z = bodyPos.z},
    }
    while #h > 8 or (#h > 2 and (now - h[1].at) > Pen.HISTORY_WINDOW) do table.remove(h, 1) end
    return h
end

-- Déplacements du poignet et de la pointe sur la fenêtre, déplacement du joueur retiré.
function Pen.windowDelta(h)
    if not h or #h < 2 then return nil end
    local newest, oldest = h[#h], h[1]
    local span = newest.at - oldest.at
    if span < 0.018 or span > 0.11 then return nil end
    local bodyDelta = sub(newest.body, oldest.body)
    local wrist = newest.wrist and oldest.wrist and sub(sub(newest.wrist, oldest.wrist), bodyDelta) or nil
    return wrist, sub(sub(newest.tip, oldest.tip), bodyDelta), span
end

-- Combo : estoc ou taille d'après toute la fenêtre ; nil si le geste n'est pas franc.
function Pen.strokeKind(h, blade, toward)
    local wrist, tip, span = Pen.windowDelta(h)
    local axis = tip and unit(sub(blade.tip, blade.base))
    local tipDir, tipLen = unit(tip)
    if not axis or not tipDir or tipLen / span < Pen.MIN_LIVING_TIP_SPEED then return nil end
    local align = dot(tipDir, axis)
    if align < 0.55 then return 'slash' end
    local wristDir = unit(wrist)
    if align >= 0.72 and dot(axis, toward) >= 0.60 and (not wristDir or dot(wristDir, axis) >= 0.45) then
        return 'thrust'
    end
end

-- Motif publié par le rail natif ; les DLL jusqu'à 0.7.9 ne donnent que 0.
local RAIL_END = {[-1] = 'lateral_break', [-2] = 'overrun', [-3] = 'rail_expired', [-4] = 'rip'}

function Pen.new(deps)
    local m = {
        deps = deps or {},
        sides = {nil, nil},
        releasedAt = {-10, -10}, abdomenAt = {-10,-10},
        history = {{}, {}},
    }

    local function haptic(side, amp, ms)
        if not m.deps.hapticPulse then return end
        pcall(m.deps.hapticPulse, side - 1, amp, ms)
        -- Prise à deux mains : la main de soutien sent le même choc, un peu plus faible.
        if m.deps.supportHand then
            local ok, held = pcall(m.deps.supportHand, side)
            if ok and held == true then pcall(m.deps.hapticPulse, 2 - side, amp * 0.65, ms) end
        end
    end

    local function playSound(player, cue)
        if m.deps.playSound and player and cue and CName then
            pcall(m.deps.playSound, player, CName.new(cue))
        end
    end

    local function bloodFx(npc, point, dir)
        if m.deps.bloodFx and finite3(point) and finite3(dir) then
            pcall(m.deps.bloodFx, point, dir, npc)
        end
    end

    local function addBlood(npc, side, amount, now)
        if m.deps.onBloodGain then pcall(m.deps.onBloodGain, side, amount, now, npc) end
    end

    local function setRail(player, side, anchorOrShift, initDepth, axis, hardness, maxDepth, dur, relative)
        if not (m.deps.penetrationRail and player and Vector4) then return false end
        local ok, res = pcall(m.deps.penetrationRail, player, side - 1,
            Vector4.new(anchorOrShift.x, anchorOrShift.y, anchorOrShift.z, initDepth),
            Vector4.new(axis.x, axis.y, axis.z, hardness),
            Vector4.new(maxDepth, dur, relative and 1 or 0, 0))
        return ok and res == true
    end

    local function clearRail(player, side)
        if m.deps.penetrationRail and player and Vector4 then
            pcall(m.deps.penetrationRail, player, side - 1,
                Vector4.new(0, 0, 0, -10), Vector4.new(0, 1, 0, 0.5), Vector4.new(0.4, 0.1, 0, 0))
        elseif m.deps.holdBlade and player then
            pcall(m.deps.holdBlade, player, side - 1, 0)
        end
    end

    local function readRailState(side)
        if not m.deps.penetrationState then return nil end
        local ok, st = pcall(m.deps.penetrationState, side - 1)
        if ok and st and type(st.x) == 'number' and type(st.w) == 'number' then
            return st.x, st.y or 0, st.z or 0, st.w >= 0.5, RAIL_END[math.floor(st.w + 0.5)] or 'extracted'
        end
        return nil
    end

    local function setTargetSlow(st, rate, duration)
        if not (st and st.npc and CName) then return end
        if rate and rate > 0 then
            pcall(function()
                if type(st.npc.SetIndividualTimeDilation) == 'function' then
                    st.npc:SetIndividualTimeDilation(CName.new('pco_katana_pen'), rate, duration or Pen.MAX_LIVING_PIN,
                        CName.new('None'), CName.new('None'), true, true)
                    st.slowedTarget = true
                end
            end)
        elseif st.slowedTarget then
            st.slowedTarget = false
            pcall(function()
                if type(st.npc.UnsetIndividualTimeDilation) == 'function' then
                    st.npc:UnsetIndividualTimeDilation(CName.new('None'))
                end
            end)
        end
    end

    local function releaseAiPin(player, st)
        if st.pinnedLiving and m.deps.impaleLiving and player and st.npc then
            pcall(m.deps.impaleLiving, player, st.npc, false, false)
        end
        st.pinnedLiving = false
    end

    local function releaseAllHold(player, st)
        setTargetSlow(st, nil)
        releaseAiPin(player, st)
    end

    -- Retient la mort tant que la lame est dans le corps. Retourne vrai si un coup mortel a été retenu.
    local function holdDeath(st, active)
        if st.dead or not (m.deps.lodge and st.npc) then return false end
        local ok, mortal = pcall(m.deps.lodge, st.npc, active)
        return ok and mortal == true
    end

    local function applyPenHit(player, npc, point, weapon, heavy, scale)
        if not (m.deps.penetrationHit and player and npc and weapon and point) then return false end
        local okH, resH = pcall(m.deps.penetrationHit, player, npc, point, weapon, heavy == true, scale or 1.0)
        return okH and resH == 1
    end

    local function spareLimbs(npc, seconds)
        if m.deps.spareLimbs and npc then pcall(m.deps.spareLimbs, npc, seconds) end
    end

    -- Profondeur où la pointe rencontre le décor derrière la plaie, ou nil si la voie est libre.
    function m:stopDepth(entryPoint, axis, maxDepth)
        if not self.deps.surface then return nil end
        local ok, hit = pcall(self.deps.surface, entryPoint, add(entryPoint, axis, maxDepth + 0.02))
        if not (ok and hit and finite3(hit.point)) then return nil end
        return math.max(0.03, dot(sub(hit.point, entryPoint), axis) - Pen.STOP_SKIN), hit
    end

    -- Course de la pointe dans la matière touchée.
    local function biteOf(st)
        if not (st.stop and st.stopHit and m.deps.bite) then return 0 end
        local ok, depth = pcall(m.deps.bite, st.stopHit)
        if not ok or type(depth) ~= 'number' then return 0 end
        return clamp(depth, 0, 0.2) * (st.knife and Pen.BITE_KNIFE or 1)
    end

    local function biteWall(player, st, side, axis, shown)
        if st.bitten or not st.stopHit then return end
        st.bitten = true
        haptic(side, 1.0, 60)
        local ok, kind = false, nil
        if m.deps.stab then ok, kind = pcall(m.deps.stab, player, st.stopHit, axis, side) end
        Pen.log(('event=katana_wall_bite side=%d material=%s in_cm=%.1f room_cm=%.1f'):format(
            side, tostring(ok and kind or 'none'), (shown - st.stop) * 100, biteOf(st) * 100))
    end

    -- Surfaces réelles du corps sur la trajectoire : hitbox du jeu si elle est fiable, sinon capsule de l'os.
    local function bodySpan(npc, dead, entryPoint, axis, anat)
        if not dead and m.deps.bodySpan then
            local ok, from, to = pcall(m.deps.bodySpan, npc, entryPoint, axis)
            if ok and from and to and math.abs(from) <= 0.12 and to >= 0.05 and to <= 0.48 and to > from + 0.03 then
                return from, to
            end
        end
        return 0, bodyThickness(entryPoint, axis, anat.capA, anat.capB, anat.radius)
    end

    function m:thickness(npc, dead, entryPoint, axis, anat)
        local _, depth = bodySpan(npc, dead, entryPoint, axis, anat)
        return depth
    end

    -- face : 'entry' (la lame entre) ou 'exit' (la pointe ressort).
    local function markWound(st, face, point, axis, now)
        if not (m.deps.wound and finite3(point)) then return end
        local out = face == 'exit' and axis or {x = -axis.x, y = -axis.y, z = -axis.z}
        local ok, shown = pcall(m.deps.wound, st.npc, st.key, st.zone, point, out, face)
        st.woundAt = st.woundAt or {}
        st.woundAt[face] = now
        Pen.log(('event=katana_wound face=%s zone=%s decal=%s'):format(face, st.zone, tostring(ok and shown)))
    end

    local function gore(st, side, point, axis, power, now)
        local lateral = unit({x = -axis.y, y = axis.x, z = 0}) or {x = 1, y = 0, z = 0}
        bloodFx(st.npc, point, {x = -axis.x, y = -axis.y, z = -axis.z})
        bloodFx(st.npc, point, lateral)
        bloodFx(st.npc, point, {x = -lateral.x, y = -lateral.y, z = -lateral.z})
        addBlood(st.npc, side, power, now)
        markWound(st, 'entry', point, axis, now)
    end

    local function stopSmoke(st)
        if st.smoke and m.deps.smoke then pcall(m.deps.smoke, st.smoke, nil) end
        st.smoke = nil
    end

    -- Lame brûlante laissée dans la chair : fumée à la plaie, grésillement, risque d'inflammation.
    local function tickHeat(player, side, st, point, now)
        if not m.deps.heat then return 0 end
        local ok, heat = pcall(m.deps.heat, side)
        heat = ok and tonumber(heat) or 0
        if heat < Pen.HEAT_MIN or now - st.startedAt < Pen.HEAT_DELAY then
            if heat < Pen.HEAT_MIN then stopSmoke(st) end
            return heat
        end
        if m.deps.smoke then
            local okS, fx = pcall(m.deps.smoke, st.smoke, point)
            st.smoke = okS and fx or nil
        end
        if now >= (st.sizzleAt or 0) then
            if not st.sizzleAt then
                Pen.log(('event=katana_cauterize side=%d zone=%s heat=%.2f'):format(side, st.zone, heat))
            end
            st.sizzleAt = now + 1.15
            playSound(player, 'w_gun_warden_mag_in_steam')
            haptic(side, 0.16 + 0.12 * heat, 35)
        end
        if now >= (st.burnAt or now + 1) then
            st.burnAt = now + 1
            if m.deps.burn and not st.dead and not st.mortal then pcall(m.deps.burn, player, st.npc, heat) end
        end
        st.burnAt = st.burnAt or now + 0.3
        return heat
    end

    -- Mémorise l'historique court (~75 ms) de la pointe et du poignet pour lisser les estocs en VR.
    function m:recordMotion(side, blade, rawWrist, bodyPos, now)
        if not (side == 1 or side == 2) then return end
        if self.solid then self.solid:record(side, blade, rawWrist, bodyPos, now) end
        self.history[side] = Pen.pushSample(self.history[side], blade, rawWrist, bodyPos, now)
    end

    local function windowMotion(side, fallbackWrist, fallbackTip, dt)
        local wrist, tip, span = Pen.windowDelta(m.history[side])
        if span then return wrist, tip, span end
        return fallbackWrist, fallbackTip, dt
    end

    -- Deux lames dans le même ventre, ou un katana tenu à deux mains : le corps peut quitter le sol.
    local function lifts(st, side)
        if st.dead or st.boss or st.knife or not Pen.BELLY[st.zone] or (st.depth or 0) < Pen.LIFT_DEPTH then return false end
        local other = m.sides[3 - side]
        if other and other.key == st.key and not other.knife and Pen.BELLY[other.zone] and (other.depth or 0) >= Pen.LIFT_DEPTH then return true end
        if not m.deps.supportHand then return false end
        local ok, paired = pcall(m.deps.supportHand, side)
        return ok and paired == true
    end

    -- Une lame arrachée de force fait trébucher ou tomber un ennemi qui y survit. Jamais de mort ici.
    local function stagger(st, reason, now)
        if st.silentKnife then return end
        local motion = st.motion
        if not (m.deps.react and motion) or st.dead or st.mortal or st.boss or motion.lift > 0.12
            or not (reason == 'rip' or reason == 'lateral_break' or reason == 'overrun') then return end
        local okAlive, dead = pcall(function() return st.npc:IsDead() end)
        if not okAlive or dead then return end
        local fall = not st.knife and (motion.left >= Pen.FALL_PUSH
            or reason == 'rip' and st.peakDepth >= Pen.RIP_FALL_DEPTH and motion.amount + motion.left >= Pen.FALL_PUSH)
        local push = motion.amount >= Pen.STUMBLE_PUSH and motion.push or st.lastAxis or st.axis0
        local ok, sent = pcall(m.deps.react, st.npc, fall and 'fall' or 'stagger', push, now)
        Pen.log(('event=katana_penetration_reaction kind=%s reason=%s lean_cm=%.1f past_cm=%.1f sent=%s'):format(
            fall and 'fall' or 'stagger', reason, motion.amount * 100, motion.left * 100, tostring(ok and sent)))
    end

    local function quietAbdomen(player,st)
        if not (player and m.deps.abdomen and st.weapon) then return 0 end
        local ok,value=pcall(m.deps.abdomen,player,st.npc,st.weapon)
        return ok and value or 0
    end

    function m:release(player, side, reason, now)
        local st = self.sides[side]
        if not st then return self.solid ~= nil and self.solid:release(player, side, reason, now) end
        self.sides[side] = nil
        self.releasedAt[side] = now or self.releasedAt[side]
        clearRail(player, side)
        if m.deps.lean then pcall(m.deps.lean.stop, m.deps.lean, side, reason) end
        stopSmoke(st)
        local abdominalHit=0
        -- Un coup furtif ne se conclut que sur un vrai retrait, à partir de
        -- 5 cm. En cas de lâcher, garder cette information jusqu'à la reprise.
        if st.silentKnife then
            if m.deps.silence then pcall(m.deps.silence, player, st.npc, st.weapon, 0.20) end
            local deep = st.peakDepth >= Pen.KNIFE.EXTRACT_DMG_MIN_PEAK
            st.silentPending = deep and reason == 'left'
            st.mortal = deep and (reason == 'extracted' or reason == 'lateral_break' or reason == 'rip')
            if st.abdomen and st.mortal and not st.dead then
                abdominalHit=quietAbdomen(player,st)
                st.mortal=abdominalHit==2
            end
        end
        -- L'autre lame tient encore cet ennemi : elle garde la retenue de mort et l'immobilisation.
        local other = self.sides[3 - side]
        if other and other.key ~= st.key then other = nil end
        if other then
            other.mortal = other.mortal or st.mortal
            other.cut = other.cut or st.cut
            other.pinnedLiving = other.pinnedLiving or st.pinnedLiving
            other.slowedTarget = other.slowedTarget or st.slowedTarget
        else
            holdDeath(st, false)
            releaseAllHold(player, st)
        end
        spareLimbs(st.npc, Pen.SPARE_AFTER)

        local extracted = (reason == 'extracted' or reason == 'lateral_break' or reason == 'rip')
        -- Le geste de retrait ne doit pas compter comme une taille.
        if m.deps.muteKatana and player then pcall(m.deps.muteKatana, player, extracted and 0.20 or 0, side) end
        if st.abdomen and extracted and now then
            self.abdomenAt[side]=now
            self.history[side]={}
            Pen.log(('event=knife_abdomen side=%d quiet=%s depth_cm=%.1f result=%d'):format(
                side,tostring(st.silentKnife==true),st.peakDepth*100,abdominalHit))
        end
        local extractDmg = abdominalHit==1
        local exitPoint = st.lastEntry or st.entry0
        local exitAxis = st.lastAxis or st.axis0
        if reason ~= 'left' and (extracted or st.peakDepth >= (st.knife and Pen.KNIFE.LEAVE_DEPTH or 0.08)) then
            haptic(side, extracted and 0.84 or 0.45, extracted and 58 or 30)
            if not st.silentKnife then
                playSound(player, side == 1 and 'w_cyb_finisher_mantis01_hit_L' or 'w_cyb_finisher_mantis01_hit_R')
                bloodFx(st.npc, exitPoint, {x = -exitAxis.x, y = -exitAxis.y, z = -exitAxis.z})
            end
            addBlood(st.npc, side, clamp(0.18 + st.peakDepth * 0.90, 0.20, 0.55), now or st.startedAt)
            if now then
                for face, at in pairs(st.woundAt or {}) do
                    if now - at >= Pen.WOUND_REFRESH then
                        markWound(st, face, face == 'exit' and st.exitPoint or exitPoint, exitAxis, now)
                    end
                end
            end
        end
        if reason == 'rip' then
            haptic(side, 1.0, 110)
            if not st.silentKnife then gore(st, side, exitPoint, exitAxis, 0.80, now or st.startedAt) end
        end

        -- Coup d'arrachage fatal (100 % dégâts) sur un ennemi vivant après pénétration profonde (>= 12 cm).
        if st.mortal and not st.dead and other then
            -- L'ennemi reste sur l'autre lame et mourra quand elle sortira.
        elseif st.mortal and not st.dead then
            -- Le coup mortel retenu prend effet maintenant, quelle que soit la raison de la sortie.
            if m.deps.killLodged and player then pcall(m.deps.killLodged, player, st.npc, st.cut, st.silentKnife) end
        elseif extracted and not st.dead and not st.silentKnife and st.peakDepth >= of(st, 'EXTRACT_DMG_MIN_PEAK')
            and player and st.npc and st.weapon then
            local okAlive, dead = pcall(function() return st.npc:IsDead() end)
            if okAlive and not dead then
                extractDmg = applyPenHit(player, st.npc, exitPoint, st.weapon, not st.abdomen, st.abdomen and .45 or reason == 'rip' and 1.5 or 1.0)
            end
        end
        if st.silentKnife and m.deps.listen then pcall(m.deps.listen, st.npc) end
        if not other then stagger(st, reason, now or st.startedAt) end

        Pen.log(('event=katana_penetration_end side=%d zone=%s dead=%s peak_cm=%.1f dur_ms=%.0f reason=%s extract_dmg=%s'):format(
            side, st.zone, tostring(st.dead), st.peakDepth * 100,
            ((now or st.startedAt) - st.startedAt) * 1000, tostring(reason), tostring(extractDmg)))
        return true
    end

    -- Le katana peut-il rester dans ce corps ? `pinned` : la pointe est dans un mur derrière un ennemi tenu, ou dans
    -- le décor (mur, sol, meuble) derrière un cadavre.
    function m:canLeave(side)
        local st = self.sides[side]
        if not st and self.solid then return self.solid:canLeave(side) end
        local shown = st and (st.depth or 0) + st.depthBias or 0
        if not st or shown < of(st, 'LEAVE_DEPTH') or st.bone == 'World' then return nil end
        local other = self.sides[3 - side]
        local normal = not st.knife and st.touching and st.stopHit and st.stopHit.normal
        local pinned = normal and not (other and other.key == st.key)
        if st.dead then
            pinned = pinned and m.deps.nail ~= nil
        else
            pinned = pinned and math.abs(normal.z or 1) < 0.6 and not st.boss and Pen.WALL_ZONES[st.zone]
                and (st.pinnedLiving or st.mortal)
        end
        -- Lâchée au contact du mur, la lame finit sa course : sa pointe y disparaît.
        local sink = pinned and st.stop and clamp(math.min(st.maxDepth, st.stop + biteOf(st)) - shown, 0, 0.2) or 0
        if not (m.deps.bite and st.stop) then sink = 0 end
        return {npc = st.npc, bone = st.bone, axis = st.lastAxis, depth = shown, dead = st.dead,
            pinned = pinned and true or false, sink = sink}
    end

    local function nail(mode, point, axis, bone)
        local ok, code, proxy, gap, slid = pcall(m.deps.nail, mode, point or vec0, axis or vec0, bone or vec0)
        return ok and tonumber(code) or -1, tonumber(proxy) or 0, tonumber(gap) or 0, tonumber(slid) or 0
    end

    local function with(v, w) return {x = v.x, y = v.y, z = v.z, w = w} end

    -- Cloue le corps mou au milieu de ce que la lame traverse. La DLL le cherche, puis le tient.
    local function nailCorpse(st, now)
        if not m.deps.nail then return false end
        local through = math.min(st.exitDepth or 0.24, (st.depth or 0.24) + st.depthBias)
        -- Il vient de mourir au mur : on repart de sa dernière pose vivante. Le jeu a pu déjà le reposer au sol.
        local was = not st.corpse and st.alive or nil
        local entry, axis = was and was.entry or st.lastEntry, was and was.axis or st.lastAxis
        local bone = was and was.pos or st.lastBonePos
        local at, room = add(entry, axis, through * 0.5), nil
        if was then
            -- Depuis le coup il a reculé contre le mur : le clou suit son torse le long de la lame, sans entrer dans le mur.
            at = add(entry, axis, dot(sub(bone, entry), axis) - Pen.NAIL_FRONT)
            local wall = st.stopHit and st.stopHit.point
            room = finite3(wall) and dot(sub(wall, at), axis) or nil
            if room and room < Pen.NAIL_ROOM then at = add(at, axis, room - Pen.NAIL_ROOM) end
        end
        at.w = Pen.NAIL_LIFT[st.zone]
        -- Glissière : son ventre va jusqu'à la garde, son dos jusqu'au décor. La DLL l'arrête à ces deux bouts.
        local middle, thick = dot(sub(at, entry), axis), st.exitDepth or 0.24
        local front = was and middle - thick * 0.5 or 0
        local toGuard = math.max(0, front - ((st.full or through) - (st.maxDepth or through)))
        local toWall = was and room and math.max(0, math.max(room, Pen.NAIL_ROOM) - Pen.NAIL_ROOM)
            or not was and st.stop and math.max(0, st.stop - thick) or 0
        bone = with(bone or at, toWall)
        local code = nail(was and 4 or 1, at, with(axis, toGuard), bone)
        st.nailed, st.nailedAt, st.nailBone, st.nailCode, st.slid = code > 0 or nil, now, bone, code, 0
        st.nailArgs = {at, with(axis, toGuard), bone}
        st.recall = st.nailed and was or nil
        Pen.log(('event=katana_nail zone=%s asked=%s fresh=%s bone_cm=%.0f nail_cm=%.0f wall_cm=%.0f slide_cm=%.0f/%.0f'):format(st.zone,
            tostring(st.nailed == true), tostring(was ~= nil), dot(sub(bone, entry), axis) * 100,
            middle * 100, (room or -1) * 100, toGuard * 100, toWall * 100))
        return st.nailed == true
    end

    -- Blessé à mort : il devient mou et pend à la lame d'abord, puis il meurt. Tué debout, le jeu l'éjecte.
    local function settleDeath(player, st, now, force)
        if not st.killAt or not (force or now >= st.killAt or st.nailCode == Pen.NAIL.HELD) then return end
        st.killAt = nil
        if m.deps.killLodged and player then pcall(m.deps.killLodged, player, st.npc, st.cut, st.silentKnife) end
    end

    local function pullNail(st, now)
        if not st.nailed then return end
        st.nailed = nil
        nail(0)
        -- Endormi ou figé au mur, il resterait en l'air sans la lame.
        if m.deps.wake and (st.nailCode ~= Pen.NAIL.HELD or now - st.nailedAt > Pen.NAIL_REST) then
            pcall(m.deps.wake, st.npc, st.proxy)
        end
    end

    local function loosen(player, st, reason)
        if st.struggle then pcall(m.deps.wall.stop,st,m.deps.wallPose,reason) end
        if m.deps.lean then pcall(m.deps.lean.stop, m.deps.lean, st.leftSide, reason) end
        holdDeath(st, false)
        releaseAllHold(player, st)
    end

    local function unpin(player, st, reason)
        loosen(player, st, reason)
        st.wall = false
    end

    -- La main lâche la lame, qui reste dans le corps. Seul un ennemi déjà blessé à mort en meurt.
    function m:leave(player, side, stuck, now)
        local st = self.sides[side]
        if not st and not (stuck.solid and self.solid) then return false end
        if self.left or self.solid and self.solid.left then self:withdrawLeft(player, 'abandoned', now) end
        if not st then return self.solid:leave(player, side, stuck, now) end
        st.leftSide, st.leftAt, st.wall, st.corpse = side, now, stuck.pinned, st.dead
        st.stuck, st.full = stuck, math.min(st.maxDepth or 1, stuck.depth + (stuck.sink or 0))
        if stuck.pinned then
            self.sides[side], self.releasedAt[side] = nil, now
            clearRail(player, side)
            stopSmoke(st)
            Pen.log(('event=katana_wall_pin side=%d zone=%s dead=%s mortal=%s depth_cm=%.1f'):format(
                side, st.zone, tostring(st.dead), tostring(st.mortal), stuck.depth * 100))
            if (stuck.sink or 0) > 0 and biteOf(st) > 0 then biteWall(player, st, side, stuck.axis, stuck.depth + stuck.sink) end
            if st.dead then
                loosen(player, st, 'nailed')
                spareLimbs(st.npc, Pen.SPARE_AFTER)
                nailCorpse(st, now)
            else
                st.mortalAt = st.mortal and now or nil
                if m.deps.wall then
                    local ok,err=pcall(m.deps.wall.start,st,stuck.depth,Pen.log)
                    if not ok then Pen.log('event=wall_error phase=begin reason='..tostring(err)) end
                    stuck.struggle=st.struggle
                end
                setTargetSlow(st, st.mortal and Pen.MORTAL_SLOW_RATE or 0.08, Pen.MAX_WALL_PIN + 5)
            end
        else
            self:release(player, side, 'left', now)
        end
        self.left = st
        return true
    end

    -- Le corps mou pend au clou. Rend ce que watchLeft doit dire de la lame.
    local function watchNail(st, now)
        local code, proxy, gap, slid = -1, 0, 0, 0
        if st.nailed then code, proxy, gap, slid = nail(2) end
        if proxy > 0 then st.proxy = proxy end
        if code == Pen.NAIL.HELD and slid ~= (st.slid or 0) then
            -- Vers la garde, la lame est plus enfoncée dans son corps : il faudra la tirer d'autant plus loin.
            if st.stuck then st.stuck.depth = math.max(0, st.stuck.depth - (slid - (st.slid or 0))) end
            st.slid = slid
            if math.abs(slid - (st.toldSlide or 0)) >= Pen.NAIL_TELL then
                st.toldSlide = slid
                Pen.log(('event=katana_nail_slide cm=%.0f'):format(slid * 100))
            end
        end
        local bone, boneQ = readBoneTransform(st.npc, st.bone)
        if code == Pen.NAIL.SEEKING then
            local back = st.recall
            if back and bone then
                local turn = normQ(mulQ(back.q, invQ(boneQ)))
                if turn then
                    local s = turn.r < 0 and -1 or 1
                    back.shift = len(sub(bone, back.pos))
                    nail(3, bone, {x = turn.i * s, y = turn.j * s, z = turn.k * s}, back.pos)
                end
            end
            if back and m.deps.limp and now >= (back.limpAt or 0) then
                back.limpAt = now + Pen.LIMP_EVERY
                pcall(m.deps.limp, st.npc)
            end
            return nil
        end
        -- Assommé, pas mort : le jeu voudrait le relever. Il reste mou à la lame, le temps qu'il revienne à lui.
        local okKo, ko = pcall(function() return not st.npc:IsDead() and not st.npc:IsIncapacitated() end)
        if okKo and ko and not st.killAt and st.nailArgs and m.deps.limp and now - st.leftAt < Pen.KO_HANG then
            if code == Pen.NAIL.LOST then
                st.koAgain = (st.koAgain or 0) + 1
                -- Là où il avait glissé, avec ce qu'il lui reste de course.
                local at, along, bone0, moved = st.nailArgs[1], st.nailArgs[2], st.nailArgs[3], st.slid or 0
                st.nailArgs = {with(add(at, along, moved), at.w), with(along, along.w + moved),
                    with(add(bone0, along, moved), bone0.w - moved)}
                st.slid, st.toldSlide = 0, 0
                code = nail(1, st.nailArgs[1], st.nailArgs[2], st.nailArgs[3])
                st.limpAt = nil
                if code <= 0 then code = Pen.NAIL.MISSING end
            end
            if now >= (st.limpAt or 0) then
                st.limpAt = now + Pen.KO_LIMP
                pcall(m.deps.limp, st.npc, true)
            end
            if code == Pen.NAIL.SEEKING then
                st.nailCode = code
                return nil
            end
        end
        if code == Pen.NAIL.HELD then
            if st.nailCode ~= code then
                Pen.log(('event=katana_nail_held proxy=%d wait_ms=%.0f shift_cm=%.0f'):format(
                    proxy, (now - st.nailedAt) * 1000, (st.recall and st.recall.shift or 0) * 100))
            end
            st.nailCode, st.nailBone = code, bone or st.nailBone
            return nil
        end
        -- Corps endormi par le jeu : il reste où il pendait.
        if code == Pen.NAIL.LOST and (not bone or len(sub(bone, st.nailBone)) <= Pen.NAIL_SLIP) then
            st.nailCode = code
            return nil
        end
        Pen.log(('event=katana_nail_end code=%d gap_cm=%.0f ko=%s'):format(code, gap * 100, tostring(st.koAgain)))
        st.nailCode = code
        pullNail(st, now)
        st.wall = false
        -- Aucun corps mou sous la plaie : la lame suit le cadavre comme avant.
        if st.corpse and (code == Pen.NAIL.MISSING or code < 0) then return 'slipped' end
        st.fell = true
        return 'gone'
    end

    -- Suivi d'une lame laissée. 'gone' : plus de corps ; 'loose' : l'ennemi cloué s'est dégagé ; 'slipped' : le cadavre
    -- n'a pas pu être cloué, la lame reste dans son corps.
    function m:watchLeft(player, now)
        local st = self.left
        if not st and self.solid and self.solid.left then
            local ok, at = pcall(function() return player:GetWorldPosition() end)
            return self.solid:watch(ok and at or nil, now)
        end
        if not st then return 'gone' end
        local ok, attached = pcall(function() return st.npc:IsAttached() end)
        if not (ok and attached) then
            if st.wall then unpin(player, st, 'detached') end
            settleDeath(player, st, now, true)
            pullNail(st, now)
            st.fell = true
            return 'gone'
        end
        if not st.wall then return nil end
        if st.dead then
            local kept = watchNail(st, now)
            settleDeath(player, st, now, not st.nailed)
            return kept
        end
        local okDead, dead = pcall(function() return st.npc:IsDead() or st.npc:IsRagdolling() end)
        if okDead and dead then
            loosen(player, st, 'dead')
            st.dead = true
            if nailCorpse(st, now) then return nil end
            st.wall, st.fell = false, true
            return 'gone'
        end
        if holdDeath(st, true) and not st.mortal then
            st.mortal, st.mortalAt = true, now
            setTargetSlow(st, Pen.MORTAL_SLOW_RATE, Pen.MAX_WALL_PIN + 5)
        end
        local alivePos, aliveQ = readBoneTransform(st.npc, st.bone)
        if alivePos then
            st.alive = st.alive or {}
            st.alive.pos, st.alive.q = alivePos, aliveQ
            st.alive.entry, st.alive.axis = st.alive.entry or st.lastEntry, st.alive.axis or st.lastAxis
        end
        local held = now - st.leftAt
        if st.mortal and now - (st.mortalAt or st.leftAt) >= (m.deps.nail and Pen.MORTAL_HANG or Pen.MAX_WALL_PIN) then
            loosen(player, st, 'timeout')
            st.dead, st.killAt = true, now + Pen.KILL_AFTER
            local hung = nailCorpse(st, now)
            settleDeath(player, st, now, not hung)
            if hung then return nil end
            st.wall, st.fell = false, true
            return 'gone'
        elseif not st.mortal and held >= (st.struggle and st.struggle.limit or Pen.MAX_LIVING_PIN) then
            -- Vivant, il finit par s'arracher du mur.
            unpin(player, st, 'freed')
            st.fell = true
            if m.deps.react then pcall(m.deps.react, st.npc, 'stagger', sub(vec0, st.lastAxis), now) end
            return 'loose'
        end
        if st.struggle and not st.struggle.fault then
            local ok,err=pcall(function()
                local q=invQ(normQ(st.npc:GetWorldOrientation()))
                local pulling,slide,base,orientation=m.deps.resistance()
                local entry,axis=st.lastEntry,st.lastAxis
                if base and orientation then
                    -- Reprojeter la plaie sur le vrai katana détaché. La cible a pu fléchir.
                    axis=unit(rotQ(orientation,{x=0,y=-.038,z=.878})) or axis
                    entry=add(base,axis,clamp(dot(sub(entry,base),axis),.23,.77))
                end
                if st.alive then st.alive.entry,st.alive.axis=entry,axis end
                local localPoint=rotQ(q,sub(entry,st.npc:GetWorldPosition()))
                local outward=rotQ(q,sub(vec0,axis))
                m.deps.wall.tick(st,now,localPoint,outward,m.deps.wallPose,pulling,slide)
            end)
            if not ok then
                st.struggle.resistance=0
                if st.lean then st.lean.strain=nil end
                st.struggle.fault=true
                Pen.log('event=wall_error phase=tick reason='..tostring(err))
            end
        end
        if m.deps.lean and st.lean then
            st.lean.fixed = true
            pcall(m.deps.lean.tick, m.deps.lean, st.leftSide, st.lean, now)
        end
        return nil
    end

    -- Une main nue a bougé la lame laissée. e : sunk (m), moved (rad), depth, axis, entry, at, limit, strain (blade_push).
    function m:pushLeft(player, e, now)
        local st = self.left
        if not st then return end
        st.depth = e.depth - (st.depthBias or 0)
        st.peakDepth = math.max(st.peakDepth or 0, st.depth)
        st.lastEntry, st.lastAxis = e.entry, e.axis
        st.lastBonePos = readBoneTransform(st.npc, st.bone) or st.lastBonePos
        local side = e.side or st.leftSide
        st.sunkBlood, st.sunkHurt = (st.sunkBlood or 0) + e.sunk, (st.sunkHurt or 0) + e.sunk
        st.tornBlood, st.tornHurt = (st.tornBlood or 0) + e.moved, (st.tornHurt or 0) + e.moved
        if st.sunkBlood >= Pen.PUSH_BLOOD or st.tornBlood >= Pen.TEAR_BLOOD then
            st.sunkBlood, st.tornBlood = 0, 0
            bloodFx(st.npc, e.entry, sub(vec0, e.axis))
        end
        if st.exitDepth and not st.crossed and e.depth >= st.exitDepth + Pen.EXIT_OVERSHOOT then
            st.crossed, st.exitPoint = true, add(e.entry, e.axis, st.exitDepth)
            markWound(st, 'exit', st.exitPoint, e.axis, now)
            bloodFx(st.npc, st.exitPoint, e.axis)
            haptic(side, 0.62, 28)
        end
        local okDead, dead = pcall(function() return st.npc:IsDead() or st.npc:IsRagdolling() end)
        if st.dead or not okDead or dead then
            if e.strain and e.at and m.deps.shove and now >= (st.shoveAt or 0) then
                st.shoveAt = now + Pen.SHOVE_EVERY
                pcall(m.deps.shove, st.npc, e.at, e.strain)
            end
            return
        end
        -- Coup furtif en cours, ou mort déjà décidée : aucun bruit ni nouvelle blessure.
        if st.silentKnife or st.mortal then return end
        if now < (st.pushedAt or 0) then
            st.sunkHurt, st.tornHurt = 0, 0
            return
        end
        local sunk, torn = st.sunkHurt >= Pen.PUSH_HURT, st.tornHurt >= Pen.TEAR_HURT
        local shoved = e.strain and len(e.strain) >= Pen.PUSH_STAGGER
        if not (sunk or torn or shoved) then return end
        st.pushedAt = now + Pen.PUSH_COOLDOWN
        local hit = false
        if sunk or torn then
            st.sunkHurt, st.tornHurt = 0, 0
            spareLimbs(st.npc, Pen.SPARE_AFTER)
            hit = applyPenHit(player, st.npc, e.entry, st.weapon, false, sunk and 0.55 or 0.40)
            gore(st, side, e.entry, e.axis, 0.25, now)
            playSound(player, side == 1 and 'w_cyb_finisher_mantis01_hit_L' or 'w_cyb_finisher_mantis01_hit_R')
        end
        if m.deps.react and not st.wall and not st.boss then
            pcall(m.deps.react, st.npc, 'stagger', shoved and e.strain or e.axis, now)
        end
        Pen.log(('event=katana_left_push kind=%s depth_cm=%.0f hit=%s'):format(
            sunk and 'sunk' or torn and 'torn' or 'shoved', e.depth * 100, tostring(hit)))
    end

    -- La lame laissée est reprise (`extracted`, `rip`) ou abandonnée (`abandoned`).
    function m:withdrawLeft(player, how, now)
        local st = self.left
        if not st then return self.solid ~= nil and self.solid:withdraw(player, how, now) end
        self.left = nil
        local side, taken = st.leftSide, how ~= 'abandoned'
        if st.wall then unpin(player, st, how) end
        settleDeath(player, st, now, true)
        pullNail(st, now)
        local okDead, dead = pcall(function() return st.npc:IsDead() end)
        dead = st.dead or not okDead or dead
        local point, seen = st.lastEntry, readBoneTransform(st.npc, st.bone)
        if seen then point = add(st.lastEntry, sub(seen, st.lastBonePos)) end
        if taken then
            self.releasedAt[side] = now
            if not st.fell then
                haptic(side, 0.84, 58)
                if not st.silentKnife then
                    playSound(player, side == 1 and 'w_cyb_finisher_mantis01_hit_L' or 'w_cyb_finisher_mantis01_hit_R')
                    bloodFx(st.npc, point, {x = -st.lastAxis.x, y = -st.lastAxis.y, z = -st.lastAxis.z})
                end
                addBlood(st.npc, side, clamp(0.18 + st.peakDepth * 0.90, 0.20, 0.55), now)
            end
        end
        local hit = false
        local quiet=taken and st.silentPending and not dead
        if quiet and st.abdomen then
            if m.deps.silence then pcall(m.deps.silence,player,st.npc,st.weapon,.20) end
            local value=quietAbdomen(player,st)
            if m.deps.listen then pcall(m.deps.listen,st.npc) end
            hit,quiet=value==1,value==2
        end
        if not dead and (st.mortal or quiet) then
            if m.deps.killLodged and player then pcall(m.deps.killLodged, player, st.npc, st.cut, st.silentKnife) end
        elseif taken and not dead and not st.fell and st.weapon and not st.silentKnife then
            spareLimbs(st.npc, Pen.SPARE_AFTER)
            hit = applyPenHit(player, st.npc, point, st.weapon, true, 1.0)
            if m.deps.react and not st.boss then pcall(m.deps.react, st.npc, 'stagger', sub(vec0, st.lastAxis), now) end
        end
        Pen.log(('event=katana_left_end side=%d how=%s dead=%s mortal=%s hit=%s held_s=%.1f'):format(
            side, tostring(how), tostring(dead), tostring(st.mortal), tostring(hit), now - st.leftAt))
        return true
    end

    function m:releaseAll(player, reason, now)
        for side = 1, 2 do
            if self:isActive(side) then self:release(player, side, reason or 'reset', now) end
            self.history[side] = {}
        end
    end

    -- Lame dans un corps ou dans le décor : dans les deux cas, le rail la tient.
    function m:isActive(side)
        if self.solid and self.solid:isActive(side) then return true end
        if side then return self.sides[side] ~= nil end
        return self.sides[1] ~= nil or self.sides[2] ~= nil
    end

    -- Vrai juste après un retrait : le bras qui recule n'a pas le droit de trancher le corps.
    function m:justReleased(side, now)
        return now - self.releasedAt[side] < Pen.SPARE_AFTER and now >= self.releasedAt[side]
    end

    function m:yieldsNpc(key, side)
        if side then
            local st = self.sides[side]
            return st ~= nil and (not key or st.key == key)
        end
        for s = 1, 2 do
            local st = self.sides[s]
            if st and (not key or st.key == key) then return true end
        end
        return false
    end

    local function beginWithAnat(player, entry, side, weapon, blade, anat, axis, vAxial, align, now)
        local zone = anat.zone
        local hitPoint = anat.entryPoint
        local initDepth, maxDepth = Pen.railGeometry(blade, hitPoint, axis)
        local hardness = entry.dead and (zone.hardness * 0.82) or zone.hardness
        local okArmor, armor = false, 0
        if m.deps.bodyHardness then okArmor, armor = pcall(m.deps.bodyHardness, entry.actor) end
        armor = okArmor and tonumber(armor) or 0
        local metal = armor >= 2 or armor == 1 and zone.name == 'Chest'
        if armor > 0 then hardness = hardness + (armor >= 2 and 0.60 or metal and 0.40 or 0.15) end

        -- 1. Coupe IMMEDIATEMENT les coups mêlée larges du port VR avant tout dégât ou rail.
        if m.deps.muteKatana then pcall(m.deps.muteKatana, player, 0.30, side) end
        spareLimbs(entry.actor, 0.75)
        local stop, stopHit = m:stopDepth(hitPoint, axis, maxDepth)
        local from, through = bodySpan(entry.actor, entry.dead, hitPoint, axis, anat)

        -- 2. Rail 1-DOF natif en mode RELATIF (shift={0,0,0}) : C++ capture l'ancre directement dans
        --    VRIK_ApplyHandStop -> 0,0 mm de saut visuel, zéro décalage VRHandRawWorld vs poignet VRIK !
        if not setRail(player, side, {x = 0, y = 0, z = 0}, initDepth, axis, hardness, math.min(maxDepth, stop or maxDepth), Pen.RAIL_DURATION, true) then
            return false
        end

        -- La lame suit l'os par le point de son axe le plus proche de lui : la rotation d'un torse qui recule
        -- ne balaie pas la main comme le ferait la plaie, située à 16 cm de l'os.
        local _, _, _, pivot = segSegClosest(hitPoint, add(hitPoint, axis, 0.40), anat.capA, anat.capB)
        local localPivot = rotQ(invQ(anat.boneQ), sub(pivot, anat.bonePos))

        local st = {
            npc = entry.actor,
            key = entry.key,
            weapon = weapon,
            zone = zone.name,
            bone = anat.boneName,
            knife = blade.knife,
            hardness = hardness,
            maxDepth = maxDepth,
            stop = stop,
            stopHit = stopHit,
            stopAt = now,
            exitDepth = through,
            metal = metal,
            depthBias = 0,
            dead = entry.dead == true,
            mortal = entry.mortal == true,
            silentKnife = entry.silentKnife,
            abdomen = blade.knife and not entry.dead and not entry.boss and not entry.down and Pen.abdomen(anat),
            cut = entry.cut == true,
            boss = entry.boss == true,
            pinnedLiving = false,
            slowedTarget = false,
            startedAt = now,
            bonePos0 = anat.bonePos,
            pivot0 = pivot,
            lastBonePos = anat.bonePos,
            entry0 = hitPoint,
            lastEntry = hitPoint,
            axis0 = axis,
            lastAxis = axis,
            localPivot = localPivot,
            initDepth = initDepth,
            depth = initDepth,
            peakDepth = initDepth,
            lastDepth = initDepth,
            deepTriggered = false,
            lastSlideHapticAt = now,
            lastTensionHapticAt = now,
            slideBloodAcc = 0,
        }
        m.sides[side] = st
        if st.silentKnife and m.deps.silence then pcall(m.deps.silence, player, st.npc, weapon, 0.30) end

        -- 3. Sur vivant : ralentir (8 %) + fixer le PNJ AVANT d'appliquer les dégâts d'entrée (35 %),
        --    afin que son animation de stagger ne l'éjecte pas hors de la lame.
        --    La mort est retenue avant ces dégâts : le coup d'entrée peut déjà être mortel.
        if not entry.dead then holdDeath(st, true) end
        if not entry.dead and not entry.boss then
            if st.mortal then
                setTargetSlow(st, Pen.MORTAL_SLOW_RATE, Pen.MAX_DEAD_LODGED_TIME)
            else
                setTargetSlow(st, 0.08, Pen.MAX_LIVING_PIN)
            end
            if m.deps.impaleLiving then
                local okPin, resPin = pcall(m.deps.impaleLiving, player, entry.actor, true, false)
                st.pinnedLiving = okPin and resPin == true
            end
        end

        local entryDmg = false
        markWound(st, 'entry', add(hitPoint, axis, from), axis, now)
        st.entryOffset = from
        if metal then
            if m.deps.sparks then pcall(m.deps.sparks, hitPoint, {x = -axis.x, y = -axis.y, z = -axis.z}) end
            playSound(player, 'w_cyb_mantis_scrape_fast')
        end
        if not st.mortal then
            haptic(side, metal and 1.0 or 0.84, 65)
            playSound(player, side == 1 and 'w_cyb_finisher_mantis01_hit_L' or 'w_cyb_finisher_mantis01_hit_R')
            bloodFx(entry.actor, hitPoint, axis)
            addBlood(entry.actor, side, 0.35, now)
        end
        if not entry.dead and not st.mortal then
            entryDmg = applyPenHit(player, entry.actor, hitPoint, weapon, false, st.abdomen and .18 or .35)
        end

        Pen.log(('event=katana_penetration_begin side=%d zone=%s dead=%s v_axial=%.2f align=%.2f anat_cm=%.1f/%.1f init_cm=%.1f hard=%.2f max_cm=%.0f pin=%s entry_dmg=%s blade=%s armor=%d stop_cm=%s body_cm=%s'):format(
            side, zone.name, tostring(entry.dead == true), vAxial, align,
            (anat.anatDist or 0) * 100, (anat.radius or 0) * 100,
            initDepth * 100, hardness, maxDepth * 100, tostring(st.pinnedLiving), tostring(entryDmg),
            blade.knife and 'knife' or blade.katana and 'katana' or 'mantis', armor, stop and ('%.1f'):format(stop * 100) or 'none',
            through and ('%.1f'):format(through * 100) or 'none'))
        return true, hitPoint, axis
    end

    -- Entrée directe depuis la boucle katana (dès 0,24 m/s, sans dépendre de HitRepresentation ni de speed >= 1,4 m/s).
    -- Retourne (didPen, entry, hitPoint, hitAxis, preThrust).
    -- Si `preThrust == true`, un estoc est à < 18 cm du corps anatomique : on pré-mute le port VR et on bloque
    -- `ordinaryContact` sur cette frame afin d'éviter un double coup 1 frame avant l'entrée !
    function m:scanAndBegin(player, targets, side, weapon, oldBlade, curBlade, rawWrist, bodyPos, wristMove, rawTipMove, dt, now)
        if not (Pen.ENABLED and player and targets and weapon and usable(curBlade)) then
            return false
        end
        local cooldown=curBlade.knife and self.abdomenAt[side]==self.releasedAt[side] and Pen.ABDOMEN_COOLDOWN or Pen.COOLDOWN
        if self.sides[side] or (now - self.releasedAt[side]) < cooldown then return false end

        local wMove, tMove, span = windowMotion(side, wristMove, rawTipMove, dt)
        local maybeThrust, axis, vAxial, align = Pen.isKatanaThrust(curBlade, wMove, tMove, span, 0.90, true)
        if not maybeThrust or not axis then return false end

        local bestEntry, bestAnat = nil, nil
        local preThrust = false
        for _, entry in ipairs(targets) do
            if entry and entry.actor and (not entry.gap or entry.gap <= Pen.SCAN_MAX_GAP) then
                local okThrust = entry.dead or Pen.isKatanaThrust(curBlade, wMove, tMove, span, 0.90, false)
                if okThrust then
                    local anat = Pen.findAnatomicalContact(entry.actor, oldBlade, curBlade)
                    if anat then
                        local limbOk = (anat.boneName ~= 'LeftArm' and anat.boneName ~= 'RightArm'
                            and anat.boneName ~= 'LeftForeArm' and anat.boneName ~= 'RightForeArm')
                            or (align >= 0.72)
                        if limbOk and (not bestAnat or anat.score < bestAnat.score) then
                            local blocked = m.deps.wallBlocked and select(2, pcall(m.deps.wallBlocked, curBlade.base, anat.entryPoint))
                            if not blocked then
                                bestEntry, bestAnat = entry, anat
                            end
                        end
                    elseif not preThrust then
                        -- Enveloppe d'approche d'estoc (vivant et cadavre) : si la pointe approche
                        -- juste avant la peau anatomique, pré-mute le coup vanilla et saute ordinaryContact
                        -- pour empêcher les multi-coups avant stabilisation !
                        local near = Pen.findAnatomicalContact(entry.actor, oldBlade, curBlade, nil, of(curBlade, 'PRE_THRUST_MARGIN'))
                        if near then
                            preThrust = true
                        end
                    end
                end
            end
        end
        if bestEntry and bestAnat then
            if curBlade.knife and m.deps.unaware and not bestEntry.dead and not bestEntry.boss and not bestEntry.down
                and (Pen.VITAL_ZONES[bestAnat.zone.name] or bestAnat.zone.name=='Hips') then
                local okCalm, calm = pcall(m.deps.unaware, player, bestEntry.actor)
                if okCalm and calm == true then
                    bestEntry = {actor = bestEntry.actor, key = bestEntry.key, mortal = true, silentKnife = true}
                end
            end
            local okBegin, hitPoint, hitAxis = beginWithAnat(player, bestEntry, side, weapon, curBlade, bestAnat, axis, vAxial, align, now)
            if okBegin then
                if bestEntry.silentKnife then
                    Pen.log(('event=knife_silent_strike side=%d zone=%s'):format(side, Pen.abdomen(bestAnat) and 'abdomen' or bestAnat.zone.name))
                end
                return true, bestEntry, hitPoint, hitAxis, false
            end
        elseif preThrust then
            if m.deps.muteKatana then pcall(m.deps.muteKatana, player, 0.14, side) end
            return false, nil, nil, nil, true
        end
        return false, nil, nil, nil, false
    end

    -- Entrée explicite sur un `entry` donné (tests unitaires / downedTrace) :
    -- passe OBLIGATOIREMENT par la validation anatomique stricte `findAnatomicalContact`.
    function m:tryBegin(player, entry, side, weapon, blade, hitPoint, rawWrist, wristMove, rawTipMove, dt, now, along, oldBlade)
        if not (Pen.ENABLED and player and entry and entry.actor and weapon and usable(blade)) then
            return false
        end
        if self.sides[side] or (now - self.releasedAt[side]) < Pen.COOLDOWN then return false end
        if not finite3(hitPoint) then return false end

        local wMove, tMove, span = windowMotion(side, wristMove, rawTipMove, dt)
        local isThrust, axis, vAxial, align = Pen.isKatanaThrust(blade, wMove, tMove, span, along, entry.dead == true)
        if not isThrust or not axis then return false end

        local anat = Pen.findAnatomicalContact(entry.actor, oldBlade, blade, hitPoint)
        if not anat then return false end

        local okBegin = beginWithAnat(player, entry, side, weapon, blade, anat, axis, vAxial, align, now)
        return okBegin == true
    end

    -- Dernier coup d'un combo : la lame est déjà dans l'ennemi, qui doit mourir au retrait et non sur-le-champ.
    -- `cut` : un membre a été tranché pendant le combo (mort particulière de la police).
    function m:lodge(player, npc, key, side, weapon, blade, now, cut)
        if not (Pen.ENABLED and player and npc and weapon and usable(blade)) or self.sides[side] then
            return false
        end
        local axis = unit(sub(blade.tip, blade.base))
        local anat = axis and Pen.findAnatomicalContact(npc, nil, blade, nil, 0.04)
        if not anat then return false end
        return beginWithAnat(player, {actor = npc, key = key, dead = false, mortal = true, cut = cut == true},
            side, weapon, blade, anat, axis, 0, 1, now) == true
    end

    -- Estoc dans le décor, quand aucun corps n'a pris la lame.
    function m:scanSolid(player, side, weapon, blade, rawWrist, now)
        if not (Pen.ENABLED and self.solid) or self.sides[side] or now - self.releasedAt[side] < Pen.COOLDOWN then return false end
        return self.solid:scan(player, side, weapon, blade, rawWrist, now)
    end

    function m:tick(player, side, weapon, _, now, blade)
        local st = self.sides[side]
        if not st then return self.solid ~= nil and self.solid:tick(player, side, weapon, blade, now) end

        local elapsed = now - st.startedAt
        if elapsed < 0 or elapsed > ((st.dead or st.mortal) and Pen.MAX_DEAD_LODGED_TIME or Pen.MAX_LODGED_TIME) then
            self:release(player, side, 'timeout', now)
            return false
        end
        if not (player and st.npc and weapon and weapon == st.weapon) then
            self:release(player, side, 'context', now)
            return false
        end
        local okAttached, attached = pcall(function() return st.npc:IsAttached() end)
        if not (okAttached and attached) then
            self:release(player, side, 'detached', now)
            return false
        end

        if not st.dead then
            local mortal = holdDeath(st, true)
            local okDead, isDead = pcall(function() return st.npc:IsDead() or st.npc:IsRagdolling() end)
            if okDead and isDead then
                -- Mort malgré la retenue (explosion, autre arme, script) : la lame suit le vrai corps.
                releaseAiPin(player, st)
                st.dead = true
                setTargetSlow(st, Pen.DEAD_SLOW_RATE, Pen.MAX_DEAD_LODGED_TIME)
                Pen.log(('event=katana_penetration_target_died side=%d zone=%s peak_cm=%.1f'):format(
                    side, st.zone, st.peakDepth * 100))
            elseif mortal and not st.mortal then
                st.mortal = true
                if not st.boss then setTargetSlow(st, Pen.MORTAL_SLOW_RATE, Pen.MAX_DEAD_LODGED_TIME) end
                Pen.log(('event=katana_penetration_mortal side=%d zone=%s peak_cm=%.1f'):format(
                    side, st.zone, st.peakDepth * 100))
            elseif not st.mortal and (st.pinnedLiving or st.slowedTarget) and elapsed >= Pen.MAX_LIVING_PIN then
                releaseAllHold(player, st)
            end
        end

        -- Lecture en direct de la pose de l'os cible (translation relative pure de la plaie).
        local bonePos, boneQ
        if st.bone ~= 'World' then
            bonePos, boneQ = readBoneTransform(st.npc, st.bone)
        else
            local okP, wpos = pcall(function() return st.npc:GetWorldPosition() end)
            if okP and finite3(wpos) then
                bonePos, boneQ = {x = wpos.x, y = wpos.y, z = wpos.z + 1.15}, {i = 0, j = 0, k = 0, r = 1}
            end
        end
        if not (bonePos and boneQ) then
            self:release(player, side, 'bone_lost', now)
            return false
        end

        -- Un cadavre porté ou qui s'affaisse peut aller loin : seul un saut en une image le disqualifie.
        local stepDist = len(sub(bonePos, st.lastBonePos))
        if stepDist > (st.dead and Pen.MAX_DEAD_BONE_STEP or Pen.MAX_BONE_STEP)
            or not st.dead and len(sub(bonePos, st.bonePos0)) > Pen.MAX_BONE_DRIFT + (st.motion and st.motion.offset or 0) then
            self:release(player, side, 'bone_drift', now)
            return false
        end
        st.lastBonePos = bonePos

        local boneShift = sub(add(bonePos, rotQ(boneQ, st.localPivot)), st.pivot0)
        local curEntry = add(st.entry0, boneShift)
        local curAxis = st.axis0
        st.lastEntry, st.lastAxis = curEntry, curAxis

        -- Interroge d'abord l'état stick-slip C++ 90 Hz (détecte extraction ou arrachement latéral côté natif).
        local depth, slipSpeed, tension, active, ended = readRailState(side)
        if active == false then
            self:release(player, side, ended, now)
            return false
        end
        if depth ~= nil then
            st.depth = depth
            if depth > st.peakDepth then st.peakDepth = depth end
        end

        -- L'ancre native est capturée sur la main une image après la mesure de la plaie : recaler la butée
        -- sur la profondeur visible pour que la garde s'arrête bien contre le corps.
        if depth ~= nil and blade and finite3(blade.tip) and math.abs(slipSpeed or 0) < 0.15 then
            local seen = dot(sub(blade.tip, curEntry), curAxis) - depth
            if math.abs(seen) <= 0.15 then
                st.depthBias = clamp(st.depthBias + (seen - st.depthBias) * 0.2, -Pen.MAX_DEPTH_BIAS, Pen.MAX_DEPTH_BIAS)
            end
        end

        -- Sol, mur ou meuble derrière le corps : la pointe s'y arrête au lieu de passer au travers.
        if now - st.stopAt >= Pen.STOP_PROBE then
            local stop, hit = self:stopDepth(curEntry, curAxis, st.maxDepth)
            local relaxed = st.stop and st.stop + Pen.STOP_RELAX * (now - st.stopAt)
            st.stopAt = now
            if stop and (not relaxed or stop <= relaxed) then
                st.stop, st.stopHit = stop, hit
            elseif relaxed then
                st.stop = math.min(relaxed, stop or relaxed)
                if st.stop >= st.maxDepth then st.stop, st.stopHit = nil, nil end
            end
        end
        local face = math.min(st.maxDepth, st.stop or st.maxDepth)
        local limit = math.min(st.maxDepth, face + biteOf(st))
        local shown = (st.depth or 0) + st.depthBias
        if st.stop and shown >= st.stop + Pen.BITE_MARK then
            biteWall(player, st, side, curAxis, shown)
        elseif st.bitten and (not st.stop or shown < st.stop - Pen.BITE_MARK) then
            st.bitten = nil
        end
        if st.stop and not st.touching and shown >= face - 0.015 then
            st.touching = true
            haptic(side, 0.95, 45)
            if m.deps.surfaceHit then pcall(m.deps.surfaceHit, player, st.stopHit, curAxis) end
            Pen.log(('event=katana_penetration_stop side=%d zone=%s depth_cm=%.1f source=%s'):format(
                side, st.zone, shown * 100, tostring(st.stopHit and st.stopHit.source)))
        elseif st.touching and shown < face - 0.06 then
            st.touching = false
        end

        if not setRail(player, side, boneShift, st.depth, curAxis, st.hardness,
            math.max(0.03, limit - st.depthBias), Pen.RAIL_DURATION, true) then
            self:release(player, side, 'rail_lost', now)
            return false
        end
        -- Le corps suit la poussée de la main. Une pointe arrêtée par un mur ne pousse pas le corps avec la garde.
        if m.deps.lean then
            local s = st.lean
            if not s then
                s = {npc = st.npc, key = st.key, zone = st.zone, entry = st.entry0, boss = st.boss}
                st.lean = s
            end
            s.wound, s.axis, s.depth, s.dead = curEntry, curAxis, shown, st.dead
            s.guard = limit >= st.maxDepth and st.maxDepth or nil
            s.walk, s.held, s.lift = true, st.pinnedLiving or st.slowedTarget or st.mortal, lifts(st, side)
            local okLean, err = pcall(m.deps.lean.tick, m.deps.lean, side, s, now)
            if not okLean and not m.leanFailed then
                m.leanFailed = true
                Pen.log('event=body_lean_error reason=' .. tostring(err):gsub('[%c]', ' '))
            end
            st.motion = okLean and type(m.deps.lean.motion) == 'table' and m.deps.lean.motion[side] or nil
        end
        if m.deps.muteKatana then pcall(m.deps.muteKatana, player, 0.25, side) end
        if st.silentKnife and m.deps.silence then pcall(m.deps.silence, player, st.npc, st.weapon, 0.25) end
        if now >= (st.spareAt or 0) then
            st.spareAt = now + 0.25
            spareLimbs(st.npc, 0.75)
        end
        local heat = tickHeat(player, side, st, curEntry, now)

        -- La pointe ressort de l'autre côté : plaie, jet de sang et petit choc sec.
        if st.exitDepth then
            st.exitPoint = add(curEntry, curAxis, st.exitDepth)
            if not st.crossed and shown >= st.exitDepth + Pen.EXIT_OVERSHOOT then
                st.crossed = true
                markWound(st, 'exit', st.exitPoint, curAxis, now)
                if not st.silentKnife then
                    bloodFx(st.npc, st.exitPoint, curAxis)
                    playSound(player, side == 1 and 'w_cyb_finisher_mantis01_hit_L' or 'w_cyb_finisher_mantis01_hit_R')
                end
                haptic(side, 0.62, 28)
                addBlood(st.npc, side, 0.22, now)
            end
        end

        -- Tourner franchement le poignet déchire la plaie.
        if m.deps.penetrationTwist then
            local okT, twist = pcall(m.deps.penetrationTwist, side - 1)
            twist = okT and math.abs(tonumber(twist) or 0) or 0
            if twist <= Pen.TWIST_REARM then
                st.twisted = false
            elseif twist >= Pen.TWIST_ANGLE and not st.twisted and (st.depth or 0) >= of(st, 'TWIST_MIN_DEPTH')
                and now - (st.twistAt or -10) >= Pen.TWIST_COOLDOWN then
                st.twisted, st.twistAt, st.twists = true, now, (st.twists or 0) + 1
                haptic(side, 1.0, 95)
                if not st.silentKnife then
                    playSound(player, side == 1 and 'w_cyb_finisher_mantis01_hit_L' or 'w_cyb_finisher_mantis01_hit_R')
                    gore(st, side, curEntry, curAxis, 0.55, now)
                end
                local hurt = st.twists <= 2 and not st.dead and not st.mortal
                    and applyPenHit(player, st.npc, curEntry, st.weapon, true, 0.9)
                Pen.log(('event=katana_penetration_twist side=%d zone=%s deg=%.0f depth_cm=%.1f hit=%s'):format(
                    side, st.zone, math.deg(twist), (st.depth or 0) * 100, tostring(hurt)))
            end
        end

        -- Retour haptique & sang synchronisés sur la physique stick-slip réelle :
        local absSlip = math.abs(slipSpeed or 0)
        local absTension = math.abs(tension or 0)
        local dDepth = math.abs((st.depth or 0) - (st.lastDepth or 0))
        st.lastDepth = st.depth

        if absSlip >= 0.06 and (now - st.lastSlideHapticAt) >= 0.045 then
            st.lastSlideHapticAt = now
            local pulling = (slipSpeed or 0) < 0
            local amp = pulling
                and clamp(0.28 + absSlip * 0.26 + (st.depth or 0) * 0.42, 0.30, 0.84)
                or  clamp(0.22 + absSlip * 0.22 + (st.depth or 0) * 0.38, 0.24, 0.76)
            -- Plaque ou châssis : grincement et étincelles pendant le glissement.
            if st.metal and absSlip >= 0.15 and now - (st.grindAt or -10) >= 0.24 then
                st.grindAt = now
                amp = math.min(1, amp + 0.22)
                playSound(player, 'w_cyb_mantis_scrape_medium')
                if m.deps.sparks then pcall(m.deps.sparks, curEntry, {x = -curAxis.x, y = -curAxis.y, z = -curAxis.z}) end
            end
            haptic(side, amp, pulling and 28 or 22)
        elseif absSlip < 0.05 and absTension >= 0.012 and (now - st.lastTensionHapticAt) >= 0.070 then
            st.lastTensionHapticAt = now
            haptic(side, clamp(absTension * 7.5, 0.10, 0.26), 14)
        end

        if dDepth > 0.002 then
            st.slideBloodAcc = st.slideBloodAcc + dDepth
            if st.slideBloodAcc >= 0.055 then
                -- Une lame brûlante cautérise : elle ressort presque propre.
                addBlood(st.npc, side, clamp(st.slideBloodAcc * 1.15, 0.08, 0.24) * (heat >= Pen.HEAT_MIN and 0.35 or 1), now)
                st.slideBloodAcc = 0
            end
        end

        -- Palier organes profonds (exige stabilisation >= 240 ms + enfoncement supplémentaire >= 11 cm) :
        -- zéro rafale multi-coups à l'entrée !
        if not st.deepTriggered and not st.dead and not st.silentKnife and not st.abdomen
            and elapsed >= Pen.DEEP_MIN_ELAPSED
            and (st.depth or 0) >= math.min(math.max(of(st, 'DEEP_MILESTONE'), (st.initDepth or 0) + of(st, 'DEEP_MIN_GAIN')),
                (st.stop or st.knife) and math.max(st.knife and 0.05 or 0.08, limit - st.depthBias - 0.02) or math.huge) then
            st.deepTriggered = true
            haptic(side, 0.94, 75)
            bloodFx(st.npc, curEntry, curAxis)
            addBlood(st.npc, side, 0.32, now)
            local deepHit = applyPenHit(player, st.npc, curEntry, st.weapon, false, 0.55)
            Pen.log(('event=katana_penetration_deep side=%d zone=%s depth_cm=%.1f hit=%s'):format(
                side, st.zone, (st.depth or 0) * 100, tostring(deepHit)))
        end

        return true
    end

    -- Le décor seul (mur, table, voiture) : mêmes rail, matières et silences que la chair.
    if m.deps.solid then
        m.deps.solid.log = function(line) Pen.log(line) end
        m.solid = m.deps.solid.new({
            rail = function(player, side, shift, depth, axis, hardness, max, seconds)
                return setRail(player, side, shift, depth, axis, hardness, max, seconds, true)
            end,
            state = readRailState,
            clear = clearRail,
            ray = function(a, b) return m.deps.surface and m.deps.surface(a, b) or nil end,
            bite = function(hit) return m.deps.bite and m.deps.bite(hit) or 0 end,
            stab = function(player, hit, axis, side) return m.deps.stab and m.deps.stab(player, hit, axis, side) end,
            haptic = haptic,
            mute = function(player, seconds, side) if m.deps.muteKatana and player then m.deps.muteKatana(player, seconds, side) end end,
            frame = function(entity) if m.deps.frame then return m.deps.frame(entity) end end,
            scrape = function(player) playSound(player, 'w_cyb_mantis_scrape_medium') end,
        })
    end

    return m
end

return Pen
