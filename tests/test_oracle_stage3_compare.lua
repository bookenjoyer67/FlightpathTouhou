-- Reference-oracle comparison for the Stage 3 slice (F2).
-- Requires Stage 3 traces in local/generated/oracle/ (tools/oracle_stage3.sh).
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.ADDON_DIR .. "/local/generated/oracle/oracle3_idle.jsonl", "rb")
if not probe then
	print("ALL OK: oracle_stage3_compare (skipped: local stage 3 oracle traces not generated)")
	return
end
probe:close()

local ok = os.execute(string.format("cd %q && bash tools/oracle_stage3.sh --compare-only >/dev/null 2>&1", H.ADDON_DIR))
if ok ~= 0 and ok ~= true then
	error("stage 3 oracle comparison failed; run tools/oracle_stage3.sh --compare-only for details")
end
H.finish("oracle_stage3_compare")
