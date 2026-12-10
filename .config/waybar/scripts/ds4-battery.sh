#!/usr/bin/env bash
# waybar custom module: PlayStation controller (DualShock 4 / DualSense) battery.
#
# Appears while a controller is connected, prints an empty text when none is, so
# `hide-empty-text` in the module config removes it from the bar entirely.
#
# Where the number comes from: the kernel driver (hid-playstation) parses the
# battery byte out of the controller's own input reports and publishes it as a
# power_supply device, so this script only reads a cached sysfs file. Polling it
# costs the controller nothing: no HID transaction, no radio traffic, no wake-up.
# The device node exists only while the controller is connected, which is also
# what makes appear/disappear free.
#
# Time remaining: the controller reports a coarse level and a charging flag, not
# a current draw, so the runtime cannot be measured - it is inferred from the
# observed discharge slope. Until this script has seen a real drop over at least
# 15 minutes it falls back to the nominal DS4 runtime (~8 h at 12.5 %/h) and the
# tooltip says so. Brightness, rumble and audio over the controller's own jack
# shift the real number well away from an estimate; this is a rough guide.

set -euo pipefail

json_lib="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/json.sh"
if [[ -r "$json_lib" ]]; then
    # shellcheck source=/dev/null  # runtime-resolved sibling; see json.sh
    source "$json_lib"
else
    echo '{"text":"N/A","tooltip":"json.sh not found next to the script","class":"error"}'
    exit 1
fi

shopt -s nullglob
devices=(/sys/class/power_supply/ps-controller-battery-*)

# No controller: empty text, and waybar's hide-empty-text drops the module.
if ((${#devices[@]} == 0)); then
    printf '{"text":"","tooltip":"","class":"disconnected"}\n'
    exit 0
fi

# More than one controller connected is possible; show the one that will die
# first, because that is the one worth knowing about.
device=""
capacity=101
for d in "${devices[@]}"; do
    [[ -r "$d/capacity" ]] || continue
    cap=$(<"$d/capacity")
    if ((cap < capacity)); then
        capacity=$cap
        device=$d
    fi
done
if [[ -z $device ]]; then
    printf '{"text":"","tooltip":"","class":"disconnected"}\n'
    exit 0
fi

status=$(<"$device/status")
mac=${device##*/ps-controller-battery-}
mac=${mac//:/}

now=$(date +%s)
state_dir="${XDG_CACHE_HOME:-$HOME/.cache}/waybar"
state_file="$state_dir/ds4-battery-$mac.state"
mkdir -p "$state_dir"

# Sample log: "<epoch> <capacity>", one line per observed change (plus a floor of
# one sample every 5 minutes so a long plateau still bounds the slope). Pruned to
# 6 hours, which is longer than any discharge run this estimate should average
# over. Locked because every waybar bar on every output runs this script.
lines=()
{
    flock 9
    if [[ -s $state_file ]]; then
        mapfile -t raw <"$state_file"
        for line in "${raw[@]}"; do
            ts=${line% *}
            [[ $ts =~ ^[0-9]+$ ]] || continue
            if ((ts >= now - 21600)); then
                lines+=("$line")
            fi
        done
    fi
    n=${#lines[@]}
    append=1
    if ((n > 0)); then
        last=${lines[n-1]}
        if [[ ${last#* } == "$capacity" && $((now - ${last% *})) -lt 300 ]]; then
            append=0
        fi
    fi
    if ((append)); then
        lines+=("$now $capacity")
    fi
    printf '%s\n' "${lines[@]}" >"$state_file"
} 9>>"$state_file"

# Slope from the oldest sample still in the window to now. Only a real decrease
# over a real span counts as a measurement; anything else is the nominal rate.
measure=""
eta_seconds=""
if ((${#lines[@]} >= 2)); then
    first=${lines[0]}
    span=$((now - ${first% *}))
    drop=$((${first#* } - capacity))
    if ((drop > 0 && span >= 900)); then
        eta_seconds=$((capacity * span / drop))
        measure=$(awk -v d="$drop" -v s="$span" 'BEGIN { printf "%.1f", d * 3600 / s }')
    fi
fi
if [[ -z $eta_seconds ]]; then
    eta_seconds=$((capacity * 288)) # 100 % / 8 h = 12.5 %/h
fi

format_duration() {
    local total=$1
    if ((total < 60)); then
        printf '<1m'
    elif ((total < 3600)); then
        printf '%dm' $((total / 60))
    else
        printf '%dh %02dm' $((total / 3600)) $(((total % 3600) / 60))
    fi
}

if ((capacity <= 10)); then
    icon=$'\uf244'
elif ((capacity <= 35)); then
    icon=$'\uf243'
elif ((capacity <= 60)); then
    icon=$'\uf242'
elif ((capacity <= 85)); then
    icon=$'\uf241'
else
    icon=$'\uf240'
fi

# Waybar classes drive the Catppuccin Mocha colours in style.css. The level is
# what the bar paints; the raw status stays in the class list too, so a later rule
# can still single out "discharging" without re-deriving it from the level.
case $status in
Charging) class=charging ;;
Full) class=full ;;
*)
    if ((capacity > 50)); then
        class="high discharging"
    elif ((capacity > 20)); then
        class="medium discharging"
    elif ((capacity > 10)); then
        class="low discharging"
    else
        class="critical discharging"
    fi
    ;;
esac

# U+F0EB7 (nf-md gamepad) sits before the level icon so the module says what the
# number belongs to. Real spaces separate the two symbols: they are separate glyph
# runs and abut otherwise.
controller=$'\U000F0EB7'
text="$controller $icon $capacity%"
if [[ $status == Charging ]]; then
    text=$'\uf0e7'" $text"
fi

tooltip=$'Wireless Controller\n'"${device##*/}"$'\n'
tooltip+="Batería: $capacity%"$'\n'"Estado: $status"$'\n'
if [[ $status == Charging || $status == Full ]]; then
    tooltip+="Autonomía: — (cargando)"
else
    if [[ -n $measure ]]; then
        tooltip+="Autonomía: ~$(format_duration "$eta_seconds") (medido: $measure %/h)"
    else
        tooltip+="Autonomía: ~$(format_duration "$eta_seconds") (nominal: 12.5 %/h)"
    fi
fi

printf '{"text":%s,"tooltip":%s,"class":%s,"percentage":%d}\n' \
    "$(wb_json_escape "$text")" \
    "$(wb_json_escape "$tooltip")" \
    "$(wb_json_escape "$class")" \
    "$capacity"
