-- Reference-oracle comparison for the Stage 1 player/bullet slice (F1.0).
-- Requires the oracle traces in local/generated/oracle/ (tools/oracle_setup.sh
-- + tools/oracle_stage1.sh). Skips when the optional oracle baseline is absent.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.ADDON_DIR .. "/local/generated/oracle/oracle_idle.jsonl", "rb")
if not probe then
	print("ALL OK: oracle_compare (skipped: local oracle traces not generated)")
	return
end
probe:close()

local ok = os.execute(string.format("cd %q && bash tools/oracle_stage1.sh --compare-only >/dev/null 2>&1", H.ADDON_DIR))
if ok ~= 0 and ok ~= true then
	error("oracle comparison failed; run tools/oracle_stage1.sh --compare-only for details")
end
H.finish("oracle_compare")
