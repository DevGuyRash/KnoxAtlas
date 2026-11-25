-- One-line text prompt using the game's own dialog.
local Ask = {}

function Ask.text(title, default, fn)
    local w, h = 360, 150
    local box = ISTextBox:new(getCore():getScreenWidth() / 2 - w / 2, getCore():getScreenHeight() / 2 - h / 2, w, h, title, default or "", nil,
        function(_, button)
            if button.internal == "OK" then
                local value = string.gsub(string.gsub(button.parent.entry:getText(), "^%s+", ""), "%s+$", "")
                if value ~= "" then fn(value) end
            end
        end, 0)
    box.noEmpty = true
    box:initialise()
    box:addToUIManager()
    box:setAlwaysOnTop(true)
    box.entry:focus()
    box.entry:selectAll()
    if JoypadState.players[1] then setJoypadFocus(0, box) end
    return box
end

return Ask
