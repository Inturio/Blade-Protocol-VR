-- Projection du jeu limitée aux personnages. Aucune entité visuelle indépendante.
local Mesh = require('hybrid_visual')
local Wounds = {}
local Surface = require('world_surface')
local marks, effects = {}, {}
local pending, serial = {}, 0x50430000

local function report(status,id,value)
    if Wounds.log then Wounds.log(('event=wound_mesh result=%s id=%d count=%d'):format(status,id or 0,value or 0)) end
end

-- Le port traite sa file au rythme du combat. Lire la confirmation de peinture
-- uniquement pour nos propres demandes, sans forcer une deuxième mise à jour.
local function checkPaint(item)
    if not item.npc:IsAttached() or item.npc:GetEntityID().hash~=item.hash then return 'detached' end
    local points=Wounds.native.paint(item.npc,item.bone,item.id)
    if points and #points==2 and points[2].w>0 then return 'painted',points[2].w end
    if item.age>=1 then return 'unconfirmed' end
end

local function drop(i)
    local mark = table.remove(marks, i)
    pcall(function() mark.fx:Kill() end)
end

function Wounds.clear()
    pending={}
    for i = #marks, 1, -1 do drop(i) end
end

local function alive(mark)
    return mark.npc:IsAttached() and mark.npc:GetEntityID().hash == mark.hash
        and mark.fx:IsValid() and mark.npc:GetSlotComponent():GetSlotTransform(mark.slot)
end

function Wounds.update(dt)
    for j=#pending,1,-1 do
        local item=pending[j]
        item.age=item.age+dt
        if item.age>=item.next then
            local ok,result,count=pcall(checkPaint,item)
            if not ok or result then
                report(ok and result or 'read_error',item.id,count)
                table.remove(pending,j)
            else
                item.next=item.age+.12
            end
        end
    end
    for i = #marks, 1, -1 do
        local mark = marks[i]
        mark.age, mark.nextCheck = mark.age + dt, mark.nextCheck - dt
        if mark.age >= 16 then
            drop(i)
        elseif mark.nextCheck <= 0 then
            mark.nextCheck = .10
            local ok, keep = pcall(alive, mark)
            if not ok or not keep then
                if Wounds.log then Wounds.log(('event=wound_lost age_s=%.2f'):format(mark.age)) end
                drop(i)
            elseif not mark.reported and mark.age>=.5 then
                mark.reported = true
                if Wounds.log then Wounds.log('event=wound_alive age_s=0.5') end
            end
        end
    end
end

local function dot(a,b) return a.x*b.x+a.y*b.y+a.z*b.z end
local function unit(v)
    local n = math.sqrt(dot(v,v))
    if n > .00001 then return {x=v.x/n,y=v.y/n,z=v.z/n} end
end
local function offset(p, v, t)
    return Vector4.new(p.x+t*v.x,p.y+t*v.y,p.z+t*v.z,1)
end
local function planar(v, normal)
    local t = dot(v,normal)
    return unit({x=v.x-normal.x*t,y=v.y-normal.y*t,z=v.z-normal.z*t})
end

-- VRBladeSweptContact renvoie la fraction centrale et la longueur du segment
-- déjà dans la capsule. Seul le repère visuel est ramené à la face d'entrée.
function Wounds.entry(point,line,fraction,depth,old,current,part)
    local reach=math.sqrt(dot(line,line))
    if not (reach>.01 and depth and depth>.0001 and depth<=reach and fraction>=0 and fraction<=1
        and depth*.5<=reach*math.min(fraction,1-fraction)+.001) then return end
    local normal={x=-line.x/reach,y=-line.y/reach,z=-line.z/reach}
    local hit={point=offset(point,normal,depth*.5),normal=normal}
    if old and current and part then
        hit.old,hit.current,hit.part=old,current,part
        hit.base=offset(point,normal,reach*fraction)
        hit.tip=offset(hit.base,line,1)
    end
    return hit
end

-- Les filtres dynamiques du port recherchent les personnages. Le filtre
-- « Bullet logic » cible les obstacles et ne convient pas à ces projections.
local function surface(npc,point,normal)
    local queries=Game.GetSpatialQueriesSystem()
    if not (queries and TraceResult and TraceResult.GetHitEntity) then return end
    local a,b=offset(point,normal,.32),offset(point,normal,-.17)
    local function cast(preset)
        local hit,trace
        if preset=='all' then
            hit,trace=queries:SyncRaycastByQueryFilter(a,b,QueryFilter.ALL(),false,true)
        else
            hit,trace=queries:SyncRaycastByQueryPreset(a,b,CName.new(preset),false,true)
        end
        if not (hit and trace and trace.position and trace.normal) then return end
        local actor=TraceResult.GetHitEntity(trace)
        if not actor or actor:GetEntityID().hash~=npc:GetEntityID().hash then return end
        local p,n=trace.position,unit(trace.normal)
        if not n or dot(n,normal)<.20 or (p.x-point.x)^2+(p.y-point.y)^2+(p.z-point.z)^2>.16^2 then return end
        return p,n,trace.material,preset
    end
    local ok,p,n,mat,preset=pcall(cast,QueryFilter and 'all' or 'Melee')
    if ok and p then return p,n,mat,preset end
    return cast('Bullet')
end

local function delta(p,q)
    return {x=p.x-q.x,y=p.y-q.y,z=p.z-q.z}
end

-- Associer la trajectoire à une forme de la cible, y compris si un autre PNJ
-- intercepte le rayon. Sélection bornée au voisinage immédiat de l'entrée.
local function contact(npc,sample)
    local api=Wounds.native
    if not (api and api.shapes and sample and sample.part) then return end
    local pairs=api.shapes(sample.part,sample.base,sample.tip)
    if not pairs or #pairs<2 then return end
    local okSlots,slots=pcall(function() return npc:GetHitRepresantationSlotComponent() end)
    if not okSlots or not slots then slots=sample.part end
    local first,best
    for j=1,math.min(#pairs-1,5),2 do
        local binding=pairs[j+1]
        local frame=Mesh.contactFrame(slots,binding)
        if frame then
            local body={frame=frame,slots=slots,binding=binding,sample=sample}
            first=first or body
            local ok,shape=pcall(api.capsule,sample.part,pairs[j],nil,binding)
            if ok and shape and #shape==2 then
                local c,spine=shape[1],shape[2]
                local u=unit(spine)
                if u and c.w>0 and c.w<=.50 and spine.w>=0 and spine.w<=1 then
                    local rel=delta(frame.localPoint(sample.point),c)
                    local along=math.max(-spine.w,math.min(spine.w,dot(rel,u)))
                    local radial=delta(rel,{x=u.x*along,y=u.y*along,z=u.z*along})
                    local radius=math.sqrt(dot(radial,radial))
                    local gap=math.abs(radius-c.w)
                    if radius>.001 and gap<=.025 and (not best or gap<best.gap) then
                        body.gap,body.shell=gap,radius
                        body.normal=frame.worldVector(unit(radial))
                        best=body
                    end
                end
            end
        end
    end
    return best or first
end

local function transform(p,q)
    local tr = WorldTransform.new()
    WorldTransform.SetPosition(tr,Vector4.new(p.x,p.y,p.z,1))
    WorldTransform.SetOrientation(tr,Quaternion.new(q.x,q.y,q.z,q.w))
    return tr
end

local function distance2(a,b)
    return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2
end

-- Les bras tendus et les jambes basses sortent du rayon du torse. Chercher
-- uniquement les repères proches de la zone touchée sur le même squelette.
local function limbAt(npc,point,chest,slotPoint,part)
    if not slotPoint then return end
    local name,bone,limit
    local function consider(slot,range)
        local p=slotPoint(npc,CName.new(slot))
        if not p then return end
        local gap=distance2(point,p)
        if gap<range*range and (not limit or gap<limit) then name,bone,limit=slot,p,gap end
    end
    if part=='LEFT_LEG' or part=='RIGHT_LEG' or point.z<chest.z-.44 then
        if part~='RIGHT_LEG' then consider('LegLeft',.36) end
        if part~='LEFT_LEG' then consider('LegRight',.36) end
    elseif part=='LEFT_ARM' or part=='RIGHT_ARM' or (point.x-chest.x)^2+(point.y-chest.y)^2>.27^2 then
        local function arm(side)
            consider(side..'Arm',.18)
            consider(side..'ForeArm',.20)
            consider(side..'Hand',.14)
        end
        if part~='RIGHT_ARM' then arm('Left') end
        if part~='LEFT_ARM' then arm('Right') end
    end
    return name,bone
end

function Wounds.locate(npc,point,axis,chest,neck,slotPoint,sample,part)
    local function region(p)
        if p.z>=math.max(chest.z+.20,(neck or chest.z+.30)-.05) then return 'Head' end
        return p.z<chest.z-.18 and 'Hips' or 'Chest'
    end
    local function center(slot)
        if slot~='Chest' and slotPoint then
            local bone=slotPoint(npc,CName.new(slot))
            if bone and distance2(bone,chest)<.75^2 then return bone end
        end
        return chest
    end
    if sample then point=sample.point end
    local limb,bone=limbAt(npc,point,chest,slotPoint,part)
    local slot=limb or region(point)
    local ref=bone or center(slot)
    local x,y=point.x-ref.x,point.y-ref.y
    local normal=x*x+y*y>.0016 and unit({x=x,y=y,z=0}) or unit({x=-axis.x,y=-axis.y,z=-axis.z})
    local okBody,body=pcall(contact,npc,sample)
    if not okBody then body=nil end
    local face=sample and sample.normal and unit(sample.normal)
    if face and (sample.confirmed or not normal or dot(normal,face)<.2) then normal=face end
    if not normal then return false end
    local refined,material,source=false,nil,sample and 'entry' or 'sweep'
    if body and body.normal then
        normal,source=body.normal,'capsule'
    end
    if sample and sample.confirmed and face then
        refined,material,source=true,sample.material,'trace'
    else
        local ok,at,n,mat,preset=pcall(surface,npc,point,normal)
        if ok and at then
            point,normal,material,refined=at,n,mat,true
            source=preset=='Bullet' and 'bullet' or 'surface'
        end
    end
    local dz=point.z-chest.z
    if not limb and region(point)~=slot then slot=region(point); ref=center(slot) end
    local radius=slot=='Head' and .32 or .43
    local close
    if limb then
        close=distance2(point,ref)<=.40^2
    else
        close=(point.x-ref.x)^2+(point.y-ref.y)^2<=radius^2 and dz>=-.48 and dz<.70
    end
    return {point=point,normal=normal,slot=slot,near=close,refined=refined,source=source,body=body,
        hard=material and Surface.classify(material)=='metal' or false}
end

function Wounds.style(kind,slot)
    return (slot=='Chest' or slot=='Hips') and kind or kind..'_short'
end

-- Le trait natif utilise les quatre extrémités réelles du balayage, dans le
-- repère de l'os du maillage. Le décalque temporaire reste lié au slot usuel.
local function paint(npc,kind,hit,tangent)
    local api,body=Wounds.native,hit.body
    if not (api and api.queue and api.paint) then return 'unavailable' end
    if not body then return 'no_shape' end
    if #pending>=8 then return 'busy' end
    local def
    for _,slot in ipairs(body.slots.slots) do
        if slot.slotName==body.binding then def=slot; break end
    end
    if not def or not def.boneName then return 'no_bone' end
    local point,vector=body.frame.bone(def)
    if not point then return 'no_frame' end
    local function localPoint(p)
        local v=point(p)
        return Vector4.new(v.x,v.y,v.z,1)
    end
    local n=vector(hit.normal)
    local mask=Vector4.new(n.x,n.y,n.z,body.shell or 0)
    local old,now=body.sample.old,body.sample.current
    serial=serial>=0x504fffff and 0x50430001 or serial+1
    local count=api.queue(npc,def.boneName,localPoint(offset(hit.point,tangent,-.015)),
        localPoint(offset(hit.point,tangent,.015)),mask,.015,serial,
        localPoint(old.base),localPoint(old.tip),localPoint(now.base),localPoint(now.tip),kind=='thrust' and 2 or 1)
    if not count or count<=0 then return 'no_mesh',serial end
    pending[#pending+1]={npc=npc,hash=npc:GetEntityID().hash,bone=def.boneName,id=serial,age=0,next=.08}
    return 'queued',serial,count
end

function Wounds.mark(npc, kind, point, motion, axis, chest, hit)
    if not npc:IsAttached() then return false,'unavailable' end
    -- Une machine n'a pas de plaie de chair.
    if Wounds.bleeds and not Wounds.bleeds(npc) then return false,'metal' end
    hit = hit or Wounds.locate(npc,point,axis,chest)
    -- Le rayon limite la projection sur un repère générique. Une capsule
    -- confirmée sur le membre reste utilisable pour le maillage lui-même.
    if not hit or not (hit.near or (hit.body and hit.body.gap)) then return false,'range' end
    point = hit.point
    local normal = hit.normal
    -- Un estoc presque normal à la surface ne doit pas tourner au gré du bruit latéral.
    local tangent = (kind~='thrust' or dot(motion,normal)^2 < .94*dot(motion,motion)) and planar(motion,normal)
        or planar({x=0,y=0,z=1},normal) or planar({x=1,y=0,z=0},normal)
    if not tangent then return false end
    if Wounds.native then
        local ok,result,id,count=pcall(paint,npc,kind,hit,tangent)
        report(ok and result or 'queue_error',id,count)
    end
    if not hit.near then return false,'range' end
    if not (FxResource and entAttachmentTarget) then return false,'unavailable' end
    local rot = Mesh.orientMesh(tangent,normal)
    local slots = npc:GetSlotComponent()
    local slot = hit.slot
    local p,q = Mesh.meshAtSlot(slots,slot,point,rot,true)
    if not p and slot == 'Hips' then
        slot = 'Chest'
        p,q = Mesh.meshAtSlot(slots,slot,point,rot,true)
    end
    if not p or dot(p,p) > .65^2 then return false,'slot' end
    kind=Wounds.style(kind,hit.slot)
    if not effects[kind] then
        local resource = FxResource.new()
        resource.effect = 'pco_vr\\mantis\\wound_'..kind..'.effect'
        effects[kind] = resource
    end
    local target, slotName = entAttachmentTarget.Transform, CName.new(slot)
    local hash, localPose = npc:GetEntityID().hash, transform(p,q)
    local instance = Game.GetFxSystem():SpawnEffect(effects[kind],transform(point,rot),true)
    if not instance then return false,'spawn' end
    local attached, result = pcall(function() return instance:AttachToSlot(npc,target,slotName,localPose) end)
    if not attached or result == false then
        pcall(function() instance:Kill() end)
        return false,'attach'
    end
    -- Un nouveau combo ne doit pas effacer d'un coup toutes les marques du précédent.
    local count,first=0,nil
    for j,mark in ipairs(marks) do
        if mark.hash==hash then count,first=count+1,first or j end
    end
    if count>=8 then drop(first) elseif #marks>=16 then drop(1) end
    marks[#marks+1] = {fx=instance,npc=npc,slot=slotName,hash=hash,age=0,nextCheck=.10}
    return true,slot
end

-- La latéralité est celle du PNJ, même si la même main traverse successivement les deux jambes.
function Wounds.leg(npc, point, chest, slotPoint)
    local hips = slotPoint(npc, CName.new('Hips'))
    local top = hips and math.min(hips.z-.06, chest.z-.28) or chest.z-.42
    if point.z > top then return end
    local left, right = slotPoint(npc, CName.new('LegLeft')), slotPoint(npc, CName.new('LegRight'))
    local function distance(p)
        return (point.x-p.x)^2 + (point.y-p.y)^2 + (point.z-p.z)^2
    end
    if left and right and math.abs(distance(left)-distance(right)) > .002 then
        return distance(left) < distance(right) and 'LEFT_LEG' or 'RIGHT_LEG'
    end
    local ok, forward = pcall(function() return npc:GetWorldForward() end)
    if ok and forward then
        local origin = hips or npc:GetWorldPosition()
        local lateral = (point.x-origin.x)*forward.y - (point.y-origin.y)*forward.x
        if math.abs(lateral) > .02 then return lateral > 0 and 'RIGHT_LEG' or 'LEFT_LEG' end
    end
    return 'low'
end

-- Les repères disponibles délimitent deux segments par bras. Une taille au centre
-- du buste n'emporte pas un bras simplement parce que la main correspondante a frappé.
function Wounds.arm(npc, point, slotPoint)
    local function segment(a, b)
        if not (a and b) then return math.huge end
        local x,y,z = b.x-a.x,b.y-a.y,b.z-a.z
        local u,v,w = point.x-a.x,point.y-a.y,point.z-a.z
        local t = math.max(0, math.min(1, (x*u+y*v+z*w)/math.max(.0001,x*x+y*y+z*z)))
        return (u-t*x)^2 + (v-t*y)^2 + (w-t*z)^2
    end
    local function gap(side)
        local elbow = slotPoint(npc,CName.new(side..'ForeArm'))
        return math.min(segment(slotPoint(npc,CName.new(side..'Arm')),elbow),
            segment(elbow,slotPoint(npc,CName.new(side..'Hand'))))
    end
    local left, right = gap('Left'), gap('Right')
    if math.min(left,right) < .17^2 then
        return left < right and 'LEFT_ARM' or 'RIGHT_ARM'
    end
    if left < math.huge and right < math.huge then return 'body' end
end

return Wounds
