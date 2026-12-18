-- Tests hors jeu de la lecture des gestes Mantis (finisher_gestures.lua, module pur).
-- Usage : lua tests/mantis_gestures.lua red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis
local path = assert(arg[1])
local G = dofile(path .. '/finisher_gestures.lua')
local count = 0
local function check(label, ok) assert(ok, label); count = count + 1 end

do
    local Flick=dofile(path..'/blade_input.lua')
    local function detects(v,n,sens)
        local stroke={pause=0,peak=0}
        for j=1,n do
            if Flick.advance(stroke,v,Flick.speed(v),.02,sens) then return true end
        end
        return false
    end
    for _,axis in ipairs({'x','y','z'}) do
        for _,sign in ipairs({-1,1}) do
            local v={x=0,y=0,z=0}
            v[axis]=sign
            check('même seuil '..axis..sign,detects(v,6,50) and not detects(v,5,50))
            check('seuil réglable '..axis..sign,detects(v,4,100) and not detects(v,7,0))
        end
    end
    check('diagonale',detects({x=.6,y=0,z=.8},6,50))
    check('pas de pic isolé',not detects({x=9,y=0,z=0},1,100))
    check('pas de saut de suivi',not detects({x=18,y=0,z=0},3,100))
end
local axis, toward = {x=0, y=1, z=0}, {x=0, y=1, z=0}
check('estoc', G.kind({x=0, y=.12, z=0}, .12, toward, axis, 2, nil) == 'thrust')
check('taille de la lame droite vers l\'intérieur', G.kind({x=-.12, y=0, z=0}, 0, toward, axis, 2, nil) == 'slash')
check('taille de la lame gauche vers l\'intérieur', G.kind({x=.12, y=0, z=0}, 0, toward, axis, 1, nil) == 'slash')
check('geste ambigu lu comme l\'estoc attendu', G.kind({x=-.08, y=.12, z=0}, .12, toward, axis, 2, {side=2, kind='thrust'}) == 'thrust')
check('geste ambigu lu comme une taille sinon', G.kind({x=-.08, y=.12, z=0}, .12, toward, axis, 2, nil) == 'slash')
check('taille attendue : 20 % de mouvement latéral suffit', G.kind({x=.05, y=.12, z=0}, .12, toward, axis, 1, {side=1, kind='slash'}) == 'slash')
check('mouvement vers l\'arrière : rien', G.kind({x=0, y=-.12, z=0}, -.12, toward, axis, 2, nil) == nil)
local free = {side=3,free=true}
check('estoc oblique du combo libre',G.kind({x=-.08,y=.12,z=0},.12,toward,axis,2,free)=='thrust')
check('coupe transversale du combo libre',G.kind({x=-.12,y=.07,z=0},.06,toward,axis,2,free)=='slash')
local spread = {side=0, kind='outward'}
check('écarter, lame droite vers l\'extérieur', G.kind({x=.12, y=0, z=0}, 0, toward, axis, 2, spread) == 'outward')
check('écarter, lame gauche vers l\'extérieur', G.kind({x=-.12, y=0, z=0}, 0, toward, axis, 1, spread) == 'outward')
check('écarter non attendu : rien', G.kind({x=.12, y=0, z=0}, 0, toward, axis, 2, nil) == nil)
check('arracher vers le haut', G.kind({x=0, y=.02, z=.14}, .02, toward, axis, 1, {side=0, kind='up'}) == 'up')
check('arracher non attendu : pas un geste vers le haut', G.kind({x=0, y=.02, z=.14}, .02, toward, axis, 1, nil) ~= 'up')
local marks = {cou=1.55, torse=1.30, ventre=1.00}
check('zones par hauteur', G.zone(1.6, marks) == 'cou' and G.zone(1.28, marks) == 'torse' and G.zone(.9, marks) == 'ventre')
check('tolérance : seul cou contre ventre est refusé', G.zoneFits('torse', 'cou') and G.zoneFits('ventre', 'torse')
    and not G.zoneFits('ventre', 'cou') and not G.zoneFits('cou', 'ventre') and G.zoneFits('cou', 'cou'))

print(string.format('Mantis gestures: %d checks passed', count))
