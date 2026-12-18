function IsDefined(x) return x~=nil end
local path = assert(arg[1])
package.path = arg[1] .. '/?.lua;' .. package.path
local events, logs = {}, {}
local menu, tracked, grip = false, true, false
local triggers = {0, 0}
local velocities = {{x=0,y=0,z=0,w=1}, {x=0,y=0,z=0,w=1}}
local installed, active = 'mantis', nil
local queued, retracted, pulses = 0, 0, 0
local onQueue
local player = {
    GetEntityID = function() return { hash = 1 } end,
    GetActiveWeapon = function() return active and {GetItemID = function() return active end} end,
}
local equipment = {
    GetPlayerData = function(_, owner)
        assert(owner == player)
        return {GetActiveItem = function(_, area) assert(area == 'ArmsCW'); return installed end}
    end,
    QueueRequest = function(_, request)
        assert(request.owner == player)
        if onQueue then onQueue(request.requestType) end
        if request.requestType == 'RequestActiveMeleeware' then queued = queued + 1
        elseif request.requestType == 'UnequipWeapon' then retracted = retracted + 1
        else error('Unexpected equipment request') end
    end,
}
Game = setmetatable({
    GetSettingsSystem=function() return {GetVar=function(_, path, key)
        assert(path == '/language' and key == 'OnScreen')
        return {GetValue=function() return {value='fr-fr'} end}
    end} end,
    GetPlayer = function() return player end,
    GetSystemRequestsHandler = function()
        return {IsPreGame = function() return false end, IsGamePaused = function() return menu end}
    end,
    GetAllBlackboardDefs = function()
        return {UI_System = {IsInMenu = 'menu'}, UI_Scanner = {UIVisible = 'scanner'}}
    end,
    GetBlackboardSystem = function()
        return {Get = function() return {GetBool = function(_, key) return key == 'scanner' and scannerOpen or false end} end}
    end,
    GetScriptableSystemsContainer = function()
        return {Get = function(_, name) assert(name == 'EquipmentSystem'); return equipment end}
    end,
}, {__index = function(_, key) error('Missing Game native: ' .. key) end})
WeaponObject = {IsOfType = function(item, kind) return item == kind end}
ItemID = {IsValid = function(item) return item ~= 'invalid' end}
gamedataEquipmentArea = {ArmsCW = 'ArmsCW'}
gamedataItemType = {Cyb_MantisBlades = 'mantis', Wea_Fists = 'fists'}
EquipmentManipulationAction = {RequestActiveMeleeware = 'RequestActiveMeleeware', UnequipWeapon = 'UnequipWeapon'}
CName = {new = function(name) return name end}
function NewObject(class) assert(class == 'EquipmentSystemWeaponManipulationRequest'); return {} end
function VRLobbyActive() return false end
function VRHandMotion(side, spin) assert(not spin); return velocities[side+1] end
function GetVRSharedSlot(slot)
    if slot == 0 or slot == 8 then return tracked and 1 or 0 end
    if slot == 49 or slot == 155 then return grip and 1 or 0 end
    if slot == 154 then return triggers[1] end
    if slot == 160 then return triggers[2] end
    if slot == 162 then return portWrist or 0 end
    return 0
end
function SetVRHapticPulse(side) assert(side == 0 or side == 1); pulses = pulses + 1 end
function registerForEvent(event, callback) events[event] = callback end
spdlog = {info = function(message) logs[#logs + 1] = message end}

local function tick(n) for _ = 1, n do events.onUpdate(.05) end end
local function move(side, x, y, z, n)
    velocities[side] = {x=x, y=y, z=z, w=1}
    tick(n)
    velocities[side] = {x=0, y=0, z=0, w=1}
end
local function release()
    triggers[1], triggers[2] = 0, 0
    tick(1)
end
local function gesture(side, direction)
    triggers[side] = 1
    move(side, 0, 1.2*direction, 0, 3)
    release()
end
local function has(term)
    for _, line in ipairs(logs) do if line:find(term, 1, true) then return true end end
    return false
end
local function occurrences(term)
    local n = 0
    for _, line in ipairs(logs) do if line:find(term, 1, true) then n = n + 1 end end
    return n
end
local count = 0
local function check(label, ok) assert(ok, label); count = count + 1 end

dofile(path .. '/init.lua')
do
    local observers = {}
    ObserveAfter = function(class, method, callback)
        assert(class == 'NPCPuppet' or (class == 'PlayerPuppet' and method == 'OnAction'))
        observers[method] = callback
    end
    events.onInit()
    ObserveAfter = nil
    active = 'knife'
    tick(1)
    local victim = {GetEntityID=function() return {hash=87} end}
    observers.PCOMantisTraceBreach(victim)
    check('the DLC diagnostic identifies the guarded NPC', has('event=finisher_breach_blocked npc=87'))
    observers.OnDeath(victim, {instigator={IsPlayer=function() return true end}})
    observers.PCOMantisTraceCorpseCut(victim, 'retry_clean', 1, 0)
    check('performance observers correlate the victim of another weapon and a cut retry by ID',
        has('event=perf_death npc=87 source=player weapon=other')
        and has('event=perf_corpse_cut npc=87 phase=retry_clean part=1 limb_count=0'))
    active = nil
end
tick(1)
check('stock port initialises when looking up the optional native throws',
    has('event=startup ready=true animation=false'))
move(2, 0, 1.2, 0, 4)
check('motion alone never deploys', queued == 0)
tick(20)
triggers[1]=1
move(1,0,-.55,0,2)
release()
check('short backward motion stays below threshold', queued == 0)
triggers[2]=1
move(2,1.2,0,0,1)
move(2,-1.2,0,0,1)
release()
check('opposite motions cancel',queued==0 and has('reason=released'))
grip = true
move(1, 0, 1.2, 0, 4)
check('grip and motion alone never deploy', queued == 0)
triggers[1] = .65
tick(18)
move(1, 0, -.8, 0, 3)
check('gesture requests the equipped implant only once before confirmation', queued == 1 and pulses == 0)
release()
grip = false
triggers[2] = 1
move(2, 0, 1.2, 0, 3)
check('pending deployment locks out duplicate gestures', queued == 1)
active = 'mantis'
tick(2)
check('confirmed deployment triggers haptics', pulses == 1 and has('event=confirmed action=deploy'))
move(2, 0, 1.2, 0, 4)
move(2, 0, -1.2, 0, 4)
check('immediate braking motion right after deployment does not accidentally retract', retracted == 0)
tick(6)
move(2, 0, -1.2, 0, 4)
check('keeping the same trigger held allows retracting after the brief anti-recoil pause', retracted == 1 and queued == 1)
active = nil
tick(8)
check('confirmed retraction while trigger stays held triggers haptics', pulses == 2 and has('event=confirmed action=retract'))
move(2, 0, 1.2, 0, 4)
check('keeping the same trigger held allows redeploying without releasing', queued == 2)
active = 'mantis'
tick(2)
check('redeployment confirms cleanly with trigger still held', pulses == 3)
release()
gesture(2, 1)
check('forward motion also retracts the active pair', retracted == 2 and queued == 2)
active = nil
tick(2)
check('confirmed retraction triggers haptics', pulses == 4 and has('event=confirmed action=retract'))
triggers[2] = 1
tick(1)
menu = true
tick(1)
menu = false
move(2, 0, 1.2, 0, 4)
release()
check('a menu cancels the armed gesture', queued == 2)
triggers[2] = 1
tick(1)
tracked = false
tick(1)
tracked = true
move(2, 0, 1.2, 0, 4)
release()
check('tracking loss cancels the armed gesture', queued == 2)
triggers[2] = 1
for _ = 1, 3 do
    move(2, 0, 1.2, 0, 1)
    tick(4)
end
release()
check('separated motions never accumulate into a gesture', queued == 2)
active = 'knife'
gesture(2, 1)
check('another active weapon stays equipped', queued == 2)
active, installed = nil, 'other_cyberware'
release()
gesture(2, 1)
check('other cyberware is never replaced', queued == 2 and has('reason=no_mantis_equipped'))

installed, active = 'mantis', nil
local pose
local nativeClosed = true
Game.PCOMantisBothClosed = function() return nativeClosed end
Game.PCOMantisPose = function(left, leftRetraction, right, rightRetraction)
    pose = {left, right, leftRetraction, rightRetraction}
    return true
end
local function point(x,y,z,w) return {x=x,y=y,z=z,w=w == nil and 1 or w} end
local leftRaw, rightRaw
function VRHandRawWorld(side) if side == 0 then return leftRaw end return rightRaw end
local epoch = 0
Game.VRCyberwareFrame = function()
    epoch = epoch + 1
    return {{x=2,y=2,z=2,w=epoch}, point(0,0,0), {}, {}, {}, {},
        point(-.2,0,0), point(-.2,.4,0), point(.2,0,0), point(.2,.4,0)}
end
local foldCount = 0
GameObject = {PlaySoundEvent=function(_, cue)
    if cue == 'w_cyb_mantis_unequip' then foldCount = foldCount+1 end
end}
dofile(path .. '/init.lua')
events.onInit()
tick(1)
active = 'fists'
do
    local idlePose = pose
    gesture(2, 1)
    triggers[1] = 1
    move(1, 0, 1.2, 0, 3)
    check('a strong punch with either fist never requests or animates a Mantis draw',
        queued == 2 and pose == idlePose)
    active = nil
    move(1, 0, 1.2, 0, 3)
    check('holstering the fists during a held punch does not carry the gesture into a Mantis draw',
        queued == 2 and pose == idlePose)
    release()
end
local poseWasArmed
onQueue = function()
    poseWasArmed = pose and pose[1] == 0 and pose[2] == 0
end
gesture(1, 1)
onQueue = nil
check('closed poses are sent before equipment can reveal the shared rig', poseWasArmed)
check('animated mode waits at zero until equipment confirms', queued == 3 and pose[1] == 0 and pose[2] == 0)
active = 'mantis'
tick(4)
check('only the left arm animates from the left trigger', pose[1] > 0 and pose[1] < 1 and pose[2] == 0)
tick(20)
gesture(2, 1)
tick(20)
check('second arm opens without a second equipment request', pose[1] == 1 and pose[2] == 1 and queued == 3)
-- Le repli manuel à la main opposée est retiré : approcher l'autre main ne referme jamais la lame.
leftRaw, rightRaw = point(-.2,0,0), point(-.05,.20,0)
tick(1)
rightRaw = point(-.225,.20,0)
tick(4)
check('opposite hand passing through the blade never manually closes it', pose[1] == 1 and pose[2] == 1 and foldCount == 0)
leftRaw, rightRaw = nil, nil
-- Fermeture gestuelle des deux bras (en maintenant les gâchettes, puis réouverture et re-fermeture continue).
gesture(1, -1)
tick(14)
check('left gesture folds only the left blade with one fold cue', pose[1] == 0 and pose[2] == 1 and foldCount == 1)
gesture(2, -1)
tick(14)
check('holsters equipment after both blades finish closing', pose[1] == 0 and pose[2] == 0 and retracted == 3)
check('each gesture closure starts a fresh fold sound episode', foldCount == 2)
GameObject = nil
active = nil
tick(2)
triggers[1], triggers[2] = 1, 1
velocities[1], velocities[2] = point(0,1.2,0), point(0,0,0)
tick(3)
check('first of two staggered draw gestures submits one request', queued == 4 and pose[1] == 0 and pose[2] == 0)
velocities[1], velocities[2] = point(0,0,0), point(0,1.2,0)
tick(3)
release()
velocities[1], velocities[2] = point(0,0,0), point(0,0,0)
active = 'mantis'
tick(5)
check('the next hand can join the same draw request before confirmation', queued == 4
    and pose[1] > 0 and pose[1] == pose[2])
tick(20)
gesture(2,-1)
tick(14)
check('right is closed while left remains deployed', pose[1] == 1 and pose[2] == 0)
triggers[1], triggers[2] = 1, 1
velocities[1], velocities[2] = point(0,-1.2,0), point(0,1.2,0)
local beforeMixedHolster = retracted
nativeClosed = false
tick(3)
release()
velocities[1], velocities[2] = point(0,0,0), point(0,0,0)
tick(14)
check('a two-trigger retraction does not reopen the opposite blade', pose[1] == 0 and pose[2] == 0)
check('equipment stays present while the closed pose is unconfirmed', retracted == beforeMixedHolster)
nativeClosed = true
tick(2)
check('the published closed pose permits the equipment request', retracted == beforeMixedHolster + 1)

Game.GetVRSharedSlot, Game.VRHandMotion, Game.VRLobbyActive = GetVRSharedSlot, VRHandMotion, VRLobbyActive
Game.VRHapticEvent = function(kind, mask)
    assert(kind == 20 and (mask == 1 or mask == 2))
    pulses = pulses + 1
end
Game.PCOMantisPose = nil
GetVRSharedSlot, VRHandMotion, VRLobbyActive, SetVRHapticPulse = nil, nil, nil, nil
ScriptedPuppet = {GetActiveWeapon = function(puppet)
    assert(puppet == player)
    return player.GetActiveWeapon()
end}
active, queued, retracted, pulses = nil, 0, 0, 0
dofile(path .. '/init.lua')
events.onInit()
release()
check('CET finds the port only through Game and handles a missing pose API',
    has('event=startup ready=true animation=false tracking_lookup=game'))
events.onOverlayOpen()
gesture(2, 1)
check('CET overlay suppresses gesture', queued == 0)
events.onOverlayClose()
release()
gesture(2, 1)
check('CET path queues native draw', queued == 1 and retracted == 0)
active = 'mantis'
tick(2)
gesture(2, -1)
active = nil
tick(2)
check('CET path queues native holster and pulses on confirmation', retracted == 1 and pulses == 2)

-- Official CET also exposes these globals. VRHolsterMelee was removed from the player on the Rust port.
GetVRSharedSlot, VRHandMotion, VRLobbyActive = Game.GetVRSharedSlot, Game.VRHandMotion, Game.VRLobbyActive
active, queued, retracted = nil, 0, 0
dofile(path .. '/init.lua')
events.onInit()
release()
gesture(2, 1)
active = 'mantis'
tick(2)
gesture(2, -1)
check('CET with VR globals still queues UnequipWeapon', queued == 1 and retracted == 1)
active = nil
tick(2)
gesture(2, 1)
check('CET can draw again after its own holster', queued == 2)
active = 'mantis'
tick(2)
active = nil
tick(2)
gesture(1, 1)
check('CET can draw again after the base command holsters the blades', queued == 3)

local rayCount, stamp, bodyX = 0, 0, 0
local tip = point(0, .4, 0)
local wallNormal = point(0, -1, 0)
Vector4 = {new = point}
Game.VRCyberwareFrame = function()
    return {{x=2,y=0,z=2,w=stamp}, {x=bodyX,y=0,z=0,w=stamp}, {}, {}, {}, {},
        point(tip.x, tip.y-.4, tip.z), tip}
end
Game.GetSpatialQueriesSystem = function()
    return {SyncRaycastByCollisionGroup = function(_, a, b, group, flagA, flagB)
        assert(a.y < b.y and group == 'Static' and not flagA and not flagB)
        rayCount = rayCount + 1
        return true, { position = point(b.x, (a.y+b.y)*.5, b.z), normal = wallNormal }
    end}
end
local function wallStep(x, y, z, ms)
    tip = point(x,y,z)
    stamp = stamp + (ms or 33)
    tick(1)
end
active = 'mantis'
dofile(path .. '/init.lua')
events.onInit()
release()
wallStep(.07, .40, 0)
check('sideways tip cannot request a wall ray', rayCount == 0)
wallStep(.07, .50, 0)
check('right blade swept tip hits static wall with left chain absent',
    rayCount == 1 and has('event=wall_tip_contact side=right'))
wallStep(.07, .54, 0)
check('one wall contact does not emit a ray every frame', rayCount == 1)
tick(14)
wallNormal = point(0, 0, 1)
wallStep(.07, .58, 0)
local function wallContacts()
    local count = 0
    for _, line in ipairs(logs) do
        if line:find('event=wall_tip_contact', 1, true) then count = count + 1 end
    end
    return count
end
check('floor-shaped normal is filtered', rayCount == 2 and wallContacts() == 1)
wallNormal = point(0, -1, 0)
wallStep(.07, .64, 0, 180)
check('no ray across a stale frame gap', rayCount == 2)
bodyX = .5
wallStep(.07, .70, 0)
check('no ray across a large body correction', rayCount == 2)
tracked = false
wallStep(.07, .76, 0)
tracked = true
wallStep(.07, .82, 0)
check('no ray across a loss of controller tracking', rayCount == 2)
menu = true
wallStep(.07, .88, 0)
menu = false
wallStep(.07, .94, 0)
check('wall sampling stops in menus and resumes from a fresh frame', rayCount == 2)
Game.GetSpatialQueriesSystem = function() error('spatial query unavailable') end
wallStep(.07, .99, 0)
gesture(2, -1)
check('a missing spatial query only disables wall sampling', retracted == 2
    and has('event=wall_probe_unavailable'))

Game.PCOMantisAnimationReady = function() return false end
Game.PCOMantisPose = function() error('animation attempted on an unsupported bridge') end
active = nil
dofile(path .. '/init.lua')
events.onInit()
release()
gesture(1,1)
check('incompatible bridge leaves the stock gestures available', queued == 4)
Game.PCOMantisPose, Game.PCOMantisAnimationReady = nil, nil

local function mesh(name, hash, visible)
    return {mesh={hash=hash}, visible=visible, GetName=function() return name end,
        IsEnabled=function(self) return self.visible end,
        Toggle=function(self, state) self.visible = state end}
end
local leftEdge = mesh('left_blade', '12670533389191713348ULL', true)
local rightEdge = mesh('right_blade', '6428493069994195059ULL', true)
local arm = mesh('left_arm', '1748399154797644391ULL', true)
local unrelated = mesh('jacket', '12345ULL', true)
local leftShell = mesh('left_mechanisms', '12549198157465642982ULL', true)
local leftDuplicate = mesh('left_mechanisms6263', '12549198157465642982ULL', true)
local rightShell = mesh('right_mechanisms', '15397803133116183675ULL', true)
local nativeLeft = mesh('native_left_sleeve', '6221173500735319214ULL', false)
nativeLeft.meshAppearance = 'player_skin'
leftShell.meshAppearance, leftShell.chunkMask = 'thermal', 15
rightShell.meshAppearance, rightShell.chunkMask = 'thermal', 7
leftDuplicate.chunkMask, arm.chunkMask, unrelated.chunkMask, nativeLeft.chunkMask = 63, 29, 8, 15
local alreadyHidden = mesh('left_spare', '5485625504502337650ULL', false)
local leftLight = mesh('Light1L_Heat_Blade', nil, true)
local rightLight = mesh('Light1R_Heat_Blade', nil, true)
local otherLight = mesh('door_light', nil, true)
local inScene = false
local weapon = {GetEntityID=function() return {hash=2} end, GetItemID=function() return 'mantis' end}
weapon.GetGame = function() return 'game' end
weapon.GetItemData = function() return 'mantis_item' end
weapon.FindComponentByName = function(_, name)
    assert(name == 'fx_slots')
    return {GetSlotTransform=function(_, slot) return true, {slot=slot} end}
end
local leftSlot = {GetEntityID=function() return {hash=3} end, GetItemID=function() return 'mantis' end}
local normalWeapon = ScriptedPuppet.GetActiveWeapon
ScriptedPuppet.GetActiveWeapon = function() return active == 'mantis' and weapon or nil end
Game.PCOMantisPose = function() return true end
TweakDBID = {new=function(id) return id end}
Game.GetTransactionSystem = function()
    return {GetItemInSlot=function(_, owner, slot)
        assert(owner == player)
        return slot == 'AttachmentSlots.WeaponLeft' and leftSlot or weapon
    end}
end
Game.VREntityComponentsOf = function(owner, class)
    if class == 'entLightComponent' then
        if owner == leftSlot then return {leftLight, otherLight} end
        if owner == weapon then return {rightLight} end
        return {}
    end
    -- The blade assets are entSkinnedMeshComponent, not a subclass of entMeshComponent.
    if class ~= 'entSkinnedMeshComponent' then return {} end
    return owner == player and {leftEdge, leftDuplicate, leftShell, arm, nativeLeft, unrelated, alreadyHidden, {}}
        or {rightEdge, rightShell}
end
Game.VRComponentChangeResource = function(component, resource, wait)
    assert(not wait)
    local l = component == leftShell
    assert(l or component == rightShell)
    local stowed = resource:match('holstered_') ~= nil
    if stowed then
        assert((component.meshAppearance == 'default' or l and component.meshAppearance == 'player_skin')
            and component.chunkMask == (l and 15 or 7))
        component.mesh.hash = l and '6221173500735319214ULL' or '12719771951750588747ULL'
    else
        assert(resource:match('_mechanisms%.mesh$') and component.meshAppearance == 'thermal')
        assert(component.chunkMask == (l and 15 or 7))
        component.mesh.hash = l and '12549198157465642982ULL' or '15397803133116183675ULL'
    end
    return true
end
Game.VRSceneOwnsBody = function() return inScene end
local sounds, spawned, stopped, started = {}, {}, 0, 0
GameObject = {PlaySoundEvent=function(owner, cue)
    assert(owner == player)
    sounds[#sounds+1] = cue
end}
gamedataDamageType = {Thermal='thermal'}
RPGManager = {GetDominatingDamageType=function(game, data)
    assert(game == 'game' and data == 'mantis_item')
    return 'thermal'
end}
GameObjectEffectHelper = {
    StopEffectEvent=function(owner, name)
        assert(owner == weapon and name == 'idle_thermal')
        stopped = stopped+1
    end,
    StartEffectEvent=function(owner, name, loop)
        assert(owner == weapon and name == 'idle_thermal' and loop)
        started = started+1
    end,
}
FxResource = {new=function() return {} end}
WorldPosition = {ToVector4=function(v) return v end}
WorldTransform = {
    TransformPoint=function(pose, offset)
        assert(pose.slot == 'mantis_main_R' and offset.x == .025)
        return offset
    end,
    SetPosition=function(pose, p) pose.position = p end,
}
Game.GetFxSystem = function()
    return {SpawnEffect=function(_, resource, pose, ignoreTimeDilation)
        assert(resource.effect:find('w_mantisblades_idle_thermal.effect', 1, true) and not ignoreTimeDilation)
        local fx = {slot=pose.slot, moves=0}
        fx.UpdateTransform = function(self, target)
            assert(self.slot == target.slot)
            self.moves = self.moves+1
        end
        fx.Kill = function(self) self.killed = true end
        spawned[#spawned+1] = fx
        return fx
    end}
end
active = nil
dofile(path .. '/init.lua')
events.onInit()
release()
gesture(2, 1)
check('draw cues wait for an actual animation', #sounds == 0)
active = 'mantis'
tick(12)
check('one draw plays each of the authored cues once', #sounds == 4 and sounds[1] == 'w_cyb_mantis_mechanical'
    and sounds[3] == 'w_cyb_mantis_scrape_medium')
check('solo thermal suppresses the paired emitter and follows the open right slot', stopped > 0 and #spawned == 1
    and spawned[1].slot == 'mantis_main_R' and spawned[1].moves > 0 and started == 0)
check('only the closed side is hidden across the verified blade meshes', not leftEdge.visible
    and rightEdge.visible and arm.visible and not alreadyHidden.visible)
check('only the closed side heat light is hidden on the matching attachment', not leftLight.visible
    and rightLight.visible and otherLight.visible and has('light_left=1 light_right=1'))
check('a closed side uses its original stowed arm resource', leftShell.mesh.hash == '6221173500735319214ULL'
    and rightShell.mesh.hash == '15397803133116183675ULL' and arm.visible)
check('a single stowed sleeve replaces the deployed layers on the closed side', leftDuplicate.chunkMask == 0
    and leftDuplicate.mesh.hash == '12549198157465642982ULL' and arm.chunkMask == 0
    and unrelated.chunkMask == 8 and rightShell.chunkMask == 7)
tick(4)
check('the chosen sleeve does not change between scans', leftShell.mesh.hash == '6221173500735319214ULL'
    and leftDuplicate.chunkMask == 0 and nativeLeft.chunkMask == 15)
inScene = true
tick(1)
check('scene ownership restores only the components we hid', leftEdge.visible and leftLight.visible
    and not alreadyHidden.visible and leftDuplicate.chunkMask == 63 and arm.chunkMask == 29)
inScene = false
tick(3)
check('gameplay resumes the stowed appearance', not leftEdge.visible)
gesture(1, 1)
check('reopening restores the edge and light during the opening clip', leftEdge.visible and rightEdge.visible
    and leftLight.visible and rightLight.visible)
check('opening restores the deployed original resource and material', leftShell.mesh.hash == '12549198157465642982ULL'
    and leftShell.meshAppearance == 'thermal' and leftShell.chunkMask == 15 and leftDuplicate.chunkMask == 63
    and arm.chunkMask == 29)
tick(10)
check('both open hands restore vanilla thermal and dispose of the solo emitter',
    spawned[#spawned].killed and started >= 1)
local beforeFold = #sounds
gesture(2, -1)
tick(12)
check('fold plays the three stock sounds once', #sounds == beforeFold+3
    and sounds[beforeFold+1] == 'w_cyb_mantis_unequip'
    and sounds[beforeFold+2] == 'w_cyb_mantis_whoosh_synth' and sounds[beforeFold+3] == 'w_cyb_mantis_ring')
check('closing a blade on the item hides that edge', not rightEdge.visible and not rightLight.visible
    and leftEdge.visible and leftLight.visible)
check('folding just the right blade moves heat ownership to the left slot',
    spawned[#spawned].slot == 'mantis_main_L' and not spawned[#spawned].killed)
events.onShutdown()
check('shutdown disposes of the solo effect', spawned[#spawned].killed)
check('shutdown restores the edge and leaves unrelated visuals untouched', rightEdge.visible and rightLight.visible
    and arm.visible and not alreadyHidden.visible)
events.onInit()
release()
gesture(2, -1)
tick(12)
check('a second one-arm close owns the edge again', not rightEdge.visible and not rightLight.visible)
active = nil
tick(2)
check('leaving Mantis equipment cannot turn its assets back on', not rightEdge.visible and not rightLight.visible)
check('resource overrides are restored when leaving Mantis equipment', rightShell.mesh.hash == '15397803133116183675ULL')
local normalComponents = Game.VREntityComponentsOf
Game.VREntityComponentsOf = function(owner, class)
    if class == 'entLightComponent' then error('light component API absent') end
    return normalComponents(owner, class)
end
leftEdge.visible = true
dofile(path .. '/init.lua')
events.onInit()
release()
gesture(2, 1)
active = 'mantis'
tick(12)
check('a missing light API leaves edge hiding active', not leftEdge.visible and has('event=stowed_light_unavailable'))
events.onShutdown()
active, nativeLeft.visible = nil, true
dofile(path .. '/init.lua')
events.onInit()
release()
gesture(2, 1)
active = 'mantis'
tick(12)
check('a visible factory sleeve takes precedence over replacing another component',
    nativeLeft.chunkMask == 15 and leftShell.mesh.hash == '12549198157465642982ULL'
    and leftShell.chunkMask == 0 and arm.chunkMask == 0)
events.onShutdown()
check('factory sleeve and retired overlays retain the game masks',
    nativeLeft.chunkMask == 15 and leftShell.chunkMask == 15 and arm.chunkMask == 29)
active = nil
dofile(path .. '/init.lua')
events.onInit()
release()
gesture(2, 1)
nativeLeft.visible = false
active = 'mantis'
tick(8)
check('a swapped sleeve inherits the previously visible native skin', leftShell.meshAppearance == 'player_skin')
events.onShutdown()
active = nil
sounds = {}
dofile(path .. '/init.lua')
events.onInit()
release()
triggers[1], triggers[2] = 1, 1
velocities[1], velocities[2] = point(0,1.2,0), point(0,1.2,0)
tick(3)
release()
velocities[1], velocities[2] = point(0,0,0), point(0,0,0)
active = 'mantis'
tick(10)
check('simultaneous opening sounds play one copy per cue', #sounds == 4)
triggers[1], triggers[2] = 1, 1
velocities[1], velocities[2] = point(0,-1.2,0), point(0,-1.2,0)
tick(3)
release()
velocities[1], velocities[2] = point(0,0,0), point(0,0,0)
tick(12)
check('simultaneous folding sounds play one copy of the fold cues', #sounds == 7)
events.onShutdown()

local rightDuplicate = mesh('right_mechanisms2035', '15397803133116183675ULL', true)
local nativeRight = mesh('native_right_sleeve', '15245066974529976177ULL', false)
nativeLeft.mesh.hash = '6425049843978974652ULL'
player.GetResolvedGenderName = function() return 'Male' end
rightDuplicate.meshAppearance, rightDuplicate.chunkMask = 'thermal', 63
nativeRight.meshAppearance, nativeRight.chunkMask = 'player_skin', 7
leftDuplicate.renderingPlaneAnimationParam = 'renderPlane'
rightDuplicate.renderingPlaneAnimationParam = 'renderPlane'
nativeLeft.plane, nativeRight.plane = 0, 0
leftEdge.visible, rightEdge.visible, nativeLeft.visible = true, true, true
nativeRight.visible = true
local rightProgress, rightPreparedAt
Game.PCOMantisPose = function(_, _, right)
    rightProgress = right
    return true
end
Game.VREntityComponentsOf = function(owner, class)
    if class == 'entSkinnedMeshComponent' and owner == player then
        return {leftEdge, leftDuplicate, leftShell, arm, nativeLeft,
            rightEdge, rightDuplicate, rightShell, nativeRight}
    end
    return {}
end
Game.PCOMantisMeshReady = function(component)
    return not component.drawable or component.drawable == component.mesh.hash
end
Game.PCOMantisSleevePlane = function(component) return component.plane or 2 end
Game.VRComponentDissolveReady = function(component)
    return component.attached ~= false
end
local dissolveCalls = {[nativeLeft]=0, [nativeRight]=0}
Game.VRPhysicalMelee = function() return true end
Game.PCOMantisSleeveCanReveal = function(component) return component.mayReveal == true end
Game.VRComponentDissolve = function(component, hidden, mode)
    assert(dissolveCalls[component] ~= nil and not hidden and mode == 2 and component.mayReveal)
    dissolveCalls[component] = dissolveCalls[component]+1
    return true
end
Game.VRComponentChangeResource = function(component, resource, wait)
    assert(not wait and (component == leftDuplicate or component == rightDuplicate))
    assert(component.chunkMask == 0)
    local l = component == leftDuplicate
    component.drawable = component.drawable or component.mesh.hash
    if resource:find('holstered_', 1, true) then
        if not l then rightPreparedAt = rightProgress end
        assert(resource:find('a0_003_ma__',1,true), 'the backup mesh must follow V even when the donor is female')
        component.mesh.hash = l and '6425049843978974652ULL' or '15245066974529976177ULL'
    else
        component.mesh.hash = l and '12549198157465642982ULL' or '15397803133116183675ULL'
    end
    return true
end
active = 'mantis'
dofile(path .. '/init.lua')
events.onInit()
release()
nativeLeft.visible, nativeRight.visible = false, false
gesture(2, -1)
tick(5)
check('the staged sleeve starts loading before the fold reaches its stop', rightPreparedAt > 0 and rightPreparedAt <= .38)
check('the spare casing loads the sleeve without replacing the visible casing', rightShell.chunkMask == 7
    and rightShell.mesh.hash == '15397803133116183675ULL' and rightDuplicate.chunkMask == 0
    and rightDuplicate.mesh.hash == '15245066974529976177ULL' and not Game.PCOMantisMeshReady(rightDuplicate))
rightDuplicate.drawable = rightDuplicate.mesh.hash
rightDuplicate.attached = false
tick(2)
check('a loaded but detached sleeve keeps the old casing visible', rightDuplicate.chunkMask == 7
    and rightShell.chunkMask == 7 and leftShell.chunkMask == 15)
rightDuplicate.attached = true
tick(1)
check('the prepared sleeve replaces the deployed layers only after the drawable is loaded',
    rightDuplicate.chunkMask == 7 and rightShell.chunkMask == 0 and leftShell.chunkMask == 15)
nativeRight.visible = true
tick(2)
check('the factory sleeve can take over a temporarily prepared sleeve', nativeRight.chunkMask == 7
    and rightDuplicate.chunkMask == 0 and rightShell.chunkMask == 0)
nativeRight.visible = false
for _ = 1, 3 do
    tick(1)
    check('an absent factory sleeve never restores a deployed overlay over the backup', rightShell.chunkMask == 0)
end
check('the loaded backup returns as soon as the factory sleeve disappears', rightDuplicate.chunkMask == 7)
gesture(2, 1)
check('opening shows the original casing while the spare restores offscreen', rightShell.chunkMask == 7
    and rightDuplicate.chunkMask == 0 and rightDuplicate.mesh.hash == '15397803133116183675ULL')
rightDuplicate.drawable = rightDuplicate.mesh.hash
tick(8)
check('after loading its original mesh the spare recovers its original mask', rightDuplicate.chunkMask == 63)
rightPreparedAt = nil
gesture(2, -1)
for _ = 1, 6 do
    if rightPreparedAt then break end
    tick(1)
end
rightDuplicate.drawable = rightDuplicate.mesh.hash
tick(1)
check('a prepared sleeve stays hidden while the cutter still moves', rightProgress > 0
    and rightShell.chunkMask == 7 and rightDuplicate.chunkMask == 0 and rightEdge.visible)
tick(3)
local requestsBeforeHandoff = retracted
rightDuplicate.plane = -1
gesture(1, -1)
tick(7)
leftDuplicate.drawable = leftDuplicate.mesh.hash
for _ = 1, 10 do
    if retracted > requestsBeforeHandoff then break end
    tick(1)
end
check('a double fold actually puts away the weapon so other mods see empty hands',
    retracted == requestsBeforeHandoff+1 and has('event=request action=retract side=right'))
check('the left donor uses the matching channel and is pinned for the transfer',
    leftDuplicate.renderingPlaneAnimationParam == 'None' and has('event=stowed_arm_plane_pinned side=left'))
active = nil
rightShell.chunkMask = 7
tick(2)
check('confirmed holster holds the known sleeves during the native appearance gap', rightDuplicate.chunkMask == 7
    and rightShell.chunkMask == 0 and leftShell.chunkMask == 0)
nativeLeft.visible, nativeRight.visible, nativeRight.attached = true, true, false
tick(1)
check('native holster waits for the game sleeve to attach before retiring the backup',
    rightDuplicate.mesh.hash == '15245066974529976177ULL' and rightShell.chunkMask == 0)
nativeRight.attached = true
nativeLeft.mayReveal, nativeRight.mayReveal = true, false
nativeLeft.plane = 2
tick(1)
check('clearing the dissolve does not immediately retire the backup sleeve', leftDuplicate.chunkMask == 15)
tick(2)
check('an attached native sleeve in the drawn plane preserves the backup', leftDuplicate.chunkMask == 15)
nativeLeft.plane = 0
tick(2)
check('the ready native side takes over without overlaying the still-ready backup', leftDuplicate.chunkMask == 0
    and rightDuplicate.chunkMask == 7 and nativeLeft.chunkMask == 15 and nativeRight.chunkMask == 7)
check('instant reveal leaves a factory sleeve untouched while the engine owns its visibility',
    dissolveCalls[nativeLeft] == 1 and dissolveCalls[nativeRight] == 0)
nativeRight.mayReveal = true
nativeLeft.attached = false
tick(1)
check('a disappearing native proxy restores the previously loaded backup', leftDuplicate.chunkMask == 15
    and rightDuplicate.chunkMask == 7)
nativeLeft.attached = true
tick(8)
check('holster keeps prepared sleeves loaded offscreen once the two factory sleeves are present', nativeRight.chunkMask == 7
    and nativeLeft.chunkMask == 15 and rightDuplicate.mesh.hash == '15245066974529976177ULL'
    and leftDuplicate.mesh.hash == '6425049843978974652ULL' and leftDuplicate.chunkMask == 0
    and leftDuplicate.renderingPlaneAnimationParam == 'renderPlaneLeftArm' and rightDuplicate.chunkMask == 0)
check('native holster does not restore the two opened carters over the stowed meshes', leftShell.chunkMask == 0
    and rightShell.chunkMask == 0)
check('a newly reattached sleeve repeats its reveal while the uninterrupted sleeve does so once',
    dissolveCalls[nativeLeft] == 2 and dissolveCalls[nativeRight] == 1)
gesture(2, 1)
nativeLeft.visible = false
active = 'mantis'
tick(1)
check('the opposite carter stays hidden from the first frame of a solo deployment', leftShell.chunkMask == 0
    and arm.chunkMask == 0 and leftDuplicate.mesh.hash == '6425049843978974652ULL'
    and leftDuplicate.chunkMask == 15)
rightDuplicate.plane = 2
nativeRight.visible = false
rightDuplicate.drawable = rightDuplicate.mesh.hash
tick(8)
local requestsBeforeRetention = retracted
gesture(2, -1)
for _ = 1, 20 do
    rightDuplicate.drawable = rightDuplicate.mesh.hash
    if retracted > requestsBeforeRetention then break end
    tick(1)
end
check('both backups allow the game to remove the active weapon', retracted == requestsBeforeRetention+1)
active = nil
nativeLeft.visible, nativeRight.visible = true, true
leftDuplicate.visible = false
tick(32)
check('the same arms remain visible in unarmed gameplay', leftDuplicate.chunkMask == 15
    and rightDuplicate.chunkMask == 7 and nativeLeft.chunkMask == 0 and nativeRight.chunkMask == 0
    and has('event=stowed_arm_retained unarmed=true') and has('event=stowed_arm_reattach side=left'))
rightDuplicate.attached = false
tick(1)
check('losing a backup returns both arms to the game', nativeLeft.chunkMask == 15 and nativeRight.chunkMask == 7)
events.onShutdown()
check('shutdown restores the resources and masks of cached sleeves', leftDuplicate.mesh.hash == '12549198157465642982ULL'
    and rightDuplicate.mesh.hash == '15397803133116183675ULL' and leftDuplicate.chunkMask == 63
    and leftDuplicate.renderingPlaneAnimationParam == 'renderPlane' and rightDuplicate.chunkMask == 63)
local permanentLeft = mesh('pco_mantis_stowed_left', '6425049843978974652ULL', true)
local permanentRight = mesh('pco_mantis_stowed_right', '15245066974529976177ULL', true)
permanentLeft.chunkMask, permanentLeft.plane = 0, 0
permanentRight.chunkMask, permanentRight.plane = 0, 0
permanentLeft.renderingPlaneAnimationParam = 'renderPlaneLeftArm'
permanentRight.renderingPlaneAnimationParam = 'renderPlane'
Game.VREntityComponentsOf = function(owner, class)
    if owner ~= player or class ~= 'entSkinnedMeshComponent' then return {} end
    if active then return {leftEdge, leftShell, leftDuplicate, arm, nativeLeft, permanentLeft,
        rightEdge, rightShell, rightDuplicate, nativeRight, permanentRight} end
    return {nativeLeft, nativeRight, permanentLeft, permanentRight}
end
Game.VRComponentChangeResource = function() return false end
nativeLeft.visible, nativeRight.visible = true, true
nativeLeft.chunkMask, nativeRight.chunkMask = 15, 7
rightDuplicate.attached, leftDuplicate.visible = true, true
active = nil
dofile(path .. '/init.lua')
events.onInit()
tick(2)
gesture(2, 1)
active = 'mantis'
nativeLeft.visible, nativeRight.visible = false, false
tick(12)
check('an independent full sleeve keeps the correct look on the unused arm', permanentLeft.chunkMask == 15
    and permanentLeft.meshAppearance == 'player_skin' and permanentRight.chunkMask == 0)
local beforePermanentHolster = retracted
gesture(2, -1)
tick(20)
check('independent sleeves are both attached before native holster is requested', retracted == beforePermanentHolster+1
    and permanentLeft.chunkMask == 15 and permanentRight.chunkMask == 7)
active = nil
nativeLeft.visible, nativeRight.visible = true, true
tick(32)
check('removing all equipment layers leaves only the same independent sleeves visible', permanentLeft.chunkMask == 15
    and permanentRight.chunkMask == 7 and nativeLeft.chunkMask == 0 and nativeRight.chunkMask == 0)
events.onShutdown()
check('shutting down hides the independent sleeves and restores the game arms', permanentLeft.chunkMask == 0
    and permanentRight.chunkMask == 0 and nativeLeft.chunkMask == 15 and nativeRight.chunkMask == 7)
player.GetResolvedGenderName = nil
Game.PCOMantisMeshReady, Game.VRComponentDissolveReady = nil, nil
Game.PCOMantisSleeveCanReveal, Game.VRComponentDissolve = nil, nil
Game.PCOMantisSleevePlane = nil
Game.VRPhysicalMelee = nil

local slideMode, climbTime, probeCalls, sparks, chipMarks, trailMarks, climbResets = 'released', 0, 0, 0, 0, 0, 0
local gripSide, failures, fallbackCount, sparksStopped = nil, 0, 0, 0
local marksStopped, slideZ, slideGap = 0, 1, false
local ledgeProfile, ledgeStarted, ledgeProbed = nil, false, false
local ledgeStarts = 0
local wallrunTest={x=0}
ObserveBefore = function() wallrunTest.playerActionHooked = true end
local previousShared = GetVRSharedSlot
GetVRSharedSlot = function(slot)
    if slot == 49 or slot == 155 then return slot == gripSide and 1 or 0 end
    return previousShared(slot)
end
player.GetWorldPosition = function() return ledgeProfile and point(0,.45,.28) or point(0,0,2) end
Game.PCOMantisClimbReady = function() return true end
Game.PCOMantisPose = function() return true end
Game.VRSceneOwnsBody = function() return false end
Game.VRCyberwareFrame = function()
    return {point(2,0,2,climbTime), point(0,0,0,climbTime), point(0,0,1), point(0,.4+climbTime*.001,1),
        point(0,0,0,1), point(0,0,0,1), point(0,.40,1), point(0,.80,1)}
end
Game.GetSpatialQueriesSystem = function()
    return {GetPlayerObstacleSystem=function()
        return {GetCurrentClimbInfo=function()
            if ledgeProfile ~= 'native' then return nil end
            return {climbValid=true, descResult={topPoint=point(0,.83,1.15), collisionNormal=point(0,-1,0), topNormal=point(0,0,1)}}
        end}
    end, SyncRaycastByCollisionGroup=function(_, a, b, collision, staticOnly)
        if failures > 0 then failures = failures-1; error('transient query error') end
        if collision == 'Static' then return false end
        assert(collision == 'Interaction' and staticOnly)
        fallbackCount = fallbackCount+1
        if slideGap then return false end
        if ledgeProfile then
            local top = ledgeProfile == 'setback' and 1.39 or ledgeProfile == 'native' and .94 or 1.13
            local floorEdge = (ledgeProfile == 'setback' or ledgeProfile == 'native') and 1.02 or .81
            if b.z < a.z and math.abs(a.y-b.y) < .001 and a.y >= floorEdge and b.z <= top and a.z >= top then
                ledgeProbed = true
                if ledgeProfile == 'narrow' and math.abs(a.x) > .15 then return false end
                return true, {position=point(a.x,a.y,top), normal=point(0,0,1), material='metal'}
            end
            if ledgeProfile == 'blocked' and a.y < .81 and b.y > .81 and a.z > top then
                return true, {position=point(a.x,.95,a.z), normal=point(0,-1,0), material='metal'}
            end
            if (a.y < .81 and b.y > .81 or b.y < .81 and a.y > .81) and a.z <= top then
                return true, {position=point(b.x,.81,b.z), normal=point(0,-1,0), material='metal'}
            end
            return false
        end
        return true, {position=point(b.x,.81,b.z), normal=point(0,-1,0), material='metal'}
    end}
end
Game.GetFxSystem = function()
    return {SpawnEffect=function(_, resource, transform)
        local mark = resource.effect:find('_decal_', 1, true)
        if mark then
            if slideMode=='wallrun' and math.abs(transform.forward.z)>.9 then
                wallrunTest.horizontal=true
            else
                assert(transform.up.y == -1 and math.abs(transform.forward.x) > .9)
            end
            if resource.effect:find('metal_decal_lc.effect', 1, true) then chipMarks = chipMarks+1
            elseif resource.effect:find('metal_decal_chainsword', 1, true) then trailMarks = trailMarks+1
            else error('unexpected decal') end
        else
            assert(resource.effect:find('imp_metal_refl_chainsword', 1, true)
                or resource.effect:find('imp_metal_refl_katana', 1, true)
                or resource.effect:find('w_mantis_blade_thermal_trail', 1, true)
                or resource.effect:find('w_mantis_blade_electric_trail', 1, true)
                or resource.effect:find('w_mantis_blade_chemical_trail', 1, true))
            lastSparkEffect = resource.effect
            sparks = sparks+1
        end
        return {Kill=function()
            if mark then marksStopped = marksStopped+1 else sparksStopped = sparksStopped+1 end
        end}
    end}
end
FxResource = {new=function() return {} end}
WorldTransform = {new=function() return {} end, SetPosition=function(transform, p) transform.position=p end,
    SetOrientation=function(transform, q) transform.forward, transform.up = q.forward, q.up end}
Quaternion = {BuildFromDirectionVector=function(forward, up) return {forward=forward,up=up} end}
Game.PCOMantisClimbStep = function(owner, dt, rows)
    assert(owner == player)
    if dt == 0 then climbResets = climbResets+1; assert(#rows == 0); return {} end
    climbSteps = (climbSteps or 0)+1
    assert(#rows == 24 and rows[1].x == 1 and math.abs(rows[1].z - 5.5) < .001 and rows[2].y == 0 and rows[13].y == 1)
    local none = point(0,0,0,0)
    local result = {point(0,0,0,1), none, none, none, none, none, point(-.06,0,1,.9), point(.06,0,1,.9)}
    if slideMode=='wallrun' then
        wallrunTest.x=wallrunTest.x+.20
        wallrunTest.rows=rows
        result[1]=point(0,0,4,1)
        result[4],result[5]=point(wallrunTest.x,.81,slideZ),point(0,-1,0,1)
        result[9],result[10]=point(0,0,4,1),point(4,0,0,1)
        result[12]=point(4,0,0,1)
    elseif slideMode == 'start' or slideMode == 'holding' then
        assert(rows[13].z == 1 and rows[13].w == 1 and rows[17].y > .50 and rows[23].w == 1)
        assert(rows[slideMode == 'start' and 18 or 20].w == (slideGap and 0 or 1))
        result[1] = point(0, slideMode == 'start' and 2 or 0, 3, 1)
        slideZ = slideMode == 'start' and 1 or slideZ-.10
        result[4], result[5] = point(0,.81,slideZ), point(0,-1,0,1)
    elseif slideMode == 'gripped' then
        assert(rows[13].z == 1 and rows[13].w == 0 and rows[23].w == 1)
        result[4], result[5] = point(0,.81,slideZ), point(0,-1,0,0)
    elseif slideMode == 'launch' then
        assert(rows[13].z == 0 and rows[13].w == 0 and rows[23].z < -1 and rows[23].w == 1)
        result[1], result[6] = point(0,3,0,1), point(0,0,4.5,1)
    elseif slideMode == 'backflip' then
        assert(rows[1].w == 1 and rows[13].z == 0)
        result[1], result[6] = point(0,3,0,1), point(0,-4,5.8,2)
    elseif slideMode == 'ledge' then
        assert(rows[13].z == 1 and rows[13].w == 0)
        if rows[24].w > .5 then
            local height = ledgeProfile == 'setback' and 1.39 or ledgeProfile == 'native' and .94 or 1.13
            assert((ledgeProfile == 'open' or ledgeProfile == 'setback' or ledgeProfile == 'native') and math.abs(rows[24].y-1.25) < .001
                and math.abs(rows[24].z-height) < .001)
            if ledgeProfile == 'native' then assert(math.abs(rows[24].w-1.21) < .001) end
            result[9] = point(1,1,0,1)
            ledgeStarted = true
            ledgeStarts = ledgeStarts+1
        elseif not ledgeStarted then
            result[4], result[5] = point(0,.81,ledgeProfile == 'setback' and 1.77 or 1), point(0,-1,0,0)
            result[9], result[10] = point(0,0,0,1), point(0,0,1,1)
        else
            result[9] = point(2,0,0,1)
        end
    else
        assert(rows[13].z == 0 and rows[13].w == 0 and rows[18].w == 0)
    end
    return result
end
Game.PCOMantisClimbFeet = function(rows)
    if slideGap then
        assert(rows[1].x == 0 and rows[1].y == 0 and #rows == 3)
        return false
    elseif ledgeProfile then
        assert(rows[1].x <= 7 and rows[1].y <= 7 and #rows == 3+2*(rows[1].x+rows[1].y))
    else
        assert(rows[1].x == 7 and rows[1].y == 7 and #rows == 31)
    end
    probeCalls = probeCalls+1
    return true
end
active = 'mantis'
Game.VREntityComponentsOf, GameObjectEffectHelper = nil, nil
ScriptedPuppet.GetActiveWeapon = normalWeapon
Game.VRWeaponInLeftHand = function() return player.pcoTestWeaponLeft == true end
ObserveAfter=function(_,method,cb) if method=='OnAction' then wallrunTest.axis=cb end end
dofile(path .. '/init.lua')
events.onInit()
ObserveAfter=nil
local function climbTick()
    climbTime = climbTime + 50
    tick(1)
end
climbTick()
check('the climb runtime does not observe the game jump action', not wallrunTest.playerActionHooked)
slideMode, gripSide = 'start', 49
triggers[2] = 1
climbTick()
slideMode = 'holding'
velocities[2] = point(0,-3,0)
for _ = 1, 3 do climbTick() end
velocities[2] = point(0,0,0)
climbTick()
check('climb drives foot probes, sparks, a plant mark and moving wall scratches', probeCalls >= 2 and sparks >= 1
    and chipMarks == 1 and trailMarks >= 1
    and has('event=climb_slide_start side=right surface=interaction_static') and not has('event=climb_slide_start side=left')
    and has('event=climb_impact_fx sparks=true mark=true') and fallbackCount > 0)
do
    local function stick(axis,input)
        wallrunTest.axis(player,{GetName=function() return axis end,GetValue=function() return input end})
    end
    slideMode='wallrun'
    stick('MoveX',.8)
    stick('MoveY',.6)
    climbTick()
    check('stick axes reach climb without a previous finisher',wallrunTest.rows and wallrunTest.rows[6].w==.8
        and wallrunTest.rows[17].w==.6 and has('event=wallrun_start source=stick'))
    climbTick()
    check('wallrun probes ahead along the actual face and leaves lateral scratches',
        math.abs(wallrunTest.rows[20].x-.4)<.001 and math.abs(wallrunTest.rows[20].z-slideZ)<.001 and wallrunTest.horizontal)
    stick('MoveX',-.9)
    stick('MoveY',0)
    climbTick()
    check('switching directions reaches native hand packets',wallrunTest.rows[6].w==-.9 and wallrunTest.rows[17].w==0)
    for _=1,6 do climbTick() end
    check('stale joystick samples expire',wallrunTest.rows[6].w==0)
    slideMode='holding'
    climbTick()
    check('neutral stick returns to slide',has('event=wallrun_end'))
end
local scratchesBeforeGap = trailMarks
slideGap = true
climbTick()
climbTick()
check('the trail and sparks stop even while the native grip is still detaching at an edge', trailMarks == scratchesBeforeGap
    and sparksStopped == sparks)
slideGap = false
slideMode = 'gripped'
triggers[2] = 0
velocities[2] = point(0,0,-1.6)
climbTick()
climbTick()
slideMode, gripSide = 'launch', nil
climbTick()
check('release stops sparks while the wall marks remain in place', marksStopped == 0 and sparksStopped == sparks
    and has('event=climb_launch speed_mps=4.50 vertical_mps=4.50 source=grip_release') and has('event=climb_pull_out side=right'))
player.PCOMantisSetClimbNoFallFx = function(self, on) self.pcoTestNoFall = on end
Quaternion.new = function(i, j, k, r) return {i=i, j=j, k=k, r=r} end
player.pcoTestCam = {q={i=0, j=0, k=0, r=1}, writes=0,
    GetLocalOrientation=function(self) return self.q end,
    SetLocalOrientation=function(self, q) self.q, self.writes = q, self.writes + 1 end}
player.GetFPPCameraComponent = function(self) return self.pcoTestCam end
slideMode = 'backflip'
climbTick()
check('a two-blade backflip is requested by default, logged and covered by the fall protection',
    has('vertical_mps=5.80 source=backflip') and has('event=climb_backflip vertical_mps=5.80')
    and player.pcoTestNoFall == true and has('event=climb_backflip_spin ready=true duration_s=0.89'))
-- Le vol laisse la grimpe expirer : le compteur de remises à zéro, attendu par le test de menu suivant, est rétabli.
player.pcoTestResets = climbResets
slideMode = 'released'
tick(9)
check('the backflip turns the FPP camera backwards around its lateral axis during the flight',
    player.pcoTestCam.writes >= 8 and player.pcoTestCam.q.i > .99 and math.abs(player.pcoTestCam.q.r) < .12
    and player.pcoTestCam.q.j == 0 and player.pcoTestCam.q.k == 0)
tick(12)
check('the camera ends the backflip upright, exactly at its original orientation',
    has('event=climb_backflip_spin end=done turned_deg=') and player.pcoTestCam.q.r == 1 and player.pcoTestCam.q.i == 0)
slideMode = 'backflip'
climbTick()
slideMode = 'released'
tick(3)
menu = true
tick(1)
menu = false
check('opening a menu mid-flip restores the camera at once',
    has('event=climb_backflip_spin end=menu') and player.pcoTestCam.q.r == 1 and player.pcoTestCam.q.i == 0)
do
    local angle, writes = 0, player.pcoTestCam.writes
    Game.VRViewWorldRot = function()
        return {i=math.sin(angle/2),j=0,k=0,r=math.cos(angle/2)}
    end
    events.onInit()
    Game.SetBPVRBackflipPitch = function(a) angle = a; return true end
    slideMode = 'backflip'
    climbTick()
    slideMode = 'released'
    tick(9)
    check('the shared VR heading receives half a turn without rotating the FPP component twice',
        math.abs(angle-math.pi) < .24 and player.pcoTestCam.writes == writes)
    menu = true
    tick(1)
    menu = false
    check('opening a menu resets the shared pitch', angle == 0 and has('route=vr view=inverted'))
    Game.SetBPVRBackflipPitch = nil
    slideMode = 'backflip'
    climbTick()
    slideMode = 'released'
    tick(21)
    check('a stationary VR pose is distinguished from FPP rotation', has('route=fpp view=partial'))
    local savedShared, savedGameShared = GetVRSharedSlot, Game.GetVRSharedSlot
    local savedPosition, savedCamera = rawget(Game,'VRViewWorldPos'), rawget(Game,'GetCameraSystem')
    local find,orientation=player.FindComponentByName,player.GetWorldOrientation
    local running, deleted, pitch = false, false, 0
    GetVRSharedSlot = function(k)
        if k == 142 or k == 230 then return 1 end
        if k >= 227 and k <= 229 then return 0 end
        return savedShared(k)
    end
    Game.GetVRSharedSlot = GetVRSharedSlot
    Game.VRViewWorldPos = function() return point(0,0,3.55) end
    Game.GetCameraSystem = function()
        return {GetActiveCameraFOV=function() return 75 end,
            GetActiveCameraForward=function() return point(0,math.cos(pitch),math.sin(pitch)) end}
    end
    player.GetWorldOrientation=function() return {i=0,j=0,k=0,r=1} end
    player.FindComponentByName=function(_,name)
        if name=='pco_flip_camera' then return {
            IsEnabled=function() return true end, IsHighPriority=function() return false end,
            GetFOV=function() return 60 end, SetFOV=function() end, SetIsHighPriority=function() end,
            GetLocalOrientation=player.GetWorldOrientation, GetLocalPosition=function() return point(0,0,0) end,
            SetLocalTransform=function(_,pos,q) pitch=2*math.atan2(q.i,q.r) end,
            Activate=function() running=true end, Deactivate=function() running=false; deleted=true end} end
    end
    events.onInit()
    slideMode = 'backflip'
    climbTick()
    slideMode = 'released'
    tick(6)
    check('la caméra temporaire tourne vers le haut et en arrière',running and pitch > .65 and pitch < math.pi)
    tick(15)
    local measured
    for _, line in ipairs(logs) do
        measured = tonumber(line:match('route=director.-director_signed_deg=(%-?%d+)')) or measured
    end
    check('retour après rotation arrière de la caméra du jeu',not running and deleted
        and measured and measured >= 340 and measured <= 361)
    deleted=false
    slideMode = 'backflip'
    climbTick()
    slideMode = 'released'
    tick(5)
    menu=true
    tick(1)
    menu=false
    check('interruption du salto par un menu sans caméra orpheline', not running and deleted)
    player.FindComponentByName,player.GetWorldOrientation=find,orientation
    GetVRSharedSlot, Game.GetVRSharedSlot = savedShared, savedGameShared
    Game.VRViewWorldPos, Game.GetCameraSystem, Game.VRViewWorldRot = savedPosition,savedCamera,nil
    events.onInit()
end
player.PCOMantisSetClimbNoFallFx, player.pcoTestNoFall = nil, nil
player.GetFPPCameraComponent, player.pcoTestCam, Quaternion.new = nil, nil, nil
-- Le test de menu suivant attend une grimpe active : une trame relâchée la rétablit.
slideMode = 'released'
climbTick()
climbResets, player.pcoTestResets = player.pcoTestResets, nil
velocities[2] = point(0,0,0)
menu = true
climbTick()
check('menus clear the native motion command immediately', climbResets == 1 and not has('event=climb_unavailable'))
menu = false
slideMode = 'released'
climbTick()
-- Essai casque du 10 décembre : le scanner ouvert décrochait V du mur.
stepsBeforeScan = climbSteps
scannerOpen = true
climbTick()
climbTick()
scannerOpen = false
check('the scanner keeps V on the wall: the climb keeps stepping and is never cleared',
    climbResets == 1 and climbSteps == stepsBeforeScan+2)
climbTick()
slideMode, gripSide, failures = 'start', 49, 1
triggers[2] = 1
climbTick()
check('a transient query failure clears support and schedules recovery', climbResets == 2 and has('event=climb_retry'))
slideMode, gripSide = 'released', nil
triggers[2] = 0
for _ = 1, 9 do climbTick() end
local oldProbes = probeCalls
slideMode, gripSide = 'start', 49
triggers[2] = 1
climbTick()
check('a fresh grip resumes traversal after a query failure', probeCalls == oldProbes+1)
-- Glisse élémentaire : les lames thermiques, électriques et chimiques sélectionnent le VFX de traînée adapté.
do
    local prevDamageType, prevWeaponFn = gamedataDamageType, player.GetActiveWeapon
    local elemName = 'thermal'
    gamedataDamageType = {Thermal='thermal', Electric='electric', Chemical='chemical', Physical='physical'}
    RPGManager = {GetDominatingDamageType = function() return elemName end}
    player.GetActiveWeapon = function()
        return active and {
            GetItemID = function() return active end,
            GetGame = function() return 'game' end,
            GetItemData = function() return 'itemdata' end,
        }
    end
    for _, spec in ipairs({{'thermal', 'thermal_trail'}, {'electric', 'electric_trail'}, {'chemical', 'chemical_trail'}}) do
        elemName = spec[1]
        slideMode, gripSide, triggers[2] = 'released', nil, 0
        climbTick()
        lastSparkEffect = nil
        slideMode, gripSide, triggers[2] = 'start', 49, 1
        climbTick()
        slideMode = 'holding'
        climbTick()
        check('elemental blade slide spawns matching ' .. spec[1] .. ' FX',
            lastSparkEffect and lastSparkEffect:find(spec[2], 1, true) ~= nil)
    end
    RPGManager = nil
    gamedataDamageType, player.GetActiveWeapon = prevDamageType, prevWeaponFn
end
slideMode, gripSide, triggers[2] = 'released', nil, 0
climbTick()
slideMode, gripSide, ledgeProfile = 'ledge', 49, 'blocked'
for _ = 1, 4 do climbTick() end
check('an obstacle over the rim prevents mantling', ledgeProbed and not ledgeStarted)
ledgeProfile, ledgeProbed = 'narrow', false
for _ = 1, 3 do climbTick() end
check('a ledge without room for the body prevents mantling', ledgeProbed and not ledgeStarted)
ledgeProfile = 'open'
for _ = 1, 4 do climbTick() end
check('pulling at a clear ledge supplies a checked landing to the capsule bridge', ledgeStarted
    and has('event=climb_ledge_started') and has('event=climb_ledge_finished'))
slideMode, gripSide, ledgeProfile, ledgeStarted = 'released', nil, nil, false
climbTick()
slideMode, gripSide, ledgeProfile = 'ledge', 49, 'setback'
for _ = 1, 5 do climbTick() end
check('a later high grip can mantle a ledge below the hand and set back from the grip face', ledgeStarts == 2)
slideMode, gripSide, ledgeProfile, ledgeStarted = 'released', nil, nil, false
climbTick()
slideMode, gripSide, ledgeProfile = 'ledge', 49, 'native'
for _ = 1, 5 do climbTick() end
check('native obstacle data keeps the higher lip clearance when the floor behind it is lower', ledgeStarts == 3
    and has('event=climb_ledge_started source=native'))
-- Grimpe hybride : la lame droite tient le mur quand V dégaine un pistolet dans la main gauche.
slideMode, gripSide, ledgeProfile, ledgeStarted = 'released', nil, nil, false
climbTick()
slideMode, gripSide, slideZ = 'gripped', 49, 1
climbTick()
player.pcoTestResetsBeforeDraw = climbResets
player.pcoTestWeaponLeft, active = true, 'pistol'
for _ = 1, 6 do climbTick() end
check('drawing a gun keeps the free-arm blade planted through the weapon switch', climbResets == player.pcoTestResetsBeforeDraw
    and has('event=climb_hybrid_carry side=right') and has('event=climb_hybrid side=right blade=false')
    and not has('event=climb_lost_contact side=right') and not has('event=fault'))
for _ = 1, 12 do climbTick() end
check('without a hybrid blade out, the carried hold lets go once the switch is over',
    climbResets == player.pcoTestResetsBeforeDraw+1 and has('event=climb_hybrid_end side=right holding=true'))
slideMode, gripSide, player.pcoTestWeaponLeft, active = 'released', nil, nil, 'mantis'
player.pcoTestResetsBeforeDraw = nil
climbTick()
events.onShutdown()
check('mod shutdown frees its remaining wall decals', marksStopped == chipMarks+trailMarks)
Game.PCOMantisClimbStep, Game.PCOMantisClimbFeet, Game.PCOMantisClimbReady = nil, nil, nil
ObserveBefore = nil
GetVRSharedSlot, player.GetWorldPosition = previousShared, nil
triggers[2] = 0
Quaternion = nil

do
    local stamp, grip, poseLeft, poseRight = 0, false, 0, 0
    local distance, y, perk, quick = 1.10, 0, 2, false
    local bloods, kills, rewards, nativeHits, ragdolls, lunges = 0, 0, 0, 0, 0, 0
    local stuns, vz = 0, 0
    local contactGate, timeActive, actorNormal, protect, refusesFreeze = false, false, false, false, false
    local marked, hasNativeAim, headAimHit, blocksView, grounded = false, true, false, true, true
    local targetHealth, targetDead, rate, dilated, missContact = 8, false, 1, false, false
    local lungeGoal, lungePhase, lungeArriveAt, lungeStuck, frozenLunge = nil, 0, nil, false, false
    local widgets, removed, markerCalls, reactions = {}, 0, 0, {}
    local leftTip, rightTip = {x=-.1,y=.85,z=1.05}, {x=.1,y=.85,z=1.05}
    local function countLog(term)
        local n = 0
        for _, line in ipairs(logs) do if line:find(term, 1, true) then n = n+1 end end
        return n
    end
    -- Coupes natives simulées (DismembermentComponent), refus du moteur et chute de la cible.
    local sim = {cuts={}, refuse=false, ragdolled=false}
    DismembermentComponent = {RequestDismemberment=function(npc, part, wound, where, critical)
        if wound == 'HOLE' then
            assert(part == 'BODY' and where.w == 1 and critical == false)
            sim.holes = (sim.holes or 0)+1
            sim.holeAt = where
            return
        end
        assert(wound == 'CLEAN')
        if sim.refuse then error('dismemberment refused') end
        sim.cuts[#sim.cuts+1] = part
    end}
    gameDismBodyPart = {LEFT_ARM='LEFT_ARM', RIGHT_ARM='RIGHT_ARM', HEAD='HEAD',
        BODY='BODY', LEFT_LEG='LEFT_LEG', RIGHT_LEG='RIGHT_LEG'}
    gameDismWoundType = {CLEAN='CLEAN', HOLE='HOLE'}
    local function slots()
        return {GetSlotTransform=function(_, name)
            assert(name == 'Chest' or name == 'Head')
            return true, point(0,distance,name == 'Head' and 1.55 or 1.15)
        end}
    end
    local target = {
        IsA=function(_, name) return name == 'NPCPuppet' end,
        IsRagdolling=function() return sim.ragdolled end,
        GetEntityID=function() return {hash=7} end,
        IsBoss=function() return false end, IsMaxTac=function() return false end, IsHumanoid=function() return true end,
        IsActive=function() return true end, IsDead=function() return targetDead end,
        BlockWorkspotFinishers=function() return false end, IsInFinisherHealthThreshold=function() return not quick end,
        GetWorldPosition=function() return point(0,distance,0) end,
        GetWorldOrientation=function() return 'npc_orientation' end,
        GetWorldForward=function() return point(0,-1,0) end,
        GetHitRepresantationSlotComponent=slots,
        GetSlotComponent=slots,
        FindComponentByName=function(_, name) assert(name == 'HitRepresentation'); return 'enemy_geometry' end,
        GetHitReactionComponent=function() return {IsInKnockdown=function() return false end} end,
        QueueEvent=function(_, event)
            if event.forcedHighlight then marked = event.apply; return end
            if event.class == 'ForcedHitReactionEvent' then
                assert(protect, 'reactions are only sent to a held target')
                reactions[#reactions+1] = {type=event.hitType, dir=event.hitDirection, intensity=event.hitIntensity,
                    part=event.hitBodyPart}
                return
            end
            if event.class == 'ForceRagdoll' or event.class == 'RagdollImpulse' then
                ragdolls = ragdolls+1
                sim.falls = sim.falls or {}
                sim.falls[#sim.falls+1] = {class=event.class, stamp=stamp, impulse=event.impulse}
                return
            end
            error('unexpected event on the target')
        end,
        GetTimeDilationValue=function() return rate end,
        SetIndividualTimeDilation=function(_, name, scale, _, _, _, exempt)
            assert(name == 'pco_mantis_finisher' and (scale == 1 or scale == .3 or scale == .1 or scale == .02) and exempt,
                'the target runs at the combo slow-motion, never frozen with the others')
            rate, dilated = scale, true
        end,
        UnsetIndividualTimeDilation=function() rate, dilated = 1, false end,
    }
    sim.timeScale = .04
    local testTime = {
        IsTimeDilationActive=function(_, name)
            assert(name == 'None' or name == 'pco_mantis_world')
            return timeActive
        end,
        GetActiveTimeDilation=function() return timeActive and not refusesFreeze and sim.timeScale or 1 end,
        SetTimeDilation=function(_, name, scale)
            assert(name == 'pco_mantis_world' and scale > 0 and scale < 1 and protect)
            sim.timeScale = scale
            timeActive = true
        end,
        UnsetTimeDilation=function(_, name) assert(name == 'pco_mantis_world'); timeActive = false end,
        SetTimeDilationOnLocalPlayerZero=function(_, name)
            assert(name == 'pco_mantis_player' and timeActive); actorNormal = true
        end,
        UnsetTimeDilationOnLocalPlayerZero=function(_, name) assert(name == 'pco_mantis_player'); actorNormal = false end,
    }
    local originalObject, originalShared = NewObject, GetVRSharedSlot
    local originalDefs, originalBoards = Game.GetAllBlackboardDefs, Game.GetBlackboardSystem
    function NewObject(class)
        if class == 'NewPerkFinisherCondition' then
            return {Test=function(_, p, t) return p == player and t == target end}
        end
        if class == 'ForcedHitReactionEvent' then return {class=class} end
        if class == 'FocusForcedHighlightData' or class == 'ForceVisionApperanceEvent' then return {} end
        if class == 'gameHitEvent' then return {} end
        if class == 'AttackData' then
            return {SetAttackDefinition=function() end, AddFlag=function(s) s.flags=(s.flags or 0)+1 end,
                SetSource=function() end, SetInstigator=function() end, SetWeapon=function() end}
        end
        return originalObject(class)
    end
    function CreateForceRagdollEvent() return {class='ForceRagdoll'} end
    function CreateRagdollApplyImpulseEvent(at, impulse) return {class='RagdollImpulse', point=at, impulse=impulse} end
    GetVRSharedSlot = function(slot)
        if slot == 49 then return grip and 1 or 0 end
        if slot == 155 and sim.gripLeft then return 1 end
        return originalShared(slot)
    end
    player.GetWorldPosition = function() return point(0,y,vz) end
    player.HasFinisherAvailable = function() return true end
    Game.GetTargetingSystem = function() return {GetLookAtObject=function() return hasNativeAim and target or nil end} end
    Game.VRViewWorldPos = function() return point(0,y+(sim.headOffsetY or 0),1.2) end
    Game.VRViewWorldRot = function() return {i=0,j=0,k=0,r=1} end
    Game.GetTimeSystem = function() return testTime end
    Game.GetStatPoolsSystem = function()
        return {
            GetStatPoolValue=function(_, _, _, percent) return percent and targetHealth or targetHealth*5 end,
            RequestChangingStatPoolValue=function(_, _, _, delta) targetHealth = targetHealth+delta/5 end,
        }
    end
    gamedataStatPoolType = {Health='Health'}
    local previousGetWorldPosition = WorldTransform.GetWorldPosition
    WorldTransform.GetWorldPosition = function(transform) return transform end
    local unexpected = function() error('the finisher no longer drives workspots') end
    Game.GetStaticEntitySystem, Game.GetWorkspotSystem = unexpected, unexpected
    local function widget()
        return setmetatable({SetName=function(self, name) self.name=name; widgets[name]=self end,
            SetText=function() error('text is not part of the world cue') end,
            SetVisible=function(self, value) self.shown=value end,
            SetSize=function(self, size) self.drawSize=size end,
            SetMargin=function(self, margin) self.margin=margin end,
            SetTranslation=function(self, position) self.translation=position end,
            SetTexturePart=function(self, part) self.part=part end,
            SetAtlasResource=function(self, atlas) self.atlas=atlas end,
            SetTintColor=function(self, color) self.tint=color end,
            SetOpacity=function(self, value) self.opacity=value end,
            RemoveChild=function() removed=removed+1 end,
            GetSize=function() return {X=1920,Y=1080} end}, {__index=function() return function() end end})
    end
    local window = widget()
    Game.VRInkLayer = function(name)
        assert(name == 'inkHUDLayer')
        sim.inkLookups = (sim.inkLookups or 0) + 1
        return {GetVirtualWindow=function() return window end}
    end
    Game.VRWorldMarkerScreenPoint = function(pos)
        assert(pos.z > .5)
        sim.projections = (sim.projections or 0) + 1
        return point(0,0,0,1)
    end
    Game.VRWorldMarkerAnchor = function(root, pos)
        assert(root.name == 'PCOMantisFinisherCue' and pos.w == 1)
        markerCalls, sim.anchor = markerCalls+1, pos
    end
    inkCanvas, inkImage = {new=widget},{new=widget}
    inkRectangleWidget = {new=function() error('the cue is drawn from the atlas, never from rectangles') end}
    inkTextWidget = {new=function() error('text is not part of the world cue') end}
    ResRef = {FromName=function(name) return name end}
    local function shownParts()
        local found = {}
        for name, w in pairs(widgets) do
            if name:find('PCOMantisCue', 1, true) and w.shown and w.part then found[w.part] = (found[w.part] or 0)+1 end
        end
        return found
    end
    inkEAnchor, Vector2, inkMargin, HDRColor = {TopLeft=1},{new=function(v) return v end},{new=function(v) return v end},{new=function(v) return v end}
    Game.GetAllBlackboardDefs = function()
        local base = originalDefs()
        base.PlayerStateMachine = {IsOnGround='ground'}
        return base
    end
    Game.GetBlackboardSystem = function()
        local base = originalBoards()
        base.GetLocalInstanced = function() return {GetBool=function() return grounded end} end
        return base
    end
    TweakDBID = {new=function(name) return name end}
    gamedataNewPerkType = {Reflexes_Right_Milestone_3='perk'}
    EFocusOutlineType, EFocusForcedHighlightType, EPriority = {HOSTILE=2},{INVALID=0},{High=2}
    PlayerDevelopmentSystem = {GetData=function() return {IsNewPerkBought=function() return perk end} end}
    StatusEffectSystem = {ObjectHasStatusEffect=function(t, status)
        return t == target and status == 'BaseStatusEffect.NewPerkFinisherStun' and protect
    end}
    StatusEffectHelper = {
        ApplyStatusEffect=function(t, status)
            if status == 'BaseStatusEffect.NewPerkFinisherStun' then protect, stuns = true, stuns+1
            elseif status == 'BaseStatusEffect.ForceKill' then
                assert(t == target and not protect and not timeActive, 'the kill follows the release and the thaw')
                -- sim.survive : la cible survit aux N prochaines mises à mort (mod de survie des membres, par exemple).
                kills = kills+1
                if (sim.survive or 0) > 0 then sim.survive = sim.survive-1 else targetDead = true end
            end
            return true
        end,
        RemoveStatusEffect=function(t, status)
            assert(t == target and status == 'BaseStatusEffect.NewPerkFinisherStun'); protect = false
        end,
    }
    FinisherEndEvents = {ApplyFinisherBuffs=function(t, workspot) assert(t == player and workspot == false); rewards=rewards+1 end}
    Game.PCOMantisApproach = function(_, request, goal)
        if request == 1 or request == 6 or request == 7 or request == 9 then
            if timeActive then frozenLunge = true end
            lungeGoal, lungePhase, lungeArriveAt, lunges = goal, 1, stamp + (request == 1 and 200 or 120), lunges + 1
            sim.lastApproachMode = request
            return 1
        elseif request == 2 then
            if goal and goal.w and goal.w > .5 then sim.retargetCalls = (sim.retargetCalls or 0) + 1; sim.lastRetarget = goal end
            -- sim.lungeBlock : l'élan bute en vol après ce trajet (contrôleur natif : phase 3).
            if lungePhase == 1 and sim.lungeBlock then
                y, sim.lungeBlock, lungePhase = y+sim.lungeBlock, nil, 0
                return 3
            end
            if lungePhase == 1 and stamp >= lungeArriveAt and not lungeStuck then lungePhase = 2; y = y+lungeGoal.y end
            return lungePhase
        elseif request == 0 then
            lungePhase = 0
            return 0
        end
        error('unexpected approach request ' .. tostring(request))
    end
    sim.bladeHolds = {}
    Game.PCOMantisBladeHold = function(_, side, mode, at, axis, duration)
        sim.bladeHolds[#sim.bladeHolds+1] = {side=side, mode=mode, point=at, axis=axis, duration=duration}
        return true
    end
    sim.physxAvailable, sim.physxEnabled = true, false
    sim.physxCensusReady, sim.physxActiveActors, sim.physxContacts = false, 0, {0, 0}
    sim.physxSync, sim.physxPeopleRows = nil, nil
    Game.PCOMantisPhysXAvailable = function() return sim.physxAvailable end
    Game.PCOMantisPhysXEnable = function(on) sim.physxEnabled = sim.physxAvailable and (on == true); return sim.physxEnabled end
    Game.PCOMantisPhysXSync = function(left, right, playerAndScale)
        sim.physxSync = {left=left, right=right, playerAndScale=playerAndScale}
        return sim.physxAvailable
    end
    Game.PCOMantisPhysXPeople = function(rows)
        sim.physxPeopleRows = rows
        return math.floor(#rows / 2)
    end
    Game.PCOMantisPhysXStats = function()
        return {
            point(12, 12, 1, sim.physxEnabled and 1 or 0),
            point(64, -128, 12, .0111),
            point(1, 1, sim.physxCensusReady and 1 or 0, sim.physxEnabled and sim.physxActiveActors or 0),
            point(sim.physxContacts[1], sim.physxContacts[2], 32, 42)
        }
    end
    Game.PCOMantisPose = function() sim.rigid=(sim.rigid or 0)+1; return true end
    Game.PCOMantisPoseDynamic = function(l,lc,r,rc,a,response,lm,rm)
        sim.dynamic={l=l,r=r,a=a,response=response,lm=lm,rm=rm}
        return sim.dynamicFlags or 12
    end
    Game.PCOMantisFinisherContacts = function(claimed) contactGate=claimed; return true end
    Game.VRMeleeRealTime = function() return stamp*.001 end
    Game.GetSpatialQueriesSystem = function()
        return {
            SyncRaycastByCollisionGroup=function(_, a, b)
                if sim.floorUnderDash and a.z>0 and b.z<0 then return true,{position=point(a.x,a.y,0),normal=point(0,0,1)} end
                if blocksView then
                    if a.w ~= 1 or b.w ~= 1 then
                        sim.invalidWallRays = (sim.invalidWallRays or 0) + 1
                        error('collision ray arguments must be Vector4 points')
                    end
                    local mid = {x=(a.x+b.x)*.5, y=(a.y+b.y)*.5, z=(a.z+b.z)*.5}
                    return true, {position=mid,normal=point(0,-1,0)}
                end
                return false
            end,
            SyncRaycastByQueryFilter=function(_, _, b, filter)
                if sim.floorBody and filter=='all' then return true,{position=b,actor=sim.floorBody} end
                return false
            end,
            SyncRaycastByQueryPreset=function(_, _, b, preset)
                if sim.floorActor and preset=='Melee' then return true,{position=b,actor=sim.floorActor} end
                if headAimHit and preset == 'Melee' then return true, {position=b, actor=target} end
                return false
            end,
        }
    end
    local priorTrace = TraceResult
    TraceResult = {GetHitEntity=function(trace) return trace.actor end}
    Game.VRCyberwareFrame = function()
        return {point(2,2,2), point(0,y,0,stamp), point(leftTip.x,y+poseLeft+leftTip.y-.85,leftTip.wz or leftTip.z),
            point(rightTip.x,y+poseRight+rightTip.y-.85,rightTip.wz or rightTip.z), point(0,0,0,1), point(0,0,0,1),
            point(-.1,y+.25,1.05), point(leftTip.x,y+leftTip.y,leftTip.z), point(.1,y+.25,1.05),
            point(rightTip.x,y+rightTip.y,rightTip.z)}
    end
    Game.PCOMantisFinisherFrame = function() assert(contactGate); return Game.VRCyberwareFrame() end
    Game.VRBladeSweptContact = function(part)
        if type(part) == 'table' and part.owner then
            sim.swept = sim.swept or {}
            sim.swept[part.owner.id] = true
            return part.owner.touch and point(.5,.8,0,1) or point(0,0,0,0)
        end
        assert(part == 'enemy_geometry' and contactGate)
        -- sim.missCalls : les prochains balayages manquent (la lame gauche est lue avant la droite).
        if (sim.missCalls or 0) > 0 then sim.missCalls = sim.missCalls-1; return point(0,0,0,0) end
        return missContact and point(0,0,0,0) or point(.5,.8,0,1)
    end
    Game.GetFxSystem = function()
        return {SpawnEffect=function(_, resource, _, unscaled)
            if resource.effect:find('finisher_new_blod_01', 1, true) and not contactGate then
                sim.ordinaryBloods = (sim.ordinaryBloods or 0)+1
            elseif resource.effect:find('finisher_new_blod_01', 1, true) then
                assert(unscaled and contactGate and protect)
                bloods=bloods+1
            elseif resource.effect:find('wound_',1,true) then
                return {IsValid=function() return true end,Kill=function() end,
                    AttachToSlot=function(_,actor,mode,slot,pose)
                        assert(slot=='Chest' and mode==1 and pose.position)
                        sim.markOn=actor
                    end}
            elseif resource.effect:find('imp_metal_refl', 1, true) then
                sim.metalSparks = (sim.metalSparks or 0)+1
                return {Kill=function() end}
            end
        end}
    end
    AttackInitContext = {new=function() return {} end}
    IAttack = {Create=function(ctx) assert(ctx.source == player and ctx.instigator == player); return {} end}
    TweakDBInterface = {GetAttackRecord=function(id) assert(id == 'Attacks.Finisher_Fake_Attack'); return id end}
    hitFlag = {DealNoDamage=1, FinisherTriggered=2}
    Game.GetDamageSystem = function()
        return {QueueHitEvent=function(_, evt, recipient)
            assert(recipient == target and evt.target == target and evt.attackData.flags == 2)
            nativeHits=nativeHits+1
        end}
    end
    RPGManager = {AwardExperienceFromDamage=function(evt, xp) assert(evt.target == target and xp == 25) end}
    local stored = {}
    db = {exec=function(_, sql)
        local key, value = sql:match("VALUES %('([%w_]+)', (%-?%d+)%)")
        if key then stored[key] = tonumber(value) end
    end, nrows=function(_, sql)
        local key, done = sql:match("key = '([%w_]+)'"), false
        return function()
            if done or stored[key] == nil then return nil end
            done = true
            return {value=stored[key]}
        end
    end}
    sim.haptics = {}
    SetVRHapticPulse = function(hand, amplitude, ms)
        pulses = pulses+1
        sim.haptics[#sim.haptics+1] = {hand=hand, amplitude=amplitude, ms=ms}
    end
    -- Les blocs qui suivent éprouvent la mécanique commune sur les combos guidés (diagnostic) ; le combo libre,
    -- celui du jeu, a son propre bloc plus loin.
    stored.finisher_guided_combo = 1
    dofile(path .. '/init.lua')
    events.onInit()
    Game.PCOMantisPoseDynamic = nil
    -- Les blocs qui éprouvent la mécanique commune (élan, aide à la visée, journal) jouent un enchaînement
    -- d'essai à six gestes, toujours le même ; les trois coups de grâce ont leurs propres blocs.
    local Combo = require('finisher_combo')
    Combo.FINISHERS.essai = {name='essai', ending={sever={}, stagger=true}, steps={
        {side=2, kind='thrust'}, {side=1, kind='slash'}, {side=2, kind='thrust'},
        {side=1, kind='thrust'}, {side=1, kind='slash'}, {side=0, kind='thrust'}}}
    local choose, forced = Combo.select, nil
    Combo.select = function(wall, last) return forced or choose(wall, last) end
    local function frame(n)
        for _ = 1, n or 1 do stamp=stamp+50; tick(1) end
    end
    local function start()
        poseLeft, poseRight = 0, 0
        frame(4)
        for _ = 1, 3 do poseLeft=poseLeft+.100; poseRight=poseRight+.100; frame() end
    end
    local function forward(tip, wait)
        tip.y = tip.y+.18
        frame()
        tip.y = tip.y-.18
        frame(wait or 19)
    end
    local function inward(tip)
        tip.x = tip.x+(tip == leftTip and .12 or -.12)
        frame()
        tip.x = tip.x-(tip == leftTip and .12 or -.12)
        frame(19)
    end
    local panel = {}
    local function settings(enable, color, opacity, opts)
        opts = opts or {}
        local function pick(opt, value)
            if opt == nil then return value, false end
            return opt, opt ~= value
        end
        ImGui = {Begin=function(title) assert(title == 'Blade Protocol VR – Mantis Overhaul'); return true end,
            CollapsingHeader=function(label) return label == 'Options avancées' and enable end,
            Checkbox=function(text, value)
            if text == 'Coups de grâce gestuels' then return enable, enable ~= value end
            if text == 'Dash au sol' then return pick(opts.chargedLeap,value) end
            if text == 'Lames Mantis dynamiques' then return pick(opts.dynamicBlades,value) end
            if text == 'Repères de cible' then return pick(opts.indicators, value) end
            if text:find('Arrêt', 1, true) then return pick(opts.wallStop, value) end
            if text:find('Collisions des lames', 1, true) then
                panel.physxCheckbox = true
                return pick(opts.physx, value)
            end
            if text:find('Contour de la cible', 1, true) then return pick(opts.outline, value) end
            if text:find('Sang supplémentaire', 1, true) then return pick(opts.extraBlood, value) end
            if text:find('Parades physiques', 1, true) then return pick(opts.parryEnabled, value) end
            if text:find('Renvoi de balles', 1, true) then return pick(opts.bulletDeflect, value) end
            if text:find('Exiger les avantages', 1, true) then return pick(opts.bulletRequirePerk, value) end
            if text:find('Lame du bras libre', 1, true) then return pick(opts.hybridEnabled, value) end
            if text:find('Résistance au transpercement', 1, true) then return pick(opts.resistance, value) end
            if text:find('Salto arrière', 1, true) then return pick(opts.climbBackflip, value) end
            error('unexpected checkbox: ' .. tostring(text))
        end, Text=function() end, End=function() end,
        Combo=function(text, value, items, count)
            if text:find('Direction du renvoi', 1, true) then
                panel.aimModes, panel.aimCount = items, count
                return pick(opts.bulletAimMode, value)
            end
            panel.colors, panel.colorCount = items, count
            if color then return color, color ~= value end
            return value, false
        end,
        SliderInt=function(text, value, low, high)
            if text:find('Sensibilité',1,true) then return value,false end
            if text == 'Amplitude (%)' then return pick(opts.bladeAmplitude,value) end
            if text == 'Réactivité (%)' then return pick(opts.bladeResponse,value) end
            if text == 'Vitesse du monde (%)' then
                panel.slowRange = {low, high}
                return pick(opts.comboSlow, value)
            end
            if text == 'Autres personnages (%)' then
                panel.freezeRange = {low, high}
                return pick(opts.comboFreeze, value)
            end
            if text == 'Coups avant la fin' then
                panel.hitsRange = {low, high}
                return pick(opts.comboHits, value)
            end
            panel.opacityRange = {low, high}
            if opacity then return opacity, opacity ~= value end
            return value, false
        end}
        events.onOverlayOpen(); events.onDraw(); events.onOverlayClose()
    end
    local function reset()
        -- Un nouveau combo n'est possible qu'1,5 s après la fin du précédent. La cible (toujours le même objet dans ce
        -- test) n'est remise en vie qu'après, pour ne pas fausser la vérification de mort faite 0,8 s après un combo.
        frame(32)
        targetDead, targetHealth, reactions, distance, missContact = false, 8, {}, y+1.10, false
        leftTip.x, leftTip.y, rightTip.x, rightTip.y = -.1, .85, .1, .85
        leftTip.z, rightTip.z = 1.05, 1.05
        frame(2)
    end

    perk = 3
    check('the optimised indicators start enabled with performance counters', has('event=perf_trial indicators=true') and has('hud=pooled'))
    settings(false)
    check('the panel hides the cue settings while finishers are off', panel.colors == nil)
    settings(true, 1, 70, {indicators=true})
    check('the panel offers the cue colours and an opacity slider', panel.colorCount == 3
        and panel.colors[1] == 'Jaune Kiroshi' and panel.colors[2] == 'Cyan'
        and panel.opacityRange[1] == 30 and panel.opacityRange[2] == 100)
    check('the panel offers the combo slow-motion (10-100 %) and the freeze of the others (0-20 %)',
        panel.slowRange and panel.slowRange[1] == 10 and panel.slowRange[2] == 100
        and panel.freezeRange and panel.freezeRange[1] == 0 and panel.freezeRange[2] == 20)
    settings(false)
    start()
    check('dynamic native receives wall contact and defaults',sim.dynamic and sim.dynamic.l==1 and sim.dynamic.r==1
        and sim.dynamic.lm==3 and sim.dynamic.rm==3 and sim.dynamic.a==.65 and sim.dynamic.response==.5)
    blocksView=false
    frame(3)
    check('free movement resumes when wall clears',sim.dynamic.lm==1 and sim.dynamic.rm==1)
    blocksView=true
    settings(false,nil,nil,{dynamicBlades=false})
    sim.dynamic,sim.rigid=nil,0
    frame()
    check('disabled dynamics uses original pose call',not sim.dynamic and sim.rigid>0)
    settings(false,nil,nil,{dynamicBlades=true,bladeAmplitude=80,bladeResponse=20})
    frame()
    check('tuning reaches native bridge',sim.dynamic and sim.dynamic.a==.8 and sim.dynamic.response==.2)
    settings(false,nil,nil,{bladeAmplitude=65,bladeResponse=50})
    check('a disabled finisher leaves the native combat gesture alone', not timeActive and not protect and not contactGate)
    settings(true)
    perk = 2
    frame(4)
    start()
    check('the gestural finisher still requires the perk at rank three', not timeActive and not protect)
    perk = 3
    hasNativeAim, headAimHit, blocksView = false, true, true
    frame(4)
    check('a target returned by the headset ray stays unmarked behind a wall', not marked
        and not has('event=finisher_target_acquired'))
    blocksView = false
    frame(4)
    check('the headset ray acquires a visible eligible enemy without enabling stereo outline by default',
        has('event=finisher_target_acquired') and not marked)
    settings(true, nil, nil, {outline=true})
    hasNativeAim, headAimHit = false, false
    frame(4)
    hasNativeAim, headAimHit = false, true
    frame(4)
    check('enabling the stereo outline option highlights the acquired target', marked)
    settings(true, nil, nil, {outline=false})
    hasNativeAim, headAimHit = true, false
    poseLeft=poseLeft+.16
    frame(4)
    check('one forward arm cannot start the finisher', not timeActive and not protect)
    -- Essai casque 0.8.0 : le combo partait parfois sans le geste ; 10 cm par bras suffisaient.
    poseLeft, poseRight = 0, 0
    frame(4)
    for _ = 1, 2 do poseLeft=poseLeft+.060; poseRight=poseRight+.060; frame() end
    frame(6)
    check('a small sway of both arms (12 cm) does not start the finisher', not timeActive and not protect
        and not has('event=finisher_double_thrust'))
    do
        -- Les traces de la 13g s'arrêtent au déclenchement. Rejouer ces
        -- amplitudes sans supposer comment le geste se serait poursuivi.
        local function neutral()
            poseLeft, poseRight = 0, 0
            frame(6)
        end
        local function motion(l,r,ms)
            poseLeft,poseRight=l,r
            stamp=stamp+(ms or 20)
            tick(1)
        end
        for _,d in ipairs({{.20,.28},{.22,.19},{.19,.19}}) do
            neutral()
            for j=1,3 do motion(d[1]*j/3,d[2]*j/3,31) end
            check('pas de départ au franchissement 13g '..d[1]..'/'..d[2],not timeActive and not protect)
        end
        neutral()
        for j=1,6 do
            motion(.02*j+.03,.02*j+.03)
            motion(.02*j,.02*j)
        end
        check('les petits reculs ne comptent pas comme une poussée continue',not timeActive and not protect)
        neutral()
        local x1,x2=leftTip.x,rightTip.x
        for j=1,3 do
            leftTip.x,rightTip.x=x1-.09*j,x2+.09*j
            motion(.09*j,.09*j,40)
        end
        check('les balayages diagonaux ne sont pas une poussée',not timeActive and not protect)
        leftTip.x,rightTip.x=x1,x2
        neutral()
        for j=1,3 do
            sim.headOffsetY=.09*j
            motion(.09*j,.09*j,40)
        end
        check('se pencher sans tendre les bras ne démarre pas le combo',not timeActive and not protect)
        sim.headOffsetY=nil
        neutral()
        motion(.3,.3)
        check('un saut du suivi des poignets ne déclenche rien',not timeActive and not protect)
        neutral()
        for j=1,3 do motion(.10*j,0,40) end
        for j=1,3 do motion(.30,.10*j,40) end
        check('deux bras successifs restent deux gestes',not timeActive and not protect)
        neutral()
        triggers[1]=1
        for j=1,3 do motion(.10*j,.10*j,40) end
        triggers[1]=0
        check('le geste avec une gâchette réservée ne lance pas un combo',not timeActive and not protect)
        neutral()
        grip=true
        for j=1,3 do motion(.10*j,.10*j,40) end
        grip=false
        frame()
        check('aucun finisher pendant un appui sur la poignée ni à son relâchement',not timeActive and not protect)
    end
    start()
    frame(2)
    check('two simultaneous forward arms hold the target, slow the world to 30 % and the target with it, V at full speed',
        protect and timeActive and actorNormal and rate == .3 and dilated and sim.timeScale == .3
        and math.abs(targetHealth-60) < 1e-6 and has('event=finisher_started freeze=true slow=0.30 others=0.0400'))
    check('the first finisher of the session, without a wall behind the enemy, is the dismemberment',
        has('event=finisher_combo_selected name=demembrement wall=false'))
    frame(6)
    check('the first cue appears once the world freeze is confirmed', has('event=finisher_world_frozen')
        and widgets.PCOMantisFinisherCue and widgets.PCOMantisFinisherCue.shown)
    local cue = shownParts()
    local mainCue = widgets.PCOMantisCue1
    check('the first cue animates the right blade thrusting into the target, alone',
        mainCue and mainCue.shown and tostring(mainCue.part):match('^thrust_right_%d$') ~= nil
        and not cue.ring and mainCue.atlas == 'pco_mantis_ui\\finisher_cues.inkatlas')
    check('the first cue of the dismemberment sits at belly height', math.abs(sim.anchor.z-.95) < .02)
    do
        local firstPart = mainCue.part
        local hotRed, hotAlpha = mainCue.tint.Red, mainCue.opacity
        -- Lame éloignée : teinte et opacité exactes choisies dans le panneau ; frame animée qui défile.
        rightTip.x, rightTip.y = .85, .30
        frame(4)
        check('when the blade is far, the cue shows the exact chosen colour/opacity and advances its animation frame',
            math.abs(mainCue.tint.Red-.37) < 1e-6 and math.abs(mainCue.tint.Blue-1) < 1e-6
            and math.abs(mainCue.opacity-.7) < 1e-6 and mainCue.part ~= firstPart)
        check('when the blade is close to the target zone, Arkham-style reactivity brightens colour and opacity',
            hotRed > .37 and hotAlpha > .7)
        rightTip.x, rightTip.y = .1, .85
        frame(2)
    end
    forward(leftTip)
    check('a wrong first blade is ignored without cancelling the finisher', #reactions == 0 and timeActive and protect
        and has('verdict=wrong') and has('kind=wrong') and not has('event=finisher_cancel'))
    missContact, rightTip.x = true, .9
    local lungesBeforeMiss = lunges
    forward(rightTip, 2)
    check('a thrust that passes far from the target cannot advance the combo', #reactions == 0 and timeActive and lunges == lungesBeforeMiss)
    missContact, rightTip.x = false, .1
    frame(2)
    local stunsBefore, pulsesBefore, bloodsBefore = stuns, pulses, bloods
    rightTip.y = rightTip.y+.12
    frame(20)
    check('a confirmed right thrust stays in the flesh: target pinned past the hit-stop, no reaction, no damage',
        #reactions == 0 and rate == .02 and has('kind=impale') and has('event=finisher_pinned side=right')
        and math.abs(targetHealth-60) < 1e-6 and kills == 0)
    check('a blade left inside pulses the controller, without extra blood FX by default',
        pulses-pulsesBefore >= 9 and bloods-bloodsBefore == 0)
    check('pinning engages native FleshPin hold (mode=1) on the right hand',
        #sim.bladeHolds > 0 and sim.bladeHolds[#sim.bladeHolds].side == 1 and sim.bladeHolds[#sim.bladeHolds].mode == 1)
    check('a blade held still keeps the tension at its floor', sim.haptics[#sim.haptics].amplitude == .45)
    -- Essai casque du 2 décembre : la lame ressortait dès 5,5 cm de recul. Elle tient jusqu'à 15 cm, et la manette
    -- se tend pendant qu'on tire.
    rightTip.y = rightTip.y-.12
    frame(4)
    check('a pinned blade pulled back 12 cm stays in, and the tension rises', rate == .02 and #reactions == 0
        and not has('event=finisher_unpinned side=right') and sim.haptics[#sim.haptics].amplitude > .8)
    do
        local bloodsTear = bloods
        rightTip.y = rightTip.y-.06
        frame(4)
        local torn = false
        for _, h in ipairs(sim.haptics) do if h.amplitude == 1.0 and h.ms == 150 then torn = true end end
        check('pulled back 18 cm, the blade tears out with a strong pulse and releases FleshPin', torn
            and bloods-bloodsTear == 0 and has('kind=tear')
            and sim.bladeHolds[#sim.bladeHolds].mode == 0)
    end
    for _ = 1, 5 do rightTip.y = rightTip.y+.012; frame() end
    check('pulling the blade out frees the target with a frontal light recoil',
        #reactions == 1 and reactions[1].type == 2 and reactions[1].dir == 4 and reactions[1].intensity == 1
        and rate == .3 and has('event=finisher_unpinned side=right recoil=true'))
    check('the stun is not re-applied while the recoil plays', stuns == stunsBefore)
    frame(16)
    check('the stun is re-applied once the recoil has played, before the AI walks off',
        stuns == stunsBefore+1 and protect)
    -- Simule un flux à 100 Hz, avec un repère fixe et un HUD déjà attaché.
    do
        local anchors, lookups, projections = markerCalls, sim.inkLookups, sim.projections
        for _=1,100 do stamp=stamp+10; events.onUpdate(.01) end
        check('a still cue refreshes depth without re-anchoring each game frame', markerCalls-anchors >= 1 and markerCalls-anchors <= 3)
        check('the cue reuses the Ink layer and projects at most 20 times per second',
            sim.inkLookups == lookups and sim.projections-projections <= 21 and sim.projections > projections)
    end
    frame(80)
    check('a five-second pause keeps the target held and the next cue active',
        timeActive and protect and not has('event=finisher_cancel') and widgets.PCOMantisFinisherCue.shown)
    -- Démembrement : estoc gauche, puis les tailles droite et gauche tranchent chacune un bras pendant le combo.
    forward(leftTip)
    inward(rightTip)
    check('the right blade slash severs the enemy left arm during the combo', sim.cuts[1] == 'LEFT_ARM'
        and has('event=finisher_sever part=LEFT_ARM ok=true'))
    inward(leftTip)
    check('the left blade slash severs the enemy right arm', sim.cuts[2] == 'RIGHT_ARM' and #sim.cuts == 2)
    -- Les deux lames plantées au ventre, puis arrachées vers le haut sans ressortir.
    leftTip.y, rightTip.y = leftTip.y+.12, rightTip.y+.12
    frame(10)
    local dirs = {}
    for i, r in ipairs(reactions) do dirs[i] = r.dir end
    check('five accepted gestures send standing reactions only; both blades stay in the belly',
        #reactions == 4 and table.concat(dirs, ',') == '4,4,4,4' and rate == .02
        and kills == 0 and timeActive and countLog('verdict=accepted') == 5 and not has('verdict=final'))
    leftTip.z, rightTip.z = leftTip.z+.14, rightTip.z+.14
    frame()
    leftTip.z, rightTip.z = leftTip.z-.14, rightTip.z-.14
    leftTip.y, rightTip.y = leftTip.y-.12, rightTip.y-.12
    frame(2)
    check('ripping both blades upward from inside triggers the final with slow motion, without recoil',
        has('side=right kind=up') and has('verdict=final') and has('kind=final') and not timeActive and protect
        and kills == 0 and #reactions == 4 and occurrences('recoil=true') == 2)
    local bloodsFinal = bloods
    frame(25)
    check('the execution throws the target down, kills it once and grants the finisher rewards',
        reactions[5] and reactions[5].type == 3 and kills == 1 and ragdolls == 1 and rewards == 1
        and not protect and not timeActive and not contactGate and not dilated and has('event=finisher_complete'))
    check('by default, the dismemberment finale skips the extra finisher blood overdraw FX', bloods-bloodsFinal == 0)
    -- Essai casque 0.8.0 : V est souvent « téléporté en arrière » à la fin du combo, sans cause identifiée.
    -- Pendant 3 s, tout saut du corps ou de la tête est journalisé pour le localiser.
    y = y-.6
    frame()
    check('a backward jump of V just after the combo is logged with its size and delay',
        has('event=finisher_after_jump body_m=0.60 head_m=0.60'))
    y = y+.6
    frame(70)
    check('the watch ends after three seconds', not has('event=finisher_after_jump body_m=0.60 head_m=0.60 after_s=3'))

    -- Choix par le contexte : un obstacle statique derrière l'ennemi impose le Clouage, sans rompre l'alternance.
    reset()
    blocksView = true
    start()
    blocksView = false
    check('a wall behind the enemy selects the pinning finisher', protect and timeActive
        and has('event=finisher_combo_selected name=clouage wall=true'))
    menu = true
    frame()
    menu = false
    reset()
    start()
    check('in the open, the dismemberment is followed by the decapitation, never twice the same',
        protect and has('event=finisher_combo_selected name=decapitation wall=false'))
    menu = true
    frame()
    menu = false

    -- Clouage : aucun recul au retrait ; une lame déjà plantée, ressortie trop tôt, se replante sans erreur.
    forced = 'clouage'
    reset()
    start()
    frame(10)
    forward(rightTip, 4)
    check('in the pinning finisher, pulling a blade out plays no recoil', #reactions == 0 and rate == .3
        and has('event=finisher_unpinned side=right recoil=false'))
    local wrongs, gestures = occurrences('kind=wrong'), occurrences('event=finisher_gesture side=')
    -- Combat physique : un replantage ne compte qu'au contact réel.
    missContact = true
    rightTip.y = rightTip.y+.12
    frame(2)
    check('a pinning blade thrust back without touching is not planted back', rate == .3
        and not has('replant=true') and occurrences('kind=wrong') == wrongs)
    rightTip.y = rightTip.y-.12
    frame(8)
    missContact = false
    rightTip.y = rightTip.y+.12
    frame(2)
    check('a pinning blade pulled out too early is planted back without a red cross', rate == .02
        and has('event=finisher_pinned side=right replant=true') and occurrences('kind=wrong') == wrongs
        and occurrences('event=finisher_gesture side=') == gestures)
    rightTip.y = rightTip.y-.12
    frame(2)
    menu = true
    frame()
    menu = false

    -- Une lame enfoncée : aucun pas en avant, et l'inaction annule toujours le combo en libérant la cible.
    forced = 'demembrement'
    reset()
    start()
    frame(10)
    local idles = occurrences('reason=idle')
    rightTip.y = rightTip.y+.12
    frame(2)
    distance, missContact = y+1.6, true
    frame(32)
    local lungesPinned = lunges
    forward(leftTip, 2)
    check('no step-in starts while a blade is inside the enemy', lunges == lungesPinned and rate == .02)
    distance, missContact = y+1.10, false
    frame(170)
    check('a blade left inside for 8.5 s still cancels the finisher on idle and frees the target',
        occurrences('reason=idle') == idles+1 and not protect and rate == 1 and not dilated)
    rightTip.y = rightTip.y-.12

    -- Clouage de bout en bout : deux estocs plantés au buste, puis les lames écartées arrachent les deux bras.
    forced = 'clouage'
    reset()
    start()
    frame(10)
    local killsBefore, cutsBefore, ragdollsBefore = kills, #sim.cuts, ragdolls
    rightTip.y = rightTip.y+.12
    frame(6)
    leftTip.y = leftTip.y+.12
    frame(6)
    -- Simulateur : l'écartement d'une lame plantée ne touchait pas la forme de l'ennemi et passait hors de portée de
    -- l'aide à la visée. Une lame plantée est dans la chair : écarter compte à son point d'entrée.
    distance, missContact = y+1.5, true
    frame(32)
    local wrongsSpread = occurrences('kind=wrong')
    -- Premières images de l'écartement : un léger mouvement vers l'avant, à ignorer sans croix rouge.
    leftTip.y, rightTip.y = leftTip.y+.02, rightTip.y+.02
    frame()
    leftTip.x, rightTip.x = leftTip.x-.12, rightTip.x+.12
    frame()
    check('the first frames of a spread during a two-blade step show no red cross and do not delay it',
        occurrences('kind=wrong') == wrongsSpread and has('side=right kind=outward verdict=final'))
    missContact = false
    -- Essai casque de 17:26 : des ennemis se relevaient après la fin du combo. La mort est vérifiée 0,8 s plus tard.
    sim.survive = 1
    frame(25)
    check('the pinning finisher tears both arms off at the kill, with no fall reaction and no impulse',
        kills == killsBefore+1 and sim.cuts[cutsBefore+1] == 'LEFT_ARM' and sim.cuts[cutsBefore+2] == 'RIGHT_ARM'
        and #reactions == 0 and ragdolls == ragdollsBefore+1 and has('event=finisher_complete'))
    frame(20)
    check('an enemy still alive after the kill is killed again, once', has('event=finisher_kill_check dead=false')
        and has('event=finisher_rekill') and kills == killsBefore+2 and targetDead)

    -- Décapitation de bout en bout : deux entailles, deux lames au ventre, puis une taille croisée au cou.
    -- Essai casque du 2 décembre : la réaction selon la zone et la vitesse faisait changer l'ennemi de place à chaque
    -- coup, et la chute finale le projetait. Le combo garde la réaction d'origine et la chute sur place.
    do
        local Impact = require('impact')
        local forget, forgotten = Impact.forget, nil
        Impact.forget = function(npc) forgotten = npc; return forget(npc) end
        forced = 'decapitation'
        reset()
        start()
        Impact.forget = forget
        check('a finisher start releases any impact stop left on its target', forgotten ~= nil and protect)
    end
    frame(10)
    killsBefore = kills
    inward(leftTip)
    check('a slow slash in a combo keeps the original reaction: strong impact, torso side of the blade', reactions[1]
        and reactions[1].type == 2 and reactions[1].intensity == 1 and reactions[1].part == 3
        and not has('event=impact context=combo'))
    rightTip.x = rightTip.x-.18
    frame()
    rightTip.x = rightTip.x+.18
    frame(19)
    check('a fast slash in a combo, the same', reactions[2] and reactions[2].type == 2 and reactions[2].intensity == 1
        and reactions[2].part == 2)
    leftTip.y, rightTip.y = leftTip.y+.18, rightTip.y+.18
    frame()
    leftTip.y, rightTip.y = leftTip.y-.18, rightTip.y-.18
    frame(19)
    leftTip.z, rightTip.z = 1.5, 1.5
    frame(2)
    check('the crossed slash cue shows the animated scissors at neck height with final badge',
        widgets.PCOMantisCue1 and widgets.PCOMantisCue1.shown
        and tostring(widgets.PCOMantisCue1.part):match('^scissors_%d$') ~= nil
        and shownParts().kill == 1 and math.abs(sim.anchor.z-1.57) < .02)
    leftTip.x, rightTip.x = leftTip.x+.18, rightTip.x-.06
    frame()
    check('a crossed slash at neck height ends the decapitation', has('kind=slash verdict=final step=4 zone=cou'))
    check('the head is cut at the final gesture, before the kill', sim.cuts[#sim.cuts] == 'HEAD'
        and kills == killsBefore and has('event=finisher_sever part=HEAD ok=true at=gesture'))
    sim.falls = {}
    sim.survive = 1
    frame(25)
    check('the final fall: ragdoll alone, never an impulse', #sim.falls == 1 and sim.falls[1].class == 'ForceRagdoll')
    check('the cuts of the ending are logged', has('event=finisher_sever part=HEAD ok=true'))
    check('the head is cut once: the kill does not cut it again, the fall reaction still plays',
        kills == killsBefore+1 and sim.cuts[#sim.cuts] == 'HEAD' and sim.cuts[#sim.cuts-1] ~= 'HEAD'
        and reactions[#reactions].type == 3)
    target.IsDeadNoStatPool=function() return true end
    frame(20)
    check('une mort persistante interdit la seconde exécution malgré le pool positif',
        has('persistent=true npc=7') and kills == killsBefore+1)
    target.IsDeadNoStatPool=nil

    -- Combat physique : une taille croisée qui passe au-dessus du cou sans le toucher n'achève pas l'ennemi
    -- (autrefois validée par l'aide à la visée).
    forced = 'decapitation'
    reset()
    start()
    frame(10)
    inward(leftTip)
    inward(rightTip)
    leftTip.y, rightTip.y = leftTip.y+.18, rightTip.y+.18
    frame()
    leftTip.y, rightTip.y = leftTip.y-.18, rightTip.y-.18
    frame(19)
    leftTip.z, rightTip.z = 1.85, 1.85
    missContact = true
    frame(2)
    local finals = occurrences('kind=slash verdict=final step=4 zone=cou')
    leftTip.x, rightTip.x = leftTip.x+.12, rightTip.x-.12
    frame(6)
    check('a crossed slash that passes the neck without touching neither ends the combo nor shows a red cross',
        occurrences('kind=slash verdict=final step=4 zone=cou') == finals
        and has('event=finisher_gesture_missed side=left kind=slash')
        and has('event=finisher_gesture_missed side=right kind=slash') and protect)
    missContact = false
    menu = true
    frame()
    menu = false

    -- Essai casque du 2 décembre : 6 vrais contacts seulement sur un combo, et le même retour pour un coup aidé.
    -- Un vrai contact se sent nettement plus : arrêt sur image, impulsion forte, deux jets de sang.
    forced = 'decapitation'
    reset()
    start()
    frame(10)
    do
        local first, bloodsBefore = #sim.haptics, bloods
        leftTip.x = leftTip.x+.12
        frame()
        local strong = false
        for i = first+1, #sim.haptics do
            local h = sim.haptics[i]
            if h.hand == 0 and h.amplitude == 1.0 and h.ms == 220 then strong = true end
        end
        check('a slash that really touches: strong pulse, hit-stop, native ImpactDrag, without extra blood FX by default',
            strong and rate == .1 and bloods-bloodsBefore == 0
            and #sim.bladeHolds > 0 and sim.bladeHolds[#sim.bladeHolds].mode == 2
            and has('side=left kind=slash verdict=accepted step=2') and has('contact=true'))
        leftTip.x = leftTip.x-.12
        frame(19)
        first, bloodsBefore = #sim.haptics, bloods
        -- Combat physique : une taille qui passe sans toucher ne compte pas et ne donne aucun retour.
        local wrongs, slashes = occurrences('kind=wrong'), occurrences('side=right kind=slash verdict=accepted step=3')
        missContact = true
        rightTip.x = rightTip.x-.12
        frame(6)
        check('a slash that misses: no verdict, no red cross, no pulse, no blood, no hit-stop', #sim.haptics == first
            and bloods == bloodsBefore and occurrences('kind=wrong') == wrongs and rate == .3
            and occurrences('side=right kind=slash verdict=accepted step=3') == slashes)
        rightTip.x = rightTip.x+.12
        frame(6)
        missContact = false
        inward(rightTip)
        check('the same slash, touching this time, completes the step',
            occurrences('side=right kind=slash verdict=accepted step=3') == slashes+1)
        -- Étape double : la lame gauche manque, la droite touche ; seule la droite reçoit un retour.
        first = #sim.haptics
        sim.missCalls = 1
        leftTip.y, rightTip.y = leftTip.y+.18, rightTip.y+.18
        frame(2)
        local leftAny, rightStrong = false, false
        for i = first+1, #sim.haptics do
            local h = sim.haptics[i]
            if h.hand == 0 then leftAny = true end
            if h.hand == 1 and h.amplitude == 1.0 and h.ms == 220 then rightStrong = true end
        end
        check('in a two-blade step, only the blade that touches gets feedback', not leftAny and rightStrong)
        sim.missCalls = 0
        leftTip.y, rightTip.y = leftTip.y-.18, rightTip.y-.18
        frame(2)
    end
    menu = true
    frame()
    menu = false
    -- Option « Sang supplémentaire » : désactivée par défaut, réactive les effets de sang du mod si cochée.
    settings(true, nil, nil, {extraBlood=true})
    reset()
    start()
    frame(10)
    do
        local bloodsBefore = bloods
        inward(leftTip)
        check('enabling extra blood restores the finisher blood FX on contact', bloods > bloodsBefore)
    end
    settings(true, nil, nil, {extraBlood=false})

    -- Essai casque du 2 décembre (après-midi) : le coup était validé dès la première image d'un geste près de la
    -- cible, la lame encore à 30-50 cm du corps ; l'impact précédait le contact. Un geste sans contact est armé, puis
    -- validé au premier contact réel, ou à la fin du geste (main arrêtée, pointe qui repart, 0,25 s).
    forced = 'essai'
    reset()
    start()
    frame(10)
    do
        missContact = true
        local verdicts = occurrences('event=finisher_gesture side=')
        local thrusts = occurrences('side=right kind=thrust verdict=accepted step=2 zone=torse dz=-0.10 contact=false')
        rightTip.y = rightTip.y+.09
        frame()
        rightTip.y = rightTip.y+.09
        frame()
        check('a thrust near the target does not land on its first frames', occurrences('event=finisher_gesture side=') == verdicts)
        local wrongs, bloodsBefore, hapticsBefore = occurrences('kind=wrong'), bloods, #sim.haptics
        frame()
        -- Combat physique : un geste qui finit sans contact n'est pas validé, sans croix rouge ni retour.
        check('a thrust that ends without touching is not validated: no verdict, no red cross, no feedback',
            occurrences('event=finisher_gesture side=') == verdicts and occurrences('kind=wrong') == wrongs
            and bloods == bloodsBefore and #sim.haptics == hapticsBefore and #reactions == 0
            and occurrences('side=right kind=thrust verdict=accepted step=2 zone=torse dz=-0.10 contact=false') == thrusts)
        check('the gesture is logged as missed', has('event=finisher_gesture_missed side=right kind=thrust'))
        rightTip.y = rightTip.y-.18
        frame(19)
        -- Taille qui frôle la cible puis s'en éloigne : abandonnée dès qu'elle s'éloigne, pas à la fin du balayage.
        local landedAt, slashes = nil, occurrences('event=finisher_gesture_missed side=left')
        for i = 1, 6 do
            leftTip.x = leftTip.x+.06
            frame()
            if not landedAt and occurrences('event=finisher_gesture_missed side=left') > slashes then landedAt = i end
        end
        check('a slash grazing past is given up once it moves away again, before the sweep ends', landedAt and landedAt < 6)
        leftTip.x = -.1
        frame(19)
        -- Geste armé qui touche à l'image suivante : coup en contact réel (le premier estoc, manqué, est encore attendu).
        local contacts = occurrences('side=right kind=thrust verdict=accepted step=2 zone=torse dz=-0.10 contact=true')
        rightTip.y = rightTip.y+.09
        frame()
        missContact = false
        rightTip.y = rightTip.y+.09
        frame()
        check('an armed stroke that then touches lands as a real contact',
            occurrences('side=right kind=thrust verdict=accepted step=2 zone=torse dz=-0.10 contact=true') == contacts+1)
        rightTip.y = rightTip.y-.18
        frame(19)
        -- Geste armé puis menu : rien n'est validé après l'arrêt.
        missContact = true
        verdicts = occurrences('event=finisher_gesture side=')
        leftTip.y = leftTip.y+.09
        frame()
        menu = true
        frame()
        menu = false
        frame(3)
        check('an armed stroke never lands after the finisher stops', occurrences('event=finisher_gesture side=') == verdicts)
        leftTip.y = leftTip.y-.09
        missContact = false
        frame(2)
    end

    -- Essai casque du 2 décembre : 7 croix rouges sur 10 venaient de la zone, les mains du joueur allant de 10 cm
    -- sous le buste à 30 cm au-dessus. La zone guide le repère et l'aide à la visée, elle ne refuse plus rien.
    forced = 'demembrement'
    reset()
    start()
    frame(10)
    rightTip.z = 1.5
    frame(2)
    local wrongsZone, necks = occurrences('verdict=wrong'), occurrences('kind=thrust verdict=accepted step=2 zone=cou')
    forward(rightTip, 4)
    check('a thrust at neck height while the belly is expected is accepted: zones guide, they never refuse',
        occurrences('kind=thrust verdict=accepted step=2 zone=cou') == necks+1 and occurrences('verdict=wrong') == wrongsZone)
    rightTip.z = 1.05
    frame(2)
    -- Simulateur : une lame longue et inclinée touche bien plus haut que la main (estoc au ventre lu au cou). La zone
    -- se lit à la hauteur du poignet.
    leftTip.wz = .9
    frame()
    for _ = 1, 32 do leftTip.z = leftTip.z+.03; frame() end
    frame(4)
    local bellies = occurrences('side=left kind=thrust verdict=accepted step=3 zone=ventre')
    forward(leftTip, 8)
    check('the zone is read at the hand height, not where a long blade touches',
        occurrences('side=left kind=thrust verdict=accepted step=3 zone=ventre dz=-0.25') == bellies+1)
    leftTip.z, leftTip.wz = 1.05, nil
    frame(2)
    -- Coupe refusée par le moteur : journalisée, le combo continue.
    sim.refuse = true
    inward(rightTip)
    sim.refuse = false
    check('a refused cut is logged and the combo goes on', has('event=finisher_sever part=LEFT_ARM ok=false')
        and has('side=right kind=slash verdict=accepted step=4') and protect and timeActive)
    -- Ennemi à terre malgré la tenue : fin immédiate.
    killsBefore = kills
    sim.ragdolled = true
    frame(2)
    check('an enemy that falls during the combo is finished at once', has('event=finisher_fallen step=4 reason=ragdoll hp=60')
        and not timeActive)
    frame(10)
    check('the fallen enemy is killed once', kills == killsBefore+1 and has('event=finisher_complete'))
    sim.ragdolled = false
    -- Simulateur : à 1,41 m, la lame gauche s'est plantée et la droite a manqué le buste de 6 cm. Aucun pas en
    -- avant (une lame est dedans) et l'attente expirait : le combo restait bloqué. La lame plantée garde sa place
    -- et prouve la portée : l'aide à la visée de l'autre lame porte plus loin.
    forced = 'demembrement'
    reset()
    start()
    frame(10)
    forward(rightTip, 4)
    forward(leftTip, 4)
    inward(rightTip)
    inward(leftTip)
    local pendings = occurrences('side=right kind=thrust verdict=pending step=5')
    forward(leftTip, 1)
    forward(rightTip, 4)
    check('a blade pulled out of the flesh loses its place: the other blade starts the pair again',
        occurrences('side=right kind=thrust verdict=pending step=5') == pendings+1)
    leftTip.y = leftTip.y+.12
    frame(30)
    rightTip.x = .6
    frame(2)
    local completed = occurrences('side=right kind=thrust verdict=accepted step=6')
    forward(rightTip, 2)
    check('a planted blade keeps its place: the other blade, 1.5 s later and 62 cm from the chest, completes the step',
        occurrences('side=right kind=thrust verdict=accepted step=6') == completed+1)
    rightTip.x = .1
    leftTip.y = leftTip.y-.12
    frame(2)
    menu = true
    frame()
    menu = false
    forced = 'essai'

    reset()
    distance = y+2.4
    local lungesBeforeFar = lunges
    start()
    frame(1)
    -- Essai casque du 10 décembre : lancé à l'arrivée, le combo semblait ne partir qu'au premier coup.
    check('a distant enemy triggers a fast horizontal lunge, and the combo starts with it: target held, world slowed',
        lunges == lungesBeforeFar+1 and lungeGoal and math.abs(lungeGoal.y-1.55) < .05 and lungeGoal.z == 0
        and timeActive and protect and rate == .3 and has('event=finisher_started freeze=true slow=0.30 others=0.0400 lunge=true')
        and not has('event=finisher_lunge_arrived'))
    frame(5)
    check('the lunge arrival holds the target and freezes the world', protect and timeActive
        and math.abs(distance-y-.85) < .05 and has('event=finisher_lunge_arrived'))
    menu = true
    frame()
    check('opening the menu cancels the run, restores the target health and lifts the freeze',
        not protect and not timeActive and math.abs(targetHealth-8) < 1e-6 and not marked)
    menu = false

    -- Essai casque du 10 décembre (21 h 34) : trois élans arrêtés à -0,31 m. Pendant l'élan, V suit le sol.
    reset()
    distance = y+2.4
    sim.airborneBefore = occurrences('reason=airborne')
    start()
    frame(1)
    vz = -.5
    frame(1)
    check('a lunge that follows the ground half a metre down keeps the combo',
        protect and timeActive and occurrences('reason=airborne') == sim.airborneBefore)
    vz = -.9
    frame(1)
    check('a lunge that drops off a ledge still stops the combo before landing under the freeze',
        occurrences('reason=airborne') == sim.airborneBefore+1 and not timeActive)
    vz = 0
    frame(2)

    -- Essai casque du 10 décembre : trois élans sur quatre butaient en vol (approach_blocked) et le combo tombait.
    reset()
    distance = y+2.4
    start()
    frame(1)
    sim.lungeBlock = 1.30
    frame(3)
    check('a lunge stopped short with the target within reach keeps the combo going',
        protect and timeActive and has('event=finisher_lunge_short gap_m=1.10') and not has('reason=approach_blocked'))
    menu = true
    frame()
    menu = false
    reset()
    distance = y+3.4
    start()
    frame(1)
    sim.lungeBlock = .40
    frame(3)
    check('a lunge stopped far from the target ends the combo and lifts the slow motion at once',
        not protect and not timeActive and has('event=finisher_lunge_blocked gap_m=3.00 phase=3'))

    -- Distance de frappe 0,84 m : à 1,25 m le combo démarre gelé en place, puis le micro-dash par coup (mode 6)
    -- rapproche V à distance idéale dès que la première étape s'affiche (suppression de la zone morte 0,85..1,30 m).
    reset()
    distance = y+1.25
    local lungesAtStart = lunges
    start()
    frame(1)
    check('an enemy within 1.30 m starts the combo frozen immediately',
        lunges == lungesAtStart and protect and timeActive)
    frame(10)
    check('the per-step micro-dash (mode 6) closes the 1.25 m dead zone to 0.84 m',
        lunges == lungesAtStart+1 and sim.lastApproachMode == 6 and math.abs((distance - y) - .84) < .06)
    menu = true
    frame()
    menu = false

    -- Trop proche (0,48 m) : le micro-recul doux (mode 7) écarte V à la bonne distance sans quitter le combo.
    reset()
    distance = y+.48
    lungesAtStart = lunges
    start()
    frame(10)
    check('starting too close (0.48 m) triggers a gentle step-back (mode 7) to striking distance',
        lunges == lungesAtStart+1 and sim.lastApproachMode == 7 and math.abs((distance - y) - .84) < .06
        and has('event=finisher_step_back ') and has('event=finisher_step_back_arrived'))
    menu = true
    frame()
    menu = false

    -- Dos au mur : le recul est bloqué proprement mais le combo continue sans annuler.
    reset()
    distance = y+.48
    blocksView = true
    lungesAtStart = lunges
    start()
    frame(10)
    check('with a wall behind V, step-back is skipped cleanly without cancelling the combo',
        lunges == lungesAtStart and protect and timeActive and has('event=finisher_step_back_blocked'))
    blocksView = false
    menu = true
    frame()
    menu = false

    -- Décalage roomscale / buste penché : même si les pieds restent à 0,85 m, si le casque VR approche le torse
    -- à < 0,64 m en pleine étape, le maintien anti-collé recule V (reason=crowd) et protège la distance visage <-> torse.
    do
        reset()
        sim.headOffsetY = 0
        start()
        frame(10)
        lungesAtStart = lunges
        sim.headOffsetY = .28
        frame(8)
        check('roomscale head lean too close to enemy chest triggers continuous crowd step-back even when feet stay at 0.85 m',
            lunges == lungesAtStart+1 and sim.lastApproachMode == 7
            and math.abs((distance - (y + sim.headOffsetY)) - .82) < .06 and has('reason=crowd'))
        sim.headOffsetY = 0
        menu = true
        frame()
        menu = false
    end

    -- Suivi dynamique en vol (`retarget` C++ via W = 1) pendant un lunge distant.
    do
        reset()
        sim.retargetCalls = 0
        distance = y+2.4
        start()
        frame(3)
        check('active lunge publishes live chest retarget deltas (W=1) on mode=2 polls',
            (sim.retargetCalls or 0) >= 1 and sim.lastRetarget and sim.lastRetarget.w == 1)
        frame(5)
        menu = true
        frame()
        menu = false
    end

    reset()
    distance = y+1.60
    lungesAtStart = lunges
    start()
    frame(1)
    check('a lunge from 1.60 m stops exactly at 0.85 m', lunges == lungesAtStart+1 and math.abs(lungeGoal.y-.75) < .05)
    frame(5)
    menu = true
    frame()
    menu = false

    -- Essai 0.8.0 : cible un peu décalée, un estoc droit gagnait une composante latérale et passait pour
    -- une taille. Un geste ambigu (à la fois vers la cible et vers l'intérieur) se lit comme le coup attendu.
    reset()
    start()
    frame(10)
    rightTip.x, rightTip.y = rightTip.x-.08, rightTip.y+.12
    frame()
    rightTip.x, rightTip.y = rightTip.x+.08, rightTip.y-.12
    frame(19)
    check('an ambiguous forward-inward gesture is read as the expected thrust',
        #reactions == 1 and has('side=right kind=thrust verdict=accepted'))
    -- Cible décalée de 20° : une taille gagne une composante vers la cible et passait pour un estoc.
    leftTip.x, leftTip.y = leftTip.x+.05, leftTip.y+.12
    frame()
    leftTip.x, leftTip.y = leftTip.x-.05, leftTip.y-.12
    frame(19)
    check('a gesture clearly inward is read as the expected slash even with a forward component',
        #reactions == 2 and has('side=left kind=slash verdict=accepted'))
    menu = true
    frame()
    menu = false

    -- Juste après la fin d'un combo, le retour des bras ne relance pas un autre coup de grâce.
    reset()
    start()
    frame(10)
    menu = true
    frame()
    menu = false
    local starts = occurrences('event=finisher_started')
    start()
    frame(2)
    check('no new finisher starts within 1.5 s of the previous one ending', occurrences('event=finisher_started') == starts)
    frame(32)
    start()
    frame(2)
    check('a deliberate double thrust after the pause starts it, and its measures are logged',
        occurrences('event=finisher_started') == starts+1 and has('event=finisher_double_thrust left_m='))
    menu = true
    frame()
    menu = false

    reset()
    start()
    frame(170)
    check('eight seconds without a valid gesture cancel and restore the target',
        has('reason=idle') and not protect and not timeActive and math.abs(targetHealth-8) < 1e-6)
    check('a cancelled finisher reports why gestures were rejected', has('event=finisher_strike_summary'))

    reset()
    start()
    frame(10)
    targetDead = true
    frame(2)
    check('a target killed by something else stops the finisher and lifts the freeze',
        has('reason=target') and not timeActive and not contactGate)
    protect = false

    reset()
    quick = true
    start()
    frame(2)
    check('an enemy that leaves the native finisher window is refused before any hold, and the log names why',
        not protect and not timeActive and has('reason=native_path_unavailable why=health'))
    quick = false

    -- Essai casque du 10 décembre : 9 élans sur 21 refusés sans motif. Un ennemi qui vacille sous les coups
    -- ordinaires (HitReactionStagger) n'empêche plus le combo.
    do
        local statusCheck = StatusEffectSystem.ObjectHasStatusEffect
        StatusEffectSystem.ObjectHasStatusEffect = function(t, status)
            if status == 'BaseStatusEffect.HitReactionStagger' then return t == target end
            return statusCheck(t, status)
        end
        reset()
        start()
        frame(2)
        check('a staggered enemy still starts the combo', protect and timeActive and has('event=finisher_staggered_target')
            and not has('why=stagger'))
        StatusEffectSystem.ObjectHasStatusEffect = statusCheck
        menu = true
        frame()
        menu = false
    end

    reset()
    start()
    frame(10)
    distance = y+2.15
    missContact = true
    local lungesBefore, reactionsBefore = lunges, #reactions
    -- Essai 0.8.0 : après un coup, la cible étourdie recule puis revient de 0,4 m vers son point de tenue.
    -- Un élan lancé pendant le recul amenait V à 0,5 m, trop près pour que les lames touchent.
    forward(rightTip, 1)
    check('a target still recoiling is not chased: it comes back to its rest point', lunges == lungesBefore)
    frame(32)
    forward(rightTip, 1)
    check('the catch-up lunge runs with the world still frozen, so the enemy cannot shoot', lunges == lungesBefore+1
        and timeActive and protect and frozenLunge)
    check('the catch-up lunge stops at striking distance, 0.85 m from the target', math.abs(lungeGoal.y-1.30) < .05)
    frame(5)
    check('a catch-up lunge brings V to striking distance without validating a phantom hit (no contact=false)',
        #reactions == reactionsBefore and timeActive and has('event=finisher_catch_up_arrived'))
    missContact = false
    forward(rightTip, 1)
    check('once V is close, the real blade contact lands the expected hit', #reactions == reactionsBefore+1)
    missContact = true
    distance, lungeStuck = y+1.95, true
    frame(32)
    lungesBefore, reactionsBefore = lunges, #reactions
    local abandoned = occurrences('event=finisher_catch_up_abandoned')
    sim.blockedBefore = occurrences('reason=approach_blocked')
    leftTip.x = leftTip.x+.12
    frame()
    leftTip.x = leftTip.x-.12
    frame(11)
    check('a stuck step-in is abandoned within 0.6 s, not pushed against the enemy for 0.9 s',
        occurrences('event=finisher_catch_up_abandoned') == abandoned+1)
    frame(8)
    check('a catch-up lunge that cannot arrive is abandoned and the combo goes on frozen',
        lunges == lungesBefore+1 and #reactions == reactionsBefore and timeActive and protect
        and has('event=finisher_catch_up_abandoned') and occurrences('reason=approach_blocked') == sim.blockedBefore)
    missContact, lungeStuck = false, false
    menu = true
    frame()
    menu = false

    -- Essai casque 0.8.0 : la cible étourdie peut s'avancer pendant l'élan ; V ne doit jamais être poussé contre elle.
    reset()
    start()
    frame(10)
    distance = y+2.15
    frame(32)
    missContact = true
    lungesBefore, reactionsBefore = lunges, #reactions
    rightTip.y = rightTip.y+.12
    frame()
    rightTip.y = rightTip.y-.12
    check('the step-in has started', lunges == lungesBefore+1 and lungePhase == 1)
    distance = y+.75
    frame()
    check('a step-in stops at once when the target comes within 0.80 m without phantom validation',
        lungePhase == 0 and #reactions == reactionsBefore and has('event=finisher_catch_up_close'))
    missContact = false
    frame(5)
    menu = true
    frame()
    menu = false

    -- Essai 0.8.0 : entre 1,30 et 1,55 m, un geste manqué déclenche le pas en avant vers 0,84 m.
    reset()
    start()
    frame(10)
    y = distance - 1.47
    missContact, rightTip.x, leftTip.x = true, .5, -.5
    frame(2)
    lungesBefore = lunges
    forward(leftTip, 1)
    check('a gesture of the blade that is not expected never lunges', lunges == lungesBefore)
    leftTip.x = -.1
    frame(2)
    -- Essai 0.8.0 : un estoc attendu, une taille de la bonne lame faisait avancer V puis comptait comme erreur.
    inward(rightTip)
    check('a gesture of the expected blade but the wrong kind never lunges', lunges == lungesBefore)
    frame(2)
    -- Essai 0.8.0 : un élan a poussé V sur un obstacle de 0,88 m ; la chute sous gel l'a tué.
    blocksView = true
    forward(rightTip, 1)
    check('an obstacle on the way blocks the step-in', lunges == lungesBefore
        and has('event=finisher_catch_up_blocked'))
    blocksView = false
    frame(2)
    forward(rightTip, 1)
    check('a gesture that misses between 1.30 and 1.55 m lunges in instead of doing nothing',
        lunges == lungesBefore+1 and lungeGoal.y >= .43 and math.abs(lungeGoal.y-.62) < .05)
    frame(5)
    missContact, rightTip.x = false, .1
    menu = true
    frame()
    menu = false

    -- Essai 0.8.0 : cible reculée au moment du final, le pas en avant rapproche V puis le vrai contact conclut.
    reset()
    start()
    frame(10)
    forward(rightTip); inward(leftTip); forward(rightTip); forward(leftTip); inward(leftTip)
    check('the step-in final scenario reaches the last step', #reactions == 5)
    distance = y+2.0
    frame(40)
    missContact = true
    lungesBefore = lunges
    local finalsBefore = occurrences('verdict=final')
    leftTip.y, rightTip.y = leftTip.y+.12, rightTip.y+.12
    frame()
    leftTip.y, rightTip.y = leftTip.y-.12, rightTip.y-.12
    frame(8)
    check('a two-blade final step-in approaches without phantom completion',
        lunges == lungesBefore+1 and occurrences('verdict=final') == finalsBefore)
    missContact = false
    leftTip.y, rightTip.y = leftTip.y+.18, rightTip.y+.18
    frame()
    leftTip.y, rightTip.y = leftTip.y-.18, rightTip.y-.18
    frame(25)
    check('the two-blade final completes once both blades really touch',
        occurrences('verdict=final') == finalsBefore+1)
    menu = true
    frame()
    menu = false

    -- Essai casque 0.8.0 : « parfois les coups ne sont pas validés ». Un geste vif de la lame attendue qui ne
    -- compte pas est journalisé avec sa distance au buste, sa vitesse et sa lecture, pour trouver ce qui bloque.
    reset()
    rightTip.x = .7
    start()
    frame(10)
    missContact = true
    forward(rightTip, 10)
    check('a quick expected stroke that misses is logged with its measures',
        has('event=finisher_stroke_missed side=right expected=right:thrust kinds=thrust min_chest_m=0.7'))
    local missed = occurrences('event=finisher_stroke_missed')
    rightTip.x, missContact = .1, false
    frame(4)
    forward(rightTip, 10)
    check('a stroke that lands is not logged as missed', occurrences('event=finisher_stroke_missed') == missed
        and #reactions == 1)
    menu = true
    frame()
    menu = false

    -- Filet de sécurité : V soulevé du sol pendant le combo (marche, obstacle) atterrit hors du gel.
    reset()
    start()
    frame(10)
    vz = .4
    frame(2)
    check('V lifted off the ground stops the combo and lifts the freeze before landing',
        has('reason=airborne') and not timeActive and not protect)
    vz = 0
    frame(2)

    -- Essai 0.8.0 (réactions de face) : la cible recule de 60 cm et oscille de ±0,2 m sans revenir. Le point
    -- de repos doit la suivre même si son écart repasse un instant sous 0,7 m.
    reset()
    start()
    frame(10)
    distance = distance+.8
    frame(20)
    distance = distance-.3
    frame(4)
    distance = distance+.3
    frame(10)
    missContact, rightTip.x = true, .5
    frame(2)
    lungesBefore = lunges
    forward(rightTip, 1)
    check('a target that recedes and sways is followed: the expected gesture steps in',
        lunges == lungesBefore+1)
    frame(5)
    missContact, rightTip.x = false, .1
    menu = true
    frame()
    menu = false

    -- Essai 0.8.0 : un élan vers un point de repos périmé a laissé V à 0,40 m d'une cible revenue vers lui.
    reset()
    start()
    frame(10)
    y, distance = y-.25, distance-.25
    missContact, rightTip.x = true, .5
    frame(2)
    lungesBefore = lunges
    forward(rightTip, 1)
    check('no lunge brings V closer than the target actually stands', lunges == lungesBefore)
    missContact, rightTip.x = false, .1
    menu = true
    frame()
    menu = false

    reset()
    start()
    frame(10)
    -- Combat physique : sans contact, plus aucune aide à la visée ne valide un geste à portée.
    missContact = true
    local missedRight = occurrences('event=finisher_gesture_missed side=right')
    forward(rightTip, 4)
    check('a thrust that grazes past within reach is not validated, only logged as missed',
        #reactions == 0 and occurrences('event=finisher_gesture_missed side=right') == missedRight+1)
    -- Essai 0.8.0 : à 1,2 m, une taille passait à 50 cm du buste sans toucher ni déclencher d'élan.
    local missedLeft = occurrences('event=finisher_gesture_missed side=left')
    for _ = 1, 4 do leftTip.x = leftTip.x+.03; frame() end
    frame(6)
    check('a slow inward drift near the chest is not taken for a gesture', #reactions == 0
        and occurrences('event=finisher_gesture_missed side=left') == missedLeft)
    leftTip.x = -.1
    frame(19)
    missedLeft = occurrences('event=finisher_gesture_missed side=left')
    inward(leftTip)
    check('a quick slash that passes half a metre from the chest is not validated either',
        #reactions == 0 and occurrences('event=finisher_gesture_missed side=left') >= missedLeft+1)
    distance = distance+1.1
    forward(rightTip, 6)
    distance = distance+1.1
    forward(rightTip, 6)
    frame(12)
    check('catch-up lunges never count as V walking away', not has('reason=range') and timeActive and protect)
    missContact = false
    menu = true
    frame()
    menu = false
    -- Combat physique (Task 3) : hors combo, une lame qui touche un ennemi le fait réagir au point de contact.
    -- Fonction à part : le bloc du coup de grâce approche des 200 variables locales de Lua 5.1.
    ;(function()
        missContact, blocksView, quick = false, false, true
        reset()
        start()
        local list = {}
        local targeting, attitude = Game.GetTargetingSystem, GameObject.GetAttitudeTowards
        EAIAttitude = {AIA_Friendly='friendly', AIA_Neutral='neutral', AIA_Hostile='hostile'}
        TargetSearchQuery, TargetingSet = {new=function() return {} end}, {Complete='complete', Frustum='frustum'}
        TS_TargetPartInfo = {GetComponent=function(part) return part.component end}
        Game.GetTargetingSystem = function()
            return {GetLookAtObject=function() return hasNativeAim and target or nil end, GetTargetParts=function()
                local parts = {}
                for _, e in ipairs(list) do parts[#parts+1] = {component=e.part} end
                return true, parts
            end}
        end
        GameObject.GetAttitudeTowards = function(actor) return EAIAttitude[actor.attitude] end
        local function enemy(id, ahead, across, opts)
            local e = {id=id, events={}, rates={}, dead=false, touch=false}
            for k, v in pairs(opts or {}) do e[k] = v end
            e.part = {owner=e}
            e.api = {attitude=e.attitude or 'AIA_Hostile',
                IsA=function(_, name) return name == 'NPCPuppet' end, IsHumanoid=function() return true end,
                IsActive=function() return not e.ko and not e.inactive end, IsBoss=function() return e.boss or false end,
                IsIncapacitated=function() return e.ko or false end,
                GetVelocity=function() return point(0,0,e.vz or 0) end,
                GetGame=function() return 'world' end,
                HasIndividualTimeDilation=function(_,reason) return e.stillReason==reason end,
                IsMaxTac=function() return false end, IsDead=function() return e.dead end,
                IsRagdolling=function() return e.rag or false end, IsInFinisherHealthThreshold=function() return e.weak == true end,
                GetEntityID=function() return {hash=id} end,
                GetWorldPosition=function() return point(across+(e.shift or 0), y+ahead, 0) end,
                GetWorldForward=function() return point(0,-1,0) end,
                IsCrowd=function() return e.crowd == true end,
                FindComponentByName=function(_, name) assert(name == 'HitRepresentation'); return e.part end,
                GetHitReactionComponent=function() return {IsInKnockdown=function() return false end} end,
                QueueEvent=function(_, event) e.events[#e.events+1] = event.class end,
                SetIndividualTimeDilation=function(_, name, scale, _, _, _, exempt)
                    e.rates[#e.rates+1] = scale
                    e.stillReason, e.exempt = name, exempt
                end,
                UnsetIndividualTimeDilation=function(_, curve) e.unset, e.unsetCurve = (e.unset or 0)+1, curve end}
            e.part.GetEntity = function() return e.api end
            return e
        end
        sim.enemy=enemy
        -- Taille vive de la lame droite (2,4 m/s), puis retour lent (0,4 m/s).
        local function swing(dx)
            rightTip.x = rightTip.x+dx
            frame()
            local steps = math.ceil(math.abs(dx)/.02-1e-6)
            for _ = 1, steps do rightTip.x = rightTip.x-dx/steps; frame() end
            frame(4)
        end
        local function lines() return occurrences('event=impact context=ordinaire') end
        local a = enemy(101, 1.5, 0, {touch=true})
        local priorQuaternion,priorAttach=Quaternion,entAttachmentTarget
        Quaternion={new=function(i,j,k,r) return {i=i,j=j,k=k,r=r} end}
        entAttachmentTarget={Transform=1}
        a.api.IsAttached=function() return true end
        a.api.GetSlotComponent=function()
            return {GetSlotTransform=function(_,name)
                if name~='Chest' then return false end
                local p=point(0,y+.89,1.10)
                p.Position=point(p.x,p.y,p.z)
                p.Orientation={i=0,j=0,k=0,r=1}
                return true,p
            end}
        end
        list = {a}
        frame(3)
        local before, haptics, bloods, sndAlive = lines(), #sim.haptics, sim.ordinaryBloods or 0, #sounds
        rightTip.x = rightTip.x-.12
        frame()
        check('a quick blade that touches an enemy outside a combo makes it react on the spot',
            lines() == before+1 and has('event=impact context=ordinaire side=right zone=') and a.events[1] == 'ForcedHitReactionEvent')
        check('marque ordinaire attachée au buste de la victime du balayage',
            sim.markOn==a.api and has('event=impact_wound context=ordinary decal=true'))
        Quaternion,entAttachmentTarget=priorQuaternion,priorAttach
        a.api.GetSlotComponent=nil
        check('with the feel of the blow: right hand, native ImpactDrag, no finisher blood FX, short enemy stop, slash audio on player',
            #sim.haptics > haptics and sim.haptics[#sim.haptics].hand == 1 and (sim.ordinaryBloods or 0) == bloods
            and a.rates[1] == .1 and not timeActive
            and #sounds == sndAlive + 1 and sounds[#sounds] == 'w_cyb_finisher_mantis01_hit_R'
            and #sim.bladeHolds > 0 and sim.bladeHolds[#sim.bladeHolds].mode == 2)
        rightTip.x = rightTip.x-.12
        frame()
        check('the same stroke counts once', lines() == before+1)
        for _ = 1, 12 do rightTip.x = rightTip.x+.02; frame() end
        frame(4)
        check('a slow blade never counts, and the stop is released', lines() == before+1 and a.rates[#a.rates] == 1)
        a.touch = false
        do
            local pierced=enemy(1101,1.3,0,{touch=true})
            list={pierced}
            rightRaw=point(.1,y+.25,1.05)
            frame(4)
            rightRaw=point(.1,y+.38,1.05)
            rightTip.y=rightTip.y+.13
            frame()
            check('estoc ordinaire avec frein axial, sans arrêt sur image du PNJ',
                sim.bladeHolds[#sim.bladeHolds].mode==4 and #pierced.rates==0
                and has('event=impact_entry side=right'))
            pierced.touch=false
            frame(3)
            check('le passage est perceptible hors combo',has('event=impact_passage side=right'))
            rightRaw=point(.1,y+.08,1.05)
            rightTip.y=rightTip.y-.27
            frame()
            check('le retrait libère le frein ordinaire',sim.bladeHolds[#sim.bladeHolds].mode==0)
            rightTip.y=rightTip.y+.14
            rightRaw=nil
            list={a}
            frame(4)
            before=lines()-1
        end
        local far = enemy(102, 2.7, 0, {touch=true})
        list = {a, far}
        frame(3)
        sim.swept = {}
        swing(-.12)
        check('an enemy beyond 2.5 m is never swept', lines() == before+1 and sim.swept[101] and not sim.swept[102])
        local n1, n2, n3 = enemy(103, 1.0, .3), enemy(104, 1.2, -.3), enemy(105, 2.0, 0)
        list = {n3, n1, n2}
        frame(3)
        sim.swept = {}
        swing(-.12)
        check('only the two nearest enemies are swept', sim.swept[103] and sim.swept[104] and not sim.swept[105])
        local walled = enemy(106, 1.2, 0, {touch=true})
        list = {walled}
        frame(3)
        blocksView = true
        swing(-.12)
        blocksView = false
        check('a blade that touches through a wall does nothing', #walled.events == 0)
        local ally = enemy(107, 1.2, 0, {touch=true, attitude='AIA_Friendly'})
        list = {ally}
        frame(3)
        swing(-.12)
        check('an ally or a companion never reacts', #ally.events == 0 and #ally.rates == 0)
        local civilian = enemy(108, 1.2, 0, {touch=true, attitude='AIA_Neutral'})
        list = {civilian}
        frame(3)
        swing(-.12)
        check('a civilian reacts like an enemy', civilian.events[1] == 'ForcedHitReactionEvent')
        local strong = enemy(109, 1.2, 0, {touch=true})
        list = {strong}
        frame(3)
        swing(-.24)
        check('a strong blow makes the enemy react on the spot, never knocked down nor pushed',
            strong.events[1] == 'ForcedHitReactionEvent' and #strong.events == 1)
        local victim = enemy(111, 1.2, 0, {touch=true})
        list = {victim}
        frame(3)
        rightTip.x = rightTip.x-.12
        frame()
        victim.dead = true
        frame()
        check('an enemy killed by the blade falls by itself: no push from the module',
            #victim.events == 1 and not has('impact_kill_push'))
        for _ = 1, 6 do rightTip.x = rightTip.x+.02; frame() end
        -- Le solveur peut déplacer la pointe alors que la manette est immobile.
        local ko=enemy(121,1.1,0,{ko=true,touch=true,rag=true})
        local passive=enemy(122,1.1,0,{inactive=true,touch=true})
        local friendly=enemy(123,1.1,0,{ko=true,touch=true,rag=true,attitude='AIA_Friendly'})
        local savedStrike,koAttacks=player.PCOMantisHybridStrike,0
        player.PCOMantisHybridStrike=function(_,actor,at)
            assert(actor:IsIncapacitated() and at.w==1)
            koAttacks=koAttacks+1
            return true
        end
        list={ko,passive,friendly}
        rightRaw=point(.1,y+.25,1.05)
        frame(4)
        rightRaw=point(-.04,y+.25,1.05)
        rightTip.x=rightTip.x-.14
        frame()
        check('PNJ KO au sol, contact physique sans gel ni retour debout',
            ko.events[1]=='RagdollImpulse' and #ko.rates==0 and has('event=impact context=ko'))
        check('une demande de marque pour le KO',has('event=impact_wound context=ko'))
        check('allié KO et acteur inactif protégés',#passive.events==0 and #friendly.events==0 and koAttacks==1)
        local unlisted=enemy(125,.95,0,{ko=true,rag=true})
        list={}
        frame(4)
        local oldZ=rightTip.z
        rightTip.z=.38
        sim.floorActor=unlisted.api
        rightRaw=point(.15,y+.25,1.05)
        frame()
        check('la trace basse trouve aussi un KO absent du ciblage',
            unlisted.events[1]=='RagdollImpulse' and koAttacks==2 and has('attack=true source=ray'))
        rightTip.z,sim.floorActor=oldZ,nil
        player.PCOMantisHybridStrike=savedStrike
        rightRaw=nil
        rightTip.x=rightTip.x+.14
        list={}
        frame(3)
        local corpse = enemy(113, 1.2, 0, {dead=true, touch=true})
        list = {corpse}
        frame(3)
        local holdsBefore = #sim.bladeHolds
        swing(-.18)
        check('a simulated flicker at a corpse with stationary controls never repeats impacts',
            #corpse.events == 0 and not has('event=impact context=cadavre') and #sim.bladeHolds == holdsBefore)
        -- En revanche, un vrai coup rapide de la manette VR sur un cadavre joue le bruit de slash chair sur le joueur
        -- (sans répéter le son si la lame reste posée dessus).
        local soundsBefore = #sounds
        rightRaw = point(.1, y+.25, 1.05)
        frame(2)
        rightRaw = point(.1-.12, y+.25, 1.05)
        rightTip.x = rightTip.x-.12
        frame()
        local soundsAfterSlash = #sounds
        check('a real VR slash across a corpse plays the mantis slash sound cleanly on the player',
            soundsAfterSlash == soundsBefore + 1 and sounds[soundsAfterSlash] == 'w_cyb_finisher_mantis01_hit_R')
        -- Lame posée immobile sur le cadavre -> zéro répétition sonore.
        frame(6)
        check('resting the blade on a corpse never repeats the slash sound', #sounds == soundsAfterSlash)
        rightTip.x = rightTip.x+.12
        rightRaw = nil
        frame(2)
        -- Mur statique hors grimpe : la lame s'arrête via WallStop (mode=3) et libère dès qu'elle recule.
        list = {}
        local wallBefore = #sim.bladeHolds
        blocksView = true
        frame()
        local sawWallStop = false
        for i = wallBefore + 1, #sim.bladeHolds do
            if sim.bladeHolds[i].mode == 3 then sawWallStop = true end
        end
        blocksView = false
        frame()
        check('a deployed blade meeting a static wall engages WallStop then releases cleanly',
            sawWallStop and sim.bladeHolds[#sim.bladeHolds].mode == 0)
        -- FleshPin actif : même si la main rendue reste figée dans la chair, le recul du contrôleur réel (VRHandRawWorld)
        -- permet d'arracher la lame et de libérer FleshPin.
        local prevForced = forced
        forced, quick = 'demembrement', false
        reset()
        start()
        frame(10)
        leftRaw, rightRaw = point(-.1, y+.25, 1.05), point(.1, y+.25, 1.05)
        rightTip.y = rightTip.y+.12
        frame(4)
        local unpinsBefore = occurrences('event=finisher_unpinned side=right')
        -- Lame rendue complètement immobile (simulée par FleshPin) : seule la main réelle recule de 18 cm.
        rightRaw = point(.1, y+.25-.18, 1.05)
        frame(3)
        check('pulling back the raw controller while FleshPin freezes the rendered blade tears out and releases FleshPin',
            occurrences('event=finisher_unpinned side=right') == unpinsBefore+1
            and sim.bladeHolds[#sim.bladeHolds].mode == 0)
        leftRaw, rightRaw = nil, nil
        rightTip.y = rightTip.y-.12
        menu = true
        frame()
        menu = false
        forced = prevForced
        -- Phase 0/1 PhysX : toggle ON/OFF à chaud, synchronisation PCOMantisPhysXSync, repli auto WallStop et haptique.
        check('PhysX probe starts enabled when native is available and logs live stats',
            sim.physxEnabled == true and has('event=physx_probe available=true enabled=true')
            and has('event=physx_probe_live sim=12 fetch=12 scene=true'))
        sim.physxCensusReady, sim.physxActiveActors, sim.physxContacts = true, 2, {1, 0}
        local wallBeforePx = #sim.bladeHolds
        blocksView = true
        frame(2)
        local sawRaycastWallUnderPx = false
        for i = wallBeforePx + 1, #sim.bladeHolds do
            if sim.bladeHolds[i].mode == 3 then sawRaycastWallUnderPx = true end
        end
        check('once PhysX census is ready, Phase 1 syncs deployed blades without overriding the solver with WallStop',
            has('event=physx_phase1_ready actors=2 bit=32 statics=42')
            and sim.physxSync and sim.physxSync.left == true and sim.physxSync.right == true
            and sim.physxSync.playerAndScale and sim.physxSync.playerAndScale.w >= .95
            and not sawRaycastWallUnderPx)
        settings(true, nil, nil, {physx=false})
        local wallFallbackBefore = #sim.bladeHolds
        frame(2)
        local sawWallFallback = false
        for i = wallFallbackBefore + 1, #sim.bladeHolds do
            if sim.bladeHolds[i].mode == 3 then sawWallFallback = true end
        end
        blocksView = false
        frame()
        check('unchecking PhysX disables the carrier while keeping planar WallStop active',
            sim.physxEnabled == false and stored.mantis_physx_blades == 0 and has('event=physx_toggle enabled=false')
            and sim.physxSync and sim.physxSync.left == false and sim.physxSync.right == false and sawWallFallback)
        check('fallback raycasts use Vector4 arguments and accept engine hit positions with XYZ only',
            (sim.invalidWallRays or 0) == 0 and not has('event=finisher_unavailable'))
        settings(true, nil, nil, {physx=true})
        frame(2)
        check('re-enabling PhysX re-activates native physics and sync at runtime',
            sim.physxEnabled == true and stored.mantis_physx_blades == 1 and has('event=physx_toggle enabled=true')
            and sim.physxSync and sim.physxSync.left == true and sim.physxSync.right == true)
        -- Phase 2 : capsules cinématiques sur PNJ vivant à portée + passage lame sur frappe rapide (slice-through yield).
        local livingNpc = enemy(115, 1.3, 0, {touch=true})
        list = {livingNpc}
        frame(3)
        check('Phase 2 submits kinematic PhysX capsules for nearby living NPCs with both-blade collision mask',
            sim.physxPeopleRows and #sim.physxPeopleRows >= 4 and sim.physxPeopleRows[2].w == 3)
        -- Frappe rapide lame droite : la lame droite tranche (bit droit cédé -> mask=1), la gauche reste solide, puis récupération après 160 ms.
        rightTip.x = rightTip.x - .14
        frame(2)
        check('a fast strike yields ONLY the striking blade on that NPC while keeping the other blade solid',
            sim.physxPeopleRows and #sim.physxPeopleRows >= 4 and sim.physxPeopleRows[2].w == 1)
        rightTip.x = rightTip.x + .14
        frame(5)
        check('after the 160 ms slice-through window, both blades regain solid PhysX collision on that NPC',
            sim.physxPeopleRows and #sim.physxPeopleRows >= 4 and sim.physxPeopleRows[2].w == 3)
        -- Frappe rapide par vitesse contrôleur brute (>= 1,50 m/s) : la lame gauche cède avant rebond, la droite reste solide.
        local prevMotion = velocities[1]
        velocities[1] = {x=0, y=2.1, z=0, w=1}
        frame(2)
        check('fast raw controller swing (>= 1.50 m/s) proactively yields only that blade on living NPC capsules',
            sim.physxPeopleRows and #sim.physxPeopleRows >= 4 and sim.physxPeopleRows[2].w == 2)
        velocities[1] = prevMotion
        frame(5)
        check('after fast swing stops, both blades regain solid collision on living NPC capsules',
            sim.physxPeopleRows and #sim.physxPeopleRows >= 4 and sim.physxPeopleRows[2].w == 3)
        -- Désactiver PhysX vide immédiatement les capsules PNJ.
        settings(true, nil, nil, {physx=false})
        frame(2)
        check('disabling PhysX clears living-NPC capsules immediately',
            sim.physxPeopleRows and #sim.physxPeopleRows == 0)
        settings(true, nil, nil, {physx=true})
        list = {}
        frame(3)

        -- Frottement / clash lame-contre-lame :
        -- 1. Poser doucement une lame sur l'autre ne produit AUCUNE étincelle (juste clic + micro-haptique).
        -- 2. Frotter franchement une lame sur l'autre produit des étincelles sobres, son et haptique bilatérale.
        do
            local saveLT = {x=leftTip.x, y=leftTip.y, z=leftTip.z}
            local saveRT = {x=rightTip.x, y=rightTip.y, z=rightTip.z}
            -- Approche très lente (< 0,2 m/s) depuis un écart > 5,2 cm jusqu'au contact
            leftTip.x, leftTip.y, leftTip.z = .22, .85, 1.05
            rightTip.x, rightTip.y, rightTip.z = -.22, .85, 1.24
            frame(2)
            local hap0, fx0, snd0 = #sim.haptics, sim.metalSparks or 0, #sounds
            for step = 1, 6 do
                rightTip.z = 1.24 - step * .025
                frame(1)
            end
            local restHap, restFx, restSnd = #sim.haptics - hap0, (sim.metalSparks or 0) - fx0, #sounds - snd0
            check('gently resting one Mantis blade on the other produces zero sparks (click + light haptic only)',
                restFx == 0 and restHap >= 2 and restSnd >= 1)
            -- Vrai frottement franc (>= 0,85 m/s) le long de l'autre lame
            local rubHap0, rubFx0 = #sim.haptics, sim.metalSparks or 0
            for _ = 1, 6 do
                rightTip.y = rightTip.y + .15
                frame(2)
            end
            local rubHap, rubFx = #sim.haptics - rubHap0, (sim.metalSparks or 0) - rubFx0
            leftTip.x, leftTip.y, leftTip.z = saveLT.x, saveLT.y, saveLT.z
            rightTip.x, rightTip.y, rightTip.z = saveRT.x, saveRT.y, saveRT.z
            frame(2)
            check('briskly rubbing both Mantis blades spawns sober sparks and dual-hand haptics',
                rubHap >= 2 and rubFx >= 1)
        end

        -- Menus d'options en jeu : Native Settings UI (Mods -> Blade Protocol VR) + Mod Settings Redscript synchronisés.
        do
            local nsTabs, nsSubs, nsOpts = {}, {}, {}
            local mockNs = {
                pathExists = function(p) return nsTabs[p] == true or nsSubs[p] == true end,
                addTab = function(p, label) nsTabs[p] = true; nsTabs._label = label end,
                addSubcategory = function(p, label) nsSubs[p] = true; nsSubs[label] = p end,
                addSwitch = function(p, label, _, cur, _, cb)
                    local w = {kind='switch', path=p, label=label, value=cur, cb=cb}
                    nsOpts[label] = w
                    return w
                end,
                addSelectorString = function(p, label, _, elems, cur, _, cb)
                    local w = {kind='selector', path=p, label=label, elems=elems, value=cur, cb=cb}
                    nsOpts[label] = w
                    return w
                end,
                addRangeInt = function(p, label, _, lo, hi, step, cur, _, cb)
                    local w = {kind='range', path=p, label=label, lo=lo, hi=hi, step=step, value=cur, cb=cb}
                    nsOpts[label] = w
                    return w
                end,
                setOption = function(w, v) w.value = v; w.cb(v) end,
            }
            local msValues = {1, 1, 1, 4, 0, 0, 1, 100, 55, 1, 1, 1, 0}
            local pushed = nil
            GetMod = function(name) return name == 'nativeSettings' and mockNs or nil end
            player.PCOMantisVRModSettings = function() return msValues end
            player.PCOMantisVRPushModSettings = function(_, v) pushed = v; msValues = v end
            ObserveAfter = function(_, method, callback) if method == 'OnAction' then sim.onAction = callback end end
            events.onInit()
            ObserveAfter = nil
            local count = 0
            for _ in pairs(nsOpts) do count = count+1 end
            check('sixteen main settings in four groups with a consistent title (ground dash hidden)',
                nsTabs._label == 'Blade Protocol VR – Mantis Overhaul' and count == 16
                and not nsOpts['Dash au sol']
                and nsOpts['Résistance au transpercement'].value
                and nsSubs['/pcoMantisVR/blades'] and nsSubs['/pcoMantisVR/movement']
                and nsSubs['/pcoMantisVR/finishers'] and nsSubs['/pcoMantisVR/hud']
                and not nsOpts['Arrêt mural de secours'] and not nsOpts['Autres personnages (%)']
                and nsOpts['Coups avant la fin'].lo == 2 and nsOpts['Coups avant la fin'].hi == 12
                and nsOpts['Coups avant la fin'].value == 6 and nsOpts['Vitesse du monde (%)'].lo == 10
                and nsOpts['Vitesse du monde (%)'].hi == 100 and nsOpts['Vitesse du monde (%)'].value == 30
                and nsOpts['Salto arrière'].path == '/pcoMantisVR/movement'
                and has('event=native_settings registered=true tab=/pcoMantisVR'))
            nsOpts['Vitesse du monde (%)'].cb(45)
            nsOpts['Coups avant la fin'].cb(9)
            nsOpts['Repères de cible'].cb(false)
            check('native settings persist and append indicator visibility after the 17 legacy values',
                stored.combo_slow_percent == 45 and stored.combo_hits == 9 and stored.combat_indicators == 0
                and pushed and #pushed == 25 and pushed[19] == 1 and pushed[16] == 45 and pushed[17] == 9 and pushed[18] == 0)
            nsOpts['Résistance au transpercement'].cb(false)
            check('the independent piercing switch persists', stored.combo_resistance == 0 and pushed[19] == 0 and pushed[3]==1)
            nsOpts['Résistance au transpercement'].cb(true)
            nsOpts['Collisions des lames'].cb(false)
            nsOpts['Parades physiques'].cb(false)
            nsOpts['Salto arrière'].cb(false)
            check('toggling collisions, parries and the backflip off persists and pushes to Mod Settings',
                sim.physxEnabled == false and stored.mantis_physx_blades == 0
                and stored.mantis_parry_enabled == 0 and stored.climb_backflip == 0
                and pushed and pushed[1] == 0 and pushed[10] == 0 and pushed[15] == 0)
            nsOpts['Sensibilité à l’ouverture'].cb(70)
            nsOpts['Sensibilité à la fermeture'].cb(25)
            check('independent trigger settings and ground dash forced off',stored.openSensitivity==70 and stored.closeSensitivity==25
                and pushed[20]==70 and pushed[21]==25 and pushed[22]==0)
            check('dynamic defaults appended after legacy fields',pushed[23]==1 and pushed[24]==65 and pushed[25]==50)
            nsOpts['Amplitude (%)'].cb(35)
            nsOpts['Réactivité (%)'].cb(80)
            nsOpts['Lames Mantis dynamiques'].cb(false)
            check('dynamic settings persist',stored.dynamicBlades==0 and stored.bladeAmplitude==35 and stored.bladeResponse==80
                and pushed[23]==0 and pushed[24]==35 and pushed[25]==80)
            msValues[23],msValues[24],msValues[25]=1,55,65
            msValues[20],msValues[21],msValues[22]=60,30,1
            msValues[19]=0
            frame(10)
            check('Mod Settings updates the independent switch', stored.combo_resistance==0
                and not nsOpts['Résistance au transpercement'].value)
            check('dynamic settings return from Mod Settings',stored.dynamicBlades==1 and stored.bladeAmplitude==55 and stored.bladeResponse==65)
            check('bidirectional controls keep disabled ground dash off',stored.openSensitivity==60 and stored.closeSensitivity==30 and stored.chargedLeap~=1)
            msValues[19]=1
            frame(10)
            msValues = {1, 1, 1, 6, 0, 0, 2, 75, 80, 1, 0, 2, 1, 1, 1, 60, 4}
            frame(10)
            msValues = {1, 1, 1, 4, 0, 0, 1, 100, 80, 1, 0, 1, 0, 1, 1, 60, 4, 1}
            frame(10)
            check('legacy array preserves dynamics',stored.dynamicBlades==1 and stored.bladeAmplitude==55 and stored.bladeResponse==65)
            check('Mod Settings updates the main settings and leaves previously saved advanced values intact',
                sim.physxEnabled == true and stored.mantis_physx_blades == 1
                and stored.cue_color == 2 and stored.cue_opacity == 75
                and stored.climb_slide_speed == 80 and stored.combat_indicators == 1
                and stored.mantis_parry_enabled == 1 and stored.mantis_bullet_deflect == 0
                and stored.mantis_bullet_aim_mode == 2 and stored.mantis_bullet_require_perk == 1
                and nsOpts['Parades physiques'].value and nsOpts['Vitesse de glisse au mur'].value == 80
                and not nsOpts['Renvoi de balles'].value and nsOpts['Repères de cible'].value
                and stored.climb_backflip == 1 and nsOpts['Salto arrière'].value
                and stored.combo_freeze_percent == 6 and stored.combo_slow_percent == 60
                and nsOpts['Vitesse du monde (%)'].value == 60 and stored.combo_hits == 4
                and nsOpts['Coups avant la fin'].value == 4
                and has('event=mod_settings_sync values=1,1,1,4,0,0,1,100,80,1,0,1,0,1,1,60,4,1'))
            msValues = {1,1,1,4,0,0,1,100,55,1,1,1,0,1,1,30,6}
            frame(10)
            check('old 17 field bridge remains compatible', stored.combo_hits == 6 and stored.combat_indicators == 1)
            GetMod, player.PCOMantisVRModSettings, player.PCOMantisVRPushModSettings = nil, nil, nil
        end
        -- Pendant un coup de grâce, les contacts ordinaires se taisent.
        local bystander = enemy(112, 1.2, .3, {touch=true})
        local passerby = enemy(113, 2.5, -1.5, {crowd=true})
        local rider=enemy(127,2.4,0,{})
        local flying=enemy(128,2,0,{vz=3.4})
        local ground=enemy(129,2,0,{ko=true})
        local savedVehicle=VehicleComponent
        VehicleComponent={IsMountedToVehicle=function(_,actor) return actor==rider.api end}
        list = {bystander, passerby, rider, flying, ground}
        quick = false
        reset()
        start()
        check('a finisher starts', protect)
        swing(-.12)
        check('no ordinary contact during a finisher', #bystander.events == 0)
        check('the other characters are frozen one by one at 4 %, ignoring the world slow-motion',
            bystander.rates[#bystander.rates] == .04 and bystander.stillReason == 'pco_mantis_still'
            and bystander.exempt == true and has('event=finisher_others_frozen added=1 total=1 rate=0.0400 crowd_skipped=1'))
        -- Essai casque du 10 décembre : des passants « téléportés » à la fin du combo.
        check('the crowd is left to the world slow-motion, never frozen on its own', #passerby.rates == 0)
        check('conducteur, éjection et KO hors du gel',#rider.rates==0 and #flying.rates==0 and #ground.rates==0)
        local thrown=enemy(130,2.1,0,{})
        list={bystander,thrown}
        frame(12)
        check('un piéton debout est ralenti',thrown.stillReason=='pco_mantis_still')
        thrown.rag=true
        list={bystander}
        frame(3)
        check('la chute libère même un PNJ absent de la recherche',thrown.unset==1 and thrown.unsetCurve=='None')
        VehicleComponent=savedVehicle
        menu = true
        frame()
        menu = false
        check('ending the finisher releases the frozen characters with an ease-out, not at once',
            bystander.unset == 1 and bystander.unsetCurve == 'KereznikovDodgeEaseOut' and passerby.unset == nil)
        local previousName = rawget(Game, 'NameToString')
        Game.NameToString = function(name) return name end
        sim.onAction(player, {GetName=function() return 'MoveY' end, GetValue=function() return -.84 end})
        Game.NameToString = previousName
        bystander.shift = 1.2
        frame()
        bystander.shift = nil
        check('a released character that jumps from one frame to the next is logged',
            has('event=finisher_after_npc_jump m=1.20'))
        frame(70)
        check('one second after the end, the slow drift of V is logged, with its part away from the target',
            has('event=finisher_after_drift body_m=') and has('back_m=') and has('max_step_m=')
            and has('inputs=1 peak_x=0.00 peak_y=-0.84'))
        do
            local initial=y
            local dummy=enemy(131,3,0,{})
            dummy.api.GetWorldPosition=function() return point(0,initial+3,0) end
            list={dummy}
            local impacts=0
            player.PCOMantisLeapImpact=function(_,actor,contact,weapon)
                assert(actor==dummy.api and weapon and math.abs(contact.y-initial-3)<.001)
                impacts=impacts+1
                return 1
            end
            local oldId=target.GetEntityID
            target.GetEntityID=dummy.api.GetEntityID
            quick=false
            frame(6)
            check('seul le combo dispose d’un repère',shownParts().ring and not shownParts().rip_4)
            local fin
            for i = 1, 200 do
                local name, value = debug.getupvalue(events.onInit, i)
                if not name then break end
                if name == 'finisher' then fin = value break end
            end
            assert(fin, 'missing finisher upvalue')
            check('dash au sol désactivé par défaut au runtime', fin.chargedLeapAvailable == false and fin.chargedLeap == false)
            local beforeDisabledGrip = countLog('event=charged_leap_start')
            grip,sim.gripLeft=true,true
            frame(7)
            grip,sim.gripLeft=false,false
            frame(2)
            check('maintien au grip ne lance rien quand le dash au sol est désactivé',
                countLog('event=charged_leap_start') == beforeDisabledGrip and impacts == 0)
            fin.chargedLeapAvailable, fin.chargedLeap = true, true
            -- Appui bref d'une seule gâchette (< 0,25 s) : ne déclenche rien.
            triggers[2]=1
            frame(2)
            triggers[2]=0
            frame()
            check('un appui bref sur une gâchette ne charge rien',
                not has('event=charged_leap_ready') and impacts==0 and not contactGate)
            -- Appui bref aux grips au sol (< 0,24 s) : charge prête, aucun départ au relâchement rapide.
            grip,sim.gripLeft=true,true
            frame(2)
            grip,sim.gripLeft=false,false
            frame()
            check('un appui bref au grip au sol ne déclenche aucun départ',
                not has('event=charged_leap_start') and impacts==0)
            triggers[1],triggers[2]=1,1
            frame(3)
            check('l’appui réserve le bond',has('event=charged_leap_ready') and not protect and not timeActive and impacts==0)
            check('le bond reste sans pictogramme',not widgets.PCOMantisFinisherCue.shown)
            triggers[1],triggers[2]=0,0
            frame(2)
            check('le relâchement rapide (< 0,28 s) ne déclenche rien',not has('event=charged_leap_start'))
            -- Maintien aux grips au sol hors mur (>= 0,24 s) puis relâchement : déclenche le bond ciblé (cohérent dash aérien).
            local beforeGripDash = countLog('event=charged_leap_start')
            grip,sim.gripLeft=true,true
            frame(7)
            grip,sim.gripLeft=false,false
            frame(2)
            check('maintien au grip hors mur + relâchement lance le dash au sol',
                countLog('event=charged_leap_start') == beforeGripDash + 1 and has('btn=grip'))
            y = initial + 2.1
            frame(4)
            check('impact unique après dash au grip', impacts == 1)
            y = initial
            impacts = 0
            frame(20)
            triggers[1],triggers[2]=1,1
            frame()
            poseLeft,poseRight=poseLeft+.12,poseRight+.12
            frame()
            check('départ sans gel ni combo',has('event=charged_leap_start source=thrust') and
                sim.lastApproachMode==9 and contactGate and not protect and not timeActive)
            target.GetEntityID=oldId
            triggers[1],triggers[2]=0,0
            grounded,sim.floorUnderDash=false,true
            frame()
            grounded,sim.floorUnderDash=true,false
            check('un sol vérifié maintient le dash à la deuxième image',has('event=charged_leap_floor') and lungePhase==1)
            y=initial+2.1
            frame()
            check('une seule attaque à la fin de l’élan',impacts==1 and has('event=charged_leap_impact side=1 code=1'))

            contactGate=false
            y,poseLeft,poseRight=initial,0,0
            frame(20)
            local starts=occurrences('event=charged_leap_start')
            triggers[1]=1; frame()
            triggers[2]=1; frame()
            poseLeft=.12; frame()
            check('une seule main en avant ne suffit pas avec deux lames',
                occurrences('event=charged_leap_start')==starts and not timeActive)
            poseRight=.12; frame()
            check('les deux impulsions peuvent être légèrement décalées',
                sim.lastApproachMode==9 and contactGate and not timeActive and not protect)
            triggers[1],triggers[2]=0,0
            y=initial+2.1
            frame(2)
            check('un seul départ et impact à deux gâchettes',
                impacts==2 and occurrences('event=charged_leap_start')==starts+1)
            poseLeft,poseRight=0,0
            list={}
            player.PCOMantisLeapImpact=nil
            contactGate=false
            frame(20)
            local pointBefore=y
            local beforeFree=occurrences('event=charged_leap_start')
            sim.floorUnderDash=true
            triggers[1],triggers[2]=1,1
            frame()
            poseLeft,poseRight=.115,.125
            frame()
            check('no actor needed at the gesture frame',sim.lastApproachMode==9 and lungePhase==1
                and math.abs(lungeGoal.y-1.6)<.001 and contactGate and not protect and not timeActive)
            triggers[1],triggers[2]=0,0
            frame(4)
            check('unassisted movement ends once with no target impact',math.abs(y-pointBefore-1.6)<.001
                and has('event=charged_leap_free travel_m=1.60') and impacts==2 and lungePhase==0)
            sim.floorUnderDash=false
            poseLeft,poseRight=0,0; frame(20)
            triggers[1],triggers[2]=1,1; frame()
            poseLeft,poseRight=.11,.12; frame()
            check('no verified ground prevents free dash',lungePhase==0 and
                occurrences('event=charged_leap_start')==beforeFree+1 and has('event=charged_leap_refused reason=path'))
            triggers[1],triggers[2]=0,0;poseLeft,poseRight=0,0
            y=pointBefore
            fin.chargedLeapAvailable, fin.chargedLeap = false, false
            frame(20)
        end
        Game.GetTargetingSystem, GameObject.GetAttitudeTowards = targeting, attitude
        EAIAttitude, TargetSearchQuery, TargetingSet, TS_TargetPartInfo = nil, nil, nil, nil
        missContact = false
    end)()

    local function finisherUpvalue()
        for i = 1, 200 do
            local name, value = debug.getupvalue(events.onInit, i)
            if not name then return end
            if name == 'finisher' then return value end
        end
    end
    -- Combo libre, celui du jeu (essai casque du 10 décembre : le schéma des pictogrammes bridait le joueur).
    ;(function()
        stored.finisher_guided_combo = 0
        -- Fin ouverte après deux coups (réglage minimal du menu « Coups avant la fin ») pour éprouver les fins.
        stored.combo_hits = 2
        events.onInit()
        reset()
        local cutsBefore = #sim.cuts
        start()
        frame(8)
        check('without the diagnostic setting, the combo is free',
            protect and timeActive and has('event=finisher_combo_selected name=libre'))
        local function imposedGlyph()
            for part in pairs(shownParts()) do
                if part:match('^thrust') or part:match('^slash') or part:match('^scissors') or part:match('^spread')
                    or part:match('^rip') or part:match('^outward') or part:match('^up') or part == 'kill' or part == 'burst' or part == 'cross' then
                    return part
                end
            end
            return nil
        end
        check('the free combo draws no imposed gesture', not imposedGlyph() and widgets.PCOMantisFinisherCue.shown)
        check('the combo start logs the health before and during the hold, and the hits before the ending',
            has('hits_needed=2 hp_before=8 hp=60'))
        -- Essai casque du 10 décembre : la cible tombait à 20 % pendant le combo et se couchait.
        targetHealth = 20
        frame(20)
        check('a held target that loses health is brought back to the held health',
            math.abs(targetHealth-60) < 1e-6 and has('event=finisher_health_restored hp=20 to=60'))
        inward(rightTip)
        check('any blade may open the free combo: a right slash at the chest severs the enemy left arm at once',
            sim.cuts[cutsBefore+1] == 'LEFT_ARM' and has('side=right kind=slash verdict=accepted step=2'))
        inward(rightTip)
        check('the same blade slashing again counts as a hit without severing the arm twice',
            #sim.cuts == cutsBefore+1 and has('side=right kind=slash verdict=accepted step=3'))
        -- Essai casque du 10 décembre : des tailles à 10-19 cm au-dessus du buste décapitaient. Juste au-dessus du
        -- buste, la taille reste une entaille.
        -- Montée lente de la main (sans estoc), puis taille.
        for i = 1, 25 do rightTip.wz, rightTip.z = 1.05+.28*i/25, 1.05+.35*i/25; frame() end
        frame(6)
        inward(rightTip)
        check('a slash just above the chest, nearer the neck mark, is a plain cut and does not behead',
            not has('event=finisher_free_ending') and has('side=right kind=slash verdict=accepted step=4 zone=cou'))
        -- La main monte au cou, puis taille.
        for i = 1, 10 do rightTip.wz = 1.33+.12*i/10; frame() end
        frame(6)
        inward(rightTip)
        check('once the hits are in, a slash at the neck ends the combo with the decapitation, the head cut at the gesture',
            has('event=finisher_free_ending name=decapitation hits=3') and sim.cuts[cutsBefore+2] == 'HEAD'
            and has('event=finisher_sever part=HEAD ok=true at=gesture'))
        frame(25)
        check('the free decapitation kills the target once', has('event=finisher_complete') and not protect)
        rightTip.wz, rightTip.z = nil, 1.05

        reset()
        cutsBefore = #sim.cuts
        start()
        frame(8)
        sim.holes = 0
        leftTip.y, rightTip.y = leftTip.y+.12, rightTip.y+.12
        frame(2)
        check('even during the 110 ms impact flash the free combo shows only the ring',
            not imposedGlyph() and shownParts().ring)
        frame(8)
        check('both blades thrust together are two hits, both pinned', countLog('event=finisher_pinned') >= 2
            and has('side=left kind=thrust verdict=accepted') and has('side=right kind=thrust verdict=accepted'))
        check('un seul trou natif sur le torse pour les deux estocs du même combo',
            sim.holes == 1 and math.abs(sim.holeAt.z-1.05) < .001 and has('event=finisher_wound kind=thrust'))
        frame(1)
        -- Essai casque du 10 décembre : la fin libre affichait encore le pictogramme « écarter ».
        check('with both blades in and the ending open, no gesture is drawn: only the ring of the target',
            not imposedGlyph() and widgets.PCOMantisFinisherCue.shown and shownParts().ring)
        leftTip.x, rightTip.x = leftTip.x-.14, rightTip.x+.14
        frame()
        leftTip.x, rightTip.x = leftTip.x+.14, rightTip.x-.14
        leftTip.y, rightTip.y = leftTip.y-.12, rightTip.y-.12
        frame(2)
        check('spreading both pinned blades ends the free combo with both arms torn off at the gesture',
            has('event=finisher_free_ending name=clouage hits=2') and #sim.cuts == cutsBefore+2
            and has('event=finisher_sever part=LEFT_ARM ok=true at=gesture'))
        frame(25)
        menu = true
        frame()
        menu = false
        -- 18b : les lames Mantis se plantent aussi pendant les combos, chacune sur son rail.
        do
            local priorSlots, priorRail, priorState = target.GetSlotComponent, rawget(Game,'PCOMantisPenetrationRail'), rawget(Game,'PCOMantisPenetrationState')
            local priorImpale, impales = player.PCOMantisImpaleLiving, {}
            local rails, deep, live, bodyGap = {0,0}, {.10,.10}, {1,1}, .20
            player.PCOMantisImpaleLiving = function(_, npc, enable, kill) impales[#impales+1] = {enable=enable, kill=kill}; return true end
            target.IsAttached = function() return true end
            -- Le corps suit les lames : la pointe est `bodyGap` derrière la face avant.
            target.GetSlotComponent = function()
                return {GetSlotTransform=function(_, name)
                    local z = name=='Chest' and 1.15 or name=='Hips' and .90 or name=='Head' and 1.55
                    if not z then return false end
                    local pose = point(0, sim.bodyY or distance, z)
                    pose.Orientation, pose.Position = {i=0,j=0,k=0,r=1}, point(pose.x,pose.y,pose.z)
                    return true, pose
                end}
            end
            Game.PCOMantisPenetrationRail = function(_, s, anchor)
                if s >= 0 and anchor.w > -5 then rails[s+1] = rails[s+1]+1 end
                return true
            end
            Game.PCOMantisPenetrationState = function(s) return point(deep[s+1], 0, 0, live[s+1]) end
            local function launch(hits)
                stored.combo_hits = hits
                events.onInit()
                reset()
                rails, live, deep = {0,0}, {1,1}, {.10,.10}
                sim.bodyY = nil
                start()
                frame(8)
            end
            local function begins() return occurrences('event=finisher_katana_penetration_begin') end

            launch(2)
            local before, pins = begins(), occurrences('event=finisher_pinned')
            leftTip.y, rightTip.y = leftTip.y+.12, rightTip.y+.12
            frame(4)
            check('18b both Mantis blades plant on their own rail during a combo',
                begins() == before+2 and occurrences('event=finisher_pinned') == pins+2 and rails[1] > 1 and rails[2] > 1)
            deep = {.60,.60}
            frame(6)
            check('18b each blade reaches its deep milestone', has('event=finisher_katana_penetration_deep side=left')
                and has('event=finisher_katana_penetration_deep side=right'))
            local unpinned = occurrences('event=finisher_unpinned')
            for i = 1, 12 do leftTip.x, rightTip.x = leftTip.x-.012, rightTip.x+.012; frame() end
            check('18b moving the planted blades slowly neither tears them out nor ends the combo',
                protect and occurrences('event=finisher_unpinned') == unpinned)
            live[1] = 0
            frame(2)
            check('18b withdrawing one blade keeps the other planted',
                occurrences('event=finisher_unpinned') == unpinned+1 and rails[2] > rails[1])
            menu = true; frame(); menu = false

            -- Estoc arrêté au bord du corps : il compte toujours, sans rail.
            launch(6)
            sim.bodyY = distance+3
            before = begins()
            local accepted = occurrences('side=right kind=thrust verdict=accepted')
            rightTip.y = rightTip.y+.12
            frame(5)
            check('18b a thrust stopping at the edge of the body still counts',
                occurrences('side=right kind=thrust verdict=accepted') == accepted+1 and begins() == before)
            menu = true; frame(); menu = false

            -- Dernier estoc : la lame reste plantée, l'ennemi meurt au retrait.
            launch(2)
            inward(leftTip); inward(leftTip); inward(leftTip)
            local lodged, dead = occurrences('event=finisher_katana_lodged side=right ok=true'), kills
            rightTip.y = rightTip.y+.12
            frame(2)
            check('18b the last Mantis thrust stays in the enemy',
                occurrences('event=finisher_katana_lodged side=right ok=true') == lodged+1)
            frame(20)
            check('18b the enemy is held alive on the blade', kills == dead and not targetDead
                and impales[#impales] and impales[#impales].enable == true)
            local launches = occurrences('event=finisher_started')
            frame(20)
            start()
            check('18b pushing planted blades does not start another combo', occurrences('event=finisher_started') == launches)
            live[2] = 0
            frame(2)
            check('18b and dies when it leaves', impales[#impales].kill == true)
            protect = false

            -- 19a : la lame laissée dans le buste le penche, par le port, puis le rend à son animation.
            protect = false
            do
                local grips, push = {}, {x=0,y=0}
                local extra = {GetWorldPosition=function() return point(0, distance, 0) end,
                    GetWorldOrientation=function() return {i=0,j=0,k=0,r=1} end, IsMech=function() return false end,
                    IsCerberus=function() return false end, IsDrone=function() return false end, IsMassive=function() return false end}
                local kept = {}
                for name, f in pairs(extra) do kept[name] = rawget(target, name) or false; target[name] = f end
                Game.VRNpcGrip = function(npc, hand, part, at, turn)
                    assert(npc == target and turn.w == 1)
                    grips[#grips+1] = {hand=hand, part=part, x=at.x, y=at.y, w=at.w}
                    return 0
                end
                Game.PCOMantisPenetrationPull = function() return point(push.x, push.y, 0, 1) end
                launch(2)
                check('19a the body follows the blade when the port offers it', has('event=body_lean_ready available=true grip=true pull=true'))
                inward(leftTip); inward(leftTip); inward(leftTip)
                check('19a free combo hits bend nothing', #grips == 0)
                rightTip.y = rightTip.y+.12
                frame(10)
                check('19a a still lodged blade bends nothing', #grips == 0)
                push.x = .10
                frame(20)
                local first, last = grips[1], grips[#grips]
                check('19a pushing the hand aside bends the chest that way', first and first.part == 5 and first.w == 1
                    and last.x-first.x > .05 and last.x-first.x < .20 and math.abs(last.y-first.y) < .02)
                live[2] = 0
                frame(2)
                check('19a withdrawing lets go of the body', grips[#grips].w == 0 and has('event=body_lean_end part=chest reason=extracted'))
                live[2] = 1
                protect = false

                -- 19b : en combo aussi, avec le bassin ; la fin du combo garde la prise, chaque retrait la rend.
                local bodies = {}
                Game.PCOMantisBodyPose = function(npc, hips, left, right)
                    assert(npc == target and left.w == 0 and right.w == 0)
                    bodies[#bodies+1] = {x=hips.x, z=hips.z, w=hips.w}
                    return hips.w > .5 and point(#bodies, -hips.z, 0, 2) or point(0, 0, 0, 0)
                end
                push.x = 0
                launch(2)
                check('19b the hips are announced', has('event=body_lean_ready available=true grip=true pull=true hips=true'))
                local mark, drops = #grips, occurrences('reason=combo_withdraw')
                rightTip.y = rightTip.y+.12
                frame(4)
                check('19b a planted combo blade bends nothing by itself', #grips == mark)
                push.x = .30
                frame(40)
                local from, to = grips[mark+1], grips[#grips]
                check('19b pushing it during the combo bends the chest', protect and from and from.w == 1
                    and to.x-from.x > .08 and to.x-from.x < .36)
                check('19b and takes the hips along, less than the chest', #bodies > 0 and bodies[#bodies].x > .02
                    and bodies[#bodies].x < to.x-from.x)
                check('19b without tearing the blade out or ending the combo', occurrences('reason=combo_withdraw') == drops)
                live[2] = 0
                frame(2)
                check('19b withdrawing during the combo frees the body', grips[#grips].w == 0 and bodies[#bodies].w == 0
                    and occurrences('reason=combo_withdraw') > drops)
                menu = true; frame(); menu = false
                live[2], push.x = 1, 0
                protect = false

                -- Dernier estoc : le corps penché reste penché quand la lame passe au suivi ordinaire.
                launch(2)
                inward(leftTip); inward(leftTip); inward(leftTip)
                rightTip.y = rightTip.y+.12
                frame(3)
                push.x = .12
                frame(30)
                mark = #grips
                check('19b the last blade bends the enemy it stays in', grips[mark].w == 1)
                local freed = 0
                frame(20)
                for i = mark+1, #grips do if grips[i].w < .5 then freed = freed+1 end end
                check('19b nothing lets go while it stays', freed == 0)
                live[2] = 0
                frame(2)
                check('19b until it leaves', grips[#grips].w == 0 and bodies[#bodies].w == 0)
                live[2], push.x = 1, 0
                protect = false

                -- Quitter un combo lame plantée : rien ne reste tenu.
                launch(2)
                rightTip.y = rightTip.y+.12
                frame(4)
                push.x = .30
                frame(20)
                check('19b the body is held again', grips[#grips].w == 1)
                menu = true; frame(2); menu = false
                check('19b leaving a combo frees the body', grips[#grips].w == 0 and bodies[#bodies].w == 0)
                push.x = 0
                check('19b the body follow-up never failed', not has('event=body_lean_error'))

                -- 19c : poussé loin, l'ennemi marche ; tenu par deux lames, il quitte le sol ; puis tout est rendu.
                do
                    local shown, moves, unheld = nil, {}, 0
                    Game.PCOMantisBodyPose = function(npc, hips, left, right)
                        assert(npc == target)
                        shown = {w=hips.w, hips=point(hips.x,hips.y,hips.z), left=point(left.x,left.y,left.z), right=point(right.x,right.y,right.z)}
                        return hips.w > .5 and point(1, 0, 0, 2) or point(0, 0, 0, 0)
                    end
                    player.PCOMantisMoveImpaledLiving = function(_, npc, to, yaw)
                        assert(npc == target and yaw == 0 and to.w == 1)
                        moves[#moves+1] = to
                        return true
                    end
                    local yawOf, clear = rawget(target,'GetWorldYaw'), rawget(target,'PCOMantisClearImpaleHold')
                    target.GetWorldYaw = function() return 0 end
                    target.PCOMantisClearImpaleHold = function() unheld = unheld+1 end
                    push.x, push.z = 0, 0
                    Game.PCOMantisPenetrationPull = function() return point(push.x, push.y, push.z, 1) end
                    launch(2)
                    inward(leftTip); inward(leftTip); inward(leftTip)
                    rightTip.y = rightTip.y+.12
                    frame(10)
                    check('19c a planted enemy stands still', shown == nil or shown.left.x == 0 and shown.right.x == 0)
                    -- Un sol plat sous les pieds, aucun mur.
                    local spatial = Game.GetSpatialQueriesSystem
                    Game.GetSpatialQueriesSystem = function()
                        local q = spatial()
                        return setmetatable({SyncRaycastByCollisionGroup = function(_, a, b, ...)
                            if a.x == b.x and a.y == b.y and a.z > 0 and b.z < 0 then
                                return true, {position=point(a.x, a.y, 0), normal=point(0, 0, 1)}
                            end
                            return q.SyncRaycastByCollisionGroup(q, a, b, ...)
                        end}, {__index=q})
                    end
                    push.x = .45
                    frame(120)
                    Game.GetSpatialQueriesSystem = spatial
                    check('19c a long push makes the enemy step aside', shown.left.x > .10 and shown.right.x > .10
                        and shown.hips.x > shown.left.x)
                    check('19c the game is asked to bring its enemy along', #moves > 3 and unheld == 1
                        and math.abs(moves[#moves].x) <= .0201 and impales[#impales].enable == true)
                    live[2] = 0
                    frame(2)
                    live[2], push.x = 1, 0
                    menu = true; frame(2); menu = false
                    protect = false
                    target.GetWorldYaw, target.PCOMantisClearImpaleHold = yawOf, clear
                    player.PCOMantisMoveImpaledLiving = nil
                    check('19c no error', not has('event=body_lean_error'))
                end
                Game.PCOMantisBodyPose = nil
                protect = false

                Game.VRNpcGrip, Game.PCOMantisPenetrationPull = nil, nil
                launch(2)
                check('19a without the port function nothing changes', has('event=body_lean_ready available=false'))
                for name, f in pairs(kept) do target[name] = f or nil end
                menu = true; frame(); menu = false
                protect = false
            end

            -- Robot : étincelles, ni plaie, ni trou, ni sang.
            local metal, holes = occurrences('result=metal'), sim.holes
            target.PCOMantisBodyHardness = function() return 2 end
            local owner = finisherUpvalue()
            owner.metal, owner.metalCount = nil, nil
            local gained, addBlood = 0, owner.blood and owner.blood.addBlood
            if addBlood then owner.blood.addBlood = function(...) gained = gained+1; return addBlood(...) end end
            launch(6)
            rightTip.y = rightTip.y+.12
            frame(4)
            inward(leftTip)
            check('18b a robot gets no flesh wound, hole or blood', occurrences('result=metal') >= metal+2 and sim.holes == holes
                and gained == 0 and owner.bleeds(target) == false)
            if addBlood then owner.blood.addBlood = nil end
            target.PCOMantisBodyHardness = nil
            owner.metal, owner.metalCount = nil, nil
            check('18b a human bleeds again', owner.bleeds(target) == true)
            do
                local previous, marks, before = owner.wounds.mark, 0, sim.holes
                owner.wounds.mark = function() marks=marks+1; return true end
                for _,face in ipairs({'entry','exit'}) do
                    owner.penWound(target,'test25','Chest',point(0,1,1),point(0,1,0),face)
                end
                owner.wounds.mark = previous
                check('25 ordinary stabs mark both faces without opening the torso', marks==2 and sim.holes==before)
            end
            menu = true; frame(); menu = false
            target.GetSlotComponent, target.IsAttached, sim.bodyY = priorSlots, nil, nil
            player.PCOMantisImpaleLiving = priorImpale
            Game.PCOMantisPenetrationRail, Game.PCOMantisPenetrationState = priorRail, priorState
            stored.combo_hits = 2
            events.onInit()
        end
        -- Avec la même main, tailler bas de chaque côté après une coupe du bras.
        reset()
        start()
        frame(8)
        cutsBefore = #sim.cuts
        inward(rightTip)
        for j = 1, 26 do rightTip.z = 1.05-.65*j/26; frame() end
        frame(8)
        inward(rightTip)
        inward(rightTip)
        check('une taille basse coupe la jambe gauche une fois même après le bras gauche',
            #sim.cuts == cutsBefore+2 and sim.cuts[cutsBefore+1] == 'LEFT_ARM'
            and sim.cuts[cutsBefore+2] == 'LEFT_LEG' and has('zone=jambe'))
        local oldX, priorKills = rightTip.x, kills
        for j = 1, 40 do rightTip.x = oldX-.32*j/40; frame() end
        frame(8)
        inward(rightTip)
        check('la jambe droite est choisie par le point de contact et non par la manette',
            #sim.cuts == cutsBefore+3 and sim.cuts[cutsBefore+3] == 'RIGHT_LEG')
        frame(15)
        check('le quatrième contact conclut le combo réglé sur deux sans couper la tête',
            has('event=finisher_free_ending name=impact hits=4') and not protect and kills == priorKills+1)
        menu = true
        frame()
        menu = false
        rightTip.x, rightTip.z = oldX, 1.05
        -- Rejouer le même geste avec le suivi brut du casque et le repère du PNJ.
        do
            local priorSlots=target.GetSlotComponent
            target.GetSlotComponent=function()
                return {GetSlotTransform=function(_, name)
                    local p=point(0,distance,name=='Head' and 1.55 or 1.15)
                    p.Orientation={i=0,j=0,k=0,r=1}
                    p.Position=point(p.x,p.y,p.z)
                    return true,p
                end}
            end
            local legacy,eventsBefore=SetVRHapticPulse,Game.VRHapticEvent
            Game.PCOMantisDragPeak=function(which) return which==1 and .071 or -1 end
            Game.VRPalmWorldPos=function(which)
                if which==1 and rightRaw then return point(rightRaw.x,rightRaw.y-.050,rightRaw.z) end
            end
            local eventHits,passageHits,releaseHits=0,0,0
            Game.PCOMantisHapticStats=function() return {x=0,y=eventHits+passageHits+releaseHits,z=0,w=0} end
            for pass, switch in ipairs({1,0,1}) do
                if pass==3 then
                    SetVRHapticPulse=function() error('port rejects raw pulses') end
                    Game.VRHapticEvent=function(kind,mask)
                        assert(mask==1 or mask==2)
                        if kind==11 and mask==2 then eventHits=eventHits+1 end
                        if kind==14 and mask==2 then passageHits=passageHits+1 end
                        if kind==10 and mask==2 then releaseHits=releaseHits+1 end
                    end
                end
                stored.combo_resistance=switch
                events.onInit()
                reset()
                start()
                frame(8)
                local pulseBefore=#sim.haptics
                local before=occurrences('event=finisher_resistance side=right')
                local priorUnpin=occurrences('event=finisher_unpinned side=right')
                rightRaw=point(.1,y+.25,1.05)
                rightTip.y=rightTip.y+.12
                frame(3)
                local anchor=sim.bladeHolds[#sim.bladeHolds]
                check('combo sans redirection ni arrêt '..switch,anchor.mode==(switch==1 and 4 or 0) and anchor.point.w==0 and rate==.3
                    and occurrences('event=finisher_resistance side=right')==before+switch)
                if switch==1 then
                    check('le maintien signale la réponse native',has('event=finisher_pinned side=right native=true'))
                end
                rightRaw=point(.1,y+.35,1.05)
                frame(2)
                if pass==3 then
                    check('le port reçoit le retour de la bonne main après échec des impulsions directes',
                        eventHits>=1 and passageHits==1 and has('event=finisher_passage side=right native=true pulse_call=true'))
                elseif switch==1 then
                    local entry,pulsesAtDepth=0,0
                    for j=pulseBefore+1,#sim.haptics do
                        local h=sim.haptics[j]
                        if h.hand==1 and h.ms==26 and h.amplitude==.68 and pulsesAtDepth==0 then entry=entry+1 end
                        if sim.haptics[j].hand==1 and sim.haptics[j].ms==75 and sim.haptics[j].amplitude>=.90 then pulsesAtDepth=pulsesAtDepth+1 end
                    end
                    check('entrée brève avant la traversée',entry==1)
                    check('seconde impulsion une fois en profondeur', pulsesAtDepth==1)
                end
                -- Laisser finir le profil 14 avant le retour de retrait.
                frame(2)
                rightRaw=point(.1,y+.09,1.05)
                frame(2)
                if pass==3 then check('profil de retrait distinct sur la bonne main',releaseHits==1) end
                check('retrait sans immobilisation résiduelle '..switch,occurrences('event=finisher_unpinned side=right')==priorUnpin+1
                    and sim.bladeHolds[#sim.bladeHolds].mode==0)
                rightRaw=nil
                menu=true; frame(); menu=false
            end
            check('résolution du poignet mesurée séparément du décalage natif',
                has('palm_peak_cm=5.0 ik_peak_cm=7.1'))
            check('la télémétrie lit les compteurs du port après une entrée',has('event=controller_feedback side=right segments='))
            Game.PCOMantisHapticStats=nil
            Game.PCOMantisDragPeak,Game.VRPalmWorldPos=nil,nil
            SetVRHapticPulse,Game.VRHapticEvent=legacy,eventsBefore
            target.GetSlotComponent=priorSlots
            stored.combo_resistance=nil
        end
        -- Par défaut, six coups avant la fin : une taille au cou au troisième coup n'achève pas.
        local endings = countLog('event=finisher_free_ending')
        stored.combo_hits = nil
        events.onInit()
        reset()
        start()
        frame(8)
        inward(rightTip)
        inward(rightTip)
        rightTip.wz, rightTip.z = 1.45, 1.40
        frame(6)
        inward(rightTip)
        check('by default the free combo needs six hits: a neck slash on the third gesture is a hit, not the ending',
            has('hits_needed=6') and countLog('event=finisher_free_ending') == endings and protect
            and has('side=right kind=slash verdict=accepted step=4 zone=cou'))
        rightTip.wz, rightTip.z = nil, 1.05
        local beforeFall, beforeRewards = kills, rewards
        sim.ragdolled, targetHealth = true, 18
        frame(20)
        check('an early fall in free combat releases the target without execution or rewards',
            has('event=finisher_cancel reason=fallen') and not protect and not timeActive
            and kills == beforeFall and rewards == beforeRewards)
        sim.ragdolled = false
        menu = true
        frame()
        menu = false
        stored.finisher_guided_combo = 1
        events.onInit()
    end)()

    -- Un katana équipé n'est ni un implant ni un couple de lames.
    ;(function()
        local getWeapon,oldPalm,oldSync=player.GetActiveWeapon,rawget(Game,'VRPalmWorldPos'),Game.PCOMantisPhysXSync
        local oldActive,oldImplant,wasHits=active,installed,stored.combo_hits
        local oldLeft=player.pcoTestWeaponLeft
        local oldPhys=stored.mantis_physx_blades
        local lastMode,armed,count,clean,gate=0,0,0,0,false
        local id=200
        local spare,paired=false,false
        local prevTwo=rawget(Game,'VRMeleeTwoHandedActive')
        Game.VRMeleeTwoHandedActive=function() return paired end
        local katana={
            GetEntityID=function() return {hash=id} end,
            GetItemID=function() return 'katana' end,
            GetWorldPosition=function()
                local p=Game.VRPalmWorldPos(player.pcoTestWeaponLeft and 0 or 1)
                return point(p.x,p.y+.10,p.z)
            end,
            GetWorldOrientation=function() return {i=-math.sqrt(.5),j=0,k=0,r=math.sqrt(.5)} end,
            FindComponentByName=function() end,
        }
        gamedataItemType.Wea_Katana='katana'
        player.GetActiveWeapon=function() if active=='katana' then return katana end return getWeapon() end
        Game.VRPalmWorldPos=function(side)
            local tip=side==0 and leftTip or rightTip
            return point(tip.x,y+(side==0 and poseLeft or poseRight)+tip.y-.85,tip.z)
        end
        Game.PCOMantisPhysXSync=function(l,r,pos,mode) lastMode=mode; return oldSync(l,r,pos) end
        Game.PCOMantisPhysXKatanaRig=function(side,wrist,anchor,q,len)
            assert(side==(player.pcoTestWeaponLeft and 0 or 1) and len>.85 and len<.86)
            armed=armed+1
            return true
        end
        Game.PCOMantisPhysXKatanaPose=function() return {} end
        player.PCOKatanaContactGate=function(_,w,seconds)
            assert(w==katana)
            gate=seconds>0
            return true
        end
        player.PCOMantisSetBladeBlood=function(_,w,value)
            assert(w==katana and value>0)
            count=count+1
            return true
        end
        player.PCOMantisCleanBladeBlood=function(_,w) assert(w==katana); clean=clean+1; return true end
        local nativeSweep=Game.VRBladeSweptContact
        Game.VRBladeSweptContact=function(part,base,tip)
            if part=='enemy_geometry' then
                if not gate or base.x<-.08 then spare=true end
                return point(.5,.8,0,1)
            end
            return nativeSweep(part)
        end
        stored.mantis_physx_blades,stored.combo_hits=1,2
        installed,active,player.pcoTestWeaponLeft=nil,'katana',false
        events.onInit()
        reset()
        check('katana equipped without ArmsCW uses only the dominant PhysX actor',
            armed>0 and lastMode==3 and not sim.physxSync.left and sim.physxSync.right
            and has('event=katana_begin side=2') and not has('event=katana_error'))
        local launches=countLog('event=finisher_double_thrust')
        distance=y+2.25
        for n=1,3 do poseRight=poseRight+.1; frame() end
        check('the sword hand alone cannot start a combo',not gate and countLog('event=finisher_double_thrust')==launches)
        -- Les paumes animées restent immobiles (butée), seuls les contrôleurs avancent.
        poseLeft,poseRight=0,0
        leftRaw,rightRaw=point(-.18,y+.15,1.08),point(.18,y+.15,1.08)
        frame(4)
        for step=1,3 do
            leftRaw,rightRaw=point(-.18,y+.15+.06*step,1.08),point(.18,y+.15+.06*step,1.08)
            frame()
        end
        leftRaw,rightRaw=nil,nil
        frame(8)
        check('two real wrists start a single sword combo without a Mantis contact frame',
            gate and protect and timeActive and countLog('event=finisher_double_thrust')==launches+1)
        check('sword combo stops at 90 cm rather than the Mantis distance',
            math.abs(distance-y-.90)<.06 and has('goal_m=0.90'))
        local before=kills
        -- Une taille de revers et trois tailles classiques.
        rightTip.x=rightTip.x+.12; frame()
        rightTip.x=rightTip.x-.12; frame(19)
        for n=1,3 do inward(rightTip) end
        frame(16)
        check('one real blade completes the finite combo and stains only its own weapon',
            count>0 and not spare and kills==before+1 and not protect and not has('event=katana_error'))
        frame(35)
        local flicks=countLog('event=blade_blood_chiburi side=2')
        local cleanBefore=clean
        rightTip.x=rightTip.x+.24; frame()
        rightTip.x=rightTip.x+.16; frame()
        frame(2)
        check('chiburi cleans the native katana effect after combat',
            cleanBefore>=1 and clean==cleanBefore+1 and countLog('event=blade_blood_chiburi side=2')==flicks+1)
        -- Errata (Items.Preset_Katana_E3) : classé thermal même si GetDominatingDamageType renvoie Physical.
        do
            local oldTdb = TDBID
            local oldGetId = katana.GetItemID
            TDBID = {ToStringDEBUG = function(x) return tostring(x) end}
            katana.GetItemID = function() return {id = 'Items.Preset_Katana_E3'} end
            local oldIsType = WeaponObject.IsOfType
            WeaponObject.IsOfType = function(it, kind)
                if type(it) == 'table' and it.id == 'Items.Preset_Katana_E3' then return kind == gamedataItemType.Wea_Katana end
                return oldIsType(it, kind)
            end
            id = id + 1
            frame(2)
            check('Errata (Preset_Katana_E3) is classified as thermal and excluded from friction heat',
                has('event=katana_begin side=2 element=thermal'))
            WeaponObject.IsOfType = oldIsType
            katana.GetItemID = oldGetId
            TDBID = oldTdb
        end
        local countBeforeSwap=count
        id=id+1
        frame(2)
        check('another katana instance clears contacts without transferring blood',not gate and count==countBeforeSwap)
        -- 15c : persistance sang + chaleur au rangement / redégainage (même ItemID, nouvel EntityID), isolation par arme, et combo katana proportionné (hits_needed=3 pour comboHits=6).
        do
            local savedItemId, savedIsOfType = katana.GetItemID, WeaponObject.IsOfType
            local itemHash = 10101
            katana.GetItemID = function() return {id = {hash = itemHash}} end
            WeaponObject.IsOfType = function(item, kind)
                if type(item) == 'table' and item.id and item.id.hash and kind == gamedataItemType.Wea_Katana then return true end
                return savedIsOfType(item, kind)
            end
            id = id + 1
            frame(2)
            -- Simuler un coup ordinaire avant rengainage.
            local prevCount = count
            local beforePersist = countLog('event=katana_state_restored')
            local subj = sim.enemy(988, 1, 0, {touch = true})
            local dummy2 = subj.api
            dummy2.GetWorldPosition = function() return point(0, y + (subj.touch and 1 or 3), 0) end
            local oldTS, oldAtt = Game.GetTargetingSystem, GameObject.GetAttitudeTowards
            local oldAttEnum, oldTSQ, oldTSet, oldTPart = EAIAttitude, TargetSearchQuery, TargetingSet, TS_TargetPartInfo
            EAIAttitude = {AIA_Hostile = 'hostile', AIA_Friendly = 'friendly'}
            TargetSearchQuery, TargetingSet = {new = function() return {} end}, {Complete = 'complete', Frustum = 'frustum'}
            TS_TargetPartInfo = {GetComponent = function(part) return part end}
            Game.GetTargetingSystem = function()
                return {GetLookAtObject = function() return dummy2 end, GetTargetParts = function()
                    return true, {{GetEntity = function() return dummy2 end}}
                end}
            end
            GameObject.GetAttitudeTowards = function() return 'hostile' end
            rightRaw = Game.VRPalmWorldPos(1); frame(10)
            rightTip.x = rightTip.x - .13; rightRaw = Game.VRPalmWorldPos(1); frame()
            subj.touch = false
            rightTip.x = rightTip.x + .13
            rightRaw = nil
            Game.GetTargetingSystem, GameObject.GetAttitudeTowards = oldTS, oldAtt
            EAIAttitude, TargetSearchQuery, TargetingSet, TS_TargetPartInfo = oldAttEnum, oldTSQ, oldTSet, oldTPart
            check('15c katana stained before holster', count > prevCount)
            -- Rengainer le katana (arme = couteau), laisser passer quelques trames puis redégainer avec un nouvel EntityID.
            active = 'knife'
            frame(5)
            local stainsAfterHolster = count
            active = 'katana'
            id = id + 1
            frame(3)
            check('15c redrawing same katana restores blood across holster',
                countLog('event=katana_state_restored') == beforePersist + 1 and count > stainsAfterHolster)
            -- Changer pour un autre katana (Satori) : ne transfère pas le sang du katana standard.
            local restoredBeforeOther = countLog('event=katana_state_restored')
            active = 'knife'; frame(3)
            itemHash = 20202
            active = 'katana'; id = id + 1; frame(3)
            check('15c different katana ItemID starts clean without inheriting blood',
                countLog('event=katana_state_restored') == restoredBeforeOther)
            -- Combo libre au katana avec combo_hits=6 par défaut : hits_needed=3 (et non 6).
            itemHash = 30303
            active = 'knife'; frame(2)
            -- 16d : estoc au katana pendant un combo libre -> rail 1-DOF stick-slip natif en mode relatif.
            local savedRail, savedState = rawget(Game, 'PCOMantisPenetrationRail'), rawget(Game, 'PCOMantisPenetrationState')
            local railCalls, railRelative, stateDepth, stateActive = 0, false, 0.08, 1
            Game.PCOMantisPenetrationRail = function(_, s, anchor, axisHard, params)
                if s == 1 then
                    sim.railInit, sim.railMax = sim.railInit or anchor.w, params.x
                    railCalls = railCalls + 1
                    if params and params.z and params.z >= 0.5 then railRelative = true end
                    return true
                end
                return false
            end
            Game.PCOMantisPenetrationState = function(s)
                if s == 1 then return point(stateDepth, 0.12, 0.01, stateActive) end
                return point(0, 0, 0, 0)
            end
            stored.combo_hits = 6
            events.onInit()
            reset()
            active = 'katana'; id = id + 1; frame(3)
            distance = y + 2.25
            poseLeft, poseRight = 0, 0
            leftRaw, rightRaw = point(-.18, y + .15, 1.08), point(.18, y + .15, 1.08)
            frame(4)
            for step = 1, 3 do
                leftRaw, rightRaw = point(-.18, y + .15 + .06 * step, 1.08), point(.18, y + .15 + .06 * step, 1.08)
                frame()
            end
            leftRaw, rightRaw = nil, nil
            frame(8)
            check('15c katana free combo scales to 3 hits at default setting (6)',
                has('hits_needed=3') and protect)
            -- Estoc droit dans le buste pendant le combo : déclenche le rail 1-DOF natif.
            local penBegins = countLog('event=finisher_katana_penetration_begin')
            local penDeeps = countLog('event=finisher_katana_penetration_deep')
            local penEnds = countLog('event=finisher_katana_penetration_end')
            poseRight = 0
            rightTip.y = 1.0
            frame(3)
            poseRight = poseRight + 0.10; frame()
            check('16d katana thrust during combo activates relative 1-DOF penetration rail',
                countLog('event=finisher_katana_penetration_begin') == penBegins + 1
                and railCalls > 0 and railRelative)
            check('17a combo thrust starts at its real depth and can reach the guard',
                sim.railInit > .15 and sim.railMax > .75 and not has('inset_cm=6.0'))
            stateDepth = 0.60
            frame(14)
            check('16d katana combo penetration triggers deep milestone after 0.20s',
                countLog('event=finisher_katana_penetration_deep') == penDeeps + 1)
            stateActive = 0
            frame(2)
            check('16d katana combo penetration exits cleanly when native rail releases',
                countLog('event=finisher_katana_penetration_end') == penEnds + 1)
            Game.PCOMantisPenetrationRail, Game.PCOMantisPenetrationState = savedRail, savedState
            poseRight = 0
            -- Terminer proprement ce combo de test (taille rapide jusqu'à fin).
            local beforeKill = kills
            for _ = 1, 5 do inward(rightTip) end
            frame(18)
            check('15c katana free combo finishes cleanly within 5 slashes', kills == beforeKill + 1 and not protect)
            local heldX, heldY = 0, 0
            local function finisherOf()
                for i = 1, 200 do
                    local name, value = debug.getupvalue(events.onInit, i)
                    if not name then return end
                    if name == 'finisher' then return value end
                end
            end
            -- 17a : dernier coup en estoc. La lame reste dans l'ennemi, qui meurt seulement au retrait.
            do
                Game.PCOMantisPenetrationRail = function(_, s) return s == 1 end
                stateDepth, stateActive = .40, 1
                Game.PCOMantisPenetrationState = function(s) return s == 1 and point(stateDepth, 0, 0, stateActive) or point(0,0,0,0) end
                local savedImpale, impales = player.PCOMantisImpaleLiving, {}
                target.IsAttached = function() return true end
                player.PCOMantisImpaleLiving = function(_, npc, enable, kill) impales[#impales+1] = {npc=npc, enable=enable, kill=kill}; return true end
                events.onInit()
                reset()
                active = 'katana'; id = id + 1; frame(3)
                distance = y + 2.25
                poseLeft, poseRight = 0, 0
                leftRaw, rightRaw = point(-.18, y + .15, 1.08), point(.18, y + .15, 1.08)
                frame(4)
                for step = 1, 3 do
                    leftRaw, rightRaw = point(-.18, y + .15 + .06 * step, 1.08), point(.18, y + .15 + .06 * step, 1.08)
                    frame()
                end
                leftRaw, rightRaw = nil, nil
                frame(8)
                local lodged, killed = countLog('event=finisher_katana_lodged side=right ok=true'), kills
                local rekills = countLog('event=finisher_rekill')
                for _ = 1, 4 do inward(rightTip); frame(6) end
                check('17a combo is still running after four slashes', protect and kills == killed)
                poseRight = 0
                rightTip.y = 1.0
                frame(3)
                poseRight = poseRight + 0.10; frame()
                check('17a final katana thrust stays lodged in the enemy',
                    countLog('event=finisher_katana_lodged side=right ok=true') == lodged + 1)
                frame(60)
                check('17a the impaled enemy is alive and held until the blade leaves', kills == killed and not targetDead
                    and countLog('event=finisher_rekill') == rekills and impales[#impales].enable == true
                    and has('event=finisher_complete'))
                stateActive = 0
                frame(2)
                check('17a withdrawing the blade kills the enemy', impales[#impales].kill == true
                    and has('event=katana_lodged_kill'))
                -- 17a : cadavre saisi par la main gauche, tenu à hauteur du buste. Le jeu ne le liste plus et sa
                -- position reste à 6 m, là où il est tombé : la lame doit quand même s'y planter.
                poseRight = 0
                frame(30)
                stateActive = 1
                local heldBody = sim.enemy(995, 6, 0, {dead=true, rag=true})
                heldBody.api.IsAttached = function() return true end
                heldBody.api.GetSlotComponent = function()
                    return {GetSlotTransform=function(_, name)
                        local z = name == 'Chest' and 1.25 or name == 'Hips' and .90 or name == 'Head' and 1.60
                        if not z then return false end
                        return true, point(heldX, heldY, z)
                    end}
                end
                local priorBoards, priorFind = Game.GetBlackboardSystem, rawget(Game, 'FindEntityByID')
                finisherOf().psm = {IsOnGround='ground', Carrying='carry'}
                local carry = true
                Game.GetBlackboardSystem = function()
                    local base = priorBoards()
                    base.GetLocalInstanced = function() return {GetBool=function(_, key)
                        if key == 'carry' then return carry end
                        return grounded
                    end} end
                    return base
                end
                Game.FindEntityByID = function(id) return id.hash == 995 and heldBody.api or nil end
                local priorTargeting = Game.GetTargetingSystem
                local priorSearch = {EAIAttitude, TargetSearchQuery, TargetingSet, TS_TargetPartInfo}
                EAIAttitude={AIA_Hostile='hostile',AIA_Friendly='friendly'}
                TargetSearchQuery,TargetingSet={new=function() return {} end},{Complete='complete',Frustum='frustum'}
                TS_TargetPartInfo={GetComponent=function(part) return part end}
                Game.GetTargetingSystem=function()
                    return {GetLookAtObject=function() return nil end,GetTargetParts=function() return true,{} end}
                end
                local tip = finisherOf().katana.blades[2].tip
                heldX, heldY = tip.x, tip.y+.30
                sim.floorActor = heldBody.api
                frame(3)
                check('17a a held body is recognised on the blade', has('event=katana_body_held held=true'))
                sim.floorActor = nil
                frame(3)
                local pens = countLog('event=katana_penetration_begin side=2 zone=Chest dead=true')
                for _ = 1, 4 do poseRight = poseRight+.07; frame() end
                check('17a the katana impales a held body that the game no longer lists',
                    countLog('event=katana_penetration_begin side=2 zone=Chest dead=true') == pens+1
                    and not has('event=katana_penetration_error'))
                local ends = countLog('event=katana_penetration_end')
                stamp = stamp+100
                frame(2)
                check('25 a stutter of the game does not pull a planted blade out',
                    countLog('event=katana_penetration_end') == ends)
                stamp = stamp+700
                frame()
                check('25 a real interruption still does', countLog('event=katana_penetration_end') == ends+1)
                heldX = heldX+1.2
                frame()
                heldX = heldX-1.2
                carry = false
                stateActive = 0
                frame(3)
                Game.GetBlackboardSystem, Game.FindEntityByID = priorBoards, priorFind
                Game.GetTargetingSystem = priorTargeting
                EAIAttitude, TargetSearchQuery, TargetingSet, TS_TargetPartInfo = unpack(priorSearch, 1, 4)
                player.PCOMantisImpaleLiving = savedImpale
                target.IsAttached = nil
                Game.PCOMantisPenetrationRail, Game.PCOMantisPenetrationState = savedRail, savedState
                poseRight = 0
            end
            katana.GetItemID, WeaponObject.IsOfType = savedItemId, savedIsOfType
            stored.combo_hits = 2
            events.onInit()
            reset()
            active = 'katana'; id = id + 1; frame(3)
            -- 20 : grip relâché, le vrai katana tombe, se reprend au sol, reste dans un corps, ou rentre à l'étui.
            do
                local function finisherOf()
                    for i = 1, 200 do
                        local name, value = debug.getupvalue(events.onInit, i)
                        if not name then return end
                        if name == 'finisher' then return value end
                    end
                end
                local handPose, handTurn, find = katana.GetWorldPosition, katana.GetWorldOrientation, katana.FindComponentByName
                player.GetWorldForward = player.GetWorldForward or function() return point(0,1,0) end
                local findPlayer, spatial, gripBefore = rawget(player,'FindComponentByName'), Game.GetSpatialQueriesSystem, grip
                local queue = Game.GetScriptableSystemsContainer
                local rail, state = rawget(Game,'PCOMantisPenetrationRail'), rawget(Game,'PCOMantisPenetrationState')
                local tipX, tipY, tipZ, yBefore, impaleBefore = rightTip.x, rightTip.y, rightTip.z, y, player.PCOMantisImpaleLiving
                local away, world, child, unequips = false, nil, nil, 0
                local quaternion, orient = Quaternion, WorldTransform.SetOrientation
                Quaternion = {new=function(i, j, k, r) return {i=i, j=j, k=k, r=r} end}
                WorldTransform.SetOrientation = function(tr, q) tr.orientation = q end
                local seat = {p=point(0,0,0), q={i=0,j=0,k=0,r=1}}
                local rootPart = {
                    GetLocalPosition=function() return seat.p end, GetLocalOrientation=function() return seat.q end,
                    SetLocalTransform=function(_, p, q) seat.p, seat.q = p, q; if away then world = {p=p, q=q} end end,
                }
                katana.GetWorldPosition = function()
                    if away then return world.p end
                    if child then return point(child.x, child.y, child.z) end
                    local h = handPose()
                    return point(h.x+seat.p.x, h.y+seat.p.y, h.z+seat.p.z)
                end
                katana.GetWorldOrientation = function() return away and world.q or handTurn() end
                katana.FindComponentByName = function(_, name) return name == 'entPlaceholderComponent' and rootPart or nil end
                player.FindComponentByName = function(_, name) return name == 'ItemAttachmentSlots' and 'hand_slots' or findPlayer and findPlayer(_, name) or nil end
                Game.VREntityComponents = function() return {} end
                Game.VRDetachFromSlot = function(w)
                    assert(w == katana)
                    world = {p=katana.GetWorldPosition(), q=katana.GetWorldOrientation()}
                    away, child = true, nil
                    return true
                end
                Game.VRAttachToSlot = function(w, slots, name)
                    assert(w == katana and away)
                    if slots == 'hand_slots' then
                        assert(name == 'WeaponRight')
                        local h = handPose()
                        away, seat.p = false, point(world.p.x-h.x, world.p.y-h.y, world.p.z-h.z)
                        return true
                    end
                    child, away = world.p, false
                    seat.p = point(0,0,0)
                    return true
                end
                Game.VREntitySetWorldTransform = function(w, tr)
                    assert(w == katana and away)
                    world = {p=tr.position, q=tr.orientation or world.q}
                    return true
                end
                local wallAt
                Game.GetSpatialQueriesSystem = function()
                    return {SyncRaycastByCollisionGroup=function(_, from, to)
                        if wallAt and from.y < wallAt and to.y >= wallAt then
                            local t = (wallAt-from.y)/(to.y-from.y)
                            return true, {position=point(from.x+(to.x-from.x)*t, wallAt, from.z+(to.z-from.z)*t), normal=point(0,-1,0)}
                        end
                        if from.z > 0 and to.z <= 0 then
                            local t = from.z/(from.z-to.z)
                            return true, {position=point(from.x+(to.x-from.x)*t, from.y+(to.y-from.y)*t, 0), normal=point(0,0,1)}
                        end
                        return false
                    end}
                end
                Game.GetScriptableSystemsContainer = function()
                    local real = queue()
                    return {Get=function(_, name)
                        local system = real:Get(name)
                        return name ~= 'EquipmentSystem' and system or setmetatable({QueueRequest=function(_, request)
                            assert(request.requestType == EquipmentManipulationAction.UnequipWeapon)
                            unequips = unequips+1
                        end}, {__index=system})
                    end}
                end
                Game.PCOMantisPenetrationRail = function(_, s) return s == 1 end
                Game.PCOMantisPenetrationState = function(s) return s == 1 and point(.40,0,0,1) or point(0,0,0,0) end
                grip = false
                -- 26 : main vide, main réservée, copie d'étui du port.
                local empties, busy, hand26, kept, drawn26 = 0, {}, {}, {}, {}
                Game.PCOMantisHandEmpty = function(seconds) assert(seconds == .25); empties = empties+1; return true end
                -- Main occupée : le port la voit 50 m plus haut, le mod lit la vraie.
                local rest26={sets=0}
                Game.PCOMantisRestGrip=function(side)
                    local rows={}
                    for i=1,19 do rows[i]=point(0,0,0,1) end
                    return rows
                end
                Game.VRReloadFingerSet=function(side,bone,x,y,z,w)
                    assert(side==1 and bone:match('^Right') and w==1)
                    rest26.sets=rest26.sets+1
                    return 1
                end
                Game.VRReloadFingerClear=function() rest26.sets=0 end
                Game.VRReloadFingerApply=function(_,v) rest26.active=v end
                Game.VRReloadFingerBlend=function(_,v) rest26.weight=v end
                local away26, portHand26 = 0, VRHandRawWorld
                Game.PCOMantisHandRaw = function(side) return portHand26(side) end
                Game.PCOMantisHandBusy = function(side, seconds)
                    if seconds > 0 then busy[#busy+1], away26 = side, 50 end
                    assert(seconds <= 1)
                    return true
                end
                Game.VRHandRawWorld = function(side)
                    local p = portHand26(side)
                    return side == 1 and point(p.x, p.y, p.z+away26, p.w) or p
                end
                Game.VRGraspSet = function(side, slot, hx, hy, hz, centre, q)
                    assert(side == 1 and slot == 0 and centre.w == 1 and q.r == 1)
                    hand26.box, hand26.sets = hx, (hand26.sets or 0)+1
                    return true
                end
                Game.VRGraspPin = function(side, on) assert(side == 1 and on == false); return true end
                Game.VRGraspBlend = function(side, value) assert(side == 1); hand26.blend = value; return true end
                Game.VRGraspClear = function(side) assert(side == 1); hand26.box, hand26.blend = nil, nil; return true end
                events.onInit()
                reset()
                active = 'katana'; id = id + 1; frame(3)
                check('20 the port functions make the katana droppable', has('event=katana_drop_ready available=true'))
                local function drops() return countLog('event=katana_drop side=2') end
                frame(20)
                check('20 an open hand keeps the katana', drops() == 0 and not away)
                grip = true; frame(60)
                check('20 holding the grip changes nothing', drops() == 0 and gate ~= nil)
                -- Près de l'étui, le port la range : sans lui, elle tombe au bout d'une demi-seconde.
                grip = false; frame(5)
                check('21 near the holster the port gets time to put it away', drops() == 0 and has('event=katana_drop_wait reason=holster'))
                grip = true; frame(2); grip = false; frame(5)
                check('21 gripping it again keeps it', drops() == 0 and not away)
                grip = true; frame(); rightTip.x = tipX+.45; frame(4)
                check('21 a gripped blade follows the hand', drops() == 0 and not away)
                grip = false; frame()
                check('26 a blade in hand still hits', empties == 0 and hand26.box == nil)
                check('20 releasing it drops the real weapon', drops() == 1 and away and has('event=katana_end reason=dropped'))
                frame(80)
                check('26 the empty hand neither swings nor hits', empties >= 80)
                check('26 and its fingers open', hand26.box==nil and rest26.active==1 and rest26.sets==19 and rest26.weight>.85 and rest26.weight<1)
                rightTip.x = tipX+1.2; grip = true; frame(10)
                check('26 closing the empty hand makes a fist', hand26.box==nil and rest26.active==0 and rest26.sets==0)
                grip = false; frame(10)
                check('26 that opens again without spreading the fingers', rest26.active==1 and rest26.weight>.85 and rest26.weight<1)
                portWrist = 1; frame(2)
                check('27 the port takes the wrist: the rest pose lets go of the fingers', rest26.active==0 and rest26.sets==0)
                portWrist = nil; frame(10)
                check('27 and comes back when the port is done', rest26.active==1 and rest26.sets==19)
                check('20 it comes to rest on the ground', has('event=katana_drop_rest') and world.p.z > 0 and world.p.z < .08)
                check('20 a katana on the ground hits nothing', gate and finisherOf().katana == nil
                    and not has('event=katana_error') and not has('event=katana_drop_error'))
                rightTip.x, rightTip.y, rightTip.z = world.p.x, world.p.y-y-poseRight+.85, .60
                frame(2); grip = true; frame(8)
                check('26 the fingers close on the handle', hand26.box == nil and rest26.active==0)
                check('20 gripping the handle takes it back', not away and has('source=picked_up') and finisherOf().katana ~= nil
                    and math.abs(seat.p.x)+math.abs(seat.p.y)+math.abs(seat.p.z) < 1e-6)
                rightTip.x, rightTip.y, rightTip.z = tipX, tipY, tipZ
                frame(6)
                local begins = countLog('event=katana_begin')
                frame(6)
                check('20 and the normal follow-up goes on', countLog('event=katana_begin') == begins and not away)

                -- Réglage coupé : le grip ne fait plus rien.
                finisherOf().dropKatana = false
                grip = false; frame(4)
                check('20 the setting turns it off', drops() == 1 and not away)
                finisherOf().dropKatana = true

                -- Laissé dans un ennemi blessé à mort : il meurt avec la lame, qui reste dans son corps.
                local killed = {}
                player.PCOMantisImpaleLiving = function(_, npc, enable, kill) if kill then killed[#killed+1] = npc end return true end
                local body = sim.enemy(996, 1, 0, {})
                local blade = finisherOf().katana.blades[2]
                local at = point(blade.tip.x, blade.tip.y-.10, blade.tip.z)
                body.api.IsAttached = function() return true end
                body.api.IsRagdolling = function() return false end
                body.api.GetSlotComponent = function()
                    return {GetSlotTransform=function(_, name)
                        local z = name == 'Chest' and at.z or name == 'Hips' and at.z-.35 or name == 'Head' and at.z+.35
                        if not z then return false end
                        return true, point(at.x, at.y, z)
                    end}
                end
                grip = true; frame(8)
                check('20 the blade is in the body', finisherOf().katanaPen:lodge(player, body.api, '996', 2, katana, blade, stamp*.001, false))
                frame(4)
                grip = false; frame()
                check('20 released there, it stays in the body', has('event=katana_drop side=2 mode=stuck') and has('carried=true') and child ~= nil)
                check('20 a mortally wounded enemy dies with it', killed[1] == body.api and has('reason=left'))
                frame(20)
                check('20 and it does not fall out', child ~= nil and not has('event=katana_drop_error'))
                rightTip.x, rightTip.y, rightTip.z = child.x, child.y-y-poseRight+.85, child.z
                frame(2); grip = true; frame(2)
                rightTip.y = rightTip.y-.50
                frame(10)
                check('20 pulling the handle draws it out', has('event=katana_left_end side=2 how=extracted') and child == nil and not away
                    and countLog('source=picked_up') == 2)
                rightTip.x, rightTip.y, rightTip.z = tipX, tipY, tipZ
                Game.PCOMantisPenetrationRail, Game.PCOMantisPenetrationState = rail, state
                frame(6)

                -- Laissé loin derrière : le jeu le range, et il retrouve la main au prochain dégainage.
                grip = false; frame(60)
                check('20 dropped again', drops() == 3 and away)
                y = y+12; frame(2)
                check('20 left behind, it goes back to the holster', unequips == 1 and has('event=katana_drop_return reason=far'))
                active = 'knife'; frame(2)
                check('20 the follow-up ends with the weapon', has('event=katana_drop_end reason=weapon_changed') and finisherOf().katanaAway == nil)
                away, seat.p = false, point(900, -400, 12)
                active = 'katana'; id = id+1; frame(4)
                check('20 and is set right when drawn again', (has('event=katana_root_healed') or has('event=katana_drop_healed')) and seat.p.x == 0
                    and finisherOf().katana ~= nil)

                -- 27 : planter directement dans une voiture garée, sans corps au bout de la lame.
                do
                    local priorQueries, priorTrace = Game.GetSpatialQueriesSystem, TraceResult
                    local on, carY, groups = false, nil, {}
                    local place = point(4, 9, 0)
                    local car = {IsA=function(_, name) return name == 'gameObject' or name == 'vehicleBaseObject' end,
                        GetWorldPosition=function() return place end, GetWorldOrientation=function() return {i=0,j=0,k=0,r=1} end}
                    TraceResult = {GetHitEntity=function(trace) return trace.actor end}
                    Game.GetSpatialQueriesSystem = function()
                        return {SyncRaycastByCollisionGroup=function(_, from, to, group)
                            group = tostring(type(group) == 'table' and (group.value or group.name) or group)
                            groups[group] = true
                            if group == 'Vehicle' and carY and from.y < carY and to.y >= carY then
                                local t = (carY-from.y)/(to.y-from.y)
                                return true, {position=point(from.x+(to.x-from.x)*t, carY, from.z+(to.z-from.z)*t), normal=point(0,-1,0),
                                    material='metal_car', actor=car}
                            end
                            return false
                        end}
                    end
                    Game.PCOMantisPenetrationRail = function(_, s, shift) on = shift.w > -5 and s == 1; return s == 1 end
                    Game.PCOMantisPenetrationState = function(s) return s == 1 and on and point(.05,0,0,1) or point(0,0,0,0) end
                    rightTip.x, rightTip.y, rightTip.z = tipX, tipY, tipZ
                    grip = true; frame(30)
                    carY = finisherOf().katana.blades[2].tip.y+.05
                    for _ = 1, 8 do rightTip.y = rightTip.y+.02; frame() end
                    check('27 a thrust into a parked car sticks', has('event=surface_stab side=2 blade=katana') and has('entity=true')
                        and finisherOf().katanaPen:isActive(2))
                    local scratch, drawn = nil, finisherOf().surface.update
                    finisherOf().surface.update = function(h, ctx) scratch = ctx; return drawn(h, ctx) end
                    frame(10)
                    finisherOf().surface.update = drawn
                    check('27 a planted blade does not scratch the paint', scratch and scratch.skewerActive[2] == true and not scratch.skewerActive[1])
                    local solid = finisherOf().solidBetween(point(0, carY-.2, 1), point(0, carY+.2, 1))
                    check('27 the nearest solid is the car', solid and solid.entity == car and solid.source == 'vehicle')
                    -- Un groupe de collision ignoré par le moteur : le rayon général ne retient que les objets du jeu.
                    local groupsOnly, filterBefore = Game.GetSpatialQueriesSystem, QueryFilter
                    QueryFilter = {ALL=function() return 'all' end}
                    local struck = car
                    Game.GetSpatialQueriesSystem = function()
                        return {SyncRaycastByCollisionGroup=function() return false end,
                            SyncRaycastByQueryFilter=function(_, from, _, filter)
                                assert(filter == 'all')
                                return true, {position=point(from.x, from.y+.1, from.z), normal=point(0,-1,0), material='metal_car', actor=struck}
                            end}
                    end
                    local any = finisherOf().solidBetween(point(0,0,1), point(0,.5,1))
                    check('27 the general ray finds the car too', any and any.entity == car)
                    struck = nil
                    check('27 but never an invisible wall', finisherOf().solidBetween(point(0,0,1), point(0,.5,1)) == nil)
                    struck = {IsA=function(_, name) return name == 'ScriptedPuppet' end}
                    check('27 nor a body', finisherOf().solidBetween(point(0,0,1), point(0,.5,1)) == nil)
                    Game.GetSpatialQueriesSystem, QueryFilter = groupsOnly, filterBefore
                    check('27 it stays there while held', finisherOf().katanaPen:isActive(2) and not has('event=katana_penetration_error'))
                    local before27 = drops()
                    grip = false; frame(2)
                    check('27 letting go leaves it in the car', drops() == before27+1 and away and has('event=surface_stab_left side=2')
                        and finisherOf().katanaDrop:state() == 'stuck')
                    frame(30)
                    local there = world.p
                    place = point(5, 9, 0)
                    frame(2)
                    check('27 and the car drives off with it', math.abs(world.p.x-there.x-1) < 1e-3 and finisherOf().katanaDrop:state() == 'stuck'
                        and not has('event=surface_stab_error') and not has('event=katana_drop_error'))
                    rightTip.x, rightTip.y, rightTip.z = world.p.x, world.p.y-y-poseRight+.85, world.p.z
                    frame(2); grip = true; frame(2)
                    rightTip.y = rightTip.y-.50
                    frame(12)
                    check('27 pulling the handle takes it back', has('event=surface_stab_taken side=2 how=extracted') and not away
                        and finisherOf().katana ~= nil)
                    rightTip.x, rightTip.y, rightTip.z = tipX, tipY, tipZ
                    Game.GetSpatialQueriesSystem, TraceResult = priorQueries, priorTrace
                    frame(6)
                end

                -- Lâché en plein combo : le combo s'arrête et le katana tombe.
                Game.PCOMantisPenetrationRail, Game.PCOMantisPenetrationState = function() return false end, function() return point(0,0,0,0) end
                stored.combo_hits = 6
                events.onInit(); reset(); protect = false
                active = 'katana'; id = id+1; grip = true; frame(3)
                distance = y+2.25
                for step = 0, 3 do
                    leftRaw, rightRaw = point(-.18, y+.15+.06*step, 1.08), point(.18, y+.15+.06*step, 1.08)
                    frame(step == 0 and 4 or 1)
                end
                leftRaw, rightRaw = nil, nil
                frame(4)
                check('21 a combo is running, grip held', finisherOf().run ~= nil and not away)
                local before = drops()
                rightTip.x = tipX+.45; frame()
                grip = false; frame(2)
                check('21 releasing the grip ends the combo and drops the katana', finisherOf().run == nil and away
                    and drops() == before+1 and has('event=finisher_cancel reason=dropped') and not has('event=katana_error'))
                active = 'knife'; frame(2)
                check('26 another weapon in hand gets its own fingers', hand26.box == nil)
                away, seat.p = false, point(0, 0, 0)

                -- Cadavre plaqué au mur et transpercé : grip relâché, la DLL le cloue ; lame tirée, il tombe.
                local pins, pinState, thawed, wakes = {}, 1, 0, 0
                Game.PCOMantisCorpsePin = function(mode, at, axis, bone)
                    if mode ~= 2 then pins[#pins+1] = {mode=mode, at=at, axis=axis, bone=bone} end
                    return point(pinState, 4242, .01, -.05)
                end
                Game.VRCorpseFreeze = function(proxy, frozen) assert(proxy == 4242 and frozen == false); thawed = thawed+1; return true end
                Game.PCOMantisPenetrationRail = function(_, s) return s == 1 end
                Game.PCOMantisPenetrationState = function(s) return s == 1 and point(.40,0,0,1) or point(0,0,0,0) end
                -- La copie que le port garde à l'étui : mêmes pièces que l'arme en main.
                local function mesh26(name, hash, on)
                    local c = {mesh={hash=hash}, meshAppearance='default', on=on}
                    function c:GetClassName() return 'entMeshComponent' end
                    function c:GetName() return name end
                    function c:IsEnabled() return self.on end
                    function c:Toggle(v) self.on = v end
                    return c
                end
                local copy26 = {parts={mesh26('blade', 7, false)}, at=nil, orient=nil}
                function copy26:IsAttached() return true end
                function copy26:FindComponentByName() return nil end
                function copy26:GetWorldPosition() return self.at or point(0,0,0) end
                function copy26:GetWorldOrientation() return self.orient or {i=0,j=0,k=0,r=1} end
                local bladeParts, entities, findEntity, moved, detached = {mesh26('blade', 7, true)}, Game.VREntityComponents, rawget(Game,'FindEntityByID'),
                    Game.VREntitySetWorldTransform, Game.VRDetachFromSlot
                Game.VREntityComponents = function(e) return e == copy26 and copy26.parts or e == katana and bladeParts or {} end
                Game.PCOMantisPortCopies = function() return {'shell', 'copy'} end
                Game.FindEntityByID = function(key) return key == 'copy' and copy26 or findEntity and findEntity(key) or nil end
                Game.PCOMantisKeepCopy = function(e, seconds) assert(e == copy26); kept[1] = seconds > 0; return true end
                Game.VREntitySetWorldTransform = function(w, tr)
                    if w ~= copy26 then return moved(w, tr) end
                    copy26.at, copy26.orient = tr.position, tr.orientation
                    return true
                end
                Game.VRDetachFromSlot = function(w) if w == copy26 then assert(not kept[1]); return true end return detached(w) end
                events.onInit(); reset()
                rightTip.x, rightTip.y, rightTip.z = tipX, tipY, tipZ
                distance = y+9
                active = 'katana'; id = id+1; grip = true; frame(4)
                local edge = finisherOf().katana.blades[2]
                local wound = point(edge.tip.x, edge.tip.y-.10, edge.tip.z)
                local corpse = sim.enemy(997, 1, 0, {})
                corpse.api.IsAttached = function() return true end
                corpse.api.IsDead = function() return true end
                corpse.api.IsRagdolling = function() return true end
                corpse.api.QueueEvent = function() wakes = wakes+1 end
                corpse.api.GetSlotComponent = function()
                    return {GetSlotTransform=function(_, name)
                        local z = name == 'Chest' and wound.z or name == 'Hips' and wound.z-.35 or name == 'Head' and wound.z+.35
                        if not z then return false end
                        return true, point(wound.x, wound.y, z)
                    end}
                end
                local pen = finisherOf().katanaPen
                assert(pen:lodge(player, corpse.api, '997', 2, katana, edge, stamp*.001, false))
                pen.sides[2].dead, pen.sides[2].mortal = true, false
                wallAt = pen.sides[2].lastEntry.y+.33
                local drop26 = finisherOf().katanaDrop
                local near26 = drop26.nearHolster
                drop26.nearHolster = function() return false end
                busy = {}
                frame(4)
                check('26 a planted blade is never put away by the port', #busy == 4 and busy[1] == 1)
                drop26.nearHolster = near26
                before = drops()
                grip = false; frame(2)
                check('21 a pierced corpse against a wall is nailed there', away and drops() == before+1 and #pins == 1 and pins[1].mode == 1
                    and pins[1].axis.y > .9 and pins[1].at.y < wallAt and has('event=katana_wall_pin side=2 zone=Chest dead=true'))
                EquipmentManipulationAction = EquipmentManipulationAction or {}
                EquipmentManipulationAction.UnequipWeapon = EquipmentManipulationAction.UnequipWeapon or 'UnequipWeapon'
                local ask26 = {requestType = EquipmentManipulationAction.UnequipWeapon, owner = player}
                local ready26 = finisherOf().planted.copy
                check('26 with its copy ready, the real one may go home', ready26 ~= nil and not finisherOf().guardPin(ask26))
                finisherOf().planted.copy = nil
                check('22 without it, the pin keeps the real one', finisherOf().guardPin(ask26) == true)
                finisherOf().planted.copy = ready26
                check('22 a pin blocks only the immediate holster', finisherOf().pinPriority(stamp*.001) and not finisherOf().pinPriority(stamp*.001+1))
                pinState = 2; frame(80)
                check('22 holster priority expires despite continuous updates', not finisherOf().pinPriority(stamp*.001))
                local left = world.p
                check('21 it hangs there and the katana does not move', has('event=katana_nail_held proxy=4242') and away and #pins == 1
                    and finisherOf().katanaDrop:state() == 'stuck' and not has('event=katana_drop_error') and not has('event=katana_error'))
                -- Une autre arme est dégainée : la copie reste au mur, le cadavre aussi.
                check('26 the copy is known while the real one is there', has('event=katana_planted_ready copy=true'))
                local priorId = id
                active = 'knife'; frame(6)
                check('26 another weapon leaves the blade in the wall', has('event=katana_planted_copy') and finisherOf().planted:active()
                    and copy26.parts[1].on and kept[1] and math.abs(copy26.at.x-left.x)+math.abs(copy26.at.y-left.y)+math.abs(copy26.at.z-left.z) < 1e-6)
                check('26 and the corpse on it', #pins == 1 and pen.left ~= nil and finisherOf().katanaAway == nil)
                active, id = 'katana', priorId; frame(2)
                check('26 the same katana drawn again ends the copy', has('event=katana_planted_end reason=recalled') and not copy26.parts[1].on
                    and not kept[1] and #pins == 2 and pen.left == nil)
                -- Même scène, cette fois le katana est repris au mur.
                away, seat.p = false, point(0,0,0)
                pins, pinState, wakes, thawed = {}, 1, 0, 0
                rightTip.x, rightTip.y, rightTip.z = tipX, tipY, tipZ
                grip = true; frame(4)
                edge = finisherOf().katana.blades[2]
                wound = point(edge.tip.x, edge.tip.y-.10, edge.tip.z)
                assert(pen:lodge(player, corpse.api, '997', 2, katana, edge, stamp*.001, false))
                pen.sides[2].dead, pen.sides[2].mortal = true, false
                wallAt = pen.sides[2].lastEntry.y+.33
                frame(4); grip = false; frame(2)
                pinState = 2; frame(4)
                active = 'knife'; frame(4)
                check('26 planted again behind another weapon', finisherOf().planted:active() and #pins == 1)
                local asked26
                DrawItemRequest = {new=function() return {} end}
                local containers = Game.GetScriptableSystemsContainer
                Game.GetScriptableSystemsContainer = function()
                    local real = containers()
                    return {Get=function(_, name)
                        return setmetatable({QueueRequest=function(_, request) asked26 = request end}, {__index=real:Get(name)})
                    end}
                end
                left = copy26.at
                rightTip.x, rightTip.y, rightTip.z = left.x, left.y-y-poseRight+.85, left.z
                frame(2); grip = true; frame(2)
                rightTip.y = rightTip.y-.50
                frame(3)
                check('26 pulling the copy out asks for the real weapon', asked26 and asked26.owner == player and asked26.itemID == katana:GetItemID()
                    and has('event=katana_left_end side=2 how=extracted dead=true'))
                Game.GetScriptableSystemsContainer = containers
                local home26 = finisherOf().planted.drop.home
                active = 'katana'; id = id+1
                seat.p, seat.q = point(.20,0,0), Quaternion.new(1,0,0,0)
                frame()
                check('26 no swing at the world origin', finisherOf().katana == nil and finisherOf().reseat ~= nil)
                away, child = false, nil -- le moteur a fini d'attacher la vraie arme
                seat.p = point(0,.14,0) -- reprise réécrite à l'image suivante
                frame(3)
                check('26 real weapon is centred after two residual offsets', math.abs(seat.p.y-home26.p.y)<.001
                    and math.abs(seat.p.x-home26.p.x)<.001 and math.abs(seat.q.r-home26.q.r)<.001)
                check('26 the real one takes over in the hand', has('event=katana_planted_end reason=back') and finisherOf().katana ~= nil
                    and not finisherOf().planted:active() and not copy26.parts[1].on and hand26.box == nil)
                Game.VREntityComponents, Game.FindEntityByID, Game.VREntitySetWorldTransform, Game.VRDetachFromSlot = entities, findEntity, moved, detached
                Game.PCOMantisPortCopies, Game.PCOMantisKeepCopy, DrawItemRequest = nil, nil, nil
                -- Sans copie : l'arme rentre à l'étui comme avant. Une dernière fois, sans changer d'arme.
                rightTip.x, rightTip.y, rightTip.z = tipX, tipY, tipZ
                pins, pinState, wakes, thawed = {}, 1, 0, 0
                frame(6)
                edge = finisherOf().katana.blades[2]
                wound = point(edge.tip.x, edge.tip.y-.10, edge.tip.z)
                assert(pen:lodge(player, corpse.api, '997', 2, katana, edge, stamp*.001, false))
                pen.sides[2].dead, pen.sides[2].mortal = true, false
                wallAt = pen.sides[2].lastEntry.y+.33
                frame(4); grip = false; frame(2); pinState = 2; frame(80)
                left = world.p
                rightTip.x, rightTip.y, rightTip.z = left.x, left.y-y-poseRight+.85, left.z
                frame(2); grip = true; frame(2)
                rightTip.y = rightTip.y-.50
                frame(10)
                check('21 pulling the katana out lets it fall', not away and #pins == 2 and pins[2].mode == 0 and wakes == 1 and thawed == 1
                    and has('event=katana_left_end side=2 how=extracted dead=true'))
                wallAt = nil
                Game.PCOMantisCorpsePin, Game.VRCorpseFreeze = nil, nil
                rightTip.x, rightTip.y, rightTip.z = tipX, tipY, tipZ
                Game.PCOMantisPenetrationRail, Game.PCOMantisPenetrationState = rail, state

                -- 29 : dégainé de l'étui comme la main le saisit, à l'endroit ou en revers.
                do
                    local lone = {}
                    Game.SetVRTwoHandSuppress = function(on) lone[#lone+1] = on end
                    Game.VRHandRawRot = function() return Quaternion.new(0,0,0,1) end
                    Game.VRWorldDirToModel = function(d) return point(d.x, d.y, d.z, 1) end
                    Game.VREntityComponents = function(e) return e == copy26 and copy26.parts or e == katana and bladeParts or {} end
                    Game.PCOMantisPortCopies = function() return {'copy'} end
                    Game.FindEntityByID = function(key) return key == 'copy' and copy26 or nil end
                    Game.PCOMantisKeepCopy = function() return true end
                    local function draw(flip, far)
                        events.onInit(); reset()
                        rightTip.x, rightTip.y, rightTip.z = tipX, tipY, tipZ
                        active, away, distance, seat.p, seat.q = nil, false, y+9, point(0,0,0), Quaternion.new(0,0,0,1)
                        grip = false; frame(4)
                        local palm, q = finisherOf().palm(2), handTurn()
                        copy26.at = point(palm.x+(far and 1 or 0), palm.y, palm.z)
                        copy26.orient = flip and {i=q.r, j=q.k, k=-q.j, r=-q.i} or q
                        logs = {}
                        grip = true; frame(2)
                        active = 'katana'; id = id+1; frame(6)
                        return finisherOf().katana
                    end
                    local held = draw(false)
                    check('29 drawn the usual way, it is held the usual way', held and not held.reversed and seat.q.r == 1 and has('event=katana_draw_grip side=2')
                        and has('reverse=false') and #lone == 0)
                    held = draw(true)
                    check('29 drawn with the hand turned over, it is held in reverse', held and held.reversed == true and math.abs(seat.q.j) > .999
                        and math.abs(seat.p.z+.07) < 1e-6 and has('event=katana_grip side=2 reverse=true'))
                    check('29 the other hand does not join on a reversed handle', lone[#lone] == 1)
                    local modes, plain = {}, finisherOf().update
                    finisherOf().update = function(p, only) modes[#modes+1] = only; return plain(p, only) end
                    seat.p, seat.q = point(0,0,0), Quaternion.new(0,0,0,1)
                    frame(2)
                    check('29 the draw animation cannot turn it back', math.abs(seat.q.j) > .999)
                    check('29 no combo poses on a reversed blade', #modes == 2 and modes[1] == true)
                    finisherOf().update = plain
                    active = nil; frame(3)
                    check('29 put away, the second hand is free again', lone[#lone] == 0 and seat.q.r == 1)
                    held = draw(true, true)
                    check('29 a weapon far from the hand says nothing', held and not held.reversed and not has('event=katana_draw_grip'))
                    -- Déjà en main : resserrer le grip à côté de l'étui ne retourne rien plus tard.
                    held = draw(false)
                    copy26.orient = {i=1, j=0, k=0, r=0}
                    grip = .5; frame(1); grip = true
                    finisherOf().noteDraw(2, stamp*.001)
                    check('29 a blade already held is not drawn again', finisherOf().drawn[2] == nil)
                    -- La mauvaise main sur le manche d'une lame plantée : rien ne se passe, mais le journal le dit.
                    finisherOf().katanaDrop.s = {side=1, mode='stuck', p=finisherOf().palm(2), q={i=0,j=0,k=0,r=1}, shape=finisherOf().DropMod.KATANA}
                    finisherOf().tellOtherHand(2)
                    check('29 the wrong hand on a planted handle is written down', has('event=katana_other_hand side=2 blade_side=1'))
                    finisherOf().katanaDrop.s = nil
                    do
                        local f, k = finisherOf(), {weapon=katana, side=1}
                        local saved={pose=f.supportPose, link=f.linkSupport, pair=f.twoHanded, native=f.nativeLeft}
                        local d = {otherClosed=true,other={blade=true}}
                        function d:second(w, side, amount, palm, paired)
                            if palm and not paired and w==katana and side==1 then
                                return {p=point(.1,.2,.3),q={i=0,j=0,k=0,r=1}}
                            end
                        end
                        local seated, released
                        f.supportPose=function(side,p,q) seated=side==0 and p.x==.1 and q.w==1 return seated end
                        f.linkSupport=function(side) released=side==-1 return true end
                        f.nativeLeft=function() return false end
                        f.twoHanded=function() return false end
                        check('free hand is independent of the original slot', f.nativeHand()==2)
                        check('blade support binds wrist and fingers', f.updateSupport(k,d,false)==2
                            and k.paired and seated and k.otherFingers==2 and hand26.box==.005)
                        check('blocked hand releases wrist and fingers', not f.updateSupport(k,d,true)
                            and not k.paired and released and not k.otherFingers and hand26.box==nil)
                        f.pullFingers(k,2)
                        check('pulling by the other hand closes its fingers', hand26.box==.014)
                        f.pullFingers(k,nil)
                        check('pull unlock releases the hand', hand26.box==nil)
                        f.supportPose,f.linkSupport,f.twoHanded,f.nativeLeft=saved.pose,saved.link,saved.pair,saved.native
                    end
                    Game.SetVRTwoHandSuppress, Game.VRHandRawRot, Game.VRWorldDirToModel = nil, nil, nil
                    Game.PCOMantisPortCopies, Game.PCOMantisKeepCopy, Game.FindEntityByID, Game.VREntityComponents = nil, nil, findEntity, entities
                    away, seat.p, seat.q = false, point(0,0,0), Quaternion.new(0,0,0,1)
                end
                events.onInit(); reset()
                rightTip.x = tipX+.45
                distance = y+9
                active = 'katana'; id = id+1; frame(4)

                -- Arrêt du mod, katana au sol : il revient dans la main.
                grip = true; frame(10); grip = false; frame(40)
                check('20 on the ground once more', away)
                events.onShutdown()
                check('20 a shutdown gives it back', not away and seat.p.x == 0)

                events.onInit(); reset()
                active = 'katana'; id = id+1; grip = true; frame(10); grip = false; frame(40)
                check('22 dropped before world shutdown', away)
                finisherOf().clearKatana(nil, 'shutdown')
                check('22 shutdown after player destruction leaves the entity untouched', away and not finisherOf().katanaAway and has('katana_drop_end reason=player_lost'))
                away = false
                y = yBefore
                Quaternion, WorldTransform.SetOrientation = quaternion, orient
                rightTip.x, rightTip.y, rightTip.z = tipX, tipY, tipZ
                katana.GetWorldPosition, katana.GetWorldOrientation, katana.FindComponentByName = handPose, handTurn, find
                player.FindComponentByName, Game.GetSpatialQueriesSystem, grip = findPlayer, spatial, gripBefore
                Game.GetScriptableSystemsContainer, player.PCOMantisImpaleLiving = queue, impaleBefore
                Game.VREntityComponents, Game.VRDetachFromSlot, Game.VRAttachToSlot, Game.VREntitySetWorldTransform = nil, nil, nil, nil
                check('26 the reserved hand is only far for the port', away26 == 50 and finisherOf().hybrid.deps.rawHandWorld==Game.PCOMantisHandRaw)
                Game.PCOMantisRestGrip,Game.VRReloadFingerApply,Game.VRReloadFingerSet=nil,nil,nil
                Game.VRReloadFingerClear,Game.VRReloadFingerBlend=nil,nil
                Game.PCOMantisHandRaw, Game.VRHandRawWorld = nil, portHand26
                Game.PCOMantisHandEmpty, Game.PCOMantisHandBusy = nil, nil
                Game.VRGraspSet, Game.VRGraspPin, Game.VRGraspBlend, Game.VRGraspClear = nil, nil, nil, nil
                events.onInit()
                reset()
                active = 'katana'; id = id + 1; frame(3)
                check('20 without the port functions nothing changes', has('event=katana_drop_ready available=false'))
            end
        end
        do
            local targeting,attitude=Game.GetTargetingSystem,GameObject.GetAttitudeTowards
            local priorStrike=player.PCOMantisHybridStrike
            local initial=y
            local subject=sim.enemy(989,1,0,{touch=true})
            local dummy=subject.api
            dummy.GetWorldPosition=function() return point(0,initial+(subject.touch and 1 or 3),0) end
            EAIAttitude={AIA_Hostile='hostile',AIA_Friendly='friendly'}
            TargetSearchQuery,TargetingSet={new=function() return {} end},{Complete='complete',Frustum='frustum'}
            TS_TargetPartInfo={GetComponent=function(part) return part end}
            Game.GetTargetingSystem=function()
                return {GetLookAtObject=function() return dummy end,GetTargetParts=function()
                    return true,{{GetEntity=function() return dummy end}}
                end}
            end
            GameObject.GetAttitudeTowards=function() return 'hostile' end
            local marks,stains,hybridHits,leaps=countLog('event=impact_wound context=ordinary'),count,0,0
            player.PCOMantisHybridStrike=function() hybridHits=hybridHits+1 end
            rightRaw=Game.VRPalmWorldPos(1)
            frame(6)
            rightTip.x=rightTip.x-.13
            rightRaw=Game.VRPalmWorldPos(1)
            frame()
            check('ordinary katana hit requests blood and wound without an ArmsCW strike',
                count>stains and countLog('event=impact_wound context=ordinary')>marks and hybridHits==0)
            subject.touch=false
            do
                local body=sim.enemy(990,.9,0,{dead=true,rag=true})
                local oldZ=rightTip.z
                rightTip.z=.50
                rightRaw=Game.VRPalmWorldPos(1)
                frame(4)
                sim.floorActor=body.api
                rightTip.x=rightTip.x+.14
                rightRaw=Game.VRPalmWorldPos(1)
                frame()
                check('katana hits a low corpse missing from target enumeration',
                    body.events[1]=='RagdollImpulse' and not has('event=katana_error'))
                frame(2)
                check('resting katana does not repeat a corpse impulse',#body.events==1)
                sim.floorActor=nil
                local previousFilter,other=QueryFilter,sim.enemy(991,.85,0,{dead=true,rag=true})
                QueryFilter={ALL=function() return 'all' end}
                sim.floorBody=other.api
                rightTip.x=rightTip.x-.13
                rightRaw=Game.VRPalmWorldPos(1)
                frame()
                check('katana finds a ragdoll excluded by the melee preset',other.events[1]=='RagdollImpulse')
                QueryFilter,sim.floorBody=previousFilter,nil
                rightTip.z=oldZ
            end
            rightRaw=nil
            player.PCOMantisLeapImpact=function(_,actor,contact,w)
                assert(actor==dummy and w==katana)
                leaps=leaps+1
                return 1
            end
            local fin
            for i = 1, 200 do
                local name, value = debug.getupvalue(events.onInit, i)
                if not name then break end
                if name == 'finisher' then fin = value break end
            end
            assert(fin, 'missing finisher upvalue')
            fin.chargedLeapAvailable, fin.chargedLeap = true, true
            local starts=countLog('event=charged_leap_start')
            frame(20)
            paired,grip=true,true
            frame(5)
            grip=false; frame()
            paired=false
            frame(4)
            check('supporting grip does not launch a katana dash',countLog('event=charged_leap_start')==starts)
            rightRaw=point(.15,y+.20,1.1); frame(2)
            triggers[2]=1
            rightRaw=point(.15,y+.254,1.1); frame()
            check('first sample at trigger edge cannot launch alone',countLog('event=charged_leap_start')==starts)
            rightRaw=point(.15,y+.308,1.1); frame()
            triggers[2]=0
            rightRaw=nil
            check('katana trigger and thrust launch single dash through its own contact gate',
                gate and countLog('event=charged_leap_start')==starts+1)
            y=initial+2.1
            frame(4)
            check('dash impact uses exact katana instance',leaps==1 and hybridHits==0)
            fin.chargedLeapAvailable, fin.chargedLeap = false, false
            player.PCOMantisLeapImpact,player.PCOMantisHybridStrike=nil,priorStrike
            Game.GetTargetingSystem,GameObject.GetAttitudeTowards=targeting,attitude
            EAIAttitude,TargetSearchQuery,TargetingSet,TS_TargetPartInfo=nil,nil,nil,nil
            y=initial
            frame(3)
        end
        player.pcoTestWeaponLeft=true
        frame(3)
        check('left-handed katana swaps the solver side and leaves the other arm free',
            lastMode==2 and sim.physxSync.left and not sim.physxSync.right)
        active='knife'
        frame(3)
        check('non-katana unequip parks both actors',not sim.physxSync.left and not sim.physxSync.right and lastMode==-1)
        -- 24 : le couteau prend le chemin du katana, sans ce qui n'appartient qu'au sabre.
        do
            local Drop=require('katana_drop')
            local fin
            for i=1,200 do
                local name,value=debug.getupvalue(events.onInit,i)
                if name=='finisher' then fin=value end
                if not name or fin then break end
            end
            local knife=setmetatable({GetItemID=function() return 'dagger' end},{__index=katana})
            local thrown,lens,heated,parried,surfaced,watched=2,{},nil,nil,nil,nil
            player.pcoTestWeaponLeft=false
            gamedataItemType.Wea_Knife='dagger'
            player.GetActiveWeapon=function() if active=='dagger' then return knife end return getWeapon() end
            player.PCOKatanaContactGate=function(_,w,seconds) assert(w==knife); gate=seconds>0; return true end
            player.PCOMantisSetBladeBlood=function(_,w) assert(w==knife); count=count+1; return true end
            player.PCOMantisCleanBladeBlood=function(_,w) assert(w==knife); return true end
            local savedRig=fin.katanaRig
            fin.katanaRig=function(side,_,_,_,len) lens[#lens+1]=len; return side==1 end
            local boards,savedPsm,savedDrop=Game.GetBlackboardSystem,fin.psm,fin.katanaDrop
            local heatUpdate,parryUpdate,surfaceUpdate=fin.heat.update,fin.parry.update,fin.surface.update
            fin.psm={IsOnGround='ground',Carrying='carry',MeleeWeapon='melee'}
            Game.GetBlackboardSystem=function()
                local base=boards()
                base.GetLocalInstanced=function() return {
                    GetBool=function(_,key) return key~='carry' and grounded end,
                    GetInt=function(_,key) return key=='melee' and thrown or 0 end,
                } end
                return base
            end
            fin.heat.update=function(h,ctx) heated=ctx; return heatUpdate(h,ctx) end
            fin.parry.update=function(h,ctx) parried=ctx; return parryUpdate(h,ctx) end
            fin.surface.update=function(h,ctx) surfaced=ctx; return surfaceUpdate(h,ctx) end
            fin.katanaDrop={noteGrip=function() end,heal=function() end,active=function() return false end,
                watch=function(_,_,_,_,s) watched=s; return false end}
            local savedTurn,turnOwner,turnSeconds=fin.turnKnife,nil,0
            fin.turnKnife=savedTurn or {}
            player.PCOKnifeTrigger=function(_,w,seconds) turnOwner,turnSeconds=w,seconds; return true end
            active,id='dagger',id+1
            frame(6)
            check('25 the game never winds up a knife on the trigger that turns it',turnOwner==knife and turnSeconds>=.5)
            turnOwner=nil; frame(1)
            check('25 that reservation is not repeated every frame',turnOwner==nil)
            frame(60)
            check('25 but it is renewed before it runs out',turnOwner==knife)
            -- R28. Boucle complète du couteau équipé, sans appeler le veilleur directement.
            do
                local function stealthFrames()
                    local targeting,attitude,states=Game.GetTargetingSystem,GameObject.GetAttitudeTowards,gamedataNPCHighLevelState
                    local reserve,velocity=player.PCOKnifeContact,player.GetVelocity
                    local dummy=sim.enemy(9898,1,0,{}).api
                    local state,released,hits='calm',0,0
                    dummy.GetWorldPosition=function()
                        local p=player:GetWorldPosition()
                        return point(p.x,p.y+1.23,p.z)
                    end
                    dummy.GetWorldForward=function() return point(0,1,0) end
                    dummy.GetDetectionPercentage=function() return 0 end
                    dummy.GetHighLevelStateFromBlackboard=function() return state end
                    dummy.IsCrowd=function() return false end
                    dummy.IsAttached=function() return true end
                    dummy.IsRagdolling=function() return false end
                    dummy.PCOKnifeWatchEnd=function() released=released+1 end
                    player.GetVelocity=function() return point(0,1,0) end
                    player.PCOKnifeContact=function(_,item,duration,subject)
                        if item==knife and subject==dummy and duration>0 and duration<=.30 then hits=hits+1; return true end
                    end
                    gamedataNPCHighLevelState={Relaxed='calm',Combat='combat'}
                    EAIAttitude={AIA_Hostile='hostile',AIA_Friendly='friendly'}
                    TargetSearchQuery,TargetingSet={new=function() return {} end},{Complete='complete',Frustum='frustum'}
                    TS_TargetPartInfo={GetComponent=function(part) return part end}
                    Game.GetTargetingSystem=function()
                        return {GetLookAtObject=function() return dummy end,GetTargetParts=function()
                            return true,{{GetEntity=function() return dummy end}}
                        end}
                    end
                    GameObject.GetAttitudeTowards=function() return 'hostile' end
                    frame(24)
                    check('28 equipped knife reserves only the rear target before contact',hits>=2 and fin.knifeWatch.target and fin.knifeWatch.target.actor==dummy)
                    state='combat'
                    frame(14)
                    check('28 combat gives back detection exactly once',not fin.knifeWatch.target and released==1)
                    state='calm'
                    local total=hits
                    frame(15)
                    check('28 standing in place does not renew stealth',hits==total and not fin.knifeWatch.target)
                    player.PCOKnifeContact,player.GetVelocity=reserve,velocity
                    Game.GetTargetingSystem,GameObject.GetAttitudeTowards,gamedataNPCHighLevelState=targeting,attitude,states
                    EAIAttitude,TargetSearchQuery,TargetingSet,TS_TargetPartInfo=nil,nil,nil,nil
                    frame(14)
                end
                stealthFrames()
            end
            do
                -- 27 : courir ne bouge pas la main. Seul son propre geste interdit le demi-tour.
                local gripWas,yWas,tipWas,refused=grip,y,rightTip.y,{}
                grip=true; frame(2)
                assert(fin.katana and fin.katana.knife)
                fin.katana.turn=function(_,_,_,blocked) refused[#refused+1]=blocked; return false end
                frame(2); refused={}
                for _=1,8 do y=y+.12; frame() end
                local running=#refused==8
                for _,b in ipairs(refused) do running=running and not b end
                check('27 the knife can be turned while V runs',running)
                refused={}
                for _=1,3 do rightTip.y=rightTip.y+.12; frame() end
                check('27 not in the middle of a swing',refused[#refused]==true)
                fin.katana.turn=nil
                grip,y,rightTip.y=gripWas,yWas,tipWas
                frame(3)
            end
            fin.turnKnife=savedTurn
            check('24 a knife gets its own short physical blade',has('event=katana_begin side=2 element=electric blade=knife')
                and lastMode==3 and sim.physxSync.right and lens[#lens]>.17 and lens[#lens]<.18)
            check('24 it never heats up',heated and heated.katana==nil and not heated.deployed[2] and not heated.canBurn)
            check('24 the game keeps its own knife guard',parried and not parried.deployed[2])
            check('24 it still marks walls',surfaced and surfaced.deployed[2] and surfaced.katana.weapon==knife)
            check('24 held by the grip with the shape of a knife',watched and watched.shape==Drop.KNIFE and not watched.throwing())
            thrown=9
            check('24 aiming a throw is not a drop',watched.throwing()==true)
            thrown=19
            check('26 nor is the throw itself',watched.throwing()==true)
            thrown=9; frame(1); thrown=2; frame(1)
            check('26 nor the hand opening just after the aim ends',watched.throwing()==true)
            frame(40)
            check('26 later on it is a drop again',not watched.throwing())
            do
                local tags,allowed={},true
                knife.WeaponHasTag=function(_,tag) return tags[tag]==true end
                MeleeTransition={CanThrowWeaponObject=function(owner,w) assert(owner==player and w==knife); return allowed end}
                check('26 a blade that cannot be thrown leaves the other trigger alone',not fin.throwHeld())
                tags.Throwable,allowed=true,false
                check('26 the game has not worked out its rights yet',not fin.throwHeld())
                allowed=true
                frame(40)
                check('26 a throwing knife owns the other trigger',fin.throwHeld()==true)
                allowed,fin.throwable=false,nil
                check('26 not when V cannot throw it',not fin.throwHeld())
                MeleeTransition,fin.throwable=nil,nil
            end
            local starts=countLog('event=finisher_double_thrust')
            thrown,distance=2,y+2.25
            poseLeft,poseRight=0,0
            leftRaw,rightRaw=point(-.18,y+.15,1.08),point(.18,y+.15,1.08)
            frame(4)
            for step=1,3 do
                leftRaw,rightRaw=point(-.18,y+.15+.06*step,1.08),point(.18,y+.15+.06*step,1.08)
                frame()
            end
            leftRaw,rightRaw=nil,nil
            frame(8)
            check('24 two fists forward start no sword combo',countLog('event=finisher_double_thrust')==starts and not protect)
            local dash,diveUpdate=nil,fin.airDive.update
            fin.airDive.update=function(d,ctx) dash=ctx; return diveUpdate(d,ctx) end
            frame(2)
            check('24 the trigger is left alone: no dash',dash and not dash.enabled and dash.weapon==nil and not dash.deployed[2])
            fin.airDive.update=diveUpdate
            -- Une taille au couteau touche un ennemi sans l'ébranler comme un sabre, et ne démembre pas un mort.
            do
                local impact=require('impact')
                local saved={Game.GetTargetingSystem,GameObject.GetAttitudeTowards,impact.hit,fin.impale.onCorpseContact,y}
                local touch,blows,cuts=true,{},0
                local subject=sim.enemy(981,1,0,{touch=true})
                local at=y
                subject.api.GetWorldPosition=function() return point(0,at+1,0) end
                EAIAttitude={AIA_Hostile='hostile',AIA_Friendly='friendly'}
                TargetSearchQuery,TargetingSet={new=function() return {} end},{Complete='complete',Frustum='frustum'}
                TS_TargetPartInfo={GetComponent=function(part) return part end}
                Game.GetTargetingSystem=function()
                    return {GetLookAtObject=function() return subject.api end,GetTargetParts=function()
                        return true,{{GetEntity=function() return subject.api end}}
                    end}
                end
                GameObject.GetAttitudeTowards=function() return 'hostile' end
                impact.hit=function(_,info) blows[#blows+1]=info.speed end
                fin.impale.onCorpseContact=function() cuts=cuts+1 end
                rightRaw=Game.VRPalmWorldPos(1); frame(6)
                rightTip.x=rightTip.x-.13; rightRaw=Game.VRPalmWorldPos(1); frame()
                check('24 a slash lands, lighter than a sword',#blows==1 and blows[1]>=impact.MIN_HIT_SPEED and blows[1]<impact.MEDIUM)
                subject.api.IsDead=function() return true end
                frame(8)
                rightTip.x=rightTip.x+.14; rightRaw=Game.VRPalmWorldPos(1); frame()
                check('24 a knife never cuts a limb off',cuts==0 and not has('event=katana_error'))
                rightTip.x=rightTip.x-.01; rightRaw=nil
                Game.GetTargetingSystem,GameObject.GetAttitudeTowards,impact.hit,fin.impale.onCorpseContact=unpack(saved,1,4)
                EAIAttitude,TargetSearchQuery,TargetingSet,TS_TargetPartInfo=nil,nil,nil,nil
                frame(2)
            end
            local before=#lens
            thrown=19
            frame(6)
            check('24 once thrown, the empty hand holds no blade',#lens==before and fin.katana==nil and not sim.physxSync.right)
            thrown=2
            frame(6)
            check('24 it works again when it is back',#lens>before and fin.katana~=nil and fin.katana.knife and not has('event=katana_error'))
            -- Ennemi tranquille, de dos : la même règle que le coup furtif du port.
            local calm=fin.katanaPen.deps.unaware
            gamedataNPCHighLevelState={Relaxed='relaxed'}
            local mood,seen,facing='relaxed',0,point(0,1,0)
            local victim={GetWorldPosition=function() return point(0,y+1,0) end,GetWorldForward=function() return facing end,
                GetHighLevelStateFromBlackboard=function() return mood end,GetDetectionPercentage=function() return seen end}
            local oldAttitude,oldEnum=GameObject.GetAttitudeTowards,EAIAttitude
            EAIAttitude={AIA_Hostile='hostile'}
            local attitude='hostile'
            GameObject.GetAttitudeTowards=function() return attitude end
            victim.IsCrowd,victim.IsBoss,victim.IsMaxTac=function()return false end,function()return false end,function()return false end
            check('24 a calm enemy stabbed from behind',calm(player,victim)==true)
            attitude='neutral'
            check('24 no silent takedown on neutral targets',not calm(player,victim))
            attitude='hostile'
            victim.IsCrowd=function()return true end
            check('24 no silent takedown on crowd NPCs',not calm(player,victim))
            victim.IsCrowd=function()return false end
            facing=point(0,-1,0)
            check('24 not from the front',not calm(player,victim))
            facing,seen=point(0,1,0),12
            check('24 not once he is getting suspicious',not calm(player,victim))
            seen,mood=0,'combat'
            check('24 nor once alerted',not calm(player,victim))
            GameObject.GetAttitudeTowards,EAIAttitude=oldAttitude,oldEnum
            gamedataNPCHighLevelState=nil
            active='knife'; frame(3)
            check('24 putting it away ends everything',fin.katana==nil and not sim.physxSync.right)
            fin.heat.update,fin.parry.update,fin.surface.update=heatUpdate,parryUpdate,surfaceUpdate
            fin.psm,fin.katanaDrop,fin.katanaRig,Game.GetBlackboardSystem=savedPsm,savedDrop,savedRig,boards
            gamedataItemType.Wea_Knife=nil
        end
        player.GetActiveWeapon,Game.VRPalmWorldPos,Game.PCOMantisPhysXSync=getWeapon,oldPalm,oldSync
        Game.VRMeleeTwoHandedActive=prevTwo
        Game.PCOMantisPhysXKatanaRig,Game.PCOMantisPhysXKatanaPose=nil,nil
        Game.VRBladeSweptContact=nativeSweep
        player.PCOKatanaContactGate,player.PCOMantisSetBladeBlood,player.PCOMantisCleanBladeBlood=nil,nil,nil
        active,installed,stored.combo_hits,player.pcoTestWeaponLeft=oldActive,oldImplant,wasHits,oldLeft
        gamedataItemType.Wea_Katana,stored.mantis_physx_blades=nil,oldPhys
        events.onInit()
        frame(5)
    end)()

    -- Réglage de diagnostic (simulateur) : impose un coup de grâce, lu au démarrage et journalisé.
    forced = nil
    stored.finisher_force_combo = 1
    events.onInit()
    check('the diagnostic finisher_force_combo setting is logged when active', has('event=finisher_force_combo name=clouage'))
    reset()
    start()
    check('the forced finisher is chosen even in the open', has('event=finisher_combo_selected name=clouage wall=false'))
    menu = true
    frame()
    menu = false
    do
        settings(true, nil, nil, {indicators=false})
        events.onInit()
        check('ring disabled persists on reload', stored.combat_indicators == 0)
        reset()
        local markerBefore = markerCalls
        start()
        check('a combo still starts with render projection and anchor disabled', protect and markerCalls == markerBefore)
        menu = true
        frame()
        menu = false
    end
    ;(function()
        local AirDive = require('air_dive')
        local new, locked, diving = AirDive.new, true, false
        local dashPress, renderedRight = false, nil
        Game.PCOMantisPose = function(_, _, right) renderedRight = right; return true end
        AirDive.new = function(deps)
            local dive = new(deps)
            dive.update = function(self, ctx)
                if dashPress and self.gripPressed[2] and ctx.deployed and ctx.deployed[2] then
                    dashPress, locked, diving = false, false, true
                    self.gripOwned[2] = true
                end
                return diving, locked and target or nil
            end
            return dive
        end
        events.onInit()
        AirDive.new = new
        settings(false, nil, nil, {indicators=true})
        frame(6)
        local card, lookups, removedBefore = widgets.PCOMantisFinisherCue, sim.inkLookups, removed
        frame(20)
        check('aucun pictogramme en vol',not (card and card.shown) and sim.inkLookups==lookups)
        locked, diving = false, true
        frame()
        locked, diving = true, false
        frame()
        check('aucune ancre stéréo pour les élans',not (card and card.shown) and sim.inkLookups==lookups)
        grip, triggers[2], velocities[2], dashPress = true, 1, point(0,-3,0), true
        frame()
        check('an aimed press with a simultaneous backward gesture goes to the dash before the blade can fold',
            diving and not dashPress and renderedRight == 1 and sim.physxEnabled == true)
        diving = false
        frame(8)
        check('the captured trigger cannot fold the blade after landing while still held', renderedRight == 1)
        grip, triggers[2], velocities[2] = false, 0, point(0,0,0)
        frame()
        sim.onAction(player,{GetName=function() return 'Dodge' end})
        triggers[2], velocities[2] = 1, point(3,0,0)
        frame(16)
        check('dash button protects a lateral motion until release',renderedRight==1)
        triggers[2],velocities[2]=0,point(0,0,0)
        frame(18)
        triggers[2], velocities[2] = 1, point(0,-3,0)
        frame(8)
        check('a new backward gesture after releasing the consumed trigger folds normally', renderedRight == 0)
        triggers[2], velocities[2] = 0, point(0,0,0)
    end)()
    db, DismembermentComponent, gameDismBodyPart, gameDismWoundType, SetVRHapticPulse = nil, nil, nil, nil, nil
    check('the journal reports 0.9.21 and no workspot segment', has('pco_mantis=0.9.21') and not has('finisher_segment'))
    -- Essai casque du 2 décembre : la part du module dans la chute d'images est distinguée en combo et hors combo.
    check('every 5 s and on combo transitions the journal gives frame times with combo state',
        has('event=frame_stats combo=true frames=') and has('event=frame_stats combo=false frames=')
        and has(' mean_ms=') and has(' max_ms=') and has(' mantis_mean_ms=') and has(' mantis_max_ms=')
        and has('weapon=mantis') and has('weapon=unarmed') and has('event=frame_spike'))
    events.onShutdown()
    Game.GetStaticEntitySystem, Game.GetWorkspotSystem, Game.GetStatPoolsSystem = nil, nil, nil
    gamedataStatPoolType, CreateForceRagdollEvent, CreateRagdollApplyImpulseEvent = nil, nil, nil
    WorldTransform.GetWorldPosition = previousGetWorldPosition
    TraceResult = priorTrace
    NewObject, GetVRSharedSlot = originalObject, originalShared
    Game.GetAllBlackboardDefs, Game.GetBlackboardSystem = originalDefs, originalBoards
    player.GetWorldPosition, player.HasFinisherAvailable = nil, nil
    Game.PCOMantisApproach, Game.VRBladeSweptContact, Game.PCOMantisFinisherContacts,
        Game.PCOMantisFinisherFrame, Game.VRMeleeRealTime = nil, nil, nil, nil, nil
    Game.PCOMantisBladeHold, Game.PCOMantisPhysXAvailable, Game.PCOMantisPhysXEnable,
        Game.PCOMantisPhysXSync, Game.PCOMantisPhysXPeople, Game.PCOMantisPhysXStats = nil, nil, nil, nil, nil, nil
    Game.VRInkLayer, Game.VRWorldMarkerScreenPoint, Game.VRWorldMarkerAnchor = nil,nil,nil
    Game.VRViewWorldPos, Game.VRViewWorldRot = nil,nil
    inkCanvas, inkRectangleWidget, inkTextWidget, inkEAnchor, Vector2, inkMargin, HDRColor = nil,nil,nil,nil,nil,nil,nil
    AttackInitContext, IAttack, TweakDBInterface, hitFlag, Game.GetDamageSystem = nil,nil,nil,nil,nil
    ImGui, gamedataNewPerkType, PlayerDevelopmentSystem, StatusEffectSystem, StatusEffectHelper, FinisherEndEvents = nil,nil,nil,nil,nil,nil
    EFocusOutlineType, EFocusForcedHighlightType, EPriority = nil,nil,nil
end

GameObject, GameObjectEffectHelper, FxResource, WorldTransform, WorldPosition, RPGManager = nil, nil, nil, nil, nil, nil
Game.GetFxSystem = nil
Game.VREntityComponentsOf, Game.VRSceneOwnsBody, Game.PCOMantisPose, Game.GetTransactionSystem = nil, nil, nil, nil
Game.VRComponentChangeResource = nil
TweakDBID = nil
ScriptedPuppet.GetActiveWeapon = normalWeapon
local queuedBeforeMissingNative = queued
GetVRSharedSlot, VRHandMotion, VRLobbyActive = nil, nil, nil
Game.VRHandMotion = nil
active = nil
dofile(path .. '/init.lua')
events.onInit()
release()
gesture(2, 1)
check('CET stays inactive if the port lacks a required native', queued == queuedBeforeMissingNative
    and has('event=startup ready=false animation=false tracking_lookup=game'))
check('no fault', not has('event=fault'))
print(string.format('Mantis runtime: %d checks passed', count))
