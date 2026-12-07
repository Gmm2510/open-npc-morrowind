--- What she notices in the game, as game events for an app that takes them (brain.event): the moments a friend playing
--- along would notice. Each one is a kind and plain details, in words that fit any game; this file is the only place that
--- knows what they mean in Morrowind. The fights, health and deaths are in companion.lua.
---
---   place            a place he goes into, with whether it's the first time (and the save remembers the places)
---   loot             the best thing he took out of a container or a body, with how rare it is (by its value)
---   milestone        a level up, a quest finished
---   objective        a quest's next step (the quest's name, not the journal's words)
---   friendly_hit     he hit her, or she hit him
---   mishap           a fall that cost him more than 15% of his health
---   attention        he's in a conversation, reading, or in a menu, or back in the game
---   fail_streak      three spells in a row failed
---   goal_*           a job he gave her started, worked, or couldn't be done
---   player_idle      he hasn't moved for a minute (an app may talk less; never a reason to talk)
---   reset            he loaded the game again after he died
---   crime_alarm      a crime of his was seen
---   weather          the weather turned (rain, storm, ash)

local brain = require("opennpc.brain")

local this = {}
local companion
local socket = require("socket")
local function now() return socket.gettime() end

-- (rare by value: what a friend would call a real find)
local function rarity(value) return (value >= 1000 and 0.9) or (value >= 300 and 0.6) or (value >= 100 and 0.3) or 0.1 end

-- ------------------------------------------------------------------ places

function this.onCellChanged(e)
	local cell = e and e.cell
	if not cell or not tes3.player then return end
	local places = tes3.player.data.opennpcPlaces or {}
	tes3.player.data.opennpcPlaces = places
	local id = cell.id:lower()
	local first = not places[id]
	places[id] = true
	-- (a named place: indoors, or a town outside; the wilds between towns go by their region and aren't news)
	local named = cell.isInterior or (cell.name ~= nil and cell.name ~= "")
	if not named then return end
	local what = cell.displayName
	-- (a moment after arriving, once the place is loaded and he's in it)
	timer.start({ type = timer.simulate, duration = 1.5, callback = function()
		if tes3.player.cell ~= cell then return end
		brain.event("place", { what = what, first = first, inside = cell.isInterior or false })
	end })
end

-- ------------------------------------------------------------------ loot (a container or a body he opened, and what he took)

local opened = nil   -- { before = { [item id] = count }, what = container name }
local function counts()
	local t = {}
	for _, st in pairs(tes3.player.object.inventory) do t[st.object.id] = (t[st.object.id] or 0) + math.abs(st.count) end
	return t
end
function this.onActivate(e)
	if e.activator ~= tes3.player or not e.target then return end
	local o = e.target.object
	local isBody = e.target.mobile and e.target.mobile.isDead and e.target ~= companion.her()
	if o.objectType == tes3.objectType.container or isBody then
		opened = { before = counts(), what = o.name, at = now() }
	end
end
function this.onMenuExitLoot()
	if not opened then return end
	local before = opened.before
	opened = nil
	local after = counts()
	local best, bestV, n = nil, -1, 0
	for id, c in pairs(after) do
		local got = c - (before[id] or 0)
		if got > 0 then
			local obj = tes3.getObject(id)
			local v = (obj and obj.value or 0)
			n = n + got
			if obj and v > bestV then best, bestV = obj, v end
		end
	end
	if best then brain.event("loot", { what = best.name, value = bestV, rare = rarity(bestV), n = n }) end
end

-- ------------------------------------------------------------------ menus, talking, reading (she stays quiet meanwhile)

local attention = "none"
local function setAttention(state)
	if state == attention then return end
	attention = state
	brain.event("attention", { state = state })
end
function this.onMenuEnter(e)
	-- (the screen after he dies isn't him being busy: it's the moment itself)
	if tes3.mobilePlayer and tes3.mobilePlayer.isDead then return end
	local m = e and e.menu and e.menu.name or ""
	if m == "MenuDialog" then setAttention("dialogue")
	elseif m == "MenuBook" or m == "MenuScroll" or m == "MenuJournal" then setAttention("reading")
	else setAttention("menu") end
end
function this.onMenuExit()
	setAttention("none")
	this.onMenuExitLoot()
end

-- ------------------------------------------------------------------ hits between them, falls

local friendlyAt = -100
function this.onDamaged(e)
	if not e.reference or not tes3.player then return end
	local her = companion.her()
	local by = e.attackerReference or (e.attacker and e.attacker.reference)
	if (e.damage or 0) > 0 and her and by then
		local who = (by == tes3.player and e.reference == her and "player") or (by == her and e.reference == tes3.player and "her") or nil
		if who and now() - friendlyAt > 10 then
			friendlyAt = now()
			brain.event("friendly_hit", { by = who })
		end
	end
	if e.reference == tes3.player and e.source == tes3.damageSource.fall then
		local m = tes3.mobilePlayer
		local share = (e.damage or 0) / math.max(1, m.health.base)
		if share > 0.15 then brain.event("mishap", { who = "player", what = "fall", hp = math.floor(m.health.current / math.max(1, m.health.base) * 100 + 0.5) / 100 }) end
	end
end

-- ------------------------------------------------------------------ the journal and levels

-- ------------------------------------------------------------------ the quests he has going (objectives)
-- One game-agnostic event, "objectives": { items = { { name, step } } }, the active quests as his journal has them (each quest's
-- name and its latest step, short), sent when an app's call starts, after a load, and whenever the journal changes. Only what
-- he has already read in his journal, so nothing is spoiled.

local MAX_QUESTS, MAX_STEP = 8, 150
local recent = {}   -- (quest ids in the order they last changed this session, newest first)

local function clean(s)
	s = tostring(s or ""):gsub("[@#]", "")
	local p = tes3.player and tes3.player.object
	if p then s = s:gsub("%%PCName", p.name or ""):gsub("%%PCRace", p.race and p.race.name or ""):gsub("%%PCClass", p.class and p.class.name or "") end
	s = s:gsub("%%%a+", ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	return s
end
local function short(s, n) if #s <= n then return s end local cut = s:sub(1, n):gsub("%s+%S*$", "") return cut .. "..." end

local function eachDialogue(fn)
	local list = tes3.dataHandler.nonDynamicData.dialogues
	local n = 0
	pcall(function() for _, d in ipairs(list) do n = n + 1 fn(d) end end)
	if n == 0 then pcall(function() for d in tes3.iterate(list) do fn(d) end end) end
end

--- The active quests: { { id, name, step } }, the ones that changed this session first.
function this.objectives()
	local found = {}
	eachDialogue(function(d)
		if d.type ~= tes3.dialogueType.journal then return end
		local idx = tes3.getJournalIndex({ id = d.id }) or 0
		if idx <= 0 then return end
		local name, step, finished = nil, nil, false
		for _, info in ipairs(d.info) do
			if info.isQuestName then name = info.text
			elseif info.journalIndex == idx then step = info.text finished = info.isQuestFinished end
		end
		if name and step and not finished then
			table.insert(found, { id = d.id, name = clean(name), step = short(clean(step), MAX_STEP) })
		end
	end)
	local rank = {}
	for i, id in ipairs(recent) do rank[id:lower()] = i end
	table.sort(found, function(a, b) return (rank[a.id:lower()] or 1000) < (rank[b.id:lower()] or 1000) end)
	local out = {}
	for i = 1, math.min(#found, MAX_QUESTS) do out[i] = { name = found[i].name, step = found[i].step } end
	return out, #found
end

local sendAt = nil
--- Sends the active quests soon (a moment later, so several journal changes go as one).
function this.sendObjectives(delay)
	local at = os.clock() + (delay or 1)
	if sendAt and sendAt <= at then return end
	sendAt = at
	timer.start({ type = timer.real, duration = delay or 1, callback = function()
		sendAt = nil
		if not tes3.player then return end
		local ok, items, total = pcall(this.objectives)
		if not ok then mwse.log("[Open NPC] couldn't read the quests: %s", tostring(items)) return end
		brain.event("objectives", { items = items, total = total })
	end })
end

--- A quest's name as the journal shows it (its id is only for the game).
local function questName(d)
	local ok, name = pcall(function() for _, info in ipairs(d.info) do if info.isQuestName then return info.text end end end)
	return ok and name and clean(name) or nil
end

function this.onJournal(e)
	local quest = e.topic and (questName(e.topic) or e.topic.name or e.topic.id) or nil
	if not quest then return end
	local id = e.topic.id or quest
	for i = #recent, 1, -1 do if recent[i] == id then table.remove(recent, i) end end
	table.insert(recent, 1, id)
	-- (each quest finished and each level reached is a first)
	if e.info and e.info.isQuestFinished then brain.event("milestone", { what = "quest", name = quest, first = true })
	else brain.event("objective", { name = quest, new = e.new or false }) end
	this.sendObjectives(1)
end

function this.onLevelUp(e)
	brain.event("milestone", { what = "level", level = (e and e.level) or tes3.player.object.level, first = true })
end

-- ------------------------------------------------------------------ failures in a row, crimes, weather

local fails = 0
function this.onSpellFailed(e)
	if e.caster ~= tes3.player then return end
	fails = fails + 1
	if fails == 3 then brain.event("fail_streak", { what = "spell", n = fails }) end
end
function this.onSpellCast(e) if e.caster == tes3.player then fails = 0 end end

function this.onCrime(e)
	brain.event("crime_alarm", { what = e and e.type or "crime" })
end

function this.onWeather(e)
	local to = e and e.to
	local names = { [0] = "clear", "cloudy", "foggy", "overcast", "rain", "thunderstorm", "ash storm", "blight storm", "snow", "blizzard" }
	local name = to and names[to.index]
	if name then brain.event("weather", { what = name }) end
end

-- ------------------------------------------------------------------ jobs she was given (from his words, through the AI)

local orderN = 0
--- A job he asked for started (or couldn't start): an id the job's end can point back to.
function this.goalStarted(action, ok, why)
	orderN = orderN + 1
	local id = orderN
	if ok then brain.event("goal_started", { orderId = id, action = action })
	else brain.event("goal_failed", { orderId = id, action = action, why = why }) end
	return id
end
function this.goalDone(id, action, ok, why)
	brain.event(ok and "goal_succeeded" or "goal_failed", { orderId = id, action = action, why = why })
end

-- ------------------------------------------------------------------ him idle, and back after a death

local idle = { pos = nil, since = nil, sent = false }
function this.tick()
	if not tes3.player or tes3.menuMode() then return end
	local p = tes3.player.position
	if idle.pos and p:distance(idle.pos) < 30 then
		idle.since = idle.since or now()
		if not idle.sent and now() - idle.since > 60 then idle.sent = true brain.event("player_idle", { seconds = 60 }) end
	else
		idle.pos, idle.since, idle.sent = p:copy(), nil, false
	end
end

local diedAt = nil   -- (outside the save on purpose: a death is undone by the load that follows it)
function this.onDeath(e) if e.reference == tes3.player then diedAt = now() end end
function this.onLoaded()
	attention, opened, fails = "none", nil, 0
	idle = { pos = nil, since = nil, sent = false }
	if diedAt and now() - diedAt < 600 then
		diedAt = nil
		-- (a moment after the load, once the link has its key again)
		timer.start({ type = timer.real, duration = 6, callback = function() brain.event("reset", { after_death = true }) end })
	end
	this.sendObjectives(6)   -- (the quests of the game just loaded, once the link has its key again)
end

--- The app's call started (its events key arrived): what he has going goes first.
function this.eventsOn() this.sendObjectives(1) end

function this.init(c)
	companion = c
	event.register(tes3.event.cellChanged, this.onCellChanged)
	event.register(tes3.event.activate, this.onActivate, { priority = 10 })
	event.register(tes3.event.menuEnter, this.onMenuEnter)
	event.register(tes3.event.menuExit, this.onMenuExit)
	event.register(tes3.event.damaged, this.onDamaged)
	event.register(tes3.event.journal, this.onJournal)
	event.register(tes3.event.levelUp, this.onLevelUp)
	event.register(tes3.event.spellCastedFailure, this.onSpellFailed)
	event.register(tes3.event.spellCasted, this.onSpellCast)
	event.register(tes3.event.crimeWitnessed, this.onCrime)
	event.register(tes3.event.weatherTransitionStarted, this.onWeather)
	event.register(tes3.event.death, this.onDeath)
	event.register(tes3.event.loaded, this.onLoaded)
end

return this
