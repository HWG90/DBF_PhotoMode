-- Helldiver rig layouts against the game's own scene graphs (test_reference/helldiver_scene_graph.lua).
assert(_VERSION=='Lua 5.1'and (not rawget(_G,'jit')or DBF_PHOTO_TEST_LUAJIT==true))
local Rig=dofile('freecam/subject_rig.lua')
local graph=dofile('freecam/test_reference/helldiver_scene_graph.lua')
local bank=dofile('freecam/assets/steam_subject_poses.lua')
local checks=0
local function check(ok,why)checks=checks+1;assert(ok,why)end
local before,after=graph.before,graph.after
check(#before.parents==107 and #before.names==107 and #after.parents==108 and #after.names==108,'Scene graph fixture shape')

-- The authored rig is the 107-node unit: same parents, and its names sit where the unit has them.
check(bank.rig.node_count==107 and Rig.LOGICAL==107 and Rig.RESOURCE==bank.rig.resource)
for i=1,107 do check(bank.rig.nodes[i].parent==before.parents[i],'Authored rig parent '..i)end

-- Each node's physical index on 8.0.0, found by its name hash alone (independent of the layout table).
local where={};for p,hash in ipairs(after.names)do check(not where[hash],'Unique node name hash');where[hash]=p end
local seen={}
for logical,hash in ipairs(before.names)do
 local p=where[hash];check(p,'Node '..logical..' still exists on 8.0.0')
 check(Rig.layout(108).map[logical]==p,'8.0.0 node of logical '..logical..' is '..p)
 seen[p]=true
end
for p=1,108 do if not seen[p]then check(Rig.layout(108).added[p]~=nil,'Unmapped node '..p..' is declared as added')end end

for count,source in pairs({[107]=before,[108]=after})do
 local layout=Rig.layout(count);check(layout and layout.count==count and Rig.supported(count))
 for logical=1,107 do
  local p=layout.map[logical];check(Rig.logical(layout,p)==logical and Rig.physical(layout,logical)==p)
  check(source.parents[p]==Rig.physical(layout,before.parents[logical]),'Parent of logical '..logical..' on the '..count..'-node unit')
 end
 for p,parent in pairs(layout.added)do check(source.parents[p]==parent and Rig.logical(layout,p)==nil,'Added node '..p)end
end
check(next(Rig.layout(107).added)==nil,'The 107-node layout adds nothing')
check(Rig.layout(108).added[23]==22,'8.0.0 adds node 23 under spine1')
for _,count in ipairs({0,1,106,109,111,107.5})do check(Rig.layout(count)==nil and not Rig.supported(count),'Unknown count '..count)end
check(Rig.layout('108')==nil and Rig.layout(nil)==nil)

-- prove() reads a unit's graph: each layout accepts its own unit and refuses the other.
local function unit_api(source,named)
 local index={};for p,hash in ipairs(source.names)do index[hash]=p end
 local names={};for logical,node in ipairs(bank.rig.nodes)do if node.name then names[node.name]=index[before.names[logical]]end end
 return{num_scene_graph_items=function()return source.count end,
  scene_graph_parent=function(_,p)assert(p>=1 and p<=source.count);if p==1 then return end;return source.parents[p]end,
  has_node=function(_,name)return names[name]~=nil end,node=function(_,name)return names[name]end}
end
check(Rig.prove(unit_api(before),'unit',Rig.layout(107),bank.rig.nodes)==true,'The 107-node unit proves the 107 layout')
check(Rig.prove(unit_api(after),'unit',Rig.layout(108),bank.rig.nodes)==true,'The 8.0.0 unit proves the 108 layout')
check(Rig.prove(unit_api(after),'unit',Rig.layout(107),bank.rig.nodes)==false,'The 8.0.0 unit is not the 107 layout')
check(Rig.prove(unit_api(before),'unit',Rig.layout(108),bank.rig.nodes)==false,'The 107-node unit is not the 108 layout')
local moved=unit_api(after);local parent=moved.scene_graph_parent
moved.scene_graph_parent=function(u,p)if p==23 then return 8 end;return parent(u,p)end
local ok,why=Rig.prove(moved,'unit',Rig.layout(108),bank.rig.nodes)
check(ok==false and why:find('added node',1,true),'An added node elsewhere is refused')
print('subject_rig_tests: '..checks..' checks passed (107 and 108-node Helldiver layouts against the game data)')
