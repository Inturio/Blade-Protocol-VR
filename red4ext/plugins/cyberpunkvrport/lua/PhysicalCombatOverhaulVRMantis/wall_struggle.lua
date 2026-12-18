-- Révision 23. Temps réel, indépendant du ralentissement de la cible.
local W={}
local function sat(x) return math.min(1,math.max(0,x)) end
local function ease(x) x=sat(x);return x*x*(3-2*x) end

-- Estimation de force, pas une statistique native. Les boss ne passent pas ici.
function W.profile(elite,heavy,health,depth,hands)
    local power=(1+(elite and .20 or 0)+(heavy and .17 or 0))*(.66+.34*sat(health/100))
    power=power*(.72+.14*hands)
    local limit=math.max(4.5,math.min(12,(6.4+4.8*math.min(.65,depth))/power))
    return {power=power,limit=limit}
end

function W.sample(w,t,pull,dying)
    local fatigue=sat(t/w.limit)
    local phase=math.max(0,t-1.10)*(3.85+.80*w.power)*(1-.18*fatigue)
    local cycle=.5-.5*math.cos(phase)
    local fade=dying and 1-ease((dying-1.35)/.94) or 1-ease((t-w.limit+.30)/.30)
    local effort=sat(cycle*cycle*(1-.45*fatigue)+ (pull and .55 or 0))*fade
    local breath=math.sin(t*5.2)*.007
    local shock=math.sin(math.pi*sat(t/.58))
    local first=ease((t-.30)/.65)*fade
    local second=ease((t-.66)/.72)*fade
    return {
        left=w.left and first or 0, right=w.right and (w.left and second or first) or 0,
        effort=effort,look=sat(ease(t/.45)*(.84-.50*effort+.10*cycle))*fade,
        sink=-(shock*.076+effort*.060+fatigue*.038+breath)*fade,
        sway=(.018*math.sin(phase*.5)+.003*math.sin(t*38)*effort)*fade,
        forward=(.057*effort+breath)*fade,
        slide=effort*.035+.0025*math.sin(t*31)*effort,
    }
end

local function injured(npc,side)
    local sys,id=Game.GetStatusEffectSystem(),npc:GetEntityID()
    for _,kind in ipairs({'CrippledArm','CrippledHand','DismemberedArm','DismemberedHand'}) do
        if sys:HasStatusEffect(id,TweakDBID.new('BaseStatusEffect.'..kind..side)) then return true end
    end
    return false
end

-- Conserver le même ItemID sur le même PNJ. Sans étui déclaré, déséquiper
-- seulement le modèle tenu en main. Le propriétaire garde son inventaire.
local function stow(npc,w)
    local tx=Game.GetTransactionSystem()
    local slot=TweakDBID.new('AttachmentSlots.WeaponRight')
    local item=tx:GetItemInSlot(npc,slot)
    if not IsDefined(item) then return 'empty' end
    local id=item:GetItemID()
    local kind=RPGManager.GetItemType(id)
    if kind==gamedataItemType.Wea_Fists then return 'fists' end
    if kind==gamedataItemType.Cyb_StrongArms or kind==gamedataItemType.Cyb_MantisBlades
        or kind==gamedataItemType.Cyb_NanoWires or kind==gamedataItemType.Wea_HeavyMachineGun then return 'protected' end
    if not RPGManager.IsItemWeapon(id) then return 'protected' end
    if not tx:HasItem(npc,id) or not tx:HasItemInSlot(npc,slot,id) then return 'unowned' end
    if (w.draws or 0)>=3 then return 'repeated' end
    local ok,body=AIActionTransactionSystem.GetItemsBodySlot(npc,id)
    if not ok or not body then
        if not tx:RemoveItemFromSlot(npc,slot,true) then return 'refused' end
        w.stowed={id=id,slot=slot}
        return 'inventory'
    end
    if IsDefined(tx:GetItemInSlot(npc,body)) or tx:IsSlotEmptySpawningItem(npc,body)
        or not tx:CanPlaceItemInSlot(npc,body,id) then return 'busy' end
    if not tx:ChangeItemToSlot(npc,body,id) then return 'refused' end
    w.stowed={id=id,slot=slot,body=body}
    return 'stowed'
end
local function equip(npc,item)
    if not npc:IsAttached() or npc:IsDead() or npc:IsRagdolling() then return false end
    local tx=Game.GetTransactionSystem()
    if not tx:HasItem(npc,item.id) then return false end
    if tx:HasItemInSlot(npc,item.slot,item.id) then return true end
    if IsDefined(tx:GetItemInSlot(npc,item.slot)) or tx:IsSlotEmptySpawningItem(npc,item.slot)
        or not tx:CanPlaceItemInSlot(npc,item.slot,item.id) then return false end
    if not item.body then
        if tx:HasItemInAnySlot(npc,item.id) then return false end
        return tx:AddItemToSlot(npc,item.slot,item.id,true)
    end
    if not tx:HasItemInSlot(npc,item.body,item.id) then return false end
    return tx:ChangeItemToSlot(npc,item.slot,item.id)
end

function W.start(st,depth,log)
    local npc=st.npc
    if st.dead or st.boss or not npc:IsHuman() or npc:IsMechanical() or npc:IsMaxTac() then return end
    local health=Game.GetStatPoolsSystem():GetStatPoolValue(npc:GetEntityID(),gamedataStatPoolType.Health,true)
    local left,right=not injured(npc,'Left'),not injured(npc,'Right')
    local w=W.profile(npc:IsElite(),npc:IsMassive(),health,depth,(left and 1 or 0)+(right and 1 or 0))
    w.left,w.right=left,right
    w.high=st.zone=='Head' or st.zone=='Neck'
    w.offset=math.min(w.high and .18 or .125,math.max(.04,.69-depth))
    w.log=log
    st.struggle=w
    log(('event=wall_begin zone=%s strength=%.2f hp=%.0f limit=%.2f arms=%s/%s'):format(
        st.zone,w.power,health,w.limit,tostring(left),tostring(right)))
end

function W.tick(st,now,point,axis,pose,pull,slide)
    local w=st.struggle
    local t=now-st.leftAt
    local a=W.sample(w,t,pull,st.mortal and now-(st.mortalAt or st.leftAt))
    w.resistance=0
    if st.lean then st.lean.strain=nil end
    if w.occupied then a.right=0 end
    local at=w.offset+a.slide+math.min(.055,slide or 0)
    local result=pose(st.npc,Vector4.new(point.x+axis.x*at,point.y+axis.y*at,point.z+axis.z*at,1),
        Vector4.new(axis.x,axis.y,axis.z,0),
        Vector4.new(a.left,a.right,w.high and .12*a.look or a.look,a.effort))
    if not result or result.w<0 then
        if not w.failed then w.log('event=wall_unavailable code='..tostring(result and result.w)) end
        w.failed=true
        return
    end
    if result.w~=2 then return end
    if st.lean then st.lean.strain={x=a.sway,y=a.forward,z=a.sink} end
    w.resistance=sat((a.left+a.right)*.5)*(.12+.18*a.effort)*math.min(1.3,w.power)
    -- L'IA peut dégainer après la prise, même si sa première arme a été rangée.
    -- Seule la dernière arme choisie par l'IA sera proposée au retour.
    if w.right and not w.occupied and now>=(w.recheck or 0) and (not st.mortal and t<w.limit-.30 or st.mortal and now-(st.mortalAt or st.leftAt)<1.35) then
        w.recheck=now+.16
        local ok,reason=pcall(stow,st.npc,w)
        local moved=ok and (reason=='stowed' or reason=='inventory')
        if moved then w.draws=(w.draws or 0)+1 end
        if moved or not w.item or (reason~='empty' and w.item~=reason) then
            w.item=ok and reason or 'error'
            w.occupied=not moved and w.item~='empty' and w.item~='fists'
            w.log('event=wall_weapon mode='..w.item..' count='..(w.draws or 0)..(ok and '' or ' reason='..tostring(reason)))
        end
    end
    if now>=(w.next or 0) then
        w.next=now+.65
        w.log(('event=wall_pose t=%.2f passes=%d gap_cm=%.1f/%.1f weights=%.2f/%.2f effort=%.2f pull=%s'):format(
            t,result.x,result.y*100,result.z*100,a.left,a.right,a.effort,tostring(pull)))
    end
end

function W.stop(st,pose,reason)
    local w=st.struggle
    if not w then return end
    st.struggle=nil
    if st.lean then st.lean.strain=nil end
    local none=Vector4.new(0,0,0,0)
    pcall(pose,st.npc,none,none,none)
    local restored='none'
    if w.stowed and not st.mortal then
        local ok,done=pcall(equip,st.npc,w.stowed)
        restored=ok and tostring(done) or 'error'
    end
    w.log('event=wall_end reason='..reason..' restored='..restored)
end
return W
