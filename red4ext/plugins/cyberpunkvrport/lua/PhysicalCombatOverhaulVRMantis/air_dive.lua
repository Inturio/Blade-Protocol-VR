-- Air-dash (plongeon ciblé) VR vers un ennemi en contrebas aux Mantis Blades.
-- Depuis un appui surélevé, un geste plongeant de la main ou une pression
-- du grip avec la lame pointée vers la cible lance le déplacement
-- qui amène V juste à distance de frappe + impact plongeant lourd, sans dégâts de chute ni rotation forcée.
local AirDive = {}

AirDive.MIN_DROP = 1.10          -- m : V doit être au moins 1,10 m au-dessus des pieds de l'ennemi
AirDive.MIN_SUPPORT_DROP = 1.0   -- m : dénivelé entre le dernier appui et l'ennemi, indépendamment du saut
AirDive.MAX_DROP = 18.0          -- m : dénivelé maximal
AirDive.MIN_HORIZ = 0.25         -- m : distance horizontale mini (fonctionne même presque à la verticale)
AirDive.MAX_HORIZ = 11.5         -- m : portée horizontale généreuse en VR
AirDive.SHALLOW_REACH = 3.5      -- m : portée d'un plongeon proche du dénivelé minimum
AirDive.SCAN_RANGE = 13.0        -- m : portée de recherche cible
AirDive.MIN_AIM_DOT = 0.68       -- cos(~47°) : cône de visée casque généreux vers le bas
AirDive.LOCK_HOLD = 0.30         -- s : hystérésis anti-clignotement en l'air
AirDive.LAND_GAP = 0.85          -- m : distance d'arrivée optimale devant le torse de l'ennemi
AirDive.ARRIVE_HORIZ = 1.25      -- m : distance horizontale de déclenchement de l'impact
AirDive.ARRIVE_VERT = 1.15       -- m : écart vertical max à l'impact
AirDive.GRIP_POINT_DOT = 0.60 -- alignement axe lame -> ennemi pour déclenchement à la poignée
AirDive.GESTURE_SPEED = 1.25
AirDive.GESTURE_TRAVEL = .10
AirDive.GESTURE_WINDOW = .24
AirDive.PRESS_WINDOW = .14
AirDive.FREE_DISTANCE = 1.60    -- dash au sol sans cible
AirDive.FREE_FALLBACKS = {1.60, 1.25, 0.90} -- distances de repli si un obstacle réduit le trajet libre
AirDive.CHARGE_HOLD = 0.28      -- s : maintien (gâchette ou grip hors mur) pour armer le départ au relâchement
AirDive.GRIP_CHARGE_HOLD = 0.24 -- s : maintien au grip hors mur (cohérent avec le dash aérien)
AirDive.SEARCH_TIME = 1.20      -- fenêtre de visée après le front d'appui
AirDive.STAGGER_WINDOW = 0.25   -- décalage toléré entre les deux gâchettes au sol
AirDive.THRUST_TRAVEL = 0.072   -- avance nette des mains vers le regard (7,2 cm)
AirDive.THRUST_WINDOW = 0.24    -- fenêtre glissante de mesure de l'impulsion avant
AirDive.THRUST_CONE = 0.35      -- cos(~70°) autour de la direction horizontale du regard
AirDive.FOLD_HOLD = 0.22        -- retenue du rangement pendant la détection d'une poussée avant
AirDive.PRE_WINDOW = 0.095      -- historique pré-appui conservé pour une poussée déjà amorcée
AirDive.GRIP_LEVEL = 0.62        -- mêmes seuils que la prise murale
AirDive.GRIP_RELEASE = 0.42
AirDive.DIVE_TIMEOUT = 0.90      -- s : garde-fou de durée de vol
AirDive.COOLDOWN = 0.85          -- s : délai entre deux plongeons
AirDive.POST_FALL_GRACE = 0.55   -- s : suppression des dégâts/effets de chute après l'atterrissage
AirDive.CONTACT_GRACE = 0.28      -- s : durée du verrou de contacts natif après son dernier rafraîchissement

AirDive.log = function() end

local function finite3(v)
    return v and type(v.x) == 'number' and type(v.y) == 'number' and type(v.z) == 'number'
        and v.x == v.x and v.y == v.y and v.z == v.z
        and math.abs(v.x) < math.huge and math.abs(v.y) < math.huge and math.abs(v.z) < math.huge
end

local function sub(a, b) return {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z} end
local function add(a, b, s) return {x = a.x + b.x * s, y = a.y + b.y * s, z = a.z + b.z * s} end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function len(v) return math.sqrt(dot(v, v)) end
local function unit(v)
    local n = len(v)
    if n > 1e-4 then return {x = v.x / n, y = v.y / n, z = v.z / n}, n end
end
local function v4(v, w) return Vector4.new(v.x, v.y, v.z, w) end

-- Calcule le point d'atterrissage optimal juste devant la cible à hauteur de ses pieds (0,85 m devant).
function AirDive.landingGoal(playerPos, targetPos)
    local dx = targetPos.x - playerPos.x
    local dy = targetPos.y - playerPos.y
    local horiz = math.sqrt(dx * dx + dy * dy)
    local goalX, goalY = targetPos.x, targetPos.y
    if horiz > AirDive.LAND_GAP then
        local scale = (horiz - AirDive.LAND_GAP) / horiz
        goalX = playerPos.x + dx * scale
        goalY = playerPos.y + dy * scale
    elseif horiz > 0.05 then
        local back = (AirDive.LAND_GAP - horiz)
        goalX = playerPos.x - (dx / horiz) * math.min(back, 0.35)
        goalY = playerPos.y - (dy / horiz) * math.min(back, 0.35)
    end
    return {x = goalX, y = goalY, z = targetPos.z + 0.04}
end

-- Évalue un candidat ennemi en contrebas par rapport à la position de V et la visée casque VR.
function AirDive.scoreCandidate(playerPos, headPos, headFwd, targetPos, chestPos, supportZ)
    if not (finite3(playerPos) and finite3(headPos) and finite3(headFwd) and finite3(targetPos)) then
        return nil
    end
    if not supportZ or supportZ - targetPos.z < AirDive.MIN_SUPPORT_DROP then return nil,'support_height' end
    local drop = playerPos.z - targetPos.z
    if drop < AirDive.MIN_DROP or drop > AirDive.MAX_DROP then return nil,'drop' end
    local dx, dy = targetPos.x - playerPos.x, targetPos.y - playerPos.y
    local horiz = math.sqrt(dx * dx + dy * dy)
    local reach = math.min(AirDive.MAX_HORIZ, AirDive.SHALLOW_REACH + (drop - AirDive.MIN_DROP)*1.25)
    if horiz < AirDive.MIN_HORIZ or horiz > reach then return nil,'range' end
    local aimPt = finite3(chestPos) and chestPos or {x = targetPos.x, y = targetPos.y, z = targetPos.z + 1.10}
    local toAim, dist3d = unit(sub(aimPt, headPos))
    if not toAim then return nil end
    local align = dot(headFwd, toAim)
    if align < AirDive.MIN_AIM_DOT then return nil,'aim' end
    return align * 2.0 - dist3d * 0.05, align, drop, horiz, aimPt
end

function AirDive.new(deps)
    local m = {
        deps = deps or {},
        locked = nil,      -- {actor, key, seenAt, chest, drop, horiz}
        active = nil,      -- {actor, key, startedAt, drop, lastGoal}
        scanAt = -10,
        cooldownUntil = -10,
        noFallUntil = -10,
        gesture = {},
        early = {},
        triggerDown = {}, triggerEdge = {}, triggerReady = {}, triggerOwned = {},
        deferredFold = {},
        preHands = {},
        gripFree = {},
        gripDown = {false, false},
        gripReady = {false, false},
        gripPressed = {false, false},
        gripOwned = {false, false},
        contactsUntil = -10,
    }

    local function haptic(self, side, amp, ms)
        if self.deps.hapticPulse then pcall(self.deps.hapticPulse, side - 1, amp, ms) end
    end

    local function playSound(self, player, cueName)
        if self.deps.playSound and player and CName then
            pcall(self.deps.playSound, player, CName.new(cueName))
        end
    end

    local function chestOf(self, actor)
        if self.deps.strikePoint then
            local ok, pt = pcall(self.deps.strikePoint, actor)
            if ok and finite3(pt) then return pt end
        end
        local okP, p = pcall(function() return actor:GetWorldPosition() end)
        if okP and finite3(p) then return {x = p.x, y = p.y, z = p.z + 1.10} end
    end

    local function isEligible(player, actor)
        if not actor then return false,'no_actor' end
        local ok, yes,reason = pcall(function()
            if not (actor:IsA('NPCPuppet') and actor:IsHumanoid()) then return false,'not_npc' end
            if actor:IsDead() or not actor:IsActive() then return false,'inactive' end
            if (type(actor.IsIncapacitated)=='function' and actor:IsIncapacitated())
                or (type(actor.IsRagdolling)=='function' and actor:IsRagdolling()) then return false,'downed' end
            if type(actor.GetRecordID) == 'function' and TDBID and type(TDBID.ToStringDEBUG) == 'function' then
                local rec = TDBID.ToStringDEBUG(actor:GetRecordID())
                if rec == 'Character.q110_tpp_male_v' or rec == 'Character.q110_tpp_female_v'
                    or rec == 'Character.johnny_mirror' then
                    return false,'excluded'
                end
            end
            local attitude=GameObject.GetAttitudeTowards(actor, player)
            if attitude==nil then return false,'no_attitude' end
            if attitude~=EAIAttitude.AIA_Hostile then return false,'not_hostile' end
            return true
        end)
        if not ok then return false,'actor_api' end
        return yes==true,reason
    end

    local function rayClear(self, from, to)
        if self.deps.rayClear then
            local ok, clear = pcall(self.deps.rayClear, from, to)
            return ok and clear == true
        end
        return true
    end

    local function groundScore(pos,eye,forward,feet,chest,locked)
        if not (finite3(feet) and finite3(chest) and finite3(eye) and finite3(forward)) then return end
        local delta=sub(feet,pos)
        if math.abs(delta.z)>.65 then return nil,'height' end
        delta.z=0
        local dist=len(delta)
        local gaze,aim=unit(forward),unit(sub(chest,eye))
        -- Marge au maintien pour ne pas annuler un bond déjà armé au
        -- premier pas du PNJ. Garder au moins 0,43 m de trajet après arrêt.
        if dist<(locked and 1.25 or 1.35) or dist>(locked and 6.30 or 6.00) then
            return nil,'range',nil,dist
        end
        -- Viser le visage ou la ceinture doit rester possible sans exiger
        -- que l'axe du casque traverse exactement le centre de la poitrine.
        if not gaze or not aim then return nil,'aim',nil,dist end
        local projection=dot(sub(chest,eye),gaze)
        local sight={x=chest.x,y=chest.y,z=math.max(chest.z-.45,math.min(chest.z+.55,eye.z+projection*gaze.z))}
        aim=unit(sub(sight,eye)) or aim
        if dot(gaze,aim)<(locked and .72 or .78) then return nil,'aim',nil,dist end
        return dot(gaze,aim)-.005*dist,nil,0,dist,chest
    end

    -- Conserver le refus le plus utile de tout l'appui, même si le dernier
    -- rayon ne rencontre ensuite qu'une partie du décor.
    local missRank={no_actor=0,not_npc=1,actor_api=2,inactive=3,excluded=3,downed=3,
        no_attitude=3,not_hostile=3,tracking=4,height=5,range=6,aim=7,occluded=8}

    local function scanTarget(self, player, playerPos, headPos, headFwd, now, ground,seek)
        local best,bestScore,seen=nil,-1e9,{}
        local miss=seek and seek.miss or 'no_actor'
        local function rejected(reason,dist)
            if (missRank[reason] or 1)>=(missRank[miss] or 1) then
                miss=reason
                if seek then seek.range=dist end
            end
        end
        local function candidate(actor)
            local okId,id=pcall(function() return actor and tostring(actor:GetEntityID().hash) end)
            if not (okId and id) or seen[id] then return end
            local eligible,why=isEligible(player,actor)
            if not eligible then rejected(why); return end
            local okP,feet=pcall(function() return actor:GetWorldPosition() end)
            if not (okP and finite3(feet)) then rejected('tracking'); return end
            seen[id]=true
            local chest=chestOf(self,actor)
            local score,detail,drop,horiz,aimPt=(ground and groundScore or AirDive.scoreCandidate)(
                playerPos,headPos,headFwd,feet,chest,not ground and self.supportZ)
            if not score then
                rejected(detail or 'tracking',horiz)
                return
            end
            if self.locked and self.locked.key==id then score=score+.12 end
            if score>bestScore then
                if not rayClear(self,headPos,aimPt) then rejected('occluded',horiz); return end
                bestScore=score
                best={actor=actor,key=id,seenAt=now,chest=aimPt,drop=drop,horiz=horiz}
            end
        end
        -- En l'air aussi, l'objet visé et le rayon du casque peuvent rester
        -- disponibles alors que la liste des parties de personnage est vide.
        local okLook,look=pcall(function() return Game.GetTargetingSystem():GetLookAtObject(player,true,false) end)
        if okLook then candidate(look) end
        if ground and self.deps.recentTarget then
            local ok,actor=pcall(self.deps.recentTarget)
            if ok and actor then candidate(actor) end
        end
        if self.deps.aimedActor and (ground or not best) then
            local okRay,aimed=pcall(self.deps.aimedActor,headPos,headFwd,ground and 6.30 or AirDive.SCAN_RANGE)
            if okRay then candidate(aimed) end
        end
        if ground and not best and self.deps.bodyRay and finite3(headFwd) and finite3(headPos) then
            -- Le rayon de la tête passe parfois au-dessus des épaules.
            -- Cette seconde requête ne dispense jamais du contrôle de visibilité.
            local ok,actor=pcall(self.deps.bodyRay,headPos,headFwd)
            if ok and actor then candidate(actor) end
        end
        if not (TargetSearchQuery and TargetingSet and TS_TargetPartInfo) then return best,miss end
        local function scanParts(frustum)
            local okQ, parts = pcall(function()
                if frustum and not TargetingSet.Frustum then return end
                local q = TargetSearchQuery.new()
                q.testedSet = frustum and TargetingSet.Frustum or TargetingSet.Complete
                q.maxDistance = ground and 6.5 or AirDive.SCAN_RANGE
                q.filterObjectByDistance = true
                q.includeSecondaryTargets = ground and not frustum or false
                q.ignoreInstigator = true
                local r, p = Game.GetTargetingSystem():GetTargetParts(player, q)
                return p or r
            end)
            if okQ and type(parts)=='table' then
                for _,part in ipairs(parts) do
                    local ok,actor=pcall(function()
                        local comp=TS_TargetPartInfo.GetComponent(part)
                        return comp and comp:GetEntity()
                    end)
                    if ok then candidate(actor) end
                end
            end
        end
        scanParts(false)
        -- Certains PNJ dans le champ du casque n'apparaissent que dans
        -- la requête du finisher. Réappliquer tous les contrôles du bond.
        if ground and not best then scanParts(true) end
        return best,miss
    end

    local function cancelActive(self, player, reason, now)
        if not self.active then return end
        if self.deps.approach and player then
            pcall(self.deps.approach, player, 0, Vector4.new(0, 0, 0, 0))
        end
        local ground=self.active.ground
        self.active = nil
        if not ground then self.noFallUntil = math.max(self.noFallUntil, (now or 0) + 0.45) end
        self.cooldownUntil = math.max(self.cooldownUntil, (now or 0) + 0.40)
        AirDive.log(('event=%s_end reason=%s'):format(ground and 'charged_leap' or 'air_dive',tostring(reason)))
    end

    function m:isActive()
        return self.active ~= nil
    end

    function m:needsNoFall(now)
        return (self.active~=nil and not self.active.ground) or (type(now) == 'number' and now < self.noFallUntil)
    end

    function m:lockedActor()
        return self.locked and self.locked.actor or nil
    end

    local function resetMotion(self)
        self.gesture[1],self.gesture[2]=nil,nil
        self.early[1],self.early[2]=nil,nil
    end

    function m:observe(position, grounded, wallSupport, grips, triggers)
        self.wasGrounded = self.grounded
        self.position = position
        self.airborne = grounded == false
        self.grounded = grounded == true and not wallSupport
        if not finite3(position) then self.supportZ = nil end
        if not self.airborne or wallSupport or not finite3(position) then
            resetMotion(self)
            if not self.active then self.locked=nil end
        end
        if finite3(position) and (grounded == true or wallSupport) then self.supportZ = position.z end
        for side = 1, 2 do
            local index = triggers and triggers[side] or 0
            self.triggerEdge[side] = index >= .55 and self.triggerReady[side] == true
            if index < .35 then
                self.triggerReady[side],self.triggerDown[side],self.triggerOwned[side]=true,false,false
            elseif index >= .55 then
                self.triggerReady[side],self.triggerDown[side]=false,true
            end
            local value = grips[side] or 0
            self.gripFree[side] = value < AirDive.GRIP_RELEASE
            if self.gripFree[side] then self.early[side]=nil end
            self.gripPressed[side] = value >= AirDive.GRIP_LEVEL and self.gripReady[side]
            if value < AirDive.GRIP_RELEASE then
                self.gripReady[side], self.gripDown[side], self.gripOwned[side] = true, false, false
            elseif value >= AirDive.GRIP_LEVEL then
                self.gripReady[side], self.gripDown[side] = false, true
            end
        end
    end

    function m:canAim(now)
        return self.airborne and self.supportZ ~= nil and now >= self.cooldownUntil
    end

    function m:ownsGrip(side)
        return self.gripOwned[side]
    end

    function m:needsChargePose()
        return (self.grounded or self.wasGrounded) and
            (self.charge or self.seeking or self.onset
                or self.triggerEdge[1] or self.triggerEdge[2]
                or self.gripPressed[1] or self.gripPressed[2])
    end

    function m:ownsTrigger(side)
        return self.triggerOwned[side]
    end

    -- L'entrée des deux mains arrive avant la recherche de cible. Conserver
    -- un éventuel geste de rangement le temps de vérifier une poussée avant.
    function m:filterFold(side,action,dt)
        local seek=self.seeking
        if self.triggerOwned[side] or self.active or not self.grounded then
            self.deferredFold[side]=nil
            return action
        end
        local remaining=self.deferredFold[side]
        if not remaining and action=='retract' and (seek and (seek.paired or seek.side==side)
            or self.onset or self.triggerEdge[1] or self.triggerEdge[2]) then remaining=AirDive.FOLD_HOLD end
        if not remaining then return action end
        if self.triggerDown[side] and remaining>0 then
            self.deferredFold[side]=remaining-dt
            return nil
        end
        self.deferredFold[side]=nil
        if seek and (seek.paired or seek.side==side) then
            local firstBest=seek.first and seek.first.best or 0
            local otherBest=seek.other and seek.other.best or 0
            local sideBest=(side==seek.side) and firstBest or otherBest
            if seek.armed or sideBest>=.045 then
                AirDive.log(('event=charged_leap_fold_suppressed side=%d first_cm=%.1f second_cm=%.1f'):format(
                    side,firstBest*100,otherBest*100))
                if not seek.armed then self.seeking=nil end
                return nil
            end
            AirDive.log(('event=charged_leap_fold side=%d first_cm=%.1f second_cm=%.1f'):format(
                side,firstBest*100,otherBest*100))
            self.seeking=nil
        end
        return 'retract'
    end

    function m:protectsContacts(now)
        return self.active ~= nil or now < self.contactsUntil
    end

    function m:cancel(player, reason, now)
        self.deferredFold={}
        self.onset=nil
        self.preHands={}
        resetMotion(self)
        self.charge,self.seeking=nil,nil
        cancelActive(self, player, reason or 'clear', now)
        self.locked = nil
    end

    function m:clear(player, reason, now)
        self:cancel(player, reason, now)
        self.position, self.supportZ, self.airborne, self.grounded = nil, nil, false, false
        for side = 1, 2 do
            self.triggerReady[side],self.triggerEdge[side],self.triggerOwned[side],self.triggerDown[side]=false,false,false,false
            self.gripReady[side], self.gripDown[side], self.gripPressed[side], self.gripOwned[side] = false, false, false, false
        end
    end

    local function deliverArrival(self, player, act, weapon, deployed, now)
        if self.deps.approach and player then
            pcall(self.deps.approach, player, 0, Vector4.new(0, 0, 0, 0))
        end
        local actor = act.actor
        local chest = chestOf(self, actor) or act.lastChest
        local impactCode = 0
        if actor and player and finite3(chest) then
            local okI, code = pcall(function()
                if act.ground then return player:PCOMantisLeapImpact(actor,v4(chest,1),weapon) end
                return player:PCOMantisAirDiveImpact(actor, v4(chest, 1), weapon)
            end)
            if okI and type(code) == 'number' then impactCode = code end
        end
        if act.ground then
            self.active,self.locked=nil,nil
            self.cooldownUntil=now+AirDive.COOLDOWN
            if impactCode==1 then
                haptic(self,act.side,.94,90)
                if self.deps.onImpact then pcall(self.deps.onImpact,actor,act.key,chest,0,impactCode,now) end
                if self.deps.onBloodGain then pcall(self.deps.onBloodGain,act.side,.55,now,actor) end
            end
            AirDive.log(('event=charged_leap_impact side=%d code=%d'):format(act.side,impactCode))
            return true
        end
        if actor and self.deps.onImpact and finite3(chest) then
            pcall(self.deps.onImpact, actor, act.key, chest, act.drop, impactCode, now)
        end
        for side = 1, 2 do
            if deployed and deployed[side] then
                haptic(self, side, 0.95, 110)
                if self.deps.onBloodGain then pcall(self.deps.onBloodGain, side, 0.75, now, actor) end
            end
        end
        playSound(self, player, 'w_cyb_finisher_mantis01_hit_final')
        if self.deps.bloodFx and finite3(chest) then
            pcall(self.deps.bloodFx, chest, {x = 0, y = 0, z = -1}, actor)
        end
        self.active = nil
        self.locked = nil
        self.noFallUntil = math.max(self.noFallUntil, now + AirDive.POST_FALL_GRACE)
        self.cooldownUntil = now + AirDive.COOLDOWN
        AirDive.log(('event=air_dive_impact drop_m=%.2f code=%d'):format(act.drop or 0, impactCode))
        return true
    end

    -- Mesurer la main dans le repère du corps. Une chute ou un pivot du
    -- poignet seul ne doit jamais lancer un déplacement automatique.
    local function plungeSide(self,ctx,chest,deployed)
        local now=ctx.now
        for side=1,2 do
            local blade=deployed[side] and self.gripFree[side] and ctx.blades and ctx.blades[side]
            if blade and self.deps.handFree and not self.deps.handFree(side,ctx.hybrid) then blade=nil end
            local old=self.gesture[side]
            self.gesture[side]=nil
            if blade and finite3(blade.base) and finite3(blade.tip) and finite3(chest)
                and (not blade.wrist or (finite3(blade.wrist) and (not blade.wrist.w or blade.wrist.w>.5))) then
                local point=blade.wrist or blade.base
                local to=unit(sub(chest,blade.base))
                local axis=unit(sub(blade.tip,blade.base))
                local cur={at=now,key=self.locked.key,native=ctx.weapon~=nil,wrist=blade.wrist~=nil,
                    hand=sub(point,self.position),tip=sub(blade.tip,self.position)}
                self.gesture[side]=cur
                local dt=old and now-old.at
                if old and old.key==cur.key and old.native==cur.native and old.wrist==cur.wrist
                    and dt>.001 and dt<=.10 and to and axis and dot(axis,to)>=AirDive.GRIP_POINT_DOT then
                    local move=sub(cur.hand,old.hand)
                    local direction,travel=unit(move)
                    local advance=dot(sub(cur.tip,old.tip),to)
                    if direction and travel/dt>=AirDive.GESTURE_SPEED and travel/dt<=10 and travel<.30
                        and dot(direction,to)>=.55 and advance>.002 and move.z<-.002 then
                        local keep=old.start and now-old.start<=AirDive.GESTURE_WINDOW
                        cur.start=keep and old.start or old.at
                        cur.travel=(keep and old.travel or 0)+dot(move,to)
                        cur.down=(keep and old.down or 0)-move.z
                        -- Un geste très rapide peut tenir sur une seule image.
                        -- Dans ce cas, exiger la même impulsion sur la pointe.
                        local coherent=advance>=.085 and advance<=.32 and math.abs(advance-cur.travel)<=.09
                        if (keep or coherent) and cur.travel>=AirDive.GESTURE_TRAVEL and cur.down>=.035 then
                            return side
                        end
                    end
                end
            end
        end
    end

    local function gripSide(self, chest, blades, deployed, now, priorKey)
        if not finite3(chest) then return nil end
        for side = 1, 2 do
            local early=self.early[side]
            self.early[side]=nil
            -- Un appui neuf est valable dès la première image du verrou.
            -- Un changement de cible pendant l'appui ne le transfère pas.
            local pressed=self.gripPressed[side] and (not priorKey or priorKey==self.locked.key)
                or early and now>=early and now-early<=AirDive.PRESS_WINDOW
            local cur = pressed and deployed[side] and blades and blades[side]
            if cur and finite3(cur.base) and finite3(cur.tip) then
                local toTarget = unit(sub(chest, cur.base))
                local axis = unit(sub(cur.tip, cur.base))
                if axis and toTarget and dot(axis, toTarget) >= AirDive.GRIP_POINT_DOT then return side end
            end
        end
    end

    -- Essai casque du 10 décembre : deux cibles verrouillées, aucun plongeon, et rien au journal. Chaque nouvel appui
    -- en l'air qui ne lance pas le plongeon dit pourquoi (un appui = une ligne).
    local function pressedSide(self, deployed)
        for side = 1, 2 do
            if self.gripPressed[side] and deployed[side] then return side end
        end
    end

    local function ignored(self, side, reason, extra)
        AirDive.log(('event=air_dive_grip_ignored side=%d reason=%s'):format(side, reason) .. (extra or ''))
    end

    local function bestAim(self, chest, blades, deployed)
        local best
        for side = 1, 2 do
            local cur = deployed[side] and blades and blades[side]
            if cur and finite3(cur.base) and finite3(cur.tip) and finite3(chest) then
                local toTarget, axis = unit(sub(chest, cur.base)), unit(sub(cur.tip, cur.base))
                if toTarget and axis then best = math.max(best or -1, dot(axis, toTarget)) end
            end
        end
        return best
    end

    local function muteContacts(self, now)
        if not self.deps.muteContacts then return false end
        local ok, muted = pcall(self.deps.muteContacts, true)
        if not ok or muted ~= true then return false end
        self.contactsUntil = now + AirDive.CONTACT_GRACE
        return true
    end

    -- Le bond au sol utilise sa propre impulsion (9/2), jamais le
    -- plongeon (8). Recalculer le trajet et la portée avant chaque commande.
    local function groundPath(self,player,target)
        local p=self.position
        local delta=sub(target,p)
        if math.abs(delta.z)>.65 then return end
        delta.z=0
        local dist=len(delta)
        local dir=unit(delta)
        local travel=math.max(0,dist-.90)
        if not dir or dist>6.30 or not self.deps.pathClear
            or not self.deps.pathClear(player,dir,travel) then return end
        return {x=dir.x*travel,y=dir.y*travel,z=0},dist
    end

    local function wristOf(ctx,side)
        local raw=ctx.raw and ctx.raw[side]
        if ctx.raw then
            if finite3(raw) and (not raw.w or raw.w>=.5) then return raw end
            return
        end
        local blade=ctx.blades and ctx.blades[side]
        local wrist=blade and (blade.wrist or blade.base)
        if finite3(wrist) and (not wrist.w or wrist.w>=.5) then return wrist end
    end

    local function triggerSide(self,deployed)
        for side=1,2 do
            if deployed[side] and self.triggerEdge[side] and
                (not deployed[3-side] or self.triggerDown[3-side]) then return side end
        end
    end

    local function gripGroundSide(self,deployed)
        for side=1,2 do
            if deployed[side] and self.gripPressed[side] then return side end
        end
    end

    -- Mouvement des poignets relatif au joueur. Une course, une rotation
    -- latérale ou une reprise du suivi ne constituent pas une impulsion.
    -- Mesurer la course nette sur 240 ms dans un cône de 60° autour du regard.
    local function advanceHand(track,hand,aim,at)
        local samples=track.samples
        local last=samples[#samples]
        if last and at==last.at then
            samples[#samples]=nil
            last=samples[#samples]
        end
        local dt=last and at-last.at
        if last and (dt<0 or dt>.125 or len(sub(hand,last.hand))>=math.min(.36,dt*11)) then
            samples={}
            track.samples,track.untilTime=samples,nil
            last=nil
        end
        while #samples>=36 or #samples>0 and at-samples[1].at>AirDive.THRUST_WINDOW do table.remove(samples,1) end
        local best=0
        for _,p in ipairs(samples) do
            local motion=sub(hand,p.hand)
            local distance=len(motion)
            local forward=dot(motion,aim)
            track.raw=math.max(track.raw,distance)
            if forward>=AirDive.THRUST_CONE*distance then best=math.max(best,forward) end
        end
        track.best=math.max(track.best,best)
        if last and best>=AirDive.THRUST_TRAVEL and dot(sub(hand,last.hand),aim)>=-.004 then
            track.untilTime=at+.18
        end
        samples[#samples+1]={at=at,hand=hand}
        return track.untilTime
    end

    local function recordPreHands(self,pos,raw,now)
        if not (raw and finite3(pos)) then return end
        local h1,h2=raw[1],raw[2]
        if not (finite3(h1) or finite3(h2)) then return end
        local buf=self.preHands
        local last=buf[#buf]
        if last and now<last.at then
            buf={}
            self.preHands=buf
        elseif last and now==last.at then
            buf[#buf]=nil
        end
        while #buf>=16 or (#buf>0 and now-buf[1].at>AirDive.STAGGER_WINDOW+.04) do
            table.remove(buf,1)
        end
        buf[#buf+1]={at=now,body={x=pos.x,y=pos.y,z=pos.z},
            h1=finite3(h1) and {x=h1.x,y=h1.y,z=h1.z} or nil,
            h2=finite3(h2) and {x=h2.x,y=h2.y,z=h2.z} or nil}
    end

    local function recordImpulse(charge,hand,second,aim,at)
        charge.first=charge.first or {samples={},raw=0,best=0}
        charge.forwardUntil=advanceHand(charge.first,hand,aim,at)
        if charge.paired then
            charge.other=charge.other or {samples={},raw=0,best=0}
            charge.secondUntil=advanceHand(charge.other,second,aim,at)
        end
        charge.at=at
    end

    local function measure(charge)
        local first=charge and charge.first
        local other=charge and charge.other
        return (' first_cm=%.1f second_cm=%.1f raw_cm=%.1f/%.1f samples=%d input=%s'):format(
            first and first.best*100 or 0,other and other.best*100 or 0,
            first and first.raw*100 or 0,other and other.raw*100 or 0,first and #first.samples or 0,
            charge and (charge.raw and 'controller' or 'wrist') or 'none')
    end

    local function pushed(state,now)
        return state.forwardUntil and state.forwardUntil>=now and
            (not state.paired or state.secondUntil and state.secondUntil>=now)
    end

    local function reserve(self,state)
        local side=state.side
        if state.button=='grip' then
            self.gripOwned[side]=true
            if state.paired then self.gripOwned[3-side]=true end
            return
        end
        self.triggerOwned[side],self.deferredFold[side]=true,nil
        if state.paired then self.triggerOwned[3-side],self.deferredFold[3-side]=true,nil end
    end

    local function buttonHeld(self,state,side,paired)
        local other=3-side
        if state and state.button=='grip' then
            return self.gripDown[side]==true and (not paired or self.gripDown[other]==true)
        end
        return self.triggerDown[side]==true and (not paired or self.triggerDown[other]==true)
    end

    local function launch(self,ctx,charge,disp,dist,chest,pathDetail,source)
        local side,paired,other=charge.side,charge.paired,3-charge.side
        local now,player,pos=ctx.now,ctx.player,self.position
        if not disp then
            AirDive.log('event=charged_leap_refused reason=path'
                ..(pathDetail and (' detail='..tostring(pathDetail)) or '')..measure(charge))
            return
        end
        if not muteContacts(self,now) then AirDive.log('event=charged_leap_refused reason=contacts'); return end
        local ok,phase=pcall(self.deps.approach,player,9,v4(disp,side))
        if not ok or phase~=1 then
            AirDive.log('event=charged_leap_refused reason=movement phase='..tostring(phase))
            return
        end
        self.active={actor=charge.actor,key=charge.key,side=side,nativeWeapon=ctx.weapon~=nil,ground=true,
            startedAt=now,lastChest=chest,origin=pos,free=not charge.actor,distance=dist}
        if type(player.PCOMantisLeapCost)=='function' then player:PCOMantisLeapCost(dist) end
        haptic(self,side,.58,48)
        if paired then haptic(self,other,.58,48) end
        AirDive.log(('event=charged_leap_start source=%s range=%.2f mode=%s btn=%s'):format(
            source or 'thrust',dist,charge.actor and 'target' or 'free',charge.button or 'trigger')..measure(charge))
        return charge.actor
    end

    local function launchFree(self,ctx,state,gaze,aim,source)
        local chosen,pathWhy
        if finite3(gaze) and math.abs(gaze.z)<.88 and aim and self.deps.pathClear then
            for _,dist in ipairs(AirDive.FREE_FALLBACKS) do
                local okClear,why=self.deps.pathClear(ctx.player,aim,dist,true)
                if okClear then chosen=dist; break end
                pathWhy=pathWhy or why
            end
        else
            pathWhy=not aim and 'aim' or 'pitch'
        end
        return launch(self,ctx,state,chosen and add({x=0,y=0,z=0},aim,chosen),chosen or AirDive.FREE_DISTANCE,nil,pathWhy,source)
    end

    local function armCharge(self,state,now)
        local hold = state.button=='grip' and AirDive.GRIP_CHARGE_HOLD or AirDive.CHARGE_HOLD
        if state.armed or now-state.start<hold then return end
        state.armed=true
        reserve(self,state)
        local amp,ms=state.actor and .44 or .34, state.actor and 34 or 28
        haptic(self,state.side,amp,ms)
        if state.paired or (state.button=='grip' and self.gripDown[3-state.side]) then haptic(self,3-state.side,amp,ms) end
        AirDive.log(('event=charged_leap_armed side=%d btn=%s triggers=%d mode=%s'):format(
            state.side,state.button or 'trigger',state.paired and 2 or 1,state.actor and 'target' or 'free'))
    end

    local function chargeLeap(self,ctx,deployed)
        local now,player,pos=ctx.now,ctx.player,self.position
        local charge,seek=self.charge,self.seeking
        self.charge,self.seeking=nil,nil
        local activeState=charge or seek
        local side,btn,solo
        if activeState then
            side,btn,solo=activeState.side,activeState.button or 'trigger',activeState.solo
        else
            side=triggerSide(self,deployed)
            if side then
                btn='trigger'
            elseif ctx.allowGripDash then
                side=gripGroundSide(self,deployed)
                if side then btn,solo='grip',true end
            end
        end
        local onset=self.onset
        self.onset=nil
        if not side and onset and onset.btn=='trigger' and self.triggerDown[onset.side]
            and not self.triggerDown[3-onset.side] and now-onset.at>=AirDive.STAGGER_WINDOW
            and not self.deferredFold[onset.side] then
            -- Maintien volontaire d'une seule gâchette (comme l'attaque chargée native RT) même avec deux lames sorties.
            side,btn,solo=onset.side,'trigger',true
        end
        if not side then
            if ctx.leap and ctx.raw and self.grounded then recordPreHands(self,pos,ctx.raw,now) end
            -- Conserver le début du geste entre deux appuis décalés (jusqu'à 250 ms).
            -- Si la seconde gâchette n'arrive pas, bascule en charge à une seule gâchette après STAGGER_WINDOW.
            if ctx.leap and deployed[1] and deployed[2] and self.grounded and finite3(pos) then
                if self.triggerEdge[1] or self.triggerEdge[2] then
                    self.onset={at=now,body=pos,raw=ctx.raw,side=self.triggerEdge[1] and 1 or 2,btn='trigger'}
                elseif onset and self.triggerDown[onset.side] and now-onset.at<AirDive.STAGGER_WINDOW then
                    self.onset=onset
                end
            end
            return
        end
        local function refused(reason)
            local state=charge or seek
            local elapsed=state and now-state.start or 0
            AirDive.log(('event=charged_leap_refused side=%d reason=%s btn=%s elapsed_ms=%.0f scans=%d detail=%s range_m=%.2f'):format(
                side,reason,btn or 'trigger',elapsed*1000,seek and seek.scans or 0,seek and seek.miss or 'none',charge and charge.horiz or seek and seek.range or -1)..measure(state))
        end
        if not ctx.leap then return end
        if not deployed[side] or not (ctx.weapon or ctx.hybrid) then return refused('equipment') end
        local other=3-side
        local paired=not solo and not ctx.hybrid and btn=='trigger' and deployed[other]==true
        if activeState and activeState.paired~=paired then return refused('equipment') end
        if not self.grounded or not finite3(pos) or now<self.cooldownUntil then return refused('support_or_cooldown') end
        if not self.deps.approach then return refused('api') end
        if self.deps.handFree then
            local free,why=self.deps.handFree(side,ctx.hybrid,true,btn)
            if free and paired then free,why=self.deps.handFree(other,false,true,btn) end
            if not free then return refused(why or 'busy') end
        end
        local gaze=ctx.headFwd
        local aim=finite3(gaze) and unit({x=gaze.x,y=gaze.y,z=0})
        if not buttonHeld(self,activeState or {button=btn},side,paired) then
            local state=charge or seek
            if not (state and state.armed) then return refused('released') end
            if now-state.start>4.5 or now<state.start then return refused('timeout') end
            if charge then
                if not isEligible(player,charge.actor) then return refused('target') end
                local feet=charge.actor:GetWorldPosition()
                local chest=chestOf(self,charge.actor)
                local score,reason=groundScore(pos,ctx.headPos,ctx.headFwd,feet,chest,true)
                if not score then return refused(reason or 'tracking') end
                if not rayClear(self,ctx.headPos,chest) then return refused('occluded') end
                local disp,dist=groundPath(self,player,feet)
                return launch(self,ctx,charge,disp,dist,chest,nil,'release')
            end
            local found=scanTarget(self,player,pos,ctx.headPos,ctx.headFwd,now,true,seek)
            if found and type(player.PCOMantisLeapImpact)=='function' then
                local feet=found.actor:GetWorldPosition()
                local chest=chestOf(self,found.actor)
                local disp,dist=groundPath(self,player,feet)
                if disp then
                    found.side,found.paired,found.button,found.solo=side,paired,seek.button,seek.solo
                    found.raw,found.first,found.other=seek.raw,seek.first,seek.other
                    return launch(self,ctx,found,disp,dist,chest,nil,'release')
                end
            end
            return launchFree(self,ctx,seek,gaze,aim,'release')
        end
        local wrist=wristOf(ctx,side)
        local second=paired and wristOf(ctx,other)
        if not charge then
            if not seek then
                local startAt=(solo and btn=='trigger' and onset and onset.at) or now
                seek={side=side,start=startAt,next=now,paired=paired,button=btn,solo=solo,raw=ctx.raw~=nil}
                -- Reprendre l'élan déjà amorcé entre les deux gâchettes (ou juste avant l'appui)
                -- depuis l'historique glissant pour éviter de perdre les premières images rapides.
                local raw,at,body=ctx.previousRaw,ctx.previousAt,ctx.previousBody
                local staggered=paired and onset and onset.side==other and now>onset.at and now-onset.at<=AirDive.STAGGER_WINDOW
                if staggered then
                    raw,at,body=onset.raw,onset.at,onset.body
                    seek.stagger=(now-at)*1000
                end
                local seeded=false
                if ctx.raw and aim and #self.preHands>0 then
                    local since=staggered and onset.at or (now-AirDive.PRE_WINDOW)
                    for _,sample in ipairs(self.preHands) do
                        if sample.at>=since-1e-4 and sample.at<now then
                            local a=side==1 and sample.h1 or sample.h2
                            local b=paired and (other==1 and sample.h1 or sample.h2) or nil
                            if a and (not paired or b) then
                                recordImpulse(seek,sub(a,sample.body),b and sub(b,sample.body),aim,sample.at)
                                seeded=true
                            end
                        end
                    end
                end
                if not seeded and raw and ctx.raw and at and now>at and now-at<=AirDive.STAGGER_WINDOW and finite3(body) then
                    local function preceding(id,current)
                        if not (finite3(raw[id]) and finite3(current)) then return end
                        local p=sub(current,pos)
                        local diff=sub(p,sub(raw[id],body))
                        local dist=len(diff)
                        if dist>math.min(.32,11*(now-at)) then return end
                        return add(p,diff,-math.min(1,.10/math.max(.001,dist)))
                    end
                    local a,b=preceding(side,wrist),paired and preceding(other,second)
                    if aim and a and (not paired or b) then
                        recordImpulse(seek,a,b,aim,at)
                    end
                end
            end
            local limit=seek.armed and 4.5 or AirDive.SEARCH_TIME
            if now-seek.start>limit or now<seek.start then
                return refused(seek.scans and 'no_target' or 'tracking')
            end
            -- Mesurer les mains avant le scan, dans le sens du regard au sol.
            if not wrist or paired and not second or not aim or seek.raw~=(ctx.raw~=nil) then
                seek.first,seek.other,seek.forwardUntil,seek.secondUntil=nil,nil,nil,nil
                seek.raw=ctx.raw~=nil
                self.seeking=seek
                return
            end
            recordImpulse(seek,sub(wrist,pos),second and sub(second,pos),aim,now)
            if pushed(seek,now) then reserve(self,seek) end
            armCharge(self,seek,now)
            if now<seek.next and not pushed(seek,now) then self.seeking=seek;return end
            seek.scans=(seek.scans or 0)+1
            charge,seek.miss=scanTarget(self,player,pos,ctx.headPos,ctx.headFwd,now,true,seek)
            if not charge then
                if pushed(seek,now) then
                    return launchFree(self,ctx,seek,gaze,aim,'thrust')
                end
                seek.next=now+.06
                self.seeking=seek
                return
            end
            if type(player.PCOMantisLeapImpact)~='function' then return refused('api') end
            charge.side,charge.start,charge.at=side,seek.start,now
            charge.paired,charge.raw,charge.armed=paired,seek.raw,seek.armed
            charge.button,charge.solo=seek.button,seek.solo
            charge.first,charge.other=seek.first,seek.other
            charge.forwardUntil,charge.secondUntil=seek.forwardUntil,seek.secondUntil
            reserve(self,charge)
            charge.ready=true
            haptic(self,side,.28,24)
            if paired then haptic(self,other,.28,24) end
            AirDive.log(('event=charged_leap_ready side=%d btn=%s triggers=%d range=%.2f input=%s stagger_ms=%.0f'):format(
                side,btn or 'trigger',paired and 2 or 1,charge.horiz,charge.raw and 'controller' or 'wrist',seek.stagger or 0))
        end
        if charge.raw~=(ctx.raw~=nil) then return refused('tracking_source') end
        if not wrist or paired and not second then return refused('tracking') end
        local hand=sub(wrist,pos)
        local secondHand=second and sub(second,pos)
        local elapsed=now-charge.start
        local dt=now-charge.at
        if elapsed>4.5 or dt>.15 or dt<0 then return refused('timeout') end
        if not isEligible(player,charge.actor) then return refused('target') end
        local feet=charge.actor:GetWorldPosition()
        local chest=chestOf(self,charge.actor)
        local score,reason=groundScore(pos,ctx.headPos,ctx.headFwd,feet,chest,true)
        if not score then return refused(reason or 'tracking') end
        if not rayClear(self,ctx.headPos,chest) then return refused('occluded') end
        if not aim then return refused('aim') end
        if not seek then recordImpulse(charge,hand,secondHand,aim,now) end
        armCharge(self,charge,now)
        if not pushed(charge,now) then
            self.charge=charge
            return charge.actor
        end
        local disp,dist=groundPath(self,player,feet)
        return launch(self,ctx,charge,disp,dist,chest,nil,'thrust')
    end

    local function followLeap(self,ctx,act,feet)
        local player,now=ctx.player,ctx.now
        local function stop(reason)
            cancelActive(self,player,reason,now)
            return false,nil
        end
        if not ctx.leap then return stop(ctx.dodging and 'dodge' or 'disabled') end
        if not ctx.deployed[act.side] then return stop('blade') end
        if not act.free and not isEligible(player,act.actor) then return stop('target') end
        local shift=sub(self.position,act.origin)
        if len(shift)>5.80 then return stop('travel') end
        -- Le déplacement horizontal remplace aussi le déplacement vertical.
        -- IsOnGround peut disparaître dès la deuxième image de l'élan.
        if self.grounded then act.lastSupport=now else
            local supported=self.deps.support and self.deps.support(player)
            if supported then act.lastSupport=now end
            if not self.airborne or shift.z<-.25 or shift.z>.45 or not supported and
                (math.abs(shift.z)>.085 or now-(act.lastSupport or act.startedAt)>.075) then
                return stop(('support dz=%.3f elapsed_ms=%.0f'):format(shift.z,(now-act.startedAt)*1000))
            end
            if not act.supported then
                act.supported=true
                AirDive.log(('event=charged_leap_floor dz=%.3f'):format(shift.z))
            end
        end
        if act.free then
            if len(shift)>act.distance+.28 or shift.z<-.30 or shift.z>.55 then return stop('travel') end
            -- W=0, destination fixe. Pas de retarget ni d'impact fictif.
            local ok,phase=pcall(self.deps.approach,player,2,v4({x=0,y=0,z=0},0))
            if ok and phase==1 then return true,nil end
            if not ok or phase~=2 then return stop('blocked') end
            local sampled,actual=pcall(function() return player:GetWorldPosition() end)
            if sampled and finite3(actual) then shift=sub(actual,act.origin) end
            local moved=math.sqrt(shift.x*shift.x+shift.y*shift.y)
            cancelActive(self,player,'free_arrived',now)
            self.cooldownUntil=now+AirDive.COOLDOWN
            AirDive.log(('event=charged_leap_free travel_m=%.2f'):format(moved))
            return false,nil
        end
        local disp,dist=groundPath(self,player,feet)
        if not disp or not finite3(act.lastChest) or not rayClear(self,add(self.position,{x=0,y=0,z=1},1.2),act.lastChest) then
            return stop('obstacle')
        end
        local ok,phase=pcall(self.deps.approach,player,2,v4(disp,1))
        if not ok or (phase~=1 and phase~=2) then return stop('blocked') end
        if dist<=1.00 or (phase==2 and dist<=1.17) then
            deliverArrival(self,player,act,ctx.weapon,ctx.deployed,now)
            return false,nil
        end
        if phase==2 then return stop('out_of_range') end
        return true,act.actor
    end

    -- ctx = {player, weapon, headPos, headFwd, blades, deployed, climbing, enabled, leap, now}
    function m:update(ctx)
        local now = ctx and ctx.now or 0
        local player = ctx and ctx.player
        if not (player and ctx.enabled ~= false) or ctx.climbing then
            self.deferredFold[1],self.deferredFold[2],self.onset=nil,nil,nil
            self.charge,self.seeking=nil,nil
            if self.active then cancelActive(self, player, ctx.climbing and 'climb' or 'disabled', now) end
            self.locked = nil
            resetMotion(self)
            return false, nil
        end

        local deployed = ctx.deployed or {false, false}
        local anyBlade = deployed[1] == true or deployed[2] == true
        local playerPos = self.position

        -- 1. Suivi du plongeon actif (mode 8 C++ + retarget dynamique en vol).
        if self.active then
            local act = self.active
            if act.nativeWeapon ~= (ctx.weapon ~= nil) then
                cancelActive(self, player, 'weapon_changed', now)
                return false, nil
            end
            if not anyBlade or not finite3(playerPos) or now - act.startedAt > AirDive.DIVE_TIMEOUT then
                cancelActive(self, player, not anyBlade and 'blade_stowed' or 'timeout', now)
                return false, nil
            end
            if act.free then
                if not muteContacts(self,now) then
                    cancelActive(self,player,'contact_gate',now)
                    return false,nil
                end
                return followLeap(self,ctx,act)
            end
            local okAlive, alive = pcall(function() return act.actor and not act.actor:IsDead() and act.actor:IsActive() end)
            if not (okAlive and alive) then
                cancelActive(self, player, 'target_lost', now)
                return false, nil
            end
            if not muteContacts(self, now) then
                cancelActive(self, player, 'contact_gate', now)
                return false, nil
            end
            local okTp, tPos = pcall(function() return act.actor:GetWorldPosition() end)
            if not (okTp and finite3(tPos)) then
                cancelActive(self, player, 'target_pos', now)
                return false, nil
            end
            act.lastChest = chestOf(self, act.actor) or act.lastChest
            if act.ground then return followLeap(self,ctx,act,tPos) end
            local dx, dy = tPos.x - playerPos.x, tPos.y - playerPos.y
            local horiz = math.sqrt(dx * dx + dy * dy)
            local dz = math.abs(playerPos.z - tPos.z)
            if horiz <= AirDive.ARRIVE_HORIZ and dz <= AirDive.ARRIVE_VERT then
                deliverArrival(self, player, act, ctx.weapon, deployed, now)
                return false, nil
            end
            local goal = AirDive.landingGoal(playerPos, tPos)
            local disp = sub(goal, playerPos)
            local okP, phase = pcall(self.deps.approach, player, 2, v4(disp, 1))
            if not okP or phase == 3 or phase == 0 then
                cancelActive(self, player, phase == 3 and 'blocked' or 'ended', now)
                return false, nil
            elseif phase == 2 then
                deliverArrival(self, player, act, ctx.weapon, deployed, now)
                return false, nil
            end
            return true, act.actor
        end

        -- Le signal IsOnGround peut manquer dès l'appui. Confirmer l'appui
        -- par une sonde au pied, seulement à la hauteur du dernier sol connu.
        if self.airborne and not self.grounded and ctx.leap and self.deps.support
            and (self.charge or self.seeking or self.wasGrounded and triggerSide(self,deployed))
            and self.supportZ and finite3(playerPos) and math.abs(playerPos.z-self.supportZ)<=.10
            and self.deps.support(player) then
            self.grounded=true
        end
        if self.grounded then
            local actor=chargeLeap(self,ctx,deployed)
            return self.active~=nil,actor
        end
        self.onset=nil
        self.preHands={}
        local lost=self.charge or self.seeking
        if lost then
            AirDive.log(('event=charged_leap_refused side=%d reason=support elapsed_ms=%.0f'):format(
                lost.side,(now-lost.start)*1000))
        end
        self.charge,self.seeking=nil,nil
        -- 2. Hors vol actif : exige d'être en l'air avec au moins une lame Mantis déployée.
        if not (self:canAim(now) and anyBlade and finite3(playerPos) and finite3(ctx.headPos) and finite3(ctx.headFwd)) then
            local side = self.airborne and pressedSide(self, deployed)
            if side then
                ignored(self, side, self.supportZ == nil and 'no_support' or now < self.cooldownUntil and 'cooldown'
                    or 'no_pose')
            end
            self.locked = nil
            resetMotion(self)
            return false, nil
        end

        for side=1,2 do
            if (self.gripPressed[side] or self.early[side]) and
                (not ctx.hybrid and not self.gripFree[3-side] or
                 self.deps.handFree and not self.deps.handFree(side,ctx.hybrid)) then
                self.gripPressed[side],self.early[side]=false,nil
            end
        end

        -- 3. Recherche / maintien de la cible en contrebas (toutes les 85 ms).
        local priorKey = self.locked and self.locked.key
        if now - self.scanAt >= 0.085 or (not priorKey and pressedSide(self,deployed)) then
            self.scanAt = now
            local found,miss = scanTarget(self, player, playerPos, ctx.headPos, ctx.headFwd, now)
            self.scanMiss=miss
            if found then
                local isNew = not self.locked or self.locked.key ~= found.key
                self.locked = found
                if isNew then
                    for s = 1, 2 do
                        if deployed[s] then haptic(self, s, 0.22, 22) end
                    end
                    AirDive.log(('event=air_dive_lock drop_m=%.2f horiz_m=%.2f'):format(found.drop, found.horiz))
                end
            elseif self.locked and (now - self.locked.seenAt > AirDive.LOCK_HOLD or not isEligible(player, self.locked.actor)) then
                self.locked = nil
            end
        end

        if not self.locked then
            local side = pressedSide(self, deployed)
            self.gesture[1],self.gesture[2]=nil,nil
            if side then
                self.early[side]=now
                ignored(self,side,'no_lock',(' buffered_ms=%d detail=%s'):format(AirDive.PRESS_WINDOW*1000,self.scanMiss or 'none'))
            end
            return false, nil
        end

        -- Met à jour la position temps réel du buste verrouillé pour le geste.
        local liveChest = chestOf(self, self.locked.actor)
        if liveChest then self.locked.chest = liveChest end

        -- Appui après verrou ou juste avant le prochain balayage aérien.
        local trigSide = gripSide(self,liveChest,ctx.blades,deployed,now,priorKey)
        local pressed = not trigSide and pressedSide(self, deployed)
        if pressed then
            local aim = bestAim(self, liveChest, ctx.blades, deployed)
            ignored(self, pressed, priorKey and priorKey ~= self.locked.key and 'lock_changed' or 'aim',
                (' aim_dot=%s need=%.2f'):format(aim and ('%.2f'):format(aim) or 'nil', AirDive.GRIP_POINT_DOT))
        end
        local source=trigSide and 'grip' or 'plunge_gesture'
        if not trigSide then
            if (deployed[1] and not self.gripFree[1]) or (deployed[2] and not self.gripFree[2]) then
                self.gesture[1],self.gesture[2]=nil,nil
            else
                trigSide=plungeSide(self,ctx,liveChest,deployed)
            end
        end
        if trigSide and self.deps.approach then
            resetMotion(self)
            local lock = self.locked
            local okTp, tPos = pcall(function() return lock.actor:GetWorldPosition() end)
            local score, _, drop, horiz, aim = AirDive.scoreCandidate(playerPos, ctx.headPos, ctx.headFwd,
                okTp and tPos, liveChest, self.supportZ)
            local eligible=score and isEligible(player, lock.actor)
            if not (eligible and rayClear(self, ctx.headPos, aim)) then
                ignored(self, trigSide, not score and 'score' or not eligible and 'eligibility'
                    or 'view_blocked')
                self.locked = nil
                return false, nil
            end
            if source=='grip' then self.gripOwned[trigSide]=true end
            do
                local goal = AirDive.landingGoal(playerPos, tPos)
                local disp = sub(goal, playerPos)
                local okA, phase = pcall(self.deps.approach, player, 8, v4(disp, 0))
                if not (okA and phase == 1) then
                    ignored(self, trigSide, 'approach', (' phase=%s'):format(tostring(okA and phase or 'error')))
                end
                if okA and phase == 1 then
                    if not muteContacts(self, now) then
                        ignored(self, trigSide, 'contacts')
                        pcall(self.deps.approach, player, 0, Vector4.new(0, 0, 0, 0))
                        return false, self.locked.actor
                    end
                    self.active = {
                        actor = self.locked.actor,
                        key = self.locked.key,
                        startedAt = now,
                        nativeWeapon = ctx.weapon ~= nil,
                        drop = drop,
                        lastChest = self.locked.chest,
                    }
                    self.noFallUntil = now + 1.50
                    playSound(self, player, 'w_cyb_mantis_whoosh_fast')
                    haptic(self, trigSide, 0.45, 32)
                    AirDive.log(('event=air_dive_start source=%s drop_m=%.2f support_drop_m=%.2f horiz_m=%.2f'):format(
                        source, drop, self.supportZ - tPos.z, horiz))
                    return true, self.active.actor
                end
            end
        end

        return false, self.locked.actor
    end

    return m
end

return AirDive
