-- Fixed (well-known) remote keys.
--
-- A fixed key is learned from the controller's "고정 키 학습" list and stored as
-- a normal command whose name is `name`, so it also appears in the remote's
-- command list and can be used from Routines. On a remote child it is sent by:
--   keypad = <keyCode>   -> keypadInput.sendKey(keyCode)   (component "keypad")
--   button = <component> -> momentary.push                 (power, mute)
--   channel = up|down    -> tvChannel channelUp/channelDown (component "volume")
local M = {
  { id = "power",      name = "전원",   button = "power" },
  { id = "volumeUp",   name = "볼륨 +", channel = "up" },
  { id = "volumeDown", name = "볼륨 -", channel = "down" },
  { id = "mute",       name = "음소거", button = "mute" },
  { id = "up",         name = "위",     keypad = "UP" },
  { id = "down",       name = "아래",   keypad = "DOWN" },
  { id = "left",       name = "왼쪽",   keypad = "LEFT" },
  { id = "right",      name = "오른쪽", keypad = "RIGHT" },
  { id = "select",     name = "확인",   keypad = "SELECT" },
  { id = "back",       name = "뒤로",   keypad = "BACK" },
  { id = "home",       name = "홈",     keypad = "HOME" },
  { id = "menu",       name = "메뉴",   keypad = "MENU" },
}

M.by_name = {}
M.by_button = {}
M.by_keypad = {}
M.by_channel = {}
M.names = {}
for _, k in ipairs(M) do
  M.by_name[k.name] = k
  M.names[#M.names + 1] = k.name
  if k.button then M.by_button[k.button] = k end
  if k.keypad then M.by_keypad[k.keypad] = k end
  if k.channel then M.by_channel[k.channel] = k end
end

function M.is_fixed_name(name)
  return M.by_name[name] ~= nil
end

--- keyCodes (in table order) whose fixed key has a learned command.
-- @param names array of command names stored for the remote
function M.learned_keypad_codes(names)
  local have = {}
  for _, n in ipairs(names) do have[n] = true end
  local out = {}
  for _, k in ipairs(M) do
    if k.keypad and have[k.name] then out[#out + 1] = k.keypad end
  end
  return out
end

--- Command names that are not fixed keys (the ones a user may rename).
function M.custom_names(names)
  local out = {}
  for _, n in ipairs(names) do
    if not M.by_name[n] then out[#out + 1] = n end
  end
  return out
end

return M
