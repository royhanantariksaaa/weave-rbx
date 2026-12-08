--!optimize 2
--[=[
	@within Weave
	@module Float

	General-purpose floating UI positioning engine. Useful for tooltips,
	dropdowns, and context menus that must escape `ClipsDescendants`.

	@param anchorRef Instance -- the element to float relative to
	@param options { placement: string, offset: number, boundary: Instance }? -- positioning config
	@return { Position: Value<UDim2>, Visible: Value<boolean> } -- reactive float state
]=]

local RunService = game:GetService("RunService")
local Engine = require(script.Parent.Parent.Core.Engine)

local function readMaybeState(v: any): any
	local id = Engine.resolveId(v)
	if id then
		return Engine.peek(id)
	end
	if type(v) == "function" then
		return v()
	end
	if type(v) == "table" and type(v.Get) == "function" then
		return v:Get()
	end
	return v
end

return function(_Scope, _Signal)
	return function(self, anchorState, options)
		local placement = (options and options.placement) or "bottom"
		local offset = (options and options.offset) or 8
		local screenBoundary = options and options.boundary

		local getPos, setPos = self.value(UDim2.new())
		local getVis, setVis = self.value(false)

		local floatRef = self.Ref()
		local lastX: number? = nil
		local lastY: number? = nil
		local lastVis = false

		local function updatePosition()
			local anchor = readMaybeState(anchorState)
			if not anchor or typeof(anchor) ~= "Instance" or not anchor:IsA("GuiObject") then
				if lastVis then
					lastVis = false
					setVis(false)
				end
				return
			end

			local floatInst = floatRef:Get()
			if not floatInst or typeof(floatInst) ~= "Instance" or not floatInst:IsA("GuiObject") then
				if lastVis then
					lastVis = false
					setVis(false)
				end
				return
			end

			if not anchor:IsDescendantOf(game) or not floatInst:IsDescendantOf(game) then
				if lastVis then
					lastVis = false
					setVis(false)
				end
				return
			end

			if not lastVis then
				lastVis = true
				setVis(true)
			end

			local absPos = anchor.AbsolutePosition
			local absSize = anchor.AbsoluteSize
			local floatSize = floatInst.AbsoluteSize

			local x, y = 0, 0

			if placement == "bottom" then
				x = absPos.X + (absSize.X / 2) - (floatSize.X / 2)
				y = absPos.Y + absSize.Y + offset
			elseif placement == "top" then
				x = absPos.X + (absSize.X / 2) - (floatSize.X / 2)
				y = absPos.Y - floatSize.Y - offset
			elseif placement == "left" then
				x = absPos.X - floatSize.X - offset
				y = absPos.Y + (absSize.Y / 2) - (floatSize.Y / 2)
			elseif placement == "right" then
				x = absPos.X + absSize.X + offset
				y = absPos.Y + (absSize.Y / 2) - (floatSize.Y / 2)
			end

			if screenBoundary and typeof(screenBoundary) == "Instance" and screenBoundary:IsA("GuiObject") then
				local boundsPos = screenBoundary.AbsolutePosition
				local boundsSize = screenBoundary.AbsoluteSize

				if x < boundsPos.X then
					x = boundsPos.X + offset
				elseif (x + floatSize.X) > (boundsPos.X + boundsSize.X) then
					x = boundsPos.X + boundsSize.X - floatSize.X - offset
				end

				if y < boundsPos.Y then
					y = boundsPos.Y + offset
				elseif (y + floatSize.Y) > (boundsPos.Y + boundsSize.Y) then
					y = boundsPos.Y + boundsSize.Y - floatSize.Y - offset
				end
			end

			if x ~= lastX or y ~= lastY then
				lastX = x
				lastY = y
				setPos(UDim2.fromOffset(x, y))
			end
		end

		self._trove:Add(RunService.RenderStepped:Connect(updatePosition))

		return {
			Position = getPos,
			Visible = getVis,
			FloatRef = function(inst)
				floatRef:Set(inst)
			end,
		}
	end
end
