--!strict
--[=[
	@within Weave
	@module Symbol

	Lightweight internal sentinel factory for unique prop/node keys that can
	never collide with Roblox Instance property strings.
]=]

local function Symbol(name: string): any
	local sym = newproxy(true)
	local mt = getmetatable(sym)
	mt.__tostring = function()
		return name
	end
	return sym
end

return Symbol
