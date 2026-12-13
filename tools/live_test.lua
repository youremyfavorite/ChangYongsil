-- Live test of the driver's Lua protocol stack against the real controller,
-- using LuaSocket instead of cosock. Runs from any directory:
--   LUA_PATH=... LUA_CPATH=... lua tools/live_test.lua <tuyadevices.json> <host> [auto|interactive] [result.json]
-- The Local Key is read from the export and never printed.
local HERE = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
package.path = HERE .. "/../drivers/tuya/ir-wifi-controller-v3_5/src/?.lua;" .. package.path

local socket = require "socket"
local json = require "json_compat"
local protocol = require "tuya_protocol"
local ir = require "ir_handler"
local Connection = require "tuya_connection"

local export_path, host, mode, out_path = arg[1], arg[2], arg[3] or "auto", arg[4]
assert(export_path and host, "usage: lua tools/live_test.lua <tuyadevices.json> <host> [auto|interactive] [out.json]")

local f = assert(io.open(export_path, "rb"))
local devices = assert(json.decode(f:read("a")), "export parse failed")
f:close()
local hub
for _, d in ipairs(devices) do
  if d.category == "wnykq" then hub = d end
end
assert(hub, "no wnykq hub in export")

local function masked(s) return s:sub(1, 4) .. "…" .. s:sub(-4) end
local function now() return os.date("%H:%M:%S") end
local results = { host = host, device = masked(hub.id), steps = {} }
local function record(step, ok, detail)
  results.steps[#results.steps + 1] = { step = step, ok = ok, detail = detail, t = now() }
  print(string.format("[%s] %-4s %s%s", now(), ok and "OK" or "FAIL", step, detail and ("  — " .. detail) or ""))
end

math.randomseed(os.time())
local closed_reason
local conn = Connection.new({
  socket = socket,
  spawn = function() end, -- the receive loop is driven manually below
  log = { error = print, debug = function() end },
  host = host, port = 6668, device_id = hub.id, local_key = hub.local_key,
  on_close = function(r) closed_reason = r end,
})

-- Poll frames for up to `seconds`, sending heartbeats every 10 s.
local function pump(seconds, want)
  local deadline, next_hb = socket.gettime() + seconds, socket.gettime() + 10
  local frames = {}
  while socket.gettime() < deadline do
    if socket.gettime() >= next_hb then
      conn:heartbeat(); next_hb = socket.gettime() + 10
    end
    conn.sock:settimeout(1)
    local msg, err = conn:read_frame(conn.session_key)
    if msg then
      frames[#frames + 1] = msg
      local obj = #msg.payload > 0 and json.decode(msg.payload) or nil
      local dps = protocol.extract_dps(obj)
      print(string.format("        frame cmd=%d retcode=%s payload=%d bytes%s", msg.cmd, tostring(msg.retcode),
        #msg.payload, dps and (" dps=" .. table.concat((function() local k = {} for x in pairs(dps) do k[#k+1] = x end return k end)(), ",")) or ""))
      if want and want(msg, dps) then return frames, msg, dps end
    elseif err ~= "timeout" then
      return frames, nil, nil, err
    end
  end
  return frames
end

-- 1. connect + 3.5 negotiation
local t0 = socket.gettime()
local ok, err = conn:connect()
record("connect + 3.5 session negotiation", ok == true,
  ok and string.format("%.0f ms, session key %d bytes", (socket.gettime() - t0) * 1000, #conn.session_key) or err)
if not ok then os.exit(1) end

-- 2. heartbeat round trip
assert(conn:heartbeat())
local frames, hb = pump(5, function(m) return m.cmd == protocol.CMD.HEART_BEAT end)
record("heartbeat ACK decrypts (GCM tag OK)", hb ~= nil, hb and ("cmd 9, retcode " .. tostring(hb.retcode)) or "no reply in 5 s")

-- 3. idle stability: session survives > 32 s with heartbeats
local _, _, _, perr = pump(40)
record("session alive after 40 s with heartbeats", conn.connected and perr == nil,
  perr or closed_reason or "no disconnect")

if mode ~= "interactive" then
  conn:close("done", true)
  goto finish
end

do
  -- 4. learning
  io.write("\n[학습] 리모컨을 컨트롤러 5~10cm 앞에 두고 Enter 를 누르세요... "); io.read()
  conn:send_dps(ir.study_exit_dps())
  assert(conn:send_dps(ir.study_start_dps()))
  for i = 3, 1, -1 do print("  " .. i .. "..."); socket.sleep(1) end
  print("\n  >>> 지금 리모컨 버튼을 한 번 누르세요! <<<\n")
  local _, _, dps = pump(30, function(_, d) return ir.learned_code(d) ~= nil end)
  conn:send_dps(ir.study_exit_dps())
  local code = ir.learned_code(dps)
  local info, ierr = ir.inspect_code(code)
  record("learn: DP 202 report received and validated", info ~= nil,
    info and string.format("%d chars, %d pulses, header %d/%d us", #code, info.pulses, info.header_mark, info.header_space)
    or (code and ierr or "no DP 202 within 30 s"))
  results.learned_code = code

  -- 5. transmit
  if info then
    io.write("\n[송신] 대상 기기를 지켜보세요. Enter 를 누르면 방금 학습한 코드를 송신합니다... "); io.read()
    local sent_at = now()
    local sok, serr = conn:send_dps(ir.send_dps(code))
    local _, ack = pump(3, function(m) return m.cmd == protocol.CMD.CONTROL_NEW end)
    record("transmit: CONTROL_NEW accepted", sok == true, sok and ("sent " .. sent_at .. (ack and ", ACK received" or ", no ACK")) or serr)
    io.write("  대상 기기가 반응했나요? (y/n): ")
    local reacted = (io.read() or ""):lower():sub(1, 1) == "y"
    record("transmit: appliance reacted (user-observed)", reacted)
  end
  conn:close("done", true)
end

::finish::
if out_path then
  local o = assert(io.open(out_path, "w"))
  o:write(json.encode(results)); o:close()
  print("\nresults saved: " .. out_path)
end
local failed = 0
for _, s in ipairs(results.steps) do if not s.ok then failed = failed + 1 end end
print(string.format("%d steps, %d failed", #results.steps, failed))
os.exit(failed == 0 and 0 or 1)
