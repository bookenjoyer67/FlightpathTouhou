-- Reference-oracle comparison for the Stage 7 / Extra slice (F2).
-- Requires Stage 7 traces in local/generated/oracle/ (tools/oracle_stage7.sh).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.ADDON_DIR .. "/local/generated/oracle/oracle7_idle.jsonl", "rb")
if not probe then
	print("ALL OK: oracle_stage7_compare (skipped: local stage 7 oracle traces not generated)")
	return
end
probe:close()

local ok = os.execute(string.format("cd %q && bash tools/oracle_stage7.sh --compare-only >/dev/null 2>&1", H.ADDON_DIR))
if ok ~= 0 and ok ~= true then
	error("stage 7 oracle comparison failed; run tools/oracle_stage7.sh --compare-only for details")
end
H.finish("oracle_stage7_compare")
