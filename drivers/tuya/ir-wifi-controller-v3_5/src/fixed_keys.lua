-- Fixed (well-known) remote keys.
-- Each key has a learn button on the hub device (component "learn<Id>") and a
-- transmit button on every remote child (component "<id>"). The learned code is
-- stored as a normal command whose name is `name`, so it also appears in the
-- remote's command list and can be used from Routines.
local M = {
  { id = "power",      learn = "learnPower",      name = "전원" },
  { id = "volumeUp",   learn = "learnVolumeUp",   name = "볼륨 +" },
  { id = "volumeDown", learn = "learnVolumeDown", name = "볼륨 -" },
  { id = "mute",       learn = "learnMute",       name = "음소거" },
}

M.by_component = {}
M.by_learn_component = {}
M.by_name = {}
for _, k in ipairs(M) do
  M.by_component[k.id] = k
  M.by_learn_component[k.learn] = k
  M.by_name[k.name] = k
end

return M
