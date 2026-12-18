-- Essuyage du couteau. Toute la géométrie est dans le repère du corps du port.
-- Un contact valide est sur le plat et se déplace du talon vers la pointe.
local Wipe = {}
local function dot(a,b) return a.x*b.x+a.y*b.y+a.z*b.z end
local function sub(a,b) return {x=a.x-b.x,y=a.y-b.y,z=a.z-b.z} end
local function add(a,b,t) return {x=a.x+b.x*t,y=a.y+b.y*t,z=a.z+b.z*t} end
local function clamp(t) return math.max(0,math.min(1,t)) end
local function valid(a)
    return a and (a.w==nil or a.w>.5) and a.x and a.y and a.z
        and math.abs(a.x)<100 and math.abs(a.y)<100 and math.abs(a.z)<100
end

-- Points les plus proches des deux segments, bornes comprises.
local function contact(a,ab,scale,n,p,q,radius)
    if not (valid(p) and valid(q)) then return end
    local pq,pa=sub(q,p),sub(a,p)
    local f=dot(pq,pq)
    if f<.12^2 or f>.65^2 then return end
    local b,c,d=dot(ab,pq),dot(ab,pa),dot(pq,pa)
    local den=scale*f-b*b
    local s=den>1e-8 and clamp((b*d-c*f)/den) or .5
    local t=clamp((b*s+d)/f)
    s=clamp((b*t-c)/scale)
    local delta=sub(add(p,pq,t),add(a,ab,s))
    local gap=math.sqrt(dot(delta,delta))
    if gap>radius+.014 or gap<radius*.33 then return end
    local flat=dot(delta,n)/gap
    if math.abs(flat)<.65 then return end
    return flat<0 and 1 or 2,s,math.abs(radius-gap)
end

-- Côté gauche, côté droit. Les segments de la cuisse s'arrêtent au genou.
local limbs={{17,20,.065,'manche_g'},{18,21,.065,'manche_d'},{5,8,.096,'cuisse_g'},{6,9,.096,'cuisse_d'}}
function Wipe.new(bone,point,direction)
    if not (bone and point and direction) then return end
    return function(h,side,blade,now)
        local a,z=point(blade.base),point(blade.tip)
        local n=blade.flat and direction(blade.flat)
        if not (valid(a) and valid(z) and n and n.x and math.abs(dot(n,n)-1)<.05) then h.wipe=nil;return end
        local ab=sub(z,a)
        local scale=dot(ab,ab)
        if not (scale>.07^2 and scale<.28^2) then h.wipe=nil;return end
        local length=math.sqrt(scale)
        local face,s,tag,best
        for i,limb in ipairs(limbs) do
            -- La manche du bras porteur reste hors jeu même si son coude se replie sur la poignée.
            if i~=side then
                local f,t,e=contact(a,ab,scale,n,bone(limb[1]),bone(limb[2]),limb[3])
                if f and (not best or e<best) then face,s,tag,best=f,t,limb[4],e end
            end
        end
        local w=h.wipe
        if not face then
            if w and now-w.at>.07 then h.wipe=nil end
            return
        end
        if not w or now-w.at>.10 or w.tag~=tag then
            h.wipe={at=now,since=now,face=face,tag=tag,start=s,prev=s}
            return true
        end
        if w.face~=face or math.abs(s-w.prev)*length>.085 then w.done=true end
        w.prev,w.at=s,now
        if w.done then return true end
        w.start=math.min(w.start,s)
        local distance=(s-w.start)*length
        if now-w.since>=.07 and distance>=math.min(.065,length*.42) then
            w.done=true
            return true,face,tag,distance
        end
        return true
    end
end
return Wipe
