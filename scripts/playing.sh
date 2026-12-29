# playing: is the user's own game running? A copy for tests is started with "-windowed" first, the real game with "VotV".
# Only the words of a command line are not enough: another copy's look (pgrep), or a shell whose command mentions the game,
# carries them too, and every copy on this PC would be stopped for nothing.
playing() {
  local p name
  for p in $(pgrep -f "${1:-Win64-Shipping.exe VotV}"); do
    name="$(cat "/proc/$p/comm" 2>/dev/null)" || continue
    case "$name" in ""|pgrep|pkill|grep|rg|sh|bash|dash|zsh|timeout|sed|cat|xargs|ssh) ;; *) return 0 ;; esac
  done
  return 1
}
