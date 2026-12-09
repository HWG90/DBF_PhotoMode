-- Helldiver (unit resource 4d1c334d294dfa97) scene-graph layouts.
-- Every pose, pose file, catalog row and the authored rig in War Journalist use the
-- 107-node layout: these are "logical" node indices. A running unit may have another
-- layout ("physical" indices); the adapters translate at the engine call.
--
-- Game update 8.0.0 (Steam build 26926980) ships a 108-node Helldiver. From the game's
-- own unit resource (archive 18235e0c9ec0e636, 21872 bytes; the 107-node one was 21504):
--  * node 23 is new: a skinned bone (bone 23 of 91, was 90) whose parent is node 22, spine1;
--  * every later node moves up by one, except that the two unnamed children of node 101
--    (logical 102 and 103) are listed in the opposite order: logical 102 is node 104 and
--    logical 103 is node 103.
-- A layout is picked by the unit's node count and then proven on that unit by its parent
-- table and node names (M.prove), never by a game build number.
local M={RESOURCE='4d1c334d294dfa97',LOGICAL=107}
local function layout(count,physical,added)
 local map,inverse={},{}
 for logical=1,M.LOGICAL do local p=physical(logical);map[logical]=p;inverse[p]=logical end
 return{count=count,map=map,inverse=inverse,added=added or{}}
end
local layouts={
 [107]=layout(107,function(i)return i end),
 [108]=layout(108,function(i)
  if i<=22 then return i elseif i==102 then return 104 elseif i==103 then return 103 end
  return i+1
 end,{[23]=22}), -- added physical node -> its physical parent
}
function M.layout(count)
 if type(count)~='number'or count%1~=0 then return nil end
 return layouts[count]
end
function M.supported(count)return M.layout(count)~=nil end
-- Logical index (0 = no parent) to the unit's node index.
function M.physical(value,logical)
 if logical==0 then return 0 end
 local p=value.map[logical];assert(p,'Subject node outside the rig');return p
end
-- Logical index of one of the unit's nodes, or nil for a node the 107-node rig lacks.
function M.logical(value,physical)return value.inverse[physical]end
-- The root returns no value (or nil/0); every other node returns its parent's index.
local function parent_of(U,unit,index)
 local value=U.scene_graph_parent(unit,index)
 return value==nil and 0 or value
end
-- Read-only proof that a unit has this layout: node count, every logical node's parent,
-- every named node's index, and the parent of each node the layout adds.
function M.prove(U,unit,value,nodes)
 if U.num_scene_graph_items(unit)~=value.count then return false,'Subject node count changed'end
 for logical=1,M.LOGICAL do local node=nodes[logical];local p=value.map[logical]
  if type(node)~='table'then return false,'Incomplete subject rig'end
  if parent_of(U,unit,p)~=M.physical(value,node.parent)then return false,'Subject parent topology changed: node '..logical end
  if node.name and(U.has_node(unit,node.name)~=true or U.node(unit,node.name)~=p)then return false,'Subject node-name index changed: '..node.name end
 end
 for p,parent in pairs(value.added)do
  if parent_of(U,unit,p)~=parent then return false,'Subject added node topology changed: node '..p end
 end
 return true
end
return M
