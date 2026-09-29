-- prometheus-node-exporter-lua-wifi-scanner
-- WiFi scan collector (per-visible-AP metrics).
-- No per-station metrics are collected.
--
-- Configurable via UCI:
--   /etc/config/prometheus-node-exporter-lua-wifi-scanner
--
-- Configured values are OpenWrt radio names, e.g.:
--   radio0
--   radio0,radio1,radio2
--
-- Existing interfaces on a radio are reused.
-- If a radio has no interface, a temporary managed interface is created
-- and retained for subsequent scans. It is not persisted in UCI and will
-- disappear automatically when the wireless subsystem/router restarts.
--
-- License: BSD 3-Clause

local _M = {}

---------------------------------------------------------------------------
-- Helper: run command
---------------------------------------------------------------------------

local function exec(cmd)
  local p = io.popen(cmd)
  if not p then
    return nil
  end

  local out = p:read('*a')
  p:close()

  if not out or out == '' then
    return nil
  end

  return out
end

---------------------------------------------------------------------------
-- String helpers
---------------------------------------------------------------------------

local function trim(s)
  if not s then
    return s
  end

  return s:match('^%s*(.-)%s*$')
end

local function sanitize_label(s)
  if not s then
    return ''
  end

  s = s:gsub('[%s/(),]+', '_')
  s = s:gsub('_+', '_')
  s = s:gsub('^_+', '')
  s = s:gsub('_+$', '')

  return s
end

local function split_csv(s)
  local t = {}

  if not s then
    return t
  end

  for v in s:gmatch('[^,]+') do
    v = trim(v)

    if v and v ~= '' then
      table.insert(t, v)
    end
  end

  return t
end

---------------------------------------------------------------------------
-- Read configured radios
--
-- Preferred:
--   prometheus-node-exporter-lua.main.wifi_scanner_ifaces
--
-- The existing UCI option name is retained for compatibility, but its
-- values now represent OpenWrt radio names rather than Linux interfaces.
--
-- Fallback:
--   prometheus-node-exporter-lua-wifi-scanner.settings.ifaces
--
-- If neither is configured, default to radio0.
---------------------------------------------------------------------------

local function get_config_radios()
  local out

  -- Preferred: global main config
  out = exec(
    "uci get prometheus-node-exporter-lua.main.wifi_scanner_ifaces 2>/dev/null"
  ) or ''

  out = trim(out)

  -- Fallback: legacy per-package config
  if out == '' then
    out = exec(
      "uci get prometheus-node-exporter-lua-wifi-scanner.settings.ifaces 2>/dev/null"
    ) or ''

    out = trim(out)
  end

  -- Default
  if out == '' then
    return { 'radio0' }
  end

  return split_csv(out)
end

---------------------------------------------------------------------------
-- Resolve an OpenWrt radio name to its kernel PHY name.
--
-- Example:
--
--   iwinfo radio0 info
--
-- returns:
--
--   PHY name: phy0
--
---------------------------------------------------------------------------

local function get_radio_phy(radio)
  if not radio or radio == '' then
    return nil
  end

  -- Only allow the expected OpenWrt radio naming convention.
  -- This also avoids passing arbitrary shell input to iwinfo.
  if not radio:match('^radio%d+$') then
    return nil
  end

  local cmd = string.format(
    "iwinfo %s info 2>/dev/null",
    radio
  )

  local out = exec(cmd)

  if not out then
    return nil
  end

  local phy = out:match('PHY name:%s*(phy%d+)')

  return phy
end

---------------------------------------------------------------------------
-- Find existing interfaces belonging to a PHY.
--
-- Parses:
--
--   iw dev
--
-- Example:
--
--   phy#2
--       Interface phy2-ap0
--           ...
--
--   phy#1
--       Interface phy1-ap0
--           ...
--
--   phy#0
--       ...
--
-- Returns the first interface found on the requested PHY.
---------------------------------------------------------------------------

local function find_interface_on_phy(phy)
  if not phy or phy == '' then
    return nil
  end

  local phy_num = phy:match('^phy(%d+)$')

  if not phy_num then
    return nil
  end

  local out = exec("iw dev 2>/dev/null")

  if not out then
    return nil
  end

  local current_phy = nil

  for line in out:gmatch('[^\n]+') do
    local p = line:match('^phy#(%d+)')

    if p then
      current_phy = 'phy' .. p
    else
      if current_phy == phy then
        local iface = line:match('^%s*Interface%s+([^%s]+)')

        if iface then
          return iface
        end
      end
    end
  end

  return nil
end

---------------------------------------------------------------------------
-- Find one of our persistent runtime scanner interfaces on a PHY.
--
-- Scanner interfaces are deliberately not written to UCI.
--
-- Names:
--
--   pnescan0
--   pnescan1
--   pnescan2
--   ...
--
-- They survive between exporter scrapes but disappear when the wireless
-- subsystem/kernel removes runtime interfaces.
---------------------------------------------------------------------------

local function find_scanner_interface(phy)
  if not phy then
    return nil
  end

  local phy_num = phy:match('^phy(%d+)$')

  if not phy_num then
    return nil
  end

  local expected = 'pnescan' .. phy_num

  local out = exec("iw dev 2>/dev/null")

  if not out then
    return nil
  end

  local current_phy = nil

  for line in out:gmatch('[^\n]+') do
    local p = line:match('^phy#(%d+)')

    if p then
      current_phy = 'phy' .. p
    elseif current_phy == phy then
      local iface = line:match('^%s*Interface%s+([^%s]+)')

      if iface == expected then
        return iface
      end
    end
  end

  return nil
end

---------------------------------------------------------------------------
-- Create a persistent runtime scanner interface for a PHY.
--
-- The interface is deliberately NOT added to /etc/config/wireless.
--
-- Example:
--
--   iw phy phy0 interface add pnescan0 type managed
--   ip link set pnescan0 up
--
---------------------------------------------------------------------------

local function create_scanner_interface(phy)
  if not phy then
    return nil
  end

  local phy_num = phy:match('^phy(%d+)$')

  if not phy_num then
    return nil
  end

  local iface = 'pnescan' .. phy_num

  -- First check whether it already exists.
  local existing = find_scanner_interface(phy)

  if existing then
    -- Make sure it is up.
    os.execute(
      string.format(
        "ip link set %s up 2>/dev/null",
        existing
      )
    )

    return existing
  end

  -- Create the runtime managed interface.
  local add_cmd = string.format(
    "iw phy %s interface add %s type managed 2>/dev/null",
    phy,
    iface
  )

  local ok = os.execute(add_cmd)

  if not ok then
    return nil
  end

  -- Bring it up.
  local up_ok = os.execute(
    string.format(
      "ip link set %s up 2>/dev/null",
      iface
    )
  )

  if not up_ok then
    -- Creation succeeded but interface could not be brought up.
    -- Remove it so the next scrape can try again.
    os.execute(
      string.format(
        "iw dev %s del 2>/dev/null",
        iface
      )
    )

    return nil
  end

  return iface
end

---------------------------------------------------------------------------
-- Resolve which interface should actually be used for a radio.
--
-- Preference:
--
--   1. Existing interface on the PHY
--   2. Existing pnescanX interface
--   3. Create pnescanX
--
-- The scanner interface is only created when the PHY has no interface.
---------------------------------------------------------------------------

local function get_scan_interface(radio, phy)
  if not phy then
    return nil, false
  end

  -- First use any existing interface on this PHY.
  local existing = find_interface_on_phy(phy)

  if existing then
    return existing, false
  end

  -- No normal interface exists. Reuse our persistent scanner interface
  -- if one already exists.
  local scanner = find_scanner_interface(phy)

  if scanner then
    os.execute(
      string.format(
        "ip link set %s up 2>/dev/null",
        scanner
      )
    )

    return scanner, true
  end

  -- Nothing exists, so create our runtime scanner interface.
  scanner = create_scanner_interface(phy)

  if scanner then
    return scanner, true
  end

  return nil, false
end

---------------------------------------------------------------------------
-- Parse iwinfo scan output into AP entries:
--
-- {
--   bssid,
--   essid,
--   signal_dbm,
--   channel,
--   channel_bandwidth_mhz,
--   channel_frequency_mhz
-- }
---------------------------------------------------------------------------

local function parse_scan(output)
  local aps = {}

  if not output or output == '' then
    return aps
  end

  local current = nil

  for line in output:gmatch('[^\n]+') do

    -- BSSID lines can be like:
    -- Cell 01 - Address: 00:11:22:33:44:55
    local bssid =
      line:match('Address:%s*([%x:]+)') or
      line:match('BSSID:%s*([%x:]+)')

    if bssid then
      current = {
        bssid = bssid
      }

      table.insert(aps, current)
    end

    -- Some outputs may list ESSID before BSSID.
    if not current then
      local essid =
        line:match('ESSID:%s*"(.-)"') or
        line:match('SSID:%s*"?(.-)"?%s*$')

      if essid then
        current = {
          essid = essid
        }

        table.insert(aps, current)
      end
    end

    if current then

      -- ESSID
      local essid =
        line:match('ESSID:%s*"(.-)"') or
        line:match('SSID:%s*"?(.-)"?%s*$')

      if essid then
        current.essid = essid
      end

      -- Signal
      local signal =
        line:match('Signal:%s*(-?%d+) dBm') or
        line:match('signal:%s*(-?%d+) dBm')

      if signal then
        local s = tonumber(signal)

        -- Sanity check
        if s <= 0 and s >= -200 then
          current.signal_dbm = s
        else
          current.signal_dbm = nil
        end
      end

      -- Channel
      local channel = line:match('Channel:%s*(%d+)')

      if channel then
        current.channel = tonumber(channel)
      end

      -- Frequency
      -- e.g. "(5180 MHz)"
      local freq_mhz = line:match('%((%d+)%s*MHz%)')

      if freq_mhz then
        current.channel_frequency_mhz = tonumber(freq_mhz)
      else
        -- e.g. "Frequency: 2.422 GHz"
        local freq_ghz =
          line:match('Frequency:%s*([%d%.]+)%s*GHz')

        if freq_ghz then
          local f = tonumber(freq_ghz)

          if f then
            current.channel_frequency_mhz =
              math.floor(f * 1000 + 0.5)
          end
        end
      end

      -- Channel width
      local ht_width =
        line:match('Channel Width:%s*(%d+)%s*MHz') or
        line:match('Channel Width:%s*(%d+)%s*MHz or higher')

      if ht_width then
        current.channel_bandwidth_mhz = tonumber(ht_width)
      end

      -- VHT/HE/etc. direct width line
      local vht_line_bw =
        line:match('Channel Width:%s*(%d+)%s*MHz')

      if vht_line_bw then
        current.channel_bandwidth_mhz =
          tonumber(vht_line_bw)
      end

      -- Secondary Channel Offset
      local sec_offset =
        line:match('Secondary Channel Offset:%s*(%w+)')

      if sec_offset then
        current.ht_secondary_offset = sec_offset
      end

      -- Generic bandwidth patterns
      --
      -- Width: 40 MHz
      -- Bandwidth: 80 MHz
      -- HT40
      -- VHT80
      -- HE80
      local bw =
        line:match('Width:%s*(%d+)%s*MHz') or
        line:match('Bandwidth:%s*(%d+)%s*MHz') or
        line:match('(VHT%d+)') or
        line:match('(HT%d+)') or
        line:match('(HE%d+)')

      if bw then
        local num = tonumber(bw) or bw:match('%d+')

        if num then
          current.channel_bandwidth_mhz =
            tonumber(num)
        end
      end

      -- Frequency line may include:
      -- Channel (36)
      if not current.channel then
        local ch =
          line:match('Channel%s*%(%s*(%d+)')

        if ch then
          current.channel = tonumber(ch)
        end
      end
    end
  end

  -- Infer 40 MHz when a secondary channel offset exists.
  for _, ap in ipairs(aps) do

    if not ap.channel_bandwidth_mhz then

      if ap.ht_secondary_offset then

        local offset =
          ap.ht_secondary_offset:lower()

        if offset ~= 'no' and
           offset ~= 'nosecondary' and
           offset ~= 'none' then

          ap.channel_bandwidth_mhz = 40
        end
      end
    end
  end

  return aps
end

---------------------------------------------------------------------------
-- Collect metrics
---------------------------------------------------------------------------

function _M.collect()
  local metrics = {}
  local radios = get_config_radios()

  for _, radio in ipairs(radios) do

    -----------------------------------------------------------------------
    -- Resolve radio -> PHY
    -----------------------------------------------------------------------

    local phy = get_radio_phy(radio)

    if phy then

      ---------------------------------------------------------------------
      -- Find an existing interface or create/reuse a scanner interface.
      ---------------------------------------------------------------------

      local iface, temporary =
        get_scan_interface(radio, phy)

      if iface then

        -------------------------------------------------------------------
        -- Perform scan
        -------------------------------------------------------------------

        local cmd = string.format(
          'iwinfo %s scan 2>/dev/null',
          iface
        )

        local out = exec(cmd)

        local aps = parse_scan(out)

        -------------------------------------------------------------------
        -- Total count
        --
        -- Keep the existing "iface" label for compatibility with existing
        -- Prometheus queries and dashboards.
        -------------------------------------------------------------------

        table.insert(metrics, {
          name = 'wifi_scan_total',
          value = #aps,
          labels = {
            iface = iface
          }
        })

        -------------------------------------------------------------------
        -- Per-AP metrics
        -------------------------------------------------------------------

        for _, ap in ipairs(aps) do

          local b = ap.bssid or ''
          local e = ap.essid or ''

          local labels = {
            iface = iface,
            essid = e,
            bssid = b
          }

          if ap.mode and ap.mode ~= '' then
            labels.mode = ap.mode
          end

          if ap.band and ap.band ~= '' then
            labels.band = ap.band
          end

          if ap.encryption and ap.encryption ~= '' then
            labels.encryption = ap.encryption
          end

          if ap.ht_secondary_offset and
             ap.ht_secondary_offset ~= '' then
            labels.ht_secondary_offset =
              ap.ht_secondary_offset
          end

          -- Quality
          if ap.quality then

            table.insert(metrics, {
              name = 'wifi_scan_quality',
              value = ap.quality,
              labels = labels
            })

            if ap.quality_max and
               ap.quality_max > 0 then

              local pct =
                (ap.quality / ap.quality_max) * 100

              table.insert(metrics, {
                name = 'wifi_scan_quality_percent',
                value = pct,
                labels = labels
              })
            end
          end

          -- Signal
          if ap.signal_dbm then

            table.insert(metrics, {
              name = 'wifi_scan_essid_signal_dbm',
              value = ap.signal_dbm,
              labels = labels
            })
          end

          -- Channel
          if ap.channel then

            table.insert(metrics, {
              name = 'wifi_scan_essid_channel',
              value = ap.channel,
              labels = labels
            })
          end

          -- Frequency
          if ap.channel_frequency_mhz then

            table.insert(metrics, {
              name =
                'wifi_scan_essid_channel_frequency_mhz',
              value = ap.channel_frequency_mhz,
              labels = labels
            })
          end

          -- Bandwidth
          if ap.channel_bandwidth_mhz then

            table.insert(metrics, {
              name =
                'wifi_scan_essid_bandwidth_mhz',
              value = ap.channel_bandwidth_mhz,
              labels = labels
            })
          end
        end

        -------------------------------------------------------------------
        -- Successful scan timestamp
        -------------------------------------------------------------------

        if out and out ~= '' then

          table.insert(metrics, {
            name =
              'wifi_scan_last_success_unix_timestamp',
            value = os.time(),
            labels = {
              iface = iface
            }
          })
        end

      end
    end
  end

  return metrics
end

---------------------------------------------------------------------------
-- Export parser for testability
---------------------------------------------------------------------------

_M.parse_scan = parse_scan

---------------------------------------------------------------------------
-- Prometheus scrape wrapper
---------------------------------------------------------------------------

local function sanitize_labels(labels)
  if not labels then
    return {}
  end

  local out = {}

  for k, v in pairs(labels) do

    if v == nil then
      v = ''
    end

    out[tostring(k)] = tostring(v)
  end

  return out
end

local function scrape()

  if type(metric) ~= 'function' then
    return
  end

  local ok, res = pcall(_M.collect)

  if not ok then
    return
  end

  local metrics = res or {}

  for _, m in ipairs(metrics) do

    local labels =
      sanitize_labels(m.labels)

    pcall(
      metric,
      m.name,
      'gauge',
      labels,
      m.value
    )
  end
end

_M.scrape = scrape

return _M