local Hostname = {}

local MIN_WILDCARD_PARENT_LABELS = 2

local function parent(name)
    local dot = name:find(".", 1, true)
    local result
    if dot and dot > 1 then
        result = name:sub(dot + 1)
    end
    return result
end

local function labelCount(name)
    local count = 0
    for _ in name:gmatch("[^.]+") do
        count = count + 1
    end
    return count
end

local function covers(name, host)
    local result = name == host
    if name:sub(1, 2) == "*." then
        local rest = name:sub(3)
        result = labelCount(rest) >= MIN_WILDCARD_PARENT_LABELS and rest == parent(host)
    end
    return result
end

function Hostname.matches(host, names)
    local found = false
    for _, name in ipairs(names) do
        found = found or covers(name:lower(), host:lower())
    end
    return found
end

return Hostname
