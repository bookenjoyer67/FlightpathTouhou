-- Reference-oracle comparison for the Stage 2 slice (F2).
-- Requires Stage 2 traces in local/generated/oracle/ (tools/oracle_stage2.sh).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.ADDON_DIR .. "/local/generated/oracle/oracle2_idle.jsonl", "rb")
if not probe then
	print("ALL OK: oracle_stage2_compare (skipped: local stage 2 oracle traces not generated)")
	return
end
probe:close()

local ok = os.execute(string.format("cd %q && bash tools/oracle_stage2.sh --compare-only >/dev/null 2>&1", H.ADDON_DIR))
if ok ~= 0 and ok ~= true then
	error("stage 2 oracle comparison failed; run tools/oracle_stage2.sh --compare-only for details")
end
H.finish("oracle_stage2_compare")
