-- Warmind Launcher Hyprland Lua integration.
-- This tracked file IS the deployed file: scripts/deploy/lib/overlay.sh copies it
-- verbatim to ~/.config/hypr/lua/integrations/warmind_launcher.lua. Edit it here.
-- Requires Hyprland >= 0.55.

local b = require("lib.binds")

local repeat_locked = { repeatable = true, locked = true }
local locked = { locked = true }
local launcher = os.getenv("HOME") .. "/.config/warmind/launcher"

hl.unbind("SUPER + D")
hl.unbind("SUPER + P")
hl.unbind("SUPER + T")
hl.unbind("SUPER + bracketright")
hl.unbind("SUPER + period")
hl.unbind("SUPER + SHIFT + K")
hl.unbind("SUPER + SHIFT + E")
hl.unbind("SUPER + SHIFT + B")
hl.unbind("SUPER + grave")
hl.unbind("XF86AudioRaiseVolume")
hl.unbind("XF86AudioLowerVolume")
hl.unbind("XF86AudioMute")
hl.unbind("XF86AudioMicMute")
hl.unbind("XF86AudioPlay")
hl.unbind("XF86AudioPrev")
hl.unbind("XF86AudioNext")
hl.unbind("XF86MonBrightnessUp")
hl.unbind("XF86MonBrightnessDown")

b.bind("SUPER + D", "exec", "uwsm app -- qs -c " .. launcher .. " ipc call palette toggle", {})
b.bind("SUPER + bracketright", "exec", "uwsm app -- qs -c " .. launcher .. " ipc call palette openCategory Windows", {})
b.bind("SUPER + period", "exec", "uwsm app -- qs -c " .. launcher .. " ipc call palette openCategory Emoji", {})
b.bind("SUPER + P", "exec", "uwsm app -- qs -c " .. launcher .. " ipc call palette openCategory Pass", {})
b.bind("SUPER + SHIFT + K", "exec", "uwsm app -- qs -c " .. launcher .. " ipc call palette openCategory bind", {})
b.bind("SUPER + SHIFT + E", "exec", "uwsm app -- qs -c " .. launcher .. " ipc call palette openCategory System", {})
b.bind("SUPER + SHIFT + B", "exec", launcher .. "/bin/bluetooth-power-toggle.sh", {})
b.bind("SUPER + T", "exec", "uwsm app -- qs -c " .. launcher .. " ipc call tactile toggle", {})
b.bind("SUPER + grave", "exec", launcher .. "/bin/expose-toggle.sh", {})

-- Screenshots run omasnap, the same flow Omarchy's Print Screen runs: the smart
-- picker, a save plus a clipboard copy, and a preview whose Edit button opens
-- the annotation editor. The chords are the ones the desktop already had; only
-- what they run changed. `copy` narrows a capture to the clipboard, `fullscreen`
-- skips the picker, and `--editor=overlay` annotates before any output.
hl.unbind("SUPER + S")
hl.unbind("SUPER + CTRL + S")
hl.unbind("SUPER + ALT + S")
hl.unbind("SUPER + SHIFT + S")
hl.unbind("SUPER + CTRL + SHIFT + S")
b.bind("SUPER + S", "exec", launcher .. "/bin/warmind-capture-screenshot", {})
b.bind("SUPER + CTRL + S", "exec", launcher .. "/bin/warmind-capture-screenshot copy", {})
b.bind("SUPER + ALT + S", "exec", launcher .. "/bin/warmind-capture-screenshot --editor=overlay", {})
b.bind("SUPER + SHIFT + S", "exec", launcher .. "/bin/warmind-capture-screenshot fullscreen", {})
b.bind("SUPER + CTRL + SHIFT + S", "exec", launcher .. "/bin/warmind-capture-screenshot fullscreen copy", {})

-- Colour picker. hyprpicker freezes the screen, copies the picked value and
-- announces it; pressing the chord again cancels the pick. SHIFT + C because
-- plain SUPER + C is centerwindow in core; no PrintScr key exists on this
-- keyboard, so nothing here is bound to PRINT.
hl.unbind("SUPER + SHIFT + C")
b.bind("SUPER + SHIFT + C", "exec", launcher .. "/bin/warmind-capture-color", {})

b.bind("XF86AudioRaiseVolume", "exec", launcher .. "/bin/warmind-audio-key.sh raise", repeat_locked)
b.bind("XF86AudioLowerVolume", "exec", launcher .. "/bin/warmind-audio-key.sh lower", repeat_locked)
b.bind("XF86AudioMute", "exec", launcher .. "/bin/warmind-audio-key.sh mute", repeat_locked)
b.bind("XF86AudioMicMute", "exec", launcher .. "/bin/warmind-audio-key.sh mic-mute", repeat_locked)
b.bind("XF86AudioPlay", "exec", launcher .. "/bin/warmind-media-key.sh play-pause", locked)
b.bind("XF86AudioPrev", "exec", launcher .. "/bin/warmind-media-key.sh previous", locked)
b.bind("XF86AudioNext", "exec", launcher .. "/bin/warmind-media-key.sh next", locked)

b.bind("XF86MonBrightnessUp", "exec", launcher .. "/bin/warmind-brightness-key.sh up", repeat_locked)
b.bind("XF86MonBrightnessDown", "exec", launcher .. "/bin/warmind-brightness-key.sh down", repeat_locked)

hl.on("hyprland.start", function()
  hl.dispatch(hl.dsp.exec_cmd(launcher .. "/bin/warmind-kbd-backlight-watch.sh &"))
end)

hl.window_rule({ name = "warmind-system-update", match = { title = [[^(Warmind System Update)$]] }, float = true, center = true, size = "1100 820" })
hl.window_rule({ name = "warmind-user-password", match = { title = [[^(Warmind User Password)$]] }, float = true, center = true, size = "900 520" })
hl.window_rule({ name = "warmind-install-package", match = { title = [[^(Warmind Install Package)$]] }, float = true, center = true, size = "1237 870" })
hl.window_rule({ name = "warmind-setup-terminal", match = { title = [[^Warmind Setup: .*$]] }, float = true, center = true, size = "1180 820" })
hl.window_rule({ name = "warmind-setup-bluetooth", match = { title = [[^(Warmind Setup: Bluetooth)$]] }, float = true, center = true, size = "860 720" })
hl.window_rule({ name = "warmind-setup-audio", match = { class = [[^org\.pulseaudio\.pavucontrol$]] }, float = true, center = true, size = "1100 760" })
hl.window_rule({ name = "warmind-learn-hyprland-wiki", match = { class = [[^brave-wiki\.hypr\.land__-Default$]] }, float = true, center = true, size = "1280 1340", tag = "+chrome-webapp" })
hl.window_rule({ name = "warmind-learn-arch-wiki", match = { class = [[^brave-wiki\.archlinux\.org__-Default$]] }, float = true, center = true, size = "1280 1340", tag = "+chrome-webapp" })
hl.window_rule({ name = "warmind-learn-quickshell-docs", match = { class = [[^brave-quickshell\.outfoxxed\.me__docs-Default$]] }, float = true, center = true, size = "1280 1340", tag = "+chrome-webapp" })
