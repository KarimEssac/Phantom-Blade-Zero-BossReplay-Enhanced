-- BossReplay settings.
return {
  -- Bell menu
  BossesPerPage       = 6,      -- region / boss buttons per page inside the bell menu
  Language            = 'auto', -- 'auto' follows the game's language; or 'en', 'fr', 'zh-Hans', 'zh-Hant'
  ShowPreview         = true,   -- boss portrait next to the list while choosing

  -- Arrival / fight
  PlayerDistance      = 1500,   -- preferred arrival distance in cm, shortened if the approach is blocked
  EngageDistance      = 900,    -- the boss stays passive until you come this close (cm) or hit it
  FullHealBeforeFight = true,   -- refill HP on arrival (game's own GM_FullHeal)
  AutoNextPhase       = true,   -- continue to the next phase when a boss goes down
  PlayCutscenes       = true,   -- enable the available intro, phase-transition and ending cutscenes
  MatchCutscenePosition = true, -- false restores the original pre-cutscene player placement
  -- These options are also switched in game (region list -> Options); the choice is kept in
  -- BossReplay\options.txt. These are only the starting values when that file does not exist.
  PlayIntroCutscenes  = true,   -- play the boss's own intro cutscene when the fight starts (not on retries)
  ShowTimer           = true,   -- fight time and personal best on the replay HUD
  ShowHits            = true,   -- hits taken on the replay HUD
  ExecuteOnGuardBreak = false,  -- every boss can be executed as soon as its guard (poise) breaks
  HitlessMode         = false,  -- one hit taken = defeat (Retry / Back); no-hit wins are counted in records.txt
  PhaseCheckpoints    = false,  -- retry the reached phase after defeat; all defeat retries restore HP and medicines
  ArenaMode           = 'own',  -- 'own': each boss in its own arena; 'random': in a random boss's arena;
                                -- 'choose': pick the arena after the boss (own, random, or any boss's arena)
  NextPhaseDelay      = 0.3,    -- seconds between phase 1 dying and phase 2 spawning
  StreamTimeout       = 45.0,   -- max seconds to wait for an area to stream in (an area you just left can take 30 s)
  ArenaWalls          = true,   -- invisible walls around the fight so you cannot leave the arena
  ArenaRadius         = 5000,   -- minimum radius in cm, expanded to clear the arena's smoke gates and your start
  ClearOtherEnemies   = true,   -- remove every other monster around the arena (the boss's summons stay)
  NoDeathInReplay     = true,   -- you cannot die in a replay (game's GE_LockHealth); at 0 HP: Retry / Back to the bell
  DefeatMenu          = true,   -- fallback if a real death happens anyway: Retry / Back once you are back at the bell

  -- Replay difficulty. Chosen in game at the top of the region list ("Difficulty: ..."); the choice
  -- is kept in BossReplay\difficulty.txt. This is only the starting value when that file does not exist.
  -- The boss always keeps the game's own stats (your game difficulty included); a harder level
  -- multiplies its HP, its damage and its poise (how much it takes to break its guard).
  Difficulty          = 'story',  -- 'story', 'hard', 'veryhard', 'legend', 'nightmare', 'inferno' or 'abyss'
  DifficultyLevels    = {
    { id = 'story',     hp = 1, dmg = 1,   poise = 1 },
    { id = 'hard',      hp = 2, dmg = 1.5, poise = 1.5 },
    { id = 'veryhard',  hp = 3, dmg = 2,   poise = 2 },
    { id = 'legend',    hp = 5, dmg = 3,   poise = 3 },
    { id = 'nightmare', hp = 8, dmg = 4,   poise = 5 },
    { id = 'inferno',   hp = 12, dmg = 6,  poise = 8 },
    { id = 'abyss',     hp = 20, dmg = 8,  poise = 12 },
  },

  -- Isolation from your playthrough (keep these on)
  DisableStoryTriggers = true,  -- switch off story/spawn trigger volumes around the arena during a replay
  TriggerRadius       = 15000,  -- cm around the arena
  BlockSaves          = true,   -- use the game's save veto so nothing from a replay is saved
  RemoveStoryBosses   = true,   -- remove any story boss the game still spawns near the arena

  -- Optional Dust reward. Item drops are controlled separately in the bell's Options menu.
  GiveCurrency        = false,
  CurrencyMultiplier  = 1.0,

  -- Keys (UE4SS Key.* names)
  -- Tester mode (F9 toggles it in game): in replays you take no damage and bosses have
  -- TesterBossHealth of their health. Records are not written while it is on.
  TesterMode          = false,
  -- Writes Boss Replay's own cost and the game's frame rate to UE4SS.log once a minute.
  PerfLog             = false,
  TesterKey           = 'F9',
  TesterBossHealth    = 0.15,

  AbandonKey          = 'F7',   -- leave the replay and go back to your bell (also after a victory)
  RestartKey          = 'F8',   -- restart the fight from phase 1 at any time in the arena (full health)
                                -- (in a boss rush: restarts the current boss, the rush clock keeps running)

  -- Phase chains that do not follow the "<Name>_P2" naming rule.
  -- A boss listed with a phase 2 is shown once ("2 phases") and always starts at phase 1.
  ExtraPhases = {
    BP_Monster_HookMan         = 'BP_Monster_HookMan_P2',  -- Hunt: phase 1 is not flagged as a boss in the codex
    BP_Monster_MBoss           = 'BP_Monster_MBossVariants',
    BP_Monster_ChangHong_Spear = 'BP_Monster_ChangHong_P2',
    BP_Monster_ZuoShang_Ending = 'BP_Monster_ZuoShang_P2',
    BP_Monster_MuXiaoKui_P2    = 'BP_Monster_Yuu',         -- Mu Xiaokui: her third phase, her two guardians
    BP_Monster_YuCong_P1       = 'BP_Monster_YuCong',      -- the combined puppet changes masks in phase two
    BP_Monster_YuCong          = 'BP_Monster_YuCong_Bing', -- Blazing Edge unlocks the three split puppets
    BP_Monster_HuaShan_Blue    = 'BP_Monster_HuaShan_JianOu', -- the Seven-Stars chief, then Jian Ou (Sword of Despair)
  },

  -- A phase fought by two bosses at once: the second one joins after the phase's cutscene.
  PhasePartners = {
    BP_Monster_Yuu = 'BP_Monster_TieGui',  -- Jade Dancer + Iron Fiend (Mu Xiaokui's third phase)
    BP_Monster_YuCong_Bing = { 'BP_Monster_YuCong_HunDun', 'BP_Monster_YuCong_WuLi' }, -- the three Yucong at once
  },
  -- Entries that cannot be fought on their own are left out of the menu and the rush.
  Unplayable = {
    BP_Monster_HuaShan_JianOu = true, -- Sword of Despair is phase two of Seven-Stars Formation
    BP_Monster_Yuu = true,
    BP_Monster_TieGui = true,
    BP_Monster_YuCong = true,
    BP_Monster_YuCong_Bing = true,
    BP_Monster_YuCong_HunDun = true,
    BP_Monster_YuCong_WuLi = true,
  },
  -- Bosses you have not met in your story yet are locked (replaying one early can block the story:
  -- the story may never spawn it again). true unlocks every boss, at your own risk.
  AllowUnmetBosses    = false,
  -- Story repair: a boss a replay removed from your story before you reached it (Boss Replay before
  -- 4.3.0) comes back by itself. If one still does not, put its row here, e.g.
  -- { 'BP_Monster_ChiLian' }, load your save, wait 30 s near where it should be, then rest at a bell.
  RepairStoryBosses   = {},
  -- The arena's own black-smoke gates close during a replay, as in the story fight.
  FogGates            = true,
  -- Monsters that are part of a boss's fight and are never cleared from its arena (class name patterns).
  Crew = {
    BP_Monster_XiaoXue = { '^BP_Monster_FemaleThug_.+_ForXiaoXue_C$' },
    -- His horse exists before the rider attaches and during the shield transition.
    BP_Monster_JingYe = { '^BP_Monster_Horse_JingYe_C$' },
    -- Leng Tu's allies enter far from him and fight the puppets across the stage.
    -- Keep the specific summon classes through arena sweeps, even beyond 40 m.
    BP_Monster_LengTu = {
      'Doll_.*_Stand_C$', '^BP_Monster_.+_LengTu_C$',
      '^BP_Monster_PengMeng_Axe_NPC_C$',
      '^BP_Monster_EMei_Sword_NPC_C$', '^BP_Monster_HuaShan_Blue_NPC_C$',
      '^BP_Monster_FengXueDaoKe_NPC_C$',
      '^BP_Monster_LionDancer_P2_NPC_C$',
      '^BP_Monster_LeiDang_NPC_C$',
    },
    BP_Monster_MengHua = { '^BP_Monster_XuKong_C$' }, -- Lady Inanis
    BP_Monster_HuaShan_Blue = { '^BP_Monster_HuaShan_White_C$' },     -- the Seven-Stars Formation
    BP_Monster_Scavenger = { '^BP_Monster_QiShu_Bing_C$' },           -- Acolyte Hansui joins the fight
  },
  -- A boss's troop that only its story encounter spawns: spawned behind the boss after its intro.
  CrewSpawn = {
    BP_Monster_HuaShan_Blue = { cls = '/PBZCombatAsset/ActorData/Mobs/035_HuaShan/BP_Monster_HuaShan_White.BP_Monster_HuaShan_White_C', n = 6, r = 500, arc = 30 },
  },
}
