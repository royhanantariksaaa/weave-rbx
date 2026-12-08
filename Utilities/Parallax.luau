--!native
--!optimize 2
--[=[
	@within Weave
	@module Parallax

	Native-C scrolling parallax utility backed by a single shared RenderStepped
	SoA pool with pre-validated GuiObject arrays and contiguous `f64` speed buffers
	(0 per-frame IsA/typeof checks, 0 per-instance RenderStepped connections).

	@param scrollState -- reactive scroll position (Vector2 or number)
	@param layersSpec { { instance: Instance, speed: number?, speedX: number?, speedY: number? } }
	@return nil
]=]

local RunService = game:GetService("RunService")
local Engine = require(script.Parent.Parent.Core.Engine)

-- Stride-16 f64 buffer: +0 lastX, +8 lastY
local STRIDE = 16
local cap = 8
local lastBuf = buffer.create(cap * STRIDE)
local scrollSources: { any } = table.create(cap)
local scrollIds: { number } = table.create(cap) -- 0 if non-Engine
local layerInstLists: { { GuiObject } } = table.create(cap)
local layerSpeedBufs: { buffer } = table.create(cap) -- stride-16 f64 per layer: +0 speedX, +8 speedY
local parallaxIds: { number } = table.create(cap)
local idToSlot: { [number]: number } = {}
local count = 0
local nextParallaxId = 1
local renderConn: RBXScriptConnection? = nil

local function growIfNeeded(needed: number)
	if needed <= cap then
		return
	end
	local newCap = cap * 2
	while newCap < needed do
		newCap *= 2
	end
	local nextBuf = buffer.create(newCap * STRIDE)
	buffer.copy(nextBuf, 0, lastBuf, 0, count * STRIDE)
	lastBuf = nextBuf
	cap = newCap
end

local function removeSlot(slot: number)
	local last = count
	local removedId = parallaxIds[slot]
	idToSlot[removedId] = nil
	if slot ~= last then
		local movedId = parallaxIds[last]
		buffer.copy(lastBuf, (slot - 1) * STRIDE, lastBuf, (last - 1) * STRIDE, STRIDE)
		scrollSources[slot] = scrollSources[last]
		scrollIds[slot] = scrollIds[last]
		layerInstLists[slot] = layerInstLists[last]
		layerSpeedBufs[slot] = layerSpeedBufs[last]
		parallaxIds[slot] = movedId
		idToSlot[movedId] = slot
	end
	scrollSources[last] = nil
	scrollIds[last] = nil :: any
	layerInstLists[last] = nil :: any
	layerSpeedBufs[last] = nil :: any
	parallaxIds[last] = nil :: any
	count = last - 1
	if count == 0 and renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
end

local function updateSlot(i: number)
	local sid = scrollIds[i]
	local scrollVal: any
	if sid ~= 0 then
		scrollVal = Engine.Values[sid]
	else
		local src = scrollSources[i]
		scrollVal = if type(src) == "function" then src() else src
	end

	local scrollX = 0
	local scrollY = 0
	if type(scrollVal) == "number" then
		scrollY = scrollVal
	elseif typeof(scrollVal) == "Vector2" then
		scrollX = scrollVal.X
		scrollY = scrollVal.Y
	end

	local off = (i - 1) * STRIDE
	if scrollX == buffer.readf64(lastBuf, off) and scrollY == buffer.readf64(lastBuf, off + 8) then
		return
	end
	buffer.writef64(lastBuf, off, scrollX)
	buffer.writef64(lastBuf, off + 8, scrollY)

	local insts = layerInstLists[i]
	local speeds = layerSpeedBufs[i]
	for li = 1, #insts do
		local loff = (li - 1) * 16
		insts[li].Position = UDim2.fromOffset(
			-scrollX * buffer.readf64(speeds, loff),
			-scrollY * buffer.readf64(speeds, loff + 8)
		)
	end
end

local function stepParallaxes()
	for i = count, 1, -1 do
		updateSlot(i)
	end
end

return function(_Scope, _Signal)
	return function(self, scrollState, layersSpec)
		-- Pre-validate GuiObjects and pack speeds into a contiguous f64 buffer once at setup
		local validInsts: { GuiObject } = {}
		local validSpeeds: { number } = {}
		for i = 1, #layersSpec do
			local layer = layersSpec[i]
			local inst = layer.instance
			if inst and typeof(inst) == "Instance" and inst:IsA("GuiObject") then
				local speed = layer.speed or 1.0
				validInsts[#validInsts + 1] = inst
				validSpeeds[#validSpeeds + 1] = layer.speedX or speed
				validSpeeds[#validSpeeds + 1] = layer.speedY or speed
			end
		end

		local nLayers = #validInsts
		if nLayers == 0 then
			return nil
		end

		local sBuf = buffer.create(nLayers * 16)
		for i = 1, nLayers do
			local loff = (i - 1) * 16
			buffer.writef64(sBuf, loff, validSpeeds[(i - 1) * 2 + 1])
			buffer.writef64(sBuf, loff + 8, validSpeeds[(i - 1) * 2 + 2])
		end

		local pid = nextParallaxId
		nextParallaxId += 1
		count += 1
		growIfNeeded(count)

		local off = (count - 1) * STRIDE
		buffer.writef64(lastBuf, off, math.huge)
		buffer.writef64(lastBuf, off + 8, math.huge)
		scrollSources[count] = scrollState
		scrollIds[count] = Engine.resolveId(scrollState) or 0
		layerInstLists[count] = validInsts
		layerSpeedBufs[count] = sBuf
		parallaxIds[count] = pid
		idToSlot[pid] = count

		updateSlot(count)

		if not renderConn then
			renderConn = RunService.RenderStepped:Connect(stepParallaxes)
		end

		self._trove:Add(function()
			local slot = idToSlot[pid]
			if slot then
				removeSlot(slot)
			end
		end)

		return nil
	end
end
