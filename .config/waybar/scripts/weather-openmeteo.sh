#!/usr/bin/env bash

set -eo pipefail
# NOT `set -u` here, and the omission is deliberate. The chart renderer addresses
# `chart` and `chart_colors` with computed ("$y,$x") keys and only ever tests them
# for emptiness -- `if [[ -n "${chart[$y,$x]}" ]]` is the code's way of asking
# whether a cell was filled in. Under `set -u` that test aborts the whole render on
# the first empty cell, which is most of them. Making this pass would mean
# rewriting the sparse-cell access with ${arr[key]:-} at every site, in a script
# that is wired and currently correct, for no behavioural gain. Errexit and
# pipefail are on; nounset is not.
# Waybar Weather Module - OpenMeteo API
# Location: Mendoza, Argentina

# Force dot-decimal formatting for printf/bc regardless of system locale (e.g. es_AR).
export LC_NUMERIC=C

# One JSON escaper for every bar script (T7.2), sourced from this script's own
# directory so two scripts can never end up with two escapers. The fallback is
# the whole point of sourcing rather than inlining: Waybar renders nothing at
# all for a module that prints malformed JSON, so a missing escaper must be a
# visible error module, never an exit that leaves the bar blank.
json_lib="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/json.sh"
if [[ -r "$json_lib" ]]; then
    # shellcheck source=/dev/null  # runtime-resolved sibling; see json.sh
    source "$json_lib"
else
    echo '{"text":"⚠️","tooltip":"json.sh not found next to the script","class":"error"}'
    exit 1
fi

# Configuration
readonly LAT="-32.8895"
readonly LON="-68.8458"
readonly LOCATION_NAME="Mendoza, Argentina"
readonly CACHE_DIR="${HOME}/.cache/waybar"
# Cache file is named for the provider. This script speaks the Open-Meteo schema
# (current.temperature_2m); weather.sh speaks the wttr.in j1 schema
# (current_condition[0].temp_C). They used to share one weather_cache.json under the
# same CACHE_DIR with the same 6h TTL, so running the variant wrote a payload this
# script could not read -- poisoning the live bar for up to 6 hours. Provider-named
# files make the two unable to read each other's data.
readonly CACHE_FILE="${CACHE_DIR}/weather_cache_openmeteo.json"

readonly CACHE_DURATION=21600  # 6 hours in seconds
readonly API_TIMEOUT=10

# Create cache directory
mkdir -p "$CACHE_DIR"

# Catppuccin Mocha Palette
readonly COLOR_CLEAR="#f9e2af"    # Yellow (Sun)
readonly COLOR_CLOUDY="#cdd6f4"   # Text/White (Cloud)
readonly COLOR_RAIN="#89b4fa"     # Blue (Rain)
readonly COLOR_SNOW="#94e2d5"     # Teal (Snow)
readonly COLOR_STORM="#eba0ac"    # Maroon (Storm)
readonly COLOR_NIGHT="#b4befe"    # Lavender (Night)
readonly COLOR_FOG="#a6adc8"      # Subtext0 (Fog)

# ANSI color codes for detailed terminal chart
readonly ANSI_RESET='\033[0m'
readonly ANSI_HOT='\033[38;2;249;226;175m'    # Yellow (hot, >= 30°C)
readonly ANSI_WARM='\033[38;2;235;160;172m'   # Rosewater (warm, >= 22°C)
readonly ANSI_COOL='\033[38;2;137;180;250m'   # Blue (cool, >= 12°C)
readonly ANSI_COLD='\033[38;2;148;226;213m'   # Teal (cold, < 12°C)

# Nerd Font Weather Icons Configuration
# Paste your working Nerd Font symbols here
# Get symbols from: https://www.nerdfonts.com/cheat-sheet
readonly ICON_SUNNY="󰖙 "           # nf-md-weather_sunny (f0599)
readonly ICON_NIGHT="󰖔 "           # nf-md-weather_night (f0594)
readonly ICON_PARTLY_CLOUDY="󰖕 "   # nf-md-weather_partly_cloudy (f0595)
readonly ICON_NIGHT_PARTLY="󰼱 "    # nf-md-weather_night_partly_cloudy (f0f31)
readonly ICON_CLOUDY="󰖐 "          # nf-md-weather_cloudy (f0590)
readonly ICON_FOG="󰖑 "             # nf-md-weather_fog (f0591)
readonly ICON_DRIZZLE="󰼳 "         # nf-md-weather_partly_rainy (f0f33)
readonly ICON_RAINY="󰖗 "           # nf-md-weather_rainy (f0597)
readonly ICON_POURING="󰖖 "         # nf-md-weather_pouring (f0596)
readonly ICON_SNOWY="󰖘 "           # nf-md-weather_snowy (f0598)
readonly ICON_SNOWY_HEAVY="󰼶 "     # nf-md-weather_snowy_heavy (f0f36)
readonly ICON_LIGHTNING="󰖓 "       # nf-md-weather_lightning (f0593)
readonly ICON_LIGHTNING_RAINY="󰙾 " # nf-md-weather_lightning_rainy (f067e)

# Shared state populated by get_weather_data/fetch_weather (avoids subshell exit masking)
WEATHER_DATA=""
WEATHER_ERROR=""

emit_error_json() {
    local message="$1"
    echo "{\"text\":\"⚠️\",\"tooltip\":$(wb_json_escape "$message"),\"class\":\"error\"}"
}

# Validate that a JSON payload is a non-error Open-Meteo response containing .current
is_valid_weather_payload() {
    local payload="$1"
    [[ -n "$payload" ]] || return 1
    jq -e 'type == "object" and (.error // false) == false and (.current | type == "object")' <<< "$payload" >/dev/null 2>&1
}

# Validate that a JSON payload is a non-error Open-Meteo response containing .current and .hourly
is_valid_detailed_payload() {
    local payload="$1"
    [[ -n "$payload" ]] || return 1
    jq -e 'type == "object" and (.error // false) == false and (.current | type == "object") and (.hourly | type == "object")' <<< "$payload" >/dev/null 2>&1
}

# WMO Weather code to Nerd Font icon and color mapping
# OpenMeteo uses WMO weather codes: https://open-meteo.com/en/docs
# Using Material Design Weather icons (nf-md-weather_*)
get_weather_icon_and_color() {
    local code="$1"
    # `${2:-}` rather than `$2`: the bar render calls this with one argument and
    # the detailed render with two, so a bare `$2` is unbound on the bar path.
    local time_value="${2:-}"
    local hour=""

    if [[ -n "$time_value" ]]; then
        if [[ "$time_value" == *T* ]]; then
            hour="${time_value##*T}"
        elif [[ "$time_value" == *" "* ]]; then
            hour="${time_value##* }"
        else
            hour="$time_value"
        fi
        hour="${hour%%:*}"
    else
        hour=$(date +%H)
    fi

    if [[ ! "$hour" =~ ^[0-9]{1,2}$ ]]; then
        hour=12
    fi
    hour=$((10#$hour))

    # Determine if it's night time (20:00 - 05:59)
    local is_night=0
    if (( hour >= 20 || hour < 6 )); then
        is_night=1
    fi

    local icon=""
    local color=""

    # WMO Weather code mapping
    case "$code" in
        0) # Clear sky
            if (( is_night == 1 )); then
                icon="$ICON_NIGHT"
                color="$COLOR_NIGHT"
            else
                icon="$ICON_SUNNY"
                color="$COLOR_CLEAR"
            fi
            ;;
        1|2) # Mainly clear, partly cloudy
            if (( is_night == 1 )); then
                icon="$ICON_NIGHT_PARTLY"
                color="$COLOR_NIGHT"
            else
                icon="$ICON_PARTLY_CLOUDY"
                color="$COLOR_CLEAR"
            fi
            ;;
        3) # Overcast
            icon="$ICON_CLOUDY"
            color="$COLOR_CLOUDY"
            ;;
        45|48) # Fog
            icon="$ICON_FOG"
            color="$COLOR_FOG"
            ;;
        51|53|55|56|57) # Drizzle
            icon="$ICON_DRIZZLE"
            color="$COLOR_RAIN"
            ;;
        61|63|80|81) # Light to moderate rain
            icon="$ICON_RAINY"
            color="$COLOR_RAIN"
            ;;
        65|66|67|82) # Heavy rain
            icon="$ICON_POURING"
            color="$COLOR_RAIN"
            ;;
        71|73|85) # Light to moderate snow
            icon="$ICON_SNOWY"
            color="$COLOR_SNOW"
            ;;
        75|77|86) # Heavy snow
            icon="$ICON_SNOWY_HEAVY"
            color="$COLOR_SNOW"
            ;;
        95) # Thunderstorm
            icon="$ICON_LIGHTNING"
            color="$COLOR_STORM"
            ;;
        96|99) # Thunderstorm with hail
            icon="$ICON_LIGHTNING_RAINY"
            color="$COLOR_STORM"
            ;;
        *)
            icon="$ICON_PARTLY_CLOUDY"
            color="$COLOR_CLOUDY"
            ;;
    esac

    echo "${icon}|${color}"
}

# Get weather description from WMO code
get_weather_description() {
    local code="$1"

    case "$code" in
        0) echo "Clear sky" ;;
        1) echo "Mainly clear" ;;
        2) echo "Partly cloudy" ;;
        3) echo "Overcast" ;;
        45) echo "Foggy" ;;
        48) echo "Depositing rime fog" ;;
        51) echo "Light drizzle" ;;
        53) echo "Moderate drizzle" ;;
        55) echo "Dense drizzle" ;;
        56) echo "Light freezing drizzle" ;;
        57) echo "Dense freezing drizzle" ;;
        61) echo "Slight rain" ;;
        63) echo "Moderate rain" ;;
        65) echo "Heavy rain" ;;
        66) echo "Light freezing rain" ;;
        67) echo "Heavy freezing rain" ;;
        71) echo "Slight snow fall" ;;
        73) echo "Moderate snow fall" ;;
        75) echo "Heavy snow fall" ;;
        77) echo "Snow grains" ;;
        80) echo "Slight rain showers" ;;
        81) echo "Moderate rain showers" ;;
        82) echo "Violent rain showers" ;;
        85) echo "Slight snow showers" ;;
        86) echo "Heavy snow showers" ;;
        95) echo "Thunderstorm" ;;
        96) echo "Thunderstorm with slight hail" ;;
        99) echo "Thunderstorm with heavy hail" ;;
        *) echo "Unknown" ;;
    esac
}

# Map a temperature (°C) to an ANSI chart color
get_temp_color() {
    local temp="$1"
    if (( $(echo "$temp >= 30" | bc -l) )); then
        printf '%s' "$ANSI_HOT"
    elif (( $(echo "$temp >= 22" | bc -l) )); then
        printf '%s' "$ANSI_WARM"
    elif (( $(echo "$temp >= 12" | bc -l) )); then
        printf '%s' "$ANSI_COOL"
    else
        printf '%s' "$ANSI_COLD"
    fi
}

# Check if cache is valid
is_cache_valid() {
    if [[ ! -f "$CACHE_FILE" ]]; then
        return 1
    fi

    local cache_time current_time age
    cache_time=$(stat -c %Y "$CACHE_FILE" 2>/dev/null || echo 0)
    current_time=$(date +%s)
    age=$((current_time - cache_time))

    if (( age < CACHE_DURATION )); then
        return 0
    else
        return 1
    fi
}

# Fetch weather data from OpenMeteo API; populates WEATHER_DATA or WEATHER_ERROR
fetch_weather() {
    WEATHER_DATA=""
    WEATHER_ERROR=""

    if ! command -v curl &>/dev/null; then
        WEATHER_ERROR="curl not installed"
        return 1
    fi

    if ! command -v jq &>/dev/null; then
        WEATHER_ERROR="jq not installed"
        return 1
    fi

    # Build OpenMeteo API URL
    local api_url="https://api.open-meteo.com/v1/forecast"
    api_url+="?latitude=${LAT}"
    api_url+="&longitude=${LON}"
    api_url+="&current=temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m,wind_direction_10m"
    api_url+="&daily=temperature_2m_max,temperature_2m_min,weather_code"
    api_url+="&timezone=America/Argentina/Mendoza"
    api_url+="&forecast_days=3"

    local weather_data
    weather_data=$(curl --silent --max-time "$API_TIMEOUT" "$api_url" 2>/dev/null || true)

    if [[ -z "$weather_data" ]]; then
        WEATHER_ERROR="No response from weather service"
        return 1
    fi

    # Validate JSON and Open-Meteo schema (avoid caching API error responses)
    if ! is_valid_weather_payload "$weather_data"; then
        WEATHER_ERROR="Invalid weather data received"
        return 1
    fi

    # Atomically cache the result
    local tmp_cache=""
    if tmp_cache=$(mktemp "${CACHE_FILE}.XXXXXX" 2>/dev/null); then
        if printf '%s\n' "$weather_data" > "$tmp_cache" && mv -f "$tmp_cache" "$CACHE_FILE"; then
            :
        else
            rm -f "$tmp_cache"
        fi
    fi

    WEATHER_DATA="$weather_data"
    return 0
}

# Get weather data (from cache or fresh); populates WEATHER_DATA or WEATHER_ERROR
get_weather_data() {
    WEATHER_DATA=""
    WEATHER_ERROR=""

    if is_cache_valid && command -v jq &>/dev/null; then
        local cached
        cached=$(cat "$CACHE_FILE" 2>/dev/null || true)
        if is_valid_weather_payload "$cached"; then
            WEATHER_DATA="$cached"
            return 0
        fi
    fi

    fetch_weather
}

# Fetch detailed hourly weather data for chart
fetch_detailed_weather() {
    if ! command -v curl &>/dev/null; then
        return 0
    fi

    local api_url="https://api.open-meteo.com/v1/forecast"
    api_url+="?latitude=${LAT}"
    api_url+="&longitude=${LON}"
    api_url+="&current=temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m"
    api_url+="&hourly=temperature_2m,weather_code,relative_humidity_2m,wind_speed_10m,precipitation_probability"
    api_url+="&timezone=America/Argentina/Mendoza"
    api_url+="&forecast_days=3"

    curl --silent --max-time "$API_TIMEOUT" "$api_url" 2>/dev/null || true
}

# Display detailed weather view with temperature curve
show_detailed_view() {
    local weather_data="$1"

    clear
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  Weather Forecast - ${LOCATION_NAME}"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""

    if ! command -v jq &>/dev/null; then
        echo "Error: jq is required for detailed weather view"
        echo ""
        echo "Press any key to close..."
        read -r -n 1 -s
        return
    fi

    if ! command -v bc &>/dev/null; then
        echo "Error: bc is required for detailed weather view"
        echo ""
        echo "Press any key to close..."
        read -r -n 1 -s
        return
    fi

    # Fetch detailed hourly data if not present or invalid
    if ! is_valid_detailed_payload "$weather_data"; then
        weather_data=$(fetch_detailed_weather)
    fi

    if ! is_valid_detailed_payload "$weather_data"; then
        echo "Error: Unable to fetch detailed weather data"
        echo ""
        echo "Press any key to close..."
        read -r -n 1 -s
        return
    fi

    # Current conditions (single jq call)
    local current_line temp feels_like humidity wind code desc icon_data current_icon
    current_line=$(jq -r '[
        (.current.temperature_2m // "N/A"),
        (.current.apparent_temperature // "N/A"),
        (.current.relative_humidity_2m // "N/A"),
        (.current.wind_speed_10m // "N/A"),
        (.current.weather_code // 0)
    ] | map(tostring) | join("|")' <<< "$weather_data")
    IFS='|' read -r temp feels_like humidity wind code <<< "$current_line"
    desc=$(get_weather_description "$code")
    icon_data=$(get_weather_icon_and_color "$code")
    IFS='|' read -r current_icon _ <<< "$icon_data"

    echo "  Current: ${current_icon} ${desc} - ${temp}°C (feels like ${feels_like}°C)"
    echo "  Humidity: ${humidity}% | Wind: ${wind} km/h"
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  72-Hour Temperature Forecast"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""

    # Extract temperatures every 3 hours (24 data points for 72 hours) in a single jq call
    local temps=()
    local times=()
    local codes=()
    local original_indices=()
    local max_temp=-999
    local min_temp=999

    local idx t time_val wcode
    while IFS='|' read -r idx t time_val wcode; do
        if [[ -n "$t" && "$t" != "null" ]]; then
            temps+=("$t")
            times+=("$time_val")
            codes+=("$wcode")
            original_indices+=("$idx")

            # Track min/max for scaling
            if (( $(echo "$t > $max_temp" | bc -l) )); then
                max_temp=$t
            fi
            if (( $(echo "$t < $min_temp" | bc -l) )); then
                min_temp=$t
            fi
        fi
    done < <(jq -r '
        [range(0; 70; 3) as $i |
            [$i, (.hourly.temperature_2m[$i] // "null"), (.hourly.time[$i] // ""), (.hourly.weather_code[$i] // 0)]
            | map(tostring) | join("|")
        ] | .[]
    ' <<< "$weather_data")

    # Guard the zero-width case: if jq returned nothing usable, temps[] is empty,
    # chart_width becomes 0 and the chart renders from the -999/999 sentinels
    # instead of from real temperatures. Return before the chart is built.
    if [[ ${#temps[@]} -eq 0 ]]; then
        echo "Error: No hourly forecast data available"
        echo ""
        echo "Press any key to close..."
        read -r -n 1 -s
        return
    fi

    # Chart dimensions
    local chart_height=12
    local chart_width=${#temps[@]}  # Should be 24
    local spacing=3  # Columns per data point
    local temp_range
    temp_range=$(echo "$max_temp - $min_temp" | bc -l)

    # Avoid division by zero
    if (( $(echo "$temp_range < 1" | bc -l) )); then
        temp_range=1
    fi

    # Build the chart with line graph
    declare -A chart
    declare -A chart_colors

    # Calculate y positions for all points
    declare -a y_positions
    local i normalized y
    for i in "${!temps[@]}"; do
        normalized=$(echo "scale=2; (${temps[$i]} - $min_temp) / $temp_range * ($chart_height - 1)" | bc -l)
        y=$(printf "%.0f" "$normalized")
        y=$((chart_height - 1 - y))
        y_positions[i]=$y
    done

    # First pass: draw all connecting lines
    local next_y color line_y
    for ((i = 0; i < ${#temps[@]} - 1; i++)); do
        y=${y_positions[$i]}
        next_y=${y_positions[$((i + 1))]}
        color=$(get_temp_color "${temps[$i]}")

        # Draw horizontal line at current height using small dots
        chart["$y,$i"]="·"
        chart_colors["$y,$i"]="$color"

        # Draw vertical line segments using small dots
        if (( next_y < y )); then
            # Line going up
            for ((line_y = y - 1; line_y >= next_y; line_y--)); do
                chart["$line_y,$i"]="·"
                chart_colors["$line_y,$i"]="$color"
            done
        elif (( next_y > y )); then
            # Line going down
            for ((line_y = y + 1; line_y <= next_y; line_y++)); do
                chart["$line_y,$i"]="·"
                chart_colors["$line_y,$i"]="$color"
            done
        fi
    done

    # Second pass: overlay weather icons and markers
    local orig_idx icon
    for i in "${!temps[@]}"; do
        y=${y_positions[$i]}
        color=$(get_temp_color "${temps[$i]}")

        # Overlay markers on the line
        orig_idx=${original_indices[$i]}
        if (( orig_idx % 6 == 0 )); then
            # Show weather icon at 6-hour intervals; strip trailing space so cell width matches dots
            icon_data=$(get_weather_icon_and_color "${codes[$i]}" "${times[$i]}")
            IFS='|' read -r icon _ <<< "$icon_data"
            chart["$y,$i"]="${icon% }"
            chart_colors["$y,$i"]="$color"
        else
            # Show larger dot for 3-hour data points
            chart["$y,$i"]="•"
            chart_colors["$y,$i"]="$color"
        fi
    done

    # Print chart with temperature scale
    local row_temp x
    for ((y = 0; y < chart_height; y++)); do
        # Calculate temperature for this row
        row_temp=$(echo "scale=1; $max_temp - ($y * $temp_range / ($chart_height - 1))" | bc -l)
        printf "%5.1f°C │" "$row_temp"

        for ((x = 0; x < chart_width; x++)); do
            if [[ -n "${chart[$y,$x]}" ]]; then
                echo -ne "${chart_colors[$y,$x]}${chart[$y,$x]}${ANSI_RESET}"
                # Add spacing after each data point (1 glyph + spacing-1 spaces = spacing cols)
                if (( x < chart_width - 1 )); then
                    printf "%*s" "$((spacing - 1))" ""
                fi
            else
                printf "%*s" "$spacing" ""
            fi
        done
        echo ""
    done

    # Print x-axis
    printf "       └"
    for ((i = 0; i < chart_width; i++)); do
        printf "──"
        if (( i < chart_width - 1 )); then
            printf "─"
        fi
    done
    echo ""

    # Print time labels (every 4 data points = 12 hours)
    printf "        "
    local time_str
    for ((i = 0; i < chart_width; i++)); do
        if (( i % 4 == 0 )); then
            time_str="${times[$i]##*T}"
            time_str="${time_str%%:*}"
            printf "%-12s" "${time_str}h"
        fi
    done
    echo ""

    # Print date labels (every 8 data points = 24 hours)
    printf "        "
    local date_str day_name
    for ((i = 0; i < chart_width; i++)); do
        if (( i % 8 == 0 )); then
            date_str="${times[$i]%%T*}"
            day_name=$(date -d "$date_str" "+%a %d" 2>/dev/null || echo "$date_str")
            printf "%-24s" "$day_name"
        fi
    done
    echo ""
    echo ""

    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  6-Hour Forecast Breakdown (Next 72 Hours)"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""

    # Show 6-hour interval breakdown for 72 hours (12 entries) in a single jq call
    local humid wind_sp precip
    while IFS='|' read -r t time_str code humid wind_sp precip; do
        if [[ -n "$t" && "$t" != "null" ]]; then
            time_str="${time_str/T/ }"
            icon_data=$(get_weather_icon_and_color "$code" "$time_str")
            IFS='|' read -r icon _ <<< "$icon_data"
            desc=$(get_weather_description "$code")

            printf "  %16s  %s  %5.1f°C  %-20s  ☔%3s%%  💧%3s%%  💨%4s km/h\n" \
                "$time_str" "$icon" "$t" "$desc" "$precip" "$humid" "$wind_sp"
        fi
    done < <(jq -r '
        [range(0; 67; 6) as $h |
            [
                (.hourly.temperature_2m[$h] // "null"),
                (.hourly.time[$h] // ""),
                (.hourly.weather_code[$h] // 0),
                (.hourly.relative_humidity_2m[$h] // "N/A"),
                (.hourly.wind_speed_10m[$h] // "N/A"),
                (.hourly.precipitation_probability[$h] // "N/A")
            ] | map(tostring) | join("|")
        ] | .[]
    ' <<< "$weather_data")

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "Press any key to close..."
    read -r -n 1 -s
}

# Main execution
main() {
    # Check for --detailed flag. `${1:-}` rather than `$1`: Waybar runs this with no
    # arguments at all, and under `set -u` a bare `$1` is a fatal unbound-variable
    # error, i.e. the module would print nothing on every refresh.
    if [[ "${1:-}" == "--detailed" ]]; then
        if ! get_weather_data; then
            WEATHER_DATA=""
        fi
        show_detailed_view "$WEATHER_DATA"
        exit 0
    fi

    # Default: Output JSON for Waybar
    if ! get_weather_data; then
        emit_error_json "${WEATHER_ERROR:-Failed to get weather data}"
        exit 0
    fi

    # Parse current weather data in a single jq call
    local current_line TEMP_C FEELS_LIKE_C WEATHER_CODE HUMIDITY WIND_SPEED WIND_DIR
    current_line=$(jq -r '[
        (.current.temperature_2m // "N/A"),
        (.current.apparent_temperature // "N/A"),
        (.current.weather_code // 0),
        (.current.relative_humidity_2m // "N/A"),
        (.current.wind_speed_10m // "N/A"),
        (.current.wind_direction_10m // "N/A")
    ] | map(tostring) | join("|")' <<< "$WEATHER_DATA")
    IFS='|' read -r TEMP_C FEELS_LIKE_C WEATHER_CODE HUMIDITY WIND_SPEED WIND_DIR <<< "$current_line"

    local WEATHER_DESC ICON_AND_COLOR WEATHER_ICON WEATHER_COLOR
    WEATHER_DESC=$(get_weather_description "$WEATHER_CODE")
    ICON_AND_COLOR=$(get_weather_icon_and_color "$WEATHER_CODE")
    IFS='|' read -r WEATHER_ICON WEATHER_COLOR <<< "$ICON_AND_COLOR"

    # Build display text
    local DISPLAY_TEXT
    DISPLAY_TEXT="<span font_desc='JetBrainsMono Nerd Font Bold 14' color='${WEATHER_COLOR}'>${WEATHER_ICON}${TEMP_C}°C</span>"

    # Build simplified tooltip
    local TOOLTIP
    TOOLTIP="📍 ${LOCATION_NAME}"$'\n'
    TOOLTIP+="${WEATHER_ICON}${WEATHER_DESC}"$'\n\n'

    TOOLTIP+="🌡️ Current Conditions"$'\n'
    TOOLTIP+="├─ Temperature: ${TEMP_C}°C (feels like ${FEELS_LIKE_C}°C)"$'\n'
    TOOLTIP+="├─ Humidity: ${HUMIDITY}%"$'\n'
    TOOLTIP+="└─ Wind: ${WIND_SPEED} km/h at ${WIND_DIR}°"$'\n\n'

    # Add 3-day forecast (single jq call; pass noon "12:00" so daily icons are always daytime)
    TOOLTIP+="📅 3-Day Forecast"$'\n'
    local i=0 DAY_DATE DAY_MAX DAY_MIN DAY_CODE DAY_DESC DAY_ICON_DATA DAY_ICON DAY_NAME
    while IFS='|' read -r DAY_DATE DAY_MAX DAY_MIN DAY_CODE; do
        DAY_DESC=$(get_weather_description "$DAY_CODE")
        DAY_ICON_DATA=$(get_weather_icon_and_color "$DAY_CODE" "12:00")
        IFS='|' read -r DAY_ICON _ <<< "$DAY_ICON_DATA"

        if [[ "$DAY_DATE" != "N/A" ]]; then
            DAY_NAME=$(date -d "$DAY_DATE" "+%a %b %d" 2>/dev/null || echo "$DAY_DATE")
        else
            DAY_NAME="N/A"
        fi

        if (( i == 2 )); then
            TOOLTIP+="└─ ${DAY_NAME}: ${DAY_ICON} ${DAY_MIN}°C - ${DAY_MAX}°C  ${DAY_DESC}"
        else
            TOOLTIP+="├─ ${DAY_NAME}: ${DAY_ICON} ${DAY_MIN}°C - ${DAY_MAX}°C  ${DAY_DESC}"$'\n'
        fi
        i=$((i + 1))
    done < <(jq -r '
        [range(0; 3) as $i |
            [
                (.daily.time[$i] // "N/A"),
                (.daily.temperature_2m_max[$i] // "N/A"),
                (.daily.temperature_2m_min[$i] // "N/A"),
                (.daily.weather_code[$i] // 0)
            ] | map(tostring) | join("|")
        ] | .[]
    ' <<< "$WEATHER_DATA")

    TOOLTIP+=$'\n\n'"🖱️ Actions"$'\n'
    TOOLTIP+="└─ Click to view detailed weather"

    # Output JSON for waybar
    echo "{\"text\":$(wb_json_escape "${DISPLAY_TEXT}"),\"tooltip\":$(wb_json_escape "${TOOLTIP}"),\"class\":$(wb_json_escape "normal")}"
}

main "$@"
