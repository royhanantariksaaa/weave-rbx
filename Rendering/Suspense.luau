--!optimize 2
--[=[
	@within Weave
	@module Suspense

	Halts rendering of `Children` until an `Async` resource resolves,
	showing `Fallback` while pending. `Resource` may be a single async state
	or a table of them (all must resolve).

	@param props { Resource: any, Fallback: () -> WeaveNode, Children: () -> WeaveNode }
	@return WeaveNode
]=]

local Engine = require(script.Parent.Parent.Core.Engine)

local function isSingleAsync(resource)
	local id = Engine.resolveId(resource)
	if id and Engine.StateTypes[id] == "Async" then
		return true
	end
	return type(resource) == "table" and (resource.Type == "Async" or resource.Type == "WeaveAsync")
end

return function(_Scope, Signal)
	return function(self, props)
		local fallback = props.Fallback
		local resource = props.Resource
		local children = props.Children

		local isSingle = isSingleAsync(resource)
		local resources = isSingle and { resource } or resource

		local statusState = self.Computed(function(use)
			for _, res in ipairs(resources) do
				local st = use(res)
				if st.Status == "Pending" then return "Pending" end
				if st.Status == "Rejected" then return "Rejected" end
			end
			return "Resolved"
		end)

		return self.Switch(statusState, {
			Pending = fallback,
			Resolved = function(childScope)
				local values = table.create(#resources)
				for i, res in ipairs(resources) do
					local st = Engine.peek(res)
					values[i] = st and st.Value or nil
				end
				return children(childScope, isSingle and values[1] or values)
			end,
			Rejected = function(childScope)
				local err = nil
				for _, res in ipairs(resources) do
					local st = Engine.peek(res)
					if st and st.Status == "Rejected" then
						err = st.Error
						break
					end
				end
				-- Escalate to ErrorBoundary component if one exists
				error("Weave Suspense: Resource rejected -> " .. tostring(err))
			end
		})
	end
end
