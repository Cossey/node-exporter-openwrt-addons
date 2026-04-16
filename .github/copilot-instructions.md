# Copilot instructions for addon generation

Purpose
- Provide guidance for GitHub Copilot and automation tools when generating new Prometheus node-exporter Lua addons in this repository.

Repository policy (important)
- Tests and fixtures are intentionally omitted by default. Do not add test files or fixtures unless explicitly requested.
- Generated addons should not create persistent debug logs or write to disk during normal operation.

Structure requirements
- Package folder name: `prometheus-node-exporter-lua-<name>`.
- Place Lua collectors at: `files/usr/lib/lua/prometheus-collectors/<snake_case_name>.lua`.
- Exported functions:
  - `collect()` — returns an array of metric objects: { name, value, labels = { ... } }
  - `scrape(metric)` — called by the loader, must iterate `collect()` results and call `metric(name, 'gauge', labels, value)` for each row.
- Keep label cardinality low and sanitize label strings (remove newlines/tabs).

Files to create in a new addon
- `files/usr/lib/lua/prometheus-collectors/<module>.lua` (collector implementation)
- `files/etc/config/prometheus-node-exporter-lua` (global config example)
- Optional: `files/etc/config/prometheus-node-exporter-lua-<name>` for legacy configs
- `Makefile` that installs the Lua file into `$(1)/usr/lib/lua/prometheus-collectors/` and config files into `$(1)/etc/config/`
- `README.md` documenting UCI options and metrics

Collector template (summary)
- Provide `collect()` + `scrape(metric)` as minimal safe pattern.
- Avoid side effects and long blocking operations in `collect()`; use `pcall` in `scrape()` when calling `collect()`.

Prometheus metrics conventions
- Metric prefix: `<short_prefix>_` (e.g., `wifi_scan_`)
- Use `gauge` by default; if using counters, name/describe them explicitly.
- Include `iface` label where applicable; avoid per-client/per-associated-station cardinality.

Troubleshooting checklist
- If metrics are missing:
  1. Verify the Lua module is installed at `usr/lib/lua/prometheus-collectors/`.
  2. Confirm `scrape(metric)` is exported and does not raise errors.
  3. Check service/restart and loader logs on the device.

Generator behavior
- When generating scaffolds, do not create tests or CI workflows by default; include them only on explicit request.

---

GitHub Copilot (Raptor mini (Preview))
