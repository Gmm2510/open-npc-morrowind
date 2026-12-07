-- Scripted scenes for before-and-after recordings (with "scene" or "scene2" in Data Files\MWSE\opennpc_test.probe): the same
-- game moments, at the same times, on any build. Each moment is written to Data Files\MWSE\opennpc_scene.jsonl with the PC's
-- clock in ms, so a recording can be lined up with it. Nothing is checked; the run ends after the last moment. Every scene first
-- says "ready" and waits for the app's call and its events key, so nothing before the scene spends her talk.
--   scene    calm, an attack, his health low, a close call, her death, his revive of her, his death.
--   scene2   a rare find in a chest, a menu with a level up
--            inside it, a bad fall, a new place.
local socket = require("socket")

local FILE = "Data Files\\MWSE\\opennpc_scene.jsonl"

return function(t)   -- t: { her, later, say, finish, companion, coc, closeMenus, putHim, kind }
	do local f = io.open(FILE, "w") if f then f:close() end end
	local function beat(key, text)
		local f = io.open(FILE, "a")
		if f then f:write(json.encode({ at = math.floor(socket.gettime() * 1000), key = key, text = text }) .. "\n") f:close() end
		t.say("scene %s: %s", key, text)
	end
	-- (he can't be hurt by the fights in the scene; his health is set by the scene itself)
	local protect = true
	event.register(tes3.event.damage, function(e)
		if not protect or e.reference ~= tes3.player then return end
		if e.source ~= tes3.damageSource.fall then e.damage = 0 return end
		-- (a fall hurts him, but never kills him in a scene)
		local cur = tes3.mobilePlayer.health.current
		if e.damage > cur - 10 then e.damage = math.max(0, cur - 10) end
	end)

	local function foe(id, at)
		local r = t.her()
		local spot = t.companion.spotNear(tes3.player, at or 350, { tes3.player, r })
		return tes3.createReference({ object = id, position = spot, orientation = tes3.player.orientation, cell = tes3.player.cell })
	end
	local function kill(ref)
		if ref and ref.mobile and not ref.mobile.isDead then
			if ref.mobile.kill then ref.mobile:kill() else ref.mobile:applyDamage({ damage = 100000, applyArmor = false, playerAttack = false }) end
		end
	end
	local function firstObject(ids) for _, id in ipairs(ids) do if tes3.getObject(id) then return id end end end

	local plans = {}
	local first, second
	plans.scene = {
		{ 0, function() beat("start", "calm, standing in Balmora with her") end },
		{ 10, function()
			first = foe("kagouti", 380)
			t.later(0.3, function() if first.mobile then first.mobile:startCombat(tes3.mobilePlayer) end end)
			beat("attack", "a kagouti attacks him")
		end },
		{ 18, function()
			local m = tes3.mobilePlayer
			tes3.setStatistic({ reference = tes3.player, name = "health", current = math.max(1, math.floor(m.health.base * 0.15)) })
			beat("low", "his health drops to 15%")
		end },
		{ 28, function() kill(first) beat("won", "the kagouti dies: a close call") end },
		{ 40, function()
			local r = t.her()
			second = foe("kagouti", 300)
			t.later(0.3, function() if second.mobile and r and r.mobile then second.mobile:startCombat(r.mobile) end end)
			t.later(3, function() local x = t.her() if x then kill(x) end beat("herdeath", "she dies") end)
			t.later(4, function() kill(second) end)
		end },
		{ 55, function()
			local r = t.her()
			if r then t.companion.revive(r) end
			beat("revive", "he revives her")
		end },
		{ 68, function()
			protect = false
			tes3.setStatistic({ reference = tes3.player, name = "health", current = math.max(1, math.floor(tes3.mobilePlayer.health.base * 0.6)) })
			beat("hisdeath", "he dies")
			kill(tes3.player)
		end },
		{ 82, function() beat("end", "end of the scene") t.finish() end },
	}

	local chest
	plans.scene2 = {
		{ 0, function()
			local m = tes3.mobilePlayer
			tes3.setStatistic({ reference = tes3.player, name = "health", current = m.health.base })
			beat("start", "calm, on a Balmora street with her")
		end },
		{ 6, function()
			local item = firstObject({ "daedric dagger", "daedric_dagger", "ebony shortsword", "ebony_shortsword", "glass dagger" }) or "gold_001"
			chest = tes3.createReference({ object = "chest_small_01", position = t.companion.spotNear(tes3.player, 90, { tes3.player, t.her() }), orientation = tes3.player.orientation, cell = tes3.player.cell })
			tes3.addItem({ reference = chest, item = item, count = 1 })
			-- (real-time waits: the chest's menu pauses the game's own clock)
			local function real(sec, fn) timer.start({ type = timer.real, duration = sec, callback = fn }) end
			real(0.5, function()
				tes3.player:activate(chest)
				real(2, function()
					tes3.transferItem({ from = chest, to = tes3.player, item = item, count = 1, playSound = true })
					real(1.5, function() t.closeMenus() beat("loot", "he takes a " .. tes3.getObject(item).name .. " from a chest (worth " .. tes3.getObject(item).value .. ")") end)
				end)
			end)
		end },
		{ 24, function()
			tes3ui.enterMenuMode(tes3ui.registerID("MenuInventory"))
			beat("menu", "he opens his inventory")
		end },
		{ 27, function()
			local lvl = tes3.player.object.level + 1
			tes3.runLegacyScript({ command = string.format("player->SetLevel %d", lvl) })
			event.trigger(tes3.event.levelUp, { level = lvl })
			beat("level", "he reaches level " .. lvl .. " (inside the menu)")
		end },
		{ 34, function() t.closeMenus() beat("menuclose", "he closes the menu") end },
		{ 48, function()
			local p = tes3.player.position
			t.putHim(tes3vector3.new(p.x, p.y, p.z + 1100), nil, true)
			beat("fall", "he falls from a height")
		end },
		{ 72, function() t.coc("Balmora, Eight Plates") beat("place", "he walks into the Eight Plates, a place they haven't been") end },
		{ 98, function() beat("end", "end of the scene") t.finish() end },
	}

	-- (scene3: quiet in Balmora; the app's test voice asks her what to do next. The quests come from his own journal; if it has none,
	-- the main quest's first step is added before the call, so there is one to know about.)
	plans.scene3 = {
		{ 0, function() beat("start", "calm, on a Balmora street with her") end },
		{ 55, function() beat("end", "end of the scene") t.finish() end },
	}
	local function prepare()
		if t.kind ~= "scene3" then return end
		-- (the same on every build: the main quest's first step is there, whatever else his save has)
		local idx = tes3.getJournalIndex({ id = "A1_1_FindSpymaster" }) or 0
		if idx == 0 then pcall(function() tes3.updateJournal({ id = "A1_1_FindSpymaster", index = 1, showMessage = false }) end) end
		local ok, n = pcall(function() local _, total = require("opennpc.senses").objectives() return total end)
		t.say("scene3: main quest at %d%s; active quests this build can read: %s", idx, idx == 0 and " (added its first step)" or "", ok and tostring(n) or "none (this build doesn't read quests)")
	end

	local plan = plans[t.kind] or plans.scene
	local function run()
		local t0 = socket.gettime()
		for _, p in ipairs(plan) do
			timer.start({ type = timer.real, duration = math.max(0.05, p[1] - (socket.gettime() - t0)), callback = function()
				local ok, e = pcall(p[2])
				if not ok then t.say("scene step at %d s failed: %s", p[1], tostring(e)) end
			end })
		end
	end
	if true then   -- (every scene now: the call starts when the game is ready)
		-- (the app starts its call only now: nothing before the scene spends her talk; the scene starts once events can go)
		return { function()
			pcall(prepare)
			beat("ready", "the game is ready; the call can start")
			local brain = require("opennpc.brain")
			local waited = 0
			timer.start({ type = timer.real, duration = 0.5, iterations = 240, callback = function(e)
				waited = waited + 0.5
				if brain.eventsOn() or waited >= 119 then
					e.timer:cancel()
					t.say("scene: events key %s after %.1f s", tostring(brain.eventsOn()), waited)
					timer.start({ type = timer.real, duration = 8, callback = run })
				end
			end })
		end }
	end
	return { run }
end
