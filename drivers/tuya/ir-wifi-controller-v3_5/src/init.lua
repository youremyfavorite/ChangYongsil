-- Tuya Smart IR (wnykq, LAN protocol 3.5) SmartThings Edge driver.
--
-- Device model
--   * Hub device (type LAN, profile tuya-ir-controller.v1)
--       main.switch  : "학습" - IR learning mode (on = waiting for a remote button press)
--       main.refresh : reconnect / heartbeat
--       learnKey.mode : "고정 키 학습" - pick a fixed key to learn it at once (fixed_keys.lua)
--       preferences  : IP address, TCP port, Tuya Device ID, Local Key,
--                      learnRemote / learnCommand (where the next learned code goes)
--   * One child device per remote / target appliance (type EDGE_CHILD, profile tuya-ir-remote.v1)
--       main.mode          : command list; selecting a command transmits it
--       keypad.keypadInput : D-pad + back/home/menu (only learned keys are enabled)
--       power/mute.momentary, volume.tvChannel (+/-) : other fixed keys
--       editTarget.mode + editName.<ns>.irTextInput : pick a custom command, type a new name
--       preferences        : renameFrom/renameTo (rename a command), deleteCommand
--     Rename the child to rename the remote; delete it to delete the remote and its commands.
--   * Legacy v1 children (profile tuya-ir-command.v1, one per command, momentary.push)
--     keep working until deleted.
local Driver = require "st.driver"
local capabilities = require "st.capabilities"
local cosock = require "cosock"
local log = require "log"

local Connection = require "tuya_connection"
local ir = require "ir_handler"
local store = require "command_store"
local fixed = require "fixed_keys"

local DRIVER_VERSION = "1.1.0"
local HEARTBEAT_INTERVAL = 10
local LEARN_TIMEOUT = 30
local RECONNECT_DELAYS = { 5, 10, 30, 60, 120 }
local DEFAULT_REMOTE_NAME = "기본 리모컨"
local IDLE_MODE = "대기"
local NO_CUSTOM = "명령 없음"
local TEXT_CAP_ID = "winterschool45697.irTextInput" -- custom capability (textField), see presentation/

local ok_text_cap, text_cap = pcall(function() return capabilities[TEXT_CAP_ID] end)
if not ok_text_cap then
  log.warn("custom capability " .. TEXT_CAP_ID .. " unavailable: " .. tostring(text_cap))
  text_cap = nil
end

local F_CONN = "tuya_conn"
local F_HEARTBEAT = "tuya_heartbeat_timer"
local F_RECONNECT = "tuya_reconnect_timer"
local F_RECONNECT_ATTEMPT = "tuya_reconnect_attempt"
local F_LEARN_TIMER = "tuya_learn_timer"
local F_LEARN_NAME = "tuya_learn_name" -- command name forced by a fixed learn key
local F_EDIT_TARGET = "tuya_edit_target" -- remote child: command picked in "편집할 명령"

math.randomseed(os.time())

----------------------------------------------------------------------------
-- helpers
----------------------------------------------------------------------------

local function is_child(device)
  return device.parent_assigned_child_key ~= nil
end

local function mask(s)
  if type(s) ~= "string" or #s < 8 then return "<unset>" end
  return s:sub(1, 4) .. "…" .. s:sub(-4)
end

local function trim(s)
  if type(s) ~= "string" then return "" end
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function read_config(device)
  local p = device.preferences or {}
  local cfg = {
    host = trim(p.ipAddress),
    port = tonumber(p.tcpPort) or 6668,
    device_id = trim(p.deviceId),
    local_key = p.localKey or "",
  }
  if not cfg.host:match("^%d+%.%d+%.%d+%.%d+$") then
    return nil, "Controller IP address is not set"
  end
  if cfg.device_id == "" then return nil, "Tuya Device ID is not set" end
  if #cfg.local_key ~= 16 then return nil, "Local Key must be exactly 16 characters" end
  return cfg
end

local function children_of(driver, parent)
  local out = {}
  for _, d in ipairs(driver:get_devices()) do
    if is_child(d) and d.parent_device_id == parent.id then out[#out + 1] = d end
  end
  return out
end

local function set_available(driver, parent, online)
  local targets = children_of(driver, parent)
  targets[#targets + 1] = parent
  for _, d in ipairs(targets) do
    if online then d:online() else d:offline() end
  end
end

local function cancel_timer(device, field)
  local t = device:get_field(field)
  if t then
    device.thread:cancel_timer(t)
    device:set_field(field, nil)
  end
end

----------------------------------------------------------------------------
-- connection management (hub device)
----------------------------------------------------------------------------

local connect -- forward declaration
local handle_dps

local function schedule_reconnect(driver, device)
  if device:get_field(F_RECONNECT) then return end
  local attempt = (device:get_field(F_RECONNECT_ATTEMPT) or 0) + 1
  device:set_field(F_RECONNECT_ATTEMPT, attempt)
  local delay = RECONNECT_DELAYS[math.min(attempt, #RECONNECT_DELAYS)]
  log.info(string.format("[%s] reconnect attempt %d in %ds", device.label, attempt, delay))
  local t = device.thread:call_with_delay(delay, function()
    device:set_field(F_RECONNECT, nil)
    connect(driver, device)
  end, "tuya-ir-reconnect")
  device:set_field(F_RECONNECT, t)
end

local function teardown(device)
  cancel_timer(device, F_HEARTBEAT)
  local conn = device:get_field(F_CONN)
  device:set_field(F_CONN, nil)
  if conn then conn:close("teardown", true) end
end

local function on_disconnect(driver, device, reason)
  log.warn(string.format("[%s] connection closed: %s", device.label, tostring(reason)))
  teardown(device)
  set_available(driver, device, false)
  schedule_reconnect(driver, device)
end

function connect(driver, device)
  local existing = device:get_field(F_CONN)
  if existing and existing.connected then return existing end
  teardown(device)

  local cfg, cfg_err = read_config(device)
  if not cfg then
    log.warn(string.format("[%s] not configured: %s", device.label, cfg_err))
    set_available(driver, device, false)
    return nil, cfg_err
  end

  local conn = Connection.new({
    socket = cosock.socket,
    spawn = cosock.spawn,
    log = log,
    host = cfg.host,
    port = cfg.port,
    device_id = cfg.device_id,
    local_key = cfg.local_key,
    on_dps = function(dps)
      device.thread:queue_event(handle_dps, driver, device, dps)
    end,
    on_close = function(reason)
      device.thread:queue_event(on_disconnect, driver, device, reason)
    end,
  })

  local ok, err = conn:connect()
  if not ok then
    -- never include the Local Key; err strings come from socket/negotiation only
    log.warn(string.format("[%s] connect to %s:%d (id %s) failed: %s",
      device.label, cfg.host, cfg.port, mask(cfg.device_id), tostring(err)))
    set_available(driver, device, false)
    schedule_reconnect(driver, device)
    return nil, err
  end

  log.info(string.format("[%s] connected to %s:%d (protocol 3.5, id %s)",
    device.label, cfg.host, cfg.port, mask(cfg.device_id)))
  device:set_field(F_CONN, conn)
  device:set_field(F_RECONNECT_ATTEMPT, 0)
  cancel_timer(device, F_RECONNECT)
  set_available(driver, device, true)

  local hb = device.thread:call_on_schedule(HEARTBEAT_INTERVAL, function()
    local c = device:get_field(F_CONN)
    if c then c:heartbeat() end
  end, "tuya-ir-heartbeat")
  device:set_field(F_HEARTBEAT, hb)
  return conn
end

----------------------------------------------------------------------------
-- child devices: one per remote (target appliance)
----------------------------------------------------------------------------

local function is_remote_child(device)
  return is_child(device) and device.parent_assigned_child_key:match("^rc%-") ~= nil
end

local function find_child(driver, parent, key)
  for _, d in ipairs(children_of(driver, parent)) do
    if d.parent_assigned_child_key == key then return d end
  end
  return nil
end

local HIDDEN = { visibility = { displayed = false } }

local function emit_on(device, component, event)
  local comp = device.profile.components[component]
  if comp then device:emit_component_event(comp, event) end
end

--- Push the remote's commands into the child: the command list, the enabled
-- D-pad keys, and the rename picker (custom commands only).
local function publish_commands(parent, child)
  local names = store.command_names(parent, child.parent_assigned_child_key)
  child:emit_event(capabilities.mode.supportedModes(names, HIDDEN))
  emit_on(child, "keypad", capabilities.keypadInput.supportedKeyCodes(fixed.learned_keypad_codes(names), HIDDEN))

  local custom = fixed.custom_names(names)
  if #custom == 0 then custom = { NO_CUSTOM } end
  local selected = child:get_field(F_EDIT_TARGET)
  local valid = false
  for _, n in ipairs(custom) do if n == selected then valid = true end end
  if not valid then
    selected = custom[1]
    child:set_field(F_EDIT_TARGET, selected, { persist = true })
  end
  emit_on(child, "editTarget", capabilities.mode.supportedModes(custom, HIDDEN))
  emit_on(child, "editTarget", capabilities.mode.mode(selected, HIDDEN))
  return names
end

local function set_learn_key_state(device, value)
  emit_on(device, "learnKey", capabilities.mode.mode(value or IDLE_MODE))
end

----------------------------------------------------------------------------
-- IR learning (hub device)
----------------------------------------------------------------------------

local function is_learning(device)
  return device:get_field(F_LEARN_TIMER) ~= nil
end

local function store_learned(driver, device, code, info)
  local prefs = device.preferences or {}
  local remote_name = store.normalize_name(prefs.learnRemote) or DEFAULT_REMOTE_NAME
  local remote = store.find_remote_by_name(device, remote_name)
  if not remote then
    local rerr
    remote, rerr = store.add_remote(device, remote_name)
    if not remote then
      log.warn(string.format("[%s] could not create remote '%s': %s", device.label, remote_name, rerr))
      return
    end
  end

  local cmd_name = device:get_field(F_LEARN_NAME)
    or store.normalize_name(prefs.learnCommand)
    or store.default_command_name(device, remote.id)
  local cmd, replaced = store.put_command(device, remote.id, cmd_name, code)
  if not cmd then
    log.warn(string.format("[%s] could not store learned code: %s", device.label, tostring(replaced)))
    return
  end
  log.info(string.format("[%s] learned '%s' / '%s'%s: %d pulses, header %d/%d us",
    device.label, remote.name, cmd.name, replaced and " (replaced)" or "",
    info.pulses, info.header_mark, info.header_space))

  local child = find_child(driver, device, remote.id)
  if child then
    publish_commands(device, child)
  else
    driver:try_create_device({
      type = "EDGE_CHILD",
      label = remote.name,
      profile = "tuya-ir-remote.v1",
      parent_device_id = device.id,
      parent_assigned_child_key = remote.id,
      vendor_provided_label = remote.name,
    })
  end
end

local function finish_learning(driver, device, code, reason)
  if not is_learning(device) then return end
  cancel_timer(device, F_LEARN_TIMER)
  local conn = device:get_field(F_CONN)
  if conn then conn:send_dps(ir.study_exit_dps()) end
  device:emit_event(capabilities.switch.switch.off())
  set_learn_key_state(device, nil)

  if not code then
    device:set_field(F_LEARN_NAME, nil)
    log.info(string.format("[%s] learning ended without a code (%s)", device.label, reason or "cancelled"))
    return
  end
  local info = ir.inspect_code(code)
  if info then store_learned(driver, device, code, info) end -- handle_dps only passes validated codes
  device:set_field(F_LEARN_NAME, nil)
end

--- fixed_name: command name forced by the fixed key list (nil = preferences / auto)
local function start_learning(driver, device, fixed_name)
  if is_learning(device) then
    log.warn(string.format("[%s] already learning; finish or cancel it first", device.label))
    return
  end
  local conn, err = connect(driver, device)
  if not conn then
    log.warn(string.format("[%s] cannot start learning: %s", device.label, tostring(err)))
    device:emit_event(capabilities.switch.switch.off())
    set_learn_key_state(device, nil)
    return
  end
  -- Send "study" only. Verified on the wnykq hub (2026-12-13, Mac probe R1-R4):
  -- a study_exit sent while the hub is already out of study mode (every
  -- finished session already ends with study_exit) makes the following
  -- "study" deliver no code; "study" alone after the previous exit works.
  local ok, serr = conn:send_dps(ir.study_start_dps())
  if not ok then
    log.warn(string.format("[%s] study command failed: %s", device.label, tostring(serr)))
    device:emit_event(capabilities.switch.switch.off())
    set_learn_key_state(device, nil)
    return
  end
  local t = device.thread:call_with_delay(LEARN_TIMEOUT, function()
    finish_learning(driver, device, nil, "timeout")
  end, "tuya-ir-learn-timeout")
  device:set_field(F_LEARN_TIMER, t)
  device:set_field(F_LEARN_NAME, fixed_name)
  device:emit_event(capabilities.switch.switch.on())
  set_learn_key_state(device, fixed_name)
  local prefs = device.preferences or {}
  log.info(string.format("[%s] learning mode on for %ds -> '%s' / '%s': press a remote button",
    device.label, LEARN_TIMEOUT,
    store.normalize_name(prefs.learnRemote) or DEFAULT_REMOTE_NAME,
    fixed_name or store.normalize_name(prefs.learnCommand) or "(auto name)"))
end

local function describe_dps(dps)
  local parts = {}
  for k, v in pairs(dps) do
    if k == ir.DP_CONTROL and type(v) == "string" then
      local c = v:match('"control"%s*:%s*"([^"]+)"')
      parts[#parts + 1] = string.format("%s=%s", k, c or ("<" .. #v .. " chars>"))
    elseif type(v) == "string" then
      parts[#parts + 1] = string.format("%s=<%d chars>", k, #v)
    else
      parts[#parts + 1] = string.format("%s=%s", k, tostring(v))
    end
  end
  table.sort(parts)
  return table.concat(parts, ", ")
end

function handle_dps(driver, device, dps)
  -- learned codes are logged by length only; the payload itself is never printed
  log.info(string.format("[%s] DP report: %s%s", device.label, describe_dps(dps),
    is_learning(device) and " (learning)" or ""))
  local code = ir.learned_code(dps)
  if not code then return end
  if not is_learning(device) then
    log.debug(string.format("[%s] ignoring DP %s report outside learning mode", device.label, ir.DP_LEARNED))
    return
  end
  local info, err = ir.inspect_code(code)
  if not info then
    -- Short/garbled captures (repeat frames, noise) must not end the session:
    -- re-arm the hub and keep waiting until the learning timeout.
    log.warn(string.format("[%s] ignored learned code: %s; still learning, press the button again (short press)",
      device.label, err))
    local conn = device:get_field(F_CONN)
    if conn then conn:send_dps(ir.study_start_dps()) end
    return
  end
  finish_learning(driver, device, code)
end

----------------------------------------------------------------------------
-- capability handlers
----------------------------------------------------------------------------

local function handle_switch_on(driver, device)
  if is_child(device) then return end
  start_learning(driver, device)
end

local function handle_switch_off(driver, device)
  if is_child(device) then return end
  if is_learning(device) then
    finish_learning(driver, device, nil, "cancelled by user")
  else
    device:emit_event(capabilities.switch.switch.off())
  end
end

local function handle_refresh(driver, device)
  if is_child(device) then return end
  local conn = device:get_field(F_CONN)
  if conn and conn.connected then
    conn:heartbeat()
  else
    cancel_timer(device, F_RECONNECT)
    device:set_field(F_RECONNECT_ATTEMPT, 0)
    connect(driver, device)
  end
end

--- Send a stored command through the parent hub. Returns true on delivery to the hub.
local function transmit(driver, child, parent, cmd)
  if is_learning(parent) then
    log.warn(string.format("[%s] hub is in learning mode; transmit skipped", child.label))
    return false
  end
  local conn, err = connect(driver, parent)
  if not conn then
    log.warn(string.format("[%s] transmit failed, hub offline: %s", child.label, tostring(err)))
    return false
  end
  local ok, serr = conn:send_dps(ir.send_dps(cmd.payload))
  if not ok then
    log.warn(string.format("[%s] transmit failed: %s", child.label, tostring(serr)))
    return false
  end
  -- The hub only ACKs delivery; whether the appliance reacted is unknown.
  log.info(string.format("[%s] '%s' (%s) sent to hub", child.label, cmd.name, cmd.id))
  return true
end

--- Send the command stored under a fixed key's name.
local function transmit_fixed(driver, device, key)
  if not key then return end
  local parent = device:get_parent_device()
  if not parent then return end
  local cmd = store.find_command(parent, device.parent_assigned_child_key, key.name)
  if not cmd then
    log.warn(string.format("[%s] '%s' is not learned yet: pick '%s' in the controller's 고정 키 학습 list",
      device.label, key.name, key.name))
    return
  end
  transmit(driver, device, parent, cmd)
end

local function handle_set_mode(driver, device, command)
  local component = command.component or "main"
  local name = command.args and command.args.mode

  -- controller: "고정 키 학습" list
  if not is_child(device) then
    if component ~= "learnKey" then return end
    local key = fixed.by_name[name]
    if key then start_learning(driver, device, key.name) else set_learn_key_state(device, nil) end
    return
  end

  if not is_remote_child(device) then return end
  local parent = device:get_parent_device()
  if not parent then return end

  -- remote: pick the command to rename (no transmit)
  if component == "editTarget" then
    if name and name ~= NO_CUSTOM then device:set_field(F_EDIT_TARGET, name, { persist = true }) end
    publish_commands(parent, device)
    return
  end

  -- remote: command list -> transmit
  local cmd = store.find_command(parent, device.parent_assigned_child_key, name)
  if not cmd then
    log.warn(string.format("[%s] unknown command '%s'", device.label, tostring(name)))
    publish_commands(parent, device)
    return
  end
  if transmit(driver, device, parent, cmd) then
    device:emit_event(capabilities.mode.mode(cmd.name, { state_change = true }))
  end
end

local function handle_push(driver, device, command)
  if not is_child(device) then return end
  local component = command and command.component or "main"

  if is_remote_child(device) then
    return transmit_fixed(driver, device, fixed.by_button[component])
  end

  -- legacy v1 child (one device per command)
  local parent = device:get_parent_device()
  if not parent then return end
  local cmd = store.get(parent, device.parent_assigned_child_key)
  if not cmd then
    log.warn(string.format("[%s] no stored IR code for %s", device.label, device.parent_assigned_child_key))
    return
  end
  transmit(driver, device, parent, cmd)
end

local function handle_send_key(driver, device, command)
  if not is_remote_child(device) then return end
  transmit_fixed(driver, device, fixed.by_keypad[command.args and command.args.keyCode])
end

local function handle_channel(direction)
  return function(driver, device)
    if not is_remote_child(device) then return end
    transmit_fixed(driver, device, fixed.by_channel[direction])
  end
end

--- Check a rename of a custom command; fixed-key commands keep their names.
local function rename_allowed(from, to)
  if fixed.is_fixed_name(from) then return nil, "fixed key commands cannot be renamed" end
  if fixed.is_fixed_name(to) then return nil, "'" .. to .. "' is reserved for a fixed key" end
  return true
end

-- Remote: "새 이름" text field renames the command picked in "편집할 명령".
local function handle_set_text(driver, device, command)
  if not is_remote_child(device) then return end
  local parent = device:get_parent_device()
  if not parent then return end
  local from = device:get_field(F_EDIT_TARGET)
  local to = store.normalize_name(command.args and command.args.value)
  if from and to and from ~= NO_CUSTOM then
    local ok, err = rename_allowed(from, to)
    if ok then ok, err = store.rename_command(parent, device.parent_assigned_child_key, from, to) end
    if ok then
      device:set_field(F_EDIT_TARGET, to, { persist = true })
      log.info(string.format("[%s] renamed command '%s' -> '%s'", device.label, from, to))
    else
      log.warn(string.format("[%s] rename '%s' -> '%s' failed: %s", device.label, from, tostring(to), err))
    end
  end
  publish_commands(parent, device)
  -- an attribute cannot be empty: a single space clears the field
  if text_cap then emit_on(device, "editName", text_cap.text(" ", { state_change = true })) end
end

----------------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------------

local function child_init(driver, device)
  local parent = device:get_parent_device()
  if not parent then return end
  local conn = parent:get_field(F_CONN)
  if conn and conn.connected then device:online() else device:offline() end
  if is_remote_child(device) then
    publish_commands(parent, device)
    if device:get_latest_state("main", capabilities.mode.ID, capabilities.mode.mode.NAME) == nil then
      device:emit_event(capabilities.mode.mode(IDLE_MODE))
    end
    if text_cap then emit_on(device, "editName", text_cap.text(" ", HIDDEN)) end
    emit_on(device, "volume", capabilities.tvChannel.tvChannel(" ", HIDDEN))
  elseif not store.get(parent, device.parent_assigned_child_key) then
    log.warn(string.format("[%s] has no stored IR code; delete it and re-learn", device.label))
  end
end

local function device_added(driver, device)
  if is_child(device) then return child_init(driver, device) end
  device:emit_event(capabilities.switch.switch.off())
end

local function device_init(driver, device)
  if is_child(device) then return child_init(driver, device) end
  device:set_field(F_LEARN_TIMER, nil)
  device:emit_event(capabilities.switch.switch.off())
  emit_on(device, "learnKey", capabilities.mode.supportedModes(fixed.names, HIDDEN))
  set_learn_key_state(device, nil)
  connect(driver, device)
end

local function child_info_changed(driver, device, args)
  if not is_remote_child(device) then return end
  local parent = device:get_parent_device()
  if not parent then return end
  if device.label then
    store.rename_remote(parent, device.parent_assigned_child_key, device.label)
  end
  local old = (args and args.old_st_store and args.old_st_store.preferences) or {}
  local prefs = device.preferences or {}
  local from, to = store.normalize_name(prefs.renameFrom), store.normalize_name(prefs.renameTo)
  if from and to and (from ~= store.normalize_name(old.renameFrom) or to ~= store.normalize_name(old.renameTo)) then
    local ok, rerr = rename_allowed(from, to)
    if ok then ok, rerr = store.rename_command(parent, device.parent_assigned_child_key, from, to) end
    if ok then
      log.info(string.format("[%s] renamed command '%s' -> '%s'", device.label, from, to))
    else
      log.warn(string.format("[%s] rename '%s' -> '%s' failed: %s", device.label, from, to, rerr))
    end
    publish_commands(parent, device)
  end
  local del = store.normalize_name(prefs.deleteCommand)
  if del and del ~= store.normalize_name(old.deleteCommand) then
    if store.delete_command(parent, device.parent_assigned_child_key, del) then
      log.info(string.format("[%s] deleted command '%s'", device.label, del))
    else
      log.warn(string.format("[%s] no command named '%s' to delete", device.label, del))
    end
    publish_commands(parent, device)
  end
end

local function device_info_changed(driver, device, event, args)
  if is_child(device) then return child_info_changed(driver, device, args) end
  local old = (args and args.old_st_store and args.old_st_store.preferences) or {}
  local new = device.preferences or {}
  if old.ipAddress ~= new.ipAddress or old.tcpPort ~= new.tcpPort
      or old.deviceId ~= new.deviceId or old.localKey ~= new.localKey then
    log.info(string.format("[%s] connection settings changed; reconnecting", device.label))
    teardown(device)
    cancel_timer(device, F_RECONNECT)
    device:set_field(F_RECONNECT_ATTEMPT, 0)
    connect(driver, device)
  end
end

local function device_removed(driver, device)
  if is_child(device) then
    local parent = device:get_parent_device()
    if not parent then return end
    if is_remote_child(device) then
      store.delete_remote(parent, device.parent_assigned_child_key)
      log.info(string.format("[%s] remote and its commands deleted", device.label))
    else
      store.delete(parent, device.parent_assigned_child_key)
    end
    return
  end
  cancel_timer(device, F_LEARN_TIMER)
  cancel_timer(device, F_RECONNECT)
  teardown(device)
end

----------------------------------------------------------------------------
-- discovery: manual registration (spec 4.2). Creates one unconfigured hub
-- device; the user then enters IP / Device ID / Local Key in its settings.
----------------------------------------------------------------------------

local function handle_discovery(driver, opts, should_continue)
  for _, d in ipairs(driver:get_devices()) do
    if not is_child(d) and not read_config(d) then
      log.info("An unconfigured Tuya IR hub already exists; finish its settings first.")
      return
    end
  end
  driver:try_create_device({
    type = "LAN",
    device_network_id = string.format("tuya-ir-%d-%04d", os.time(), math.random(0, 9999)),
    label = "Tuya IR 컨트롤러",
    profile = "tuya-ir-controller.v1",
    manufacturer = "Tuya",
    model = "Smart IR (wnykq)",
    vendor_provided_label = "Tuya Smart IR",
  })
end

local driver = Driver("tuya-ir-wifi-controller", {
  discovery = handle_discovery,
  lifecycle_handlers = {
    added = device_added,
    init = device_init,
    infoChanged = device_info_changed,
    removed = device_removed,
  },
  capability_handlers = {
    [capabilities.switch.ID] = {
      [capabilities.switch.commands.on.NAME] = handle_switch_on,
      [capabilities.switch.commands.off.NAME] = handle_switch_off,
    },
    [capabilities.refresh.ID] = {
      [capabilities.refresh.commands.refresh.NAME] = handle_refresh,
    },
    [capabilities.mode.ID] = {
      [capabilities.mode.commands.setMode.NAME] = handle_set_mode,
    },
    [capabilities.momentary.ID] = {
      [capabilities.momentary.commands.push.NAME] = handle_push,
    },
    [capabilities.keypadInput.ID] = {
      [capabilities.keypadInput.commands.sendKey.NAME] = handle_send_key,
    },
    [capabilities.tvChannel.ID] = {
      [capabilities.tvChannel.commands.channelUp.NAME] = handle_channel("up"),
      [capabilities.tvChannel.commands.channelDown.NAME] = handle_channel("down"),
    },
    [TEXT_CAP_ID] = {
      setText = handle_set_text,
    },
  },
})

log.info("Tuya Smart IR driver v" .. DRIVER_VERSION)
driver:run()
