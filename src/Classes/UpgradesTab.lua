-- Path of Building
--
-- Module: Upgrades Tab
-- Upgrades tab for the current build.
--
local pairs = pairs
local ipairs = ipairs
local t_insert = table.insert
local m_max = math.max
local m_floor = math.floor
local m_min = math.min

local UpgradesListClass = newClass("UpgradesListControl", "ListControl", function(self, anchor, rect, upgradesTab)
	self.ListControl(anchor, rect, 16, "VERTICAL", false)
	self.upgradesTab = upgradesTab
	self.list = { }
end)

function UpgradesListClass:GetRowValue(column, index, upgrade)
	if column == 1 then
		return upgrade.name
	end
end

function UpgradesListClass:AddValueTooltip(tooltip, index, upgrade)
	if main.popups[1] then
		tooltip:Clear()
		return
	end
	tooltip:Clear()
	if upgrade.type == "Item" then
		-- Use the standard AddItemTooltip for displaying item contents
		self.upgradesTab.build.itemsTab:AddItemTooltip(tooltip, upgrade.item)
		tooltip:AddSeparator(14)
	elseif upgrade.type == "Combo" then
		if upgrade.maker and upgrade.maker.item then
			self.upgradesTab.build.itemsTab:AddItemTooltip(tooltip, upgrade.maker.item)
			tooltip:AddSeparator(14)
		end
		if upgrade.filler and upgrade.filler.item then
			self.upgradesTab.build.itemsTab:AddItemTooltip(tooltip, upgrade.filler.item)
			tooltip:AddSeparator(14)
		end
	end
	self.upgradesTab.build:AddStatComparesToTooltip(tooltip, upgrade.calcBase, upgrade.output, "^7The selected change will give you:")
end


local UpgradesTabClass = newClass("UpgradesTab", "ControlHost", "Control", function(self, build)
	self.ControlHost()
	self.Control()

	self.build = build

	self.controls.label = new("LabelControl", {"TOPLEFT",self,"TOPLEFT"}, {8, 48, 200, 16}, "^7Build Upgrades Optimization")
	
	self.searchGear = true
	self.controls.checkGear = new("CheckBoxControl", {"TOPLEFT",self.controls.label,"BOTTOMLEFT"}, {0, 8, 16}, "Search Gear Upgrades:", function(state) self.searchGear = state end, "Search for unique items that improve the build.", true)

	self.controls.findUpgrades = new("ButtonControl", {"TOPLEFT",self.controls.checkGear,"BOTTOMLEFT"}, {0, 8, 120, 20}, "Find Upgrades", function()
		self:FindUpgrades()
	end)

	self.controls.statusLabel = new("LabelControl", {"LEFT",self.controls.findUpgrades,"RIGHT"}, {8, 0, 200, 16}, "")

	self.controls.list = new("UpgradesListControl", {"TOPLEFT",self.controls.findUpgrades,"BOTTOMLEFT"}, {0, 8, 800, 600}, self)
end)

function UpgradesTabClass:Load(xml, fileName)
end

function UpgradesTabClass:Save(xml)
end

function UpgradesTabClass:Draw(viewPort, inputEvents)
	self.x = viewPort.x
	self.y = viewPort.y
	self.width = viewPort.width
	self.height = viewPort.height

	self:ProcessControlsInput(inputEvents, viewPort)

	main:DrawBackground(viewPort)

	if self.searchCoroutine then
		local res, errMsg = coroutine.resume(self.searchCoroutine, self)
		if launch.devMode and not res then
			error(errMsg)
		end
		if coroutine.status(self.searchCoroutine) == "dead" then
			self.searchCoroutine = nil
			self.controls.statusLabel.label = "^7Search Complete. Found " .. #self.controls.list.list .. " upgrades."
		end
	end

	self:DrawControls(viewPort)
end

function UpgradesTabClass:FindUpgrades()
	self.controls.list.list = {}
	self.searchCoroutine = coroutine.create(self.SearchRoutine)
end

function UpgradesTabClass:GetDeficits(calcBase, output)
	local deficits = {}
	local resList = { "Fire", "Cold", "Lightning", "Chaos" }
	for _, res in ipairs(resList) do
		local baseRes = calcBase[res.."Resist"] or 0
		local outRes = output[res.."Resist"] or 0
		local outMax = output[res.."ResistMax"] or 75
		
		if outRes < baseRes and outRes < outMax then
			local target = m_min(baseRes, outMax)
			deficits[res.."Resist"] = target - outRes
		end
	end
	
	local statList = { "Str", "Dex", "Int" }
	for _, stat in ipairs(statList) do
		local outStat = output[stat] or 0
		local reqStat = output[stat.."Req"] or 0
		if outStat < reqStat then
			deficits[stat] = reqStat - outStat
		end
	end
	
	local baseHit = calcBase.HitChance or 100
	local outHit = output.HitChance or 100
	if outHit < baseHit and outHit < 100 then
		deficits["HitChance"] = baseHit - outHit
	end
	
	return deficits
end

function UpgradesTabClass:HasDeficits(deficits)
	for k, v in pairs(deficits) do
		if v > 0 then return true end
	end
	return false
end

function UpgradesTabClass:SearchRoutine()
	self.controls.statusLabel.label = "^7Searching..."
	local start = GetTime()
	local yieldLimit = 50

	local calcFunc, calcBase = self.build.calcsTab:GetMiscCalculator(self.build)
	
	local rawResults = {}
	
	if self.searchGear then
		local itemList = {}
		for id, item in pairs(main.uniqueDB.list) do
			if item.type ~= "Jewel" and item.type ~= "Flask" then
				t_insert(itemList, item)
			end
		end
		for id, item in pairs(main.rareDB.list) do
			if item.type ~= "Jewel" and item.type ~= "Flask" then
				t_insert(itemList, item)
			end
		end
		
		for itemIndex, item in ipairs(itemList) do
			for slotName, slot in pairs(self.build.itemsTab.slots) do
				if self.build.itemsTab:IsItemValidForSlot(item, slotName) and not slot.inactive then
					local testItem = item
					if item.rarity == "RARE" then
						testItem = new("Item", item.raw)
						testItem:BuildAndParseRaw()
					end
					local output = calcFunc({ repSlotName = slotName, repItem = testItem })
					
					local dpsDiff = (output.FullDPS or 0) - (calcBase.FullDPS or 0)
					local ehpDiff = (output.TotalEHP or 0) - (calcBase.TotalEHP or 0)
					local deficits = self:GetDeficits(calcBase, output)
					
					t_insert(rawResults, {
						slotName = slotName,
						item = testItem,
						output = output,
						calcBase = calcBase,
						dpsDiff = dpsDiff,
						ehpDiff = ehpDiff,
						deficits = deficits,
					})
				end
			end
			
			local now = GetTime()
			if now - start > yieldLimit then
				self.controls.statusLabel.label = "^7Searching Gear... (" .. m_floor(itemIndex / #itemList * 100) .. "%)"
				coroutine.yield()
				start = now
			end
		end
	end

	self.controls.statusLabel.label = "^7Searching Tree..."
	coroutine.yield()
	
	local treeNodesChecked = 0
	local totalTreeNodes = 0
	for nodeId, node in pairs(self.build.spec.nodes) do
		if not node.alloc and node.pathDist and node.pathDist <= 1 and node.modKey ~= "" and not self.build.calcsTab.mainEnv.grantedPassives[nodeId] then
			totalTreeNodes = totalTreeNodes + 1
		end
	end
	
	for nodeId, node in pairs(self.build.spec.nodes) do
		if not node.alloc and node.pathDist and node.pathDist <= 1 and node.modKey ~= "" and not self.build.calcsTab.mainEnv.grantedPassives[nodeId] then
			local output = calcFunc({ addNodes = { [node] = true } })
			local dpsDiff = (output.FullDPS or 0) - (calcBase.FullDPS or 0)
			local ehpDiff = (output.TotalEHP or 0) - (calcBase.TotalEHP or 0)
			local deficits = self:GetDeficits(calcBase, output)
			
			t_insert(rawResults, {
				node = node,
				output = output,
				calcBase = calcBase,
				dpsDiff = dpsDiff,
				ehpDiff = ehpDiff,
				deficits = deficits,
			})
			
			treeNodesChecked = treeNodesChecked + 1
			local now = GetTime()
			if now - start > yieldLimit then
				self.controls.statusLabel.label = "^7Searching Tree... (" .. m_floor(treeNodesChecked / m_max(1, totalTreeNodes) * 100) .. "%)"
				coroutine.yield()
				start = now
			end
		end
	end
	
	self.controls.statusLabel.label = "^7Processing combinations..."
	coroutine.yield()
	
	local strictUpgrades = {}
	local comboMakers = {}
	local comboFillers = {}
	
	local baseDps = calcBase.FullDPS or 1
	local baseEhp = calcBase.TotalEHP or 1
	
	for _, res in ipairs(rawResults) do
		local hasDefs = self:HasDeficits(res.deficits)
		local isImprovement = (res.dpsDiff > baseDps * 0.05) or (res.ehpDiff > baseEhp * 0.05)
		
		if isImprovement and not hasDefs and res.dpsDiff >= -(baseDps * 0.01) and res.ehpDiff >= -(baseEhp * 0.01) then
			local nameStr = "Unknown"
			if res.item then
				nameStr = colorCodes[res.item.rarity] .. res.item.name .. "^7 in " .. res.slotName
			elseif res.node then
				nameStr = colorCodes.MAGIC .. "Allocate " .. res.node.name
			end
			
			t_insert(strictUpgrades, {
				name = nameStr,
				type = res.item and "Item" or "Tree",
				item = res.item,
				node = res.node,
				output = res.output,
				calcBase = calcBase,
				dpsDiff = res.dpsDiff,
				ehpDiff = res.ehpDiff,
			})
		elseif isImprovement and hasDefs then
			t_insert(comboMakers, res)
		elseif not hasDefs and (res.dpsDiff >= -(baseDps * 0.05) and res.ehpDiff >= -(baseEhp * 0.05)) then
			t_insert(comboFillers, res)
		end
	end
	
	table.sort(comboMakers, function(a, b) return (a.dpsDiff > b.dpsDiff) end)
	local maxCombosToCheck = 10
	
	for i = 1, m_min(maxCombosToCheck, #comboMakers) do
		local maker = comboMakers[i]
		for j = 1, #comboFillers do
			local filler = comboFillers[j]
			if not maker.slotName or not filler.slotName or maker.slotName ~= filler.slotName then
				local repItems = {}
				if maker.item then repItems[maker.slotName] = maker.item end
				if filler.item then repItems[filler.slotName] = filler.item end
				
				local addNodes = {}
				if maker.node then addNodes[maker.node] = true end
				if filler.node then addNodes[filler.node] = true end
				
				local overrides = {}
				if next(repItems) then overrides.repItems = repItems end
				if next(addNodes) then overrides.addNodes = addNodes end
				
				local comboOutput = calcFunc(overrides)
				local comboDefs = self:GetDeficits(calcBase, comboOutput)
				local comboDpsDiff = (comboOutput.FullDPS or 0) - (calcBase.FullDPS or 0)
				local comboEhpDiff = (comboOutput.TotalEHP or 0) - (calcBase.TotalEHP or 0)
				
				if not self:HasDeficits(comboDefs) and (comboDpsDiff > baseDps * 0.05 or comboEhpDiff > baseEhp * 0.05) and comboDpsDiff >= -(baseDps * 0.01) and comboEhpDiff >= -(baseEhp * 0.01) then
					local makerStr = maker.item and (colorCodes[maker.item.rarity] .. maker.item.name) or (colorCodes.MAGIC .. maker.node.name)
					local fillerStr = filler.item and (colorCodes[filler.item.rarity] .. filler.item.name) or (colorCodes.MAGIC .. filler.node.name)
					
					t_insert(self.controls.list.list, {
						name = "Combo: " .. makerStr .. "^7 + " .. fillerStr,
						type = "Combo",
						maker = maker,
						filler = filler,
						output = comboOutput,
						calcBase = calcBase,
						dpsDiff = comboDpsDiff,
						ehpDiff = comboEhpDiff,
					})
					break
				end
			end
		end
		
		local now = GetTime()
		if now - start > yieldLimit then
			self.controls.statusLabel.label = "^7Processing combos... (" .. m_floor(i / m_min(maxCombosToCheck, #comboMakers) * 100) .. "%)"
			coroutine.yield()
			start = now
		end
	end
	
	for _, upgrade in ipairs(strictUpgrades) do
		t_insert(self.controls.list.list, upgrade)
	end
	
	table.sort(self.controls.list.list, function(a, b)
		self.controls.statusLabel.label = "^7Sorting..."
		local aDps = a.dpsDiff or 0
		local bDps = b.dpsDiff or 0
		return aDps > bDps
	end)
end
