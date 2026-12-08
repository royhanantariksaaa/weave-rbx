--!optimize 2
--[=[
	@within Weave
	@module Portal

	Out-of-tree rendering. Renders children into a target `Instance` outside
	the normal parent hierarchy (e.g. into `PlayerGui` or a tooltip layer).

	@param props { Target: Instance, [Weave.Children]: ... } -- target and children
	@return WeaveNode
]=]

local Shared = require(script.Parent._shared)

return function(Scope, _Signal, Reconciler)
	return function(self, props)
		local targetState = props.Target
		local children = props[Reconciler.Children] or props.Children
		if not children then
			for i = 1, #props do
				if not children then
					children = {}
				end
				table.insert(children, props[i])
			end
		end

		local portalScope = Scope.new(self)
		local container = Instance.new("Folder")
		container.Name = "WeavePortal"
		portalScope._trove:Add(container)
		if children then
			Reconciler.Reconcile(container, { [Reconciler.Children] = children }, portalScope._trove)
		end

		local function updateTarget()
			local targetInstance = Shared.resolveStateValue(targetState)
			if container.Parent ~= targetInstance then
				pcall(function()
					container.Parent = targetInstance
				end)
			end
		end

		self.effect(updateTarget)

		self._trove:Add(function()
			portalScope._trove:Destroy()
		end)

		return {} -- Safely ignored by the reconciler
	end
end
