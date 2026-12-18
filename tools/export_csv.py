"""Export Time is money, friend! data to CSV files for analysis.

WoW writes the add-on's data to
    <WoW folder>\\<game folder>\\WTF\\Account\\<ACCOUNT>\\SavedVariables\\TimeIsMoneyFriend.lua
when you /reload or log out. This script reads that file and writes:

    prices_daily.csv    one row per house, item and day (market, min, qty, est. sold)
    price_latest.csv    latest scan values per item
    hourly_profile.csv  price vs 7-day average by server hour, per item
    scans.csv           every scan
    ledger.csv          every AH purchase and sale
    opportunities.csv   what the rules suggested

Usage:
    python export_csv.py                      # finds the file in usual WoW folders
    python export_csv.py "path\\to\\TimeIsMoneyFriend.lua" --out export
    python export_csv.py --wow "D:\\Games\\World of Warcraft"

Only the Python standard library is needed.
"""
import argparse
import csv
import datetime as dt
import glob
import os
import sys

SV_NAME = "TimeIsMoneyFriend.lua"
VAR_NAME = "TimeIsMoneyFriendDB"


# ---------------------------------------------------------------------------
# A small parser for the Lua table literals WoW writes in SavedVariables.
# ---------------------------------------------------------------------------

class LuaParseError(Exception):
    pass


class LuaReader:
    def __init__(self, text):
        self.s = text
        self.i = 0
        self.n = len(text)

    def error(self, msg):
        line = self.s.count("\n", 0, self.i) + 1
        raise LuaParseError(f"{msg} at line {line}")

    def skip(self):
        s, n = self.s, self.n
        while self.i < n:
            c = s[self.i]
            if c in " \t\r\n,;":
                self.i += 1
            elif s.startswith("--", self.i):
                if s.startswith("--[[", self.i):
                    end = s.find("]]", self.i)
                    self.i = n if end < 0 else end + 2
                else:
                    end = s.find("\n", self.i)
                    self.i = n if end < 0 else end + 1
            else:
                break

    def peek(self):
        self.skip()
        return self.s[self.i] if self.i < self.n else ""

    def expect(self, ch):
        self.skip()
        if not self.s.startswith(ch, self.i):
            self.error(f"expected {ch!r}")
        self.i += len(ch)

    def name(self):
        self.skip()
        start = self.i
        while self.i < self.n and (self.s[self.i].isalnum() or self.s[self.i] == "_"):
            self.i += 1
        if start == self.i:
            self.error("expected a name")
        return self.s[start:self.i]

    def value(self):
        c = self.peek()
        if c == "{":
            return self.table()
        if c in "\"'":
            return self.string()
        if c == "-" or c.isdigit() or c == ".":
            return self.number()
        word = self.name()
        if word == "true":
            return True
        if word == "false":
            return False
        if word == "nil":
            return None
        self.error(f"unexpected word {word!r}")

    def number(self):
        self.skip()
        start = self.i
        while self.i < self.n and self.s[self.i] in "0123456789+-.eExXabcdefABCDEFinf":
            self.i += 1
        text = self.s[start:self.i]
        try:
            if text.lower().startswith(("0x", "-0x")):
                return int(text, 16)
            if any(ch in text for ch in ".eE") or "inf" in text:
                return float(text)
            return int(text)
        except ValueError:
            self.error(f"bad number {text!r}")

    ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", '"': '"', "'": "'", "\n": "\n", "a": "\a", "b": "\b", "f": "\f", "v": "\v"}

    def string(self):
        quote = self.s[self.i]
        self.i += 1
        out = []
        s = self.s
        while True:
            if self.i >= self.n:
                self.error("unterminated string")
            c = s[self.i]
            if c == quote:
                self.i += 1
                return "".join(out)
            if c == "\\":
                nxt = s[self.i + 1]
                if nxt.isdigit():
                    j = self.i + 1
                    while j < self.i + 4 and j < self.n and s[j].isdigit():
                        j += 1
                    out.append(chr(int(s[self.i + 1:j])))
                    self.i = j
                    continue
                out.append(self.ESCAPES.get(nxt, nxt))
                self.i += 2
                continue
            out.append(c)
            self.i += 1

    def table(self):
        self.expect("{")
        result = {}
        auto = 1
        while True:
            c = self.peek()
            if c == "}":
                self.i += 1
                return result
            if c == "[":
                self.i += 1
                key = self.value()
                self.expect("]")
                self.expect("=")
                result[key] = self.value()
            else:
                save = self.i
                if c.isalpha() or c == "_":
                    word = self.name()
                    if self.peek() == "=":
                        self.i += 1
                        result[word] = self.value()
                        continue
                    self.i = save
                result[auto] = self.value()
                auto += 1


def load_saved_variables(path):
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        text = fh.read()
    reader = LuaReader(text)
    found = {}
    while True:
        reader.skip()
        if reader.i >= reader.n:
            break
        name = reader.name()
        reader.expect("=")
        found[name] = reader.value()
    if VAR_NAME not in found:
        raise LuaParseError(f"{VAR_NAME} not found in {path}")
    return found[VAR_NAME]


# ---------------------------------------------------------------------------
# Finding the file
# ---------------------------------------------------------------------------

def find_saved_variables(wow_dirs):
    patterns = []
    for root in wow_dirs:
        patterns.append(os.path.join(root, "WTF", "Account", "*", "SavedVariables", SV_NAME))
        patterns.append(os.path.join(root, "_*_", "WTF", "Account", "*", "SavedVariables", SV_NAME))
    hits = []
    for p in patterns:
        hits.extend(glob.glob(p))
    hits.sort(key=os.path.getmtime, reverse=True)
    return hits


DEFAULT_WOW_DIRS = [
    r"C:\Program Files (x86)\World of Warcraft",
    r"C:\Program Files\World of Warcraft",
    r"D:\World of Warcraft",
    r"D:\Games\World of Warcraft",
    r"E:\World of Warcraft",
]


# ---------------------------------------------------------------------------
# CSV writing
# ---------------------------------------------------------------------------

def as_list(t):
    """Lua arrays come back as {1: x, 2: y}; return them in order."""
    if isinstance(t, list):
        return t
    if not isinstance(t, dict):
        return []
    keys = sorted(k for k in t if isinstance(k, int))
    return [t[k] for k in keys]


def iso(ts):
    if ts is None:
        return ""
    return dt.datetime.fromtimestamp(int(ts), dt.timezone.utc).strftime("%Y-%m-%d %H:%M:%S")


def day_text(key):
    key = int(key)
    return f"{key // 10000:04d}-{key // 100 % 100:02d}-{key % 100:02d}"


def write_csv(path, header, rows):
    with open(path, "w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh)
        w.writerow(header)
        n = 0
        for r in rows:
            w.writerow(r)
            n += 1
    return n


def export(db, out):
    os.makedirs(out, exist_ok=True)
    houses = db.get("houses", {}) or {}
    counts = {}

    def prices_daily():
        for house, h in houses.items():
            for item_id, r in (h.get("prices") or {}).items():
                for key, d in (r.get("days") or {}).items():
                    d = as_list(d)
                    d += [None] * (5 - len(d))
                    yield [house, item_id, r.get("name", ""), day_text(key), d[0], d[1], d[2], d[3], d[4]]

    counts["prices_daily.csv"] = write_csv(
        os.path.join(out, "prices_daily.csv"),
        ["house", "item_id", "name", "day", "market_copper", "min_copper", "qty_listed", "est_sold", "scans"],
        prices_daily())

    def latest():
        for house, h in houses.items():
            for item_id, r in (h.get("prices") or {}).items():
                last = r.get("last") or {}
                yield [house, item_id, r.get("name", ""), iso(last.get("t")), last.get("min"), last.get("mkt"),
                       last.get("qty"), last.get("auc"), r.get("vendor", "")]

    counts["price_latest.csv"] = write_csv(
        os.path.join(out, "price_latest.csv"),
        ["house", "item_id", "name", "scanned_utc", "min_copper", "market_copper", "qty_listed", "auctions", "vendor_copper"],
        latest())

    def hourly():
        for house, h in houses.items():
            for item_id, r in (h.get("prices") or {}).items():
                sums, ns = as_list(r.get("hrS")), as_list(r.get("hrN"))
                for hour in range(min(len(sums), len(ns))):
                    if ns[hour]:
                        yield [house, item_id, r.get("name", ""), hour, round(sums[hour] / ns[hour], 4), ns[hour]]

    counts["hourly_profile.csv"] = write_csv(
        os.path.join(out, "hourly_profile.csv"),
        ["house", "item_id", "name", "server_hour", "price_vs_7day_avg", "samples"],
        hourly())

    def scans():
        for house, h in houses.items():
            for s in as_list(h.get("scans")):
                yield [house, iso(s.get("t")), day_text(s["day"]) if s.get("day") else "", s.get("hour"), s.get("wday"),
                       s.get("auctions"), s.get("items"), s.get("skipped"), s.get("seconds"), s.get("source")]

    counts["scans.csv"] = write_csv(
        os.path.join(out, "scans.csv"),
        ["house", "time_utc", "server_day", "server_hour", "weekday_1_is_sunday", "auctions", "items", "skipped", "seconds", "source"],
        scans())

    def ledger():
        for e in as_list((db.get("ledger") or {}).get("entries")):
            yield [iso(e.get("t")), e.get("kind"), e.get("itemID", ""), e.get("name", ""), e.get("qty"), e.get("unit"),
                   e.get("gross"), e.get("fee"), e.get("net"), e.get("house"), e.get("char")]

    counts["ledger.csv"] = write_csv(
        os.path.join(out, "ledger.csv"),
        ["time_utc", "kind", "item_id", "name", "qty", "unit_copper", "gross_copper", "ah_cut_copper", "net_copper", "house", "character"],
        ledger())

    names = {}
    for h in houses.values():
        for item_id, r in (h.get("prices") or {}).items():
            if r.get("name"):
                names[item_id] = r["name"]

    def opportunities():
        for o in as_list(db.get("opportunities")):
            yield [iso(o.get("t")), o.get("rule"), o.get("action"), o.get("itemID"), names.get(o.get("itemID"), ""),
                   o.get("price"), o.get("qty"), o.get("profit"), o.get("house")]

    counts["opportunities.csv"] = write_csv(
        os.path.join(out, "opportunities.csv"),
        ["time_utc", "rule", "action", "item_id", "name", "price_copper", "qty", "expected_profit_copper", "house"],
        opportunities())

    return counts


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("savedvariables", nargs="?", help="path to TimeIsMoneyFriend.lua")
    ap.add_argument("--wow", action="append", help="WoW install folder to search (can repeat)")
    ap.add_argument("--out", default="export", help="output folder (default: export)")
    args = ap.parse_args(argv)

    path = args.savedvariables
    if not path:
        hits = find_saved_variables(args.wow or DEFAULT_WOW_DIRS)
        if not hits:
            print("Could not find " + SV_NAME + ". Pass its path, or --wow <your WoW folder>.", file=sys.stderr)
            return 2
        path = hits[0]
        if len(hits) > 1:
            print("Several files found, using the newest:")
            for h in hits:
                print("  " + h)
    print("Reading " + path)
    db = load_saved_variables(path)
    counts = export(db, args.out)
    for name, n in counts.items():
        print(f"  {name}: {n} rows")
    print("Done. CSV files are in " + os.path.abspath(args.out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
