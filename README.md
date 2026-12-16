# Phantom Blade Zero · Boss Replay Enhanced

**PBZ Boss Replay Enhanced** builds on **Boss Replay 4.3.1**, created by **Xxorisuuu**. The original mod introduced the replay system, bell menu, arena selection, challenges, and records. [Original Boss Replay release on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/1237)

Xxorisuuu granted permission to modify Boss Replay, use AI-assisted development, and distribute this unofficial enhanced version on GitHub and Nexus Mods.

[Download the latest GitHub release](https://github.com/KarimEssac/Phantom-Blade-Zero-BossReplay-Enhanced/releases/latest) · [View Boss Replay Enhanced on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/2050) · [Download on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/2050?tab=files)

GitHub v4.3.4 packages the changes first published on Nexus Mods as v4.3.3.

## Installation

You need the Steam version of Phantom Blade Zero and a UE4SS build configured for the game. BossReplay was tested with UE4SS 4.0.0. [Download UE4SS for Phantom Blade Zero on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/13?tab=files)

1. Close the game. In your Steam Library, right-click **Phantom Blade Zero**, then choose **Manage → Browse local files**.
2. If you still need UE4SS, extract the contents of its ZIP into `platform/steam/` beside the large `PBZ.exe`. This puts `dwmapi.dll` and the `ue4ss` folder beside the executable. [Detailed UE4SS installation guide](https://www.nexusmods.com/phantombladezero/mods/13?tab=description)
3. Download the GitHub release ZIP or choose **Manual Download** under **Main Files** on Nexus Mods. Extract the ZIP into `platform/steam/ue4ss/Mods/`. The ZIP already contains the `BossReplay` folder.
4. Start the game and rest at a bell. Choose **Replay a boss**. To confirm the mod loaded, look for `[BossReplay] Loaded` and the version you installed in `platform/steam/ue4ss/UE4SS.log`.

Check that the extracted files match this layout.

```text
platform/steam/ue4ss/Mods/BossReplay/enabled.txt
platform/steam/ue4ss/Mods/BossReplay/Scripts/main.lua
```

**Upgrading?** Merge the archive into the existing `BossReplay` folder to keep your options and records. If you edited `Scripts/config.lua`, back it up first and reapply your changes after upgrading.

**Uninstalling?** Close the game and remove the `BossReplay` folder from `Mods`. Back up `records.txt` first if you want to keep your replay records.

## New features

- **Fight HUD.** Open **Replay a boss → Options → Fight HUD** to switch **Fight timer** and **Hit counter** on or off independently. Hiding the timer also hides your personal best during combat. Both stats still appear in your results. The switches leave records, medals, and Hitless mode unchanged.
- **Phase checkpoints and medicine refills.** The defeat dialog waits one second so a combat input is less likely to select an option. **Retry** restores full health and refills both equipped medicines to their upgraded limits, including the counts shown on the HUD. Turn on **Replay a boss → Options → Phase checkpoints** to retry the phase you reached. With checkpoints off, Retry starts from phase one.
- **Weapon revivals.** Eligible revival abilities, including Infernal Rouge’s Bloodline Rebirth and the revival from Inanis’ Radiant Fan, can activate before the defeat screen appears.
- **Ironmask Assassin.** The Mountain of Imprisonment list now includes the quest duel between Kui Yanyan and Jade-Face. Choosing to fight the assassin during *Ledger of Atonement* unlocks the replay. If the duel is still locked, select **Fight anyway (may block the quest)** for a single replay. **This can block quest progress.** Back up your save first. The override does not unlock other bosses or add Ironmask to challenges.
- **Optional item drops.** Turn on **Enable item dropping** to receive combat loot and supported boss rewards after a win. Phase-specific drops require completing the relevant phase. This option is off by default.

## Bug fixes and improvements

### Combat and performance

- Restored combat effects for several bosses in the second half of Pangzhen, including Flame. Ending or skipping a cutscene now restores the combat audio mix and listener.
- Reduced micro-stuttering during exploration and fights by tracking the bell menu when it opens, reusing object lookups, and limiting repeated spawner checks.
- Burning and Ignite damage no longer inflate the hit counter or invalidate a hitless attempt. Direct hits still count while you are burning.

### Arenas and encounters

| Encounter | What changed |
| --- | --- |
| **Soulclaimer, Elite Shadow Warden** and **Qiu Feng, the Crimson Boneblade** | The mod closes the smoke gates before choosing the final spawn and checks for a clear path to the boss, including in Mirage Estate. |
| **Wide arenas** | The invisible outer wall now starts at a 50 m minimum radius, up from 28 m. It expands to clear detected gates and the player’s starting position. |
| **Yu Cong (No. 34, Twisted Puppet)** | Restored icy Mirrorwood with winter lighting, sky, and fog. One entry now handles the full fight. Equip **Blazing Edge** for the third phase against all three forms together. |
| **Bai Chilian, Lady of the Twin Serpents** | Restored her unfrozen courtyard and pink-cloud sky in both phases. Leaving the replay restores the previous weather. |
| **Lei Dang** | Dodging his red-eye attack at 20% health or less advances the fight without another hit. Phase two starts once the transformation scene finishes or you skip it. |
| **Huangxing** | The camera pans up while the upper arena loads. The mod plays the Phase 2 scene when it can find it and shows a camera view of Huangxing otherwise. Health, time, and checkpoints carry over. If the upper floor fails to load, combat continues below. |
| **Mu Xiaokui** | Iron Fiend and Jade Dancer remain in her third phase. Their separate Village of Lu entries have been removed. |

### Cutscenes

Skipping a scene now applies the remaining changes to the arena and boss before combat resumes. Supported cinematics use the game’s weather presets and restore temporary camera and lighting changes afterward. Yu Cong’s transition and ending and Wu Lengshuang’s ending are also included.

<details>
<summary>Ending changes for Meng Hua and Zuo Shang · spoilers</summary>

- Meng Hua’s replay plays her rising scene before the ending with Zuo Shang. Skipping the first scene advances to the second. Release the skip button before holding it again to skip the second scene.
- Zuo Shang’s transformation loads the shattered pavilion. The finale switches to Mount Soulrend’s weather for the summit shots and corrects lingering red sky and fog toward the good ending’s blue-gray palette. Leaving or skipping the scene restores the previous colors.
- The finishing duel keeps the camera moving while waiting for input and completes all six prompts before showing the victory screen.

</details>

## Replay controls

| Action | Default control |
| --- | --- |
| Open the replay menu | Rest at a bell and select **Replay a boss** |
| Retry from a phase checkpoint | Choose **Retry** after defeat with **Phase checkpoints** enabled |
| Restart from phase one | **F8** |
| Return to the bell | **F7** |

## Credits

- **Xxorisuuu** created [Boss Replay on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/1237?tab=description).
- **KarimEssac** maintains this unofficial enhancement project.
- The [UE4SS team](https://github.com/UE4SS-RE/RE-UE4SS) provides the Lua modding framework.
