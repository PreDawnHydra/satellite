# menu.sh: source lib.sh and look.sh first.  main_menu <copy> [dev lines]: a copy without a window, in the main menu with our window open
main_menu() { offscreen "$@"; sleep 45; echo 'local d=FindFirstOf("ui_disclaimer_C") d["BndEvt__umg_disclaimer_button_play_K2Node_ComponentBoundEvent_1_OnButtonClickedEvent__DelegateSignature"](d)' | lua $1 14 >/dev/null; echo 'VotVMP.menu.toggle()' | lua $1 2 >/dev/null; }
press() { echo "P(VotVMP.menu.press('$2'))" | lua $1 2 | head -1; }
