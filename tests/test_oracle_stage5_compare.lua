-- Reference-oracle comparison for the Stage 5 slice (F2).
-- Requires Stage 5 traces in local/generated/oracle/ (tools/oracle_stage5.sh).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.ADDON_DIR .. "/local/generated/oracle/oracle5_idle.jsonl", "rb")
if not probe then
	print("ALL OK: oracle_stage5_compare (skipped: local stage 5 oracle traces not generated)")
	return
end
probe:close()

local ok = os.execute(string.format("cd %q && bash tools/oracle_stage5.sh --compare-only >/dev/null 2>&1", H.ADDON_DIR))
if ok ~= 0 and ok ~= true then
	error("stage 5 oracle comparison failed; run tools/oracle_stage5.sh --compare-only for details")
end
H.finish("oracle_stage5_compare")
