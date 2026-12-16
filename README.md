# Phantom Blade Zero · Boss Replay Enhanced

**PBZ Boss Replay Enhanced 4.3.3** builds on **Boss Replay 4.3.1**, created by **Xxorisuuu**. The original mod introduced the replay system, bell menu, arena selection, challenges, and records. [Original Boss Replay release on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/1237)

Xxorisuuu granted permission to modify Boss Replay, use AI-assisted development, and distribute this unofficial enhanced version on GitHub and Nexus Mods.

[View Boss Replay Enhanced on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/2050) · [Download the current Main File](https://www.nexusmods.com/phantombladezero/mods/2050?tab=files)

## Installation

You need the Steam version of Phantom Blade Zero and a UE4SS build configured for the game. BossReplay was tested with UE4SS 4.0.0. [Download UE4SS for Phantom Blade Zero on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/13?tab=files)

1. Close the game. In your Steam Library, right-click **Phantom Blade Zero**, then choose **Manage → Browse local files**.
2. If you still need UE4SS, extract the contents of its ZIP into `platform/steam/` beside the large `PBZ.exe`. This puts `dwmapi.dll` and the `ue4ss` folder beside the executable. [Detailed UE4SS installation guide](https://www.nexusmods.com/phantombladezero/mods/13?tab=description)
3. On the Nexus Mods **Files** tab, choose **Manual Download** under **Main Files**. Extract the ZIP into `platform/steam/ue4ss/Mods/`. The ZIP already contains the `BossReplay` folder. [Boss Replay Enhanced download page](https://www.nexusmods.com/phantombladezero/mods/2050?tab=files)
4. Start the game and rest at a bell. Choose **Replay a boss**. To confirm the mod loaded, look for `[BossReplay] Loaded v4.3.3` in `platform/steam/ue4ss/UE4SS.log`.

Check that the extracted files match this layout.

```text
platform/steam/ue4ss/Mods/BossReplay/enabled.txt
platform/steam/ue4ss/Mods/BossReplay/Scripts/main.lua
```

**Upgrading?** Merge the archive into the existing `BossReplay` folder to keep your options and records. If you edited `Scripts/config.lua`, back it up first and reapply your changes after upgrading.

**Uninstalling?** Close the game and remove the `BossReplay` folder from `Mods`. Back up `records.txt` first if you want to keep your replay records.

## New features

- **Phase checkpoints and medicine refills.** Turn on **Replay a boss → Options → Phase checkpoints**. Once you reach phase two, choose **Retry** after a defeat to restart that phase with full health and both equipped medicines refilled to their upgraded limits. This also works for later phases. The original **Practice: start at the last phase** option still lets you jump straight to phase two in a two-phase fight.
- **Weapon revivals.** Eligible revival abilities, including Infernal Rouge’s Bloodline Rebirth and the revival from Inanis’ Radiant Fan, can activate before the defeat screen appears.
- **Ironmask Assassin.** The Mountain of Imprisonment list now includes the quest duel between Kui Yanyan and Jade-Face. Choosing to fight the assassin during *Ledger of Atonement* unlocks the replay. It uses the boss variant and his original arena.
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
| **Huangxing** | Phase two moves to the upper mountain arena with a short camera transition when needed. Health, time, and checkpoints carry over. If the upper floor fails to load, combat continues below. |
| **Mu Xiaokui** | Iron Fiend and Jade Dancer remain in her third phase. Their separate Village of Lu entries have been removed. |

### Cutscenes

Skipping a scene now applies the remaining changes to the arena and boss before combat resumes. Supported cinematics use the game’s weather presets and restore temporary camera and lighting changes afterward. Yu Cong’s transition and ending and Wu Lengshuang’s ending are also included.

<details>
<summary>Ending changes for Meng Hua and Zuo Shang · spoilers</summary>

- Meng Hua’s replay selects the true-ending sequence featuring Zuo Shang.
- Zuo Shang’s transformation loads the shattered pavilion. The finale refreshes Mount Soulrend’s sky and lighting as the cinematic camera moves.
- The finishing duel keeps the camera moving while waiting for input and completes all six prompts before showing the victory screen.

</details>

## Replay controls

| Action | Default control |
| --- | --- |
| Open the replay menu | Rest at a bell and select **Replay a boss** |
| Retry from a phase checkpoint | Choose **Retry** after defeat with **Phase checkpoints** enabled |
| Restart the current fight | **F8** |
| Return to the bell | **F7** |

## Credits

- **Xxorisuuu** created [Boss Replay on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/1237?tab=description).
- **KarimEssac** maintains this unofficial enhancement project.
- The [UE4SS team](https://github.com/UE4SS-RE/RE-UE4SS) provides the Lua modding framework.
