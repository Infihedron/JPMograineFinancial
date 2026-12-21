--[[ JP Mograine Financial - Copyright (C) 2026 Infihedron. Licensed under the GNU GPL v3 or later; see LICENSE.
     Planner: accounts and auto-deposits, trainer scans, the forecast, the weekly
     statement, and Morgrim Stanley's words. ]]

local _, ns = ...
local floor, min, max = math.floor, math.min, math.max
local G = 10000

---------------------------------------------------------------------------
-- Account presets
---------------------------------------------------------------------------
-- Preset amounts are WoW: Forever prices as reported at launch (November 2026);
-- the player can change any target. Riding assumes the reputation discount most
-- players have by 40; visiting a riding trainer replaces it with the real price.
ns.PRESETS = {
  { kind = "riding40",   name = "Riding at 40",        target = 90 * G,   level = 40, spend = true,
    note = "90g with the reputation discount most players have by 40 (100g without), and your first mount comes with it. Visit your riding trainer and the target updates to your real price." },
  { kind = "dualspec",   name = "Dual spec at 40",     target = 50 * G,   level = 40, spend = true,
    note = "50g from your class trainer at 40. It is never counted as class training, so save for it here; the purchase is paid from this account." },
  { kind = "riding60",   name = "Riding at 60",        target = 900 * G,  level = 60, spend = true,
    note = "900g for fast riding with the reputation discount (1,000g without). An epic mount is reported at about 200g more; raise the target if you want one." },
  { kind = "training",   name = "Training reserve",    auto = true,
    note = "Fills itself from your class trainer's prices for your next training session: what you can learn now, or the next level with new skills once that is bought." },
  { kind = "stable",     name = "Stable slot",         target = 5 * G,
    note = "The extra hunter stable slot: 5g in WoW: Forever, with no reputation discount." },
  { kind = "profession", name = "Profession training", target = nil,
    note = "Expert or Artisan training. Enter the trainer's price." },
  { kind = "bag",        name = "Bag upgrade",         target = nil,
    note = "Enter the price of the bags you want." },
  { kind = "raid",       name = "Raid week",           target = nil,
    note = "Consumables and repairs for one raid week." },
  { kind = "purchase",   name = "Special purchase",    target = nil,
    note = "Anything you are saving for." },
}

---------------------------------------------------------------------------
-- Accounts. Your gold is one pile; accounts are named shares of it, each with
-- a balance, an optional target and an optional auto-deposit rule (a percent
-- of everything you earn). Free = gold on hand minus every balance.
-- Saved in ns.char.goals, so 1.0 goals carry over as accounts.
---------------------------------------------------------------------------
local NOT_INCOME = { Unreconciled = true, Transfers = true }

local function Find(id)
  for _, g in ipairs(ns.char.goals) do if g.id == id then return g end end
end
ns.FindAccount = Find

local function Note(g, amount, why)
  local log = ns.char.acctLog
  log[#log + 1] = { t = time(), id = g.id, name = g.name, a = amount, why = why }
  while #log > 200 do table.remove(log, 1) end
  ns.Log("account %s %s (%s)", g.name, ns.Money(amount), why)
end

function ns.AddGoal(spec, name, target, itemID)
  local c = ns.char
  local g = {
    id = c.nextGoalId, kind = spec and spec.kind or "custom",
    name = name or (spec and spec.name) or "Account",
    target = target or (spec and spec.target) or 0,
    level = spec and spec.level, spend = spec and spec.spend, itemID = itemID,
    balance = 0,
  }
  c.nextGoalId = c.nextGoalId + 1
  table.insert(c.goals, g)
  ns.Fire("JPMF_GOALS_CHANGED")
  return g
end
ns.AddAccount = ns.AddGoal

-- Closing an account returns its balance to Free.
function ns.RemoveGoal(id)
  for i, g in ipairs(ns.char.goals) do
    if g.id == id then table.remove(ns.char.goals, i); break end
  end
  ns.Fire("JPMF_GOALS_CHANGED")
end
ns.RemoveAccount = ns.RemoveGoal

function ns.MoveGoal(id, dir)
  local list = ns.char.goals
  for i, g in ipairs(list) do
    if g.id == id then
      local j = i + dir
      if j >= 1 and j <= #list then list[i], list[j] = list[j], list[i] end
      break
    end
  end
  ns.Fire("JPMF_GOALS_CHANGED")
end
ns.MoveAccount = ns.MoveGoal

-- Planned class training (and optionally profession training) by level.
function ns.Debits()
  local c, s = ns.char, ns.acct.settings
  local out = {}
  for lvl, cost in pairs(c.debits.class or {}) do out[lvl] = (out[lvl] or 0) + cost end
  if s.includeProfTraining then
    for lvl, cost in pairs(c.debits.prof or {}) do out[lvl] = (out[lvl] or 0) + cost end
    for _, pr in pairs(c.debits.profs or {}) do
      for lvl, cost in pairs(pr.costs or {}) do out[lvl] = (out[lvl] or 0) + cost end
    end
  end
  if s.includePetTraining ~= false then
    for lvl, cost in pairs(c.debits.pet or {}) do out[lvl] = (out[lvl] or 0) + cost end
  end
  return out
end

-- Your next visit to the trainer: anything you could learn now (including skills
-- from earlier levels still unlearned), or, when that is all bought, the next level
-- that has something to learn. Returns cost and that level (nil when nothing is known).
function ns.NextTraining()
  local cur, deb = UnitLevel("player"), ns.Debits()
  local now, nextLvl = 0, nil
  for lvl, cost in pairs(deb) do
    if cost > 0 then
      if lvl <= cur then now = now + cost
      elseif not nextLvl or lvl < nextLvl then nextLvl = lvl end
    end
  end
  if now > 0 then return now, cur end
  if nextLvl then return deb[nextLvl], nextLvl end
  return 0, nil
end

function ns.GoalTarget(g)
  if g.kind == "training" then
    local total = ns.NextTraining()
    return total
  end
  return g.target or 0
end

-- Balances by account id, total held in accounts, and Free (negative = overdrawn).
function ns.Balances()
  local saved, held = {}, 0
  for _, g in ipairs(ns.char.goals) do
    local b = g.balance or 0
    saved[g.id] = b
    held = held + b
  end
  return saved, held, GetMoney() - held
end
ns.Allocate = ns.Balances   -- 1.0 name

function ns.Free()
  local _, _, free = ns.Balances()
  return free
end

-- How much more an account can take before it reaches its target.
function ns.AccountRoom(g)
  local t = ns.GoalTarget(g)
  if not t or t <= 0 then return math.huge end
  return max(0, t - (g.balance or 0))
end

-- Move gold from Free into an account (never more than Free holds).
function ns.Deposit(id, amount, why)
  local g = Find(id)
  if not g or not amount or amount <= 0 then return 0 end
  amount = min(floor(amount), max(0, ns.Free()))
  if amount <= 0 then return 0 end
  g.balance = (g.balance or 0) + amount
  Note(g, amount, why or "deposit")
  ns.Fire("JPMF_GOALS_CHANGED")
  return amount
end

-- Move gold from an account back to Free.
function ns.Withdraw(id, amount, why)
  local g = Find(id)
  if not g or not amount or amount <= 0 then return 0 end
  amount = min(floor(amount), g.balance or 0)
  if amount <= 0 then return 0 end
  g.balance = g.balance - amount
  Note(g, -amount, why or "withdrawal")
  ns.Fire("JPMF_GOALS_CHANGED")
  return amount
end

function ns.RuleTotal(exceptId)
  local t = 0
  for _, g in ipairs(ns.char.goals) do
    if g.id ~= exceptId and g.rule then t = t + g.rule end
  end
  return t
end

-- Set an auto-deposit rule: pct of every gold gain. All rules together stay at or under 100.
function ns.SetRule(id, pct)
  local g = Find(id)
  if not g then return nil end
  pct = tonumber(pct)
  if not pct or pct <= 0 then
    g.rule = nil
  else
    pct = min(floor(pct + 0.5), 100 - ns.RuleTotal(id))
    g.rule = pct > 0 and pct or nil
  end
  ns.Fire("JPMF_GOALS_CHANGED")
  return g.rule
end

-- Every gold change: run auto-deposit rules on income, pay training from the
-- training account, and cover an overdraft if the player chose that.
ns.On("JPMF_LEDGER_CHANGED", function(_, amount, cat)
  if not ns.char or not amount or amount == 0 then return end
  local changed = false
  if amount > 0 and not NOT_INCOME[cat] then
    for _, g in ipairs(ns.char.goals) do
      if g.rule then
        local want = min(floor(amount * g.rule / 100), ns.AccountRoom(g), max(0, ns.Free()))
        if want > 0 then
          g.balance = (g.balance or 0) + want
          Note(g, want, ("auto %d%% of %s"):format(g.rule, (cat or "income"):lower()))
          changed = true
        end
      end
    end
  elseif amount < 0 and cat == "Talents" then
    -- dual specialization is paid from the Dual spec account; a cheap respec is not
    for _, g in ipairs(ns.char.goals) do
      if g.kind == "dualspec" and (g.balance or 0) > 0 and -amount >= 400000 then
        local pay = min(-amount, g.balance)
        g.balance = g.balance - pay
        Note(g, -pay, "paid for dual specialization")
        changed = true
        break
      end
    end
  elseif amount < 0 and cat == "Riding" then
    for _, g in ipairs(ns.char.goals) do
      if (g.kind == "riding40" or g.kind == "riding60") and (g.balance or 0) > 0 then
        local pay = min(-amount, g.balance)
        g.balance = g.balance - pay
        Note(g, -pay, "paid for riding")
        changed = true
        break
      end
    end
  elseif amount < 0 and (cat == "Class training" or cat == "Pet training"
      or (cat == "Profession training" and ns.acct.settings.includeProfTraining)) then
    -- the reserve pays for the training it saves for; weapon skills are paid from Free
    for _, g in ipairs(ns.char.goals) do
      if g.kind == "training" and (g.balance or 0) > 0 then
        local pay = min(-amount, g.balance)
        g.balance = g.balance - pay
        Note(g, -pay, "paid " .. cat:lower())
        changed = true
        break
      end
    end
  end
  if ns.acct.settings.overdraft == "pull" and ns.CoverOverdraft(true) > 0 then changed = true end
  if changed then ns.Fire("JPMF_GOALS_CHANGED") end
end)

-- Accounts can only hold gold you actually have. When spending leaves Free below
-- zero, take the difference back out of the accounts, lowest priority first, and
-- note it in each account's history. Returns how much was moved.
function ns.CoverOverdraft(quiet)
  if not ns.char then return 0 end
  local free, moved = ns.Free(), 0
  local list = ns.char.goals
  for i = #list, 1, -1 do
    if free >= 0 then break end
    local g = list[i]
    local take = min(g.balance or 0, -free)
    if take > 0 then
      g.balance = g.balance - take
      free, moved = free + take, moved + take
      Note(g, -take, "covered an overdraft")
    end
  end
  if moved > 0 and not quiet then
    ns.Say(("Covered an overdraft of %s from your accounts, lowest priority first."):format(ns.Money(moved)))
    ns.Fire("JPMF_GOALS_CHANGED")
  end
  return moved
end

-- Rebalance: pool the gold held in accounts and refill them in order, each to its
-- target before the next gets anything. What is left once every target is full goes
-- to the lowest account with no target, or back to Free if there is none.
-- Free is otherwise untouched (an overdraft is settled first, from the pool).
-- Returns a list of { account, from, to }, the amount returned to Free, and whether
-- anything would change. Nothing moves until ns.Rebalance().
function ns.RebalancePlan()
  local list, _, held, free = {}, ns.Balances()
  local pool, sink = max(0, held + min(0, free)), nil
  for i, g in ipairs(ns.char.goals) do
    local have, want = g.balance or 0, ns.GoalTarget(g)
    if g.kind == "training" then
      -- before the first trainer visit its target is unknown: leave what it holds
      if want <= 0 and not ns.char.debits.scannedAt then want = have end
    elseif want <= 0 then
      want, sink = 0, i
    end
    local to = min(want, pool)
    pool = pool - to
    list[i] = { g = g, from = have, to = to }
  end
  if sink then list[sink].to, pool = list[sink].to + pool, 0 end
  local changed = false
  for _, e in ipairs(list) do if e.from ~= e.to then changed = true end end
  return list, pool, changed
end

function ns.Rebalance()
  local list, toFree, changed = ns.RebalancePlan()
  if not changed then return false end
  for _, e in ipairs(list) do
    if e.from ~= e.to then
      e.g.balance = e.to
      Note(e.g, e.to - e.from, "rebalanced")
    end
  end
  ns.Say("Accounts rebalanced, top of the list first." .. (toFree > 0 and (" %s went back to Free."):format(ns.Money(toFree)) or ""))
  ns.Fire("JPMF_GOALS_CHANGED")
  return true
end

-- Gold can change while you are logged out (mail, another addon, a server fix):
-- tidy up at login too.
ns.On("PLAYER_LOGIN", function()
  local run = function()
    if ns.char and ns.acct.settings.overdraft == "pull" and ns.CoverOverdraft(true) > 0 then ns.Fire("JPMF_GOALS_CHANGED") end
  end
  if C_Timer then C_Timer.After(5, function() ns.Safe(run) end) else ns.Safe(run) end
end)

-- 1.0 goals had no balances: give each the share the old top-down fill gave it,
-- so nothing suddenly lands in Free. Runs after the ledger's login reconciliation.
ns.On("PLAYER_LOGIN", function()
  local avail = GetMoney()
  for _, g in ipairs(ns.char.goals) do avail = avail - (g.balance or 0) end
  for _, g in ipairs(ns.char.goals) do
    if g.balance == nil then
      local b = max(0, min(ns.GoalTarget(g), avail))
      g.balance = b
      avail = avail - b
    end
  end
end)

-- Gross income per hour played (two weeks), for auto-deposit arrival estimates.
function ns.IncomePerHour()
  local byCat, _, _, played = ns.Sum(14)
  if played < 1800 then return nil end
  local inc = 0
  for cat, e in pairs(byCat) do if not NOT_INCOME[cat] then inc = inc + e[1] end end
  return inc / (played / 3600)
end

-- Auto-deposits over the last `days` days: total and per account name.
function ns.AutoDeposits(days)
  local since, total, by = time() - (days or 7) * 86400, 0, {}
  for _, e in ipairs(ns.char.acctLog or {}) do
    if e.t >= since and e.a > 0 and e.why:find("^auto") then
      total = total + e.a
      by[e.name] = (by[e.name] or 0) + e.a
    end
  end
  return total, by
end

---------------------------------------------------------------------------
-- Trainer scan: record what upcoming levels will cost
---------------------------------------------------------------------------
-- Names of every spell in the player's spellbook (modern and classic APIs).
local function KnownSpells()
  local known = {}
  local function Walk(get)
    for i = 1, 1000 do
      local ok, name = pcall(get, i)
      if not ok or not name then break end
      known[name] = true
    end
  end
  if C_SpellBook and C_SpellBook.GetSpellBookItemName and Enum and Enum.SpellBookSpellBank then
    Walk(function(i) return C_SpellBook.GetSpellBookItemName(i, Enum.SpellBookSpellBank.Player) end)
  end
  if not next(known) and GetSpellBookItemName then
    Walk(function(i) return GetSpellBookItemName(i, BOOKTYPE_SPELL or "spell") end)
  end
  if not next(known) and GetSpellName then
    Walk(function(i) return GetSpellName(i, BOOKTYPE_SPELL or "spell") end)
  end
  return known
end

-- What kind of trainer is open: "profession", "pet" or "class".
-- The game reports pet trainers like class trainers, so look at the NPC's title
-- ("<Pet Trainer>") and at what is for sale.
-- Weapon masters sell weapon skills with no rank and no level requirement. They are
-- one-off purchases, never your class training plan.
local WEAPON_SKILLS = {}
for _, w in ipairs({ "Bows", "Crossbows", "Daggers", "Fist Weapons", "Guns", "One-Handed Axes", "One-Handed Maces",
  "One-Handed Swords", "Two-Handed Axes", "Two-Handed Maces", "Two-Handed Swords", "Polearms", "Staves", "Thrown", "Wands" }) do
  WEAPON_SKILLS[w] = true
end
ns.WEAPON_SKILLS = WEAPON_SKILLS

function ns.IsWeaponList()
  local weapon, all = 0, 0
  for i = 1, (GetNumTrainerServices and GetNumTrainerServices() or 0) do
    local name = GetTrainerServiceInfo(i)
    if type(name) == "string" and name ~= "" then
      all = all + 1
      if WEAPON_SKILLS[name] then weapon = weapon + 1 end
    end
  end
  return weapon > 0 and weapon == all
end

local PET_SKILLS = { ["Great Stamina"] = true, ["Natural Armor"] = true, ["Growl"] = true,
  ["Arcane Resistance"] = true, ["Fire Resistance"] = true, ["Frost Resistance"] = true,
  ["Nature Resistance"] = true, ["Shadow Resistance"] = true }
-- The trainer's title under its name ("Hunter Trainer", "Weapon Master",
-- "Leatherworking Trainer"), when the game will show it to us.
function ns.TrainerTitle()
  if not (C_TooltipInfo and C_TooltipInfo.GetUnit) then return nil end
  local ok, data = pcall(C_TooltipInfo.GetUnit, "npc")
  for i, line in ipairs(ok and data and data.lines or {}) do
    local t = line.leftText
    if i > 1 and type(t) == "string" and (t:find("Trainer") or t:find("Master") or t:find("Instructor")) then return t end
  end
end

-- What kind of trainer is open, and for professions which one.
-- Only a trainer that is plainly your class's own can change your class plan;
-- anything unrecognized is recorded but plans nothing.
function ns.TrainerKind()
  -- Beast Training (your pet's skills, paid in training points) opens in the same
  -- window as a trainer but has no NPC behind it. It costs no gold: never plan it.
  if UnitExists and not UnitExists("npc") then return "beast" end
  local n = GetNumTrainerServices and GetNumTrainerServices() or 0
  local names = {}
  for i = 1, n do
    local name = GetTrainerServiceInfo(i)
    if type(name) == "string" and name ~= "" then names[#names + 1] = { i = i, name = name } end
  end
  local title = ns.TrainerTitle()
  if IsTradeskillTrainer and IsTradeskillTrainer() then
    local prof
    if GetTrainerServiceSkillLine then
      for _, e in ipairs(names) do
        local line = GetTrainerServiceSkillLine(e.i)
        if type(line) == "string" and line ~= "" then prof = line; break end
      end
    end
    prof = prof or (title and title:gsub("%s*Trainer$", ""):gsub("^Master%s+", ""):gsub("^Expert%s+", "")) or "Profession"
    return "profession", prof
  end
  -- a riding trainer lists only riding skills; those are your mount, not class training
  local riding, pet = 0, 0
  for _, e in ipairs(names) do
    if e.name:find("Riding$") then riding = riding + 1 end
    if PET_SKILLS[e.name] then pet = pet + 1 end
  end
  if riding > 0 and riding == #names then return "riding" end
  if ns.IsWeaponList() or (title and title:find("Weapon Master")) then return "weapon" end
  if (title and title:find("Pet Trainer")) or (#names > 0 and pet * 2 >= #names) then return "pet" end
  -- class trainer: its title names your class, or (no title) it sells ranked skills
  -- or skills you already know
  local className = UnitClass and UnitClass("player")
  if title then
    if className and title:find(className, 1, true) then return "class" end
    return "other", title
  end
  local known = KnownSpells()
  for _, e in ipairs(names) do
    if known[e.name] then return "class" end
    local v = { GetTrainerServiceInfo(e.i) }
    for k = 2, #v do
      if type(v[k]) == "string" and v[k]:match("%d+%s*$") and v[k]:find("Rank") then return "class" end
    end
  end
  return "other"
end

local scanning, lastScan = false, 0
local function ScanTrainer()
  if scanning or not GetNumTrainerServices or not GetTrainerServiceLevelReq then return end
  if UnitExists and not UnitExists("npc") then
    -- Beast Training: training points, not gold. Note it and leave every plan alone.
    ns.acct.trainerDumps.beast = { t = time(), n = GetNumTrainerServices() or 0 }
    return
  end
  scanning = true
  local restore = nil   -- the value that puts the filter back, if we changed it
  if GetTrainerServiceTypeFilter and SetTrainerServiceTypeFilter then
    local f = GetTrainerServiceTypeFilter("unavailable")
    if not f or f == 0 then
      -- show future skills, restored below; Forever reports this filter as true/false
      local on, off = 1, 0
      if type(f) == "boolean" then on, off = true, false end
      SetTrainerServiceTypeFilter("unavailable", on)
      restore = off
    end
  end
  local kind, which = ns.TrainerKind()
  local isProf = kind == "profession"
  local cur = UnitLevel("player")
  local n = GetNumTrainerServices() or 0
  local known = KnownSpells()
  local nKnown = 0
  for _ in pairs(known) do nKnown = nKnown + 1 end
  local CATS = { available = true, unavailable = true, used = true, header = true }
  local hasReqAPI = GetTrainerServiceNumAbilityReq and GetTrainerServiceAbilityReq and true or false
  local dumps = ns.acct.trainerDumps or {}
  ns.acct.trainerDumps, ns.acct.trainerDump = dumps, nil
  -- a record of exactly what this trainer reported, shown in /jpm report
  local dump = { t = time(), n = n, npc = UnitName and UnitName("npc") or "?",
                 filter = tostring(GetTrainerServiceTypeFilter and GetTrainerServiceTypeFilter("unavailable")),
                 spellbook = nKnown, reqAPI = hasReqAPI, cats = {}, sample = {}, raw = {}, skipped = {} }

  if n == 0 then
    -- nothing listed (a pet trainer, or the list has not loaded): change nothing
    if restore ~= nil then SetTrainerServiceTypeFilter("unavailable", restore) end
    scanning = false
    lastScan = GetTime()
    dump.kind = kind
    dumps.empty = dump
    return
  end

  -- pass 1: read every service. Status and rank are found by value, not position,
  -- because WoW: Forever puts an icon where Classic puts the status.
  local list, lowestRank = {}, {}
  for i = 1, n do
    local v = { GetTrainerServiceInfo(i) }
    local name, category, rank = v[1], nil, nil
    for k = 2, #v do
      if CATS[v[k]] then category = category or v[k] end
      if type(v[k]) == "string" and not rank then rank = tonumber(v[k]:match("(%d+)%s*$") or "") end
    end
    if #dump.raw < 3 then
      local parts = {}
      for k = 1, 6 do parts[k] = tostring(v[k]) end
      dump.raw[#dump.raw + 1] = table.concat(parts, " ; ")
    end
    local costs = { GetTrainerServiceCost(i) }
    local e = { name = name, cat = category, rank = rank, cost = tonumber(costs[1]) or 0,
                lvl = tonumber(GetTrainerServiceLevelReq(i)) }
    if #dump.raw < 6 then
      local parts = {}
      for k = 1, math.max(#costs, 1) do parts[k] = tostring(costs[k]) end
      dump.raw[#dump.raw + 1] = ("cost returns for %s: %s"):format(tostring(name), table.concat(parts, ", "))
    end
    -- does the game say you are missing the previous rank of this same skill?
    if hasReqAPI and name then
      for r = 1, GetTrainerServiceNumAbilityReq(i) or 0 do
        local ability, met = GetTrainerServiceAbilityReq(i, r)
        if ability and not met and ability:gsub("%s*%(.-%)%s*$", "") == name then e.missingPrev = true end
      end
    end
    local cat = tostring(category)
    dump.cats[cat] = (dump.cats[cat] or 0) + 1
    if name and category ~= "header" and rank and (not lowestRank[name] or rank < lowestRank[name].rank) then
      lowestRank[name] = e
    end
    list[#list + 1] = e
  end

  -- pass 2: a talent's first rank is never sold by a trainer. A skill counts as
  -- talent-locked only when every available sign agrees: its lowest rank here is
  -- above 1, it is not in your spellbook, and the game says you lack the rank before.
  local skip, why = {}, {}
  if (nKnown > 0 or hasReqAPI) and kind ~= "pet" then
    for name, e in pairs(lowestRank) do
      local talent = e.rank > 1
      if nKnown > 0 and known[name] then talent = false end
      if hasReqAPI and not e.missingPrev then talent = false end
      if talent then skip[name] = true; why[name] = "talent" end
    end
  end
  for name in pairs(ns.char.trainerIgnore or {}) do skip[name] = true; why[name] = why[name] or "you" end
  -- never class training: riding (your mount accounts plan it) and dual specialization
  -- (an optional 50g purchase; open the Dual spec account if you want to save for it)
  for _, e in ipairs(list) do
    if type(e.name) == "string" and (e.name:find("Riding$") or (e.name:find("Dual") and e.name:find("Spec"))) then
      skip[e.name] = true; why[e.name] = why[e.name] or "optional"
    end
  end
  for name, w in pairs(why) do
    if w == "talent" then dump.skipped[#dump.skipped + 1] = name end
  end
  table.sort(dump.skipped)

  local byLevel, count = {}, 0
  for _, e in ipairs(list) do
    if e.cat ~= "header" and #dump.sample < 10 then
      dump.sample[#dump.sample + 1] = ("%s ; rank %s ; %s ; %s ; level %s ; %s"):format(tostring(e.name), tostring(e.rank),
        tostring(e.cat), tostring(e.cost), tostring(e.lvl), skip[e.name] and "skipped" or e.cat == "used" and "learned" or "counted")
    end
    -- count anything not learned, not a header, and not skipped
    if e.cat ~= "header" and e.cat ~= "used" and e.cost > 0 and not skip[e.name] then
      local lvl = max(e.lvl or cur, cur)
      byLevel[lvl] = (byLevel[lvl] or 0) + e.cost
      count = count + 1
    end
  end
  dump.counted = count
  if restore ~= nil then SetTrainerServiceTypeFilter("unavailable", restore) end
  scanning = false
  lastScan = GetTime()
  dump.which = which
  dumps[kind] = dump
  -- class, pet and profession scans are kept apart; "scannedAt" is the class trainer's.
  -- (Pet skill level requirements are your pet's level, close enough to yours to plan by.)
  local d = ns.char.debits
  if kind == "riding" then
    -- the trainer's real price (after any reputation discount) becomes your riding accounts' target
    local costs = {}
    for _, e in ipairs(list) do
      if type(e.name) == "string" and e.cost > 0 then costs[e.name] = e.cost end
    end
    d.riding, d.ridingAt = costs, time()
    for _, g in ipairs(ns.char.goals) do
      local price = (g.kind == "riding40" and costs["Apprentice Riding"]) or (g.kind == "riding60" and costs["Journeyman Riding"])
      local presets = g.kind == "riding40" and { [900000] = true, [1000000] = true } or { [9000000] = true, [10000000] = true }
      if price and (g.priceFromTrainer or presets[g.target]) then
        if g.target ~= price then ns.Say(("%s: your riding trainer charges %s, so I set that as the target."):format(g.name, ns.Money(price))) end
        g.target, g.priceFromTrainer = price, true
      end
    end
  elseif kind == "profession" then
    -- each profession keeps its own plan, so skinning never replaces leatherworking
    d.profs = d.profs or {}
    d.profs[which] = { costs = byLevel, at = time() }
    d.prof, d.profAt = nil, time()
  elseif kind == "pet" then
    d.pet, d.petAt, d.petSuspect = byLevel, time(), nil
  elseif kind == "weapon" then
    -- weapon skills are optional one-off purchases: recorded, never planned
    local skills = {}
    for _, e in ipairs(list) do
      if type(e.name) == "string" and e.cat ~= "used" and e.cost > 0 then skills[e.name] = e.cost end
    end
    d.weapon, d.weaponAt = skills, time()
  elseif kind == "other" then
    -- not a trainer we know how to plan for: recorded in the report only
  else
    -- If this list shows nothing above your level (the game hid future skills),
    -- keep the future levels from the last scan instead of erasing them.
    local future = false
    for lvl in pairs(byLevel) do if lvl > cur then future = true end end
    if not future then
      for lvl, cost in pairs(d.class or {}) do
        if lvl > cur then byLevel[lvl] = cost end
      end
    end
    d.class, d.scannedAt, d.scannedLevel = byLevel, time(), cur
  end
  ns.Log("trainer scan (%s): %d services, %d future costs", kind, n, count)
  ns.Fire("JPMF_GOALS_CHANGED")
end
function ns.PetPricesSuspect(costs)
  local any, top = false, 0
  for _, c in pairs(costs or {}) do
    if c > 0 then any = true; top = math.max(top, c) end
  end
  return any and top < 100
end

-- 1.2.3 and earlier read Beast Training's training point costs as pet trainer
-- prices. Clear any pet plan that came from it.
ns.On("PLAYER_LOGIN", function()
  local d, dumps = ns.char and ns.char.debits, ns.acct.trainerDumps
  local fromBeast = dumps and dumps.pet and dumps.pet.npc == "?"
  if d and (fromBeast or ns.PetPricesSuspect(d.pet)) then
    d.pet, d.petAt, d.petSuspect = {}, nil, nil
    if fromBeast then dumps.beast, dumps.pet = dumps.pet, nil end
  end
end)

-- 1.2.1 and earlier filed a weapon master's list as class training, replacing the
-- real plan. If this character's class plan came from one, move it aside so the
-- next class trainer visit plans properly.
ns.On("PLAYER_LOGIN", function()
  local dumps, d = ns.acct.trainerDumps, ns.char and ns.char.debits
  local td = dumps and dumps.class
  if not (td and d and td.sample and #td.sample > 0) then return end
  for _, line in ipairs(td.sample) do
    if not ns.WEAPON_SKILLS[line:match("^(.-) ;") or ""] then return end
  end
  dumps.weapon, dumps.class = td, nil
  if d.scannedAt and math.abs(d.scannedAt - td.t) < 120 then
    d.class, d.scannedAt, d.scannedLevel = {}, nil, nil
    ns.Say("Your training plan was overwritten by a weapon master's list. Visit your class trainer once and it is planned again.")
  end
end)

-- scan right away, again a moment later, and whenever the list changes
-- (the first look at a trainer often comes back empty while it loads)
local updates = 0
ns.On("TRAINER_SHOW", function()
  updates = 0
  if C_Timer then
    C_Timer.After(0.3, function() ns.Safe(ScanTrainer) end)
    C_Timer.After(1.5, function() ns.Safe(ScanTrainer) end)
  else
    ScanTrainer()
  end
end)
ns.On("TRAINER_UPDATE", function()
  -- our own filter changes also fire this, so ignore it during and just after a scan
  if scanning or GetTime() - lastScan < 1 or updates >= 5 or not C_Timer then return end
  updates = updates + 1
  C_Timer.After(0.3, function() ns.Safe(ScanTrainer) end)
end)

---------------------------------------------------------------------------
-- Forecast
---------------------------------------------------------------------------
-- Purchases accounts make at a level still ahead of you (like the mount at 40).
local function PlannedPurchases(cur)
  local at = {}
  for _, g in ipairs(ns.char.goals) do
    if g.spend and g.level and g.level > cur then
      at[g.level] = (at[g.level] or 0) + ns.GoalTarget(g)
    end
  end
  return at
end

-- How far into the current level you are, 0 to 0.95.
function ns.LevelProgress()
  if UnitXP and UnitXPMax then
    local ok, xp, mx = pcall(function() return UnitXP("player"), UnitXPMax("player") end)
    if ok and type(xp) == "number" and type(mx) == "number" and mx > 0 then return min(0.95, xp / mx) end
  end
  return 0
end

-- Points by level: peak (before that level's costs) and after (once paid).
-- x is the position on the chart: the level here, hours played in ForecastHours.
function ns.Forecast(levels)
  local cur = UnitLevel("player")
  local maxL = min(cur + (levels or 10), ns.MAX_LEVEL)
  local gph = ns.GoldPerHour() or 0
  local hpl = ns.HoursPerLevel()
  local perLevel = gph * hpl
  -- by level (the default): your own per-level curve, rising as you level.
  -- An hourly override, or the "by hour" setting, uses gold per hour instead.
  local s = ns.acct.settings
  local fNet, _, info
  if s.pace ~= "hour" and not s.rateOverride then fNet, _, info = ns.PerLevelPace() end
  local debits = ns.Debits()
  local spendAt = PlannedPurchases(cur)
  local gold = GetMoney()
  local due = debits[cur] or 0
  local pts = { { x = cur, level = cur, peak = gold, after = gold - due, debit = due } }
  gold = gold - due
  for lvl = cur + 1, maxL do
    gold = gold + (fNet and fNet(lvl - 1) or perLevel)
    local d = (debits[lvl] or 0) + (spendAt[lvl] or 0)
    pts[#pts + 1] = { x = lvl, level = lvl, peak = gold, after = gold - d, debit = d, spend = spendAt[lvl] }
    gold = gold - d
  end
  return pts, gph, hpl, fNet and info or nil
end

-- The same forecast by hours played from now, at your gold per hour. Costs planned
-- for a level land at the hour you should reach it; at the level cap there are none.
function ns.ForecastHours(span)
  span = span or 50
  local cur, gph, hpl = UnitLevel("player"), ns.GoldPerHour() or 0, ns.HoursPerLevel()
  local debits, spendAt = ns.Debits(), PlannedPurchases(cur)
  local gold, due = GetMoney(), debits[cur] or 0
  local pts = { { x = 0, level = cur, peak = gold, after = gold - due, debit = due } }
  gold = gold - due
  local t, last = (1 - ns.LevelProgress()) * hpl, 0
  for lvl = cur + 1, ns.MAX_LEVEL do
    if t > span then break end
    local d = (debits[lvl] or 0) + (spendAt[lvl] or 0)
    if d > 0 then
      gold = gold + gph * (t - last)
      pts[#pts + 1] = { x = t, level = lvl, peak = gold, after = gold - d, debit = d, spend = spendAt[lvl] }
      gold, last = gold - d, t
    end
    t = t + hpl
  end
  if last < span then
    gold = gold + gph * (span - last)
    pts[#pts + 1] = { x = span, peak = gold, after = gold, debit = 0 }
  end
  return pts, gph, hpl
end

-- Is the forecast shown by hours? Your choice while leveling, always at the cap.
function ns.HourView()
  return UnitLevel("player") >= ns.MAX_LEVEL or ns.acct.settings.fcView == "hours"
end

function ns.Hours(h)
  if h < 1 then return "under 1h" end
  return h < 10 and ("%.1fh"):format(h) or ("%dh"):format(floor(h + 0.5))
end

-- When does the forecast first hold `amount`? Returns a fractional level (or hours,
-- for an hourly forecast) or nil.
function ns.ArrivalLevel(amount, pts)
  pts = pts or ns.Forecast(15)
  if pts[1].peak >= amount then return pts[1].x end
  for i = 2, #pts do
    local a, b = pts[i - 1].after, pts[i].peak
    if b >= amount and b > a then
      return pts[i - 1].x + (pts[i].x - pts[i - 1].x) * (amount - a) / (b - a)
    end
  end
  return nil
end

-- Per-goal arrival: the cumulative target up to this goal, ignoring the
-- training reserve (the forecast already pays training at each level).
function ns.GoalArrival(goal, pts)
  -- an auto-deposit rule fills the account at its share of your income
  if goal.rule then
    local room, iph, cur = ns.AccountRoom(goal), ns.IncomePerHour(), UnitLevel("player")
    if room == 0 then return cur end
    local s = ns.acct.settings
    local _, fInc = nil, nil
    if s.pace ~= "hour" and not s.rateOverride then _, fInc = ns.PerLevelPace() end
    if fInc and room < math.huge then
      -- walk the levels ahead, depositing the rule's share of each level's income
      local filled = 0
      for L = cur, 60 do
        local add = fInc(L) * goal.rule / 100
        if add > 0 and filled + add >= room then return L + (room - filled) / add end
        filled = filled + add
      end
      return nil
    end
    if iph and iph > 0 and room < math.huge then
      local lvl = cur + room / (iph * goal.rule / 100) / ns.HoursPerLevel()
      return lvl <= 60 and lvl or nil
    end
  end
  -- otherwise: when will your gold cover the other accounts plus what this one still needs?
  -- The training reserve is left out: the forecast already spends it on training.
  local room = ns.AccountRoom(goal)
  if room == math.huge then return nil end
  if room == 0 then return UnitLevel("player") end
  local held = 0
  for _, g in ipairs(ns.char.goals) do
    if g.kind ~= "training" then held = held + (g.balance or 0) end
  end
  pts = pts or ns.Forecast(15)
  -- A purchase at a set level (like the mount at 40) is already a step in the
  -- forecast: it arrives when the gold peaks high enough before that step.
  if goal.spend and goal.level then return ns.ArrivalLevel(held + room, pts) end
  -- Anything else is safe to fill only once your gold stays above it through
  -- every planned cost still ahead in the forecast.
  local need = held + room
  for i = 1, #pts do
    local low = math.huge
    for j = i, #pts do low = min(low, pts[j].after) end
    if low >= need then return pts[i].level end
  end
  return nil
end

-- Hours of play until an account is full at your current pace, or nil.
local HOURS_AHEAD = 500
function ns.GoalHours(goal)
  local room = ns.AccountRoom(goal)
  if room == math.huge then return nil end
  if room == 0 then return 0 end
  if goal.rule then
    local iph = ns.IncomePerHour()
    if iph and iph > 0 then
      local h = room / (iph * goal.rule / 100)
      return h <= HOURS_AHEAD and h or nil
    end
  end
  if not ns.GoldPerHour() then return nil end
  local need = room
  for _, g in ipairs(ns.char.goals) do
    if g.kind ~= "training" then need = need + (g.balance or 0) end
  end
  local pts = ns.ForecastHours(HOURS_AHEAD)
  if goal.spend and goal.level and goal.level > UnitLevel("player") then return ns.ArrivalLevel(need, pts) end
  -- full once your gold stays above it through every planned cost still ahead
  for i = #pts, 1, -1 do
    if pts[i].after < need then
      local a, b = pts[i], pts[i + 1]
      if not b then return nil end
      return a.x + (b.x - a.x) * (need - a.after) / (b.peak - a.after)
    end
  end
  return 0
end

-- When an account fills, for the screen: "Lv 41.5", or "32h" in the hours view.
function ns.GoalEta(goal, pts)
  if ns.HourView() then
    local h = ns.GoalHours(goal)
    return h and ns.Hours(h) or nil, true
  end
  local lvl = ns.GoalArrival(goal, pts)
  return lvl and ("Lv %.1f"):format(lvl) or nil, false
end

-- Why an account has no arrival estimate, in a few words for the screen.
function ns.NoArrivalReason(goal)
  if ns.AccountRoom(goal) == math.huge then return "No target" end
  if ns.HourView() then
    local gph = ns.GoldPerHour()
    if not gph then return "Needs play data" end
    return gph <= 0 and "Not at this pace" or HOURS_AHEAD .. "+ hours away"
  end
  if not ns.HasPace() then return "Needs play data" end
  local gph = ns.GoldPerHour() or 0
  if gph <= 0 and not ns.PerLevelPace() then return "Not at this pace" end
  -- if planned training drains the forecast, that is the reason
  for _, p in ipairs(ns.Forecast(15)) do
    if p.after < 0 then return ("Short at Lv %d"):format(p.level) end
  end
  return "15+ levels away"
end

-- True when Free already holds enough to fill this account today.
function ns.CanFillNow(goal)
  local room = ns.AccountRoom(goal)
  return room > 0 and room < math.huge and ns.Free() >= room
end

---------------------------------------------------------------------------
-- Weekly statement and Morgrim Stanley's lines
---------------------------------------------------------------------------
function ns.Statement(days)
  days = days or 7
  local byCat, inc, out, played = ns.Sum(days)
  -- adjustments (gold that moved while the addon was off) are reported apart, not as income
  local adj = 0
  if byCat["Unreconciled"] then
    local e = byCat["Unreconciled"]
    adj = e[1] + e[2]
    inc, out = inc - e[1], out - e[2]
    byCat["Unreconciled"] = nil
  end
  -- gold moved between your own characters is neither earned nor spent
  local transfers = 0
  if byCat["Transfers"] then
    local e = byCat["Transfers"]
    transfers = e[1] + e[2]
    inc, out = inc - e[1], out - e[2]
    byCat["Transfers"] = nil
  end
  local cats = {}
  for cat, e in pairs(byCat) do cats[#cats + 1] = { cat = cat, p = e[1], n = e[2] } end
  table.sort(cats, function(a, b) return (a.p + a.n) > (b.p + b.n) end)
  local leaks = {}
  for _, e in ipairs(cats) do
    if e.n < 0 and not e.cat:find("training$") and e.cat ~= "Unreconciled" then leaks[#leaks + 1] = e end
  end
  table.sort(leaks, function(a, b) return a.n < b.n end)
  return { days = days, cats = cats, income = inc, spend = out, net = inc + out,
           played = played, leaks = leaks, adjustments = adj, transfers = transfers }
end

local TIPS = {
  ["Flights"] = "Set your hearthstone near where you quest and ride the short hops.",
  ["Repairs"] = "Fewer deaths, fewer repair bills. Easy for me to say, I know.",
  ["Vendor purchases"] = "Check whether any of those purchases could be looted or crafted instead.",
  ["Ammo"] = "Ammunition is a hunter's rent. Buy it in bulk, and buy the cheaper kind when the mobs allow it.",
  ["Food & drink"] = "Food is fuel, but looted and cooked food is cheaper fuel.",
  ["Crafting materials"] = "Materials are an investment only if what you make is worth more than what you paid.",
  ["Reagents"] = "Reagents are a cost of doing business. Buy what you will use this week, not this year.",
  ["Auction house"] = "The auction house rewards patience. Watch a price for a few days before buying.",
  ["Talents"] = "Every respec costs more than the last. Settle on a build before you pay to change it again.",
  ["Riding"] = "A mount is the best investment an adventurer makes. Every hour after pays you back in minutes.",
  ["Pet training"] = "A well-trained companion is a capital asset. Spend accordingly.",
  ["Profession training"] = "Professions pay back over time. A sound investment, within reason.",
  ["Stable"] = "A stable slot is a one-time cost. I will not hold it against you.",
  ["Trade"] = "Gold handed to friends is gold I cannot forecast. I trust they will repay you.",
}

function ns.MorgrimLines()
  local st = ns.Statement(7)
  local name = UnitName("player") or "friend"
  local lines = {}
  if st.income == 0 and st.spend == 0 then
    lines[1] = ("Welcome to JP Mograine Financial, %s. Our books are new. Play a while and I will have numbers for you."):format(name)
  else
    lines[1] = ("Good to see you, %s. This week you earned %s and spent %s, a net of %s."):format(
      name, ns.Money(st.income), ns.Money(-st.spend), ns.Money(st.net))
  end
  local leak = st.leaks[1]
  if leak then
    lines[#lines + 1] = ("Your largest expense was %s at %s. %s"):format(
      leak.cat:lower(), ns.Money(-leak.n), TIPS[leak.cat] or "Worth keeping an eye on.")
  end
  -- accounts: overdraft first, then what the auto-deposits did this week
  local _, held, free = ns.Balances()
  if free < 0 then
    lines[#lines + 1] = ("Your accounts hold %s, but you only have %s. You are overdrawn by %s. Withdraw from an account to set the books straight."):format(
      ns.Money(held), ns.Money(GetMoney()), ns.Money(-free))
  elseif held > 0 then
    lines[#lines + 1] = ("You have %s set aside in accounts and %s free to spend."):format(ns.Money(held), ns.Money(free))
  end
  local auto, by = ns.AutoDeposits(7)
  if auto > 0 then
    local parts = {}
    for name, a in pairs(by) do parts[#parts + 1] = ("%s to %s"):format(ns.Money(a), name) end
    table.sort(parts)
    lines[#lines + 1] = ("Your standing orders moved %s this week: %s. Paying yourself first. I approve."):format(
      ns.Money(auto), table.concat(parts, ", "))
  end
  local pts = ns.Forecast(15)
  local saved = ns.Allocate()
  local top = ns.char.goals[1]
  if top then
    local t = ns.GoalTarget(top)
    local s = saved[top.id] or 0
    if t > 0 and s >= t then
      lines[#lines + 1] = ("Your %s account is fully funded at %s. Well done."):format(top.name, ns.Money(t))
    elseif t > 0 then
      local eta, inHours = ns.GoalEta(top, pts)
      local when = ns.CanFillNow(top) and " You have enough free gold to fill it today, if you wish."
        or eta and inHours and (" At your pace it fills in about %s of play."):format(eta)
        or eta and (" At your pace it fills around level %s."):format((eta:gsub("Lv ", "")))
        or (ns.NoArrivalReason(top) == "Needs play data" and " I need more play time before I can date it."
          or inHours and " At your current pace it is a very long way off. A standing order would help."
          or " At your current pace it does not fill in the next fifteen levels. A standing order would help.")
      lines[#lines + 1] = ("Your %s account stands at %s of %s, %d percent.%s"):format(top.name, ns.Money(s), ns.Money(t),
        floor(s / t * 100), when)
    end
  else
    lines[#lines + 1] = "You have no accounts yet. Shall we open one? A mount fund for level 40 is the classic."
  end
  local debits, cur, nextL = ns.Debits(), UnitLevel("player"), nil
  for lvl in pairs(debits) do if lvl > cur and (not nextL or lvl < nextL) then nextL = lvl end end
  if nextL then
    lines[#lines + 1] = ("Training at level %d will cost about %s. I have planned for it."):format(nextL, ns.Money(debits[nextL]))
  elseif not ns.char.debits.scannedAt then
    lines[#lines + 1] = "Visit your class trainer once, so I can see what your next levels will cost."
  end
  -- the first level where the plan runs out of gold, explained in its parts
  local short
  for _, p in ipairs(pts) do if p.after < 0 then short = p; break end end
  if short then
    local what = {}
    for _, g in ipairs(ns.char.goals) do
      if g.spend and g.level == short.level then what[#what + 1] = g.name end
    end
    local train = short.debit - (short.spend or 0)
    if train > 0 then table.insert(what, 1, "training") end
    lines[#lines + 1] = ("A word of caution: at level %d you should have about %s, and %s there will cost %s. That leaves you about %s short. Earn a little more, spend a little less, or adjust an account."):format(
      short.level, ns.Money(math.max(0, short.peak)), #what > 0 and table.concat(what, " and ") or "your plans",
      ns.Money(short.debit), ns.Money(math.min(-short.after, short.debit)))
  end
  local gph = ns.GoldPerHour()
  local fNet, _, info = ns.PerLevelPace()
  if fNet and ns.acct.settings.pace ~= "hour" then
    local rows, last = ns.LevelRows(), nil
    for _, r in ipairs(rows) do if r.complete then last = r end end
    lines[#lines + 1] = ("Your level %d brought in %s after running costs. At this rate, level %d should bring about %s. Income rises as you climb; plan accordingly."):format(
      last.level, ns.Money(last.net), min(cur + 3, ns.MAX_LEVEL), ns.Money(fNet(min(cur + 3, ns.MAX_LEVEL))))
  elseif gph and gph > 0 then
    lines[#lines + 1] = ("You are clearing %s per hour played. Steady work."):format(ns.Money(gph))
  end
  -- best ground: the zone with the best net per hour, given at least half an hour there
  local best
  for _, z in ipairs(ns.ZoneReport and ns.ZoneReport(7) or {}) do
    if z.perHour and z.secs >= 1800 and (not best or z.perHour > best.perHour) then best = z end
  end
  if best and best.perHour > 0 then
    lines[#lines + 1] = ("Your most profitable ground this week was %s, at %s per hour."):format(best.zone, ns.Money(best.perHour))
  end
  return lines
end
