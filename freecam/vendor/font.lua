-- Read the already loaded HUD font; byte proofs of the loading code precede descriptor reads.
-- Layout provenance: Epic LUT src/platform/ui_font.lua and Pick-your-bots
-- Test36 Source/replace_automatons.lua:7061-7089. No scan or memory writes.
local F={}
local HIGH=4294967296
local function u32(bytes,offset)
    offset=offset or 0
    if type(bytes)~='string' or #bytes<offset+4 then return nil end
    local a,b,c,d=bytes:byte(offset+1,offset+4)
    return a+b*256+c*65536+d*16777216
end
local function hash(bytes)
    if type(bytes)~='string' or #bytes~=8 then return nil end
    local lo,hi=u32(bytes),u32(bytes,4)
    if lo==0 and hi==0 then return nil end
    return string.format('%08x%08x',hi,lo)
end
local function pointer(bytes)
    if type(bytes)~='string' or #bytes~=8 then return nil end
    local lo,hi=u32(bytes),u32(bytes,4)
    if hi>=0x8000 then return nil end
    local address=hi*HIGH+lo
    if address<0x10000 or address>0x800000000000-32 then return nil end
    return address
end
-- No game binaries or font payloads are distributed by this module. The
-- font header's atlas name can differ from the texture actually loaded by
-- the HUD; admit only complete font/texture/material triples in this process.
local core_sans={
 -- Historical HUD globals, PE 6ab3b43f, recovered from the existing crash
 -- dump with that build's documented layout. Both resources remain in the
 -- current Latin package. Current can_get checks below are still mandatory.
 -- a21d... is byte-identical to the former Core Sans bitmap material except
 -- its default texture. c38a... uses the runtime-font shader and produced
 -- visibly broken glyphs with this bitmap atlas in portable.6.
 {font='b56d2abac5d17df2',atlas='d1ebb991c79f934b',material='a21d59a5cbcbb5c4'},
 -- packages/localization/latin; use the current game's runtime material.
 {font='28a718e0d452eff0',atlas='c2cffd6538624e20',material='c38a65a21fb3e8d0'},
 {font='5e83c5f2a9b02110',atlas='82df61208dee5f66',material='c38a65a21fb3e8d0'},
 {font='b56d2abac5d17df2',atlas='98b1ea89de621b24',material='c38a65a21fb3e8d0'},
 {font='e01b1c60bb279a7c',atlas='039ab81e76d9bf05',material='c38a65a21fb3e8d0'},
 {font='fbb35bee675f2295',atlas='29b689d1fb1cfad9',material='c38a65a21fb3e8d0'},
 {font='e007454455e2d2bb',atlas='1b0106d1d0ff112f',material='47c50c5fab67ccab'},
 {font='fca7631255290a2c',atlas='a324ffafb376edef',material='47c50c5fab67ccab'},
}
function F.new(memory,game,at,engine_resources,log)
    -- Under LLL the HUD font is read through the mod's own main bridge (host_native.open: the
    -- hashed executable, module_base and read_memory already asserted). Naming a bridge here is
    -- what left the Proton menu on the stock font once the 26251122 port retired the old
    -- nativeinfo bridge f6d3465944c1aea1 from port51/.
    local unavailable
    local function ensure_memory()
        if memory then return end
        local native=mod.require('src/host_native.lua').open()
        game=assert(native.module_base('game.dll'),'game.dll base unavailable')
        memory={read=native.read_memory,address=function(value)return value end}
    end

    local self={}
    local resolved,attempted
    function self.invalidate()resolved,attempted,unavailable=nil,nil,nil end
    function self.resolve(sr)
        if engine_resources then
            if attempted then return resolved end
            attempted=true
            if not(sr and sr.Application and type(sr.Application.can_get)=='function'and sr.IdString64 and type(sr.IdString64.from_hex)=='function')then return nil end
            -- These are runtime_font resources in the verified Latin package,
            -- distinct from the bitmap font/texture pairs below. Inventory only:
            -- do not hand an unqualified font type to native Gui.text.
            if log then
                for _,face in ipairs({'4f5bf47ac9acbc20','6cf40a417d2f6803','d2146b428bd7397a'})do
                    local ok,present=pcall(sr.Application.can_get,'runtime_font',sr.IdString64.from_hex(face))
                    log('Game runtime font '..face..': loaded='..tostring(ok and present==true))
                end
            end
            for _,descriptor in ipairs(core_sans)do
                local ok,loaded=pcall(function()
                    local id=sr.IdString64.from_hex
                    local face=sr.Application.can_get('font',id(descriptor.font))
                    local atlas=sr.Application.can_get('texture',id(descriptor.atlas))
                    local material=sr.Application.can_get('material',id(descriptor.material))
                    if log then log('Game font resources '..descriptor.font..': font='..tostring(face)..' atlas='..tostring(atlas)..' material='..tostring(material))end
                    return face and atlas and material
                end)
                if ok and loaded then resolved={font=descriptor.font,atlas=descriptor.atlas,material=descriptor.material};return resolved end
            end
            return nil
        end
        -- A refused bridge is reported once and retried at the next Photo Mode open
        -- (invalidate), not every frame: opening the bridge hashes the executable.
        if unavailable then return nil end
        local ready,why=pcall(ensure_memory)
        if not ready then
            unavailable=tostring(why)
            if log then log('Game font unavailable; using stock font: '..unavailable)end
            return nil
        end

        if not memory or type(memory.read)~='function' or type(memory.address)~='function' then return nil end
        if not sr or not sr.IdString64 or type(sr.IdString64.from_hex)~='function'
            or not sr.Application or type(sr.Application.can_get)~='function' then return nil end
        local ok,descriptor=pcall(function()
            -- Bingus memory.address converts pointers, never module names.
            -- Keep names separate so a Lua string's buffer cannot become the
            -- PE base (and silently leave the UI on the debug fallback).
            local module=game
            if type(module)=='string' then
                if type(memory.module)~='function' then return nil end
                module=memory.module(module)
                if module==nil then return nil end
            end
            local base=memory.address(module)
            if type(base)~='number' or base<0x10000 or base>=0x800000000000 or base~=math.floor(base) then return nil end
            local function read_address(address,count) return memory.read(at and at(address) or address,count) end
            local function read(offset,count) return read_address(base+offset,count) end
            local pe=u32(read(0x3c,4))
            if not pe or pe<0x40 or pe>0x1000 or u32(read(pe,4))~=0x4550 then return nil end
            -- Byte proof, no build pin: each HUD font global is taken from the instruction
            -- that loads it (mov reg,[rip+disp32]); the code around it must match.
            local function global_of(at_rva,code)
                local disp=u32(code,3); if not disp then return nil end
                if disp>=0x80000000 then disp=disp-HIGH end
                return at_rva+7+disp
            end
            local function masked(code,pattern)
                if type(code)~='string' or #code<#pattern then return false end
                for i=1,#pattern do
                    if i<4 or i>7 then if code:byte(i)~=pattern:byte(i) then return false end end
                end
                return true
            end
            -- A read the bridge refuses (an unreadable page) is a miss, never an abort.
            local function try(at_rva,count) local ok,got=pcall(read,at_rva,count); if ok then return got end end
            local function prove(v)
                for _,at_rva in ipairs(v.sites) do
                    local code=try(at_rva,#v.pattern)
                    if masked(code,v.pattern) then return global_of(at_rva,code) end
                end
                -- Moved code: one masked match within 0x1000 of the known sites, read a page at a time.
                local lo,hi=v.sites[1]-0x1000,v.sites[1]+0x1000
                lo=lo-lo%0x1000
                local found,count
                count=0
                for page=lo,hi,0x1000 do
                    -- The bridge refuses reads over 4096 bytes: the page, then the next page's first bytes.
                    local bytes=try(page,0x1000)
                    if type(bytes)=='string' then bytes=bytes..(try(page+0x1000,#v.pattern-1) or '') end
                    if type(bytes)=='string' then
                        local i=1
                        while true do
                            local a=bytes:find(v.pattern:sub(1,3),i,true)
                            if not a then break end
                            local code=bytes:sub(a,a+#v.pattern-1)
                            if masked(code,v.pattern) then
                                local g=global_of(page+a-1,code)
                                if g~=found then count=count+1;found=g end
                            end
                            i=a+1
                        end
                    end
                end
                if count==1 then return found end
                return nil
            end
            local function hex(h)return(h:gsub('..',function(x)return string.char(tonumber(x,16))end))end
            -- Sites on 27243501 then 26926980; the 4 displacement bytes are ignored.
            local font_rva=prove({sites={0x13a78e4,0x13a78f4},pattern=hex('488b3d00000000f3450f108ec4000000')})
            local atlas_rva=prove({sites={0x13a78f4,0x13a7904},pattern=hex('488b3500000000410f28cc450f28dcf30f590df5610401')})
            local owner_rva=prove({sites={0x13a78d0,0x13a78e0},pattern=hex('488b1d00000000440f28e6f3440f5925984e0401')})
            if not font_rva or not atlas_rva or not owner_rva then
                if log then log('Game font code not proven (font '..tostring(font_rva)..', atlas '..tostring(atlas_rva)..', material '..tostring(owner_rva)..'); using stock font')end
                return nil
            end
            local font,atlas=hash(read(font_rva,8)),hash(read(atlas_rva,8))
            local owner=pointer(read(owner_rva,8))
            local material=owner and hash(read_address(owner+24,8))
            if not font or not atlas or not material then return nil end
            local I,app=sr.IdString64,sr.Application
            if not app.can_get('font',I.from_hex(font))
                or not app.can_get('texture',I.from_hex(atlas))
                or not app.can_get('material',I.from_hex(material)) then return nil end
            return {font=font,material=material,atlas=atlas}
        end)
        if ok then return descriptor end
        return nil
    end
    return self
end
return F
