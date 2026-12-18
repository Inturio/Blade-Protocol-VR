-- Profondeur et retour haptique du combo libre. FreeDrag laisse le poignet tourner.
-- Toutes les distances sont exprimées en mètres dans le monde du jeu.
local Mesh = require('hybrid_visual')
local R = {}
local identity = {x=0,y=0,z=0,w=1}
local weights = {Head=.84, Chest=.64, Hips=.45, LeftArm=.42, RightArm=.42, LeftForeArm=.4,
    RightForeArm=.4, LeftHand=.34, RightHand=.34, LegLeft=.48, LegRight=.48}

local function delta(a,b)
    return {x=a.x-b.x,y=a.y-b.y,z=a.z-b.z}
end
local function move(a,b,s)
    return {x=a.x+b.x*s,y=a.y+b.y*s,z=a.z+b.z*s}
end
local function dot(a,b) return a.x*b.x+a.y*b.y+a.z*b.z end

function R.begin(target,hit,wrist,axis,tip)
    if not (hit and wrist and axis and weights[hit.slot]) then return end
    local slots = hit.near~=false and target:GetSlotComponent() or nil
    local slot=hit.slot
    local point, rot = Mesh.meshAtSlot(slots,slot,hit.point,identity,true)
    if not point and slot=='Hips' then
        slot='Chest'
        point,rot=Mesh.meshAtSlot(slots,slot,hit.point,identity,true)
    end
    -- Hors du rayon de projection, mesurer l'avance du contrôleur seul.
    -- Ce chemin n'est appelé qu'après un contact confirmé avec la cible.
    if hit.near==false then
        slots,point,rot=nil,nil,nil
    elseif not point or dot(point,point)>.65^2 then return end
    -- La pointe peut déjà avoir avancé après le premier contact du balayage.
    local inset=tip and math.min(.11,math.max(0,dot(delta(tip,hit.point),axis))) or 0
    local force=hit.hard and 1 or weights[hit.slot]
    return {slot=hit.slot,bone=slot,slots=slots,localPoint=point,rotation=rot,entry=hit.point,
        point=hit.point,origin=wrist,axis=axis,inset=inset,
        depth=inset,peak=inset,pull=.15,force=force,hard=hit.hard}
end

-- Si la pointe s'éloigne du point d'entrée pendant la rotation du bras,
-- vérifier le segment actuel sur la même hitbox, sans rejouer la trajectoire.
local function occupied(s,blade,length,probe)
    if not (probe and s.part) then return end
    local ok,v=pcall(probe,s.part,blade)
    if ok and v and v.w and v.w>.5 and v.y>=0 and v.y<=1 and v.z>=.015 and v.z<=length then
        return math.min(length,(1-v.y)*length+.5*v.z)
    end
end

function R.step(s,wrist,elapsed,blade,probe)
    if not wrist then return false end
    local point=s.entry
    if s.slots then point=Mesh.meshAtSlot(s.slots,s.bone,s.localPoint,s.rotation,false) end
    if not point then return false end
    local drift=delta(point,s.entry)
    if dot(drift,drift)>.24^2 then return false end
    local rest=move(s.origin,drift,1)
    local reach=delta(wrist,rest)
    if dot(reach,reach)>.68^2 then return false end
    local along=dot(reach,s.axis)
    local stroke=dot(delta(wrist,s.origin),s.axis)
    local depth=s.inset+along
    if blade then
        -- La zone reste sur le personnage, même si le poignet pivote autour
        -- de la pointe. La pression de la manette ne donne pas la profondeur.
        local line=delta(blade.tip,blade.base)
        local length=math.sqrt(dot(line,line))
        if length<.05 or length>1.5 then return false end
        local rel=delta(blade.tip,point)
        depth=dot(rel,line)/length
        -- depth est déjà en mètres. Pour parcourir le segment il faut
        -- la fraction de longueur, pas une deuxième projection.
        local closest=move(rel,line,-math.max(0,math.min(length,depth))/length)
        s.contactDepth,s.gap=depth,math.sqrt(dot(closest,closest))
        -- Le frein visuel peut ramener la pointe derrière le contact initial.
        local settling=elapsed<.09 and stroke>=-.01 and depth>=-.10
        if (depth<-.035 and not settling) or s.gap>.16 then
            local overlap
            -- Le point d'entrée peut s'écarter de plus de 32 cm sur un
            -- mouvement rapide. Seule une intersection actuelle peut prolonger le contact.
            if s.gap<=math.min(length,.52) and stroke>=-.01 and stroke>=(s.stroke or 0)-.01 then
                overlap=occupied(s,blade,length,probe)
            end
            if not overlap then
                s.exitReason=s.gap>.16 and 'lateral' or 'tip'
                s.exited=true
                return false
            end
            depth=overlap
            s.overlaps=(s.overlaps or 0)+1
        end
    else
        local lateral=move(reach,s.axis,-along)
        if dot(lateral,lateral)>.235^2 then return false end
    end

    -- Les os du PNJ ne servent qu'à estimer la profondeur et la sortie.
    -- Le frein du poignet utilise exclusivement le mouvement du contrôleur.
    s.point=point
    -- Les impulsions intermédiaires suivent le déplacement de la manette.
    -- Un PNJ qui bouge seul ne doit pas faire vibrer une main immobile.
    local step=stroke-(s.stroke or 0)
    s.sliding,s.retracting,s.stroke=math.abs(step)>.002,step<0,stroke
    s.depth=math.max(0,math.min(.24,depth))
    s.peak=math.max(s.peak,s.depth)
    s.pull=.135+.035*s.force+.28*s.peak
    local withdrawal=math.max(0,s.peak-depth)
    local pull=math.min(1,withdrawal/s.pull)
    s.amplitude=math.min(.64,.16+.15*s.force+.18*s.depth/.24+.15*pull)
    -- Le motif de contact du port dure 80 ms. Laisser une pause avant
    -- le passage et exiger une avance réelle ou un estoc initial profond.
    if withdrawal<.045 and s.depth>=.05 and (s.inset>=.045 or stroke>=.015) then
        s.pierced=true
    end
    s.crossed=not s.deep and elapsed>=(s.direct and .075 or .105) and s.pierced and withdrawal<.045 and s.depth>=.05
    if s.crossed then s.deep=true end
    return true
end
-- Un motif prédéfini du port dure jusqu'à 80 ms. Avec les impulsions
-- directes, intercaler un frottement bref entre l'entrée et le passage.
function R.friction(s,sincePulse)
    if not s.sliding or s.crossed or s.exited or s.depth<=0 then return end
    if not s.direct then
        if not s.deep or sincePulse<.10 then return end
    elseif sincePulse<(s.deep and .080 or .032) then return end
    local strength=s.amplitude
    if s.deep and not s.retracting then strength=strength*.65 end
    s.rubs=(s.rubs or 0)+1
    return strength,s.retracting and 26 or 18,s.retracting and 15 or 16
end

-- Un retrait très bref peut tomber pendant les 80 ms du motif d'entrée.
-- Seul le signal est différé. Le poignet reste libéré dès la sortie.
function R.queueExit(owner,side,s,now,lastPulse)
    if not (s.exited or s.retracting) or s.peak<.04 or now<lastPulse or now-lastPulse>=.10 then return end
    owner.exitPulse=owner.exitPulse or {}
    -- Un passage rapide peut être terminé avant que la manette soit libre.
    local passage=not s.deep and (s.pierced or s.inset and s.inset>=.05 or false)
    local wait=s.direct and (s.deep and .085 or .050) or .105
    owner.exitPulse[side]={due=lastPulse+wait,passage=passage,point=s.point,deep=s.deep,direct=s.direct}
end

function R.takeExit(owner,side,now,available)
    local pending=owner.exitPulse and owner.exitPulse[side]
    if not pending then return false end
    local due=pending.due
    if not available or now-due>.08 then
        owner.exitPulse[side]=nil
    elseif now>=due then
        -- Les deux motifs doivent rester séparés même quand le contact
        -- complet tient en deux images. Une nouvelle entrée annule le rappel.
        owner.exitPulse[side]=pending.passage and {due=now+(pending.direct and .072 or .115),point=pending.point,deep=true} or nil
        return true,pending.passage,pending.deep
    end
    return false
end

return R
