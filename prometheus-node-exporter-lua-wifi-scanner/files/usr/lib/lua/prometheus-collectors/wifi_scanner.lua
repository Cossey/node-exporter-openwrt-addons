-- prometheus-node-exporter-lua-wifi-scanner
-- WiFi scan collector (per-visible-AP metrics). No per-station metrics are collected.
-- Configurable via UCI: /etc/config/prometheus-node-exporter-lua-wifi-scanner
-- License: BSD 3-Clause

local _M = {}

-- Helper: run command
local function exec(cmd)
  local p = io.popen(cmd)
  if not p then
    return nil
  end
  local out = p:read('*a')
  p:close()
  if not out or out == '' then
  end
  return out
end




local function trim(s)
  if not s then return s end
  return s:match('^%s*(.-)%s*$')
end

local function sanitize_label(s)
  if not s then return '' end
  -- replace spaces, slashes, parentheses and commas with underscore and collapse
  s = s:gsub('[%s/(),]+', '_')
  s = s:gsub('_+', '_')
  s = s:gsub('^_+', '')
  s = s:gsub('_+$', '')
  return s
end

local function split_csv(s)
  local t = {}
  for v in s:gmatch('[^,]+') do table.insert(t, trim(v)) end
  return t
end

-- Read UCI-configured interfaces
local function get_config_ifaces()
  -- Preferred: global main config for prometheus-node-exporter-lua
  local out = exec("uci get prometheus-node-exporter-lua.main.wifi_scanner_ifaces 2>/dev/null") or ""
  out = trim(out)
  -- Fallback: legacy per-package config
  if out == '' then
    out = exec("uci get prometheus-node-exporter-lua-wifi-scanner.settings.ifaces 2>/dev/null") or ""
    out = trim(out)
  end



  if out == '' then return nil end
  if out == 'auto' then return nil end
  return split_csv(out)
end

-- Parse iwinfo scan output into AP entries: {bssid, essid, signal_dbm, channel, channel_bandwidth_mhz, channel_frequency_mhz}
local function parse_scan(output)
  local aps = {}
  if not output or output == '' then return aps end

  local current = nil
  for line in output:gmatch('[^\n]+') do
    -- BSSID lines can be like: "Cell 01 - Address: 00:11:22:33:44:55"
    local bssid = line:match('Address:%s*([%x:]+)') or line:match('BSSID:%s*([%x:]+)')
    if bssid then
      current = { bssid = bssid }
      table.insert(aps, current)

    end

    if not current then
      -- some outputs list ESSID first; handle standalone ESSID lines
      local essid = line:match('ESSID:%s*"(.-)"') or line:match('SSID:%s*"?(.-)"?%s*$')
      if essid then
        current = { essid = essid }
        table.insert(aps, current)
      end
    end

    if current then
      local essid = line:match('ESSID:%s*"(.-)"') or line:match('SSID:%s*"?(.-)"?%s*$')
      if essid then current.essid = essid end

      -- Signal
      local signal = line:match('Signal:%s*(-?%d+) dBm') or line:match('signal:%s*(-?%d+) dBm')
      if signal then
        local s = tonumber(signal)
        -- sanity clamp: ignore clearly invalid values
        if s <= 0 and s >= -200 then
          current.signal_dbm = s
        else
          -- drop unrealistic values (e.g., -245) so they don't appear as metrics

          current.signal_dbm = nil
        end
      end

      -- Channel (number)
      local channel = line:match('Channel:%s*(%d+)')
      if channel then current.channel = tonumber(channel) end

      -- Frequency: can be shown as '(5180 MHz)' or 'Frequency: 2.422 GHz'
      local freq_mhz = line:match('%((%d+)%s*MHz%)')
      if freq_mhz then
        current.channel_frequency_mhz = tonumber(freq_mhz)
      else
        local freq_ghz = line:match('Frequency:%s*([%d%.]+)%s*GHz')
        if freq_ghz then
          local f = tonumber(freq_ghz)
          if f then current.channel_frequency_mhz = math.floor(f * 1000 + 0.5) end
        end
      end

      -- HT/VHT/HE fields and channel width detection (multiple formats)
      local ht_width = line:match('Channel Width:%s*(%d+)%s*MHz') or line:match('Channel Width:%s*(%d+)%s*MHz or higher')
      if ht_width then ht_width = tonumber(ht_width) end

      local vht_width = line:match('VHT Operation:%s*') and nil -- marker for entering VHT block
      -- direct VHT width line
      local vht_bw = line:match('VHT Operation:') and nil
      local vht_line_bw = line:match('Channel Width:%s*(%d+)%s*MHz') or line:match('Channel Width:%s*(%d+)%s*MHz')
      if vht_line_bw then
        current.channel_bandwidth_mhz = tonumber(vht_line_bw)
      end

      -- Secondary Channel Offset (above/below/no secondary) can signal 40MHz if not explicit
      local sec_offset = line:match('Secondary Channel Offset:%s*(%w+)')
      if sec_offset then
        current.ht_secondary_offset = sec_offset
      end

      -- generic bandwidth patterns (Width: 40 MHz, Bandwidth: 80 MHz, HT40, VHT80)
      local bw = line:match('Width:%s*(%d+)%s*MHz') or line:match('Bandwidth:%s*(%d+)%s*MHz') or line:match('(VHT%d+)') or line:match('(HT%d+)') or line:match('(HE%d+)')
      if bw then
        local num = tonumber(bw) or bw:match('%d+')
        if num then current.channel_bandwidth_mhz = tonumber(num) end
      end

      -- Frequency line may include '(Channel N)'
      if not current.channel then
        local ch = line:match('Channel%s*%(%s*(%d+)')
        if ch then current.channel = tonumber(ch) end
      end
    end
  end

  -- Post-process to infer bandwidth when not explicitly set
  for _, ap in ipairs(aps) do
    if not ap.channel_bandwidth_mhz then
      if ap.ht_secondary_offset and ap.ht_secondary_offset ~= 'no' and ap.ht_secondary_offset ~= 'no' then
        -- if there is a secondary offset recorded and it's not 'no secondary', assume 40
        if ap.ht_secondary_offset:lower() ~= 'no' and ap.ht_secondary_offset:lower() ~= 'nosecondary' then
          ap.channel_bandwidth_mhz = 40
        end
      end
    end
    -- If HT indicated '40 MHz or higher' we may have set ht_width earlier
    if not ap.channel_bandwidth_mhz and ap.channel then
      -- nothing else parsed; leave nil
    end
  end

  return aps
end

-- Find candidate interfaces: config override, else autodetect interfaces with 'scan' in name
local function find_ifaces()
  local cfg = get_config_ifaces()
  if cfg and #cfg > 0 then

    return cfg
  end

  -- autodetect: only accept interfaces whose name contains 'scan' to avoid disrupting AP radios
  local iplink = exec("ip -o link show") or ''
  local ifaces = {}
  for iface in iplink:gmatch('%d+: ([^:]+):') do
    if iface:lower():match('scan') then table.insert(ifaces, iface) end
  end

  return ifaces
end

-- Collect metrics
function _M.collect()
  local metrics = {}
  local ifaces = find_ifaces()



  for _, iface in ipairs(ifaces) do
    -- run iwinfo <iface> scan
    local cmd = string.format('iwinfo %s scan 2>/dev/null', iface)
    local out = exec(cmd)
    local aps = parse_scan(out)

    -- total count
    table.insert(metrics, { name = 'wifi_scan_total', value = #aps, labels = { iface = iface } })

    -- per-AP metrics
    for _, ap in ipairs(aps) do
      local b = ap.bssid or ''
      local e = ap.essid or ''
      local labels = { iface = iface, essid = e, bssid = b }
      if ap.mode and ap.mode ~= '' then labels.mode = ap.mode end
      if ap.band and ap.band ~= '' then labels.band = ap.band end
      if ap.encryption and ap.encryption ~= '' then labels.encryption = ap.encryption end
      if ap.ht_secondary_offset and ap.ht_secondary_offset ~= '' then labels.ht_secondary_offset = ap.ht_secondary_offset end

      -- Quality metrics
      if ap.quality then
        table.insert(metrics, { name = 'wifi_scan_quality', value = ap.quality, labels = labels })
        if ap.quality_max and ap.quality_max > 0 then
          local pct = (ap.quality / ap.quality_max) * 100
          table.insert(metrics, { name = 'wifi_scan_quality_percent', value = pct, labels = labels })
        end
      end

      if ap.signal_dbm then
        table.insert(metrics, {
          name = 'wifi_scan_essid_signal_dbm',
          value = ap.signal_dbm,
          labels = labels
        })
      end

      if ap.channel then
        table.insert(metrics, {
          name = 'wifi_scan_essid_channel',
          value = ap.channel,
          labels = labels
        })
      end

      if ap.channel_frequency_mhz then
        table.insert(metrics, {
          name = 'wifi_scan_essid_channel_frequency_mhz',
          value = ap.channel_frequency_mhz,
          labels = labels
        })
      end

      if ap.channel_bandwidth_mhz then
        table.insert(metrics, {
          name = 'wifi_scan_essid_bandwidth_mhz',
          value = ap.channel_bandwidth_mhz,
          labels = labels
        })
      end
    end

    -- last successful scan timestamp
    if out and out ~= '' then
      table.insert(metrics, { name = 'wifi_scan_last_success_unix_timestamp', value = os.time(), labels = { iface = iface } })
    end
  end



  return metrics
end

-- Export parse_scan for testability
_M.parse_scan = parse_scan

-- Scrape wrapper for prometheus-node-exporter-lua. This is the function the loader
-- expects to call; it should call the provided `metric(name,type,labels,value)` helper.
local function sanitize_labels(labels)
  if not labels then return {} end
  local out = {}
  for k, v in pairs(labels) do
    if v == nil then v = '' end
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
    local labels = sanitize_labels(m.labels)
    pcall(metric, m.name, 'gauge', labels, m.value)
  end
end

_M.scrape = scrape


return _M
