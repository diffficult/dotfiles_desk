# pi-cmd — generate a shell one-liner from the current buffer via `pi`.
#
# Usage: type what you want in plain words, press Alt+e, a braille
# spinner trails the buffer while pi thinks, then the buffer is
# replaced with the generated command (output only, no explanation).
#
# Customization via zstyle (all optional):
#   zstyle ':prezto:module:pi-cmd' model 'opencode-go/qwen3.8-flash'
#   zstyle ':prezto:module:pi-cmd' thinking 'minimal'  # off = faster, '' = pi default
#   zstyle ':prezto:module:pi-cmd' timeout 30          # seconds
#   zstyle ':prezto:module:pi-cmd' system-prompt '...'
#   zstyle ':prezto:module:pi-cmd' extra-args --thinking minimal

# Strip accidental prose/fences and return a single-line command.
_pi_cmd_extract() {
  emulate -L zsh
  local output=$1 fenced bt='`'

  # If the model wrapped the command in a ``` block, use its contents.
  fenced=$(printf '%s\n' "$output" | sed -n '/^[[:space:]]*```/{:a;n;/^[[:space:]]*```/q;p;ba;}')
  [[ -n $fenced ]] && output=$fenced

  # Backticks wrapping the whole answer (single line only).
  if [[ $output != *$'\n'* && ${output[1]} == $bt && ${output[-1]} == $bt ]]; then
    output=${output#$bt}
    output=${output%$bt}
  fi

  # Stray fences, prompt prefixes, line continuations and padding.
  output=$(printf '%s\n' "$output" | sed \
    -e '/^[[:space:]]*```/d' \
    -e 's/[[:space:]]*\\$//' \
    -e 's/^[[:space:]]*❯[[:space:]][[:space:]]*//' \
    -e 's/^[[:space:]]*[$%>][[:space:]][[:space:]]*//' \
    -e 's/^[[:space:]]*//' \
    -e 's/[[:space:]]*$//')

  local -a lines=("${(@f)output}")
  while (( ${#lines} )) && [[ -z ${lines[1]} ]]; do
    lines[1]=()
  done
  while (( ${#lines} )) && [[ -z ${lines[-1]} ]]; do
    lines[-1]=()
  done

  print -r -- "${(j: :)lines}"
}

_pi_cmd_zsh() {
  emulate -L zsh
  # No `[1] pid` / `done` job noise while pi runs in the background.
  setopt localoptions nomonitor localtraps

  [[ $BUFFER == *[^[:space:]]* ]] || return 0

  if (( ! $+commands[pi] )); then
    zle -M "pi-cmd: 'pi' not found on PATH"
    return 1
  fi

  local _old=$BUFFER _old_cursor=$CURSOR
  local aborted=0 timed_out=0
  local os_name=${OSTYPE%%-*}

  local model system_prompt thinking timeout
  zstyle -s ':prezto:module:pi-cmd' model model || model='opencode-go/qwen3.8-flash'
  zstyle -s ':prezto:module:pi-cmd' thinking thinking || thinking='minimal'
  zstyle -s ':prezto:module:pi-cmd' timeout timeout || timeout=30
  [[ $timeout == <-> && $timeout -gt 0 ]] || timeout=30

  # Commands must run in this shell (zsh), no matter what $SHELL says.
  zstyle -s ':prezto:module:pi-cmd' system-prompt system_prompt || \
    system_prompt="Write ONE zsh ($os_name) command for the request. Output ONLY the command, nothing else: no fences, no prose, no '\$ ' prefix. Prefer rg over grep, fd over find. Quote paths. Never cd. Avoid interactive commands (vim, less, top). Current directory: $PWD."

  local -a extra_args
  zstyle -a ':prezto:module:pi-cmd' extra-args extra_args || extra_args=()

  # Don't duplicate --thinking if it was already passed via extra-args.
  local -a thinking_args
  if (( ! ${extra_args[(I)--thinking]} && ! ${extra_args[(I)--thinking=*]} )); then
    [[ -n $thinking ]] && thinking_args=(--thinking "$thinking")
  fi

  local outf errf pid
  outf=$(mktemp "${TMPDIR:-/tmp}/pi-cmd.out.XXXXXX") || return 1
  errf=$(mktemp "${TMPDIR:-/tmp}/pi-cmd.err.XXXXXX") || { rm -f "$outf"; return 1; }

  # Ctrl-C mid-wait: kill pi and abort the widget.
  # (localtraps restores any previous INT trap on return.)
  trap 'aborted=1; kill $pid 2>/dev/null' INT

  # "Request:" keeps pi from parsing an @file in the buffer as an attachment.
  pi -p \
    --model "$model" \
    "${thinking_args[@]}" \
    --no-session \
    --no-tools \
    --no-mcp \
    --no-extensions \
    --no-skills \
    --no-prompt-templates \
    --no-themes \
    --no-context-files \
    --system-prompt "$system_prompt" \
    "${extra_args[@]}" \
    -- "Request: $_old" >|"$outf" 2>|"$errf" &
  pid=$!

  # Braille sweep U+2840..U+28FF trailing the buffer while pi runs.
  # (`pi -p` prints nothing until done, so spinner only, then instant replace.)
  local -a frames
  local c
  for (( c = 0x2840; c <= 0x28FF; c++ )); do
    frames+=("${(#)c}")
  done
  local i=0 n=${#frames} elapsed=0 timeout_ms=$(( timeout * 1000 ))
  echoti civis 2>/dev/null
  while (( ! aborted )) && kill -0 $pid 2>/dev/null; do
    BUFFER="$_old ${frames[i+1]}"
    CURSOR=${#BUFFER}
    zle -R
    i=$(( (i + 1) % n ))
    sleep 0.08
    (( elapsed += 80 ))
    if (( elapsed >= timeout_ms )); then
      timed_out=1
      kill $pid 2>/dev/null
    fi
  done
  echoti cnorm 2>/dev/null

  if (( aborted || timed_out )); then
    kill $pid 2>/dev/null
    sleep 0.1
    kill -9 $pid 2>/dev/null
    wait $pid 2>/dev/null
    rm -f "$outf" "$errf"
    BUFFER=$_old
    CURSOR=$_old_cursor
    if (( timed_out )); then
      zle -M "pi-cmd: timeout after ${timeout}s"
    else
      zle -M "pi-cmd: cancelled"
    fi
    zle -R
    return 130
  fi

  local ret output err
  wait $pid
  ret=$?
  output=$(<$outf)
  err=$(<$errf)
  rm -f "$outf" "$errf"

  if [[ $ret -eq 0 && -n $output ]]; then
    output=$(_pi_cmd_extract "$output")
  fi

  if [[ $ret -eq 0 && -n $output ]]; then
    BUFFER=$output
    zle end-of-line
    return 0
  fi

  # Failed: restore the original buffer and show the reason.
  BUFFER=$_old
  CURSOR=$_old_cursor
  local msg
  if [[ $ret -eq 0 ]]; then
    msg='no output'
  elif [[ -n $err ]]; then
    msg=$err
  elif [[ -n $output ]]; then
    msg=$output
  else
    msg="failed (exit $ret)"
  fi
  msg=${msg//$'\n'/ }
  zle -M "pi error: ${msg[1,90]}"
  zle -R
}

if [[ -o interactive ]]; then
  zle -N _pi_cmd_zsh
  bindkey '\ee' _pi_cmd_zsh
fi
