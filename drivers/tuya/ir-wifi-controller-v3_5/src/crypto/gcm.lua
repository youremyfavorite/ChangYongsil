-- AES-128-GCM (96-bit IV, 128-bit tag) in pure Lua 5.3.
-- 128-bit field elements are held as two 64-bit Lua integers (hi, lo).
local aes = require "crypto.aes"

local M = {}

local R_HI = 0xE100000000000000 -- reduction constant (wraps to a negative integer; bit pattern is what matters)

local function gf_mul(xh, xl, yh, yl)
  local zh, zl = 0, 0
  local vh, vl = yh, yl
  for i = 0, 127 do
    local bit
    if i < 64 then
      bit = (xh >> (63 - i)) & 1
    else
      bit = (xl >> (127 - i)) & 1
    end
    if bit == 1 then
      zh, zl = zh ~ vh, zl ~ vl
    end
    local lsb = vl & 1
    vl = (vl >> 1) | ((vh & 1) << 63)
    vh = vh >> 1
    if lsb == 1 then vh = vh ~ R_HI end
  end
  return zh, zl
end

local function block_to_int(b)
  return string.unpack(">i8i8", b)
end

local function int_to_block(h, l)
  return string.pack(">i8i8", h, l)
end

local function pad16(s)
  local r = #s % 16
  if r == 0 then return s end
  return s .. string.rep("\0", 16 - r)
end

local function ghash(hh, hl, aad, ct)
  local yh, yl = 0, 0
  local function absorb(data)
    data = pad16(data)
    for i = 1, #data, 16 do
      local bh, bl = block_to_int(data:sub(i, i + 15))
      yh, yl = gf_mul(yh ~ bh, yl ~ bl, hh, hl)
    end
  end
  absorb(aad)
  absorb(ct)
  local lens = string.pack(">i8i8", #aad * 8, #ct * 8)
  local bh, bl = block_to_int(lens)
  yh, yl = gf_mul(yh ~ bh, yl ~ bl, hh, hl)
  return yh, yl
end

local function xor_str(a, b)
  local out = {}
  for i = 1, #a do
    out[i] = string.char(a:byte(i) ~ b:byte(i))
  end
  return table.concat(out)
end

local function ctr(rk, iv, counter, data)
  local out = {}
  for i = 1, #data, 16 do
    local ks = aes.encrypt_block(rk, iv .. string.pack(">I4", counter))
    local chunk = data:sub(i, i + 15)
    out[#out + 1] = xor_str(chunk, ks:sub(1, #chunk))
    counter = counter + 1
  end
  return table.concat(out)
end

local function compute_tag(rk, iv, aad, ct)
  local hh, hl = block_to_int(aes.encrypt_block(rk, string.rep("\0", 16)))
  local sh, sl = ghash(hh, hl, aad, ct)
  local ek0 = aes.encrypt_block(rk, iv .. "\0\0\0\1")
  return xor_str(int_to_block(sh, sl), ek0)
end

local function constant_time_eq(a, b)
  if #a ~= #b then return false end
  local diff = 0
  for i = 1, #a do diff = diff | (a:byte(i) ~ b:byte(i)) end
  return diff == 0
end

--- Encrypt. Returns ciphertext, tag (16 bytes).
function M.encrypt(key, iv, plaintext, aad)
  assert(#iv == 12, "GCM IV must be 12 bytes")
  aad = aad or ""
  local rk = aes.expand_key(key)
  local ct = ctr(rk, iv, 2, plaintext)
  return ct, compute_tag(rk, iv, aad, ct)
end

--- Decrypt and verify. Returns plaintext, or nil and an error message.
function M.decrypt(key, iv, ciphertext, tag, aad)
  if #iv ~= 12 or #tag ~= 16 then return nil, "bad iv/tag length" end
  aad = aad or ""
  local rk = aes.expand_key(key)
  if not constant_time_eq(compute_tag(rk, iv, aad, ciphertext), tag) then
    return nil, "GCM tag mismatch"
  end
  return ctr(rk, iv, 2, ciphertext)
end

return M
