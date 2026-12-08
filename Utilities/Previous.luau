--!optimize 2
--[=[
	@within Weave
	@module Previous

	A state that always holds the *previous* value of another state. On the
	source's first read the previous value is `nil`.

	@param state -- the source state (or getter)
	@return () -> any -- getter for the prior value
]=]

local Engine = require(script.Parent.Parent.Core.Engine)

local function readState(v: any): any
	local id = Engine.resolveId(v)
	if id then
		return Engine.get(id)
	end
	if type(v) == "function" then
		return v()
	end
	if type(v) == "table" and type(v.Get) == "function" then
		return v:Get()
	end
	return v
end

return function(_Scope, _Signal, _Value)
	return function(self, state)
		local current = nil
		local isFirst = true
		local prev, setPrev = self.value(nil)
		
		self.effect(function()
			local newVal = readState(state)
			if isFirst then
				isFirst = false
				current = newVal
				setPrev(current)
				return
			end
			setPrev(current)
			current = newVal
		end)
		return prev
	end
end
