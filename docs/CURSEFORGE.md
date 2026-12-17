# CurseForge Listing Copy (Ready to Paste)

Use these exact details when creating the project at:
`https://authors.curseforge.com/#/projects/create/choose-game`

---

## Project Metadata

- **Game**: World of Warcraft
- **Name**: `PocketListings`
- **Summary**: Lightweight WoW: Forever addon to view your gross active Auction House listings and incoming gold from anywhere with 1 click.
- **License**: MIT License
- **Class**: Addons
- **Main Category**: Auction & Economy
- **Additional Categories**: Mail, Miscellaneous
- **Logo Image**: `assets/logo.png` (included in this repository)

---

## Description (Markdown / Rich Text)

**PocketListings** is a lightweight, zero-bloat Auction House companion built natively for **WoW: Forever (`1.60.1`, Interface `16001`)**.

Open a clean compact window from anywhere with **1 click** on the minimap button to check how much gold is currently listed on the Auction House and how much gold is on the way.

### Key Features

- **1-Click Minimap Button**: Draggable coin button around the minimap circle (works with circular and square minimap addons). Hover for an instant summary tooltip; Left-click toggles the popup; Right-click locks/unlocks position.
- **Gross Listed & Gold on the Way Cards**: At-a-glance banner showing your **Currently Listed (Gross)** gold and **Gold on the Way** (split between pending 1-hour sale delay and ready payouts waiting in your mailbox).
- **Works Anywhere Between Visits**: Captures your owned auctions whenever you open the Auction House, updates live from system chat sale notifications while adventuring, ticks expiry and mail delivery timers live while the window is open, and reconciles exact payouts/deposits/fees at the Mailbox with zero double counting.
- **Current Character Focus**: Designed specifically for WoW: Forever's character identity (`First Surname`) with no multi-alt clutter.
- **Clean Filter Tabs & Item Tooltips**: Switch between **All**, **Listed**, **Sold**, and **Expired**. Hover any row for full Blizzard item tooltips and price breakdowns, or **Shift-Click** to link items in chat.
- **Lightweight & Dependency-Free**: Pure Lua with no external libraries (`Ace3`/`LibDBIcon`) and zero background polling when closed.

### Controls & Commands

- **Left-Click Minimap Icon**: Toggle PocketListings window
- **Drag Minimap Icon**: Reposition around the minimap circle
- **Right-Click Minimap Icon**: Lock / unlock minimap icon
- **Shift + Right-Click Minimap Icon**: Reset minimap icon position
- `/plist` or `/pocketlistings`: Toggle window
- `/plist clear`: Clear expired entries
- `/plist reset`: Reset window and minimap button positions
- **Esc**: Close window

### First-Time Sync

Visit the **Auction House** once (and **Mailbox**, if you have auction mail) so PocketListings caches your initial listings and incoming payouts.

---

## First File Upload Settings

Upload **`PocketListings-0.1.0.zip`**:
- **Display Name**: `PocketListings v0.1.0`
- **Release Type**: `Release`
- **Supported Game Version**: `1.60.1 (Forever)`
- **Changelog Type**: `Markdown` (paste from `CHANGELOG.md`)
