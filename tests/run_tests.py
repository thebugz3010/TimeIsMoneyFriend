"""Offline smoke test: runs the add-on in Lua 5.1 with stubbed WoW APIs.

Simulates ten days of auction house scans, bags, mail invoices and the UI,
then checks that lists, ledger and stats come out sensible and that nothing
logged an ERROR. Also writes a SavedVariables-style file and runs the CSV
export script on it.

Run:  python -I tests/run_tests.py   (needs: pip install lupa)
"""
import os
import re
import subprocess
import sys
import tempfile

from lupa import lua51

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADDON = os.path.join(ROOT, "TimeIsMoneyFriend")

lua = lua51.LuaRuntime(unpack_returned_tuples=True)
lua.execute(open(os.path.join(ROOT, "tests", "wow_stubs.lua")).read())

toc = open(os.path.join(ADDON, "TimeIsMoneyFriend.toc")).read().splitlines()
files = [l.strip() for l in toc if l.strip() and not l.startswith("#")]
ns = lua.table()
for f in files:
    path = os.path.join(ADDON, *f.split("\\"))
    chunk = lua.eval("function(src, name) return assert(loadstring(src, name)) end")(open(path).read(), "@" + f)
    chunk("TimeIsMoneyFriend", ns)
print(f"Loaded {len(files)} files")

FAKE = lua.globals().FAKE
fire = FAKE.fire
run = lambda: FAKE.advance(2)

fire("ADDON_LOADED", "TimeIsMoneyFriend")
fire("PLAYER_LOGIN")
run()

info = {
    13510: ("Flask of the Titans", 0),
    14047: ("Runecloth", 400),
    2589: ("Linen Cloth", 13),
    4338: ("Mageweave Cloth", 250),
    3240: ("Coarse Weightstone", 2),
}
for item_id, (name, sell) in info.items():
    FAKE.itemInfo[item_id] = lua.table_from({"name": name, "sellPrice": sell})


def set_rows(rows):
    t = lua.table()
    for i, r in enumerate(rows, 1):
        t[i] = lua.table_from(r)
    FAKE.replicate = t


def scan_at(epoch, rows):
    FAKE.now = epoch
    set_rows(rows)
    fire("AUCTION_HOUSE_SHOW")
    run()
    ok = ns.Scanner.Start(ns.Scanner)
    assert ok, "scan did not start"
    FAKE.advance(25)  # the server takes ~25s to answer
    fire("REPLICATE_ITEM_LIST_UPDATE")
    FAKE.advance(5)
    assert ns.Scanner.state == "idle", ns.Scanner.state
    fire("AUCTION_HOUSE_CLOSED")
    run()


START = 1796947200  # 2026-12-11 00:00 UTC, a Friday
scans = 0
for day in range(10):
    for hour in (3, 4, 13, 20):
        t = START + day * 86400 + hour * 3600
        wday = (4 + day) % 7  # 0 = Friday offset doesn't matter, just a cycle
        flask = 50000 if hour in (3, 4) else 60000         # cheap at night
        runecloth_qty = 400 - hour * 5 - day           # stock drops -> sales
        rows = []
        for i in range(30):
            rows.append({"itemID": 13510, "count": 1, "buyout": flask + i * 500, "name": "Flask of the Titans"})
        for i in range(20):
            rows.append({"itemID": 14047, "count": 20, "buyout": 20 * (900 + i * 10), "name": "Runecloth"})
        rows.append({"itemID": 14047, "count": max(1, runecloth_qty - 400), "buyout": 900, "name": "Runecloth"})
        # Linen listed under vendor price every scan.
        for i in range(20):
            rows.append({"itemID": 2589, "count": 20, "buyout": 20 * 5, "name": "Linen Cloth"})
        # Mageweave normally 1500; on the last day a 40% discount.
        mw = 900 if day == 9 and hour == 20 else 1500
        for i in range(15):
            rows.append({"itemID": 4338, "count": 20, "buyout": 20 * (mw + i * 5), "name": "Mageweave Cloth"})
        rows.append({"itemID": 4338, "count": 100 - hour * 4, "buyout": (100 - hour * 4) * 1600, "name": "Mageweave Cloth"})
        rows.append({"itemID": 3240, "count": 10, "buyout": 10 * 300, "name": "Coarse Weightstone"})
        scan_at(t, rows)
        scans += 1

house = ns.house
print(f"Scans: {len(list(house.scans.values()))}, items tracked: {len(list(house.prices.keys()))}")
assert len(list(house.scans.values())) == scans

flask = house.prices[13510]
assert flask.last.min == 60000, flask.last.min
mkt = flask.last.mkt
assert 60000 <= mkt <= 62000, mkt

# Bags: own some Runecloth and Flasks.
FAKE.bags[0] = lua.table_from({1: lua.table_from({"itemID": 14047, "stackCount": 200}),
                               2: lua.table_from({"itemID": 13510, "stackCount": 5})})
fire("BAG_UPDATE_DELAYED")
run()

# Mail: we bought 5 flasks at 40g and sold 40 Runecloth.
FAKE.mail = lua.table_from({
    1: lua.table_from({"invoiceType": "buyer", "itemName": "Flask of the Titans", "bid": 5 * 40000, "count": 5, "daysLeft": 29.5}),
    2: lua.table_from({"invoiceType": "seller", "itemName": "Runecloth", "bid": 40 * 950, "consignment": 1900, "count": 40, "daysLeft": 29.9}),
})
fire("MAIL_INBOX_UPDATE")
run()
fire("MAIL_INBOX_UPDATE")  # second read must not double count
run()
entries = list(ns.db.ledger.entries.values())
assert len(entries) == 2, len(entries)

shopping, selling = ns.Opportunities.Run(ns.Opportunities, True)
shop = list(shopping.values())
sell = list(selling.values())
print(f"Shopping lines: {len(shop)}")
for s in shop:
    print(f"  BUY  {ns.U.ItemName(s.itemID):22s} x{s.qty} max {s.price}c profit {s.profit}c [{s.rule}] {s.reasons[1]}")
print(f"Sell lines: {len(sell)}")
for e in sell:
    print(f"  SELL {ns.U.ItemName(e.itemID):22s} bags {e.bags} price {e.price}c worth {e.value}c hot={e.hot} :: {e.note}")

rules = {s.rule for s in shop}
assert "vendor" in rules, rules
assert "deal" in rules, rules
assert any(e.itemID == 13510 and e.hot for e in sell), "flask profit alert expected"

summary = ns.Stats.Summary(ns.Stats)
print(f"Stats: spent {summary.spent} earned {summary.earned} net {summary.net}")
assert summary.spent == 200000 and summary.earned == 38000 - 1900

# --- Full scan edge cases -------------------------------------------------
fs = ns.db.fullScan
T0 = START + 12 * 86400

# 1. No answer: the wait ends after 120s and the next try is 3 minutes away, not 15.
FAKE.now = T0
fire("AUCTION_HOUSE_SHOW"); run()
assert ns.Scanner.Start(ns.Scanner)
FAKE.advance(121)
assert ns.Scanner.state == "idle"
left, why = ns.Scanner.CooldownLeft(ns.Scanner)
assert 0 < left <= 180, left
print(f"No-answer case OK (retry in {left}s)")

# 2. Another add-on asks for a full scan: we notice and read its answer.
FAKE.now = T0 + 3600
before = len(list(house.scans.values()))
lua.globals().C_AuctionHouse.ReplicateItems()   # as if Auctionator called it
assert fs.lastRequestBy == "other"
FAKE.advance(20)
fire("REPLICATE_ITEM_LIST_UPDATE")
FAKE.advance(5)
scan_list = list(house.scans.values())
assert len(scan_list) == before + 1 and scan_list[-1].source == "another add-on's scan", scan_list[-1].source
# A later item-cache event on the same snapshot must not be read again.
FAKE.advance(120)
fire("REPLICATE_ITEM_LIST_UPDATE"); FAKE.advance(5)
assert len(list(house.scans.values())) == before + 1
print("Other add-on scan reused OK")

# 3. Unloaded rows and an empty first answer: nothing is dropped.
FAKE.now = T0 + 7200
rows = [{"itemID": 14047, "count": 20, "buyout": 20000, "name": "Runecloth", "loadAfter": 3} for _ in range(50)]
rows += [{"itemID": 2589, "count": 20, "buyout": 100, "name": "Linen Cloth"} for _ in range(50)]
set_rows([])
assert ns.Scanner.Start(ns.Scanner)
FAKE.advance(10)
fire("REPLICATE_ITEM_LIST_UPDATE")  # empty: keep waiting
assert ns.Scanner.state == "waiting"
set_rows(rows)
FAKE.advance(15)
fire("REPLICATE_ITEM_LIST_UPDATE")
FAKE.advance(10)
last_scan = list(house.scans.values())[-1]
assert ns.Scanner.state == "idle" and last_scan.auctions == 100, (ns.Scanner.state, last_scan.auctions)
print("Unloaded rows recovered OK")

# 4. Quick peek pages through browse results.
FAKE.now = T0 + 9000
browse = [{"itemKey": {"itemID": 4338}, "minPrice": 1400, "totalQuantity": 300},
          {"itemKey": {"itemID": 14047}, "minPrice": 950, "totalQuantity": 4000},
          {"itemKey": {"itemID": 2589}, "minPrice": 4, "totalQuantity": 500}]
bt = lua.table()
for i, r in enumerate(browse, 1):
    bt[i] = lua.table_from({"itemKey": lua.table_from(r["itemKey"]), "minPrice": r["minPrice"], "totalQuantity": r["totalQuantity"]})
FAKE.browse = bt
assert ns.QuickScan.Start(ns.QuickScan)
FAKE.browsePage = 1
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
assert FAKE.moreRequested
FAKE.browsePage = 2
fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
FAKE.advance(5)
last_scan = list(house.scans.values())[-1]
assert last_scan.source == "quick" and last_scan["items"] == 3, (last_scan.source, last_scan["items"])
mw = house.prices[4338].last
assert mw.quick and mw.min == 1400 and mw.mkt >= 1400, (mw.min, mw.mkt)
print(f"Quick peek OK (Mageweave min {mw.min}, est. market {mw.mkt})")
fire("AUCTION_HOUSE_CLOSED"); run()

# UI: open every tab, open the log.
ns.MainFrame.Open(ns.MainFrame)
for tab in ("Shopping", "Selling", "Ledger", "Stats"):
    ns.MainFrame.ShowTab(ns.MainFrame, tab)
ns.MainFrame.UpdateHeader(ns.MainFrame)
ns.LogWindow.Toggle(ns.LogWindow)
for cmd in ("", "status", "log", "loglevel trace", "help", "bogus", "ignore", "ignore 2589", "ignore 2589", "ignore clear"):
    lua.globals().SlashCmdList["TIMEISMONEYFRIEND"](cmd)
run()

# Ignore list and no-vendor items.
ns.Opportunities.Run(ns.Opportunities, False)
assert any(s.itemID == 2589 for s in ns.Opportunities.shopping.values())
ns.Opportunities.ToggleIgnore(ns.Opportunities, 2589)
assert not any(s.itemID == 2589 for s in ns.Opportunities.shopping.values())
ns.Opportunities.ToggleIgnore(ns.Opportunities, 2589)
assert any(s.itemID == 2589 for s in ns.Opportunities.shopping.values())
ns.Items.noVendor[2589] = "test"
ns.Opportunities.Run(ns.Opportunities, False)
assert not any(s.rule == "vendor" and s.itemID == 2589 for s in ns.Opportunities.all.values())
ns.Items.noVendor[2589] = None
# Selling tab hides small stacks unless "show everything" is on.
FAKE.bags[1] = lua.table_from({1: lua.table_from({"itemID": 2589, "stackCount": 3})})
fire("BAG_UPDATE_DELAYED"); run()
ns.Opportunities.Run(ns.Opportunities, False)
assert not any(e.itemID == 2589 for e in ns.Opportunities.selling.values())
ns.db.settings.sellShowAll = True
ns.Opportunities.Run(ns.Opportunities, False)
assert any(e.itemID == 2589 for e in ns.Opportunities.selling.values())
ns.db.settings.sellShowAll = False
print("Ignore list, no-vendor list and sell filter OK")

# Darkmoon window maths: January 2027 first Saturday is the 2nd -> Faire Mon 4th..Sun 10th.
start, finish = ns.Darkmoon.Window(2027, 1)
assert (start, finish) == (20270104, 20270110), (start, finish)
start, finish = ns.Darkmoon.Next(20261218)
assert (start, finish) == (20270104, 20270110), (start, finish)

log_lines = list(ns.db.log.values())
errors = [l for l in log_lines if " ERROR " in l]
for l in errors:
    print("LOG ERROR:", l)
assert not errors, "errors logged"
print(f"Log lines: {len(log_lines)}, no errors")

# Write a SavedVariables-like file and run the exporter on it.
serialize = lua.eval(r"""
function(root)
  local out = {}
  local function ser(v, indent)
    local t = type(v)
    if t == "string" then return string.format("%q", v)
    elseif t == "number" or t == "boolean" then return tostring(v)
    elseif t == "table" then
      local parts = {"{\n"}
      for k, val in pairs(v) do
        local key = type(k) == "string" and string.format("[%q]", k) or "[" .. tostring(k) .. "]"
        parts[#parts + 1] = indent .. "\t" .. key .. " = " .. ser(val, indent .. "\t") .. ",\n"
      end
      parts[#parts + 1] = indent .. "}"
      return table.concat(parts)
    end
    return "nil"
  end
  return "\nTimeIsMoneyFriendDB = " .. ser(root, "") .. "\n"
end
""")
tmp = tempfile.mkdtemp()
sv = os.path.join(tmp, "TimeIsMoneyFriend.lua")
with open(sv, "w") as fh:
    fh.write(serialize(ns.db))
outdir = os.path.join(tmp, "csv")
res = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "tools", "export_csv.py"), sv, "--out", outdir],
                     capture_output=True, text=True)
print(res.stdout.strip())
if res.returncode != 0:
    print(res.stderr)
    sys.exit(1)
for name in ("prices_daily.csv", "price_latest.csv", "scans.csv", "ledger.csv", "opportunities.csv", "hourly_profile.csv"):
    p = os.path.join(outdir, name)
    assert os.path.exists(p), name
    rows = open(p).read().splitlines()
    assert len(rows) >= 2, (name, rows)
print("CSV export OK")
print("ALL TESTS PASSED")
