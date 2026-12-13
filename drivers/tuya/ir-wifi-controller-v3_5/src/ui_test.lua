-- UI prototype child (F16-F18 review). Shows candidate layouts in the
-- SmartThings app and only logs what the user pressed: nothing is transmitted
-- and the command store is never modified.
local capabilities = require "st.capabilities"
local log = require "log"

local M = {}

M.CHILD_KEY = "uitest"
M.PROFILE = "tuya-ir-uitest.v1"
M.VOLUME_CAP_ID = "winterschool45697.irVolumeStep"
M.TEXT_CAP_ID = "winterschool45697.irTextInput"

local KEYS = { "UP", "DOWN", "LEFT", "RIGHT", "SELECT", "BACK", "HOME", "MENU" }
local VOLUME_LIST = { "볼륨 -", "볼륨 +", "음소거" }
local LEARN_KEYS = { "전원", "볼륨 +", "볼륨 -", "음소거", "위", "아래", "왼쪽", "오른쪽", "확인" }

local ok_cap, volume_cap = pcall(function() return capabilities[M.VOLUME_CAP_ID] end)
if not ok_cap then
  log.warn("UI test: custom capability not available: " .. tostring(volume_cap))
  volume_cap = nil
end
M.volume_cap = volume_cap

local ok_text, text_cap = pcall(function() return capabilities[M.TEXT_CAP_ID] end)
if not ok_text then
  log.warn("UI test: custom capability not available: " .. tostring(text_cap))
  text_cap = nil
end

function M.is_ui_test(device)
  return device.parent_assigned_child_key == M.CHILD_KEY
end

local function emit(device, component, event)
  local comp = device.profile.components[component]
  if comp then device:emit_component_event(comp, event) end
end

function M.create(driver, parent)
  for _, d in ipairs(driver:get_devices()) do
    if d.parent_assigned_child_key == M.CHILD_KEY and d.parent_device_id == parent.id then
      log.info("UI test device already exists")
      return
    end
  end
  driver:try_create_device({
    type = "EDGE_CHILD",
    label = "UI 시험",
    profile = M.PROFILE,
    parent_device_id = parent.id,
    parent_assigned_child_key = M.CHILD_KEY,
    vendor_provided_label = "Tuya IR UI test",
  })
  log.info("UI test device requested")
end

--- @param edit_names table command names offered in the "편집할 명령" list
function M.init(device, edit_names)
  device:online()
  emit(device, "main", capabilities.keypadInput.supportedKeyCodes(KEYS))
  if volume_cap then emit(device, "volume", volume_cap.step(1)) end
  emit(device, "volumeList", capabilities.mode.supportedModes(VOLUME_LIST))
  emit(device, "volumeList", capabilities.mode.mode("볼륨"))
  emit(device, "learnKey", capabilities.mode.supportedModes(LEARN_KEYS))
  emit(device, "learnKey", capabilities.mode.mode("대기"))
  local names = (#edit_names > 0) and edit_names or { "명령 1" }
  emit(device, "editTarget", capabilities.mode.supportedModes(names))
  emit(device, "editTarget", capabilities.mode.mode(names[1]))
  if text_cap then emit(device, "editName", text_cap.text(" ")) end
  emit(device, "volumeTv", capabilities.tvChannel.tvChannel(" "))
end

function M.on_send_key(device, command)
  log.info(string.format("[UI test] keypad %s", tostring(command.args and command.args.keyCode)))
end

function M.on_set_step(device, command)
  local v = tonumber(command.args and command.args.value) or 1
  local what = (v > 1) and "볼륨 +" or ((v < 1) and "볼륨 -" or "(no change)")
  log.info(string.format("[UI test] volume stepper value=%d -> %s", v, what))
  -- back to the middle so the next press of either side is again a change
  emit(device, command.component, volume_cap.step(1, { state_change = true }))
end

function M.on_set_mode(device, command)
  local comp = command.component or "main"
  local value = command.args and command.args.mode
  log.info(string.format("[UI test] %s list -> '%s'", comp, tostring(value)))
  emit(device, comp, capabilities.mode.mode(value, { state_change = true }))
end

function M.on_set_text(device, command)
  local text = command.args and command.args.value
  local target = device:get_latest_state("editTarget", capabilities.mode.ID, capabilities.mode.mode.NAME)
  log.info(string.format("[UI test] rename '%s' -> '%s' (not applied)", tostring(target), tostring(text)))
  if text_cap then emit(device, command.component, text_cap.text(text or " ", { state_change = true })) end
end

function M.on_channel(device, command)
  local what = (command.command == "channelUp") and "볼륨 +" or "볼륨 -"
  log.info(string.format("[UI test] +/- buttons %s -> %s", command.command, what))
end

function M.on_push(device, command)
  log.info(string.format("[UI test] pushed %s", tostring(command.component)))
end

return M
