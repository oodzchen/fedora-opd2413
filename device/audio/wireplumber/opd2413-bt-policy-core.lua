-- SPDX-License-Identifier: BSD-3-Clause
--
-- Pure state machine for Android-style Bluetooth audio connect/disconnect
-- routing and anti-speaker-leak protection. Has zero WirePlumber global
-- dependencies so it can be unit-tested offline.

local M = {}

local DEFAULT_OPTS = {
  profile_switch_grace_ms = 1200,
  mpris_pause_timeout_ms = 800,
  post_pause_settle_ms = 300,
}

--- Return true when the ALSA card is the tablet's built-in speaker device.
function M.is_internal_speaker_device(dev_props)
  if not dev_props then
    return false
  end
  if dev_props["device.api"] ~= "alsa" then
    return false
  end
  local name = dev_props["device.name"] or ""
  local bus = dev_props["device.bus"]
  if name == "alsa_card.platform-sound" then
    return true
  end
  if bus == "platform" or bus == "pci" then
    return true
  end
  if bus ~= "usb" and not name:match("^alsa_card%.usb") then
    return true
  end
  return false
end

--- Return true when an audio sink node is an external output (Bluetooth or USB/external ALSA).
function M.is_external_audio_sink(node_props)
  if not node_props then
    return false
  end
  local node_name = node_props["node.name"] or ""
  if node_name == "auto_null" or node_name:match("^raop_sink%.") then
    return false
  end
  local api = node_props["device.api"]
  if api == "bluez5" then
    return true
  end
  if api == "alsa" then
    if node_name:match("^alsa_output%.platform%-sound%.") then
      return false
    end
    local bus = node_props["device.bus"]
    if bus == "platform" or bus == "pci" then
      return false
    end
    return true
  end
  return false
end

local function make_dev_key(device_id, address, node_name)
  if device_id ~= nil then
    return "id:" .. tostring(device_id)
  end
  if address ~= nil and address ~= "" then
    return "addr:" .. tostring(address)
  end
  return "node:" .. tostring(node_name or "")
end

--- Create a new policy state machine instance.
function M.new(actions, opts)
  assert(type(actions) == "table", "actions table is required")
  opts = opts or {}

  local cfg = {
    profile_switch_grace_ms = opts.profile_switch_grace_ms or DEFAULT_OPTS.profile_switch_grace_ms,
    mpris_pause_timeout_ms = opts.mpris_pause_timeout_ms or DEFAULT_OPTS.mpris_pause_timeout_ms,
    post_pause_settle_ms = opts.post_pause_settle_ms or DEFAULT_OPTS.post_pause_settle_ms,
  }

  local self = {
    actions = actions,
    cfg = cfg,
    bt_devices = {},
    bt_sinks = {},
    default_sink_id = nil,
    default_sink_name = nil,
    last_default_bt_device_id = nil,
    last_default_bt_address = nil,
    pending_disconnect = nil,
    grace_timer = nil,
    pause_timer = nil,
    settle_timer = nil,
    linking_hold = false,
    rescan_deferred = false,
  }

  local function log_info(msg)
    if self.actions.log_info then
      self.actions.log_info(msg)
    end
  end

  local function log_debug(msg)
    if self.actions.log_debug then
      self.actions.log_debug(msg)
    end
  end

  local function cancel_timer_field(field)
    local handle = self[field]
    if handle ~= nil then
      self[field] = nil
      self.actions.cancel_timer(handle)
    end
  end

  local function clear_hold_and_timers()
    cancel_timer_field("grace_timer")
    cancel_timer_field("pause_timer")
    cancel_timer_field("settle_timer")
    self.linking_hold = false
  end

  local function release_hold()
    cancel_timer_field("pause_timer")
    cancel_timer_field("settle_timer")
    if not self.linking_hold and not self.rescan_deferred then
      return
    end
    self.linking_hold = false
    if self.rescan_deferred then
      self.rescan_deferred = false
      log_debug("releasing linking hold and triggering deferred rescan")
      self.actions.trigger_rescan()
    else
      log_debug("releasing linking hold")
    end
  end

  local function ensure_device_entry(device_id, address, description)
    local key = make_dev_key(device_id, address, nil)
    local dev = self.bt_devices[key]
    if not dev and address and address ~= "" then
      -- Reuse address-keyed entry if device_id was unavailable earlier.
      for k, existing in pairs(self.bt_devices) do
        if existing.address == address then
          dev = existing
          if device_id ~= nil and k ~= key then
            self.bt_devices[key] = dev
            self.bt_devices[k] = nil
          end
          break
        end
      end
    end
    if not dev then
      dev = {
        device_id = device_id,
        address = address,
        description = description,
        has_seen_sink = false,
      }
      self.bt_devices[key] = dev
    else
      if device_id ~= nil then
        dev.device_id = device_id
      end
      if address ~= nil and address ~= "" then
        dev.address = address
      end
      if description ~= nil and description ~= "" then
        dev.description = description
      end
    end
    return dev, key
  end

  local function matches_pending(pending, device_id, address)
    if not pending then
      return false
    end
    if pending.device_id ~= nil and device_id ~= nil and pending.device_id == device_id then
      return true
    end
    if pending.address ~= nil and pending.address ~= "" and address ~= nil and address ~= "" then
      return pending.address == address
    end
    return false
  end

  local function confirm_disconnect()
    local pending = self.pending_disconnect
    if not pending then
      return
    end
    self.pending_disconnect = nil
    cancel_timer_field("grace_timer")

    -- Re-check in case another Bluetooth or USB sink arrived during the grace window.
    if self.actions.has_other_external_sink(nil) then
      log_info("another external sink became available; skipping speaker mute and MPRIS pause")
      release_hold()
      return
    end

    -- Step 1: Mute internal ALSA speaker routes BEFORE releasing any stream links.
    local muted_any = self.actions.mute_internal_speakers() and true or false
    log_info("confirmed BT disconnect; muted_internal_speakers=" .. tostring(muted_any))

    -- Step 2: Pause all MPRIS players (Android ACTION_AUDIO_BECOMING_NOISY).
    local done_called = false
    local function on_all_done()
      if done_called then
        return
      end
      done_called = true
      cancel_timer_field("pause_timer")
      if self.linking_hold then
        self.settle_timer = self.actions.schedule_timer(self.cfg.post_pause_settle_ms, release_hold)
      end
    end

    local paused_count, pending_ops = self.actions.pause_all_mpris(on_all_done)
    paused_count = paused_count or 0
    pending_ops = pending_ops or 0

    if pending_ops > 0 then
      self.pause_timer = self.actions.schedule_timer(self.cfg.mpris_pause_timeout_ms, function()
        log_info("MPRIS pause timeout reached; releasing linking hold")
        done_called = true
        release_hold()
      end)
    elseif paused_count > 0 then
      self.settle_timer = self.actions.schedule_timer(self.cfg.post_pause_settle_ms, release_hold)
    else
      release_hold()
    end

    -- Step 3: Notify only when internal speakers were actually auto-muted.
    if muted_any and self.actions.notify then
      local title = "Bluetooth audio disconnected"
      local body
      if paused_count > 0 then
        body = "Media playback paused and speakers muted to prevent accidental audio output"
      else
        body = "Speakers muted to prevent accidental audio output"
      end
      self.actions.notify(title, body)
    end
  end

  function self:on_bt_device_added(device_id, info)
    info = info or {}
    ensure_device_entry(device_id, info.address, info.description)
  end

  function self:on_bt_device_removed(device_id)
    local key = make_dev_key(device_id, nil, nil)
    local dev = self.bt_devices[key]
    local address = dev and dev.address or nil
    self.bt_devices[key] = nil

    if self.pending_disconnect and matches_pending(self.pending_disconnect, device_id, address) then
      log_debug("BT device removed during grace window; confirming disconnect immediately")
      confirm_disconnect()
    end
  end

  function self:on_bt_device_profile_changed(device_id, profile_name)
    if profile_name ~= "off" then
      return
    end
    local key = make_dev_key(device_id, nil, nil)
    local dev = self.bt_devices[key]
    local address = dev and dev.address or nil
    if self.pending_disconnect and matches_pending(self.pending_disconnect, device_id, address) then
      log_debug("BT device profile switched to off; confirming disconnect immediately")
      confirm_disconnect()
    end
  end

  function self:on_default_sink_changed(node_id, node_name)
    self.default_sink_id = node_id
    self.default_sink_name = node_name

    local sink = (node_id ~= nil and self.bt_sinks[node_id]) or nil
    if not sink and node_name then
      for _, s in pairs(self.bt_sinks) do
        if s.node_name == node_name then
          sink = s
          break
        end
      end
    end

    if sink then
      self.last_default_bt_device_id = sink.device_id
      self.last_default_bt_address = sink.address
    elseif node_name and not node_name:match("^bluez_output%.") then
      self.last_default_bt_device_id = nil
      self.last_default_bt_address = nil
    end
  end

  function self:on_bt_sink_state_changed(node_id, new_state)
    local sink = self.bt_sinks[node_id]
    if sink then
      sink.state = new_state
    else
      self.bt_sinks[node_id] = {
        node_id = node_id,
        state = new_state,
      }
    end
  end

  function self:on_bt_sink_added(sink_info)
    local node_id = sink_info.node_id
    local node_name = sink_info.node_name
    local device_id = sink_info.device_id
    local address = sink_info.address
    local description = sink_info.description

    local prev_state = self.bt_sinks[node_id] and self.bt_sinks[node_id].state or nil
    self.bt_sinks[node_id] = {
      node_id = node_id,
      node_name = node_name,
      device_id = device_id,
      address = address,
      description = description,
      state = sink_info.state or prev_state or "idle",
    }

    local dev = ensure_device_entry(device_id, address, description)

    -- Case 4a: Profile switch / quick reconnect during pending disconnect grace window.
    if self.pending_disconnect and matches_pending(self.pending_disconnect, device_id, address) then
      local was_default = self.pending_disconnect.was_default
      self.pending_disconnect = nil
      clear_hold_and_timers()
      dev.has_seen_sink = true

      if was_default and node_name then
        log_info("BT profile switch / reconnect detected; keeping default sink on " .. node_name)
        self.actions.set_default_sink(node_name)
      end

      if self.rescan_deferred then
        self.rescan_deferred = false
        self.actions.trigger_rescan()
      end
      return
    end

    -- Case 4b: Newly connected Bluetooth audio device (most recently connected wins).
    if not dev.has_seen_sink then
      dev.has_seen_sink = true
      if self.linking_hold then
        clear_hold_and_timers()
        self.rescan_deferred = false
      end
      if node_name then
        log_info("new BT sink connected; setting default sink to " .. node_name)
        self.actions.set_default_sink(node_name)
      end
      return
    end

    -- Case 4c: Already-connected BT device recreated a sink outside grace window.
    local same_as_last_bt =
      (device_id ~= nil and self.last_default_bt_device_id == device_id) or
      (address ~= nil and address ~= "" and self.last_default_bt_address == address)
    if same_as_last_bt and node_name then
      log_debug("restoring default sink on BT device recreate: " .. node_name)
      self.actions.set_default_sink(node_name)
    end
  end

  function self:on_bt_sink_removed(sink_info)
    local node_id = sink_info.node_id
    local node_name = sink_info.node_name
    local device_id = sink_info.device_id
    local address = sink_info.address
    local description = sink_info.description

    local tracked = self.bt_sinks[node_id]
    self.bt_sinks[node_id] = nil

    device_id = device_id or (tracked and tracked.device_id)
    address = address or (tracked and tracked.address)
    description = description or (tracked and tracked.description)
    node_name = node_name or (tracked and tracked.node_name)

    local current_default_id = sink_info.current_default_id
    local current_default_name = sink_info.current_default_name

    local was_default =
      (current_default_id ~= nil and node_id ~= nil and current_default_id == node_id) or
      (current_default_name ~= nil and node_name ~= nil and current_default_name == node_name) or
      (self.default_sink_id ~= nil and node_id ~= nil and self.default_sink_id == node_id) or
      (self.default_sink_name ~= nil and node_name ~= nil and self.default_sink_name == node_name)

    local had_streams = (sink_info.linked_playback_count or 0) > 0
    local was_running = (tracked and tracked.state == "running") or false

    if not was_default and not had_streams and not was_running then
      log_debug("removed BT sink was not active/default; ignoring disconnect")
      return
    end

    if self.actions.has_other_external_sink(node_id) then
      log_info("another external sink is active; skipping disconnect protection")
      return
    end

    -- If an earlier disconnect is still pending for another device, flush it first.
    if self.pending_disconnect then
      confirm_disconnect()
    end

    self.linking_hold = true
    self.pending_disconnect = {
      device_id = device_id,
      address = address,
      description = description,
      was_default = was_default,
      had_streams = had_streams,
      was_running = was_running,
    }

    if not self.actions.is_device_alive_and_not_off(device_id) then
      log_debug("BT device already gone or off; confirming disconnect immediately")
      confirm_disconnect()
    else
      log_debug("BT device still present; waiting grace period for profile switch")
      self.grace_timer = self.actions.schedule_timer(self.cfg.profile_switch_grace_ms, confirm_disconnect)
    end
  end

  function self:is_linking_held()
    return self.linking_hold
  end

  function self:mark_rescan_deferred()
    self.rescan_deferred = true
  end

  return self
end

return M
