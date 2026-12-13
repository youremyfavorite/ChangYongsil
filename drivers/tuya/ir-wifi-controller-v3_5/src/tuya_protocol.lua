-- Tuya LAN protocol 3.5 (6699 framing, AES-128-GCM, session key negotiation).
--
-- Verified against the target controller (product_id ey1hp66jpfofo0r9) on
-- 2026-12-12 with tinytuya 1.20.0, and against tinytuya-generated test vectors
-- (tests/vectors/crypto_vectors.json). Only protocol 3.5 is implemented.
--
-- Frame layout (big endian):
--   prefix u32 0x00006699 | reserved u16 0 | seq u32 | cmd u32 | len u32
--   | iv[12] | ciphertext | tag[16] | suffix u32 0x00009966
-- len = 12 + #ciphertext + 16; AAD = header bytes 5..18 (everything after prefix).
local gcm = require "crypto.gcm"
local sha256 = require "crypto.sha256"

local M = {}

M.VERSION = "3.5"
M.PREFIX = 0x00006699
M.SUFFIX = 0x00009966
M.HEADER_LEN = 18
M.MAX_FRAME_PAYLOAD = 1440 -- tinytuya's sanity limit for a declared frame length

M.CMD = {
  SESS_KEY_NEG_START = 3,
  SESS_KEY_NEG_RESP = 4,
  SESS_KEY_NEG_FINISH = 5,
  CONTROL = 7,
  STATUS = 8,
  HEART_BEAT = 9,
  DP_QUERY = 10,
  CONTROL_NEW = 13,
  DP_QUERY_NEW = 16,
}

-- Commands sent without the "3.5" + 12 zero-byte version header.
local NO_VERSION_HEADER = {
  [3] = true, [4] = true, [5] = true, [9] = true, [10] = true, [16] = true, [18] = true, [64] = true,
}

M.VERSION_HEADER = M.VERSION .. string.rep("\0", 12)

--- Build an encrypted 6699 frame.
-- @param key 16-byte key (local key during negotiation, session key afterwards)
-- @param iv 12-byte unique nonce
function M.encode_frame(key, seq, cmd, payload, iv)
  if not NO_VERSION_HEADER[cmd] then
    payload = M.VERSION_HEADER .. payload
  end
  local header = string.pack(">I4I2I4I4I4", M.PREFIX, 0, seq, cmd, 12 + #payload + 16)
  local ct, tag = gcm.encrypt(key, iv, payload, header:sub(5))
  return header .. iv .. ct .. tag .. string.pack(">I4", M.SUFFIX)
end

--- Parse a frame header. Returns { seq, cmd, length, total } or nil, err.
function M.parse_header(data)
  if #data < M.HEADER_LEN then return nil, "short header" end
  local prefix, _, seq, cmd, len = string.unpack(">I4I2I4I4I4", data)
  if prefix ~= M.PREFIX then
    return nil, string.format("unexpected prefix %08X", prefix)
  end
  if len < 28 then return nil, "declared length too small" end
  if len > M.MAX_FRAME_PAYLOAD then return nil, "declared length too large: " .. len end
  return { seq = seq, cmd = cmd, length = len, total = M.HEADER_LEN + len + 4 }
end

--- Strip the device-side 4-byte return code and the "3.5" version header.
local function strip_payload(cmd, plain)
  local retcode
  local looks_plain = plain:sub(1, 1) == "{" or plain:sub(1, 3) == M.VERSION
  if cmd ~= M.CMD.SESS_KEY_NEG_RESP and #plain >= 4 and not looks_plain then
    retcode = string.unpack(">I4", plain)
    plain = plain:sub(5)
  elseif cmd == M.CMD.SESS_KEY_NEG_RESP and #plain >= 52 then
    retcode = string.unpack(">I4", plain)
    plain = plain:sub(5)
  end
  if plain:sub(1, 3) == M.VERSION then
    plain = plain:sub(#M.VERSION_HEADER + 1)
  end
  return plain, retcode
end

--- Decrypt and verify a complete frame received from the device.
-- Returns { seq, cmd, retcode, payload } or nil, err.
-- With raw = true the decrypted plaintext is returned untouched (no retcode or
-- version-header stripping); used to inspect client-originated frames.
function M.decode_frame(key, data, raw)
  local h, err = M.parse_header(data)
  if not h then return nil, err end
  if #data < h.total then return nil, "incomplete frame" end
  local suffix = string.unpack(">I4", data, M.HEADER_LEN + h.length + 1)
  if suffix ~= M.SUFFIX then return nil, string.format("unexpected suffix %08X", suffix) end
  local body = data:sub(M.HEADER_LEN + 1, M.HEADER_LEN + h.length)
  local iv = body:sub(1, 12)
  local tag = body:sub(-16)
  local ct = body:sub(13, -17)
  local plain, derr = gcm.decrypt(key, iv, ct, tag, data:sub(5, M.HEADER_LEN))
  if not plain then return nil, derr end
  if raw then return { seq = h.seq, cmd = h.cmd, payload = plain } end
  local payload, retcode = strip_payload(h.cmd, plain)
  return { seq = h.seq, cmd = h.cmd, retcode = retcode, payload = payload }
end

----------------------------------------------------------------------------
-- Session key negotiation
----------------------------------------------------------------------------

--- Validate the device's step-2 payload and build the step-3 payload.
-- @return remote_nonce, step3_payload  or nil, err
function M.negotiation_step3(local_key, local_nonce, resp_payload)
  if #resp_payload < 48 then return nil, "negotiation response too short" end
  local remote_nonce = resp_payload:sub(1, 16)
  local expected = sha256.hmac(local_key, local_nonce)
  if resp_payload:sub(17, 48) ~= expected then
    return nil, "negotiation HMAC mismatch (wrong Local Key?)"
  end
  return remote_nonce, sha256.hmac(local_key, remote_nonce)
end

--- Derive the session key: GCM-encrypt(local_nonce XOR remote_nonce) under the
-- local key with IV = first 12 bytes of local_nonce; the ciphertext is the key.
function M.derive_session_key(local_key, local_nonce, remote_nonce)
  local x = {}
  for i = 1, 16 do
    x[i] = string.char(local_nonce:byte(i) ~ remote_nonce:byte(i))
  end
  local ct = gcm.encrypt(local_key, local_nonce:sub(1, 12), table.concat(x), "")
  return ct
end

----------------------------------------------------------------------------
-- Payload builders
----------------------------------------------------------------------------

function M.control_payload(json, dps, t)
  return json.encode({ protocol = 5, t = t, data = { dps = dps } })
end

function M.heartbeat_payload(json, device_id)
  return json.encode({ gwId = device_id, devId = device_id })
end

--- Extract the dps table from a decoded JSON push/response, if any.
function M.extract_dps(obj)
  if type(obj) ~= "table" then return nil end
  if type(obj.dps) == "table" then return obj.dps end
  if type(obj.data) == "table" and type(obj.data.dps) == "table" then return obj.data.dps end
  return nil
end

return M
