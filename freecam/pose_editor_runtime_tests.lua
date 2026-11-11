-- Pose editor runtime contracts: actual runtime, controller and core; engine mutation stays a double.
assert(_VERSION=='Lua 5.1'and not rawget(_G,'jit'),'Run in actual Lua 5.1')
DBF_PHOTO_SUBJECT_FIXTURE_ONLY=true;local subject_fixture=dofile('freecam/steam_subject_runtime_tests.lua');DBF_PHOTO_SUBJECT_FIXTURE_ONLY=nil
local E=dofile('freecam/pose_editor.lua')
-- The pose editor is an injected dependency, as in steam51.
local function fixture(extra)return subject_fixture(function(f,deps,sr)deps.pose_editor=E;if extra then extra(f,deps,sr)end end)end
local function near(a,b)for i=1,4 do if math.abs(a[i]-b[i])>1e-9 then return false end end;return true end
local function elbow(f)assert(f.runtime.handle.set('bone_group',3));assert(f.runtime.handle.set('bone',3))end -- Right arm / Elbow = node 70
do -- first edit resets and settles, later edits apply directly, one write per update
 local f=fixture();f.enable();f.select();elbow(f)
 assert(f.controls.bone_bend.disabled==false,'Frozen, selected: sliders live')
 assert(f.runtime.handle.set('bone_bend',45))
 f.step(.016,1);assert(f.subject.status().state~='posed','First edit waits for the reset to settle')
 f.settle();local s=f.subject.status();assert(s.state=='posed'and s.pose=='edited',s.message)
 assert(near(f.b.nodes[70].q,E.compose(f.original_b[70].q,45,0,0))and f.b.nodes[47].q[4]==1)
 local after_first=f.node_writes
 assert(f.runtime.handle.set('bone_bend',50));assert(f.runtime.handle.set('bone_bend',55));assert(f.runtime.handle.set('bone_twist',10))
 f.step(.016,1);assert(f.node_writes==after_first+1,'A burst of changes is one write per update')
 assert(near(f.b.nodes[70].q,E.compose(f.original_b[70].q,55,0,10)))
 assert(f.runtime.handle.set('bone',4));assert(f.runtime.handle.get('bone_bend')==0 and f.runtime.handle.get('bone_twist')==0,'Sliders follow the selected bone')
 assert(f.runtime.handle.set('bone',3));assert(f.runtime.handle.get('bone_bend')==55,'...and show its angles again')
 local w=f.node_writes;f.step(.016,1);assert(f.node_writes==w,'Slider sync is not an edit')
 assert(f.controls.bone_status.label:find('Right arm / Elbow',1,true),f.controls.bone_status.label)
 assert(f.action('subject_pose_stop'));f.restored();assert(f.runtime.handle.get('bone_bend')==0,'Reset pose clears edits')
end
do -- catalogue pose while editing rebases and clears; unfreeze keeps the working pose
 local f=fixture();f.enable();f.select();elbow(f)
 f.runtime.handle.set('bone_bend',30);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 assert(f.runtime.handle.set('subject_pose',2));f.settle();assert(f.subject.status().pose==f.subject.catalog[2].id,'Catalogue pose applies over edits')
 assert(f.runtime.handle.get('bone_bend')==0,'Rebase clears angles')
 f.runtime.handle.set('bone_bend',20);f.step(.016,1);assert(f.subject.status().pose=='edited')
 assert(f.runtime.handle.set('freeze_player',false)and f.rate==1);f.step(.016,1);assert(f.subject.status().state~='posed')
 assert(f.runtime.handle.get('bone_bend')==20,'Working pose survives an unfreeze')
 assert(f.runtime.handle.set('freeze_player',true));for _=1,3 do f.step(.016,1)end
 assert(f.action('bone_apply'));for _=1,3 do f.step(.016,1)end;assert(f.subject.status().pose=='edited','Apply edits brings it back')
 local base=dofile('freecam/assets/steam_subject_poses.lua').decode(f.subject.catalog[2].id).nodes[70].q
 assert(near(f.b.nodes[70].q,E.compose(base,20,0,0)),'Edits sit on the catalogue base')
 assert(f.action('subject_pose_stop'));f.restored()
end
do -- a weapon swap during bone editing (Discord 2026-11-09): the game re-places the weapon
 -- mount while frozen. The next edit put the pose into recovery, the bone rows vanished and
 -- Resume was refused, leaving the game frozen until Ctrl+Shift+F10.
 local messages={}
 local f=fixture(function(f)f.log=function(s)messages[#messages+1]=s end end);f.enable();f.select();elbow(f)
 local function logged(text)for _,m in ipairs(messages)do if m:find(text,1,true)then return true end end;return false end
 f.runtime.handle.set('bone_bend',30);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 f.b.nodes[33].p={9,9,9}
 assert(f.runtime.handle.set('bone_bend',40));f.step(.016,1)
 local s=f.subject.status();assert(s.state=='posed'and not s.pending,s.message)
 assert(near(f.b.nodes[70].q,E.compose(f.original_b[70].q,40,0,0))and f.b.nodes[33].p[1]==9,'The edit applies; the weapon mount stays where the game put it')
 assert(f.controls.bone_bend.disabled==false and f.controls.subject_recover.disabled==true,'The bone rows stay')
 assert(logged('attach_weapon'),'The log names the bone left to the game')
 assert(f.runtime.handle.set('freeze_player',false)and f.rate==1,'Resume runs time again')
 assert(f.b.nodes[70].q[4]==f.original_b[70].q[4]and f.b.mode=='position_and_rotation','The pose is released')
end
-- A bone edit the Helldiver cannot hold put the pose into recovery: the bone rows were switched
-- off, so the Windows build hid them and nothing could be undone (Discord, Devist8er, 2026-11-11:
-- "everything instantly freezes and takes away your ability to undo it", mostly with the hands).
-- A failed edit now recovers on the spot: the body is put back, or the pose given up when that
-- cannot be proven; the working edits and the rows stay, and the next change applies them again.
do -- a refused bone write: the pose is given up, the edits stay
 local messages={}
 local f=fixture(function(f)f.log=function(s)messages[#messages+1]=s end end);f.enable();f.select();elbow(f)
 local function logged(text)for _,m in ipairs(messages)do if m:find(text,1,true)then return true end end;return false end
 f.runtime.handle.set('bone_bend',30);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 f.fail_node=70
 assert(f.runtime.handle.set('bone_bend',40));f.step(.016,1)
 local s=f.subject.status();assert(not s.pending and s.state~='posed',s.message)
 assert(f.subject_calls.abandon==1 and f.b.mode=='position_and_rotation','The pose is given up: bone mode back')
 assert(f.controls.bone_bend.disabled==false and f.controls.bone_reset.disabled==false and f.controls.bone_reset_all.disabled==false,
  'The bone rows stay, so the edit can be undone')
 assert(f.runtime.handle.get('bone_bend')==40,'The working edits stay')
 assert(logged('Bone edit could not be held'),'The log says what happened')
 f.fail_node=nil
 assert(f.runtime.handle.set('bone_bend',50));f.step(.016,1);f.settle()
 s=f.subject.status();assert(s.state=='posed'and s.pose=='edited',s.message)
 assert(near(f.b.nodes[70].q,E.compose(f.original_b[70].q,50,0,0)),'The next change applies the edits again')
 assert(f.runtime.handle.set('freeze_player',false)and f.rate==1)
end
do -- the game put the body's own bone mode back: the body is restored, the edits stay
 local f=fixture();f.enable();f.select();elbow(f)
 f.runtime.handle.set('bone_bend',30);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 f.b.mode='position_and_rotation'
 assert(f.runtime.handle.set('bone_bend',40));f.step(.016,1)
 local s=f.subject.status();assert(not s.pending and s.state~='posed',s.message)
 f.restored();assert((f.subject_calls.abandon or 0)==0,'A provable restoration is not given up')
 assert(f.controls.bone_bend.disabled==false and f.runtime.handle.get('bone_bend')==40,'The rows and the edits stay')
 assert(f.runtime.handle.set('bone_bend',45));f.step(.016,1);f.settle()
 assert(f.subject.status().pose=='edited'and near(f.b.nodes[70].q,E.compose(f.original_b[70].q,45,0,0)),'The next change applies them again')
end
do -- subject retires mid-edit
 local f=fixture();f.enable();f.select();elbow(f)
 f.runtime.handle.set('bone_bend',30);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 f.b.alive=false;f.runtime.handle.set('bone_bend',40);f.step(.016,1)
 assert(f.subject.status().state=='retired'and f.runtime.handle.get('bone_bend')==40,'Refused apply keeps the working pose')
end
do -- not frozen: rows disabled; Reset edits holds the plain base
 local f=fixture();f.enable();f.select();elbow(f)
 assert(f.runtime.handle.set('freeze_player',false)and f.rate==1);f.step(.016,1);assert(f.controls.bone_bend.disabled==true)
 assert(f.runtime.handle.set('freeze_player',true));for _=1,3 do f.step(.016,1)end;assert(f.controls.bone_bend.disabled==false)
 f.runtime.handle.set('bone_bend',30);f.step(.016,1);f.settle();assert(f.action('bone_reset_all'));f.step(.016,1)
 assert(f.subject.status().pose=='edited'and near(f.b.nodes[70].q,f.original_b[70].q),'Reset edits holds the plain base')
 assert(f.action('subject_pose_stop'));f.restored()
end
do -- an explicit Refresh is a subject change: it clears the working pose
 local f=fixture();f.enable();f.select();elbow(f)
 f.runtime.handle.set('bone_bend',30);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 assert(f.runtime.handle.set('freeze_player',false)and f.rate==1);f.step(.016,1);assert(f.runtime.handle.get('bone_bend')==30)
 assert(f.action('subject_refresh'));assert(f.runtime.handle.get('bone_bend')==0,'Refresh clears edits')
end
do -- save, load, overwrite, delete through an injected store; save needs true zero
 local F=dofile('freecam/pose_files.lua');local files={}
 local fs={open=function(p,m)if m=='rb'then local c=files[p];if c==nil then return nil end;return{read=function()return c end,close=function()end}end;local b={};return{write=function(_,s)b[#b+1]=s;return true end,close=function()files[p]=table.concat(b);return true end}end,
  rename=function(a,b)files[b]=files[a];files[a]=nil;return true end,remove=function(p)files[p]=nil;return true end}
 local f=fixture(function(f,deps)deps.pose_files={storage=function()return F.storage('C:/cfg',fs)end}end)
 f.enable();f.select();elbow(f)
 assert(f.runtime.handle.set('freeze_player',false)and f.rate==1);f.step(.016,1)
 assert(select(2,f.action('pose_save_new'))=='Freeze Action first','save needs true zero')
 assert(f.runtime.handle.set('freeze_player',true));for _=1,3 do f.step(.016,1)end
 assert(f.action('pose_save_new'));assert(files['C:/cfg/wj-pose-01.txt']and F.decode(files['C:/cfg/wj-pose-01.txt']).label=='Snapshot')
 assert(f.controls.pose_file.choices[1]=='01 — Snapshot',tostring(f.controls.pose_file.choices[1]))
 f.runtime.handle.set('bone_bend',30);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 assert(f.action('pose_save_new'));assert(F.decode(files['C:/cfg/wj-pose-02.txt']).label=='Snapshot edits')
 assert(f.action('subject_pose_stop'));f.restored()
 assert(f.runtime.handle.set('pose_file',2));assert(f.action('pose_load'));f.settle()
 assert(f.subject.status().pose=='edited'and near(f.b.nodes[70].q,E.compose(f.original_b[70].q,30,0,0)),'Loaded pose is applied')
 assert(f.runtime.handle.get('bone_bend')==0,'Loaded pose is the new base')
 assert(f.action('pose_overwrite')and F.decode(files['C:/cfg/wj-pose-02.txt']).label=='Snapshot edits')
 assert(f.action('pose_delete')and files['C:/cfg/wj-pose-02.txt']==nil and #f.controls.pose_file.choices==1)
 assert(f.action('subject_pose_stop'));f.restored()
end
do -- preview discarded on bone change
 local f=fixture();f.enable();f.select();elbow(f)
 f.runtime.handle.set('bone_bend',10);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 assert(f.menu.actions.bone_adjust({bone_bend=40}));assert(f.runtime.handle.get('bone_bend')==40,'A preview reads back through the handle')
 assert(f.runtime.handle.set('bone',4))
 f.step(.016,1);assert(near(f.b.nodes[70].q,E.compose(f.original_b[70].q,10,0,0)),'Preview never reached the old bone after the change')
 assert(f.runtime.handle.set('bone',3));assert(f.runtime.handle.get('bone_bend')==10)
 assert(f.menu.actions.bone_adjust({bone_bend=25}));f.step(.016,1);assert(near(f.b.nodes[70].q,E.compose(f.original_b[70].q,25,0,0)),'Previews apply live')
 assert(f.menu.actions.bone_adjust(nil,true));assert(f.runtime.handle.get('bone_bend')==25,'Release commits the slider once')
 assert(f.action('subject_pose_stop'));f.restored()
end
do -- marker: ring at the selected bone while shown; hidden by the toggle or a failed read
 -- The base fixture stubs the gizmo module; the marker needs its numeric projection.
 local f=fixture(function(f,deps)deps.pose_marker=dofile('freecam/pose_marker.lua');deps.gizmos=deps.gizmos or{new=function()return{update=function()end,cancel=function()end,draw=function()end,tick=function()return false end}end};deps.gizmos.project=dofile('freecam/photo_light_gizmos.lua').project end)
 f.enable();f.select();elbow(f)
 assert(f.menu.prepare_bone_marker and f.menu.bone_marker,'Runtime installs the marker on the menu')
 local seen;local update=f.menu.bone_marker.update
 f.menu.bone_marker.update=function(frame,...)seen=frame;return update(frame,...)end
 local ahead;f.subject.node_frame=function(index)
  if not f.b.alive then return nil,'Selected subject retired'end
  if not ahead then return{position={0,0,0},rotation={0,0,0,1}}end;return{position={ahead[1],ahead[2],ahead[3]+index/1000},rotation={0,0,0,1}}
 end
 local function drawn()f.menu.prepare_bone_marker(1920,1080,true,false);local cmds={};f.menu.bone_marker.draw(cmds);local n=0;for _,c in ipairs(cmds)do if c.ui_role=='bone_marker'and c.bone==70 then n=n+1 end end;return n end
 drawn();assert(seen and seen.position and seen.forward,'The marker projects with the Photo Mode camera frame')
 ahead={};for i=1,3 do ahead[i]=seen.position[i]+seen.forward[i]*5 end
 assert(drawn()==1,'Marker drawn for the selected bone in front of the camera')
 assert(f.runtime.handle.set('bone_marker',false));assert(drawn()==0,'Toggle off hides it');assert(f.runtime.handle.set('bone_marker',true))
 assert(drawn()==1);f.b.alive=false;assert(drawn()==0,'A failed read hides it without an error')
end
do -- Freeze skeleton hold (bone transfer lease) active: the first edit still takes the reset path
 local f=fixture();f.enable();f.select();elbow(f)
 assert(f.subject.hold_bone_transfer());assert(f.subject.status().pose=='freeze-bone-trial')
 assert(f.runtime.handle.set('bone_bend',45));f.step(.016,1);f.settle()
 local s=f.subject.status();assert(s.state=='posed'and s.pose=='edited',tostring(s.state)..' '..tostring(s.message))
 assert(near(f.b.nodes[70].q,E.compose(f.original_b[70].q,45,0,0)))
 -- The hold engaging again after an unfreeze is not a catalogue pose: edits stay.
 assert(f.runtime.handle.set('freeze_player',false)and f.rate==1);f.step(.016,1)
 assert(f.runtime.handle.set('freeze_player',true));for _=1,3 do f.step(.016,1)end
 assert(f.subject.refresh());assert(f.subject.select('Helldiver B'));assert(f.subject.hold_bone_transfer())
 f.step(.016,1);assert(f.runtime.handle.get('bone_bend')==45,'Transfer hold must not rebase the editor')
 assert(f.action('bone_apply'));for _=1,3 do f.step(.016,1)end;assert(f.subject.status().pose=='edited','Apply edits over the transfer hold')
 assert(f.action('subject_pose_stop'));f.restored()
end
do -- marker gestures: R drag previews Bend/Swing and commits on release, wheel aims along depth
 local f=fixture(function(f,deps)deps.pose_marker=dofile('freecam/pose_marker.lua');deps.gizmos=deps.gizmos or{new=function()return{update=function()end,cancel=function()end,draw=function()end,tick=function()return false end}end};deps.gizmos.project=dofile('freecam/photo_light_gizmos.lua').project end)
 f.enable();f.select();elbow(f)
 local seen;local update=f.menu.bone_marker.update
 f.menu.bone_marker.update=function(frame,...)seen=frame;return update(frame,...)end
 -- Bones spread along the camera's right vector (across the view), 0.2 m apart, five metres ahead.
 local ahead;f.subject.node_frame=function(index)if not ahead then return{position={0,0,0},rotation={0,0,0,1}}end;local k=(index-70)*.2;return{position={ahead[1]+seen.right[1]*k,ahead[2]+seen.right[2]*k,ahead[3]+seen.right[3]*k},rotation={0,0,0,1}}end
 local function ring()f.menu.prepare_bone_marker(1920,1080,true,false);local cmds={};f.menu.bone_marker.draw(cmds);for _,c in ipairs(cmds)do if c.ui_role=='bone_marker'and c.bone==70 then return c.x+c.w/2,c.y+c.h/2 end end end
 ring();ahead={};for i=1,3 do ahead[i]=seen.position[i]+seen.forward[i]*5 end
 local x,y=ring();assert(x,'Ring visible')
 f.runtime.handle.set('bone_bend',10);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 local keys={};local function down(k)return keys[k]or false end
 local m=f.menu.bone_marker
 keys[2]=true;assert(m.tick({x=x,y=y,click=false},down,nil,false)==true,'Right press on the selected ring starts a rotate')
 assert(m.tick({x=x+192,y=y+108,click=false},down,nil,false)==true)
 assert(f.runtime.handle.get('bone_bend')==-2 and f.runtime.handle.get('bone_swing')==-9,'R drag previews Bend and Swing like yaw and pitch')
 f.step(.016,1);assert(not near(f.b.nodes[70].q,E.compose(f.original_b[70].q,10,0,0)),'Preview applied live')
 keys[2]=false;m.tick({x=x+192,y=y+108,click=false},down,nil,false);assert(f.runtime.handle.get('bone_bend')==-2,'Release commits the sliders')
 local shoulder=f.b.nodes[68].q
 assert(m.tick({x=x,y=y,click=false,wheel=120},down,nil,false)==true,'Wheel over the ring aims it deeper');f.step(.016,1)
 local p,o=f.b.nodes[70].p,f.original_b[70].p;for i=1,3 do assert(p[i]==o[i],'The Elbow stays on its joint')end
 assert(not near(f.b.nodes[68].q,shoulder),'One notch turns the Shoulder, the Elbow\'s parent')
 assert(m.tick({x=x+300,y=y+300,click=true},down,nil,false)==false,'A press away from every ring is not captured')
 assert(f.action('subject_pose_stop'));f.restored()
end
do -- F1: after the subject retires, Refresh and Select with nothing selected keep the working pose
 local f=fixture();f.enable();f.select();elbow(f)
 f.runtime.handle.set('bone_bend',40);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 f.b.alive=false;f.runtime.handle.set('bone_bend',45);f.step(.016,1);assert(f.subject.status().state=='retired')
 -- The double keeps the retired body's nodes; a Helldiver that comes back is a fresh body.
 for i=1,107 do local o=f.original_b[i];f.b.nodes[i]={p={o.p[1],o.p[2],o.p[3]},q={o.q[1],o.q[2],o.q[3],o.q[4]},s={o.s[1],o.s[2],o.s[3]}}end;f.b.mode='position_and_rotation'
 f.b.alive=true;local listed=f.discoveries
 assert(f.action('subject_refresh'));assert(f.runtime.handle.get('bone_bend')==45,'Refresh with nothing selected keeps the working pose')
 assert(f.action('subject_select_2'));assert(f.runtime.handle.get('bone_bend')==45,'Selecting when nothing was selected keeps it too')
 assert(f.action('bone_apply'));for _=1,3 do f.step(.016,1)end
 assert(f.subject.status().pose=='edited'and near(f.b.nodes[70].q,E.compose(f.original_b[70].q,45,0,0)),'Apply edits lands on the chosen Helldiver')
 assert(f.discoveries==listed+1,'No hidden automatic re-select: only the explicit Refresh listed subjects')
 assert(f.action('subject_pose_stop'));f.restored()
end
-- The Helldiver Photo Mode selects on open: kept edits go back on it (identities are new each open).
local function selected_body(f)local s=f.subject.status().selected;if s=='Helldiver B'then return f.b,f.original_b end;assert(s=='Helldiver A',tostring(s));return f.a,f.original_a end
do -- F2: reopening Photo Mode keeps the bone edits and applies them again, and rescans pose files
 -- (user 2026-11-02: "remember the pose even if the menu closes and reopens to preserve work")
 local F=dofile('freecam/pose_files.lua');local files={}
 local fs={open=function(p,m)if m=='rb'then local c=files[p];if c==nil then return nil end;return{read=function()return c end,close=function()end}end;local b={};return{write=function(_,s)b[#b+1]=s;return true end,close=function()files[p]=table.concat(b);return true end}end,
  rename=function(a,b)files[b]=files[a];files[a]=nil;return true end,remove=function(p)files[p]=nil;return true end}
 local f=fixture(function(f,deps)deps.pose_files={storage=function()return F.storage('C:/cfg',fs)end}end)
 f.enable();f.select();elbow(f)
 f.runtime.handle.set('bone_bend',30);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 assert(f.runtime.close(true));f.restored()
 local fr={full_body=true,nodes={}};for i=8,92 do fr.nodes[i]=f.original_b[i]end
 files['C:/cfg/wj-pose-07.txt']=F.encode(fr,{label='Dropped in',source='file'})
 f.open()
 assert(f.runtime.handle.get('bone_bend')==30,'Reopen keeps the edits')
 assert(f.controls.pose_file.choices[1]=='07 — Dropped in',tostring(f.controls.pose_file.choices[1]))
 f.step(.016,1);f.settle()
 local s=f.subject.status();assert(s.pose=='edited','Kept edits apply again on reopen: '..tostring(s.pose)..' '..tostring(s.message))
 local body,original=selected_body(f)
 assert(near(body.nodes[70].q,E.compose(original[70].q,30,0,0)),'The kept edits are back on the Helldiver')
 assert(f.action('subject_pose_stop'));f.restored()
end
do -- closing while the first edit settles still brings it back on reopen
 local f=fixture();f.enable();f.select();elbow(f)
 f.runtime.handle.set('bone_bend',25);f.step(.016,1);assert(f.subject.status().state~='posed','First edit still settling')
 assert(f.runtime.close(true));f.restored()
 f.open();f.step(.016,1);f.settle()
 local body,original=selected_body(f)
 assert(f.subject.status().pose=='edited'and near(body.nodes[70].q,E.compose(original[70].q,25,0,0)),'The unsettled edit is kept')
 assert(f.action('subject_pose_stop'));f.restored()
end
do -- reopening with no edits left starts clean: nothing is applied
 local f=fixture();f.enable();f.select();elbow(f)
 f.runtime.handle.set('bone_bend',30);f.step(.016,1);f.settle();assert(f.action('bone_reset_all'));f.step(.016,1)
 assert(f.runtime.close(true));f.restored()
 f.open();for _=1,4 do f.step(.016,1)end
 assert(f.subject.status().state~='posed'and f.runtime.handle.get('bone_bend')==0,'No edits: nothing to bring back')
 f.restored()
end
do -- F3: a continuous first drag applies with a single reset and lands the last value
 local f=fixture();f.enable();f.select();elbow(f)
 local resets=f.subject_calls.reset or 0
 for i=1,6 do f.runtime.handle.set('bone_bend',10+i);f.step(.016,1)end
 assert(f.subject.status().pose=='edited'and near(f.b.nodes[70].q,E.compose(f.original_b[70].q,16,0,0)),'The drag applies while it continues and the last value lands')
 assert((f.subject_calls.reset or 0)==resets+1,'One reset for the whole first drag, got '..tostring((f.subject_calls.reset or 0)-resets))
 assert(f.action('subject_pose_stop'));f.restored()
end
do -- group markers: one ring per bone, click selects, left drag aims the parent bone at the pointer
 local f=fixture(function(f,deps)deps.pose_marker=dofile('freecam/pose_marker.lua');deps.gizmos=deps.gizmos or{new=function()return{update=function()end,cancel=function()end,draw=function()end,tick=function()return false end}end};deps.gizmos.project=dofile('freecam/photo_light_gizmos.lua').project end)
 f.enable();f.select();elbow(f)
 local seen;local update=f.menu.bone_marker.update
 f.menu.bone_marker.update=function(frame,...)seen=frame;return update(frame,...)end
 local ahead
 -- Bones spread along the camera's right vector, 0.2 m apart, five metres ahead.
 f.subject.node_frame=function(index)if not ahead then return{position={0,0,0},rotation={0,0,0,1}}end;local k=(index-70)*.2;return{position={ahead[1]+seen.right[1]*k,ahead[2]+seen.right[2]*k,ahead[3]+seen.right[3]*k},rotation={0,0,0,1}}end
 local function rings()f.menu.prepare_bone_marker(1920,1080,true,false);local cmds={};f.menu.bone_marker.draw(cmds);local out={};for _,c in ipairs(cmds)do if c.ui_role=='bone_marker'then out[c.bone]={x=c.x+c.w/2,y=c.y+c.h/2,white=c.c[1]==255 and c.c[2]==255}end end;return out end
 rings();ahead={};for i=1,3 do ahead[i]=seen.position[i]+seen.forward[i]*5 end
 local r=rings();local count=0;for _ in pairs(r)do count=count+1 end
 assert(count==7 and r[70].white and not r[72].white,'Seven Right arm rings, Elbow white')
 local keys={};local function down(k)return keys[k]or false end;local m=f.menu.bone_marker
 assert(m.tick({x=r[72].x,y=r[72].y,click=true},down,nil,false)==true);m.tick({x=r[72].x,y=r[72].y,click=false},down,nil,false)
 assert(f.runtime.handle.get('bone')==4,'Clicking the Hand ring selects it');r=rings();assert(r[72].white and not r[70].white)
 f.runtime.handle.set('bone_bend',5);f.step(.016,1);f.settle();assert(f.subject.status().pose=='edited')
 -- Left drag on the Hand ring aims the Elbow (its parent) at the pointer: the hand follows, nothing moves in space.
 local before=f.b.nodes[70].q;local writes=f.node_writes
 assert(m.tick({x=r[72].x,y=r[72].y,click=true},down,nil,false)==true);m.tick({x=r[72].x,y=r[72].y+108,click=true},down,nil,false);f.step(.016,1)
 assert(f.node_writes==writes+1 and not near(f.b.nodes[70].q,before),'The parent bone rotated in one write')
 local p,o=f.b.nodes[72].p,f.original_b[72].p;for i=1,3 do assert(p[i]==o[i],'No offset: the hand keeps its joint')end
 -- The stub reports identity world rotations, so the elbow's new rotation is the aim itself: it must
 -- send the bone (0.4 m along camera right) toward the pointer, 108 px up the screen at the ring's depth.
 local scale=(r[72].x-r[70].x)/.4;local dz=108/scale
 local w=E.rotate(f.b.nodes[70].q,{seen.right[1]*.4,seen.right[2]*.4,seen.right[3]*.4})
 local d={seen.right[1]*.4+seen.up[1]*dz,seen.right[2]*.4+seen.up[2]*dz,seen.right[3]*.4+seen.up[3]*dz}
 local n=math.sqrt(d[1]^2+d[2]^2+d[3]^2);local l=math.sqrt(w[1]^2+w[2]^2+w[3]^2)
 for i=1,3 do assert(math.abs(w[i]/l-d[i]/n)<1e-6,'The hand points at the pointer')end;assert(math.abs(l-.4)<1e-9,'Bone length kept')
 m.tick({x=r[72].x,y=r[72].y+108,click=false},down,nil,false)
 -- The Clavicle hangs from the Chest, outside the Right arm group: its ring selects but never drags the chest.
 assert(m.tick({x=r[66].x,y=r[66].y,click=true},down,nil,false)==true);m.tick({x=r[66].x,y=r[66].y,click=false},down,nil,false)
 r=rings();assert(r[66].white,'Clavicle selected')
 local chest=f.b.nodes[29].q;writes=f.node_writes
 assert(m.tick({x=r[66].x,y=r[66].y,click=true},down,nil,false)==true);m.tick({x=r[66].x+60,y=r[66].y,click=true},down,nil,false);f.step(.016,1)
 assert(f.node_writes==writes and near(f.b.nodes[29].q,chest),'Refused: nothing applied, the chest untouched')
 m.tick({x=r[66].x+60,y=r[66].y,click=false},down,nil,false)
 assert(f.action('subject_pose_stop'));f.restored()
end
do -- hover-pack Freeze (time at 1e-14): bone edits and snapshots work as at true zero
 local F=dofile('freecam/pose_files.lua');local files={}
 local fs={open=function(p,m)if m=='rb'then local c=files[p];if c==nil then return nil end;return{read=function()return c end,close=function()end}end;local b={};return{write=function(_,s)b[#b+1]=s;return true end,close=function()files[p]=table.concat(b);return true end}end,
  rename=function(a,b)files[b]=files[a];files[a]=nil;return true end,remove=function(p)files[p]=nil;return true end}
 local f=fixture(function(f,deps)
  deps.engine_time_only=true;deps.freeze_rate=function()return 1e-14 end
  deps.pose_files={storage=function()return F.storage('C:/cfg',fs)end}
 end)
 f.enable();f.select();elbow(f);assert(f.rate==1e-14)
 assert(f.controls.bone_bend.disabled==false,'Sliders are live under the hover-pack Freeze')
 assert(f.action('pose_save_new'),'A snapshot saves under the hover-pack Freeze')
 assert(f.runtime.handle.set('bone_bend',45));f.step(.016,1);f.settle()
 local s=f.subject.status();assert(s.state=='posed'and s.pose=='edited',s.message)
 assert(near(f.b.nodes[70].q,E.compose(f.original_b[70].q,45,0,0)),'The edit reaches the bone')
 assert(f.action('subject_pose_stop'));f.restored()
end
do -- All-Bones mode: the whole skeleton first; a click opens that bone's group; a click away shows all again
 local f=fixture(function(f,deps)deps.pose_marker=dofile('freecam/pose_marker.lua');deps.gizmos=deps.gizmos or{new=function()return{update=function()end,cancel=function()end,draw=function()end,tick=function()return false end}end};deps.gizmos.project=dofile('freecam/photo_light_gizmos.lua').project end)
 f.enable();f.select()
 assert(f.controls.bone_all and f.runtime.handle.get('bone_all')==true,'All-Bones mode has a row and is on by default')
 local seen;local update=f.menu.bone_marker.update
 f.menu.bone_marker.update=function(frame,...)seen=frame or seen;return update(frame,...)end
 local ahead;local reads={}
 -- Bones spread along the camera's right vector, 10 cm apart per node, ten metres ahead.
 f.subject.node_frame=function(index)
  if not f.b.alive then return nil,'Selected subject retired'end
  reads[index]=(reads[index]or 0)+1
  if not ahead then return{position={0,0,0},rotation={0,0,0,1}}end
  local k=(index-50)*.1;return{position={ahead[1]+seen.right[1]*k,ahead[2]+seen.right[2]*k,ahead[3]+seen.right[3]*k},rotation={0,0,0,1}}
 end
 local function rings()
  f.menu.prepare_bone_marker(1920,1080,true,false);local cmds={};f.menu.bone_marker.draw(cmds);local out,count={},0
  for _,c in ipairs(cmds)do if c.ui_role=='bone_marker'then out[c.bone]={x=c.x+c.w/2,y=c.y+c.h/2,w=c.w,white=c.c[1]==255 and c.c[2]==255};count=count+1 end end
  return out,count
 end
 rings();ahead={};for i=1,3 do ahead[i]=seen.position[i]+seen.forward[i]*10 end
 local total=0;for _,g in ipairs(E.GROUPS)do total=total+#g.bones end
 reads={};local r,count=rings()
 assert(count==total and total>70,'Every bone of every group has a ring: '..count..' of '..total)
 assert(r[70].w<18 and not r[70].white and not r[18].white,'Overview rings are small and none is selected')
 for index,n in pairs(reads)do assert(n==1,'Node '..index..' read '..n..' times in one draw')end
 assert(f.controls.bone_status.label:find('All bones',1,true),f.controls.bone_status.label)
 local keys={};local function down(k)return keys[k]or false end;local m=f.menu.bone_marker
 local function click(x,y)local taken=m.tick({x=x,y=y,click=true},down,nil,false);m.tick({x=x,y=y,click=false},down,nil,false);return taken end
 -- The Left knee is node 18: Left leg (group 4), second bone.
 local writes=f.node_writes
 assert(click(r[18].x,r[18].y)==true)
 assert(f.runtime.handle.get('bone_group')==4 and f.runtime.handle.get('bone')==2,'The click selects the bone and its group')
 r,count=rings();assert(count==5 and r[18].white and r[18].w>=18 and not r[17].white,'Only the Left leg now, full rings, Knee selected')
 assert(f.controls.bone_status.label:find('Left leg / Knee',1,true),f.controls.bone_status.label)
 f.step(.016,1);assert(f.node_writes==writes,'Picking a bone edits nothing')
 -- A click away from the rings shows all bones again and keeps the rows.
 assert(click(5,5)==false);r,count=rings()
 assert(count==total and not r[18].white and r[18].w<18,'A click away shows all bones again')
 assert(f.runtime.handle.get('bone_group')==4 and f.runtime.handle.get('bone')==2,'...and the rows keep the selection')
 assert(f.controls.bone_status.label:find('All bones',1,true),f.controls.bone_status.label)
 -- Clicking a bone of the group the rows already name opens it too.
 assert(click(r[19].x,r[19].y)==true);r,count=rings()
 assert(count==5 and r[19].white and f.runtime.handle.get('bone_group')==4 and f.runtime.handle.get('bone')==3,'Same group, other bone')
 -- The rows open a group as well.
 click(5,5);r,count=rings();assert(count==total)
 assert(f.runtime.handle.set('bone_group',3));r,count=rings();assert(count==7 and r[70].white,'The Bone group row opens its group, the bone row keeps its place')
 click(5,5);r,count=rings();assert(count==total)
 assert(f.runtime.handle.set('bone',2));r,count=rings();assert(count==7 and r[68].white,'The Bone row opens its group')
 -- Mode off: the group's rings only, and a click away changes nothing.
 assert(f.runtime.handle.set('bone_all',false));r,count=rings();assert(count==7 and r[68].white)
 click(5,5);r,count=rings();assert(count==7 and r[68].white,'Off: a click away keeps the group')
 assert(f.runtime.handle.set('bone_all',true));click(5,5);r,count=rings();assert(count==total,'On again: a click away shows all bones')
 -- The marker toggle still hides everything, and a failed read hides the overview without an error.
 assert(f.runtime.handle.set('bone_marker',false));r,count=rings();assert(count==0);assert(f.runtime.handle.set('bone_marker',true))
 r,count=rings();assert(count==total);f.b.alive=false;r,count=rings();assert(count==0,'A failed read hides the overview')
end
do -- Natural limits: a row or a drag past the range stops the bone and the rows show where; off frees it
 local limits={nodes={}}
 local f=fixture(function(f,deps)
  deps.pose_limits=limits
  deps.pose_marker=dofile('freecam/pose_marker.lua');deps.gizmos=deps.gizmos or{new=function()return{update=function()end,cancel=function()end,draw=function()end,tick=function()return false end}end};deps.gizmos.project=dofile('freecam/photo_light_gizmos.lua').project end)
 f.enable();f.select();elbow(f)
 assert(f.controls.bone_limits and f.runtime.handle.get('bone_limits')==true,'Natural limits has a row and is on by default')
 -- The elbow may bend down to -100 degrees from where it stands and 5 the other way; hardly twist or swing.
 limits.nodes[70]={r=f.original_b[70].q,t={-5,5},y={-5,5},z={-100,5}}
 local function bend()return f.runtime.handle.get('bone_bend')end
 local function close(a,b)return math.abs(a-b)<.06 end -- rows keep a tenth of a degree
 assert(f.runtime.handle.set('bone_bend',45));assert(close(bend(),5),'The row shows where the bone stopped: '..bend())
 f.step(.016,1);f.settle();local s=f.subject.status();assert(s.state=='posed'and s.pose=='edited',s.message)
 assert(near(f.b.nodes[70].q,E.compose(f.original_b[70].q,5,0,0)),'The bone stands at its limit')
 assert(f.runtime.handle.set('bone_bend',-60));assert(bend()==-60,'Inside the range the row is kept');f.step(.016,1)
 assert(near(f.b.nodes[70].q,E.compose(f.original_b[70].q,-60,0,0)))
 assert(f.runtime.handle.set('bone_bend',-170));assert(close(bend(),-100),'Too far the natural way stops as well: '..bend());f.step(.016,1)
 assert(f.runtime.handle.set('bone_twist',40));assert(math.abs(f.runtime.handle.get('bone_twist'))<8,'Twist is held to its range');f.step(.016,1)
 assert(f.runtime.handle.set('bone_twist',0));assert(f.runtime.handle.set('bone_bend',0));f.step(.016,1)
 -- A marker drag stops at the limit too, and carries on from where it stopped.
 local seen;local update=f.menu.bone_marker.update
 f.menu.bone_marker.update=function(frame,...)seen=frame or seen;return update(frame,...)end
 local ahead;f.subject.node_frame=function(index)if not ahead then return{position={0,0,0},rotation={0,0,0,1}}end;local k=(index-70)*.2;return{position={ahead[1]+seen.right[1]*k,ahead[2]+seen.right[2]*k,ahead[3]+seen.right[3]*k},rotation={0,0,0,1}}end
 local function rings()f.menu.prepare_bone_marker(1920,1080,true,false);local cmds={};f.menu.bone_marker.draw(cmds);local out={};for _,c in ipairs(cmds)do if c.ui_role=='bone_marker'then out[c.bone]={x=c.x+c.w/2,y=c.y+c.h/2}end end;return out end
 rings();ahead={};for i=1,3 do ahead[i]=seen.position[i]+seen.forward[i]*5 end;local r=rings()
 local keys={};local function down(k)return keys[k]or false end;local m=f.menu.bone_marker
 -- R drag left by half the width: Bend +60 asked, 5 allowed.
 keys[2]=true;assert(m.tick({x=r[70].x,y=r[70].y,click=false},down,nil,false)==true)
 m.tick({x=r[70].x-960,y=r[70].y,click=false},down,nil,false)
 assert(close(bend(),5),'The drag preview stops at the limit: '..bend())
 m.tick({x=r[70].x-960+160,y=r[70].y,click=false},down,nil,false)
 assert(close(bend(),-5),'Dragging back moves at once, from where it stopped: '..bend())
 keys[2]=false;m.tick({x=r[70].x-800,y=r[70].y,click=false},down,nil,false);f.step(.016,1)
 assert(close(bend(),-5)and near(f.b.nodes[70].q,E.compose(f.original_b[70].q,f.runtime.pose_editor.angles(70))),'Release keeps the stopped pose')
 -- Off: free movement. On again: nothing moves, the bone only cannot go further out.
 assert(f.runtime.handle.set('bone_limits',false));assert(f.runtime.handle.set('bone_bend',45));assert(bend()==45);f.step(.016,1)
 assert(near(f.b.nodes[70].q,E.compose(f.original_b[70].q,45,0,0)),'Off: past the range')
 assert(f.runtime.handle.set('bone_limits',true));f.step(.016,1);assert(bend()==45 and near(f.b.nodes[70].q,E.compose(f.original_b[70].q,45,0,0)),'On again moves nothing')
 assert(f.runtime.handle.set('bone_bend',60));assert(close(bend(),45),'...but no further out: '..bend())
 assert(f.runtime.handle.set('bone_bend',20));assert(bend()==20)
 assert(f.action('subject_pose_stop'));f.restored()
end
print('Pose editor runtime: settle, coalesced apply, slider sync, rebase, unfreeze, retire and enabled rules passed')
