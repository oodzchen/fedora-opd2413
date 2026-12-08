-- SPDX-License-Identifier: BSD-3-Clause
--
-- WirePlumber hooks integrating Android-style Bluetooth audio connect/disconnect
-- routing and speaker anti-leak protection via opd2413-bt-policy-core.

local cutils = require ("common-utils")
local PolicyCore = require ("opd2413-bt-policy-core")

local log = Log.open_topic ("s-opd2413-bt-audio")

local default_nodes = nil
local mpris = nil
local notifications = nil
local source_plugin = nil

local function get_source ()
  source_plugin = source_plugin or Plugin.find ("standard-event-source")
  return source_plugin
end

local function get_default_nodes ()
  default_nodes = default_nodes or Plugin.find ("default-nodes-api")
  return default_nodes
end

local function get_mpris ()
  mpris = mpris or Plugin.find ("mpris")
  return mpris
end

local function get_notifications ()
  notifications = notifications or Plugin.find ("notifications-api")
  return notifications
end

local function resolve_device_address (device_om, device_id)
  if not device_id or not device_om then
    return nil
  end
  local dev = device_om:lookup {
    Constraint { "bound-id", "=", tonumber (device_id), type = "gobject" },
  }
  if not dev then
    return nil
  end
  return dev.properties ["api.bluez5.address"]
end

local function count_linked_playback_streams (si_om, sink_si_id)
  local count = 0
  if not si_om or not sink_si_id then
    return 0
  end
  for silink in si_om:iterate { type = "SiLink" } do
    local lprops = silink.properties
    if lprops:get_int ("in.item.id") == sink_si_id then
      local out_id = lprops:get_int ("out.item.id")
      if out_id then
        local out_si = si_om:lookup {
          type = "SiLinkable",
          Constraint { "id", "=", out_id, type = "gobject" },
        }
        if out_si then
          local oprops = out_si.properties
          local mc = tostring (oprops ["media.class"] or "")
          if oprops ["item.node.type"] == "stream" and
              mc:find ("^Stream/Output") and
              not cutils.parseBool (oprops ["bluez5.loopback"]) then
            count = count + 1
          end
        end
      end
    end
  end
  return count
end

local actions = {
  set_default_sink = function (node_name)
    local dn = get_default_nodes ()
    if dn and node_name then
      dn:call ("set-default-configured-node-name", "Audio/Sink", node_name)
    end
  end,

  has_other_external_sink = function (exclude_node_id)
    local source = get_source ()
    if not source then
      return false
    end
    local si_om = source:call ("get-object-manager", "session-item")
    if not si_om then
      return false
    end
    for si in si_om:iterate {
      type = "SiLinkable",
      Constraint { "item.node.type", "=", "device" },
      Constraint { "item.node.direction", "=", "input" },
      Constraint { "media.type", "=", "Audio" },
    } do
      local nid = tonumber (si.properties ["node.id"])
      if nid ~= exclude_node_id and PolicyCore.is_external_audio_sink (si.properties) then
        return true
      end
    end
    return false
  end,

  is_device_alive_and_not_off = function (device_id)
    if device_id == nil then
      return false
    end
    local source = get_source ()
    if not source then
      return false
    end
    local device_om = source:call ("get-object-manager", "device")
    local dev = device_om and device_om:lookup {
      Constraint { "bound-id", "=", tonumber (device_id), type = "gobject" },
    }
    if not dev then
      return false
    end
    for p in dev:iterate_params ("Profile") do
      local profile = cutils.parseParam (p, "Profile")
      if profile and profile.name == "off" then
        return false
      end
    end
    return true
  end,

  mute_internal_speakers = function ()
    local source = get_source ()
    if not source then
      return false
    end
    local device_om = source:call ("get-object-manager", "device")
    if not device_om then
      return false
    end
    local muted_any = false
    for dev in device_om:iterate () do
      if PolicyCore.is_internal_speaker_device (dev.properties) then
        for p in dev:iterate_params ("Route") do
          local route = cutils.parseParam (p, "Route")
          if route and route.direction == "Output" and route.available ~= "no" then
            local rprops = route.props and route.props.properties
            local already_muted = rprops and rprops.mute == true
            if not already_muted then
              local param = Pod.Object {
                "Spa:Pod:Object:Param:Route", "Route",
                index = route.index,
                device = route.device,
                props = Pod.Object {
                  "Spa:Pod:Object:Param:Props", "Route",
                  mute = true,
                },
                save = false,
              }
              log:info (dev, "Auto-muting internal route " .. tostring (route.name))
              dev:set_param ("Route", param)
              muted_any = true
            end
          end
        end
      end
    end
    return muted_any
  end,

  pause_all_mpris = function (on_all_done)
    local mp = get_mpris ()
    if not mp then
      return 0, 0
    end
    local players = mp:call ("get-players")
    if not players or next (players) == nil then
      return 0, 0
    end

    local paused_count = 0
    local pending = 0
    for _, player in ipairs (players) do
      local bus_name = player ["name"]
      if bus_name then
        paused_count = paused_count + 1
        local op = mp:call ("pause", bus_name)
        if op and op ["result"] == 0 then
          pending = pending + 1
          op:connect ("notify::result", function ()
            if pending > 0 then
              pending = pending - 1
            end
            if pending == 0 and on_all_done then
              on_all_done ()
            end
          end)
        end
      end
    end
    return paused_count, pending
  end,

  notify = function (title, body)
    local n = get_notifications ()
    if n then
      n:call ("send", title, body)
    end
  end,

  schedule_timer = function (ms, cb)
    return Core.timeout_add (ms, function ()
      cb ()
      return false
    end)
  end,

  cancel_timer = function (handle)
    if handle then
      handle:destroy ()
    end
  end,

  trigger_rescan = function ()
    local source = get_source ()
    if source then
      source:call ("push-event", "rescan-for-linking", nil, nil)
    end
  end,

  log_info = function (msg)
    log:info (msg)
  end,

  log_debug = function (msg)
    log:debug (msg)
  end,
}

local policy = PolicyCore.new (actions)

SimpleEventHook {
  name = "opd2413/bt-device-added",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "device-added" },
      Constraint { "device.api", "=", "bluez5" },
    },
  },
  execute = function (event)
    local dev = event:get_subject ()
    policy:on_bt_device_added (dev ["bound-id"], {
      address = dev.properties ["api.bluez5.address"],
      description = dev.properties ["device.description"] or dev.properties ["device.alias"],
    })
  end,
}:register ()

SimpleEventHook {
  name = "opd2413/bt-device-removed",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "device-removed" },
      Constraint { "device.api", "=", "bluez5" },
    },
  },
  execute = function (event)
    local dev = event:get_subject ()
    policy:on_bt_device_removed (dev ["bound-id"])
  end,
}:register ()

SimpleEventHook {
  name = "opd2413/bt-device-profile-changed",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "device-params-changed" },
      Constraint { "event.subject.param-id", "=", "Profile" },
      Constraint { "device.api", "=", "bluez5" },
    },
  },
  execute = function (event)
    local dev = event:get_subject ()
    local profile_name = nil
    for p in dev:iterate_params ("Profile") do
      local profile = cutils.parseParam (p, "Profile")
      if profile and profile.name then
        profile_name = profile.name
        break
      end
    end
    if profile_name then
      policy:on_bt_device_profile_changed (dev ["bound-id"], profile_name)
    end
  end,
}:register ()

SimpleEventHook {
  name = "opd2413/bt-default-sink-changed",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "metadata-changed" },
      Constraint { "metadata.name", "=", "default" },
      Constraint { "event.subject.key", "=", "default.audio.sink" },
    },
  },
  execute = function (event)
    local eprops = event:get_properties ()
    local raw = eprops ["event.subject.value"]
    local sink_name = nil
    if raw and raw ~= "" then
      local parsed = Json.Raw (raw):parse ()
      if type (parsed) == "table" then
        sink_name = parsed.name
      end
    end
    local node_id = nil
    if sink_name then
      local dn = get_default_nodes ()
      if dn then
        local id = dn:call ("get-default-node", "Audio/Sink")
        if id and id ~= 4294967295 then
          node_id = id
        end
      end
    end
    policy:on_default_sink_changed (node_id, sink_name)
  end,
}:register ()

SimpleEventHook {
  name = "opd2413/bt-sink-state-changed",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "node-state-changed" },
      Constraint { "media.class", "matches", "Audio/Sink" },
      Constraint { "device.api", "=", "bluez5" },
    },
  },
  execute = function (event)
    local node = event:get_subject ()
    local new_state = event:get_properties () ["event.subject.new-state"]
    policy:on_bt_sink_state_changed (node ["bound-id"], new_state)
  end,
}:register ()

SimpleEventHook {
  name = "opd2413/bt-sink-added",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "session-item-added" },
      Constraint { "item.node.type", "=", "device" },
      Constraint { "item.node.direction", "=", "input" },
      Constraint { "media.type", "=", "Audio" },
      Constraint { "device.api", "=", "bluez5" },
    },
  },
  execute = function (event)
    local si = event:get_subject ()
    local source = event:get_source ()
    local sprops = si.properties
    local node = si:get_associated_proxy ("node")
    local nprops = node and node.properties or sprops
    local device_id = tonumber (sprops ["device.id"] or nprops ["device.id"])
    local device_om = source and source:call ("get-object-manager", "device") or nil
    local address = sprops ["api.bluez5.address"] or nprops ["api.bluez5.address"]
      or resolve_device_address (device_om, device_id)

    policy:on_bt_sink_added ({
      node_id = tonumber (sprops ["node.id"]),
      node_name = sprops ["node.name"] or nprops ["node.name"],
      device_id = device_id,
      address = address,
      description = sprops ["node.description"] or nprops ["node.description"],
    })
  end,
}:register ()

SimpleEventHook {
  name = "opd2413/bt-sink-removed",
  before = "linking/linkable-removed",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "session-item-removed" },
      Constraint { "item.node.type", "=", "device" },
      Constraint { "item.node.direction", "=", "input" },
      Constraint { "media.type", "=", "Audio" },
      Constraint { "device.api", "=", "bluez5" },
    },
  },
  execute = function (event)
    local si = event:get_subject ()
    local source = event:get_source ()
    local sprops = si.properties
    local node_id = tonumber (sprops ["node.id"])
    local device_id = tonumber (sprops ["device.id"])
    local si_om = source and source:call ("get-object-manager", "session-item") or nil
    local device_om = source and source:call ("get-object-manager", "device") or nil
    local address = sprops ["api.bluez5.address"] or resolve_device_address (device_om, device_id)

    local linked_count = count_linked_playback_streams (si_om, si.id)

    local current_default_id = nil
    local current_default_name = nil
    local dn = get_default_nodes ()
    if dn then
      local def_id = dn:call ("get-default-node", "Audio/Sink")
      if def_id and def_id ~= 4294967295 then
        current_default_id = def_id
        local node_om = source and source:call ("get-object-manager", "node") or nil
        local def_node = node_om and node_om:lookup {
          Constraint { "bound-id", "=", def_id, type = "gobject" },
        }
        if def_node then
          current_default_name = def_node.properties ["node.name"]
        end
      end
    end

    policy:on_bt_sink_removed ({
      node_id = node_id,
      node_name = sprops ["node.name"],
      device_id = device_id,
      address = address,
      description = sprops ["node.description"],
      linked_playback_count = linked_count,
      current_default_id = current_default_id,
      current_default_name = current_default_name,
    })
  end,
}:register ()

SimpleEventHook {
  name = "opd2413/bt-hold-rescan",
  before = "linking/rescan",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "rescan-for-linking" },
    },
  },
  execute = function (event)
    if policy:is_linking_held () then
      policy:mark_rescan_deferred ()
      event:stop_processing ()
    end
  end,
}:register ()

SimpleEventHook {
  name = "opd2413/bt-hold-select-target",
  before = {
    "linking/find-media-role-target",
    "linking/find-defined-target",
    "linking/prepare-link",
  },
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "select-target" },
    },
  },
  execute = function (event)
    if not policy:is_linking_held () then
      return
    end
    local si = event:get_subject ()
    local sprops = si and si.properties
    if sprops and
        sprops ["item.node.type"] == "stream" and
        sprops ["item.node.direction"] == "output" and
        sprops ["media.type"] == "Audio" then
      policy:mark_rescan_deferred ()
      event:stop_processing ()
    end
  end,
}:register ()
