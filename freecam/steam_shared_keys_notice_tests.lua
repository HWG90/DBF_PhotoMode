-- When keys reach the game, the first notice says why before anything else: the footer cuts
-- long text at its end (Discord, 2026-12-09: 1.4.1 on game update 8.0.0, helper refused).
DBF_PHOTO_CAPTURE_FIXTURE_ONLY=true
local fixture=dofile('freecam/steam_capture_runtime_tests.lua')
DBF_PHOTO_CAPTURE_FIXTURE_ONLY=nil
local function first_notice(shared,cause)
 local f=fixture(false,function(_,deps)deps.shared_keys=shared;deps.shared_keys_cause=cause end)
 f.open();local notice=f.menu.notice
 f.runtime.close(true);for _=1,10 do f.step(.2)end;f.finish()
 assert(type(notice)=='string','Opening Photo Mode shows the first-shot notice')
 return notice
end
local function starts(text,prefix)return text:sub(1,#prefix)==prefix end
local game=first_notice(true,'game_build')
assert(starts(game,'Game updated: install the latest War Journalist. Until then your keys reach the game.'),game)
assert(game:find('First shot: ',1,true)and not game:find('Camera keys also reach the game',1,true),game)
local helper=first_notice(true,'helper')
assert(starts(helper,'Input helper is off (see the log), so your keys reach the game.'),helper)
assert(helper:find('First shot: ',1,true)and not helper:find('Camera keys also reach the game',1,true),helper)
-- Chef never has the helper: its keys reaching the game is expected, and the hint is unchanged.
local chef=first_notice(true,nil)
assert(starts(chef,'First shot: ')and chef:find(' Camera keys also reach the game. Use arrows for a frozen pose.',1,true),chef)
local isolated=first_notice(false,nil)
assert(starts(isolated,'First shot: ')and not isolated:find('reach the game',1,true),isolated)
-- A cause without shared keys (the helper answered after all) says nothing about keys.
local answered=first_notice(false,'game_build')
assert(starts(answered,'First shot: ')and not answered:find('reach the game',1,true),answered)
print('Shared keys notice: game update and helper causes lead the first notice; Chef and isolated input unchanged passed')
