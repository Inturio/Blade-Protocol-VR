-- Même impulsion physique pour le bras libre et les bras natifs.
local Flick = {}
function Flick.speed(v)
    if v then
        local speed=math.sqrt(v.x*v.x+v.y*v.y+v.z*v.z)
        if speed<=12 then return speed end
    end
end
function Flick.advance(s,v,speed,dt,sensitivity)
    if not speed or speed<.20 or dt<=0 or dt>.10 then
        s.pause=s.pause+dt
        if not speed or s.pause>=.16 or dt>.10 then
            s.x,s.y,s.z,s.count,s.peak=0,0,0,0,0
        end
        return false
    end
    -- Intégrer le déplacement vectoriel évite de cumuler les allers-retours.
    s.pause=0
    s.x,s.y,s.z=(s.x or 0)+v.x*dt,(s.y or 0)+v.y*dt,(s.z or 0)+v.z*dt
    s.count=(s.count or 0)+1
    s.samples=(s.samples or 0)+1
    s.travel=math.sqrt(s.x*s.x+s.y*s.y+s.z*s.z)
    s.peak=math.max(s.peak,speed)
    s.bestPeak=math.max(s.bestPeak or 0,s.peak)
    s.bestTravel=math.max(s.bestTravel or 0,s.travel)
    local scale=1+(50-math.min(100,math.max(0,sensitivity or 50)))*.009
    return s.count>=2 and s.peak>=.48*scale and s.travel>=.105*scale
end
return Flick
