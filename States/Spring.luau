--!native
--!optimize 2
--[=[
	@within Weave
	@module Spring

	Native-C register-tiled spring animation reactive state:
	- Single contiguous `f64` `buffer` per spring (`[pos(n) | vel(n) | tgt(n)]`),
	  replacing 4 Luau tables (`_channels`, `_velocities`, `_targetChannels`, `_prevChannels`).
	- Numeric `kind` tag (`1..7`) for integer dispatch in decompose/recompose.
	- Register-tiled `springUpdate`: outer loop over channels, inner substep loop
	  entirely in CPU floating-point registers (1 read + 1 write per channel per frame).
]=]

local AnimationState = require(script.Parent.AnimationState)
local Types = require(script.Parent.Parent.Types)
local Helpers = require(script.Parent.Parent.Core.Helpers)
local Debug = require(script.Parent.Parent.Core.Debug)
local Engine = require(script.Parent.Parent.Core.Engine)

local MAX_ITERATIONS = 16

local K_UNSUPPORTED = 0
local K_NUMBER = 1
local K_VECTOR2 = 2
local K_VECTOR3 = 3
local K_UDIM = 4
local K_UDIM2 = 5
local K_COLOR3 = 6
local K_CFRAME = 7

local function kindAndCountOf(value: any): (number, number)
	local t = typeof(value)
	if t == "number" then return K_NUMBER, 1
	elseif t == "Vector2" then return K_VECTOR2, 2
	elseif t == "Vector3" then return K_VECTOR3, 3
	elseif t == "UDim" then return K_UDIM, 2
	elseif t == "UDim2" then return K_UDIM2, 4
	elseif t == "Color3" then return K_COLOR3, 3
	elseif t == "CFrame" then return K_CFRAME, 12
	end
	return K_UNSUPPORTED, 1
end

-- Writes decomposed channels into `buf` starting at `baseOff` (byte offset).
local function writeChannels(buf: buffer, baseOff: number, kind: number, value: any)
	if kind == K_NUMBER then
		buffer.writef64(buf, baseOff, value)
	elseif kind == K_VECTOR2 then
		buffer.writef64(buf, baseOff, value.X)
		buffer.writef64(buf, baseOff + 8, value.Y)
	elseif kind == K_VECTOR3 then
		buffer.writef64(buf, baseOff, value.X)
		buffer.writef64(buf, baseOff + 8, value.Y)
		buffer.writef64(buf, baseOff + 16, value.Z)
	elseif kind == K_UDIM then
		buffer.writef64(buf, baseOff, value.Scale)
		buffer.writef64(buf, baseOff + 8, value.Offset)
	elseif kind == K_UDIM2 then
		buffer.writef64(buf, baseOff, value.X.Scale)
		buffer.writef64(buf, baseOff + 8, value.X.Offset)
		buffer.writef64(buf, baseOff + 16, value.Y.Scale)
		buffer.writef64(buf, baseOff + 24, value.Y.Offset)
	elseif kind == K_COLOR3 then
		buffer.writef64(buf, baseOff, value.R)
		buffer.writef64(buf, baseOff + 8, value.G)
		buffer.writef64(buf, baseOff + 16, value.B)
	elseif kind == K_CFRAME then
		local c0, c1, c2, c3, c4, c5, c6, c7, c8, c9, c10, c11 = value:GetComponents()
		buffer.writef64(buf, baseOff, c0)
		buffer.writef64(buf, baseOff + 8, c1)
		buffer.writef64(buf, baseOff + 16, c2)
		buffer.writef64(buf, baseOff + 24, c3)
		buffer.writef64(buf, baseOff + 32, c4)
		buffer.writef64(buf, baseOff + 40, c5)
		buffer.writef64(buf, baseOff + 48, c6)
		buffer.writef64(buf, baseOff + 56, c7)
		buffer.writef64(buf, baseOff + 64, c8)
		buffer.writef64(buf, baseOff + 72, c9)
		buffer.writef64(buf, baseOff + 80, c10)
		buffer.writef64(buf, baseOff + 88, c11)
	end
end

local function recompose(buf: buffer, kind: number): any
	if kind == K_NUMBER then
		return buffer.readf64(buf, 0)
	elseif kind == K_VECTOR2 then
		return Vector2.new(buffer.readf64(buf, 0), buffer.readf64(buf, 8))
	elseif kind == K_VECTOR3 then
		return Vector3.new(buffer.readf64(buf, 0), buffer.readf64(buf, 8), buffer.readf64(buf, 16))
	elseif kind == K_UDIM then
		return UDim.new(buffer.readf64(buf, 0), math.round(buffer.readf64(buf, 8)))
	elseif kind == K_UDIM2 then
		return UDim2.new(
			buffer.readf64(buf, 0),
			math.round(buffer.readf64(buf, 8)),
			buffer.readf64(buf, 16),
			math.round(buffer.readf64(buf, 24))
		)
	elseif kind == K_COLOR3 then
		return Color3.new(
			math.clamp(buffer.readf64(buf, 0), 0, 1),
			math.clamp(buffer.readf64(buf, 8), 0, 1),
			math.clamp(buffer.readf64(buf, 16), 0, 1)
		)
	elseif kind == K_CFRAME then
		return CFrame.new(
			buffer.readf64(buf, 0), buffer.readf64(buf, 8), buffer.readf64(buf, 16),
			buffer.readf64(buf, 24), buffer.readf64(buf, 32), buffer.readf64(buf, 40),
			buffer.readf64(buf, 48), buffer.readf64(buf, 56), buffer.readf64(buf, 64),
			buffer.readf64(buf, 72), buffer.readf64(buf, 80), buffer.readf64(buf, 88)
		)
	end
	return buffer.readf64(buf, 0)
end

local function allocSpringBuffer(kind: number, n: number, initialValue: any): buffer
	-- Layout: [pos: n*8 | vel: n*8 (zeroed) | tgt: n*8]
	local stride = n * 8
	local buf = buffer.create(stride * 3)
	if kind ~= K_UNSUPPORTED then
		writeChannels(buf, 0, kind, initialValue)
		buffer.copy(buf, stride * 2, buf, 0, stride)
	end
	return buf
end

local springPool = nil
local initialisedPool = false

local function springUpdate(pool, dt)
	dt = math.min(dt, 0.1)
	Debug.Track("SpringUpdates")
	local anyDirty = false
	for i = pool.count, 1, -1 do
		local spring = pool.list[i]
		if not spring._isAwake then
			pool:RemoveItem(spring, "_poolIndex")
			continue
		end

		local spd = spring._speed
		local dmp = spring._damping
		local requiredIterations = math.ceil((dt * spd) / 0.5)
		local iterations = math.clamp(requiredIterations, 2, MAX_ITERATIONS)
		local subDt = dt / iterations
		local stiffness = spd * spd
		local dampingTerm = 2.0 * spd * dmp

		local buf: buffer = spring._buf
		local n: number = spring._channelCount
		local stride = n * 8
		local velBase = stride
		local tgtBase = stride * 2

		local settled = true
		local dirty = false

		-- Register-tiled integration: 1 read + 1 write per channel across all substeps
		for j = 0, n - 1 do
			local off = j * 8
			local origP = buffer.readf64(buf, off)
			local p = origP
			local v = buffer.readf64(buf, velBase + off)
			local tgt = buffer.readf64(buf, tgtBase + off)

			for _ = 1, iterations do
				local force = stiffness * (tgt - p) - dampingTerm * v
				v += force * subDt
				p += v * subDt
			end

			if p ~= origP then
				dirty = true
			end
			if math.abs(p - tgt) >= 0.001 or math.abs(v) >= 0.001 then
				settled = false
			end

			buffer.writef64(buf, off, p)
			buffer.writef64(buf, velBase + off, v)
		end

		if settled then
			buffer.copy(buf, 0, buf, tgtBase, stride)
			buffer.fill(buf, velBase, 0, stride)
			spring._isAwake = false
			dirty = true
			pool:RemoveItem(spring, "_poolIndex")
		end

		if dirty then
			local newValue = recompose(buf, spring._kind)
			if newValue ~= spring._value then
				spring._value = newValue
				local id = spring._id
				Engine.Values[id] = newValue
				Engine.Changed[id] = true
				anyDirty = true
				spring._changed:Fire(newValue)
			end
		end
	end
	if anyDirty then
		Engine.flush()
	end
end

local Spring = setmetatable({}, { __index = AnimationState })
Spring.__index = Spring
Spring.Type = "WeaveSpring"

function Spring.new<T>(targetAccessor, speed: number?, damping: number?): Types.Spring<T>
	local targetId = Engine.resolveId(targetAccessor)
	local initialValue = Engine.Values[targetId]
	local kind, n = kindAndCountOf(initialValue)
	local self = setmetatable({
		_speed = speed or 10,
		_damping = damping or 1,
		_value = initialValue,
		_buf = allocSpringBuffer(kind, n, initialValue),
		_channelCount = n,
		_kind = kind,
		_isAwake = false,
		_poolIndex = nil,
	}, Spring)
	AnimationState._init(self, targetAccessor)
	return self :: any
end

--[=[
	Handles the _onTargetChanged operation for Spring.
]=]
function Spring:_onTargetChanged()
	local target = Engine.Values[self._targetStateId]
	local targetKind, targetCount = kindAndCountOf(target)
	if targetKind ~= self._kind then
		self._kind = targetKind
		self._channelCount = targetCount
		self._buf = allocSpringBuffer(targetKind, targetCount, target)
		self._value = target
		Engine.Values[self._id] = target
		Engine.Changed[self._id] = true
		Engine.flush()
		self._changed:Fire(target)
		return
	end
	local tgtBase = self._channelCount * 16
	writeChannels(self._buf, tgtBase, self._kind, target)
end

--[=[
	Documents the _doAwake API.
]=]
function Spring:_doAwake()
	if self._isAwake then return end
	local target = Engine.Values[self._targetStateId]
	local targetKind, targetCount = kindAndCountOf(target)
	if targetKind ~= self._kind then
		self._kind = targetKind
		self._channelCount = targetCount
		self._buf = allocSpringBuffer(targetKind, targetCount, target)
		self._value = target
		Engine.Values[self._id] = target
		Engine.Changed[self._id] = true
		Engine.flush()
		self._changed:Fire(target)
		return
	end
	self._isAwake = true
	if not initialisedPool then
		initialisedPool = true
		springPool = Helpers.CreatePool(springUpdate)
	end
	if not self._poolIndex then
		self._poolIndex = springPool:Add(self)
	end
end

--[=[
	Handles the _onBeforeDestroy operation for Spring.
]=]
function Spring:_onBeforeDestroy()
	if self._isAwake then self._isAwake = false end
end

--[=[
	Documents the SetSpeed API.
	@param speed Value passed to this API.
]=]
function Spring:SetSpeed(speed: number)
	self._speed = speed
	if not self._isAwake then self:Awake() end
end

--[=[
	Documents the SetDamping API.
	@param damping Value passed to this API.
]=]
function Spring:SetDamping(damping: number)
	self._damping = damping
	if not self._isAwake then self:Awake() end
end

return function<T>(targetAccessor, speed: number?, damping: number?): Types.Spring<T>
	return Spring.new(targetAccessor, speed, damping)
end
