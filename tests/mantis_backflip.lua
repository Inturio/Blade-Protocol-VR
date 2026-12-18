local dir = assert(arg[1])
package.path = dir .. '/?.lua;' .. package.path
local Camera = require('backflip_camera')
local count = 0
local function check(text, ok) assert(ok,text); count=count+1 end
local function near(a,b) return math.abs(a-b) < .001 end
local function q(i,j,k,r) return {i=i,j=j,k=k,r=r} end
local function point(x,y,z) return {x=x,y=y,z=z} end
Quaternion, Vector4, CName = {new=q}, {new=point}, {new=tostring}
local last,active,found,allow=nil,false,true,true
local priority,fov=false,60
local camera={
    IsEnabled=function() return allow end,
    IsHighPriority=function() return priority end,
    GetFOV=function() return fov end,
    GetLocalOrientation=function() return last and last.rot or q(0,0,0,1) end,
    GetLocalPosition=function() return last and last.pos or point(0,0,0) end,
    SetLocalTransform=function(_,pos,rot) last={pos=pos,rot=rot} end,
    SetIsHighPriority=function(_,value) priority=value end,
    GetLocalToWorld=function() return {Y=Game.GetCameraSystem():GetActiveCameraForward()} end,
    Activate=function(_,t,a) assert(t==0 and not a); active=true end,
    Deactivate=function(_,t,a) assert(t==0 and not a); active=false end,
    SetFOV=function(_,v) fov=v end,
}
local function forward()
    if not last then return point(0,1,0) end
    local v=last.rot
    return point(2*(v.i*v.j-v.r*v.k),1-2*(v.i*v.i+v.k*v.k),2*(v.j*v.k+v.r*v.i))
end
Game={
    GetCameraSystem=function() return {GetActiveCameraFOV=function() return 80 end,GetActiveCameraForward=forward} end,
}
local body=point(0,1,5)
local player={GetWorldPosition=function() return body end,
    GetWorldOrientation=function() return q(0,0,0,1) end,
    FindComponentByName=function(_,name) assert(name=='pco_flip_camera'); if found then return camera end end}
local function eye() return point(body.x,body.y,body.z+1.6) end
local function orientation() return q(0,0,0,1) end
local function read(i) return (i==142 or i==230) and 1 or 0 end
local tier,bd,remote,scenePos=1,false,false,point(0,0,0)
Game.GetSceneSystem=function()
    return {GetScriptInterface=function() return {
        GetSceneSystemCameraControlEnabled=function() return true end,
        GetSceneSystemCameraLastCameraPosition=function() return scenePos end} end}
end
Game.GetAllBlackboardDefs=function() return {PlayerStateMachine={SceneTier='tier'}} end
Game.GetScriptableSystemsContainer=function() return {Get=function(_,name)
    if name=='BraindanceSystem' then return {GetIsInBraindance=function() return bd end} end
    return {GetControlledObject=function() return remote and {} or nil end}
end} end
player.GetPlayerStateMachineBlackboard=function() return {GetInt=function() return tier end} end
WorldPosition={ToVector4=function(p) return p end}
local route=Camera.new(player,read,eye,orientation)
check('le contrôle caméra du port reste vrai en jeu libre',route~=nil)
for i=0,50 do
    body.y=1-i*.05
    assert(route:step(.016,.816))
    if i==0 then check('le transfert démarre sans saut',active and priority and fov==80 and near(last.pos.y,0) and near(last.pos.z,1.6) and near(last.rot.r,1)) end
    if i==16 then check('quart arrière, la vue monte',forward().z>.98 and near(last.pos.y,0)) end
    if i==25 then check('mi-tour, le regard est vers le dos',forward().y<-.99) end
    if i==34 then check('trois quarts, la vue descend',forward().z<-.98) end
end
check('un tour arrière signé complet',near(math.deg(route.measured),360) and near(forward().y,1))
check('angle signé mesuré sur le composant',near(math.deg(route.component.measured),360))
route:close()
check('état de la caméra restauré',not active and not priority and fov==60 and near(last.pos.z,0))
route:close()
tier=4
check('une caméra de scène existante conserve le contrôle',not Camera.new(player,read,eye,orientation))
tier=2
scenePos=point(10,12,8)
check('conversation avec caméra active protégée',not Camera.new(player,read,eye,orientation))
tier=1
bd=true
check('danse sensorielle protégée',not Camera.new(player,read,eye,orientation))
bd,remote=false,true
check('caméra de surveillance protégée',not Camera.new(player,read,eye,orientation))
remote=false
route=assert(Camera.new(player,read,eye,orientation))
route:step(.016,.816)
tier=3
check('interruption immédiate si le jeu prend la caméra',not route:step(.016,.816))
route:close()
tier=1
check('interruption libère la vue',not active and fov==60)
found=false
check('aucun passage tardif si le composant manque',not Camera.new(player,read,eye,orientation))
found=true
route=assert(Camera.new(player,read,eye,orientation))
route:step(.02,.84)
allow=false
check('composant désactivé détecté',not route:step(.02,.84))
route:close()
check('restauration après interruption',not active and fov==60)
allow=true
player.GetWorldOrientation=function() return q(0,0,math.sqrt(.5),math.sqrt(.5)) end
route=assert(Camera.new(player,read,function() return point(body.x+.2,body.y,body.z+1.6) end,orientation))
route:step(.016,.816)
check('déplacement et orientation compensent la rotation du personnage',near(last.pos.y,-.2) and near(last.rot.k,-math.sqrt(.5)))
route:close()
player.GetWorldOrientation=orientation
local function yaw(i) return i==142 and 1 or (i==228 or i==230) and math.sqrt(.5) or 0 end
local function lookLeft() return q(0,0,math.sqrt(.5),math.sqrt(.5)) end
route=assert(Camera.new(player,yaw,eye,lookLeft))
check('rotation de tête retirée avant la composition VR',near(route.base.w,1))
route:close()
check('pose XR invalide rejetée',not Camera.new(player,function(i) return i==142 and 1 or 0 end,eye,orientation))
allow=true
Game.GetCameraSystem=function() return {GetActiveCameraFOV=function() return 80 end,
    GetActiveCameraForward=function() return point(0,1,0) end} end
route=assert(Camera.new(player,read,eye,orientation))
for i=0,30 do if not route:step(.016,.816) then break end end
check('un directeur immobile est détecté sans attendre le retour à l’horizon',route.stalled and route.measured==0)
route:close()
print(('Mantis backflip: %d checks passed'):format(count))
