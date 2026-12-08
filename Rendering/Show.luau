--!optimize 2
--[=[
	@within Weave
	@module Show

	Conditional rendering. Renders `builderFunc` when `conditionState` is
	truthy, renders nothing otherwise. Sugar over `Switch` for the boolean case.

	@param conditionState () -> boolean -- when truthy, children render
	@param builderFunc () -> WeaveNode -- the conditional subtree
	@return WeaveNode
]=]


local Shared = require(script.Parent._shared)

return function(_Scope, _Signal)
	return function(self, conditionState, builderFunc)
		local boolState = self.Computed(function()
			return not not Shared.resolveStateValue(conditionState)
		end)
		return self.Switch(boolState, {
			[true] = builderFunc,
		})
	end
end
