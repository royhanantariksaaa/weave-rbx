--!optimize 2
--[=[
	@within Weave
	@module AnimateLayout

	FLIP-based layout transition animations. Smoothly animates child
	GuiObjects when layout order or content changes.

	@param container Instance -- the layout container to observe
	@param options { Duration: number, EasingStyle: EnumItem }? -- animation config
	@return { Refresh: () -> () } -- call to re-measure and animate
]=]

return function(_Scope, _Signal, TweenLib)
	return function(self, container, options)
		local duration = (options and options.Duration) or 0.3
		local easingStyle = (options and options.EasingStyle) or Enum.EasingStyle.Quad
		local easingDir = (options and options.EasingDirection) or Enum.EasingDirection.Out
		local info = TweenInfo.new(duration, easingStyle, easingDir)

		local activeTweens = {}
		local lastSnapshot = {}

		-- Snapshot absolute positions relative to container
		local function snapshot()
			local positions = {}
			local containerAbsPos = container.AbsolutePosition
			for _, child in container:GetChildren() do
				if child:IsA("GuiObject") then
					positions[child] = child.AbsolutePosition - containerAbsPos
				end
			end
			return positions
		end

		-- FLIP: compare old positions and animate the delta
		local function playFlip(oldPositions)
			for _, tw in pairs(activeTweens) do
				tw.cancel()
			end
			table.clear(activeTweens)

			local containerAbsPos = container.AbsolutePosition
			for _, child in container:GetChildren() do
				if child:IsA("GuiObject") and oldPositions[child] then
					local oldRel = oldPositions[child]
					local newRel = child.AbsolutePosition - containerAbsPos
					local delta = oldRel - newRel

					if delta.Magnitude > 0.5 then
						local origPos = child.Position
						child.Position = origPos + UDim2.fromOffset(delta.X, delta.Y)
						activeTweens[child] = TweenLib.to(child, info, { Position = origPos })
					end
				end
			end

			lastSnapshot = snapshot()
		end

		-- Debounce: batch all changes in a frame into one FLIP
		local flipPending = false
		local destroyed = false
		local function scheduleFlip()
			if flipPending or destroyed then return end
			local oldPositions = lastSnapshot
			flipPending = true
			task.defer(function()
				flipPending = false
				if destroyed then return end
				playFlip(oldPositions)
			end)
		end

		-- Initialize snapshot
		lastSnapshot = snapshot()

		-- Track LayoutOrder changes per child and disconnect on ChildRemoved to avoid leaks
		local childConns: { [Instance]: RBXScriptConnection } = {}
		local function trackChild(child)
			if child:IsA("GuiObject") and childConns[child] == nil then
				childConns[child] = child:GetPropertyChangedSignal("LayoutOrder"):Connect(scheduleFlip)
			end
		end
		local function untrackChild(child)
			local c = childConns[child]
			if c then
				c:Disconnect()
				childConns[child] = nil
			end
			if activeTweens[child] then
				activeTweens[child].cancel()
				activeTweens[child] = nil
			end
		end

		-- Track layout-triggering changes
		self._trove:Add(container.ChildAdded:Connect(function(child)
			trackChild(child)
			scheduleFlip()
		end))
		self._trove:Add(container.ChildRemoved:Connect(function(child)
			untrackChild(child)
			scheduleFlip()
		end))

		for _, child in container:GetChildren() do trackChild(child) end

		-- Cleanup active tweens & child connections on destroy
		self._trove:Add(function()
			destroyed = true
			for _, c in pairs(childConns) do c:Disconnect() end
			table.clear(childConns)
			for _, tw in pairs(activeTweens) do tw.cancel() end
			table.clear(activeTweens)
		end)

		return { Refresh = scheduleFlip }
	end
end
