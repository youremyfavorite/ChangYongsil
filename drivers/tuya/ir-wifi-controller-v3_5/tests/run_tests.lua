-- Off-hub unit tests (Lua 5.3+; verified on 5.5.1). Runs from any directory:
--   lua drivers/tuya/ir-wifi-controller-v3_5/tests/run_tests.lua
--   (or `lua tests/run_tests.lua` inside the driver directory)
local HERE = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
local ROOT = HERE .. "/.."
package.path = ROOT .. "/src/?.lua;" .. package.path

local json = require "json_compat"
local aes = require "crypto.aes"
local gcm = require "crypto.gcm"
local sha256 = require "crypto.sha256"
local protocol = require "tuya_protocol"
local ir = require "ir_handler"
local store = require "command_store"
local Connection = require "tuya_connection"

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("PASS " .. name)
  else
    failed = failed + 1
    print("FAIL " .. name .. "\n     " .. tostring(err))
  end
end

local function eq(a, b, msg)
  if a ~= b then
    error(string.format("%s: expected %q, got %q", msg or "mismatch", tostring(b), tostring(a)), 2)
  end
end

local function unhex(h)
  return (h:gsub("..", function(x) return string.char(tonumber(x, 16)) end))
end
local hex = sha256.to_hex

local function read(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("a")
  f:close()
  return s
end

local V = assert(json.decode(read(HERE .. "/vectors/crypto_vectors.json")), "vectors parse")

----------------------------------------------------------------------------
test("sha256 vectors", function()
  for _, v in ipairs(V.sha256) do eq(hex(sha256.digest(unhex(v.msg))), v.digest) end
end)

test("hmac-sha256 vectors", function()
  for _, v in ipairs(V.hmac) do eq(hex(sha256.hmac(unhex(v.key), unhex(v.msg))), v.mac) end
end)

test("aes-128 block (FIPS-197 C.1)", function()
  local v = V.aes_block[1]
  eq(hex(aes.encrypt_block(aes.expand_key(unhex(v.key)), unhex(v.pt))), v.ct)
end)

test("aes-gcm encrypt/decrypt vectors", function()
  for i, v in ipairs(V.gcm) do
    local ct, tag = gcm.encrypt(unhex(v.key), unhex(v.iv), unhex(v.pt), unhex(v.aad))
    eq(hex(ct), v.ct, "ct #" .. i)
    eq(hex(tag), v.tag, "tag #" .. i)
    eq(hex(assert(gcm.decrypt(unhex(v.key), unhex(v.iv), ct, tag, unhex(v.aad)))), v.pt, "pt #" .. i)
  end
end)

test("aes-gcm rejects tampering", function()
  local v = V.gcm[3]
  local ct = unhex(v.ct)
  local bad = string.char(ct:byte(1) ~ 1) .. ct:sub(2)
  local pt, err = gcm.decrypt(unhex(v.key), unhex(v.iv), bad, unhex(v.tag), unhex(v.aad))
  eq(pt, nil); eq(err, "GCM tag mismatch")
  pt = gcm.decrypt(unhex(v.key), unhex(v.iv), ct, unhex(v.tag), "other aad")
  eq(pt, nil, "aad must be authenticated")
end)

----------------------------------------------------------------------------
test("encode_frame matches tinytuya pack_message", function()
  local f = V.frame
  local payload = unhex(f.payload):sub(#protocol.VERSION_HEADER + 1) -- encoder adds the header
  local frame = protocol.encode_frame(unhex(f.key), f.seq, f.cmd, payload, unhex(f.iv))
  eq(hex(frame), f.frame)
end)

test("decode_frame strips retcode and version header", function()
  local msg = assert(protocol.decode_frame(unhex(V.frame_in.key), unhex(V.frame_in.frame)))
  eq(msg.cmd, protocol.CMD.STATUS)
  eq(msg.retcode, 0)
  eq(msg.payload, V.frame_in.json)
  eq(ir.learned_code(protocol.extract_dps(json.decode(msg.payload))), "CSO0EQ==")
end)

test("decode_frame rejects wrong key and bad prefix", function()
  local frame = unhex(V.frame_in.frame)
  local m, err = protocol.decode_frame("fedcba9876543210", frame)
  eq(m, nil); eq(err, "GCM tag mismatch")
  m, err = protocol.decode_frame(unhex(V.frame_in.key), "\0\0\x55\xaa" .. frame:sub(5))
  eq(m, nil); assert(err:find("prefix"), err)
end)

test("session key negotiation matches tinytuya", function()
  local s = V.session
  local lk, ln, rn = unhex(s.local_key), unhex(s.local_nonce), unhex(s.remote_nonce)
  local remote, step3 = protocol.negotiation_step3(lk, ln, rn .. unhex(s.local_hmac))
  eq(remote, rn)
  eq(hex(step3), s.remote_hmac)
  eq(hex(protocol.derive_session_key(lk, ln, rn)), s.session_key)
  local r2, err = protocol.negotiation_step3(lk, ln, rn .. string.rep("\0", 32))
  eq(r2, nil); assert(err:find("HMAC"), err)
end)

----------------------------------------------------------------------------
local SAMPLE = read(HERE .. "/vectors/learned_nec_sample.txt")

test("inspect real learned NEC code", function()
  local info = assert(ir.inspect_code(SAMPLE))
  eq(info.pulses, 72); eq(info.header_mark, 8969); eq(info.header_space, 4532)
end)

test("inspect rejects invalid codes", function()
  assert(not ir.inspect_code("not base64!"))
  assert(not ir.inspect_code("QUJD"))            -- 3 bytes: odd pulse table
  assert(not ir.inspect_code(string.rep("A", 2000)))
  assert(not ir.inspect_code(nil))
  -- NEC repeat frame (header 8969/2236 + 566 mark + gap): too short to be a command
  local info, err = ir.inspect_code("CSO8CDYCQJw=")
  eq(info, nil)
  assert(err:find("8 bytes") and err:find("8969/2236/566"), err)
end)

test("send/study DP payloads", function()
  local dps = ir.send_dps(SAMPLE)
  local inner = json.decode(dps["201"])
  eq(inner.control, "send_ir"); eq(inner.head, ""); eq(inner.key1, "1" .. SAMPLE)
  eq(inner.type, 0); eq(inner.delay, 300)
  eq(json.decode(ir.study_start_dps()["201"]).control, "study")
  eq(json.decode(ir.study_exit_dps()["201"]).control, "study_exit")
end)

----------------------------------------------------------------------------
local function mock_device()
  local fields, writes = {}, 0
  return {
    get_field = function(_, k) return fields[k] end,
    set_field = function(_, k, v, opts)
      fields[k] = v
      if opts and opts.persist then writes = writes + 1 end
    end,
    writes = function() return writes end,
  }
end

test("command_store: remotes and commands", function()
  local d = mock_device()
  eq(#store.list_remotes(d), 0)
  local pj = assert(store.add_remote(d, "  프로젝터 "))
  eq(pj.id, "rc-1"); eq(pj.name, "프로젝터")
  eq(store.add_remote(d, "프로젝터").id, "rc-1", "same name returns existing remote")
  local au = assert(store.add_remote(d, "소리")); eq(au.id, "rc-2")
  eq(store.find_remote_by_name(d, "소리").id, "rc-2")

  local c1, replaced = assert(store.put_command(d, "rc-1", "전원", SAMPLE))
  eq(replaced, false); eq(c1.id, "ir-1")
  assert(store.put_command(d, "rc-1", "볼륨+", "AAAA"))
  assert(store.put_command(d, "rc-2", "전원", "BBBB"))
  local c1b, rep2 = assert(store.put_command(d, "rc-1", "전원", "CCCC"))
  eq(rep2, true, "same remote+name replaces"); eq(c1b.id, "ir-1")
  eq(store.find_command(d, "rc-1", "전원").payload, "CCCC")
  eq(store.find_command(d, "rc-2", "전원").payload, "BBBB", "names are per remote")
  eq(table.concat(store.command_names(d, "rc-1"), ","), "전원,볼륨+")
  eq(store.default_command_name(d, "rc-1"), "명령 1")
  assert(store.put_command(d, "rc-1", "명령 1", "DDDD"))
  eq(store.default_command_name(d, "rc-1"), "명령 2")

  assert(not store.put_command(d, "rc-9", "x", "AAAA"), "unknown remote rejected")
  assert(not store.put_command(d, "rc-1", "   ", "AAAA"), "empty name rejected")

  eq(store.delete_command(d, "rc-1", "볼륨+"), true)
  eq(store.delete_command(d, "rc-1", "볼륨+"), false)
  assert(store.rename_remote(d, "rc-1", "빔프로젝터"))
  eq(store.get_remote(d, "rc-1").name, "빔프로젝터")
  eq(store.delete_remote(d, "rc-1"), true)
  eq(#store.commands_for(d, "rc-1"), 0, "remote delete removes its commands")
  eq(#store.commands_for(d, "rc-2"), 1)
  local a3 = assert(store.add_remote(d, "TV")); eq(a3.id, "rc-3", "remote ids are never reused")
  -- returned tables are copies
  store.list_remotes(d)[1].name = "hacked"; eq(store.get_remote(d, "rc-2").name, "소리")
  -- long names are truncated to MAX_NAME_LENGTH characters (UTF-8 aware)
  local long = store.normalize_name(string.rep("가", 40))
  eq(utf8.len(long), store.MAX_NAME_LENGTH)
end)

test("command_store: rename command", function()
  local d = mock_device()
  local r = assert(store.add_remote(d, "TV"))
  assert(store.put_command(d, r.id, "명령 1", "AAAA"))
  assert(store.put_command(d, r.id, "명령 2", "BBBB"))
  eq(store.rename_command(d, r.id, "명령 1", " 입력 전환 "), true)
  eq(store.find_command(d, r.id, "입력 전환").payload, "AAAA")
  eq(store.find_command(d, r.id, "명령 1"), nil)
  local ok, err = store.rename_command(d, r.id, "명령 2", "입력 전환")
  eq(ok, nil); assert(err:find("already exists"), err)
  ok, err = store.rename_command(d, r.id, "없는 명령", "x")
  eq(ok, nil); assert(err:find("no command"), err)
  eq(store.rename_command(d, r.id, "명령 2", "명령 2"), true)
end)

test("fixed keys map transmit controls and names", function()
  local fixed = require "fixed_keys"
  eq(#fixed, 12)
  eq(#fixed.names, 12)
  eq(fixed.by_button.power.name, "전원")
  eq(fixed.by_button.mute.name, "음소거")
  eq(fixed.by_channel.up.name, "볼륨 +")
  eq(fixed.by_channel.down.name, "볼륨 -")
  eq(fixed.by_keypad.UP.name, "위")
  eq(fixed.by_keypad.SELECT.name, "확인")
  eq(fixed.by_keypad.MENU.name, "메뉴")
  -- every key has exactly one transmit control
  for _, k in ipairs(fixed) do
    local n = (k.button and 1 or 0) + (k.channel and 1 or 0) + (k.keypad and 1 or 0)
    eq(n, 1, k.id)
  end
  -- keyCodes must be valid keypadInput.sendKey values
  local valid = { UP = 1, DOWN = 1, LEFT = 1, RIGHT = 1, SELECT = 1, BACK = 1, EXIT = 1,
                  MENU = 1, SETTINGS = 1, HOME = 1 }
  for code in pairs(fixed.by_keypad) do assert(valid[code], code) end
end)

test("fixed keys: learned keypad codes and custom names", function()
  local fixed = require "fixed_keys"
  local names = { "명령 1", "확인", "전원", "위", "입력 전환", "볼륨 +" }
  local codes = fixed.learned_keypad_codes(names)
  eq(table.concat(codes, ","), "UP,SELECT")         -- table order, only learned keys
  eq(#fixed.learned_keypad_codes({}), 0)
  eq(table.concat(fixed.custom_names(names), ","), "명령 1,입력 전환")
  assert(fixed.is_fixed_name("홈"))
  assert(not fixed.is_fixed_name("명령 1"))
end)

test("command_store: v1 migration keeps legacy commands", function()
  local d = mock_device()
  d:set_field("tuya_ir_commands_v1", { { id = "ir-1", name = "IR 명령 1", payload = SAMPLE, created_at = 1 } })
  d:set_field("tuya_ir_command_seq_v1", 1)
  eq(store.get(d, "ir-1").payload, SAMPLE)
  local r = assert(store.add_remote(d, "프로젝터"))
  local c = assert(store.put_command(d, r.id, "전원", "AAAA"))
  eq(c.id, "ir-2", "new ids continue after legacy ids")
  eq(store.get(d, "ir-1").name, "IR 명령 1", "legacy command survives first v2 write")
  eq(store.delete(d, "ir-1"), true)
  eq(store.get(d, "ir-1"), nil)
end)

----------------------------------------------------------------------------
-- Connection against a simulated 3.5 device
----------------------------------------------------------------------------
local function fake_device(local_key, device_id, push_json)
  local dev = { inbox = "", outbox = {}, seq = 100, sent_dps = {}, closed = false }
  local remote_nonce = "RRRRRRRRRRRRRRRR"
  local session_key
  local function reply(key, cmd, payload)
    -- device frames carry a 4-byte retcode before the payload
    local iv = string.format("%012d", dev.seq)
    local body = string.pack(">I4", 0) .. payload
    local header = string.pack(">I4I2I4I4I4", protocol.PREFIX, 0, dev.seq, cmd, 12 + #body + 16)
    local ct, tag = gcm.encrypt(key, iv, body, header:sub(5))
    dev.seq = dev.seq + 1
    dev.outbox[#dev.outbox + 1] = header .. iv .. ct .. tag .. string.pack(">I4", protocol.SUFFIX)
  end
  local function handle(frame)
    local key = session_key or local_key
    local plain_msg = protocol.decode_frame(key, frame, true)
    if not plain_msg then dev.rejected = (dev.rejected or 0) + 1; return end -- real devices stay silent
    if plain_msg.payload:sub(1, 3) == protocol.VERSION then
      plain_msg.payload = plain_msg.payload:sub(#protocol.VERSION_HEADER + 1)
    end
    if plain_msg.cmd == protocol.CMD.SESS_KEY_NEG_START then
      dev.local_nonce = plain_msg.payload
      reply(local_key, protocol.CMD.SESS_KEY_NEG_RESP, remote_nonce .. sha256.hmac(local_key, plain_msg.payload))
    elseif plain_msg.cmd == protocol.CMD.SESS_KEY_NEG_FINISH then
      eq(plain_msg.payload, sha256.hmac(local_key, remote_nonce), "step3 hmac")
      session_key = protocol.derive_session_key(local_key, dev.local_nonce, remote_nonce)
    elseif plain_msg.cmd == protocol.CMD.CONTROL_NEW then
      local obj = json.decode(plain_msg.payload)
      eq(obj.protocol, 5)
      dev.sent_dps[#dev.sent_dps + 1] = obj.data.dps
      reply(session_key, protocol.CMD.CONTROL_NEW, "")
      if push_json and obj.data.dps["201"] and json.decode(obj.data.dps["201"]).control == "study" then
        reply(session_key, protocol.CMD.STATUS, protocol.VERSION_HEADER .. push_json)
      end
    elseif plain_msg.cmd == protocol.CMD.HEART_BEAT then
      eq(json.decode(plain_msg.payload).devId, device_id)
      dev.heartbeats = (dev.heartbeats or 0) + 1
      reply(session_key, protocol.CMD.HEART_BEAT, "")
    end
  end
  local sock = {}
  function sock:settimeout() end
  function sock:connect() return 1 end
  function sock:send(data)
    dev.inbox = dev.inbox .. data
    while #dev.inbox >= protocol.HEADER_LEN do
      local h = assert(protocol.parse_header(dev.inbox))
      if #dev.inbox < h.total then break end
      handle(dev.inbox:sub(1, h.total))
      dev.inbox = dev.inbox:sub(h.total + 1)
    end
    return #data
  end
  dev.stream = ""
  function sock:receive(n)
    while #dev.stream < n and #dev.outbox > 0 do
      dev.stream = dev.stream .. table.remove(dev.outbox, 1)
    end
    if #dev.stream < n then return nil, "closed" end
    local out = dev.stream:sub(1, n)
    dev.stream = dev.stream:sub(n + 1)
    return out
  end
  function sock:close() dev.closed = true end
  dev.socket_lib = { tcp = function() return sock end }
  return dev
end

test("connection: negotiate, learn push, transmit, heartbeat", function()
  local key, devid = "0123456789abcdef", "eb52fakeid000000kpxn"
  local push = '{"protocol":4,"t":1,"data":{"dps":{"202":"' .. SAMPLE .. '"}}}'
  local dev = fake_device(key, devid, push)
  local got_dps, closed_reason = {}, nil
  local loops = {}
  local conn = Connection.new({
    socket = dev.socket_lib,
    spawn = function(fn) loops[#loops + 1] = fn end, -- run receive loop manually
    log = { error = print, debug = function() end },
    host = "127.0.0.1", port = 6668, device_id = devid, local_key = key,
    on_dps = function(dps) got_dps[#got_dps + 1] = dps end,
    on_close = function(r) closed_reason = r end,
  })
  assert(conn:connect())
  assert(conn.connected and #conn.session_key == 16)
  assert(conn:send_dps(ir.study_start_dps()))
  assert(conn:send_dps(ir.send_dps(SAMPLE)))
  assert(conn:heartbeat())
  eq(#dev.sent_dps, 2)
  eq(json.decode(dev.sent_dps[2]["201"]).key1, "1" .. SAMPLE)
  eq(dev.heartbeats, 1)
  loops[1]() -- drains ACKs + learned push, then hits "closed"
  eq(#got_dps, 1)
  eq(ir.learned_code(got_dps[1]), SAMPLE)
  assert(closed_reason and closed_reason:find("closed"), tostring(closed_reason))
  assert(not conn.connected and dev.closed)
end)

test("connection: wrong local key fails negotiation", function()
  local dev = fake_device("0123456789abcdef", "id", nil)
  local conn = Connection.new({
    socket = dev.socket_lib, spawn = function() end, log = {},
    host = "h", device_id = "id", local_key = "ffffffffffffffff",
  })
  local ok, err = conn:connect()
  eq(ok, nil)
  eq(dev.rejected, 1, "device must reject the frame")
  assert(err and err:find("negotiation"), tostring(err))
  assert(not err:find("ffff"), "error must not leak the key")
end)

test("nonces are unique per session", function()
  local conn = Connection.new({ socket = {}, spawn = function() end, log = {},
    host = "h", device_id = "id", local_key = "0123456789abcdef" })
  local seen = {}
  for _ = 1, 1000 do
    local iv = conn:next_iv()
    eq(#iv, 12); assert(not seen[iv], "IV reuse"); seen[iv] = true
  end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
