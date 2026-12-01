-- A choice from a short list: a dialog with a row per value, the chosen one ticked. A tap on a
-- row closes it and passes the row's number on.
local ButtonDialog = require("ui/widget/buttondialog")
local UIManager = require("ui/uimanager")

local Choice = {}

-- opts: { title, labels = { text }, selected = index, pick = function(index) }
function Choice.show(opts)
    local dialog
    local rows = {}
    for i, label in ipairs(opts.labels) do
        rows[#rows + 1] = {
            {
                text = label,
                align = "left",
                checked_func = function()
                    return i == opts.selected
                end,
                callback = function()
                    UIManager:close(dialog)
                    opts.pick(i)
                end,
            },
        }
    end
    dialog = ButtonDialog:new({ title = opts.title, title_align = "center", buttons = rows })
    UIManager:show(dialog)
    return dialog
end

return Choice
