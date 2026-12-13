#!/usr/bin/env bash
# Waybar center clock: Mandarin weekday + day + Mandarin month, time.
# Tooltip: English date (as before) plus pinyin for weekday and month.
# Hardcoded mappings: pinyin with tone marks cannot come from strftime/locale.

set -euo pipefail

days=("星期一" "星期二" "星期三" "星期四" "星期五" "星期六" "星期天")
days_pinyin=("xīngqī yī" "xīngqī èr" "xīngqī sān" "xīngqī sì" "xīngqī wǔ" "xīngqī liù" "xīngqī tiān")

months=("一月" "二月" "三月" "四月" "五月" "六月" "七月" "八月" "九月" "十月" "十一月" "十二月")
months_pinyin=("yī yuè" "èr yuè" "sān yuè" "sì yuè" "wǔ yuè" "liù yuè" "qī yuè" "bā yuè" "jiǔ yuè" "shí yuè" "shíyī yuè" "shí'èr yuè")

dow=$(date +%u)          # 1 = Monday .. 7 = Sunday
day=$(date +%-d)
month=$(date +%-m)
time=$(date +%H:%M)
english=$(LC_ALL=C date '+%A, %d %B %Y')

printf '{"text": "%s %s %s - %s", "tooltip": "%s\\n%s · %s\\n%s · %s"}\n' \
    "${days[dow - 1]}" "$day" "${months[month - 1]}" "$time" \
    "$english" \
    "${days[dow - 1]}" "${days_pinyin[dow - 1]}" \
    "${months[month - 1]}" "${months_pinyin[month - 1]}"
