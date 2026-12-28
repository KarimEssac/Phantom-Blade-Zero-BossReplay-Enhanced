# Phantom Blade Zero · Boss Replay Enhanced

**PBZ Boss Replay Enhanced** builds on **Boss Replay 4.3.1**, created by **Xxorisuuu**. The original mod introduced the replay system, bell menu, arena selection, challenges, and records. [Original Boss Replay release on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/1237)

Xxorisuuu granted permission to modify Boss Replay, use AI-assisted development, and distribute this unofficial enhanced version on GitHub and Nexus Mods.

[Download the latest GitHub release](https://github.com/KarimEssac/Phantom-Blade-Zero-BossReplay-Enhanced/releases/latest) · [View Boss Replay Enhanced on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/2050) · [Download on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/2050?tab=files)

## Development version v4.3.7

Follow the [v4.3.7 patch notes](CHANGELOG.md#v437-unreleased) for changes since the [v4.3.6 release on Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/2050?tab=files).

## Changes in v4.3.6

- **Zuo Shang’s ending.** The replay checks for lingering slow motion after phase two and after each button prompt. If the ending is still playing too slowly, it adjusts the cutscene’s playback rate without changing game speed.
- **Seven-Stars Formation.** In phase two, missing combat tags alone can no longer count the Chief Disciple or Red as defeated. Across replays, a temporary effect that raises the player's minimum HP above 1 no longer triggers a defeat while the player still has health.
- **Lion Dance Grandmaster.** During the Final Dance, arena cleanup now leaves the disciples in the fight even when they move far from the Grandmaster. This keeps the last disciple available for execution.
- **Boss Rush difficulty.** The selected difficulty carries through retries and subsequent bosses. If a boss’s stats load late or reset after an F8 restart, the mod checks and reapplies the intended values while preserving damage already taken.
- **Interrupted replays.** If you close the game or quit to the title screen during a replay, load the same save with the mod enabled. Once the character loads, the mod checks the saved location and returns you to the bell where you started. Keep the mod’s local `pending-return-*.txt` files when upgrading. They are removed after a successful return.
- **Corpse-Eating Xue.** Xue calls in reinforcements. If the game doesn’t show her boss bar, the replay displays her name, shared health, and posture at the top of the screen. The bar stays visible across replacement bodies. Damage to the marked summon also counts toward the shared health pool. The replay estimates each full body at 10% of the pool.
- **Jade-Face.** Gold Mask and Iron Mask join the fight. They stay down when defeated, and beating Jade-Face ends the fight.
- **Endless Rush.** Choose **Keep remaining medicines** or **Refill medicines after each boss** before each run. Each choice has its own best score. Phase changes do not refill medicines.
- **Boss list.** Both Prologue duels and their regional menu are removed. The final Zuo Shang fight remains available.

## Changes in v4.3.5

- **Gold-Masked One lessons.** The Crimson Forest and Meigu Lake opponents have swapped places in the menu and both rushes. The second lesson covers switching weapons to recover Sha-Chi. The third covers keeping pressure on Mo Yuan. Each masked duel shows its hint in the upper right during combat. The full Mirage Estate duel has no hint. Starting with the second fight, the replay restores Mo Yuan’s sword separately from his flash effects.
- **Boss rush medicines.** When starting a regional rush or All Bosses, choose **Keep remaining medicines** for the original rules or **Refill medicines after each boss** to restore both equipped slots after a victory. The choice lasts for one run. Each option has its own best time. Phase changes do not refill medicines.
- **Mo Yuan, The Bastion of Mo.** One bell menu lists all five encounters in order. The four Gold-Masked One fights come from Weeping Creek Valley, Crimson Forest, Meigu Lake, and Meigu Lake Ice Land. Mirage Estate is the full duel. Each uses its own combat class and keeps a separate record. Choose the rush inside Mo Yuan’s menu to play the unlocked fights together. **All Bosses** places them in their story chapters, with Blizzard Blademaster between the two lake encounters.
- **Leng Tu’s allies.** The Chief Disciple, Red, and Lion Dancer leave when their puppet wave ends. The other three allies keep their usual exits.
- **Mount Soulrend scenery.** In their original arena, Leng Tu and Meng Hua use the good-ending blossom and the seven bodies appear without red threads. The Lady of the Veil floats above Leng Tu’s fight. The blossom stays through Meng Hua’s rising scene and gives way to the cinematic’s own fade after Zuo Shang strikes. The replay restores the previous scenery when you leave the summit.
- **Cutscene positioning (experimental).** At the end of an intro or phase transition, the replay holds the last shot while it places Soul where he was last visible. If the shot has no clear final position or the spot is unsafe, the replay uses its previous placement rules. In both cases it resets the follow camera and refreshes the view at Soul’s destination, including when you skip. Set `MatchCutscenePosition = false` in `Scripts/config.lua` to use the previous behavior for every fight.
- **Meigu Lake.** Blizzard Blademaster now appears alongside the other six bosses in the same list and regional rush.
- **Result screens.** Both victory and defeat dialogs wait three seconds before accepting input. The fight timer stops immediately.
- **Jing Ye, the Outlaw.** The replay fills his health before combat. Once Jing Ye mounts his horse, the mod hides any spare horse and disables its collision for the fight.
- **Yu Cong, No. 34 Twisted Puppet.** Choose **Respawn allies in phase 3** to have Jade Dancer and Iron Fiend help against the three puppets. You still need Blazing Edge to enter that phase. The allies leave when the first puppet falls. The Mirrorwood regional rush enables this option automatically.
- **Acolyte Hansui.** If Hansui leaves the arena or stays outside the ice fighting area firing from range, the replay brings him back inside. He keeps his remaining health. His appearance in the Puppet Scavenger fight is unchanged.
- **The Puppet Scavenger.** Individual replays and boss rushes now check for a clear path around the boss’s body and search more starting positions on the flooded arena floor. If no safe starting position is available, the message now identifies the placement problem.
- **All bosses.** A map change between chapters can now finish immediately without clearing the run. The boss list, total time, hits and starting bell carry over. If the next arena fails to load or the opening boss fails to spawn, the rush retries once, then offers a choice to retry that boss or return to the bell.
- **Regional rushes.** In Mandate Encampment, Red joins when the Chief Disciple summons her in phase two. On Mount Soulrend, Leng Tu’s allies appear and Lady Inanis helps against Meng Hua. These choices leave quest progress unchanged.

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

- **Encounter choices.** Individual replays let you choose whether Red joins the Chief Disciple of the Seven-Stars Formation, allies appear for Leng Tu, or Lady Inanis helps against Meng Hua. Your choice carries over when you retry. All-bosses rush, endless rush and daily challenges keep their previous encounter rules.
- **Fight HUD.** Open **Replay a boss → Options → Fight HUD** to switch **Fight timer** and **Hit counter** on or off independently. Hiding the timer also hides your personal best during combat. Both stats still appear in your results. The switches leave records, medals, and Hitless mode unchanged.
- **Phase checkpoints and medicine refills.** **F8**, **Fight again**, and **Retry** after defeat or a failed Hitless attempt restore health and refill both equipped medicines to their upgraded limits. The HUD refreshes both counts. Turn on **Replay a boss → Options → Phase checkpoints** to retry the phase you reached. F8 and Fight again always restart from phase one.
- **Weapon revivals.** Eligible revival abilities, including Infernal Rouge’s Bloodline Rebirth and the revival from Inanis’ Radiant Fan, can activate before the defeat screen appears.
- **Ironmask Assassin.** The Mountain of Imprisonment list now includes the quest duel between Kui Yanyan and Jade-Face. Choosing to fight the assassin during *Ledger of Atonement* unlocks the replay. If the duel is still locked, select **Fight anyway (may block the quest)** for a single replay. **This can block quest progress.** Back up your save first. The override does not unlock other bosses or add Ironmask to challenges.
- **Optional item drops.** Turn on **Enable item dropping** to receive combat loot and supported boss rewards after a win. Phase-specific drops require completing the relevant phase. This option is off by default.

## Bug fixes and improvements

### Combat and performance

- Restored combat effects for several bosses in the second half of Pangzhen, including Flame. Ending or skipping a cutscene now restores the combat audio mix and listener.
- Reduced micro-stuttering during exploration and fights by tracking the bell menu when it opens, reusing object lookups, and limiting repeated spawner checks.
- Ignite and frost damage ticks are excluded from the hit counter and Hitless checks. Direct hits still count during either effect.

### Arenas and encounters

| Encounter | What changed |
| --- | --- |
| **Soulclaimer, Elite Shadow Warden** and **Qiu Feng, the Crimson Boneblade** | The mod closes the smoke gates before choosing the final spawn and checks for a clear path to the boss, including in Mirage Estate. |
| **Wide arenas** | The invisible outer wall now starts at a 50 m minimum radius, up from 28 m. It expands to clear detected gates and the player’s starting position. |
| **Yu Cong (No. 34, Twisted Puppet)** | Mirrorwood stays frozen under a winter sky with no red blossoms throughout the fight. Equip **Blazing Edge** for the third phase against all three forms together. |
| **Bai Chilian, Lady of the Twin Serpents** | One red blossom hangs over the unfrozen courtyard. The cloudy sky turns pink in phase two. Leaving the replay restores the previous weather and blossom visibility. |
| **Lei Dang** | Dodging his red-eye attack at 20% health or less advances the fight without another hit. Phase two starts once the transformation scene finishes or you skip it. |
| **Huangxing** | The camera pans up while the upper arena loads. The mod plays the Phase 2 scene when it can find it and shows a camera view of Huangxing otherwise. Health, time, and checkpoints carry over. If the upper floor fails to load, combat continues below. |
| **Mu Xiaokui** | Iron Fiend and Jade Dancer remain in her third phase. Their separate Village of Lu entries have been removed. |
| **Chief Disciple of the Seven-Stars Formation** | One menu entry covers both phases. Sword of Despair is phase two, where Red can join if you selected her. |
| **Leng Tu** | Only the replay summoner fights. He opens with the Scavenger, summons the puppet waves, then faces Soul himself. A second story copy is temporarily hidden and paused. With allies enabled, Peng Meng joins the opening fight. |
| **Meng Hua** | The replay waits for Lady Inanis’s temporary HP limit to clear before checking for a finishing blow. |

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
