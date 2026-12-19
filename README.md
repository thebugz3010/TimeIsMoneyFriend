# Time is money, friend!

A goblin-run auction house add-on for **WoW Forever** (interface 16001). Gizmo Coinsprocket scans the auction house, works out what to buy and what to sell, and keeps a ledger of your profit.

## Install

1. Run `python tools/package.py`. It creates `dist/TimeIsMoneyFriend-<version>.zip`.
2. Extract the zip into your Forever `Interface\AddOns` folder, so you get `Interface\AddOns\TimeIsMoneyFriend\TimeIsMoneyFriend.toc`.
   Shortcut: `python tools/package.py --install "<WoW folder>\<game folder>\Interface\AddOns"` does both.
3. Restart the game or `/reload`. If the add-on list says "out of date", tick "Load out of date AddOns" and tell Claude the interface number from `/dump (select(4, GetBuildInfo()))`.

## Use it

1. Go to an auctioneer. The window opens with the auction house (or type `/tmf`).
2. Click **Shake down the AH!** for a full scan. The server answers in about 25 seconds and allows one answered full scan per ~15 minutes per account, shared by every add-on. If another add-on (Auctionator, TSM...) scans, Gizmo reads its answer too. If the server doesn't answer, you can retry after 3 minutes.
   **Quick peek** pages through the auction house like an empty search. It has no 15-minute limit but is slower and only sees the lowest price per item, so it doesn't feed the time-of-day profiles.
3. **Shopping** shows what to buy, the max price per unit, how many, the expected profit and why. Click a line to search it in the auction house; buying is always your own click (Blizzard rule).
4. **Selling** lists items in your bags and bank worth selling on the AH (stacks worth 50s+ after the cut that beat the vendor), with the suggested post price. Green "HOT!" lines are rule picks; you also get a chat alert. **Show everything** lists the small fry too.
   **Right-click** any Shopping or Selling line to ignore that item (right-click again, or `/tmf ignore`, to undo).
5. Open your **mailbox** after trades. Auction mail invoices feed the **Ledger** and **Stats** tabs.
6. Visit your **bank** once in a while so the sell list knows what is in it.

Scan often, ideally a few times per play session. Two scans less than 3 hours apart let Gizmo measure how fast items sell, and scans at different hours and weekdays power the time-of-day and raid-week rules.

## Commands

| Command | What it does |
| --- | --- |
| `/tmf` or `/goblin` | Open or close the window |
| `/tmf scan` | Full scan (at an auctioneer) |
| `/tmf quick` | Quick peek (browse scan, any time) |
| `/tmf log` | Log window (Select all, Ctrl+C to copy) |
| `/tmf loglevel debug` | What the log keeps: error, warn, info, debug, trace |
| `/tmf chatlevel warn` | What the log also prints to chat |
| `/tmf status` | Short status line |
| `/tmf save` | Reload the UI so data is written to disk |
| `/tmf reset` | Wipe price history for this house |
| `/tmf ignore` | List ignored items; `/tmf ignore <itemID or link>` toggles one; `/tmf ignore clear` |

## Opportunity rules

| Rule | Buys | Sells |
| --- | --- | --- |
| Bargain bin (`deal`) | Fast sellers 20%+ under their 7-day price | |
| Vendor flip (`vendor`) | Listings under vendor price | To a merchant |
| Darkmoon Faire (`darkmoon`) | Ticket turn-ins up to 10 days before the Faire | Turn-ins during Faire week |
| Raid week (`raid`) | Flasks, potions, raid food 5%+ under 7-day price | When raiders pay 5%+ over, or on the priciest weekday |
| Profit alert (`profit`) | | Items worth 15%+ over what you paid, or price spikes on looted items |
| Time-of-day flip (`clock`) | At the item's cheap hour | At its expensive hour (needs 5+ days of scans) |

Thresholds live in `TimeIsMoneyFriendDB.settings` (see `Core/Database.lua`). Item lists for the Faire and raids are in `Data/Items.lua`.

## Data export

Saved data is written to `WTF\Account\<ACCOUNT>\SavedVariables\TimeIsMoneyFriend.lua` when you `/reload` or log out. Then run:

```
python tools/export_csv.py                        # searches the usual WoW folders
python tools/export_csv.py "<path to>\TimeIsMoneyFriend.lua" --out export
```

You get `prices_daily.csv`, `price_latest.csv`, `hourly_profile.csv`, `scans.csv`, `ledger.csv` and `opportunities.csv`. Prices are in copper.

## Debugging

The logger keeps the last 2,000 lines in saved data and shows them with `/tmf log`. Every event handler runs in a protected call, so an error in one module is logged with a stack trace instead of breaking the add-on. `/dump TIMF.db.settings` inspects live data.

## Developing

- `tests/run_tests.py` runs the whole add-on in Lua 5.1 with stubbed WoW APIs: 10 simulated days of scans, bags, mail and every UI tab, then the CSV export. Run `pip install lupa` once, then `python tests/run_tests.py`.
- Layout: `Core` (namespace, logger, saved data, slash commands), `Engine` (scanner, price history, inventory, ledger, opportunities, stats), `Rules` (one file per rule), `UI`, `Data`, `tools`.
- New rule: copy a file in `Rules/`, register it with `ns.Opportunities:Register`, add it to the `.toc`.

## Changelog

- **0.3.0**: right-click to ignore an item, no-vendor list (Blinding Powder) for vendor flips, Selling tab hides small stacks unless "Show everything".
- **0.2.0**: full scan waits up to 2 minutes and shows progress, no 15-minute lockout after a scan that got no answer, reads full scans started by other add-ons, keeps rows that load late, new Quick peek browse scan.
- **0.1.0**: first version.

## Known limits

- Sell speed is an estimate from listed quantity dropping between scans; cancels and expiries count too.
- Deposits lost on expired or cancelled auctions are not in the ledger yet.
- Neutral (Blackwater) house detection uses zone map IDs; check `/tmf log` at a neutral auctioneer.
- Item IDs for Darkmoon and raid lists are the original 1.x IDs.
