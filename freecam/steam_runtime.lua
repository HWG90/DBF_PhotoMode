-- Modular controller for the Steam build (LuaJIT or Lua 5.1). Native features
-- stay capability gated; never execute old-build addresses.
local M={}
-- True-zero pause and slow motion use the documented engine policy setter.
-- Resume is an explicit 1x policy, not an invented native-state snapshot.
-- Freeze Action is held: a direct foreign Lua multiplier write (focus loss, the
-- game, another mod) is followed by true zero again while we own the freeze.
function M.time_policy(sr,clock,before_nonzero,before_zero,freeze_rate,observe_rate)
 local A,G,N=sr.Application,sr.GameSession,sr.Network
 local self={frozen=false,preparing=false,slowmo_active=false,rate=.2,owned=false,revision=0,reason=nil}
 -- The last multiplier our own write (or hold) confirmed; nil once anything else may have changed it.
 local original,wrapper,world,session,last_check,confirmed_rate
 -- True while we are deliberately resuming or releasing time; a foreign write
 -- then takes control exactly as before instead of being held against.
 local releasing=false;local held_at
 local acquire
 local frozen_rate,base_frozen_rate=0,0
 local sample_remaining=0
 self.near_zero=false
 local retry_at,retry_binding,retry_reason,retry_value,retry_dependency
 local function permit_nonzero()
  if not before_nonzero then return true end
  local called,ok,why,revision=pcall(before_nonzero)
  if not called then return false,ok end
  return ok==true,why,revision
 end
 local function solo()
  local current=N.game_session();if not current then return nil,'Solo session unavailable'end
  local peers=G.peers(current)
  if type(peers)~='table'then return nil,'Solo peer inventory unavailable'end
  local count=0;for _ in pairs(peers)do count=count+1;if count>1 then return nil,'Freeze Action is solo only'end end
  if type(G.synchronizing_peers)=='function'then
   local joining=G.synchronizing_peers(current)
   if type(joining)~='table'or next(joining)~=nil then return nil,'Freeze ended: a player is joining'end
  end
  return current
 end
 local function detach()
  if wrapper and A.set_time_step_policy==wrapper then A.set_time_step_policy=original end
  wrapper=nil;original=nil;world=nil;session=nil
  confirmed_rate=nil;sample_remaining=0
  retry_at,retry_binding,retry_reason,retry_value,retry_dependency=nil,nil,nil,nil,nil
 end
 local function restore(value)
  local now=clock();local binding=A.set_time_step_policy
  local permitted,reason,dependency=true
  if value>0 and binding==wrapper then permitted,reason,dependency=permit_nonzero()end
  if retry_at and now<retry_at and binding==retry_binding and value==retry_value and dependency==retry_dependency then return false,retry_reason end
  local function pending(why)
   retry_at,retry_binding,retry_reason,retry_value,retry_dependency=now+1,binding,why,value,dependency;return false,why
  end
  if binding~=wrapper then return pending('Time-policy binding changed; restoration is pending')end
  if not permitted then return pending(reason or'Subject cleanup is pending')end
  -- Cleanup can synchronously notify another Lua policy owner. Respect that
  -- successor before submitting the nonzero value through our saved binding.
  if not self.owned then return true end
  binding=A.set_time_step_policy
  if binding~=wrapper then return pending('Time-policy binding changed; restoration is pending')end
  confirmed_rate=nil
  local called,result=pcall(original,'external_multiplier',value)
  if not called or result==false then return pending('Time restoration failed: '..tostring(result))end
  retry_at,retry_binding,retry_reason,retry_value,retry_dependency=nil,nil,nil,nil,nil;return true
 end
 function self.release()
  local was_preparing=self.preparing
  if self.preparing then local ok,why=permit_nonzero();if not ok then return false,why end;self.preparing=false end
  if self.owned then local ok,why=restore(1);if not ok then self.pending_restore=true;return false,why end end
  local changed=self.owned or self.frozen or self.slowmo_active or was_preparing
  self.owned,self.frozen,self.slowmo_active,self.pending_restore=false,false,false,false
  if changed then self.revision=self.revision+1 end
  detach();return true
 end
 function self.resume()
  if self.preparing then
   local ok,why=permit_nonzero();if not ok then return false,why end
   self.preparing=false;self.reason=nil;self.revision=self.revision+1
  end
  if self.pending_restore then return self.release()end
  if not self.frozen then return true end
  if self.slowmo_active then
   local ok,why=acquire();if not ok then return false,why end
  end
  local ok,why=restore(self.slowmo_active and self.rate or 1);if not ok then return false,why end
  self.frozen=false;self.revision=self.revision+1
  if not self.slowmo_active then self.owned=false;detach()end
  return true
 end
 acquire=function()
  if self.pending_restore then return false,'Time restoration is pending'end
  if self.owned and A.set_time_step_policy~=wrapper then return false,'Time-policy binding changed'end
  local called,current,why=pcall(solo)
  if not called or not current then
   local reason=called and why or tostring(current)
   if self.owned then local ok,restore_why=self.release();if not ok then return false,restore_why end end
   return false,reason
  end
  local current_world=A.main_world();if not current_world then return false,'Main world unavailable'end
  if self.owned then
   if current~=session or current_world~=world then
    local ok,why=self.release();return false,ok and'Time modifier ended: session or world changed'or why
   end
   return true
  end
  original=A.set_time_step_policy
  if type(original)~='function'then return false,'Time-policy API unavailable'end
  local saved=original;local owned
  owned=function(...)
   local args={...}
   if wrapper==owned then for _,arg in ipairs(args)do if arg=='external_multiplier'then confirmed_rate=nil;break end end end
   local result={saved(...)}
   if wrapper==owned and result[1]~=false then
    for _,arg in ipairs(args)do if arg=='external_multiplier'then
     -- Hold only while our wrapper is the live binding. A successor wrapper's
     -- write still takes control, so cleanup can never be starved by a hold.
     -- Only Freeze Action is held; a foreign rate still ends Slow Motion.
     -- At most one reassertion per second: a writer that keeps changing time
     -- takes control as before instead of a per-frame tug-of-war.
     local stamp=clock()
     local hold=self.owned and self.frozen and not self.pending_restore and not releasing and A.set_time_step_policy==owned and
      not(held_at and stamp>=held_at and stamp-held_at<1)
     local called,ok=false,false
     if hold then held_at=stamp;called,ok=pcall(saved,'external_multiplier',frozen_rate)end
     if called and ok~=false then
      -- A notice, not a reason: reasons mean ownership was lost.
      confirmed_rate=frozen_rate;self.notice='Freeze Action kept after another time change';self.revision=self.revision+1
     else
      self.owned,self.frozen,self.slowmo_active,self.pending_restore=false,false,false,false
      self.reason='Another time modifier took control';self.revision=self.revision+1
      detach()
     end
     break
    end end
   end
   return unpack(result)
  end
  wrapper=owned;A.set_time_step_policy=owned
  world,session=current_world,current
  -- Mark ownership before a write so a throwing setter still requires cleanup.
  self.owned=true;self.reason=nil;last_check=clock();return true
 end
 local function write(value,label)
  confirmed_rate=nil
  local ok,result=pcall(original,'external_multiplier',value)
  if not ok or result==false then
   local restored,reason=self.release()
   return false,restored and(label..' failed: '..tostring(result))or reason
  end
  confirmed_rate=value
  sample_remaining=observe_rate and value>0 and value<=1e-11 and 3 or 0
  return true
 end
 function self.owns_zero()
  -- Frozen is a cleanup obligation after a partial resume failure, not proof
  -- that native time is still zero. Pose writes require our last zero receipt.
  return self.owned and self.frozen and not self.pending_restore and confirmed_rate==0 and
   wrapper~=nil and A.set_time_step_policy==wrapper
 end
 -- Poses and bone edits switch the body's bone mode to 'ignore' and hold it themselves, so
 -- they also accept the 1e-14 Freeze a live hover pack selects (Discord, 2026-11-09: posing
 -- refused "Freeze Action first" with a hover pack equipped). The skeleton, root and ragdoll
 -- holds keep owns_zero. The diagnostic near-zero rate (1e-11) admits nothing.
 function self.owns_pose_freeze()
  return self.owned and self.frozen and not self.pending_restore and(confirmed_rate==0 or confirmed_rate==1e-14)and
   wrapper~=nil and A.set_time_step_policy==wrapper
 end
 function self.freeze()
  if self.frozen then return true end
  local target=0
  if freeze_rate then
   local called,value,why=pcall(freeze_rate)
   if not called then return false,'Freeze rate check failed: '..tostring(value)end
   if value~=0 and value~=1e-14 then return false,why or'Freeze rate unavailable'end
   target=value
  end
  local base_target=target
  if self.near_zero then target=1e-11 end
  if target>0 then
   local allowed,why=permit_nonzero();if not allowed then return false,why end
   if self.preparing then self.preparing=false;self.reason=nil;self.revision=self.revision+1 end
  end
  if target==0 and before_zero then
   local called,allowed,reason,pending=pcall(before_zero)
   if called and allowed~=true and pending==true then
    if not self.preparing then self.preparing=true;self.revision=self.revision+1 end
    self.reason=reason or'Preparing hover pause';return true,self.reason
   end
   if not called or allowed~=true then return false,called and(reason or'Pause safety check refused')or tostring(allowed)end
   if self.preparing then self.preparing=false;self.reason=nil;self.revision=self.revision+1 end
  end
  local ok,why=acquire();if not ok then return false,why end
  self.frozen=true
  frozen_rate,base_frozen_rate=target,base_target
  ok,why=write(target,'Freeze Action');if not ok then return false,why end
  self.revision=self.revision+1;return true
 end
 -- Explicit near-zero button shares the same time owner and restoration path.
 function self.set_near_zero(enabled)
  if type(enabled)~='boolean'then return false,'Invalid near-zero setting'end
  if self.pending_restore then return false,'Time restoration is pending'end
  if self.near_zero==enabled then return true end
  if self.frozen then
   local target=enabled and 1e-11 or base_frozen_rate
   if target~=frozen_rate then
    if target>0 then
     local allowed,why=permit_nonzero();if not allowed then return false,why end
    elseif before_zero then
     local called,allowed,why=pcall(before_zero)
     if not called or allowed~=true then return false,called and(why or'Zero-time preparation pending')or tostring(allowed)end
    end
    if not self.owned or not self.frozen then return false,'Time ownership changed during preparation'end
    local ok,why=acquire();if not ok then return false,why end
    frozen_rate=target
    ok,why=write(target,'Near-zero Freeze');if not ok then return false,why end
   end
  end
  self.near_zero=enabled;self.revision=self.revision+1;return true
 end
 function self.set_slowmo(enabled,rate)
  if type(enabled)~='boolean'or type(rate)~='number'or rate~=rate or rate<.05 or rate>1 then
   return false,'Invalid slow-motion setting'
  end
  if self.pending_restore then return false,'Time restoration is pending'end
  if self.slowmo_active==enabled and self.rate==rate then return true end
  if not self.frozen and(enabled or self.owned)then
   local permitted,why=permit_nonzero();if not permitted then return false,why end
   local ok,why=acquire();if not ok then return false,why end
   ok,why=write(enabled and rate or 1,'Slow motion');if not ok then return false,why end
  end
  self.slowmo_active,self.rate=enabled,rate;self.revision=self.revision+1
  if not self.frozen and not enabled then self.owned=false;detach()end
  return true
 end
 do
  local release,resume=self.release,self.resume
  function self.release()releasing=true;local ok,why=release();releasing=false;return ok,why end
  function self.resume()releasing=true;local ok,why=resume();releasing=false;return ok,why end
 end
 function self.tick()
  if sample_remaining>0 and self.frozen and self.owned then
   sample_remaining=sample_remaining-1;pcall(observe_rate,frozen_rate,3-sample_remaining)
  end
  if self.preparing then local ok,why=self.freeze();if not ok then return false,why end end
  if self.pending_restore then return self.release()end
  if not self.owned then return true end
  local now=clock()
  if now>=last_check and now-last_check<1 then return true end
  last_check=now
  -- No join notification exists in this API. At most one small peer read per
  -- wall second while modifying time; unmodified state performs zero reads.
  local ok,current=pcall(solo)
  if not ok or current~=session or A.main_world()~=world then
   local restored,why=self.release();self.reason='Time modifier ended: session or world changed'
   return restored,why
  end
  return true
 end
 return self
end
-- Native global Bloom is qualified independently of numeric lens/scene effects.
-- Reads occur on explicit entry/change/cleanup or a bounded asynchronous ack;
-- a settled or blocked policy never reads the native setting or clock. The Lua
-- observer cannot detect native ABA; fresh pre-change/restore value comparison
-- is the boundary for native writers.
local render_observers=setmetatable({},{__mode='k'})
local function observer_contains(current,wanted)
 local seen={}
 while current do
  if current==wanted then return true end
  if seen[current]then return false end;seen[current]=true
  local node=render_observers[current];if not node then return false end
  current=node.prior
 end
 return false
end
local function observer_trim(current)
 local node=render_observers[current]
 while node and not node.active do current=node.prior;node=render_observers[current]end
 return current
end
function M.render_flag_policy(sr,setting,label)
 assert(setting=='bloom_enabled'or setting=='dof_enabled','Unsupported renderer flag')
 label=label or setting
 local A=sr and sr.Application
 if type(A)~='table'or type(A.render_setting)~='function'or type(A.set_render_setting)~='function'or
  type(A.time_since_launch)~='function'then return nil end
 local self={state='closed',revision=0,reason=nil,failures={}}
 local getter,prior,wrapper,baseline,observed,owned,desired,inflight
 local active,closing,written,restore_attempted,foreign,foreign_unknown=false,false,false,false,false,false
 local next_poll,deadline,last_clock,held_at
 local function pack(...)return{n=select('#',...),...}end
 local function finite(n)return type(n)=='number'and n==n and n>=0 and n<math.huge end
 local function state(value,reason)
  if self.state~=value or self.reason~=reason then self.state,self.reason=value,reason;self.revision=self.revision+1 end
 end
 local function failure(name,result,message)
  self.failures[name]=result;state('blocked',message);return false,message
 end
 local function now(value)
  if value==nil then
   local result=pack(pcall(A.time_since_launch))
   if not result[1]then failure('clock',result,label..' clock failed; cleanup is pending');return nil end
   value=result[2]
  end
  if not finite(value)or last_clock and value<last_clock then
   failure('clock',{n=1,value},label..' clock changed; cleanup is pending');return nil
  end
  last_clock=value;return value
 end
 local function read()
  local result=pack(pcall(getter,setting))
  if not result[1]or result.n~=2 or type(result[2])~='boolean'then
   failure('getter',result,label..' getter failed or changed type; cleanup is pending');return nil
  end
  return result[2]
 end
 local function detach(final_state,message)
  if wrapper and A.set_render_setting==wrapper then
   local result=pack(pcall(function()A.set_render_setting=observer_trim(prior) end))
   if not result[1]or A.set_render_setting==wrapper then
    return failure('observer_restore',result,label..' observer restoration is pending')
   end
  end
  if wrapper and render_observers[wrapper]then render_observers[wrapper].active=false end
  wrapper=nil;prior=nil;inflight=nil;active=false;written=false;closing=false
  state(final_state,message);return true
 end
 local function check_foreign()
  if wrapper and(foreign or not observer_contains(A.set_render_setting,wrapper))then
   return detach(closing and'closed'or'foreign',label..' handed to another Lua writer; its value is preserved')
  end
 end
 local function submit(value,kind,time)
  local stamp=now(time);if not stamp then return false,self.reason end
  -- Mark attempted ownership before calling: false/throw may partially apply.
  written=true;inflight={value=value,kind=kind};next_poll,deadline=stamp+.1,stamp+2
  -- An apply back to the baseline is already the single baseline submission.
  -- A failed attempt must not authorize a duplicate cleanup setter.
  restore_attempted=kind=='restore'or value==baseline
  local result=pack(pcall(prior,setting,value and'true'or'false'))
  if not result[1]or result[2]==false then
   return failure(kind,result,label..' '..kind..' failed; partial application is unknown')
  end
  state('awaiting',kind=='restore'and'Restoring original '..label or'Applying selected '..label);return true
 end
 local cleanup
 cleanup=function(value,time)
  if not written then return detach('closed',label..' released without changing the native setting')end
  if foreign_unknown then return false,'Failed foreign '..label..' submission; native ownership remains unknown'end
  if value==baseline then
   -- An unacknowledged opposite submission can still be queued behind this
   -- old baseline. A submitted baseline itself cannot later undo cleanup.
   if inflight and inflight.value~=baseline and observed~=inflight.value then
    return failure('unacknowledged',{n=1,value},label..' submission remains unacknowledged; cleanup is unknown')
   end
   return detach('closed','Original '..label..' value restored')
  end
  if value~=owned and(not inflight or value~=inflight.value)then
   return detach('foreign',label..' changed outside Photo Mode; its value is preserved')
  end
  if restore_attempted then return failure('unacknowledged_restore',{n=1,value},label..' restore remains unacknowledged; no repeated setter')end
  local ok,why=submit(baseline,'restore',time)
  return false,ok and'Awaiting original '..label..' acknowledgement'or why
 end
 function self.open(value)
  if self.state~='closed'then return false,'Previous '..label..' ownership is not retired'end
  if type(value)~='boolean'then return false,label..' selection must be boolean'end
  getter=A.render_setting
  baseline=read();if baseline==nil then return false,self.reason end
  observed,owned,desired=baseline,baseline,value
  active,closing,written,restore_attempted,foreign,foreign_unknown=true,false,false,false,false,false
  inflight,next_poll,deadline,last_clock,held_at=nil,nil,nil,nil,nil;self.failures={}
  prior=A.set_render_setting
  if type(prior)~='function'then active=false;state('blocked',label..' setter unavailable');return false,self.reason end
  local saved=prior
  local owned_wrapper
  owned_wrapper=function(...)
   if wrapper~=owned_wrapper or not active and not written or(...)~=setting then return observer_trim(saved)(...)end
   local result=pack(pcall(observer_trim(saved),...))
   if not result[1]or result[2]==false then
    if written then foreign_unknown=true;failure('foreign',result,'Failed foreign '..label..' write; ownership remains unknown')
    else foreign=true end
   else
    -- Hold the selection: the foreign value becomes what close restores, and
    -- the selected value is submitted again once, through the wrapped setter.
    local value=select(2,...);local read_clock,stamp=pcall(A.time_since_launch);if not read_clock then stamp=nil end
    if active and not closing and(type(value)=='boolean'or value=='true'or value=='false')and
     not(held_at and stamp and stamp>=held_at and stamp-held_at<1)then
     held_at=stamp
     baseline=value==true or value=='true';observed,owned,inflight=baseline,baseline,nil
     if desired~=baseline then submit(desired,'apply')else state('active',label..' matches the selected value')end
    else foreign=true end
   end
   if not result[1]then error(result[2],0)end
   return unpack(result,2,result.n)
  end
  wrapper=owned_wrapper
  render_observers[wrapper]={prior=prior,active=true}
  local installed=pack(pcall(function()A.set_render_setting=wrapper end))
  if not installed[1]or A.set_render_setting~=wrapper then
   active=false;return failure('observer_install',installed,label..' observer unavailable')
  end
  state('active',label..' matches the selected value')
  if value~=baseline then return submit(value,'apply')end
  return true
 end
 function self.request(value)
  if type(value)~='boolean'then return false,label..' selection must be boolean'end
  if check_foreign()~=nil then return false,self.reason end
  if not active or closing or self.state=='blocked'then return false,self.reason or label..' is not active'end
  if desired==value then return true end
  desired=value;self.revision=self.revision+1
  if inflight then return true end -- Coalesce without another native submission.
  local current=read();if current==nil then return false,self.reason end
  -- A native-side change is adopted as the value to restore on close.
  if current~=observed then baseline,observed,owned=current,current,current end
  if current==value then return true end
  return submit(value,'apply')
 end
 function self.tick(time)
  if check_foreign()~=nil then return self.state~='blocked',self.reason end
  if self.state~='awaiting'then return self.state~='blocked',self.reason end
  local stamp=now(time);if not stamp then return false,self.reason end
  if stamp>deadline then return failure('timeout',{n=1,inflight.value},label..' acknowledgement timed out; cleanup is unknown')end
  if stamp<next_poll then return true end
  next_poll=stamp+.1
  local current=read();if current==nil then return false,self.reason end
  if current==inflight.value then
   observed,owned=current,current;inflight=nil;next_poll,deadline=nil,nil
   if closing then return cleanup(current,stamp)end
   state('active','Selected '..label..' value acknowledged')
   if desired~=current then return submit(desired,'apply',stamp)end
  elseif stamp>=deadline then return failure('timeout',{n=1,current},label..' acknowledgement timed out; cleanup is unknown')end
  return true
 end
 function self.close(explicit)
  closing=true;active=false
  -- A refused initial read created no native write to restore.
  if not written and not inflight and not foreign_unknown then return detach('closed',label..' released without native changes')end
  if check_foreign()~=nil then return self.state~='blocked',self.reason end
  if self.state=='closed'then return true end
  if self.state=='foreign'then return detach('closed','Foreign '..label..' value preserved')end
  if self.state=='awaiting'then return false,'Awaiting bounded '..label..' acknowledgement'end
  if self.state=='blocked'and explicit~=true then return false,self.reason end
  if not written then return detach('closed',label..' released without native changes')end
  if foreign_unknown then return false,'Failed foreign '..label..' submission; native ownership remains unknown'end
  local stamp=now();if not stamp then return false,self.reason end
  if next_poll and stamp<next_poll then return false,'Awaiting '..label..' cleanup read interval'end
  next_poll=stamp+.1
  local current=read();if current==nil then return false,self.reason end
  return cleanup(current,stamp)
 end
 function self.waiting()return self.state=='awaiting'end
 function self.status()
  if self.state=='active'then return label..': '..(observed and'ON'or'OFF')..' (native).'end
  return label..': '..tostring(self.reason or self.state)..'.'
 end
 return self
end
function M.bloom_policy(sr)return M.render_flag_policy(sr,'bloom_enabled','Bloom')end

local function copy(v)return{v[1],v[2],v[3]}end
function M.new(host,sr,deps,service)
 local self={active=false,state='closed',mode='menu',reason=nil}
 local bookmark=deps.bookmark and deps.bookmark.new()
 local subject
 local subject_backend,visibility,handycam,ragdoll,hover,hover_fault,deferred_shot
 local backend_error
 local function ensure_subject_backend()
  if not subject_backend and deps.subject_backend and deps.subject_visibility then
   local ok,value=pcall(deps.subject_backend.new,sr)
   if ok then
    subject_backend=value;visibility=deps.subject_visibility.new(value,host.log)
    handycam=deps.handycam and deps.handycam.new()
    if backend_error then host.log('Subject backend ready (it was unavailable: '..backend_error..')')end
    backend_error=nil
   elseif backend_error~=tostring(value)then
    backend_error=tostring(value);host.log('Subject backend unavailable: '..backend_error)
   end
  end
  if not ragdoll and deps.ragdoll and subject_backend then
   local ok,value=pcall(deps.ragdoll.native,sr,subject_backend)
   if ok then ragdoll=deps.ragdoll.new(value,host.log)
   elseif backend_error~=tostring(value)then
    backend_error=tostring(value);host.log('Ragdoll hold unavailable: '..backend_error)
   end
  end
  return subject_backend~=nil
 end
 ensure_subject_backend()
 if not subject_backend and deps.subject_tracking then
  self.tracking_backend=deps.subject_tracking.new(function()
   if not subject or type(subject.tracking_frame)~='function'then return nil,'Select a Helldiver in Subject'end
   return subject.tracking_frame()
  end,sr,host.log,deps.diagnostics)
  handycam=deps.handycam and deps.handycam.new()
 end
 local scene,scene_enabled,autofocus_write
 if self.tracking_backend and deps.pov_visibility and type(deps.pov_visibility.new)=='function'and deps.mesh_visibility then
  self.pov_visibility=deps.pov_visibility.new(sr,function()
   if subject and type(subject.tracking_frame)=='function'then return subject.tracking_frame()end
  end,deps.mesh_visibility,host.log,deps.operation_clock)
 end
 -- Scene/DoF readiness is retried only at known events (open, first frame,
 -- DoF acknowledgement, option change) plus a short bounded backoff.
 local scene_retry_at,scene_retries,ensure_scene=nil,0
 local native_lens,native_lens_fault
 local camera=deps.camera.new(sr);local input=deps.input.new(sr,service,deps.input_cleanup,deps.input_policy)
 local hud,hud_reason
 if deps.hud then local ok,value=pcall(deps.hud.new,sr,host.log);if ok then hud=value else host.log('HUD backend unavailable: '..tostring(value))end end
 function self.hover_status()return hover and hover.status()or{available=false,reason=hover_fault}end
 function self.input_status()return input.status and input.status()or{keyboard_isolated=false}end
 function self.hud_status()return hud and hud.status()or{available=false}end
 local subject_before_time,subject_before_zero
 self.freeze_skeleton=deps.freeze_pose_probe or deps.freeze_pose_hold
 local select_freeze_rate=deps.freeze_rate and function()
  local frame
  if subject and type(subject.tracking_frame)=='function'then
   local called,value=pcall(subject.tracking_frame);if called then frame=value end
  end
  return deps.freeze_rate(frame)
 end or nil
 local simulation=sr.Network and sr.GameSession and M.time_policy(sr,os.time,
  (type(deps.load_subject)=='function'or ragdoll or deps.load_hover or deps.freeze_root_hold or deps.freeze_pose_hold)and function()return subject_before_time()end or nil,
  (deps.freeze_pose_hold or deps.freeze_root_hold and deps.freeze_root_hold.prepare or not deps.engine_time_only and(deps.load_hover or deps.subject_backend and deps.subject_backend.pause_gate))and function()
   if not deps.engine_time_only and(deps.load_hover or deps.subject_backend and deps.subject_backend.pause_gate)then
    local ok,why,pending
    if hover then ok,why,pending=hover.prepare()
    elseif subject_backend and type(subject_backend.can_freeze)=='function'then ok,why=subject_backend.can_freeze()
    else return false,'Local player pause check unavailable'end
    if ok~=true then return false,why,pending end
   end
   if deps.freeze_pose_hold or deps.freeze_root_hold and deps.freeze_root_hold.prepare then return subject_before_zero()end
   return true
  end or nil,select_freeze_rate,deps.freeze_rate_sample,sr.Application.time_since_launch)
 local bloom=M.bloom_policy(sr);local bloom_revision
 local dof=M.render_flag_policy(sr,'dof_enabled','Depth of field');local dof_revision
 -- The loader owns transport and the external worker. No capture service means
 -- the existing controls stay gated, with no new closed/idle work.
 local capture_backend=deps.capture_backend
 local capture=deps.capture and capture_backend and deps.capture.new(capture_backend,sr.Application.time_since_launch)
 local capture_frame,capture_completed_frame,capture_sequence=0,0,0
 local capture_world,capture_generation,capture_scene
 local capture_context={}
 local lighting=deps.lighting and deps.lighting.new(sr,deps.lights,host.log,deps.subject_backend and function()assert(subject_backend,'Local player backend unavailable');return subject_backend.frame()end or nil)
 local presets=deps.light_presets and deps.light_presets.new(host.config_dir..'/lighting-presets.ini')
 -- Per-value commit lines would log every slider step; keep other messages.
 local function core_log(message)
  if type(message)=='string'and(message:find('^Setting committed: ')or message:find('^Settings batch committed: '))then return end
  return host.log(message)
 end
 local settings=deps.store.new(host.config_dir)
 if deps.engine_time_only and not deps.depth_shaders then
  local load=settings.load
  settings.load=function(id)
   local values=load(id)
   if id=='dbf_freecam'and type(values)=='table'then
    values.dof_mode=1
    if type(values.scene_shader)=='number'and values.scene_shader>6 then values.scene_shader=1 end
   end
   return values
  end
 end
 -- F11 was Handycam's default through 1.3.2, but Steam records with Ctrl+F11. Handycam now
 -- starts on Page Down, and a saved F11 becomes Page Down (saves hold every value, defaults included).
 do
  local load=settings.load
  settings.load=function(id)
   local values=load(id)
   if id=='dbf_freecam'and type(values)=='table'and values.handycam_key==122 then values.handycam_key=34 end
   return values
  end
 end
 local core=deps.core.new(settings,core_log)
 local view=deps.view.new(sr,nil,host.log);local overlay=deps.view.new(sr,true,host.log)
 local fonts
 if deps.font then
 fonts=deps.font.new();view.set_font_source(fonts);overlay.set_font_source(fonts)
 end
 local handle,menu,prior,wrapper,photo,initial,options,options_revision,initial_player
 local light_sync=false;local light_revision
 local light_frame
 local refresh_setups
 local sample_sequence=0;local edges={};local hosted;local controls={};local texts={};local last_time
 local overlay_commands,overlay_revision,overlay_width,overlay_height,overlay_capture
 local grain_view,grain_commands,grain_phase,grain_width,grain_height,grain_amount,grain_size,grain_frame
 local lens_fov,lens_gameplay,lens_text
 local pending_cleanup=false;local full_cleanup=false;local disposed=false;local base_cleanup_done=false;local full_time_released=false;local time_cleanup_done=false
 local close_persisted=false;local close_persist_reason
 local input_cleanup_blocked,input_cleanup_reason
 local freeze_sync=false;local simulation_revision
 local subject_opt_in,subject_status,subject_choices,subject_pose_ids
 local subject_pending,subject_holds,subject_cleanup_attempted,subject_close_started=false,false,false,false
 local subject_fault,subject_message
 local subject_revision=0;local sync_subject
 -- Double-click scene picking: one-shot, never a per-frame unit scan.
 local pick=deps.pick and deps.pick.new(sr);local pick_click,pick_held,picked_label,pick_pending
 local shot
 local first_render=false
 local function checkpoint(stage)
  host.log('Photo checkpoint: '..stage)
 end
 local path=deps.path and deps.path.new();local path_output={};local path_sync=false
 local sync_path
 local decorative,decorative_active,decorative_finalizing,decorative_fault
 local decorative_status
 local function shader_status(message)
  if message~=decorative_status then
   decorative_status=message
   if texts.shader_status then texts.shader_status.label=message end
  end
 end
 local function close_decorative(dispose)
  if not decorative then return true end
  decorative_finalizing=decorative_finalizing or dispose==true
  local called,ok,why=pcall(decorative_finalizing and decorative.dispose or decorative.close)
  if not called or ok==false then return false,tostring(called and(why or'Decorative overlay cleanup pending')or ok)end
  decorative_active=false
  if decorative_finalizing then decorative=nil;decorative_finalizing=nil end
  return true
 end
 local function notice(why)
  local message=tostring(why);local changed=message~=self.reason;self.reason=message
  if menu then menu.notice=message end
  -- Error reporting must not prevent native restoration if the shared file
  -- transport has itself failed. This runs only on a changed notice.
  if changed then pcall(host.log,message)end
 end
 local function sync_bloom()
  if not bloom or bloom_revision==bloom.revision then return end
  bloom_revision=bloom.revision
  if deps.diagnostics then pcall(host.log,'Bloom state: '..bloom.state..'; '..tostring(bloom.reason))end
  if texts.color_status then texts.color_status.label=bloom.status()end
 end
 local function sync_dof()
  if not dof or dof_revision==dof.revision then return end
  dof_revision=dof.revision
  if deps.diagnostics then pcall(host.log,'DoF flag state: '..dof.state..'; '..tostring(dof.reason))end
  if texts.focus_status then texts.focus_status.label=dof.status()end
  -- The native flag is what creates the depth target the scene shader reads.
  if dof.state=='active'and self.active and not scene_enabled and ensure_scene then ensure_scene(true)end
 end
 local function tick_bloom(time)
  if bloom then local ok,why=bloom.tick(time);sync_bloom();if not ok and why then notice(why)end end
  if dof then local ok,why=dof.tick(time);sync_dof();if not ok and why then notice(why)end end
 end
 -- Subject state is published only after explicit actions or known lifecycle
 -- transitions. There is no subject tick, discovery scan or status poll.
 sync_subject=function()
  if self.active and self.pov_visibility then self.pov_visibility.selection_changed()end
  if self.active and self.tracking_backend and self.tracking_backend.request_inventory then self.tracking_backend.request_inventory()end
  if subject then
   local called,value=pcall(subject.status)
   if called and type(value)=='table'then subject_status=value
   else subject_fault='Subject status is unavailable'end
  end
  local s=subject_status
  subject_pending=subject_fault~=nil or s and s.pending==true or false
  subject_holds=subject_pending or s and s.state=='posed'or false
  if not subject_holds then subject_cleanup_attempted=false end
  subject_message=subject_fault or s and s.message or(type(deps.load_subject)=='function'and'Refresh to list up to four subjects'or'Selected-subject backend unavailable')
  subject_revision=subject_revision+1
  local attached=shot and shot.handycam
  if controls.action_camera_mode then controls.action_camera_mode.disabled=attached==true end
  if controls.handycam_position_handle then controls.handycam_position_handle.disabled=not attached or shot.ads_suspended==true end
  if controls.handycam_hide_helmet then controls.handycam_hide_helmet.disabled=attached==true or not self.pov_visibility end
  if not controls.subject_refresh then return end
  local enabled=not attached and subject_opt_in and self.active and not pending_cleanup and self.mode~='shot'and s and s.available==true
  local listed=#(subject_choices or {})
  local extra=subject and subject.camera_choices or {}
  controls.subject_refresh.label=string.format('Find Helldivers (%d found)',listed+#extra)
  controls.subject_refresh.disabled=not self.active or pending_cleanup or self.mode=='shot'or attached or subject_holds
  for i=1,4 do
   local c=controls['subject_select_'..i];local choice=subject_choices and subject_choices[i]
   local camera_choice=extra[i-listed]
   c.hidden=not choice and not camera_choice
   c.label=choice and choice.label or camera_choice and camera_choice.label or'No subject refreshed'
   if choice and choice.id==self.camera_association then c.label=c.label..' (gameplay camera)'end
   c.button_label=choice and s and s.selected==choice.id and'Selected'or'Select'
   if camera_choice then c.button_label=self.camera_choice==camera_choice and 'Following' or 'Follow'end
   c.disabled=not enabled or subject_holds or c.hidden
  end
  controls.subject_pose.disabled=not enabled or subject_pending
  controls.subject_pose_play.disabled=not enabled or subject_pending or not(s and s.selected)or not(simulation and simulation.owns_pose_freeze())
  controls.subject_pose_stop.disabled=not enabled or not subject_holds
  controls.subject_recover.disabled=not subject_pending
  if controls.bone_bend then
   local can_edit=enabled and not subject_pending and s.selected~=nil and simulation~=nil and simulation.owns_pose_freeze()and self.pose_editor~=nil
   for _,id in ipairs({'bone_bend','bone_swing','bone_twist','bone_drag_handle','bone_reset','bone_reset_all','bone_apply'})do
    if controls[id]then controls[id].disabled=not can_edit end
   end
   if texts.bone_status then texts.bone_status.label=self.bone_status()end
   if controls.pose_file then
    local store=self.pose_store;local entries=store and store.list()or{}
    local saveable=store~=nil and(can_edit or self.pose_editor~=nil and self.pose_editor.has_base())
    controls.pose_file.disabled=store==nil
    if controls.pose_load then controls.pose_load.disabled=not(can_edit and #entries>0)end
    if controls.pose_save_new then controls.pose_save_new.disabled=not saveable end
    if controls.pose_overwrite then controls.pose_overwrite.disabled=not(saveable and #entries>0)end
    if controls.pose_delete then controls.pose_delete.disabled=not(store~=nil and #entries>0)end
    if controls.pose_rescan then controls.pose_rescan.disabled=store==nil end
   end
  end
  if texts.subject_pose_status then
   local hint=(deps.shared_keys or input.keyboard_fallback) and subject_holds and ' | Camera keys reach gameplay. Use keys unbound in the game.' or ''
   texts.subject_pose_status.label=(picked_label and picked_label..'  |  'or'')..subject_message..hint
  end
 end
 local function subject_call(method,value)
  local called,ok,why=pcall(subject[method],value)
  if not called then subject_fault='Subject '..method..' failed';why=ok;ok=false
  elseif ok==true then subject_fault=nil end
  local listed,choices=pcall(subject.choices)
  if listed and type(choices)=='table'and #choices<=4 then subject_choices=choices
  else subject_fault='Subject choices are unavailable'end
  sync_subject()
  -- A bone the game moved during a held pose is left to it (steam_subject): name it once.
  local left=subject_status and subject_status.left_to_game
  if left~=self.subject_left_logged then
   self.subject_left_logged=left
   if left then pcall(host.log,'Pose: the game moved '..left..'; left to the game until the pose is reset')end
  end
  local detail=ok~=true and subject_status and subject_status.detail
  detail=type(detail)=='string'and detail:gsub('%c',' '):sub(1,512)or nil
  if method=='refresh' then
   if detail and detail~=self.subject_discovery_detail then pcall(host.log,'Subject discovery detail: '..detail)end
   self.subject_discovery_detail=detail
  else
   -- Reset, recover and pose refusals share generic messages: name each refused
   -- check once until a subject action succeeds (Stop alternates reset/recover).
   local logged=self.subject_failure_details or{};self.subject_failure_details=logged
   local line=detail and'Subject '..method..' detail: '..detail
   if line and not logged[line]then logged[line]=true;pcall(host.log,line)end
   if ok==true then self.subject_failure_details=nil end
  end
  if ok~=true then notice(why or subject_message)end
  return ok==true,why or subject_message
 end
 subject_before_zero=function()
  if subject_holds then return true end
  if deps.freeze_pose_hold then return deps.freeze_pose_hold.prepare(subject,sr.Application.time_since_launch())end
  if deps.freeze_root_hold and deps.freeze_root_hold.prepare then return deps.freeze_root_hold.prepare()end
  return true
 end
 subject_before_time=function()
  if self.freeze_skeleton then local ok,why=self.freeze_skeleton.release('before nonzero time');if not ok then return false,why end end
  if deps.freeze_physics_probe then local ok,why=deps.freeze_physics_probe.release('before nonzero time');if not ok then return false,why end end
  if deps.freeze_root_hold then deps.freeze_root_hold.release()end
  if ragdoll then local ok,why=ragdoll.release();if not ok then return false,why end end
  if not subject_holds then
   if hover then local ok,why=hover.release();if not ok then return false,why end end
   return true,nil,subject_revision
  end
  if subject_cleanup_attempted then return false,subject_message,subject_revision end
  subject_cleanup_attempted=true
  local ok,why=subject_call('resume')
  if not ok and subject_pending then ok,why=self.settle_pending_pose()end
  if ok and hover then ok,why=hover.release()end
  return ok,why,subject_revision
 end
 -- A pose whose restoration cannot finish is recovered, or else given up (bone mode back, no
 -- body writes), so neither Resume nor closing leaves the game frozen (Discord 2026-11-09: a
 -- weapon swap during bone editing did, until Ctrl+Shift+F10). The recovery key comes here too.
 -- A field, not a local: M.new is at Lua 5.1's 200-local limit.
 function self.settle_pending_pose()
  local ok,why=subject_call('recover')
  if ok then return true end
  pcall(host.log,'Pose restoration could not be proven ('..tostring(why)..'); giving the pose up')
  ok,why=subject_call('abandon');if not ok then return false,why end
  local s=subject_status;pcall(host.log,tostring(s and s.message)..(s and type(s.detail)=='string'and'; '..s.detail or''))
  return true
 end
 local function close_subject(explicit_retry)
  if self.freeze_skeleton then local ok,why=self.freeze_skeleton.release('Photo Mode closed',explicit_retry);if not ok then return false,why end end
  if deps.freeze_physics_probe then local ok,why=deps.freeze_physics_probe.release('Photo Mode closed',explicit_retry);if not ok then return false,why end end
  if deps.freeze_root_hold then deps.freeze_root_hold.release()end
  if ragdoll then local ok,why=ragdoll.release();if not ok then return false,why end end
  if not subject then return true end
  if explicit_retry and subject_pending then
   local ok,why=self.settle_pending_pose();if not ok then return false,why end
   subject_close_started=false
  end
  if not subject_close_started then
   subject_close_started=true;subject_cleanup_attempted=true
   local ok,why=subject_call('close')
   if not ok and subject_pending then
    ok,why=self.settle_pending_pose()
    if ok then ok,why=subject_call('close')end
   end
   return ok,why
  end
  return not subject_holds,subject_message
 end
 local function subject_action(method,value,settled)
  if not subject then return false,'Refresh subjects first'end
  if method~='recover'and(not subject_opt_in or not self.active or pending_cleanup or self.mode=='shot'or shot and shot.handycam)then
   return false,'Subject controls are unavailable'
  end
  if self.freeze_skeleton then local ok,why=self.freeze_skeleton.release('subject action: '..method,true);if not ok then return false,why end end
  if deps.freeze_physics_probe then local ok,why=deps.freeze_physics_probe.release('subject action: '..method,true);if not ok then return false,why end end
  if method=='apply'or method=='apply_frame'or method=='hold_bone_transfer'then
   if deps.freeze_root_hold then deps.freeze_root_hold.release()end
   if ragdoll then local ok,why=ragdoll.release();if not ok then return false,why end end
   subject_cleanup_attempted=false;subject_close_started=false
  end
  if method=='refresh'and value==nil and photo then value=photo.pos end
  if method=='apply'then
   if not(simulation and simulation.owns_pose_freeze())then return false,'Freeze Action is required'end
   -- Match the explicit Reset -> Apply workflow. Never layer the next pose
   -- over the previous lease, or apply after an unacknowledged restoration.
   -- Apply two updates later, once the reset body has settled: the cape placement is
   -- captured at the first pose write, and a same-frame Reset+Apply captured it against the
   -- old body (a manual Reset, then Apply, fixed the cape, live 2026-10-29). The settled
   -- call repeats the releases above, as holds may re-engage while it waits. A field, not a
   -- local: M.new is at Lua 5.1's 200-local limit.
   -- Only the first pose waits: a held pose's reset refreshes the body itself, so a change
   -- between poses resets and applies at once, with no gap (user: "the reset only needs to
   -- be done on the first pose change").
   if not settled then
    local first=not subject_holds
    local reset,reason=subject_call('reset')
    if not reset then return false,reason end
    if first then self.pending_pose={id=value,updates=2};return true,'Applying the pose'end
   end
  end
  if method=='apply_frame'then
   if not(simulation and simulation.owns_pose_freeze())then return false,'Freeze Action is required'end
   -- An edited frame refines the held lease, so edits never reset between
   -- them. The first frame takes the proven reset-and-settle path above so the
   -- cape is captured against a settled body.
   if not settled and not self.pose_held()then
    if self.pending_pose and self.pending_pose.frame then self.pending_pose.frame=value;return true,'Applying the pose'end
    local reset,reason=subject_call('reset')
    if not reset then return false,reason end
    self.pending_pose={frame=value,updates=2};return true,'Applying the pose'
   end
  end
  local ok,why=subject_call(method,value)
  if method=='recover'and ok and not subject_opt_in then close_subject(false)end
  if ok and(method=='reset'or method=='recover')then self.clear_pose_edits()end
  if method=='recover'and ok and pending_cleanup then self.close(nil,true)end
  return ok,why
 end
 -- Each update with a pose waiting after its reset; it applies on the second. A method, not
 -- inline in tick: tick is at Lua 5.1's 60-upvalue limit.
 function self.settle_pose()
  local wanted=self.pending_pose;wanted.updates=wanted.updates-1
  if wanted.updates>0 then return end
  self.pending_pose=nil
  local ok,why
  if wanted.frame then ok,why=self.apply_bone_frame(wanted.frame,true)else ok,why=subject_action('apply',wanted.id,true)end
  if not ok then notice(why)end
 end
 -- A bone edit the Helldiver cannot hold (a refused write, or the game putting the body's own
 -- bone mode back) put the pose into recovery: the bone rows were switched off, so the Windows
 -- build hid them and nothing could be undone (Discord, Devist8er, 2026-11-11: "everything
 -- instantly freezes and takes away your ability to undo it"). Recover on the spot instead, else
 -- give the pose up; the working edits stay in the editor and the next change applies them again.
 function self.apply_bone_frame(frame,settled)
  local ok,why=subject_action('apply_frame',frame,settled)
  if ok or not subject_pending then return ok,why end
  local detail=subject_status and type(subject_status.detail)=='string'and'; '..subject_status.detail or''
  pcall(host.log,'Bone edit could not be held ('..tostring(why)..detail..'); releasing the pose, the edits are kept')
  local settled_ok,issue=self.settle_pending_pose()
  if not settled_ok then return false,issue end
  return false,'That bone edit could not be held, so the pose was released. Your edits are kept: change a bone to apply them again'
 end
 -- Pose editor glue. Methods and fields, never locals or tick upvalues: M.new
 -- is at Lua 5.1's 200-local limit and tick at its 60-upvalue limit.
 -- A lease holds a pose only under a catalogue id or 'edited'. The Freeze
 -- skeleton hold's transfer lease also reports 'posed', and an edit over it
 -- must take the reset path (live 2026-11-01: a direct apply saw the released
 -- body as foreign and needed Recover).
 function self.pose_held()
  local s=subject_status
  return subject_holds and s~=nil and type(s.pose)=='string'and s.pose~='freeze-bone-trial'
 end
 function self.pose_label(key)
  for i,id in ipairs(subject_pose_ids or{})do if id==key then return controls.subject_pose.choices[i]or key end end
  return nil
 end
 function self.bone_node()
  local groups=deps.pose_editor and deps.pose_editor.GROUPS;if not groups or not handle then return nil end
  local group=groups[tonumber(handle.get('bone_group'))or 1]or groups[1];if not group then return nil end
  local bone=group.bones[tonumber(handle.get('bone'))or 1]or group.bones[1]
  return bone and bone.node or nil,group,bone
 end
 -- Natural limits follow their row; the ranges are read from the pose bank (deps.pose_limits).
 function self.bone_limits_sync()
  local editor=self.pose_editor;if not editor or not handle then return end
  local on=deps.pose_limits~=nil and controls.bone_limits~=nil and handle.get('bone_limits')==true
  editor.set_limits(on and deps.pose_limits.nodes or nil)
 end
 -- All-Bones mode shows every group's rings until a bone is picked (a ring or a row); a click
 -- away from the rings shows them all again.
 function self.bone_overview()return handle~=nil and handle.get('bone_all')==true and not self.bone_drilled end
 function self.bone_status()
  if not self.pose_editor then return'Pose editor unavailable'end
  if self.bone_overview()and menu and menu.bone_marker then return'All bones: click one to work on its group'end
  local _,group,bone=self.bone_node()
  return self.pose_editor.status(group and group.label,bone and bone.label)
 end
 -- The three sliders show the selected bone's angles; writing them here is
 -- never an edit (self.bone_sync), and stored values are never read back.
 function self.sync_bone_rows()
  if not handle or not controls.bone_bend then return end
  local node,group=self.bone_node();local b,sw,t=0,0,0
  if self.pose_editor and node then self.pose_editor.select(node);b,sw,t=self.pose_editor.angles(node)end
  if controls.bone and group and controls.bone.choices_revision~=group then
   local labels={};for i,item in ipairs(group.bones)do labels[i]=item.label end
   controls.bone.choices=labels;controls.bone.choices_revision=group
  end
  -- Disabled rows still show the working pose: lift the flag only for this guarded write.
  local was={};for _,id in ipairs({'bone_bend','bone_swing','bone_twist'})do was[id]=controls[id].disabled;controls[id].disabled=false end
  self.bone_sync=true;local called,ok,why=pcall(handle.set_many,{bone_bend=b,bone_swing=sw,bone_twist=t});self.bone_sync=false
  for id,value in pairs(was)do controls[id].disabled=value end
  if not called then notice(tostring(ok))elseif ok==false then notice(why)end
  if texts.bone_status then texts.bone_status.label=self.bone_status()end
 end
 function self.bone_selection_changed(id,value)
  if self.bone_sync then return end
  self.bone_drilled=true -- A bone picked by its rows opens its group.
  if self.bone_preview and self.pose_editor then
   -- A drag preview in flight belongs to the bone being left: discard it.
   local node=self.pose_editor.selected();self.bone_preview=nil
   self.pose_editor.set_angles(node,handle.get('bone_bend')or 0,handle.get('bone_swing')or 0,handle.get('bone_twist')or 0,true)
  end
  if id=='bone_group'and controls.bone then
   local groups=deps.pose_editor and deps.pose_editor.GROUPS;local group=groups and groups[tonumber(value)or 1]
   if group and(tonumber(handle.get('bone'))or 1)>#group.bones then self.bone_sync=true;pcall(handle.set,'bone',1);self.bone_sync=false end
  end
  self.sync_bone_rows()
 end
 -- Bone drag previews (menu handle row and the viewport marker): previews go
 -- straight to the editor; the sliders are written once on release behind the
 -- sync guard, or discarded on cancel.
 function self.bone_adjust(values,finish)
   local editor=self.pose_editor
   if not values then
    local saved=self.bone_preview;self.bone_preview=nil
    if not saved or not editor then return true end
    if finish then
     self.bone_sync=true;local called,ok,why=pcall(handle.set_many,saved);self.bone_sync=false
     if not called then notice(tostring(ok))elseif ok==false then notice(why)end
     return true
    end
    editor.set_angles(self.bone_node(),handle.get('bone_bend')or 0,handle.get('bone_swing')or 0,handle.get('bone_twist')or 0,true)
    return true
   end
   if not editor or not self.active or pending_cleanup or not controls.bone_drag_handle or controls.bone_drag_handle.disabled then self.bone_preview=nil;return false end
   self.bone_preview=self.bone_preview or{};local node=self.bone_node()
   if editor.limited()then
    -- The limits judge the three angles together and may stop the bone short: the preview
    -- holds where it stopped, so the drag carries on from there and release commits that.
    if not editor.has_base()then self.adopt_pose_base()end
    local wanted={}
    for _,id in ipairs({'bone_bend','bone_swing','bone_twist'})do
     local v=values[id];wanted[id]=type(v)=='number'and v==v and math.abs(v)<=180 and v or handle.get(id)or 0
    end
    editor.set_angles(node,wanted.bone_bend,wanted.bone_swing,wanted.bone_twist)
    local preview=self.bone_preview;preview.bone_bend,preview.bone_swing,preview.bone_twist=editor.angles(node)
    return true
   end
   for id,axis in pairs({bone_bend='bend',bone_swing='swing',bone_twist='twist'})do
    local v=values[id]
    if type(v)=='number'and v==v and math.abs(v)<=180 then self.bone_preview[id]=v;editor.set_angle(node,axis,v)end
   end
   return true
  end
 function self.clear_pose_edits()
  if not self.pose_editor then return end
  self.pose_editor.clear();self.pose_editor_key=nil;self.bone_preview=nil;self.sync_bone_rows()
 end
 -- Saved poses: numbered files through deps.pose_files. The store is created on
 -- the first subject load, so the 99 probes happen in Photo Mode, not at boot.
 function self.pose_files_sync(rescan)
  local store=self.pose_store;if not store or not controls.pose_file then return false,'Pose files unavailable'end
  if rescan then store.rescan()end
  local labels=store.labels();controls.pose_file.choices=labels;controls.pose_file.choices_revision=labels
  if handle and(tonumber(handle.get('pose_file'))or 1)>#labels then pcall(handle.set,'pose_file',1)end
  if texts.pose_files_status then
   local count=#store.list()
   texts.pose_files_status.label=self.pose_files_message or(count==0 and'No saved poses yet; Save as new writes wj-pose-01.txt'or count..(count==1 and' saved pose'or' saved poses'))
  end
  return true
 end
 function self.pose_file_selected()
  local store=self.pose_store;if not store or not handle then return nil end
  return store.list()[tonumber(handle.get('pose_file'))or 1]
 end
 function self.pose_file_action(kind)
  local store,editor=self.pose_store,self.pose_editor
  if not store then return false,'Pose files unavailable'end
  local function done(message)self.pose_files_message=message;self.pose_files_sync();return true,message end
  local function refuse(why)self.pose_files_message=why;self.pose_files_sync();notice(why);return false,why end
  if kind=='rescan'then self.pose_files_message=nil;return self.pose_files_sync(true)end
  if kind=='save_new'or kind=='overwrite'then
   local frame,meta
   if editor and editor.has_base()then frame=editor.compose_frame(true);meta={label=frame.label,source=editor.base_label()}
   else
    if not(simulation and simulation.owns_pose_freeze())then return refuse('Freeze Action first')end
    local why;frame,why=subject and subject.current_frame()
    if not frame then return refuse(why or'Select a Helldiver in Subject')end
    meta={label='Snapshot',source='snapshot'}
   end
   if kind=='save_new'then
    local number,why=store.save_new(frame,meta);if not number then return refuse(why)end
    self.pose_files_sync()
    for index,entry in ipairs(store.list())do if entry.number==number then pcall(handle.set,'pose_file',index)end end
    return done('Saved as '..string.format('%02d',number))
   end
   local entry=self.pose_file_selected();if not entry then return refuse('Choose a saved pose')end
   local ok,why=store.overwrite(entry.number,frame);if not ok then return refuse(why)end
   return done('Overwrote '..string.format('%02d',entry.number))
  end
  local entry=self.pose_file_selected();if not entry then return refuse('Choose a saved pose')end
  if kind=='delete'then
   local ok,why=store.delete(entry.number);if not ok then return refuse(why)end
   return done('Deleted '..string.format('%02d',entry.number))
  end
  if kind=='load'then
   local frame,why=store.load(entry.number);if not frame then return refuse(why)end
   local ok;ok,why=self.apply_bone_frame(frame);if not ok then return refuse(why)end
   if editor then editor.rebase(frame,frame.label);self.sync_bone_rows()end
   return done('Loaded '..string.format('%02d',entry.number))
  end
  return false,'Unknown pose file action'
 end
 -- Once per update: rebase on a newly applied catalogue pose, then apply a
 -- dirty editor through the same subject action as catalogue poses.
 -- The working pose's base: the held catalogue pose, or a snapshot of the body as it stands.
 function self.adopt_pose_base()
  local editor=self.pose_editor;if not editor or not subject then return false,'Pose editor unavailable'end
  if editor.has_base()then return true end
  local frame,why;local held=self.pose_held()
  if held then frame,why=subject.target_frame()else frame,why=subject.current_frame()end
  if not frame then return false,why end
  local key=subject_status and subject_status.pose or nil
  editor.adopt(frame,held and self.pose_label(key)or'Snapshot');return true
 end
 function self.tick_pose_editor()
  local editor=self.pose_editor;if not editor or not subject then return end
  local s=subject_status;local key=s and s.pose or nil
  if key~=self.pose_editor_key then
   self.pose_editor_key=key
   local label=self.pose_label(key)
   if label then
    local frame=subject.target_frame()
    if frame then editor.rebase(frame,label);self.sync_bone_rows()end
   end
  end
  if not editor.dirty()then return end
  if not(self.active and simulation and simulation.owns_pose_freeze())or subject_pending then return end
  if not(s and s.selected)then
   -- No subject (retired, or another time modifier took over): the working
   -- pose waits for an explicit Refresh and Select, never a silent re-target.
   editor.compose_frame()
   local why='Select a Helldiver in Subject to apply the edits'
   if why~=self.bone_notice then self.bone_notice=why;notice(why)end
   return
  end
  if not editor.has_base()then
   local ok,why=self.adopt_pose_base()
   if not ok then
    if why~=self.bone_notice then self.bone_notice=why;notice(why)end
    return
   end
   -- Angles set before there was a base have met the limits now: the rows show where they stopped.
   if editor.limited()then self.sync_bone_rows()end
  end
  self.bone_notice=nil
  local frame=editor.compose_frame()
  local ok,why=self.apply_bone_frame(frame)
  if not ok then notice(why)end
  if texts.bone_status then texts.bone_status.label=self.bone_status()end
 end
 local function load_subject()
  if not self.active or pending_cleanup or subject_pending or type(deps.load_subject)~='function'then return false,'Subject controls are unavailable'end
  -- Session handles change across mission/lobby transitions. Requalify on an
  -- explicit open/refresh action only, never in the render/update lifecycle.
  if subject and type(subject.session_current)=='function'then
   local called,current,why=pcall(subject.session_current)
   if not called or current==nil then return false,called and why or tostring(current)end
   if current==false then
    local released,reason=close_subject(true);if not released then return false,reason end
    if self.pov_visibility then
     released,reason=self.pov_visibility.release();if not released then return false,reason end
    end
    if self.tracking_backend and self.tracking_backend.release then self.tracking_backend.release()end
    subject=nil;subject_status=nil;subject_fault=nil;subject_opt_in=false;subject_choices={}
    subject_pending=false;subject_holds=false;subject_cleanup_attempted=false;subject_close_started=false
    self.subject_discovery_detail=nil;self.subject_failure_details=nil
    pcall(host.log,'Subject session changed: previous leases released; requalifying on explicit action')
   end
  end
  if subject_opt_in then return true end
  if not subject then
   local called,value=pcall(deps.load_subject,sr,function()return simulation and simulation.owns_pose_freeze()or false end,subject_backend)
   if not called or type(value)~='table'then notice(called and'Subject pose factory unavailable'or value);return false,'Subject pose factory unavailable'end
   for _,name in ipairs({'status','choices','refresh','select','apply','reset','recover','close','resume','invalidate','apply_frame','target_frame','current_frame'})do
    if type(value[name])~='function'then notice('Subject controller is incomplete');return false,'Subject controller is incomplete'end
   end
   local labels,ids={},{}
   if type(value.catalog)~='table'or #value.catalog==0 or #value.catalog>213 then return false,'Subject catalog is unavailable'end
   for i,item in ipairs(value.catalog)do
    if type(item)~='table'or type(item.id)~='string'or type(item.label)~='string'or #item.label>512 or item.label:find('%c')then return false,'Subject catalog is invalid'end
    ids[i],labels[i]=item.id,item.label
   end
   subject=value;subject_pose_ids=ids;subject_choices={}
   controls.subject_pose.choices=labels;controls.subject_pose.choices_revision=value.catalog
  end
  if deps.pose_editor and not self.pose_editor then self.pose_editor=deps.pose_editor.new();self.bone_limits_sync()end
  self.pose_editor_key=nil;self.sync_bone_rows()
  if deps.pose_files and deps.pose_editor and not self.pose_store and type(host.config_dir)=='string'then self.pose_store=deps.pose_files.storage(host.config_dir);self.pose_store_fresh=true end
  self.pose_files_sync(false)
  subject_opt_in=true;subject_close_started=false;subject_cleanup_attempted=false;sync_subject()
  if self.pov_visibility then
   self.pov_visibility.queue_player(handle.get('hide_player'))
   if self.pov_visibility.queue_weapons then self.pov_visibility.queue_weapons(handle.get('hide_weapons'))end
   for _,group in ipairs({'helmet','torso','cape'})do self.pov_visibility.queue(group,handle.get('handycam_hide_'..group))end
  end
  return true
 end
 -- A picked character becomes the focus and lighting subject; a Helldiver is
 -- also selected for poses. The unit handle is used only within this frame.
 local function pick_subject(x,y,o,depth,audit)
  local width,height=sr.Gui.resolution()
  local f,r=photo.forward,photo.right
  local up=deps.lens.up(f,r,photo.path_roll or photo.roll or o.roll)
  local fov=photo.path_fov or(o.fov>0 and math.rad(o.fov)or initial.fov)
  if handle.get('action_camera_mode')==6 and deps.follow_target then
   local called,reader,node=pcall(deps.follow_target.surface,sr,{pos=photo.pos,forward=f,right=r,up=up,fov=fov},x,y,width,height,depth)
   self.part_target=called and reader or nil
   local message=called and ('Camera attachment selected: node '..node) or tostring(reader):gsub('^.-%.lua:%d+: ','')
   notice(message);return called,message
  end
  local hit,why=pick.pick({pos=photo.pos,forward=f,up=up,fov=fov},x,y,width,height,math.max(24,height*.04),depth,audit)
  if not hit then notice(why);return false,why end
  local distance=math.max(.1,math.min(200,math.floor(hit.distance*1000+.5)/1000))
  if controls.focus_distance and not controls.focus_distance.disabled then
   autofocus_write=true;handle.set('focus_distance',distance);autofocus_write=false
  end
  if controls.light_subject_distance and not controls.light_subject_distance.disabled then handle.set('light_subject_distance',distance)end
  local message=hit.label..string.format(' selected (%.1f m)',hit.distance)
  self.clicked_target=nil
  if hit.helldiver and deps.follow_target then
   local ok,reader=pcall(deps.follow_target.target,sr,hit.unit)
   if ok then self.clicked_target=reader end
  end
  if hit.helldiver and subject and type(subject.select_unit)=='function'then
   if subject_holds then message=message..'; reset the held pose to pose it'
   elseif subject_action('refresh',hit.center)then
    local had=subject_status~=nil and subject_status.selected~=nil
    local ok,reason=subject_call('select_unit',hit.unit)
    if not ok then
     message=message..'; '..tostring(reason)..(self.clicked_target and '; Follow camera ready' or '')
    elseif had then self.clear_pose_edits()end
   end
  elseif not hit.helldiver then message=message..' for focus and lighting; poses need a Helldiver'end
  picked_label=message;sync_subject();notice(message)
  return true
 end
 -- On open, list the current subjects and select the one nearest the camera.
 local function auto_subject(point)
  if not subject or subject_holds or subject_pending or type(subject.select_nearest)~='function'then return end
  if subject_action('refresh',point)then subject_call('select_nearest',point)end
 end
 local function flush_roll()
  if photo and photo.roll~=nil then
   local value=photo.roll;photo.roll=nil
   local ok,why=handle.set('roll',value)
   if ok==false then notice(why);return false,why end
  end
  return true
 end
 local function stop_path()
  if path then path.stop()end
  if photo and photo.path_fov then
   local ok,why=handle.set_many({roll=(photo.path_roll+180)%360-180,fov=math.deg(photo.path_fov)})
   if ok==false then notice(why);return false,why end
   photo.path_fov,photo.path_roll=nil,nil
  end
  return true
 end
 -- A binding id reads the loader's bindings helper when it hosts that key, else the virtual
 -- key in our settings; a number is a raw virtual key (ESC, modifiers, other menus' keys).
 local function held(key)
  if type(key)=='string'then
   if hosted and hosted.hosted(key)then
    if not(input.keyboard_isolated and input.keyboard_isolated())then return hosted.down(key)end
    local code=hosted.code(key);return code~=nil and input.down(code)
   end
   key=handle.get(key)
  end
  return input.down(key)
 end
 local function edge(key)
  local down=held(key);local value=down and not edges[key];edges[key]=down;return value
 end
 -- Other menus (LLL manager, MCM) open over Photo Mode. Their keys are read at
 -- open; pressing one yields our captured input while camera, freeze and UI
 -- state stay held, and our lease is retaken once that menu has closed.
 local handoff,handoff_keys
 local function menu_key(value)return type(value)=='number'and value%1==0 and value>=7 and value<=255 and value~=27 end
 local function read_handoff_keys()
  local keys={};local own={}
  for _,id in ipairs({'toggle_key','focus_key','hide_controls_key','lock_camera_key','screenshot_key','slowmo_key','handycam_key'})do own[handle.get(id)]=true end
  local loader=rawget(_G,'LiveLuaLoader')
  if type(loader)=='table'and type(loader.open_manager)=='function'then
   local key=45
   if type(loader.get_loader_option)=='function'then
    local ok,values=pcall(loader.get_loader_option,'manager_ui')
    if ok and type(values)=='table'and menu_key(values.menu_toggle_key)then key=values.menu_toggle_key end
   end
   keys[#keys+1]={label='Live Lua Loader',key=key,is_open=function()return false end,
    open=function()local ok,why=pcall(loader.open_manager);return ok,not ok and tostring(why)or nil end}
  end
  local mcm=rawget(_G,'DBFMCM')
  if type(mcm)=='table'and type(mcm.open)=='function'and type(mcm.is_open)=='function'then
   local key=46
   if type(mcm.menu_binding_status)=='function'then
    local ok,status=pcall(mcm.menu_binding_status)
    if ok and type(status)=='table'and menu_key(status.global_key)then key=status.global_key end
   end
   keys[#keys+1]={label='Mod Configuration Menu',key=key,is_open=function()local ok,value=pcall(mcm.is_open);return ok and value==true end,
    open=function()local ok,done,why=pcall(mcm.open);if not ok then return false,tostring(done)end;return done~=false,why end}
  end
  local usable={};for _,entry in ipairs(keys)do if not own[entry.key]then usable[#usable+1]=entry end end
  return usable
 end
 local generic_yields,generic_yield_at=0,nil
 local function yield_input(entry,now)
  if not entry then
   -- Repeated unexplained input loss (lease taken back, failed samples) ends
   -- in the ordinary full close rather than a held scene with no input.
   if generic_yield_at and now-generic_yield_at<2 then generic_yields=generic_yields+1 else generic_yields=1 end
   generic_yield_at=now
   if generic_yields>5 then notice('Photo input keeps failing; Photo Mode closed');self.close(true);return false end
  end
  local ok,why=input.release()
  -- A refused release still enters the bounded 4 Hz retake path; set_mode
  -- retries the release itself, so this never repeats every frame.
  if not ok then notice(why);entry=nil end
  menu.suspend();sample_sequence=sample_sequence+1
  handoff={entry=entry,phase=entry and'wait'or'open',started=now,up=0,next_try=now+.25}
  return true
 end
 -- Per-session state reset at every open (kept out of open: upvalue limit).
 local function begin_session()
  handoff,handoff_keys=nil,read_handoff_keys()
  decorative_fault,generic_yields,generic_yield_at=nil,0,nil
 end
 local function handoff_tick(now)
  local h=handoff
  if h.phase=='wait'then
   if h.entry.is_open()then h.phase,h.next_try='open',now+.25;return end
   -- Our capture consumed the key press, so open explicitly once it is up.
   if input.down(h.entry.key)then h.up=0 else h.up=h.up+1 end
   if h.up>=2 then
    local ok,why=h.entry.open();h.phase,h.next_try='open',now+.25
    if not ok then notice(why or(h.entry.label..' did not open'))end
   elseif now-h.started>3 then h.phase='open'end
   return
  end
  if now<h.next_try then return end
  h.next_try=now+.25
  if h.entry and h.entry.is_open()then return end
  -- Nobody else holds input yet ours is still refused: stop after 5 s.
  if not h.entry and now-h.started>5 then
   local called,status=pcall(service.status)
   if not called or type(status)~='table'or status.owner==nil then notice('Photo input could not be retaken; Photo Mode closed');self.close(true);return end
  end
  -- Acquisition is refused while the loader manager or MCM owns input.
  local ok=input.set_mode(self.mode=='camera'and'camera'or'menu')
  if not ok then return end
  for key in pairs(edges)do edges[key]=held(key)end
  handoff=nil;sample_sequence=sample_sequence+1;menu.suspend()
 end
 local function bookmark_context()
  if subject_backend then
   local ok,frame=pcall(subject_backend.frame)
   if not ok then return nil end
   return{world=frame.world,unit=frame.identity,position=frame.position}
  end
  return camera.bookmark_context()
 end
 local function bookmark_status()
  if bookmark and texts.saved_camera_status then texts.saved_camera_status.label=bookmark.status()end
 end
 local function save_camera()
  if not bookmark or not self.active or pending_cleanup then return false,'Start Photo Mode first'end
  if not stop_path()or not flush_roll()then return false,self.reason end
  local ok,why=bookmark.save(bookmark_context(),photo,
   {roll=handle.get('roll'),fov=handle.get('fov')},handle.get('saved_camera_radius'))
  bookmark_status();if not ok then notice(why)end;return ok,why
 end
 local function read_options()
  if options_revision~=core.revision then
   options=deps.options.read(handle,controls)
   if deps.engine_time_only and not deps.depth_shaders then options.dof_mode=1;if (options.scene_shader or 1)>6 then options.scene_shader=1 end end
   options_revision=core.revision
  end
  return options
 end
 local director_photo={}
 local director
 local function player_frame()
  if deps.player_frame then return deps.player_frame()end
  if subject_backend then return subject_backend.frame()end
  -- No native player backend (Boot Mod Loader): shots are relative to the selected Helldiver.
  if subject and type(subject.anchor_frame)=='function'then
   local frame,why=subject.anchor_frame()
   if type(frame)~='table'then return nil,why or'Select a Helldiver in Subject'end
   return{local_owner=true,identity=frame.identity,yaw=frame.yaw,position=frame.position,bones=frame.bones}
  end
  return nil,'Local player unavailable'
 end
 if deps.director then director=deps.director.new(director_photo,player_frame,host.config_dir..'/director-shots.ini',host.log)end
 local function director_status()
  if not director then return end
  if controls.director_slot then controls.director_slot.choices=director.list()end
  if texts.director_status then texts.director_status.label=director.status end
 end
 -- The Photo camera as Director input, and a Director placement back onto the camera, in one
 -- table: M.new is at Lua 5.1's 200-local limit.
 local director_bridge={}
 function director_bridge.input()
  director_photo.active=true;director_photo.pos=copy(photo.pos)
  director_photo.view={yaw=math.atan2(photo.forward[2],photo.forward[1]),pitch=math.asin(math.max(-1,math.min(1,photo.forward[3])))}
  director_photo.options={fov=handle.get('fov'),roll=handle.get('roll')};director_photo.input={sequence=sample_sequence}
 end
 function director_bridge.output()
  photo.pos=copy(director_photo.pos);photo.view=director_photo.view;photo.target=nil
  local yaw,pitch=photo.view.yaw,photo.view.pitch;local c=math.cos(pitch)
  photo.forward={math.cos(yaw)*c,math.sin(yaw)*c,math.sin(pitch)}
  photo.right={math.sin(yaw),-math.cos(yaw),0}
 end
 local function director_action(action)
  if not director or not photo or not self.active or pending_cleanup or self.mode=='shot'then return false,'Place the Photo camera first'end
  if not stop_path()or not flush_roll()then return false,self.reason end
  director_bridge.input()
  local ok,why=director[action](handle.get('director_slot'),handle)
  if ok and action=='recall'then director_bridge.output()end
  director_status();if not ok then notice(why)end;return ok,why
 end
 -- Closing remembers the camera relative to the player (the selected Helldiver under Boot
 -- Mod Loader) so the next open returns there. It never holds up the close.
 function director_bridge.remember()
  if not director or not photo or not self.active or pending_cleanup or self.mode=='shot'or not handle.get('return_to_last_camera')then return end
  local called,ok,why=pcall(function()
   if not stop_path()or not flush_roll()then return false,self.reason end
   director_bridge.input();return director.remember()
  end)
  if not called or not ok then host.log('Last camera not remembered: '..tostring(called and why or ok))end
 end
 -- Opening returns to that camera, relative to the player as it stands now. A method, not a
 -- local: open() is at Lua 5.1's 60-upvalue limit.
 function self.return_to_last_camera()
  if not director or not handle.get('return_to_last_camera')then return end
  director_bridge.input()
  local called,returned=pcall(director.return_to_last,handle)
  if called and returned then director_bridge.output();photo.roll=nil end
 end
 function self.native_lens_status()return native_lens and native_lens.message or'Native lens inactive',native_lens and native_lens.ready or false end
 local function unhook()
  if wrapper and rawget(_G,'render')==wrapper then rawset(_G,'render',prior)end
  wrapper,prior=nil,nil
 end
 local function release_grain()
  if not grain_view then return true end
  local ok,why=grain_view.release()
  if ok==false then return false,why or 'Film grain cleanup pending'end
  grain_view,grain_commands,grain_phase=nil,nil,nil
  return true
 end
 local function capture_state()
  local world,generation
  if self.active and not pending_cleanup then world,generation=camera.scene()end
  capture_context.scene=world~=nil and world==capture_world and generation==capture_generation and capture_scene or nil
  capture_context.session=sr.Network and sr.Network.game_session()
  capture_context.focused=self.active and not pending_cleanup and input.focused()
  capture_context.frame_id=capture_completed_frame
  return capture_context
 end
 local function capture_notice()
  local result=capture.result()
  if not result then return end
  -- A backend that names its own files (Chef's chef.capture) says which one it wrote.
  if result.state=='succeeded'then notice('Screenshot saved: '..(capture_backend.saved_name and capture_backend.saved_name(result.output_path)or result.output_path))
  elseif result.state=='cleanup_blocked'then notice('Screenshot cleanup unconfirmed; press Screenshot to retry')
  elseif result.state=='failed'then notice('Screenshot failed: '..tostring(result.reason))
  elseif result.state=='cancelled'then notice('Screenshot cancelled: '..tostring(result.reason))end
 end
 local function capture_tick()
  if not capture then return end
  local before=capture.state()
  if before=='idle'or before=='cleanup_blocked'then return end
  capture.tick(capture.active()and capture_state()or nil)
  if capture.state()~=before then capture_notice()end
 end
 -- The label names the game's current output color space (render setting).
 local function screenshot_label()
  if not(capture and controls.screenshot)then return end
  local ok,hdr=pcall(sr.Application.render_setting,'hdr_enabled')
  controls.screenshot.button_label=ok and hdr==true and'Take screenshot (HDR)'or'Take screenshot (SDR)'
 end
 function self.screenshot()
  if not capture then return false,'Screenshot unavailable'end
  screenshot_label()
  if capture.state()=='cleanup_blocked'then
   local ok,why=capture.cancel('User requested screenshot cleanup retry');capture_notice();return ok,why
  end
  if not self.active or pending_cleanup then return false,'Screenshot unavailable'end
  if capture.busy()then return false,'Screenshot already active'end
  if menu.editing_key()or menu.editing_text()then return false,'Finish editing before taking a screenshot'end
  capture_world,capture_generation=camera.scene();capture_scene={}
  capture_sequence=capture_sequence+1
  -- Plain ASCII, one direct basename under the service's fixed directory.
  -- The service validates the path and never replaces an existing file.
  local stamp=string.format('%.0f',sr.Application.time_since_launch()*1000000)
  local name='War-Journalist-'..os.date('%Y%m%d-%H%M%S')..'-'..stamp..'-'..capture_sequence..'.'..(capture_backend.extension or'png')
  local path=capture_backend.output_directory:gsub('[/\\]+$','')..'/'..name
  local ok,why=capture.begin({output_token=name,output_path=path},capture_state())
  if ok then menu.suspend()else notice(why)end
  return ok,why
 end
 self.capture=capture
 function self.close(clear_time,automatic,subject_retry)
  self.part_target,self.clicked_target,self.camera_choice=nil,nil,nil
  director_bridge.remember()
  deferred_shot=nil;self.pending_pose=nil
  -- Bone edits outlive the close and apply again on the next open (user 2026-11-02: "remember
  -- the pose even if the menu closes and reopens to preserve work"); an editor without edits clears.
  if self.pose_editor then
   if self.pose_editor.edited()then self.pose_editor.touch()else self.pose_editor.clear()end
   self.pose_editor_key=nil;self.bone_preview=nil
  end
  if handycam then handycam.reset()end
  if photo then photo.handy_roll=nil end
  if capture then capture.close('Photo Mode closed')end
  if not pending_cleanup then close_persisted=false;close_persist_reason=nil;base_cleanup_done=false;full_time_released=false;time_cleanup_done=false
   input_cleanup_blocked,input_cleanup_reason=nil,nil
  end
  full_cleanup=full_cleanup or clear_time==true
  self.state='closing';pending_cleanup=true
  -- A refused release retains the captured lease. Its failed sample cannot
  -- supply recovery keys; only an explicit close/disable may retry cleanup.
  if automatic==true and input_cleanup_blocked then return false,input_cleanup_reason end
  local subject_ok,subject_why=close_subject(subject_retry==true)
  if hover and hover.owned()then
   -- The neutralizing field must survive a real resumed engine update. Keep
   -- keyboard capture until that field is restored, including close retries.
   if not subject_ok then notice(subject_why);return false,subject_why end
   local ok,why
   if full_cleanup then ok,why=simulation.release()else ok,why=simulation.resume()end
   if not ok then notice(why);return false,why end
   ok,why=hover.release();if not ok then notice(why);return false,why end
   ok,why=hover.cleanup();if not ok then notice(why);return false,why end
  end
  if subject_ok and base_cleanup_done and full_cleanup and not full_time_released and simulation then
   local ok,why=simulation.release();if not ok then notice(why);return false,why end
   full_time_released=true;time_cleanup_done=true
  end
  if not base_cleanup_done then
  if simulation and subject_ok then
   local ok,why
   if full_cleanup then ok,why=simulation.release()else ok,why=simulation.resume()end
   if not ok then notice(why);return false,why end
    if full_cleanup then full_time_released=true end
    time_cleanup_done=true
  end
  if not close_persisted then
   -- Saving the last lens is best effort during exit. A broken settings pipe
   -- must never starve camera/input restoration or be retried each frame.
   close_persisted=true
   for _,save in ipairs({stop_path,flush_roll})do
    local called,ok,why=pcall(save)
    if not called or ok==false then close_persist_reason=close_persist_reason or tostring(called and why or ok)end
   end
   if path then path.clear()end
  end
  if lighting then
   local called,ok,why=pcall(lighting.close)
   if not called then notice(ok);return false,ok end
   if ok==false then notice(why);return false,why end
  end
  local called,ok,why=pcall(camera.close)
  if not called then notice(ok);return false,ok end
  if ok==false then notice(why);return false,why end
  called,ok,why=pcall(input.release)
  if not called or ok~=true then
   local reason=called and why or ok
   notice(reason or'Gameplay input restoration requires explicit retry')
   input_cleanup_blocked,input_cleanup_reason=true,self.reason
   return false,reason or input_cleanup_reason
  end
  input_cleanup_blocked,input_cleanup_reason=nil,nil
  unhook()
  if menu then
   called,ok,why=pcall(menu.close)
   if not called then notice(ok);return false,ok end
   if ok==false then notice(why);return false,why end
  end
  if scene then local ok,why=scene.release();if not ok then notice(why);return false,why end end
  called,ok,why=pcall(overlay.release)
  if not called then notice(ok);return false,ok end
  if ok==false then notice(why);return false,why end
  called,ok,why=pcall(release_grain)
  if not called then notice(ok);return false,ok end
  if ok==false then notice(why);return false,why end
  local retired,reason=close_decorative(false)
  if not retired then notice(reason);return false,reason end
  base_cleanup_done=true;self.active=false;self.focus_suspended=nil;handoff=nil;pick_click,pick_held,picked_label,pick_pending=nil,nil,nil,nil
  if self.tracking_backend and self.tracking_backend.release then self.tracking_backend.release()end
  photo,initial,shot=nil,nil,nil
  if self.handycam_ads then self.handycam_ads.reset()end
  end
  -- Subject failure never returns before camera/input/UI retirement. Time stays
  -- frozen until its independent owned-state barrier can be explicitly retired.
  if subject_ok and simulation and not time_cleanup_done then
   local ok,why;if full_cleanup then ok,why=simulation.release()else ok,why=simulation.resume()end
   if not ok then notice(why);return false,why end
   time_cleanup_done=true;if full_cleanup then full_time_released=true end
  end
  -- Final disposal can fail after base cleanup has already succeeded. Its
  -- retained ownership must remain a separate barrier on every close retry.
  if decorative_finalizing then
   local retired,reason=close_decorative(true)
   if not retired then notice(reason);return false,reason end
  end
  if hover then local ok,why=hover.dispose();if not ok then notice(why);return false,why end end
  if native_lens then local ok,why=native_lens.release();if not ok then notice(why);return false,why end end
  if deps.movement_probe then local ok,why=deps.movement_probe.release('Photo Mode closed');if not ok then notice(why);return false,why end end
  native_lens_fault=nil;if native_lens then native_lens.reacquires=nil end
  if hud then local ok,why=hud.release();if not ok then notice(why);return false,why end;hud_reason=nil end
  if visibility then
   local ok,why=visibility.release()
   if not ok then notice(why);return false,why end
  end
  if self.pov_visibility then local ok,why=self.pov_visibility.release();if not ok then notice(why);return false,why end end
  if bloom then
   local ok,why=bloom.close(automatic~=true);sync_bloom()
   if not ok then notice(why);return false,why end
  end
  if not subject_ok then notice(subject_why);return false,subject_why end
  if dof then
   local ok,why=dof.close(automatic~=true);sync_dof()
   if not ok then notice(why);return false,why end
  end
  pending_cleanup=false;full_cleanup=false;self.state='closed'
  if close_persist_reason then notice('Camera restored; lens settings were not saved: '..close_persist_reason)end
  close_persist_reason=nil
  return true
 end
 function self.focus()
  pick_pending,pick_click=nil,nil
  if not self.active or pending_cleanup then return false end
  if self.mode=='shot'then return false,'Return using the Photo Mode key'end
  if shot and shot.handycam then return self.begin_shot()end
  if not stop_path()then return false,self.reason end
  flush_roll();photo.target=nil
  if photo.view then photo.view.target_yaw=nil;photo.view.target_pitch=nil end
  local next_mode=self.mode=='menu'and'camera'or'menu'
  local ok,why=input.set_mode(next_mode)
  if not ok then notice(why);self.mode=next_mode;yield_input(nil,sr.Application.time_since_launch());return false,why end
  self.mode=next_mode;menu.suspend();sample_sequence=sample_sequence+1
  return true
 end
 local function hide()
  if handle.get('hide_controls')or handle.get('clean_view')then
   return handle.set_many({hide_controls=false,clean_view=false})
  end
  return handle.set('hide_controls',not handle.get('hide_controls'))
 end
 local function reset()
  for id,c in pairs(controls)do
   if not c.disabled and c.default~=nil and(deps.options.defaults[id]~=nil or id=='light_subject_distance')then handle.set(id,c.default)end
  end
 end
 -- WASD and Q/E by key position (Z/Q/S/D and A/E on AZERTY) when the helper read the layout.
 local keys=host.key_positions or{}
 -- Arrow-key host (Chef): a key still on its WASD default (was) becomes its arrow.
 if host.arrow_keys==true then
  keys={forward=38,back=40,left=37,right=39,roll_left=keys.roll_left,roll_right=keys.roll_right,arrows=true}
 end
 local bindings={
  {id='toggle_key',type='keybind',label='Photo mode toggle',default=80},
  {id='handycam_key',type='keybind',label='Start / end Handycam',default=34,retired=122,disabled=not handycam},
  {id='focus_key',type='keybind',label='Switch camera / menu focus',default=9},
  {id='hide_controls_key',type='keybind',label='Show / hide photo controls',default=72},
  {id='lock_camera_key',type='keybind',label='Lock / unlock camera',default=76},
  {id='forward_key',type='keybind',label='Move forward',default=keys.forward or 87,was=keys.arrows and 87},
  {id='back_key',type='keybind',label='Move backward',default=keys.back or 83,was=keys.arrows and 83},
  {id='left_key',type='keybind',label='Move left',default=keys.left or 65,was=keys.arrows and 65},
  {id='right_key',type='keybind',label='Move right',default=keys.right or 68,was=keys.arrows and 68},
  {id='up_key',type='keybind',label='Move up',default=16},
  {id='down_key',type='keybind',label='Move down',default=17},
  {id='roll_left_key',type='keybind',label='Roll left',default=keys.roll_left or 81},
  {id='roll_right_key',type='keybind',label='Roll right',default=keys.roll_right or 69},
  {id='screenshot_key',type='keybind',label='Screenshot key',default=19,disabled=not capture},
  {id='slowmo_key',type='keybind',label='Slow-motion key',default=220,disabled=not simulation},
  {id='recover_input_key',type='keybind',label='Recovery key (Ctrl+Shift)',default=121},
  {id='recover_input',type='button',label='Recover gameplay input',on_activate=function()return self.close(true,nil,true)end},
  {id='runtime_status',type='text',label='Runtime: '..tostring(rawget(_G,'jit')and jit.version or _VERSION)}}
 if deps.hosted_bindings then
  table.insert(bindings,1,{id='keys_status',type='text',label='Keys are shared with '..tostring(deps.hosted_bindings.window or'the loader\'s settings window')..'; they pause while chat is open.'})
 end
 local movement={
  {id='speed',type='slider',label='Movement speed (m/s)',default=3,min=.1,max=50,step=.1},
  {id='wheel_step',type='slider',label='Wheel speed change (%)',default=20,min=5,max=100,step=5},
  {id='look_sensitivity',type='slider',label='Camera look sensitivity',default=.15,min=.01,max=1,step=.01},
  {id='roll_speed',type='slider',label='Roll speed (degrees/s)',default=45,min=1,max=180,step=1},
  {id='freeze_player',type='toggle',label='Freeze Action',default=true,disabled=not simulation,
   on_change=function(value)
    if freeze_sync or not self.active or self.mode=='shot'or not simulation then return end
    local ok,why;if value then ok,why=simulation.freeze()else ok,why=simulation.resume()end
    if not ok then
     notice(why)
     local actual=simulation.frozen==true or simulation.preparing==true
     if value~=actual then freeze_sync=true;pcall(handle.set,'freeze_player',actual);freeze_sync=false end
    end
    sync_subject()
   end},
  {id='slowmo_speed',type='slider',label='Slow motion speed',default=.2,min=.05,max=1,step=.05,fine_step=.01,
   disabled=not simulation,on_change=function(value)
    if simulation then local ok,why=simulation.set_slowmo(simulation.slowmo_active,value);if not ok then notice(why)end end
   end},
  {id='freeze_hint',type='text',label=deps.engine_time_only and 'Solo Freeze uses 1e-14 when a live Hover Pack is present; otherwise zero. Resume restores selected speed.'or'Solo true-zero pause. Hover Pack controls settle before freezing; Resume restores the selected speed.'}}
 local light_ids={light_add=true,light_selected=true,light_enabled=true,light_kind=true,
  light_intensity=true,light_color=true,light_range=true,light_cone=true,light_right=true,
  light_forward=true,light_up=true,light_follow=true,light_place=true,light_remove=true,light_clear=true,
  light_aim=true,light_preset=true,light_apply_preset=true,light_subject_distance=true,light_follow_player=true,
  light_setup_slot=true,light_setup_save=true,light_setup_recall=true,light_setup_clear=true}
 local function light_action(action,value)
  if not lighting then return false,'Lighting backend unavailable'end
  local ok,why=lighting.action(action,value);if not ok then notice(why)end;return ok,why
 end
 local function subject_light(action)
  if not lighting or not photo then return false,'Place the Photo camera first'end
  local name=deps.options.light_presets[handle.get('light_preset')]
  local ok,why=lighting.subject(action,light_frame(),handle.get('light_subject_distance'),name)
  if not ok then notice(why)end;return ok,why
 end
 local function lighting_setup(action)
  if not lighting or not presets or not photo then return false,'Lighting setup storage unavailable'end
  local ok,why=lighting.setup(action,presets,handle.get('light_setup_slot'),light_frame(),handle.get('light_subject_distance'))
  refresh_setups();if not ok then notice(why)end;return ok,why
 end
 local function path_action(action)
  if not path or not photo then return false,'Open Photo Mode first'end
  if not stop_path()then return false,self.reason end
  local ok,why=true
  if action=='add'then
   flush_roll();local o=read_options();local f=photo.forward
   ok,why=path.add({pos=photo.pos,yaw=math.atan2(f[2],f[1]),pitch=math.asin(math.max(-1,math.min(1,f[3]))),
    roll=o.roll,fov=o.fov>0 and math.rad(o.fov)or initial.fov,
    duration=handle.get('path_duration'),transition=handle.get('path_transition')})
  elseif action=='remove'then ok,why=path.remove(handle.get('path_point'))
  elseif action=='clear'then path.clear()
  elseif action=='play'then ok,why=path.play(sr.Application.time_since_launch())end
  sync_path(action=='add'and ok~=false and path.count()or nil);if ok==false then notice(why)end;return ok,why
 end
 local function shot_context()
  local world,generation=camera.scene()
  local session=sr.Network and sr.Network.game_session()
  return world,generation,session
 end
 local function check_shot()
  if not shot then return false,'Action shot is unavailable'end
  local world,generation,session=shot_context()
  if not world or world~=shot.world or generation~=shot.generation or session~=shot.session then
   return false,'Action shot ended: session or camera changed'
  end
  return true
 end
 function self.begin_shot(play_path,refreeze_override)
  if not self.active or self.mode=='shot'or pending_cleanup then return false,'Place the Photo camera first'end
  local continuing=shot and shot.handycam
  if continuing then
   local ok,why=check_shot()
   if not ok then notice(why);self.close(true);return false,why end
  end
  local handheld=continuing or handle.get('action_camera_mode')==2
  if handheld and not handycam then return false,'Handycam player backend unavailable'end
  if handheld and not visibility and not self.pov_visibility then return false,'Handycam requires verified helmet hiding'end
  if handheld and play_path then return false,'Choose Placed camera for a recorded path'end
  local head
  if handheld then
   local called,value=pcall((self.tracking_backend or subject_backend).head_frame)
   if not called then notice(value);if continuing then self.close(true)end;return false,value end;head=value
   if continuing and head.identity~=shot.player_identity then
    local why='Handycam subject changed';notice(why);self.close(true);return false,why
   end
   if visibility then local ready,why=visibility.ready();if not ready then notice(why);return false,why end end
  end
  -- Follow player: Pivot stays where it was placed and turns with the selected Helldiver;
  -- Pin keeps its offset and orientation and moves with it.
  local follow=not handheld and({'pivot','pin','look','part'})[(handle.get('action_camera_mode')or 1)-2]
  if follow then
   if play_path then return false,'Choose Placed camera for a recorded path'end
   local backend=self.tracking_backend or subject_backend
   local reader
   if follow=='part' then reader=self.part_target
   else reader=self.clicked_target or (backend and backend.head_frame) end
   if not reader then return false,'Double-click the subject or attachment point first'end
   local called,frame=pcall(reader)
   if not called or not frame then return false,tostring(frame or 'Camera target unavailable')end
   if follow=='look' and frame.root_handle and deps.follow_target then
    local ok,value=pcall(deps.follow_target.target,sr,frame.root_handle)
    if not ok then return false,tostring(value)end
    reader=value;frame=reader()
   end
   follow=deps.look.follow_start(follow,photo.pos,photo.forward,frame.head,frame.position,frame.yaw,frame.pitch,frame.basis)
   follow.identity,follow.read=frame.identity,reader
  end
  if play_path and(not path or path.count()<2)then notice('Record at least two camera points');return false,self.reason end
  if not stop_path()then return false,self.reason end
  flush_roll()
  local world,generation,session=shot_context()
  if not world or not session then notice('Action shot session unavailable');return false,self.reason end
  local was_frozen=refreeze_override;if was_frozen==nil then was_frozen=simulation and(simulation.frozen or simulation.preparing)or false end
  local ready,issue=subject_before_time();if not ready then notice(issue);return false,issue end
  if simulation then
   local ok,why=simulation.resume();if not ok then notice(why);return false,why end
  end
  if hover and hover.owned()then
   local ok,why=hover.cleanup()
   if not ok then deferred_shot={play_path=play_path,refreeze=was_frozen};notice(why);return true,why end
  end
  local ok,why=input.release()
  if not ok then notice(why);self.close(true);return false,why end
  local now=sr.Application.time_since_launch()
  if continuing then shot.refreeze=was_frozen
  else
   shot={world=world,generation=generation,session=session,refreeze=was_frozen,started=now,check_at=now}
   shot.handycam=handheld;shot.player_identity=head and head.identity;shot.follow=follow or nil
  end
  if handheld and not continuing then
   handycam.reset()
   if visibility then
    visibility.queue({hide_player=true,hide_armour=true,hide_weapons=true,hide_cape=true})
    local hidden,reason=visibility.flush(0)
    if not hidden then notice(reason);self.close(true);return false,reason end
   end
  end
  if handheld and self.pov_visibility then
   self.pov_visibility.queue('helmet',true)
   local hidden,reason=self.pov_visibility.flush()
   if not hidden then notice(reason);self.close(true);return false,reason end
  end
  self.mode='shot';menu.suspend();photo.target=nil
  sync_subject()
  if photo.view then photo.view.target_yaw=nil;photo.view.target_pitch=nil end
  if play_path then
   ok,why=path.play(now)
   if not ok then notice(why);self.reposition_shot();return false,why end
  end
  texts.cinema_status.label=handheld and'Handycam attached; Photo Mode key opens settings'or'Action shot active; Photo Mode key returns to placement'
  return true
 end
 function self.toggle_handycam()
  if not handycam or disposed or pending_cleanup then return false,'Handycam is unavailable'end
  if shot and shot.handycam then return self.close()end
  if self.active and self.mode=='shot'then local ok,why=self.reposition_shot();if not ok then return false,why end end
  if not self.active then local ok,why=self.open();if not ok then return false,why end end
  local ok,why=handle.set('action_camera_mode',2)
  if not ok then notice(why);return false,why end
  return self.begin_shot()
 end
 function self.reposition_shot()
  if not self.active or self.mode~='shot'or pending_cleanup then return false,'No action shot is active'end
  local ok,why=check_shot()
  if not ok then notice(why);self.close(true);return false,why end
  -- The Photo key is processed before the next simulation tick. Consume an
  -- already observed foreign takeover here too, before considering refreeze.
  if simulation and simulation.reason then shot.refreeze=false end
  -- Reacquire only our cursor lease. Never replace another menu's owner.
  ok,why=input.set_mode('menu');if not ok then
   notice(why);if input.pending_restore()then self.close(true)end;return false,why
  end
  if not stop_path()then self.close(true);return false,self.reason end
  local refreeze=shot.refreeze
  -- Menu focus does not end a Handycam session or reset smoothing/visibility.
  local attached=shot.handycam
  if not attached then shot=nil end
  self.mode='menu';menu.suspend();pick_pending,pick_click=nil,nil
  sample_sequence=sample_sequence+1;last_time=sr.Application.time_since_launch()
  texts.cinema_status.label=attached and'Handycam attached; return to camera to continue, or End action shot'or'Place a camera, then begin an action shot'
  if refreeze and simulation then
   ok,why=simulation.freeze()
   if not ok then notice(why);self.close(true);return false,why end
  elseif simulation and not simulation.frozen and not simulation.preparing and handle.get('freeze_player')then
   -- A foreign time modifier may have revoked our pause during the shot.
   -- Reflect that single transition without reapplying its old preference.
   freeze_sync=true;local called,accepted=pcall(handle.set,'freeze_player',false);freeze_sync=false
   if not called or accepted==false then notice('Freeze setting synchronization failed')end
  end
  sync_subject()
  return true
 end
 local function scene_status(message)
  if texts.scene_status then
   if texts.scene_status.label~=message then host.log(message)end
   texts.scene_status.label=message
  end
 end
 local function scene_controls(enabled)
  for _,id in ipairs({'scene_shader','scene_strength','fog_distance','fog_density','scene_depth_range','exposure','contrast','saturation','dof_mode','dof_quality','dof_strength','bokeh_shape','focus_mode'})do
   if controls[id]then controls[id].disabled=not enabled end
  end
 end
 ensure_scene=function(explicit)
  if scene_enabled then return true end
  if not deps.load_scene or not self.active or pending_cleanup then return false end
  if not scene then local ok,value=pcall(deps.load_scene,sr);if not ok then scene_status(tostring(value));return false,value end;scene=value end
  -- Only an explicit event clears the overlay's error latch.
  if explicit and scene.rearm then scene.rearm()end
  local ok,why=scene.ready()
  if not ok then
   -- Bounded backoff (0.25, 0.5, 1, 2 s) covers targets the renderer creates a
   -- few frames after DoF is enabled; afterwards only an explicit event retries.
   if scene_retries<4 then scene_retry_at=sr.Application.time_since_launch()+.25*2^scene_retries;scene_retries=scene_retries+1 end
   scene_status('Scene effects waiting: '..tostring(why));return false,why
  end
  scene_enabled,scene_retry_at=true,nil;scene_controls(true);scene_status('Scene effects ready')
  return true
 end
 -- Return to player moves the Photo camera back to its opening view, offset by
 -- any player movement since then. It never closes, so time stays frozen.
 local function return_to_player()
  if not self.active or pending_cleanup or self.mode=='shot'or not initial then return false,'Open Photo Mode first'end
  if not stop_path()then return false,self.reason end
  local pos=copy(initial.position)
  if initial_player and subject_backend then
   local ok,frame=pcall(subject_backend.frame)
   if ok and type(frame)=='table'and type(frame.position)=='table'then
    for axis=1,3 do pos[axis]=pos[axis]+frame.position[axis]-initial_player[axis]end
   end
  end
  photo.pos=pos;photo.forward,photo.right=deps.look.level(initial.forward)
  photo.view,photo.target,photo.roll=nil,nil,nil;sample_sequence=sample_sequence+1
  return true
 end
 local pages=deps.options.pages(reset,return_to_player,deps.composition,{camera_controls=movement,without_ai=true,
  without_depth_shaders=deps.engine_time_only==true and not deps.depth_shaders,
  pose_groups=deps.pose_editor and deps.pose_editor.GROUPS or nil,
  bone_select_change=function(id,value)self.bone_selection_changed(id,value)end,
  bone_angle_change=function(id,value)
   if self.bone_sync or not self.pose_editor then return end
   -- With limits on, the base is taken first so the row can show at once where the bone stopped.
   if self.pose_editor.limited()and not self.pose_editor.has_base()then self.adopt_pose_base()end
   local ok,why=self.pose_editor.set_angle(self.bone_node(),id:sub(6),value)
   if not ok then notice(why)elseif why==true then self.sync_bone_rows()end
  end,
  bone_limits_change=function()self.bone_limits_sync()end,
  bone_reset=function()if not self.pose_editor then return false,'Pose editor unavailable'end;self.pose_editor.reset_bone(self.bone_node());self.sync_bone_rows();return true end,
  bone_reset_all=function()if not self.pose_editor then return false,'Pose editor unavailable'end;self.pose_editor.reset_all();self.sync_bone_rows();return true end,
  bone_apply=function()if not self.pose_editor then return false,'Pose editor unavailable'end;self.pose_editor.touch();return true end,
  pose_rescan=function()return self.pose_file_action('rescan')end,
  pose_save_new=function()return self.pose_file_action('save_new')end,
  pose_overwrite=function()return self.pose_file_action('overwrite')end,
  pose_load=function()return self.pose_file_action('load')end,
  pose_delete=function()return self.pose_file_action('delete')end,
  director_save=function()return director_action('save')end,
  director_recall=function()return director_action('recall')end,
  director_clear=function()return director_action('clear')end,
  subject_change=function(id,value)
   if id=='hide_weapons'and self.pov_visibility and self.pov_visibility.queue_weapons then
    if self.active then self.pov_visibility.queue_weapons(value)end
    return
   end
   if id=='hide_player'and self.pov_visibility and self.pov_visibility.queue_player then
    if self.active then
     self.pov_visibility.queue_player(value)
     if value and self.tracking_backend and self.tracking_backend.request_inventory then self.tracking_backend.request_inventory(true)end
    end
    return
   end
   -- Core publishes values before callbacks, and advances revision after them.
   -- Invalidate here so this click queues the committed values, not the last frame.
   options_revision=nil
   if id=='handycam_hide_helmet'or id=='handycam_hide_torso'or id=='handycam_hide_cape'then if self.pov_visibility and self.active then self.pov_visibility.queue(id:sub(15),id=='handycam_hide_helmet'and shot and shot.handycam and true or value)end;return end
   if visibility and self.active and not pending_cleanup and not(shot and shot.handycam)then visibility.queue(read_options())end
  end,
  save=bookmark and save_camera,clear=bookmark and function()bookmark.clear();bookmark_status();return true end,
  screenshot=capture and self.screenshot or nil,
  path_add=function()return path_action('add')end,path_remove=function()return path_action('remove')end,
  path_clear=function()return path_action('clear')end,path_play=function()return path_action('play')end,
  subject_pose_play=function()return subject_action('apply',subject_pose_ids and subject_pose_ids[handle.get('subject_pose')])end,
  subject_pose_stop=function()
   -- Reset recovers automatically when the plain restoration is refused.
   local ok,why=subject_action('reset')
   if not ok and subject_pending then ok,why=subject_action('recover')end
   return ok,why
  end,
  cinema_begin=function()local ok,why=self.begin_shot();if not ok and why then notice(why)end;return ok,why end,
  cinema_reposition=function()if self.mode=='shot'then return self.reposition_shot()else return self.focus()end end,
  cinema_end=function()return self.close()end,
  path_change=function(id)
   if path_sync or not path or not photo then return end
   if not stop_path()then return end
   local index=handle.get('path_point')
   if id=='path_point'then sync_path()
   else local ok,why=path.configure(index,handle.get('path_duration'),handle.get('path_transition'))
    if not ok then notice(why)end end
  end,
  light_change=function(id,value)if lighting and not light_sync then local ok,why=lighting.change(id,value);if not ok then notice(why)end end end,
  light_add=function()return light_action('create')end,
  light_place=function()return light_action('place_at_camera')end,
  light_aim=function()return subject_light('aim')end,
  light_apply_preset=function()return subject_light('preset')end,
  light_setup_save=function()return lighting_setup('save')end,
  light_setup_recall=function()return lighting_setup('recall')end,
  light_setup_clear=function()return lighting_setup('clear')end,
  light_remove=function()return light_action('remove')end,
  light_clear=function()return light_action('release','User cleared lights')end})
 pages[#pages+1]={id='camera' ,name='Controls',require_confirmation=false,controls=bindings}
 if type(deps.load_subject)=='function'then for _,page in ipairs(pages)do if page.id=='subject'then
  local rows={{id='subject_refresh',type='button',label='Refresh subjects (up to four)',button_label='Refresh',on_activate=function()
   local ok,why=load_subject();if not ok then return false,why end
   local had=subject_status~=nil and subject_status.selected~=nil
   self.clicked_target,self.camera_choice=nil,nil
   local done,reason=subject_action('refresh',photo and photo.pos);if done and had then self.clear_pose_edits()end;return done,reason end}}
  if deps.freeze_bone_probe then rows[#rows+1]={id='subject_freeze_bone_test',type='button',label='Test frozen bone transfer (6 seconds)',on_activate=function()
   local ok,why=deps.freeze_bone_probe.start(subject,sr.Application.time_since_launch(),subject_action)
   if not ok then notice(why)end;return ok,why
  end}end
  if deps.freeze_root_flip and deps.freeze_root_hold then rows[#rows+1]={id='subject_freeze_body_flip',type='button',label='Flip body 180 degrees / undo',on_activate=function()
   local ok,why=false,'Select a Helldiver with Freeze on; end Handycam and release any held pose first'
   if self.active and not pending_cleanup and not subject_holds and not(shot and shot.handycam)and simulation and simulation.owns_zero()and subject
    and not(self.freeze_skeleton and self.freeze_skeleton.active())then
    local called,frame=pcall(subject.tracking_frame)
    if called and frame then ok,why=deps.freeze_root_hold.flip_body(frame)end
   end
   notice(why);return ok,why
  end}end
  if deps.freeze_pose_probe then rows[#rows+1]={id='subject_freeze_pose_test',type='button',label='Test full skeleton hold (6 seconds)',on_activate=function()
   local ok,why=false,'Select a Helldiver with Freeze on; end Handycam and release any held pose first'
   if self.active and not pending_cleanup and not subject_holds and not(shot and shot.handycam)and simulation and simulation.owns_zero()and subject
    and not(deps.freeze_physics_probe and deps.freeze_physics_probe.active())then
    ok,why=deps.freeze_pose_probe.start(subject,sr.Application.time_since_launch())
   end
   if not ok then notice(why)end;return ok,why
  end}end
  if deps.freeze_physics_probe then rows[#rows+1]={id='subject_freeze_physics_test',type='button',label='Test physics off/on (6 seconds)',on_activate=function()
   local ok,why=false,'Select a Helldiver with Freeze on; end Handycam and release any held pose first'
   if self.active and not pending_cleanup and not subject_holds and not(shot and shot.handycam)and simulation and simulation.owns_zero()and subject
    and not(self.freeze_skeleton and self.freeze_skeleton.active())then
    local called,frame=pcall(subject.tracking_frame)
    if called and frame then ok,why=deps.freeze_physics_probe.start(frame,sr.Application.time_since_launch())end
   end
   if not ok then notice(why)end;return ok,why
  end}end
  for i=1,4 do local index=i
   rows[#rows+1]={id='subject_select_'..i,type='button',label='No subject refreshed',button_label='Select',
    on_activate=function()
     local choices=subject_choices or {}
     local choice=choices[index]
     local extra=subject and subject.camera_choices
     if not choice and extra and extra[index-#choices] then
      local row=extra[index-#choices]
      local ok,reader=pcall(deps.follow_target.target,sr,row.unit)
      if not ok then notice(reader);return false,reader end
      local cleared,reason=subject.clear_selection()
      if not cleared then notice(reason);return false,reason end
      self.clear_pose_edits()
      self.camera_choice,self.clicked_target=row,reader
      sync_subject();notice('Camera follows this Helldiver. Poses require the stock rig.')
      return true
     end
     if not choice then return false end
     local had=subject_status and subject_status.selected
     local ok,why=subject_action('select',choice.id)
     if ok then self.clicked_target,self.camera_choice=nil,nil;if had then self.clear_pose_edits()end end
     return ok,why
    end}
  end
  rows[#rows+1]={id='subject_recover',type='button',label='Recover subject pose',on_activate=function()return subject_action('recover')end}
  for i=#rows,1,-1 do table.insert(page.controls,1,rows[i])end
 end end end
 if path then for _,page in ipairs(pages)do if page.id=='director'then
  for index,c in ipairs(page.controls)do if c.id=='path_play'then
   table.insert(page.controls,index+1,{id='path_shot',type='button',label='Play path as action shot',
    on_activate=function()return self.begin_shot(true)end});break
  end end
 end end end
 for _,page in ipairs(pages)do if page.id=='lighting'then
  for index,c in ipairs(page.controls)do if c.id=='light_apply_preset'then
   table.insert(page.controls,index,{id='light_subject_distance',type='slider',label='Lighting subject distance (m)',
    default=5,min=.1,max=1000,step=.1,commit_on_blur=true});break
  end end
  for _,c in ipairs(page.controls)do if c.id=='light_preset_hint'then
   c.label='Aim and presets use a point ahead of the camera at Lighting subject distance.'
  end end
 end end
 local supported={fov=true,focal_preset=true,roll=true,roll_preset=true,lock_camera=true,camera_smoothing=true,smoothing_strength=true,
  frame=true,grid=true,filter=true,filter_strength=true,vignette=true,vignette_width=true,grain=true,grain_size=true,
  logo=true,logo_size=true,logo_color=true,logo_opacity=true,logo_x=true,logo_y=true,
  hide_controls=true,clean_view=true,show_legend=true,legend_open=true,legend_docked=true,legend_tab_y=true,legend_columns=true,
  legend_x=true,legend_y=true,legend_size=true,tab_layout=true,menu_x=true,menu_y=true,menu_scale=true,menu_opacity=true,
  speed=true,wheel_step=true,look_sensitivity=true,roll_speed=true,reset_photo=true,recenter=true,saved_camera_radius=true,
  cinema_begin=true,cinema_reposition=true,cinema_end=true,cinema_notification=true,action_camera_mode=true}
 if deps.decorative_overlay then for _,id in ipairs({'shader','shader_opacity','shader_scale','shader_animate'})do supported[id]=true end end
 if deps.load_native_lens or deps.engine_shader_lens then supported.focus_distance=true;supported.aperture=true end
 if handycam then supported.handycam_intensity=true;supported.handycam_lag_ms=true;supported.handycam_forward_cm=true;supported.handycam_up_cm=true;supported.handycam_right_cm=true;supported.handycam_yaw_deg=true;supported.handycam_pitch_deg=true;supported.handycam_position_handle=true end
 if self.pov_visibility then if self.pov_visibility.queue_player then supported.hide_player=true end;if self.pov_visibility.queue_weapons then supported.hide_weapons=true end;supported.handycam_hide_helmet=true;supported.handycam_hide_torso=true;supported.handycam_hide_cape=true end
 if visibility then for _,id in ipairs({'hide_player','hide_armour','hide_weapons','hide_cape'})do supported[id]=true end end
 if director then for _,id in ipairs({'director_slot','director_save','director_recall','director_clear','return_to_last_camera'})do supported[id]=true end end
 if bookmark then supported.save_camera=true;supported.clear_saved_camera=true end
 if simulation then supported.freeze_player=true;supported.slowmo_speed=true end
 if type(deps.load_subject)=='function'then for _,id in ipairs({'subject_refresh','subject_select_1','subject_select_2',
  'subject_select_3','subject_select_4','subject_recover','subject_pose','subject_pose_play','subject_pose_stop'})do supported[id]=true end end
 if deps.pose_editor and type(deps.load_subject)=='function'then for _,id in ipairs({'bone_group','bone','bone_bend','bone_swing','bone_twist','bone_drag_handle','bone_reset','bone_reset_all','bone_apply','bone_marker','bone_all','bone_limits'})do supported[id]=true end end
 if deps.pose_files and deps.pose_editor and type(deps.load_subject)=='function'then for _,id in ipairs({'pose_file','pose_load','pose_save_new','pose_overwrite','pose_delete','pose_rescan'})do supported[id]=true end end
 if deps.freeze_bone_probe and type(deps.load_subject)=='function'then supported.subject_freeze_bone_test=true end
 if deps.freeze_physics_probe and type(deps.load_subject)=='function'then supported.subject_freeze_physics_test=true end
 if deps.freeze_pose_probe and type(deps.load_subject)=='function'then supported.subject_freeze_pose_test=true end
 if deps.freeze_root_flip and deps.freeze_root_hold and type(deps.load_subject)=='function'then supported.subject_freeze_body_flip=true end
 if hud then supported.hide_hud=true end
 if bloom then supported.bloom=true end
 if dof then supported.dof=true end
 if capture then supported.screenshot=true end
 if path then for _,id in ipairs({'path_add','path_remove','path_clear','path_play','path_shot','path_point','path_duration','path_transition'})do supported[id]=true end end
 for _,c in ipairs(bindings)do supported[c.id]=not c.disabled end
 for _,page in ipairs(pages)do for _,c in ipairs(page.controls)do
  if c.type~='text'and c.type~='section'then
   c.disabled=not supported[c.id]
   controls[c.id]=c
  elseif c.id and c.id:match('_status$')then texts[c.id]=c end
 end end
 handle=core.register({id='dbf_freecam',name='War Journalist',pages=pages})
 controls=core.mods.dbf_freecam.controls
 screenshot_label()
 -- Registration copies definitions. Keep live status references on those
 -- registered rows, not on the discarded construction tables.
 texts={}
 for _,page in ipairs(core.mods.dbf_freecam.pages)do for _,c in ipairs(page.controls)do
  -- Registration clones definitions. Dynamic lists and callbacks must update
  -- the registered controls consumed by both validation and rendering.
  if c.id then controls[c.id]=c end
  if c.type=='text'and c.id and c.id:match('_status$')then texts[c.id]=c end
 end end
 if deps.hosted_bindings then
  local rows={}
  for _,c in ipairs(bindings)do
   if c.type=='keybind'and controls[c.id]and not controls[c.id].disabled then
    local value=handle.get(c.id);if c.was and value==c.was then value=c.default end
    rows[#rows+1]={id=c.id,label=c.label,default=value,retired=c.retired}
   end
  end
  hosted=deps.hosted_bindings.factory.new(deps.hosted_bindings.api,rows,deps.input.key_names,host.log)
  for _,row in ipairs(rows)do if hosted.hosted(row.id)then
   -- A key set here is written through to the helper, so both places agree.
   local control=controls[row.id];control.key_label=function()return hosted.label(row.id)end
   control.on_change=function(value)local ok,why=hosted.set(row.id,value);if not ok then notice(why)end end
  end end
  deps.legend.hosted_label=hosted.label
 end
 if deps.decorative_overlay and controls.shader then
  controls.shader.on_change=function(value)
   decorative_fault=nil -- An explicit choice retries a parked overlay.
   if value>1 and decorative then
    local ok,why=decorative.invalidate();if not ok then notice(why)end
   end
  end
 end
 if controls.subject_refresh then
  controls.subject_pose.on_change=function()
   if subject_holds and not subject_pending then
    return subject_action('apply',subject_pose_ids and subject_pose_ids[handle.get('subject_pose')])
   end
   sync_subject()
  end
  for _,page in ipairs(core.mods.dbf_freecam.pages)do for _,c in ipairs(page.controls)do if c.id=='subject_pose_hint'then
   c.label='The Helldiver nearest the camera is selected on open. Double-click a character to choose another; poses apply to Helldivers while Freeze Action holds.'
  end end end
 end
 sync_subject()
 director_status()
 shader_status(deps.decorative_overlay and'Choose a decorative overlay'or'Decorative overlay adapter unavailable')
 if bloom then
  controls.bloom.on_change=function(value)
   if not self.active or pending_cleanup then return end
   local ok,why=bloom.request(value);sync_bloom();if not ok and why then notice(why)end
  end
  sync_bloom()
 end
 if dof then
  controls.dof.on_change=function(value)
   if not self.active or pending_cleanup then return end
   local ok,why=dof.request(value);sync_dof();if not ok and why then notice(why)end
  end
  sync_dof()
 end
 controls.action_camera_mode.choices={'Placed camera',handycam and'First-person handycam'or'First-person handycam (player unavailable)','Follow player - Pivot','Follow player - Pin','Follow look','Pin to picked part'}
 texts.cinema_status.label='Place a camera, then begin an action shot'
 for _,page in ipairs(core.mods.dbf_freecam.pages)do for _,c in ipairs(page.controls)do if c.id=='cinema_hint'then
  c.label='Move and fight while the camera holds its shot. Your Photo Mode key returns to placement and restores Freeze Action.'
 end end end
 sync_path=function(preferred)
  if not path then return end
  local choices={};for i=1,path.count()do choices[i]='Point '..i end
  if #choices==0 then choices[1]='No recorded points'end
  controls.path_point.choices=choices
  local index=math.max(1,math.min(path.count(),preferred or handle.get('path_point')))
  local p=path.point(index);local values={path_point=index}
  if p then values.path_duration=p.duration;values.path_transition=p.transition end
  path_sync=true;local called,ok,why=pcall(handle.set_many,values);path_sync=false
  if not called or ok==false then error(called and why or ok)end
  texts.path_status.label=path.count()..' camera points recorded'
 end
 if path then
  controls.path_play.label='Preview camera path'
  for _,page in ipairs(core.mods.dbf_freecam.pages)do for _,c in ipairs(page.controls)do if c.id=='path_hint'then
   c.label='Preview within Photo Mode. Smooth transitions or timed cuts; Tab stops playback. Points clear on exit.'
  end end end
  sync_path()
 end
 -- Expand coupled optical values before the core's single persistence commit.
 -- Post-commit callbacks would require a second save and can strand a preset
 -- label if that save fails. These wrappers cover UI edits, resets and batches.
 local set_value,set_values,get_value=handle.set,handle.set_many,handle.get
 local lens_fields={fov=true,focal_preset=true,roll=true,roll_preset=true}
 -- Historical files can contain a shortcut that disagrees with its actual
 -- lens value. Present that as Custom without requiring a disk write on entry.
 local preset_display={focal_preset={field='fov',tolerance=.0011},roll_preset={field='roll',tolerance=.01}}
 handle.get=function(id)
  if self.handycam_drag_values and self.handycam_drag_values[id]~=nil then return self.handycam_drag_values[id]end
  if self.bone_preview and self.bone_preview[id]~=nil then return self.bone_preview[id]end
  if id=='handycam_hide_helmet'and shot and shot.handycam then return true end
  local value=get_value(id);local cached=preset_display[id]
  if not cached then return value end
  local actual=get_value(cached.field)
  if cached.preset~=value or cached.actual~=actual then
   cached.preset,cached.actual=value,actual
   local target=id=='focal_preset'and deps.options.preset_fov(value)or deps.options.roll_presets[value]
   cached.value=target~=nil and target~=false and math.abs(actual-target)>cached.tolerance and 1 or value
  end
  return cached.value
 end
 local function lens_values(values)
  local expanded={};for key,value in pairs(values)do expanded[key]=value end
  for _,pair in ipairs({{'fov','focal_preset',.0011},{'roll','roll_preset',.01}})do
   local field,preset,tolerance=pair[1],pair[2],pair[3]
   if values[preset]~=nil then
    local target
    if preset=='focal_preset'then target=deps.options.preset_fov(values[preset])
    else target=deps.options.roll_presets[values[preset]]end
    if target~=nil and target~=false then
     if values[field]~=nil then
      local value=values[field]
      if type(value)~='number'or value~=value or math.abs(value-target)>tolerance then
       return nil,'Lens value conflicts with its preset'
      end
     end
     expanded[field]=target
    end
   elseif values[field]~=nil then expanded[preset]=1 end
  end
  return expanded
 end
 handle.set_many=function(values)
  local coupled=false;for key in pairs(values)do if lens_fields[key]then coupled=true;break end end
  if not coupled then return set_values(values)end
  local expanded,why=lens_values(values)
  if not expanded then notice(why);return false,why end
  local pending_photo=photo
  local path_fov=pending_photo and pending_photo.path_fov
  local path_roll=pending_photo and pending_photo.path_roll
  local replacing_path=path_fov and(expanded.fov~=nil or expanded.roll~=nil)
  if replacing_path then
   -- Editing a lens takes over from preview at its current frame. Preserve
   -- the other path lens value in the same transaction before stopping it.
   if expanded.fov==nil then expanded.fov=math.deg(path_fov);expanded.focal_preset=1 end
   if expanded.roll==nil then expanded.roll=(path_roll+180)%360-180;expanded.roll_preset=1 end
   pending_photo.path_fov,pending_photo.path_roll=nil,nil
  end
  -- A mixed batch may run enabled=false's close callback during commit. Hide
  -- the superseded keyboard roll before callbacks, restoring it on refusal.
  local replacing_roll=pending_photo and expanded.roll~=nil
  local pending_roll=replacing_roll and pending_photo.roll or nil
  if replacing_roll then pending_photo.roll=nil end
  local called,ok,why=pcall(set_values,expanded)
  if not called or ok==false then
   if replacing_roll and photo==pending_photo then pending_photo.roll=pending_roll end
   if replacing_path and photo==pending_photo then pending_photo.path_fov,pending_photo.path_roll=path_fov,path_roll end
   notice((called and why or ok)or'Lens settings could not be saved')
   if not called then error(ok,0)end
  elseif replacing_path and photo==pending_photo and path then path.stop()end
  return ok,why
 end
 handle.set=function(id,value)
  if lens_fields[id]then return handle.set_many({[id]=value})end
  local ok,why=set_value(id,value)
  if id=='focus_distance'and not autofocus_write and ok~=false and not controls.focus_mode.disabled then set_value('focus_mode',1)end
  return ok,why
 end
 deps.menu.legend_factory=deps.legend
 menu=deps.menu.new(view,{focus=self.focus,hide=hide,exit=self.close,hide_unavailable=deps.engine_time_only==true,
  version=host.version and('v'..host.version..(host.build and(' build '..host.build)or''))or nil,
  -- Bone handle drag: previews go straight to the editor; the sliders are
  -- written once on release, behind the sync guard, or discarded on cancel.
  bone_adjust=function(values,finish)return self.bone_adjust(values,finish)end,
  handycam_adjust=function(values,finish)
   if not values then
    local saved=self.handycam_drag_values;self.handycam_drag_values=nil;options_revision=nil
    if finish and saved and self.active and shot and shot.handycam and not pending_cleanup then
     local ok,why=handle.set_many(saved);if ok==false then notice(why)end;return ok
    end
    return true
   end
   if not(self.active and shot and shot.handycam and self.mode=='menu')or pending_cleanup then self.handycam_drag_values=nil;options_revision=nil;return false end
   self.handycam_drag_values=self.handycam_drag_values or{}
   for _,id in ipairs({'handycam_right_cm','handycam_up_cm','handycam_forward_cm','handycam_yaw_deg','handycam_pitch_deg'})do
    local v=values[id];local limit=id=='handycam_yaw_deg'and 180 or id=='handycam_pitch_deg'and 89 or 30
    if type(v)=='number'and v==v and math.abs(v)<=limit then self.handycam_drag_values[id]=v end
   end
   options_revision=nil
   return true
  end,
  freeze=simulation and function()
   -- A pending (hover-settling) freeze counts as engaged, so this cancels it.
   local value=not(simulation.frozen or simulation.preparing)
   if handle.get('freeze_player')~=value then return handle.set('freeze_player',value)end
   local ok,why;if value then ok,why=simulation.freeze()else ok,why=simulation.resume()end
   if not ok then notice(why)end;sync_subject();return ok,why
  end or nil,
  freeze_state=simulation and function()return simulation.frozen or simulation.preparing,self.active and not pending_cleanup and self.mode~='shot',simulation.preparing end or nil,
  slowmo=simulation and function()return self.toggle_slowmo()end or nil,
  slowmo_state=simulation and function()return simulation.slowmo_active,not pending_cleanup and not simulation.pending_restore end or nil,
  hud_binding=deps.input_policy and deps.input_policy.require_keyboard==true and function()
   return service.capabilities.hud_binding_label or'Unavailable',service.capabilities.hud_binding_warning
  end or nil,
  hud=hud and function()return handle.set('hide_hud',not handle.get('hide_hud'))end or nil})
 menu.bind(handle,core.mods.dbf_freecam.pages)
 -- An input service without an OS cursor (Boot Mod Loader's engine input) moves a virtual one.
 menu.draw_pointer=type(service.capabilities)=='table'and service.capabilities.virtual_cursor==true
 -- On an arrow-key host (Chef) the panel follows the movement keys; elsewhere W/S/A/D as before.
 if keys.arrows then
  function menu.selection_keys()
   local up,down,left,right=handle.get('forward_key'),handle.get('back_key'),handle.get('left_key'),handle.get('right_key')
   if hosted then
    up,down=hosted.code('forward_key')or up,hosted.code('back_key')or down
    left,right=hosted.code('left_key')or left,hosted.code('right_key')or right
   end
   return up,down,left,right
  end
 end
 -- Tabs are Shift + value keys there, not Q/E.
 menu.shift_tabs=keys.arrows==true;if deps.legend then deps.legend.shift_tabs=keys.arrows==true end
 if deps.gizmos and lighting then
  menu.light_gizmos=deps.gizmos.new(light_action)
  menu.prepare_light_gizmos=function(w,h,focused,hidden)
   local items=self.active and focused and not hidden and lighting.markers()or nil
   if not items then menu.light_gizmos.update(nil,nil,nil,w,h,false);return end
   local frame=light_frame();frame.world,frame.scene_epoch=lighting.scene()
   local o=read_options();local fov=photo.path_fov or(o.fov>0 and math.rad(o.fov)or initial.fov)
   menu.light_gizmos.update(items,frame,fov,w,h,true)
  end
 end
 if deps.pose_marker and deps.gizmos and deps.pose_editor then
  -- Ring at the selected bone, dot at its parent: display only, read per draw.
  menu.bone_marker=deps.pose_marker.new(deps.gizmos.project,{
   get=function(id)return handle.get(id)end,
   adjust=function(values,finish)return self.bone_adjust(values,finish)end,
   -- A click on another ring is an ordinary bone selection.
   select=function(node)
    if self.bone_overview()then
     -- The overview: open the clicked bone's group. The group row goes first, as it relabels the bone row.
     local g,b=deps.pose_editor.locate(node);if not g then return false end
     local called,ok=pcall(handle.set,'bone_group',g);if not called or ok==false then return false end
     called,ok=pcall(handle.set,'bone',b);self.bone_drilled=true;self.sync_bone_rows()
     return called and ok~=false
    end
    local _,group=self.bone_node();if not group then return false end
    for index,bone in ipairs(group.bones)do if bone.node==node then local called,ok=pcall(handle.set,'bone',index);return called and ok~=false end end
    return false
   end,
   -- A click on the scene away from the group's rings: all bones again.
   away=function()
    if handle.get('bone_all')~=true or not self.bone_drilled then return end
    self.bone_drilled=nil;if texts.bone_status then texts.bone_status.label=self.bone_status()end
   end,
   -- A ring dragged to a world point: its parent bone (one of this group's) turns so the
   -- ring follows, bone length kept. Nothing is moved in space.
   aim=function(node,point)
    local editor=self.pose_editor;local _,group=self.bone_node()
    if not(node and group and editor and subject and controls.bone_drag_handle and not controls.bone_drag_handle.disabled)then return false end
    local parent=type(subject.node_parent)=='function'and subject.node_parent(node)or 0
    local bone,parent_bone;for _,b in ipairs(group.bones)do if b.node==node then bone=b end;if b.node==parent then parent_bone=b end end
    if not parent_bone then
     local why=string.format('%s hangs from %s, outside this group: grab the next ring down the chain',bone and bone.label or'This bone',deps.pose_editor.rig_names[parent]or'the body')
     if why~=self.bone_notice then self.bone_notice=why;notice(why)end
     return false
    end
    local ok,why=self.adopt_pose_base();if not ok then notice(why);return false end
    local nf,pf=subject.node_frame(node),subject.node_frame(parent)
    local grand=subject.node_parent(parent);local gf=grand and grand>0 and subject.node_frame(grand)or nil
    local base=editor.base_rotation(parent)
    if not(nf and pf and base)then return false end
    local b,sw,t=deps.pose_editor.aim(base,gf and gf.rotation or{0,0,0,1},pf.rotation,pf.position,nf.position,point)
    if not b then notice(sw);return false end
    editor.set_angles(parent,b,sw,t)
    return true
   end})
  -- One ring per bone of the selected group, or in the All-Bones overview of every group, each
  -- with its parent's position for the bone line. A node is read once per draw.
  menu.prepare_bone_marker=function(w,h,focused,hidden)
   local node,group;if self.pose_editor then node,group=self.bone_node()end
   local shown=self.active and focused and not hidden and node~=nil and group~=nil and subject~=nil and handle.get('bone_marker')==true and subject_status~=nil and subject_status.selected~=nil and type(subject.node_frame)=='function'
   if not shown then menu.bone_marker.update(nil,nil,nil,w,h,nil,nil,false);return end
   local overview=self.bone_overview()
   if texts.bone_status and self.bone_overview_shown~=overview then self.bone_overview_shown=overview;texts.bone_status.label=self.bone_status()end
   local items,frames={},{}
   local function frame_of(index)
    local fr=frames[index];if fr==nil then fr=subject.node_frame(index)or false;frames[index]=fr end
    return fr or nil
   end
   local function add(bone,index)
    local fr=frame_of(bone.node);if not fr then return end
    local item={node=bone.node,group=index,position=fr.position}
    local parent=type(subject.node_parent)=='function'and subject.node_parent(bone.node)or 0
    local pf=parent and parent>0 and frame_of(parent)or nil
    if pf then item.parent=pf.position end
    items[#items+1]=item
   end
   if overview then
    for index,each in ipairs(deps.pose_editor.GROUPS)do for _,bone in ipairs(each.bones)do add(bone,index)end end
   else for _,bone in ipairs(group.bones)do add(bone)end end
   local frame=light_frame();local o=read_options();local fov=photo.path_fov or(o.fov>0 and math.rad(o.fov)or initial.fov)
   menu.bone_marker.update(frame,fov,w,h,items,node,#items>0,overview)
  end
 end
 self.handle=handle
 function self.toggle_slowmo()
  if not simulation or pending_cleanup then
   if deps.diagnostics then pcall(host.log,'Slow Motion refused: '..(pending_cleanup and'Photo cleanup pending'or'time-policy APIs unavailable'))end
   return false,'Slow motion unavailable'
  end
  local ok,why=simulation.set_slowmo(not simulation.slowmo_active,handle.get('slowmo_speed'))
  if deps.diagnostics then pcall(host.log,'Slow Motion request: accepted='..tostring(ok)..'; active='..tostring(simulation.slowmo_active)..'; rate='..tostring(simulation.rate)..'; '..tostring(why))end
  if not ok then notice(why)end;return ok,why
 end
 refresh_setups=function()
  if not presets then return end
  controls.light_setup_slot.choices=presets.list()
  texts.light_setup_status.label=presets.status
 end
 refresh_setups()
 local function light_controls(enabled)
  for id in pairs(light_ids)do if controls[id]then controls[id].disabled=not enabled end end
  if controls.light_follow_player and not subject_backend then controls.light_follow_player.disabled=true end
  if not presets then for _,id in ipairs({'light_setup_slot','light_setup_save','light_setup_recall','light_setup_clear'})do
   controls[id].disabled=true
  end end
  if texts.light_status and lighting then texts.light_status.label=lighting.status end
 end
 light_frame=function()
  local o=read_options()
  local f=photo.forward;local u=deps.lens.up(f,photo.right,photo.path_roll or photo.roll or o.roll)
  local r={f[2]*u[3]-f[3]*u[2],f[3]*u[1]-f[1]*u[3],f[1]*u[2]-f[2]*u[1]}
  return{position=photo.pos,forward=f,right=r,up=u}
 end
 local function sync_light()
  if not lighting or light_revision==lighting.revision()then return end
  local values,selected,count=lighting.selected()
  light_sync=true
  local ok,why=pcall(function()
   local changes={}
   if count>0 then changes.light_selected=selected end
   if values then
    local fields={light_enabled='enabled',light_intensity='intensity',light_color='color',
     light_cone='cone',light_right='right',light_forward='forward',light_up='up',light_follow='follow_camera',light_follow_player='follow_player'}
    for id,field in pairs(fields)do changes[id]=values[field]end
    changes.light_kind=values.kind=='spot'and 2 or 1
   end
   -- The engine lighting backend remains usable when native subject support is
   -- unavailable. Never submit its disabled Follow Player control (even false)
   -- to the settings API: disabled controls reject the entire batch.
   for id in pairs(changes)do
    if not controls[id] or controls[id].disabled then changes[id]=nil end
   end
   if next(changes)then
    local accepted,reason=handle.set_many(changes);if not accepted then error(reason)end
   end
  end)
  light_sync=false
  if not ok then error(why)end
  light_revision=lighting.revision()
 end
 -- Keep the optional probe outside render's Lua 5.1 upvalue limit.
 if self.freeze_skeleton then function self.render_freeze_pose_trial()
  if self.freeze_skeleton and self.freeze_skeleton.active()then
   local ok,why=self.freeze_skeleton.render(not subject_holds and not(shot and shot.handycam)and(deps.freeze_pose_hold or input.focused())and simulation and simulation.owns_zero()or false,sr.Application.time_since_launch())
   if not ok then notice(why)end
  end
 end end
 -- Hold after the game callback, matching the original ragdoll controller.
 -- Running before it lets native scene/bone work overwrite our correction.
 function self.render_freeze_after_game()
  if not self.active or pending_cleanup then return end
  if self.pov_visibility and self.pov_visibility.maintain then
   local ok,why=self.pov_visibility.maintain();if not ok then notice(why)end
  end
  if self.render_freeze_pose_trial then self.render_freeze_pose_trial()end
  if deps.freeze_root_hold then
   local ok,why=deps.freeze_root_hold.render(not subject_holds and simulation and simulation.owns_zero()or false)
   if not ok then notice(why)end
  end
 end
 function self.render()
  local probe=first_render;first_render=false
  if probe then checkpoint('render: begin')end
  if not self.active or pending_cleanup then return end
  local o=read_options()
  if shot and shot.handycam then
   local ok,reason=pcall(function()
    local head=(self.tracking_backend or subject_backend).head_frame()
    assert(head.identity==shot.player_identity,'Handycam local player changed')
    local now=sr.Application.time_since_launch()
    local frame=assert(camera.frame(now))
    if self.camera_signals then self.camera_signals.observe(frame,head)end
    if self.handycam_ads then
     local suspended,changed,settling=self.handycam_ads.observe(frame,head,now)
     if changed then
      if suspended then
       shot.ads_resume_pending=nil
       local accepted,why=camera.yield_view();assert(accepted,why)
       texts.cinema_status.label='Handycam: native first-person ADS; offsets retained'
       if self.pov_visibility and self.pov_visibility.reassert then local hidden,reason=self.pov_visibility.reassert();assert(hidden,reason)end
      else
       shot.ads_resume_pending={deadline=now+2,next_at=now,attempts=0}
       texts.cinema_status.label='Handycam: waiting for the gameplay camera; offsets retained'
      end
     end
     local pending=shot.ads_resume_pending
     if pending and not suspended then
      -- No camera-ready notification exists at this boundary. Retry only in a
      -- two-second window opened by the ADS exit, at most 20 reads per second.
      -- An exhausted window remains idle until a new input/menu event opens one.
      if pending.exhausted and self.handycam_ads.pending()then pending.deadline=now+2;pending.next_at=now;pending.attempts=0;pending.exhausted=false end
      if not pending.exhausted and now>=pending.next_at then
       if now>pending.deadline or pending.attempts>=40 then
        pending.exhausted=true;host.log('Handycam ADS: camera reacquisition window expired; shot retained')
        texts.cinema_status.label='Handycam retained; change aim or reopen its menu to retry'
       else
        pending.attempts=pending.attempts+1;pending.next_at=now+.05
        local accepted,why,retry=camera.resume_view(now)
        if accepted then
         shot.ads_resume_pending=nil;handycam.reset()
         texts.cinema_status.label='Handycam attached; camera resumed'
         host.log('Handycam ADS: camera reacquired; attempts='..pending.attempts..(why and'; '..tostring(why)or''))
         if self.pov_visibility and self.pov_visibility.reassert then local hidden,reason=self.pov_visibility.reassert();assert(hidden,reason)end
        else assert(retry=='pending',why)end
       end
      end
     end
     shot.ads_suspended=suspended or shot.ads_resume_pending~=nil or settling==true
     if controls.handycam_position_handle then controls.handycam_position_handle.disabled=shot.ads_suspended end
     if shot.ads_suspended then
      if deps.movement_probe then local ok,why=deps.movement_probe.release('ADS');assert(ok,why)end
      return
     end
    end
    if deps.movement_probe then
     local enabled=self.mode=='shot'and self.movement_probe_ready==true
     local accepted,why=deps.movement_probe.tick(head,enabled,sr.Application.time_since_launch(),frame.forward);assert(accepted,why)
    end
    local p,f,r,roll=handycam.step(head.head,frame.forward,sr.Application.time_since_launch(),o)
    photo.pos,photo.forward,photo.right,photo.handy_roll=p,f,r,roll
   end)
   if not ok then notice(reason);self.close(true);return end
  end
  if shot and shot.follow then
   local called,frame=pcall(shot.follow.read)
   if called and type(frame)=='table'and frame.identity==shot.follow.identity then
    photo.pos,photo.forward,photo.right=deps.look.follow_step(shot.follow,frame.head,frame.position,frame.yaw,frame.pitch,frame.basis)
   elseif not shot.follow.lost then shot.follow.lost=true;notice('Follow camera: subject unavailable; the camera holds still')end
  end
  local f,r=photo.forward,photo.right
  local roll=shot and shot.handycam and(photo.handy_roll or 0)or(photo.path_roll or photo.roll or o.roll)
  local up=deps.lens.up(f,r,roll)
  local fov=photo.path_fov or(o.fov>0 and math.rad(o.fov)or initial.fov)
  if self.mode~='shot'and not o.hide_controls and not o.clean_view then
   local gameplay=not photo.path_fov and o.fov==0
   if lens_fov~=fov or lens_gameplay~=gameplay then
    lens_fov,lens_gameplay=fov,gameplay
    local mm=deps.options.focal_length(fov)
    local label=mm and('Focal length: '..string.format('%.1f mm',mm)..(gameplay and' (gameplay)'or''))or'Focal length: waiting for camera'
    if label~=lens_text then
     lens_text=label;texts.focal_length_status.label=label
    end
   end
  end
  if not scene_enabled and(probe or scene_retry_at and sr.Application.time_since_launch()>=scene_retry_at)then
   scene_retry_at=nil;ensure_scene()
  end
  if scene_enabled then
   -- gui_blur draws in an earlier UI pass than the grade, so the grade leaves the menu's
   -- blurred backdrops uncovered: only while the panel is shown, never on capture frames.
   local holes
   if self.mode~='shot'and not(capture and capture.active())and not o.hide_controls and not o.clean_view and handoff==nil and menu.blur_regions then
    holes=menu.blur_regions()
   end
   local called,ok,why,shader_dof=pcall(scene.render,o,fov,holes)
   if not called or not ok then
    -- Keep Photo Mode open: drop the effect, report it and retry boundedly.
    local reason=tostring(called and why or ok);scene.release();scene_enabled=false;scene_status('Scene effects paused: '..reason)
    -- Retry within the same bounded budget; the latch stays until an event.
    if scene_retries<4 then scene_retry_at=sr.Application.time_since_launch()+.25*2^scene_retries;scene_retries=scene_retries+1 end
    if dof then local ok,why=dof.request(o.dof==true);if not ok then notice(why)end end
   elseif dof then local ok,why=dof.request(o.dof and not shader_dof);if not ok then notice(why)end end
  end
  if native_lens and not(shot and shot.ads_suspended)and not(native_lens_fault and sr.Application.time_since_launch()<native_lens_fault)then
   local called,ok,why=pcall(native_lens.tick,o,fov,camera.identity(),core.revision)
   if not called or not ok then
    -- A failed lens never closes Photo Mode; it reacquires after a 2 s pause.
    local reason=tostring(called and why or ok);pcall(native_lens.release)
    native_lens_fault=sr.Application.time_since_launch()+2
    if texts.lens_status then texts.lens_status.label='Native lens paused: '..reason end
   elseif texts.lens_status then texts.lens_status.label=native_lens.message end
  end
  local numeric_lens_ready=o.dof_mode==2 and scene_enabled or o.dof_mode==1 and native_lens and native_lens.ready
  if controls.focus_distance then controls.focus_distance.disabled=not numeric_lens_ready end
  if controls.aperture then controls.aperture.disabled=not numeric_lens_ready end
  if probe then checkpoint('render: camera write')end
  if not(shot and shot.ads_suspended)then
   local ok,why=camera.write_view(photo.pos,f,up,fov,self.mode=='shot'or(shot and shot.handycam)==true)
   if not ok then notice(why);self.close(true);return end
   if shot and shot.handycam and self.handycam_ads then self.handycam_ads.submitted(photo.pos,f)end
  end
  local width,height=sr.Gui.resolution()
  local capturing=capture and capture.active()or false
  local hud_ready=true
  if hud then
   local ok,why=hud.set(capturing or o.hide_hud==true)
   if ok then ok,why=hud.tick(sr.Application.time_since_launch())end
   hud_ready=ok==true
   if not ok and why~=hud_reason then hud_reason=why;notice(why)elseif ok then hud_reason=nil end
  end
  if overlay_revision~=options_revision or overlay_width~=width or overlay_height~=height or overlay_capture~=capturing then
   local visible=o
   if capturing then visible={};for key,value in pairs(o)do visible[key]=value end;visible.grid=1 end
   overlay_commands=deps.composition.layout_static(width,height,visible)
   for _,command in ipairs(overlay_commands)do command.type=command.type or command.kind end
   overlay_revision,overlay_width,overlay_height,overlay_capture=options_revision,width,height,capturing
  end
  -- Geometry is immutable until the revision, viewport or capture mode changes.
  -- Retain it without rescanning thousands of logo primitives each frame.
  local decorative_drawn=true
  -- A failed overlay is retired and parked until another overlay is chosen;
  -- Photo Mode itself stays open.
  if decorative_fault and decorative_fault~=o.shader then decorative_fault=nil end
  local function park_decorative(reason)
   decorative_fault=o.shader;notice(reason);shader_status('Decorative overlay stopped: '..tostring(reason))
  end
  if deps.decorative_overlay and o.shader>1 and o.shader_opacity>0 and not decorative_fault then
   if not decorative then decorative=deps.decorative_overlay.new(sr,deps.view,deps.composition,host.log)end
   local opened=true
   if not decorative_active then
    local called,ready,reason=pcall(decorative.open)
    if not called or ready==false then park_decorative(called and reason or ready);opened=false
    else decorative_active=true end
   end
   if opened then
    local called,done,reason=pcall(decorative.draw,width,height,o,last_time or 0)
    decorative_drawn=called and done==true
    if not called then park_decorative(done)
    elseif done~=true then
     local _,pending=decorative.status()
     shader_status(reason or'Decorative overlay draw unacknowledged')
     if pending then park_decorative(reason or'Decorative overlay draw unacknowledged')end
    else shader_status('Decorative overlay active')end
   end
  end
  if decorative_active and(decorative_fault or not(deps.decorative_overlay and o.shader>1 and o.shader_opacity>0))then
   local retired,reason=close_decorative(false)
   if not retired then notice(reason)
   elseif not decorative_fault then shader_status('Choose an overlay and nonzero opacity')end
  end
  if probe then checkpoint('render: overlay draw')end
  local drawn=overlay.draw(overlay_commands,overlay_commands)
  local grain_drawn=true
  if o.grain>0 then
   if not grain_view then grain_view=deps.view.new(sr,true,host.log)end
   -- Reuse the active update's application time. World pause does not stop
   -- grain, and disabled/closed grain adds no clock reads or refresh work.
   local phase=math.floor((last_time or 0)*12)%4096
   if grain_phase~=phase or grain_width~=width or grain_height~=height or
    grain_amount~=o.grain or grain_size~=o.grain_size or grain_frame~=o.frame then
    grain_commands=deps.composition.layout_grain(width,height,o,phase)
    for _,command in ipairs(grain_commands)do command.type=command.type or command.kind end
    grain_phase,grain_width,grain_height=phase,width,height
    grain_amount,grain_size,grain_frame=o.grain,o.grain_size,o.frame
   end
   grain_drawn=grain_view.draw(grain_commands,grain_commands)
  elseif grain_view then
   local called,ok,why=pcall(release_grain)
   if not called or ok==false then notice(called and why or ok)end
  end
  if probe then checkpoint('render: menu draw')end
  if capturing then
   -- Destroy owned UI planes directly: an empty draw may refuse early when
   -- font/drawability is unavailable and leave retained controls visible.
   return hud_ready and menu.hide_for_capture()==true and decorative_drawn and drawn~=false and grain_drawn~=false
  elseif self.mode=='shot'then
   menu.draw_cinema(width,height,deps.legend.binding_label('toggle_key',handle),capturing or not o.cinema_notification,
    sr.Application.time_since_launch()-shot.started,capture~=nil)
  else
   menu.draw(width,height,self.mode=='menu'and not handoff,capturing or o.hide_controls or o.clean_view or handoff~=nil,
    {focus=deps.legend.binding_label('focus_key',handle),hide=deps.legend.binding_label('hide_controls_key',handle),slowmo=deps.legend.binding_label('slowmo_key',handle),
     rows=menu.shift_tabs and(deps.legend.binding_label('forward_key',handle)..'/'..deps.legend.binding_label('back_key',handle))or nil,
     values=menu.shift_tabs and(deps.legend.binding_label('left_key',handle)..'/'..deps.legend.binding_label('right_key',handle))or nil,
     tabs=menu.shift_tabs and('Shift+'..deps.legend.binding_label('left_key',handle)..'/'..deps.legend.binding_label('right_key',handle))or'Q/E'})
  end
  return false
 end
 local function open()
  if fonts and fonts.invalidate then fonts.invalidate()end
  if disposed or self.active or pending_cleanup then return false,'Photo Mode is unavailable'end
  -- Native code may be unavailable during loader startup. Retry only at an
  -- explicit session boundary, preserving all current build/ownership guards.
  ensure_subject_backend()
  if not hover and deps.load_hover then
   local ok,value,why=pcall(deps.load_hover,sr)
   if ok and type(value)=='table'then
    if hover_fault then host.log('Hover pause ready')end
    hover=value;hover_fault=nil
   else
    -- Its game code reads back only once the game has run it; say so once, not at every open.
    local reason=tostring(ok and why or value)
    if reason:find('Protected native read failed',1,true)then reason='waiting for its game code, which becomes readable once the game has run it (for example after a Hover Pack is used)'end
    if reason~=hover_fault then host.log('Hover pause unavailable: '..reason)end
    hover_fault=reason
   end
  end
  if handycam then
   if controls.action_camera_mode then controls.action_camera_mode.choices={'Placed camera','First-person handycam','Follow player - Pivot','Follow player - Pin','Follow look','Pin to picked part'}end
   if controls.handycam_intensity then controls.handycam_intensity.disabled=false end
   if controls.handycam_lag_ms then controls.handycam_lag_ms.disabled=false end
  end
  checkpoint('open: input acquisition')
  local ok,why=input.set_mode('menu');if not ok then notice(why);self.close();return false,why end
  checkpoint('open: camera discovery')
  ok,why=camera.open();if not ok then notice(why);self.close();return false,why end
  checkpoint('open: camera frame')
  -- Start level: the game camera's yaw and pitch without its roll, and Roll back at 0
  -- (pending like a keyboard roll, so entry needs no settings write).
  initial=assert(camera.frame());local level_forward,level_right=deps.look.level(initial.forward)
  photo={pos=copy(initial.position),forward=level_forward,right=level_right,roll=handle.get('roll')~=0 and 0 or nil}
  initial_player=nil
  if subject_backend then
   local ok,frame=pcall(subject_backend.frame)
   if ok and type(frame)=='table'and type(frame.position)=='table'then initial_player=copy(frame.position)end
  end
  if lighting then
   local world,generation=camera.scene()
   local ready=lighting.open(world,generation,light_frame())
   light_controls(ready==true)
   light_revision=nil;sync_light()
  end
  checkpoint('open: saved camera')
  local saved_restored=false
  if bookmark then
   local restored,problem=bookmark.restore(bookmark_context(),handle.get('saved_camera_radius'),handle)
   if restored then photo=restored;saved_restored=true elseif problem then notice(problem)end
   bookmark_status()
  end
  checkpoint('open: visibility readiness')
  if visibility then
   local ready,why,caps=visibility.refresh(.5)
   for _,id in ipairs({'hide_player','hide_armour','hide_weapons','hide_cape'})do controls[id].disabled=not(ready and caps and caps[id])end
   if texts.subject_status then texts.subject_status.label=why end
   if ready then visibility.queue(read_options())end
  end
  self.active=true;self.mode='menu';self.state='active';self.reason=nil
  if self.pov_visibility then
   if self.pov_visibility.queue_player then self.pov_visibility.queue_player(handle.get('hide_player'))end
   if self.pov_visibility.queue_weapons then self.pov_visibility.queue_weapons(handle.get('hide_weapons'))end
   for _,group in ipairs({'helmet','torso','cape'})do self.pov_visibility.queue(group,handle.get('handycam_hide_'..group))end
  end
  subject_close_started=false;begin_session();screenshot_label()
  if type(deps.load_subject)=='function'and load_subject()then
   auto_subject(initial.position)
   -- Every open: the rows show the editor (kept edits or cleared) and copied-in pose files appear.
   if self.pose_editor then self.sync_bone_rows();self.pose_files_sync(not self.pose_store_fresh);self.pose_store_fresh=nil end
   if self.tracking_backend and subject and type(subject.select_camera)=='function'then
    local identity=camera.identity();if identity then
     local called,selected,basis=pcall(subject.select_camera,identity.unit,initial.position)
     if called and selected then self.camera_association=subject.status().selected;self.camera_basis=basis;sync_subject();host.log('Handycam automatic target: '..tostring(basis))end
    end
   end
  end
  -- Now that the Helldiver is selected; an explicitly saved camera position takes priority.
  if not saved_restored then self.return_to_last_camera()end
  checkpoint('open: renderer flags')
  if bloom then local ok,why=bloom.open(handle.get('bloom'));sync_bloom();if not ok then notice(why)end end
  if dof then local ok,why=dof.open(handle.get('dof'));sync_dof();if not ok then notice(why)end end
  -- Grab scene resources and the native lens now, after the DoF flag, instead
  -- of waiting for a render-time retry or a second open.
  scene_retries,scene_retry_at=0,nil;ensure_scene(true)
  if deps.load_native_lens and not native_lens then
   local ok,value=pcall(deps.load_native_lens,sr)
   if ok then native_lens=value elseif texts.lens_status then texts.lens_status.label=tostring(value)end
  end
  checkpoint('open: freeze action')
  if simulation and handle.get('freeze_player')then
   local ok,why=simulation.freeze();if not ok then
    notice(why)
    if simulation.frozen then self.close();return false,why end
    -- An unavailable pause must never prevent the camera/menu from opening.
    freeze_sync=true;local called,accepted=pcall(handle.set,'freeze_player',false);freeze_sync=false
    if not called or accepted==false then self.close();return false,'Freeze setting synchronization failed'end
   end
  end
  if path then sync_path()end
  sync_subject()
  checkpoint('open: render callback')
  first_render=true
  prior=assert(rawget(_G,'render'),'Game render callback unavailable')
  local saved=prior
  local owned
  local function observed(...)
   if wrapper==owned and not disposed and self.active then
    local ok,why=pcall(self.render_freeze_after_game)
    if not ok then notice(why);self.close()end
   end
   if native_lens and self.active then pcall(native_lens.observe)end
   return ...
  end
  local function rendered(frame,hidden,ok,...)
   if not ok then
    if capture then capture.invalidate('Game render failed')end
    error((...),0)
   end
   if wrapper==owned and not disposed and capture then
    capture_completed_frame=math.max(capture_completed_frame,frame)
    if capture.active()then capture.rendered(frame,hidden,true,capture_state())end
   end
   return observed(...)
  end
  owned=function(...)
   local hidden=false
   if wrapper==owned and not disposed then
    local ok,result=pcall(self.render)
    if not ok then notice(result);self.close()else hidden=result==true end
   end
   -- Only active capture wraps the original callback. Preserve nil results
   -- without building a per-frame return table, and count after it succeeds.
   if wrapper==owned and capture then
    if capture.active()then return rendered(capture_frame,hidden,pcall(saved,...))end
    return rendered(capture_frame,hidden,true,saved(...))
   end
   return observed(saved(...))
  end
  wrapper=owned
  rawset(_G,'render',wrapper)
  checkpoint('open: complete')
  self.first_shot_hint()
  last_time=sr.Application.time_since_launch()
  return true
 end
 -- The Photo key must never look ignored: say why Photo Mode did not open, in the log
 -- and for a few seconds on screen while the panel stays closed (Discord, 2026-11-05).
 -- Methods, not locals: open() is at Lua 5.1's 60-upvalue limit.
 function self.first_shot_hint()
  if self.hint_seen or not deps.legend or not deps.legend.binding_label then return end
  self.hint_seen=true
  local key=function(id)return deps.legend.binding_label(id,handle)end
  local previous=menu.notice
  local first='First shot: '..key('focus_key')..' moves the camera, '..key('screenshot_key')..' takes a photo, '..key('toggle_key')..' closes.'
  -- The footer cuts long text at its end, so why keys reach the game comes first.
  local cause=deps.shared_keys and({game_build='Game updated: install the latest War Journalist. Until then your keys reach the game.',
   helper='Input helper is off (see the log), so your keys reach the game.'})[deps.shared_keys_cause]
  if cause then first=cause..' | '..first
  elseif deps.shared_keys or input.keyboard_fallback then first=first..' Camera keys also reach the game. Use arrows for a frozen pose.'end
  notice((previous and previous..' | ' or '')..first)
 end
 function self.refuse(why)
  local message=tostring(why or'Photo Mode did not open')
  pcall(host.log,'Photo Mode did not open: '..message)
  self.refusal={text=message,at=sr.Application.time_since_launch()}
  self.draw_refusal()
 end
 function self.draw_refusal()
  local refusal=self.refusal
  if not refusal then return end
  if self.active or type(menu.draw_notice)~='function'then self.refusal=nil;return end
  local w,h=sr.Gui.resolution()
  local called,shown=pcall(menu.draw_notice,w,h,'PHOTO MODE',refusal.text,sr.Application.time_since_launch()-refusal.at)
  if not called then pcall(host.log,'Photo Mode notice unavailable: '..tostring(shown))end
  if not called or shown~=true then self.refusal=nil end
 end
 function self.open()
  local called,ok,why=pcall(open)
  if not called then notice(ok);self.close();return false,ok end
  return ok,why
 end
 -- Installed only for the consumed development marker. Exercise the same
 -- depth/picker/selection path as clicks without injecting keyboard or mouse.
 if deps.selection_probe==true then function self.selection_probe(u,v)
  assert(type(u)=='number'and u>=0 and u<=1 and type(v)=='number'and v>=0 and v<=1,'Invalid selection probe point')
  assert(self.active and photo and not pending_cleanup and not handoff,'Selection probe requires an active owned camera')
  assert(scene and scene.pick_depth and pick,'Selection depth unavailable')
  local function stamp()
   if type(deps.operation_clock)~='function'then return end
   local ok,n=pcall(deps.operation_clock)
   if ok and type(n)=='number'and n==n and n>=0 and n<math.huge then return n end
  end
  local function elapsed(a,b)return a and b and b>=a and(b-a)*1000 or -1 end
  local width,height=sr.Gui.resolution();local started=stamp()
  local depth,why,info=scene.pick_depth(u*width,v*height,width,height)
  local sampled=stamp()
  if not depth then return nil,why,info end
  local audit={};local accepted,reason=pick_subject(u*width,v*height,read_options(),depth,audit)
  return{depth=depth,selected=accepted==true,label=accepted and picked_label or tostring(reason),
   readback_ms=info and info.capture_ms or -1,sample_ms=elapsed(started,sampled),
   pick_ms=elapsed(sampled,stamp()),audit=audit}
 end end
 -- Per-frame helpers kept outside tick (Lua 5.1 allows 60 upvalues).
 local function handoff_frame(now)
  if not handoff then return false end
  -- Another menu owns input: keep the held scene, retake input when it closes.
  if ragdoll then local ok,why=ragdoll.flush(simulation and simulation.owns_zero()or false,subject_holds==true);if not ok then notice(why)end end
  -- ESC still exits when no other menu took the input.
  if not handoff.entry and input.focused()and edge(27)then self.close();return true end
  if input.focused()then handoff_tick(now)end
  return true
 end
 local function handoff_pressed(now)
  if not handoff_keys or menu.editing_key()or menu.editing_text()or menu.bound_key then return false end
  for _,entry in ipairs(handoff_keys)do if edge(entry.key)then yield_input(entry,now);return true end end
  return false
 end
 local function pick_tick(sample,o,now)
  if not pick or not sample or capture and capture.active()then return end
  local pressed=sample.click and not pick_held;pick_held=sample.click
  if not pressed and not pick_pending then return end
  local width,height=sr.Gui.resolution()
  local world=sr.Application.main_world()
  local fields={width,height,photo.path_fov or o.fov,photo.path_roll or photo.roll or o.roll}
  for _,v in ipairs({photo.pos,photo.forward,photo.right})do for i=1,3 do fields[#fields+1]=v[i]end end
  local key=table.concat(fields,'|')
  if pick_pending and(pick_pending.world~=world or pick_pending.key~=key or now>pick_pending.deadline)then
   pick_pending=nil;notice('Selection cancelled: view changed or depth unavailable')
  end
  if menu.editing_text()or menu.editing_key()then pick_pending=nil;return end
  if pressed then
   pick_pending=nil
   if menu.contains_pointer(sample.x,sample.y)then pick_click=nil;return end
   if pick_click and now-pick_click.time<=.4 and math.abs(sample.x-pick_click.x)<=8 and math.abs(sample.y-pick_click.y)<=8 then
    pick_click=nil
    if not scene and ensure_scene then ensure_scene()end
    if scene and scene.pick_depth then pick_pending={x=sample.x,y=sample.y,key=key,world=world,next_at=now,deadline=now+4}
    elseif deps.engine_shader_lens then notice('Selection requires the verified depth surface')
    else pick_subject(sample.x,sample.y,o)end
   else pick_click={x=sample.x,y=sample.y,time=now}end
  end
  if pick_pending and now>=pick_pending.next_at then
   local request=pick_pending
   local depth,why,info=scene.pick_depth(request.x,request.y,width,height)
   if depth then pick_pending=nil;pick_subject(request.x,request.y,o,depth)
   elseif info and info.pending then request.next_at=math.max(now+.1,info.retry_at or now+.5)
   else pick_pending=nil;notice(why or'No visible surface under the pointer')end
  end
 end
 function self.tick()
  if disposed then return end
  if self.refusal then self.draw_refusal()end
  if self.freeze_skeleton and self.freeze_skeleton.active()then
   local ok,why=self.freeze_skeleton.tick(self.active and not pending_cleanup and not subject_holds and not(shot and shot.handycam)and(deps.freeze_pose_hold or input.focused())and simulation and simulation.owns_zero()or false,sr.Application.time_since_launch())
   if not ok then notice(why)end
  end
  if deps.freeze_physics_probe and deps.freeze_physics_probe.active()then
   local ok,why=deps.freeze_physics_probe.tick(self.active and not pending_cleanup and not subject_holds and input.focused()and simulation and simulation.owns_zero()or false,sr.Application.time_since_launch())
   if not ok then notice(why)end
  end
  if deps.freeze_bone_probe and deps.freeze_bone_probe.active()then
   deps.freeze_bone_probe.tick(self.active and not pending_cleanup and simulation and simulation.owns_zero()or false,sr.Application.time_since_launch())
  end
  if deps.freeze_root_hold then deps.freeze_root_hold.tick(self.active and not pending_cleanup and not subject_holds and simulation and simulation.owns_zero()or false,photo and photo.pos)end
  if deps.freeze_observer then deps.freeze_observer.tick(self.active and not pending_cleanup and simulation and simulation.owns_zero()or false,photo and photo.pos)end
  if deps.fog_probe then deps.fog_probe.tick(self.active and not pending_cleanup)end
  if capture then capture_frame=capture_frame+1 end
  input.frame()
  if self.handycam_ads then self.handycam_ads.set_active(self.active and shot and shot.handycam and self.mode=='shot'and input.focused()or false,sr.Application.time_since_launch())end
  if self.camera_signals then self.camera_signals.tick(self.active and shot and shot.handycam and self.mode=='shot'and input.focused())end
  if deps.movement_probe then
   self.movement_probe_ready=self.active and not pending_cleanup and shot and shot.handycam and self.mode=='shot'and input.focused()and not shot.ads_suspended and not(simulation and simulation.owns_zero())or false
   if not self.movement_probe_ready then
    local ok,why=deps.movement_probe.release('inactive, frozen or ADS');if not ok then notice(why);self.close(true);return end
   end
  end
  capture_tick()
  if input.focused()and not self.focus_suspended then
  local recovery_modifiers=input.down(17)and input.down(16)
  local recovery=recovery_modifiers and edge('recover_input_key')
  if not recovery_modifiers then edges.recover_input_key=false end
  if recovery then pcall(host.log,'Recovery key: retrying Photo Mode cleanup');self.close(true,nil,true);return end
  end
  if pending_cleanup then
   if simulation and not subject_pending then
    local ok,why=simulation.tick();if not ok then notice(why);full_cleanup=true end
   end
   if bloom and bloom.waiting()or dof and dof.waiting()then tick_bloom()end
   self.close(nil,true);return
  end
  -- The Photo key stays usable during a handoff unless MCM itself is open.
  if input.focused()and not self.focus_suspended and not(handoff and handoff.entry and handoff.entry.is_open())then
  local slow_edge=edge('slowmo_key')
  if menu.bound_key and not input.down(menu.bound_key)then menu.bound_key=nil end
  if slow_edge and not handoff and not(menu.editing_key()or menu.editing_text()or menu.bound_key)then self.toggle_slowmo()end
  local handycam_edge=handycam and edge('handycam_key')
  if handycam_edge and not handoff and not(menu.editing_key()or menu.editing_text()or menu.bound_key)and not(capture and capture.active())then
   -- Say why Handycam did not start; a refusal must not look like an ignored key.
   local ok,why=self.toggle_handycam()
   if not ok and why then if self.active then notice(why)else self.refuse(why)end end
   return
  end
  if edge('toggle_key')then
   if self.mode=='shot'and self.active then self.reposition_shot()
   elseif self.active and shot and shot.handycam then self.begin_shot()
   elseif self.active then self.close()
   else local ok,why=self.open();if not ok then self.refuse(why)end end
  end
  end
  if simulation then
   -- A refused time state is reported; Photo Mode itself stays open.
   local ok,why=simulation.tick();if not ok then notice(why)end
   if simulation_revision~=simulation.revision then
    simulation_revision=simulation.revision
    if deps.diagnostics then pcall(host.log,'Time state: frozen='..tostring(simulation.frozen)..'; preparing='..tostring(simulation.preparing)..'; slowmo='..tostring(simulation.slowmo_active)..'; rate='..tostring(simulation.rate)..'; owned='..tostring(simulation.owned)..'; '..tostring(simulation.reason))end
    if simulation.notice then notice(simulation.notice);simulation.notice=nil end
    if self.active and self.mode~='shot'and not simulation.frozen and not simulation.preparing and handle.get('freeze_player')then
     freeze_sync=true;local called,accepted=pcall(handle.set,'freeze_player',false);freeze_sync=false
     if not called or accepted==false then notice('Freeze setting synchronization failed')end
    end
    if simulation.reason then
     if shot then shot.refreeze=false end
     if subject_holds and not simulation.owned then subject_call('invalidate')end
     notice(simulation.reason)
    end
    sync_subject()
   end
  end
  if hover and hover.owned()and simulation and not simulation.frozen and not simulation.preparing then
   local ok,why=hover.release();if not ok then notice(why);self.close(true);return end
   ok,why=hover.cleanup();if not ok then notice(why)end
  end
  if deferred_shot and hover and not hover.owned()then
   local wanted=deferred_shot;deferred_shot=nil
   self.begin_shot(wanted.play_path,wanted.refreeze);return
  end
  if not self.active then return end
  if self.pending_pose then self.settle_pose()end
  if self.pose_editor then self.tick_pose_editor()end
  if self.tracking_backend and self.tracking_backend.tick then self.tracking_backend.tick()end
  if hover and simulation and simulation.owns_zero()then
   local ok,why=hover.hold();if not ok then notice(why)end
  end
  local now=sr.Application.time_since_launch();local dt=math.max(0,math.min(.1,now-(last_time or now)));last_time=now
  tick_bloom(now)
  if handoff_frame(now)then return end
  if not input.focused()then
   -- Focus loss only yields input. Freeze, camera and menu state are kept.
   self.focus_suspended=true
   if self.mode~='shot'then local ok,why=input.release();if not ok then notice(why)end end
   if ragdoll then local ok,why=ragdoll.flush(simulation and simulation.owns_zero()or false,subject_holds==true);if not ok then notice(why)end end
   return
  end
  if self.focus_suspended then
   if self.mode~='shot'then
    local ok,why=input.set_mode(self.mode);if not ok then notice(why);return end
    local sample,why=input.sample();if not sample or sample.pending then if why then notice(why)end;return end
   end
   for key in pairs(edges)do edges[key]=held(key)end
   self.focus_suspended=nil
   return
  end
  if shot then
   -- No session notification is available here. One O(1) identity check each
   -- second during a shot; no world-unit scan or pointer snapshot.
   if now<shot.check_at or now-shot.check_at>=1 then
    shot.check_at=now;local ok,why=check_shot()
    if not ok then notice(why);self.close(true);return end
   end
  end
  if self.mode~='shot'and not input.owns()then yield_input(nil,now);return end
  local sample
  if self.mode~='shot'then
   local why;sample,why=input.sample();if not sample then notice(why);yield_input(nil,now);return end
  end
  if self.mode~='shot'and handoff_pressed(now)then return end
  if self.mode~='shot'and edge('focus_key')then self.focus();return end
  if edge(27)then
   if not menu.dismiss()then
    if self.mode~='shot'and shot and shot.handycam then self.begin_shot()else self.close()end
   end
   return
  end
  if capture and edge('screenshot_key')and not(menu.editing_key()or menu.editing_text()or menu.bound_key)then self.screenshot()end
  if self.mode~='shot'and not(capture and capture.active())and edge('hide_controls_key')then hide()end
  if self.mode~='shot'and edge('lock_camera_key')then handle.set('lock_camera',not handle.get('lock_camera'))end
  if subject_holds and not subject_pending and subject and type(subject.maintain)=='function'then
   local ok,why=subject.maintain();if not ok then sync_subject();notice(why)end
  end
  if ragdoll then
   local ok,why=ragdoll.flush(simulation and simulation.owns_zero()or false,subject_holds==true)
   if not ok then notice(why)end
  end
  local o=read_options()
  if self.mode=='menu'and not(shot and shot.handycam)then pick_tick(sample,o,now)end
  if scene_enabled and not(capture and capture.active())then
   local message=scene.focus(o,sample,self.mode=='menu',menu.contains_pointer,menu.editing_text()or menu.editing_key(),function(value)
    if controls.focus_distance.disabled then return false,'Focus control is unavailable' end
    autofocus_write=true;local ok,why=handle.set('focus_distance',value);autofocus_write=false;return ok,why
   end,photo)
   if message and texts.focus_status then texts.focus_status.label=message end
  end
  if self.mode=='menu'and not(capture and capture.active())then
   if not menu.scene_tick(sample,input.down)then menu.tick(sample,input.down)end
  elseif self.mode=='camera'and not o.lock_camera and not(path and path.playing)then
   sample_sequence=sample_sequence+1
   local f,r=deps.look.basis(photo,initial.forward,{mouse_x=sample.dx,mouse_y=sample.dy,dt=dt,
    sequence=sample_sequence,sensitivity=handle.get('look_sensitivity'),smoothing=o.camera_smoothing,
    smoothing_time=math.max(.001,o.smoothing_strength*.003)})
   photo.forward,photo.right=f,r
   local forward=(held('forward_key')and 1 or 0)-(held('back_key')and 1 or 0)
   local right=(held('right_key')and 1 or 0)-(held('left_key')and 1 or 0)
   local up=(held('up_key')and 1 or 0)-(held('down_key')and 1 or 0)
   local direction={f[1]*forward+r[1]*right,f[2]*forward+r[2]*right,f[3]*forward+r[3]*right+up}
   local norm=math.max(1,math.sqrt(direction[1]^2+direction[2]^2+direction[3]^2))
   local step=handle.get('speed')*dt/norm
   if o.camera_smoothing and o.smoothing_strength>0 then
    photo.target=photo.target or copy(photo.pos)
    local alpha=1-math.exp(-dt/math.max(.001,o.smoothing_strength*.003))
    for axis=1,3 do
     photo.target[axis]=photo.target[axis]+direction[axis]*step
     photo.pos[axis]=photo.pos[axis]+(photo.target[axis]-photo.pos[axis])*alpha
    end
   else
    photo.target=nil
    for axis=1,3 do photo.pos[axis]=photo.pos[axis]+direction[axis]*step end
   end
   local roll=(held('roll_right_key')and 1 or 0)-(held('roll_left_key')and 1 or 0)
   if roll~=0 then photo.roll=math.max(-180,math.min(180,(photo.roll or o.roll)+roll*handle.get('roll_speed')*dt))
   else flush_roll()end
   local wheel=input.wheel()
   if wheel~=0 then handle.set('speed',math.max(.1,math.min(50,handle.get('speed')*(1+handle.get('wheel_step')/100)^(wheel/120))))end
  end
  if path and path.playing then
   path_output.pos=photo.pos
   local ok,why=path.sample(now,path_output)
   if ok then
    local p=path_output;photo.target=nil
    photo.view=photo.view or{};photo.view.yaw,photo.view.pitch=p.yaw,p.pitch
    local cy,sy,cp,sp=math.cos(p.yaw),math.sin(p.yaw),math.cos(p.pitch),math.sin(p.pitch)
    local f,r=photo.forward,photo.right
    f[1],f[2],f[3]=cy*cp,sy*cp,sp;r[1],r[2],r[3]=sy,-cy,0
    photo.path_roll,photo.path_fov=p.roll,p.fov
    if not path.playing then stop_path();sync_path()end
   else stop_path();if why then notice(why)end end
  end
  if visibility then
   local called,ok,why=pcall(visibility.flush,dt)
   if not called or ok==false then notice(called and why or ok)end
   local ready,status,caps=visibility.refresh(dt)
   for _,id in ipairs({'hide_player','hide_armour','hide_weapons','hide_cape'})do controls[id].disabled=shot and shot.handycam or not(ready and caps and caps[id])end
   if texts.subject_status then texts.subject_status.label=status end
  end
  if self.pov_visibility then
   local ok,why=self.pov_visibility.flush()
   if texts.handycam_pov_status and texts.handycam_pov_status.label~=self.pov_visibility.status then texts.handycam_pov_status.label=self.pov_visibility.status end
   if not ok then
    notice(why)
    if shot and shot.handycam then self.close(true);return end
    for _,group in ipairs({'helmet','torso','cape'})do local id='handycam_hide_'..group;if handle.get(id)then handle.set(id,false)end end
    if self.pov_visibility.queue_player and handle.get('hide_player')then handle.set('hide_player',false)end
    if self.pov_visibility.queue_weapons and handle.get('hide_weapons')then handle.set('hide_weapons',false)end
   end
  end
  if lighting then
   local ok,why=lighting.tick(light_frame)
   if not ok then notice(why)end
   sync_light()
   if texts.light_status then texts.light_status.label=lighting.status end
  end
 end
 function self.dispose()
  if self.freeze_skeleton then
   local retry=self.pose_dispose_started~=true;self.pose_dispose_started=true
   local ok,why=self.freeze_skeleton.release('runtime disposal',retry);if not ok then return false,why end
  end
  if deps.freeze_physics_probe then
   local retry=self.physics_dispose_started~=true;self.physics_dispose_started=true
   local ok,why=deps.freeze_physics_probe.release('runtime disposal',retry);if not ok then return false,why end
  end
  if self.camera_signals then self.camera_signals.release()end
  -- Reload retires through on_cleanup_poll without on_update. Drain only
  -- in-flight flag acknowledgements here, not the full gameplay update.
  if bloom and bloom.waiting()or dof and dof.waiting()then tick_bloom()end
  if deps.freeze_root_hold then deps.freeze_root_hold.release()end
  if deps.freeze_observer then deps.freeze_observer.release()end
  if deps.fog_probe then deps.fog_probe.release()end
  local ok,why=self.close(true,nil,true);if not ok then return false,why end
  -- Disable can be retried without on_update between attempts. Keep pending
  -- retirement bounded by the same coordinator, without recancelling a job.
  capture_tick()
  if capture and capture.busy()then return false,'Screenshot cleanup unconfirmed'end
  local retired,reason=close_decorative(true)
  if not retired then pending_cleanup=true;self.state='closing';notice(reason);return false,reason end
  if hosted and deps.legend.hosted_label==hosted.label then deps.legend.hosted_label=nil end
  if deps.legend then deps.legend.shift_tabs=nil end
  disposed=true;handle.unregister();return true
 end
 if deps.handycam_ads and deps.camera_signals and camera.yield_view and camera.resume_view then
  self.handycam_ads=deps.handycam_ads.new(host.log)
 end
 if deps.camera_signals and(deps.diagnostics or self.handycam_ads or deps.movement_probe)then
  self.camera_signals=deps.camera_signals.new(sr,host.log,self.handycam_ads and function(name,pressed)
   self.handycam_ads.event(name,pressed,sr.Application.time_since_launch())
  end or nil,deps.diagnostics,deps.movement_probe and function(name,pressed)
   if self.active and not pending_cleanup and shot and shot.handycam and self.mode=='shot'and not shot.ads_suspended and not(simulation and simulation.owns_zero())then
    local ok,why=deps.movement_probe.event(name,pressed,sr.Application.time_since_launch());if not ok then notice(why);self.close(true)end
   end
  end or nil)
 end
 return self
end
return M
