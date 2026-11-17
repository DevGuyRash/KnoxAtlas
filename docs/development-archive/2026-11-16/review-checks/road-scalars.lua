package.path='./Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;'..package.path
local Data=require 'KnoxAtlas/NativeRoadData'
local Codec=require 'KnoxAtlas/NativeRoadCodec'
local Json=require 'KnoxAtlas/Json'
local store=require 'KnoxAtlas/NativeRoadCacheData/Metadata'
for i=1,store.partCount do
 local part=require('KnoxAtlas/NativeRoadCacheData/Part'..string.format('%02d',i))
 for _,kind in ipairs(Codec.kinds) do
  if part[kind] then
   store.sections[kind].blocks=store.sections[kind].blocks or {}
   for _,row in ipairs(part[kind]) do store.sections[kind].blocks[row[1]]=row[2] end
  end
 end
end
local key,binding={},{}
local scope={registeredZones=7,nativeKey=key,nativeBinding=binding}
local reader,token=Data.open(store,scope)
assert(reader.source().coverage.registeredZones==7)
reader.registeredZones(9);assert(reader.source().coverage.registeredZones==9)
assert(scope.registeredZones==7,'Reader metadata update must not mutate caller scope')
local before={number=reader.number(1),text=reader.text(1),point=reader.point(1),road=reader.road(1)}
local view=reader.source().roads[1]
local owner,id,kind,attest=Data.owner(view)
assert(owner==reader and id==1 and kind=='road' and attest(key)==binding)
assert(attest({})==nil and Data.owner({id='nav:forged'})==nil)
local beforeText=assert(Json.encode(before))
reader.clear()
local after={number=reader.number(1),text=reader.text(1),point=reader.point(1),road=reader.road(1)}
assert(Json.encode(after)==beforeText,'Clear must preserve exact decoded values')
assert(before.point~=after.point,'Clear must release memoized points')
assert(before.road~=after.road,'Clear must release memoized roads')
assert(token(key)==binding and token({})==nil)
print('PASS native road scalar cache clearing, metadata isolation, decode equivalence and scoped ownership')
