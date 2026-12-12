-- Current gameplay HUD visibility lease. The native widget/flags/setter are
-- independently qualified by the accepted DBF-ASS HUD adapter. No code patches,
-- widget allocation, guessed parent handles or writes outside the setter.
local M={}
local function word(s)
 assert(type(s)=='string'and#s>=4,'HUD word unavailable')
 local a,b,c,d=s:byte(1,4);return a+b*256+c*65536+d*16777216
end
function M.new(sr,log,memory,setter,toggler)
 log=log or function()end
 if not memory then memory=mod.require('src/host_native.lua').memory()end
 local game=assert(memory.game,'HUD module unavailable')
 local function read(at,n)
  assert(type(at)=='number'and at>=65536 and at<2^47 and n>=1 and n<=256,'HUD read bounds differ')
  local s=memory.read(at,n);assert(type(s)=='string'and#s==n,'HUD state unreadable');return s
 end
 local function p(at)
  local s=read(at,8);local value=word(s)+word(s:sub(5))*4294967296
  assert(value>=65536 and value<2^47 and value%8==0,'HUD owner pointer unavailable');return value
 end
 local pe=word(read(game+60,4));assert(pe>=64 and pe<1048576 and read(game+pe,4)=='PE\0\0','HUD PE header differs')
 assert(word(read(game+pe+80,4))>=0x1000000,'HUD game build unsupported')
 local signature='\072\131\236\040\068\139\001\076\139\209\065\139\192\069\139\200\131\224\239\065\131\201\016\132\210\068\015\068\200\068\137\009'
 -- The native bridge finds the setter itself (byte_proof.h); here the code only has to still be there: in place, or the
 -- one copy within 0x1000 of it (8.0.1 moved this block by -0x10). Two copies or none turn the HUD backend off.
 -- Whole pages (the bridge reads at most 4096 bytes, and one cold neighbour page must not hide the page that
 -- holds it), then the bytes across each page edge, so a copy on an edge is still seen. Each copy counted once.
 local low,high,seen,hits=game+0x14700d0-0x1000,game+0x14700d0+0x1000,{},0
 local function scan(from,count)
  local ok,s=pcall(memory.read,from,count)
  if not ok or type(s)~='string' then return end
  local at=1
  while true do
   local i=s:find(signature,at,true);if not i then break end
   local where=from+i-1
   if where>=low and where<=high and not seen[where] then seen[where]=true;hits=hits+1 end
   at=i+1
  end
 end
 local page=low-low%0x1000
 while page<high do scan(page,0x1000);scan(page+0x1000-#signature+1,2*#signature-2);page=page+0x1000 end
 assert(hits==1,'HUD visibility binding differs')
 if not setter then
  local open,why=package.loadlib(mod.require('src/host_native.lua').library('hd2_nativeinfo_5d19a385817c23b6.dll'),'luaopen_hd2_nativeinfo');assert(open,why)
  local native=open();assert(type(native.hud_visible)=='function'and type(native.hud_toggle)=='function','Typed HUD bridge unavailable')
  setter=function(widget,visible)assert(native.hud_visible(widget,visible and 1 or 0))end
  toggler=function(root,expected,value)assert(native.hud_toggle(expected,value,root)==value,'HUD toggle readback differs')end
 end
 local self={};local owned,toggled,custom,desired,foreign,pending,last_probe
 -- Scene 4 is a mission. Scene 3 is the ship: there the same widget answers the game's own
 -- Toggle HUD key (live HUD probe, 2026-10-25) and the mission panel does not exist, so only
 -- the widget's own parent is required, and a ship without it simply has no HUD to hide.
 local function identity()
  local state=p(game+0x2ec4730)
  local scene=word(read(state+0xae30c,4))
  if scene~=4 and scene~=3 then return nil end
  local root=p(game+0x300bdd0)
  if read(root+0x29b96c,1)~='\1'then return nil end
  local world=sr.Application.main_world();if world==nil then return nil end
  local widget=root+0x820
  if scene==3 then
   local s=read(widget+0xf0,8);if word(s)+word(s:sub(5))*4294967296~=root+0x258 then return nil end
  else
   local panel=root+0x29b978+0x14a9b0
   assert(p(widget+0xf0)==root+0x258 and p(panel+0xf0)==widget,'Gameplay HUD parent hierarchy differs')
  end
  return{root=root,widget=widget,state=state,world=world,scene=scene}
 end
 local function same(a,b)return a and b and a.scene==b.scene and a.root==b.root and a.widget==b.widget and a.state==b.state and a.world==b.world end
 local function visible(at)return math.floor(word(read(at,4))/16)%2==1 end
 -- On the ship the widget holds only part of the HUD; the rest follows the game's own Toggle
 -- HUD state, the byte its key flips (1 hides). Owned only when we set it from 0.
 local function toggle(at)return read(at.root+0x29b970,1):byte()end
 local function write(entry,value)
  entry.written=value -- A throwing native call can partially apply.
  setter(entry.identity.widget,value)
  assert(visible(entry.identity.widget)==value,'HUD visibility readback differs')
 end
 local function restore_custom()
  if not custom then return true end
  if rawget(_G,'DBFHUD')~=custom.hud then custom=nil;return true end
  local hud=custom.hud
  for _,name in ipairs({'hidden','opacity','photo_hidden'})do
   local entry=custom.fields[name]
   if entry and rawget(hud,name)==entry.written then
    if name=='photo_hidden'and type(custom.setter)=='function'and rawget(hud,'set_photo_hidden')==custom.setter then
     custom.setter(entry.before)
    end
    if rawget(hud,name)==entry.written then rawset(hud,name,entry.before)end
    custom.fields[name]=nil
   end
  end
  custom=nil;return true
 end
 local function release()
  local ok,why=pcall(function()
   if owned then
    local current=identity()
    if same(current,owned.identity)then
     if visible(current.widget)==owned.written then write(owned,owned.before)end
    end
    owned=nil
   end
   if toggled then
    -- Same UI root, any scene: a scene change must not leave the game's HUD switched off.
    local found,root=pcall(p,game+0x300bdd0)
    if found and root==toggled.root and toggle(toggled)==1 then toggler(root,1,0)end
    toggled=nil
   end
   restore_custom()
  end)
  pending=not ok
  if not ok then return false,tostring(why)end
  return true
 end
 function self.set(hidden)
  assert(type(hidden)=='boolean','HUD preference must be boolean')
  if pending then return false,'HUD restoration is pending'end
  if desired==hidden then return true end
  local released,reason=release();if not released then return false,reason end
  desired=hidden;foreign=nil;last_probe=nil
  if not hidden then return true end
  local ok,why=pcall(function()
   local current=identity()
   if current then
    owned={identity=current,before=visible(current.widget)}
    write(owned,false)
    -- A throwing native call can partially apply: own it before the write.
    if current.scene==3 and toggler and toggle(current)==0 then toggled={identity=current,root=current.root};toggler(current.root,0,1)end
   end
   local hud=rawget(_G,'DBFHUD')
   if type(hud)=='table'then
    custom={hud=hud,setter=rawget(hud,'set_photo_hidden'),fields={}}
    for name,value in pairs({hidden=true,opacity=0,photo_hidden=true})do
     custom.fields[name]={before=rawget(hud,name),written=value};rawset(hud,name,value)
    end
    if type(custom.setter)=='function'then custom.setter(true)end
   end
  end)
  if not ok then
   local restored,reason=release()
   if restored then desired=nil end
   return false,restored and tostring(why)or reason
  end
  return true
 end
 function self.tick(time)
  if pending then return false,'HUD restoration is pending'end
  if not(owned or toggled)or foreign then return true end
  assert(type(time)=='number'and time==time and time>=0,'HUD clock unavailable')
  if last_probe and time>=last_probe and time-last_probe<.2 then return true end
  last_probe=time
  local ok,why=pcall(function()
   local current=identity()
   -- Only the player's own toggle-back drops it; a scene change leaves it for release.
   if toggled and same(current,toggled.identity)and toggle(current)~=1 then
    toggled=nil;log('Game HUD toggled back on; leaving it as the player set it')
   end
   if not owned then return end
   if not same(current,owned.identity)then owned=nil;return end
   if visible(current.widget)~=owned.written then
    owned=nil;foreign=true;log('Gameplay HUD visibility changed; preserving its current owner')
   end
  end)
  if not ok then pending=true;return false,tostring(why)end
  return true
 end
 function self.release()
  local ok,why=release();if ok then desired,foreign,last_probe=nil,nil,nil end;return ok,why
 end
 function self.status()return{hidden=desired==true,native_owned=owned~=nil,toggle_owned=toggled~=nil,custom_owned=custom~=nil,pending_restore=pending==true,foreign=foreign==true}end
 return self
end
return M
