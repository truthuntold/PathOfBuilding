-- Path of Building
--
-- Module: Build Health Tab
-- Build health dashboard for the active build.
--
local ipairs = ipairs
local pairs = pairs
local m_abs = math.abs
local m_cos = math.cos
local m_floor = math.floor
local m_log = math.log
local m_max = math.max
local m_min = math.min
local m_pi = math.pi
local m_sin = math.sin
local m_sqrt = math.sqrt
local s_format = string.format
local t_concat = table.concat
local t_insert = table.insert
local t_sort = table.sort
local t_unpack = table.unpack or unpack

local ELEMENTAL_RESIST_CAP = 75

local function clamp(value, lower, upper)
	return m_min(upper, m_max(lower, value))
end

local function average(values)
	local total = 0
	local count = 0
	for _, value in ipairs(values) do
		if value then
			total = total + value
			count = count + 1
		end
	end
	return count > 0 and total / count or 0
end

local function wrapLines(text, size, width)
	local wrapped = main:WrapString(text, size, width)
	local copy = { }
	for index, line in ipairs(wrapped) do
		copy[index] = line
	end
	return copy
end

local function scoreRange(value, low, high)
	if not value or high <= low then
		return 0
	end
	return clamp((value - low) / (high - low), 0, 1) * 100
end

local function scoreInverse(value, bad, good)
	if not value or bad <= good then
		return 100
	end
	return clamp((bad - value) / (bad - good), 0, 1) * 100
end

local function scoreLog(value, low, high)
	if not value or value <= 0 or low <= 0 or high <= low then
		return 0
	end
	local logValue = m_log(value)
	local logLow = m_log(low)
	local logHigh = m_log(high)
	return clamp((logValue - logLow) / (logHigh - logLow), 0, 1) * 100
end

local function formatStatValue(value, fmt, fallback)
	if value == nil then
		return fallback or "--"
	end
	local text = s_format(fmt, value)
	text = text:gsub("(%..-)0+(%D*)$", "%1%2"):gsub("%.(%D*)$", "%1")
	return formatNumSep(text)
end

local function metricColor(score)
	if score >= 80 then
		return colorCodes.POSITIVE
	elseif score >= 55 then
		return colorCodes.WARNING
	end
	return colorCodes.NEGATIVE
end

local function issueColor(severity)
	if severity >= 85 then
		return colorCodes.NEGATIVE
	elseif severity >= 60 then
		return colorCodes.WARNING
	end
	return colorCodes.TIP
end

local function statusColor(status)
	if status == "PASS" then
		return colorCodes.POSITIVE
	elseif status == "FAIL" then
		return colorCodes.NEGATIVE
	end
	return colorCodes.TIP
end

local function drawRect(x, y, width, height, outer, inner)
	SetDrawColor(outer[1], outer[2], outer[3])
	DrawImage(nil, x, y, width, height)
	SetDrawColor(inner[1], inner[2], inner[3])
	DrawImage(nil, x + 1, y + 1, width - 2, height - 2)
end

local function drawLine(x1, y1, x2, y2, thickness)
	local dx = x2 - x1
	local dy = y2 - y1
	local len = m_sqrt(dx * dx + dy * dy)
	if len == 0 then
		return
	end
	local offsetX = dy / len * thickness / 2
	local offsetY = -dx / len * thickness / 2
	DrawImageQuad(nil, x1 - offsetX, y1 - offsetY, x1 + offsetX, y1 + offsetY, x2 + offsetX, y2 + offsetY, x2 - offsetX, y2 - offsetY)
end

local function drawTriangle(cx, cy, x1, y1, x2, y2)
	DrawImageQuad(nil, cx, cy, x1, y1, x2, y2, cx, cy)
end

local function findSmallestNonZero(values)
	local smallest = nil
	for _, value in ipairs(values) do
		if value and value > 0 and (not smallest or value < smallest) then
			smallest = value
		end
	end
	return smallest or 0
end

local function safeDiv(value, divisor)
	if divisor == 0 then
		return 0
	end
	return value / divisor
end

local function weightedChance(output, critChance, ailment)
	local onHit = output[ailment.."ChanceOnHit"] or output[ailment.."Chance"] or 0
	local onCrit = output[ailment.."ChanceOnCrit"]
	if onCrit == nil then
		return onHit
	end
	return clamp(onHit * (1 - critChance / 100) + onCrit * (critChance / 100), 0, 100)
end

local function gatherItemLines(item)
	local lines = { }
	for _, listName in ipairs({ "implicitModLines", "enchantModLines", "explicitModLines", "crucibleModLines", "scourgeModLines" }) do
		for _, modLine in ipairs(item[listName] or { }) do
			if modLine and modLine.line then
				t_insert(lines, modLine.line)
			end
		end
	end
	return lines
end

local function matchLineNumber(line, pattern)
	local value = line:match(pattern)
	return value and tonumber(value) or 0
end

local function parseItemPressure(item)
	local stats = {
		life = 0,
		energyShield = 0,
		elementalRes = 0,
		chaosRes = 0,
		suppress = 0,
		moveSpeed = 0,
		block = 0,
	}

	for _, line in ipairs(gatherItemLines(item)) do
		stats.life = stats.life + matchLineNumber(line, "([%+%-]?%d+) to maximum Life")
		stats.energyShield = stats.energyShield + matchLineNumber(line, "([%+%-]?%d+) to maximum Energy Shield")
		stats.chaosRes = stats.chaosRes + matchLineNumber(line, "([%+%-]?%d+)%% to Chaos Resistance")
		stats.suppress = stats.suppress + matchLineNumber(line, "([%+%-]?%d+)%% chance to Suppress Spell Damage")
		stats.moveSpeed = stats.moveSpeed + matchLineNumber(line, "([%+%-]?%d+)%% increased Movement Speed")
		local genericBlock = (line:find("Block Attack Damage", 1, true) or line:find("Block Spell Damage", 1, true)) and 0 or matchLineNumber(line, "([%+%-]?%d+)%% [Cc]hance to Block")
		stats.block = stats.block
			+ genericBlock
			+ matchLineNumber(line, "([%+%-]?%d+)%% chance to Block Attack Damage")
			+ matchLineNumber(line, "([%+%-]?%d+)%% chance to Block Spell Damage")

		local allElemental = matchLineNumber(line, "([%+%-]?%d+)%% to all Elemental Resistances")
		local allRes = matchLineNumber(line, "([%+%-]?%d+)%% to all Resistances")
		stats.elementalRes = stats.elementalRes + allElemental * 3 + allRes * 3
		stats.chaosRes = stats.chaosRes + allRes

		for _, dualPattern in ipairs({
			"([%+%-]?%d+)%% to Fire and Cold Resistances",
			"([%+%-]?%d+)%% to Fire and Lightning Resistances",
			"([%+%-]?%d+)%% to Cold and Lightning Resistances",
		}) do
			stats.elementalRes = stats.elementalRes + matchLineNumber(line, dualPattern) * 2
		end
		for _, chaosPattern in ipairs({
			"([%+%-]?%d+)%% to Fire and Chaos Resistances",
			"([%+%-]?%d+)%% to Cold and Chaos Resistances",
			"([%+%-]?%d+)%% to Lightning and Chaos Resistances",
		}) do
			local value = matchLineNumber(line, chaosPattern)
			stats.elementalRes = stats.elementalRes + value
			stats.chaosRes = stats.chaosRes + value
		end
		stats.elementalRes = stats.elementalRes
			+ matchLineNumber(line, "([%+%-]?%d+)%% to Fire Resistance")
			+ matchLineNumber(line, "([%+%-]?%d+)%% to Cold Resistance")
			+ matchLineNumber(line, "([%+%-]?%d+)%% to Lightning Resistance")
	end

	stats.score = stats.life
		+ stats.energyShield * 0.35
		+ stats.elementalRes * 3
		+ stats.chaosRes * 4
		+ stats.suppress * 6
		+ stats.moveSpeed * 2
		+ stats.block * 4
	return stats
end

local function formatPressureStats(stats)
	local parts = { }
	if stats.life > 0 then
		t_insert(parts, formatStatValue(stats.life, "%.0f") .. " life")
	end
	if stats.elementalRes > 0 then
		t_insert(parts, formatStatValue(stats.elementalRes, "%.0f") .. " total ele res")
	end
	if stats.chaosRes > 0 then
		t_insert(parts, formatStatValue(stats.chaosRes, "%.0f") .. " chaos res")
	end
	if stats.suppress > 0 then
		t_insert(parts, formatStatValue(stats.suppress, "%.0f") .. " suppress")
	end
	if stats.moveSpeed > 0 then
		t_insert(parts, formatStatValue(stats.moveSpeed, "%.0f") .. " move speed")
	end
	if stats.block > 0 then
		t_insert(parts, formatStatValue(stats.block, "%.0f") .. " block")
	end
	if stats.energyShield > 0 and #parts < 3 then
		t_insert(parts, formatStatValue(stats.energyShield, "%.0f") .. " ES")
	end
	return #parts > 0 and t_concat(parts, ", ") or "No major defensive pressure relief found on the item."
end

local function getActiveEquipmentSlots(activeItemSet)
	if activeItemSet and activeItemSet.useSecondWeaponSet then
		return { "Weapon 1 Swap", "Weapon 2 Swap", "Helmet", "Body Armour", "Gloves", "Boots", "Amulet", "Ring 1", "Ring 2", "Ring 3", "Belt" }
	end
	return { "Weapon 1", "Weapon 2", "Helmet", "Body Armour", "Gloves", "Boots", "Amulet", "Ring 1", "Ring 2", "Ring 3", "Belt" }
end

local function advancedEntry(severity, headline, detail)
	return {
		severity = clamp(severity, 0, 100),
		headline = headline,
		detail = detail,
	}
end

local BuildHealthTabClass = newClass("BuildHealthTab", "ControlHost", "Control", function(self, build)
	self.ControlHost()
	self.Control()

	self.build = build
	self.controls.scrollBar = new("ScrollBarControl", {"TOPRIGHT", self, "TOPRIGHT"}, {0, 0, 18, 0}, 64, "VERTICAL", true)
end)

function BuildHealthTabClass:BuildReport()
	local env = self.build.calcsTab.mainEnv
	local player = env.player
	local output = player.output
	local skillFlags = player.mainSkill.skillFlags
	local configInput = self.build.configTab and self.build.configTab.input or { }
	local activeItemSet = self.build.itemsTab and self.build.itemsTab.activeItemSet or { }
	local items = self.build.itemsTab and self.build.itemsTab.items or { }

	local fireRes = output.FireResist or 0
	local coldRes = output.ColdResist or 0
	local lightningRes = output.LightningResist or 0
	local chaosRes = output.ChaosResist or 0
	local minElementalRes = m_min(fireRes, coldRes, lightningRes)
	local elementalResPass = fireRes >= ELEMENTAL_RESIST_CAP and coldRes >= ELEMENTAL_RESIST_CAP and lightningRes >= ELEMENTAL_RESIST_CAP
	local secondMinHit = output.SecondMinimalMaximumHitTaken or findSmallestNonZero({
		output.PhysicalMaximumHitTaken,
		output.FireMaximumHitTaken,
		output.ColdMaximumHitTaken,
		output.LightningMaximumHitTaken,
		output.ChaosMaximumHitTaken,
	})
	local effectiveRecovery = output.ComprehensiveTotalNetRegen or output.TotalNetRegen or 0
	local movementSpeed = (output.EffectiveMovementSpeedMod or 1) * 100
	local hitChance = output.HitChance or 100
	local critChance = output.CritChance or output.PreEffectiveCritChance or 0
	local lifePool = output.Life or 0
	local energyShieldPool = output.EnergyShieldRecoveryCap or output.EnergyShield or 0
	local spellSuppression = output.EffectiveSpellSuppressionChance or 0
	local blockChance = output.EffectiveBlockChance or 0
	local freezeAvoid = output.FreezeAvoidChance or 0
	local chillAvoid = output.ChillAvoidChance or 0
	local shockAvoid = output.ShockAvoidChance or 0
	local igniteAvoid = output.IgniteAvoidChance or 0
	local bleedAvoid = output.BleedAvoidChance or 0
	local curseAvoid = output.CurseAvoidChance or 0
	local minElementalAilmentAvoid = m_min(freezeAvoid, chillAvoid, shockAvoid, igniteAvoid)
	local igniteChance = weightedChance(output, critChance, "Ignite")
	local shockChance = weightedChance(output, critChance, "Shock")
	local freezeChance = weightedChance(output, critChance, "Freeze")
	local poisonChance = clamp(weightedChance(output, critChance, "Poison") + (output.ChaosPoisonChance or 0), 0, 100)
	local bleedChance = weightedChance(output, critChance, "Bleed")

	local cadenceInputs = { }
	if output.HitTime and output.HitTime > 0 then
		t_insert(cadenceInputs, scoreInverse(output.HitTime, 0.65, 0.18))
	elseif output.Speed and output.Speed > 0 then
		t_insert(cadenceInputs, scoreRange(output.Speed, 1.8, 6))
	end
	if output.Cooldown and output.Cooldown > 0 then
		t_insert(cadenceInputs, scoreInverse(output.Cooldown, 1.25, 0.25))
	end
	if output.TrapThrowingTime and output.TrapThrowingTime > 0 then
		t_insert(cadenceInputs, scoreInverse(output.TrapThrowingTime, 0.8, 0.24))
	end
	if output.MineLayingTime and output.MineLayingTime > 0 then
		t_insert(cadenceInputs, scoreInverse(output.MineLayingTime, 0.8, 0.24))
	end
	if output.TotemPlacementTime and output.TotemPlacementTime > 0 then
		t_insert(cadenceInputs, scoreInverse(output.TotemPlacementTime, 0.85, 0.28))
	end
	if output.WarcryCastTime and output.WarcryCastTime > 0 then
		t_insert(cadenceInputs, scoreInverse(output.WarcryCastTime, 1.0, 0.35))
	end
	local cadenceScore = #cadenceInputs > 0 and average(cadenceInputs) or 70

	local critScore = nil
	if critChance > 0 and (output.CritMultiplier or 0) >= 180 then
		critScore = scoreRange(critChance, 20, 100)
	end

	local resourceChecks = { }
	local function addResourceCheck(label, flatCost, costPerSecond, unreserved, recovery, extraRecovery)
		local totalCost = (flatCost or 0) + (costPerSecond or 0)
		if totalCost <= 0 then
			return
		end
		local sustainRate = (recovery or 0) + (extraRecovery or 0)
		local burstScore = flatCost and flatCost > 0 and scoreRange((unreserved or 0) / m_max(flatCost, 1), 1, 8) or 100
		local sustainScore = costPerSecond and costPerSecond > 0 and scoreRange(sustainRate / costPerSecond, 0.6, 1.2) or 100
		local score = average({ burstScore, sustainScore })
		t_insert(resourceChecks, {
			label = label,
			score = score,
			flatCost = flatCost or 0,
			costPerSecond = costPerSecond or 0,
			unreserved = unreserved or 0,
			recovery = sustainRate,
		})
	end

	addResourceCheck("Mana", output.ManaCost, output.ManaPerSecondCost, output.ManaUnreserved, output.ComprehensiveNetManaRegen or output.ManaRegenRecovery, output.ManaLeechGainRate)
	addResourceCheck("Life", output.LifeCost, output.LifePerSecondCost, output.LifeUnreserved, output.ComprehensiveNetLifeRegen or output.NetLifeRegen, output.LifeLeechGainRate)
	addResourceCheck("Energy Shield", output.ESCost, output.ESPerSecondCost, output.EnergyShield, output.ComprehensiveNetEnergyShieldRegen or output.NetEnergyShieldRegen, output.EnergyShieldLeechGainRate)
	addResourceCheck("Rage", output.RageCost, output.RagePerSecondCost, output.Rage, output.RageRegenRecovery, 0)

	local sustainScore = average({
		#resourceChecks > 0 and average((function()
			local scores = { }
			for _, check in ipairs(resourceChecks) do
				t_insert(scores, check.score)
			end
			return scores
		end)()) or 100,
		output.TotalBuildDegen and output.TotalBuildDegen > 0 and scoreRange(effectiveRecovery, 0, m_max(output.TotalBuildDegen * 0.6, 250)) or 100,
	})

	local survivabilityScore = average({
		scoreLog(output.TotalEHP or 0, 15000, 180000),
		scoreLog(secondMinHit, 7000, 45000),
		average({
			scoreRange(fireRes, 50, ELEMENTAL_RESIST_CAP),
			scoreRange(coldRes, 50, ELEMENTAL_RESIST_CAP),
			scoreRange(lightningRes, 50, ELEMENTAL_RESIST_CAP),
		}),
		scoreRange(chaosRes, -40, 75),
	})

	local damageConsistencyScore = average({
		skillFlags.attack and skillFlags.hit and scoreRange(hitChance, 85, 100) or 100,
		cadenceScore,
		critScore or 80,
		player.mainSkill.skillFlags.disable and 0 or 100,
	})

	local recoveryScore = average({
		scoreRange((m_max(output.ComprehensiveNetLifeRegen or output.NetLifeRegen or 0, 0) / m_max(lifePool, 1)) * 100, 2, 18),
		energyShieldPool > 0 and scoreRange((m_max(output.ComprehensiveNetEnergyShieldRegen or output.NetEnergyShieldRegen or 0, 0) / m_max(energyShieldPool, 1)) * 100, 2, 24) or nil,
		scoreRange((m_max(output.LifeLeechGainRate or 0, 0) + m_max(output.EnergyShieldLeechGainRate or 0, 0)) / m_max(lifePool + energyShieldPool, 1) * 100, 1, 15),
	})

	local mobilityScore = average({
		scoreRange(movementSpeed, 108, 165),
		cadenceScore,
	})

	local dimensions = {
		{
			key = "survivability",
			label = "Survivability",
			score = survivabilityScore,
			summary = not elementalResPass and "Elemental resists are not fully capped."
				or secondMinHit < 12000 and "Effective max hit is on the soft side."
				or "Hit pool and max hit are in a workable range.",
		},
		{
			key = "damageConsistency",
			label = "Damage Consistency",
			score = damageConsistencyScore,
			summary = skillFlags.attack and hitChance < 100 and "Miss chance is trimming real damage output."
				or critScore and critScore < 55 and "Crit uptime is too swingy for a crit-leaning setup."
				or cadenceScore < 55 and "Main skill cadence is slow enough to feel clunky."
				or "Damage delivery is mostly stable.",
		},
		{
			key = "sustain",
			label = "Sustain",
			score = sustainScore,
			summary = sustainScore < 50 and "Skill costs or self-damage are outrunning sustain."
				or sustainScore < 75 and "Resource sustain is workable but not comfortable."
				or "Resource loops look stable.",
		},
		{
			key = "recovery",
			label = "Recovery",
			score = recoveryScore,
			summary = recoveryScore < 45 and "Bounce-back after taking damage is limited."
				or recoveryScore < 75 and "Recovery exists, but it is not yet forgiving."
				or "The build can recover well between hits.",
		},
		{
			key = "mobility",
			label = "Mobility",
			score = mobilityScore,
			summary = movementSpeed < 120 and "Movement speed is dragging map feel down."
				or cadenceScore < 55 and "Skill tempo is reducing overall responsiveness."
				or "Traversal and action tempo are comfortable.",
		},
	}

	local overallScore = (
		survivabilityScore * 1.3 +
		damageConsistencyScore * 1.2 +
		sustainScore +
		recoveryScore +
		mobilityScore
	) / 5.5

	local issues = { }
	local function addIssue(severity, title, detail, recommendation)
		t_insert(issues, {
			severity = clamp(severity, 0, 100),
			title = title,
			detail = detail,
			recommendation = recommendation,
		})
	end

	if not elementalResPass then
		addIssue(
			95 + (ELEMENTAL_RESIST_CAP - minElementalRes),
			"Elemental resistance cap is broken",
			s_format("Lowest elemental resistance is %d%%. Any uncapped element makes incoming hits feel much harsher than the sidebar hit pool suggests.", minElementalRes),
			"Recover missing resistance on gear, jewels, flask suffixes, or aura coverage before chasing more damage."
		)
	end
	if skillFlags.attack and skillFlags.hit and hitChance < 100 then
		addIssue(
			60 + (100 - hitChance) * 1.8,
			"Attack hit chance is not capped",
			s_format("Current hit chance is %.1f%%. Misses lower effective DPS and make on-hit effects, sustain, and ailment application feel unreliable.", hitChance),
			"Add accuracy, Precision, weapon quality, or 'hits can't be evaded' style solutions until displayed hit chance reaches 100%."
		)
	end
	if player.mainSkill.skillFlags.disable then
		addIssue(
			100,
			"Main skill is currently disabled",
			player.mainSkill.disableReason or "The active setup cannot function in the current state.",
			"Fix the skill requirement or config blocker first; every other health metric is secondary until the main skill is active."
		)
	end
	if output.TotalBuildDegen and output.TotalBuildDegen > 0 and effectiveRecovery < 0 then
		addIssue(
			92 + m_min(8, m_abs(effectiveRecovery) / 200),
			"Self-damage is winning the recovery race",
			s_format("Total net recovery is %s per second while build degen is active. The build will feel fragile even when incoming enemy damage is low.", formatStatValue(effectiveRecovery, "%+.1f")),
			"Raise net recovery, reduce self-damage uptime, or move some sustain from conditional sources into always-on sources."
		)
	end
	for _, check in ipairs(resourceChecks) do
		if check.score < 60 then
			addIssue(
				60 + (60 - check.score) * 0.7,
				check.label.." sustain is strained",
				s_format("%s spend is higher than the current comfort zone. Burst cost %s, sustained spend %s/s, available recovery %s/s.", check.label, formatStatValue(check.flatCost, "%.1f"), formatStatValue(check.costPerSecond, "%.1f"), formatStatValue(check.recovery, "%.1f")),
				"Reduce cost, raise recovery/leech, or increase the unreserved pool for this resource."
			)
		end
	end
	if secondMinHit > 0 and secondMinHit < 12000 then
		addIssue(
			55 + (12000 - secondMinHit) / 250,
			"Effective max hit is low",
			s_format("The effective maximum hit taken is about %s. Spikes will punch through even if recovery looks acceptable on paper.", formatStatValue(secondMinHit, "%.0f")),
			"Add max hit layers first: mitigation, guard uptime, suppression/block coverage, or raw life/ES."
		)
	end
	if chaosRes < 0 and not output.ChaosInoculation then
		addIssue(
			40 + m_abs(chaosRes) * 0.7,
			"Chaos resistance is in the red",
			s_format("Chaos resistance is %d%%. Degens and chaos hits will create pressure that the build may not otherwise account for.", chaosRes),
			"Lift chaos resistance toward at least 0%%, then toward cap if the build is intended for harder content."
		)
	end
	if movementSpeed < 120 then
		addIssue(
			35 + (120 - movementSpeed) * 0.7,
			"Movement speed is holding the build back",
			s_format("Effective movement speed is %s%% of baseline. Even strong builds feel worse to play when movement speed sits this low.", formatStatValue(movementSpeed, "%.0f")),
			"Boot speed, flask uptime, travel skill tempo, and action speed are the fastest ways to improve feel here."
		)
	end
	if critScore and critScore < 55 then
		addIssue(
			45 + (55 - critScore),
			"Crit profile is inconsistent",
			s_format("Effective crit chance is %s%% with crit multiplier at %s%%. Damage will swing harder than it needs to.", formatStatValue(critChance, "%.1f"), formatStatValue(output.CritMultiplier or 0, "%.0f")),
			"Stabilize crit chance before adding more crit multi; the build will feel smoother and DPS will translate better."
		)
	end
	if cadenceScore < 50 then
		addIssue(
			48 + (50 - cadenceScore),
			"Main skill cadence is clunky",
			"The active skill is spending too much time on wind-up, placement, cooldown, or channel commitment, which makes the build feel sticky in real play.",
			"Raise attack/cast speed, lower cooldowns, or swap setup pieces that force long downtime between meaningful actions."
		)
	end
	t_sort(issues, function(a, b)
		return a.severity > b.severity
	end)
	do
		local deduped = { }
		local seen = { }
		for _, issue in ipairs(issues) do
			local key = issue.title .. "\n" .. issue.detail .. "\n" .. issue.recommendation
			if not seen[key] then
				seen[key] = true
				t_insert(deduped, issue)
			end
		end
		issues = deduped
	end

	local integrity = {
		{
			label = "Elemental Resistances",
			status = elementalResPass and "PASS" or "FAIL",
			detail = s_format("Fire %d%%, Cold %d%%, Lightning %d%%", fireRes, coldRes, lightningRes),
		},
		{
			label = "Attack Accuracy",
			status = not (skillFlags.attack and skillFlags.hit) and "INFO" or (hitChance >= 100 and "PASS" or "FAIL"),
			detail = skillFlags.attack and skillFlags.hit and s_format("Displayed hit chance %.1f%%", hitChance) or "Not applicable for the current skill profile",
		},
		{
			label = "Main Skill State",
			status = player.mainSkill.skillFlags.disable and "FAIL" or "PASS",
			detail = player.mainSkill.skillFlags.disable and (player.mainSkill.disableReason or "Skill is disabled") or "Active skill is functional",
		},
		{
			label = "Self-Sustain",
			status = sustainScore >= 60 and "PASS" or "FAIL",
			detail = output.TotalBuildDegen and output.TotalBuildDegen > 0 and s_format("Net recovery %s/s with %s build degen", formatStatValue(effectiveRecovery, "%+.1f"), formatStatValue(output.TotalBuildDegen, "%.1f")) or "No self-damage pressure detected",
		},
	}

	local overviewMetrics = {
		{ label = output.FullDPS and output.FullDPS > 0 and "Full DPS" or output.CombinedDPS and output.CombinedDPS > 0 and "Combined DPS" or "Hit/DoT DPS", value = formatStatValue(output.FullDPS and output.FullDPS > 0 and output.FullDPS or output.CombinedDPS and output.CombinedDPS > 0 and output.CombinedDPS or (output.TotalDPS or 0) + (output.TotalDot or 0), "%.1f") },
		{ label = "Effective Hit Pool", value = formatStatValue(output.TotalEHP or 0, "%.0f") },
		{ label = "Eff. Max Hit", value = formatStatValue(secondMinHit, "%.0f") },
		{ label = "Total Net Recovery", value = formatStatValue(effectiveRecovery, "%+.1f").."/s" },
		{ label = "Move Speed", value = formatStatValue(movementSpeed, "%.0f").."%" },
		{ label = "Hit Chance", value = skillFlags.attack and skillFlags.hit and (formatStatValue(hitChance, "%.1f").."%") or "N/A" },
		{ label = "Chaos Resistance", value = output.ChaosInoculation and "Immune" or (formatStatValue(chaosRes, "%.0f").."%") },
		{ label = "Suppression / Block", value = s_format("%s%% / %s%%", formatStatValue(output.EffectiveSpellSuppressionChance or 0, "%.0f"), formatStatValue(output.EffectiveBlockChance or 0, "%.0f")) },
	}

	local grade
	if overallScore >= 85 then
		grade = "Dialed In"
	elseif overallScore >= 70 then
		grade = "Stable"
	elseif overallScore >= 55 then
		grade = "Uneven"
	elseif overallScore >= 40 then
		grade = "Under Pressure"
	else
		grade = "Fragile"
	end

	local diagnosis
	if issues[1] then
		diagnosis = issues[1].title
		if issues[2] then
			diagnosis = diagnosis .. " and " .. issues[2].title:lower()
		end
	else
		diagnosis = "No major friction points detected in the active setup."
	end

	local breakpointEntries = { }
	local function addBreakpoint(severity, headline, detail)
		t_insert(breakpointEntries, advancedEntry(severity, headline, detail))
	end
	if not elementalResPass then
		addBreakpoint(
			98,
			s_format("Elemental cap broken: %d / %d / %d", fireRes, coldRes, lightningRes),
			s_format("The build is still %d%% short on the lowest element. This is the single most valuable breakpoint to recover first.", ELEMENTAL_RESIST_CAP - minElementalRes)
		)
	else
		local lowestOvercap = m_min(fireRes - ELEMENTAL_RESIST_CAP, coldRes - ELEMENTAL_RESIST_CAP, lightningRes - ELEMENTAL_RESIST_CAP)
		addBreakpoint(
			lowestOvercap < 10 and 62 or 18,
			s_format("Elemental overcap: lowest buffer %d%%", lowestOvercap),
			lowestOvercap < 10 and "Exposure, map mods, and altars can still push the build into a fragile state." or "Elemental caps are stable enough to survive common resistance pressure."
		)
	end
	addBreakpoint(
		spellSuppression < 100 and (45 + (100 - spellSuppression) * 0.45) or 16,
		s_format("Spell suppression: %s%%", formatStatValue(spellSuppression, "%.0f")),
		spellSuppression < 100 and s_format("%s%% short of the 100%% spell-hit breakpoint.", formatStatValue(100 - spellSuppression, "%.0f")) or "Fully capped; spell hits are consistently reduced."
	)
	if skillFlags.attack and skillFlags.hit then
		addBreakpoint(
			hitChance < 100 and (58 + (100 - hitChance) * 1.2) or 14,
			s_format("Attack hit chance: %s%%", formatStatValue(hitChance, "%.1f")),
			hitChance < 100 and "Accuracy is still below the clean 100% breakpoint for hit consistency and ailment application." or "Accuracy is capped for the active attack profile."
		)
	end
	addBreakpoint(
		minElementalAilmentAvoid < 100 and (40 + (100 - minElementalAilmentAvoid) * 0.5) or 20,
		s_format("Elemental ailment avoid: %d / %d / %d / %d", freezeAvoid, chillAvoid, shockAvoid, igniteAvoid),
		minElementalAilmentAvoid < 100 and "The build is not yet ailment-clean. Stormshroud-style conversions or one more avoidance source can still flip this breakpoint." or "Freeze, chill, shock, and ignite avoidance are fully covered."
	)
	addBreakpoint(
		chaosRes < 0 and 78 or chaosRes < 75 and 32 or 14,
		s_format("Chaos resistance: %d%%", chaosRes),
		chaosRes < 0 and "Crossing 0% is still a meaningful survivability breakpoint. The build is currently exposed to chaos hits and degens." or chaosRes < 75 and "Chaos is functional but still below the late-game cap." or "Chaos resistance is fully capped."
	)
	if blockChance > 0 then
		addBreakpoint(
			blockChance < 50 and (22 + (50 - blockChance) * 0.8) or 12,
			s_format("Block coverage: %s%%", formatStatValue(blockChance, "%.0f")),
			blockChance < 50 and "If the build is leaning on block, it is still below the first comfortable breakpoint." or "Block coverage is contributing meaningfully to live tankiness."
		)
	end
	t_sort(breakpointEntries, function(a, b)
		return a.severity > b.severity
	end)

	local ailmentEntries = { }
	local offensiveAilments = {
		{ label = "Ignite", chance = igniteChance },
		{ label = "Poison", chance = poisonChance },
		{ label = "Bleed", chance = bleedChance },
		{ label = "Shock", chance = shockChance },
		{ label = "Freeze", chance = freezeChance },
	}
	t_sort(offensiveAilments, function(a, b)
		return a.chance > b.chance
	end)
	local shownOffensiveAilments = 0
	for _, ailment in ipairs(offensiveAilments) do
		if ailment.chance > 0 and shownOffensiveAilments < 3 then
			shownOffensiveAilments = shownOffensiveAilments + 1
			t_insert(ailmentEntries, advancedEntry(
				ailment.chance < 60 and 58 or 24,
				s_format("%s coverage: %s%% per hit", ailment.label, formatStatValue(ailment.chance, "%.1f")),
				ailment.chance < 60 and "This ailment is present, but not yet reliable enough to count on in boss uptime or ramp math." or "Application looks reliable enough to treat as part of the core rotation."
			))
		end
	end
	if shownOffensiveAilments == 0 then
		t_insert(ailmentEntries, advancedEntry(
			22,
			"Offensive ailments: none detected on the main skill",
			"The active setup is not currently presenting ignite, poison, bleed, shock, or freeze as a meaningful output lever."
		))
	end
	t_insert(ailmentEntries, advancedEntry(
		minElementalAilmentAvoid < 100 and 72 or 16,
		s_format("Elemental ailment defence: %d / %d / %d / %d", freezeAvoid, chillAvoid, shockAvoid, igniteAvoid),
		minElementalAilmentAvoid < 100 and "At least one elemental ailment still gets through. This remains a real gameplay tax in high-pressure mapping and bossing." or "Elemental ailment defence is effectively complete."
	))
	t_insert(ailmentEntries, advancedEntry(
		m_min(bleedAvoid, curseAvoid) < 100 and 54 or 18,
		s_format("Bleed / curse defence: %d%% / %d%%", bleedAvoid, curseAvoid),
		m_min(bleedAvoid, curseAvoid) < 100 and "Bleed and curse coverage are still partial. One missing suffix or flask can create more pressure than raw EHP suggests." or "Bleed and curse defence are fully covered."
	))

	local defensiveEntries = {
		advancedEntry(
			(spellSuppression < 100 and blockChance < 35) and 74 or 24,
			s_format("Spell layer: %s%% suppression / %s%% block", formatStatValue(spellSuppression, "%.0f"), formatStatValue(blockChance, "%.0f")),
			(spellSuppression < 100 and blockChance < 35) and "The build does not yet have a convincing spell-hit answer. This is the clearest missing defence layer." or "There is at least one real spell defence layer online."
		),
		advancedEntry(
			(secondMinHit > 0 and secondMinHit < 15000) and 68 or 20,
			s_format("Burst layer: %s effective max hit", formatStatValue(secondMinHit, "%.0f")),
			(secondMinHit > 0 and secondMinHit < 15000) and "Max hit is still soft for harder content. Armour/evasion alone are not closing the burst problem yet." or "Burst handling is in a workable range for the current setup."
		),
		advancedEntry(
			(effectiveRecovery < 0 or recoveryScore < 55) and 64 or 18,
			s_format("Recovery loop: %s/s net, %s score", formatStatValue(effectiveRecovery, "%+.1f"), formatStatValue(recoveryScore, "%.0f")),
			(effectiveRecovery < 0 or recoveryScore < 55) and "Bounce-back after damage is still weak or conditional. Recovery is lagging behind the build's exposure profile." or "Recovery is supporting the build instead of merely patching holes."
		),
		advancedEntry(
			(chaosRes < 0 or minElementalAilmentAvoid < 100) and 60 or 20,
			s_format("Non-hit layer: %d%% chaos, %d%% min ailment avoid", chaosRes, minElementalAilmentAvoid),
			(chaosRes < 0 or minElementalAilmentAvoid < 100) and "Degens and ailment pressure are still an underbuilt part of the defence package." or "Chaos and ailment pressure are reasonably controlled."
		),
	}

	local gearEntries = { }
	local gearStats = { }
	local rareUpgradeCandidates = { }
	local totalElementalPressure = 0
	local totalChaosPressure = 0
	for _, slotName in ipairs(getActiveEquipmentSlots(activeItemSet)) do
		local slot = activeItemSet[slotName]
		local item = slot and items[slot.selItemId or 0]
		if item then
			local stats = parseItemPressure(item)
			local entry = {
				slotName = slotName,
				label = slotName:gsub(" Swap", ""):gsub("^Weapon 1$", "Main Hand"):gsub("^Weapon 2$", "Off Hand"),
				item = item,
				stats = stats,
			}
			t_insert(gearStats, entry)
			totalElementalPressure = totalElementalPressure + stats.elementalRes
			totalChaosPressure = totalChaosPressure + stats.chaosRes
			if item.rarity == "RARE" and slotName ~= "Weapon 1" and slotName ~= "Weapon 2" and slotName ~= "Weapon 1 Swap" and slotName ~= "Weapon 2 Swap" then
				t_insert(rareUpgradeCandidates, entry)
			end
		end
	end
	t_sort(gearStats, function(a, b)
		return a.stats.elementalRes > b.stats.elementalRes
	end)
	if totalElementalPressure > 0 and gearStats[1] and gearStats[2] then
		local topShare = safeDiv(gearStats[1].stats.elementalRes + gearStats[2].stats.elementalRes, totalElementalPressure) * 100
		t_insert(gearEntries, advancedEntry(
			topShare >= 55 and 66 or 24,
			s_format("Resistance burden: %s + %s carry %s%%", gearStats[1].label, gearStats[2].label, formatStatValue(topShare, "%.0f")),
			topShare >= 55 and "Elemental caps are concentrated into a small number of slots. Upgrading around them will be awkward until that burden is spread out." or "Elemental resistance pressure is reasonably distributed across the current gear."
		))
	end
	if totalChaosPressure > 0 then
		t_sort(gearStats, function(a, b)
			return a.stats.chaosRes > b.stats.chaosRes
		end)
		if gearStats[1] and safeDiv(gearStats[1].stats.chaosRes, totalChaosPressure) * 100 >= 45 then
			local chaosShare = safeDiv(gearStats[1].stats.chaosRes, totalChaosPressure) * 100
			t_insert(gearEntries, advancedEntry(
				52,
				s_format("Chaos burden: %s carries %s%%", gearStats[1].label, formatStatValue(chaosShare, "%.0f")),
				"Most of the visible chaos resistance is concentrated in one slot. That slot is doing more structural work than it should."
			))
		end
	end
	t_sort(rareUpgradeCandidates, function(a, b)
		return a.stats.score < b.stats.score
	end)
	for index = 1, m_min(2, #rareUpgradeCandidates) do
		local candidate = rareUpgradeCandidates[index]
		t_insert(gearEntries, advancedEntry(
			70 - index * 8,
			s_format("Weak rare slot: %s", candidate.label),
			formatPressureStats(candidate.stats)
		))
	end
	local bootsEntry = nil
	for _, entry in ipairs(gearStats) do
		if entry.slotName == "Boots" then
			bootsEntry = entry
			break
		end
	end
	if bootsEntry and bootsEntry.stats.moveSpeed < 25 then
		t_insert(gearEntries, advancedEntry(
			48,
			s_format("Boots utility: %s%% local move speed", formatStatValue(bootsEntry.stats.moveSpeed, "%.0f")),
			"Boots are not carrying enough movement pressure relief. This is usually one of the fastest feel upgrades in the whole build."
		))
	end
	if #gearEntries == 0 then
		t_insert(gearEntries, advancedEntry(
			20,
			"Gear pressure: no obvious hotspot detected",
			"The current gear loadout is not showing one unusually weak or overburdened slot from the visible defensive lines."
		))
	end

	local flaskEntries = { }
	local equippedFlasks = 0
	local activeFlasks = 0
	local utilityFlasks = 0
	local activeUtilityFlasks = 0
	local emptyFlasks = 0
	local hasActiveQuicksilver = false
	for flaskIndex = 1, 5 do
		local slotName = "Flask " .. flaskIndex
		local slot = activeItemSet[slotName]
		local item = slot and items[slot.selItemId or 0]
		if item then
			equippedFlasks = equippedFlasks + 1
			local itemName = item.title or item.baseName or item.name or ""
			local isUtility = not itemName:find("Life Flask", 1, true) and not itemName:find("Mana Flask", 1, true) and not itemName:find("Hybrid Flask", 1, true)
			if isUtility then
				utilityFlasks = utilityFlasks + 1
			end
			if slot.active then
				activeFlasks = activeFlasks + 1
				if isUtility then
					activeUtilityFlasks = activeUtilityFlasks + 1
				end
				if itemName:find("Quicksilver", 1, true) then
					hasActiveQuicksilver = true
				end
			end
		else
			emptyFlasks = emptyFlasks + 1
		end
	end
	t_insert(flaskEntries, advancedEntry(
		(activeUtilityFlasks == 0 and utilityFlasks > 0) and 68 or emptyFlasks > 0 and 52 or 18,
		s_format("Active flasks: %d / %d equipped (%d utility active)", activeFlasks, equippedFlasks, activeUtilityFlasks),
		(activeUtilityFlasks == 0 and utilityFlasks > 0) and "Utility flask power exists on the belt, but it is not configured into the live calc right now." or emptyFlasks > 0 and "There is still free flask space. That is an unusually cheap source of health or utility." or "Flask coverage is at least represented in the active calc set."
	))
	t_insert(flaskEntries, advancedEntry(
		configInput.enemyIsBoss == "None" and 58 or 20,
		s_format("Boss profile: %s", configInput.enemyIsBoss or "Pinnacle"),
		configInput.enemyIsBoss == "None" and "The active config is still in a non-boss profile, so upgrade readouts will overstate late-game comfort and ailment application." or "The calc is using a boss profile, which makes upgrade tradeoffs more realistic."
	))
	if movementSpeed < 130 and not hasActiveQuicksilver then
		t_insert(flaskEntries, advancedEntry(
			46,
			"No active Quicksilver coverage",
			"Movement speed is already on the slow side, and the flask setup is not currently offsetting it."
		))
	end
	if configInput.conditionMoving and (configInput.conditionStationary or 0) > 0 then
		t_insert(flaskEntries, advancedEntry(
			80,
			"Config contradiction: moving and stationary are both enabled",
			"At least one of those assumptions should be removed before treating the dashboard as upgrade truth."
		))
	end
	if configInput.conditionFullLife and (output.TotalBuildDegen or 0) > 0 then
		t_insert(flaskEntries, advancedEntry(
			72,
			"Config mismatch: Full Life forced while self-damage is active",
			"The current config is assuming a cleaner life state than the build's own recovery loop suggests."
		))
	end
	if configInput.conditionEnemyShocked and (configInput.conditionShockEffect or 0) >= 20 and shockChance < 60 then
		t_insert(flaskEntries, advancedEntry(
			70,
			s_format("Shock assumption looks optimistic: %s%% effect", formatStatValue(configInput.conditionShockEffect or 0, "%.0f")),
			s_format("Weighted shock application is only %s%% per hit. That may be fine for mapping, but it is not a safe bossing assumption.", formatStatValue(shockChance, "%.1f"))
		))
	end
	if configInput.conditionEnemyIgnited and igniteChance < 60 then
		t_insert(flaskEntries, advancedEntry(
			62,
			"Enemy ignite assumption looks optimistic",
			s_format("Weighted ignite application is only %s%% per hit, so some conditional damage may be arriving too early in the model.", formatStatValue(igniteChance, "%.1f"))
		))
	end
	if #flaskEntries <= 2 then
		t_insert(flaskEntries, advancedEntry(
			18,
			"Config sanity: no major mismatch detected",
			"The active flask state and the current configuration profile are broadly coherent."
		))
	end

	local upgradeEntries = { }
	local usedUpgradeSlots = { }
	local function addUpgrade(severity, headline, detail, slotName)
		if slotName and usedUpgradeSlots[slotName] then
			return
		end
		if slotName then
			usedUpgradeSlots[slotName] = true
		end
		t_insert(upgradeEntries, advancedEntry(severity, headline, detail))
	end
	local function findRareCandidate(predicate)
		for _, candidate in ipairs(rareUpgradeCandidates) do
			if (not usedUpgradeSlots[candidate.slotName]) and predicate(candidate) then
				return candidate
			end
		end
		for _, candidate in ipairs(rareUpgradeCandidates) do
			if not usedUpgradeSlots[candidate.slotName] then
				return candidate
			end
		end
	end
	if not elementalResPass then
		local candidate = findRareCandidate(function(entry)
			return entry.stats.elementalRes < 45
		end)
		addUpgrade(
			92,
			s_format("Re-cap elemental res on %s", candidate and candidate.label or "a flexible rare slot"),
			s_format("You need about %d%% more resistance on the lowest element. Fixing that breakpoint is worth more than almost any offensive upgrade.", ELEMENTAL_RESIST_CAP - minElementalRes),
			candidate and candidate.slotName
		)
	end
	if spellSuppression < 100 then
		local candidate = findRareCandidate(function(entry)
			return (entry.slotName == "Helmet" or entry.slotName == "Body Armour" or entry.slotName == "Gloves" or entry.slotName == "Boots") and entry.stats.suppress < 10
		end)
		addUpgrade(
			84,
			s_format("Finish suppression on %s", candidate and candidate.label or "an armour slot"),
			s_format("The build is %s%% short of cap. One clean suppression suffix or base choice can still close a major defensive breakpoint.", formatStatValue(100 - spellSuppression, "%.0f")),
			candidate and candidate.slotName
		)
	end
	if chaosRes < 30 and not output.ChaosInoculation then
		local candidate = findRareCandidate(function(entry)
			return entry.stats.chaosRes < 25
		end)
		addUpgrade(
			76,
			s_format("Push chaos resistance on %s", candidate and candidate.label or "a rare slot"),
			chaosRes < 0 and "Crossing into positive chaos resistance is still one of the best survivability upgrades available." or "Chaos resistance is serviceable, but one more source would calm degen and incidental hit pressure.",
			candidate and candidate.slotName
		)
	end
	if lifePool > 0 and lifePool < 4500 then
		local candidate = findRareCandidate(function(entry)
			return entry.stats.life < 60
		end)
		addUpgrade(
			72,
			s_format("Add a real life roll to %s", candidate and candidate.label or "a rare slot"),
			"Several upgrade paths are still lower value than simply replacing a weak or missing life suffix with a meaningful tier.",
			candidate and candidate.slotName
		)
	end
	if bootsEntry and bootsEntry.item and bootsEntry.item.rarity == "RARE" and bootsEntry.stats.moveSpeed < 30 and movementSpeed < 135 then
		addUpgrade(
			58,
			"Upgrade boots for movement pressure",
			"Higher boots speed is still one of the cleanest feel upgrades available, and it can often carry extra life, chaos, or suppression at the same time.",
			bootsEntry.slotName
		)
	end
	if #upgradeEntries == 0 then
		local candidate = rareUpgradeCandidates[1]
		addUpgrade(
			24,
			s_format("Next flexible slot: %s", candidate and candidate.label or "Rare gear"),
			candidate and (formatPressureStats(candidate.stats) .. ". This is the cleanest place to buy life, chaos, suppression, or resistance at the same time.") or "The current build does not present an obvious single-slot upgrade target from visible defensive lines alone."
		)
	end

	local advancedCards = {
		{
			title = "Breakpoint Analysis",
			subtitle = "Hard caps and thresholds that are still defining how the build plays.",
			entries = { t_unpack(breakpointEntries, 1, m_min(4, #breakpointEntries)) },
		},
		{
			title = "Ailment Coverage",
			subtitle = "Offensive application on the active skill plus defensive ailment cleanliness.",
			entries = ailmentEntries,
		},
		{
			title = "Defensive Layer Gaps",
			subtitle = "The specific layers that are still thin compared to the build's current exposure profile.",
			entries = defensiveEntries,
		},
		{
			title = "Gear Pressure Hotspots",
			subtitle = "Where the current gear is over-carrying or under-contributing.",
			entries = gearEntries,
		},
		{
			title = "Flask + Config Sanity",
			subtitle = "Checks for misleading assumptions in the live calc set.",
			entries = flaskEntries,
		},
		{
			title = "Next Best Upgrades",
			subtitle = "Upgrade targets picked from the current gaps and weakest flexible slots.",
			entries = upgradeEntries,
		},
	}

	return {
		overallScore = overallScore,
		grade = grade,
		diagnosis = diagnosis,
		dimensions = dimensions,
		issues = issues,
		integrity = integrity,
		overviewMetrics = overviewMetrics,
		advancedCards = advancedCards,
	}
end

function BuildHealthTabClass:MeasureIssueHeight(width, issue)
	local titleLines = wrapLines(issue.title, 16, width)
	local detailLines = wrapLines(issue.detail, 16, width)
	local recommendationLines = wrapLines(issue.recommendation, 16, width)
	return 16 + #titleLines * 18 + #detailLines * 16 + #recommendationLines * 16 + 24
end

function BuildHealthTabClass:MeasureIntegrityHeight(width, report)
	local usableWidth = width - 32
	local columns = usableWidth >= 700 and 2 or 1
	local cardWidth = m_floor((usableWidth - (columns - 1) * 12) / columns)
	local rows = { }
	for index, item in ipairs(report.integrity) do
		local lineCount = #wrapLines(item.detail, 16, cardWidth - 28)
		local height = 62 + lineCount * 16
		local row = m_floor((index - 1) / columns) + 1
		rows[row] = m_max(rows[row] or 0, height)
	end
	local total = 58
	for _, height in ipairs(rows) do
		total = total + height + 12
	end
	return total
end

function BuildHealthTabClass:MeasureRadarPanelHeight(width, report)
	local scoreWidth = width - 28
	local total = 236
	for _, dimension in ipairs(report.dimensions) do
		total = total + 22 + #wrapLines(dimension.summary, 14, scoreWidth - 8) * 14
	end
	return m_max(336, total + 16)
end

function BuildHealthTabClass:MeasureAdvancedCardHeight(width, card)
	local total = 62
	if card.subtitle then
		total = total + #wrapLines(card.subtitle, 14, width - 24) * 14 + 8
	end
	for _, entry in ipairs(card.entries) do
		local headlineLines = wrapLines(entry.headline, 16, width - 24)
		local detailLines = wrapLines(entry.detail, 14, width - 24)
		total = total + #headlineLines * 16 + #detailLines * 14 + 12
	end
	return total + 8
end

function BuildHealthTabClass:MeasureAdvancedHeight(width, report)
	local usableWidth = width - 32
	local columns = usableWidth >= 900 and 2 or 1
	local cardWidth = m_floor((usableWidth - (columns - 1) * 12) / columns)
	local rows = { }
	for index, card in ipairs(report.advancedCards) do
		local row = m_floor((index - 1) / columns) + 1
		rows[row] = m_max(rows[row] or 0, self:MeasureAdvancedCardHeight(cardWidth, card))
	end
	local total = 58
	for _, height in ipairs(rows) do
		total = total + height + 12
	end
	return total
end

function BuildHealthTabClass:MeasureContentHeight(viewPort, report)
	local contentWidth = viewPort.width - 28
	local gap = 16
	local height = 108

	local wide = contentWidth >= 980
	local radarHeight = self:MeasureRadarPanelHeight(wide and m_floor(contentWidth * 0.42) or contentWidth, report)
	local issuesHeight = 82
	local issueWidth = wide and m_floor(contentWidth * 0.56) - 24 or contentWidth - 24
	if #report.issues == 0 then
		issuesHeight = issuesHeight + #wrapLines("No urgent pressure points detected from the live calc output. If the build still feels off, the friction is likely mechanical or config-specific rather than a headline stat failure.", 16, issueWidth) * 16
	end
	for index = 1, m_min(4, #report.issues) do
		issuesHeight = issuesHeight + self:MeasureIssueHeight(issueWidth, report.issues[index])
	end
	height = height + (wide and m_max(radarHeight, issuesHeight) or radarHeight + gap + issuesHeight) + gap
	height = height + self:MeasureIntegrityHeight(contentWidth, report) + gap
	height = height + self:MeasureAdvancedHeight(contentWidth, report) + gap
	height = height + 228
	return height
end

function BuildHealthTabClass:DrawScoreBar(x, y, width, label, score, summary)
	local barX = x + 150
	local barWidth = width - 210
	local color = metricColor(score)
	DrawString(x, y, "LEFT", 16, "VAR", "^7" .. label)
	DrawString(x + width, y, "RIGHT", 16, "VAR", color .. formatStatValue(score, "%.0f"))
	SetDrawColor(0.18, 0.18, 0.18)
	DrawImage(nil, barX, y + 5, barWidth, 10)
	SetDrawColor(score >= 80 and 0.18 or score >= 55 and 0.65 or 0.82, score >= 80 and 0.64 or score >= 55 and 0.48 or 0.18, score >= 80 and 0.34 or score >= 55 and 0.18 or 0.14)
	DrawImage(nil, barX, y + 5, barWidth * clamp(score / 100, 0, 1), 10)
	local summaryLines = wrapLines(summary, 14, width - 8)
	for index, line in ipairs(summaryLines) do
		DrawString(x + 2, y + 20 + (index - 1) * 14, "LEFT", 14, "VAR", "^8" .. line)
	end
	return 22 + #summaryLines * 14
end

function BuildHealthTabClass:DrawRadar(x, y, width, height, dimensions)
	local cx = x + width * 0.36
	local cy = y + height * 0.48
	local radius = m_min(width * 0.24, height * 0.28)
	local axis = { }
	local outline = { }
	for index, dimension in ipairs(dimensions) do
		local angle = -m_pi / 2 + (index - 1) * (m_pi * 2 / #dimensions)
		axis[index] = {
			x = cx + m_cos(angle) * radius,
			y = cy + m_sin(angle) * radius,
			angle = angle,
		}
		outline[index] = {
			x = cx + m_cos(angle) * radius * clamp(dimension.score / 100, 0, 1),
			y = cy + m_sin(angle) * radius * clamp(dimension.score / 100, 0, 1),
		}
	end

	for ring = 1, 4 do
		local ringScale = ring / 4
		SetDrawColor(0.2 + ring * 0.04, 0.24 + ring * 0.03, 0.26 + ring * 0.02)
		for index, point in ipairs(axis) do
			local nextPoint = axis[index == #axis and 1 or index + 1]
			drawLine(
				cx + (point.x - cx) * ringScale,
				cy + (point.y - cy) * ringScale,
				cx + (nextPoint.x - cx) * ringScale,
				cy + (nextPoint.y - cy) * ringScale,
				1
			)
		end
	end

	SetDrawColor(0.22, 0.3, 0.32)
	for _, point in ipairs(axis) do
		drawLine(cx, cy, point.x, point.y, 1)
	end

	SetDrawColor(0.09, 0.36, 0.28)
	for index, point in ipairs(outline) do
		local nextPoint = outline[index == #outline and 1 or index + 1]
		drawTriangle(cx, cy, point.x, point.y, nextPoint.x, nextPoint.y)
	end

	SetDrawColor(0.34, 0.82, 0.62)
	for index, point in ipairs(outline) do
		local nextPoint = outline[index == #outline and 1 or index + 1]
		drawLine(point.x, point.y, nextPoint.x, nextPoint.y, 3)
		DrawImage(nil, point.x - 3, point.y - 3, 6, 6)
	end

	for index, point in ipairs(axis) do
		local labelLines = wrapLines(dimensions[index].label, 14, 110)
		local labelX = cx + m_cos(point.angle) * (radius + 22)
		local labelY = cy + m_sin(point.angle) * (radius + 22)
		if point.angle > -0.4 and point.angle < 0.4 then
			labelX = labelX + 8
		elseif point.angle > 1.8 or point.angle < -1.8 then
			labelY = labelY - 10
		else
			labelX = labelX - 54
		end
		for lineIndex, line in ipairs(labelLines) do
			DrawString(labelX, labelY + (lineIndex - 1) * 14, "LEFT", 14, "VAR", "^7" .. line)
		end
		DrawString(labelX, labelY + #labelLines * 14, "LEFT", 14, "VAR", metricColor(dimensions[index].score) .. formatStatValue(dimensions[index].score, "%.0f"))
	end
end

function BuildHealthTabClass:DrawOverview(viewPort, y, report)
	local x = viewPort.x + 12
	local width = viewPort.width - 40
	drawRect(x, y, width, 92, {0.64, 0.64, 0.64}, {0.06, 0.08, 0.09})
	SetDrawColor(0.16, 0.44, 0.34)
	DrawImage(nil, x + 1, y + 1, 6, 90)
	local scoreBoxWidth = 170
	local scoreBoxX = x + width - scoreBoxWidth - 12
	local textWidth = width - scoreBoxWidth - 40
	DrawString(x + 18, y + 12, "LEFT", 24, "VAR", "^7Build Health")
	local diagnosisLines = wrapLines(report.grade .. "  |  " .. report.diagnosis, 16, textWidth)
	for index, line in ipairs(diagnosisLines) do
		DrawString(x + 18, y + 44 + (index - 1) * 16, "LEFT", 16, "VAR", "^8" .. line)
	end
	drawRect(scoreBoxX, y + 10, scoreBoxWidth, 70, {0.28, 0.3, 0.31}, {0.08, 0.09, 0.1})
	DrawString(scoreBoxX + scoreBoxWidth / 2, y + 18, "CENTER_X", 34, "VAR", metricColor(report.overallScore) .. formatStatValue(report.overallScore, "%.0f"))
	DrawString(scoreBoxX + scoreBoxWidth / 2, y + 54, "CENTER_X", 16, "VAR", "^7Overall Score")
	return y + 108
end

function BuildHealthTabClass:DrawRadarSection(viewPort, y, report)
	local x = viewPort.x + 12
	local contentWidth = viewPort.width - 40
	local gap = 16
	local wide = contentWidth >= 980
	local leftWidth = wide and m_floor(contentWidth * 0.42) or contentWidth
	local rightWidth = wide and (contentWidth - leftWidth - gap) or contentWidth
	local radarHeight = self:MeasureRadarPanelHeight(leftWidth, report)

	drawRect(x, y, leftWidth, radarHeight, {0.64, 0.64, 0.64}, {0.05, 0.07, 0.08})
	DrawString(x + 14, y + 12, "LEFT", 20, "VAR", "^7Radar Mapping")
	DrawString(x + 14, y + 36, "LEFT", 16, "VAR", "^8Normalized score across the five feel dimensions.")
	self:DrawRadar(x + 6, y + 40, leftWidth - 12, 180, report.dimensions)
	local scoreY = y + 220
	for _, dimension in ipairs(report.dimensions) do
		scoreY = scoreY + self:DrawScoreBar(x + 14, scoreY, leftWidth - 28, dimension.label, dimension.score, dimension.summary)
	end

	local issueY = y
	local issuePanelHeight = 82
	local issueWidth = rightWidth - 28
	for index = 1, m_min(4, #report.issues) do
		issuePanelHeight = issuePanelHeight + self:MeasureIssueHeight(issueWidth, report.issues[index])
	end
	local issueX = wide and (x + leftWidth + gap) or x
	if not wide then
		issueY = y + radarHeight + gap
	end
	drawRect(issueX, issueY, rightWidth, issuePanelHeight, {0.64, 0.64, 0.64}, {0.05, 0.07, 0.08})
	DrawString(issueX + 14, issueY + 12, "LEFT", 20, "VAR", "^7Pressure Points")
	DrawString(issueX + 14, issueY + 36, "LEFT", 16, "VAR", "^8What is most likely making the current setup feel bad right now.")
	local cursorY = issueY + 66
	if #report.issues == 0 then
		for _, line in ipairs(wrapLines("No urgent pressure points detected from the live calc output. If the build still feels off, the friction is likely mechanical or config-specific rather than a headline stat failure.", 16, issueWidth)) do
			DrawString(issueX + 14, cursorY, "LEFT", 16, "VAR", "^xB8DDBA" .. line)
			cursorY = cursorY + 16
		end
	end
	for index = 1, m_min(4, #report.issues) do
		local issue = report.issues[index]
		local titleLines = wrapLines(issue.title, 16, issueWidth)
		local detailLines = wrapLines(issue.detail, 16, issueWidth)
		local recommendationLines = wrapLines(issue.recommendation, 16, issueWidth)
		DrawString(issueX + 14, cursorY, "LEFT", 14, "VAR", issueColor(issue.severity) .. s_format("%d", m_floor(issue.severity)) .. "^7 / 100")
		cursorY = cursorY + 18
		for _, line in ipairs(titleLines) do
			DrawString(issueX + 14, cursorY, "LEFT", 16, "VAR", "^7" .. line)
			cursorY = cursorY + 18
		end
		for _, line in ipairs(detailLines) do
			DrawString(issueX + 14, cursorY, "LEFT", 16, "VAR", "^8" .. line)
			cursorY = cursorY + 16
		end
		for _, line in ipairs(recommendationLines) do
			DrawString(issueX + 14, cursorY, "LEFT", 16, "VAR", "^xB8DDBA" .. line)
			cursorY = cursorY + 16
		end
		cursorY = cursorY + 12
		if index < m_min(4, #report.issues) then
			SetDrawColor(0.18, 0.21, 0.22)
			DrawImage(nil, issueX + 14, cursorY - 4, rightWidth - 28, 1)
			cursorY = cursorY + 8
		end
	end

	return wide and (y + m_max(radarHeight, issuePanelHeight) + gap) or (issueY + issuePanelHeight + gap)
end

function BuildHealthTabClass:DrawIntegrity(viewPort, y, report)
	local x = viewPort.x + 12
	local width = viewPort.width - 40
	local height = self:MeasureIntegrityHeight(width, report)
	drawRect(x, y, width, height, {0.64, 0.64, 0.64}, {0.05, 0.07, 0.08})
	DrawString(x + 14, y + 12, "LEFT", 20, "VAR", "^7Integrity Module")
	DrawString(x + 14, y + 36, "LEFT", 16, "VAR", "^8Pass/fail checks for the most common build-breaking mistakes.")
	local usableWidth = width - 32
	local columns = usableWidth >= 700 and 2 or 1
	local cardWidth = m_floor((usableWidth - (columns - 1) * 12) / columns)
	local cursorY = y + 58
	local rowHeight = 0
	for index, item in ipairs(report.integrity) do
		local column = (index - 1) % columns
		local cardX = x + 16 + column * (cardWidth + 12)
		local cardY = cursorY
		local detailLines = wrapLines(item.detail, 16, cardWidth - 28)
		local cardHeight = 62 + #detailLines * 16
		rowHeight = m_max(rowHeight, cardHeight)
		drawRect(cardX, cardY, cardWidth, cardHeight, {0.3, 0.32, 0.33}, {0.08, 0.09, 0.1})
		DrawString(cardX + 12, cardY + 10, "LEFT", 16, "VAR", "^7" .. item.label)
		DrawString(cardX + cardWidth - 12, cardY + 10, "RIGHT", 16, "VAR", statusColor(item.status) .. item.status)
		local detailY = cardY + 34
		for _, line in ipairs(detailLines) do
			DrawString(cardX + 12, detailY, "LEFT", 16, "VAR", "^8" .. line)
			detailY = detailY + 16
		end
		if column == columns - 1 or index == #report.integrity then
			cursorY = cursorY + rowHeight + 12
			rowHeight = 0
		end
	end
	return y + height + 16
end

function BuildHealthTabClass:DrawAdvanced(viewPort, y, report)
	local x = viewPort.x + 12
	local width = viewPort.width - 40
	local height = self:MeasureAdvancedHeight(width, report)
	drawRect(x, y, width, height, {0.64, 0.64, 0.64}, {0.05, 0.07, 0.08})
	DrawString(x + 14, y + 12, "LEFT", 20, "VAR", "^7Advanced Analysis")
	DrawString(x + 14, y + 36, "LEFT", 16, "VAR", "^8Experienced-player diagnostics for breakpoints, ailments, gear pressure, and likely upgrades.")

	local usableWidth = width - 32
	local columns = usableWidth >= 900 and 2 or 1
	local cardWidth = m_floor((usableWidth - (columns - 1) * 12) / columns)
	local cursorY = y + 58
	local rowHeight = 0
	for index, card in ipairs(report.advancedCards) do
		local column = (index - 1) % columns
		local cardX = x + 16 + column * (cardWidth + 12)
		local cardY = cursorY
		local cardHeight = self:MeasureAdvancedCardHeight(cardWidth, card)
		rowHeight = m_max(rowHeight, cardHeight)
		drawRect(cardX, cardY, cardWidth, cardHeight, {0.3, 0.32, 0.33}, {0.08, 0.09, 0.1})
		DrawString(cardX + 12, cardY + 10, "LEFT", 16, "VAR", "^7" .. card.title)
		local textY = cardY + 34
		for _, line in ipairs(wrapLines(card.subtitle, 14, cardWidth - 24)) do
			DrawString(cardX + 12, textY, "LEFT", 14, "VAR", "^8" .. line)
			textY = textY + 14
		end
		textY = textY + 8
		for _, entry in ipairs(card.entries) do
			for _, line in ipairs(wrapLines(entry.headline, 16, cardWidth - 24)) do
				DrawString(cardX + 12, textY, "LEFT", 16, "VAR", issueColor(entry.severity) .. line)
				textY = textY + 16
			end
			for _, line in ipairs(wrapLines(entry.detail, 14, cardWidth - 24)) do
				DrawString(cardX + 12, textY, "LEFT", 14, "VAR", "^8" .. line)
				textY = textY + 14
			end
			textY = textY + 12
		end
		if column == columns - 1 or index == #report.advancedCards then
			cursorY = cursorY + rowHeight + 12
			rowHeight = 0
		end
	end

	return y + height + 16
end

function BuildHealthTabClass:DrawSnapshot(viewPort, y, report)
	local x = viewPort.x + 12
	local width = viewPort.width - 40
	local height = 212
	drawRect(x, y, width, height, {0.64, 0.64, 0.64}, {0.05, 0.07, 0.08})
	DrawString(x + 14, y + 12, "LEFT", 20, "VAR", "^7Snapshot")
	DrawString(x + 14, y + 36, "LEFT", 16, "VAR", "^8Quick-reference values experienced players usually reach for first.")
	local columns = 4
	local cardWidth = m_floor((width - 28 - (columns - 1) * 12) / columns)
	local cardHeight = 60
	local startY = y + 64
	for index, metric in ipairs(report.overviewMetrics) do
		local row = m_floor((index - 1) / columns)
		local column = (index - 1) % columns
		local cardX = x + 14 + column * (cardWidth + 12)
		local cardY = startY + row * (cardHeight + 12)
		drawRect(cardX, cardY, cardWidth, cardHeight, {0.28, 0.3, 0.31}, {0.08, 0.09, 0.1})
		DrawString(cardX + 12, cardY + 10, "LEFT", 14, "VAR", "^8" .. metric.label)
		DrawString(cardX + 12, cardY + 30, "LEFT", 20, "VAR", "^7" .. metric.value)
	end
	return y + height + 16
end

function BuildHealthTabClass:Draw(viewPort, inputEvents)
	self.x = viewPort.x
	self.y = viewPort.y
	self.width = viewPort.width
	self.height = viewPort.height

	local report = self:BuildReport()
	self.controls.scrollBar.height = viewPort.height
	self.controls.scrollBar:SetContentDimension(self:MeasureContentHeight(viewPort, report), viewPort.height - 8)

	self:ProcessControlsInput(inputEvents, viewPort)
	for _, event in ipairs(inputEvents) do
		if event.type == "KeyUp" then
			if self.controls.scrollBar:IsScrollDownKey(event.key) then
				self.controls.scrollBar:Scroll(1)
			elseif self.controls.scrollBar:IsScrollUpKey(event.key) then
				self.controls.scrollBar:Scroll(-1)
			end
		end
	end

	main:DrawBackground(viewPort)

	local contentViewPort = {
		x = 0,
		y = 0,
		width = viewPort.width - 20,
		height = viewPort.height,
	}

	SetViewport(viewPort.x, viewPort.y, contentViewPort.width, contentViewPort.height)
	local cursorY = self:DrawOverview(contentViewPort, 12 - self.controls.scrollBar.offset, report)
	cursorY = self:DrawRadarSection(contentViewPort, cursorY, report)
	cursorY = self:DrawIntegrity(contentViewPort, cursorY, report)
	cursorY = self:DrawAdvanced(contentViewPort, cursorY, report)
	self:DrawSnapshot(contentViewPort, cursorY, report)
	SetViewport()

	self:DrawControls(viewPort)
end
