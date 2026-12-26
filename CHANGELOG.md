# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [4.2.0] - 2026-12-26

### 🚀 Features

- *(menu)* Show the commit in the About window

## [4.1.2] - 2026-12-26

### 🐛 Bug Fixes

- Warn about old pump data after 30 and 60 minutes

## [4.1.1] - 2026-12-26

### 🐛 Bug Fixes

- Mark old readings when the network hangs after sleep

## [4.1.0] - 2026-12-26

### 🐛 Bug Fixes

- Round IOB and COB instead of showing long decimals
- Handle unusual readings like Nightscout does

## [4.0.2] - 2026-12-26

### 🐛 Bug Fixes

- Warn about old pump data after 10 minutes instead of 5

## [4.0.1] - 2026-12-26

### 🐛 Bug Fixes

- *(menu)* Link to this fork and stop emailing the original author

### 📚 Documentation

- Rewrite README and remove funding and privacy policy

## [4.0] - 2026-12-26

### 🐛 Bug Fixes

- *(widget)* Remove legacy item when switching styles
- *(settings)* Reset all display settings and stop logging the token
- Stop showing old or failed data as current

### 🚜 Refactor

- [**breaking**] Require macOS 27.3 and adopt Swift 6

### 📚 Documentation

- Add agent instructions

### 🔨 Build

- Drop App Store distribution and sign locally
- *(release)* Add justfile and release script
