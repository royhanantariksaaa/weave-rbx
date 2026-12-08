--!optimize 2
--[=[
	@within Weave
	@module Batch

	Coalesce multiple state mutations into a single reactive flush. Under the
	current Engine, mutations are implicitly deferred/batched, so this runs
	`fn` synchronously for backward compatibility.

	@param fn () -> () -- body containing the mutations
	@return any
]=]

local Engine = require(script.Parent.Parent.Core.Engine)

return function(_Scope, _Signal)
	return function(_self, fn)
		Engine.beginBatch()
		local ok, err = pcall(fn)
		Engine.endBatch()
		if not ok then
			error(err, 2)
		end
	end
end
