--!native
--!optimize 2
--[=[
	@within Weave
	@module Timer

	Interval counter state backed by a contiguous `f64` `buffer` SoA (stride 16:
	`+0 elapsed, +8 interval`, 0 hash-table timer structs, 1 shared Heartbeat).

	@param interval number -- seconds between ticks
	@return State<number> -- reactive tick counter starting at 0
]=]

local RunService = game:GetService("RunService")
local Engine = require(script.Parent.Parent.Core.Engine)

local STRIDE = 16
local cap = 16
local timeBuf = buffer.create(cap * STRIDE) -- +0 f64 elapsed, +8 f64 interval
local stateIds: { number } = table.create(cap)
local timerIds: { number } = table.create(cap)
local idToSlot: { [number]: number } = {}
local count = 0
local nextTimerId = 1
local hbConn: RBXScriptConnection? = nil

local function growIfNeeded(needed: number)
	if needed <= cap then
		return
	end
	local newCap = cap * 2
	while newCap < needed do
		newCap *= 2
	end
	local nextBuf = buffer.create(newCap * STRIDE)
	buffer.copy(nextBuf, 0, timeBuf, 0, count * STRIDE)
	timeBuf = nextBuf
	cap = newCap
end

local function removeSlot(slot: number)
	local last = count
	local removedId = timerIds[slot]
	idToSlot[removedId] = nil
	if slot ~= last then
		local movedId = timerIds[last]
		buffer.copy(timeBuf, (slot - 1) * STRIDE, timeBuf, (last - 1) * STRIDE, STRIDE)
		stateIds[slot] = stateIds[last]
		timerIds[slot] = movedId
		idToSlot[movedId] = slot
	end
	stateIds[last] = nil :: any
	timerIds[last] = nil :: any
	count = last - 1
	if count == 0 and hbConn then
		hbConn:Disconnect()
		hbConn = nil
	end
end

local function onHeartbeat(dt: number)
	local i = count
	while i >= 1 do
		if i > count then
			i = count
			if i < 1 then break end
		end
		local off = (i - 1) * STRIDE
		local elapsed = buffer.readf64(timeBuf, off) + dt
		local interval = buffer.readf64(timeBuf, off + 8)
		if elapsed >= interval then
			local increments = math.floor(elapsed / interval)
			buffer.writef64(timeBuf, off, elapsed - increments * interval)
			local sId = stateIds[i]
			Engine.set(sId, (Engine.Values[sId] or 0) + increments)
		else
			buffer.writef64(timeBuf, off, elapsed)
		end
		i -= 1
	end
end

return function(_Scope, _Signal, _Value)
	return function(self, interval: number)
		assert(type(interval) == "number" and interval > 0 and interval == interval, "Weave.Timer: interval must be a positive number")
		local state = self.value(0)
		local sId = Engine.resolveId(state)

		local tid = nextTimerId
		nextTimerId += 1
		count += 1
		growIfNeeded(count)

		local off = (count - 1) * STRIDE
		buffer.writef64(timeBuf, off, 0)
		buffer.writef64(timeBuf, off + 8, interval)
		stateIds[count] = sId :: number
		timerIds[count] = tid
		idToSlot[tid] = count

		if not hbConn then
			hbConn = RunService.Heartbeat:Connect(onHeartbeat)
		end

		self._trove:Add(function()
			local slot = idToSlot[tid]
			if slot then
				removeSlot(slot)
			end
		end)

		return state
	end
end
