--!optimize 2
--[=[
	@within Weave
	@module Trove

	Lightweight internal cleanup container for connections, instances, callbacks,
	threads, and destroyable objects.
]=]

local Trove = {}
Trove.__index = Trove

local function cleanupObject(obj: any)
	local t = typeof(obj)
	if t == "function" then
		obj()
	elseif t == "RBXScriptConnection" then
		obj:Disconnect()
	elseif t == "Instance" then
		obj:Destroy()
	elseif t == "thread" then
		pcall(task.cancel, obj)
	elseif t == "table" then
		if type(obj.Destroy) == "function" then
			obj:Destroy()
		elseif type(obj.Disconnect) == "function" then
			obj:Disconnect()
		elseif type(obj.destroy) == "function" then
			obj:destroy()
		elseif type(obj.Clean) == "function" then
			obj:Clean()
		elseif type(obj.Cancel) == "function" then
			obj:Cancel()
		end
	end
end

function Trove.new()
	return setmetatable({ _objects = {} }, Trove)
end

function Trove:Add(obj: any): any
	if obj ~= nil then
		table.insert(self._objects, obj)
	end
	return obj
end

function Trove:Connect(signal: any, fn: (...any) -> ()): any
	local conn = if type(signal.Connect) == "function" then signal:Connect(fn) else signal:connect(fn)
	return self:Add(conn)
end

function Trove:Remove(obj: any): boolean
	local idx = table.find(self._objects, obj)
	if idx then
		table.remove(self._objects, idx)
		cleanupObject(obj)
		return true
	end
	return false
end

function Trove:Clean()
	local objs = self._objects
	for i = #objs, 1, -1 do
		local obj = objs[i]
		objs[i] = nil
		cleanupObject(obj)
	end
end

Trove.Destroy = Trove.Clean

return Trove
