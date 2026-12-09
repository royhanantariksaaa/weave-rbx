--!native
--!optimize 2
--[=[
	@module Mixins
	@within Weave.States

	Native-C Throttle / Debounce / Map mixins backed by a contiguous `f64` `timeBuf`
	(stride 16: `+0 seconds, +8 targetTime`) + `u8` `flagsBuf` (`0x01 DEBOUNCE | 0x02 PENDING | 0x04 DESTROYED`).
	Zero per-state hash structs and single shared Heartbeat loop.
]=]

local RunService = game:GetService("RunService")
local Engine = require(script.Parent.Parent.Core.Engine)
local Computed = require(script.Parent.Computed)

local Mixins = {}

local FLAG_DEBOUNCE = 0x01
local FLAG_PENDING = 0x02
local FLAG_DESTROYED = 0x04

local STRIDE = 16
local cap = 16
local timeBuf = buffer.create(cap * STRIDE) -- +0 f64 seconds, +8 f64 targetTime
local flagsBuf = buffer.create(cap) -- u8 bitmask
local holderIds: { number } = table.create(cap)
local pendingVals: { any } = table.create(cap)
local activeSlots: { number } = table.create(cap) -- dense list of currently pending slot IDs
local slotToActiveIdx: { number } = table.create(cap) -- 0 = not pending
local topSlot = 0
local freeSlotHead = 0
local freeNext: { number } = table.create(cap)
local activeCount = 0
local hbConn: RBXScriptConnection? = nil

local function growIfNeeded(needed: number)
	if needed <= cap then
		return
	end
	local newCap = cap * 2
	while newCap < needed do
		newCap *= 2
	end
	local nextTime = buffer.create(newCap * STRIDE)
	buffer.copy(nextTime, 0, timeBuf, 0, topSlot * STRIDE)
	timeBuf = nextTime
	local nextFlags = buffer.create(newCap)
	buffer.copy(nextFlags, 0, flagsBuf, 0, topSlot)
	flagsBuf = nextFlags
	cap = newCap
end

local function deactivateSlot(slot: number)
	local aIdx = slotToActiveIdx[slot]
	if aIdx and aIdx ~= 0 then
		slotToActiveIdx[slot] = 0
		if aIdx ~= activeCount then
			local movedSlot = activeSlots[activeCount]
			activeSlots[aIdx] = movedSlot
			slotToActiveIdx[movedSlot] = aIdx
		end
		activeSlots[activeCount] = nil :: any
		activeCount -= 1
		if activeCount == 0 and hbConn then
			hbConn:Disconnect()
			hbConn = nil
		end
	end
end

local function stepDelayed()
	local now = os.clock()
	local i = activeCount
	while i >= 1 do
		if i > activeCount then
			i = activeCount
			if i < 1 then break end
		end
		local slot = activeSlots[i]
		local flags = buffer.readu8(flagsBuf, slot - 1)
		if not bit32.btest(flags, FLAG_PENDING) or bit32.btest(flags, FLAG_DESTROYED) then
			deactivateSlot(slot)
		else
			local off = (slot - 1) * STRIDE
			if now >= buffer.readf64(timeBuf, off + 8) then
				local val = pendingVals[slot]
				pendingVals[slot] = nil
				buffer.writeu8(flagsBuf, slot - 1, bit32.band(flags, bit32.bnot(FLAG_PENDING)))
				if not bit32.btest(flags, FLAG_DEBOUNCE) then
					buffer.writef64(timeBuf, off + 8, now + buffer.readf64(timeBuf, off))
				end
				deactivateSlot(slot)
				Engine.set(holderIds[slot], val)
			end
		end
		i -= 1
	end
end

local function activateSlot(slot: number)
	if slotToActiveIdx[slot] == 0 then
		activeCount += 1
		activeSlots[activeCount] = slot
		slotToActiveIdx[slot] = activeCount
		if not hbConn then
			hbConn = RunService.Heartbeat:Connect(stepDelayed)
		end
	end
end

function Mixins.Throttle(accessor, seconds: number)
	return Mixins._createDelayed(accessor, seconds, false)
end

function Mixins.Debounce(accessor, seconds: number)
	return Mixins._createDelayed(accessor, seconds, true)
end

function Mixins.Map(accessor, transformer: (any) -> any)
	return Computed(function()
		local id = Engine.resolveId(accessor)
		if id then
			return transformer(Engine.get(id))
		end
		if type(accessor) == "function" then
			return transformer(accessor())
		end
		if type(accessor) == "table" and type(accessor.Get) == "function" then
			return transformer(accessor:Get())
		end
		return transformer(accessor)
	end)
end

function Mixins._createDelayed(accessor, seconds: number, isDebounce: boolean)
	local sourceId = Engine.resolveId(accessor)
	local holderGetter = Engine.value(Engine.peek(accessor))
	local holderId = Engine.resolveId(holderGetter) :: number

	local slot: number
	if freeSlotHead ~= 0 then
		slot = freeSlotHead
		freeSlotHead = freeNext[slot] or 0
	else
		topSlot += 1
		slot = topSlot
		growIfNeeded(slot)
	end

	local off = (slot - 1) * STRIDE
	buffer.writef64(timeBuf, off, seconds)
	buffer.writef64(timeBuf, off + 8, 0)
	buffer.writeu8(flagsBuf, slot - 1, if isDebounce then FLAG_DEBOUNCE else 0)
	holderIds[slot] = holderId
	pendingVals[slot] = nil
	slotToActiveIdx[slot] = 0

	local sourceSignal = Engine.Signals[sourceId]
	local conn = nil
	if sourceSignal then
		conn = sourceSignal:Connect(function(val)
			local flags = buffer.readu8(flagsBuf, slot - 1)
			if bit32.btest(flags, FLAG_DESTROYED) then
				return
			end
			local now = os.clock()
			local sOff = (slot - 1) * STRIDE
			if isDebounce then
				pendingVals[slot] = val
				buffer.writef64(timeBuf, sOff + 8, now + seconds)
				if not bit32.btest(flags, FLAG_PENDING) then
					buffer.writeu8(flagsBuf, slot - 1, bit32.bor(flags, FLAG_PENDING))
					activateSlot(slot)
				end
			else
				if now >= buffer.readf64(timeBuf, sOff + 8) then
					buffer.writef64(timeBuf, sOff + 8, now + seconds)
					if bit32.btest(flags, FLAG_PENDING) then
						buffer.writeu8(flagsBuf, slot - 1, bit32.band(flags, bit32.bnot(FLAG_PENDING)))
						deactivateSlot(slot)
					end
					Engine.set(holderId, val)
				else
					pendingVals[slot] = val
					if not bit32.btest(flags, FLAG_PENDING) then
						buffer.writeu8(flagsBuf, slot - 1, bit32.bor(flags, FLAG_PENDING))
						activateSlot(slot)
					end
				end
			end
		end)
	end

	Engine.Cleanups[holderId] = function()
		buffer.writeu8(flagsBuf, slot - 1, FLAG_DESTROYED)
		pendingVals[slot] = nil
		deactivateSlot(slot)
		if conn then
			conn:Disconnect()
			conn = nil
		end
		freeNext[slot] = freeSlotHead
		freeSlotHead = slot
	end

	return holderGetter
end

return Mixins
