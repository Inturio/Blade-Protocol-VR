package.path=assert(arg[1])..'/?.lua;'..package.path
local R=require('finisher_resistance')
local n=0
local function check(msg,result) assert(result,msg); n=n+1 end
local function v(x,y,z) return {x=x,y=y,z=z,w=1} end
local wrist, point, id = v(0,0,1),v(0,.5,1),{i=0,j=0,k=0,r=1}
local slot = {Position=point,Orientation=id}
CName={new=tostring}
local npc={GetSlotComponent=function() return {GetSlotTransform=function() return true,slot end} end}
local function pin(name,hard)
    return R.begin(npc,{point=point,slot=name,hard=hard},wrist,v(0,1,0))
end
local chest,head,belly,armor=pin('Chest'),pin('Head'),pin('Hips'),pin('Chest',true)
check('profils de contact distincts',head.force>chest.force and chest.force>belly.force and armor.force>chest.force)
check('entrée sans saut',R.step(chest,wrist,.01) and not chest.anchor and chest.depth==0)
check('entrée sans ancrage du poignet',R.step(chest,v(0,.05,1),.05) and not chest.anchor and chest.depth>0)
do
    local s=pin('Chest')
    s.direct=true
    check('no overlap with entry',R.step(s,v(0,.028,1),.020) and not R.friction(s,.02))
    R.step(s,v(0,.065,1),.044)
    local a,ms,profile=R.friction(s,.044)
    check('pressure follows a short thrust before passage',a and a<.55 and ms==18 and profile==16 and not s.deep)
    check('no timer-only vibration',R.step(s,v(0,.065,1),.071) and not R.friction(s,.04))
    check('breakthrough at depth on direct path',R.step(s,v(0,.125,1),.08) and s.crossed and not R.friction(s,.09))
    R.step(s,v(0,.081,1),.16)
    local b,d,kind=R.friction(s,.080)
    check('withdrawal has separate timing',b and b>a and d==26 and kind==15)
    s.direct=false
    check('event fallback avoids overlapping effects',not R.friction(s,.08))
end
local quick=R.begin(npc,{point=point,slot='Chest'},wrist,v(0,1,0),v(0,.61,1))
check('estoc rapide, profondeur initiale conservée et frein borné',quick.depth>.08 and quick.depth<=.11 and not quick.anchor)
check('un poignet arrêté après le contact conserve la seconde impulsion',R.step(quick,wrist,.125) and quick.crossed)
check('une seule impulsion de passage',R.step(quick,wrist,.17) and not quick.crossed)
check('aucun passage si la lame ressort déjà',R.step(belly,v(0,-.08,1),.16) and not belly.crossed)
local stopped=pin('Chest')
check('le temps seul ne fait pas traverser',
    R.step(stopped,wrist,.14) and not stopped.crossed and stopped.depth==0 and not stopped.anchor)
check('aucun bourdonnement au repos',R.step(stopped,wrist,.25) and not stopped.sliding)
check('déplacement en retrait identifié',R.step(stopped,v(0,-.01,1),.29) and stopped.sliding and stopped.retracting)
local fast=pin('Chest')
check('l’impulsion d’entrée dispose de sa fenêtre complète',R.step(fast,v(0,.12,1),.04) and not fast.crossed)
check('le passage est distinct',R.step(fast,v(0,.15,1),.12) and fast.crossed)
check('le passage ne se répète pas',R.step(fast,v(0,.15,1),.19) and not fast.crossed)
local visible=pin('Chest')
local blade={base=v(0,-.05,1),tip=v(0,.512,1)}
check('la manette avance mais la pointe rendue reste au bord',
    R.step(visible,v(0,.11,1),.12,blade) and not visible.crossed and visible.depth<.013)
blade.tip=v(0,.6,1)
check('le passage suit la pointe rendue',R.step(visible,v(0,.12,1),.15,blade)
    and visible.crossed and math.abs(visible.depth-.1)<.001)
blade.base,blade.tip=v(-.25,.04,1),v(.05,.592,1)
check('rotation autour de la plaie sans libération latérale du poignet',
    R.step(visible,v(-.25,.04,1),.18,blade))
blade.base,blade.tip=v(.29,.04,1),v(.29,.595,1)
check('la lame entière quitte la zone de contact',not R.step(visible,v(.04,.04,1),.21,blade))
local function segment(depth,x)
    return {base=v(x,.5+depth-.5715,1),tip=v(x,.5+depth,1)}
end
do
    -- Relecture du cas 15447, 6,6 cm d'entrée, puis 19,6 cm d'écart à 78 ms.
    local held=R.begin(npc,{point=point,slot='Chest'},wrist,v(0,1,0),v(0,.566,1))
    held.part={}
    local function probe(part,b)
        assert(part==held.part and b.base.x==.196)
        return {x=0,y=.78,z=.08,w=1}
    end
    check('la même hitbox confirme le contact malgré la déviation du coude',
        R.step(held,v(0,.12,1),.078,segment(.185,.196),probe) and held.overlaps==1
        and not held.crossed and held.depth>.16)
    check('le passage attend la seconde impulsion',
        R.step(held,v(0,.135,1),.11,segment(.19,.196),probe) and held.crossed)
    check('une vraie sortie est immédiate',not R.step(held,v(0,.15,1),.12,segment(.19,.196),
        function() return {w=0} end))
    local short=R.begin(npc,{point=point,slot='Chest'},wrist,v(0,1,0),v(0,.566,1))
    short.part=held.part
    check('le retrait reste libre même sur une hitbox voisine',
        not R.step(short,v(0,-.04,1),.078,segment(.185,.196),probe))
    local queue={}
    R.queueExit(queue,1,short,.078,0)
    local fired,passage=R.takeExit(queue,1,.11,true)
    check('la traversée brève déjà profonde garde son motif',fired and passage and not R.takeExit(queue,1,.12,true))
    local released,second=R.takeExit(queue,1,.23,true)
    check('sortie après le passage bref',released and not second and not R.takeExit(queue,1,.25,true))
    R.queueExit(queue,1,{peak=.20,exited=true,deep=true},.26,.21)
    local deepExit,repeatPass=R.takeExit(queue,1,.33,true)
    check('un glissement récent ne supprime pas le retrait',deepExit and not repeatPass)
    local missed=pin('Chest')
    missed.part=held.part
    check('un segment rasant ne retient pas le poignet',not R.step(missed,v(0,.12,1),.078,segment(.185,.196),
        function() return {w=1,y=.55,z=.003} end))
end
for _,depth in ipairs({.21,.22,.24,.35}) do
    local hold=pin('Chest')
    check('segment aligné à '..depth,R.step(hold,v(0,.15,1),.12,segment(depth,0)) and hold.crossed and hold.gap<.001)
end
local settling=pin('Chest')
check('recul du rendu à l’entrée',R.step(settling,wrist,.04,segment(-.07,0)))
check('rattrapage du rendu',R.step(settling,v(0,.11,1),.12,segment(.08,0)) and settling.crossed)
check('sortie latérale même pendant le frein',not R.step(pin('Chest'),wrist,.02,segment(.24,.17)))
check('retrait volontaire même pendant le frein',not R.step(pin('Chest'),v(0,-.04,1),.02,segment(-.06,0)))
check('pas de maintien artificiel',not R.step(pin('Chest'),wrist,.11,segment(-.06,0)))
local owner={}
local short={peak=.07,exited=true}
R.queueExit(owner,2,short,.04,0)
check('le signal de retrait attend la fin du motif',not R.takeExit(owner,2,.07,true))
check('retour bref réservé à la bonne manette',not R.takeExit(owner,1,.11,true) and R.takeExit(owner,2,.11,true))
check('un seul signal différé',not R.takeExit(owner,2,.13,true))
R.queueExit(owner,1,short,.04,0)
check('aucun signal périmé',not R.takeExit(owner,1,.2,true))
R.queueExit(owner,1,short,.04,0)
check('annulation si suivi perdu ou autre impact',not R.takeExit(owner,1,.06,false) and not R.takeExit(owner,1,.11,true))
R.queueExit(owner,1,{peak=.02,exited=true},.04,0)
check('pas de deuxième signal sur un effleurement',not R.takeExit(owner,1,.11,true))
local lost=pin('Chest')
check('un vrai retrait du segment signale la sortie',not R.step(lost,v(0,-.05,1),.25,
    {base=v(0,-.13,1),tip=v(0,.43,1)}) and lost.exited)

local edge=R.begin(npc,{point=v(0,1.3,1),slot='Chest',near=false},wrist,v(0,1,0))
check('un contact confirmé hors de la zone de projection conserve le frein',
    edge and R.step(edge,v(0,.08,1),.04) and edge.depth>.07)
local first=chest.amplitude
check('progression de la vibration avec le geste',R.step(chest,v(0,.15,1),.1) and chest.amplitude>first)
check('résistance plus forte sur protection',R.step(armor,v(0,.15,1),.1) and armor.amplitude>chest.amplitude)
slot.Position=v(.06,.5,1)
check('la cible se déplace sans emmener le poignet',R.step(chest,v(0,.15,1),.12) and math.abs(chest.point.x-.06)<.0001 and not chest.anchor)
check('retrait volontaire après entrée profonde',chest.pull>.15 and chest.pull<.25)
check('retrait avec résistance',R.step(chest,v(0,-.045,1),.19) and chest.depth==0 and not chest.anchor)
slot.Position=v(0,2,1)
check('arrêt en cas de saut du PNJ',not R.step(chest,wrist,.20))
slot.Position=point
check('arrêt si le poignet perd le suivi',not R.step(head,nil,.05))
check('aucun verrouillage à grande distance',not R.step(belly,v(1,0,1),.04))
slot.Orientation={i=0,j=0,k=math.sqrt(.5),r=math.sqrt(.5)}
check('rotation locale du point de contact',R.step(head,wrist,.1) and head.point.y==point.y)
slot=nil
check('arrêt sur perte du repère',not R.step(head,wrist,.14))
print('Mantis resistance: '..n..' checks passed')
