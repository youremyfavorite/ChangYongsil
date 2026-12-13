-- Per-hub persistent IR storage: remotes (target appliances) and their commands.
--
--   remotes  = { { id = "rc-1", name = "프로젝터" }, ... }
--   commands = { { id = "ir-3", remote = "rc-1", name = "전원", payload = "<base64>", created_at = 0 }, ... }
--
-- Each remote is shown as one child device (parent_assigned_child_key = remote id)
-- whose command list is the remote's command names.
-- Commands with remote == nil come from the v1 layout (one child per command)
-- and stay addressable by id until their child device is deleted.
-- Keep writes infrequent: SmartThings persistent storage is flash-backed.
local M = {}

local STORE_KEY = "tuya_ir_store_v2"
local LEGACY_KEY = "tuya_ir_commands_v1"
local CMD_SEQ_KEY = "tuya_ir_command_seq_v1"
local RC_SEQ_KEY = "tuya_ir_remote_seq_v1"

M.MAX_COMMANDS = 60
M.MAX_REMOTES = 10
M.MAX_NAME_LENGTH = 32

local function copy(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do out[k] = copy(v) end
  return out
end

local function load(device)
  local data = device:get_field(STORE_KEY)
  if type(data) ~= "table" then
    data = { remotes = {}, commands = {} }
    -- one-time migration of the v1 list (one child device per command)
    for _, c in ipairs(device:get_field(LEGACY_KEY) or {}) do
      data.commands[#data.commands + 1] = {
        id = c.id, name = c.name, payload = c.payload, created_at = c.created_at,
      }
    end
  end
  data.remotes = data.remotes or {}
  data.commands = data.commands or {}
  return copy(data)
end

local function save(device, data)
  device:set_field(STORE_KEY, data, { persist = true })
end

local function next_seq(device, key, prefix, taken)
  local n = (device:get_field(key) or 0) + 1
  while taken[prefix .. n] do n = n + 1 end
  device:set_field(key, n, { persist = true })
  return prefix .. n
end

function M.normalize_name(name)
  if type(name) ~= "string" then return nil end
  name = name:gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then return nil end
  if utf8.len(name) and utf8.len(name) > M.MAX_NAME_LENGTH then
    name = name:sub(1, utf8.offset(name, M.MAX_NAME_LENGTH + 1) - 1)
  end
  return name
end

----------------------------------------------------------------------------
-- remotes
----------------------------------------------------------------------------

function M.list_remotes(device)
  return load(device).remotes
end

function M.get_remote(device, remote_id)
  for _, r in ipairs(load(device).remotes) do
    if r.id == remote_id then return r end
  end
  return nil
end

function M.find_remote_by_name(device, name)
  name = M.normalize_name(name)
  if not name then return nil end
  for _, r in ipairs(load(device).remotes) do
    if r.name == name then return r end
  end
  return nil
end

--- Create a remote. Returns remote or nil, err.
function M.add_remote(device, name)
  name = M.normalize_name(name)
  if not name then return nil, "remote name is empty" end
  local data = load(device)
  for _, r in ipairs(data.remotes) do
    if r.name == name then return r end
  end
  if #data.remotes >= M.MAX_REMOTES then
    return nil, string.format("remote limit reached (%d)", M.MAX_REMOTES)
  end
  local taken = {}
  for _, r in ipairs(data.remotes) do taken[r.id] = true end
  local remote = { id = next_seq(device, RC_SEQ_KEY, "rc-", taken), name = name }
  data.remotes[#data.remotes + 1] = remote
  save(device, data)
  return remote
end

function M.rename_remote(device, remote_id, name)
  name = M.normalize_name(name)
  if not name then return false end
  local data = load(device)
  for _, r in ipairs(data.remotes) do
    if r.id == remote_id then
      if r.name == name then return true end
      r.name = name
      save(device, data)
      return true
    end
  end
  return false
end

--- Delete a remote and all of its commands.
function M.delete_remote(device, remote_id)
  local data = load(device)
  local remotes, commands, found = {}, {}, false
  for _, r in ipairs(data.remotes) do
    if r.id == remote_id then found = true else remotes[#remotes + 1] = r end
  end
  for _, c in ipairs(data.commands) do
    if c.remote ~= remote_id then commands[#commands + 1] = c end
  end
  if found then
    data.remotes, data.commands = remotes, commands
    save(device, data)
  end
  return found
end

----------------------------------------------------------------------------
-- commands
----------------------------------------------------------------------------

--- Commands of one remote, in learning order.
function M.commands_for(device, remote_id)
  local out = {}
  for _, c in ipairs(load(device).commands) do
    if c.remote == remote_id then out[#out + 1] = c end
  end
  return out
end

function M.command_names(device, remote_id)
  local names = {}
  for i, c in ipairs(M.commands_for(device, remote_id)) do names[i] = c.name end
  return names
end

function M.find_command(device, remote_id, name)
  name = M.normalize_name(name)
  for _, c in ipairs(load(device).commands) do
    if c.remote == remote_id and c.name == name then return c end
  end
  return nil
end

--- Insert or replace (same remote + name) a learned command.
-- Returns command, replaced(bool)  or nil, err.
function M.put_command(device, remote_id, name, payload)
  name = M.normalize_name(name)
  if not name then return nil, "command name is empty" end
  if type(payload) ~= "string" or payload == "" then return nil, "payload is empty" end
  local data = load(device)
  local remote_ok = false
  for _, r in ipairs(data.remotes) do if r.id == remote_id then remote_ok = true end end
  if not remote_ok then return nil, "unknown remote " .. tostring(remote_id) end

  for _, c in ipairs(data.commands) do
    if c.remote == remote_id and c.name == name then
      c.payload = payload
      c.created_at = os.time()
      save(device, data)
      return copy(c), true
    end
  end
  if #data.commands >= M.MAX_COMMANDS then
    return nil, string.format("command limit reached (%d)", M.MAX_COMMANDS)
  end
  local taken = {}
  for _, c in ipairs(data.commands) do taken[c.id] = true end
  local cmd = { id = next_seq(device, CMD_SEQ_KEY, "ir-", taken), remote = remote_id,
                name = name, payload = payload, created_at = os.time() }
  data.commands[#data.commands + 1] = cmd
  save(device, data)
  return copy(cmd), false
end

--- Rename a command of one remote. Returns true or nil, err.
function M.rename_command(device, remote_id, from, to)
  from, to = M.normalize_name(from), M.normalize_name(to)
  if not from or not to then return nil, "name is empty" end
  if from == to then return true end
  local data = load(device)
  local target
  for _, c in ipairs(data.commands) do
    if c.remote == remote_id then
      if c.name == to then return nil, "a command named '" .. to .. "' already exists" end
      if c.name == from then target = c end
    end
  end
  if not target then return nil, "no command named '" .. from .. "'" end
  target.name = to
  save(device, data)
  return true
end

function M.delete_command(device, remote_id, name)
  name = M.normalize_name(name)
  local data = load(device)
  local kept, found = {}, false
  for _, c in ipairs(data.commands) do
    if c.remote == remote_id and c.name == name then found = true else kept[#kept + 1] = c end
  end
  if found then
    data.commands = kept
    save(device, data)
  end
  return found
end

--- Next default name ("명령 N") not used by the remote yet.
function M.default_command_name(device, remote_id)
  local used = {}
  for _, c in ipairs(M.commands_for(device, remote_id)) do used[c.name] = true end
  local n = 1
  while used["명령 " .. n] do n = n + 1 end
  return "명령 " .. n
end

----------------------------------------------------------------------------
-- legacy v1 commands (one child device per command, key = command id)
----------------------------------------------------------------------------

function M.get(device, command_id)
  for _, c in ipairs(load(device).commands) do
    if c.id == command_id then return c end
  end
  return nil
end

function M.delete(device, command_id)
  local data = load(device)
  local kept, found = {}, false
  for _, c in ipairs(data.commands) do
    if c.id == command_id then found = true else kept[#kept + 1] = c end
  end
  if found then
    data.commands = kept
    save(device, data)
  end
  return found
end

return M
