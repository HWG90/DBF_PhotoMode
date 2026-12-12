local factory=dofile('freecam/steam_hud.lua')
local function fixture()
 local f={scene=4,root=2000000,state=3000000,world={},visible=true,writes={},reads=0,toggle=0,toggles={}}
 local game=1048576
 local function u(n)return string.char(n%256,math.floor(n/256)%256,math.floor(n/65536)%256,math.floor(n/16777216)%256)end
 local function p(n)return u(n%4294967296)..u(math.floor(n/4294967296))end
 local signature='\072\131\236\040\068\139\001\076\139\209\065\139\192\069\139\200\131\224\239\065\131\201\016\132\210\068\015\068\200\068\137\009'
 local function read(at,n)
  f.reads=f.reads+1
  if f.unreadable then return nil end
  if at==game+60 then return u(128)end
  if at==game+128 then return'PE\0\0'end
  if at==game+128+8 then return u(0x6b071448)end
  if at==game+128+80 then return u(0x356e000)end
  if at>=game+0x14700d0-0x2000 and at<game+0x14700d0+0x1000 and n>=#signature then
   assert(n<=4096,'bridge reads at most 4096 bytes')
   local w=string.rep('\0',0x3000)
   if not f.bad_signature then
    local place=0x2000-(f.moved or 0)
    w=w:sub(1,place)..signature..w:sub(place+#signature+1)
    if f.twice then w=w:sub(1,0x1100)..signature..w:sub(0x1100+#signature+1)end
   end
   if f.cold_neighbour and at<game+0x14700d0-0xd0 then error('Protected native read failed')end
   local off=at-(game+0x14700d0-0x2000)
   return w:sub(off+1,off+n)
  end
  if at==game+0x2ec4730 then return p(f.state)end
  if at==game+0x300bdd0 then return p(f.root)end
  if at==f.state+0xae30c then return u(f.scene)end
  if at==f.root+0x29b96c then return f.uninitialized and'\0'or'\1'end
  if at==f.root+0x820+0xf0 then return p(f.bad_parent and f.root+0x260 or f.root+0x258)end
  if at==f.root+0x29b978+0x14a9b0+0xf0 then assert(f.scene==4,'The ship has no mission panel to read');return p(f.root+0x820)end
  if at==f.root+0x820 then return u(f.visible and 0x92 or 0x82)end
  if at==f.root+0x29b970 then return string.char(f.toggle)end
  error('Unexpected HUD read '..at..'/'..n)
 end
 local function write(widget,value)
  assert(widget==f.root+0x820 and(f.scene==4 or f.scene==3)and not f.bad_parent and not f.uninitialized,'Stale HUD write')
  f.writes[#f.writes+1]=value;f.visible=value
  if f.partial then f.partial=false;error('partial HUD write')end
 end
 f.memory={game=game,read=read}
 f.sr={Application={main_world=function()return f.world end}}
 local function toggler(root,expected,value)
  assert(root==f.root and(f.scene==3 or value==0)and f.toggle==expected,'Stale HUD toggle write')
  f.toggles[#f.toggles+1]=value;f.toggle=value
  if f.toggle_partial then f.toggle_partial=false;error('partial HUD toggle write')end
 end
 f.log={}
 f.new=function()return factory.new(f.sr,function(m)f.log[#f.log+1]=m end,f.memory,write,f.with_toggle and toggler or nil)end
 return f
end
local f=fixture();local h=f.new();assert(#f.writes==0 and not h.status().native_owned)
assert(h.set(true)and not f.visible and h.status().native_owned)
local reads=f.reads;for i=1,100 do assert(h.set(true))end;assert(f.reads==reads and #f.writes==1,'Settled intent repeats native work')
assert(h.tick(1));reads=f.reads;for i=1,100 do assert(h.tick(1.01))end;assert(f.reads==reads,'Bounded native owner checks were bypassed')
assert(h.set(false)and f.visible and #f.writes==2)
assert(h.release()and h.release())
-- Never overwrite a later native visibility writer or keep applying on a loop.
f=fixture();h=f.new();assert(h.set(true));f.visible=true;assert(h.tick(1)and h.status().foreign)
assert(h.set(true)and h.release()and f.visible and #f.writes==1)
-- Definitive scene/world retirement drops the old lease before any old address.
f=fixture();h=f.new();assert(h.set(true));f.scene=3;assert(h.release()and #f.writes==1)
f=fixture();h=f.new();assert(h.set(true));f.world={};assert(h.release()and #f.writes==1)
-- Unknown reads retain ownership and cleanup can be retried successfully.
f=fixture();h=f.new();assert(h.set(true));f.unreadable=true
assert(not h.release()and h.status().native_owned and h.status().pending_restore)
f.unreadable=false;assert(h.release()and f.visible and not h.status().pending_restore)
-- A partially applied native error is restored through the same owned entry.
f=fixture();h=f.new();f.partial=true;assert(not h.set(true));assert(f.visible and #f.writes==2 and not h.status().native_owned)
-- Refuse old bindings/parents before mutation.
f=fixture();f.bad_signature=true;assert(not pcall(f.new)and#f.writes==0)
f=fixture();f.moved=0x10;local moved=f.new();assert(moved)
f=fixture();f.moved=0x10;f.cold_neighbour=true;assert(f.new())
f=fixture();f.twice=true;assert(not pcall(f.new)and#f.writes==0)
f=fixture();h=f.new();f.bad_parent=true;assert(not h.set(true)and#f.writes==0)
-- The ship (scene 3): the same widget, gated on its own parent only; a ship without it has
-- no HUD to hide, and the scene is part of the lease.
f=fixture();f.scene=3;h=f.new();assert(h.set(true)and not f.visible and h.status().native_owned)
assert(h.tick(1)and h.set(false)and f.visible and #f.writes==2)
f=fixture();f.scene=3;f.bad_parent=true;h=f.new();assert(h.set(true)and not h.status().native_owned and#f.writes==0)
f=fixture();f.scene=3;h=f.new();assert(h.set(true));f.scene=4;assert(h.release()and #f.writes==1,'A scene change retires the ship lease')
-- The ship's game Toggle HUD byte: set from 0 and restored, never in a mission, never taken
-- over when the player already hid the HUD, and the player's own toggle-back stands.
f=fixture();f.scene=3;f.with_toggle=true;h=f.new();assert(h.set(true)and f.toggle==1 and not f.visible and h.status().toggle_owned)
assert(h.tick(1)and h.status().toggle_owned and h.release()and f.toggle==0 and f.visible and#f.toggles==2)
f=fixture();f.with_toggle=true;h=f.new();assert(h.set(true)and f.toggle==0 and#f.toggles==0 and h.release(),'Missions keep the widget hide only')
f=fixture();f.scene=3;f.with_toggle=true;f.toggle=1;h=f.new();assert(h.set(true)and not h.status().toggle_owned and h.release()and f.toggle==1 and#f.toggles==0)
f=fixture();f.scene=3;f.with_toggle=true;h=f.new();assert(h.set(true));f.toggle=0
assert(h.tick(1)and not h.status().toggle_owned and f.log[#f.log]:find('toggled back on',1,true))
assert(h.release()and f.toggle==0 and#f.toggles==1,'The player toggled it back: no restore write')
f=fixture();f.scene=3;f.with_toggle=true;h=f.new();f.toggle_partial=true;assert(not h.set(true));assert(f.toggle==0 and f.visible and#f.toggles==2,'A partial toggle write is restored')
f=fixture();f.scene=3;f.with_toggle=true;h=f.new();assert(h.set(true));f.scene=5;assert(h.tick(1)and h.status().toggle_owned and h.release()and f.toggle==0 and#f.toggles==2,'A scene change still restores the game HUD on the same root')
f=fixture();f.scene=3;f.with_toggle=true;h=f.new();assert(h.set(true));f.root=2100000;f.toggle=1;assert(h.release()and#f.toggles==1,'Never write through a replaced UI root')
-- Custom HUD values retain independent ownership and foreign values survive.
f=fixture();f.scene=5;h=f.new();local custom={hidden=false,opacity=.8,photo_hidden=false};DBFHUD=custom
assert(h.set(true)and custom.hidden and custom.opacity==0 and custom.photo_hidden)
custom.opacity=.6;assert(h.release()and not custom.hidden and custom.opacity==.6 and not custom.photo_hidden)
assert(not h.status().custom_owned and#f.writes==0);DBFHUD=nil
print('WJ gameplay HUD: exact build/parent gate, owned hide/restore, zero settled work, bounded checks, foreign state, retirement, unknown/partial cleanup and custom-HUD ownership, ship widget and game Toggle HUD byte passed')
