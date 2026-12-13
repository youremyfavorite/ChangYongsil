-- IR command mapping for the Smart IR hub (product_id ey1hp66jpfofo0r9).
-- Verified on 2026-12-12 (see SPEC_GAPS.md):
--   DP 201 (write): JSON string {"control": "study" | "study_exit" | "send_ir", ...}
--   DP 202 (push):  learned code, base64 of little-endian uint16 microsecond durations
local json = require "json_compat"

local M = {}

M.DP_CONTROL = "201"
M.DP_LEARNED = "202"
M.MAX_CODE_LENGTH = 1200 -- keeps the encrypted frame under the 1440-byte limit
M.MIN_PULSES = 8         -- shorter tables are repeat frames or noise (e.g. NEC repeat = 3-4 pulses)

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_INDEX = {}
for i = 1, #B64 do B64_INDEX[B64:sub(i, i)] = i - 1 end

function M.base64_decode(s)
  if type(s) ~= "string" or #s == 0 or #s % 4 ~= 0 or s:find("[^%w%+/=]") then
    return nil
  end
  local out = {}
  for i = 1, #s, 4 do
    local chunk = s:sub(i, i + 3)
    local n, pad = 0, 0
    for j = 1, 4 do
      local c = chunk:sub(j, j)
      if c == "=" then
        pad = pad + 1
        n = n << 6
      else
        if pad > 0 then return nil end
        n = (n << 6) | B64_INDEX[c]
      end
    end
    local bytes = string.char((n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff)
    out[#out + 1] = bytes:sub(1, 3 - pad)
  end
  return table.concat(out)
end

--- Validate a learned code. Returns info table or nil, err.
function M.inspect_code(code)
  if type(code) ~= "string" then return nil, "learned code is not a string" end
  if #code > M.MAX_CODE_LENGTH then
    return nil, string.format("learned code too long (%d > %d chars)", #code, M.MAX_CODE_LENGTH)
  end
  local raw = M.base64_decode(code)
  if not raw then return nil, "learned code is not valid base64" end
  if #raw < M.MIN_PULSES * 2 or #raw % 2 ~= 0 then
    local preview = {}
    for i = 1, math.min(#raw // 2, 4) do preview[i] = tostring((string.unpack("<I2", raw, i * 2 - 1))) end
    return nil, string.format("learned code has an invalid pulse table (%d chars, %d bytes, pulses: %s)",
      #code, #raw, #preview > 0 and table.concat(preview, "/") or "none")
  end
  local pulses = #raw // 2
  local first, second = string.unpack("<I2I2", raw)
  return { pulses = pulses, header_mark = first, header_space = second }
end

function M.study_start_dps()
  return { [M.DP_CONTROL] = json.encode({ control = "study" }) }
end

function M.study_exit_dps()
  return { [M.DP_CONTROL] = json.encode({ control = "study_exit" }) }
end

function M.send_dps(code)
  return { [M.DP_CONTROL] = json.encode({
    control = "send_ir", head = "", key1 = "1" .. code, type = 0, delay = 300,
  }) }
end

--- Return the learned code from a DPS report, if present.
function M.learned_code(dps)
  if type(dps) ~= "table" then return nil end
  local v = dps[M.DP_LEARNED]
  if type(v) == "string" and #v > 0 then return v end
  return nil
end

return M
