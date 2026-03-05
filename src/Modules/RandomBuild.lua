-- src/Modules/RandomBuild.lua
local ipairs = ipairs
local pairs = pairs
local math = math
local table = table
local string = string

local function generateRandomBuild(build)
	-- 1. Class and Ascendancy
	local classId = math.random(0, 6)
	build.spec:SelectClass(classId)
	
	local ascendancyId = math.random(1, 3)
	build.spec:SelectAscendClass(ascendancyId)
	
	-- 2. Main Skill Selection
	local validSkills = {}
	for skillId, skillData in pairs(build.data.skills) do
		-- basic filter: must not be support, must belong to a gem, have damage
		if not skillData.isSupport and skillData.skillTypes and build.data.gemForSkill[skillData] then
			if skillData.skillTypes[SkillType.Damage] or skillData.skillTypes[SkillType.Spell] or skillData.skillTypes[SkillType.Attack] then
				table.insert(validSkills, skillData)
			end
		end
	end
	
	if #validSkills == 0 then return end
	local chosenSkill = validSkills[math.random(1, #validSkills)]
	local primaryGemId = build.data.gemForSkill[chosenSkill]
	
	-- Add to SkillsTab
	local socketGroup = { label = "Random 6-Link", enabled = true, gemList = { } }
	
	-- Primary skill gem
	local primaryGem = {
		nameSpec = chosenSkill.name,
		gemId = primaryGemId,
		level = 20,
		quality = 20,
		qualityId = "Default",
		enabled = true,
		enableGlobal1 = true,
		enableGlobal2 = true,
		count = 1
	}
	table.insert(socketGroup.gemList, primaryGem)
	
	-- Random supports
	local validSupports = {}
	for skillId, skillData in pairs(build.data.skills) do
		if skillData.isSupport and build.data.gemForSkill[skillData] then
			table.insert(validSupports, skillData)
		end
	end
	
	local chosenSkillTypes = chosenSkill.skillTypes or {}
	
	if #validSupports > 0 then
		for i = 1, 5 do
			local support = validSupports[math.random(1, #validSupports)]
			table.insert(socketGroup.gemList, {
				nameSpec = support.name,
				gemId = build.data.gemForSkill[support],
				level = 20,
				quality = 20,
				qualityId = "Default",
				enabled = true,
				enableGlobal1 = true,
				enableGlobal2 = true,
				count = 1
			})
		end
	end
	
	table.insert(build.skillsTab.socketGroupList, socketGroup)
	build.skillsTab:ProcessSocketGroup(socketGroup)
	
	-- 3. Passive Tree pseudo-random walk
	build.spec:ResetNodes()
	build.spec:SelectClass(classId)
	build.spec:SelectAscendClass(ascendancyId)
	
	local classStartNodeId = build.spec.curClass.startNodeId
	local allocatedCount = 0
	local allocatedNodes = { [classStartNodeId] = true }
	
	local function getNeighbors()
		local neighbors = {}
		for allocatedNodeId, _ in pairs(allocatedNodes) do
			local node = build.spec.nodes[allocatedNodeId]
			if node and node.linked then
				for _, linkedNode in ipairs(node.linked) do
					if not allocatedNodes[linkedNode.id] and linkedNode.type ~= "ClassStart" and not linkedNode.isProxy and not linkedNode.isMastery and linkedNode.group and not linkedNode.group.isProxy then
						-- limit to current ascendancy nodes
						if not linkedNode.ascendancyName or linkedNode.ascendancyName == build.spec.curAscendClassName then
							table.insert(neighbors, linkedNode)
						end
					end
				end
			end
		end
		return neighbors
	end
	
	local function evaluateNode(node)
		local weight = 1
		if node.sd then
			for _, line in ipairs(node.sd) do
				local lowerLine = line:lower()
				if chosenSkillTypes[SkillType.Spell] and lowerLine:match("spell damage") then weight = weight + 10 end
				if chosenSkillTypes[SkillType.Attack] and (lowerLine:match("attack damage") or lowerLine:match("attack speed")) then weight = weight + 10 end
				if chosenSkillTypes[SkillType.Fire] and lowerLine:match("fire damage") then weight = weight + 10 end
				if chosenSkillTypes[SkillType.Cold] and lowerLine:match("cold damage") then weight = weight + 10 end
				if chosenSkillTypes[SkillType.Lightning] and lowerLine:match("lightning damage") then weight = weight + 10 end
				if chosenSkillTypes[SkillType.Chaos] and (lowerLine:match("chaos damage") or lowerLine:match("damage over time")) then weight = weight + 10 end
				
				-- generic survival
				if lowerLine:match("maximum life") then weight = weight + 15 end
				if lowerLine:match("maximum energy shield") then weight = weight + 10 end
				if lowerLine:match("resist") then weight = weight + 5 end
				if lowerLine:match("armour") or lowerLine:match("evasion") then weight = weight + 3 end
			end
		end
		if node.type == "Notable" then
			weight = weight * 2
		end
		return weight
	end
	
	while allocatedCount < 110 do
		local neighbors = getNeighbors()
		if #neighbors == 0 then break end
		
		local totalWeight = 0
		local weightedNeighbors = {}
		for _, node in ipairs(neighbors) do
			local w = evaluateNode(node)
			totalWeight = totalWeight + w
			table.insert(weightedNeighbors, {node = node, weight = w})
		end
		
		local rand = math.random() * totalWeight
		local currentWeight = 0
		local chosenNode = nil
		for _, weightedNeighbor in ipairs(weightedNeighbors) do
			currentWeight = currentWeight + weightedNeighbor.weight
			if currentWeight >= rand then
				chosenNode = weightedNeighbor.node
				break
			end
		end
		
		if not chosenNode then 
			chosenNode = weightedNeighbors[1].node 
		end
		
		allocatedNodes[chosenNode.id] = true
		build.spec:AllocNode(chosenNode, { chosenNode })
		allocatedCount = allocatedCount + 1
	end
	
	build.spec:BuildAllDependsAndPaths()
	
	-- 4. Generate Baseline Gear
	local gearTemplate = [[
Item Class: %s
Rarity: RARE
Random %s
%s
Item Level: 84
Quality: 20
Sockets: B-B-B-B-B-B
Implicits: 0
+80 to maximum Life
+40%% to Fire Resistance
+40%% to Cold Resistance
+40%% to Lightning Resistance
%s
]]
	local function generateGearRaw(itemClass, baseName, extraStat)
		return string.format(gearTemplate, itemClass, itemClass, baseName, extraStat or "")
	end
	
	local gearSlots = {
		{ slot = "Helmet", class = "Helmets", baseName = "Hubris Circlet" },
		{ slot = "Body Armour", class = "Body Armours", baseName = "Vaal Regalia" },
		{ slot = "Gloves", class = "Gloves", baseName = "Sorcerer Gloves" },
		{ slot = "Boots", class = "Boots", baseName = "Sorcerer Boots" },
		{ slot = "Amulet", class = "Amulets", baseName = "Onyx Amulet" },
		{ slot = "Ring 1", class = "Rings", baseName = "Two-Stone Ring" },
		{ slot = "Ring 2", class = "Rings", baseName = "Two-Stone Ring" },
		{ slot = "Belt", class = "Belts", baseName = "Leather Belt" },
		{ slot = "Weapon 1", class = "Wands", baseName = "Imbued Wand", extraStat = chosenSkillTypes[SkillType.Spell] and "100% increased Spell Damage" or "100% increased Physical Damage" },
		{ slot = "Weapon 2", class = "Shields", baseName = "Titanium Spirit Shield", extraStat = chosenSkillTypes[SkillType.Spell] and "100% increased Spell Damage" or "100% increased Physical Damage" }
	}
	
	local itemSet = build.itemsTab.itemSets[build.itemsTab.activeItemSetId]
	if itemSet then
		for _, gearOpt in ipairs(gearSlots) do
			local rawText = generateGearRaw(gearOpt.class, gearOpt.baseName, gearOpt.extraStat)
			local item = build.itemsTab:CreateDisplayItemFromRaw(rawText, true)
			if item then
				build.itemsTab:AddItem(item, true)
				itemSet[gearOpt.slot].selItemId = item.id
			end
		end
		build.itemsTab:PopulateSlots()
		build.itemsTab:AddUndoState()
	end
	
	build.buildFlag = true
	build.spec:AddUndoState()
	build.skillsTab:AddUndoState()
	
	-- Refresh main skill display if applicable
	build.mainSocketGroup = 1
end

return generateRandomBuild
