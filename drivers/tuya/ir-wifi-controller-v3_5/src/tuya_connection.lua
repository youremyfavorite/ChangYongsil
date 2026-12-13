-- Persistent Tuya 3.5 LAN session over cosock TCP.
--
-- Lifecycle: connect -> negotiate session key -> receive loop + heartbeat.
-- Any socket/decrypt error closes the session and calls on_close so the
-- caller can schedule a reconnect.
local protocol = require "tuya_protocol"
local json = require "json_compat"

local Connection = {}
Connection.__index = Connection

local CONNECT_TIMEOUT = 5
local NEGOTIATE_TIMEOUT = 5
local RECEIVE_TIMEOUT = 30

local function random_bytes(n)
  local out = {}
  for i = 1, n do out[i] = string.char(math.random(0, 255)) end
  return table.concat(out)
end

--- @param opts table { socket, spawn, log, host, port, device_id, local_key,
---                     on_dps(dps), on_close(reason) }
function Connection.new(opts)
  assert(type(opts.local_key) == "string" and #opts.local_key == 16, "Local Key must be 16 characters")
  local self = setmetatable({}, Connection)
  self.socket_lib = opts.socket
  self.spawn = opts.spawn
  self.log = opts.log
  self.host = opts.host
  self.port = opts.port or 6668
  self.device_id = opts.device_id
  self.local_key = opts.local_key
  self.on_dps = opts.on_dps or function() end
  self.on_close = opts.on_close or function() end
  self.seq = 1
  self.connected = false
  -- Per-session GCM nonces: random 4-byte salt + 64-bit counter -> never repeats
  -- under one session key.
  self.iv_salt = random_bytes(4)
  self.iv_counter = 0
  return self
end

function Connection:next_iv()
  self.iv_counter = self.iv_counter + 1
  return self.iv_salt .. string.pack(">I8", self.iv_counter)
end

local function receive_exact(sock, n)
  local data, err, partial = sock:receive(n)
  if data then return data end
  return nil, err, partial
end

function Connection:read_frame(key)
  local header, err = receive_exact(self.sock, protocol.HEADER_LEN)
  if not header then return nil, err end
  local h, herr = protocol.parse_header(header)
  if not h then return nil, herr end
  local rest, rerr = receive_exact(self.sock, h.length + 4)
  if not rest then return nil, rerr end
  return protocol.decode_frame(key, header .. rest)
end

function Connection:write_frame(key, cmd, payload)
  local frame = protocol.encode_frame(key, self.seq, cmd, payload, self:next_iv())
  self.seq = self.seq + 1
  local ok, err = self.sock:send(frame)
  if not ok then return nil, err end
  return true
end

function Connection:negotiate()
  local local_nonce = random_bytes(16)
  local ok, err = self:write_frame(self.local_key, protocol.CMD.SESS_KEY_NEG_START, local_nonce)
  if not ok then return nil, "negotiation send failed: " .. tostring(err) end

  self.sock:settimeout(NEGOTIATE_TIMEOUT)
  local msg, rerr = self:read_frame(self.local_key)
  if not msg then return nil, "negotiation receive failed: " .. tostring(rerr) end
  if msg.cmd ~= protocol.CMD.SESS_KEY_NEG_RESP then
    return nil, "unexpected negotiation reply cmd " .. tostring(msg.cmd)
  end

  local remote_nonce, step3 = protocol.negotiation_step3(self.local_key, local_nonce, msg.payload)
  if not remote_nonce then return nil, step3 end

  ok, err = self:write_frame(self.local_key, protocol.CMD.SESS_KEY_NEG_FINISH, step3)
  if not ok then return nil, "negotiation finish failed: " .. tostring(err) end

  self.session_key = protocol.derive_session_key(self.local_key, local_nonce, remote_nonce)
  self.iv_salt = random_bytes(4)
  self.iv_counter = 0
  return true
end

function Connection:connect()
  local sock, err = self.socket_lib.tcp()
  if not sock then return nil, "socket: " .. tostring(err) end
  sock:settimeout(CONNECT_TIMEOUT)
  local ok, cerr = sock:connect(self.host, self.port)
  if not ok then
    pcall(sock.close, sock)
    return nil, "connect: " .. tostring(cerr)
  end
  self.sock = sock

  local nok, nerr = self:negotiate()
  if not nok then
    self:close(nerr, true)
    return nil, nerr
  end

  self.connected = true
  self.spawn(function() self:receive_loop() end, "tuya-ir-recv")
  return true
end

function Connection:receive_loop()
  while self.connected do
    self.sock:settimeout(RECEIVE_TIMEOUT)
    local msg, err = self:read_frame(self.session_key)
    if not self.connected then return end
    if not msg then
      if err == "timeout" then
        -- heartbeat keeps the device talking; a silent 30 s means the link is gone
        self:close("receive timeout")
      else
        self:close("receive error: " .. tostring(err))
      end
      return
    end
    if msg.payload and #msg.payload > 0 then
      local obj = json.decode(msg.payload)
      local dps = protocol.extract_dps(obj)
      if dps then
        local ok, cb_err = pcall(self.on_dps, dps, msg.cmd)
        if not ok then self.log.error("DPS handler failed: " .. tostring(cb_err)) end
      elseif obj == nil and msg.cmd ~= protocol.CMD.HEART_BEAT then
        self.log.debug(string.format("Non-JSON payload (cmd %d, %d bytes)", msg.cmd, #msg.payload))
      end
    end
  end
end

function Connection:send_dps(dps)
  if not self.connected then return nil, "not connected" end
  local payload = protocol.control_payload(json, dps, os.time())
  local ok, err = self:write_frame(self.session_key, protocol.CMD.CONTROL_NEW, payload)
  if not ok then
    self:close("send failed: " .. tostring(err))
    return nil, err
  end
  return true
end

function Connection:heartbeat()
  if not self.connected then return nil, "not connected" end
  local ok, err = self:write_frame(self.session_key, protocol.CMD.HEART_BEAT,
    protocol.heartbeat_payload(json, self.device_id))
  if not ok then
    self:close("heartbeat failed: " .. tostring(err))
    return nil, err
  end
  return true
end

function Connection:close(reason, silent)
  local was_connected = self.connected
  self.connected = false
  if self.sock then
    pcall(self.sock.close, self.sock)
    self.sock = nil
  end
  self.session_key = nil
  if was_connected and not silent then
    self.on_close(reason or "closed")
  end
end

return Connection
