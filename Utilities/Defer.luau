--!native
--!optimize 2
--[=[
	@within Weave
	@module Defer

	Run a callback on the next frame, after reactive updates settle.
	Uses double-buffered queue tables (0 per-frame table allocations) and a
	pooled runner coroutine (0 per-callback thread allocations).
]=]

local Helpers = require(script.Parent.Parent.Core.Helpers)

local freeThread: thread? = nil
local function callPooled(fn: () -> ())
	local acquired = freeThread
	freeThread = nil
	fn()
	freeThread = acquired
end
local function threadRunner()
	while true do
		callPooled(coroutine.yield())
	end
end
local function spawnPooled(fn: () -> ())
	if freeThread == nil then
		freeThread = coroutine.create(threadRunner)
		coroutine.resume(freeThread :: thread)
	end
	task.spawn(freeThread :: thread, fn)
end

local queueA: { () -> () } = {}
local queueB: { () -> () } = {}
local deferredQueue = queueA
local spareQueue = queueB
local deferredCount = 0
local isConnected = false

local function processQueue()
	local count = deferredCount
	local queue = deferredQueue

	deferredCount = 0
	deferredQueue = spareQueue
	spareQueue = queue
	isConnected = false

	for i = 1, count do
		local fn = queue[i]
		queue[i] = nil :: any
		spawnPooled(fn)
	end
end

local function queueDefer(fn: () -> ())
	deferredCount += 1
	deferredQueue[deferredCount] = fn

	if not isConnected then
		isConnected = true
		Helpers.ScheduleOnce(processQueue)
	end
end

return function(_Scope, _Signal)
	return function(self, fn)
		local cancelled = false
		queueDefer(function()
			if not cancelled then
				fn()
			end
		end)

		self._trove:Add(function()
			cancelled = true
		end)
	end
end
