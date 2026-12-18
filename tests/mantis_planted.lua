-- Lame laissée plantée pendant que la main prend une autre arme. Hors jeu, moteur simulé.
local path = arg and arg[1] or 'red4ext/plugins/cyberpunkvrport/lua/PhysicalCombatOverhaulVRMantis'
package.path = path .. '/?.lua;' .. package.path
local Drop = require('katana_drop')
local Grip = require('free_grip')
local Planted = dofile(path .. '/planted_blade.lua')
local count = 0
local function check(name, ok) count = count + 1; if not ok then error('FAILED: ' .. name, 2) end end
local logs = {}
local function keep(line) logs[#logs + 1] = line end
Drop.log, Planted.log = keep, keep
local function logged(text) for _, l in ipairs(logs) do if l:find(text, 1, true) then return true end end return false end
local function v(x, y, z) return {x = x, y = y, z = z} end
local ID = {i = 0, j = 0, k = 0, r = 1}
local HZ = 1 / 45

local function part(class, name, mesh, look, on)
    local c = {class = class, name = name, mesh = mesh, look = look, on = on ~= false}
    c.toggle = function(b) c.on, c.toggles = b, (c.toggles or 0) + 1 end
    return c
end
local function katana(on) return {part('entSkinnedMeshComponent', 'grip', 11, 'default', on), part('entMeshComponent', 'blade', 12, 'default', on),
    part('entSlotComponent', 'slots', nil, nil, true)} end

local w, m, main, now
local function start()
    logs, now = {}, 100
    w = {hand = {p = v(0, .4, 1.2), q = ID}, npc = {}, busy = {}, kept = {}, asked = {}, parent = {}, at = {}, withdrawn = nil, grasp = {}}
    w.real = {parts = katana()}
    w.copy = {parts = katana(false), hidden = true}
    w.shell = {parts = {part('entMeshComponent', 'shell', 99, 'black')}}
    w.other = {parts = {part('entMeshComponent', 'grip', 11, 'gold', false), part('entMeshComponent', 'blade', 12, 'gold', false)}}
    w.copies = {w.shell, w.other, w.copy}
    local function deps(copy)
        return {
            pose = function(e) local a = w.at[e] or w.hand return a.p, a.q end,
            getLocal = function(e) return e.lp or v(0, 0, 0), ID end,
            setLocal = function(e, p) e.lp = p end,
            detach = function(e)
                if copy then assert(w.kept[e] == nil, 'le port refuserait : copie réservée') end
                w.at[e], w.parent[e] = w.at[e] or {p = v(0, 0, 0), q = ID}, nil
                return true
            end,
            attach = function(e, side) if copy then assert(w.kept[e] == nil) end w.parent[e] = side == 1 and 'left' or 'hand' return true end,
            hold = function(_, p, q) return w.bone and Grip.within(w.bone, {p = p, q = q}) end,
            palmFrame = function(side, shape)
                local f = Grip.frame({p = v(0, 0, 0), q = ID}, shape)
                return side == 1 and Grip.mirror(f) or f
            end,
            stick = function(e) if copy then assert(w.kept[e] == nil) end w.parent[e] = 'bone' return not w.refuseStick end,
            place = function(e, p, q) w.at[e] = {p = p, q = q} return true end,
            bone = function() return v(0, 1.5, 1.2), ID end,
            ray = function(a, b) if a.z > 0 and b.z <= 0 then return {point = v(a.x, a.y, 0), normal = v(0, 0, 1)} end end,
            stow = function() w.stowed = (w.stowed or 0) + 1 return true end,
            haptic = function() end, struck = function() end,
            withdraw = function(_, how) w.withdrawn = how end,
            watchStuck = function() return w.keep end,
        }
    end
    main = Drop.new(deps(false))
    m = Planted.new(Drop, deps(true), {
        copies = function() return w.copies end,
        parts = function(e) return e.parts end,
        alive = function(e) return not e.gone end,
        keep = function(e, s) w.kept[e] = s > 0 and s or nil return true end,
        busy = function(side, s) w.busy[#w.busy + 1] = {side = side, s = s} end,
        ask = function(item) w.asked[#w.asked + 1] = item return true end,
        grasp = function(side, on) w.grasp[side] = on end,
        orphan = function() local was = w.orphan; w.orphan = nil return was == true end,
        despawn = function(e) assert(w.kept[e] == nil and w.parent[e] == nil, 'encore tenue') e.gone = true end,
    })
end
local function plant(stuck)
    now = now + HZ
    main:watch(now, 2, w.real, {id = 'k', grip = 1})
    for _ = 1, 4 do now = now + HZ; main:watch(now, 2, w.real, {id = 'k', grip = 0}) end
    stuck = stuck or {npc = w.npc, bone = 'Chest', axis = v(0, 1, 0), depth = .4, pinned = true}
    assert(main:let(now, 2, w.real, stuck))
    assert(m:prepare(w.real))
end
local function shown(e) for _, c in ipairs(e.parts) do if c.class:find('Mesh') and not c.on then return false end end return true end
local function run(seconds, hand, grip, item, player, side)
    for _ = 1, math.max(1, math.floor(seconds / HZ + .5)) do
        now = now + HZ
        local done = m:update(now, hand and {[side or 2] = {p = hand, grip = grip or 0}} or {}, player or v(0, 0, 0), item)
        if done then return done end
    end
end

-- 1. Trouver la copie que le port garde de cette arme
start()
check('même modèle, même aspect', m:prepare(w.real) and m.copy == w.copy)
start(); w.copies = {w.shell, w.other}
check('sans copie du même aspect, rien', not m:prepare(w.real) and m.copy == nil)
start(); w.copies = {{parts = {}}, w.shell}
check('une entité sans modèle n est pas une copie', not m:prepare(w.real))

-- 2. Une autre arme est dégainée : la copie prend la place de la lame
start(); plant()
local was = {p = main.s.p, q = main.s.q}
check('la copie prend la suite', m:take(main, now, 'katana') and m:active() and not main:active())
check('au même endroit, visible', w.at[w.copy].p.x == was.p.x and w.at[w.copy].p.z == was.p.z and shown(w.copy))
check('sans sortir la lame du corps', w.withdrawn == nil and logged('event=katana_planted_copy'))
run(1, v(2, 0, 1), 0, 'couteau')
check('elle y reste pendant qu on tient autre chose', m:active() and w.kept[w.copy] and w.withdrawn == nil and #w.asked == 0)
check('loin d elle, la main sert aux étuis', #w.busy == 0)
start(); plant({npc = w.npc, bone = 'Chest', axis = v(0, 1, 0), depth = .4, dead = true})
check('dans un corps libre, elle suit l os', m:take(main, now, 'katana') and w.parent[w.copy] == 'bone')
start(); plant(); w.copy.gone = true
check('copie disparue : pas de bascule', not m:take(main, now, 'katana') and main:active())
start(); plant(); main.s.mode = 'seat'
check('une lame déjà reprise ne se remplace pas', not m:take(main, now, 'katana'))

-- Corps au sol après un changement d'arme. La paume résolue s'arrête à bout de bras.
start(); plant(); m:take(main, now, 'knife')
do
    local s=m.drop.s
    s.calibrated,s.shape=true,Drop.KNIFE
    local raw=v(s.p.x,s.p.y,s.p.z+.03)
    local short=v(s.p.x,s.p.y,s.p.z+.66)
    m.drop.deps.controller=function(side) assert(side==2); return raw end
    run(.1,nil,0,nil)
    check('sans suivi pas de priorité même si la dernière manette est proche',#w.busy==0)
    run(.1,short,0,nil)
    check('la manette sur le manche réserve la main avant le grip',#w.busy>0)
    run(.1,short,1,nil)
    check('bras hors de portée, aucune saisie à distance',s.mode=='stuck' and #w.asked==0 and not w.grasp[2])
    run(.1,nil,1,nil)
    run(.1,raw,1,nil)
    check('la perte du suivi annule la demande',s.mode=='stuck')
    run(.1,short,0,nil)
    run(.1,short,1,nil)
    run(.1,raw,1,nil)
    check('couteau saisi sans rappel de l étui',s.mode=='pull' and w.grasp[2] and #w.asked==0)
    raw=v(raw.x,raw.y-.55,raw.z)
    run(HZ,short,1,nil)
    check('la traction de la manette ressort le couteau',w.withdrawn=='extracted' and w.asked[1]=='knife')
end

-- Une main déjà fermée tient peut-être le cadavre : le port doit continuer à la lui laisser.
start(); plant(); m:take(main, now, 'katana')
do
    local far = v(m.drop.s.p.x + 1, m.drop.s.p.y, m.drop.s.p.z)
    local near = v(m.drop.s.p.x, m.drop.s.p.y, m.drop.s.p.z + .03)
    run(.1, far, 0); run(.1, far, 1); w.busy = {}
    run(.2, near, 1)
    check('arrivée fermée sur le manche, la main reste au port', #w.busy == 0 and m.drop:state() == 'stuck')
    run(.1, near, 0)
    check('rouverte, elle est de nouveau réservée', #w.busy > 0)
end

-- 3. La reprendre
local function handle() local a = w.at[w.copy] return v(a.p.x, a.p.y, a.p.z + .03) end
start(); plant(); m:take(main, now, 'katana')
run(.1, handle(), 0, 'couteau')
check('près de la poignée, les étuis ne prennent plus la main', #w.busy > 0 and w.busy[1].side == 2)
run(.1, handle(), 1, 'couteau')
local h = handle()
check('saisie, elle reste plantée', m.drop:state() == 'pull' and #w.asked == 0)
run(HZ, v(h.x, h.y - .6, h.z), 1, 'couteau')
check('tirée, le jeu est prié de la remettre en main', w.withdrawn == 'extracted' and #w.asked == 1 and w.asked[1] == 'katana' and w.grasp[2] == true)
run(.5, v(h.x, h.y - .6, h.z), 1, nil)
check('la copie tient dans la main en attendant', w.parent[w.copy] == 'hand' and m:active() and shown(w.copy) and #w.asked == 1)
check('arme revenue : la copie se cache et retourne au port', run(.1, v(h.x, h.y - .6, h.z), 1, 'katana') == 'back' and not m:active()
    and not shown(w.copy) and not w.kept[w.copy] and w.grasp[2] == false)
start(); plant(); m:take(main, now, 'katana'); run(.1, handle(), 0); run(.1, handle(), 1)
h = handle(); run(.1, v(h.x, h.y - .6, h.z), 1)
check('arme jamais revenue : la copie retourne à l étui', run(4, h, 1) == 'late' and not m:active() and shown(w.copy) and not w.kept[w.copy])

-- L'autre main peut la reprendre, et l'arme revenue devra aller dans cette main-là, tenue de la même façon.
start(); plant(); m:take(main, now, 'katana')
run(.1, handle(), 0, 'couteau', nil, 1)
check('l autre main est réservée à son tour', #w.busy > 0 and w.busy[1].side == 1)
h = handle()
w.bone = {p = v(h.x, h.y, h.z - .035), q = {i = 0, j = 0, k = 0, r = 1}}
run(.1, h, 1, 'couteau', nil, 1)
check('elle saisit le manche', m.drop:state() == 'pull' and w.grasp[1] == true and not w.grasp[2])
run(HZ, v(h.x, h.y - .6, h.z), 1, 'couteau', nil, 1); run(.3, v(h.x, h.y - .6, h.z), 1, nil, nil, 1)
check('elle la sort', #w.asked == 1 and w.parent[w.copy] == 'left')
check('la vraie arme ira dans cette main', run(.1, v(h.x, h.y - .6, h.z), 1, 'katana', nil, 1) == 'back' and m.hand and m.hand.side == 1
    and m.hand.hold and m.hand.hold.reversed and w.grasp[1] == false)

-- 4. Fins
start(); plant(); m:take(main, now, 'katana')
check('la même arme dégainée autrement : rien en double', run(.1, nil, 0, 'katana') == 'recalled' and not shown(w.copy) and w.withdrawn == 'abandoned')
start(); plant(); m:take(main, now, 'katana')
check('V loin, elle reste dans le corps', run(.5, nil, 0, 'couteau', v(0, 30, 0)) == nil and m:active() and m.drop:state() == 'stuck'
    and w.withdrawn == nil and w.kept[w.copy] and not w.stowed)
check('V au-dessus, aussi', run(.5, nil, 0, 'couteau', v(0, 0, 25)) == nil and m.drop:state() == 'stuck')
start(); plant(); m:take(main, now, 'katana'); w.copy.gone = true
check('copie retirée par le port', run(.1, nil, 0, 'couteau') == 'lost' and w.withdrawn == 'abandoned' and not m:active())
start(); plant(); m:take(main, now, 'katana'); w.keep = 'loose'
run(6, nil, 0, 'couteau')
check('ennemi dégagé du mur : elle tombe et reste au sol', m.drop:state() == 'rest' and w.at[w.copy].p.z < .08)
start(); plant(); m:take(main, now, 'katana'); m:release('replaced')
check('rendue au port sur demande', not m:active() and not w.kept[w.copy] and w.withdrawn == 'abandoned')
m:release('replaced')
check('une seule fois', not m:active())
start(); plant(); m:take(main, now, 'katana'); w.copy.parts = nil
m:release('player_lost', true)
check('joueur parti : l entité n est plus touchée', not m:active())

-- Arme retirée de l'équipement pendant qu'elle est plantée : le port ne veut plus de sa copie.
start(); plant({npc = w.npc, bone = 'Chest', axis = v(0, 1, 0), depth = .4, dead = true}); m:take(main, now, 'katana'); w.orphan = true
check('la copie reste plantée', run(.2, nil, 0, 'couteau', v(0, 30, 0)) == nil and m:active() and not w.copy.gone)
w.keep = 'gone'; run(6, nil, 0, 'couteau')
check('puis, le corps parti et la lame laissée loin au sol, elle est supprimée', run(.1, nil, 0, 'couteau', v(0, 30, 0)) == 'home' and w.copy.gone)

-- La copie introuvable au plantage (le port l'a refaite depuis) est cherchée de nouveau au changement d'arme.
start(); w.copies = {w.shell, w.other}

do
    now = now + HZ
    main:watch(now, 2, w.real, {id = 'k', grip = 1})
    for _ = 1, 4 do now = now + HZ; main:watch(now, 2, w.real, {id = 'k', grip = 0}) end
    assert(main:let(now, 2, w.real, {npc = w.npc, bone = 'Chest', axis = v(0, 1, 0), depth = .4, dead = true}))
    check('introuvable au plantage, c est dit', not m:prepare(w.real) and logged('copy=false') and logged('candidates=2'))
    w.real.parts = nil
    w.copies = {w.copy, w.shell, w.other}
    check('retrouvée au changement d arme', m:take(main, now, 'katana') and m.copy == w.copy and w.parent[w.copy] == 'bone')
end
start(); w.copies = {w.shell}

do
    now = now + HZ
    main:watch(now, 2, w.real, {id = 'k', grip = 1})
    for _ = 1, 4 do now = now + HZ; main:watch(now, 2, w.real, {id = 'k', grip = 0}) end
    assert(main:let(now, 2, w.real, {npc = w.npc, bone = 'Chest', axis = v(0, 1, 0), depth = .4, dead = true}))
    m:prepare(w.real)
    w.copies = {w.other}
    check('jamais celle d une autre arme', not m:take(main, now, 'katana') and main:active())
end

-- Le port range à sa façon l'arme quittée : 0,35 s d'animation vers l'étui, écrite dans la place locale de la copie.
start(); plant({npc = w.npc, bone = 'Chest', axis = v(0, 1, 0), depth = .4, dead = true}); m:take(main, now, 'katana')
do
    local want = m.drop.s.lp
    for _ = 1, 16 do
        w.copy.lp = v(.11, -.15, -.18)
        run(HZ, v(2, 0, 1), 0, 'couteau')
    end
    check('la copie reste dans la plaie malgré le rangement du port', w.copy.lp.x == want.x and w.copy.lp.y == want.y and w.copy.lp.z == want.z)
end

-- 5. Menus
start(); plant(); m:take(main, now, 'katana'); w.kept[w.copy] = nil
m:hold()
check('en pause, elle reste réservée', w.kept[w.copy] and m:active())
-- La copie se pousse à main ouverte comme la vraie lame
start()
do
    local Push = dofile(path .. '/blade_push.lua')
    Push.log = keep
    local hands = {nil, v(.5, 0, 1)}
    local pusher = Push.new({palm = function(side) return hands[side] end, grip = function() return 0 end, parts = function() end,
        ray = function() end, haptic = function() end, felt = function() end})
    m.drop.deps.push = function(...) return pusher:tick(...) end
    w.hand = {p = v(0, .9, 1.2), q = {i = -math.sin(math.pi / 4), j = 0, k = 0, r = math.cos(math.pi / 4)}}
    plant({npc = w.npc, bone = 'Chest', axis = v(0, 1, 0), depth = .3})
    assert(m:take(main, now, 'katana'))
    for i = 0, 30 do hands[2] = v(0, .9 - .06, 1.2 + .25 - .01 * i) run(HZ, hands[2], 0, 'pistol') end
    check('la copie plantée cède sous la main', logged('event=blade_push side=2') and w.copy.lp and w.copy.lp.z < 0 and m.drop.s.stuck.depth == .3)
end
print('mantis planted passed ' .. count)
