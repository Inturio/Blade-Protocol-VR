-- Katana réellement équipé. Une seule pose alimente surface, contacts et rendu.
-- Les indices Lua sont 1/2, ceux des deux ponts natifs 0/1.
local K = {}
local function vec(x,y,z) return Vector4.new(x,y,z,1) end
local function sub(a,b) return vec(a.x-b.x,a.y-b.y,a.z-b.z) end
local function add(a,b) return vec(a.x+b.x,a.y+b.y,a.z+b.z) end
local function len(v) return math.sqrt(v.x*v.x+v.y*v.y+v.z*v.z) end
local function finite(p)
    return p and p.x and p.y and p.z and math.abs(p.x)<1e6 and math.abs(p.y)<1e6 and math.abs(p.z)<1e6
end
local function mul(a,b)
    return {i=a.r*b.i+a.i*b.r+a.j*b.k-a.k*b.j,
            j=a.r*b.j+a.j*b.r+a.k*b.i-a.i*b.k,
            k=a.r*b.k+a.k*b.r+a.i*b.j-a.j*b.i,
            r=a.r*b.r-a.i*b.i-a.j*b.j-a.k*b.k}
end
local function inv(q) return {i=-q.i,j=-q.j,k=-q.k,r=q.r} end
local function norm(q)
    if not q then return end
    local n=math.sqrt(q.i*q.i+q.j*q.j+q.k*q.k+q.r*q.r)
    if n>.8 and n<1.2 then return {i=q.i/n,j=q.j/n,k=q.k/n,r=q.r/n} end
end
local function rot(q,p)
    local v=mul(mul(q,{i=p.x,j=p.y,k=p.z,r=0}),inv(q))
    return vec(v.i,v.j,v.k)
end

-- Couteaux : lame de 16 à 21 cm mesurée sur les modèles du jeu. Le repère du couteau de chef est 16 cm devant sa pointe.
K.KNIFE={ROOT=.03,TIP=.205,MARK_MIN=.12,MARK_MAX=.50,MARK_FALSE=.30,CHEF_TIP=.241}

-- Clic de l'index de la main porteuse. L'index opposé reste libre pour viser.
-- Le manche court va de -9 à +1 cm sur Z. Le tranchant conserve son axe Y.
local handle= {x=0,y=0,z=-.040}
local TURN_TIME=.40

function K:resetTurn(detached)
    local home,api=self.turnHome,self.turnApi
    if home and not detached then pcall(api.set,self.weapon,home.p,home.q) end
    if self.fingers then pcall(api.clear,self.side-1) end
    if self.turned then self.reversed=not self.reversed end
    self.turnHome,self.turnApi,self.turnAt,self.turnDown,self.turnReady=nil,nil,nil,nil,nil
    self.fingers,self.turned,self.turnSide=nil,nil,nil
end

-- La prise de la main : où elle tient l'arme (`t`, le long de la lame) et dans quel sens. Rien : la prise d'origine.
function K:setHold(hold)
    self.hold,self.reversed=hold,hold~=nil and hold.reversed==true
end

function K:turn(now,index,blocked,api)
    if not self.knife or not api then return false end
    if not self.turnAt then
        if blocked then
            self.turnDown,self.turnReady=nil,false
        elseif index<=.30 then
            local down=self.turnDown
            self.turnDown,self.turnReady=nil,true
            if down and now>down and now-down<=.30 then
                if not self.turnHome then
                    local ok,p,q=pcall(api.read,self.weapon)
                    q=ok and norm(q)
                    if not q or not finite(p) or len(p)>.35 then
                        self.log('event=knife_turn_unavailable reason=local')
                        return false
                    end
                    self.turnHome={p=vec(p.x,p.y,p.z),q=q}
                    self.turnApi=api
                    -- Saisi en revers, le plat qui touche la paume est l'autre.
                    self.turnSide=self.reversed and -1 or 1
                end
                self.turnAt,self.turnReady=now,false
            end
        elseif index>=.60 and self.turnReady then
            self.turnDown,self.turnReady=now,false
        end
    end
    if not self.turnAt then return false end
    local ok,reserved=pcall(api.reserve,self.weapon,.10)
    if not ok or not reserved then
        self:resetTurn(false)
        self.log('event=knife_turn_unavailable reason=reserve')
        return false
    end
    local t=math.max(0,math.min(1,(now-self.turnAt)/TURN_TIME))
    local u=t*t*(3-2*t)
    -- Le couteau pivote à plat devant la paume : la lame passe par l'avant (Y) et roule sur elle-même, ce qui
    -- rend la même prise inversée qu'un demi-tour sur Y. Ce demi-tour direct ferait traverser la main à la lame.
    -- Le manche s'écarte de la paume (X, inversé à gauche) le temps du geste, doigts ouverts.
    local open=math.sin(math.pi*t)
    local h=self.turnHome
    local side=(self.side==1 and -1 or 1)*(self.turnSide or 1)
    local phase=self.turned and 1-u or u
    local a=math.pi*.5*phase
    local s,c=math.sin(a),math.cos(a)
    local q=mul(mul(h.q,{i=-s,j=0,k=0,r=c}),{i=0,j=0,k=side*s,r=c})
    local center=add(h.p,rot(h.q,vec(-side*.034*open,.020*open,handle.z+.008*open+.036*phase)))
    local grip=add(h.p,rot(h.q,vec(-side*.0185*open,.010*open,handle.z)))
    local p=sub(center,rot(q,handle))
    if t==1 and self.turned then p,q=h.p,h.q end
    local moved,done=pcall(api.set,self.weapon,p,q)
    if not moved or not done then
        self:resetTurn(false)
        self.log('event=knife_turn_unavailable reason=pose')
        return true
    end
    if api.grasp then
        local applied,held=pcall(api.grasp,self.side-1,grip,h.q,open)
        self.fingers=applied and held or self.fingers
    end
    if t==1 then
        self.reversed,self.turned,self.turnAt=not self.reversed,not self.turned,nil
        self.log(('event=knife_turn side=%d reverse=%s fingers=%s'):format(
            self.side,tostring(self.reversed),tostring(self.fingers==true)))
        -- Prise inversée resserrée contre la garde. Les doigts reprennent la pose du jeu.
        if self.fingers then pcall(api.clear,self.side-1); self.fingers=nil end
        if not self.turned then self:resetTurn(false) end
        if api.pulse then pcall(api.pulse,self.side-1,.24,24) end
    end
    return true
end

-- Katana : milieu de la paume sur le manche. Le demi-tour se fait autour de ce point, la garde reste contre la main.
K.PALM=-.035

-- Prise inversée : la pose où finit le demi-tour, garde rapprochée de 36 mm au couteau. `side` : 1 gauche, 2 droite.
function K.reversedPose(home,side,sword)
    local s=side==1 and -1 or 1
    local q=mul(mul(home.q,{i=-1,j=0,k=0,r=0}),{i=0,j=0,k=s,r=0})
    if sword then return add(home.p,rot(home.q,vec(0,0,2*K.PALM))),q end
    local center=add(home.p,rot(home.q,vec(0,0,handle.z+.036)))
    return sub(center,rot(q,handle)),q
end

-- Vitesse de la main seule, en m/s : l'arme, sans le chemin que V fait avec elle en marchant ou en courant.
function K:handSpeed(here,dt)
    local p,was=self.position,self.handWas
    self.handWas=p and here and {p=p,here=here} or nil
    if not (was and self.handWas) or not (dt>0) then return 0 end
    return len(sub(sub(p,was.p),sub(here,was.here)))/dt
end

local FAMILIES={{'Wea_Katana','katana'},{'Wea_Knife','knife'},{'Wea_ShortBlade','knife'}}

-- 'katana', 'knife' ou nil.
function K.equipped(item)
    if not item then return nil end
    for _,f in ipairs(FAMILIES) do
        local family=gamedataItemType[f[1]]
        if family and WeaponObject.IsOfType(item,family) then return f[2] end
    end
    return nil
end

local function impact(weapon,p,q,knife)
    for _,name in ipairs({'item_slot_attachments','item_slots_attachments'}) do
        local comp=weapon:FindComponentByName(CName.new(name))
        if comp then
            local ok,tr=comp:GetSlotTransform(CName.new('Impact'))
            if ok and tr then
                local point=WorldPosition.ToVector4(WorldTransform.GetWorldPosition(tr))
                if finite(point) then
                    local v=rot(inv(q),sub(point,p))
                    if v.z>(knife and K.KNIFE.MARK_MIN or .45) and v.z<=(knife and K.KNIFE.MARK_MAX or 1.22)
                        and math.abs(v.x)<.08 and math.abs(v.y)<.16 then
                        return v
                    end
                end
            end
        end
    end
end

function K.new(weapon,side,id,log,visual,kind)
    return setmetatable({weapon=weapon,side=side,id=id,log=log,tries=0,blood=0,visual=visual,
        knife=kind=='knife' or nil}, {__index=K})
end

function K:dropSurface()
    if not self.surface then return end
    -- La rendre invisible avant de la supprimer : une suppression tardive ou refusée laissait la trace sur la lame.
    if self.entity then
        pcall(function()
            local part=self:component()
            if not part then return end
            part.chunkMask=0
            if self.refresh then self.refresh(part) end
        end)
    end
    if self.entity and self.binding and self.binding~='world' then pcall(self.visual.detach,self.entity) end
    self.visual.world.deleteWorldMesh(self.visual.api,self.surface)
    self.binding,self.bindAt,self.attachedAt=nil,nil,nil
    self.localP,self.localQ,self.spawnPos,self.driftCount,self.poseVerified=nil,nil,nil,nil,nil
    self.surface,self.entity,self.mask,self.finishReady=nil,nil,nil,nil
    self.checkAt,self.nextFinish=nil,nil
end

local function worldRot(q) return {x=q.i,y=q.j,z=q.k,w=q.r} end

local function quatDot(a,b)
    return math.abs(a.i*b.i+a.j*b.j+a.k*b.k+a.r*b.r)
end

-- Les lectures de l'entité et de son parent peuvent arriver avec une image d'écart.
-- Un poignet qui tourne sur place déplace la pointe même si la garde ne bouge pas.
local function surfacePose(self,p,q,moving)
    self.stepDist=moving and 1 or self.position and len(sub(p,self.position)) or 0
    local cosine=self.orientation and quatDot(q,self.orientation) or 1
    local radius=self.knife and .23 or .90
    self.surfaceMotion=math.max(self.stepDist,2*radius*math.sqrt(math.max(0,1-cosine*cosine)))
    self.position,self.orientation=p,q
end

local function seatRoot(entity,p,q)
    local root=entity and entity:FindComponentByName(CName.new('pco_mantis_visual'))
    if not root or not root.SetLocalTransform then return false end
    return pcall(function() root:SetLocalTransform(p,Quaternion.new(q.i,q.j,q.k,q.r)) end)
end

-- La racine du visuel est portée par le modèle animé quand le rattachement
-- tient réellement la pose de l'arme. Sinon, repli automatique en suivi monde.
local function bindSurface(self,entity)
    local v,weapon=self.visual,self.paintOwner or self.weapon
    local root=entity:FindComponentByName(CName.new('pco_mantis_visual'))
    if not root then return end
    local function bind(parent,slot,p,q)
        if not parent then return end
        local ok,attached=pcall(v.attach,entity,parent,CName.new(slot))
        if not ok or not attached then return end
        local seated=pcall(function()
            root:SetLocalTransform(p,Quaternion.new(q.i,q.j,q.k,q.r))
        end)
        if not seated then pcall(v.detach,entity);return end
        self.localP,self.localQ=p,q
        return true
    end
    -- Privilégier le slot Impact (gap 0 cm et alignement 1,000 vérifiés en casque 15b),
    -- puis Grip en secours si le modèle n'expose pas le slot.
    if not self.skipImpact then
        for _,name in ipairs({'item_slot_attachments','item_slots_attachments'}) do
            local slots=weapon:FindComponentByName(CName.new(name))
            if slots then
                local ok,tr=slots:GetSlotTransform(CName.new('Impact'))
                if ok and tr then
                    local point=WorldPosition.ToVector4(WorldTransform.GetWorldPosition(tr))
                    local q=norm(tr.Orientation or tr.orientation)
                    if q and finite(point) then
                        local localP=rot(inv(q),sub(self.position,point))
                        if len(localP)<1.25 and bind(slots,'Impact',localP,mul(inv(q),self.orientation)) then
                            return 'Impact'
                        end
                    end
                end
            end
        end
    end
    if not self.skipGrip then
        local grip=weapon:FindComponentByName(CName.new('Grip'))
        if bind(grip,'None',vec(0,0,0),{i=0,j=0,k=0,r=1}) then return 'Grip' end
    end
end

-- De nouveau en main : la couche retourne sur l'arme, quoi qu'il soit arrivé avant.
function K:rebind()
    self.skipImpact,self.skipGrip,self.useWorld=nil,nil,nil
    self.retries,self.retryAt=0,0
    self.spawns,self.trims,self.paintOwner=0,0,nil
end

-- L'attache mesurée main en mouvement garde quelques millimètres d'écart : les reprendre main calme.
local function trim(self,now,ep,eq,gap,align)
    if (self.surfaceMotion or 0)>.004 or gap<=.002 and align>=.9999 or now<(self.trimAt or 0)
        or (self.trims or 0)>=12 or not (self.localP and self.localQ) then return end
    local back=inv(eq)
    self.localP=add(self.localP,rot(self.localQ,rot(back,sub(self.position,ep))))
    self.localQ=norm(mul(self.localQ,mul(back,self.orientation))) or self.localQ
    self.trims,self.trimAt=(self.trims or 0)+1,now+.10
    seatRoot(self.entity,self.localP,self.localQ)
end

local function switchWorld(self,entity,reason,gap,align)
    local v=self.visual
    if not (v and v.world and v.world.moveWorldMesh) then return false end
    if self.binding and self.binding~='world' and v.detach then pcall(v.detach,entity) end
    local ok,moved=pcall(v.world.moveWorldMesh,v.api,self.surface,entity,self.position,worldRot(self.orientation))
    if not (ok and moved) then return false end
    self.entity,self.binding,self.useWorld=moved,'world',true
    self.localP,self.localQ,self.driftCount,self.poseVerified=nil,nil,0,true
    self.retryAt=(self.now or 0)+1
    self.log(('event=katana_surface_world side=%d reason=%s gap_cm=%.1f dot=%.3f'):format(
        self.side,reason or 'drift',(gap or 0)*100,align or 1))
    return true
end

function K:syncSurface(now)
    local v=self.visual
    if self.entity then
        -- Le suivi monde a une image de retard : dès que la main est calme, remettre la couche sur l'arme.
        if self.binding=='world' and v.attach and (self.retries or 0)<3 and now>=(self.retryAt or 0) and (self.surfaceMotion or 0)<=.01 then
            self.retries,self.retryAt=(self.retries or 0)+1,now+1
            self.skipImpact,self.skipGrip=nil,nil
            local called,source=pcall(bindSurface,self,self.entity)
            if called and source then
                self.binding,self.attachedAt,self.driftCount,self.poseVerified,self.useWorld=source,now,0,false,nil
                self.trims=0
                self.log(('event=katana_surface_attached side=%d parent=%s again=true'):format(self.side,source))
                return
            end
        end
        if self.binding=='world' then
            local ok,moved=pcall(v.world.moveWorldMesh,v.api,self.surface,self.entity,
                self.position,worldRot(self.orientation))
            if ok and moved then
                self.entity=moved
                return
            end
            self:dropSurface()
            self.nextFinish=now+.65
            self.log(('event=katana_surface_lost side=%d reason=world'):format(self.side))
            return
        end
        -- Réappliquer SetLocalTransform pendant la fenêtre d'ancrage moteur (SEAT_DELAY).
        local age=now-(self.attachedAt or now)
        if age<=.22 and self.localP and self.localQ then
            seatRoot(self.entity,self.localP,self.localQ)
            return
        end
        -- Vérifier en direct que l'entité attachée suit bien l'arme dès que la main ralentit.
        if (self.surfaceMotion or 0)<=.02 and self.entity.GetWorldPosition and self.entity.GetWorldOrientation then
            local okP,ep=pcall(self.entity.GetWorldPosition,self.entity)
            local okQ,eqRaw=pcall(self.entity.GetWorldOrientation,self.entity)
            local eq=okQ and norm(eqRaw) or nil
            if okP and finite(ep) and eq then
                local gap=len(sub(ep,self.position))
                local align=quatDot(eq,self.orientation)
                -- Origine temporaire d'une entité en cours de chargement. Attendre au plus 150 ms.
                if gap>2 and len(ep)<.001 then
                    self.originAt=self.originAt or now
                    if now-self.originAt<.15 then self.driftCount=0;return end
                else self.originAt=nil end
                local stuck=self.spawnPos and len(sub(ep,self.spawnPos))<.005
                    and len(sub(self.position,self.spawnPos))>.08
                if not stuck and gap<=.035 and align>=.96 then
                    self.driftCount=0
                    trim(self,now,ep,eq,gap,align)
                    if not self.poseVerified then
                        self.poseVerified=true
                        self.log(('event=katana_surface_pose side=%d parent=%s gap_cm=%.1f dot=%.3f'):format(
                            self.side,self.binding or 'unknown',gap*100,align))
                    end
                else
                    self.driftCount=(self.driftCount or 0)+1
                    if self.driftCount>=3 or stuck then
                        local parent=self.binding or 'unknown'
                        self.log(('event=katana_surface_drift side=%d parent=%s gap_cm=%.1f dot=%.3f stuck=%s'):format(
                            self.side,parent,gap*100,align,tostring(stuck==true)))
                        if parent=='Grip' then
                            self.skipGrip=true
                        elseif parent=='Impact' then
                            self.skipImpact=true
                        end
                        if parent=='Grip' or parent=='Impact' then
                            pcall(v.detach,self.entity)
                            self.binding=nil
                            local called,nextSource=pcall(bindSurface,self,self.entity)
                            if called and nextSource then
                                self.binding,self.attachedAt,self.driftCount,self.poseVerified=nextSource,now,0,false
                                self.log(('event=katana_surface_attached side=%d parent=%s'):format(self.side,nextSource))
                                return
                            end
                        end
                        if not switchWorld(self,self.entity,parent..'_drift',gap,align) then
                            self:dropSurface()
                            self.nextFinish=now+.65
                        end
                    end
                end
            end
        end
        return
    end
    if now<(self.bindAt or 0) then return end
    local ok,entity=pcall(v.api.VRSpawnedEntity,self.surface)
    if ok and entity then
        if self.useWorld then
            if switchWorld(self,entity,'remembered',0,1) then return end
        elseif v.attach and v.detach then
            local called,source=pcall(bindSurface,self,entity)
            if called and source then
                self.entity,self.binding,self.attachedAt=entity,source,now
                self.driftCount,self.poseVerified,self.trims=0,false,0
                self.log(('event=katana_surface_attached side=%d parent=%s'):format(self.side,source))
                return
            end
            self.bindAt=now+.06
        end
    end
    if now-self.created>.55 then
        if ok and entity and switchWorld(self,entity,'attach_failed',0,1) then return end
        self:dropSurface()
        self.nextFinish=now+.65
        self.log(('event=katana_surface_lost side=%d reason=%s'):format(self.side,
            entity and 'attach' or 'spawn'))
    end
end

-- Katana hors de la main : les traces sur la lame suivent l'arme, sans contact ni solveur.
-- `moving` : le mod déplace l'arme vers la main, l'écart avec la couche ne prouve rien.
function K:carry(now,p,q,moving,entity)
    self.now=now
    q=norm(q)
    if not (q and finite(p)) then return end
    p=vec(p.x,p.y,p.z)
    surfacePose(self,p,q,moving)
    if entity and self.paintOwner~=entity then
        self:dropSurface()
        self:rebind()
        self.paintOwner=entity
    end
    if self.surface then self:syncSurface(now) end
    -- Une copie d'étui a sa propre entité, la couche ne doit pas suivre l'arme rangée.
    local paint=self.paint
    if paint then self:finish(paint.level,paint.heat,paint.refresh,paint.load,paint.faces) end
end

function K:component()
    if not self.surface then
        if self.knife or self.paintOwner then return nil,'component' end
        for _,name in ipairs({'pco_katana_root','pco_katana_finish'}) do
            local part=self.weapon:FindComponentByName(CName.new(name))
            if part then return part,name end
        end
        return nil,'component'
    end
    if self.entity then return self.entity:FindComponentByName(CName.new('pco_mantis_visual')),'surface' end
    return nil,'pending'
end

-- Les couteaux n'ont pas de surface ArchiveXL. Choisir le profil à partir
-- du composant visuel puis de la pointe mesurée si le modèle est inconnu.
local function knifeProfile(k)
    if k.visual.components then
        for _,c in ipairs(k.visual.components(k.weapon) or {}) do
            local name=c:GetName()
            local s=string.lower(type(NameToString)=='function' and NameToString(name) or tostring(name))
            if s:find('tanto') then return 'tanto' end
            if s:find('chef') or s:find('butcher') then return 'chef' end
            if s:find('toxin') or s:find('combat__grip1_02') or s:find('punk') then return 'toxin' end
            if s:find('knife__basic') or s:find('knife__tw3') then return 'short' end
        end
    end
    if k.tip and k.tip.z>.226 then return 'chef' end
    if k.tip and k.tip.z<.193 then return 'short' end
    return 'combat'
end

function K:spawnSurface()
    local v=self.visual
    if not (v and (v.attach and v.detach or v.world and v.world.moveWorldMesh) and self.position and not self.surface)
        or (self.spawns or 0)>=3 then return end
    self.spawns=(self.spawns or 0)+1
    local q=self.orientation
    local asset='surface'
    if self.knife then
        if not self.profileName then
            local ok,profile=pcall(knifeProfile,self)
            self.profileName=ok and profile or 'combat'
        end
        asset='knife_'..self.profileName
    end
    self.surface=v.world.spawnWorldMesh(v.api,'pco_vr\\katana\\'..asset..'.ent',
        self.position,{x=q.i,y=q.j,z=q.k,w=q.r},'pco_katana_surface')
    if self.surface then
        self.created,self.nextFinish,self.verifyAt=self.now,self.now,nil
        self.spawnPos={x=self.position.x,y=self.position.y,z=self.position.z}
        self.finishReady,self.mask=nil,nil
        self.log(('event=katana_surface_spawn side=%d asset=%s'):format(self.side,asset))
        return true
    end
end

-- La poignée reste sur l'arme équipée. La butée agit sur le poignet
-- avec la même contrainte que le port, jamais sur le composant animé.
function K:sample(now,wrist,physics,rig)
    local weapon=self.weapon
    local p,q=weapon:GetWorldPosition(),norm(weapon:GetWorldOrientation())
    self.sim=false
    local held=self.hold and q and finite(p) and self.hold.t and add(p,rot(q,vec(0,0,self.hold.t))) or p
    if not q or not finite(p) or not finite(wrist) or not (wrist.w and wrist.w>.5)
        or len(sub(wrist,held))>.55 then
        self.position=nil
        return
    end
    surfacePose(self,p,q,false)
    if self.surface then self:syncSurface(now) end
    if not self.tip and self.tries<16 and now>=(self.retry or 0) then
        self.tries,self.retry=self.tries+1,now+.20
        local ok,v=pcall(impact,weapon,p,q,self.knife)
        if self.knife and ok and v then
            self.tip=vec(0,v.y,v.z>K.KNIFE.MARK_FALSE and K.KNIFE.CHEF_TIP or v.z)
        end
        -- Le slot du modèle commun est en retrait de la vraie pointe (P1).
        if not self.tip and ok and v then
            local z=math.abs(v.z-.75)<.025 and .878286 or v.z
            self.tip=vec(0,math.abs(v.y)<.005 and -.0382*z/.878286 or v.y,z)
        end
        local profile=(self.tip and 'impact' or 'common')..' grip=tracked'
        if profile~=self.profile then
            self.profile=profile
            self.log(('event=katana_profile side=%d source=%s'):format(self.side,profile))
        end
    end
    local tip=self.tip or self.knife and vec(0,0,K.KNIFE.TIP) or vec(0,-.0382,.878286)
    local origin=vec(0,0,self.knife and K.KNIFE.ROOT or .025)
    local axis=sub(tip,origin)
    local length=len(axis)
    if physics and rig and not (self.hold and self.hold.blade) and length>=(self.knife and .08 or .45) and length<=1.20 then
        -- +Z du modèle, ±X du solveur. L'ancre place la garde à -235/643 de la longueur.
        local angle=-math.atan(axis.y/axis.z)*.5
        local s=math.sqrt(.5)
        local basis=mul({i=math.sin(angle),j=0,k=0,r=math.cos(angle)},
            {i=0,j=self.side==1 and -s or s,k=0,r=s})
        local localAnchor=add(origin,vec(0,axis.y*.235/.643,axis.z*.235/.643))
        local anchor=add(p,rot(q,localAnchor))
        local aq=mul(q,basis)
        local ok,sent=pcall(rig,self.side-1,wrist,anchor,Vector4.new(aq.i,aq.j,aq.k,aq.r),length)
        self.sim=ok and sent==true
    end
    local flat=self.knife and rot(q,vec(1,0,0)) or nil
    if flat then flat.w=0 end
    return {base=add(p,rot(q,origin)),tip=add(p,rot(q,tip)),wrist=wrist,katana=true,knife=self.knife,flat=flat}
end

-- Le mesh est un composant du katana. Les trois premières sections
-- portent les traces, les huit suivantes représentent la température.
function K:finish(level,heat,refresh,load,faces)
    if self.knife then heat=0 end
    if level>0 or heat>0 then
        local paint=self.paint or {}
        paint.level,paint.heat,paint.refresh,paint.load,paint.faces=level,heat,refresh,load,faces
        self.paint=paint
    else
        self.paint=nil
    end
    if not self.now then return end -- La première pose déclenche la création de la couche.
    local stain=level>=.62 and 4 or level>=.22 and 2 or level>=.04 and 1 or 0
    local stage=heat>=.025 and math.min(8,math.max(1,math.ceil(heat*8))) or 0
    local mask=stain+(stage>0 and 2^(2+stage) or 0)
    if self.knife then mask=stain*(faces==1 and 1 or faces==2 and 8 or faces==0 and 0 or 9) end
    if mask==0 then
        self:dropSurface()
        -- Un refus d'attache concerne l'ancienne entité, jamais celle du prochain coup.
        self.spawns,self.retries,self.retryAt=0,0,0
        self.skipGrip,self.skipImpact,self.useWorld,self.originAt=nil,nil,nil,nil
        if (self.mask or 0)==0 then return end
    end
    if self.surface and not self.entity then return end
    if mask~=0 and self.now<(self.nextFinish or 0) then return end
    if mask~=0 and self.finishReady and self.verifyAt and self.now>=self.verifyAt then
        self.verifyAt=nil
        local ok,ready=pcall(function()
            local current=self:component()
            if current and self.surface then
                if self.binding and self.binding~='world' and self.localP and self.localQ then
                    seatRoot(self.entity,self.localP,self.localQ)
                end
                if tonumber(current.chunkMask)~=mask then
                    current.chunkMask=mask
                    if refresh then pcall(refresh,current) end
                end
            end
            return current and self.visual.ready(current)
        end)
        self.log(('event=katana_finish_ready side=%d source=%s ready=%s'):format(
            self.side,self.source,tostring(ok and ready==true)))
        if ok and ready and self.surface and refresh then
            pcall(function()
                local current=self:component()
                if current then refresh(current) end
            end)
        end
        if ok and not ready and not self.surface then
            -- Un composant présent peut rester sans proxy après un changement
            -- d'apparence. L'éteindre avant de passer au suivi indépendant.
            local cleared=pcall(function()
                local current=self:component()
                if current then
                    current.chunkMask=0
                    if refresh then refresh(current) end
                end
            end)
            if cleared and self:spawnSurface() then return end
            self.finishReady,self.mask=false,nil
        end
    end
    if mask==self.mask then
        if self.now<(self.checkAt or 0) then return end
        -- L'apparence équipée peut remplacer le composant après son premier chargement.
        self.checkAt=self.now+.50
        local present,same=pcall(function()
            local current=self:component()
            return current and tonumber(current.chunkMask)==mask
        end)
        if present and same then return end
        self.finishReady=false
    end
    self.nextFinish=self.now+.075
    local ok,done,why=pcall(function()
        local part,source=self:component()
        if not part then return false,source end
        self.source=source
        local previous=part.chunkMask
        part.chunkMask=mask
        if tonumber(part.chunkMask)~=mask then return false,'mask' end
        -- La première charge avec un masque nul peut laisser le maillage non résident.
        if mask~=0 and not self.finishReady and load then
            local called,res=pcall(load,part,CName.new('default'),false)
            if called and res==true then return true end
        end
        if refresh then
            local called,res=pcall(refresh,part)
            if called and res==true then return true end
        end
        if mask~=0 then part.chunkMask=previous end
        return false,refresh and 'refresh' or 'bridge'
    end)
    if ok and done then
        self.mask,self.refresh,self.finishWarning=mask,refresh,nil
        self.checkAt=self.now+.50
        if not self.finishReady or stage>0 and not self.hot or stain>0 and not self.stained then
            self.log(('event=katana_finish side=%d stain=%d heat=%d source=%s'):format(self.side,stain,stage,self.source))
        end
        if mask~=0 and not self.finishReady and self.visual and self.visual.ready then self.verifyAt=self.now+.50 end
        self.finishReady,self.hot,self.stained=mask~=0,stage>0,stain>0
    else
        local reason=ok and why or tostring(done):gsub('[%c]',' ')
        if mask~=0 and (reason=='component' or reason=='refresh') and not self.surface then
            -- L'ancienne couche portée par l'arme ne doit pas rester visible sous la surface indépendante.
            local hidden=pcall(function()
                local part=self:component()
                if part and tonumber(part.chunkMask)~=0 then
                    part.chunkMask=0
                    if refresh then refresh(part) end
                end
            end)
            if self.fallbackReason~=reason then
                self.fallbackReason=reason
                self.log(('event=katana_finish_fallback side=%d reason=%s hidden=%s'):format(
                    self.side,reason,tostring(hidden)))
            end
            if self:spawnSurface() then return end
        end
        if self.surface and self.now-self.created>.55 then self:dropSurface() end
        self.nextFinish=self.now+.45
        if self.finishWarning~=reason then
            self.finishWarning=reason
            self.log(('event=katana_finish_unavailable side=%d reason=%s'):format(self.side,reason))
        end
    end
end

function K:stain(player,level)
    local value=level>=.05 and math.ceil(level*10) or 0
    -- Second nettoyage après le chiburi : un effet du jeu lancé par le dernier coup peut arriver après le premier.
    local again=value==0 and self.blood==0 and self.recleanAt and self.now>=self.recleanAt
    if self.blood==value and not again then return end
    if again then self.recleanAt=nil
    elseif value==0 and (self.blood or 0)>0 then self.recleanAt=self.now+.35 end
    local ok,sent=pcall(function()
        if value==0 then return player:PCOMantisCleanBladeBlood(self.weapon) end
        return player:PCOMantisSetBladeBlood(self.weapon,value*.1)
    end)
    if ok and sent then self.blood=value end
end

function K:mute(player,seconds)
    local ok,done=pcall(function() return player:PCOKatanaContactGate(self.weapon,seconds) end)
    return ok and done==true
end

function K:clear(player)
    self.paintOwner=nil
    if self.turnHome then self:resetTurn(false) end
    local paint=self.paint
    self:finish(0,0,self.refresh)
    self.paint=paint -- Le rangement peut transférer les traces à la copie plantée.
    if player then self:mute(player,0); self:stain(player,0) end
end

return K
