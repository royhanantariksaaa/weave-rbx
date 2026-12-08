--!optimize 2
--[=[
	@within Weave
	@module ErrorBoundary

	Wraps component building in a `pcall` to prevent a crash in one subtree
	from tearing down the whole tree. If the builder throws, `fallbackFunc`
	renders instead (if provided).

	@param builderFunc () -> WeaveNode -- the protected subtree
	@param fallbackFunc (() -> WeaveNode)? -- optional fallback on error
	@return WeaveNode
]=]

local Engine = require(script.Parent.Parent.Core.Engine)

return function(Scope, _Signal)
	return function(self, builderFunc, fallbackFunc)
		local childScope = Scope.new(self)
		
		Engine.pushScope(childScope)
		local success, result = pcall(builderFunc, childScope)
		Engine.popScope()

		if not success then
			warn("Weave ErrorBoundary caught an error: " .. tostring(result))
			childScope._trove:Destroy()

			if fallbackFunc then
				childScope = Scope.new(self)
				Engine.pushScope(childScope)
				local fallbackSuccess, fallbackResult = pcall(fallbackFunc, childScope, result)
				Engine.popScope()
				result = fallbackSuccess and fallbackResult or nil
			else
				result = nil
			end
		end

		self._trove:Add(childScope._trove)
		return result
	end
end
