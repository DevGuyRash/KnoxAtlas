-- Session-only straight-line guidance. Never a path, arrival, or travel observation.
local Bearing={}
local function finite(n) return type(n)=="number" and n==n and n~=math.huge and n~=-math.huge end
local function atan2(y,x)
    if math.atan2 then return math.atan2(y,x) end
    if x>0 then return math.atan(y/x) end
    if x<0 then return math.atan(y/x)+(y>=0 and math.pi or -math.pi) end
    return y>0 and math.pi/2 or y<0 and -math.pi/2 or 0
end
function Bearing.valid(point,mapId)
    return type(point)=="table" and finite(point.x) and finite(point.y) and finite(point.z) and point.mapId==mapId
end
function Bearing.describe(target,position,positionMap)
    local out={name=target.name,floor=target.point.z,warning="Straight-line bearing only. Not a route; access is unknown."}
    if (positionMap or position and position.mapId) and (positionMap or position.mapId)~=target.point.mapId then out.warning="Player map differs from destination. "..out.warning;return out end
    if not position or not finite(position.x) or not finite(position.y) then out.warning="Player position unavailable. "..out.warning;return out end
    local dx,dy=target.point.x-position.x,target.point.y-position.y
    out.distanceTiles=math.sqrt(dx*dx+dy*dy)
    out.floorDelta=finite(position.z) and target.point.z-position.z or nil
    if out.distanceTiles>0 then
        out.degrees=(atan2(dy,dx)*180/math.pi+90)%360
        out.direction=({"N","NE","E","SE","S","SW","W","NW"})[math.floor((out.degrees+22.5)/45)%8+1]
    end
    return out
end
return Bearing
