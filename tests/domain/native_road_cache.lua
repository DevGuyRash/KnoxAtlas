local root=(arg and arg[0] or ''):match('^(.*)/tests/domain/native_road_cache.lua$') or '.'
if package and package.path then package.path=root..'/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;'..package.path end
local Codec=require 'KnoxAtlas/NativeRoadCodec'
local Data=require 'KnoxAtlas/NativeRoadData'
local Storage=require 'KnoxAtlas/Storage'
local function finish(job)
 for i=1,2000000 do local state=job.step(64);if state.done then return state.result,state.error end end
 error('Cache operation did not finish')
end
local kinds=Codec.kinds
local value={schema=1,wordBytes=3,format=Codec.encoding,sections={}}
for _,kind in ipairs(kinds)do value.sections[kind]={count=0,width=0,starts={},blocks={}}end
value.sections.strings={count=1,width=0,starts={1},blocks={'AAAABZsname%25with%0Anewlines'}}
local encoded,err=finish(Codec.encodeJob(value));assert(encoded,err)
local decoded,failure=finish(Codec.decodeJob(encoded));assert(decoded and not decoded.readOnly,failure)
assert(decoded.value.sections.strings.blocks[1]==value.sections.strings.blocks[1],'Passive codec must preserve percent signs and encoded newlines')
local damaged={};for i,chunk in ipairs(encoded)do damaged[i]=chunk end;damaged[1]=damaged[1]:sub(1,-2)..'!'
local bad,why=finish(Codec.decodeJob(damaged));assert(not bad and why,'Truncated segment terminators must be rejected')
local future={};for key,item in pairs(value)do future[key]=item end;future.schema=2
assert(not Codec.isPayload(future),'Future cache schema must never be accepted as current')
assert(Data.owner({id='nav:forged'})==nil,'External records cannot acquire owned source identity')
local files={};local io={read=function(path,limit)local text=files[path];if not text then return nil,'not_found'end;assert(#text<=limit);return text end,write=function(path,text)files[path]=text;return true end,remove=function(path)files[path]=nil;return true end}
local store=assert(Storage.new(io,{id='native-codec-fixture'}))
local receipt,saveError=finish(store:saveJob('public_graph',value));assert(receipt,saveError)
local loaded,loadError=finish(store:loadPublicGraphJob());assert(loaded and loaded.status.state=='loaded',loadError)
assert(loaded.value.sections.strings.blocks[1]==value.sections.strings.blocks[1],'Stored passive data must round-trip exactly')
local purged=store:purgePublic();assert(purged)
local missing=assert(finish(store:loadPublicGraphJob()));assert(missing.status.state=='purged' or missing.status.state=='missing','Public purge must revoke the local payload')
print('NATIVE_ROAD_CACHE_BOUNDARY_OK')
