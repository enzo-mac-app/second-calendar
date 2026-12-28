#!/bin/bash
# Renders the drop-down in each language into docs/ui/ (sample events and subscriptions, no calendar access needed).
#   Scripts/snapshot.sh [day]     day defaults to today, e.g. 2026-10-01
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product SecondCalendarApp >/dev/null
BIN="$(swift build --show-bin-path)/SecondCalendarApp"
DAY="${1:-$(date +%F)}"
mkdir -p docs/ui
# shot <name> <day> <settings…>; all of them at once
shot() { "$BIN" --snapshot "docs/ui/$1.png" --day "$2" "${@:3}" & }
ZH=(-language zh -primaryRegion cn -firstWeekday 2)
EN=(-language en -primaryRegion us -firstWeekday 1)
JA=(-language ja -primaryRegion jp -firstWeekday 1)
CALENDAR=(-popoverTab calendar)
SUBSCRIPTIONS=(-popoverTab subscriptions -subscriptionsShowAll NO)
shot popover-zh "$DAY" "${ZH[@]}" "${CALENDAR[@]}"
shot popover-zh-dark "$DAY" --dark "${ZH[@]}" "${CALENDAR[@]}"
shot popover-en "$DAY" "${EN[@]}" "${CALENDAR[@]}"
shot popover-ja "$DAY" "${JA[@]}" "${CALENDAR[@]}"
shot popover-zh-national-day 2026-10-01 "${ZH[@]}" "${CALENDAR[@]}"
shot subscriptions-zh "$DAY" "${ZH[@]}" "${SUBSCRIPTIONS[@]}"
shot subscriptions-zh-dark "$DAY" --dark "${ZH[@]}" "${SUBSCRIPTIONS[@]}"
shot subscriptions-en "$DAY" "${EN[@]}" "${SUBSCRIPTIONS[@]}"
shot subscriptions-ja "$DAY" "${JA[@]}" "${SUBSCRIPTIONS[@]}"
wait
