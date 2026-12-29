# satellite
A voices of the void mod that adds multiplayer to the game
This mod is unashamedly made heavily by the use of AI as a show of what is possible as a standalone developer.
This mod was made mostly for personal use to play with friends but I am submitting this project publicly in case others want to try it out.
I will be updating this as new bugs surface.

The goal for this mod is for everything to be synchronized and working across clients there will be many bugs but in it's current state I believe it is at an acceptable point to give a test shot to see if it is what you are looking for.

**DISCLAIMER**
The mod was designed with LAN in mind meaning inviting people you do not trust is not recommended, like any project be mindful of making your computer's traffic available to strangers.

## Download

**[Get the newest version](https://github.com/PreDawnHydra/satellite/releases/latest)**. Requires Voices of the Void **0.9.0-n** (a09n). All players need the same version of the mod.

| System | File | How |
|---|---|---|
| Windows | `VotVMP-...-windows.exe` | Run it and select **Install**. It is not signed: if Windows shows a warning, select **More info**, then **Run anyway**. |
| Linux | `VotVMP-...-linux.tar.gz` | Extract it, then run `VotVMP-Setup` (double-click) and select **Install**. Needs Python 3 and GTK 3, which most desktops have. |

The installer finds the game and mod manager profiles by itself. **To update**, run the installer again: it looks for the newest version here on GitHub and installs that one.
Saves, settings and downloaded characters are kept, also when the mod is removed.

How to host, join and what the keys do is in [README.txt](src/installer/README.txt).

## Scientist characters: whose they are

The installers include four scientist characters that were **not** made for this mod. They are community conversions of Half-Life-era scientist models, taken unchanged from the
starter characters of the [Multivoid](https://github.com/VOTV-MP/Multivoid) mod. The original models remain the property of their respective owners, are not covered by any license of this
project, and no permission or endorsement by their owners is claimed.

**Owners: if you want them removed, [open an issue](https://github.com/PreDawnHydra/satellite/issues). They will be removed immediately upon the owner's request.**

This mod is not affiliated with the developers of Voices of the Void. It contains no files of the game.

## Source

`src/` the mod (`lua`, `native`) and its installers (`installer`); `scripts/` build, test and packaging; `docs/` how it works. The game itself, the toolchain, recordings and saves used by
some tests, and the character pack are not in this repository.
