# Changelog

## 2.6.1
- Fixed mob timers not counting down on WoW Forever's nameplates
- Fixed a corpse looted while stealthed sometimes counting as a pickpocket
- Fixed corpse loot counting as box contents right after using an item
- Coin counts can no longer be thrown off by a missed gold update
- Coin icons and window backgrounds now use the game's own WoW Forever art
- Lockpicking skill is read correctly on WoW Forever
- Lockbox button no longer gets stuck on a box the game won't open
- Sorting by value no longer writes extra data into your saved list

## 2.6.0
- Timers on mobs you've picked: a countdown on their nameplate until their pockets refill (10 minutes, change it with /gh marks 12)
- Works in dungeons too, where the timer stays on the mob's nameplate while it's showing
- Success rate: see how often your picks had loot, and hover the stats line for each kind of mob
- Mobs with no pockets to pick are noted so you know which ones to skip
- Rare loot alert: a sound and a message on screen when you pick something green or better (/gh alert)
- You can also alert on anything worth more than an amount you choose, like /gh alert value 50s
- Fixed two picks in a row only counting once
- If Gilded Ledger's pick marks are on, Grabby Hands leaves the timers to it

## 2.5.1
- The minimap button now has the same round gold ring as other addons' buttons

## 2.5.0
- New Lockboxes window: one button picks the lock on the next box in your bags, then opens it
- Set a key for it under Key Bindings > AddOns > Grabby Hands, and it works even with the window closed
- A small button shows up when you have lockboxes; click it, or have the window open by itself instead
- Shows which boxes your Lockpicking is too low for, and skips any box the game won't let you open
- Open it with /gh pl or the lockbox button in the main window's title bar
- Steps aside when Gilded Ledger is installed, so you only get one lockbox window

## 2.4.0
- Junkbox contents: what you get from opening a pickpocketed junkbox or lockbox is now tracked, with its own coin and count
- Session totals: see just this play session, with gold per hour, or switch back to all time
- Pockets / Boxes / Both toggle to choose what the list shows
- Coin is now counted exactly: only gold you actually looted, never quest rewards or mail that arrive at the same moment
- Reopening a mob's pockets right after a /reload no longer counts as a new pick
- One part breaking can no longer stop the rest of the addon from working
- New /gh report: a copy window to paste if something looks wrong
- Grabby Hands is now in the game's AddOns menu by the minimap
- Your saved list now carries a version number so future updates upgrade it safely

## 2.3.1
- Now on CurseForge

## 2.3.0
- Bigger logo and clearer title in the window's title bar
- Brighter labels across the top so they're easier to read

## 2.2.0
- New logo in the addon list and the window's title bar
- Minimap button: click to open, drag to move, hover for totals (`/gh minimap` hides it)
- Escape no longer closes the window

## 2.1.0
- Renamed from Sticky Fingers to Grabby Hands; commands are now `/gh`
- Removed debug messages
- Keeps your old Sticky Fingers list if you rename its saved file

## 2.0.0
- Redesigned window: smaller, dark with gold accents
- Resizable, scalable (Ctrl + mouse wheel) and scrolls with the mouse wheel

## 1.5.1
- Auction prices use TSM market value (DBMarket) again

## 1.4.0
- Prices update live while the window is open, with green/red flashes when they change

## 1.3.0
- Vendor and auction prices come from TSM

## 1.2.0
- Vendor and auction value for every item, with totals
- Scan AH button, and AH prices saved whenever the auction house shows them

## 1.1.0
- Items only count once they're actually in your bags; full bags no longer inflate the count

## 1.0.0
- First release: tracks pickpocketed items, coin and pick count, with a resettable list
