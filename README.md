# PocketListings

A lightweight **World of Warcraft: Forever (`1.60.1`, `## Interface: 16001`)** addon that tracks your active Auction House listings, sold/incoming gold, and expired auctions from anywhere with **1 click**.

## Features

- **1-Button Minimap Launcher**: Clean coin icon sitting around the minimap circle (supports circular & square minimaps). Left-click toggles the window; hover previews totals.
- **Gross Listed & Gold on the Way**: Side-by-side summary banner showing total **Gross Listed** value and **Gold on the Way** (split into pending 1-hour mail delay and ready gold waiting in your mailbox).
- **Zero-Bloat Tracking Anywhere**: Syncs owned auctions at the AH, tracks sales live via system chat messages, ticks expiry/mail countdowns while open, and reconciles exact payouts/fees/deposits from mailbox invoices without double counting.
- **Current Character Only**: Built for WoW: Forever's character identity (`First Surname` + game mode + faction) with no multi-alt clutter.
- **Filter Tabs & Tooltips**: Filter by `All`, `Listed`, `Sold`, or `Expired`, hover items for full Blizzard tooltips + gold breakdown, or `Shift-Click` to link items into chat.
- **Zero Dependencies**: Standalone pure Lua with no embedded libraries and no background timers when closed.

## Controls

| Action | Behavior |
|---|---|
| **Left-Click Minimap Button** | Toggle PocketListings window |
| **Drag Minimap Button** | Move around minimap rim |
| **Right-Click Minimap Button** | Lock / unlock button position |
| **Shift + Right-Click Minimap Button** | Reset minimap button position |
| `/plist` or `/pocketlistings` | Toggle window (`show`, `hide`, `clear`, `reset`) |
| **Esc** | Close window |

## Installation (Manual)

1. Download the release `.zip` (or clone this repo).
2. Place the `PocketListings` folder inside:
   `World of Warcraft/_forever_/Interface/AddOns/PocketListings/`
3. Visit the **Auction House** (and **Mailbox**, if you have mail) once to capture your initial snapshot.

## Publishing / CurseForge CI Setup

This repo is preconfigured for automated releases using [`BigWigsMods/packager`](https://github.com/BigWigsMods/packager):

1. Create the project on [CurseForge Authors](https://authors.curseforge.com/#/projects/create/choose-game) under **World of Warcraft** (Addons).
2. Copy the numeric **Project ID** from the CurseForge sidebar and uncomment `## X-Curse-Project-ID:` in `PocketListings.toc`.
3. Generate a CurseForge API token (`My API Tokens`) and add it to GitHub Repository Secrets as `CF_API_TOKEN`.
4. Tag and push a release (`git tag v0.1.0 && git push origin v0.1.0`) — GitHub Actions tests the addon and uploads the Forever (`16001`) build to GitHub Releases and CurseForge automatically.

## Development & Tests

```bash
luac5.1 -p *.lua
lua5.1 tests/test_pocketlistings.lua
```
