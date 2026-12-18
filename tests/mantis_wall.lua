local W=dofile(arg[1]..'/wall_struggle.lua')
local n=0
local function check(ok,label) assert(ok,label);n=n+1 end
local function time(elite,heavy,health,depth,hands) return W.profile(elite,heavy,health,depth,hands).limit end
check(time(true,false,100,.25,2)<time(false,false,100,.25,2),'elite escapes sooner')
check(time(false,true,100,.25,2)<time(false,false,100,.25,2),'mass matters')
check(time(false,false,25,.25,2)>time(false,false,100,.25,2),'injuries slow escape')
check(time(false,false,100,.5,2)>time(false,false,100,.2,2),'depth matters')
check(time(false,false,100,.2,1)>time(false,false,100,.2,2),'spared arm')
local w=W.profile(false,false,100,.30,2)
w.left,w.right=true,true
local a=W.sample(w,.12,false,false)
check(a.left==0 and a.right==0,'shock before reach')
a=W.sample(w,.73,false,false)
check(a.left>a.right,'one hand then the other')
a=W.sample(w,2,false,false)
check(a.left==1 and a.right==1,'both hands')
w.right=false
check(W.sample(w,2,false,false).right==0,'no use of injured arm')
check(W.sample(w,2,true,false).effort>=a.effort,'resists pull')
check(W.sample(w,w.limit,false,false).left==0,'let go before escape')
check(W.sample(w,2,false,2.5).left==0,'release before ragdoll')
for i=0,120 do
    a=W.sample(w,i/10,false,false)
    check(a.effort>=0 and a.effort<=1 and a.look>=0 and a.look<=1 and math.abs(a.sink)<.14,'finite movement')
end
local npc={IsHuman=function() return true end,IsMechanical=function()return false end,
    IsMaxTac=function()return false end,IsElite=function()return false end,IsMassive=function()return false end,
    IsAttached=function()return true end,IsDead=function()return false end,IsRagdolling=function()return false end,
    GetEntityID=function()return 1 end}
local slots,changes={},0
local item={GetItemID=function()return 42 end}
local hand='AttachmentSlots.WeaponRight'
local tx={
    GetItemInSlot=function(_,_,s)return slots[s] end,HasItem=function()return true end,
    HasItemInSlot=function(_,_,s,id)return slots[s]==item and id==42 end,
    IsSlotEmptySpawningItem=function()return false end,CanPlaceItemInSlot=function()return true end,
    ChangeItemToSlot=function(_,_,s,id)
        assert(id==42 and slots[s]==nil)
        slots[hand],slots.sheath=nil,nil;slots[s]=item;changes=changes+1;return true
    end}
Game={GetStatusEffectSystem=function()return {HasStatusEffect=function()return false end}end,
    GetTransactionSystem=function()return tx end,GetStatPoolsSystem=function()return {GetStatPoolValue=function()return 100 end}end}
Vector4={new=function(x,y,z,w)return{x=x,y=y,z=z,w=w}end}
IsDefined=function(x)return x~=nil end
TweakDBID={new=function(x)return x end}
RPGManager={IsItemWeapon=function()return true end,GetItemType=function()return 'gun' end}
gamedataItemType={}
gamedataStatPoolType={Health=1}
AIActionTransactionSystem={GetItemsBodySlot=function()return true,'sheath' end}
local function run()
    local st={npc=npc,zone='Chest',leftAt=1}
    W.start(st,.30,function() end)
    local v={x=0,y=0,z=1}
    W.tick(st,1.1,v,v,function()return{x=1,y=0,z=0,w=2}end,false,0)
    return st
end
slots[hand]=item
local st=run()
check(slots.sheath==item and changes==1,'stow the same gun')
W.stop(st,function()end,'freed')
check(slots[hand]==item and changes==2,'restore once')
W.stop(st,function()end,'freed')
check(changes==2,'idempotent stop')
st=run()
slots[hand]={}
W.stop(st,function()end,'extracted')
check(changes==3 and slots[hand]~=item,'never overwrite another weapon')
slots[hand]=item;slots.sheath={}
st=run()
check(changes==3 and slots[hand]==item,'never overwrite occupied holster')
check(st.struggle.occupied,'right hand stays out when holster busy')
AIActionTransactionSystem.GetItemsBodySlot=function()return false end
tx.RemoveItemFromSlot=function(_,_,s)
    assert(s==hand and slots[hand]==item)
    slots[hand]=nil;return true
end
tx.HasItemInAnySlot=function()return false end
tx.AddItemToSlot=function(_,_,s,id)
    assert(id==42 and s==hand and slots[s]==nil)
    slots[s]=item;return true
end
st=run()
check(slots[hand]==nil and st.struggle.item=='inventory','no body slot, unequip only')
W.stop(st,function()end,'freed')
check(slots[hand]==item,'return same item from inventory')
st=run()
tx.HasItem=function()return false end
W.stop(st,function()end,'freed')
check(slots[hand]==nil,'never replace a lost item')
slots[hand]=item
st=run()
check(slots[hand]==item and st.struggle.item=='unowned','skip borrowed item')
local v={x=0,y=0,z=1}
st.lean={strain={}}
st.struggle.resistance=.3
W.tick(st,3,v,v,function()return {w=-1} end,true,0)
check(st.struggle.resistance==0 and not st.lean.strain,'unavailable pose has no force')
tx.HasItem=function()return true end
st=run()
local function redrawn(now)
    slots[hand]=item
    W.tick(st,now,v,v,function()return{x=1,y=0,z=0,w=2}end,true,0)
end
redrawn(1.13)
check(slots[hand]==item,'limited slot polling')
redrawn(1.45)
check(slots[hand]==nil and st.struggle.draws==2,'late redraw goes back to inventory')
redrawn(2)
redrawn(3)
check(slots[hand]==item and st.struggle.occupied and st.struggle.draws==3,'limit interference with AI')
W.stop(st,function()end,'freed')
check(slots[hand]==item,'already rearmed')
RPGManager.IsItemWeapon=function()return false end
st=run()
check(st.struggle.occupied and slots[hand]==item,'leave non weapon alone')
print(('Wall struggle: %d checks passed'):format(n))
