--!native
--!optimize 2
--[=[
	@within Weave
	@module Float

	Native-C floating UI positioning engine backed by a single shared RenderStepped
	SoA pool (0 per-instance RenderStepped connections, u8 placement enum, f64 buffer).

	@param anchorState Instance | State<Instance> -- the element to float relative to
	@param options { placement: string, offset: number, boundary: Instance }? -- positioning config
	@return { Position: State<UDim2>, Visible: State<boolean>, FloatRef: (Instance?) -> () }
]=]

local RunService = game:GetService("RunService")
local Engine = require(script.Parent.Parent.Core.Engine)

local PLACE_BOTTOM = 0
local PLACE_TOP = 1
local PLACE_LEFT = 2
local PLACE_RIGHT = 3
local PLACE_MASK = 0x03
local FLAG_VISIBLE = 0x04

local PLACE_MAP: { [string]: number } = {
	bottom = PLACE_BOTTOM,
	top = PLACE_TOP,
	left = PLACE_LEFT,
	right = PLACE_RIGHT,
}

-- Stride-24 f64 buffer: +0 offset, +8 lastX, +16 lastY
local STRIDE = 24
local cap = 8
local numBuf = buffer.create(cap * STRIDE)
local flagsBuf = buffer.create(cap) -- u8: bits 0..1 placement | bit 2 FLAG_VISIBLE
local anchorSources: { any } = table.create(cap)
local anchorIds: { number } = table.create(cap) -- 0 if static/non-engine
local floatRefs: { any } = table.create(cap)
local boundaries: { GuiObject? } = table.create(cap)
local posStateIds: { number } = table.create(cap)
local visStateIds: { number } = table.create(cap)
local floatIds: { number } = table.create(cap)
local idToSlot: { [number]: number } = {}
local count = 0
local nextFloatId = 1
local renderConn: RBXScriptConnection? = nil

local function growIfNeeded(needed: number)
	if needed <= cap then
		return
	end
	local newCap = cap * 2
	while newCap < needed do
		newCap *= 2
	end
	local nextNum = buffer.create(newCap * STRIDE)
	buffer.copy(nextNum, 0, numBuf, 0, count * STRIDE)
	numBuf = nextNum
	local nextFlags = buffer.create(newCap)
	buffer.copy(nextFlags, 0, flagsBuf, 0, count)
	flagsBuf = nextFlags
	cap = newCap
end

local function removeSlot(slot: number)
	local last = count
	local removedId = floatIds[slot]
	idToSlot[removedId] = nil
	if slot ~= last then
		local movedId = floatIds[last]
		buffer.copy(numBuf, (slot - 1) * STRIDE, numBuf, (last - 1) * STRIDE, STRIDE)
		buffer.writeu8(flagsBuf, slot - 1, buffer.readu8(flagsBuf, last - 1))
		anchorSources[slot] = anchorSources[last]
		anchorIds[slot] = anchorIds[last]
		floatRefs[slot] = floatRefs[last]
		boundaries[slot] = boundaries[last]
		posStateIds[slot] = posStateIds[last]
		visStateIds[slot] = visStateIds[last]
		floatIds[slot] = movedId
		idToSlot[movedId] = slot
	end
	anchorSources[last] = nil
	anchorIds[last] = nil :: any
	floatRefs[last] = nil
	boundaries[last] = nil
	posStateIds[last] = nil :: any
	visStateIds[last] = nil :: any
	floatIds[last] = nil :: any
	count = last - 1
	if count == 0 and renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
end

local function stepFloats()
	local i = count
	while i >= 1 do
		if i > count then
			i = count
			if i < 1 then break end
		end
		local flags = buffer.readu8(flagsBuf, i - 1)
		local aid = anchorIds[i]
		local anchor: any
		if aid ~= 0 then
			anchor = Engine.Values[aid]
		else
			local src = anchorSources[i]
			anchor = if type(src) == "function" then src() else src
		end

		local floatInst: any = floatRefs[i]._value
		if not anchor or not floatInst or typeof(anchor) ~= "Instance" or typeof(floatInst) ~= "Instance"
			or not anchor:IsDescendantOf(game) or not floatInst:IsDescendantOf(game)
		then
			if bit32.btest(flags, FLAG_VISIBLE) then
				buffer.writeu8(flagsBuf, i - 1, bit32.band(flags, bit32.bnot(FLAG_VISIBLE)))
				Engine.set(visStateIds[i], false)
			end
			i -= 1
			continue
		end

		if not bit32.btest(flags, FLAG_VISIBLE) then
			flags = bit32.bor(flags, FLAG_VISIBLE)
			buffer.writeu8(flagsBuf, i - 1, flags)
			Engine.set(visStateIds[i], true)
		end

		local off = (i - 1) * STRIDE
		local offset = buffer.readf64(numBuf, off)
		local absPos = anchor.AbsolutePosition
		local absSize = anchor.AbsoluteSize
		local floatSize = floatInst.AbsoluteSize

		local place = bit32.band(flags, PLACE_MASK)
		local x, y = 0, 0
		if place == PLACE_BOTTOM then
			x = absPos.X + (absSize.X * 0.5) - (floatSize.X * 0.5)
			y = absPos.Y + absSize.Y + offset
		elseif place == PLACE_TOP then
			x = absPos.X + (absSize.X * 0.5) - (floatSize.X * 0.5)
			y = absPos.Y - floatSize.Y - offset
		elseif place == PLACE_LEFT then
			x = absPos.X - floatSize.X - offset
			y = absPos.Y + (absSize.Y * 0.5) - (floatSize.Y * 0.5)
		else
			x = absPos.X + absSize.X + offset
			y = absPos.Y + (absSize.Y * 0.5) - (floatSize.Y * 0.5)
		end

		local bound = boundaries[i]
		if bound then
			local bPos = bound.AbsolutePosition
			local bSize = bound.AbsoluteSize
			if x < bPos.X then
				x = bPos.X + offset
			elseif (x + floatSize.X) > (bPos.X + bSize.X) then
				x = bPos.X + bSize.X - floatSize.X - offset
			end
			if y < bPos.Y then
				y = bPos.Y + offset
			elseif (y + floatSize.Y) > (bPos.Y + bSize.Y) then
				y = bPos.Y + bSize.Y - floatSize.Y - offset
			end
		end

		if x ~= buffer.readf64(numBuf, off + 8) or y ~= buffer.readf64(numBuf, off + 16) then
			buffer.writef64(numBuf, off + 8, x)
			buffer.writef64(numBuf, off + 16, y)
			Engine.set(posStateIds[i], UDim2.fromOffset(x, y))
		end

		i -= 1
	end
end

return function(_Scope, _Signal)
	return function(self, anchorState, options)
		local placeEnum = PLACE_MAP[(options and options.placement) or "bottom"] or PLACE_BOTTOM
		local offset = (options and options.offset) or 8
		local rawBound = options and options.boundary
		local validBound: GuiObject? = if rawBound and typeof(rawBound) == "Instance" and rawBound:IsA("GuiObject") then rawBound else nil

		local getPos = self.value(UDim2.new())
		local getVis = self.value(false)
		local floatRef = self.Ref()

		local fid = nextFloatId
		nextFloatId += 1
		count += 1
		growIfNeeded(count)

		local off = (count - 1) * STRIDE
		buffer.writef64(numBuf, off, offset)
		buffer.writef64(numBuf, off + 8, math.huge)
		buffer.writef64(numBuf, off + 16, math.huge)
		buffer.writeu8(flagsBuf, count - 1, placeEnum)

		anchorSources[count] = anchorState
		anchorIds[count] = Engine.resolveId(anchorState) or 0
		floatRefs[count] = floatRef
		boundaries[count] = validBound
		posStateIds[count] = Engine.resolveId(getPos) :: number
		visStateIds[count] = Engine.resolveId(getVis) :: number
		floatIds[count] = fid
		idToSlot[fid] = count

		if not renderConn then
			renderConn = RunService.RenderStepped:Connect(stepFloats)
		end

		self._trove:Add(function()
			local slot = idToSlot[fid]
			if slot then
				removeSlot(slot)
			end
		end)

		return {
			Position = getPos,
			Visible = getVis,
			FloatRef = function(inst)
				floatRef:Set(inst)
			end,
		}
	end
end
