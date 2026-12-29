VOICES OF THE VOID MULTIPLAYER

Requires game version Alpha 0.9.0-n (a09n). The installer warns if your game is another version. All players need the same version of the mod.

INSTALL
  Windows   Run the installer and select Install. If more than one install location is listed, select one first.
            The installer is not signed. If Windows shows a warning, select "More info", then "Run anyway".
  Linux     Extract the archive, run VotVMP-Setup (double-click) and select Install.
            Heroic is configured automatically. For other launchers, the installer shows the setting to change.
  Mod manager users (r2modman, Thunderstore Mod Manager): select your profile instead of the game folder.
  Update:   run the installer again. It looks for the newest version on GitHub and installs that one.
            Without an internet connection it installs its own version.
  Remove:   run the installer and select Remove.
  Saves, settings and downloaded characters are kept.

HOST
  Load a world, open the pause menu and select "Host game". Other players join with your IP address and port
  (default 7777).
    Local network: use your local IP address, for example 192.168.1.20
    Internet:      forward UDP port 7777 to your PC in your router, or use a VPN such as Tailscale or ZeroTier.
  If Windows asks for network access, allow it.

JOIN
  Main menu > Multiplayer > Add server. Enter the host's IP address, select the server, then select Join.
  The host saves your inventory and position for the next session.

CONTROLS
  T         Chat (Enter: Send, Escape: Cancel)
  F7        Toggle third person
  F8        Change camera
  B         Push to talk, if enabled
  Voice chat, character and camera settings: pause menu > Multiplayer.

TROUBLESHOOTING: NO MULTIPLAYER BUTTON
  Windows   Install the Microsoft Visual C++ Runtime: https://aka.ms/vs/17/release/vc_redist.x64.exe
            Check whether your antivirus removed dwmapi.dll from VotV\Binaries\Win64.
  Linux     Start the game with WINEDLLOVERRIDES set to dwmapi=n,b

SCIENTIST CHARACTERS
  The four scientist characters were not made for this mod. They are community conversions of Half-Life-era scientist
  models, taken from the Multivoid mod, and remain the property of their respective owners. They will be removed
  immediately upon the owner's request: https://github.com/PreDawnHydra/satellite/issues
