-- Tests hors jeu du repère de la lame, du contact avec le monde et du rangement.
local K=dofile(assert(arg[1])..'/katana.lua')
local n=0
local function check(label,test) assert(test,label); n=n+1 end
local function near(a,b) return math.abs(a-b)<.00001 end
local function v(x,y,z,w) return {x=x,y=y,z=z,w=w or 1} end
local function q(i,j,k,r) return {i=i,j=j,k=k,r=r} end
CName={new=function(value) return value end}
Quaternion={new=q}
Vector4={new=v}
WorldTransform={GetWorldPosition=function(p) return p end}
WorldPosition={ToVector4=function(p) return p end}
gamedataItemType={Wea_Katana='Wea_Katana'}
WeaponObject={IsOfType=function(item,kind) return item.kind==kind end}
check('iconic katana',K.equipped({kind='Wea_Katana',name='Saburo'}))
check('no sword or machete',not K.equipped({kind='Wea_Sword'})
    and not K.equipped({kind='Wea_Machete'}) and not K.equipped(nil))

local grip,received={},{}
local neutral=v(.001,.002,.003)
function grip:GetLocalPosition() return neutral end
function grip:GetLocalOrientation() return q(0,0,0,1) end
function grip:IsA(type) return type=='entAnimatedComponent' end
function grip:SetLocalTransform(p,r) received={p=p,r=r} end
local z=.75
local present=true
local slot={GetSlotTransform=function(_,name) return name=='Impact',v(10,20,1+z) end}
local w={
    GetWorldPosition=function() return v(10,20,1) end,
    GetWorldOrientation=function() return q(0,0,0,1) end,
    FindComponentByName=function(_,name)
        if name=='Grip' and present then return grip end
        if name=='item_slots_attachments' then return slot end
    end
}
local wrist=v(10,20,.89)
for side=1,2 do
    local k=K.new(w,side,41,function() end)
    local target,rotation
    local function rig(hand,at,anchor,r,length)
        check('dominant hand and real wrist',hand==side-1 and at==wrist)
        check('length from common model',length>.85 and length<.86)
        local sign=side==1 and 1 or -1
        local axis={x=sign*(1-2*(r.y*r.y+r.z*r.z)),y=sign*2*(r.x*r.y+r.w*r.z),z=sign*2*(r.x*r.z-r.y*r.w)}
        local front=length*.408/.643
        check('physics tip in weapon coordinates',near(anchor.z+front*axis.z,1.878286)
            and near(anchor.y+front*axis.y,20-.0382) and near(anchor.x+front*axis.x,10))
        target,rotation=anchor,r
        return true
    end
    local function pose() return {v(target.x,target.y,target.z-.085),rotation} end
    local blade=k:sample(1,wrist,true,rig,pose)
    check('first frame ignores stale pose and uses slot',k.tip and not blade.blocked and near(blade.base.z,1.025))
    blade=k:sample(1.02,wrist,true,rig,pose)
    check('wall pressure never separates the hilt from the wrist',not blade.blocked
        and near(blade.tip.z,1.878286) and received.p==nil)
    blade=k:sample(1.04,wrist,true,rig,function() return {v(15,21,4),rotation} end)
    check('stale solver pose cannot move the hilt',not blade.blocked and received.p==nil)
    k:sample(1.06,wrist,true,rig,pose)
    check('tracking loss releases pose',not k:sample(1.08,v(10,20,1,0),true,rig,pose) and not k.sim and received.p==nil)
    k:sample(1.1,wrist,true,rig,pose)
    k:sample(1.12,wrist,true,rig,pose)
    k:clear(nil)
    check('unequip restores original grip',not k.moved and received.p==nil)
end

z=5
present=false
local k=K.new(w,2,43,function() end)
local first=k:sample(0,wrist,false)
check('out of range slot uses standard fallback',near(first.tip.z,1.878286) and not k.tip)
z=.96
present=true
local later=k:sample(.24,wrist,false)
check('late component and non-standard length',k.tip and near(later.tip.z,1.96))
check('detached world origin refused',not k:sample(.26,v(0,0,1),true))
check('missing REDscript gate refuses special attack',not k:mute({},.20))
local overlay={chunkMask=0}
w.FindComponentByName=function(_,name) if name=='pco_katana_finish' then return overlay end end
local function refresh(part) return part==overlay end
k.now=1
k:finish(.5,.5,refresh)
check('stain and temperature can be displayed at once',overlay.chunkMask==2+64)
k.now=1.1
k:finish(0,.5,refresh)
check('chiburi keeps the hot edge',overlay.chunkMask==64)
k:clear(nil)
check('clean on holster',overlay.chunkMask==0)
local seen={}
local fresh=K.new(w,2,44,function(msg) seen[#seen+1]=msg end)
local find=w.FindComponentByName
w.FindComponentByName=function() end
fresh.now=2
fresh:finish(.6,.5,refresh)
check('missing attachment logged precisely',seen[1]:find('reason=component',1,true)~=nil)
w.FindComponentByName=find
fresh.now=2.6
local loaded=0
fresh:finish(.6,.5,refresh,function(part,look)
    loaded=loaded+1
    return part==overlay
end)
check('late renderer loaded on the first visible mask',loaded==1 and fresh.mask==66)
overlay.chunkMask=0
fresh.now=3.2
fresh:finish(.6,.5,refresh)
check('reapply a lost renderer mask after an equipment appearance change',overlay.chunkMask==66)
fresh:clear(nil)
check('late renderer cleared on holster',overlay.chunkMask==0)
do
    local spawned,attached,deleted,detached=0,0,0,0
    local waiting=true
    local entity={FindComponentByName=function(_,name) if name=='pco_mantis_visual' then return overlay end end}
    local world={
        spawnWorldMesh=function(_,path,p,rot)
            assert(path=='pco_vr\\katana\\surface.ent' and p.x==10 and rot.w==1)
            spawned=spawned+1;return spawned
        end,
        moveWorldMesh=function() error('late world writes cause visible drift') end,
        deleteWorldMesh=function(_,id) assert(id==spawned);deleted=deleted+1 end
    }
    local chosen,offset,angle
    w.FindComponentByName=function(_,name) if name=='Grip' then return grip end end
    function overlay:SetLocalTransform(p,q) offset,angle=p,q end
    local visual={world=world,api={VRSpawnedEntity=function(id)
        assert(id==spawned)
        if not waiting then return entity end
    end},attach=function(ent,parent,key)
        assert(ent==entity and (parent==grip or parent==slot))
        attached=attached+1;chosen=key;return true
    end,detach=function(ent) assert(ent==entity);detached=detached+1 end}
    local edge=K.new(w,2,45,function() end,visual)
    local function step(now,stain,temp)
        edge.now=now;edge:sample(now,wrist,false);edge:finish(stain,temp,refresh)
    end
    step(0,1,0);step(.01,1,0)
    check('a pending surface is unique',spawned==1 and not edge.mask)
    edge:clear()
    check('holster during asynchronous load',deleted==1)
    step(.12,1,1)
    waiting=false
    step(.14,1,1);step(.15,1,1)
    check('one attachment to animated grip for all frames',spawned==2 and attached==1 and chosen=='None'
        and offset.x==0 and offset.y==0 and offset.z==0 and angle.r==1 and overlay.chunkMask==1028)
    step(.3,0,.5)
    check('cleaning preserves thermal emission',overlay.chunkMask==64)
    step(.4,0,0)
    check('cold clean surface detached and removed',deleted==2 and detached==1)
    step(.5,.4,0)
    edge:sample(.51,nil,false)
    check('a lost frame keeps the mesh',deleted==2 and edge.surface~=nil)
    edge:clear()
    check('tracking loss removes pending mesh',deleted==3 and not edge.surface)
    w.FindComponentByName=function(_,name) if name=='pco_katana_root' then return overlay end end
    step(.7,.4,0)
    check('grip component preferred over spawn',spawned==3 and overlay.chunkMask==2)
    edge:clear()
    edge.visual.ready=function() return false end
    step(1,.4,0)
    step(1.51,.4,.5)
    check('detached proxy muted before switching even while heating',spawned==4 and overlay.chunkMask==0)
    edge:clear()
    slot.GetSlotTransform=function()
        local tr=v(10,20,1.75)
        tr.Orientation=q(0,math.sqrt(.5),0,math.sqrt(.5))
        return true,tr
    end
    w.FindComponentByName=function(_,name) if name=='item_slot_attachments' then return slot end end
    step(2,.3,.2);step(2.03,.3,.2)
    check('slot fallback compensates offset and rotation',chosen=='Impact' and near(offset.x,.75)
        and near(offset.z,0) and near(angle.j,-math.sqrt(.5)))
    edge:clear()
    check('slot fallback detached',detached==2)
    visual.attach=function() return false end
    step(3,.8,.2);step(3.1,.8,.2);step(3.7,.8,.2)
    check('never display a detached layer',not edge.surface and not edge.mask and deleted==6)
end
do
    -- Vérification de pose en direct : si Grip puis Impact dérivent, repli automatique en suivi monde.
    local spawned,attached,detached,moved=0,0,0,0
    local entPos=v(10,20,1)
    local entOri=q(0,0,0,1)
    local entity={
        FindComponentByName=function(_,name) if name=='pco_mantis_visual' then return overlay end end,
        GetWorldPosition=function() return entPos end,
        GetWorldOrientation=function() return entOri end,
    }
    local world={
        spawnWorldMesh=function(_,path) assert(path=='pco_vr\\katana\\surface.ent'); spawned=spawned+1; return spawned end,
        moveWorldMesh=function(_,id,ent,p) assert(id==spawned and ent==entity); moved=moved+1; entPos=p; return entity end,
        deleteWorldMesh=function() end,
    }
    local parentLog={}
    local visual={world=world,api={VRSpawnedEntity=function() return entity end},
        attach=function(_,parent,key) attached=attached+1; parentLog[#parentLog+1]=key; return true end,
        detach=function() detached=detached+1 end}
    w.FindComponentByName=function(_,name)
        if name=='Grip' then return grip end
        if name=='item_slot_attachments' then return slot end
    end
    local drift=K.new(w,2,46,function() end,visual)
    local function step(now,stain,temp)
        drift.now=now; drift:sample(now,wrist,false); drift:finish(stain,temp,refresh)
    end
    step(0,.5,.10); step(.02,.5,.10)
    check('low heat starts smoothly at stage 1 and prefers Impact slot',overlay.chunkMask==2+8 and drift.binding=='Impact')
    -- Simuler une dérive de 25 cm (entité restée ailleurs) après la fenêtre d'ancrage.
    entPos=v(10.25,20,1)
    for j=1,4 do step(.26+j*.02,.5,.10) end
    check('Impact drift switches automatically to Grip fallback',drift.binding=='Grip' and detached==1)
    -- Si Grip dérive aussi, bascule définitive en suivi monde sans perdre le maillage.
    for j=1,4 do step(.60+j*.02,.5,.10) end
    check('Grip drift falls back to per-frame world tracking',drift.binding=='world' and drift.useWorld and moved>=1)
    local beforeMoves=moved
    step(.80,.5,.10)
    check('world fallback updates mesh every frame',moved==beforeMoves+1 and near(entPos.x,10))
    -- 17a : chiburi. La couche devient invisible même si le jeu tarde à supprimer sa surface.
    check('blood layer visible before chiburi',overlay.chunkMask==2+8)
    step(.90,0,0)
    check('chiburi hides the layer before deleting it',overlay.chunkMask==0 and not drift.surface)
    local cleans,sets=0,0
    local wearer={PCOMantisCleanBladeBlood=function() cleans=cleans+1; return true end,
        PCOMantisSetBladeBlood=function() sets=sets+1; return true end}
    drift.now=2; drift:stain(wearer,.5)
    drift.now=2.1; drift:stain(wearer,0)
    drift.now=2.2; drift:stain(wearer,0)
    check('one clean at chiburi',sets==1 and cleans==1)
    drift.now=2.5; drift:stain(wearer,0)
    drift.now=3; drift:stain(wearer,0)
    check('a single late clean catches a delayed game effect',cleans==2)
end
do
    -- 28 : tenu par la lame, la paume est loin de la garde. C'est au point tenu que le suivi se juge.
    w.FindComponentByName=function() end
    local far=v(10,20,1.70)
    local held=K.new(w,2,47,function() end)
    check('a hand far from the weapon is lost',not held:sample(0,far,false))
    held:setHold({t=.70,blade=true,reversed=false})
    local used=0
    check('held by the blade, the weapon is tracked',held:sample(.1,far,true,function() used=used+1 return true end)~=nil)
    check('and the solver leaves the wrist alone',used==0 and not held.reversed)
    held:setHold({t=-.035,reversed=true})
    check('a reversed hold is known',held.reversed==true and not held:sample(.2,far,false))
    held:setHold(nil)
    check('back to the usual hold',not held.reversed and held:sample(.3,wrist,false)~=nil)
end
do
    -- 28 : la couche de chaleur et de sang colle à la lame.
    local entPos,entOri,attached,moved,seat=v(10,20,1),q(0,0,0,1),0,0,nil
    local at=v(10,20,1)
    local lines={}
    local spin=q(0,0,0,1)
    local sword={GetWorldPosition=function() return at end,GetWorldOrientation=function() return spin end,
        FindComponentByName=function(_,name) return name=='Grip' and grip or nil end}
    local layer={chunkMask=0}
    function layer:SetLocalTransform(p,r) seat={p=p,r=r}; entPos=v(at.x+p.x,at.y+p.y,at.z+p.z) end
    local entity={FindComponentByName=function(_,name) if name=='pco_mantis_visual' then return layer end end,
        GetWorldPosition=function() return entPos end,GetWorldOrientation=function() return entOri end}
    local visual={attach=function() attached=attached+1 return true end,detach=function() end,api={VRSpawnedEntity=function() return entity end},
        world={spawnWorldMesh=function() return 1 end,deleteWorldMesh=function() end,
            moveWorldMesh=function(_,_,_,p) moved=moved+1; entPos=v(p.x,p.y,p.z) return entity end}}
    local edge=K.new(sword,2,48,function(line) lines[#lines+1]=line end,visual)
    local now=0
    local function step(n) for _=1,n or 1 do now=now+.02; edge.now=now; edge:sample(now,v(at.x,at.y,at.z-.05),false); edge:finish(.5,0,function() return true end) end end
    step(30)
    check('attached to the weapon',edge.binding=='Grip' and moved==0)
    -- Main immobile, rotation rapide du katana. La lecture de la couche arrive une image après celle de l'arme.
    for i=1,10 do
        entOri=spin
        spin=q(math.sin(.32*i),0,0,math.cos(.32*i))
        step(1)
    end
    entOri=spin
    step(2)
    check('rotating about a stationary grip does not detach the heat layer',edge.binding=='Grip' and moved==0)
    spin=q(0,0,0,1);entOri=spin
    step(2)
    entPos=v(0,0,0)
    step(4)
    entPos=at
    step(1)
    check('a transient origin while streaming is not a permanent drift',edge.binding=='Grip' and moved==0)
    -- L'attache a été mesurée main en mouvement : 2 cm d'écart, repris dès que la main est calme.
    entPos=v(at.x+.02,at.y,at.z)
    step(12)
    check('a small offset is corrected',math.abs(entPos.x-at.x)<.001 and edge.binding=='Grip' and attached==1)
    -- Remise en main : la lame glisse vers la paume, rien n'est jugé pendant ce temps.
    entPos=v(at.x+.15,at.y,at.z)
    for _=1,12 do now=now+.02; edge:carry(now,at,q(0,0,0,1),true) end
    check('nothing is judged while the weapon is moving to the hand',edge.binding=='Grip' and attached==1 and moved==0)
    entPos=v(at.x,at.y,at.z)
    -- Vraie dérive : suivi monde, puis nouvel essai d'attache au lieu d'y rester pour toujours.
    layer.SetLocalTransform=function(_,p,r) seat={p=p,r=r} end
    entPos=v(at.x+.25,at.y,at.z)
    step(6)
    check('a real drift falls back to world tracking',edge.binding=='world' and moved>0)
    layer.SetLocalTransform=function(_,p,r) seat={p=p,r=r}; entPos=v(at.x+p.x,at.y+p.y,at.z+p.z) end
    step(60)
    check('then it goes back on the weapon',edge.binding=='Grip' and not edge.useWorld)
    local tries=attached
    layer.SetLocalTransform=function() entPos=v(at.x+.25,at.y,at.z) end
    entPos=v(at.x+.25,at.y,at.z)
    step(600)
    check('without trying forever',edge.binding=='world' and attached-tries<=4)
    layer.SetLocalTransform=function(_,p,r) entPos=v(at.x+p.x,at.y+p.y,at.z+p.z) end
    edge:finish(0,0,function() return true end)
    step(3)
    check('fresh effect forgets the previous entity failed to attach',edge.binding=='Grip' and not edge.useWorld)
    edge:rebind(); step(3)
    check('taken back in hand, it is attached again',edge.binding=='Grip')
end
print('Katana: '..n..' checks passed')
