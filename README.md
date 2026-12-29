<p align="center"><img src="media/logo.png" width="160" alt="Grabby Hands logo"></p>

<h1 align="center">Grabby Hands</h1>
<p align="center">A pickpocket loot tracker for World of Warcraft: Forever, by Flint.</p>

<p align="center"><img src="media/window.png" width="420" alt="The Grabby Hands window"></p>

Grabby Hands keeps a list of everything you pickpocket and shows what it's worth, at a vendor and on the auction house.

## Features

- **Counts only what you actually loot.** Items left behind because your bags are full aren't counted, and reopening the same mob's pockets doesn't count twice.
- **Junkbox contents.** Opening a junkbox or lockbox you pickpocketed adds what's inside, with its own coin and box count.
- **Session and all-time totals.** See just this play session with gold per hour, or everything since your last reset. Show pockets, box contents or both.
- **Timers on picked mobs.** A countdown on the nameplate of every mob you've picked, until its pockets refill. Turn on enemy nameplates (V) to see them.
- **Success rate.** How often your picks had loot, overall and for each kind of mob, and which mobs have no pockets.
- **Rare loot alert.** A sound and an on-screen message when you pick something green or better, or worth more than an amount you set.
- **Lockboxes window.** One button (or a key you bind) picks the lock on the next lockbox in your bags, then opens it. A small button appears when you have boxes. Steps aside if Gilded Ledger is installed.
- **Tracks in the background.** It records every pickpocket from the moment you log in, whether the window is open or not.
- **Vendor and auction prices.** Each item shows its stack value, with vendor and auction totals at the top.
  - Prices come from TSM (VendorSell and DBMarket) when it's installed.
  - Without TSM it uses the game's sell price, its own AH prices and Auctionator.
- **Live prices.** While the window is open, prices refresh every second. A price that changes flashes green if it went up or red if it went down.
- **Coin and pick count.** Shows how many pockets you've picked and how much coin you've taken.
- **Compact window.** Resize it from the bottom-right corner, scale it with Ctrl + mouse wheel, and sort by most picked, A–Z or value.
- **Minimap button and AddOns menu.** Click to open the list; hover for this session's and all-time totals. Drag the minimap button to move it.
- **Reset any time.** Clear the list whenever you want. It asks first, and your saved prices are kept.

<p align="center"><img src="media/lockboxes.png" width="330" alt="The Lockboxes window"></p>

## Install

1. Download `GrabbyHands.zip` from the [latest release](../../releases/latest).
2. Unzip it into `World of Warcraft/_classic_/Interface/AddOns` (your Forever client's AddOns folder), so you end up with `Interface/AddOns/GrabbyHands`.
3. Restart the game.

**Upgrading from Sticky Fingers:** delete the old `StickyFingers` folder. To keep your list, log out and rename `WTF/Account/<account>/SavedVariables/StickyFingers.lua` to `GrabbyHands.lua`.

## Commands

| Command | What it does |
|---|---|
| `/gh` | Open or close the window |
| `/gh reset` | Clear the list (asks first) |
| `/gh pl` | Open the Lockboxes window |
| `/gh marks 12` | Minutes until a picked mob's pockets refill (`/gh marks off` hides the timers) |
| `/gh alert green` | Alert on green or better (`blue`, `purple` or `off`); `/gh alert value 50s` alerts on anything worth that much; `/gh alert sound off` |
| `/gh newsession` | Start a new session (one also starts each time you log in) |
| `/gh report` | Open a copy window with what Grabby Hands saw, to paste if something looks wrong |
| `/gh print` | List items and totals in chat |
| `/gh scan` | Look up AH prices for your list (auction house must be open) |
| `/gh source DBMinBuyout` | Use a different TSM price for the Auction column (`/gh source` goes back to DBMarket) |
| `/gh scale 0.8` | Set the window scale (0.5–1.6) |
| `/gh resetwindow` | Reset the window's size, scale and position |
| `/gh minimap` | Hide or show the minimap button |

## Requirements

- World of Warcraft: Forever (interface 16001)
- Optional: [TradeSkillMaster](https://tradeskillmaster.com) or Auctionator for auction prices

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## License

Copyright © 2026 Flint. All rights reserved. You may download and use Grabby Hands in your own game; please don't redistribute or reuse its code without permission.
