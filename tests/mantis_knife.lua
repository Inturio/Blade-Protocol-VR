-- Couteau : même chemin que le katana, réglages d'une lame de 16 à 21 cm. Hors jeu, moteur simulé.
local dir = assert(arg[1])
package.path = dir .. '/?.lua;' .. package.path
local count = 0
local function check(msg, cond) assert(cond, msg); count = count + 1 end
local function v(x, y, z, w) return {x = x, y = y, z = z, w = w or 1} end
local ID = {i = 0, j = 0, k = 0, r = 1}

CName = {new = function(s) return s end}
Quaternion = {new = function(i, j, k, r) return {i = i, j = j, k = k, r = r} end}
Vector4 = {new = function(x, y, z, w) return v(x, y, z, w or 0) end}
WorldPosition = {ToVector4 = function(p) return p end}
WorldTransform = {GetWorldPosition = function(tr) return tr.position or tr end}
gamedataItemType = {Wea_Katana = 'Wea_Katana', Wea_Knife = 'Wea_Knife', Wea_ShortBlade = 'Wea_ShortBlade'}
WeaponObject = {IsOfType = function(item, kind) return item.kind == kind end}

-- 1. Reconnaître l'arme et mesurer sa lame
local K = require('katana')
check('un katana reste un katana', K.equipped({kind = 'Wea_Katana'}) == 'katana')
check('couteaux et lames courtes', K.equipped({kind = 'Wea_Knife'}) == 'knife' and K.equipped({kind = 'Wea_ShortBlade'}) == 'knife')
check('rien d autre', not K.equipped({kind = 'Wea_Machete'}) and not K.equipped({kind = 'Wea_Axe'}) and not K.equipped(nil))

local function knife(marker)
    local slot = {GetSlotTransform = function(_, name) return marker ~= nil and name == 'Impact', v(10, 20, 1 + (marker or 0)) end}
    return {
        GetWorldPosition = function() return v(10, 20, 1) end,
        GetWorldOrientation = function() return ID end,
        FindComponentByName = function(_, name) if name == 'item_slot_attachments' then return slot end end,
    }
end
local wrist = v(10, 20, .95)
local function blade(marker, rig)
    local k = K.new(knife(marker), 2, 'k', function() end, nil, 'knife')
    return k:sample(1, wrist, rig ~= nil, rig), k
end
local function near(a, b) return math.abs(a - b) < 1e-5 end
local b, k = blade(.209)
check('la lame va de la garde au repère du modèle', near(b.base.z, 1.03) and near(b.tip.z, 1.209))
check('elle se dit couteau, et passe par le chemin du katana', b.knife == true and b.katana == true and k.knife == true)
check('couteau de chef : le repère du jeu est 16 cm devant la pointe', near(blade(.400).tip.z, 1.241))
check('sans repère, une lame ordinaire', near(blade(nil).tip.z, 1.205))
check('repère absurde ignoré', near(blade(.06).tip.z, 1.205) and near(blade(.9).tip.z, 1.205))
local sent
blade(.209, function(side, _, _, _, length) sent = {side = side, length = length} return true end)
check('la physique reçoit la vraie longueur', sent and sent.side == 1 and near(sent.length, .179))
local sword = K.new(knife(.209), 2, 'k', function() end)
check('un katana n accepte pas une lame si courte', near(sword:sample(1, wrist, false).tip.z, 1.878286) and not sword.knife)
local spawned = 0
k.visual = {world = {spawnWorldMesh = function() spawned = spawned + 1 return 1 end, moveWorldMesh = function() end, deleteWorldMesh = function() end}}
k:finish(1, 1, function() return true end)
check('la pellicule du katana ne va pas sur un couteau', spawned == 0)

-- 25. Le retournement suit un pivot dans le manche et ne parcourt pas le rail.
do
    local pos, rot, fingers, clears = v(.02,.01,.03), ID, {}, 0
    local api = {
        read=function() return pos,rot end,
        set=function(_,p,q) pos,rot=p,q; return true end,
        grasp=function(side,c,q,opening)
            fingers[#fingers+1]={side=side,c=c,q=q,open=opening}
            return true
        end,
        clear=function() clears=clears+1 end,
        reserve=function() return true end,
    }
    local function hand(side)
        return K.new({},side,'knife',function()end,nil,'knife')
    end
    for _,side in ipairs({1,2}) do
        local k=hand(side)
        local before=clears
        local function press(t,trigger,blocked)
            return k:turn(t,trigger,blocked,api)
        end
        press(0,1); press(.05,0)
        check('25 aucune bascule à l’équipement',not k.turnAt)
        press(.1,.8); press(.17,.48); press(.21,.1)
        check('25 départ au relâchement du clic',k.turnAt and not k.reversed)
        check('25 rotation intermédiaire',press(.38,0) and math.abs(rot.j)>.3 and math.abs(rot.r)>.3)
        check('25 les doigts s’écartent et la main est correcte',fingers[#fingers].open>.8 and fingers[#fingers].side==side-1)
        press(.62,0);press(.67,0)
        check('26 après rotation garde rapprochée de 36 mm',k.reversed and math.abs(rot.j)> .999 and math.abs(pos.z+.014)<.0001)
        check('25 la prise native serre le manche après le geste',fingers[#fingers].open<.001 and clears==before+1 and not k.fingers)
        press(.8,1);press(1.25,1);press(1.26,0)
        check('25 maintien réservé à la frappe forte',k.reversed and not k.turnAt)
        press(1.3,1,true);press(1.38,0)
        check('25 un contact interdit le geste',not k.turnAt)
        press(1.5,1);press(1.56,0);press(2,0);press(2.05,0)
        check('25 le retour se pose exactement sans dérive',not k.reversed and rot.r==1 and pos.z==.03 and clears==before+2)
        press(2.3,1);press(2.37,0);press(2.47,0)
        k:resetTurn(false)
        check('25 changement d’arme au milieu du geste',rot.r==1 and pos.z==.03 and not k.turnAt)
        check('25 aucune pose résiduelle en cas d’interruption',clears==before+3)
    end
    -- 27. Couteau repris en revers : la pose du demi-tour, sans le geste. Un double clic le remet à l'endroit.
    for _,side in ipairs({1,2}) do
        pos,rot=v(.02,.01,.03),ID
        local home={p=v(.02,.01,.03),q=ID}
        local k=hand(side)
        local function press(t,trigger) return k:turn(t,trigger,false,api) end
        press(0,1); press(.05,0); press(.1,.8); press(.17,.48); press(.21,.1); press(.62,0)
        local want={p=pos,q=rot}
        local p,q=K.reversedPose(home,side)
        check('27 pose en revers identique au demi-tour',k.reversed and near(p.x,want.p.x) and near(p.y,want.p.y) and near(p.z,want.p.z)
            and near(math.abs(q.i*want.q.i+q.j*want.q.j+q.k*want.q.k+q.r*want.q.r),1))
        local k2=hand(side)
        k2:setHold({t=-.004,reversed=true})
        check('27 repris en revers',k2.reversed)
        local function press2(t,trigger) return k2:turn(t,trigger,false,api) end
        press2(0,1); press2(.05,0); press2(.1,.8); press2(.17,.48)
        local from=pos
        press2(.21,.1)
        check('28 le demi-tour part de la prise en main',near(pos.x,from.x) and near(pos.z,from.z))
        press2(.62,0)
        check('27 le double clic le remet à l endroit',not k2.reversed and near(math.abs(rot.r),1) and near(pos.z,.03) and near(pos.x,.02))
        press2(.9,0); press2(1,1); press2(1.05,0); press2(1.5,0)
        check('28 et de nouveau en revers',k2.reversed)
        k2:resetTurn(false)
        check('28 un geste annulé rend la prise de départ',k2.reversed and near(pos.z,want.p.z))
    end
    -- 29. Katana en revers : demi-tour autour de la paume, lame du côté du petit doigt, sans commande à la gâchette.
    for _,side in ipairs({1,2}) do
        pos,rot=v(0,0,0),ID
        local sword=K.new({},side,'sword',function() end,nil,'katana')
        check('29 la gâchette ne retourne pas un katana',not sword:turn(0,0,false,api) and not sword:turn(.1,1,false,api) and not sword:turn(.2,0,false,api)
            and not sword.turnAt)
        pos,rot=K.reversedPose({p=v(0,0,0),q=ID},side,true)
        local function at(z)
            local x,y,k,r=rot.i,rot.j,rot.k,rot.r
            return pos.x+2*(x*k+r*y)*z, pos.y+2*(y*k-r*x)*z, pos.z+(1-2*(x*x+y*y))*z
        end
        local _,_,tip=at(.878)
        local _,_,palm=at(-.035)
        local _,_,guard=at(.0254)
        check('29 la pointe sort du côté du petit doigt',tip<-.90)
        check('29 la même place du manche reste dans la paume',near(palm,-.035))
        check('29 la garde ne rentre pas dans la main',guard<-.085)
        check('29 le tranchant garde sa face',near(1-2*(rot.i*rot.i+rot.k*rot.k),1))
    end
    -- Repère du manche en prise normale : X va vers le dos de la main droite (paume en -X, inversé à gauche),
    -- Y vers l'avant (tranchant, doigts), -Y vers l'avant-bras. Du pommeau (-12 cm) à la pointe (20,5 cm).
    local function turned(q,z)
        local x,y,k,r=q.i,q.j,q.k,q.r
        return 2*(x*k+r*y)*z, 2*(y*k-r*x)*z, (1-2*(x*x+y*y))*z
    end
    for _,side in ipairs({1,2}) do
        for _,back in ipairs({false,true}) do
            pos,rot=v(0,0,0),ID
            local k=hand(side)
            local palm=side==2 and 1 or -1
            local function press(t,trigger) return k:turn(t,trigger,false,api) end
            press(0,0); press(.05,1); press(.1,0)
            if back then press(.8,0); press(.85,0); press(.9,1); press(.95,0) end
            local from=back and .95 or .1
            local through,ahead,fist,wide=-1,0,0,0
            for i=0,24 do
                press(from+i*.02,0)
                for j=0,26 do
                    local x,y=turned(rot,-.12+j*.0125)
                    x,y=(x+pos.x)*palm,y+pos.y
                    if x>through then through=x end
                    if j==26 and y>ahead then ahead=y end
                end
                local f=fingers[#fingers]
                if math.abs(f.q.r-1)>1e-6 then fist=fist+1 end
                if f.open>.9 then wide=math.max(wide,-(pos.x)*palm) end
            end
            local name=(side==1 and 'gauche' or 'droite')..(back and ', retour' or ', aller')
            check('25 le couteau ne traverse jamais la paume ('..name..')',through<.004)
            check('25 la lame bascule vers l’avant ('..name..')',ahead>.15)
            check('25 le manche quitte la paume pendant le demi-tour ('..name..')',wide>.025)
            check('25 les doigts gardent l’axe de la main ('..name..')',fist==0)
            check('25 le geste se termine ('..name..')',(k.reversed or false)==(not back) and not k.turnAt)
        end
    end
end

-- 2. Transpercement
local Pen = require('katana_penetration')
local logs = {}
Pen.log = function(m) logs[#logs + 1] = m end
local function logged(text) for _, l in ipairs(logs) do if l:find(text, 1, true) then return true end end return false end

local npc = {pos = v(0, 1.5, 0), IsDead = function(s) return s.dead == true end, IsRagdolling = function() return false end,
    IsAttached = function() return true end, GetWorldPosition = function(s) return s.pos end}
function npc:GetSlotComponent()
    return {GetSlotTransform = function(_, name)
        local z = ({Hips = .92, Chest = 1.25, Head = 1.65})[name]
        if not z then return false end
        return true, {position = v(self.pos.x, self.pos.y, self.pos.z + z), orientation = ID}
    end}
end
local LEN = .179
local function held(tipY, z) return {base = v(0, tipY - LEN, z or 1.2), tip = v(0, tipY, z or 1.2), katana = true, knife = true} end
local skin = 1.5 - .165

check('la pointe dans le torse compte', Pen.findAnatomicalContact(npc, nil, held(skin + .04)) ~= nil)
check('juste devant, non', Pen.findAnatomicalContact(npc, nil, held(skin - .01)) == nil)
check('une taille au couteau touche le corps', (Pen.findCorpseBodyContact(npc, held(skin + .02), held(skin + .04))) ~= nil)
local _, most = Pen.railGeometry(held(skin + .04), v(0, skin, 1.2), v(0, 1, 0))
check('enfoncé jusqu à la garde, pas plus loin que la lame', most > .16 and most < LEN)

local rail, state, hits, held_, nails, killed
local function scene(extra)
    rail, hits, nails, killed, logs, held_ = nil, {}, 0, 0, {}, false
    state = {x = .04, y = 0, z = 0, w = 1}
    npc.dead = false
    local deps = {
        penetrationRail = function(_, _, _, _, dur) rail = {max = dur.x} return true end,
        penetrationState = function() return state end,
        penetrationHit = function(_, _, _, _, heavy, scale) hits[#hits + 1] = {heavy = heavy, scale = scale} return 1 end,
        hapticPulse = function() end,
        impaleLiving = function() return true end,
        lodge = function(_, on) held_ = on return false end,
        killLodged = function() killed = killed + 1 end,
        nail = function() nails = nails + 1 return 1, 0, 0 end,
        supportHand = function() return false end,
        muteKatana = function() end,
    }
    for name, f in pairs(extra or {}) do deps[name] = f end
    return Pen.new(deps)
end
local function stab(pen, entry, now)
    now = now or 10
    entry = entry or {actor = npc, key = 'n', gap = .5}
    local step = .02
    local did
    for i = 0, 4 do
        local tip = skin - .05 + i * step
        local old, cur = held(tip - step), held(tip)
        local t = now + i * .02
        pen:recordMotion(2, cur, cur.base, v(0, 0, 0), t)
        did = pen:scanAndBegin({}, {entry}, 2, 'knife', old, cur, cur.base, v(0, 0, 0), v(0, step, 0), v(0, step, 0), .02, t)
        if did then return t, cur end
    end
end
local function tick(pen, t, depth, cur)
    state.x = depth
    return pen:tick({}, 2, 'knife', nil, t, cur or held(skin + depth))
end

local pen = scene()
local t = stab(pen)
check('l estoc entre', t ~= nil and pen:isActive(2) and logged('blade=knife'))
check('le rail s arrête à la garde du couteau', rail.max > .16 and rail.max < LEN)
check('dégâts d entrée', #hits == 1 and math.abs(hits[1].scale - .35) < 1e-9)
tick(pen, t + .3, .07)
check('à mi-lame, pas encore profond', #hits == 1)
tick(pen, t + .32, .12)
check('profond bien avant les 20 cm du katana', #hits == 2 and math.abs(hits[2].scale - .55) < 1e-9)
state.w = 0
tick(pen, t + .5, .12)
check('le retrait compte aussi', not pen:isActive(2) and #hits == 3 and hits[3].heavy)

-- Laissé dans un corps : planté, jamais cloué au mur, jamais soulevé.
local wall = {point = v(0, skin + .05, 1.2), normal = v(0, -1, 0)}
pen = scene({surface = function() return wall end, supportHand = function() return true end})
local lifted
pen.deps.lean = {tick = function(_, _, s) lifted = s.lift end, stop = function() end}
npc.dead = true
t = stab(pen, {actor = npc, key = 'n', gap = .5, dead = true})
tick(pen, t + .1, .05); tick(pen, t + .2, .06)
local stuck = pen:canLeave(2)
check('un couteau reste planté dès 5 cm', stuck ~= nil and stuck.depth > .05)
check('mais ne cloue personne au décor', stuck.pinned == false and pen:leave({}, 2, stuck, t + .3) and nails == 0)
pen = scene({supportHand = function() return true end})
pen.deps.lean = {tick = function(_, _, s) lifted = s.lift end, stop = function() end}
t = stab(pen)
tick(pen, t + .1, .15)
check('un couteau ne soulève pas un homme', lifted == false)
local fell
pen = scene({react = function(_, how) fell = how return true end})
pen.deps.lean = {tick = function() end, stop = function() end, motion = {[2] = {amount = .2, left = .4, lift = 0, push = v(0, 1, 0)}}}
t = stab(pen)
tick(pen, t + .1, .15)
pen:release({}, 2, 'rip', t + .4)
check('arraché, il fait trébucher sans jeter à terre', fell == 'stagger')

do
    local function low(pen,t)
        local entry={actor=npc,key='n',gap=.5}
        local old,cur=held(skin-.02,1.01),held(skin+.03,1.01)
        return pen:scanAndBegin({}, {entry}, 2, 'knife', old, cur, cur.base, v(0,0,0), v(0,.05,0),v(0,.05,0),.02,t)
    end
    local n=0
    pen=scene({unaware=function()return true end,abdomen=function()
        n=n+1
        return n==3 and 2 or 1
    end})
    for i=1,3 do
        t=21+i*.44
        check('28 estoc abdominal '..i,low(pen,t) and pen.sides[2].abdomen)
        tick(pen,t+.25,.13,held(skin+.13,1.01))
        check('28 aucune frappe générique avant le retrait',#hits==0 and killed==0)
        pen:release({},2,'extracted',t+.28)
        check('28 un seul débit au retrait',n==i and #hits==0 and killed==(i==3 and 1 or 0))
        check('28 le recul ne double pas le coup',not low(pen,t+.34))
    end
    pen=scene({unaware=function()return true end,abdomen=function()n=n+1;return 1 end})
    low(pen,25)
    pen:release({},2,'tracking',25.1)
    check('28 aucun dégât en cas de perte du suivi',#hits==0 and killed==0 and n==3)
    low(pen,26)
    tick(pen,26.2,.11,held(skin+.11,1.01))
    pen:leave({},2,pen:canLeave(2),26.3)
    check('28 lâcher ne conclut pas un retrait',n==3 and #hits==0)
    pen:withdrawLeft({},'extracted',26.8)
    check('28 la reprise ne double pas les dégâts',n==4 and #hits==0 and killed==0)
    pen=scene()
    low(pen,27)
    tick(pen,27.35,.13,held(skin+.13,1.01))
    pen:release({},2,'extracted',27.4)
    check('28 coups abdominaux en combat sans second palier profond',#hits==2 and hits[1].scale==.18 and hits[2].scale==.45 and not hits[2].heavy)
end
-- Par derrière, sur un ennemi qui ne se doute de rien : mortel, comme le coup furtif du port.
pen = scene({unaware = function() return true end})
t = stab(pen)
tick(pen,t+.35,.12)
check('pas de seconde frappe si la plaie furtive est déjà mortelle',#hits==0 and not pen.sides[2].deepTriggered)
check('dans le dos d un ennemi tranquille, la plaie est mortelle et muette', pen.sides[2].mortal and #hits == 0 and held_ == true)
pen:release({}, 2, 'extracted', t + .5)
check('il meurt quand la lame sort', killed == 1)
pen = scene({unaware = function() return true end})
stab(pen, {actor=npc,key='n',gap=.5,down=true})
check('aucune exécution furtive sur une cible KO',not pen.sides[2].mortal)
pen = scene({unaware = function() return true end})
t = stab(pen)
tick(pen,t+.1,.12)
pen:release({},2,'tracking',t+.2)
check('une perte de suivi ne tue pas', killed==0)
pen = scene({unaware = function() return true end})
t = stab(pen)
tick(pen,t+.35,.12)
check('le couteau peut être laissé dans le corps',pen:leave({},2,pen:canLeave(2),t+.4) and killed==0)
pen:withdrawLeft({},'extracted',t+.7)
check('seul le retrait volontaire conclut le coup furtif',killed==1)
pen = scene({unaware = function() return true end})
t = stab(pen)
tick(pen,t+.35,.12)
pen:leave({},2,pen:canLeave(2),t+.4)
pen:withdrawLeft({},'abandoned',t+.7)
check('un abandon de la lame ne termine pas le coup furtif',killed==0)
pen = scene({unaware = function() return true end})
t = stab(pen)
pen:release({},2,'extracted',t+.1)
check('un effleurement ne tue pas', killed==0)
pen = scene({unaware = function() return true end})
stab(pen, {actor = npc, key = 'n', gap = .5, boss = true})
check('pas un boss', not pen.sides[2].mortal)
pen = scene({unaware = function() return false end})
stab(pen)
check('ni un ennemi alerté', not pen.sides[2].mortal and #hits == 1)
pen = scene({unaware = function() error('lecture impossible') end})
stab(pen)
check('une lecture ratée ne tue pas', pen:isActive(2) and not pen.sides[2].mortal)

do
    local reserved,restored,loud,quiet={},0,0,0
    local function silence(player, target, weapon, seconds)
        reserved[#reserved+1]={npc=target,weapon=weapon,seconds=seconds}
    end
    pen=scene({unaware=function() return true end, silence=silence,
        killLodged=function(_,_,_,silent) killed=killed+1; if silent then quiet=quiet+1 end end,
        playSound=function() loud=loud+1 end, bloodFx=function() loud=loud+1 end,
        listen=function(n) if n==npc then restored=restored+1 end end})
    t=stab(pen)
    check('25 alerte bloquée sur le PNJ et le couteau exacts dès entrée',#reserved==1
        and reserved[1].npc==npc and reserved[1].weapon=='knife' and reserved[1].seconds>0)
    tick(pen,t+.35,.12)
    check('25 maintien renouvelle le blocage',#reserved>=2)
    pen:release({},2,'extracted',t+.5)
    check('25 fin brève pour les contacts en retard',reserved[#reserved].seconds<=.20 and killed==1)
    check('25 la détection redevient normale à la sortie',restored==1)
    check('25 aucune détonation ni gerbe de finisher au retrait discret',loud==0 and quiet==1)
    pen=scene({unaware=function()return true end,silence=silence,
        listen=function(n) if n==npc then restored=restored+1 end end})
    t=stab(pen)
    pen:release({},2,'tracking',t+.03)
    check('25 le suivi perdu rend ses sens à la cible sans la tuer',restored==2 and killed==0)
    reserved={}
    pen=scene({unaware=function() return false end, silence=silence})
    t=stab(pen)
    tick(pen,t+.35,.12)
    pen:release({},2,'extracted',t+.5)
    check('25 les coups normaux restent audibles',#reserved==0 and #hits==3)
end

-- 3. Tenu au grip, il tombe comme un petit objet, sauf pendant un lancer.
local Drop = require('katana_drop')
Drop.log = Pen.log
local rot = Drop.rot
local function ray(a, b2)
    if a.z <= 0 or b2.z > 0 then return nil end
    local s = a.z / (a.z - b2.z)
    return {point = v(a.x + (b2.x - a.x) * s, a.y + (b2.y - a.y) * s, 0), normal = v(0, 0, 1)}
end
local now, world, d = 0, nil, nil
local function hand(q) world, now, d = {p = v(0, .4, 1.1), q = q or ID}, 50, nil end
local function dropper()
    return Drop.new({pose = function() return world.p, world.q end, getLocal = function() return v(0, 0, 0), ID end, setLocal = function() end,
        detach = function() return true end, attach = function() return true end,
        place = function(_, p, q) world = {p = p, q = q} return true end, ray = ray, haptic = function() end})
end
local throwing = false
local function keep(seconds, grip)
    for _ = 1, math.max(1, math.floor(seconds * 45 + .5)) do
        now = now + 1 / 45
        if d:watch(now, 2, 'w', {id = 'w', grip = grip, shape = Drop.KNIFE, throwing = function() return throwing end}) then return true end
    end
    return false
end
hand(); d = dropper()
keep(.35,1)
d:stopSpin()
check('25 la main ouverte à la fin de la rotation lâche un couteau sans vitesse parasite',#d.trail==0 and keep(.10,0))
hand(); d = dropper()
check('grip tenu il reste, lâché il tombe', not keep(1, 1) and keep(1 / 45, 0))
local worst, slow = 0, 0
for i = 0, 23 do
    local a, s = i * .27, math.sin(i * .135)
    hand({i = math.sin(i * 1.7) * s, j = math.cos(i * 1.7) * s, k = 0, r = math.cos(i * .135)}); d = dropper()
    assert(not keep(.3, 1) and keep(.1, 0) and d:let(now, 2, 'w'))
    local from = now
    while d:state() == 'fly' and now - from < 6 do
        now = now + 1 / 45
        d:update(now, nil, v(0, 0, 0))
        worst = math.min(worst, world.p.z + rot(world.q, Drop.KNIFE.TIP).z, world.p.z + rot(world.q, Drop.KNIFE.POMMEL).z)
    end
    slow = math.max(slow, now - from)
    local tip, pommel = world.p.z + rot(world.q, Drop.KNIFE.TIP).z, world.p.z + rot(world.q, Drop.KNIFE.POMMEL).z
    check('posé, orientation ' .. i .. ' ' .. a, d:state() == 'rest' and tip < .06 and pommel < .06)
end
check('jamais enfoncé dans le sol', worst > -.04)
check('posé en moins de 4 s', slow < 4)
hand(); d = dropper()
check('lancé, le grip s ouvre : il part, il ne tombe pas', (function()
    local kept = not keep(.5, 1)
    throwing = true
    kept = kept and not keep(.1, .3) and not keep(.2, 0)
    throwing = false
    return kept and not keep(2, 0)
end)())
check('resserrer le reprend en compte', not keep(.1, 1) and keep(.1, 0))

hand(); d = dropper()
check('grip en cours d ouverture',not keep(.1,1) and not keep(.02,.31))
throwing=true
check('visée après ouverture partielle, aucun lâcher',not keep(.1,0))
throwing=false
check('la visée terminée ne provoque pas de chute',not keep(.1,0))
print(('Knife: %d checks passed'):format(count))
