--!optimize 2
--[=[
	@within Weave
	@module Timer

	A reactive numeric state that increments every `interval` seconds. Useful
	for time-driven UI (cooldowns, tickers).

	@param interval number -- seconds between increments
	@return () -> number -- getter for the tick count
]=]

local Helpers = require(script.Parent.Parent.Core.Helpers)

local timerPool = nil
local initialisedPool = false

local function onTimerUpdate(pool, dt)
	local i = pool.count
	while i >= 1 do
		if i > pool.count then
			i = pool.count
			if i < 1 then break end
		end
		local t = pool.list[i]
		if t ~= nil then
			t.elapsed += dt
			if t.elapsed >= t.interval then
				local increments = math.floor(t.elapsed / t.interval)
				t.elapsed -= increments * t.interval
				t.setState(t.state:Peek() + increments)
			end
		end
		i -= 1
	end
end

return function(_Scope, _Signal, _Value)
	return function(self, interval)
		assert(type(interval) == "number" and interval > 0 and interval == interval, "Weave.Timer: interval must be a positive number")
		local state, setState = self.value(0)

		if not initialisedPool then
			initialisedPool = true
			timerPool = Helpers.CreatePool(onTimerUpdate)
		end

		local timerData = {
			state = state,
			setState = setState,
			interval = interval,
			elapsed = 0,
		}
		
		timerData.timerIndex = timerPool:Add(timerData)

		self._trove:Add(function()
			if timerPool then
				timerPool:RemoveItem(timerData, "timerIndex")
			end
		end)

		return state
	end
end
