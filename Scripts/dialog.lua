-- The game's own confirmation dialogs (CommonGame AsyncAction_ShowConfirmation ->
-- W_ConfirmationDefault_C), so victory / defeat screens look exactly like the game's UI.
-- The answer is read from the dialog's own close functions (PBZConfirmationScreen
-- CloseWindowByConfirmation / Declined / Cancel, hooked in main), whatever input the player
-- used. Fallback: the clicked button's position among the dialog's EntryBox_Buttons entries,
-- which follow the dialog's action order (Confirm, Decline).
local M = {}

local Find = require('find')
local function valid(o) return o ~= nil and o:IsValid() end
local live = Find.get -- the dialog, once found, by its remembered path

local lastClick = nil
function M.onClicked(addr) lastClick = addr end

local closed = {} -- dialog address -> 'yes' / 'no'
function M.onClosed(dialogAddr, answer) closed[dialogAddr] = answer end

-- kind: 'ok' or 'yesno'. Returns a handle, or nil if the dialog could not be shown.
function M.show(pc, kind, title, body)
  local before = {}
  for _, d in ipairs(FindAllOf('CommonGameDialog') or {}) do before[d:GetAddress()] = true end
  local ok, e = pcall(function()
    local A = StaticFindObject('/Script/CommonGame.Default__AsyncAction_ShowConfirmation')
    local action
    if kind == 'yesno' then action = A:ShowConfirmationYesNo(pc, FText(title), FText(body))
    else action = A:ShowConfirmationOk(pc, FText(title), FText(body)) end
    action:Activate()
  end)
  if not ok then print('[BossReplay] dialog failed: ' .. tostring(e) .. string.char(10)); return nil end
  lastClick = nil
  return { before = before, t = os.clock(), kind = kind }
end

-- The dialog's buttons in action order: EntryBox_Buttons entries, else MenuButtons.
function M.buttons(d)
  local list = {}
  local function add(o) if valid(o) then list[#list + 1] = o end end
  pcall(function()
    local entries = d.EntryBox_Buttons:GetAllEntries()
    if type(entries) == 'table' then
      for _, e in ipairs(entries) do
        local o = e
        if type(e) == 'userdata' then pcall(function() o = e:get() end) end
        add(o)
      end
    else
      entries:ForEach(function(_, e) add(e:get()) end)
    end
  end)
  if #list == 0 then pcall(function() d.MenuButtons:ForEach(function(_, b) add(b:get()) end) end) end
  return list
end

-- Returns nil while the dialog is open (or not shown yet), then 'yes' / 'no' / 'ok'.
-- 'timeout' if the dialog never appeared.
function M.poll(h)
  if not h then return 'timeout' end
  if not h.addr then
    for _, d in ipairs(FindAllOf('CommonGameDialog') or {}) do
      if not h.before[d:GetAddress()] and not d:GetFullName():find('Default__', 1, true) then
        h.addr = Find.keep(d)
        closed[h.addr] = nil
        h.buttons = {}
        for i, b in ipairs(M.buttons(d)) do h.buttons[b:GetAddress()] = i end
        break
      end
    end
    if not h.addr and os.clock() - h.t > 3 then return 'timeout' end
    return nil
  end
  local answer = closed[h.addr]
  if answer then
    closed[h.addr] = nil
    if h.kind ~= 'yesno' then return 'ok' end
    return answer
  end
  local d = live('CommonGameDialog', h.addr)
  local open = false
  if d then pcall(function() open = d:IsActivated() end) end
  if open then return nil end
  if h.kind ~= 'yesno' then return 'ok' end
  local idx = lastClick and h.buttons and h.buttons[lastClick]
  if idx == 1 then return 'yes' end -- first action = Confirm
  return 'no'                      -- Decline, back key or anything else
end

-- Close a dialog shown by M.show without an answer (the quick restart replaces it).
function M.close(h)
  if not h then return end
  local d = h.addr and live('CommonGameDialog', h.addr)
  if not d then
    for _, o in ipairs(FindAllOf('CommonGameDialog') or {}) do
      if not h.before[o:GetAddress()] and not o:GetFullName():find('Default__', 1, true) then d = o; break end
    end
  end
  if not d then return end
  local a = d:GetAddress()
  if not pcall(function() d:CloseWindowByCancel() end) then pcall(function() d:DeactivateWidget() end) end
  closed[a] = nil
end

return M
