--!optimize 2
--[=[
	@within Weave
	@module MediaQuery

	Responsive breakpoint state. Returns a reactive string naming the active
	breakpoint based on the viewport size.

	@param breakpoints { [string]: number } -- name → minimum width (e.g. `{ mobile = 0, desktop = 960 }`)
	@return () -> string -- getter for the active breakpoint name
]=]

local Workspace = game:GetService("Workspace")

return function(_Scope, _Signal, _Value)
	return function(self, breakpoints)
		-- Sort breakpoints descending by threshold
		local sorted = {}
		for name, threshold in pairs(breakpoints) do
			table.insert(sorted, { name = name, threshold = threshold })
		end
		table.sort(sorted, function(a, b) return a.threshold > b.threshold end)

		local function resolve(width)
			if #sorted == 0 then
				return ""
			end
			for _, bp in ipairs(sorted) do
				if width >= bp.threshold then
					return bp.name
				end
			end
			return sorted[#sorted].name -- smallest breakpoint fallback
		end

		local cam = Workspace.CurrentCamera
		local initialWidth = if cam then cam.ViewportSize.X else 0
		local getBp, setBp = self.value(resolve(initialWidth))

		local viewportConn: RBXScriptConnection? = nil
		local function bindCamera(camera: Camera?)
			if viewportConn then
				viewportConn:Disconnect()
				viewportConn = nil
			end
			if camera then
				local newBp = resolve(camera.ViewportSize.X)
				if newBp ~= getBp() then
					setBp(newBp)
				end
				viewportConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
					local bp = resolve(camera.ViewportSize.X)
					if bp ~= getBp() then
						setBp(bp)
					end
				end)
			end
		end

		bindCamera(cam)
		local camConn = Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
			bindCamera(Workspace.CurrentCamera)
		end)

		self._trove:Add(function()
			camConn:Disconnect()
			if viewportConn then
				viewportConn:Disconnect()
				viewportConn = nil
			end
		end)

		return getBp
	end
end
