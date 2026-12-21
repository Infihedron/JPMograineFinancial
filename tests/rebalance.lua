-- 1.3: Rebalance, and more accounts than fit on the page
local G = 10000
MONEY = 100 * G
local ns = {}
for _, f in ipairs({"Core","Ledger","Planner","Market","Assets","UI","Pages","Morgrim","Broker"}) do assert(loadfile(DIR .. f .. ".lua"))("JPMograineFinancial", ns) end
ns.Fire("ADDON_LOADED", "JPMograineFinancial"); ns.Fire("PLAYER_LOGIN")
local function add(name, target, bal) local g = ns.AddAccount(nil, name, target); g.balance = bal; return g end
local function check(want, what)
  for i, g in ipairs(ns.char.goals) do assert(g.balance == want[i] * G, ("%s: %s has %s, want %dg"):format(what, g.name, ns.Money(g.balance), want[i])) end
end
local gear, stable, save, ride, low = add("Gear", 30 * G, 0), add("Stable", 5 * G, 4 * G), add("Savings", 0, 10 * G), add("Riding", 90 * G, 45 * G), add("Rainy day", 0, 1 * G)
-- 60g held, 40g free: gear 30, stable 5, riding 25, savings empty
local _, toFree, changed = ns.RebalancePlan()
assert(changed and toFree == 0); check({ 0, 4, 10, 45, 1 }, "a plan moves nothing")
assert(ns.Rebalance() and ns.Free() == 40 * G); check({ 30, 5, 0, 25, 0 }, "top down")
assert(not ns.Rebalance(), "a second press does nothing")
-- targets full: the extra goes to the lowest account with no target
ride.target = 10 * G; ns.Rebalance(); check({ 30, 5, 0, 10, 15 }, "extra to the bottom savings")
assert(ns.Free() == 40 * G)
-- no account without a target: the extra goes to Free
ns.RemoveAccount(low.id); ns.RemoveAccount(save.id); ride.target = 4 * G
local free = ns.Free(); ns.Rebalance(); check({ 30, 5, 4 }, "all full"); assert(ns.Free() == free + 6 * G)
-- overdrawn with covering off: settled from the pool, never holds gold you lack
ns.acct.settings.overdraft = "hold"; MONEY = 32 * G; ns.Rebalance(); check({ 30, 2, 0 }, "overdrawn"); assert(ns.Free() == 0)
-- a training reserve with no trainer visit keeps what it has
MONEY = 100 * G
local tr = ns.AddAccount(ns.PRESETS[4]); tr.balance = 3 * G
ns.Rebalance(); check({ 30, 5, 0, 0 }, "reserve is last, pool runs out first")
ns.MoveAccount(tr.id, -1); ns.MoveAccount(tr.id, -1); ns.MoveAccount(tr.id, -1); tr.balance = 3 * G
ns.Rebalance(); check({ 3, 30, 5, 0 }, "unknown reserve keeps its balance")
-- the page: twelve accounts, shrink back to one, preview open while gold moves
for i = 1, 8 do add("Extra " .. i, i * G, i % 3 * G) end
ns.ToggleMain(); if not JPMFMainFrame:IsShown() then ns.ToggleMain() end; ns.ShowPage("Accounts")
local page = ns.UI.pages.Accounts
page.rebalance:GetScript("OnClick")(page.rebalance); assert(page.preview:IsShown(), "preview opens")
ns.Fire("JPMF_GOALS_CHANGED"); ns.Rebalance(); assert(not page.preview:IsShown(), "preview closes when nothing is left to move")
while #ns.char.goals > 1 do ns.RemoveAccount(ns.char.goals[1].id) end
for _, v in ipairs({ 0.8, 1, 1.4 }) do ns.acct.settings.scale = v; ns.UI.ApplyScale(true); ns.ShowPage("Settings") end
