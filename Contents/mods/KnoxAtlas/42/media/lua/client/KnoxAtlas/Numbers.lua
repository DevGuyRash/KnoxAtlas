local Numbers = {}

local function token(text)
    if #text > 128 then return false end
    local mantissa, exponent = text:match("^([^eE]+)([eE].+)$")
    if exponent and not exponent:match("^[eE][+-]?[0-9]+$") then return false end
    mantissa = mantissa or text
    if not mantissa:match("^-?[0-9]+$") and not mantissa:match("^-?[0-9]+%.[0-9]+$") then return false end
    return not mantissa:match("^-?0[0-9]")
end

function Numbers.text(value)
    if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
        return nil, "non-finite number"
    end
    if value == 0 then return "0" end
    local text = tostring(value)
    if not token(text) then return nil, "non-JSON numeric locale" end
    if tonumber(text) ~= value then
        text = string.format("%.17g", value)
        if not token(text) then return nil, "non-JSON numeric locale" end
    end
    if tonumber(text) ~= value then return nil, "number text loses precision" end
    return text
end

return Numbers
