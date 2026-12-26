# Nightscout Menu Bar

A native macOS menu bar app that shows your current glucose reading from [Nightscout](https://nightscout.github.io).

<img src="assets/screenshot.png" alt="The menu with insulin on board, pump status and a glucose graph" width="450">

## Features

- Current reading and trend in the menu bar, in mg/dL or mmol/L
- Optional graph, change since the last reading, insulin on board (IOB) and time since the last reading
- Menu with a graph and the readings from the last hour
- IOB, carbs on board (COB) and pump status for loopers
- Clear warnings when data is old or missing
- Launch at login

## Install

You need macOS 27.3 or later, Xcode and [just](https://just.systems). Clone the repository, then run this from its folder:

```bash
just install
```

This builds the app, replaces the copy in your Applications folder and starts it. The build is signed for your own Mac only, so macOS may ask you to allow access to your existing settings after an update.

## Set up

Click the menu bar item, then the gear icon, and enter your Nightscout URL. If your site requires it, add an access token, which you create in Nightscout under **Admin Tools > Subjects**. Don't use your API secret, except on Gluroo sites.

## What the menu bar shows

| Display | Meaning |
| --- | --- |
| `120 →` | Current reading and trend |
| `LOW` or `HIGH` | The reading is outside the sensor's range |
| `120 →!` | This is an earlier reading: the last refresh failed, or Nightscout hasn't answered for 2 minutes |
| `???` | The latest reading is more than 15 minutes old |
| `[network]` | No recent readings could be loaded; open the menu for the reason |
| `⚠ 120 →` | Pump data is more than 30 minutes old |
| `☇ 120 →` | Pump data is an hour old or more, or missing |

The change since the last reading is hidden after a gap of more than 9 minutes. The pump warnings need **Show Loop data** to be turned on.

## Credits

This is a modified version of [Nightscout MacOS Menu Bar](https://github.com/adamd9/Nightscout-MacOS-Menu-Bar) by Adam Dinneen and contributors. The original project has no license, so its authors keep all rights to their work.

## Disclaimer

This app is for educational and informational purposes only. It is not FDA approved and must not be used to make medical decisions. It is not affiliated with or endorsed by Nightscout or Dexcom.
