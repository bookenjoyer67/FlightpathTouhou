-- Reference-oracle comparison for all four shot types (0.25.0 slice).
-- Requires local/generated/oracle/oracle_shots_*.jsonl (tools/oracle_setup.sh
-- + tools/oracle_shots.sh). Skips when the optional oracle baseline is absent.
local dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]+$") or "."
local H = dofile(dir .. "/harness.lua")

local probe = io.open(H.ADDON_DIR .. "/local/generated/oracle/oracle_shots_reimua.jsonl", "rb")
if not probe then
	print("ALL OK: oracle_shots_compare (skipped: local oracle traces not generated)")
	return
end
probe:close()

local ok = os.execute(string.format("cd %q && bash tools/oracle_shots.sh --compare-only >/dev/null 2>&1", H.ADDON_DIR))
if ok ~= 0 and ok ~= true then
	error("shot oracle comparison failed; run tools/oracle_shots.sh --compare-only for details")
end
H.finish("oracle_shots_compare")
