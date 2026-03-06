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
local t_insert = table.insert
local t_sort = table.sort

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

	return {
		overallScore = overallScore,
		grade = grade,
		diagnosis = diagnosis,
		dimensions = dimensions,
		issues = issues,
		integrity = integrity,
		overviewMetrics = overviewMetrics,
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
	self:DrawSnapshot(contentViewPort, cursorY, report)
	SetViewport()

	self:DrawControls(viewPort)
end
