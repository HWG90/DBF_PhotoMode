-- Proton (LLL) reads the HUD font through the mod's own main bridge (host_native.open), never a
-- bridge named in font.lua: the 26251122 port retired hd2_nativeinfo_f6d3465944c1aea1 from port51/
-- and the Photo menu silently fell back to the stock font.
local factory=dofile('freecam/vendor/font.lua')
local saved_mod,saved_loadlib=mod,package.loadlib
package.loadlib=function(path)error('font.lua must not load a bridge by name: '..tostring(path))end
local FONT,ATLAS,MATERIAL='b56d2abac5d17df2','d1ebb991c79f934b','9f85b87d3ff20cbb'
local base,owner=0x140000000,0x1F0000000
local bytes={}
local function le32(v)return string.char(v%256,math.floor(v/256)%256,math.floor(v/65536)%256,math.floor(v/16777216)%256)end
local function put(address,s)for i=1,#s do bytes[address+i-1]=s:byte(i)end end
local function hash_bytes(hex)return le32(tonumber(hex:sub(9,16),16))..le32(tonumber(hex:sub(1,8),16))end
local function pointer_bytes(v)return le32(v%4294967296)..le32(math.floor(v/4294967296))end
-- game.dll with the HUD font globals and the code that loads them (no PE stamp, size or checksum is read):
-- mov rdi/rsi/rbx,[rip+disp32] at the 27243501 sites (26926980 is the same code 0x10 later).
put(base+0x3c,le32(0x100));put(base+0x100,'PE\0\0')
put(base+0x33121E8,hash_bytes(FONT));put(base+0x3312E68,hash_bytes(ATLAS));put(base+0x33611E8,pointer_bytes(owner));put(owner+24,hash_bytes(MATERIAL))
local function unhex(h)return(h:gsub('..',function(x)return string.char(tonumber(x,16))end))end
local function s32(v)if v<0 then v=v+4294967296 end;return le32(v)end
local CODE={{0x13a78e4,'488b3d',0x33121E8,'f3450f108ec4000000'},{0x13a78f4,'488b35',0x3312E68,'410f28cc450f28dcf30f590df5610401'},
 {0x13a78d0,'488b1d',0x33611E8,'440f28e6f3440f5925984e0401'}}
local function place_code(delta)
 for addr=base+0x13a6000,base+0x13a9fff do bytes[addr]=nil end
 for _,c in ipairs(CODE)do local at=c[1]+delta;put(base+at,unhex(c[2])..s32(c[3]-(at+7))..unhex(c[4]))end
end
place_code(0)
local IMAGE=0x356e000
local function read(address,count)
 local out={}
 for i=0,count-1 do
  local a=address+i;local b=bytes[a]
  -- Inside the image a byte nobody placed reads as zero (a readable page); outside it the bridge refuses.
  if not b then if a>=base and a<base+IMAGE then b=0 else error('Protected native read failed')end end
  out[#out+1]=string.char(b)
 end
 return table.concat(out)
end
local opened,refuse=0,nil
local host_native={library=function(name)error('font.lua asked for a bridge by name: '..name)end,
 open=function()opened=opened+1;if refuse then error(refuse)end;return{module_base=function(name)assert(name=='game.dll',name);return base end,read_memory=read}end}
local logged={}
mod={dir='C:/Mods/dbf_freecam',log=function(line)logged[#logged+1]=line end,require=function(rel)assert(rel=='src/host_native.lua','unexpected private import '..rel);return host_native end}
local sr={IdString64={from_hex=function(v)return v end},Application={can_get=function(kind,id)
 return kind=='font'and id==FONT or kind=='texture'and id==ATLAS or kind=='material'and id==MATERIAL end}}
-- 1. As the LLL runtime builds it: no memory handed in, the mod's log for refusals.
local font=factory.new(nil,nil,nil,nil,mod.log)
local d=assert(font.resolve(sr),'Proton resolves the HUD font through host_native.open()')
assert(d.font==FONT and d.atlas==ATLAS and d.material==MATERIAL,'HUD font triple read from game.dll')
assert(opened==1,'the main bridge is opened once')
assert(font.resolve(sr).font==FONT and opened==1,'later resolves reuse the opened bridge')
assert(#logged==0,'nothing is logged on success')
-- 2. A refused host keeps the stock font, says so once, and is not reopened every frame;
--    invalidate() (each Photo Mode open) retries.
refuse='War Journalist native bridge refused this host'
local refused=factory.new(nil,nil,nil,nil,mod.log);opened=0
assert(refused.resolve(sr)==nil and opened==1,'a refused bridge leaves the stock font')
for i=1,50 do assert(refused.resolve(sr)==nil)end
assert(opened==1,'a refused bridge is not reopened every frame')
assert(#logged==1 and logged[1]:find('stock font',1,true)and logged[1]:find(refuse,1,true),'the refusal is reported once with its reason: '..tostring(logged[1]))
refused.invalidate();refuse=nil
assert(refused.resolve(sr).font==FONT and opened==2,'the next Photo Mode open retries the bridge')
assert(#logged==1,'a recovered bridge adds no log line')
-- 3. Loading code that differs keeps the stock font: no unproven offsets are read.
bytes[base+0x13a78e4+7]=0x90
assert(factory.new(nil,nil,nil,nil,mod.log).resolve(sr)==nil,'changed loading code keeps the stock font')
-- 4. The 26926980 layout (the same code 0x10 later) and code moved within 0x1000 both resolve.
place_code(0x10)
assert(factory.new(nil,nil,nil,nil,mod.log).resolve(sr).font==FONT,'26926980 loading code resolves the HUD font')
place_code(0x230)
assert(factory.new(nil,nil,nil,nil,mod.log).resolve(sr).font==FONT,'loading code moved within 0x1000 resolves the HUD font')
place_code(0)
mod=saved_mod;package.loadlib=saved_loadlib
print('Proton HUD font: read through the main bridge by byte proof of its loading code, refusal reported once, retried on open passed')
