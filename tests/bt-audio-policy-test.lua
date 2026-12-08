-- SPDX-License-Identifier: BSD-3-Clause
--
-- Offline unit tests for opd2413-bt-policy-core.lua running under wpexec.

local PolicyCore = require ("opd2413-bt-policy-core")

local function fail (msg)
  error ("TEST FAILED: " .. tostring (msg), 2)
end

local function assert_eq (actual, expected, msg)
  if actual ~= expected then
    fail (string.format ("%s: expected %s, got %s",
      tostring (msg), tostring (expected), tostring (actual)))
  end
end

local function assert_true (val, msg)
  if not val then
    fail (tostring (msg) .. ": expected truthy, got " .. tostring (val))
  end
end

local function assert_false (val, msg)
  if val then
    fail (tostring (msg) .. ": expected falsy, got " .. tostring (val))
  end
end

-- Deterministic fake clock harness.
local function new_harness (initial_state)
  initial_state = initial_state or {}
  local now_ms = 0
  local next_timer_id = 0
  local timers = {}
  local calls = {}

  local state = {
    default_sinks = {},
    mute_calls = 0,
    pause_calls = 0,
    notifications = {},
    rescans = 0,
    speakers_already_muted = initial_state.speakers_already_muted or false,
    other_external_sink = initial_state.other_external_sink or false,
    device_alive = initial_state.device_alive or {},
    mpris_players = initial_state.mpris_players or {},
    mpris_auto_complete = (initial_state.mpris_auto_complete ~= false),
    pending_mpris_callbacks = {},
  }

  local actions = {
    set_default_sink = function (node_name)
      table.insert (calls, { fn = "set_default_sink", arg = node_name })
      table.insert (state.default_sinks, node_name)
    end,
    has_other_external_sink = function (_exclude_node_id)
      return state.other_external_sink
    end,
    is_device_alive_and_not_off = function (device_id)
      return state.device_alive[device_id] == true
    end,
    mute_internal_speakers = function ()
      table.insert (calls, { fn = "mute_internal_speakers" })
      state.mute_calls = state.mute_calls + 1
      if state.speakers_already_muted then
        return false
      end
      state.speakers_already_muted = true
      return true
    end,
    pause_all_mpris = function (on_all_done)
      table.insert (calls, { fn = "pause_all_mpris" })
      state.pause_calls = state.pause_calls + 1
      local count = #state.mpris_players
      if count == 0 then
        return 0, 0
      end
      if state.mpris_auto_complete then
        -- Simulate async completion arriving after 20 ms.
        next_timer_id = next_timer_id + 1
        local tid = next_timer_id
        timers[tid] = {
          fire_at = now_ms + 20,
          cb = on_all_done,
          cancelled = false,
        }
      else
        table.insert (state.pending_mpris_callbacks, on_all_done)
      end
      return count, count
    end,
    notify = function (title, body)
      table.insert (calls, { fn = "notify", title = title, body = body })
      table.insert (state.notifications, { title = title, body = body })
    end,
    schedule_timer = function (ms, cb)
      next_timer_id = next_timer_id + 1
      local tid = next_timer_id
      timers[tid] = {
        fire_at = now_ms + ms,
        cb = cb,
        cancelled = false,
      }
      return tid
    end,
    cancel_timer = function (tid)
      if tid and timers[tid] then
        timers[tid].cancelled = true
        timers[tid] = nil
      end
    end,
    trigger_rescan = function ()
      table.insert (calls, { fn = "trigger_rescan" })
      state.rescans = state.rescans + 1
    end,
    log_info = function (_msg) end,
    log_debug = function (_msg) end,
  }

  local function advance_ms (delta_ms)
    local target = now_ms + delta_ms
    while true do
      local earliest_id = nil
      local earliest_t = nil
      for id, t in pairs (timers) do
        if not t.cancelled and t.fire_at <= target then
          if earliest_t == nil or t.fire_at < earliest_t or
             (t.fire_at == earliest_t and id < earliest_id) then
            earliest_t = t.fire_at
            earliest_id = id
          end
        end
      end
      if not earliest_id then
        break
      end
      local t = timers[earliest_id]
      timers[earliest_id] = nil
      now_ms = t.fire_at
      t.cb ()
    end
    now_ms = target
  end

  local policy = PolicyCore.new (actions)
  return {
    policy = policy,
    state = state,
    calls = calls,
    advance_ms = advance_ms,
  }
end

local passed = 0
local function run_test (name, fn)
  fn ()
  passed = passed + 1
  print (string.format ("PASS [%02d]: %s", passed, name))
end

-- 1. New BT earbuds connect even when Speakers was previously default.
run_test ("new BT earbuds auto-switch default sink over speakers", function ()
  local h = new_harness ({ device_alive = { [10] = true } })
  local p = h.policy
  p:on_default_sink_changed (76, "alsa_output.platform-sound.HiFi__Speaker__sink")
  p:on_bt_device_added (10, { address = "AA:BB:CC:DD:EE:FF", description = "Test Earbuds" })
  p:on_bt_sink_added ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
    description = "Test Earbuds",
  })
  assert_eq (#h.state.default_sinks, 1, "set_default_sink count")
  assert_eq (h.state.default_sinks[1], "bluez_output.AA_BB_CC_DD_EE_FF.1", "selected default sink")
end)

-- 2. Real BT disconnect while playing MPRIS media (device-removed immediate).
run_test ("disconnect playing MPRIS media mutes speakers BEFORE pausing and releases hold", function ()
  local h = new_harness ({
    device_alive = { [10] = true },
    mpris_players = { "org.mpris.MediaPlayer2.firefox" },
  })
  local p = h.policy
  p:on_bt_device_added (10, { address = "AA:BB:CC:DD:EE:FF", description = "Test Earbuds" })
  p:on_bt_sink_added ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
  })
  p:on_default_sink_changed (101, "bluez_output.AA_BB_CC_DD_EE_FF.1")
  p:on_bt_sink_state_changed (101, "running")

  h.state.device_alive[10] = false
  p:on_bt_device_removed (10)
  p:on_bt_sink_removed ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
    linked_playback_count = 1,
    current_default_id = 101,
    current_default_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
  })

  assert_true (p:is_linking_held (), "linking held immediately on disconnect")
  p:mark_rescan_deferred ()
  assert_eq (h.state.mute_calls, 1, "mute called immediately")
  assert_eq (h.state.pause_calls, 1, "pause called immediately")
  assert_eq (#h.state.notifications, 1, "one notification sent")

  -- Verify mute happened strictly before pause in call log.
  local mute_idx, pause_idx
  for i, c in ipairs (h.calls) do
    if c.fn == "mute_internal_speakers" and not mute_idx then mute_idx = i end
    if c.fn == "pause_all_mpris" and not pause_idx then pause_idx = i end
  end
  assert_true (mute_idx and pause_idx and mute_idx < pause_idx, "mute precedes pause")

  -- 20 ms MPRIS done + 300 ms settle = 320 ms.
  h.advance_ms (310)
  assert_true (p:is_linking_held (), "still held during settle")
  h.advance_ms (20)
  assert_false (p:is_linking_held (), "linking hold released after settle")
  assert_eq (h.state.rescans, 1, "deferred rescan triggered once")
end)

-- 3. Real BT disconnect with non-MPRIS stream (game/droidloom, 0 MPRIS players).
run_test ("disconnect non-MPRIS stream mutes speakers and releases hold cleanly", function ()
  local h = new_harness ({
    device_alive = { [10] = true },
    mpris_players = {},
  })
  local p = h.policy
  p:on_bt_device_added (10, { address = "AA:BB:CC:DD:EE:FF" })
  p:on_bt_sink_added ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
  })
  p:on_default_sink_changed (101, "bluez_output.AA_BB_CC_DD_EE_FF.1")
  p:on_bt_sink_state_changed (101, "running")

  h.state.device_alive[10] = false
  p:on_bt_sink_removed ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
    linked_playback_count = 1,
    current_default_id = 101,
  })
  assert_eq (h.state.mute_calls, 1, "speakers muted for non-MPRIS stream")
  assert_false (p:is_linking_held (), "hold released immediately with 0 MPRIS players")
  assert_eq (#h.state.notifications, 1, "notification sent")
end)

-- 4. Disconnect after transport drop transitioned sink to idle/suspended.
run_test ("disconnect when sink already idle/suspended still pauses and mutes", function ()
  local h = new_harness ({
    device_alive = { [10] = true },
    mpris_players = { "org.mpris.MediaPlayer2.player" },
  })
  local p = h.policy
  p:on_bt_device_added (10, { address = "AA:BB:CC:DD:EE:FF" })
  p:on_bt_sink_added ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
  })
  p:on_default_sink_changed (101, "bluez_output.AA_BB_CC_DD_EE_FF.1")
  p:on_bt_sink_state_changed (101, "suspended")

  h.state.device_alive[10] = false
  p:on_bt_sink_removed ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
    linked_playback_count = 0,
    current_default_id = 101,
  })
  assert_eq (h.state.mute_calls, 1, "speakers muted even from suspended state")
  assert_eq (h.state.pause_calls, 1, "MPRIS paused even from suspended state")
  h.advance_ms (400)
  assert_false (p:is_linking_held (), "hold released")
end)

-- 5. Disconnect while device briefly remains alive (grace timer expires at 1200 ms).
run_test ("disconnect with lingering device confirms after 1200 ms grace period", function ()
  local h = new_harness ({
    device_alive = { [10] = true },
    mpris_players = { "org.mpris.MediaPlayer2.mpv" },
  })
  local p = h.policy
  p:on_bt_device_added (10, { address = "AA:BB:CC:DD:EE:FF" })
  p:on_bt_sink_added ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
  })
  p:on_default_sink_changed (101, "bluez_output.AA_BB_CC_DD_EE_FF.1")
  p:on_bt_sink_state_changed (101, "running")

  p:on_bt_sink_removed ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
    linked_playback_count = 1,
    current_default_id = 101,
  })
  assert_true (p:is_linking_held (), "linking held during grace period")
  assert_eq (h.state.mute_calls, 0, "not muted yet before grace expires")
  assert_eq (h.state.pause_calls, 0, "not paused yet before grace expires")

  h.advance_ms (1199)
  assert_eq (h.state.mute_calls, 0, "still waiting at 1199 ms")

  h.advance_ms (2)
  assert_eq (h.state.mute_calls, 1, "muted once grace expires")
  assert_eq (h.state.pause_calls, 1, "paused once grace expires")

  h.advance_ms (400)
  assert_false (p:is_linking_held (), "hold released after settle")
end)

-- 6. Manual profile switch to "off" triggers immediate confirm.
run_test ("manual profile switch to off immediately mutes and pauses", function ()
  local h = new_harness ({
    device_alive = { [10] = true },
    mpris_players = { "org.mpris.MediaPlayer2.firefox" },
  })
  local p = h.policy
  p:on_bt_device_added (10, { address = "AA:BB:CC:DD:EE:FF" })
  p:on_bt_sink_added ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
  })
  p:on_default_sink_changed (101, "bluez_output.AA_BB_CC_DD_EE_FF.1")

  p:on_bt_sink_removed ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
    linked_playback_count = 1,
    current_default_id = 101,
  })
  assert_eq (h.state.mute_calls, 0, "waiting for grace or profile off")
  p:on_bt_device_profile_changed (10, "off")
  assert_eq (h.state.mute_calls, 1, "muted immediately on profile off")
  assert_eq (h.state.pause_calls, 1, "paused immediately on profile off")
  h.advance_ms (400)
  assert_false (p:is_linking_held (), "hold released")
end)

-- 7. Transient A2DP <-> HFP profile switch does NOT mute, pause, or notify.
run_test ("A2DP <-> HFP profile switch keeps audio playing without mute or pause", function ()
  local h = new_harness ({
    device_alive = { [10] = true },
    mpris_players = { "org.mpris.MediaPlayer2.firefox" },
  })
  local p = h.policy
  p:on_bt_device_added (10, { address = "AA:BB:CC:DD:EE:FF" })
  p:on_bt_sink_added ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
  })
  p:on_default_sink_changed (101, "bluez_output.AA_BB_CC_DD_EE_FF.1")

  p:on_bt_sink_removed ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
    linked_playback_count = 1,
    current_default_id = 101,
  })
  p:mark_rescan_deferred ()
  assert_true (p:is_linking_held (), "linking held during switch")

  h.advance_ms (200)
  p:on_bt_sink_added ({
    node_id = 102,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.0",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
  })
  assert_false (p:is_linking_held (), "hold released immediately on new profile sink")
  assert_eq (h.state.rescans, 1, "deferred rescan triggered for new sink")
  assert_eq (h.state.default_sinks[#h.state.default_sinks], "bluez_output.AA_BB_CC_DD_EE_FF.0", "default sink moved to HFP node")

  h.advance_ms (2000)
  assert_eq (h.state.mute_calls, 0, "zero speaker mutes on profile switch")
  assert_eq (h.state.pause_calls, 0, "zero MPRIS pauses on profile switch")
  assert_eq (#h.state.notifications, 0, "zero notifications on profile switch")
end)

-- 8. User intentionally switched default to Speakers before disconnecting earbuds.
run_test ("manual switch to speakers before disconnecting earbuds does nothing", function ()
  local h = new_harness ({
    device_alive = { [10] = false },
    mpris_players = { "org.mpris.MediaPlayer2.firefox" },
  })
  local p = h.policy
  p:on_bt_device_added (10, { address = "AA:BB:CC:DD:EE:FF" })
  p:on_bt_sink_added ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
  })
  -- User manually switches default to speakers.
  p:on_default_sink_changed (76, "alsa_output.platform-sound.HiFi__Speaker__sink")
  p:on_bt_sink_state_changed (101, "idle")

  p:on_bt_sink_removed ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
    linked_playback_count = 0,
    current_default_id = 76,
    current_default_name = "alsa_output.platform-sound.HiFi__Speaker__sink",
  })
  assert_false (p:is_linking_held (), "linking not held")
  assert_eq (h.state.mute_calls, 0, "speakers not muted")
  assert_eq (h.state.pause_calls, 0, "players not paused")
  assert_eq (#h.state.notifications, 0, "no notification")
end)

-- 9. Second external sink still connected -> no internal speaker mute or pause.
run_test ("second external sink available skips speaker mute and MPRIS pause", function ()
  local h = new_harness ({
    device_alive = { [10] = false },
    other_external_sink = true,
    mpris_players = { "org.mpris.MediaPlayer2.firefox" },
  })
  local p = h.policy
  p:on_bt_device_added (10, { address = "AA:BB:CC:DD:EE:FF" })
  p:on_bt_sink_added ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
  })
  p:on_default_sink_changed (101, "bluez_output.AA_BB_CC_DD_EE_FF.1")

  p:on_bt_sink_removed ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
    linked_playback_count = 1,
    current_default_id = 101,
  })
  assert_false (p:is_linking_held (), "linking not held")
  assert_eq (h.state.mute_calls, 0, "speakers not muted when fallback is external")
  assert_eq (h.state.pause_calls, 0, "players not paused when fallback is external")
end)

-- 10. Frozen MPRIS player -> safety timeout releases hold cleanly without deadlock.
run_test ("frozen MPRIS player releases linking hold at 800 ms safety timeout", function ()
  local h = new_harness ({
    device_alive = { [10] = false },
    mpris_players = { "org.mpris.MediaPlayer2.frozen" },
    mpris_auto_complete = false,
  })
  local p = h.policy
  p:on_bt_device_added (10, { address = "AA:BB:CC:DD:EE:FF" })
  p:on_bt_sink_added ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
  })
  p:on_default_sink_changed (101, "bluez_output.AA_BB_CC_DD_EE_FF.1")

  p:on_bt_sink_removed ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
    linked_playback_count = 1,
    current_default_id = 101,
  })
  p:mark_rescan_deferred ()
  assert_true (p:is_linking_held (), "held waiting on frozen MPRIS")
  assert_eq (h.state.mute_calls, 1, "speakers already muted")

  h.advance_ms (799)
  assert_true (p:is_linking_held (), "still held at 799 ms")
  h.advance_ms (2)
  assert_false (p:is_linking_held (), "safety timeout released hold at 800 ms")
  assert_eq (h.state.rescans, 1, "deferred rescan triggered")

  -- Late callback from frozen player after timeout must be harmless.
  h.state.pending_mpris_callbacks[1] ()
  assert_false (p:is_linking_held (), "still released")
  assert_eq (h.state.rescans, 1, "no duplicate rescan")
end)

-- 11. Speakers already muted before disconnect -> still pauses MPRIS, skips duplicate notification.
run_test ("already muted speakers still pause MPRIS and suppress duplicate notify", function ()
  local h = new_harness ({
    device_alive = { [10] = false },
    speakers_already_muted = true,
    mpris_players = { "org.mpris.MediaPlayer2.firefox" },
  })
  local p = h.policy
  p:on_bt_device_added (10, { address = "AA:BB:CC:DD:EE:FF" })
  p:on_bt_sink_added ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
  })
  p:on_default_sink_changed (101, "bluez_output.AA_BB_CC_DD_EE_FF.1")

  p:on_bt_sink_removed ({
    node_id = 101,
    node_name = "bluez_output.AA_BB_CC_DD_EE_FF.1",
    device_id = 10,
    address = "AA:BB:CC:DD:EE:FF",
    linked_playback_count = 1,
    current_default_id = 101,
  })
  assert_eq (h.state.mute_calls, 1, "mute helper checked")
  assert_eq (h.state.pause_calls, 1, "MPRIS still paused")
  assert_eq (#h.state.notifications, 0, "duplicate notification suppressed")
  h.advance_ms (400)
  assert_false (p:is_linking_held (), "hold released")
end)

-- 12. Helper predicates for internal speaker vs external audio sink.
run_test ("device and sink classification predicates", function ()
  assert_true (PolicyCore.is_internal_speaker_device ({
    ["device.api"] = "alsa",
    ["device.name"] = "alsa_card.platform-sound",
    ["device.bus"] = "platform",
  }), "platform-sound is internal")

  assert_false (PolicyCore.is_internal_speaker_device ({
    ["device.api"] = "alsa",
    ["device.name"] = "alsa_card.usb-Generic_USB_Audio-00",
    ["device.bus"] = "usb",
  }), "usb audio card is not internal")

  assert_false (PolicyCore.is_internal_speaker_device ({
    ["device.api"] = "bluez5",
    ["device.name"] = "bluez_card.AA_BB_CC_DD_EE_FF",
  }), "bluez card is not internal")

  assert_true (PolicyCore.is_external_audio_sink ({
    ["device.api"] = "bluez5",
    ["node.name"] = "bluez_output.AA_BB_CC_DD_EE_FF.1",
  }), "bluez5 sink is external")

  assert_true (PolicyCore.is_external_audio_sink ({
    ["device.api"] = "alsa",
    ["device.bus"] = "usb",
    ["node.name"] = "alsa_output.usb-Generic_USB_Audio-00.analog-stereo",
  }), "USB ALSA sink is external")

  assert_false (PolicyCore.is_external_audio_sink ({
    ["device.api"] = "alsa",
    ["device.bus"] = "platform",
    ["node.name"] = "alsa_output.platform-sound.HiFi__Speaker__sink",
  }), "platform-sound speaker is not external")

  assert_false (PolicyCore.is_external_audio_sink ({
    ["node.name"] = "raop_sink.TV.1",
  }), "RAOP sink is not considered local external headphone")

  assert_false (PolicyCore.is_external_audio_sink ({
    ["node.name"] = "auto_null",
  }), "auto_null is not external")
end)

print (string.format ("ALL %d TESTS PASSED", passed))
Core.quit ()
