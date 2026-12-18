-- Hors jeu. Repère centré sur un segment de vêtement vertical.
package.path=assert(arg[1])..'/?.lua;'..package.path
local Wipe=require('blade_wipe')
local Blood=require('blade_blood')
local K=require('katana')
local count=0
local function check(name,yes) assert(yes,name); count=count+1 end
local function v(x,y,z,w) return {x=x,y=y,z=z,w=w or 1} end
local function quat(i,j,k,r) return {i=i,j=j,k=k,r=r} end
Vector4={new=v}
Quaternion={new=quat}
CName={new=function(v) return v end}
local function same(x) return x end
local bones={[17]=v(0,0,-.15),[20]=v(0,0,.15)}
local wipe=Wipe.new(function(i) return bones[i] end,same,same)
local pulses=0
local b=Blood.new({wipe=wipe,hapticPulse=function() pulses=pulses+1 end})
local function frame(side,y,n,x,t,z)
    local blade={katana=true,knife=true,flat=n,base=v(x,y,z or 0),tip=v(x,y+.16,z or 0)}
    b:update({dt=.02,now=t,katanaSide=side,deployed={[side]=true},blades={[side]=blade}})
end
local negative,positive,edge=v(-1,0,0),v(1,0,0),v(0,1,0)
local function pull(side,n,x,t)
    for i=0,6 do frame(side,-.025-.015*i,n,x,t+i*.02) end
end
b:addBlood(2,.7,0)
pull(2,positive,.13,1)
check('un geste dans le vide conserve les deux faces',b:faces(2)==3)
pull(2,edge,.065,1.3)
check('un contact par le fil ne nettoie pas',b:faces(2)==3)
frame(2,-.04,positive,.065,1.7)
frame(2,-.04,positive,.065,1.8)
check('une pose sans traction ne nettoie pas',b:faces(2)==3)
pull(2,positive,.065,2.1)
check('manche opposée, un seul côté',b:faces(2)==2 and b:level(2)==.7 and pulses==1)
pull(2,negative,.065,2.24)
check('tourner sans décoller ne nettoie pas l’autre face',b:faces(2)==2)
frame(2,-.04,positive,.2,2.6)
pull(2,positive,.065,2.8)
check('deux passages sur la même face',b:faces(2)==2 and pulses==1)
local saved={b:level(2),b:faces(2)}
b:resetSide(2)
b:setLevel(1,saved[1],3,saved[2])
check('transfert et reprise conservent le côté propre',b:faces(1)==2)
pull(1,negative,.065,3.8)
check('bras porteur ignoré',b:faces(1)==2)
bones={[6]=v(0,0,-.2),[9]=v(0,0,.2)}
pull(1,negative,.096,4.2)
check('retourner et essuyer sur la cuisse droite',b:faces(1)==0 and b:level(1)==0 and pulses==2)
b:addBlood(1,.5,5)
b:evaporate(1,.65,true)
check('la chauffe sèche sans effacer',b:faces(1)==3 and b:level(1)==.5 and b:level(1,true)==0)
bones={[5]=v(0,0,-.2),[8]=v(0,0,.2)}
pull(1,negative,.096,5.6)
check('cuisse gauche',b:faces(1)==1 and pulses==3)
b:addBlood(1,.1,6)
check('nouvelle blessure, deux faces',b:faces(1)==3)
for i=1,1300 do frame(1,-.03,positive,.30,6+i*.1) end
check('le temps ne lave pas le couteau',b:level(1)==.6)
local function flick(wrist,delta,t)
    local blade={katana=true,base=v(0,0,0),tip=v(0,0,.7)}
    b:update({dt=.02,now=t,katanaSide=1,deployed={true},blades={blade},prevBlades={blade},
        rawHands={v(wrist,0,0)},prevRawHands={v(wrist-delta,0,0)}})
end
flick(.04,.04,140);flick(.095,.055,140.02);flick(.13,.035,140.04);flick(.13,0,140.06)
check('chiburi plus accessible avec freinage',b:level(1)==0)
b:addBlood(1,.4,141)
flick(.05,.05,141.1);flick(.105,.055,141.12);flick(.13,.025,141.14);flick(.13,0,141.16)
check('aucun nettoyage à la frappe',b:level(1)==.4)
local layer={chunkMask=0,SetLocalTransform=function() end}
local entity={FindComponentByName=function() return layer end}
local weapon={FindComponentByName=function(_,name) if name=='Grip' then return {} end end}
local owner
local visual={api={VRSpawnedEntity=function() return entity end},
    world={spawnWorldMesh=function(_,path) assert(path=='pco_vr\\katana\\knife_combat.ent'); return 3 end,deleteWorldMesh=function() end},
    attach=function(_,p) owner=p;return true end,detach=function() end}
local k=K.new(weapon,2,42,function() end,visual,'knife')
local p,q=v(0,0,1),quat(0,0,0,1)
k:carry(0,p,q)
k:finish(.82,0,function() return true end,nil,3)
k:carry(.1,p,q)
check('six sections, deux faces fortes',owner and layer.chunkMask==36)
k.now=.3; k:finish(.82,0,function() return true end,nil,1)
check('uniquement le plat gauche',layer.chunkMask==4)
k.now=.5; k:finish(.82,0,function() return true end,nil,2)
check('uniquement le plat droit',layer.chunkMask==32)
k.now=.7; k:finish(0,0,function() return true end,nil,0)
check('le dernier passage éteint le mesh',layer.chunkMask==0 and not k.surface)
k:carry(.8,p,q)
check('la lame reste propre au lâcher',not k.surface and not k.paint)
print('Blade wipe: '..count..' checks passed')
