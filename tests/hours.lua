-- 1.3: the forecast by hours, while leveling and at the level cap
local G = 10000
LEVEL = 38
MONEY = 20 * G
XP, XPMAX = 50, 100
function UnitXP() return XP end
function UnitXPMax() return XPMAX end
local ns = {}
for _, f in ipairs({"Core","Ledger","Planner","Market","Assets","UI","Pages","Morgrim","Broker"}) do assert(loadfile(DIR .. f .. ".lua"))("JPMograineFinancial", ns) end
local function FIRE(ev, ...) ns.Fire(ev, ...) end
local function near(a, b, what) assert(a and math.abs(a - b) < 0.02 * math.max(1, math.abs(b)), what .. ": got " .. tostring(a) .. ", want " .. tostring(b)) end
FIRE("ADDON_LOADED", "JPMograineFinancial"); FIRE("PLAYER_LOGIN"); FIRE("PLAYER_ENTERING_WORLD", true)
local s = ns.acct.settings
assert(not ns.HourView(), "levels by default while leveling")
s.rateOverride, s.hplOverride, s.fcView = 5 * G, 2, "hours"
ns.char.debits.class = { [39] = 4 * G }
local ride = ns.AddAccount(ns.PRESETS[1])   -- 90g at 40
-- half way through 38 at 2h a level: 39 in 1h, 40 in 3h
local pts = ns.ForecastHours(10)
assert(#pts == 4, "now, 39, 40, end")
near(pts[2].x, 1, "39 in"); near(pts[2].peak, 25 * G, "gold at 39"); near(pts[2].after, 21 * G, "after training")
near(pts[3].x, 3, "40 in"); near(pts[3].peak, 31 * G, "gold at 40"); near(pts[3].after, -59 * G, "mount bought short")
near(pts[4].x, 10, "end"); near(pts[4].peak, -24 * G, "gold at the end")
ns.ToggleMain(); for _, p in ipairs(ns.UI.pageOrder) do ns.ShowPage(p.name) end

-- an account that costs nothing on the way: 50g more after the steps
ns.RemoveAccount(ride.id)
local bag = ns.AddAccount(nil, "Bags", 46 * G)
near(ns.GoalHours(bag), 6, "20 - 4 + 5h = 46 at 6h")
assert(ns.GoalEta(bag) == "6.0h")

-- at the cap: always hours, no level costs, epic mount fund in hours
LEVEL = 60; s.fcView = "levels"; ns.char.debits.class = {}
ns.RemoveAccount(bag.id)
assert(ns.HourView(), "the cap always shows hours")
assert(ns.PerLevelPace() == nil, "no gold per level at the cap")
local epic = ns.AddAccount(ns.PRESETS[3])   -- 900g
MONEY = 400 * G
near(ns.GoalHours(epic), 100, "500g more at 5g/h")
ns.Deposit(epic.id, 400 * G)
near(ns.GoalHours(epic), 100, "depositing changes nothing")
assert(ns.GoalEta(epic) == "100h")
MONEY = 900 * G; near(ns.GoalHours(epic), 0, "already covered")
MONEY = 400 * G
s.rateOverride = 1; assert(ns.GoalHours(epic) == nil and ns.NoArrivalReason(epic) == "500+ hours away")
s.rateOverride = 0; assert(ns.NoArrivalReason(epic) == "Not at this pace")
s.rateOverride = nil; assert(ns.GoalHours(epic) == nil and ns.NoArrivalReason(epic) == "Needs play data")
for _, p in ipairs(ns.UI.pageOrder) do ns.ShowPage(p.name) end
-- a 10% standing order from real income: 10g/h gross fills 5g in 5h
ns.char.gold = MONEY   -- the jumps above were test setup, not income
local function play(minutes) for i = 1, minutes * 2 do ADV(30); for _, t in ipairs(TICKERS) do t() end end end
for i = 1, 6 do play(10); ADV(1); FIRE("CHAT_MSG_MONEY"); MONEY = MONEY + 10 * G / 6; FIRE("PLAYER_MONEY") end
local sav = ns.AddAccount(nil, "Ten percent", 5 * G); ns.SetRule(sav.id, 10)
near(ns.IncomePerHour(), 10 * G, "income"); near(ns.GoalHours(sav), 5, "rule arrival in hours")
for _, h in ipairs({ 10, 25, 50, 100, 250 }) do s.fcHours = h; ns.ShowPage("Forecast"); ns.ShowPage("Dashboard") end
for _, l in ipairs(ns.MorgrimLines()) do print("M:", l) end
