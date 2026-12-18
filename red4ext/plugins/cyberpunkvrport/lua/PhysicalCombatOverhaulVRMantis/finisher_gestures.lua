-- Lecture des gestes du coup de grâce Mantis. Module pur : aucune dépendance au jeu.
-- Vecteurs {x, y, z}. Côtés : 1 = gauche, 2 = droite.
local Gestures = {}

local function dot(a, b) return a.x*b.x+a.y*b.y+a.z*b.z end

-- Genre d'un mouvement de lame : 'thrust' (vers la cible), 'slash' (vers l'intérieur), 'outward' (écarter) ou
-- 'up' (arracher) ; ces deux derniers seulement quand l'étape attendue les demande. `motion` est le mouvement
-- du poignet moins celui du corps, `tipForward` l'avancée de la pointe vers la cible, `toward` la direction
-- base → buste, `axis` la direction horizontale V → cible.
function Gestures.kind(motion, tipForward, toward, axis, side, expected)
    local travel = math.sqrt(dot(motion, motion))
    if travel <= 0 then return nil end
    local planar = math.sqrt(motion.x^2+motion.y^2)
    local lateral = (motion.x*axis.y-motion.y*axis.x)*(side == 1 and 1 or -1)
    local wanted = expected and expected.kind
    local finish = wanted == 'finish'  -- fin libre : écarter ou arracher
    if (wanted == 'up' or finish) and motion.z > 0 and motion.z >= .6*travel then return 'up' end
    if (wanted == 'outward' or finish) and -lateral >= .5*planar and -lateral > .010 then return 'outward' end
    -- Une taille attendue se contente d'un geste nettement vers l'intérieur (20 % au lieu de 41 %) :
    -- une cible décalée donne à toute taille une composante vers elle.
    local share = wanted == 'slash' and .20 or .41
    local inward = lateral > math.max(.010, share*planar) and dot(motion, axis) >= -.18*planar
    local thrust = dot(motion, toward) >= .15*travel or tipForward >= math.max(.004, .16*travel)
    if not inward and not thrust then return nil end
    -- Geste ambigu (vers la cible et vers l'intérieur) : lu comme le coup attendu, comme dans Arkham.
    if inward and thrust and wanted == 'thrust' then return 'thrust' end
    -- En libre, une diagonale reste un estoc si le poignet et la pointe avancent ensemble.
    if inward and expected and expected.free and expected.side==3
        and dot(motion,toward)>=.76*travel and tipForward>=.50*travel then return 'thrust' end
    return inward and 'slash' or 'thrust'
end

-- Zone visée : celle dont la hauteur de repère est la plus proche. marks = {cou=z, torse=z, ventre=z}.
function Gestures.zone(z, marks)
    local best, gap
    for _, name in ipairs({'cou', 'torse', 'ventre'}) do
        local d = math.abs(z-marks[name])
        if not gap or d < gap then best, gap = name, d end
    end
    return best
end

-- Tolérance généreuse : seule une confusion entre le cou et le ventre est refusée.
function Gestures.zoneFits(zone, wanted)
    return not ((zone == 'cou' and wanted == 'ventre') or (zone == 'ventre' and wanted == 'cou'))
end

return Gestures
