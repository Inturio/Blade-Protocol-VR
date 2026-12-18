local dir = assert(arg[1])
package.path = dir .. '/?.lua;' .. package.path
local Wounds = require('finisher_wounds')
local function v(x,y,z) return {x=x, y=y, z=z} end
local function q(i,j,k,r) return {i=i, j=j, k=k, r=r} end
local count = 0
local function check(name, passed) assert(passed, name); count=count+1 end
local function near(a,b) return math.abs(a-b) < .00001 end
CName, Vector4, Quaternion = {new=tostring}, {new=function(x,y,z,w) return {x=x,y=y,z=z,w=w} end}, {new=q}
WorldPosition = {ToVector4=function(pos) return pos end}
WorldTransform = {new=function() return {} end,
    SetPosition=function(tr,p) tr.pos=p end, SetOrientation=function(tr,o) tr.rot=o end}
local slots, shown, removed = {}, {}, {}
local npc = {GetSlotComponent=function() return slots end}
local chest = v(2, 1, 1.15)
local transform = {Position=chest, Orientation=q(0,0,0,1)}
slots.GetSlotTransform = function(_, slot) return slot == 'Chest', transform end
local attached, rejected = true, false
npc.IsAttached = function() return attached end
npc.GetEntityID = function() return {hash=42} end
FxResource = {new=function() return {} end}
entAttachmentTarget = {Transform=17}
local trace
TraceResult = {GetHitEntity=function(t) return t.actor end}
Game = {
    GetSpatialQueriesSystem=function()
        return {SyncRaycastByQueryPreset=function() return trace ~= nil,trace end}
    end,
    GetFxSystem=function()
        return {SpawnEffect=function(_,resource,tr,unscaled)
            assert(unscaled)
            local fx={path=resource.effect,pos=tr.pos,rot=tr.rot,id=#shown+1}
            shown[fx.id]=fx
            function fx:AttachToSlot(actor,mode,name,localPose)
                assert(actor==npc and mode==17)
                if rejected then error('missing slot') end
                self.slot,self.offset=name,localPose
            end
            function fx:IsValid() return true end
            function fx:Kill() removed[#removed+1]=self.id end
            return fx
        end}
    end
}
local axis, motion = v(0,1,0), v(.18,0,0)
trace={actor=npc,position=v(2,.76,1.54),normal=v(0,-1,0),material='metal_armor'}
local sample=Wounds.entry(v(2,.90,1.10),v(0,.60,0),.75,.16)
check('le balayage donne le milieu, la marque commence à la surface',
    sample and near(sample.point.y,.82) and near(sample.normal.y,-1))
check('une profondeur incohérente ne déplace pas le point',
    not Wounds.entry(v(2,.90,1.10),v(0,0,0),.8,.12)
    and not Wounds.entry(v(2,.90,1.10),v(0,.6,0),.9,1.2))
local head = Wounds.locate(npc,v(2,.65,1.54),axis,chest)
check('surface before range gate and head detection on metal',head.refined and head.near and head.hard and head.slot=='Head')
trace=nil
local entry=Wounds.locate(npc,v(2,.90,1.10),axis,chest,nil,nil,sample)
check('conserve la face d’entrée même si le rayon manque',entry.near and entry.source=='entry' and near(entry.point.y,.82))
local ray=Game.GetSpatialQueriesSystem
local profiles={}
Game.GetSpatialQueriesSystem=function()
    return {SyncRaycastByQueryPreset=function(_,a,b,preset)
        profiles[#profiles+1]=preset
        if preset=='Bullet' then
            return true,{actor=npc,position=v(2,.78,1.10),normal=v(0,-1,0)}
        end
        return false
    end}
end
local refined=Wounds.locate(npc,v(2,.90,1.10),axis,chest,nil,nil,sample)
check('deuxième filtre sur la même cible uniquement',refined.refined and near(refined.point.y,.78) and #profiles==2)
Game.GetSpatialQueriesSystem=ray
check('un cou abaissé ne déplace pas une marque du torse sur la tête',
    Wounds.locate(npc,v(2,.83,1.32),axis,chest,1.29).slot=='Chest')
check('le ventre suit le bassin décalé',Wounds.locate(npc,v(2,.54,.82),axis,chest,nil,
    function(_,slot) if slot=='Hips' then return v(2,.69,.8) end end).near)
check('le point distant reste refusé',not Wounds.locate(npc,v(2,.3,.82),axis,chest).near)
check('format court sur la tête', Wounds.style('thrust','Head')=='thrust_short' and Wounds.style('slash','Head')=='slash_short')
check('format long sur le buste', Wounds.style('slash','Chest')=='slash')
local point = v(2,.84,1.10)
check('projection sur le buste au contact', Wounds.mark(npc,'slash',point,motion,axis,chest)
    and shown[1].path == 'pco_vr\\mantis\\wound_slash.effect' and shown[1].slot == 'Chest'
    and near(shown[1].offset.pos.y,-.16) and near(shown[1].offset.pos.z,-.05))
local rot = shown[1].rot
check('grand axe de la taille parallèle au geste', near(2*(rot.i*rot.j-rot.r*rot.k),1))
trace={actor=npc,position=v(2,.80,.86),normal=v(0,-1,0)}
check('estoc recalé sur la surface et repli du bassin sur le buste',
    Wounds.mark(npc,'thrust',v(2,.84,.86),axis,axis,chest)
    and shown[2].path == 'pco_vr\\mantis\\wound_thrust.effect' and near(shown[2].offset.pos.y,-.20))
transform.Orientation = q(0,0,math.sqrt(.5),math.sqrt(.5))
trace.actor={GetEntityID=function() return {hash=2} end}
check('un autre personnage ne déplace pas la plaie',Wounds.mark(npc,'thrust',v(2,.84,.86),axis,axis,chest)
    and near(shown[3].offset.pos.x,-.16) and near(shown[3].offset.pos.y,0))
for n=1,6 do Wounds.mark(npc,'slash',point,motion,axis,chest) end
check('plafond de huit projections', #removed == 1 and removed[1] == 1)
Wounds.update(17)
check('expiration du dernier effet', #removed == 9)
rejected=true
check('suppression immédiate si attache refusée',not Wounds.mark(npc,'slash',point,motion,axis,chest) and #removed==10)
rejected=false
Wounds.mark(npc,'slash',point,motion,axis,chest)
attached=false
Wounds.update(.11)
check('nettoyage au détachement du PNJ', #removed == 11 and not Wounds.mark(npc,'slash',point,motion,axis,chest))
attached=true
Wounds.mark(npc,'slash',point,motion,axis,chest)
slots.GetSlotTransform = function() return false end
Wounds.update(.11)
check('disparition du squelette', #removed == 12 and not Wounds.mark(npc,'slash',point,motion,axis,chest))
local bones = {LegLeft=v(1.86,1,.5), LegRight=v(2.1,1,.5), Hips=v(2,1,.9)}
local function get(_,name) return bones[name] end
check('les repères des jambes priment sur la vue', Wounds.leg(npc,v(1.9,1,.45),chest,get) == 'LEFT_LEG'
    and Wounds.leg(npc,v(2.05,1,.45),chest,get) == 'RIGHT_LEG')
check('le ventre reste hors de la zone des jambes', not Wounds.leg(npc,v(2,1,.89),chest,get))
check('une zone basse ambiguë ne désigne aucun membre', Wounds.leg(npc,v(1.98,1,.5),chest,get) == 'low')
bones.LeftArm, bones.LeftForeArm = v(1.7,1,1.3), v(1.69,1,.95)
bones.RightArm, bones.RightForeArm = v(2.3,1,1.3), v(2.31,1,.95)
check('un contact central ne choisit pas de bras', Wounds.arm(npc,point,get) == 'body')
check('un contact au coude désigne le bras touché', Wounds.arm(npc,v(2.32,1,1.04),get) == 'RIGHT_ARM')
local limb=Wounds.locate(npc,v(2.31,.93,.97),axis,chest,nil,get,nil,'RIGHT_ARM')
check('le coude suit le bon bras',limb.slot=='RightForeArm' and limb.near and Wounds.style('slash',limb.slot)=='slash_short')
local leg=Wounds.locate(npc,v(1.86,.94,.52),axis,chest,nil,get,nil,'LEFT_LEG')
check('la marque basse reste sur sa jambe',leg.slot=='LegLeft' and leg.near)
local ko=Wounds.locate(npc,v(2,1,1.25),axis,chest,nil,get,
    {point=v(2,1,1.25),normal=v(0,0,1),confirmed=true})
check('la trace KO garde la normale verticale',ko.refined and ko.normal.z==1)
-- Les marques précédentes restent disponibles lorsque le combo change de PNJ.
slots.GetSlotTransform=function(_,slot) return slot=='Chest',transform end
local other={IsAttached=npc.IsAttached,GetSlotComponent=npc.GetSlotComponent,GetEntityID=function() return {hash=77} end}
local prevFx=Game.GetFxSystem
local retired={}
Game.GetFxSystem=function() return {SpawnEffect=function()
    local victim
    return {AttachToSlot=function(_,owner) victim=owner end,IsValid=function() return true end,
        Kill=function() retired[#retired+1]=victim end}
end} end
for j=1,8 do
    assert(Wounds.mark(other,'slash',point,motion,axis,chest))
    assert(Wounds.mark(npc,'slash',point,motion,axis,chest))
end
check('deux combos conservent leurs marques',#retired==0)
assert(Wounds.mark(npc,'slash',point,motion,axis,chest))
check('seule la plus ancienne marque du même PNJ est remplacée',#retired==1 and retired[1]==npc)
Wounds.clear()
check('nettoyage de la réserve globale',#retired==17)
Game.GetFxSystem=prevFx
-- La zone touchée n'est pas forcément le slot générique du buste.
do
    local logs,calls={},0
    Wounds.log=function(line) logs[#logs+1]=line end
    transform.Orientation=q(0,0,0,1)
    local shell={slots={{slotName='Upper',boneName='Spine3',
        relativePosition=v(.03,0,0),relativeRotation=q(0,0,math.sqrt(.5),math.sqrt(.5))}}}
    shell.GetSlotTransform=function(_,name) return name=='Upper',transform end
    npc.GetHitRepresantationSlotComponent=function() return shell end
    local old={base=v(2,.1,1.15),tip=v(2,.74,1.15)}
    local now={base=v(2,.25,1.15),tip=v(2,.95,1.15)}
    local function strike()
        return Wounds.entry(v(2,.86,1.15),v(0,.70,0),.8,.12,old,now,shell)
    end
    local message
    Wounds.native={
        shapes=function(part,a,b) assert(part==shell and b.y>a.y) return {'armor','Upper'} end,
        capsule=function(part,name,data,binding)
            assert(part==shell and name=='armor' and binding=='Upper')
            return {{x=0,y=0,z=0,w=.20},{x=0,y=0,z=1,w=.18}}
        end,
        queue=function(actor,bone,start,stop,normal,depth,id,a,b,c,d,kind)
            calls=calls+1
            message={actor=actor,bone=bone,x=start.x,y=start.y,n=normal,start=a,stop=d,id=id,kind=kind}
            return 1
        end,
        paint=function(actor,bone,id)
            assert(actor==npc and bone=='Spine3' and id==message.id)
            return {{x=.23,y=0,z=0,w=2},{x=1,y=0,z=0,w=14}}
        end,
    }
    trace=nil
    local hit=Wounds.locate(npc,point,axis,chest,nil,nil,strike())
    check('normale issue de la capsule confirmée sur le bon PNJ',
        hit.source=='capsule' and near(hit.normal.y,-1) and near(hit.point.y,.80))
    check('dessin et projection coexistent',Wounds.mark(npc,'thrust',point,axis,axis,chest,hit)
        and message and message.actor==npc and message.bone=='Spine3' and message.kind==2 and message.id>0)
    check('rotation et décalage du slot vers l’os, trajectoire intacte',
        near(message.x,.23) and near(message.n.x,1) and near(message.start.x,.93)
        and near(message.stop.x,.08) and near(message.n.w,.20))
    Wounds.update(.12)
    check('la mise en file ne vaut pas confirmation du rendu',
        calls==1 and table.concat(logs):find('result=painted',1,true))
    npc.GetHitRepresantationSlotComponent=nil
    local away=Wounds.locate(npc,point,axis,chest,nil,nil,strike())
    check('la forme de contact reste lisible sans accesseur du PNJ',away.source=='capsule')
    away.near=false
    Wounds.native.paint=function() return {} end
    local before=#shown
    local marked,reason=Wounds.mark(npc,'slash',point,motion,axis,chest,away)
    check('surface de membre confirmée hors du rayon du décalque, sans effet flottant',
        not marked and reason=='range' and #shown==before and calls==2)
    Wounds.update(1.02)
    check('une demande sans triangle confirmé expire',table.concat(logs):find('result=unconfirmed',1,true))
    for j=1,9 do Wounds.mark(npc,'slash',point,motion,axis,chest,away) end
    check('huit demandes simultanées au maximum',calls==10 and logs[#logs]:find('result=busy',1,true))
    attached=false
    Wounds.update(.15)
    attached=true
    check('le suivi cesse dès le détachement',table.concat(logs):find('result=detached',1,true))
    Wounds.native.queue=function() error('port incompatible') end
    check('la projection reste disponible si le port refuse la peinture',
        Wounds.mark(npc,'slash',point,motion,axis,chest,hit))
    Wounds.clear()
    Wounds.native,Wounds.log=nil,nil
end
print(('Mantis wounds: %d checks passed'):format(count))
