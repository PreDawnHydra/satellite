# join_button.sh: a hidden pair where the second copy joins the way a player does: Multiplayer window, Add server, Add, Join.
# KEEP=1 leaves the pair running. Every step presses the real button of the real window (M.press). Needs a save votvmp_vv.sav in the first copy.
source tests/live/lib.sh; unset SHOW; down
rm -f "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log" "$(bin p2)/Mods/VotVMP/servers.txt"
up main autoload=untitled_1 slot=votvmp_vv auto=host port=7790 || exit 1
for i in $(seq 120); do grep -aq "fixtures: sharing" "$(bin main)/UE4SS.log" 2>/dev/null && break; sleep 1.5; done
up p2 autoload=menu port=7790 || exit 1
for i in $(seq 80); do echo "P('menu', VotVMP and VotVMP.menu.in_main_menu)" | lua p2 1 2>/dev/null | grep -q "menu true" && break; sleep 1.5; done; sleep 3
lua p2 2 <<'L'
local M = VotVMP.menu
M.show(); P("open", M.open, M.view)
P("press Join without a server", M.press("Join"), M.status_text)
P("press Add server", M.press("Add server"), M.view)
local n = 0
for _, b in ipairs(FindAllOf("EditableTextBox") or {}) do
  local hint = b.HintText:ToString()
  if b:GetFullName():find("votvmp_box") and (hint == "203.0.113.5" or hint == "7777") then b:SetText(FText(hint == "7777" and "7790" or "127.0.0.1")); n = n + 1 end
end
P("boxes filled", n)
P("press Add", M.press("Add"), M.view, M.status_text)
P("press Join", M.press("Join"), M.status_text)
L
for i in $(seq 100); do grep -aq "object states: .* brought" "$(bin p2)/UE4SS.log" && break; sleep 1.5; done
modlog p2 6; modlog main 3
for c in main p2; do echo "$c errors: $(grep -ac 'error in' "$(bin $c)/UE4SS.log")"; done
[ "${KEEP:-0}" = 1 ] || down
