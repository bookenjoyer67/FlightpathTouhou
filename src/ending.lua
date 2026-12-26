-- Flightpath Touhou: original/approximated ending cards.
-- The source Ending.cpp reads end*.txt files that are not part of the private
-- data pack, so this module provides original fan-written ending pages shown
-- after clearing Stage 6 or Stage 7 / Extra. It contains no text or assets
-- extracted from the game; the UI marks the cards as approximated.
local T = FlightpathTouhou
local Ending = {}
T.Ending = Ending

Ending.KINDS = { "stage6", "extra" }

local function clean(value, fallback)
	local s = tostring(value or "")
	if s == "" then return fallback end
	return s
end

function Ending.NormalizeKind(kind)
	kind = tostring(kind or ""):lower()
	if kind == "stage6" or kind == "stage 6" or kind == "normal" or kind == "main" then return "stage6" end
	if kind == "extra" or kind == "stage7" or kind == "stage 7" or kind == "ex" then return "extra" end
	return nil
end

function Ending.IsKind(kind)
	return Ending.NormalizeKind(kind) ~= nil
end

-- Returns plain data:
--   { kind, title, subtitle, pages = { { heading = "...", lines = { ... } } }, note }
function Ending.Pages(kind, opts)
	kind = Ending.NormalizeKind(kind)
	if not kind then return nil end
	opts = type(opts) == "table" and opts or {}
	local who = clean(opts.characterName, "Reimu")
	local shot = clean(opts.shotName, "ReimuA")
	local difficulty = clean(opts.difficulty, kind == "extra" and "Extra" or "Normal")
	local score = clean(opts.score, "0")
	local stage6 = clean(opts.stage6Name, "the Scarlet Devil Mansion")
	local stage7 = clean(opts.stage7Name, "the sister's sealed basement")
	local pages
	if kind == "stage6" then
		pages = {
			{
				heading = "The Red Mist Lifts",
				lines = {
					who .. " lowered the last spell card as the great clock in " .. stage6 .. " fell quiet.",
					"Outside the windows, the scarlet fog that had swallowed the lakeside began to thin.",
					"Somewhere below the library, the mansion's mistress sipped her tea and smiled.",
				},
			},
			{
				heading = "A Morning Without Mist",
				lines = {
					"By dawn the road along the lake was visible again, bright and ordinary.",
					who .. " walked home with " .. shot .. " still warm from the chase.",
					"It had been a " .. difficulty .. " night - long, loud, and full of impossible bullets - but the sun rose all the same.",
				},
			},
			{
				heading = "Letters From the Mansion",
				lines = {
					"A few days later a sealed letter arrived, written in neat scarlet ink.",
					"'Thank you for the entertainment,' it read. 'Do visit again - the gate is always open.'",
					"Under the signature was a small drawing of a bat and a clock running backwards.",
				},
			},
			{
				heading = "Record of the Night",
				lines = {
					"Clear: Stage 6  -  " .. difficulty .. "  -  " .. shot,
					"Score: " .. score,
					"The scarlet mist has cleared. Something stirs beneath the mansion: an Extra stage now waits beyond the basement door.",
					"Ending card is an original approximation; the source ending files are not in the private pack.",
				},
			},
		}
	else
		pages = {
			{
				heading = "Beyond the Moonlit Door",
				lines = {
					who .. " followed the last spell card through the door beneath " .. stage6 .. ".",
					"The hall beyond was cold and crystal-bright, folded into " .. stage7 .. ".",
					"At its centre waited a small figure with wings of coloured glass and a smile like a broken promise.",
				},
			},
			{
				heading = "A Rainbow of Bullets",
				lines = {
					"Clocks ran backwards; the room filled with a storm of stars, fangs and drifting lights.",
					"This was the Extra stage - a " .. difficulty .. " challenge beyond the ordinary night.",
					who .. " answered with " .. shot .. ", and did not look away.",
				},
			},
			{
				heading = "The Sister's Promise",
				lines = {
					"When the last card broke, the glass wings dimmed and the younger sister laughed.",
					"'You came all this way just to play?' she asked. 'Then come back whenever you like.'",
					"The clocks in the hall stopped running backwards. For the first time that night, they ticked forward together.",
				},
			},
			{
				heading = "Extra Clear",
				lines = {
					"Clear: Stage 7 / Extra  -  " .. shot,
					"Score: " .. score,
					"The red mist is only a memory, and the deepest room of the mansion has been quieted.",
					"Ending card is an original approximation; the source ending files are not in the private pack.",
				},
			},
		}
	end
	return {
		kind = kind,
		title = kind == "extra" and "EXTRA ENDING" or "STAGE 6 ENDING",
		subtitle = kind == "extra" and "Stage 7 / Extra clear" or "Stage 6 clear",
		pages = pages,
		note = "Approximated original ending card (source Ending.cpp end files are not in the private pack).",
	}
end

return Ending
