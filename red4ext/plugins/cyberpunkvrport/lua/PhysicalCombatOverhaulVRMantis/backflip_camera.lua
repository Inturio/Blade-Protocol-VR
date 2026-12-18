-- Caméra secondaire du joueur. Le port compose le casque après cette rotation.
local Camera = {}
Camera.__index = Camera

local function norm(q)
    local s = math.sqrt(q.x*q.x+q.y*q.y+q.z*q.z+q.w*q.w)
    if s > .96 and s < 1.04 then return {x=q.x/s,y=q.y/s,z=q.z/s,w=q.w/s} end
end

local function compose(a,b)
    return {
        x=a.w*b.x+a.x*b.w+a.y*b.z-a.z*b.y,
        y=a.w*b.y-a.x*b.z+a.y*b.w+a.z*b.x,
        z=a.w*b.z+a.x*b.y-a.y*b.x+a.z*b.w,
        w=a.w*b.w-a.x*b.x-a.y*b.y-a.z*b.z,
    }
end

local function forward(q)
    return {x=2*(q.x*q.y-q.w*q.z),y=1-2*(q.x*q.x+q.z*q.z),z=2*(q.y*q.z+q.w*q.x)}
end

-- ForceFPP peut annoncer le contrôle caméra en jeu libre (SceneTier 1).
-- Ne pas écrire VRSceneCamera, que le port gère pour les danses sensorielles.
local function sceneControlsCamera(player)
    local ok, tier = pcall(function()
        return player:GetPlayerStateMachineBlackboard():GetInt(Game.GetAllBlackboardDefs().PlayerStateMachine.SceneTier)
    end)
    if ok and tier and tier>=3 then return 'scene' end
    if ok and tier==2 then
        local valid, pos=pcall(function()
            local camera=Game.GetSceneSystem():GetScriptInterface()
            return WorldPosition.ToVector4(camera:GetSceneSystemCameraLastCameraPosition())
        end)
        if valid and pos and math.abs(pos.x)+math.abs(pos.y)+math.abs(pos.z)>1 then return 'scene' end
    end
    local hasBd,bd=pcall(function()
        return Game.GetScriptableSystemsContainer():Get(CName.new('BraindanceSystem')):GetIsInBraindance()
    end)
    if hasBd and bd then return 'braindance' end
    local hasRemote,remote=pcall(function()
        return Game.GetScriptableSystemsContainer():Get(CName.new('TakeOverControlSystem')):GetControlledObject()
    end)
    if hasRemote and remote then return 'remote' end
end

function Camera.new(player, read, position, orientation)
    local blocked=sceneControlsCamera(player)
    if blocked then return nil,blocked end
    if not (Game.GetCameraSystem and read and read(142)==1) then return end
    local cam=player:FindComponentByName(CName.new('pco_flip_camera'))
    if not cam or not cam:IsEnabled() then return end
    local q = orientation()
    local view = norm({x=q.i,y=q.j,z=q.k,w=q.r})
    -- Inverse de la rotation OpenXR remappée (x, -z, y, w). Ne pas appliquer la tête deux fois.
    local inverseHead = norm({x=-read(227),y=read(229),z=-read(228),w=read(230)})
    if not (view and inverseHead) then return end
    local base = compose(view,inverseHead)
    local f = forward(view)
    local n = math.sqrt(f.x*f.x+f.y*f.y)
    if n < .35 then return end
    local eye, feet = position(), player:GetWorldPosition()
    local dx,dy,dz = eye.x-feet.x,eye.y-feet.y,eye.z-feet.z
    if not (dx*dx+dy*dy<1 and dz>.40 and dz<2.6) then return end
    local self = setmetatable({player=player,base=base,dx=dx,dy=dy,dz=dz,fx=f.x/n,fy=f.y/n,
        elapsed=0, measured=0, last=nil, component={measured=0}, system=Game.GetCameraSystem()},Camera)
    if not self.system then return end
    self.cam=cam
    self.initial={pos=cam:GetLocalPosition(),rot=cam:GetLocalOrientation(),
        priority=cam:IsHighPriority(),fov=cam:GetFOV()}
    self.localView={measured=0}
    return self
end

local function bodyRotation(player)
    local q=player:GetWorldOrientation()
    return norm({x=q.i,y=q.j,z=q.k,w=q.r})
end

local function measure(self, track, f)
    local along = self.fx*f.x+self.fy*f.y
    if along*along+f.z*f.z < .25 then track.last=nil; return end
    local angle = math.atan2(f.z,along)
    if track.last then
        local d = angle-track.last
        track.measured = track.measured + math.atan2(math.sin(d),math.cos(d))
    end
    track.samples=(track.samples or 0)+1
    track.last = angle
end

function Camera:sample()
    measure(self,self,self.system:GetActiveCameraForward())
    local ok, f = pcall(function()
        local matrix=self.cam:GetLocalToWorld()
        return matrix.Y or matrix.y
    end)
    local v=self.cam:GetLocalOrientation()
    local body=bodyRotation(self.player)
    if body and v then measure(self,self.localView,forward(compose(body,{x=v.i,y=v.j,z=v.k,w=v.r}))) end
    if ok and f then measure(self,self.component,f) end
end

function Camera:step(dt, duration)
    self.elapsed = self.elapsed + dt
    local body=bodyRotation(self.player)
    if not body or not self.cam:IsEnabled() or sceneControlsCamera(self.player) then return false,0 end
    local inv={x=-body.x,y=-body.y,z=-body.z,w=body.w}
    local pos=compose(compose(inv,{x=self.dx,y=self.dy,z=self.dz,w=0}),body)
    if not self.started then
        if self.elapsed > .16 then return false,0 end
        self.started=self.elapsed
    end
    local u = math.min(1,(self.elapsed-self.started)/(duration-self.started))
    local angle = 2*math.pi*u*u*(3-2*u)
    local s = math.sin(angle*.5)
    -- +X du regard à l'impulsion : l'avant (+Y) monte vers +Z au premier quart.
    local turn = {x=self.fy*s,y=-self.fx*s,z=0,w=math.cos(angle*.5)}
    local world=compose(turn,self.base)
    local q=compose(inv,world)
    self.modified=true
    self.cam:SetLocalTransform(Vector4.new(pos.x,pos.y,pos.z,1),Quaternion.new(q.x,q.y,q.z,q.w))
    if not self.active then
        local fov = self.system:GetActiveCameraFOV()
        if fov > 0 and fov < 180 then self.cam:SetFOV(fov) end
        self.active=true
        self.cam:SetIsHighPriority(true)
        self.cam:Activate(0,false)
    end
    self:sample()
    -- Refuser une fausse réussite si la caméra active ignore le premier quart.
    if u >= .40 and self.measured < math.rad(30) then
        self.stalled=true
        return false,angle
    end
    return true,angle
end

function Camera:close()
    if self.active then
        pcall(function() self.cam:Deactivate(0,false) end)
        self.active=false
    end
    if self.modified then
        local initial=self.initial
        pcall(function() self.cam:SetIsHighPriority(initial.priority) end)
        pcall(function() self.cam:SetFOV(initial.fov) end)
        pcall(function() self.cam:SetLocalTransform(initial.pos,initial.rot) end)
        self.modified=false
    end
    self.cam=nil
end

return Camera
