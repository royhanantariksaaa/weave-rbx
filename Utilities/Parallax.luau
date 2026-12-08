--!optimize 2
--[=[
	@within Weave
	@module Parallax

	Scrolling utility that shifts layers at different speeds based on a scroll
	state, producing a parallax effect.

	@param scrollState -- reactive scroll position
	@param layers { { instance: Instance, speed: number } } -- one entry per parallax layer
	@return any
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
	return function(self, scrollState, layersSpec)
		-- We expect scrollState to be a Value<Vector2>, Value<number>, Spring, or Tween.
		-- For simplicity, if number, we assume vertical scrolling (Y).

		local lastScrollX: number? = nil
		local lastScrollY: number? = nil

		local function updateParallax()
			local scrollVal = readMaybeState(scrollState) or 0
			local scrollX = 0
			local scrollY = 0

			if typeof(scrollVal) == "Vector2" then
				scrollX = scrollVal.X
				scrollY = scrollVal.Y
			elseif type(scrollVal) == "number" then
				scrollY = scrollVal
			end

			if scrollX == lastScrollX and scrollY == lastScrollY then
				return
			end
			lastScrollX = scrollX
			lastScrollY = scrollY

			for i = 1, #layersSpec do
				local layer = layersSpec[i]
				local inst = layer.instance
				local speed = layer.speed or 1.0
				local speedX = layer.speedX or speed
				local speedY = layer.speedY or speed

				if inst and typeof(inst) == "Instance" and inst:IsA("GuiObject") then
					inst.Position = UDim2.fromOffset(-scrollX * speedX, -scrollY * speedY)
				end
			end
		end

		-- We bind to RenderStepped to ensure smooth frame-perfect interpolation
		-- if the scrollState is a Spring or Tween.
		self._trove:Add(RunService.RenderStepped:Connect(updateParallax))
		
		-- Also run once immediately
		updateParallax()
		
		return nil
	end
end
